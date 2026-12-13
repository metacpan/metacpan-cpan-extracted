package SolidReference;
use 5.010;
use strict;
use warnings;

# How far a place is from each making of solid, worked out again in
# floating point: the solid's own three ways from sines and cosines, the
# place brought to those ways, and the flat shape's distance from the
# making in t/shape-reference.pl.
#
# A solid is the fourteen numbers the door takes: its middle, its making,
# its flat shape's kind, size, other and sides, half its thickness or how
# far from the axis it is turned, how wide a band of the flat shape is
# drawn, the three parts of a turn it stands at, and its colour. Lengths
# are in 65,536ths and a turn is 2 to the 32nd.

my $PI = 4 * atan2(1, 1);

sub own {
    my ($turn, $lean, $roll) = map { $_ / 4294967296 * 2 * $PI } @_;
    my @axis   = (sin($lean) * cos($turn), sin($lean) * sin($turn), cos($lean));
    my @first  = (cos($lean) * cos($turn), cos($lean) * sin($turn), -sin($lean));
    my @second = (-sin($turn), cos($turn), 0);
    return ([ map { $first[$_] * cos($roll) + $second[$_] * sin($roll) } 0 .. 2 ],
            [ map { $second[$_] * cos($roll) - $first[$_] * sin($roll) } 0 .. 2 ], \@axis);
}

sub distance {
    my ($solid, @at) = @_;
    my ($x, $y, $z, $making, $kind, $size, $other, $sides, $third, $hollow, $turn, $lean, $roll) = @$solid;
    my @off = ($at[0] - $x, $at[1] - $y, $at[2] - $z);
    my @own = own($turn, $lean, $roll);
    my @mine = map { my $way = $_; $off[0] * $way->[0] + $off[1] * $way->[1] + $off[2] * $way->[2] } @own;
    my $flat = sub {
        my ($u, $v) = @_;
        my $whole = ShapeReference::distance($kind, $size, $other, $sides, 0, 0, 0, 0, $u, $v);
        return $whole unless $hollow > 0;
        my $half = int($hollow / 2);
        return abs($whole + $half) - $half;
    };
    if ($making == 2) {
        return $flat->(sqrt($mine[0] ** 2 + $mine[1] ** 2) - $third, $mine[2]);
    }
    my ($inside, $past) = ($flat->($mine[0], $mine[1]), abs($mine[2]) - $third);
    return sqrt($inside ** 2 + $past ** 2) if $inside > 0 && $past > 0;
    return $inside > $past ? $inside : $past;
}

1;
