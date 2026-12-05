package Games::TF2::Demo::Handler;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

role Games::TF2::Demo::Handler { }

1;

__END__

=head1 NAME

Games::TF2::Demo::Handler - The role of a demo's handler

=head1 SYNOPSIS

	use Object::Pad;

	class My::Deaths :does(Games::TF2::Demo::Handler) {
		field $deaths :reader = 0;

		method on_game_event ($event) {
			++$deaths if $event->name eq 'player_death';
		}
	}

	my $handler = My::Deaths->new;
	Games::TF2::Demo->new( file => 'match.dem', entities => 0 )->run($handler);
	say $handler->deaths, ' deaths';

=head1 DESCRIPTION

A handler is an object of a class that composes this role and implements
any of the methods below, named after the callbacks of libtfdemo's C
API. L<Games::TF2::Demo/step> and L<Games::TF2::Demo/run> call them with
an item for everything the demo tells. Only the methods the class
implements are wired into the C API: a callback without a method costs
nothing, and the items it would have made are never made.

The role itself has no methods. A method found through AUTOLOAD is not
wired. C<on_message> is set on the parser (C<tfdemo_set_on_message>) for
the steps of a handler that has it and taken off after them.

=head1 METHODS A HANDLER MAY IMPLEMENT

	Method                   Item
	-----------------------  ------------------------------------------
	on_tick                  Games::TF2::Demo::Item::Tick
	on_game_event            Games::TF2::Demo::Item::GameEvent
	on_user_message          Games::TF2::Demo::Item::UserMessage
	on_entity                Games::TF2::Demo::Item::EntityChange
	on_temp_entity           Games::TF2::Demo::Item::TempEntity
	on_string_table_changed  Games::TF2::Demo::Item::StringTableChange
	on_console_command       Games::TF2::Demo::Item::ConsoleCommand
	on_sound                 Games::TF2::Demo::Item::Sound
	on_message               Games::TF2::Demo::Item::Message

Each gets the item as its only argument; the return value is ignored.
Within a frame the methods are called in the order the demo has the
things they get.

A method may read the demo (L<Games::TF2::Demo/entity>), but must not
call L<Games::TF2::Demo/step> or L<Games::TF2::Demo/run>: that throws
L<Games::TF2::Demo::Error::State|Games::TF2::Demo::Error>.

=head1 EXCEPTIONS

When a method throws, the frame is finished without calling the
handler again, and C<step> or C<run> then throws the method's exception
as it was. The demo stays usable: the next C<step> handles the next
frame.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
