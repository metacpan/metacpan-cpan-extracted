package Games::TF2::Demo::Iterator;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

use Games::TF2::Demo::Handler;

# Collects the items of the wired callbacks into the iterator's queue.
class Games::TF2::Demo::Iterator::Collector :does(Games::TF2::Demo::Handler) :strict(params) {
	field $queue :param;

	method on_tick                 ($item) { push $queue->@*, $item }
	method on_game_event           ($item) { push $queue->@*, $item }
	method on_user_message         ($item) { push $queue->@*, $item }
	method on_entity               ($item) { push $queue->@*, $item }
	method on_temp_entity          ($item) { push $queue->@*, $item }
	method on_string_table_changed ($item) { push $queue->@*, $item }
	method on_console_command      ($item) { push $queue->@*, $item }
	method on_sound                ($item) { push $queue->@*, $item }
	method on_message              ($item) { push $queue->@*, $item }
}

class Games::TF2::Demo::Iterator :strict(params) {
	field $demo :param;
	field $mask :param;
	field @queue;
	field $collector;
	field $ended = 0;
	field $exhausted :reader = 0;

	ADJUST {
		$collector = Games::TF2::Demo::Iterator::Collector->new( queue => \@queue );
	}

	method next () {
		while ( !@queue && !$ended ) {

			# A step that throws leaves the iterator ended and exhausted.
			$ended     = $exhausted = 1;
			$ended     = !$demo->_step_for_iterator( $collector, $mask );
			$exhausted = 0;
		}
		return shift @queue if @queue;
		$exhausted = 1;
		return undef;
	}
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Iterator - The items of a demo, one at a time

=head1 SYNOPSIS

	my $items = $demo->items( kinds => [qw(GameEvent UserMessage)] );
	while ( defined( my $item = $items->next ) ) {
		say ref $item, ' at ', $item->demo_tick;
	}

=head1 DESCRIPTION

The items of L<Games::TF2::Demo/items>: the item objects a handler
would get, of the kinds asked for, in the order of the demo. It steps
the demo frame by frame as C<next> needs more items, so it shares the
position with L<Games::TF2::Demo/step> and L<Games::TF2::Demo/run>.

An iterator is active until C<next> has returned undef (it is
exhausted) or the iterator is gone (no reference to it is left). While
one is active, L<Games::TF2::Demo/step>, L<Games::TF2::Demo/run>,
L<Games::TF2::Demo/game_state_at> and another
L<Games::TF2::Demo/items> throw
L<Games::TF2::Demo::Error::State|Games::TF2::Demo::Error>. Reading
methods such as L<Games::TF2::Demo/entity> may be called at any time;
they see the demo after the frame of the last item C<next> returned,
or a later frame of that step.

=head1 METHODS

=head2 next

The next item, undef at the end of the demo. Throws the
L<Games::TF2::Demo::Error> of a step that fails; the iterator is
exhausted then.

=head2 exhausted

1 once C<next> has returned undef or a step of it failed, else 0.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
