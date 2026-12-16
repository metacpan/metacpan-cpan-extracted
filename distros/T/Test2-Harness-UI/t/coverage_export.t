# Test origin: AI
use Test2::V0;
use lib 't/lib';

use HTTP::Request::Common qw/GET POST/;
use POSIX ();
use Plack::Test;

use Test2::Harness::Util::JSON qw/encode_canon_json/;
use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database/;

# The saved coverage export: built by the importer or the first request, saved at the end of a build, served chunk
# by chunk with the same bytes as reading the coverage rows, and deleted with the coverage.

require Test2::Harness::UI;
require Test2::Harness::UI::Importer;
require Test2::Harness::UI::Sweeper;
require Test2::Harness::UI::ORM::Table::User;

do_for_all_dbs {
    my ($db, $set) = @_;

    my $config = new_database($db, 'coverage_export');
    my $orm    = $config->orm;

    my $user    = $orm->insert(users    => {username => 'root', Test2::Harness::UI::ORM::Table::User->password_fields('root')});
    my $project = $orm->insert(projects => {name     => 'proj'});

    my $app = Test2::Harness::UI->new(config => $config)->to_app;
    my ($get, $login) = client($app);
    $login->();

    my $chunks = sub {
        my ($run) = @_;
        return [map { $_->{chunk_ord} } $orm->handle('coverage_exports')->where({run_id => $run->field('run_id')})->order_by('chunk_ord')->fields(['run_id', 'chunk_ord'])->bare->all];
    };
    my $live = sub {
        my ($run) = @_;
        return join '' => map { encode_canon_json($_) . "\n" } $run->coverage_data;
    };
    my $drain = sub {
        my ($next) = @_;
        my $out = '';
        while (defined(my $text = $next->())) { $out .= $text }
        return $out;
    };

    ok($orm->has_coverage_exports, "The new schema has the table");

    subtest importer => sub {
        my $log = $orm->insert(log_files => {name => 'import.jsonl.bz2', local_file => 't/import.jsonl.bz2'});
        my $run = $orm->insert(runs => {user_id => $user->field('user_id'), project_id => $project->field('project_id'), log_file_id => $log->field('log_file_id'), mode => 'qvfd', status => 'pending'});
        quietly(sub { Test2::Harness::UI::Importer->new(config => $config)->run(1) });

        $run = $orm->handle('runs')->where({run_id => $run->field('run_id')})->one;
        is($run->field('status'), 'complete', "imported");
        ok($run->field('has_coverage'), "with coverage");
        is($chunks->($run), [1], "The importer saved the export");

        my $want = $live->($run);
        ok(length($want), "The run has coverage lines");
        is($get->('/coverage/proj')->content, $want, "The route sends the saved export, the same bytes as reading the rows");

        $orm->handle('coverage')->where({run_id => $run->field('run_id')})->delete;
        is($get->('/coverage/proj')->content, $want, "It comes from the export, not the rows");
    };

    subtest first_request => sub {
        my $run    = big_run($orm, $user, $project, 'first');
        my $run_id = $run->field('run_id');
        my $want   = $live->($run);
        ok(length($want) > 2 * 1024 * 1024, "The run's lines need more than two chunks");

        is($chunks->($run),                      [],    "No export yet");
        is($get->("/coverage/$run_id")->content, $want, "The first request sends the lines");
        my $saved = $chunks->($run);
        is($saved, [1 .. scalar(@$saved)], "and saves them in numbered chunks");
        ok(@$saved > 2, "more than two of about 1 MB");

        $orm->handle('coverage')->where({run_id => $run_id})->delete;
        is($get->("/coverage/$run_id")->content, $want, "Later requests send the saved chunks, the same bytes");

        my $running = big_run($orm, $user, $project, 'running', status => 'running', small => 1);
        is($get->('/coverage/' . $running->field('run_id'))->content, $live->($running), "A running run's coverage is sent");
        is($chunks->($running),                                       [],                "and not saved");
    };

    subtest concurrent_builds => sub {
        my $run  = big_run($orm, $user, $project, 'concurrent');
        my $want = $live->($run);

        my $first  = $run->coverage_jsonl;
        my $second = $run->coverage_jsonl;

        my ($got_a, $got_b, $done_a, $done_b) = ('', '', 0, 0);
        my $warnings = warnings {
            until ($done_a && $done_b) {
                unless ($done_a) { my $t = $first->();  defined($t) ? ($got_a .= $t) : ($done_a = 1) }
                unless ($done_b) { my $t = $second->(); defined($t) ? ($got_b .= $t) : ($done_b = 1) }
            }
        };

        is($got_a, $want, "The build that saves sends the whole coverage");
        my $saved = $chunks->($run);
        ok(@$saved > 2, "and saved it");
        is($got_b,                         $want, "The build that lost the race sends the whole coverage too");
        is($warnings,                      [],    "and drops its chunks quietly");
        is($drain->($run->coverage_jsonl), $want, "The saved export is served");
    };

    subtest delete_route => sub {
        my $run    = big_run($orm, $user, $project, 'delete_route', small => 1);
        my $run_id = $run->field('run_id');

        $run->build_coverage_export;
        ok(scalar(@{$chunks->($run)}), "A run with a saved export");
        is($get->("/coverage/$run_id/delete")->code, 200, "Coverage deleted");
        is($chunks->($run),                          [],  "The saved export is deleted with it");
    };

    subtest delete_during_build => sub {
        # A build is under way when the coverage is deleted. It saves nothing.
        my $run    = big_run($orm, $user, $project, 'deleted');
        my $run_id = $run->field('run_id');

        my $next = $run->coverage_jsonl;
        $next->() for 1 .. 5;
        is($get->("/coverage/$run_id/delete")->code, 200, "Coverage deleted during a build");
        $drain->($next);
        is($chunks->($run),                      [], "The build saves nothing");
        is($get->("/coverage/$run_id")->content, '', "Nothing is sent");

        # The delete dies once it has cleared has_coverage. The saved export is no longer sent, nor saved again.
        $run    = big_run($orm, $user, $project, 'crashed', small => 1);
        $run_id = $run->field('run_id');
        $run->build_coverage_export;
        ok(scalar(@{$chunks->($run)}), "A run with an export");
        $orm->handle('runs')->where({run_id => $run_id})->update({has_coverage => 0});
        $run = $orm->handle('runs')->where({run_id => $run_id})->one;
        $orm->handle('coverage')->where({run_id => $run_id})->delete;
        is($drain->($run->coverage_jsonl), '', "A run without has_coverage is sent from its rows, not the export");
        $orm->handle('coverage_exports')->where({run_id => $run_id})->delete;
        $drain->($run->coverage_jsonl);
        is($chunks->($run), [], "and nothing is saved for it");
    };

    subtest sweeper => sub {
        my $run = big_run($orm, $user, $project, 'old', added => '2024-01-02 03:04:05', small => 1);
        $run->build_coverage_export;
        ok(scalar(@{$chunks->($run)}), "An old run with an export");

        sweep($config, runs => 0);
        is($chunks->($run), [], "A sweep that keeps the run deletes the export with the coverage");
        ok(!$orm->handle('runs')->where({run_id => $run->field('run_id')})->one->field('has_coverage'), "and clears has_coverage");

        my $full = big_run($orm, $user, $project, 'old_full', added => '2024-01-02 03:04:05', small => 1);
        $full->build_coverage_export;
        sweep($config);
        is($orm->handle('runs')->where({run_id => $full->field('run_id')})->count, 0,  "A full sweep deletes the run");
        is($chunks->($full),                                                       [], "and the export");
    };

    subtest without_the_table => sub {
        # A database built by an older release. It is built in a child, since the ORM keeps its scan of a database
        # for the life of the process.
        my $pid = fork // die "Could not fork: $!";
        unless ($pid) {
            my $ok = eval { new_database($db, 'coverage_no_export')->orm->connection->dbh->do('DROP TABLE coverage_exports'); 1 };
            warn $@ unless $ok;
            POSIX::_exit($ok ? 0 : 1);
        }
        waitpid($pid, 0);
        is($?, 0, "Built a database without the table");

        my $old     = Test2::Harness::UI::Config->new(dbi_dsn => $db->connect_string('coverage_no_export'), dbi_user => $db->username // '', dbi_pass => $db->password // '');
        my $old_orm = $old->orm;
        ok(!$old_orm->has_coverage_exports, "The table is missing");

        my $u   = $old_orm->insert(users    => {username => 'root', Test2::Harness::UI::ORM::Table::User->password_fields('root')});
        my $p   = $old_orm->insert(projects => {name     => 'proj'});
        my $run = big_run($old_orm, $u, $p, 'old_db', small => 1);

        my ($old_get, $old_login) = client(Test2::Harness::UI->new(config => $old)->to_app);
        is($old_get->('/coverage/' . $run->field('run_id'))->content, $live->($run), "The coverage is sent from the rows");

        $old_login->();
        is($old_get->('/coverage/' . $run->field('run_id') . '/delete')->code, 200, "The coverage can be deleted");
        is($old_get->('/run/' . $run->field('run_id') . '/delete')->code,      200, "So can the run");

        my $swept = big_run($old_orm, $u, $p, 'old_db_sweep', added => '2024-01-02 03:04:05', small => 1);
        ok(lives { sweep($old) }, "The sweeper works");
        is($old_orm->handle('runs')->where({run_id => $swept->field('run_id')})->count, 0, "and deletes the run");
    };
};

done_testing;

# A complete run whose coverage lines are over 2 MB, or 25 short lines with small => 1.
sub big_run {
    my ($orm, $user, $project, $name, %fields) = @_;
    $name //= 'big';
    my $subs = delete($fields{small}) ? 1 : 20;

    my $run = $orm->insert(runs => {user_id => $user->field('user_id'), project_id => $project->field('project_id'), status => 'complete', has_coverage => 1, %fields});

    my $source = $orm->find_or_insert(source_files     => {filename => 'lib/Big.pm'}, by => ['filename'])->field('source_file_id');
    my $mgr    = $orm->find_or_insert(coverage_manager => {package  => 'Manager'},    by => ['package'])->field('coverage_manager_id');
    my @subs   = map { $orm->find_or_insert(source_subs => {subname => "sub$_"}, by => ['subname'])->field('source_sub_id') } 1 .. $subs;

    for my $t (1 .. 25) {
        my $test = $orm->find_or_insert(test_files => {filename => "t/$name/$t.t"}, by => ['filename'])->field('test_file_id');
        $orm->insert_many(
            coverage => [
                map { {
                    run_id              => $run->field('run_id'),
                    test_file_id        => $test,
                    source_file_id      => $source,
                    source_sub_id       => $subs[$_],
                    coverage_manager_id => $mgr,
                    metadata            => [{subtest => "subtest $_ of test $t " . ('x' x 4600)}],
                } } 0 .. $#subs
            ],
        );
    }

    return $orm->handle('runs')->where({run_id => $run->field('run_id')})->one;
}

# Returns a GET function and a login function for the app, which share a session cookie.
sub client {
    my ($app) = @_;

    my $test = Plack::Test->create($app);
    my $cookie;
    my $req = sub {
        my ($req) = @_;
        $req->header(Cookie => "id=$cookie") if $cookie;
        my $res = $test->request($req);
        $cookie = $1 if ($res->header('Set-Cookie') // '') =~ m/\bid=([^;]+)/;
        return $res;
    };

    return (
        sub { $req->(GET($_[0])) },
        sub { $req->(POST('/user', [action => 'login', username => 'root', password => 'root'])) },
    );
}

sub sweep {
    my ($config, %params) = @_;
    my $out = '';
    open(my $fh, '>', \$out) or die "Could not open a string handle: $!";
    my $old = select($fh);
    my $ok  = eval { Test2::Harness::UI::Sweeper->new(config => $config, interval => '30 days')->sweep(%params); 1 };
    my $err = $@;
    select($old);
    die $err unless $ok;
    return $out;
}

# The importer prints a line per run.
sub quietly {
    my ($code) = @_;

    open(my $stdout, '>&', \*STDOUT)    or die "Could not dup STDOUT: $!";
    open(STDOUT,     '>',  '/dev/null') or die "Could not redirect STDOUT: $!";
    my $ok  = eval { $code->(); 1 };
    my $err = $@;
    open(STDOUT, '>&', $stdout) or die "Could not restore STDOUT: $!";
    die $err unless $ok;
}
