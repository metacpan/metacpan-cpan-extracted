package Games::TF2::Demo::Vector;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

class Games::TF2::Demo::Vector :strict(params) {
	use Games::TF2::Demo::Error;
	use Scalar::Util qw(blessed looks_like_number);

	use overload
		'""'     => sub ( $self, @ ) { $self->to_string },
		'=='     => sub ( $self, $other,  @ ) { $self->equals($other) },
		'!='     => sub ( $self, $other,  @ ) { !$self->equals($other) },
		'+'      => sub ( $self, $other,  @ ) { $self->plus($other) },
		'-'      => sub ( $self, $other,  @ ) { $self->minus($other) },
		'*'      => sub ( $self, $factor, @ ) { $self->times($factor) },
		fallback => undef;

	field $x :param :reader;
	field $y :param :reader;
	field $z :param :reader;

	method to_string () {
		return "($x, $y, $z)";
	}

	method to_array () {
		return ( $x, $y, $z );
	}

	method equals ($other) {
		return !!0 unless blessed($other) && $other->isa(__PACKAGE__);
		return $x == $other->x && $y == $other->y && $z == $other->z;
	}

	method plus ($other) {
		my ( $other_x, $other_y, $other_z ) = _vector_operand( $other, '+' )->to_array;
		return __CLASS__->new( x => $x + $other_x, y => $y + $other_y, z => $z + $other_z );
	}

	method minus ($other) {
		my ( $other_x, $other_y, $other_z ) = _vector_operand( $other, '-' )->to_array;
		return __CLASS__->new( x => $x - $other_x, y => $y - $other_y, z => $z - $other_z );
	}

	method times ($factor) {
		Games::TF2::Demo::Error::Argument->throw( message => 'Games::TF2::Demo::Vector: * needs a number' ) unless defined $factor && !ref $factor && looks_like_number($factor);
		return __CLASS__->new( x => $x * $factor, y => $y * $factor, z => $z * $factor );
	}

	method length () {
		return sqrt( $x * $x + $y * $y + $z * $z );
	}

	method distance ($other) {
		return $self->minus($other)->length;
	}

	sub _vector_operand ( $operand, $operator ) {
		return $operand if blessed($operand) && $operand->isa(__PACKAGE__);
		Games::TF2::Demo::Error::Argument->throw( message => "Games::TF2::Demo::Vector: $operator needs another vector" );
	}
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Vector - A point or direction of a demo

=head1 SYNOPSIS

	my $origin = $entity->prop('DT_BaseEntity.m_vecOrigin');
	say "at $origin";                          # "at (x, y, z)"
	my ( $x, $y, $z ) = $origin->to_array;
	my $way = $target - $origin;
	say $way->length, ' units, half way at ', $origin + $way * 0.5;
	say 'same place' if $origin == $target;

=head1 DESCRIPTION

The vectors of entity properties, temp entity properties and sounds. A
vector is a value: the operators return new vectors. Its components are
the floats the demo sent, as Perl numbers.

A property of two components (C<TFDEMO_PROP_VECTOR_XY>, such as
C<DT_TFNonLocalPlayerExclusive.m_vecOrigin>, whose z the demo sends as a
property of its own, C<m_vecOrigin[2]>) is a vector with C<z> 0.

=head1 CONSTRUCTOR

	my $vector = Games::TF2::Demo::Vector->new( x => 1, y => 2, z => 3 );

All three components are required.

=head1 METHODS

=head2 x, y, z

The components.

=head2 to_array

The list C<( x, y, z )>.

=head2 length

The length, C<sqrt(x*x + y*y + z*z)>.

=head2 distance

	my $units = $vector->distance($other);

The length of C<$vector - $other>.

=head2 to_string, equals, plus, minus, times

The methods behind the operators below.

=head1 OPERATORS

	Operator  Result
	--------  ------------------------------------------------------------
	""        "(x, y, z)", each component as Perl prints the number
	== !=     equal (or not) when all three components are; a vector is
	          never equal to anything but a vector
	+ -       the sum or difference of two vectors
	*         the vector times a number, on either side

C<+>, C<-> with anything but a vector and C<*> with anything but a
number throw L<Games::TF2::Demo::Error::Argument|Games::TF2::Demo::Error>.
No other operator is overloaded.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
