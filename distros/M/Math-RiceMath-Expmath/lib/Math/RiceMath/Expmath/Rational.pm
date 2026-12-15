package Math::RiceMath::Expmath::Rational;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Math::BigInt;
use Math::RiceMath::Expmath::Error;
our @EXPORT_OK = qw(farey_neighbors simplest_between best_rational rational_within);

my $LIMIT   = 1_073_741_824;
my $TWO_31  = Math::BigInt->new(2)**31;
my $I64_MAX = Math::BigInt->new('9223372036854775807');
my $I64_MIN = Math::BigInt->new('-9223372036854775808');
my $U32_MAX = Math::BigInt->new('4294967295');

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Expmath::Error::InvalidInput->throw( name => $name, reason => $reason );
}

sub _no_value {
    my ($reason) = @_;
    return Math::RiceMath::Expmath::Error::NoValue->throw( reason => $reason );
}

sub _big { my ($v) = @_; return Math::BigInt->new("$v"); }

sub _is_int { my ($v) = @_; return defined $v && "$v" =~ /\A-?[0-9]+\z/xms; }

sub _check_finite {
    my ( $name, $v ) = @_;
    return if defined $v && $v == $v && abs($v) < 9**9**9;
    return _invalid( $name, 'must be finite' );
}

# Exact value of a finite double as (numerator, shift): v = m / 2^s.
sub _binary_fraction {
    my ($v)    = @_;
    my $bits   = unpack 'Q>', pack 'd>', $v;
    my $biased = ( $bits >> 52 ) & 0x7ff;
    my $frac   = $bits & ( ( 1 << 52 ) - 1 );
    my ( $m, $e ) = $biased == 0 ? ( $frac, -1074 ) : ( $frac | ( 1 << 52 ), $biased - 1075 );
    return ( Math::BigInt->bzero, 0 ) if $m == 0;
    while ( ( $m & 1 ) == 0 ) { $m >>= 1; $e++; }
    my $signed = Math::BigInt->new($m);
    $signed->bneg if $v < 0;
    return $e >= 0 ? ( $signed * Math::BigInt->new(2)**$e, 0 ) : ( $signed, -$e );
}

# Checks the magnitude range and decomposes the exact binary input.
sub _exact_x {
    my ($x) = @_;
    my $a = abs $x;
    _no_value('x is outside the range 2^-30 <= |x| < 2^30')
        if $a > 0 && ( $a < 1 / $LIMIT || $a >= $LIMIT );
    return _binary_fraction($x);
}

# Converts an exact result to the public integer ranges.
sub _output {
    my ( $p, $q ) = @_;
    _no_value('numerator is outside i64')   if $p > $I64_MAX || $p < $I64_MIN;
    _no_value('denominator is outside u32') if $q < 0        || $q > $U32_MAX;
    return ( $p->bstr, $q->bstr );
}

sub _gcd {
    my ( $x, $y ) = @_;
    $x = abs $x;
    ( $x, $y ) = ( $y, $x % $y ) while $y != 0;
    return $x;
}

# Left neighbor construction: returns (a, b) with q*a - p*b = -1 and 1 <= b <= q.
sub _bezout_left {
    my ( $p, $q ) = @_;
    my ( $old_r, $r, $old_s, $s ) = ( $p->copy, $q->copy, _big(1), _big(0) );
    while ( $r != 0 ) {
        my $k = $old_r / $r;
        ( $old_r, $r ) = ( $r, $old_r - $k * $r );
        ( $old_s, $s ) = ( $s, $old_s - $k * $s );
    }
    my $bz = ( $old_r < 0 ? -$old_s : $old_s ) % $q;
    $bz = $q->copy if $bz == 0;
    return ( ( $p * $bz - 1 ) / $q, $bz );
}

sub _neighbor {
    my ( $a, $b, $p, $q, $n ) = @_;
    my $t = ( $n - $b ) / $q;
    return _output( $a + $t * $p, $b + $t * $q );
}

sub farey_neighbors {
    my ( $p, $q, $n ) = @_;
    _invalid( 'q', 'must be positive' ) if !_is_int($q) || _big($q) < 1 || _big($q) > $U32_MAX;
    _invalid( 'p', 'must be reduced and have magnitude at most 2^31' )
        if !_is_int($p) || abs( _big($p) ) > $TWO_31 || _gcd( _big($p), _big($q) ) != 1;
    ( $p, $q ) = ( _big($p), _big($q) );
    _invalid( 'n', 'must be in q..=2^31' ) if !_is_int($n) || _big($n) < $q || _big($n) > $TWO_31;
    $n = _big($n);
    my ( $a, $b ) = _bezout_left( $p, $q );
    my @lower = _neighbor( $a, $b, $p, $q, $n );
    my ( $na, $nb ) = _bezout_left( -$p, $q );
    my @upper = _neighbor( -$na, $nb, $p, $q, $n );
    return ( @lower, @upper );
}

sub _positive_int {
    my ( $name, $v ) = @_;
    return _invalid( $name, 'must be positive' )
        if !_is_int($v) || _big($v) < 1 || _big($v) > $U32_MAX;
    return _big($v);
}

sub _numerator {
    my ( $name, $v, $reason ) = @_;
    return _invalid( $name, $reason ) if !_is_int($v) || abs( _big($v) ) > $TWO_31;
    return _big($v);
}

sub simplest_between {
    my ( $p1, $q1, $p2, $q2 ) = @_;
    $q1 = _positive_int( 'q1', $q1 );
    $q2 = _positive_int( 'q2', $q2 );
    $p1 = _numerator( 'p1', $p1, 'magnitude must be at most 2^31' );
    $p2 = _numerator( 'p2', $p2, 'must define a larger endpoint and magnitude at most 2^31' );
    _invalid( 'p2', 'must define a larger endpoint and magnitude at most 2^31' )
        if $p1 * $q2 >= $p2 * $q1;
    return _between( $p1, $q1, $p2, $q2 );
}

sub _between {
    my ( $lo, $ld, $hi, $hd ) = @_;
    if ( $hi <= 0 ) {
        my ( $p, $q ) = _between( -$hi, $hd, -$lo, $ld );
        return _output( -_big($p), _big($q) );
    }
    my $first = $lo / $ld + 1;
    my $top   = $hi / $hd - ( ( $hi % $hd ) == 0 ? 1 : 0 );
    if ( $first <= $top ) {
        my $integer = $first <= 0 && $top >= 0 ? 0 : $top < 0 ? $top : $first;
        return _output( _big($integer), _big(1) );
    }
    my ( $p, $q ) = _positive_open( $lo, $ld, $hi, $hd );
    return _output( $p, $q );
}

# Simplest fraction strictly inside (lo/ld, hi/hd); returns BigInt (p, q).
sub _positive_open {
    my ( $lo, $ld, $hi, $hd ) = @_;
    return ( $lo / $ld + 1, _big(1) ) if $hd == 0;
    my $lf    = $lo / $ld;
    my $first = $lf + 1;
    my $top   = $hi / $hd - ( ( $hi % $hd ) == 0 ? 1 : 0 );
    return ( $first, _big(1) ) if $first <= $top;
    my $upper = $hi - $lf * $hd;
    my $lower = $lo - $lf * $ld;
    my ( $ip, $iq )
        = _positive_open( $hd, $upper, $lower == 0 ? ( _big(1), _big(0) ) : ( $ld, $lower ) );
    return ( $lf * $ip + $iq, $ip );
}

sub best_rational {
    my ( $x, $max_den ) = @_;
    _check_finite( 'x', $x );
    _invalid( 'max_den', 'must be in 1..=2^31' )
        if !_is_int($max_den) || _big($max_den) < 1 || _big($max_den) > $TWO_31;
    my ( $m, $s ) = _exact_x($x);
    my $d     = Math::BigInt->new(2)**$s;
    my $bound = _big($max_den);
    return _output( $m, $d ) if $d <= $bound;
    my ( $n, $r ) = ( $m->copy, $d->copy );
    my ( $p0, $q0, $p1, $q1 ) = ( _big(0), _big(1), _big(1), _big(0) );

    while (1) {
        my $a = $n / $r;
        my ( $p2, $q2 ) = ( $a * $p1 + $p0, $a * $q1 + $q0 );
        last if $q2 > $bound;
        ( $p0, $q0, $p1, $q1 ) = ( $p1, $q1, $p2, $q2 );
        ( $n, $r ) = ( $r, $n % $r );
    }
    my $t = ( $bound - $q0 ) / $q1;
    my ( $p, $q ) = ( $p0 + $t * $p1, $q0 + $t * $q1 );
    my $err_p = abs( $m * $q - $p * $d ) * $q1;
    my $err_n = abs( $m * $q1 - $p1 * $d ) * $q;
    my $first
        = $err_p < $err_n || ( $err_p == $err_n && ( $q < $q1 || ( $q == $q1 && $p < $p1 ) ) );
    return $first ? _output( $p, $q ) : _output( $p1, $q1 );
}

sub rational_within {
    my ( $x, $tol ) = @_;
    _check_finite( 'x',   $x );
    _check_finite( 'tol', $tol );
    _invalid( 'tol', 'must be in [2^-30, 2^30]' ) if $tol < 1 / $LIMIT || $tol > $LIMIT;
    my ( $m, $s )  = _exact_x($x);
    my ( $t, $ts ) = _binary_fraction($tol);
    my $common = $s > $ts ? $s : $ts;
    my $d      = Math::BigInt->new(2)**$common;
    my $center = $m * Math::BigInt->new(2)**( $common - $s );
    my $radius = $t * Math::BigInt->new(2)**( $common - $ts );
    my ( $lo, $hi ) = ( $center - $radius, $center + $radius );
    my $ceil_lo  = -( ( -$lo ) / $d );
    my $floor_hi = $hi / $d;

    if ( $ceil_lo <= $floor_hi ) {
        my $nearest = $center / $d + ( 2 * ( $center % $d ) > $d ? 1 : 0 );
        $nearest = $ceil_lo  if $nearest < $ceil_lo;
        $nearest = $floor_hi if $nearest > $floor_hi;
        return _output( $nearest, _big(1) );
    }
    return _simplest( $lo, $d, $hi, $d );
}

# Descends by floor and reciprocal, accumulating the convergent recurrence.
sub _simplest {
    my ( $lo, $ld, $hi, $hd ) = @_;
    my ( $p0, $q0, $p1, $q1 ) = ( _big(0), _big(1), _big(1), _big(0) );
    while (1) {
        my $f         = $lo / $ld;
        my $remainder = $lo % $ld;
        my $terminal  = $remainder == 0 ? $f : $f < $hi / $hd ? $f + 1 : undef;
        return _output( $terminal * $p1 + $p0, $terminal * $q1 + $q0 ) if defined $terminal;
        ( $p0, $q0, $p1, $q1 ) = ( $p1, $q1, $f * $p1 + $p0, $f * $q1 + $q0 );
        ( $lo, $ld, $hi, $hd ) = ( $hd, $hi - $f * $hd, $ld, $remainder );
    }
    return;
}

1;
__END__

=head1 NAME

Math::RiceMath::Expmath::Rational - Rational approximations and Farey neighbors

=head1 SYNOPSIS

    use Math::RiceMath::Expmath::Rational qw(best_rational);
    my ( $p, $q ) = best_rational( 3.141592653589793, 113 );

=head1 DESCRIPTION

Results are lists of decimal digit strings, exact as in the Rust crate.

=head2 farey_neighbors(p, q, n)

Returns C<(lp, lq, rp, rq)>, the left and right neighbors of reduced p/q among fractions with denominator at most n. Throws InvalidInput for q, p or n, in that order.

=head2 simplest_between(p1, q1, p2, q2)

Returns C<(p, q)>, the fraction with the smallest denominator strictly between p1/q1 and p2/q2; an interval holding integers gives the one nearest zero. Throws InvalidInput for denominators, numerator ranges or interval order.

=head2 best_rational(x, max_den)

Returns C<(p, q)>, the fraction nearest to the exact binary value of finite x with C<1 E<lt>= q E<lt>= max_den>. x is zero or C<2^-30 E<lt>= |x| E<lt> 2^30>, max_den in C<1..2^31>. Throws InvalidInput for x or max_den, or NoValue for x out of range.

=head2 rational_within(x, tol)

Returns C<(p, q)>, the fraction with the smallest denominator within the closed interval C<[x - tol, x + tol]>. tol is in C<[2^-30, 2^30]>. Throws InvalidInput for x or tol, or NoValue for x out of range.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
