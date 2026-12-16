package Test2::Harness::UI::BackFill;
use strict;
use warnings;

our $VERSION = '0.001000';

use Data::Dumper;
use Test2::Util::UUID qw/gen_uuid/;
use Test2::Harness::UI::Util qw/parse_duration is_invalid_subtest_name/;

use Object::HashBase qw{
    <config
};

sub backfill_durations {
    my $self = shift;

    my $orm  = $self->config->orm;
    my $runs = $orm->handle('runs')->where({status => {'-in' => [qw/complete canceled/]}})->order_by('run_ord');

    while (my $run = $runs->next) {
        my $run_id = $run->field('run_id');

        if ($run->follow_fk('reporting')->count) {
            print "Run $run_id is already populated with durations data.\n";
            next;
        }

        my $buffer = [];
        print "Starting run $run_id...\n";

        my %run_data = (
            project_id => $run->field('project_id'),
            run_id     => $run_id,
            run_ord    => $run->field('run_ord'),
            user_id    => $run->field('user_id'),
        );

        if (my $duration = $run->field('duration')) {
            my $fail  = $run->field('failed')               ? 1 : 0;
            my $pass  = $run->field('failed')               ? 0 : 1;
            my $abort = $run->field('status') ne 'complete' ? 1 : 0;
            $fail = 0 if $abort;
            $pass = 0 if $abort;

            push @$buffer => {
                %run_data,
                reporting_id => gen_uuid(),
                duration     => parse_duration($duration),
                retry        => 0,
                pass         => $pass,
                fail         => $fail,
                abort        => $abort,
            };
        }

        push @$buffer => $self->_job_durations($_, \%run_data) for $run->follow_fk('jobs')->all;

        unless (@$buffer) {
            print "No durations to add.\n\n";
            next;
        }

        # insert_many() needs the same fields in every row.
        my %seen;
        my @fields = grep { !$seen{$_}++ } map { keys %$_ } @$buffer;
        my @rows   = map {
            my $row = $_;
            +{map { ($_ => $row->{$_}) } @fields}
        } @$buffer;

        unless (eval { $orm->insert_many(reporting => \@rows, void => 1); 1 }) {
            warn "Failed to populate reporting!\n$@\n" . Dumper($buffer);
        }
    }
}

sub _job_durations {
    my $self = shift;
    my ($job, $run_data) = @_;

    return unless $job->field('test_file_id');

    print "  Starting job " . $job->file . " " . ($job->field('job_try') || 0) . "...\n";
    my %job_data = (
        %$run_data,
        job_try      => $job->field('job_try') // 0,
        job_key      => $job->field('job_key'),
        test_file_id => $job->field('test_file_id'),
    );

    my @rows;
    if (my $duration = $job->field('duration')) {
        push @rows => {
            %job_data,
            reporting_id => gen_uuid(),
            duration     => parse_duration($duration),
            pass         => $job->field('fail')  ? 0 : 1,
            fail         => $job->field('fail')  ? 1 : 0,
            retry        => $job->field('retry') ? 1 : 0,
            abort        => $job->field('ended') ? 0 : 1,
        };
    }

    for my $e ($job->follow_fk('events')->and({is_subtest => 1, nested => 0})->all) {
        my $f = $e->field('facets') or next;
        next if $f->{hubs}->[0]->{nested};

        my $parent = $f->{parent}       // next;
        my $assert = $f->{assert}       // next;
        my $st     = $assert->{details} // next;
        next if is_invalid_subtest_name($st);

        my $start = $parent->{start_stamp} // next;
        my $stop  = $parent->{stop_stamp}  // next;

        print "    Adding subtest '$st'\n";
        push @rows => {
            %job_data,
            reporting_id => gen_uuid(),
            duration     => $stop - $start,
            subtest      => $st,
            event_id     => $e->field('event_id'),
            abort        => 0,
            retry        => 0,
            $assert->{pass} ? (pass => 1, fail => 0) : (fail => 1, pass => 0),
        };
    }

    return @rows;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::BackFill - Fills in reporting data for runs that lack it.

=head1 DESCRIPTION

The project statistics page reads the reporting table, which holds a row per
run, job, and top-level subtest with its duration and result. Runs imported
before that table existed have no rows there. BackFill builds them from the
runs, jobs, and events already stored. F<yath-ui-backfill.pl> runs it.

=head1 SYNOPSIS

=for highlighter language=bash

    yath-ui-backfill.pl 'dbi:Pg:dbname=yathui' backfill_durations [USER] [PASSWORD]

=for highlighter language=perl

    use Test2::Harness::UI::BackFill;

    Test2::Harness::UI::BackFill->new(config => $config)->backfill_durations;

=head1 ATTRIBUTES AND METHODS

=over 4

=item $config = $backfill->config

Returns the L<Test2::Harness::UI::Config>.

=item $backfill->backfill_durations

Adds the reporting rows of every complete or canceled run that has none, and
prints its progress.

B<NOTES:>

=over 4

=item 1.

If inserting a run's rows fails, it warns and goes on with the next run.

=back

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
