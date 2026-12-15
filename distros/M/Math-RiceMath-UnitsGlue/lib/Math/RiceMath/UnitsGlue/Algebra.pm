package Math::RiceMath::UnitsGlue::Algebra;

use strict;
use warnings;
use Math::BigInt;
use Math::RiceMath::UnitsGlue::Error;
use Math::RiceMath::UnitsGlue::Dimension;
use Math::RiceMath::UnitsGlue::Rational;
use Math::RiceMath::UnitsGlue::Unit;

my $ERR  = 'Math::RiceMath::UnitsGlue::Error';
my $RAT  = 'Math::RiceMath::UnitsGlue::Rational';
my $UNIT = 'Math::RiceMath::UnitsGlue::Unit';
my $CONV = 'Math::RiceMath::UnitsGlue::Conversion';

sub _invalid {
    my ( $name, $reason ) = @_;
    return "${ERR}::InvalidInput"->new( name => $name, reason => $reason )->throw;
}

sub _too_large {
    return
        "${ERR}::NoValue"
        ->new( reason => 'an exact result does not fit in its integer type' )->throw;
}

# An affine operand is refused with the name of the argument.
sub _linear {
    my ( $u, $name ) = @_;
    _invalid( $name, 'an affine unit (degC, degF) cannot enter a product, quotient, power or root' )
        if $u->is_affine;
    return;
}

# The pi powers are small; the i32 check of the Rust code is kept.
sub _pi_fit {
    my ($x) = @_;
    _too_large() if $x < -2147483648 || $x > 2147483647;
    return $x;
}

sub product {
    my ( $a, $b ) = @_;
    _linear( $a, 'a' );
    _linear( $b, 'b' );
    my $d  = $a->dimension->mul( $b->dimension );
    my $f  = $a->factor->checked_mul( $b->factor );
    my $pi = _pi_fit( $a->pi + $b->pi );
    return $UNIT->new( $d, $f, $pi );
}

sub quotient {
    my ( $a, $b ) = @_;
    _linear( $a, 'a' );
    _linear( $b, 'b' );
    my $d  = $a->dimension->div( $b->dimension );
    my $f  = $a->factor->checked_div( $b->factor );
    my $pi = _pi_fit( $a->pi - $b->pi );
    return $UNIT->new( $d, $f, $pi );
}

sub power {
    my ( $u, $k ) = @_;
    _linear( $u, 'u' );
    my $d  = $u->dimension->powi($k);
    my $f  = $u->factor->checked_powi($k);
    my $pi = _pi_fit( $u->pi * $k );
    return $UNIT->new( $d, $f, $pi );
}

# The exact n-th root of the non-negative integer text $x as a Math::BigInt, else undef.
sub _exact_root {
    my ( $x, $n ) = @_;
    my $big = Math::BigInt->new("$x");
    return $big if $n == 1;
    my $r = $big->copy->broot($n);
    return $r->copy->bpow($n)->bcmp($big) == 0 ? $r : undef;
}

sub root {
    my ( $u, $n ) = @_;
    _linear( $u, 'u' );
    _invalid( 'n', 'must be 1 or greater' ) if $n < 1;
    my $not_exact = 'the root of the unit is not exact';
    my $d         = eval { $u->dimension->pow_ratio( 1, $n ) };
    _invalid( 'u', $not_exact ) if !defined $d;
    _invalid( 'u', $not_exact ) if $u->pi % $n != 0;
    my $num = _exact_root( $u->factor->numer, $n );
    my $den = _exact_root( $u->factor->denom, $n );
    _invalid( 'u', $not_exact ) if !defined $num || !defined $den;
    return $UNIT->new( $d, $RAT->new( $num->bstr, $den->bstr ), int( $u->pi / $n ) );
}

sub factor_value {
    my ( $u, $type ) = @_;
    return $UNIT->can('factor_value')->( $u->factor, $u->pi, $type // 'f64' );
}

sub conversion {
    my ( $from, $to ) = @_;
    my $from_dim = join q{,}, @{ $from->dimension->{exponents} };
    my $to_dim   = join q{,}, @{ $to->dimension->{exponents} };
    if ( $from_dim ne $to_dim ) {
        "${ERR}::DimensionMismatch"->new( from => $from->dimension, to => $to->dimension )->throw;
    }
    my $ratio = $from->factor->checked_div( $to->factor );
    my $pi    = _pi_fit( $from->pi - $to->pi );
    if ( $pi != 0 && ( $from->is_affine || $to->is_affine ) ) {
        "${ERR}::NoValue"
            ->new( reason => 'the zero point of the conversion is not rational' )->throw;
    }
    my $zero
        = $to->offset->checked_mul( $to->factor )
        ->checked_div( $from->factor )
        ->checked_sub( $from->offset );
    return $CONV->new( $ratio, $pi, $zero );
}

1;

__END__

=head1 NAME

Math::RiceMath::UnitsGlue::Algebra - product, quotient, power, root, factor and conversion of units

=head1 SYNOPSIS

    my $area = Math::RiceMath::UnitsGlue::Algebra::power( $unit, 2 );

=head1 DESCRIPTION

A port of the Rust module C<algebra>, in the same operation order. Affine units
are refused by C<product(a, b)>, C<quotient(a, b)>, C<power(u, k)> and
C<root(u, n)> with C<InvalidInput> (the argument name). C<NoValue> follows when an
exponent or the reduced factor leaves its integer type or C<|pi| E<gt> 4>.
C<root> needs an exact integer root of both parts of the factor, of the
dimension and of the power of pi. C<factor_value(u, type)> gives the factor as
C<f64> (default) or C<f32>. C<conversion(from, to)> gives a
C<Math::RiceMath::UnitsGlue::Conversion> or throws C<DimensionMismatch> or
C<NoValue>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
