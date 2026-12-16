# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBI;
use DateTime;

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database add_run run_snapshot table_counts/;
use Test2::Harness::UI::Sweeper;

my %EMPTY = map { ($_ => 0) } qw/runs run_fields jobs job_fields events binaries reporting coverage resource_batch resources sweeps/;

sub days_ago { DateTime->now(time_zone => 'UTC')->subtract(days => $_[0]) }

# Sweeps quietly, so the progress lines do not clutter the test output.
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

# The foreign keys that had no ON DELETE rule before the schema gave them one: [table, field, parent table, parent field].
my @OLD_FKS = (
    [qw/binaries event_id events event_id/],
    [qw/events job_key jobs job_key/],
    [qw/job_fields job_key jobs job_key/],
    [qw/reporting event_id events event_id/],
    [qw/resources resource_batch_id resource_batch resource_batch_id/],
    [qw/run_fields run_id runs run_id/],
    [qw/sweeps run_id runs run_id/],
);

# A new database with those foreign keys in their old form, as a database built from an older schema has them.
sub old_database {
    my ($db, $set, $name) = @_;

    my $config = new_database($db, $name);
    my $dbh    = $config->orm->connection->dbh;
    my $pg     = $set->{family} eq 'PostgreSQL';
    my $schema = $pg ? 'current_schema()' : 'DATABASE()';

    for my $fk (@OLD_FKS) {
        my ($table, $field, $parent, $parent_field) = @$fk;

        my ($constraint) = $dbh->selectrow_array(<<"        EOT", undef, $table, $field);
            SELECT tc.constraint_name
              FROM information_schema.table_constraints tc
              JOIN information_schema.key_column_usage kcu
                ON kcu.constraint_name = tc.constraint_name AND kcu.table_schema = tc.table_schema AND kcu.table_name = tc.table_name
             WHERE tc.constraint_type = 'FOREIGN KEY' AND tc.table_schema = $schema AND tc.table_name = ? AND kcu.column_name = ?
        EOT
        die "No foreign key on $table.$field" unless $constraint;

        $dbh->do("ALTER TABLE $table DROP " . ($pg ? 'CONSTRAINT' : 'FOREIGN KEY') . " " . $dbh->quote_identifier($constraint));
        $dbh->do("ALTER TABLE $table ADD FOREIGN KEY ($field) REFERENCES $parent ($parent_field)");
    }

    return $config;
}

do_for_all_dbs {
    my ($db, $set) = @_;

    subtest whole_runs => sub {
        my $config = new_database($db, 'sweep_whole');
        my $orm    = $config->orm;

        my $old    = add_run($orm, added => days_ago(60))->{run_id};
        my $pinned = add_run($orm, added => days_ago(60), pinned => 1)->{run_id};
        my $recent = add_run($orm, added => days_ago(2))->{run_id};

        my %logs = map {
            my $log = $orm->insert(log_files => {name => "$_.jsonl.bz2", data => 'log'})->field('log_file_id');
            $orm->handle('runs')->where({run_id => $_})->update({log_file_id => $log});
            ($_ => $log);
        } $old, $recent;

        my %kept   = map { ($_ => run_snapshot($orm, $_)) } $pinned, $recent;
        my $before = table_counts($orm);

        sweep($config);

        is(run_snapshot($orm, $old), undef, "The old run is gone");
        is(run_snapshot($orm, $_), $kept{$_}, "Run $_ was left alone") for $pinned, $recent;
        is([map { $_->field('log_file_id') } $orm->handle('log_files')->all], [$logs{$recent}], "The old run's log file is gone, the recent one's stays");

        # Every fixture run has the same rows.
        is(table_counts($orm), {map { ($_ => $before->{$_} * 2 / 3) } keys %$before}, "Every row of the old run went with it, and nothing else");

        ok(lives { $orm->handle('runs')->count }, "The ORM is still usable");
    };

    subtest cutoff => sub {
        my $config = new_database($db, 'sweep_cutoff');
        my $orm    = $config->orm;

        my $run = add_run($orm, added => days_ago(2))->{run_id};

        sweep($config, interval => '3 days');
        ok($orm->find(runs => $run), "A run newer than the interval stays");

        sweep($config, interval => '1 day');
        ok(!$orm->handle('runs')->where({run_id => $run})->count, "A run older than the interval is swept");
        is(table_counts($orm), \%EMPTY, "Every row of the run went with it");

        my $other = add_run($orm, added => days_ago(2))->{run_id};
        like(
            dies { sweep($config, interval => "1 day') OR 1=1; DROP TABLE runs; --") },
            qr/Invalid interval/,
            "An interval that is not a count and a unit croaks",
        );
        ok($orm->find(runs => $other), "and sweeps nothing");
    };

    subtest sessions => sub {
        my $config = new_database($db, 'sweep_sessions');
        my $orm    = $config->orm;

        my $session = sub {
            my ($created, @accessed) = @_;
            my $id = $orm->insert(sessions => {active => 1, created => days_ago($created)})->field('session_id');
            my $n  = 0;
            $orm->insert(session_hosts => {session_id => $id, created => days_ago($created), accessed => days_ago($_), address => '127.0.0.1', agent => 'agent ' . $n++}) for @accessed;
            return $id;
        };

        my $unused    = $session->(60, 60, 45);
        my $hostless  = $session->(60);
        my $used      = $session->(60, 60, 2);
        my $new       = $session->(2,  2);
        my $new_empty = $session->(2);

        sweep($config, coverage => 0);
        sweep($config, sweep_name => 'nightly', events => 0, jobs => 0, job_fields => 0);
        is($orm->handle('sessions')->count, 5, "Partial and named sweeps leave sessions alone");

        sweep($config);

        is([sort map { $_->field('session_id') } $orm->handle('sessions')->all],                       [sort $used, $new, $new_empty], "Sessions no host used within the interval are gone");
        is($orm->handle('session_hosts')->where({session_id => {-in => [$unused, $hostless]}})->count, 0,                              "with their hosts");
        is($orm->handle('session_hosts')->count,                                                       3,                              "The hosts of the kept sessions stay, old ones too");

        $session->(60);
        sweep($config, coverage => 0, sessions => 1);
        is($orm->handle('sessions')->count, 3, "A partial sweep deletes sessions when asked to");
    };

    subtest sessions_without_created => sub {
        my $config = new_database($db, 'sweep_no_created');

        # A MySQL database that never applied the upgrade SQL has no sessions.created. The column is dropped before
        # the ORM first connects, as it would be missing from the start.
        DBI->connect($config->dbi_dsn, $config->dbi_user, $config->dbi_pass, {RaiseError => 1, PrintError => 0})->do('ALTER TABLE sessions DROP COLUMN created');

        my $orm = $config->orm;
        my $old = add_run($orm, added => days_ago(60))->{run_id};
        my $id  = $orm->insert(sessions => {active => 1})->field('session_id');

        my $warnings = warnings { sweep($config); sweep($config) };
        is(scalar(@$warnings), 1, "Two sweeps warn once");
        like($warnings->[0], qr/Not sweeping sessions: the sessions table has no 'created' column/, "naming the missing column");

        ok(!$orm->handle('runs')->where({run_id => $old})->count, "The old run is still swept");
        ok($orm->find(sessions => $id),                           "and the session is left alone");
    };

    subtest keep_coverage => sub {
        my $config = new_database($db, 'sweep_coverage');
        my $orm    = $config->orm;

        my $ids = add_run($orm, added => days_ago(60));
        sweep($config, coverage => 0);

        ok($orm->find(runs => $ids->{run_id}), "The run stays with its coverage");
        is($orm->handle('coverage')->count, 2, "The coverage stays");
        ok($orm->find(jobs => $ids->{job_key}),                               "The job the coverage refers to stays");
        ok(!$orm->handle('jobs')->where({job_key => $ids->{log_key}})->count, "The other job is gone");

        is(
            table_counts($orm),
            {%EMPTY, runs => 1, jobs => 1, coverage => 2, reporting => 3},
            "Only the run, its reporting, its coverage, and the job coverage refers to remain",
        );
    };

    subtest keep_subtests => sub {
        my $config = new_database($db, 'sweep_subtests');
        my $orm    = $config->orm;

        my $ids = add_run($orm, added => days_ago(60));
        sweep($config, subtests => 0);

        is([map { $_->field('event_id') } $orm->handle('events')->all], [$ids->{events}->[0]], "Only the top-level subtest event stays");
        is($orm->handle('binaries')->count,                             1,                     "with its binary");
        is($orm->handle('jobs')->count,                                 2,                     "Jobs stay when events do");
        is($orm->handle('job_fields')->count,                           0,                     "Job fields are gone");
    };

    subtest sweep_name => sub {
        my $config = new_database($db, 'sweep_named');
        my $orm    = $config->orm;

        my $ids = add_run($orm, added => days_ago(60));

        sweep($config, sweep_name => 'nightly', events => 0, jobs => 0, job_fields => 0);
        is([map { $_->field('run_id') } $orm->handle('sweeps')->where({name => 'nightly'})->all], [$ids->{run_id}], "The kept run was recorded");

        my $out = sweep($config, sweep_name => 'nightly', events => 0, jobs => 0, job_fields => 0);
        unlike($out, qr/Run: /, "A sweep of the same name skips it");
    };

    subtest concurrency => sub {
        my $config = new_database($db, 'sweep_concurrent');
        my $orm    = $config->orm;

        my @old    = map { add_run($orm, added => days_ago(60))->{run_id} } 1 .. 3;
        my $recent = add_run($orm, added => days_ago(2))->{run_id};
        my $kept   = run_snapshot($orm, $recent);

        sweep($config, run_concurrency => 2, job_concurrency => 2);

        ok(!$orm->handle('runs')->where({run_id => {-in => \@old}})->count, "The old runs are gone");
        is(run_snapshot($orm, $recent), $kept, "The recent run was left alone");
        ok(lives { $orm->handle('runs')->count }, "The parent's ORM is still usable");
    };

    subtest failed_process => sub {
        my $config = new_database($db, 'sweep_failed');
        my $orm    = $config->orm;

        my @old = map { add_run($orm, added => days_ago(60))->{run_id} } 1 .. 2;

        no warnings 'redefine';
        local *Test2::Harness::UI::Sweeper::sweep_job = sub { die "boom\n" };

        # A failing process prints why to STDERR, kept out of the test output here. Not dies {}: it localizes $?, and a
        # forked child that exits inside that scope gets the restored $? as its exit status.
        open(my $orig, '>&', \*STDERR)    or die "Could not dup STDERR: $!";
        open(STDERR,   '>',  '/dev/null') or die "Could not redirect STDERR: $!";
        my $runs = eval { sweep($config, run_concurrency => 2); 1 } ? undef : $@;
        my $jobs = eval { sweep($config, job_concurrency => 2); 1 } ? undef : $@;
        open(STDERR, '>&', $orig) or die "Could not restore STDERR: $!";

        like($runs, qr/^Could not sweep run\(s\): /,                                                 "sweep() dies when a run process fails");
        like($runs, qr/\Q$_\E/,                                                                      "and names run $_") for @old;
        like($jobs, qr/^Could not sweep 2 of 2 job group\(s\) of run (?:\Q$old[0]\E|\Q$old[1]\E)$/m, "sweep() dies when a job process fails");
        is($orm->handle('runs')->count, 2, "Both runs are still there");
    };

    subtest partly_swept => sub {
        my $config = new_database($db, 'sweep_partly');
        my $orm    = $config->orm;

        my $ids = add_run($orm, added => days_ago(60));

        {
            my $mock = mock 'DBIx::QuickORM::Handle' => (
                around => [
                    delete => sub {
                        my ($orig, $self, @args) = @_;
                        die "boom\n" if $self->source->table eq 'jobs';
                        return $self->$orig(@args);
                    },
                ],
            );
            like(dies { sweep($config) }, qr/boom/, "The sweep fails at the jobs");
        }

        is($orm->handle('events')->count,     0, "The events were committed before the jobs were deleted");
        is($orm->handle('jobs')->count,       2, "The jobs, and their fields, are still there");
        is($orm->handle('job_fields')->count, 2, "with their fields");

        sweep($config);
        ok(!$orm->find(runs => $ids->{run_id}), "The next sweep finishes the run");
        is(table_counts($orm), \%EMPTY, "with every row");
    };

    subtest old_schema => sub {
        skip_all "SQLite databases are always built from the current schema" if $set->{family} eq 'SQLite';

        my $config = old_database($db, $set, 'sweep_old_whole');
        my $orm    = $config->orm;

        my $ids    = add_run($orm, added => days_ago(60));
        my $recent = add_run($orm, added => days_ago(2))->{run_id};
        my $kept   = run_snapshot($orm, $recent);
        $orm->insert(sweeps => {run_id => $ids->{run_id}, name => 'other'});

        ok(dies { $orm->handle('resource_batch')->where({run_id => $ids->{run_id}})->delete }, "The resources still refer to their batch");

        sweep($config);
        is(run_snapshot($orm, $ids->{run_id}), undef, "The old run is gone");
        is(run_snapshot($orm, $recent),        $kept, "The recent run was left alone");
        is($orm->handle('sweeps')->count, 0, "The old run's sweeps are gone");

        $config = old_database($db, $set, 'sweep_old_coverage');
        $orm    = $config->orm;
        $ids    = add_run($orm, added => days_ago(60));

        sweep($config, coverage => 0);
        is(
            table_counts($orm),
            {%EMPTY, runs => 1, jobs => 1, coverage => 2, reporting => 3},
            "Keeping coverage leaves the run, its reporting, its coverage, and the job coverage refers to",
        );
        is($orm->handle('reporting')->where({event_id => {'!=' => undef}})->count, 0, "Reporting rows no longer refer to the events");

        $config = old_database($db, $set, 'sweep_old_subtests');
        $orm    = $config->orm;
        $ids    = add_run($orm, added => days_ago(60));

        my ($st_id, $ch_id) = @{$ids->{events}};
        my $rep = $orm->handle('reporting')->where({event_id => $st_id})->first;
        $orm->insert(reporting => {(map { ($_ => $rep->field($_)) } qw/run_ord project_id run_id user_id job_key test_file_id job_try duration/), event_id => $ch_id, subtest => 'inner'});

        sweep($config, subtests => 0);
        is([map { $_->field('event_id') } $orm->handle('events')->all], [$st_id], "Only the top-level subtest event stays");
        is($orm->handle('binaries')->count,                             1,        "with its binary");
        is(
            {map { ($_->field('subtest') => $_->field('event_id')) } $orm->handle('reporting')->where({subtest => {'!=' => undef}})->all},
            {subtest => $st_id, inner => undef},
            "The reporting row of the nested subtest no longer refers to its event, and the top-level one still does",
        );
    };
};

done_testing;
