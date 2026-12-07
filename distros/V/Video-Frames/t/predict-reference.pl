use 5.010;
use strict;
use warnings;

# Prediction inside a frame a third time, in Perl, from the standard's
# equations (8.3.1.2, 8.3.3, 8.3.4), each written over p(x, y): the sample
# at x across and y down from the block's corner, where -1 is the row
# above or the column to the left.

package PredictReference;

use POSIX ();

sub clip { my ($v) = @_; $v < 0 ? 0 : $v > 255 ? 255 : $v }
sub down { POSIX::floor($_[0] / 2 ** $_[1]) }

# The neighbours as a function: $above->[x] for y of -1 and x from 0,
# $left->[y] for x of -1, and the corner.
sub neighbours {
    my ($above, $left, $corner) = @_;
    return sub {
        my ($x, $y) = @_;
        return $corner if $x == -1 && $y == -1;
        return $above->[$x] if $y == -1;
        return $left->[$y];
    };
}

# The nine ways of a 4 by 4 block. $has is { above, left, corner }. The
# samples above and to the right are in $above->[4 .. 7]: where they are
# not there the caller has put the fourth sample in their place, as the
# standard says to.
sub four {
    my ($mode, $above, $left, $corner, $has) = @_;
    my $p = neighbours($above, $left, $corner);
    my %needs = (0 => ['above'], 1 => ['left'], 2 => [], 3 => ['above'], 4 => [qw(above left corner)],
                 5 => [qw(above left corner)], 6 => [qw(above left corner)], 7 => ['above'], 8 => ['left']);
    return if grep { !$has->{$_} } @{ $needs{$mode} };
    my @out;
    for my $y (0 .. 3) {
        for my $x (0 .. 3) {
            my $v;
            if ($mode == 0) { $v = $p->($x, -1) }
            elsif ($mode == 1) { $v = $p->(-1, $y) }
            elsif ($mode == 2) {
                my $top = 0; $top += $p->($_, -1) for 0 .. 3;
                my $side = 0; $side += $p->(-1, $_) for 0 .. 3;
                $v = $has->{above} && $has->{left} ? ($top + $side + 4) >> 3
                   : $has->{left} ? ($side + 2) >> 2
                   : $has->{above} ? ($top + 2) >> 2 : 128;
            }
            elsif ($mode == 3) {
                $v = $x == 3 && $y == 3 ? ($p->(6, -1) + 3 * $p->(7, -1) + 2) >> 2
                   : ($p->($x + $y, -1) + 2 * $p->($x + $y + 1, -1) + $p->($x + $y + 2, -1) + 2) >> 2;
            }
            elsif ($mode == 4) {
                $v = $x > $y ? ($p->($x - $y - 2, -1) + 2 * $p->($x - $y - 1, -1) + $p->($x - $y, -1) + 2) >> 2
                   : $x < $y ? ($p->(-1, $y - $x - 2) + 2 * $p->(-1, $y - $x - 1) + $p->(-1, $y - $x) + 2) >> 2
                   : ($p->(0, -1) + 2 * $p->(-1, -1) + $p->(-1, 0) + 2) >> 2;
            }
            elsif ($mode == 5) {
                my $z = 2 * $x - $y;
                my $k = $x - ($y >> 1);
                $v = $z >= 0 && $z % 2 == 0 ? ($p->($k - 1, -1) + $p->($k, -1) + 1) >> 1
                   : $z >= 0 ? ($p->($k - 2, -1) + 2 * $p->($k - 1, -1) + $p->($k, -1) + 2) >> 2
                   : $z == -1 ? ($p->(-1, 0) + 2 * $p->(-1, -1) + $p->(0, -1) + 2) >> 2
                   : ($p->(-1, $y - 1) + 2 * $p->(-1, $y - 2) + $p->(-1, $y - 3) + 2) >> 2;
            }
            elsif ($mode == 6) {
                my $z = 2 * $y - $x;
                my $k = $y - ($x >> 1);
                $v = $z >= 0 && $z % 2 == 0 ? ($p->(-1, $k - 1) + $p->(-1, $k) + 1) >> 1
                   : $z >= 0 ? ($p->(-1, $k - 2) + 2 * $p->(-1, $k - 1) + $p->(-1, $k) + 2) >> 2
                   : $z == -1 ? ($p->(-1, 0) + 2 * $p->(-1, -1) + $p->(0, -1) + 2) >> 2
                   : ($p->($x - 1, -1) + 2 * $p->($x - 2, -1) + $p->($x - 3, -1) + 2) >> 2;
            }
            elsif ($mode == 7) {
                my $k = $x + ($y >> 1);
                $v = $y % 2 == 0 ? ($p->($k, -1) + $p->($k + 1, -1) + 1) >> 1
                   : ($p->($k, -1) + 2 * $p->($k + 1, -1) + $p->($k + 2, -1) + 2) >> 2;
            }
            else {
                my $z = $x + 2 * $y;
                my $k = $y + ($x >> 1);
                $v = $z > 5 ? $p->(-1, 3)
                   : $z == 5 ? ($p->(-1, 2) + 3 * $p->(-1, 3) + 2) >> 2
                   : $z % 2 == 0 ? ($p->(-1, $k) + $p->(-1, $k + 1) + 1) >> 1
                   : ($p->(-1, $k) + 2 * $p->(-1, $k + 1) + $p->(-1, $k + 2) + 2) >> 2;
            }
            push @out, $v;
        }
    }
    return @out;
}

# The plane through a block of 16 or of 8.
sub plane {
    my ($side, $p) = @_;
    my $half = $side / 2;
    my ($h, $v) = (0, 0);
    for my $i (0 .. $half - 1) {
        $h += ($i + 1) * ($p->($half + $i, -1) - $p->($half - 2 - $i, -1));
        $v += ($i + 1) * ($p->(-1, $half + $i) - $p->(-1, $half - 2 - $i));
    }
    my $a = 16 * ($p->(-1, $side - 1) + $p->($side - 1, -1));
    my ($b, $c) = map { down(($side == 16 ? 5 : 34) * $_ + 32, 6) } $h, $v;
    my @out;
    for my $y (0 .. $side - 1) {
        for my $x (0 .. $side - 1) {
            push @out, clip(down($a + $b * ($x - ($half - 1)) + $c * ($y - ($half - 1)) + 16, 5));
        }
    }
    return @out;
}

# The four ways of 16 by 16: vertical, horizontal, DC, plane.
sub sixteen {
    my ($mode, $above, $left, $corner, $has) = @_;
    my $p = neighbours($above, $left, $corner);
    return if $mode == 0 && !$has->{above};
    return if $mode == 1 && !$has->{left};
    return if $mode == 3 && grep { !$has->{$_} } qw(above left corner);
    return plane(16, $p) if $mode == 3;
    my ($top, $side) = (0, 0);
    $top  += $above->[$_] for 0 .. 15;
    $side += $left->[$_] for 0 .. 15;
    my $dc = $has->{above} && $has->{left} ? ($top + $side + 16) >> 5
           : $has->{left} ? ($side + 8) >> 4
           : $has->{above} ? ($top + 8) >> 4 : 128;
    my @out;
    for my $y (0 .. 15) {
        for my $x (0 .. 15) {
            push @out, $mode == 0 ? $above->[$x] : $mode == 1 ? $left->[$y] : $dc;
        }
    }
    return @out;
}

# The four ways of a colour block of 8 by 8: DC, horizontal, vertical,
# plane. Each quarter has a DC of its own (8.3.4.1 to 8.3.4.3).
sub eight {
    my ($mode, $above, $left, $corner, $has) = @_;
    my $p = neighbours($above, $left, $corner);
    return if $mode == 1 && !$has->{left};
    return if $mode == 2 && !$has->{above};
    return if $mode == 3 && grep { !$has->{$_} } qw(above left corner);
    return plane(8, $p) if $mode == 3;
    my @out;
    for my $y (0 .. 7) {
        for my $x (0 .. 7) {
            if ($mode == 1) { push @out, $left->[$y]; next }
            if ($mode == 2) { push @out, $above->[$x]; next }
            my ($x0, $y0) = (4 * int($x / 4), 4 * int($y / 4));
            my ($top, $side) = (0, 0);
            $top  += $above->[ $x0 + $_ ] for 0 .. 3;
            $side += $left->[ $y0 + $_ ] for 0 .. 3;
            my $dc;
            if (($x0 == 0 && $y0 == 0) || ($x0 > 0 && $y0 > 0)) {
                $dc = $has->{above} && $has->{left} ? ($top + $side + 4) >> 3
                    : $has->{above} ? ($top + 2) >> 2
                    : $has->{left} ? ($side + 2) >> 2 : 128;
            } elsif ($x0 > 0) {
                $dc = $has->{above} ? ($top + 2) >> 2 : $has->{left} ? ($side + 2) >> 2 : 128;
            } else {
                $dc = $has->{left} ? ($side + 2) >> 2 : $has->{above} ? ($top + 2) >> 2 : 128;
            }
            push @out, $dc;
        }
    }
    return @out;
}

1;
