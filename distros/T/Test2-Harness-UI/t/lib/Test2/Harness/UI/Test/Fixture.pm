package Test2::Harness::UI::Test::Fixture;
use strict;
use warnings;

use Test2::Util::UUID qw/gen_uuid/;

use Importer Importer => 'import';
our @EXPORT_OK = qw/new_database config_for_dsn add_run run_snapshot table_counts/;

# Every table that holds rows of a run.
my @RUN_TABLES = qw/runs run_fields jobs job_fields events binaries reporting coverage resource_batch resources sweeps/;

sub new_database {
    my ($db, $name) = @_;

    $db->connect('quickdb')->do("CREATE DATABASE $name") unless $db->isa('DBIx::QuickDB::Driver::SQLite');

    return config_for_dsn($db->connect_string($name), $db->username // '', $db->password // '');
}

sub config_for_dsn {
    my ($dsn, $user, $pass) = @_;

    require Test2::Harness::UI::Config;
    require Test2::Harness::UI::ORM;

    Test2::Harness::UI::ORM->build_schema(credentials => {dsn => $dsn, user => $user // '', pass => $pass // ''});
    return Test2::Harness::UI::Config->new(dbi_dsn => $dsn, dbi_user => $user // '', dbi_pass => $pass // '');
}

# Adds a complete run with a row in every table that belongs to a run, including the rows earlier versions of the
# tools lost: a job with no test file, run-level reporting, and coverage without a manager or a job.
sub add_run {
    my ($orm, %params) = @_;

    my $user    = $orm->find_or_insert(users            => {username => $params{user} // 'root'}, by => ['username']);
    my $project = $orm->find_or_insert(projects         => {name => $params{project} // 'proj'},  by => ['name']);
    my $file    = $orm->find_or_insert(test_files       => {filename => 't/a.t'},                 by => ['filename']);
    my $sfile   = $orm->find_or_insert(source_files     => {filename => 'lib/A.pm'},              by => ['filename']);
    my $ssub    = $orm->find_or_insert(source_subs      => {subname => 'a_sub'},                  by => ['subname']);
    my $mgr     = $orm->find_or_insert(coverage_manager => {package => 'A::Manager'},             by => ['package']);
    my $host    = $orm->find_or_insert(hosts            => {hostname => 'host.example.com'},      by => ['hostname']);

    my $run_id = $params{run_id} // lc gen_uuid();
    $orm->insert(
        runs => {
            run_id       => $run_id,
            user_id      => $user->field('user_id'),
            project_id   => $project->field('project_id'),
            status       => $params{status} // 'complete',
            mode         => 'complete',
            added        => $params{added} // '2024-01-02 03:04:05',
            pinned       => $params{pinned} ? 1 : 0,
            has_coverage => 1,
            passed       => 2,
            failed       => 1,
            parameters   => {harness => {jobs => 2}, name => "run \x{263A}"},
        },
    );
    my $run_ord = $orm->find(runs => $run_id)->field('run_ord');

    $orm->insert(run_fields => {run_id => $run_id, name => 'rf', details => 'run field', data => {x => [1, 2]}});

    my $job_key = lc gen_uuid();
    my $log_key = lc gen_uuid();
    $orm->insert_many(
        jobs => [
            {job_key => $job_key, job_id => $params{job_id} // lc gen_uuid(), job_ord => 1, run_id => $run_id, test_file_id => $file->field('test_file_id'), status => 'complete', fail => 1, duration => 1.5,  launch => '2024-01-02 03:04:06'},
            {job_key => $log_key, job_id => lc gen_uuid(),                    job_ord => 0, run_id => $run_id, test_file_id => undef,                        status => 'complete', fail => 0, duration => 0.25, launch => '2024-01-02 03:04:05'},
        ],
    );

    $orm->insert(job_fields => {job_key => $job_key, name => 'jf', details => 'job field', data => {y => 1}});
    $orm->insert(job_fields => {job_key => $log_key, name => 'lf', details => 'log field'});

    my $st_id = lc gen_uuid();
    my $ch_id = lc gen_uuid();
    my $pl_id = lc gen_uuid();
    $orm->insert_many(
        events => [
            {event_id => $st_id, job_key => $job_key, event_ord => 1, is_subtest => 1, nested => 0, has_binary => 1, stamp => '2024-01-02 03:04:07', facets => {assert => {pass => 0, details => 'subtest'}}, parent_id => undef},
            {event_id => $ch_id, job_key => $job_key, event_ord => 2, is_subtest => 1, nested => 1, has_binary => 0, stamp => '2024-01-02 03:04:08', facets => {assert => {pass => 1, details => 'inner'}},   parent_id => $st_id},
            {event_id => $pl_id, job_key => $log_key, event_ord => 1, is_subtest => 0, nested => 0, has_binary => 1, stamp => '2024-01-02 03:04:09', facets => {info   => [{details => 'plain'}]}, parent_id => undef},
        ],
    );

    $orm->insert(binaries => {event_id => $st_id, filename => 'img.png',   data => "\x00\xff\x80binary\n", is_image => 1});
    $orm->insert(binaries => {event_id => $pl_id, filename => 'other.bin', data => "\x01\x02",             is_image => 0});

    my %rep = (run_id => $run_id, run_ord => $run_ord, project_id => $project->field('project_id'), user_id => $user->field('user_id'));
    $orm->insert_many(
        reporting => [
            {%rep, job_key => $job_key, test_file_id => $file->field('test_file_id'), event_id => $st_id, subtest => 'subtest', job_try => 0,     duration => 0.5, fail => 1, pass => 0},
            {%rep, job_key => $job_key, test_file_id => $file->field('test_file_id'), event_id => undef,  subtest => undef,     job_try => 0,     duration => 1.5, fail => 1, pass => 0},
            {%rep, job_key => undef,    test_file_id => undef,                        event_id => undef,  subtest => undef,     job_try => undef, duration => 2.5, fail => 1, pass => 0},
        ],
    );

    my %cov = (run_id => $run_id, test_file_id => $file->field('test_file_id'), source_file_id => $sfile->field('source_file_id'), source_sub_id => $ssub->field('source_sub_id'));
    $orm->insert_many(
        coverage => [
            {%cov, job_key => $job_key, coverage_manager_id => $mgr->field('coverage_manager_id'), metadata => ['a', 'b']},
            {%cov, job_key => undef,    coverage_manager_id => undef,                              metadata => undef},
        ],
    );

    my $batch = $orm->insert(resource_batch => {run_id => $run_id, host_id => $host->field('host_id'), stamp => '2024-01-02 03:04:05'});
    $orm->insert(resources => {resource_batch_id => $batch->field('resource_batch_id'), batch_ord => 1, module => 'A::Res', data => {z => 1}});

    return {run_id => $run_id, job_key => $job_key, log_key => $log_key, events => [$st_id, $ch_id, $pl_id]};
}

# Each table's rows of a run, keyed by primary key, with ids of users, projects, and files given as names, so the
# same run compares equal across databases of any kind.
sub run_snapshot {
    my ($orm, $run_id, %params) = @_;

    my $name = sub {
        my ($table, $field, $id) = @_;
        return undef unless defined $id;
        return $orm->find($table => $id)->field($field);
    };

    my $run  = $orm->find(runs => $run_id) or return undef;
    my @jobs = $orm->handle('jobs')->where({run_id => $run_id})->all;
    my @keys = map { $_->field('job_key') } @jobs;
    my @evts = @keys ? $orm->handle('events')->where({job_key => {-in => \@keys}})->all : ();
    my @eids = map { $_->field('event_id') } @evts;

    my %snap;
    $snap{runs}{$run_id} = {
        _value($run, qw/status mode added has_coverage passed failed parameters/),
        user    => $name->(users    => 'username', $run->field('user_id')),
        project => $name->(projects => 'name',     $run->field('project_id')),
    };
    $snap{run_fields}{$_->field('run_field_id')} = {_value($_, qw/run_id name details data/)}                                                                                         for $orm->handle('run_fields')->where({run_id => $run_id})->all;
    $snap{jobs}{$_->field('job_key')}            = {_value($_, qw/job_id job_ord status fail duration launch/), file => $name->(test_files => 'filename', $_->field('test_file_id'))} for @jobs;
    $snap{job_fields}{$_->field('job_field_id')} = {_value($_, qw/job_key name details data/)}                                                                                        for @keys ? $orm->handle('job_fields')->where({job_key => {-in => \@keys}})->all : ();
    $snap{events}{$_->field('event_id')}         = {_value($_, qw/job_key event_ord is_subtest nested has_binary stamp facets parent_id/)}                                            for @evts;
    $snap{binaries}{$_->field('binary_id')}      = {_value($_, qw/event_id filename is_image data/)}                                                                                  for @eids ? $orm->handle('binaries')->where({event_id => {-in => \@eids}})->all : ();
    $snap{reporting}{$_->field('reporting_id')}  = {
        _value($_, qw/job_key event_id subtest job_try duration fail/),
        run_ord_matches => ($_->field('run_ord') == $run->field('run_ord') ? 1 : 0),
        file            => $name->(test_files => 'filename', $_->field('test_file_id')),
        user            => $name->(users      => 'username', $_->field('user_id')),
    } for $orm->handle('reporting')->where({run_id => $run_id})->all;
    $snap{coverage}{$_->field('coverage_id')} = {
        _value($_, qw/job_key metadata/),
        file    => $name->(test_files       => 'filename', $_->field('test_file_id')),
        manager => $name->(coverage_manager => 'package',  $_->field('coverage_manager_id')),
    } for $orm->handle('coverage')->where({run_id => $run_id})->all;

    return \%snap;
}

sub _value {
    my ($row, @fields) = @_;

    my %out;
    for my $field (@fields) {
        my $v = $row->field($field);
        $v           = $v->datetime_ref->strftime('%F %T') if ref($v)     && eval { $v->can('datetime_ref') };
        $v           = 0 + $v                              if defined($v) && !ref($v) && $v =~ m/^-?\d+(?:\.\d+)?$/;
        $out{$field} = $v;
    }

    return %out;
}

# How many rows each table that holds run data has.
sub table_counts {
    my ($orm) = @_;
    return {map { ($_ => $orm->handle($_)->count) } @RUN_TABLES};
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Test::Fixture - Runs with every kind of row, for the maintenance tool tests.

=head1 DESCRIPTION

Internal to the test suite.

=cut
