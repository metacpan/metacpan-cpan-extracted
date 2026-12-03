package Games::TF2::Demo::Item::StringTableChange;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

use Games::TF2::Demo::Item;

class Games::TF2::Demo::Item::StringTableChange :does(Games::TF2::Demo::Item) :strict(params) {
	field $table    :param :reader;
	field $table_id :param :reader;
	field $index    :param :reader;
	field $added    :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Item::StringTableChange - A string table entry added or changed

=head1 SYNOPSIS

	class My::Handler :does(Games::TF2::Demo::Handler) {
		method on_string_table_changed ($change) {
			say 'new player entry ', $change->index if $change->table eq 'userinfo' && $change->added;
		}
	}

=head1 DESCRIPTION

A string table entry added, or one whose user data changed. L<Games::TF2::Demo> makes one for each C<on_string_table_changed> callback of
the C API and hands it to the C<on_string_table_changed> method of the handler. Its
values are copies that stay valid.

=head1 METHODS

Those of L<Games::TF2::Demo::Item> (C<demo_tick>, C<server_tick>), and:

=head2 table

The table's name, such as C<userinfo>.

=head2 table_id

The table's id.

=head2 index

The entry's index in the table.

=head2 added

1 when the entry was added, 0 when its user data changed.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
