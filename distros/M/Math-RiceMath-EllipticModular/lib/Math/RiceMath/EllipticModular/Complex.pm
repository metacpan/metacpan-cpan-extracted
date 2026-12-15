package Math::RiceMath::EllipticModular::Complex;

use 5.020;
use strict;
use warnings;
## no critic (Subroutines::RequireArgUnpacking) -- one-line methods read $_[0] directly
## no critic (Subroutines::ProhibitBuiltinHomonyms) -- method names abs, exp, sqrt and sub are the public API

our $VERSION = 'v0.1.1';

my $INF = 9**9**9;

sub new {
    my ( $class, $re, $im ) = @_;
    $class = ref $class || $class;
    return bless { re => $re, im => $im }, $class;
}

sub from_real { my ( $class, $re ) = @_; return $class->new( $re, 0 ) }
sub zero      { return $_[0]->new( 0, 0 ) }
sub one       { return $_[0]->new( 1, 0 ) }
sub i         { return $_[0]->new( 0, 1 ) }

sub re { return $_[0]{re} }
sub im { return $_[0]{im} }

sub _is_nan { return $_[0] != $_[0] }

sub _is_neg { return $_[0] < 0 || sprintf( '%g', $_[0] ) eq '-0' }

# IEEE division: a zero divisor gives an infinity or a NaN, as in Rust.
sub _fdiv {
    my ( $x, $y ) = @_;
    return $x / $y           if $y != 0;
    return 9**9**9 - 9**9**9 if $x == 0 || _is_nan($x);
    return _is_neg($x) != _is_neg($y) ? -$INF : $INF;
}

sub _hypot {
    my ( $x, $y ) = ( CORE::abs $_[0], CORE::abs $_[1] );
    return $INF    if $x == $INF  || $y == $INF;
    return $x + $y if _is_nan($x) || _is_nan($y);
    ( $x, $y ) = ( $y, $x ) if $x < $y;
    return $x if $y == 0;
    my $r = $y / $x;
    return $x * CORE::sqrt( 1 + $r * $r );
}

sub conj { return $_[0]->new( $_[0]{re}, -$_[0]{im} ) }

sub scale { return $_[0]->new( $_[0]{re} * $_[1], $_[0]{im} * $_[1] ) }

sub norm_sqr { return $_[0]{re} * $_[0]{re} + $_[0]{im} * $_[0]{im} }

sub abs { return _hypot( $_[0]{re}, $_[0]{im} ) }

sub arg { return atan2 $_[0]{im}, $_[0]{re} }

sub is_finite {
    my ($z) = @_;
    return ( grep { !_is_nan($_) && CORE::abs($_) != $INF } $z->{re}, $z->{im} ) == 2 ? 1 : 0;
}

sub exp {
    my ($z) = @_;
    my $e = CORE::exp( $z->{re} );
    return $z->new( $e * cos $z->{im}, $e * sin $z->{im} );
}

sub ln {
    my ($z) = @_;
    my $r = $z->abs;
    return $z->new( $r == 0 ? -$INF : CORE::log($r), $z->arg );
}

sub sqrt {
    my ($z) = @_;
    my ( $re, $im ) = @{$z}{qw(re im)};
    return $z->new( 0, $im ) if $re == 0 && $im == 0;
    my $r = $z->abs;
    if ( $re >= 0 ) {
        my $t = CORE::sqrt( ( $r + $re ) * 0.5 );
        return $z->new( $t, _fdiv( $im, $t + $t ) );
    }
    my $t = CORE::sqrt( ( $r - $re ) * 0.5 );
    return $z->new( _fdiv( CORE::abs($im), $t + $t ), _is_neg($im) ? -$t : $t );
}

sub add { return $_[0]->new( $_[0]{re} + $_[1]{re}, $_[0]{im} + $_[1]{im} ) }

sub sub { return $_[0]->new( $_[0]{re} - $_[1]{re}, $_[0]{im} - $_[1]{im} ) }

sub mul {
    my ( $x, $y ) = @_;
    return $x->new( $x->{re} * $y->{re} - $x->{im} * $y->{im},
        $x->{re} * $y->{im} + $x->{im} * $y->{re} );
}

# Smith's scaled division.
sub div {
    my ( $x, $o ) = @_;
    if ( CORE::abs( $o->{re} ) >= CORE::abs( $o->{im} ) ) {
        my $r = _fdiv( $o->{im}, $o->{re} );
        my $d = $o->{re} + $o->{im} * $r;
        return $x->new( _fdiv( $x->{re} + $x->{im} * $r, $d ),
            _fdiv( $x->{im} - $x->{re} * $r, $d ) );
    }
    my $r = _fdiv( $o->{re}, $o->{im} );
    my $d = $o->{re} * $r + $o->{im};
    return $x->new( _fdiv( $x->{re} * $r + $x->{im}, $d ), _fdiv( $x->{im} * $r - $x->{re}, $d ) );
}

sub neg {
    my ($x) = @_;
    return $x->new( -$x->{re}, -$x->{im} );
}

sub eq_exact {
    my ( $x, $y ) = @_;
    return $x->{re} == $y->{re} && $x->{im} == $y->{im} ? 1 : 0;
}

1;

__END__

=head1 NAME

Math::RiceMath::EllipticModular::Complex - Complex number of two doubles

=head1 SYNOPSIS

    use Math::RiceMath::EllipticModular::Complex ();
    my $z = Math::RiceMath::EllipticModular::Complex->new( 3, 4 );
    print $z->abs;    # 5

=head1 DESCRIPTION

A hash based class with the fields C<re> and C<im>, in the operation order of the Rust
C<Complex>. Methods return new objects.

=head1 METHODS

=head2 new

C<new($re, $im)> builds a number.

=head2 from_real

C<from_real($re)> builds C<re + 0i>.

=head2 zero

The number 0.

=head2 one

The number 1.

=head2 i

The number i.

=head2 re

The real part.

=head2 im

The imaginary part.

=head2 conj

The conjugate.

=head2 scale

Multiplies both parts by a real number.

=head2 norm_sqr

C<re^2 + im^2>.

=head2 abs

The modulus.

=head2 arg

The argument in C<(-pi, pi]>.

=head2 is_finite

True when both parts are finite.

=head2 exp

The complex exponential.

=head2 ln

The principal logarithm.

=head2 sqrt

The principal square root, with the side of the branch cut kept.

=head2 add

The sum.

=head2 sub

The difference.

=head2 mul

The product.

=head2 div

The quotient (Smith's scaled division).

=head2 neg

The negation.

=head2 eq_exact

True when both parts are equal.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice.

Licensed under MIT OR Apache-2.0, at your option.

=cut
