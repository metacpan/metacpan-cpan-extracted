package Math::RiceMath::Padic::Expansion;

use strict;
use warnings;

use Exporter 'import';
use Math::BigInt ();
use Math::RiceMath::Padic::Error;
use Math::RiceMath::Padic::Padic;
use Math::RiceMath::Padic::Arith qw(add sub_);

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(digits from_digits to_rational mahler_coefficients mahler_values);

my $PADIC = 'Math::RiceMath::Padic::Padic';
my $I128  = Math::BigInt->new(2)->bpow(127);

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Padic::Error::InvalidInput->throw( name => $name, reason => $reason );
}

sub _no_value {
    my ($reason) = @_;
    return Math::RiceMath::Padic::Error::NoValue->throw( reason => $reason );
}

sub digits {
    my ( $x, $out ) = @_;
    my $count = $x->precision;
    _invalid( 'out', 'must hold all known digits' ) if @{$out} < $count;
    my ( $unit, $p ) = ( $x->unit, $x->prime );
    for my $i ( 0 .. $count - 1 ) {
        my $d = $unit % $p;
        $out->[$i] = $d;
        $unit = ( $unit - $d ) / $p;
    }
    return $count;
}

sub from_digits {
    my ( $p, $val, $digits ) = @_;
    $PADIC->can('_check_prime')->( 'p', $p );
    if ( abs $val > $PADIC->MAX_VALUATION ) {
        _invalid( 'val', 'must be within +-MAX_VALUATION' );
    }
    my $len     = @{$digits};
    my $too_big = grep { $_ >= $p } @{$digits};
    my $fits    = $len > 0 && defined $PADIC->can('_prime_power')->( $p, $len );
    if ( $too_big || !$fits ) {
        _invalid( 'digits', 'must be nonempty, below p, with p^len <= 2^62' );
    }
    my $residue = 0;
    $residue = $residue * $p + $_ for reverse @{$digits};
    return $PADIC->normalized( $p, $val, $residue, $len );
}

# The product a * b when it fits a signed 128-bit integer, else NoValue.
sub _fit {
    my ( $n, $what ) = @_;
    return $n if $n >= -$I128 && $n < $I128;
    return _no_value("$what does not fit i128");
}

# p^e as a big integer, NoValue when it exceeds 2^127.
sub _factor {
    my ( $p, $e ) = @_;
    my $f = Math::BigInt->new(1);
    for ( 1 .. $e ) {
        $f->bmul("$p");
        _fit( $f, 'prime power' );
    }
    return $f;
}

# Extended Euclid on (m, unit) up to the first remainder at most bound; gives (r, t).
sub _reconstruct {
    my ( $m, $unit, $bound ) = @_;
    my ( $old_r, $r ) = ( Math::BigInt->new("$m"), Math::BigInt->new("$unit") );
    my ( $old_t, $t ) = ( Math::BigInt->new(0),    Math::BigInt->new(1) );
    while ( $r > $bound ) {
        my $q = $old_r->copy->bdiv($r);
        ( $old_r, $r ) = ( $r, $old_r - $q * $r );
        ( $old_t, $t ) = ( $t, $old_t - $q * $t );
    }
    return ( $r, $t );
}

sub to_rational {
    my ($x) = @_;
    return ( Math::BigInt->new(0), Math::BigInt->new(1) ) if $x->is_zero;
    my $m = $PADIC->can('_prime_power')->( $x->prime, $x->precision )
        // _no_value('modulus exceeds the supported range');
    my $bound = Math::BigInt->new( int( ( $m - 1 ) / 2 ) )->bsqrt;
    my ( $r, $t ) = _reconstruct( $m, $x->unit, $bound );
    if ( $t < 0 ) { $r->bneg; $t->bneg }
    if ( $t->is_zero || $t > $bound || $r->copy->babs->bgcd($t) != 1 ) {
        _no_value('no reduced fraction within the reconstruction bound');
    }
    my $factor = _factor( $x->prime, abs $x->valuation );
    if   ( $x->valuation >= 0 ) { $r->bmul($factor); _fit( $r, 'numerator' ) }
    else                        { $t->bmul($factor); _fit( $t, 'denominator' ) }
    return ( $r, $t );
}

# Checks the shared input rules and copies the values into out; gives their count.
sub _load {
    my ( $input, $out, $what ) = @_;
    my $n = @{$input};
    _invalid( $what, 'needs 1 to 64 values' ) if $n == 0;
    if ( $n > 64 || grep { $_->prime != $input->[0]->prime } @{$input} ) {
        _invalid( $what, 'needs 1 to 64 values of one prime' );
    }
    _invalid( 'out', 'must hold one entry per input value' ) if @{$out} < $n;
    @{$out}[ 0 .. $n - 1 ] = @{$input};
    return $n;
}

sub mahler_coefficients {
    my ( $values, $out ) = @_;
    my $n = _load( $values, $out, 'values' );
    for my $k ( 1 .. $n - 1 ) {
        for my $j ( reverse $k .. $n - 1 ) {
            $out->[$j] = sub_( $out->[$j], $out->[ $j - 1 ] );
        }
    }
    return $n;
}

sub mahler_values {
    my ( $coeffs, $out ) = @_;
    my $n = _load( $coeffs, $out, 'coeffs' );
    for my $k ( reverse 1 .. $n - 1 ) {
        for my $j ( $k .. $n - 1 ) {
            $out->[$j] = add( $out->[$j], $out->[ $j - 1 ] );
        }
    }
    return $n;
}

1;

__END__

=head1 NAME

Math::RiceMath::Padic::Expansion - digits, fractions and Mahler coefficients

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Padic::Expansion qw(from_digits digits);
    my $x = from_digits( 5, 0, [ 2, 3, 1, 3 ] );
    my @out = (0) x 4;
    print digits( $x, \@out ), "\n";

=head1 DESCRIPTION

The functions of this module write p-adic values as digits and fractions, and find Mahler coefficients. See L<Math::RiceMath::Padic> for the full guide.

=head1 FUNCTIONS

Port of C<src/expansion.rs>; an output buffer is an array ref written in place.
C<digits($x,\@out)> gives the base-p digit count; C<from_digits($p,$val,\@digits)>
builds a value; C<to_rational($x)> gives C<($num,$den)> as L<Math::BigInt>;
C<mahler_coefficients(\@values,\@out)> and C<mahler_values(\@coeffs,\@out)> are
inverse and give C<n>.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

MIT OR Apache-2.0

=cut
