package ShapeReference;
use 5.010;
use strict;
use warnings;

# How far a point is from each kind of shape, worked out again in floating
# point and by another way round: a bar as the nearest point of a line, a
# polygon as the nearest of its sides taken one at a time, a petal as the
# nearest of two arcs and two tips, a star and a rhombus as the nearest of
# all their edges with the inside found by counting crossings, a flower as
# the nearest of every one of its lobes and of the disc they sit on, a
# drop as a disc and the triangle to its point, and an arc and a pie by
# the angle a point lies at.

my $PI = 4 * atan2(1, 1);

sub hypot { sqrt($_[0] ** 2 + $_[1] ** 2) }

# How far a point is from the line between two others.
sub from_line {
    my ($px, $py, $a, $b) = @_;
    my ($ex, $ey) = ($b->[0] - $a->[0], $b->[1] - $a->[1]);
    my ($qx, $qy) = ($px - $a->[0], $py - $a->[1]);
    my $all = $ex * $ex + $ey * $ey;
    my $along = $all ? ($qx * $ex + $qy * $ey) / $all : 0;
    $along = $along < 0 ? 0 : $along > 1 ? 1 : $along;
    return hypot($qx - $along * $ex, $qy - $along * $ey);
}

# How far a point is from the edge of a shape with corners, under nought
# inside it: the nearest of its edges, and inside where a line from the
# point to the right crosses an odd number of them.
sub from_corners {
    my ($px, $py, @corner) = @_;
    my ($least, $crossed) = (9e9, 0);
    for my $k (0 .. $#corner) {
        my ($a, $b) = ($corner[$k], $corner[ ($k + 1) % @corner ]);
        my $far = from_line($px, $py, $a, $b);
        $least = $far if $far < $least;
        $crossed++ if ($a->[1] > $py) != ($b->[1] > $py) && $px < $a->[0] + ($py - $a->[1]) * ($b->[0] - $a->[0]) / ($b->[1] - $a->[1]);
    }
    return $crossed % 2 ? -$least : $least;
}

# The numbers as the engine takes them: lengths in 65,536ths, a turn in
# 2 to the 32nd. The answer is in 65,536ths as well, and is not rounded.
sub distance {
    my ($kind, $size, $other, $sides, $x, $y, $turn, $swell, $u, $v) = @_;
    my $grown = 1 + $swell / 65536;
    ($size, $other) = map { $_ / 65536 * $grown } $size, $other;
    my ($dx, $dy) = (($u - $x) / 65536, ($v - $y) / 65536);
    my $angle = $turn / 4294967296 * 2 * $PI;
    # The point as the shape sees it.
    my ($px, $py) = ($dx * cos($angle) + $dy * sin($angle), $dy * cos($angle) - $dx * sin($angle));
    my $made;
    if ($kind == 0) {
        $made = hypot($px, $py) - $size;
    } elsif ($kind == 1) {
        $made = abs(hypot($px, $py) - $size) - $other / 2;
    } elsif ($kind == 2) {
        my $nearest = $px < -$size ? -$size : $px > $size ? $size : $px;
        $made = hypot($px - $nearest, $py) - $other / 2;
    } elsif ($kind == 3) {
        my @corner = map { [ $size * cos(2 * $PI * $_ / $sides), $size * sin(2 * $PI * $_ / $sides) ] } 0 .. $sides - 1;
        my ($least, $inside) = (9e9, 1);
        for my $k (0 .. $sides - 1) {
            my ($a, $b) = ($corner[$k], $corner[ ($k + 1) % $sides ]);
            my ($ex, $ey) = ($b->[0] - $a->[0], $b->[1] - $a->[1]);
            my ($qx, $qy) = ($px - $a->[0], $py - $a->[1]);
            $inside = 0 if $ex * $qy - $ey * $qx < 0;
            my $along = ($qx * $ex + $qy * $ey) / ($ex * $ex + $ey * $ey);
            $along = $along < 0 ? 0 : $along > 1 ? 1 : $along;
            my $far = hypot($qx - $along * $ex, $qy - $along * $ey);
            $least = $far if $far < $least;
        }
        $made = $inside ? -$least : $least;
    } elsif ($kind == 7) {
        # A corner at each point and one between each two, nearer the
        # middle.
        $other = $size if $other > $size;
        $made = from_corners($px, $py, map {
            my $far = $_ % 2 ? $other : $size;
            [ $far * cos($PI * $_ / $sides), $far * sin($PI * $_ / $sides) ]
        } 0 .. 2 * $sides - 1);
    } elsif ($kind == 9) {
        $other = $size if $other > $size;
        $made = from_corners($px, $py, [ $size, 0 ], [ 0, $other ], [ -$size, 0 ], [ 0, -$other ]);
    } elsif ($kind == 10) {
        # A disc, and the triangle from its point to where the two lines
        # from the point touch the disc.
        $other = $size if $other < $size;
        my $touch = atan2(sqrt($other * $other - $size * $size), $size);
        my @up   = ($size * cos($touch), $size * sin($touch));
        my @down = ($up[0], -$up[1]);
        my $far = hypot($px, $py);
        my $angle = atan2($py, $px);
        # Its edge: the two lines, and the disc's own edge behind them.
        my $least = from_line($px, $py, \@up, [ $other, 0 ]);
        my $second = from_line($px, $py, \@down, [ $other, 0 ]);
        $least = $second if $second < $least;
        $least = abs($far - $size) if abs($angle) >= $touch && abs($far - $size) < $least;
        my $inside = $far <= $size || from_corners($px, $py, \@up, [ $other, 0 ], \@down) < 0;
        $made = $inside ? -$least : $least;
    } elsif ($kind == 11) {
        # A 24th of a turn each way for each side. Within that it is as
        # far as from the ring, and past it as far as from the nearer end.
        my $open = 2 * $PI * $sides / 24;
        my $angle = atan2($py, $px);
        my $line = abs($angle) <= $open ? abs(hypot($px, $py) - $size)
                 : hypot($px - $size * cos($open), abs($py) - $size * sin($open));
        $made = $line - $other / 2;
    } elsif ($kind == 12) {
        # It opens its other over its size of a half turn each way.
        my $share = $size ? $other / $size : 0;
        $share = 1 if $share > 1;
        my $open = $PI * $share;
        my $angle = atan2($py, $px);
        my $far = hypot($px, $py);
        my @up   = ($size * cos($open), $size * sin($open));
        my @down = ($up[0], -$up[1]);
        my $least = from_line($px, $py, [ 0, 0 ], \@up);
        my $second = from_line($px, $py, [ 0, 0 ], \@down);
        $least = $second if $second < $least;
        $least = abs($far - $size) if abs($angle) <= $open && abs($far - $size) < $least;
        $made = $far <= $size && abs($angle) <= $open ? -$least : $least;
    } elsif ($kind == 8) {
        my $lobes = $sides;
        $other = $size if $other > $size;
        my $sits = $size - $other;
        $made = hypot($px, $py) - $sits;
        for my $k (0 .. $lobes - 1) {
            my $far = hypot($px - $sits * cos(2 * $PI * $k / $lobes), $py - $sits * sin(2 * $PI * $k / $lobes)) - $other;
            $made = $far if $far < $made;
        }
    } elsif ($kind == 5) {
        # A disc with a smaller one bitten out of it, 45 hundredths of its
        # radius to one side: outside the disc, or inside the bite.
        my ($outer, $bite) = (hypot($px, $py) - $size, $other - hypot($px - 0.45 * $size, $py));
        $made = $outer > $bite ? $outer : $bite;
    } elsif ($kind == 6) {
        # Two bars across each other: the nearer of the two.
        my $bar = sub {
            my ($x, $y) = @_;
            my $nearest = $x < -$size ? -$size : $x > $size ? $size : $x;
            return hypot($x - $nearest, $y) - $other / 2;
        };
        my ($one, $two) = ($bar->($px, $py), $bar->($py, $px));
        $made = $one < $two ? $one : $two;
    } else {
        my @from = (hypot($px + $other, $py), hypot($px - $other, $py));
        if ($from[0] <= $size && $from[1] <= $size) {
            $made = ($from[0] > $from[1] ? $from[0] : $from[1]) - $size;
        } else {
            my $tip = sqrt($size * $size - $other * $other);
            $made = hypot($px, $py - $tip);
            my $down = hypot($px, $py + $tip);
            $made = $down if $down < $made;
            for my $disc ([ -$other, 1 ], [ $other, 0 ]) {
                my ($middle, $its) = @$disc;
                my $far = hypot($px - $middle, $py);
                next unless $far > 0;
                # The nearest of this disc's rim is part of the petal only
                # where it is inside the other disc.
                my ($rx, $ry) = ($middle + ($px - $middle) * $size / $far, $py * $size / $far);
                next if hypot($rx + $middle, $ry) > $size;
                $made = abs($far - $size) if abs($far - $size) < $made;
            }
        }
    }
    return $made * 65536;
}

1;
