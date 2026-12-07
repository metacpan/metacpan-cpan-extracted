#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Kaleidoscope;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'fold-reference.pl'));

sub ring_of { my ($n) = @_; $n % 4 == 0 ? $n : $n % 2 == 0 ? 2 * $n : 4 * $n }

my $state = 1816;
sub drawn {
    $state = ($state * 16807) % 2147483647;
    return $state % $_[0];
}

# P20 and P21, for every pixel of three frames, every n and three turns
# of each: the fold of a pixel's image in each wall is the fold of the
# pixel, whole number for whole number. Every fold is inside or on both
# walls and is its own fold.
my ($largest, $on_walls) = (0, 0);
for my $n (2 .. 12) {
    my $ring = ring_of($n);
    my @turns = (0, int($ring / 4), $ring - 1);
    my (%sum, $longest);
    $longest = 0;
    for my $turn (@turns) {
        for my $side (32, 64, 180, 45) {
            my ($compared, $differ, $refused, $outside, $not_own, $on, $most, $large)
                = Video::Kaleidoscope::_folds_agree(0, $n, 0, $turn, 0, $side);
            $sum{compared} += $compared;
            $sum{differ}   += $differ;
            $sum{refused}  += $refused;
            $sum{outside}  += $outside;
            $sum{not_own}  += $not_own;
            $sum{short}++ unless $compared == 2 * $side * $side;
            $on_walls += $on;
            $longest = $most if $most > $longest;
            $largest = $large if $large > $largest;
        }
    }
    is($sum{differ}, 0, "a rosette of $n: the image of each of $sum{compared} pixels folds to the pixel's own fold");
    is($sum{refused}, 0, 'no fold is refused');
    is($sum{short} // 0, 0, 'so every pixel was compared in both walls');
    is($sum{outside}, 0, 'every fold is inside or on both walls');
    is($sum{not_own}, 0, 'and every fold is its own fold');
    cmp_ok($longest, '<=', $n, "and no fold takes more than $n images");
}
cmp_ok($on_walls, '>', 1000, "$on_walls of those pixels lie on a wall");
cmp_ok($largest, '<', 2 ** 31, "the largest whole number met is $largest, which 32 bits hold");

# A pixel on a wall is its own image there, and its side is nought. A
# frame of an odd side has a pixel at the middle, which is on both.
{
    my @rosette = (0, 4, 0, 1, 0, 64);
    my @pixel = Video::Kaleidoscope::_point('pixel', @rosette, 40, 23);
    is_deeply(\@pixel, [ 1020, 1020 ], 'a pixel on the diagonal of a frame');
    is_deeply([ Video::Kaleidoscope::_point('side', @rosette, @pixel, 0) ], [ 0, 0 ], 'is on a wall at 45 degrees');
    is_deeply([ Video::Kaleidoscope::_point('image', @rosette, @pixel, 0) ], \@pixel, 'and is its own image in it');
    is_deeply([ Video::Kaleidoscope::_point('side', @rosette, @pixel, 1) ], [ 0, 1 ], 'and inside the other');
    my @fold = Video::Kaleidoscope::_point('fold_pixel', @rosette, 40, 23);
    is_deeply([ @fold[ 0, 1, 4, 5 ] ], [ 0, 0, @pixel ], 'so it is its own fold');
    # The pixel across the frame from it is on no wall of the cell, and
    # its fold is on one.
    my @other = Video::Kaleidoscope::_point('pixel', @rosette, 23, 23);
    is_deeply(\@other, [ -1020, 1020 ], 'a pixel on the other diagonal');
    @fold = Video::Kaleidoscope::_point('fold_pixel', @rosette, 23, 23);
    cmp_ok($fold[1], '>', 0, 'takes images to reach the cell');
    my @sides = map { (Video::Kaleidoscope::_point('side', @rosette, @fold[ 4, 5 ], $_))[1] } 0, 1;
    is(scalar(grep { $_ == 0 } @sides), 1, 'and its fold is on a wall of it');

    for my $n (2, 5, 7, 12) {
        my @odd = (0, $n, 0, 3 % ring_of($n), 0, 33);
        my @middle = Video::Kaleidoscope::_point('pixel', @odd, 16, 16);
        is(scalar(grep { $_ } @middle), 0, "the middle pixel of a frame of 33 is at the middle of a rosette of $n");
        is_deeply([ map { [ Video::Kaleidoscope::_point('side', @odd, @middle, $_) ] } 0, 1 ], [ [ 0, 0 ], [ 0, 0 ] ], 'on both walls at once');
        my @fold = Video::Kaleidoscope::_point('fold_pixel', @odd, 16, 16);
        is_deeply([ @fold[ 0 .. 3 ] ], [ 0, 0, 0, 0 ], 'and it is its own fold, with no image taken');
    }
}

# A point inside the cell has 2n images under words of the two walls and
# no more, and each of them folds back to it.
for my $n (2 .. 12) {
    my $ring = ring_of($n);
    my @rosette = (0, $n, 0, drawn($ring), 0, 64);
    my ($counted, $back, $tried) = (0, 0, 0);
    while ($tried < 5) {
        my ($code, $images, $u, $v, @inside) = Video::Kaleidoscope::_point('fold_pixel', @rosette, drawn(64), drawn(64));
        next if grep { (Video::Kaleidoscope::_point('side', @rosette, @inside, $_))[1] != 1 } 0, 1;
        $tried++;
        my %seen = ("@inside" => 1);
        my @now = @inside;
        # The words of two walls are one wall and then the other, in turn.
        for my $step (0 .. 4 * $n + 3) {
            @now = Video::Kaleidoscope::_point('image', @rosette, @now, $step % 2);
            $seen{"@now"} = 1;
            my @fold = Video::Kaleidoscope::_point('fold', @rosette, @now);
            $back++ unless $fold[0] == 0 && "@fold[ 4 .. $#fold ]" eq "@inside";
        }
        $counted++ unless keys %seen == 2 * $n;
    }
    is($counted, 0, "a point inside the cell of a rosette of $n has " . 2 * $n . ' images and no more');
    is($back, 0, 'and every one of them folds back to it');
}

# Against the fold by the angle of a point: the same wedge, and a cell
# point that agrees to the last bit but one.
for my $n (2 .. 12) {
    my $ring = ring_of($n);
    my ($far, $parity, $refused, $on, $worst) = (0, 0, 0, 0, 0);
    for my $try (1 .. 2000) {
        my $side = (32, 64, 180, 45)[ $try % 4 ];
        my $turn = (0, 1 % $ring, int($ring / 4), $ring - 1)[ int($try / 4) % 4 ];
        my ($i, $j) = (drawn($side), drawn($side));
        my ($code, $images, $u, $v) = Video::Kaleidoscope::_point('fold_pixel', 0, $n, 0, $turn, 0, $side, $i, $j);
        if ($code) {
            $refused++;
            next;
        }
        my ($wedge, $on_edge, $want_u, $want_v) = FoldReference::rosette($n, $ring, $turn, $side, $i, $j);
        my $off = abs($u - $want_u) > abs($v - $want_v) ? abs($u - $want_u) : abs($v - $want_v);
        $worst = $off if $off > $worst;
        $far++ if $off > 1;
        $on += $on_edge;
        # Each image flips the plane, so an odd wedge takes an odd number.
        $parity++ unless $on_edge || $images % 2 == $wedge % 2;
    }
    is($refused, 0, "a rosette of $n: 2,000 pixels all have a fold");
    is($far, 0, "their cell points are those of the fold by the angle, to the last bit but one (the most apart is $worst)");
    is($parity, 0, 'and each is in a wedge of the flip its images say');
}

# The control. With one wall moved by a pixel, the images are taken in a
# wall that is not the kaleidoscope's, and they no longer fold to the
# pixel's fold.
for my $n (2, 5, 8, 11) {
    for my $wall (0, 1) {
        my ($compared, $differ) = Video::Kaleidoscope::_folds_agree(0, $n, 0, 0, 0, 64, $wall, 120);
        cmp_ok($differ, '>', 0, "the control: wall $wall of a rosette of $n moved, and $differ of $compared no longer agree");
    }
}

# With the wide sines cut to eight bits, a point near a wall cannot be
# told from one on it, and the engine refuses and does not guess.
{
    Video::Kaleidoscope::_sine_bits(8);
    my $refused = 0;
    my %answers;
    for my $n (5, 7, 11) {
        my @r = Video::Kaleidoscope::_folds_agree(0, $n, 0, 0, 0, 180);
        $refused += $r[2];
        is($r[1], 0, "with sines of 8 bits a rosette of $n still gives no fold that differs");
    }
    cmp_ok($refused, '>', 0, "and $refused folds are refused");
    my ($code) = Video::Kaleidoscope::_point('fold_pixel', 0, 4, 0, 1, 0, 64, 40, 23);
    is($code, 0, 'a pixel on a wall is still known to be on it, since that is whole numbers');
    Video::Kaleidoscope::_sine_bits(60);
    my @r = Video::Kaleidoscope::_folds_agree(0, 7, 0, 0, 0, 180);
    is($r[2], 0, 'and with all 60 bits back nothing is refused');
}

# With the sines cut to 40 bits, which is still far more than a frame of
# 64 needs, every fold is the same fold.
{
    my @whole = map { [ Video::Kaleidoscope::_point('fold_pixel', 0, 7, 0, 3, 0, 64, 5 * $_ % 64, 11 * $_ % 64) ] } 0 .. 63;
    Video::Kaleidoscope::_sine_bits(40);
    my @r = Video::Kaleidoscope::_folds_agree(0, 7, 0, 3, 0, 64);
    my @cut = map { [ Video::Kaleidoscope::_point('fold_pixel', 0, 7, 0, 3, 0, 64, 5 * $_ % 64, 11 * $_ % 64) ] } 0 .. 63;
    Video::Kaleidoscope::_sine_bits(60);
    is_deeply([ @r[ 1, 2 ] ], [ 0, 0 ], 'with sines of 40 bits no fold differs and none is refused');
    is_deeply(\@cut, \@whole, 'and each is the fold that 60 bits give');
    Video::Kaleidoscope::_sine_bits(0);
    is((Video::Kaleidoscope::_folds_agree(0, 7, 0, 3, 0, 64))[2], 0, 'a count of bits that is none is all 60');
    Video::Kaleidoscope::_sine_bits(61);
    is((Video::Kaleidoscope::_folds_agree(0, 7, 0, 3, 0, 64))[2], 0, 'and so is one past 60');
    Video::Kaleidoscope::_sine_bits(60);
}

# What is not a rosette.
{
    is((Video::Kaleidoscope::_arranged(0, 1, 0, 0, 0))[0], 1, 'a rosette of 1 is refused');
    is((Video::Kaleidoscope::_arranged(0, 13, 0, 0, 0))[0], 1, 'and one of 13');
    is((Video::Kaleidoscope::_arranged(0, 5, 0, 20, 0))[0], 1, 'and a turn of as many steps as N');
    my ($code, $ring, $rank, $length, $most, $corners, $walls) = Video::Kaleidoscope::_arranged(0, 5, 0, 3, 0, 64);
    is_deeply([ $code, $ring, $rank, $length ], [ 0, 20, 8, 3840 ], 'a rosette of 5 has an N of 20, and its cell is measured in halves of the frame');
    is_deeply([ map { $_->[0] } @$walls ], [ 3, 7 ], 'its walls are N / n steps apart');
    is_deeply([ map { $_->[1] } @$walls ], [ 1, -1 ], 'and the cell is between them');
}

done_testing;
