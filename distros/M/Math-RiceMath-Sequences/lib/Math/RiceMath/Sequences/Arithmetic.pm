package Math::RiceMath::Sequences::Arithmetic;

use strict;
use warnings;
use Exporter 'import';
use Math::BigInt;
use Math::RiceMath::Sequences::Error ();
use Math::RiceMath::Sequences::Uint  ();

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(totient mobius divisor_count divisor_sigma omega big_omega);

my $REASON  = 'the divisor sum does not fit the output type';
my $U64_MAX = Math::BigInt->new('18446744073709551615');
my @SMALL   = grep { _small_prime($_) } 2 .. 1000;

sub _small_prime {
    my ($v) = @_;
    for my $d ( 2 .. 31 ) { return 0 if $d * $d <= $v && $v % $d == 0 }
    return $v >= 2;
}

sub _invalid {
    return Math::RiceMath::Sequences::Error::InvalidInput->throw(
        name   => 'n',
        reason => 'must be positive'
    );
}

sub _overflow { return Math::RiceMath::Sequences::Error::Overflow->throw( reason => $REASON ) }

# Miller-Rabin, deterministic for every 64-bit value with these bases.
sub _is_prime {
    my ($n) = @_;
    my $nm1 = $n->copy->bdec;
    my $s   = 0;
    my $d   = $nm1->copy;
    while ( $d->is_even ) { $d->brsft(1); $s++ }
BASE: for my $a ( 2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37 ) {
        my $x = Math::BigInt->new($a)->bmodpow( $d, $n );
        next BASE if $x->is_one || $x->bcmp($nm1) == 0;
        for ( 2 .. $s ) {
            $x->bmul($x)->bmod($n);
            next BASE if $x->bcmp($nm1) == 0;
        }
        return 0;
    }
    return 1;
}

# Pollard rho (Floyd) on a composite BigInt; gives a proper factor.
sub _rho {
    my ($n) = @_;
    for my $c ( 1 .. 200 ) {
        my ( $x, $y, $g ) = ( Math::BigInt->new(2), Math::BigInt->new(2), Math::BigInt->bone );
        while ( $g->is_one ) {
            $x->bmul($x)->badd($c)->bmod($n);
            $y->bmul($y)->badd($c)->bmod($n);
            $y->bmul($y)->badd($c)->bmod($n);
            $g = Math::BigInt::bgcd( $x->copy->bsub($y)->babs, $n );
        }
        return $g if $g->bcmp($n) != 0;
    }
    return $n;
}

sub _split {
    my ( $n, $out ) = @_;
    return if $n->is_one;
    if ( _is_prime($n) ) { $out->{ $n->bstr }++; return }
    my $root = $n->copy->bsqrt;
    if ( $root->copy->bmul($root)->bcmp($n) == 0 ) {
        _split( $root, $out );
        _split( $root, $out );
        return;
    }
    my $f = _rho($n);
    _split( $f, $out );

    # bdiv returns quotient and remainder in list context; pass only the quotient.
    my $quotient = $n->copy->bdiv($f);
    _split( $quotient, $out );
    return;
}

# Ascending list of [prime (string), exponent] pairs for a positive u64.
sub _factors {
    my ($n) = @_;
    _invalid() if !defined $n || $n !~ /\A\+?[0-9]+\z/xms;
    my $m = Math::BigInt->new($n);
    _invalid() if $m->is_zero || $m->bcmp($U64_MAX) > 0;
    my %count;
    for my $p (@SMALL) {
        while ( $m->copy->bmod($p)->is_zero ) { $count{$p}++; $m->bdiv($p) }
    }
    _split( $m, \%count );
    return [ map { [ $_, $count{$_} ] } sort { Math::BigInt->new($a)->bcmp($b) } keys %count ];
}

sub totient {
    my ($n) = @_;
    my $r = Math::BigInt->bone;
    for my $f ( @{ _factors($n) } ) {
        my $p = Math::BigInt->new( $f->[0] );
        $r->bmul( $p->copy->bpow( $f->[1] - 1 )->bmul( $p->copy->bdec ) );
    }
    return $r->bstr;
}

sub mobius {
    my ($n) = @_;
    my $r = 1;
    for my $f ( @{ _factors($n) } ) {
        return 0 if $f->[1] > 1;
        $r = -$r;
    }
    return $r;
}

sub divisor_count {
    my ($n) = @_;
    my $r = Math::BigInt->bone;
    $r->bmul( $_->[1] + 1 ) for @{ _factors($n) };
    return $r->bstr;
}

sub divisor_sigma {
    my ( $k, $n ) = @_;
    my $r   = Math::BigInt->bone;
    my $max = Math::RiceMath::Sequences::Uint->u128->max_u128;
    for my $f ( @{ _factors($n) } ) {
        my $power = Math::BigInt->new( $f->[0] );
        _overflow() if $k > 128;    # every prime is at least 2
        $power->bpow($k);
        _overflow() if $power->bcmp($max) > 0;
        my ( $term, $sum ) = ( Math::BigInt->bone, Math::BigInt->bone );
        for ( 1 .. $f->[1] ) {
            $term->bmul($power);
            $sum->badd($term);
            _overflow() if $sum->bcmp($max) > 0;
        }
        $r->bmul($sum);
        _overflow() if $r->bcmp($max) > 0;
    }
    return $r->bstr;
}

sub omega {
    my ($n) = @_;
    return scalar @{ _factors($n) };
}

sub big_omega {
    my ($n) = @_;
    my $r = 0;
    $r += $_->[1] for @{ _factors($n) };
    return $r;
}

1;

__END__

=head1 NAME

Math::RiceMath::Sequences::Arithmetic - multiplicative functions of a u64

=head1 SYNOPSIS

    use Math::RiceMath::Sequences::Arithmetic qw(totient);
    print totient(12), "\n";    # 4

=head1 DESCRIPTION

Each function takes a positive integer up to 2**64-1 (a decimal string is
accepted) and throws C<InvalidInput> with name C<n> for zero. Results above
the native range are decimal strings, equal to the Rust values.

=head1 FUNCTIONS

=head2 totient

Euler's totient of C<n>.

=head2 mobius

The Moebius function of C<n>: -1, 0 or 1.

=head2 divisor_count

The number of positive divisors of C<n>.

=head2 divisor_sigma

C<divisor_sigma(k, n)> is the sum of the C<k>-th powers of the divisors of
C<n>. It throws C<Overflow> above 2**128-1.

=head2 omega

The number of distinct prime factors of C<n>.

=head2 big_omega

The number of prime factors of C<n> with multiplicity.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

=cut
