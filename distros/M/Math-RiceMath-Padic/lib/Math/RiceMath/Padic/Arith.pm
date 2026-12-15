package Math::RiceMath::Padic::Arith;

use strict;
use warnings;

use Exporter 'import';
use Math::BigInt ();
use Math::RiceMath::Padic::Error;
use Math::RiceMath::Padic::Padic;

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(add sub_ neg mul div inverse pow);

my $PADIC = 'Math::RiceMath::Padic::Padic';

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Padic::Error::InvalidInput->throw( name => $name, reason => $reason );
}

sub _no_value {
    my ($reason) = @_;
    return Math::RiceMath::Padic::Error::NoValue->throw( reason => $reason );
}

sub _same_prime {
    my ( $a, $b ) = @_;
    return 1 if $a->prime == $b->prime;
    return _invalid( 'b', 'must have the same prime as a' );
}

# Products and powers go through Math::BigInt so no digit is lost; the result is a native integer.
sub _mul_mod {
    my ( $x, $y, $m ) = @_;
    return 0 + Math::BigInt->new("$x")->bmul("$y")->bmod("$m")->bstr;
}

sub _pow_mod {
    my ( $x, $e, $m ) = @_;
    return 0 + Math::BigInt->new("$x")->bmodpow( "$e", "$m" )->bstr;
}

# The inverse of a modulo m, or undef when gcd(a, m) > 1.
sub _inv_mod {
    my ( $x, $m ) = @_;
    return 0 if $m == 1;
    my $inv = Math::BigInt->new("$x")->bmodinv("$m");
    return if $inv->is_nan;
    return 0 + $inv->bstr;
}

sub _modulus {
    my ( $x, $prec ) = @_;
    return $PADIC->can('_prime_power')->( $x->prime, $prec )
        // _no_value('precision exceeds the modulus bound');
}

# The valuation, checked in big integers against MAX_VALUATION.
sub _valuation {
    my ($v) = @_;
    my $max = Math::RiceMath::Padic::Padic::MAX_VALUATION();
    if ( $v->copy->babs->bcmp($max) > 0 ) {
        _no_value('the valuation is outside +-MAX_VALUATION');
    }
    return 0 + $v->bstr;
}

sub _big {
    my ($n) = @_;
    return Math::BigInt->new("$n");
}

sub add {
    my ( $a, $b ) = @_;
    _same_prime( $a, $b );
    my $p = $a->prime;
    my $absolute
        = $a->absolute_precision < $b->absolute_precision
        ? $a->absolute_precision
        : $b->absolute_precision;
    my $w = $a->valuation < $b->valuation ? $a->valuation : $b->valuation;
    return $PADIC->normalized( $p, $absolute, 0, 0 ) if $w >= $absolute;
    my $r   = $absolute - $w;
    my $m   = _modulus( $a, $r );
    my $sum = 0;

    for my $t ( $a, $b ) {
        next if $t->is_zero || $t->valuation >= $absolute;
        $sum = ( $sum + _mul_mod( $t->unit, _pow_mod( $p, $t->valuation - $w, $m ), $m ) ) % $m;
    }
    return $PADIC->normalized( $p, $w, $sum, $r );
}

sub sub_ {
    my ( $a, $b ) = @_;
    _same_prime( $a, $b );
    return add( $a, neg($b) );
}

sub neg {
    my ($x) = @_;
    return $x if $x->is_zero;
    my $m = $PADIC->can('_prime_power')->( $x->prime, $x->precision ) // 1;
    return $PADIC->normalized( $x->prime, $x->valuation, $m - $x->unit, $x->precision );
}

sub mul {
    my ( $a, $b ) = @_;
    _same_prime( $a, $b );
    my $v = _valuation( _big( $a->valuation )->badd( $b->valuation ) );
    return $PADIC->normalized( $a->prime, $v, 0, 0 ) if $a->is_zero || $b->is_zero;
    my $r = $a->precision < $b->precision ? $a->precision : $b->precision;
    my $m = _modulus( $a, $r );
    return $PADIC->normalized( $a->prime, $v, _mul_mod( $a->unit, $b->unit, $m ), $r );
}

sub div {
    my ( $a, $b ) = @_;
    _same_prime( $a, $b );
    _no_value('division by zero') if $b->is_zero;
    my $v = _valuation( _big( $a->valuation )->bsub( $b->valuation ) );
    return $PADIC->normalized( $a->prime, $v, 0, 0 ) if $a->is_zero;
    my $r    = $a->precision < $b->precision ? $a->precision : $b->precision;
    my $m    = _modulus( $a, $r );
    my $unit = _inv_mod( $b->unit, $m ) // _no_value('unit has no inverse');
    return $PADIC->normalized( $a->prime, $v, _mul_mod( $a->unit, $unit, $m ), $r );
}

sub inverse {
    my ($x) = @_;
    _no_value('inverse of zero') if $x->is_zero;
    my $m    = _modulus( $x, $x->precision );
    my $unit = _inv_mod( $x->unit, $m ) // _no_value('unit has no inverse');
    return $PADIC->normalized( $x->prime, -$x->valuation, $unit, $x->precision );
}

sub pow {
    my ( $x, $e ) = @_;
    _no_value('zero requires a positive exponent') if $x->is_zero && $e <= 0;
    my $v = _valuation( _big($e)->bmul( $x->valuation ) );
    return $PADIC->normalized( $x->prime, $v, 0, 0 ) if $x->is_zero;
    my $m    = _modulus( $x, $x->precision );
    my $unit = $x->unit;
    if ( $e < 0 ) {
        $unit = _inv_mod( $unit, $m ) // _no_value('unit has no inverse');
    }
    my $n = _big($e)->babs->bstr;
    return $PADIC->normalized( $x->prime, $v, _pow_mod( $unit, $n, $m ), $x->precision );
}

1;

__END__

=head1 NAME

Math::RiceMath::Padic::Arith - field arithmetic of p-adic values

=head1 SYNOPSIS

    use Math::RiceMath::Padic::Arith qw(add mul);
    my $s = add( $x, $y );

=head1 DESCRIPTION

A port of C<src/arith.rs>. Every sub takes C<Math::RiceMath::Padic::Padic>
objects and builds its result with C<normalized>, in the same order of
operations as the Rust code. Products and powers use C<Math::BigInt>, so the
digits equal the Rust C<u64> values. Two-argument subs throw C<InvalidInput>
named C<b> when the primes differ.

=head1 FUNCTIONS

=head2 add

C<add( $a, $b )>: the sum, known to the smaller absolute precision.

=head2 sub_

C<sub_( $a, $b )>: the difference C<add( $a, neg($b) )>. The Rust name is
C<sub>; a Perl sub cannot have that name, so the port uses C<sub_>.

=head2 neg

C<neg( $x )>: the additive inverse; a zero stays the same.

=head2 mul

C<mul( $a, $b )>: the product, with the smaller relative precision. Throws
C<NoValue> when the valuation is out of range.

=head2 div

C<div( $a, $b )>: the quotient. Throws C<NoValue> when C<$b> is a zero.

=head2 inverse

C<inverse( $x )>: the multiplicative inverse. Throws C<NoValue> for a zero.

=head2 pow

C<pow( $x, $e )>: the integer power for any 64-bit exponent.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

MIT OR Apache-2.0

=cut
