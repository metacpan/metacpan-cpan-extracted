package Games::TF2::Demo::StringTable;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

class Games::TF2::Demo::StringTable :strict(params) {
	use Games::TF2::Demo::Error;

	field $name      :param :reader;
	field $texts     :param;
	field $user_data :param;

	method size () { return scalar $texts->@* }

	method text ($index) {
		return $texts->[ $self->_checked_index($index) ];
	}

	method user_data ($index) {
		return $user_data->[ $self->_checked_index($index) ];
	}

	method _checked_index ($index) {
		return $index if defined $index && !ref $index && $index =~ /\A[0-9]+\z/ && $index < $texts->@*;
		Games::TF2::Demo::Error::Argument->throw( message => "Games::TF2::Demo::StringTable: no entry $index in $name, it has " . scalar( $texts->@* ) );
	}
}

1;

__END__

=head1 NAME

Games::TF2::Demo::StringTable - A string table of a demo, as it was between two steps

=head1 SYNOPSIS

	my $models = $demo->string_table('modelprecache') or die 'no models yet';
	say 'model 1: ', $models->text(1);
	say $models->size, ' models';

=head1 DESCRIPTION

A copy of a networked table of strings with optional user data per
entry, read by L<Games::TF2::Demo/string_table>. It stays as it was when
it was read.

=head1 METHODS

=head2 name

The table's name, such as C<userinfo>.

=head2 size

The number of entries.

=head2 text

	my $text = $table->text($index);

The text of an entry, a character string.

=head2 user_data

	my $bytes = $table->user_data($index);

The user data of an entry as bytes, undef when it has none.

C<text> and C<user_data> throw
L<Games::TF2::Demo::Error::Argument|Games::TF2::Demo::Error> for an
index that is no entry.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
