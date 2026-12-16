# Test origin: AI
use Test2::V0;
use lib 't/lib';

# The importer sleeps a second after each poll that finds nothing. The tests do not wait.
BEGIN {
    *CORE::GLOBAL::sleep = sub { 0 }
}

use File::Temp qw/tempdir/;
use HTTP::Request::Common qw/POST/;
use IO::Compress::Gzip qw/gzip $GzipError/;
use Plack::Test;

use Test2::Harness::Util::JSON qw/encode_json/;
use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database/;

require Test2::Harness::UI::Importer;

subtest failed_polls => sub {
    my @results;
    my $mock     = mock 'Test2::Harness::UI::Importer' => (override => [_claim_run => sub { my $r = shift @results; die "no database\n" if $r; return undef }]);
    my $importer = Test2::Harness::UI::Importer->new(config => {});

    @results = ((1) x 29, 0, (1) x 29);
    my $warnings = warnings {
        ok(lives { $importer->run(scalar @results) }, "29 failed polls in a row are survived")
    };
    is(scalar(@$warnings), 58, "and each one warns");

    @results = (1) x 40;
    my $err;
    $warnings = warnings {
        $err = dies { $importer->run(40) }
    };
    like($err, qr/^Polling for a run failed 30 times in a row, giving up/, "The 30th failed poll in a row is fatal");
    is(scalar(@$warnings), 30, "after 30 warnings");
};

do_for_all_dbs {
    my ($db, $set) = @_;

    my $config = new_database($db, 'importer');
    my $orm    = $config->orm;

    require Test2::Harness::UI;
    require Test2::Harness::UI::ORM::Table::User;

    my $user    = $orm->insert(users    => {username => 'root', Test2::Harness::UI::ORM::Table::User->password_fields('root')});
    my $project = $orm->insert(projects => {name     => 'p'});

    subtest claimed_run => sub {
        my $log = $orm->insert(log_files => {name => 'import.jsonl.bz2', local_file => 't/import.jsonl.bz2'});
        my $run = $orm->insert(
            runs => {
                user_id     => $user->field('user_id'),
                project_id  => $project->field('project_id'),
                log_file_id => $log->field('log_file_id'),
                mode        => 'qvfd',
                status      => 'pending',
            }
        )->field('run_id');

        my $first  = Test2::Harness::UI::Importer->new(config => $config, worker_id => 'first');
        my $second = Test2::Harness::UI::Importer->new(config => $config, worker_id => 'second');

        # The second importer polls once the first has its processor, just before the import starts.
        my $stolen;
        my $mock = mock 'Test2::Harness::UI::RunProcessor' => (
            around => [
                start => sub {
                    my ($orig, $self, @args) = @_;
                    $stolen //= $second->_claim_run('second') // 0;
                    return $self->$orig(@args);
                },
            ],
        );

        quietly(sub { $first->run(1) });

        is($stolen, 0, "The second importer could not claim the run");
        my $row = $orm->find(runs => $run)->refresh;
        is($row->field('status'),    'complete', "The first importer imported it");
        is($row->field('worker_id'), 'first',    "and still holds it");
    };

    subtest duplicate_upload => sub {
        my $key  = $user->gen_api_key('k')->field('value');
        my $test = Plack::Test->create(Test2::Harness::UI->new(config => $config)->to_app);

        my $dir  = tempdir(CLEANUP => 1);
        my $file = "$dir/log.jsonl.gz";
        my $head = encode_json({facet_data => {harness_run => {run_id => '01234567-89ab-7def-8123-456789abcdef'}}}) . "\n";
        gzip(\$head => $file) or die $GzipError;

        my $upload = sub {
            my ($project) = @_;
            return $test->request(POST('/upload', Content_Type => 'form-data', Content => [action => 'Upload Log', json => 1, project => $project // 'p', api_key => $key, log_file => [$file]]));
        };

        is($upload->()->code, 200, "The first upload is queued");
        my ($runs, $logs, $projects) = map { $orm->handle($_)->count } qw/runs log_files projects/;

        my $res = $upload->('new-project');
        is($res->code, 409, "The same run again is a conflict");
        like($res->decoded_content, qr/run already exists/, "that says why");
        is([map { $orm->handle($_)->count } qw/runs log_files projects/],                        [$runs, $logs, $projects], "Nothing was written, not even the new project it names");
        is($orm->find(runs => '01234567-89ab-7def-8123-456789abcdef')->refresh->field('status'), 'pending',                 "The queued run is untouched");
    };
};

done_testing;

# The importer reports each run on STDOUT.
sub quietly {
    my ($code) = @_;

    open(my $stdout, '>&', \*STDOUT)    or die "Could not dup STDOUT: $!";
    open(STDOUT,     '>',  '/dev/null') or die "Could not redirect STDOUT: $!";
    my $ok  = eval { $code->(); 1 };
    my $err = $@;
    open(STDOUT, '>&', $stdout) or die "Could not restore STDOUT: $!";
    die $err unless $ok;
}
