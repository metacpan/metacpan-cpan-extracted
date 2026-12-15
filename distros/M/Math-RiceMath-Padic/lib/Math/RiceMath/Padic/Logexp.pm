package Math::RiceMath::Padic::Logexp;
use strict;
use warnings;
use integer;
use Exporter 'import';
use Math::BigInt ();
use Math::RiceMath::Padic::Padic;
use Math::RiceMath::Padic::Roots qw(teichmuller);
use Math::RiceMath::Padic::Arith ();
our @EXPORT_OK
    = qw(log exp principal_unit unit_power principal_root nth_root_count is_nth_power nth_root);
my $P = 'Math::RiceMath::Padic::Padic';
my $A = 'Math::RiceMath::Padic::Arith';
sub _no      { return $P->can('_no_value')->('value cannot be resolved') }
sub _invalid { my ($n) = @_; return $P->can('_invalid')->( $n, 'outside supported range' ) }
sub _mod     { my ( $p, $r )     = @_; return $P->can('_prime_power')->( $p, $r ) // _no() }
sub _mul     { my ( $x, $y, $m ) = @_; return $A->can('_mul_mod')->( $x, $y, $m ); }
sub _pow     { my ( $x, $y, $m ) = @_; return $A->can('_pow_mod')->( $x, $y, $m ); }
sub _inv     { my ( $x, $m )     = @_; return $A->can('_inv_mod')->( $x, $m ) // _no(); }

sub _split {
    my ( $p, $n ) = @_;
    my $v = 0;
    while ( $n % $p == 0 ) { $n /= $p; $v++ }
    return ( $v, $n );
}

sub _normal {
    my ( $p, $u, $r ) = @_;
    my ( $v, $unit ) = $u ? _split( $p, $u ) : ( 0, 0 );
    return $P->normalized( $p, $v, $unit, $r - $v );
}

sub log {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- public Rust API name
    my ($x) = @_;
    _no() if $x->is_zero;
    my ( $p, $r, $u ) = ( $x->prime, $x->precision, $x->unit );
    my $m = _mod( $p, $r );
    my $w = $p == 2 ? ( $r == 1 ? 1 : $u % 4 == 1 ? $u : $m - $u ) : _pow( $u, $p - 1, $m );
    return $P->zero( $p, $r ) if $w == 1;
    my ( $s, $unit, $power, $sum ) = ( _split( $p, $w - 1 ), 1, 0 );

    for my $k ( 1 .. 2 * $r + 70 ) {
        $power = _mul( $power, $unit, $m );
        my ( $v, $d ) = _split( $p, $k );
        my $e = $k * $s - $v;
        next if $e >= $r;
        my $term = _mul( _mul( $power, _inv( $d, $m ), $m ), _mod( $p, $e ), $m );
        $sum = ( $sum + ( $k % 2 ? $term : $m - $term ) ) % $m;
    }
    return _normal( $p, $p == 2 ? $sum : _mul( $sum, _inv( $p - 1, $m ), $m ), $r );
}

sub exp {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- public Rust API name
    my ($x) = @_;
    my $p = $x->prime;
    _no() if $x->valuation < ( $p == 2 ? 2 : 1 );
    my $top = 0;
    $top++ while defined $P->can('_prime_power')->( $p, $top + 1 );
    my $b = $x->absolute_precision < $top ? $x->absolute_precision : $top;
    my ( $m, $power, $fu, $fv, $sum ) = ( _mod( $p, $b ), 1, 1, 0, 1 );
    return $P->normalized( $p, 0, 1, $b ) if $x->is_zero;

    for my $k ( 1 .. 2 * $b + 1 ) {
        $power = _mul( $power, $x->unit, $m );
        my ( $v, $unit ) = _split( $p, $k );
        $fu = _mul( $fu, $unit, $m );
        $fv += $v;
        my $e = $k * $x->valuation - $fv;
        $sum = ( $sum + _mul( _mul( $power, _inv( $fu, $m ), $m ), _mod( $p, $e ), $m ) ) % $m
            if $e < $b;
    }
    return _normal( $p, $sum, $b );
}

sub principal_unit {
    my ($x) = @_;
    _no() if $x->is_zero;
    my ( $p, $u, $r ) = ( $x->prime, $x->unit, $x->precision );
    my $m = _mod( $p, $r );
    $u
        = $p == 2
        ? ( $r == 1 || $u % 4 == 1 ? $u : $m - $u )
        : _mul( $u, _inv( teichmuller( $p, $u % $p, $r )->unit, $m ), $m );
    return $P->normalized( $p, 0, $u, $r );
}

sub _principal {
    my ($x) = @_;
    _no()
        if $x->is_zero || $x->valuation != 0 || $x->unit % ( $x->prime == 2 ? 4 : $x->prime ) != 1;
    return;
}

sub unit_power {
    my ( $x, $a ) = @_;
    _principal($x);
    _invalid('a') if $a->prime != $x->prime;
    _no()         if $a->valuation < 0;
    my ( $p, $r ) = ( $x->prime, $x->precision );
    my $s      = $x->unit == 1 ? $r : ( _split( $p, $x->unit - 1 ) )[0];
    my $digits = $a->absolute_precision + $s;
    $digits = $r if $digits > $r;
    my $m = _mod( $p, $digits );
    my $e = $a->is_zero
        || $a->valuation >= $digits ? 0 : _mul( $a->unit, _mod( $p, $a->valuation ), $m );
    return $P->normalized( $p, 0, _pow( $x->unit, $e, $m ), $digits );
}

sub principal_root {
    my ( $x, $n ) = @_;
    _principal($x);
    _invalid('n') if $n == 0 || Math::BigInt->new($n)->bmod( $x->prime )->is_zero;
    my $m = _mod( $x->prime, $x->precision );
    return $P->normalized( $x->prime, 0, _pow( $x->unit, _inv( $n, $m ), $m ), $x->precision );
}

sub nth_root_count {
    my ( $p, $n ) = @_;
    $P->can('_check_prime')->( 'p', $p );
    _invalid('p') if $p > 1 << 20;
    _invalid('n') if $n == 0 || Math::BigInt->new($n)->bmod($p)->is_zero;
    return 0 + Math::BigInt->new($n)->bgcd( $p - 1 )->bstr;
}

sub is_nth_power {
    my ( $x, $n ) = @_;
    _no() if $x->is_zero;
    my $g = nth_root_count( $x->prime, $n );
    return Math::BigInt->new( $x->valuation )->bmod($n)->is_zero
        && _pow( $x->unit % $x->prime, ( $x->prime - 1 ) / $g, $x->prime ) == 1 ? 1 : 0;
}

sub nth_root {
    my ( $x, $n ) = @_;
    _no() if !is_nth_power( $x, $n );
    my ( $p, $r ) = ( $x->prime, $x->precision );
    my ( $m, $torsion ) = ( _mod( $p, $r ), 1 );
    if ( $p == 2 ) { $torsion = $m - 1 if $r != 1 && $x->unit % 4 != 1 }
    else {
        my $b = 1;
        $b++ while _pow( $b, $n, $p ) != $x->unit % $p;
        $torsion = teichmuller( $p, $b, $r )->unit;
    }
    my $v = Math::BigInt->new( $x->valuation )->bdiv($n)->bstr;
    return $P->normalized( $p, $v,
        _mul( $torsion, principal_root( principal_unit($x), $n )->unit, $m ), $r );
}
1;
__END__
=head1 NAME

Math::RiceMath::Padic::Logexp - exact logarithms, powers and roots

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Padic::Logexp qw(nth_root_count);
    print nth_root_count( 5, 2 ), "\n";

=head1 DESCRIPTION

The functions of this module find logarithms, exponentials, powers and roots. See L<Math::RiceMath::Padic> for the full guide.

=head1 FUNCTIONS

C<log(x)> is the Iwasawa logarithm, ignoring valuation and torsion; zero throws NoValue. C<exp(x)> requires valuation >= 1 (>= 2 at 2), otherwise NoValue, and caps absolute precision at p^B <= 2^62. C<principal_unit(x)> removes valuation and torsion, rejecting zero. C<unit_power(x, a)> requires a principal base and integral same-prime exponent; precision is min(r_x, A_a + v_p(u_x - 1)), using r_x for u_x = 1. C<principal_root(x, n)> requires a principal base and positive n coprime to p. C<nth_root_count(p, n)> counts roots of unity by gcd(n, p - 1). C<is_nth_power(x, n)> tests nonzero x by valuation and residue. C<nth_root(x, n)> selects the smallest root residue at odd p, retaining relative precision. General roots require p <= 2^20 and positive n coprime to p; bad p or n throws InvalidInput, zero or a non-power throws NoValue. Principal operations check the base first (NoValue), then a (InvalidInput for different primes, NoValue for negative valuation) or n (InvalidInput). Integers may be decimal strings; modular arithmetic uses core Math::BigInt.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

MIT OR Apache-2.0

=cut
