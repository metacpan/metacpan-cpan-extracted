# Test origin: AI
use Test2::V0;
use lib 't/lib';

use JSON::PP();
use Test2::Harness::UI::Test qw/do_for_all_dbs db_config/;

# t/import.jsonl.bz2 is the yath log of a small run: a test with coverage and
# nested subtests, one that fails its first try and passes its retry, and one
# that sends a binary and fails both tries. t/import.json holds what the
# DBIx::Class importer of release 0.000150 wrote for it in each mode on
# PostgreSQL, as summarize() reports it.

my @MODES = qw/summary qvf qvfd qvfds complete/;
my @CLEAR = qw/coverage reporting binaries events job_fields jobs run_fields runs log_files test_files source_files source_subs coverage_manager/;

my $JSON   = JSON::PP->new->canonical;
my $EXPECT = do {
    open(my $fh, '<', 't/import.json') or die "Could not open t/import.json: $!";
    local $/;
    $JSON->decode(<$fh>);
};

do_for_all_dbs {
    my ($db) = @_;

    my $config = db_config($db);
    require Test2::Harness::UI::ORM;
    require Test2::Harness::UI::ORM::Table::User;
    require Test2::Harness::UI::Importer;
    Test2::Harness::UI::ORM->build_schema(credentials => {dsn => $config->dbi_dsn, user => $config->dbi_user, pass => $config->dbi_pass});

    my $orm     = $config->orm;
    my $user    = $orm->insert(users    => {username => 'root', Test2::Harness::UI::ORM::Table::User->password_fields('root')});
    my $project = $orm->insert(projects => {name     => 'p'});

    for my $mode (@MODES) {
        my $log = $orm->insert(log_files => {name => 'import.jsonl.bz2', local_file => 't/import.jsonl.bz2'});
        $orm->insert(
            runs => {
                user_id     => $user->field('user_id'),
                project_id  => $project->field('project_id'),
                log_file_id => $log->field('log_file_id'),
                mode        => $mode,
                buffer      => 'job',
                status      => 'pending',
            }
        );

        # How many events each job had when its row was written as finished.
        my %at_end;
        my $write_job = \&Test2::Harness::UI::RunProcessor::_write_job;
        no warnings 'redefine';
        local *Test2::Harness::UI::RunProcessor::_write_job = sub {
            my ($self, $job) = @_;
            $at_end{$job->{job_key}} = $orm->handle('events')->where({job_key => $job->{job_key}})->count if $job->{done};
            return $self->$write_job($job);
        };

        quietly(sub { Test2::Harness::UI::Importer->new(config => $config)->run(1) });

        is(summarize($config->connect, $mode), $EXPECT->{$mode}, "$mode: the import wrote what the DBIx::Class importer wrote");

        my %final = map { ($_ => $orm->handle('events')->where({job_key => $_})->count) } keys %at_end;
        ok(scalar(keys %at_end), "$mode: jobs were finished");
        is(\%at_end, \%final, "$mode: each job's events were all written before the job was finished");

        # Job ids are unique across runs, so each mode imports into empty tables.
        $orm->handle($_)->delete for @CLEAR;
    }
};

subtest job_time_changes => sub {
    require DateTime;
    require Test2::Harness::UI::RunProcessor;

    my $when = DateTime->from_epoch(epoch => 1704189600);
    my $job  = {fields => {start => $when, launch => $when}, changes => {}};
    Test2::Harness::UI::RunProcessor->_set_job_fields($job, start => $when, launch => $when->clone, ended => $when->clone);
    is([keys %{$job->{changes}}], ['ended'], "The same time, or an equal one, is not a change");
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

sub summarize {
    my ($dbh, $mode) = @_;

    my $bool = sub { "CASE WHEN $_[0] THEN 1 ELSE 0 END" };
    my $rows = sub {
        my ($sql) = @_;
        my $got = $dbh->selectall_arrayref($sql, {Slice => {}}, $mode);
        for my $row (@$got) {
            defined($_) and $_ = "$_" for values %$row;
            $row->{metadata} = $JSON->decode($row->{metadata}) if defined $row->{metadata};
        }
        return [sort { $JSON->encode($a) cmp $JSON->encode($b) } @$got];
    };

    my $job  = "COALESCE(tf.filename, j.name)";
    my $from = "FROM jobs j JOIN runs r ON r.run_id = j.run_id LEFT JOIN test_files tf ON tf.test_file_id = j.test_file_id";

    my %out = (
        run => $rows->("SELECT status, passed, failed, retried, " . $bool->('has_coverage') . " AS has_coverage, " . $bool->('duration IS NOT NULL') . " AS has_duration FROM runs WHERE mode = ?"),

        jobs => $rows->("SELECT $job AS job, j.job_try, j.status, " . $bool->('j.fail') . " AS fail, j.retry, j.pass_count, j.fail_count, " . $bool->('j.is_harness_out') . " AS is_harness_out, j.exit_code, " . join(', ' => map { $bool->("j.$_ IS NOT NULL") . " AS has_$_" } qw/start launch ended duration parameters stdout stderr/) . " $from WHERE r.mode = ?"),

        events => $rows->("SELECT $job AS job, j.job_try, COUNT(e.event_id) AS events, " . join(', ' => map { "SUM(" . $bool->($_->[1]) . ") AS $_->[0]" } ['subtests', 'e.is_subtest'], ['diags', 'e.is_diag'], ['harness', 'e.is_harness'], ['times', 'e.is_time'], ['with_binary', 'e.has_binary'], ['nested', 'e.nested > 0'], ['orphans', 'e.orphan IS NOT NULL'], ['with_facets', 'e.facets IS NOT NULL'], ['with_parent', 'e.parent_id IS NOT NULL'], ['with_stamp', 'e.stamp IS NOT NULL'], ['with_line', 'e.facets_line IS NOT NULL']) . " $from JOIN events e ON e.job_key = j.job_key WHERE r.mode = ? GROUP BY $job, j.job_try"),

        binaries => $rows->("SELECT $job AS job, j.job_try, b.filename, b.description, " . $bool->('b.is_image') . " AS is_image, LENGTH(b.data) AS bytes $from JOIN events e ON e.job_key = j.job_key JOIN binaries b ON b.event_id = e.event_id WHERE r.mode = ?"),

        run_fields => $rows->("SELECT f.name, f.details, f.raw, f.link, " . $bool->('f.data IS NOT NULL') . " AS has_data FROM run_fields f JOIN runs r ON r.run_id = f.run_id WHERE r.mode = ?"),

        job_fields => $rows->("SELECT $job AS job, j.job_try, f.name, f.details, " . $bool->('f.data IS NOT NULL') . " AS has_data $from JOIN job_fields f ON f.job_key = j.job_key WHERE r.mode = ?"),

        reporting => $rows->("SELECT tf.filename, rp.job_try, rp.subtest, rp.pass, rp.fail, rp.retry, rp.abort, " . join(', ' => map { $bool->($_->[1]) . " AS $_->[0]" } ['has_event', 'rp.event_id IS NOT NULL'], ['has_job', 'rp.job_key IS NOT NULL'], ['timed', 'rp.duration > 0'], ['run_ord_matches', 'rp.run_ord = r.run_ord']) . " FROM reporting rp JOIN runs r ON r.run_id = rp.run_id LEFT JOIN test_files tf ON tf.test_file_id = rp.test_file_id WHERE r.mode = ?"),

        coverage => $rows->("SELECT tf.filename AS test, sf.filename AS source, ss.subname, cm.package AS manager, " . $bool->('c.job_key IS NOT NULL') . " AS has_job, c.metadata FROM coverage c JOIN runs r ON r.run_id = c.run_id" . " JOIN test_files tf ON tf.test_file_id = c.test_file_id JOIN source_files sf ON sf.source_file_id = c.source_file_id JOIN source_subs ss ON ss.source_sub_id = c.source_sub_id" . " LEFT JOIN coverage_manager cm ON cm.coverage_manager_id = c.coverage_manager_id WHERE r.mode = ?"),
    );

    return \%out;
}
