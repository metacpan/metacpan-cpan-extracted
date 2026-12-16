package Test2::Harness::UI::Importer;
use strict;
use warnings;

our $VERSION = '0.001000';

use Carp qw/croak/;

use Test2::Harness::UI::RunProcessor;

use Object::HashBase qw/<config <worker_id/;

# After a lost connection, the next poll or two connects again. This many failures in a row means a lasting fault.
use constant MAX_FAILED_POLLS => 30;

use Test2::Util::UUID qw/gen_uuid/;
use Test2::Harness::Util::JSON qw/decode_json/;

use IO::Uncompress::Bunzip2 qw($Bunzip2Error);
use IO::Uncompress::Gunzip qw($GunzipError);

sub init {
    my $self = shift;

    croak "'config' is a required attribute"
        unless $self->{+CONFIG};
}

sub run {
    my $self = shift;
    my ($max) = @_;

    my $worker_id = $self->{+WORKER_ID} //= lc(gen_uuid());

    my $failed = 0;
    while (!defined($max) || $max--) {
        my $run;
        my $ok  = eval { $run = $self->_claim_run($worker_id); 1 };
        my $err = $@;
        if ($ok) {
            $failed = 0;
        }
        else {
            warn "Polling for a run failed:\n$err";
            die "Polling for a run failed " . MAX_FAILED_POLLS . " times in a row, giving up.\n" if ++$failed >= MAX_FAILED_POLLS;
        }

        unless ($run) {
            sleep 1;
            next;
        }

        $self->process($run);
    }
}

sub process {
    my $self = shift;
    my ($run) = @_;

    my $run_id = $run->field('run_id');
    my $log    = $run->follow_fk('log_files')->only;
    my $name   = $log->field('name');

    my $start = time;
    syswrite(\*STDOUT, '[' . $run->field('worker_id') . "] Starting run $run_id ($name)\n");

    my $status;
    # The log row holds the whole file, so only the open handle is kept while the run imports.
    my $ok  = eval { my $fh = $self->_open_log($log); $log = undef; $status = $self->process_log($run, $fh); 1 };
    my $err = $@;

    my $total = time - $start;

    # The processor writes the run by its id, so this does too.
    my $update = sub { $self->{+CONFIG}->orm->handle('runs')->where({run_id => $run_id})->update($_[0]) };

    if ($ok && !$status->{errors}) {
        syswrite(\*STDOUT, "Completed run $run_id ($name) in $total seconds.\n");
        $update->({status => 'complete', passed => $status->{passed}, failed => $status->{failed}, retried => $status->{retried}});
        $self->_export_coverage($run_id);
    }
    else {
        my $error = $ok ? join("\n" => @{$status->{errors}}) : $err;
        syswrite(\*STDOUT, "Failed feed $run_id ($name) in $total seconds.\n$error\n");
        $update->({status => 'broken', error => "$error"});
    }

    return;
}

sub process_log {
    my $self = shift;
    my ($run, $fh) = @_;

    $fh //= $self->_open_log($run->follow_fk('log_files')->only || die "No log file");

    my $processor = Test2::Harness::UI::RunProcessor->new(
        run    => $run,
        config => $self->{+CONFIG},
        buffer => 1,
    );

    $processor->start();

    local $| = 1;
    while (my $line = <$fh>) {
        next if $line =~ m/^null$/ims;
        my $ln = $.;

        my $error = $self->process_event_json($processor, $ln => $line);

        return {errors => ["error processing line number $ln: $error"]} if $error;
    }

    my $status = $processor->finish();
    return $status;
}

sub process_event_json {
    my $self = shift;
    my ($processor, $ln, $json) = @_;

    my $ok = eval {
        my $event = decode_json($json);
        $processor->process_event($event, undef, line => $ln);
        1;
    };
    my $err = $@;
    return $ok ? undef : $err;
}

# If saving the export fails, only speed is lost, since the first request for the coverage builds it again.
sub _export_coverage {
    my $self = shift;
    my ($run_id) = @_;

    my $run = $self->{+CONFIG}->orm->handle('runs')->where({run_id => $run_id})->one or return;
    return unless $run->field('has_coverage');

    warn "Could not save the coverage export of run $run_id:\n$@" unless eval { $run->build_coverage_export; 1 };

    return;
}

sub _open_log {
    my $self = shift;
    my ($log) = @_;

    my $in = $log->field('local_file') || \($log->field('data'));
    if ($log->field('name') =~ m/\.bz2$/) {
        return IO::Uncompress::Bunzip2->new($in) || die "Could not open bz2 data: $Bunzip2Error";
    }

    return IO::Uncompress::Gunzip->new($in) || die "Could not open gz data: $GunzipError";
}

sub _claim_run {
    my $self = shift;
    my ($worker_id) = @_;

    my $runs    = $self->{+CONFIG}->orm->handle('runs');
    my $pending = $runs->where({status => 'pending', log_file_id => {'!=' => undef}})->order_by({-asc => 'added'})->fields(['run_id'])->one;
    $runs->where({run_id => $pending->field('run_id'), status => 'pending'})->update({status => 'running', worker_id => $worker_id}) if $pending;

    return $runs->where({status => 'running', worker_id => $worker_id})->order_by({-asc => 'added'})->one;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Importer - Imports queued log files into the database.

=head1 DESCRIPTION

Works the queue of runs that have a log file and the status C<pending>, as
the upload page and C<yath ui> add them. It claims each run, feeds its log
through L<Test2::Harness::UI::RunProcessor>, and marks it C<complete> or
C<broken>. When a run with coverage completes, it saves the run's coverage
export (C<build_coverage_export()> in L<Test2::Harness::UI::ORM::Table::Run>).
F<yath-ui-importer.pl> runs one.

=head1 SYNOPSIS

    use Test2::Harness::UI::Importer;

    my $importer = Test2::Harness::UI::Importer->new(config => $config);

    $importer->run;       # Work the queue forever
    $importer->run(1);    # One turn, as yath ui does

=head1 ATTRIBUTES AND METHODS

=over 4

=item $config = $importer->config

Returns the L<Test2::Harness::UI::Config>.

=item $id = $importer->worker_id

Returns the id that this importer writes on each run it claims. C<run()> makes
a new UUID if none was given.

=item $importer->run

=item $importer->run($max)

Works the queue, forever or for C<$max> turns. Each turn imports one pending
run, or sleeps a second if none is pending. If looking for a run fails, it
warns and goes on to the next turn. It dies after 30 failed polls in a row.

=item $importer->process($run)

Imports the log of one run row, then sets the run's status and counts, or
its error. Prints a line when it starts and when it finishes.

=item $status = $importer->process_log($run)

=item $status = $importer->process_log($run, $fh)

Feeds the run's log, or the lines read from C<$fh>, through a
L<Test2::Harness::UI::RunProcessor>. Returns the status hashref from
C<finish()> on the processor. If a line fails, it stops and returns
C<< {errors => [$message]} >>.

=item $error = $importer->process_event_json($processor, $line_number, $json)

Decodes one log line and passes the event to the processor. Returns undef on
success, and the error otherwise.

=back

=head1 NOTES

=over 4

=item 1.

Several importers can work one database. Each claims a run by changing its
status from C<pending> to C<running>, so no two importers import the same run.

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
