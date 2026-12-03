package Games::TF2::Server::Event::Print;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

use Games::TF2::Server::Event;

class Games::TF2::Server::Event::Print :does(Games::TF2::Server::Event) :strict(params) {
	field $text :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Server::Event::Print - Console output of the server

=head1 SYNOPSIS

	$server->subscribe('prints');
	method on_print ($print) {
		print $print->text;
	}

=head1 DESCRIPTION

Console output the server sent this client (C<TFNET_EVENT_PRINT>),
after C<subscribe('prints')>, such as the answer of a C<status>
command.

=head1 METHODS

Those of L<Games::TF2::Server::Event> (C<tick>), and:

=head2 text

The text, a character string.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
