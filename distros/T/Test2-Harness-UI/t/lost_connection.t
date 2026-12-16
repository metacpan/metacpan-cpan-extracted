# Test origin: AI
use Test2::V0;
use lib 't/lib';

use IO::Uncompress::Bunzip2 qw/$Bunzip2Error/;
use Time::HiRes ();
use Test2::Harness::Util::JSON qw/decode_json/;

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database table_counts/;

# The importer and the run processor carry on when the database drops their connection, and write the same rows
# as an import that kept its connection.

my %FAMILY = (
    PostgreSQL => {
        id   => 'SELECT pg_backend_pid()',
        kill => 'SELECT pg_terminate_backend(?)',
        live => 'SELECT COUNT(*) FROM pg_stat_activity WHERE pid = ?',
    },
    MySQL => {
        id   => 'SELECT CONNECTION_ID()',
        kill => 'KILL ?',
        live => 'SELECT COUNT(*) FROM information_schema.processlist WHERE id = ?',
    },
);
$FAMILY{MariaDB} = $FAMILY{MySQL};

do_for_all_dbs {
    my ($db, $set) = @_;
    my $sql = $FAMILY{$set->{family}} or skip_all "$set->{family} connections cannot be dropped from outside";

    require Test2::Harness::UI::Importer;
    require Test2::Harness::UI::RunProcessor;

    # Drops the config's connection, and waits until the server has ended the session.
    my $admin = $db->connect('quickdb');
    my $drop  = sub {
        my ($config) = @_;
        my ($id)     = $config->connect->selectrow_array($sql->{id});
        $admin->do($sql->{kill}, undef, $id);
        for (1 .. 100) {
            return unless $admin->selectrow_array($sql->{live}, undef, $id);
            Time::HiRes::sleep(0.05);
        }
        die "Session $id did not end";
    };

    my $clean = new_database($db, 'clean');
    my $run   = add_pending_run($clean);
    quietly(sub { Test2::Harness::UI::Importer->new(config => $clean)->run(1) });
    is($clean->orm->find(runs => $run)->field('status'), 'complete', "The import that kept its connection completed");
    my $expect = table_counts($clean->orm);

    subtest importer => sub {
        my $config   = new_database($db, 'importer');
        my $run      = add_pending_run($config);
        my $importer = Test2::Harness::UI::Importer->new(config => $config);

        $drop->($config);
        my $warnings = warnings {
            quietly(sub { $importer->run(2) })
        };
        like($warnings, [qr/^Polling for a run failed/], "The failed poll is reported");
        is($config->orm->find(runs => $run)->field('status'), 'complete', "The next poll connected again and imported the run");
        is(table_counts($config->orm),                        $expect,    "The same rows as the import that kept its connection");
    };

    subtest run_processor => sub {
        my $config = new_database($db, 'processor');
        my $run    = add_pending_run($config);

        my $processor = Test2::Harness::UI::RunProcessor->new(run => $config->orm->find(runs => $run), config => $config);
        $processor->start;

        my $fh    = IO::Uncompress::Bunzip2->new('t/import.jsonl.bz2') or die "Could not open t/import.jsonl.bz2: $Bunzip2Error";
        my @lines = grep { !m/^null$/ims } <$fh>;
        my $half  = int(@lines / 2);
        my $ln    = 0;
        my $feed  = sub { $processor->process_event(decode_json($_), undef, line => ++$ln) for @_ };

        $feed->(@lines[0 .. $half - 1]);
        $drop->($config);
        $feed->(@lines[$half .. $#lines]);
        my $status = $processor->finish;

        ok(!$status->{errors}, "The run finished without errors") or diag(@{$status->{errors}});
        is(table_counts($config->orm), $expect, "The same rows as the import that kept its connection");
    };
};

done_testing;

sub add_pending_run {
    my ($config) = @_;

    require Test2::Harness::UI::ORM::Table::User;

    my $orm     = $config->orm;
    my $user    = $orm->insert(users     => {username => 'root', Test2::Harness::UI::ORM::Table::User->password_fields('root')});
    my $project = $orm->insert(projects  => {name     => 'p'});
    my $log     = $orm->insert(log_files => {name     => 'import.jsonl.bz2', local_file => 't/import.jsonl.bz2'});

    my $run = $orm->insert(
        runs => {
            user_id     => $user->field('user_id'),
            project_id  => $project->field('project_id'),
            log_file_id => $log->field('log_file_id'),
            mode        => 'complete',
            buffer      => 'job',
            status      => 'pending',
        }
    );

    return $run->field('run_id');
}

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
