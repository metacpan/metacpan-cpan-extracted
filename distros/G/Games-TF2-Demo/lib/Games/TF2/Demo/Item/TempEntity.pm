package Games::TF2::Demo::Item::TempEntity;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

use Games::TF2::Demo::Item;

class Games::TF2::Demo::Item::TempEntity :does(Games::TF2::Demo::Item) :strict(params) {
	field $class_name :param :reader;
	field $delay      :param :reader;
	field $props      :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Item::TempEntity - A temp entity of a demo

=head1 SYNOPSIS

	class My::Handler :does(Games::TF2::Demo::Handler) {
		method on_temp_entity ($temp) {
			say $temp->class_name, ' after ', $temp->delay, ' s';
		}
	}

=head1 DESCRIPTION

A temp entity: a one-off networked event of a server class, such as an
explosion; it never becomes an entity. L<Games::TF2::Demo> makes one for each C<on_temp_entity> callback of
the C API and hands it to the C<on_temp_entity> method of the handler. Its
values are copies that stay valid.

=head1 METHODS

Those of L<Games::TF2::Demo::Item> (C<demo_tick>, C<server_tick>), and:

=head2 class_name

The name of its server class, such as C<CTEFireBullets>.

=head2 delay

Its delay in seconds.

=head2 props

A hash reference of its properties, by C<table.prop> key; see
L<Games::TF2::Demo/PROPERTIES> for keys and values.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
