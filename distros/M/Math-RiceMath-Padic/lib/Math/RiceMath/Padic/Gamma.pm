package Math::RiceMath::Padic::Gamma;
use strict;
use warnings;
use integer;
use Exporter 'import';
use Math::BigInt ();
use Math::RiceMath::Padic::Padic;
use Math::RiceMath::Padic::Valuation qw(factorial_valuation binomial_valuation);
use Math::RiceMath::Padic::Arith     ();
our @EXPORT_OK = qw(morita_gamma factorial_unit factorial_padic binomial_padic);
my $P = 'Math::RiceMath::Padic::Padic';

sub morita_gamma {
    my ($x) = @_;
    my $p = $x->prime;
    $P->can('_invalid')->( 'x', 'prime exceeds 2^20' ) if $p > 1 << 20;
    $P->can('_no_value')->('not known in Z_p') if $x->valuation < 0 || $x->absolute_precision < 1;
    my ( $cap, $power ) = ( 0, 1 );
    while ( $power <= ( 1 << 20 ) / $p ) { $power *= $p; $cap++ }
    my $r = $x->absolute_precision < $cap ? $x->absolute_precision : $cap;
    $r = 1 if $p == 2 && $r == 2;
    my $m = $P->can('_prime_power')->( $p, $r );
    my $n
        = $x->is_zero || $x->valuation >= $r
        ? 0
        : Math::RiceMath::Padic::Arith->can('_mul_mod')
        ->( $x->unit, $P->can('_prime_power')->( $p, $x->valuation ), $m );
    my $u = $n % 2 ? $m - 1 : 1;
    for my $j ( 1 .. $n - 1 ) { $u = $u * $j % $m if $j % $p }
    return $P->normalized( $p, 0, $u, $r );
}

sub factorial_unit {
    my ( $p, $n, $prec ) = @_;
    $P->can('_check_prime')->( 'p', $p );
    $P->can('_invalid')->( 'p', 'prime exceeds 2^20' ) if $p > 1 << 20;
    my $m = $P->can('_prime_power')->( $p, $prec );
    $P->can('_invalid')->( 'prec', 'requires 1 <= p^prec <= 2^20' )
        if $prec < 1 || !defined $m || $m > 1 << 20;
    my ( $u, @remainders ) = (1);
    $n = Math::BigInt->new($n);
    while ( !$n->is_zero ) {
        push @remainders, 0 + $n->copy->bmod($m)->bstr;
        $u = $m - $u if ( $p != 2 || $prec == 2 ) && $n->copy->bdiv($m)->is_odd;
        $n->bdiv($p);
    }
    my ( $j, $prefix ) = ( 0, 1 );
    for my $rem ( sort { $a <=> $b } @remainders ) {
        while ( $j < $rem ) { $j++; $prefix = $prefix * $j % $m if $j % $p }
        $u = $u * $prefix % $m;
    }
    return $P->normalized( $p, 0, $u, $prec );
}

sub factorial_padic {
    my ( $p, $n, $prec ) = @_;
    my $u = factorial_unit( $p, $n, $prec )->unit;
    my $v = factorial_valuation( $p, $n );
    $P->can('_no_value')->('valuation exceeds 2^30') if $v > 1 << 30;
    return $P->normalized( $p, 0 + $v->bstr, $u, $prec );
}

sub binomial_padic {
    my ( $p, $n, $k, $prec ) = @_;
    my $u = factorial_unit( $p, $n, $prec )->unit;
    $n = Math::BigInt->new($n);
    $k = Math::BigInt->new($k);
    $P->can('_invalid')->( 'k', 'must be at most n' ) if $k > $n;
    my $m = $P->can('_prime_power')->( $p, $prec );
    my $den
        = factorial_unit( $p, $k, $prec )->unit * factorial_unit( $p, $n - $k, $prec )->unit % $m;
    $u = $u * Math::RiceMath::Padic::Arith->can('_inv_mod')->( $den, $m ) % $m;
    return $P->normalized( $p, 0 + binomial_valuation( $p, $n, $k )->bstr, $u, $prec );
}
1;
__END__
=head1 NAME

Math::RiceMath::Padic::Gamma - Morita gamma and factorial units

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Padic::Gamma qw(factorial_unit);
    my $u = factorial_unit( 5, 10, 3 );
    print $u->precision, "\n";

=head1 DESCRIPTION

The functions of this module find Morita gamma values and factorial units. See L<Math::RiceMath::Padic> for the full guide.

=head1 FUNCTIONS

C<morita_gamma(x)> uses the signed product on Z_p, capped at p^B <= 2^20; at p = 2 precision 2 becomes 1. An unsupported prime throws InvalidInput x; negative valuation or no known digit throws NoValue. C<factorial_unit(p, n, prec)> returns n! with its p factors removed. C<factorial_padic(p, n, prec)> restores its valuation. C<binomial_padic(p, n, k, prec)> divides factorial units, supporting every u64 n and k <= n even if the individual factorial valuations exceed the cap. These three check prime p <= 2^20, then prec >= 1 with p^prec <= 2^20, then k <= n (InvalidInput). Results retain prec relative digits; valuations beyond 2^30 throw NoValue. Inputs may be decimal strings.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

MIT OR Apache-2.0

=cut
