package Games::TF2::Server::Handler;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

role Games::TF2::Server::Handler { }

1;

__END__

=head1 NAME

Games::TF2::Server::Handler - The role of a connection's handler

=head1 SYNOPSIS

	use Object::Pad;

	class My::Chat :does(Games::TF2::Server::Handler) {
		field $server :param;

		method on_chat ($chat) {
			say $chat->from, ': ', $chat->text;
			$server->disconnect('bye') if $chat->text eq '!bye';
		}
	}

	my $server = Games::TF2::Server::SourceTV->new( address => '192.168.1.10:27020', tables => 'server.dem' );
	$server->subscribe('chat');
	$server->run( My::Chat->new( server => $server ) );

=head1 DESCRIPTION

A handler is an object of a class that composes this role and implements
any of the methods below, named after the event types of libtfnet's C
API. L<Games::TF2::Server/run> calls them with an event for everything
the server tells that is subscribed to. Only the methods the class
implements get events: the events of the others are not even made.

The role itself has no methods. A method found through AUTOLOAD is not
called.

=head1 METHODS A HANDLER MAY IMPLEMENT

	Method           Event
	---------------  --------------------------------------------
	on_server_info   Games::TF2::Server::Event::ServerInfo
	on_in_game       Games::TF2::Server::Event::InGame
	on_level_change  Games::TF2::Server::Event::LevelChange
	on_disconnected  Games::TF2::Server::Event::Disconnected
	on_entity_frame  Games::TF2::Server::Event::EntityFrame
	on_game_event    Games::TF2::Server::Event::GameEvent
	on_user_message  Games::TF2::Server::Event::UserMessage
	on_chat          Games::TF2::Server::Event::Chat
	on_menu          Games::TF2::Server::Event::Menu
	on_convars       Games::TF2::Server::Event::Convars
	on_print         Games::TF2::Server::Event::Print
	on_stats         Games::TF2::Server::Event::Stats
	on_cvar_query    Games::TF2::Server::Event::CvarQuery

Each gets the event as its only argument; the return value is ignored.
The methods are called in the order the events came. A method may use
the connection: read its state, send commands, change subscriptions or
controls, or end it with L<Games::TF2::Server/disconnect>.

=head1 EXCEPTIONS

When a method throws, the remaining events of the same poll are
dropped and C<run> throws the method's exception as it was. The
connection stays usable.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
