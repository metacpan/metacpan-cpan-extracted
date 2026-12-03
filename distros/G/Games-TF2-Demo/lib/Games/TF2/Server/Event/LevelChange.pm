package Games::TF2::Server::Event::LevelChange;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

use Games::TF2::Server::Event;

class Games::TF2::Server::Event::LevelChange :does(Games::TF2::Server::Event) :strict(params) { }

1;

__END__

=head1 NAME

Games::TF2::Server::Event::LevelChange - The server changes the level

=head1 SYNOPSIS

	method on_level_change ($event) {
		say 'level change';
	}

=head1 DESCRIPTION

The server changes the level (C<TFNET_EVENT_LEVEL_CHANGE>); the signon
runs again, with a new L<Games::TF2::Server::Event::ServerInfo>. Its tick
is 0.

=head1 METHODS

Those of L<Games::TF2::Server::Event> (C<tick>).

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
