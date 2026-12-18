package Test2::Harness::UI::Sweeper;
use strict;
use warnings;

use Carp qw/croak/;
use DateTime;
use Time::HiRes qw/time/;
use POSIX qw/ceil/;
use List::Util qw/min max/;
use DBIx::QuickORM::Value qw/sql/;

our $VERSION = '0.001001';

use Object::HashBase qw{
    <config
    <interval
};

# The most jobs, or other ids, one statement names.
use constant JOB_GROUP => 1000;

# Set once the sweeper has warned that sessions.created is missing.
my $WARNED_NO_CREATED;

my @TABLES = qw{
    api_keys coverage coverage_manager email email_verification_codes events
    job_fields jobs log_files permissions primary_email projects run_fields
    runs session_hosts sessions source_files source_subs test_files users
};

sub sweep {
    my $self   = shift;
    my %params = @_;

    $params{runs}            //= 1;
    $params{jobs}            //= 1;
    $params{coverage}        //= 1;
    $params{events}          //= 1;
    $params{resources}       //= 1;
    $params{subtests}        //= 1;
    $params{run_fields}      //= 1;
    $params{job_fields}      //= 1;
    $params{run_concurrency} //= $ENV{YATHUI_SWEEPER_RUN_CONCURRENCY} // 1;
    $params{job_concurrency} //= $ENV{YATHUI_SWEEPER_JOB_CONCURRENCY} // 1;
    $params{sweep_name}      //= $ENV{YATHUI_SWEEPER_NAME};

    # Only a full sweep deletes sessions, unless asked. A partial or named sweep may run with a short interval.
    $params{sessions} //= !$params{sweep_name} && !grep { !$params{$_} } qw/runs jobs coverage events resources subtests run_fields job_fields/;

    # Cannot remove jobs if we keep events
    $params{jobs} = 0 unless $params{events} && $params{subtests} && $params{job_fields};

    # Cannot delete runs if we save jobs or coverage
    $params{runs} = 0 unless $params{jobs} && $params{coverage} && $params{run_fields} && $params{resources};

    my $orm    = $self->config->orm;
    my $cutoff = $self->_cutoff($params{interval} || $self->{+INTERVAL});

    my $runs = $orm->handle('runs')->where({pinned => 0, added => {'<' => $cutoff}});
    $runs = $runs->and(sql('run_id NOT IN (SELECT run_id FROM sweeps WHERE name = ?)', $params{sweep_name})) if $params{sweep_name};

    print "Finding runs ...\n";
    my @run_ids = map { $_->field('run_id') } $runs->fields(['run_id'])->all;

    my $counter = 0;
    if ($params{run_concurrency} <= 1) {
        $self->sweep_run($_, %params, id => $counter++) for @run_ids;
    }
    else {
        require Parallel::Runner;
        my $runner = Parallel::Runner->new($params{run_concurrency});

        my @procs;
        for my $run_id (@run_ids) {
            my $id = $counter++;
            push @procs => [$run_id, $runner->run(sub { $self->sweep_run($run_id, %params, id => $id) })];
        }

        $runner->finish;

        my @failed = map { $_->[0] } grep { $_->[1]->unix_exit } @procs;
        die "Could not sweep run(s): @failed\n" if @failed;
    }

    $self->_sweep_sessions($cutoff) if $params{sessions};

    $orm->connection->dbh->do('ANALYZE TABLE ' . join ', ' => @TABLES)
        if $orm->connection->dialect->isa('DBIx::QuickORM::Dialect::MySQL');
}

sub sweep_run {
    my $self = shift;
    my ($run_id, %params) = @_;

    local $0 = "$0 - $params{id}: $run_id";

    my $orm   = $self->config->orm;
    my $start = time;

    # Coverage can refer to a job, so it is deleted before the jobs. has_coverage is cleared first, and from then on no
    # request sends an export of this coverage. A build already past its has_coverage check may still save its chunks,
    # which no later request sends.
    if ($params{coverage}) {
        $orm->handle('runs')->where({run_id => $run_id})->update({has_coverage => 0});
        $orm->handle('coverage')->where({run_id => $run_id})->delete;
        $orm->handle('coverage_exports')->where({run_id => $run_id})->delete if $orm->has_coverage_exports;
    }

    my @job_keys = map { $_->field('job_key') } $orm->handle('jobs')->where({run_id => $run_id})->fields(['job_key'])->all;
    my $jobs     = @job_keys;

    # Each group of jobs takes one statement per table. With job_concurrency above 1 the groups are spread over
    # that many processes.
    my $size = min(JOB_GROUP, ceil(@job_keys / max(1, $params{job_concurrency})));
    my @groups;
    push @groups => [splice(@job_keys, 0, $size)] while @job_keys;

    if ($params{job_concurrency} <= 1) {
        $self->sweep_job($run_id, $_, %params) for @groups;
    }
    else {
        require Parallel::Runner;
        my $runner = Parallel::Runner->new($params{job_concurrency});
        my @procs  = map {
            my $group = $_;
            $runner->run(sub { $self->sweep_job($run_id, $group, %params) });
        } @groups;
        $runner->finish;

        my $failed = grep { $_->unix_exit } @procs;
        die "Could not sweep $failed of " . @procs . " job group(s) of run $run_id\n" if $failed;
    }

    $orm->handle('run_fields')->where({run_id => $run_id})->delete if $params{run_fields};

    # Databases built before the schema had ON DELETE rules need child rows deleted first, here and in sweep_job().
    if ($params{resources}) {
        my $batches = $orm->handle('resource_batch')->where({run_id => $run_id});
        $self->_delete_in('resources', resource_batch_id => [map { $_->field('resource_batch_id') } $batches->fields(['resource_batch_id'])->all]);
        $batches->delete;
    }

    if ($params{runs}) {
        my $run = $orm->handle('runs')->where({run_id => $run_id});
        my ($log_file_id) = map { $_->field('log_file_id') } $run->fields(['log_file_id'])->all;

        $orm->txn(sub {
            $orm->handle('reporting')->where({run_id => $run_id})->delete;
            $orm->handle('sweeps')->where({run_id => $run_id})->delete;
            $run->delete;
            $orm->handle('log_files')->where({log_file_id => $log_file_id})->delete if $log_file_id;
        });
    }
    elsif (my $sweep_name = $params{sweep_name}) {
        $orm->find_or_insert(sweeps => {name => $sweep_name, run_id => $run_id}, by => [qw/run_id name/]);
    }

    print "[$$] ($params{id}) Run: $run_id took " . sprintf("%0.4f", time - $start) . " seconds to sweep $jobs job(s).\n";
}

sub sweep_job {
    my $self = shift;
    my ($run_id, $job_keys, %params) = @_;
    $job_keys = [$job_keys] unless ref $job_keys;

    local $0 = "$0 > " . @$job_keys . " job(s)";

    my $orm   = $self->config->orm;
    my $start = time;
    my $where = {job_key => {-in => $job_keys}};

    # The events are committed before the jobs are deleted. In one transaction the foreign key check on the jobs
    # delete walks every event deleted before it, which is slow on MySQL.
    if ($params{events}) {
        my $events    = $orm->handle('events')->where($where);
        my $reporting = $orm->handle('reporting')->where({%$where, event_id => {'!=' => undef}});
        my $binaries  = $orm->handle('binaries')->join('events')->where({'events.job_key' => {-in => $job_keys}});

        unless ($params{subtests}) {
            $events    = $events->and({-not => {is_subtest => 1, nested => 0}});
            $binaries  = $binaries->and({-not => {'events.is_subtest' => 1, 'events.nested' => 0}});
            $reporting = $reporting->and(sql('NOT EXISTS (SELECT 1 FROM events WHERE events.event_id = reporting.event_id AND events.is_subtest AND events.nested = 0)'));
        }

        # Delete the binaries, and clear event_id on the reporting rows, before deleting the events.
        my @binary_ids = map { $_->row('binaries')->field('binary_id') } $binaries->fields(['binaries.binary_id'])->all;

        $orm->txn(sub {
            $self->_delete_in('binaries', binary_id => \@binary_ids);
            $reporting->update({event_id => undef});
            $events->delete;
        });
    }

    $orm->txn(sub {
        $orm->handle('job_fields')->where($where)->delete if $params{job_fields};

        if ($params{jobs}) {
            my $reporting = $orm->handle('reporting')->where($where);
            my $jobs      = $orm->handle('jobs')->where($where);

            # Coverage the sweep keeps still refers to its job, so that job stays.
            unless ($params{coverage}) {
                $reporting = $reporting->and(sql('NOT EXISTS (SELECT 1 FROM coverage WHERE coverage.job_key = reporting.job_key)'));
                $jobs      = $jobs->and(sql('NOT EXISTS (SELECT 1 FROM coverage WHERE coverage.job_key = jobs.job_key)'));
            }

            $reporting->delete;
            $jobs->delete;
        }
    });

    return unless (time - $start) > 1;
    print "[$$] ($params{id}) Run: $run_id " . @$job_keys . " job(s) took " . sprintf("%0.4f", time - $start) . " seconds\n";
}

# Deletes the rows of $table whose $field is one of @$ids, JOB_GROUP ids to a statement.
sub _delete_in {
    my $self = shift;
    my ($table, $field, $ids) = @_;

    my $orm = $self->config->orm;
    my @ids = @$ids;
    while (my @group = splice(@ids, 0, JOB_GROUP)) {
        $orm->handle($table)->where({$field => {-in => \@group}})->delete;
    }
}

# Deletes the sessions, with their hosts, that no host used since the cutoff.
sub _sweep_sessions {
    my $self = shift;
    my ($cutoff) = @_;

    my $orm = $self->config->orm;

    # A MySQL database that never applied share/schema/changes/MySQL.sql has no sessions.created.
    unless ($orm->db_map->field(sessions => 'created')) {
        warn "Not sweeping sessions: the sessions table has no 'created' column. Apply the upgrade SQL schema/changes/MySQL.sql (see Test2::Harness::UI::Manual::Upgrading).\n"
            unless $WARNED_NO_CREATED++;
        return;
    }

    print "Sweeping sessions ...\n";

    my $last;
    while (1) {
        my %where = (created => {'<' => $cutoff});
        $where{session_id} = {'>' => $last} if defined $last;

        my @ids = map { $_->field('session_id') } $orm->handle('sessions')->where(\%where)->order_by('session_id')->limit(JOB_GROUP)->fields(['session_id'])->all;
        last unless @ids;
        $last = $ids[-1];

        my %used = map  { ($_->field('session_id') => 1) } $orm->handle('session_hosts')->where({session_id => {-in => \@ids}, accessed => {'>=' => $cutoff}})->fields(['session_id'])->all;
        my @old  = grep { !$used{$_} } @ids or next;

        $orm->txn(sub {
            $orm->handle('session_hosts')->where({session_id => {-in => \@old}})->delete;
            $orm->handle('sessions')->where({session_id => {-in => \@old}})->delete;
        });
    }
}

sub _cutoff {
    my $self = shift;
    my ($interval) = @_;

    my ($count, $unit) = ($interval // '') =~ m/^\s*(\d+)\s*(second|minute|hour|day|week|month|year)s?\s*$/i
        or croak "Invalid interval '" . ($interval // '') . "': it must be a count and a unit, such as '10 days'";

    return DateTime->now(time_zone => 'UTC')->subtract(lc($unit) . 's' => $count);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Sweeper - Delete old runs, or parts of them, from the UI database.

=head1 DESCRIPTION

Deletes the data of runs older than an interval, other than pinned runs. By
default it deletes the runs with every row that belongs to them, and their
log files. Options keep some kinds of rows. A full sweep also deletes the
sessions that have not been used for longer than the interval.

=head1 SYNOPSIS

    use Test2::Harness::UI::Sweeper;

    my $sweeper = Test2::Harness::UI::Sweeper->new(
        config   => $config,
        interval => '30 days',
    );

    $sweeper->sweep();                # whole runs
    $sweeper->sweep(coverage => 0);   # everything but the runs and their coverage

=head1 ATTRIBUTES AND METHODS

=over 4

=item $config = $sweeper->config

Returns the L<Test2::Harness::UI::Config>.

=item $interval = $sweeper->interval

Returns the age, such as C<'10 days'>, past which runs are swept.

=item $sweeper->sweep(%params)

Sweeps every unpinned run added longer ago than the interval. With
C<sessions>, it then deletes every session, with its hosts, that was created
before the cutoff and has no host accessed since.

B<Arguments:>

=over 4

=item * interval => $interval - Optional: The age, in place of C<interval()>. A count and a unit: second, minute, hour, day, week, month, or year.

=item * runs => $bool - Optional: Delete the runs. Default 1.

=item * jobs => $bool - Optional: Delete the jobs. Default 1.

=item * coverage => $bool - Optional: Delete the coverage and its saved export. Default 1.

=item * events => $bool - Optional: Delete the events. Default 1.

=item * subtests => $bool - Optional: With C<events>, delete top-level subtest events too. Default 1.

=item * resources => $bool - Optional: Delete the resource data. Default 1.

=item * run_fields => $bool - Optional: Delete the run fields. Default 1.

=item * job_fields => $bool - Optional: Delete the job fields. Default 1.

=item * sessions => $bool - Optional: Delete old sessions. Default 1 for a full sweep (no C<sweep_name>, and no kind of row kept), and 0 otherwise.

=item * run_concurrency => $n - Optional: Sweep this many runs at once. Default C<$ENV{YATHUI_SWEEPER_RUN_CONCURRENCY}> or 1.

=item * job_concurrency => $n - Optional: Sweep the jobs of a run in this many processes. Default C<$ENV{YATHUI_SWEEPER_JOB_CONCURRENCY}> or 1.

=item * sweep_name => $name - Optional: Record the runs this sweep handles under this name, and skip runs that have been handled by a sweep with the same name. Default C<$ENV{YATHUI_SWEEPER_NAME}>.

=back

B<NOTES:>

=over 4

=item 1.

Jobs are deleted only if their events, subtests, and fields are. Runs are deleted only if their jobs, coverage, fields, and resources are.

=item 2.

If coverage is kept, a job that coverage refers to is kept too.

=item 3.

Each group of up to 1000 jobs has its events deleted and committed in one
transaction, then its fields and jobs in another. If a sweep fails, a run can
be left partly swept. The next sweep finds the run again and finishes it.

=item 4.

Croaks if the interval is not a count and a unit.

=item 5.

If the C<sessions> table has no C<created> column, as in a MySQL database
that never applied the upgrade SQL F<schema/changes/MySQL.sql>, the session
step is skipped. The first such sweep in a process warns.

=item 6.

If a sweeping process fails, it prints why and C<sweep()> dies. With C<run_concurrency> above 1 it dies once the other processes finish, naming the runs not fully swept. With only C<job_concurrency> above 1 it dies at the first run whose job groups failed.

=back

=item $sweeper->sweep_run($run_id, %params)

=item $sweeper->sweep_job($run_id, \@job_keys, %params)

=item $sweeper->sweep_job($run_id, $job_key, %params)

Sweep one run, or jobs of a run, as C<sweep()> does. They take the same options as
C<sweep()> after its defaults are filled in, plus C<id>, a number for the
progress lines.

=back

=head1 SOURCE

The source code repository for Test2-Harness-UI can be found at
L<https://github.com/Test-More/Test2-Harness-UI/>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
