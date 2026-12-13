package RoomReference;
use 5.010;
use strict;
use warnings;

# A ray followed through a box of mirrors by another way: in floating
# point, bounced off each wall where it meets it, with the place it has
# reached as its new beginning each time. The engine never moves the place:
# it replaces the ray by its image and goes on from the same eye.
#
# Lengths are in 65,536ths, as the engine takes them. The answer is how the
# ray ended (0 a ball, 1 the depth), which ball, how far in all, how many
# mirrors it passed, and how close it came to grazing anything, so that a
# ray too near a toss-up can be left out of a comparison.

sub followed {
    my ($size, $balls, $at, $way, $depth) = @_;
    my @place = @$at;
    my $long = sqrt($way->[0] ** 2 + $way->[1] ** 2 + $way->[2] ** 2);
    my @going = map { $_ / $long } @$way;
    my ($far, $mirrors, $margin) = (0, 0, 9e9);
    while (1) {
        # The wall it leaves the box through, and how far that is.
        my ($wall_far, $axis) = (9e18, -1);
        for my $k (0 .. 2) {
            next unless $going[$k];
            my $to = $going[$k] > 0 ? ($size->[$k] - $place[$k]) / $going[$k] : -$place[$k] / $going[$k];
            if ($to < $wall_far) {
                $margin = $wall_far - $to if $wall_far - $to < $margin;
                ($wall_far, $axis) = ($to, $k);
            } elsif ($to - $wall_far < $margin) {
                $margin = $to - $wall_far;
            }
        }
        # The ball it meets before that, if any.
        my ($ball, $ball_far) = (-1, 9e18);
        for my $n (0 .. $#$balls) {
            my ($x, $y, $z, $radius) = @{ $balls->[$n] };
            my @off = ($x - $place[0], $y - $place[1], $z - $place[2]);
            my $along = $off[0] * $going[0] + $off[1] * $going[1] + $off[2] * $going[2];
            my $aside = sqrt(abs($off[0] ** 2 + $off[1] ** 2 + $off[2] ** 2 - $along ** 2));
            $margin = abs($aside - $radius) if $along > -$radius && $along < $wall_far + $radius && abs($aside - $radius) < $margin;
            next if $aside >= $radius;
            my $half = sqrt($radius ** 2 - $aside ** 2);
            next if $along + $half <= 0 || $along - $half > $wall_far;
            $margin = abs($along - $half - $wall_far) if abs($along - $half - $wall_far) < $margin;
            my $to = $along - $half < 0 ? 0 : $along - $half;
            ($ball, $ball_far) = ($n, $to) if $to < $ball_far;
        }
        return (0, $ball, $far + $ball_far, $mirrors, $margin) if $ball >= 0;
        return (1, -1, $far + $wall_far, $mirrors, $margin) if $mirrors == $depth;
        $place[$_] += $going[$_] * $wall_far for 0 .. 2;
        $going[$axis] = -$going[$axis];
        $far += $wall_far;
        $mirrors++;
    }
}

# The same in a room of any flat mirrors, each given as a way across it
# and where: a place is inside where across . place >= where for each. A
# room that does not close is left by a ray that meets no mirror (2).
sub followed_in {
    my ($planes, $balls, $at, $way, $depth) = @_;
    my @place = @$at;
    my $long = sqrt($way->[0] ** 2 + $way->[1] ** 2 + $way->[2] ** 2);
    my @going = map { $_ / $long } @$way;
    my ($far, $mirrors, $margin) = (0, 0, 9e9);
    while (1) {
        # The mirror it goes out through, and how far that is.
        my ($wall_far, $through) = (9e18, -1);
        for my $n (0 .. $#$planes) {
            my ($x, $y, $z, $where) = @{ $planes->[$n] };
            my $out = $x * $going[0] + $y * $going[1] + $z * $going[2];
            next unless $out < 0;
            my $to = ($where - $x * $place[0] - $y * $place[1] - $z * $place[2]) / $out;
            $to = 0 if $to < 0;
            if ($to < $wall_far) {
                $margin = $wall_far - $to if $wall_far - $to < $margin;
                ($wall_far, $through) = ($to, $n);
            } elsif ($to - $wall_far < $margin) {
                $margin = $to - $wall_far;
            }
        }
        my ($ball, $ball_far) = (-1, 9e18);
        for my $n (0 .. $#$balls) {
            my ($x, $y, $z, $radius) = @{ $balls->[$n] };
            my @off = ($x - $place[0], $y - $place[1], $z - $place[2]);
            my $along = $off[0] * $going[0] + $off[1] * $going[1] + $off[2] * $going[2];
            my $aside = sqrt(abs($off[0] ** 2 + $off[1] ** 2 + $off[2] ** 2 - $along ** 2));
            $margin = abs($aside - $radius) if $along > -$radius && $along < $wall_far + $radius && abs($aside - $radius) < $margin;
            next if $aside >= $radius;
            my $half = sqrt($radius ** 2 - $aside ** 2);
            next if $along + $half <= 0 || $along - $half > $wall_far;
            $margin = abs($along - $half - $wall_far) if abs($along - $half - $wall_far) < $margin;
            my $to = $along - $half < 0 ? 0 : $along - $half;
            ($ball, $ball_far) = ($n, $to) if $to < $ball_far;
        }
        return (0, $ball, $far + $ball_far, $mirrors, $margin) if $ball >= 0;
        # A mirror 32,768 lengths along or more is never met.
        return (2, -1, $far, $mirrors, $margin) if $through < 0 || $far + $wall_far >= 2 ** 31;
        return (1, -1, $far + $wall_far, $mirrors, $margin) if $mirrors == $depth;
        $place[$_] += $going[$_] * $wall_far for 0 .. 2;
        my ($x, $y, $z) = @{ $planes->[$through] };
        my $twice = 2 * ($x * $going[0] + $y * $going[1] + $z * $going[2]) / ($x ** 2 + $y ** 2 + $z ** 2);
        @going = ($going[0] - $twice * $x, $going[1] - $twice * $y, $going[2] - $twice * $z);
        $far += $wall_far;
        $mirrors++;
    }
}

# A ray followed past upright walls until it is so high, the same way: its
# place across the floor is bounced off each wall it meets, and how high
# it is rises all the while. The answer is how it ended (0 arrived, 1 the
# depth), how many walls it passed, where it then is, and how close it
# came to a toss-up.
sub reached_in {
    my ($walls, $at, $way, $high, $depth) = @_;
    my @place = @$at;
    my $long = sqrt($way->[0] ** 2 + $way->[1] ** 2 + $way->[2] ** 2);
    my @going = map { $_ / $long } @$way;
    my $left = ($high - $place[2]) / $going[2];
    my ($passed, $margin) = (0, 9e9);
    while (1) {
        my ($wall_far, $through) = (9e18, -1);
        for my $n (0 .. $#$walls) {
            my ($x, $y, $where) = @{ $walls->[$n] };
            my $out = $x * $going[0] + $y * $going[1];
            next unless $out < 0;
            my $to = ($where - $x * $place[0] - $y * $place[1]) / $out;
            $to = 0 if $to < 0;
            if ($to < $wall_far) {
                $margin = $wall_far - $to if $wall_far - $to < $margin;
                ($wall_far, $through) = ($to, $n);
            } elsif ($to - $wall_far < $margin) {
                $margin = $to - $wall_far;
            }
        }
        $margin = abs($wall_far - $left) if abs($wall_far - $left) < $margin;
        if ($through < 0 || $wall_far >= $left) {
            return (0, $passed, $place[0] + $going[0] * $left, $place[1] + $going[1] * $left, $margin);
        }
        return (1, $passed, 0, 0, $margin) if $passed == $depth;
        $place[$_] += $going[$_] * $wall_far for 0, 1;
        $left -= $wall_far;
        my ($x, $y) = @{ $walls->[$through] };
        my $twice = 2 * ($x * $going[0] + $y * $going[1]) / ($x ** 2 + $y ** 2);
        @going[ 0, 1 ] = ($going[0] - $twice * $x, $going[1] - $twice * $y);
        $passed++;
    }
}

1;
