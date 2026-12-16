package Test2::Harness::UI::Controller::Interactions;
use strict;
use warnings;

our $VERSION = '0.001000';

use DateTime;
use Test2::Harness::Util qw/looks_like_uuid/;
use Test2::Harness::UI::Response qw/resp error/;
use Test2::Harness::UI::Util qw/share_dir/;
use Test2::Harness::Util::JSON qw/encode_json/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase qw/<title/;

# The job fields glance_data() reads, leaving out the large ones (stdout, stderr, parameters).
my @JOB_FIELDS = qw/job_key job_try job_ord run_id test_file_id name status fail retry exit_code pass_count fail_count/;

sub handle {
    my $self = shift;
    my ($route) = @_;

    $self->{+TITLE} = 'YathUI';

    my $req = $self->{+REQUEST};

    my $id = $route->{id};
    die error(404 => 'No event id provided') unless $id && looks_like_uuid($id);
    my $context = $route->{context} // 1;
    die error(400 => 'Invalid context value') unless $context =~ m/^\d+$/;
    return $self->data($id, $context) if $route->{data};

    my $res = resp(200);
    $res->add_css('view.css');
    $res->add_css('interactions.css');
    $res->add_js('runtable.js');
    $res->add_js('jobtable.js');
    $res->add_js('eventtable.js');
    $res->add_js('interactions.js');

    my $tx = Text::Xslate->new(path => [share_dir('templates')]);

    my $base_uri = $req->base->as_string;
    my $data_uri = join '/' => $base_uri . 'interactions', 'data', $id, $context;

    my $content = $tx->render(
        'interactions.tx',
        {
            base_uri      => $req->base->as_string,
            event_id      => $id,
            user          => $req->user,
            data_uri      => $data_uri,
            context_count => $context,
        }
    );

    $res->raw_body($content);
    return $res;
}

sub data {
    my $self = shift;
    my ($id, $context) = @_;

    # Get event
    my $event = $self->find_uuid(events => $id) or die error(404 => 'Invalid Event');

    my $stamp_field = $event->field('stamp') or die "No stamp?!";
    my $stamp       = $stamp_field->datetime_ref;

    # Get job
    my $job = $event->follow_fk('jobs')->fields(\@JOB_FIELDS)->only or die error(500 => "Could not find job");

    # Get run from event
    my $run = $job->follow_fk('runs')->only or die error(500 => "Could not find run");

    # Get tests from run where the start and end surround the event
    my $job_rs = $run->follow_fk('jobs')->fields(\@JOB_FIELDS)->and(
        {
            job_key => {'!=' => $job->field('job_key')},
            ended   => {'>=' => $stamp},
            '-or'   => [
                {launch => {'<=' => $stamp}},
                {start  => {'<=' => $stamp}},
            ],
        },
    )->order_by('job_ord');

    my $before = $stamp->clone->subtract(seconds => $context);
    my $after  = $stamp->clone->add(seconds => $context);

    my $req = $self->{+REQUEST};
    my $res = resp(200);

    my ($event_rs, %seen_events, %parents);
    my @out = (
        {type => 'run',   data => $run},
        {type => 'job',   data => $job->glance_data},
        {type => 'event', data => $event->line_data},
        {type => 'count', data => $job_rs->count},
    );

    my $advance = sub {
        return 0 if @out;

        while ($event_rs) {
            if (my $e = $event_rs->next) {
                if ($e->field('is_subtest')) {
                    next unless $self->subtest_in_context($e, $stamp, $context);
                }

                # If event is in a subtest show the whole subtest, top level subtest
                $e = $parents{$e->field('parent_id')} //= $e->parent while $e->field('nested');

                next if $seen_events{$e->field('event_id')}++;

                push @out => {type => 'event', data => $e->line_data};
                return 0;
            }

            $event_rs = undef;
        }

        if (my $job = $job_rs->next) {
            push @out => {type => 'job', data => $job->glance_data};

            $event_rs = $job->follow_fk('events')->and(
                {
                    '-or' => [
                        {is_subtest => 1, nested => 0},
                        {
                            '-and' => [
                                {stamp => {'<=' => $after}},
                                {stamp => {'>=' => $before}},
                            ],
                        },
                    ],
                },
            )->order_by('event_ord');

            return 0;
        }

        return 1;
    };

    $res->stream(
        content_type => 'application/x-jsonl; charset=utf-8',
        done         => $advance,

        fetch => sub {
            $advance->() unless @out;
            return @out ? encode_json(shift(@out)) . "\n" : ();
        },
    );

    return $res;
}

sub subtest_in_context {
    my $self = shift;
    my ($event, $stamp, $context) = @_;

    my $f = $event->field('facets') or return 1;

    my $parent = $f->{parent}           or return 1;
    my $start  = $parent->{start_stamp} or return 1;
    my $stop   = $parent->{stop_stamp}  or return 1;

    $start = DateTime->from_epoch(epoch => $start, time_zone => 'UTC');
    $stop  = DateTime->from_epoch(epoch => $stop,  time_zone => 'UTC');

    # Need an extra nanosecond because is_between does not check for >= or <= just > or <.
    $start->subtract(seconds => $context, nanoseconds => 1);
    $stop->add(seconds => $context, nanoseconds => 1);

    return $stamp->is_between($start, $stop) ? 1 : 0;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Interactions - Shows what other tests did around an event.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. Helps find tests that interfere with each
other. For an event, it finds the other jobs of the run that were running at
the time, and their events from C<:context> seconds before to C<:context>
seconds after it. C<:context> defaults to 1.

=over 4

=item C</interactions/:id>

=item C</interactions/:id/:context>

Returns the HTML page.

=item C</interactions/data/:id>

=item C</interactions/data/:id/:context>

Streams the run, the jobs, and the events as JSON lines, for the page.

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
