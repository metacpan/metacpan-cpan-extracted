package Math::RiceMath::Cgt::Wythoff;

use strict;
use warnings;

use Exporter qw(import);
use Math::BigInt;
use Math::RiceMath::Cgt::Error;

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(wythoff_pair is_wythoff_p_position wythoff_winning_move);

my $U64_MAX = Math::BigInt->new('18446744073709551615');

sub _big {
    my ($n) = @_;
    return Math::BigInt->new("$n");
}

# floor(sqrt(5 v^2)) for a Math::BigInt v.
sub _root {
    my ($v) = @_;
    return $v->copy->bmul($v)->bmul(5)->bsqrt;
}

# The pair (a_k, b_k) as Math::BigInt values; NoValue when b_k is above u64::MAX.
sub _pair {
    my ($k) = @_;
    my $a   = $k->copy->badd( _root($k) )->brsft(1);
    my $b   = $a->copy->badd($k);
    if ( $b > $U64_MAX ) {
        Math::RiceMath::Cgt::Error::NoValue->throw(
            reason => 'the result or an intermediate value does not fit its type' );
    }
    return ( $a, $b );
}

sub _plain {
    my (@big) = @_;
    return map { 0 + $_->bstr } @big;
}

sub wythoff_pair {
    my ($k) = @_;
    return _plain( _pair( _big($k) ) );
}

sub _is_p {
    my ( $x, $y ) = @_;
    ( $x, $y ) = ( $y, $x ) if $x > $y;
    my ($low) = eval { _pair( $y->copy->bsub($x) ) };
    return defined $low && $low == $x;
}

sub is_wythoff_p_position {
    my ( $a, $b ) = @_;
    return _is_p( _big($a), _big($b) ) ? 1 : 0;
}

# Keep the legal move (x, y) to a P-position when it beats the best so far.
sub _consider {
    my ( $from, $x, $y, $best ) = @_;
    my ( $a, $b ) = @{$from};
    return if $x > $a || $y > $b || ( $x == $a && $y == $b );
    return if $x != $a && $y != $b && $a - $x != $b - $y;
    my $sum = $x + $y;
    if (   !@{$best}
        || $sum > $best->[0] + $best->[1]
        || $sum == $best->[0] + $best->[1] && $x > $best->[0] )
    {
        @{$best} = ( $x, $y );
    }
    return;
}

sub _consider_pair {
    my ( $from, $k, $best ) = @_;
    my ( $x, $y ) = eval { _pair($k) };
    return if !defined $x;
    _consider( $from, $x, $y, $best );
    _consider( $from, $y, $x, $best );
    return;
}

sub wythoff_winning_move {
    my ( $heap_a, $heap_b ) = @_;
    my ( $a,      $b )      = ( _big($heap_a), _big($heap_b) );
    return if _is_p( $a, $b );
    my @best;
    my $from = [ $a, $b ];
    _consider_pair( $from, $a->copy->bsub($b)->babs, \@best );
    for my $v ( $a, $b ) {
        my $root  = _root($v);
        my $lower = $root->copy->bsub($v)->brsft(1);
        my $upper = $v->copy->bmul(3)->bsub($root)->brsft(1);
        for my $j ( $lower, $upper ) {
            my $first = $j > 3 ? $j - 3 : _big(0);
            for ( my $k = $first->copy; $k <= $j + 3; $k->binc ) {
                _consider_pair( $from, $k->copy, \@best );
            }
        }
    }
    return _plain(@best);
}

1;

__END__

=head1 NAME

Math::RiceMath::Cgt::Wythoff - P-positions and winning moves of Wythoff's game

=head1 SYNOPSIS

    use Math::RiceMath::Cgt::Wythoff qw(wythoff_pair);
    my ( $a, $b ) = wythoff_pair(2);    # 3, 5

=head1 DESCRIPTION

Integer arithmetic only, with C<Math::BigInt> inside, so the digits equal the
Rust values for every C<u64> heap.

=head1 FUNCTIONS

=head2 wythoff_pair( $k )

The list C<(a_k, b_k)>. Throws C<NoValue> when C<b_k> is above 2^64 - 1.

=head2 is_wythoff_p_position( $a, $b )

1 when the heaps form a P-position in either order, else 0.

=head2 wythoff_winning_move( $a, $b )

The heaps after a winning move, in the input order, as a list; the empty list
for a P-position.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

Licensed under MIT OR Apache-2.0, at your option.

=cut
