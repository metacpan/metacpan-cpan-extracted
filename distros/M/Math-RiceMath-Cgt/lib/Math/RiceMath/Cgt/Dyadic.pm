package Math::RiceMath::Cgt::Dyadic;

use strict;
use warnings;

use Math::BigInt;
use Math::RiceMath::Cgt::Error;

use overload
    q{""}    => \&to_string,
    q{<=>}   => sub { return $_[2] ? -$_[0]->compare( $_[1] ) : $_[0]->compare( $_[1] ) },
    fallback => 1;

our $VERSION = 'v0.1.1';

sub MAX_EXP { return 62 }

my $I64_MIN = Math::BigInt->new('-9223372036854775808');
my $I64_MAX = Math::BigInt->new('9223372036854775807');
my $U64_MAX = Math::BigInt->new('18446744073709551615');

sub _bad {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Cgt::Error::InvalidInput->throw( name => $name, reason => $reason );
}

sub _overflow {
    return Math::RiceMath::Cgt::Error::NoValue->throw(
        reason => 'the result or an intermediate value does not fit its type' );
}

# Lowest terms of $num / 2^$exp ($num a Math::BigInt), or undef when it does not fit.
sub _reduce {
    my ( $class, $num, $exp ) = @_;
    return $class->from_int(0) if $num->is_zero;
    $num = $num->copy;
    while ( $exp > 0 && $num->is_even ) {
        $num = $num->bdiv(2);
        $exp--;
    }
    return if $exp > MAX_EXP || $num < $I64_MIN || $num > $I64_MAX;
    return bless { num => 0 + $num->bstr, exp => $exp }, $class;
}

# Both numerators over the common exponent, as Math::BigInt.
sub _aligned {
    my ( $self, $other ) = @_;
    my $e = $self->{exp} > $other->{exp} ? $self->{exp} : $other->{exp};
    my $a = Math::BigInt->new( $self->{num} )->blsft( $e - $self->{exp} );
    my $b = Math::BigInt->new( $other->{num} )->blsft( $e - $other->{exp} );
    return ( $a, $b, $e );
}

sub new {
    my ( $class, $num, $exp ) = @_;
    my $x = $class->_reduce( Math::BigInt->new($num), $exp );
    return defined $x ? $x : _bad( 'exp', 'the denominator in lowest terms is above 2^62' );
}

sub from_int {
    my ( $class, $num ) = @_;
    return bless { num => $num, exp => 0 }, $class;
}

sub zero { my ($class) = @_; return $class->from_int(0) }
sub one  { my ($class) = @_; return $class->from_int(1) }

sub from_string {
    my ( $class, $text ) = @_;
    my $reason = 'must be n or n/d, d a power of two';
    my ( $n, $d );
    if ( $text =~ m{\A ([+-]?[0-9]+) (?: / \+?([0-9]+) )? \z}xms ) {
        ( $n, $d ) = ( Math::BigInt->new($1), Math::BigInt->new( defined $2 ? $2 : 1 ) );
    }
    else { return _bad( 'text', $reason ) }
    return _bad( 'text', $reason ) if $d > $U64_MAX || $n < $I64_MIN || $n > $I64_MAX;
    return _bad( 'text', $reason ) if $d->is_zero || !( $d->copy->band( $d->copy->bdec ) )->is_zero;
    return $class->new( 0 + $n->bstr, length( $d->as_bin ) - 3 );
}

sub numerator { my ($self) = @_; return $self->{num} }
sub exponent  { my ($self) = @_; return $self->{exp} }

sub is_integer { my ($self) = @_; return $self->{exp} == 0 }

sub floor {
    my ($self) = @_;
    use integer;
    return $self->{num} >> $self->{exp};
}

sub compare {
    my ( $self, $other ) = @_;
    my ( $a,    $b )     = $self->_aligned($other);
    return $a <=> $b;
}

sub checked_add {
    my ( $self, $other ) = @_;
    my ( $a, $b, $e ) = $self->_aligned($other);
    return ref($self)->_reduce( $a + $b, $e );
}

sub checked_sub {
    my ( $self, $other ) = @_;
    my ( $a, $b, $e ) = $self->_aligned($other);
    return ref($self)->_reduce( $a - $b, $e );
}

sub checked_neg {
    my ($self) = @_;
    return ref($self)->_reduce( Math::BigInt->new( $self->{num} )->bneg, $self->{exp} );
}

sub checked_half {
    my ($self) = @_;
    return ref($self)->_reduce( Math::BigInt->new( $self->{num} ), $self->{exp} + 1 );
}

sub try_add  { my ( $self, $other ) = @_; return $self->checked_add($other) // _overflow() }
sub try_sub  { my ( $self, $other ) = @_; return $self->checked_sub($other) // _overflow() }
sub try_neg  { my ($self) = @_; return $self->checked_neg()  // _overflow() }
sub try_half { my ($self) = @_; return $self->checked_half() // _overflow() }

sub to_string {
    my ($self) = @_;
    return "$self->{num}" if $self->{exp} == 0;
    return "$self->{num}/" . Math::BigInt->new(1)->blsft( $self->{exp} )->bstr;
}

1;

__END__

=head1 NAME

Math::RiceMath::Cgt::Dyadic - Exact dyadic rationals m / 2^k

=head1 SYNOPSIS

    use Math::RiceMath::Cgt::Dyadic;
    my $x = Math::RiceMath::Cgt::Dyadic->from_string('6/8');
    print $x->try_half;    # 3/8

=head1 DESCRIPTION

A dyadic rational in lowest terms: the numerator is a signed 64-bit integer and
the exponent is at most 62. Every operation is exact. The C<checked_*> methods
return undef when the result does not fit; the C<try_*> methods throw
C<Math::RiceMath::Cgt::Error::NoValue>. The objects are hashes with the fields
C<num> and C<exp>.

=head1 METHODS

=head2 new( $num, $exp )

The value C<$num / 2^$exp> in lowest terms. Throws C<InvalidInput> (C<exp>) when
the reduced exponent is above 62.

=head2 from_int( $n )

The integer C<$n>.

=head2 zero, one

The numbers 0 and 1.

=head2 from_string( $text )

Reads C<n> or C<n/d> with C<d> a power of two. Throws C<InvalidInput> (C<text>
or C<exp>).

=head2 numerator, exponent, is_integer, floor

Accessors of the value.

=head2 compare( $other )

Returns -1, 0 or 1. The operator C<< <=> >> is the same.

=head2 checked_add, checked_sub, checked_neg, checked_half

The result, or undef when it does not fit.

=head2 try_add, try_sub, try_neg, try_half

The result, or a thrown C<NoValue> error.

=head2 to_string

The text C<n> or C<n/d> with C<d = 2^k>.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

Licensed under MIT OR Apache-2.0, at your option.

=cut
