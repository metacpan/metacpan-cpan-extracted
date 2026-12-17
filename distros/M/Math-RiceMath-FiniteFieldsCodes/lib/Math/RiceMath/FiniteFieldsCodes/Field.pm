package Math::RiceMath::FiniteFieldsCodes::Field;

use strict;
use warnings;
use Exporter qw(import);
use Math::BigInt;
use Math::RiceMath::FiniteFieldsCodes::Error;

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(is_prime);

my @SMALL_PRIMES = ( 2, 3,   5,    7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59, 61 );
my @BASES        = ( 2, 325, 9375, 28_178, 450_775, 9_780_504, 1_795_265_022 );

sub _strong_probable_prime {
    my ( $n, $d, $s, $base ) = @_;
    my $b = $base % $n;
    return 1 if $b == 0;
    my $x = Math::BigInt->new($b)->bmodpow( $d, $n );
    return 1 if $x == 1 || $x == $n - 1;
    for ( 1 .. $s - 1 ) {
        $x = $x->copy->bmul($x)->bmod($n);
        return 1 if $x == $n - 1;
        return 0 if $x == 1;
    }
    return 0;
}

sub is_prime {
    my ($n) = @_;
    return 0 if $n < 2;
    for my $q (@SMALL_PRIMES) {
        return $n == $q ? 1 : 0 if $n % $q == 0;
    }
    return 1 if $n < 64 * 64;
    my ( $d, $s ) = ( $n - 1, 0 );
    while ( $d % 2 == 0 ) {
        $d = int( $d / 2 );
        $s++;
    }
    for my $b (@BASES) {
        return 0 if !_strong_probable_prime( $n, $d, $s, $b );
    }
    return 1;
}

package Math::RiceMath::FiniteFieldsCodes::Fp;    ## no critic (Modules::ProhibitMultiplePackages) -- small value classes share this file by design

sub new {
    my ( $class, $p ) = @_;
    if ( !Math::RiceMath::FiniteFieldsCodes::Field::is_prime($p) ) {
        Math::RiceMath::FiniteFieldsCodes::Error::InvalidInput->throw(
            name   => 'p',
            reason => 'must be a prime'
        );
    }
    return bless { p => $p }, $class;
}

sub modulus {
    my ($self) = @_;
    return $self->{p};
}

1;

__END__

=head1 NAME

Math::RiceMath::FiniteFieldsCodes::Field - Prime field GF(p)

=head1 SYNOPSIS

    use Math::RiceMath::FiniteFieldsCodes::Field qw(is_prime);
    print is_prime(65_537) ? "prime\n" : "composite\n";

=head1 DESCRIPTION

Port of C<src/field.rs>. C<is_prime> uses trial division by the primes below
64, then the strong probable-prime test to the seven bases of the Rust code,
with C<Math::BigInt> for the modular powers, so no step loses digits.

=head1 FUNCTIONS

=head2 is_prime

C<is_prime($n)> returns 1 when C<$n> is a prime, else 0.

=head1 CLASSES

=head2 Math::RiceMath::FiniteFieldsCodes::Fp

C<new($p)> throws C<InvalidInput> (name C<p>) when C<$p> is not a prime;
C<modulus> returns the prime.


=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

Copyright (c) Kevin J. Rice.

=cut
