package Games::TF2::Server::Event::Convars;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

use Games::TF2::Server::Event;

class Games::TF2::Server::Event::Convars :does(Games::TF2::Server::Event) :strict(params) {
	field $convars :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Server::Event::Convars - Cvars the server set

=head1 SYNOPSIS

	$server->subscribe('convars');
	method on_convars ($event) {
		my $convars = $event->convars;
		say "$_ = $convars->{$_}" foreach sort keys $convars->%*;
	}

=head1 DESCRIPTION

Cvars the server set on this client (C<TFNET_EVENT_CONVARS>), after
C<subscribe('convars')>.

=head1 METHODS

Those of L<Games::TF2::Server::Event> (C<tick>), and:

=head2 convars

A hash reference of each cvar's name and value, character strings.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
