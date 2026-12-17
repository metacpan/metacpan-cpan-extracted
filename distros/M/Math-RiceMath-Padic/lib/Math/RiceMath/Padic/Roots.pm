package Math::RiceMath::Padic::Roots;
use strict;
use warnings;
use integer;
use Exporter 'import';
use Math::BigInt ();
use Math::RiceMath::Padic::Padic;
use Math::RiceMath::Padic::Error;
use Math::RiceMath::Padic::Arith   ();
use Math::RiceMath::Padic::Convert ();
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(sqrt is_square teichmuller hilbert_symbol square_class
    form_discriminant hasse_invariant is_isotropic);
my $P = 'Math::RiceMath::Padic::Padic';

sub _invalid {
    my ($name) = @_;
    return Math::RiceMath::Padic::Error::InvalidInput->throw(
        name   => $name,
        reason => 'outside supported range'
    );
}

sub _no_value {
    return Math::RiceMath::Padic::Error::NoValue->throw( reason => 'value cannot be resolved' );
}

sub _power {
    my ( $p, $r ) = @_;
    return $P->can('_prime_power')->( $p, $r );
}

sub _pow_mod {
    my ( $a, $b, $m ) = @_;
    return 0 + Math::BigInt->new($a)->bmodpow( $b, $m )->bstr;
}

sub _mul_mod {
    my ( $a, $b, $m ) = @_;
    return 0 + Math::BigInt->new($a)->bmul($b)->bmod($m)->bstr;
}

sub _non_residue {
    my ( $a, $p ) = @_;
    return _pow_mod( $a % $p, ( $p - 1 ) / 2, $p ) != 1 ? 1 : 0;
}

sub _least_non_residue {
    my ($p) = @_;
    my $z = 2;
    $z++ while !_non_residue( $z, $p );
    return $z;
}

sub _tonelli {
    my ( $u, $p ) = @_;
    my ( $q, $s ) = ( $p - 1, 0 );
    while ( $q % 2 == 0 ) { $q /= 2; $s++ }
    my $c = _pow_mod( _least_non_residue($p), $q, $p );
    my $y = _pow_mod( $u, ( $q + 1 ) / 2, $p );
    my $t = _pow_mod( $u, $q, $p );
    while ( $t != 1 ) {
        my ( $i, $power ) = ( 0, $t );
        while ( $power != 1 ) { $power = _mul_mod( $power, $power, $p ); $i++ }
        my $b = _pow_mod( $c, 1 << ( $s - $i - 1 ), $p );
        $y = _mul_mod( $y, $b, $p );
        $c = _mul_mod( $b, $b, $p );
        $t = _mul_mod( $t, $c, $p );
        $s = $i;
    }
    return $y;
}

sub is_square {
    my ($x) = @_;
    return 1 if $x->is_zero;
    return 0 if $x->valuation % 2;
    if ( $x->prime == 2 ) {
        _no_value() if $x->precision < 3;
        return $x->unit % 8 == 1 ? 1 : 0;
    }
    return _non_residue( $x->unit, $x->prime ) ? 0 : 1;
}

sub sqrt {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- public Rust API name
    my ($x) = @_;
    my ( $p, $v, $u, $r ) = ( $x->prime, $x->valuation, $x->unit, $x->precision );
    return $P->normalized( $p, $v / 2 + ( $v > 0 && $v % 2 ? 1 : 0 ), 0, 0 )
        if $x->is_zero;
    _no_value() if !is_square($x);
    my $y = 1;
    if ( $p == 2 ) {
        for my $k ( 3 .. $r - 1 ) {
            my $m = 1 << ( $k + 1 );
            $y += 1 << ( $k - 1 ) if _mul_mod( $y, $y, $m ) != $u % $m;
        }
        return $P->normalized( $p, $v / 2, $y, $r - 1 );
    }
    $y = _tonelli( $u % $p, $p );
    my $m = _power( $p, $r );
    for ( my $digits = 1; $digits < $r; $digits *= 2 ) {
        my $inv = Math::BigInt->new($y)->bmodinv($m);
        _no_value() if $inv->is_nan;
        $y = _mul_mod( ( $y + _mul_mod( $u, $inv, $m ) ) % $m, ( $m + 1 ) / 2, $m );
    }
    $y = $m - $y if $y % $p > ( $p - 1 ) / 2;
    return $P->normalized( $p, $v / 2, $y, $r );
}

sub teichmuller {
    my ( $p, $a, $prec ) = @_;
    $P->can('_check_prime')->( 'p', $p );
    _invalid('a') if Math::BigInt->new($a) >= $p;
    my $m = _power( $p, $prec );
    _invalid('prec') if $prec < 1 || !defined $m;
    my $t = $a;
    $t = _pow_mod( $t, $p, $m ) for 1 .. $prec - 1;
    return $P->normalized( $p, 0, $t, $prec );
}

sub hilbert_symbol {
    my ( $a, $b ) = @_;
    my $p = $a->prime;
    _invalid('b') if $b->prime != $p;
    _no_value()   if $a->is_zero || $b->is_zero;
    my ( $al, $be ) = ( abs( $a->valuation ) % 2, abs( $b->valuation ) % 2 );
    my ( $u, $v ) = ( $a->unit, $b->unit );
    my $sum;
    if ( $p == 2 ) {
        _no_value() if $a->precision < 3 || $b->precision < 3;
        $sum
            = ( ( $u % 4 ) / 2 ) * ( ( $v % 4 ) / 2 )
            + $al * ( $v % 8 == 3 || $v % 8 == 5 ? 1 : 0 )
            + $be * ( $u % 8 == 3 || $u % 8 == 5 ? 1 : 0 );
    }
    else {
        $sum
            = $al * $be * ( ( ( $p - 1 ) / 2 ) % 2 )
            + $be * _non_residue( $u, $p )
            + $al * _non_residue( $v, $p );
    }
    return $sum % 2 ? -1 : 1;
}

sub square_class {
    my ($x) = @_;
    _no_value() if $x->is_zero;
    my ( $p, $u ) = ( $x->prime, $x->unit );
    my $class;
    if ( $p == 2 ) {
        _no_value() if $x->precision < 3;
        my %classes = ( 1 => 1, 3 => -5, 5 => 5, 7 => -1 );
        $class = $classes{ $u % 8 };
    }
    else {
        $class = _non_residue( $u, $p ) ? _least_non_residue($p) : 1;
    }
    return Math::BigInt->new($class)->bmul( $x->valuation % 2 ? $p : 1 )->bstr;
}

sub _check_form {
    my ($diag) = @_;
    _invalid('diag') if !@{$diag} || @{$diag} > 8;
    my $first = $diag->[0];
    _invalid('diag') if grep { $_->prime != $first->prime } @{$diag};
    square_class($_) for @{$diag};
    return $first;
}

sub form_discriminant {
    my ($diag) = @_;
    my $d = _check_form($diag);
    $d = Math::RiceMath::Padic::Arith::mul( $d, $diag->[$_] ) for 1 .. $#{$diag};
    return square_class($d);
}

sub hasse_invariant {
    my ($diag) = @_;
    _check_form($diag);
    my $eps = 1;
    for my $i ( 0 .. $#{$diag} ) {
        $eps *= hilbert_symbol( $diag->[$i], $diag->[$_] ) for $i + 1 .. $#{$diag};
    }
    return $eps;
}

sub is_isotropic {
    my ($diag) = @_;
    my $first = _check_form($diag);
    return 0 if @{$diag} == 1;
    return 1 if @{$diag} >= 5;
    my ( $p, $r ) = ( $first->prime, $first->precision );
    my $minus_one = Math::RiceMath::Padic::Arith::neg( $P->new( $p, 0, 1, $r ) );
    my $d         = form_discriminant($diag);
    my $eps       = hasse_invariant($diag);
    return $d == square_class($minus_one) ? 1 : 0 if @{$diag} == 2;

    if ( @{$diag} == 3 ) {
        my $minus_d
            = Math::RiceMath::Padic::Convert::from_rational( $p, -Math::BigInt->new($d), 1, $r );
        return hilbert_symbol( $minus_one, $minus_d ) == $eps ? 1 : 0;
    }
    return $d != 1 || $eps == hilbert_symbol( $minus_one, $minus_one ) ? 1 : 0;
}
1;
__END__

=head1 NAME

Math::RiceMath::Padic::Roots - square roots, square classes and quadratic forms

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Padic::Convert qw(from_integer);
    use Math::RiceMath::Padic::Roots qw(is_square);
    print is_square( from_integer( 5, 4, 4 ) ), "\n";

=head1 DESCRIPTION

The functions of this module find square roots, square classes and Hilbert symbols. See L<Math::RiceMath::Padic> for the full guide.

=head1 FUNCTIONS

C<sqrt($x)> returns the chosen root: the smaller residue modulo an odd prime,
or C<1 mod 4> at 2. Odd primes retain relative precision; binary roots lose
one digit and need at least three input digits. A zero has ceiling half its
absolute precision. Odd valuations and nonsquare units throw C<NoValue>.

C<is_square($x)> returns 1 or 0. Zeros are squares; odd valuations are not.
Even binary valuations need three relative digits or throw C<NoValue>.

C<teichmuller($p,$a,$prec)> lifts C<0 E<lt>= a E<lt> p> to a root of unity,
or the zero C<O(p^prec)>. Checks prime, residue and precision in that order;
C<prec E<gt>= 1> and C<p^prec E<lt>= 2^62>, else C<InvalidInput>.

C<hilbert_symbol($a,$b)> returns 1 or -1 for nonzero values of one prime.
A prime mismatch throws C<InvalidInput> naming C<b>. Zeros and binary
precision below three throw C<NoValue>.

C<square_class($x)> gives one of C<1,n,p,np> for odd primes, with C<n> the
least nonresidue; at 2 it gives one of C<+-1,+-5,+-2,+-10>. Zeros and binary
precision below three throw C<NoValue>. Large results retain exact digits.

C<form_discriminant(\@diag)> gives the determinant square class using capped
relative precision and checked product valuations.
C<hasse_invariant(\@diag)> multiplies the Hilbert symbols of all pairs.
C<is_isotropic(\@diag)> returns 1 when the form has a nonzero zero vector.
All three require 1 to 8 nonzero entries of one prime, with at least three
binary digits. Length and prime errors throw C<InvalidInput> naming C<diag>;
zeros, insufficient binary precision and determinant valuation overflow
throw C<NoValue>. Hasse invariants do not multiply valuations.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

MIT OR Apache-2.0

=cut
