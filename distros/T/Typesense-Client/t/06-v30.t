# PURPOSE: Verify the Typesense v30 support and the request shapes added with it
# LAYER:   unit (in-process Mojolicious server that answers like v30 does)
# COVERS:  Typesense::Client (union, long search, snapshot, legacy detection),
#          Typesense::Client::SynonymSets, ::CurationSets, ::Analytics (v30),
#          ::Documents (pass-through parameters)
#
# The mock answers with the status codes and messages measured on real 27.1,
# 28.0, 29.0 and 30.2 servers; t/10-live.t checks the same against them.

use v5.38;
use warnings;
use Test::More;
use Mojolicious;
use Mojo::Server::Daemon;
use Mojo::IOLoop;
use Mojo::JSON qw(decode_json);

use Typesense::Client;

our %seen;
our $version = '30.2';

my $app = Mojolicious->new;
$app->log->level('fatal');
$app->routes->any('/*rest' => sub ($c) {
    my $path = '/' . $c->stash('rest');
    my $body = eval { decode_json($c->req->body) };
    %seen = (
        method => $c->req->method,
        path   => $path,
        raw    => $c->req->url->path->to_string,
        query  => $c->req->url->query->to_string,
        body   => $body,
    );
    return $c->render(json => { version => $version, state => 1 }) if $path eq '/debug';

    ## v30 removed these routes; earlier versions answer a missing id with 404 too
    return $c->render(status => 404, json => { message => 'Not Found' })
        if $path =~ m{^/collections/[^/]+/(?:synonyms|overrides)};
    ## measured on 30.2: a missing rule is a 400, a missing set a 404
    return $c->render(status => 400, json => { message => 'Rule not found' })
        if $c->req->method eq 'DELETE' && $path eq '/analytics/rules/gone';
    return $c->render(status => 404, json => { message => 'Synonym index not found' })
        if $path =~ m{^/(?:synonym|curation)_sets/gone};

    if ($path eq '/multi_search') {
        return $c->render(json => { found => 2, hits => [], union_request_params => [] })
            if $body->{union};
        return $c->render(json => { results => [ map {
            ($_->{query_by} // '') eq 'bad'
                ? { code => 404, error => 'Could not find a field named `bad` in the schema.' }
                : { found => 1, hits => [], request_params => { collection_name => $_->{collection} } }
        } @{ $body->{searches} } ] });
    }
    return $c->render(json => { ok => 1 });
});

my $daemon = Mojo::Server::Daemon->new(
    app => $app, listen => ['http://127.0.0.1'], silent => 1)->start;
my $port = $daemon->ports->[0];

sub client (%extra) {
    return Typesense::Client->new(
        url     => "http://127.0.0.1:$port",
        api_key => 'k',
        ua      => Mojo::UserAgent->new(ioloop => Mojo::IOLoop->singleton)->request_timeout(10),
        bulk_ua => Mojo::UserAgent->new(ioloop => Mojo::IOLoop->singleton)->request_timeout(10),
        %extra,
    );
}
my $ts = client();

subtest 'synonym and curation sets: paths, escaping, idempotent deletes' => sub {
    my $s = $ts->synonym_sets;
    $s->put('es', { items => [ { id => 'a', synonyms => [qw(x y)] } ] });
    is("$seen{method} $seen{path}", 'PUT /synonym_sets/es', 'put');
    is_deeply($seen{body}{items}[0]{synonyms}, [qw(x y)], 'body passed through');

    $s->list;                  is($seen{path}, '/synonym_sets', 'list');
    $s->list_items('es');      is($seen{path}, '/synonym_sets/es/items', 'list_items');
    $s->get_item('es', 'a/b'); is($seen{raw}, '/synonym_sets/es/items/a%2Fb', 'item id escaped');
    $s->put_item('es', 'dj', { synonyms => [qw(dj deejay)] });
    is("$seen{method} $seen{path}", 'PUT /synonym_sets/es/items/dj', 'put_item');

    is_deeply($s->delete('gone'), { not_found => 1 }, 'deleting a gone set: not_found');
    is_deeply($s->delete_item('gone', 'x'), { not_found => 1 }, 'deleting from a gone set: not_found');

    my $c = $ts->curation_sets;
    $c->put('promos', { items => [] });
    is("$seen{method} $seen{path}", 'PUT /curation_sets/promos', 'curation put');
    is_deeply($c->delete('gone'), { not_found => 1 }, 'curation delete: not_found');
};

subtest 'the old synonyms and overrides on a v30 server' => sub {
    local $version = '30.2';
    eval { $ts->synonyms->put('products', 'a', { synonyms => [qw(x y)] }) };
    isa_ok($@, 'Typesense::Client::Error');
    like($@->message, qr/removed in Typesense v30: use ->synonym_sets/, 'says where to go');
    is($@->endpoint, 'PUT /collections/products/synonyms/a', 'and which call it was');

    ## the trap: a delete used to read the 404 as "already gone"
    eval { $ts->overrides->delete('products', 'promo') };
    like($@, qr/use ->curation_sets/, 'a delete does not pretend it worked');

    my $soft = client(fail_open => 1);
    is($soft->synonyms->delete('products', 'a'), undef, 'fail_open: undef, not not_found');
    like($soft->last_error->message, qr/synonym_sets/, 'with the reason in last_error');
};

subtest 'the old synonyms and overrides on a v29 server' => sub {
    local $version = '29.0';
    is_deeply($ts->synonyms->delete('products', 'a'), { not_found => 1 },
              'a 404 there is still "not there"');
    my $r = eval { $ts->synonyms->get('products', 'a') };
    is($@->code, 404, 'a GET is a plain 404');
    unlike($@->message, qr/v30/, 'with no talk of v30');
};

subtest 'analytics, v30 shapes' => sub {
    my $an = $ts->analytics;
    is_deeply($an->delete_rule('gone'), { not_found => 1 }, 'a 400 "Rule not found" is not_found');

    $an->create_rules([ { name => 'a' }, { name => 'b' } ]);
    is("$seen{method} $seen{path}", 'POST /analytics/rules', 'create_rules');
    is(scalar @{ $seen{body} }, 2, 'an array of rules goes as an array');

    $an->rules(rule_tag => 'shop');
    is($seen{query}, 'rule_tag=shop', 'rules filters by rule_tag');
    $an->rules;
    is($seen{query}, '', 'and sends no empty "?" without it');

    $an->list_events('u1', 'clicks', 10);
    is($seen{query}, 'n=10&name=clicks&user_id=u1', 'list_events sends the three required parameters');

    $an->send_event({ name => 'clicks', event_type => 'click', data => { doc_id => '1' } });
    is($seen{body}{event_type}, 'click', 'send_event passes the v30 body unchanged');

    $an->flush;  is("$seen{method} $seen{path}", 'POST /analytics/flush', 'flush');
    $an->status; is("$seen{method} $seen{path}", 'GET /analytics/status', 'status');
};

subtest 'multi_search union' => sub {
    my $r = $ts->multi_search([ { collection => 'a', q => 'x' } ], { query_by => 'name' }, union => 1);
    is($seen{body}{union}, 1, 'union travels in the body');
    is($seen{query}, 'query_by=name', 'and not in the query string');
    ok(exists $r->{hits}, 'one merged result');

    $ts->multi_search([ { collection => 'a', q => 'x' } ]);
    ok(!exists $seen{body}{union}, 'no union unless asked');

    $ts->multi_search([ { collection => 'a', query_by => [qw(name brand)], prefix => \1, x => undef } ]);
    is_deeply($seen{body}{searches}[0], { collection => 'a', query_by => 'name,brand', prefix => 'true' },
              'each search in the body is normalised too');
};

subtest 'a search too long for a GET goes as a POST' => sub {
    my $filter = 'id:!=[' . join(',', 1 .. 1500) . ']';
    my $r = $ts->search('products', { q => '*', query_by => 'name', filter_by => $filter });
    is("$seen{method} $seen{path}", 'POST /multi_search', 'posted through multi_search');
    is($seen{body}{searches}[0]{collection}, 'products', 'with the collection inside the search');
    is($seen{body}{searches}[0]{filter_by}, $filter, 'and every parameter');
    is($r->{found}, 1, 'the single result comes back as a GET would return it');

    eval { $ts->search('products', { q => '*', query_by => 'bad', filter_by => $filter }) };
    isa_ok($@, 'Typesense::Client::Error', 'its error, inside a 200, is raised');
    is($@->code, 404, 'with its own code');

    $ts->search('products', { q => '*', query_by => 'name' });
    is("$seen{method} $seen{path}", 'GET /collections/products/documents/search', 'short ones stay GET');
};

subtest 'errors keep the query string out of the endpoint' => sub {
    local $version = '30.2';
    eval { $ts->request(GET => '/collections/c/synonyms?q=secret+search', legacy => 'synonym_sets') };
    is($@->endpoint, 'GET /collections/c/synonyms', 'no query string, no visitor words in logs');
};

subtest 'snapshot and the pass-through parameters' => sub {
    $ts->snapshot('/data/snap');
    is("$seen{method} $seen{path}", 'POST /operations/snapshot', 'snapshot');
    is($seen{query}, 'snapshot_path=%2Fdata%2Fsnap', 'with its path');

    $ts->documents->delete_by_filter('p', 'stock:=0', batch_size => 100, truncate => 'false');
    is($seen{query}, 'batch_size=100&filter_by=stock%3A%3D0&truncate=false', 'delete_by_filter parameters');
};

subtest 'the promise flavours' => sub {
    my ($got, $err);
    local $version = '30.2';
    $ts->synonyms->put_p('products', 'a', { synonyms => [qw(x y)] })
       ->then(sub { $got = 1 }, sub ($e) { $err = $e })->wait;
    like($err, qr/use ->synonym_sets/, 'legacy detection rejects with the explanation');

    my $filter = 'id:!=[' . join(',', 1 .. 1500) . ']';
    $ts->search_p('products', { q => '*', query_by => 'name', filter_by => $filter })
       ->then(sub ($r) { $got = $r })->wait;
    is($got->{found}, 1, 'search_p posts long searches too');

    $got = undef;
    $ts->analytics->delete_rule_p('gone')->then(sub ($r) { $got = $r })->wait;
    is_deeply($got, { not_found => 1 }, 'delete_rule_p: not_found');

    $got = undef;
    $ts->synonym_sets->delete_p('gone')->then(sub ($r) { $got = $r })->wait;
    is_deeply($got, { not_found => 1 }, 'synonym_sets->delete_p: not_found');
};

done_testing();
