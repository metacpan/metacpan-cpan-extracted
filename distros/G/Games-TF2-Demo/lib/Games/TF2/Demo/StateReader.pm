package Games::TF2::Demo::StateReader;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

role Games::TF2::Demo::StateReader {
	use Games::TF2::Demo::Entity;
	use Games::TF2::Demo::Error;
	use Games::TF2::Demo::GameState;
	use Games::TF2::Demo::Player;
	use Games::TF2::Demo::ServerInfo;
	use Games::TF2::Demo::StringTable;

	# The XS handle whose state the methods read: a Games::TF2::Demo::_Parser
	# or a Games::TF2::Server::_Connection.
	method _state_handle;

	# The start of this binding's own error messages, such as
	# 'Games::TF2::Demo'.
	method _error_prefix;

	method entity ($index) {
		$self->_check_index( entity => $index );
		my $fields = $self->_state_handle->entity($index);
		return undef unless $fields;
		return Games::TF2::Demo::Entity->new( $fields->%* );
	}

	method game_state () {
		return Games::TF2::Demo::GameState->from_fields( $self->_state_handle->game_state );
	}

	method player_by_entity ($index) {
		$self->_check_index( player_by_entity => $index );
		my $fields = $self->_state_handle->player_by_entity($index);
		return $fields ? Games::TF2::Demo::Player->new( $fields->%* ) : undef;
	}

	method player_by_user_id ($user_id) {
		$self->_check_index( player_by_user_id => $user_id );
		my $fields = $self->_state_handle->player_by_user_id($user_id);
		return $fields ? Games::TF2::Demo::Player->new( $fields->%* ) : undef;
	}

	method players () {
		return map { Games::TF2::Demo::Player->new( $_->%* ) } $self->_state_handle->players;
	}

	method string_tables () {
		return $self->_state_handle->string_table_names;
	}

	method string_table ($name) {
		$self->_state_argument_error('string_table needs a table name') unless defined $name && !ref $name;
		my $fields = $self->_state_handle->string_table($name);
		return $fields ? Games::TF2::Demo::StringTable->new( $fields->%* ) : undef;
	}

	method server_info () {
		my $fields = $self->_state_handle->server_info;
		return $fields ? Games::TF2::Demo::ServerInfo->new( $fields->%* ) : undef;
	}

	method _state_argument_error ($message) {
		Games::TF2::Demo::Error::Argument->throw( message => $self->_error_prefix . ": $message" );
	}

	method _check_index ( $method, $number ) {
		return if defined $number && !ref $number && $number =~ /\A[0-9]+\z/;
		$self->_state_argument_error("$method needs a non-negative integer");
	}
}

1;

__END__

=head1 NAME

Games::TF2::Demo::StateReader - Reading the state of a demo or a connection

=head1 SYNOPSIS

	my $state  = $demo->game_state;      # Games::TF2::Demo
	my @people = $server->players;       # Games::TF2::Server

=head1 DESCRIPTION

The role of the methods L<Games::TF2::Demo> and L<Games::TF2::Server>
share: they read the state the demo's frames or the server's messages
built, with libtfdemo's state functions. A demo is read as it is after
the last step (or, from a handler's method, during the frame being
handled), a connection as it is after the last poll. Everything they
return is a copy.

=head1 METHODS

=head2 entity

	my $entity = $demo->entity($index);

The entity at an index now, as a L<Games::TF2::Demo::Entity> with all
its properties; undef when there is none (also for an index of 2048 or
more). Needs the C<entities> option.

=head2 game_state

	my $state = $demo->game_state;

The players, buildings, projectiles, control points and payload carts
now, as a L<Games::TF2::Demo::GameState>. Needs the C<entities> option.

=head2 players

	my @players = $demo->players;

Every player the C<userinfo> string table has now, as
L<Games::TF2::Demo::Player>s by entity index.

=head2 player_by_entity, player_by_user_id

	my $player = $demo->player_by_user_id( $event->values->{userid} );
	my $player = $demo->player_by_entity(3);

A L<Games::TF2::Demo::Player>, undef for an unknown player.

=head2 string_tables

	my @names = $demo->string_tables;

The names of the string tables, by table id.

=head2 string_table

	my $table = $demo->string_table('modelprecache');

A copy of a string table as a L<Games::TF2::Demo::StringTable>, undef
when there is no table of the name.

=head2 server_info

The server info (C<svc_ServerInfo>) as a L<Games::TF2::Demo::ServerInfo>,
undef before there was one.

The methods that take a number (C<entity>, C<player_by_entity>,
C<player_by_user_id>) throw
L<Games::TF2::Demo::Error::Argument|Games::TF2::Demo::Error> for one that
is no non-negative integer.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
