package Math::RiceMath::Cgt::Nimpos;

use strict;
use warnings;

use Exporter qw(import);

use Math::RiceMath::Cgt::Error;

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(
    nim_winning_move misere_nim_is_p_position moore_nim_is_p_position
    staircase_nim_winning_move lasker_nim_grundy lasker_nim_is_p_position
);

my $MAX = 18_446_744_073_709_551_615;

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Cgt::Error::InvalidInput->throw( name => $name, reason => $reason );
}

# Check that a value is an unsigned 64-bit integer and return it as a number.
sub _u64 {
    my ( $v, $name ) = @_;
    my $text = defined $v                  ? "$v"      : q{};
    my $n    = $text =~ m{\A [0-9]+ \z}xms ? 0 + $text : undef;
    if ( !defined $n || $n ne ( $text =~ s{\A 0+ (?=[0-9])}{}xmsr ) ) {
        _invalid( $name, 'not an unsigned 64-bit integer' );
    }
    return $n;
}

# Check an array reference of heap sizes and return a list of numbers.
sub _heaps {
    my ($heaps) = @_;
    _invalid( 'heaps', 'not an array reference' ) if ref $heaps ne 'ARRAY';
    return map { _u64( $_, 'heaps' ) } @{$heaps};
}

sub _xor_all {
    my @heaps = @_;
    my $s     = 0;
    $s ^= $_ for @heaps;
    return $s;
}

sub nim_winning_move {
    my ($heaps) = @_;
    my @h       = _heaps($heaps);
    my $s       = _xor_all(@h);
    for my $i ( 0 .. $#h ) {
        return [ $i, $h[$i] ^ $s ] if ( $h[$i] ^ $s ) < $h[$i];
    }
    return;
}

sub misere_nim_is_p_position {
    my ($heaps) = @_;
    my @h       = _heaps($heaps);
    my $s       = _xor_all(@h);
    return ( grep { $_ > 1 } @h ) ? ( $s == 0 ? 1 : 0 ) : ( $s == 1 ? 1 : 0 );
}

sub moore_nim_is_p_position {
    my ( $heaps, $k ) = @_;
    my @h = _heaps($heaps);
    my $n = _u64( $k, 'k' );
    _invalid( 'k', 'k must be at least 1' ) if $n == 0 || $n > 4_294_967_295;
    my $modulus = $n + 1;
    for my $b ( 0 .. 63 ) {
        my $count = grep { ( $_ >> $b ) & 1 } @h;
        return 0 if $count % $modulus;
    }
    return 1;
}

sub _stair_move {
    my ( $c, $i, $s ) = @_;
    if ( $i % 2 == 0 ) {
        my $t = $c->[$i] ^ $s;
        return $t < $c->[$i] ? [ $i, $c->[$i] - $t ] : undef;
    }
    my $prev = $c->[ $i - 1 ];
    my $t    = $prev ^ $s;
    return $t > $prev && $t - $prev <= $c->[$i] ? [ $i, $t - $prev ] : undef;
}

sub staircase_nim_winning_move {
    my ($coins) = @_;
    my @c       = _heaps($coins);
    my $s       = _xor_all( map { $c[$_] } grep { $_ % 2 == 0 } 0 .. $#c );
    return if $s == 0;
    for my $i ( 0 .. $#c ) {
        my $m = _stair_move( \@c, $i, $s );
        return $m if $m;
    }
    return;
}

# Low 64 bits of the Grundy value, and 1 when the value is 2**64 (heap size 2**64 - 1).
sub _lasker {
    my ($n) = @_;
    return ( 0, 1 ) if $n == $MAX;
    my $r = $n % 4;
    return ( $n + 1, 0 ) if $r == 3;
    return ( $n - 1, 0 ) if $r == 0 && $n > 0;
    return ( $n,     0 );
}

sub lasker_nim_grundy {
    my ($n) = @_;
    $n = _u64( $n, 'n' );
    return $n == $MAX ? $MAX : ( _lasker($n) )[0];
}

sub lasker_nim_is_p_position {
    my ($heaps) = @_;
    my ( $low, $wide ) = ( 0, 0 );
    for my $n ( _heaps($heaps) ) {
        my ( $l, $w ) = _lasker($n);
        $low  ^= $l;
        $wide ^= $w;
    }
    return $low == 0 && $wide == 0 ? 1 : 0;
}

1;

__END__

=head1 NAME

Math::RiceMath::Cgt::Nimpos - Positions of nim and its variants

=head1 SYNOPSIS

    use Math::RiceMath::Cgt::Nimpos qw(nim_winning_move);
    my $move = nim_winning_move( [ 3, 4, 5 ] );    # [ 0, 1 ]

=head1 DESCRIPTION

Port of the Rust module C<nimpos>. Heaps are array references of unsigned
64-bit integers. Any other argument throws
C<Math::RiceMath::Cgt::Error::InvalidInput>. Moves are array references
C<[ index, number ]>; no move is the empty list. Tests return 1 or 0.

=head1 FUNCTIONS

=head2 nim_winning_move( $heaps )

The first heap index and its new size that give a zero nim sum.

=head2 misere_nim_is_p_position( $heaps )

True for a P-position of misere nim (Bouton's rule).

=head2 moore_nim_is_p_position( $heaps, $k )

True for a P-position of Moore's Nim_k. Throws C<InvalidInput> named C<k>
when C<$k> is 0.

=head2 staircase_nim_winning_move( $coins )

The step index and the number of coins moved down.

=head2 lasker_nim_grundy( $n )

Grundy value of one heap of Lasker's nim; for 2**64 - 1 the result is 2**64 - 1.

=head2 lasker_nim_is_p_position( $heaps )

True for a P-position of Lasker's nim; exact for every heap.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

Licensed under MIT OR Apache-2.0, at your option.

=cut
