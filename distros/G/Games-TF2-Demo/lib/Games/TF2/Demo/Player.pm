package Games::TF2::Demo::Player;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Demo::Player :strict(params) {
	field $entity_index :param :reader;
	field $user_id      :param :reader;
	field $name         :param :reader;
	field $steam_id     :param :reader;
	field $is_bot       :param :reader;
	field $is_hltv      :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Player - A player of the userinfo string table

=head1 SYNOPSIS

	my $player = $demo->player_by_user_id(5) or die 'no user 5';
	say $player->name, ' (', $player->steam_id, ') is entity ', $player->entity_index;

=head1 DESCRIPTION

A player as the C<userinfo> string table has them, read by
L<Games::TF2::Demo/player_by_entity>, L<Games::TF2::Demo/player_by_user_id>
or L<Games::TF2::Demo/players> (C<tfdemo_player_info> of the C API). It is
a copy.

=head1 METHODS

=head2 entity_index

The player's entity index.

=head2 user_id

The user id the server gave the connection; game events name players by it.

=head2 name

The name.

=head2 steam_id

The SteamID, such as C<[U:1:12345]>, or C<BOT>.

=head2 is_bot

1 for a bot, else 0.

=head2 is_hltv

1 for SourceTV, else 0.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
