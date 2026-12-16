package Test2::Harness::UI::Util::ImportModes;
use strict;
use warnings;

our $VERSION = '0.001000';

use Scalar::Util qw/blessed reftype/;
use Carp qw/croak/;

use Importer Importer => 'import';

my %MODES = (
    summary  => 5,
    qvf      => 10,
    qvfd     => 15,
    qvfds    => 17,
    complete => 20,
);

%MODES = (
    %MODES,
    map { $_ => $_ } values %MODES,
);

our @EXPORT_OK = qw/event_in_mode record_all_events mode_check record_subtest_events/;

our %EXPORT_ANON = (
    '%MODES' => \%MODES,
);

sub mode_check {
    my ($got, @want) = @_;
    my $g = $MODES{$got} // croak "Invalid mode: $got";

    for my $want (@want) {
        my $w = $MODES{$want} // croak "Invalid mode: $want";
        return 1 if $g == $w;
    }

    return 0;
}

sub _get_mode {
    my %params = @_;

    my $run  = $params{run};
    my $mode = $params{mode};

    croak "must specify either 'mode' or 'run'" unless $run || $mode;

    $mode //= $run->field('mode') if $run;

    # Normalize
    $mode = $MODES{$mode} // $mode;
    croak "Invalid mode: $mode" unless $mode =~ m/^\d+$/;

    return $mode;
}

sub record_all_events {
    my %params = @_;

    my $mode = _get_mode(%params);

    my $job            = $params{job};
    my $fail           = $params{fail};
    my $is_harness_out = $params{is_harness_out};

    croak "must specify either 'job' or 'fail' and 'is_harness_out'"
        unless $job || (defined($fail) && defined($is_harness_out));

    # Always true in complete mode
    return 1 if $mode >= $MODES{complete};

    # No events in summary
    return 0 if $mode <= $MODES{summary};

    # Job 0 (harness output) is kept in all non-summary modes
    $is_harness_out //= $job->field('is_harness_out');
    return 1 if $is_harness_out;

    # QVF and QVFD are all events when failing
    $fail //= $job->field('fail');
    return 1 if $fail && $mode >= $MODES{qvf};

    return 0;
}

sub record_subtest_events {
    my %params = @_;

    return 1 if $params{record_all_events} //= record_all_events(%params);

    my $mode = _get_mode(%params);
    return 1 if $mode >= $MODES{qvfds};

    return 0;
}

sub event_in_mode {
    my %params = @_;

    my $event = $params{event} or croak "'event' is required";

    my $record_all = $params{record_all_events} //= record_all_events(%params);
    return 1 if $record_all;

    # Only look for diag and similar for QVFD and higher
    my $mode = _get_mode(%params);
    return 0 unless $mode >= $MODES{qvfd};

    my $cols = _get_event_columns($event);

    return 1 if $mode == $MODES{qvfds} && $cols->{is_subtest} && $cols->{nested} == 0;
    return 1 if $cols->{is_diag};
    return 1 if $cols->{is_harness};
    return 1 if $cols->{is_time};

    return 0;
}

sub _get_event_columns {
    my ($event) = @_;

    return {map { $_ => $event->field($_) } qw/is_subtest nested is_diag is_harness is_time/} if blessed($event) && $event->can('field');
    return $event                                                                             if (reftype($event) // '') eq 'HASH';

    croak "Invalid event: $event";
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Util::ImportModes - The import modes, and which events each one keeps.

=head1 DESCRIPTION

A run's mode sets how much of its event data the UI stores. The modes, from
least to most:

=over 4

=item summary

The run and its jobs, with no events.

=item qvf

Every event of failing jobs, and the harness output.

=item qvfd

As C<qvf>, plus the diagnostics, harness, and timing events of passing jobs.

=item qvfds

As C<qvfd>, plus the top-level subtest events of passing jobs.

=item complete

Every event.

=back

The importers and the ORM use these functions to decide what to keep.

=head1 SYNOPSIS

    use Test2::Harness::UI::Util::ImportModes qw/mode_check record_all_events event_in_mode/;

    my $all = record_all_events(run => $run, job => $job);

    for my $event (@events) {
        next unless event_in_mode(event => $event, run => $run, job => $job);
        ...
    }

    print "Diagnostics are kept\n" if mode_check($run->field('mode'), qw/qvfd qvfds complete/);

=head1 EXPORTS

Nothing is exported by default.

=over 4

=item %MODES

Maps each mode name to its level number, and each level number to itself.

=item $bool = mode_check($mode, @modes)

Returns true if C<$mode> is one of C<@modes>. Modes may be names or level
numbers. Croaks if given an unknown mode.

=item $bool = record_all_events(%params)

Returns true if every event of the job is kept.

B<Arguments:>

=over 4

=item * mode => $mode - Required unless C<run> is given: A mode name or level number.

=item * run => $run - Required unless C<mode> is given: The run row, for its mode.

=item * job => $job - Required unless C<fail> and C<is_harness_out> are given: The job row.

=item * fail => $bool - Optional: Whether the job failed, in place of C<job>.

=item * is_harness_out => $bool - Optional: Whether the job is the harness output, in place of C<job>.

=back

=item $bool = record_subtest_events(%params)

Returns true if the job's subtest events are kept. Takes the arguments of
C<record_all_events()>, plus C<record_all_events> to pass in an answer
already known.

=item $bool = event_in_mode(event => $event, %params)

Returns true if the event is kept. C<$event> is an event row, or a hashref
with the C<is_subtest>, C<nested>, C<is_diag>, C<is_harness>, and C<is_time>
fields. Takes the other arguments of C<record_subtest_events()>.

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
