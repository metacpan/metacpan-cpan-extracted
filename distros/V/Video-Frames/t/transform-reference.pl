use 5.010;
use strict;
use warnings;

# The transform, the quantiser and the way back a second time, in Perl,
# from the equations: matrices multiplied out, and the standard's own
# steps for the way back.

package TransformReference;

use POSIX ();

sub half { POSIX::floor($_[0] / 2) }

sub product {
    my ($a, $b) = @_;
    my @out;
    for my $i (0 .. $#$a) {
        for my $j (0 .. $#{ $b->[0] }) {
            my $sum = 0;
            $sum += $a->[$i][$_] * $b->[$_][$j] for 0 .. $#$b;
            $out[$i][$j] = $sum;
        }
    }
    return \@out;
}

sub turned { my ($m) = @_; return [ map { my $j = $_; [ map { $_->[$j] } @$m ] } 0 .. $#{ $m->[0] } ] }
sub square { my ($n, @flat) = @_; return [ map { [ @flat[ $_ * $n .. $_ * $n + $n - 1 ] ] } 0 .. $n - 1 ] }
sub flat   { map { @$_ } @{ $_[0] } }

our $CORE = [ [ 1, 1, 1, 1 ], [ 2, 1, -1, -2 ], [ 1, -1, -1, 1 ], [ 1, -2, 2, -1 ] ];
our $ONES = [ [ 1, 1, 1, 1 ], [ 1, 1, -1, -1 ], [ 1, -1, -1, 1 ], [ 1, -1, 1, -1 ] ];
our $TWO  = [ [ 1, 1 ], [ 1, -1 ] ];

# What is left of a block, through the core matrix from both sides.
sub forward4 { flat(product(product($CORE, square(4, @_)), turned($CORE))) }

# The standard's way back (8.5.12.2): each row, then each column, then 32
# is added and the sum divided by 64 rounding down.
sub line_back {
    my @d = @_;
    my ($e0, $e1) = ($d[0] + $d[2], $d[0] - $d[2]);
    my ($e2, $e3) = (half($d[1]) - $d[3], $d[1] + half($d[3]));
    return ($e0 + $e3, $e1 + $e2, $e1 - $e2, $e0 - $e3);
}

sub inverse4 {
    my $rows = [ map { [ line_back(@$_) ] } @{ square(4, @_) } ];
    my $columns = [ map { [ line_back(@$_) ] } @{ turned($rows) } ];
    return map { POSIX::floor(($_ + 32) / 64) } flat(turned($columns));
}

# The numbers of the standard for the way back (8.5.9), and the numbers
# that go forward, by QP % 6 and the kind of place.
our @BACK  = ([ 10, 16, 13 ], [ 11, 18, 14 ], [ 13, 20, 16 ], [ 14, 23, 18 ], [ 16, 25, 20 ], [ 18, 29, 23 ]);
our @FORTH = ([ 13107, 5243, 8066 ], [ 11916, 4660, 7490 ], [ 10082, 4194, 6554 ],
              [ 9362, 3647, 5825 ], [ 8192, 3355, 5243 ], [ 7282, 2893, 4559 ]);

sub kind_of {
    my ($place) = @_;
    my ($row, $column) = (int($place / 4), $place % 4);
    return 0 if $row % 2 == 0 && $column % 2 == 0;
    return 1 if $row % 2 == 1 && $column % 2 == 1;
    return 2;
}

# (|c| * MF + f) >> qbits with the sign put back. qbits is 15 + QP / 6 and
# f is 2 to the qbits over 3. A DC coefficient has one more bit and twice f.
sub quantise {
    my ($qp, $dc, @c) = @_;
    my $bits = 15 + int($qp / 6);
    my $f = int(2 ** $bits / 3);
    ($bits, $f) = ($bits + 1, 2 * $f) if $dc;
    return map {
        my $c = $c[$_];
        my $level = int((abs($c) * $FORTH[ $qp % 6 ][ $dc ? 0 : kind_of($_) ] + $f) / 2 ** $bits);
        $c < 0 ? -$level : $level;
    } 0 .. $#c;
}

sub restore {
    my ($qp, @levels) = @_;
    return map { $levels[$_] * $BACK[ $qp % 6 ][ kind_of($_) ] * 2 ** int($qp / 6) } 0 .. $#levels;
}

# The DC coefficients of a 16 by 16 macroblock: through the matrix of ones
# both ways and halved, rounding up. Back (8.5.10): through it both ways,
# times 16 times the first number, shifted left where QP is 36 or more and
# right with rounding where it is less.
sub dc16_forward { map { POSIX::floor(($_ + 1) / 2) } flat(product(product($ONES, square(4, @_)), turned($ONES))) }

sub dc16_inverse {
    my ($qp, @c) = @_;
    my $scale = 16 * $BACK[ $qp % 6 ][0];
    my $steps = int($qp / 6);
    return map {
        $steps >= 6 ? $_ * $scale * 2 ** ($steps - 6)
                    : POSIX::floor(($_ * $scale + 2 ** (5 - $steps)) / 2 ** (6 - $steps))
    } flat(product(product($ONES, square(4, @c)), turned($ONES)));
}

# The four of a colour plane (8.5.11.2).
sub dc2_forward { flat(product(product($TWO, square(2, @_)), turned($TWO))) }

sub dc2_inverse {
    my ($qp, @c) = @_;
    my $scale = 16 * $BACK[ $qp % 6 ][0] * 2 ** int($qp / 6);
    return map { POSIX::floor($_ * $scale / 32) } flat(product(product($TWO, square(2, @c)), turned($TWO)));
}

# The standard's Table 8-15, for an offset of 0.
sub qp_chroma {
    my ($qp) = @_;
    return $qp if $qp < 30;
    return (29, 30, 31, 32, 32, 33, 34, 34, 35, 35, 36, 36, 37, 37, 37, 38, 38, 38, 39, 39, 39, 39)[ $qp - 30 ];
}

1;
