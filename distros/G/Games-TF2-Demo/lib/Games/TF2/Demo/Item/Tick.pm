package Games::TF2::Demo::Item::Tick;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

use Games::TF2::Demo::Item;

class Games::TF2::Demo::Item::Tick :does(Games::TF2::Demo::Item) :strict(params) { }

1;

__END__

=head1 NAME

Games::TF2::Demo::Item::Tick - A NET_Tick of a demo

=head1 SYNOPSIS

	class My::Handler :does(Games::TF2::Demo::Handler) {
		method on_tick ($tick) {
			say 'server tick ', $tick->server_tick;
		}
	}

=head1 DESCRIPTION

A C<NET_Tick>: the server tick moved on. It has only the ticks of
L<Games::TF2::Demo::Item>. L<Games::TF2::Demo> makes one for each C<on_tick> callback of
the C API and hands it to the C<on_tick> method of the handler. Its
values are copies that stay valid.

=head1 METHODS

Those of L<Games::TF2::Demo::Item>: C<demo_tick> and C<server_tick>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
