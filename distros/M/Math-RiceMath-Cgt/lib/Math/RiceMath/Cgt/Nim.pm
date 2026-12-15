package Math::RiceMath::Cgt::Nim;

use strict;
use warnings;

use Exporter qw(import);

use Math::RiceMath::Cgt::Error;

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(nim_product nim_square nim_power nim_inverse);

my $MAX = 18_446_744_073_709_551_615;
my @TABLE;    # nim products of two 8-bit nimbers, index a * 256 + b

# Slow half-split product, used once to fill the table of 4-bit products.
sub _slow {
    my ( $a, $b, $bits ) = @_;
    return $a & $b if $bits == 1;
    my $h    = $bits >> 1;
    my $mask = ( 1 << $h ) - 1;
    my ( $a0, $a1, $b0, $b1 ) = ( $a & $mask, $a >> $h, $b & $mask, $b >> $h );
    my $lo  = _slow( $a0,       $b0,       $h );
    my $hi  = _slow( $a1,       $b1,       $h );
    my $mid = _slow( $a0 ^ $a1, $b0 ^ $b1, $h );
    return ( ( $mid ^ $lo ) << $h ) ^ $lo ^ _slow( $hi, 1 << ( $h - 1 ), $h );
}

sub _build_table {
    my @small;
    for my $x ( 0 .. 15 ) {
        $small[ $x * 16 + $_ ] = _slow( $x, $_, 4 ) for 0 .. 15;
    }
    for my $a ( 0 .. 255 ) {
        my ( $a0, $a1 ) = ( $a & 15, $a >> 4 );
        for my $b ( 0 .. 255 ) {
            my ( $b0, $b1 ) = ( $b & 15, $b >> 4 );
            my $lo  = $small[ $a0 * 16 + $b0 ];
            my $hi  = $small[ $a1 * 16 + $b1 ];
            my $mid = $small[ ( $a0 ^ $a1 ) * 16 + ( $b0 ^ $b1 ) ];
            $TABLE[ $a * 256 + $b ] = ( ( $mid ^ $lo ) << 4 ) ^ $lo ^ $small[ $hi * 16 + 8 ];
        }
    }
    return;
}

# The half split of the Rust code, with the same terms; 8-bit leaves come from the table.
sub _prod {
    my ( $a, $b, $bits ) = @_;
    return 0                       if !$a || !$b;
    return $b                      if $a == 1;
    return $a                      if $b == 1;
    return $TABLE[ $a * 256 + $b ] if $bits <= 8;
    my $h    = $bits >> 1;
    my $mask = ( 1 << $h ) - 1;
    my ( $a0, $a1, $b0, $b1 ) = ( $a & $mask, $a >> $h, $b & $mask, $b >> $h );
    return _prod( $a0, $b0, $h ) if !$a1 && !$b1;
    my $lo  = _prod( $a0,       $b0,       $h );
    my $hi  = _prod( $a1,       $b1,       $h );
    my $mid = _prod( $a0 ^ $a1, $b0 ^ $b1, $h );
    return ( ( $mid ^ $lo ) << $h ) ^ $lo ^ _prod( $hi, 1 << ( $h - 1 ), $h );
}

# The square is additive: (a1 F + a0)^2 = a1^2 (F + F/2) + a0^2.
sub _sq {
    my ( $a, $bits ) = @_;
    return $a                      if $a < 2;
    return $TABLE[ $a * 256 + $a ] if $bits <= 8;
    my $h  = $bits >> 1;
    my $a1 = $a >> $h;
    my $a0 = $a & ( ( 1 << $h ) - 1 );
    my $hi = _sq( $a1, $h );
    return ( $hi << $h ) ^ _sq( $a0, $h ) ^ _prod( $hi, 1 << ( $h - 1 ), $h );
}

# Check that the argument is an unsigned 64-bit integer and return it as a number.
sub u64 {
    my ( $v, $name ) = @_;
    my $text = defined $v                  ? "$v"      : q{};
    my $n    = $text =~ m{\A [0-9]+ \z}xms ? 0 + $text : undef;
    if ( !defined $n || $n ne ( $text =~ s{\A 0+ (?=[0-9])}{}xmsr ) ) {
        Math::RiceMath::Cgt::Error::InvalidInput->throw(
            name   => $name,
            reason => 'not an unsigned 64-bit integer'
        );
    }
    @TABLE or _build_table();
    return $n;
}

sub nim_product {
    my ( $a, $b ) = @_;
    return _prod( u64( $a, 'a' ), u64( $b, 'b' ), 64 );
}

sub nim_square {
    my ($a) = @_;
    return _sq( u64( $a, 'a' ), 64 );
}

sub nim_power {
    my ( $a, $e ) = @_;
    my ( $base, $exp, $r ) = ( u64( $a, 'a' ), u64( $e, 'e' ), 1 );
    while ($exp) {
        $r    = _prod( $r, $base, 64 ) if $exp & 1;
        $base = _sq( $base, 64 );
        $exp >>= 1;
    }
    return $r;
}

sub nim_inverse {
    my ($a) = @_;
    if ( !u64( $a, 'a' ) ) {
        Math::RiceMath::Cgt::Error::InvalidInput->throw(
            name   => 'a',
            reason => 'the nimber 0 has no inverse'
        );
    }
    return nim_power( $a, $MAX - 1 );
}

1;

__END__

=head1 NAME

Math::RiceMath::Cgt::Nim - Nimber product, square, power and inverse below 2**64

=head1 SYNOPSIS

    use Math::RiceMath::Cgt::Nim qw(nim_product nim_inverse);
    my $p = nim_product( 2, 3 );    # 1

=head1 DESCRIPTION

Port of the Rust module C<nim>. Arguments are unsigned 64-bit integers
(plain numbers or decimal strings). Results are plain numbers. Any other
argument throws C<Math::RiceMath::Cgt::Error::InvalidInput>.

=head1 FUNCTIONS

=head2 nim_product( $a, $b )

The nim product of two nimbers.

=head2 nim_square( $a )

The nim square of C<$a>.

=head2 nim_power( $a, $e )

The nim power C<$a> to C<$e>; the power 0 is 1, also for C<$a> equal to 0.

=head2 nim_inverse( $a )

The nimber C<$x> with C<$a> times C<$x> equal to 1. Throws
C<InvalidInput> with name C<a> when C<$a> is 0.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

Licensed under MIT OR Apache-2.0, at your option.

=cut
