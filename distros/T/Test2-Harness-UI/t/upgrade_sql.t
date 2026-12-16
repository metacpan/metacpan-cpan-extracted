# Test origin: AI
use Test2::V0;
use lib 't/lib';

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database/;

# The upgrade SQL under share/schema/changes/ brings a database built by an older release up to the new schema.

sub index_names {
    my ($dbh, $set, $table) = @_;

    my $sql =
        $set->{family} eq 'PostgreSQL'
        ? 'SELECT indexname FROM pg_indexes WHERE schemaname = current_schema() AND tablename = ?'
        : 'SELECT DISTINCT index_name FROM information_schema.statistics WHERE table_schema = DATABASE() AND table_name = ?';

    return [sort @{$dbh->selectcol_arrayref($sql, undef, $table)}];
}

do_for_all_dbs {
    my ($db, $set) = @_;

    skip_all "No upgrade SQL for SQLite" if $set->{family} eq 'SQLite';

    my $file = $set->{family} eq 'PostgreSQL' ? 'PostgreSQL.sql' : 'MySQL.sql';

    subtest report_indexes => sub {
        my $config = new_database($db, 'report_indexes');
        my $dbh    = $config->connect;
        my $pg     = $set->{family} eq 'PostgreSQL';

        my %new  = (runs => [qw/run_project_added run_project_user_ord/], jobs => ['job_run_duration']);
        my %want = map { ($_ => index_names($dbh, $set, $_)) } keys %new;

        # As an older release built them: job_runs, and none of the new indexes.
        $dbh->do('CREATE INDEX job_runs ON jobs(run_id)');
        for my $table (sort keys %new) {
            $dbh->do($pg ? "DROP INDEX $_" : "DROP INDEX $_ ON $table") for @{$new{$table}};
        }

        $db->load_sql(report_indexes => "share/schema/changes/report_indexes/$file");

        is(index_names($dbh, $set, $_), [sort @{$want{$_}}, $_ eq 'jobs' ? 'job_runs' : ()], "$_ has the new indexes") for sort keys %new;
    };

    subtest drop_unused_indexes => sub {
        my $config = new_database($db, 'drop_unused_indexes');
        my $dbh    = $config->connect;

        my %old = (
            runs          => {run_projects          => 'project_id', run_user    => 'user_id'},
            reporting     => {reporting_run         => 'run_id',     reporting_d => 'project_id, test_file_id, subtest, user_id', reporting_e => 'project_id, test_file_id, subtest, user_id, run_ord'},
            sweeps        => {sweep_runs            => 'run_id'},
            session_hosts => {session_hosts_session => 'session_id'},
            events        => {event_trace           => 'trace_id', is_subtest => 'is_subtest', event_job => 'job_key'},
            jobs          => {job_fail              => 'fail'},
        );
        my %want = map { ($_ => index_names($dbh, $set, $_)) } keys %old;

        # As an older release built them.
        for my $table (sort keys %old) {
            $dbh->do("CREATE INDEX $_ ON $table($old{$table}->{$_})") for sort keys %{$old{$table}};
        }

        $db->load_sql(drop_unused_indexes => "share/schema/changes/drop_unused_indexes/$file");

        is(index_names($dbh, $set, $_), $want{$_}, "$_ has only the indexes new databases have") for sort keys %old;
    };

    subtest column_defaults => sub {
        skip_all "PostgreSQL schemas always had these defaults" if $set->{family} eq 'PostgreSQL';

        my $config = new_database($db, 'column_defaults');
        my $dbh    = $config->connect;
        my @cols   = ([users => 'role'], [api_keys => 'status'], [runs => 'status'], [runs => 'mode'], [jobs => 'status']);

        my $defaults = sub {
            return [map { scalar $dbh->selectrow_array('SELECT column_default FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = ? AND column_name = ?', undef, @$_) } @cols];
        };

        my $want = $defaults->();
        $dbh->do("ALTER TABLE $_->[0] ALTER COLUMN $_->[1] DROP DEFAULT") for @cols;
        is($defaults->(), [(undef) x @cols], "As an older release built them, the columns have no default");

        $db->load_sql(column_defaults => "share/schema/changes/column_defaults/MySQL.sql");
        is($defaults->(), $want, "After the upgrade SQL, the columns have the defaults that new databases have");
    };
};

done_testing;
