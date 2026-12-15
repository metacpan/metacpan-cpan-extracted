package Math::RiceMath::Padic::Valuation;
use strict;
use warnings;
use Exporter 'import';
use Math::BigInt ();
use Math::RiceMath::Padic::Padic;
my $P = 'Math::RiceMath::Padic::Padic';
our @EXPORT_OK = qw(valuation rational_valuation factorial_valuation binomial_valuation padic_abs);

sub valuation {
    my ( $p, $n ) = @_;
    $P->can('_check_prime')->( 'p', $p );
    $n = Math::BigInt->new($n)->babs;
    $P->can('_no_value')->('infinite valuation') if $n->is_zero;
    my $v = 0;
    while ( $n->copy->bmod($p)->is_zero ) { $n->bdiv($p); $v++ }
    return $v;
}

sub rational_valuation {
    my ( $p, $num, $den ) = @_;
    $P->can('_check_prime')->( 'p', $p );
    $P->can('_invalid')->( 'den', 'must not be zero' ) if $den == 0;
    return valuation( $p, $num ) - valuation( $p, $den );
}

sub factorial_valuation {
    my ( $p, $n ) = @_;
    $P->can('_check_prime')->( 'p', $p );
    $n = Math::BigInt->new($n);
    my $sum = Math::BigInt->bzero;
    while ( !$n->is_zero ) { $n->bdiv($p); $sum->badd($n) }
    return $sum;
}

sub binomial_valuation {
    my ( $p, $n, $k ) = @_;
    $P->can('_check_prime')->( 'p', $p );
    $n = Math::BigInt->new($n);
    $k = Math::BigInt->new($k);
    $P->can('_no_value')->('zero binomial') if $k > $n;
    return factorial_valuation( $p, $n ) - factorial_valuation( $p, $k )
        - factorial_valuation( $p, $n - $k );
}

sub padic_abs {
    my ( $p, $num, $den ) = @_;
    $P->can('_check_prime')->( 'p', $p );
    $P->can('_invalid')->( 'den', 'must not be zero' ) if $den == 0;
    return [ 0, 1 ]                                    if $num == 0;
    my $v     = rational_valuation( $p, $num, $den );
    my $power = Math::BigInt->new($p)->bpow( abs $v );
    $P->can('_no_value')->('norm exceeds u128')
        if $power >= Math::BigInt->new(2)->bpow(128);
    return $v >= 0 ? [ 1, $power ] : [ $power, 1 ];
}
1;
__END__
=head1 NAME

Math::RiceMath::Padic::Valuation - exact valuations and norms

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Padic::Valuation qw(valuation);
    print valuation( 5, 250 ), "\n";

=head1 DESCRIPTION

The functions of this module count prime factors and find p-adic norms. See L<Math::RiceMath::Padic> for the full guide.

=head1 FUNCTIONS

C<valuation(p, n)> counts prime factors of a nonzero signed i128 integer. C<rational_valuation(p, num, den)> subtracts denominator valuation. C<factorial_valuation(p, n)> uses Legendre's sum for every u64 n. C<binomial_valuation(p, n, k)> subtracts factorial valuations; k > n throws NoValue. C<padic_abs(p, num, den)> returns an array reference [numerator, denominator], with BigInt components when needed. Zero gives [0, 1]; overflow beyond u128 throws NoValue. All functions check prime p first; a zero denominator throws InvalidInput named den, and a zero valuation argument throws NoValue.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

MIT OR Apache-2.0

=cut
