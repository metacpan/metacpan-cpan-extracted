package Math::RiceMath::Dimensional::Rational;

use 5.020;
use strict;
use warnings;
use Math::BigInt;
use Math::RiceMath::Dimensional::Error;

our $VERSION = 'v0.1.2';

my $E    = 'Math::RiceMath::Dimensional::Error';
my @I64  = map { Math::BigInt->new($_) } '-9223372036854775808', '9223372036854775807';
my @I128 = ( Math::BigInt->new(-2)->bpow(127), Math::BigInt->new(2)->bpow(127)->bsub(1) );

sub _fits {
    my ( $v, $range ) = @_;
    return $v->bcmp( $range->[0] ) >= 0 && $v->bcmp( $range->[1] ) <= 0;
}

sub _too_large {
    return ( $E . '::NoValue' )
        ->throw( reason => 'an exact result does not fit in its integer type' );
}

sub _wide { my ($v) = @_; return _fits( $v, \@I128 ) ? $v : _too_large() }

sub _reduce {
    my ( $class, $num, $den ) = @_;
    if ( $den->is_zero ) {
        ( $E . '::InvalidInput' )->throw( name => 'divisor', reason => 'must not be 0' );
    }
    my $g = Math::BigInt::bgcd( $num->copy->babs, $den->copy->babs );
    my ( $n, $d ) = ( scalar $num->copy()->bdiv($g), scalar $den->copy()->bdiv($g) );
    ( $n, $d ) = ( $n->bneg, $d->bneg ) if $d->is_neg;
    _too_large() if grep { !_fits( $_, \@I64 ) } $n, $d;
    return bless { num => 0 + $n->bstr(), den => 0 + $d->bstr() }, $class;
}

sub _big {
    my @parts = @_;
    return map { Math::BigInt->new("$_") } @parts;
}

sub new { my ( $class, $num, $den ) = @_; return $class->_reduce( _big( $num, $den ) ) }

sub from_int   { my ( $class, $n ) = @_; return bless { num => 0 + $n, den => 1 }, $class }
sub zero       { my ($class) = @_; return $class->from_int(0) }
sub one        { my ($class) = @_; return $class->from_int(1) }
sub numer      { my ($self)  = @_; return $self->{num} }
sub denom      { my ($self)  = @_; return $self->{den} }
sub is_zero    { my ($self)  = @_; return $self->{num} == 0 }
sub is_integer { my ($self)  = @_; return $self->{den} == 1 }

# The four operands a/b and c/d, as big integers.
sub _parts { my ( $s, $o ) = @_; return _big( @{$s}{qw(num den)}, @{$o}{qw(num den)} ) }

sub _combine {
    my ( $self, $other, $f ) = @_;
    return ref($self)->_reduce( $f->( _parts( $self, $other ) ) );
}

sub checked_add {
    my ( $self, $other ) = @_;
    return _combine( $self, $other, sub { ( $_[0] * $_[3] + $_[2] * $_[1], $_[1] * $_[3] ) } );
}

sub checked_sub {
    my ( $self, $other ) = @_;
    return _combine( $self, $other, sub { ( $_[0] * $_[3] - $_[2] * $_[1], $_[1] * $_[3] ) } );
}

sub checked_mul {
    my ( $self, $other ) = @_;
    return _combine( $self, $other, sub { ( $_[0] * $_[2], $_[1] * $_[3] ) } );
}

sub checked_div {
    my ( $self, $other ) = @_;
    return _combine( $self, $other, sub { ( $_[0] * $_[3], $_[1] * $_[2] ) } );
}
sub checked_neg { my ($s) = @_; return ref($s)->zero->checked_sub($s) }

sub sub_mul {
    my ( $self, $f, $p )  = @_;
    my ( $a, $b, $c, $d ) = _parts( $self, $f );
    my ( $e, $g )         = _big( @{$p}{qw(num den)} );
    my $den = _wide( $d * $g );
    my $num = _wide( _wide( $a * $den ) - _wide( _wide( $c * $e ) * $b ) );
    return ref($self)->_reduce( $num, _wide( $b * $den ) );
}

sub equals {
    my ( $self, $other ) = @_;
    return $self->{num} == $other->{num} && $self->{den} == $other->{den};
}

sub to_string {
    my ($self) = @_;
    return $self->{den} == 1 ? "$self->{num}" : "$self->{num}/$self->{den}";
}

1;

__END__
=head1 NAME

Math::RiceMath::Dimensional::Rational - Reduced exact rationals; C<NoValue> outside 64 bits, C<InvalidInput> for a zero divisor

=head1 SYNOPSIS

 use Math::RiceMath::Dimensional::Rational; my $r = Math::RiceMath::Dimensional::Rational->new(1, 2); print $r->to_string;

=head1 DESCRIPTION

Store reduced exact fractions with positive denominators and i64 parts. See L<Math::RiceMath::Dimensional/Math::RiceMath::Dimensional::Rational> for call forms, inputs, results, errors and examples.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0.

=cut
