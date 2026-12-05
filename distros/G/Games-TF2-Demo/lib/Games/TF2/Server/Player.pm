package Games::TF2::Server::Player;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

use Games::TF2::Server;

class Games::TF2::Server::Player :isa(Games::TF2::Server) {
	use Readonly;
	use Scalar::Util qw(looks_like_number);

	Readonly my $MAX_STEAM_ID => '18446744073709551615';
	Readonly my $MAX_BUTTONS  => 4_294_967_295;
	Readonly my $MAX_IMPULSE  => 255;
	Readonly my %IS_CONTROL   => map { $_ => 1 } qw(buttons view_angles movement impulse weapon_select);

	ADJUST :params ( :$steam_id = undef, %unknown ) {
		$self->_argument_error("steam_id must be a SteamID64 from 0 to $MAX_STEAM_ID") if defined $steam_id && !_is_steam_id($steam_id);
		$self->_connect( 1, { steam_id => defined $steam_id ? "$steam_id" : undef }, \%unknown );
	}

	method set_controls (%controls) {
		my @unknown = grep { !$IS_CONTROL{$_} } sort keys %controls;
		$self->_argument_error( 'set_controls does not take ' . join( ', ', @unknown ) . ' (known: ' . join( ', ', sort keys %IS_CONTROL ) . ')' ) if @unknown;
		my $buttons       = $controls{buttons}     // 0;
		my $view_angles   = $controls{view_angles} // [ 0, 0, 0 ];
		my $movement      = $controls{movement};
		my $impulse       = $controls{impulse}       // 0;
		my $weapon_select = $controls{weapon_select} // 0;
		$self->_argument_error("buttons must be an integer from 0 to $MAX_BUTTONS") unless _is_count($buttons) && $buttons <= $MAX_BUTTONS;
		$self->_argument_error('view_angles must be [ pitch, yaw, roll ] in degrees') unless _is_vector($view_angles);
		$self->_argument_error('movement must be [ forward, side, up ]') if defined $movement && !_is_vector($movement);
		$self->_argument_error("impulse must be an integer from 0 to $MAX_IMPULSE") unless _is_count($impulse) && $impulse <= $MAX_IMPULSE;
		$self->_argument_error('weapon_select must be an entity index') unless _is_count($weapon_select);
		$self->_connection->set_controls( $buttons, $view_angles->@*, defined $movement ? 1 : 0, ( $movement // [ 0, 0, 0 ] )->@*, $impulse, $weapon_select );
		return $self;
	}

	method _subscribe_self :override ($on) {
		$self->_connection->subscribe_entity_self($on);
		return;
	}

	sub _is_count ($value) {
		return defined $value && !ref $value && $value =~ /\A[0-9]+\z/;
	}

	sub _is_vector ($value) {
		return ref $value eq 'ARRAY' && $value->@* == 3 && !grep { !looks_like_number($_) } $value->@*;
	}

	sub _is_steam_id ($value) {
		return 0 unless _is_count($value) && length $value <= length $MAX_STEAM_ID;
		my $digits = sprintf( '%0*s', length $MAX_STEAM_ID, $value =~ s/\A0+(?=.)//r );
		return $digits le $MAX_STEAM_ID;
	}
}

1;

__END__

=head1 NAME

Games::TF2::Server::Player - Join a Team Fortress 2 LAN server as a player

=head1 SYNOPSIS

	use Games::TF2::Server::Player;

	my $player = Games::TF2::Server::Player->new(
		address  => '192.168.1.10:27015',
		tables   => 'server.dem',
		name     => 'tester',
		steam_id => '76561197960265729',
	);
	$player->subscribe( 'self', prop => 'm_iHealth', 'menus' );
	$player->send_command('jointeam red');
	$player->send_command('joinclass soldier');
	$player->set_controls( buttons => 8, view_angles => [ 0, 90, 0 ] );    # forward, looking north
	$player->poll(100) for 1 .. 50;
	$player->disconnect('bye');

=head1 DESCRIPTION

A connection to a server's game port as a player (C<TFNET_PLAYER> of
libtfnet): it takes a player slot and its own entity. Everything of
L<Games::TF2::Server> applies (C<password> is the C<sv_password>); a
player has these besides.

=head2 The LAN guard

Only a server on C<sv_lan 1> accepts such a player, and libtfnet keeps
players to LAN servers, always: the connect throws
L<Games::TF2::Demo::Error::Rejected|Games::TF2::Demo::Error> before
anything is sent when the address resolves to no private address (IPv4
loopback, 10/8, 172.16/12, 192.168/16, 169.254/16, 100.64/10; IPv6 ::1,
fc00::/7, fe80::/10; a private one is chosen when the name has one), and
before the connect when the server's challenge does not say it is not
secure. A server on C<sv_lan 1> always says it is not secure.

=head1 CONSTRUCTOR

Those of L<Games::TF2::Server/CONSTRUCTOR>, and:

=over

=item steam_id

The SteamID64 the server sees, as a string of digits.

=back

=head1 METHODS

=head2 set_controls

	$player->set_controls(
		buttons       => 1 | 8,                 # attack and forward
		view_angles   => [ 10, 180, 0 ],        # pitch, yaw, roll in degrees
		movement      => [ 450, 0, 0 ],         # forward, side, up
		impulse       => 201,                   # sent once
		weapon_select => 42,                    # entity index, sent once
	);

What the player does from its next user command on; every call sets
all of them, an omitted one to its default. C<buttons> are the C<IN_*>
bits (1 attack, 2 jump, 4 duck, 8 forward, 16 back, 512 left, 1024
right, ...), default 0. C<view_angles> default to C<[0, 0, 0]>. Without
C<movement>, the forward and side movement follow the movement buttons.
C<impulse> (0 to 255) and C<weapon_select> (an entity index) are sent
once, 0 for none; a pending one stays pending until a user command
carried it, also through a later call with 0. Returns the player.

=head2 subscribe('self')

The player's own entity in every
L<Games::TF2::Server::Event::EntityFrame>, also after a level change;
see L<Games::TF2::Server/subscribe>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
