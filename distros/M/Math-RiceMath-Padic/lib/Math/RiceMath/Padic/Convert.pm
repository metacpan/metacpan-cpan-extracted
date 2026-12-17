package Math::RiceMath::Padic::Convert;

use strict;
use warnings;

use Exporter 'import';
use Math::BigInt ();
use Math::RiceMath::Padic::Error;
use Math::RiceMath::Padic::Padic;

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(from_integer from_rational);

my $PADIC = 'Math::RiceMath::Padic::Padic';

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Padic::Error::InvalidInput->throw( name => $name, reason => $reason );
}

sub _modulus {
    my ( $p, $prec ) = @_;
    my $m = $prec >= 1 ? $PADIC->can('_prime_power')->( $p, $prec ) : undef;
    return $m // _invalid( 'prec', 'must be at least 1 with p^prec <= 2^62' );
}

# Gives (v, residue of n / p^v modulo m); n is a nonzero integer of up to 128 bits.
sub _split {
    my ( $p, $n, $m ) = @_;
    my $rest = Math::BigInt->new("$n")->babs;
    my $v    = 0;
    my $big  = Math::BigInt->new("$p");
    while ( $rest->copy->bmod($big)->is_zero ) {
        $rest->bdiv($big);
        $v++;
    }
    my $r = 0 + $rest->bmod("$m")->bstr;
    return ( $v, $n =~ m{\A-}msx ? ( $m - $r ) % $m : $r );
}

# The inverse of x modulo m, or 0 when there is none (as the Rust code does).
sub _inverse_or_zero {
    my ( $x, $m ) = @_;
    return 0 if $m == 1;
    my $inv = Math::BigInt->new("$x")->bmodinv("$m");
    return $inv->is_nan ? 0 : 0 + $inv->bstr;
}

sub from_rational {
    my ( $p, $num, $den, $prec ) = @_;
    $PADIC->can('_check_prime')->( 'p', $p );
    _invalid( 'den', 'must not be 0' ) if Math::BigInt->new("$den")->is_zero;
    my $m = _modulus( $p, $prec );
    return $PADIC->normalized( $p, 0, 0, $prec ) if Math::BigInt->new("$num")->is_zero;
    my ( $a, $un ) = _split( $p, $num, $m );
    my ( $b, $ud ) = _split( $p, $den, $m );
    my $inv  = _inverse_or_zero( $ud, $m );
    my $unit = 0 + Math::BigInt->new("$un")->bmul("$inv")->bmod("$m")->bstr;
    return $PADIC->normalized( $p, $a - $b, $unit, $prec );
}

sub from_integer {
    my ( $p, $n, $prec ) = @_;
    return from_rational( $p, $n, 1, $prec );
}

1;

__END__

=head1 NAME

Math::RiceMath::Padic::Convert - p-adic values from integers and fractions

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Padic::Convert qw(from_integer);
    my $x = from_integer( 5, 4, 4 );
    print $x->unit, "\n";

=head1 DESCRIPTION

The functions of this module make p-adic values from integers and fractions. See L<Math::RiceMath::Padic> for the full guide.

=head1 FUNCTIONS

Port of C<src/convert.rs>; integers may reach 128 bits, as numbers or decimal text.
C<from_integer($p,$n,$prec)> and C<from_rational($p,$num,$den,$prec)> give the
value known modulo C<p^$prec>.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

MIT OR Apache-2.0

=cut
