package Test2::Harness::UI::Controller::Events;
use strict;
use warnings;

our $VERSION = '0.001001';

use Test2::Harness::UI::Response qw/resp error/;
use Test2::Harness::Util qw/looks_like_uuid/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase;

sub title { 'Events' }

sub handle {
    my $self = shift;
    my ($route) = @_;

    my $req = $self->{+REQUEST};
    my $res = resp(200);
    my $orm = $self->orm;

    die error(404 => 'Missing route') unless $route;
    my $it = $route->{id} or die error(404 => 'No name or id');

    my $p = $req->parameters;

    die error(404 => 'Invalid event id') unless looks_like_uuid($it);
    my $event = $self->find_uuid(events => $it) or die error(404 => 'Invalid Event');

    if ($route->{from} eq 'single_event') {
        # This route never sent the orphan data.
        my $data = $event->TO_JSON;
        $data->{orphan} = undef;

        $res->content_type('application/json');
        $res->raw_body($data);
        return $res;
    }

    my %query = (job_key => $event->field('job_key'));

    if ($p->{load_subtests}) {
        # If we are loading subtests then we want ALL descendants, so here
        # we take the parent event and find the next event at the same or a
        # shallower nesting level, then we want all events with an event_ord
        # between them (in the same job). The job's last subtest runs to the
        # end of the job.
        my $end_at = $orm->handle('events')->where({%query, nested => {'<=' => $event->field('nested')}, event_ord => {'>' => $event->field('event_ord')}})->fields(['event_ord'])->order_by({-asc => 'event_ord'})->one;

        $query{event_ord} = {'>' => $event->field('event_ord'), $end_at ? ('<' => $end_at->field('event_ord')) : ()};
    }
    else {
        # We want direct descendants only
        $query{'parent_id'} = $event->field('event_id');
    }

    my $class   = 'Test2::Harness::UI::ORM::Table::Event';
    my $events  = $orm->handle('events')->where(\%query)->fields($class->line_fields($orm));
    my $orphans = $class->orphan_ids($events);

    $res->stream(
        content_type => 'application/x-jsonl; charset=utf-8',
        iterator     => $events->order_by({-asc => 'event_ord'})->iter,
        data_method  => sub { $_[0]->st_line_data(has_orphan => $orphans->{$_[0]->field('event_id')}) },
    );

    return $res;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Events - Returns an event, or the events under it.

=head1 DESCRIPTION

Internal to Test2-Harness-UI.

=over 4

=item C</event/:id>

Returns the event as JSON.

=item C</event/:id/events>

Streams the direct children of the event as JSON lines. With the
C<load_subtests> query parameter it streams every event nested under it.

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
