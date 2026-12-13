#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Math::BigInt ();
use Video::Kaleidoscope;

# A ray in a box of six mirrors: its image in a mirror is exact, and which
# mirror it meets first is decided without rounding. Held here to a making
# with whole numbers of any size.

my $one = 65536;
my $state = 8080;
sub drawn {
    $state = ($state * 16807) % 2147483647;
    return $state % $_[0];
}

sub image { [ Video::Kaleidoscope::_ray_image(@_) ] }

# To the nearest, a half going away from nought.
{
    is(Video::Kaleidoscope::_near(7, 2), 4, 'seven halves is four, to the nearest');
    is(Video::Kaleidoscope::_near(-7, 2), -4, 'and less seven halves is less four');
    is(Video::Kaleidoscope::_near(5, 3), 2, 'five thirds is two');
    is(Video::Kaleidoscope::_near(4, 3), 1, 'and four thirds is one');
    is(Video::Kaleidoscope::_near(0, 9), 0, 'nought over anything is nought');
    my $uneven = grep { Video::Kaleidoscope::_near(-$_->[0], $_->[1]) != -Video::Kaleidoscope::_near(@$_) } map { [ drawn(1 << 30), 1 + drawn(1 << 20) ] } 1 .. 2000;
    is($uneven, 0, 'the nearest to less a number is less the nearest to it, for 2,000 numbers');
    ok(!eval { Video::Kaleidoscope::_near(1, 0); 1 }, 'and nothing is over nought');
}

# The six mirrors of a box as a making with big numbers has them: across
# one coordinate, with the inside toward more of it or toward less.
sub mirrors {
    my (@size) = @_;
    return map { ([ $_, 1, 0 ], [ $_, -1, $size[$_] ]) } 0 .. 2;
}

# Which mirror a ray meets first, with whole numbers of any size: for each
# mirror it is heading out through, how far inside it the eye is over how
# fast the way leaves it. The least fraction wins, and the lowest numbered
# of equals.
sub first_of {
    my ($size, $at, $way) = @_;
    my @mirror = mirrors(@$size);
    my ($first, $best_upper, $best_lower) = (-1);
    for my $n (0 .. $#mirror) {
        my ($which, $toward, $place) = @{ $mirror[$n] };
        my $lower = Math::BigInt->new(-$toward * $way->[$which]);
        next unless $lower > 0;
        my $upper = Math::BigInt->new($toward * ($at->[$which] - $place));
        if ($first < 0 || $upper * $best_lower < $best_upper * $lower) {
            ($first, $best_upper, $best_lower) = ($n, $upper, $lower);
        }
    }
    return ($first, $best_upper, $best_lower);
}

{
    my ($wrong, $apart, $same_place) = (0, 0, 0);
    for (1 .. 20_000) {
        my @size = map { 20000 + drawn(200000) } 0 .. 2;
        my @at = map { drawn($size[$_] + 1) } 0 .. 2;
        my @way = map { drawn(1 << 27) - (1 << 26) } 0 .. 2;
        @way = (1, 0, 0) unless grep { $_ } @way;
        my @got = @{ image(\@size, \@at, \@way, 0) };
        my ($first, $upper, $lower) = first_of(\@size, \@at, \@way);
        $wrong++ unless $got[6] == $first;
        $apart++ unless $first < 0 || Math::BigInt->new($got[7]) * $lower == Math::BigInt->new($got[8]) * $upper;
    }
    is($wrong, 0, 'for 20,000 rays in boxes of every size the mirror met first is the one a making with big numbers gives');
    is($apart, 0, 'and it is met at the same fraction of the way');
}

# Rays made to meet two mirrors, and three, at one place: the lowest
# numbered is the answer.
{
    my @size = (70000, 90000, 110000);
    my @at = (30000, 20000, 50000);
    is(image(\@size, \@at, [ 40000, 70000, 60000 ], 0)->[6], 1, 'a ray to the far corner meets three mirrors at once, and the lowest numbered is the answer');
    is(image(\@size, \@at, [ -30000, -20000, -50000 ], 0)->[6], 0, 'and to the near corner');
    is(image(\@size, \@at, [ 40000, 70000, 0 ], 0)->[6], 1, 'a ray to an upright edge meets two');
    is(image(\@size, \@at, [ 0, 70000, 60000 ], 0)->[6], 3, 'and one to a level edge');
    is(image(\@size, \@at, [ 0, 0, 1 ], 0)->[6], 5, 'a ray straight up meets the ceiling');
    is(image(\@size, \@at, [ 0, 0, -1 ], 0)->[6], 4, 'and one straight down the floor');
    is(image(\@size, [ 0, 20000, 50000 ], [ 0, 5, 0 ], 0)->[6], 3, 'a ray that runs along a mirror does not meet it');
    is(image(\@size, [ 0, 20000, 50000 ], [ -1, 5, 0 ], 0)->[6], 0, 'and one that begins on a mirror and leaves through it meets it there');
    is(image(\@size, [ 0, 20000, 50000 ], [ -1, 5, 0 ], 0)->[7], 0, 'at no distance at all');
}

# The image of a ray in a mirror, and the image of that in the same mirror.
{
    my ($wrong, $back, $still) = (0, 0, 0);
    for (1 .. 5000) {
        my @size = map { 20000 + drawn(200000) } 0 .. 2;
        my @at = map { drawn(4000000) - 2000000 } 0 .. 2;
        my @way = map { drawn(1 << 27) - (1 << 26) } 0 .. 2;
        @way = (0, 1, 0) unless grep { $_ } @way;
        for my $n (0 .. 5) {
            my ($which, $toward, $place) = @{ (mirrors(@size))[$n] };
            my @got = @{ image(\@size, \@at, \@way, $n) };
            my @want_at = @at;
            my @want_way = @way;
            $want_at[$which] = 2 * $place - $at[$which];
            $want_way[$which] = -$way[$which];
            $wrong++ unless "@got[ 0 .. 5 ]" eq "@want_at @want_way";
            my @twice = @{ image(\@size, [ @got[ 0 .. 2 ] ], [ @got[ 3 .. 5 ] ], $n) };
            $back++ unless "@twice[ 0 .. 5 ]" eq "@at @way";
            # A place on the mirror is its own image.
            my @on = @at;
            $on[$which] = $place;
            $still++ unless "@{ image(\@size, \@on, \@way, $n) }[ 0 .. 2 ]" eq "@on";
        }
    }
    is($wrong, 0, 'the image of a ray in a mirror of a box is its eye as far the other side and its way turned over, for 30,000 images');
    is($back, 0, 'the image of an image in the same mirror is the ray');
    is($still, 0, 'and a place on a mirror is its own image');
}

# What is no ray and no box.
{
    my @size = (70000, 90000, 110000);
    is(scalar(@{ image(\@size, [ 1, 2, 3 ], [ 0, 0, 0 ], 0) }), 0, 'a way of no length is no ray');
    is(scalar(@{ image(\@size, [ 1 << 24, 2, 3 ], [ 1, 0, 0 ], 0) }), 0, 'an eye further off than an eye may be is refused');
    is(scalar(@{ image(\@size, [ 1, -(1 << 24), 3 ], [ 1, 0, 0 ], 0) }), 0, 'either way');
    is(scalar(@{ image(\@size, [ 1, 2, 3 ], [ 1 << 27, 0, 0 ], 0) }), 0, 'and so is a way longer than a way may be');
    is(scalar(@{ image(\@size, [ 1, 2, 3 ], [ 1, 0, -(1 << 27) ], 0) }), 0, 'either way');
    is(scalar(@{ image([ 0, 90000, 110000 ], [ 1, 2, 3 ], [ 1, 0, 0 ], 0) }), 0, 'a box of no width is no box');
    is(scalar(@{ image([ 70000, 4 * $one + 1, 110000 ], [ 1, 2, 3 ], [ 1, 0, 0 ], 0) }), 0, 'nor one more than 4 deep');
    is(scalar(@{ image(\@size, [ 1, 2, 3 ], [ 1, 0, 0 ], 6) }), 0, 'and a box has six mirrors');
    ok(!eval { image([ 1, 2 ], [ 1, 2, 3 ], [ 1, 0, 0 ], 0); 1 }, 'a box has three sizes');
    ok(!eval { image('box', [ 1, 2, 3 ], [ 1, 0, 0 ], 0); 1 }, 'in a list');
}

done_testing;
