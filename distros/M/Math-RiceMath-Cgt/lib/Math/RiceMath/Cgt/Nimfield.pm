package Math::RiceMath::Cgt::Nimfield;

use strict;
use warnings;

use Exporter qw(import);
use Math::BigInt;

use Math::RiceMath::Cgt::Error;
use Math::RiceMath::Cgt::Nim qw(nim_product nim_square nim_power);

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(
    nim_sqrt nim_trace nim_order nim_discrete_log nim_is_primitive
    nim_product_128 nim_square_128 nim_power_128 nim_inverse_128
);

my @PRIMES = ( 3, 5, 17, 257, 641, 65_537, 6_700_417 );
my $MAX    = '18446744073709551615';
my $LIMIT  = Math::BigInt->new(2)->bpow(128);

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Cgt::Error::InvalidInput->throw( name => $name, reason => $reason );
}

sub _no_value {
    my ($reason) = @_;
    return Math::RiceMath::Cgt::Error::NoValue->throw( reason => $reason );
}

sub nim_sqrt {
    my ($a) = @_;
    my $root = nim_square($a);
    $root = nim_square($root) for 2 .. 63;
    return $root;
}

sub nim_trace {
    my ($a) = @_;
    my ( $term, $trace ) = ( 0 + $a, 0 + $a );
    for ( 2 .. 64 ) {
        $term = nim_square($term);
        $trace ^= $term;
    }
    return $trace;
}

sub nim_order {
    my ($a) = @_;
    _invalid( 'a', 'the nimber 0 has no multiplicative order' ) if !nim_square($a);
    my $order = 0 + $MAX;
    for my $prime (@PRIMES) {
        while ( $order % $prime == 0 && nim_power( $a, $order / $prime ) == 1 ) {
            $order /= $prime;
        }
    }
    return $order;
}

# The logarithm of $a to the base $base in the cyclic subgroup of the prime order $prime.
sub _prime_log {
    my ( $base, $a, $prime ) = @_;
    my $width = 1;
    $width++ while $width * $width < $prime;
    my ( %baby, $value );
    $value = 1;
    for my $exponent ( 0 .. $width - 1 ) {
        $baby{$value} = $exponent;
        $value = nim_product( $value, $base );
    }
    my $step  = nim_power( $base, $prime - $width % $prime );
    my $giant = $a;
    for my $i ( 0 .. $width - 1 ) {
        return ( $i * $width + $baby{$giant} ) % $prime if exists $baby{$giant};
        $giant = nim_product( $giant, $step );
    }
    return;
}

sub nim_discrete_log {
    my ( $base, $a ) = @_;
    _invalid( 'base', 'the logarithm base must be nonzero' )   if !nim_square($base);
    _invalid( 'a',    'the logarithm target must be nonzero' ) if !nim_square($a);
    my $order    = nim_order($base);
    my $big      = Math::BigInt->new("$order");
    my $exponent = Math::BigInt->bzero;
    for my $prime (@PRIMES) {
        next if $order % $prime;
        my $cofactor = $order / $prime;
        my $residue
            = _prime_log( nim_power( $base, $cofactor ), nim_power( $a, $cofactor ), $prime );
        defined $residue or _no_value('the target is outside the base subgroup');
        my $inverse = Math::BigInt->new( $cofactor % $prime )->bmodpow( $prime - 2, $prime );
        $exponent->badd( Math::BigInt->new($residue)->bmul("$cofactor")->bmul($inverse) )
            ->bmod($big);
    }
    my $result = 0 + $exponent->bstr;
    nim_power( $base, $result ) == $a or _no_value('the target is outside the base subgroup');
    return $result;
}

sub nim_is_primitive {
    my ($a) = @_;
    return nim_square($a) && nim_order($a) == 0 + $MAX ? 1 : 0;
}

# A 128-bit argument as the pair (high, low) of 64-bit numbers.
sub _split {
    my ( $v, $name ) = @_;
    my $text = defined $v                  ? "$v"                     : q{};
    my $n    = $text =~ m{\A [0-9]+ \z}xms ? Math::BigInt->new($text) : undef;
    _invalid( $name, 'not an unsigned 128-bit integer' ) if !defined $n || $n >= $LIMIT;
    my ( $hi, $lo ) = $n->copy->bdiv( Math::BigInt->new(2)->bpow(64) );
    return ( 0 + $hi->bstr, 0 + $lo->bstr );
}

sub _join {
    my ( $hi, $lo ) = @_;
    return Math::BigInt->new("$hi")->blsft(64)->badd("$lo");
}

sub _product_pair {
    my ( $a1, $a0, $b1, $b0 ) = @_;
    my $lo  = nim_product( $a0,       $b0 );
    my $hi  = nim_product( $a1,       $b1 );
    my $mid = nim_product( $a0 ^ $a1, $b0 ^ $b1 );
    return ( $mid ^ $lo, $lo ^ nim_product( $hi, 1 << 63 ) );
}

sub nim_product_128 {
    my ( $a, $b ) = @_;
    my ( $a1, $a0 ) = _split( $a, 'a' );
    my ( $b1, $b0 ) = _split( $b, 'b' );
    return _join( _product_pair( $a1, $a0, $b1, $b0 ) );
}

sub nim_square_128 {
    my ($a) = @_;
    return nim_product_128( $a, $a );
}

sub nim_power_128 {
    my ( $a, $e ) = @_;
    my @base = _split( $a, 'a' );
    _split( $e, 'e' );
    my @exp = reverse split //xms, substr Math::BigInt->new("$e")->as_bin, 2;
    my @r   = ( 0, 1 );
    for my $bit (@exp) {
        @r    = _product_pair( @r,    @base ) if $bit;
        @base = _product_pair( @base, @base );
    }
    return _join(@r);
}

sub nim_inverse_128 {
    my ($a) = @_;
    my ( $hi, $lo ) = _split( $a, 'a' );
    _invalid( 'a', 'the nimber 0 has no inverse' ) if !$hi && !$lo;
    return nim_power_128( $a, Math::BigInt->new(2)->bpow(128)->bsub(2) );
}

1;

__END__

=head1 NAME

Math::RiceMath::Cgt::Nimfield - Nimber field functions below 2**64 and 2**128

=head1 SYNOPSIS

    use Math::RiceMath::Cgt::Nimfield qw(nim_sqrt nim_order);
    my $r = nim_sqrt(3);

=head1 DESCRIPTION

Port of the Rust module C<nimfield>. The 128-bit functions take unsigned
integers as decimal strings, plain numbers or L<Math::BigInt> objects and
return a L<Math::BigInt> object. The 64-bit functions return plain numbers.
Errors are C<Math::RiceMath::Cgt::Error::InvalidInput> and
C<Math::RiceMath::Cgt::Error::NoValue>.

=head1 FUNCTIONS

=head2 nim_sqrt( $a )

The nimber whose nim square is C<$a>.

=head2 nim_trace( $a )

The trace of C<$a> to the field of two elements: 0 or 1.

=head2 nim_order( $a )

The least C<n> at least 1 with C<$a> to the power C<n> equal to 1.
Throws C<InvalidInput> with name C<a> for 0.

=head2 nim_discrete_log( $base, $a )

The least exponent C<x> with C<$base> to the power C<x> equal to C<$a>.
Throws C<InvalidInput> for a zero C<$base> or C<$a>, and C<NoValue> when
C<$a> is outside the subgroup of C<$base>.

=head2 nim_is_primitive( $a )

True (1) when C<$a> has the order 2**64 - 1, else false (0).

=head2 nim_product_128( $a, $b )

The nim product of C<$a> and C<$b> below 2**128.

=head2 nim_square_128( $a )

The nim square of C<$a> below 2**128.

=head2 nim_power_128( $a, $e )

The nim power of C<$a> to the unsigned exponent C<$e> below 2**128.

=head2 nim_inverse_128( $a )

The multiplicative nim inverse of C<$a> below 2**128. The inverse of 0
throws C<InvalidInput> with name C<a>.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

Licensed under MIT OR Apache-2.0, at your option.

=cut
