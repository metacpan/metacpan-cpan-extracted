use 5.016;
use strict;
use warnings;
use Test::More;
use Test::PDL;
use JSON::PP ();
use PDL::LiteF;
use PDL::ML::Cloud::BigQueryML;

my @calls;
my @responses;
my $mock_http = sub {
    my ($method, $url, $opts) = @_;
    push @calls, { method => $method, url => $url, opts => $opts };
    my $payload = @responses ? shift @responses : { jobComplete => JSON::PP::true };
    return {
        success => 1,
        status  => 200,
        reason  => 'OK',
        content => JSON::PP::encode_json($payload),
    };
};

my $bq = PDL::ML::Cloud::BigQueryML->new(
    project      => 'my-gcp-proj',
    access_token => 'bq-secret-tok',
    http_client  => $mock_http,
);

# Basic query
my $qres = $bq->query('SELECT 1 AS n');
like($calls[-1]{url}, qr{\Ahttps://bigquery\.googleapis\.com/bigquery/v2/projects/my-gcp-proj/queries\z}, 'query URL');
my $body = JSON::PP::decode_json($calls[-1]{opts}{content});
is($body->{location}, 'US', 'default BigQuery location is US');
ok(!$body->{useLegacySql}, 'useLegacySql is false');

# get_query_results with UTF-8 percent-encoding and allowlist
$bq->get_query_results('job-1', pageToken => 'tok+a/b', location => 'US', maxResults => undef);
like($calls[-1]{url}, qr{/queries/job-1\?location=US&pageToken=tok%2Ba%2Fb\z}, 'get_query_results percent-encodes and skips undef');
ok(!eval { $bq->get_query_results('job-1', bogus => 1); 1 }, 'unknown get_query_results option croaks');

# query_to_pdl: INT64, FLOAT64 (with NULL/NaN/Infinity/-Infinity), BOOL, STRING, REPEATED
push @responses, {
    jobComplete => JSON::PP::true,
    schema      => {
        fields => [
            { name => 'id',    type => 'INT64' },
            { name => 'score', type => 'FLOAT64' },
            { name => 'flag',  type => 'BOOL' },
            { name => 'label', type => 'STRING' },
            { name => 'tags',  type => 'INT64', mode => 'REPEATED' },
        ],
    },
    rows => [
        { f => [ { v => '10' }, { v => '1.5' },       { v => 'true' },  { v => 'a' }, { v => [ { v => '1' } ] } ] },
        { f => [ { v => '20' }, { v => undef },       { v => 'false' }, { v => 'b' }, { v => [] } ] },
        { f => [ { v => '30' }, { v => 'NaN' },       { v => JSON::PP::true }, { v => 'c' }, { v => [] } ] },
        { f => [ { v => '40' }, { v => 'Infinity' },  { v => JSON::PP::false }, { v => 'd' }, { v => [] } ] },
        { f => [ { v => '50' }, { v => '-Infinity' }, { v => 'TRUE' },  { v => 'e' }, { v => [] } ] },
    ],
    pageToken => 'next-page-tok',
};

my $pdl_res = $bq->query_to_pdl('SELECT * FROM t', numeric_only => 0);
$body = JSON::PP::decode_json($calls[-1]{opts}{content});
ok(!exists $body->{numeric_only}, 'numeric_only stripped from REST body');
is($pdl_res->{total_rows}, 5, 'total_rows is 5');
is($pdl_res->{page_token}, 'next-page-tok', 'page_token surfaced when paginate => 0');
is($pdl_res->{columns}{id}->badflag, 0, 'clean numeric column has badflag == 0');
is_pdl($pdl_res->{columns}{id}, pdl(double, [10, 20, 30, 40, 50]), 'INT64 column matches');
is($pdl_res->{columns}{score}->badflag, 1, 'score column has badflag == 1');
is($pdl_res->{columns}{score}->at(0), 1.5, 'score[0] is 1.5');
ok($pdl_res->{columns}{score}->isbad->at(1), 'NULL -> BAD');
ok($pdl_res->{columns}{score}->isbad->at(2), 'NaN -> BAD');
ok($pdl_res->{columns}{score}->isbad->at(3), 'Infinity -> BAD');
ok($pdl_res->{columns}{score}->isbad->at(4), '-Infinity -> BAD');
is_pdl($pdl_res->{columns}{flag}, pdl(double, [1, 0, 1, 0, 1]), 'BOOL strings and JSON bools parsed');
is_deeply($pdl_res->{columns}{label}, [qw(a b c d e)], 'STRING column is arrayref');
is(ref($pdl_res->{columns}{tags}), 'ARRAY', 'REPEATED INT64 is arrayref, not PDL');

# 0-row omitted rows key
push @responses, {
    jobComplete => JSON::PP::true,
    schema      => { fields => [ { name => 'x', type => 'FLOAT64' } ] },
    totalRows   => '0',
};
my $empty = $bq->query_to_pdl('SELECT x FROM empty_tbl');
is($empty->{total_rows}, 0, '0-row total_rows is 0');
is($empty->{columns}{x}->nelem, 0, '0-row numeric column is 0-element PDL');

# DDL/DML missing schema
push @responses, { jobComplete => JSON::PP::true };
my $ddl = $bq->query_to_pdl('CREATE OR REPLACE MODEL ds.m AS SELECT 1');
is_deeply($ddl, { columns => {}, schema => [], total_rows => 0 }, 'schema-less DDL handled');

# Duplicate column name croaks
push @responses, {
    jobComplete => JSON::PP::true,
    schema      => { fields => [ { name => 'x', type => 'INT64' }, { name => 'x', type => 'INT64' } ] },
};
ok(!eval { $bq->query_to_pdl('SELECT 1 AS x, 2 AS x'); 1 }, 'duplicate column name croaks');

# Pagination + max_pages
push @responses,
    {
        jobComplete  => JSON::PP::true,
        jobReference => { jobId => 'job-p1', location => 'EU' },
        schema       => { fields => [ { name => 'n', type => 'INT64' } ] },
        rows         => [ { f => [ { v => '1' } ] } ],
        pageToken    => 'p2',
    },
    {
        rows => [ { f => [ { v => '2' } ] } ],
    };
my $paged = $bq->query_to_pdl('SELECT n FROM t', paginate => 1, max_pages => 2);
is_pdl($paged->{columns}{n}, pdl(double, [1, 2]), 'paginated rows combined');
like($calls[-1]{url}, qr{location=EU&pageToken=p2}, 'pagination passes job location and pageToken');

# max_pages validation (rejects 0 and Inf)
ok(!eval { $bq->query_to_pdl('SELECT 1', max_pages => 0); 1 }, 'max_pages => 0 croaks');
ok(!eval { $bq->query_to_pdl('SELECT 1', max_pages => 'Inf'); 1 }, 'max_pages => Inf croaks');

# Incomplete job croaks
push @responses, { jobComplete => JSON::PP::false };
ok(!eval { $bq->query_to_pdl('SELECT 1'); 1 }, 'incomplete job croaks');

# BQML wrappers: create_model, evaluate, predict
$bq->create_model('CREATE OR REPLACE MODEL ds.m OPTIONS(model_type="logistic_reg") AS SELECT 1');
ok(!eval { $bq->create_model('DROP TABLE ds.t'); 1 }, 'create_model rejects non-CREATE MODEL SQL');

$bq->evaluate('ds.m');
$body = JSON::PP::decode_json($calls[-1]{opts}{content});
is($body->{query}, 'SELECT * FROM ML.EVALUATE(MODEL `ds.m`)', 'evaluate without input_sql');

push @responses, {
    jobComplete => JSON::PP::true,
    schema      => { fields => [ { name => 'accuracy', type => 'FLOAT64' } ] },
    rows        => [ { f => [ { v => '0.95' } ] } ],
};
my $ev = $bq->evaluate('proj.ds.m', undef, as_pdl => 1);
is_pdl($ev->{columns}{accuracy}, pdl(double, [0.95]), 'evaluate with as_pdl => 1');

ok(!eval { $bq->evaluate('ds.m', undef, paginate => 1); 1 }, 'evaluate croaks on paginate without as_pdl');
ok(!eval { $bq->evaluate('ds.m; DROP TABLE x'); 1 }, 'evaluate rejects SQL injection in model_ref');
ok(!eval { $bq->predict('ds.m', ''); 1 }, 'predict requires non-empty input_sql');

$bq->predict('ds.m', 'SELECT 1 AS x');
$body = JSON::PP::decode_json($calls[-1]{opts}{content});
is($body->{query}, 'SELECT * FROM ML.PREDICT(MODEL `ds.m`, (SELECT 1 AS x))', 'predict SQL');

# Token redaction
my $err_bq = PDL::ML::Cloud::BigQueryML->new(
    project      => 'my-gcp-proj',
    access_token => 'bq-secret-xyz',
    http_client  => sub {
        return { success => 0, status => 400, reason => 'Bad Request', content => 'bad bq-secret-xyz' };
    },
);
eval { $err_bq->query('SELECT 1') };
like($@, qr/BigQueryML HTTP 400/, 'error includes BigQueryML label');
unlike($@, qr/bq-secret-xyz/, 'error never leaks access_token');

done_testing;
