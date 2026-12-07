#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Kaleidoscope qw(kaleidoscope);

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'kaleidoscopes.pl'));

my @lists = TestKaleidoscopes::lists();
my @seeds = TestKaleidoscopes::seeds();
my %walls = (0 => 2, 1 => 4, 2 => 3, 3 => 3, 4 => 3);

# Check one. For each wall and every pixel, the picture at the pixel's
# image in that wall is the colour of the pixel: all four bytes, and no
# tolerance.
for my $case (TestKaleidoscopes::mirrors()) {
    my ($name, $mirrors) = @$case;
    my ($failed, $compared, $flat, $counted) = (0, 0, 0, 0);
    for my $s (0 .. $#seeds) {
        my $k = TestKaleidoscopes::made(seed => $seeds[$s], colours => $lists[ $s % 3 ], mirrors => $mirrors);
        for my $frame (0, 7, 15) {
            for my $side (64, 180) {
                my $held = $k->mirrors_hold($frame, size => $side);
                $failed++ unless $held->{ok} && $held->{differ} == 0 && !defined $held->{first};
                $counted++ unless $held->{walls} == $walls{ $mirrors->[0] } && $held->{compared} == $held->{walls} * $side * $side;
                $compared += $held->{compared};
            }
            $flat++ if TestKaleidoscopes::different($k->frame($frame)) < 50;
        }
    }
    is($failed, 0, "$name: check one holds for six seeds at three frames and two sizes ($compared pixels compared)");
    is($counted, 0, 'each time the pixels compared are the walls times the pixels');
    is($flat, 0, 'and every frame checked has at least fifty different pixels');
}

# At the size a video is made at.
for my $case (TestKaleidoscopes::mirrors()) {
    my ($name, $mirrors) = @$case;
    my $k = TestKaleidoscopes::made(size => 1080, mirrors => $mirrors);
    my $held = $k->mirrors_hold(0);
    ok($held->{ok}, "$name: check one holds for frame 0 at 1080 ($held->{compared} pixels compared)");
}

# A seed's own choice of mirrors, for forty seeds.
{
    my ($failed, %kinds) = (0);
    for my $seed (1 .. 40) {
        my $k = kaleidoscope(colours => $lists[ $seed % 3 ], seed => "seed $seed", size => 96, seconds => 1);
        $kinds{ $k->about->{mirrors} }++;
        $failed++ unless $k->mirrors_hold($seed % 30)->{ok};
    }
    is($failed, 0, 'check one holds for the mirrors forty seeds chose');
    is(scalar keys %kinds, 5, 'which are of all five kinds');
}

# The flip. Where a wall sends the grid of pixels to itself, the frame's
# pixels flipped as an array are the frame, where the two overlap. This
# makes no call into the fold.
sub pixel_at {
    my ($frame, $side, $i, $j) = @_;
    return undef if $i < 0 || $j < 0 || $i >= $side || $j >= $side;
    return substr $frame, ($j * $side + $i) * 4, 4;
}

sub flip_holds {
    my ($frame, $side, $to) = @_;
    my ($differ, $compared) = (0, 0);
    for my $j (0 .. $side - 1) {
        for my $i (0 .. $side - 1) {
            my $image = pixel_at($frame, $side, $to->($i, $j));
            next unless defined $image;
            $compared++;
            $differ++ unless $image eq pixel_at($frame, $side, $i, $j);
        }
    }
    return ($differ, $compared);
}

{
    my $side = 96;
    my $last = $side - 1;
    # A rosette of 2 that is not turned has the two axes for its walls. A
    # rosette of 4 has the x axis and the diagonal.
    my %flips = (
        'a rosette of 2' => [ [ 0, 2, 0, 0, 0, 0, 0, 0, 0 ],
            [ 'left to right', sub { ($last - $_[0], $_[1]) } ], [ 'top to bottom', sub { ($_[0], $last - $_[1]) } ] ],
        'a rosette of 4' => [ [ 0, 4, 0, 0, 0, 0, 0, 0, 0 ],
            [ 'top to bottom', sub { ($_[0], $last - $_[1]) } ], [ 'in its diagonal', sub { ($last - $_[1], $last - $_[0]) } ],
            [ 'left to right', sub { ($last - $_[0], $_[1]) } ] ],
        # A rectangle of 24 by 16 pixels with its first corner at the
        # middle: walls along both axes, and one 24 pixels to the right
        # and one 16 up.
        'a rectangle' => [ [ 1, 0, 0, 1, 4, 2, 3, 0, 0 ],
            [ 'left to right', sub { ($last - $_[0], $_[1]) } ], [ 'top to bottom', sub { ($_[0], $last - $_[1]) } ],
            [ 'in its right wall', sub { (2 * 24 + $last - $_[0], $_[1]) } ], [ 'in its top wall', sub { ($_[0], $last - 2 * 16 - $_[1]) } ] ],
        # A 45-45-90 triangle of 32 pixels: the x axis, the diagonal, and
        # a wall 32 pixels to the right.
        'a 45-45-90 triangle' => [ [ 2, 0, 0, 1, 3, 1, 1, 0, 0 ],
            [ 'top to bottom', sub { ($_[0], $last - $_[1]) } ], [ 'in its diagonal', sub { ($last - $_[1], $last - $_[0]) } ],
            [ 'in its right wall', sub { (2 * 32 + $last - $_[0], $_[1]) } ] ],
    );
    for my $name (sort keys %flips) {
        my ($mirrors, @flips) = @{ $flips{$name} };
        for my $s (0, 1) {
            my $k = TestKaleidoscopes::made(seed => $seeds[$s], colours => $lists[$s], size => $side, mirrors => $mirrors);
            my $frame = $k->frame(9);
            for my $flip (@flips) {
                my ($how, $to) = @$flip;
                my ($differ, $compared) = flip_holds($frame, $side, $to);
                is($differ, 0, "$name, the seed $seeds[$s]: the frame flipped $how is the frame ($compared pixels overlap)");
                cmp_ok($compared, '>=', $side * $side / 4, 'and that is a quarter of the frame or more');
            }
            # And a flip that is no wall of it is not the frame.
            my ($differ) = flip_holds($frame, $side, sub { ($_[0] + 5, $_[1]) });
            cmp_ok($differ, '>', 100, 'which moved five pixels along is not');
        }
    }
    # A rosette that is turned has no such wall.
    my $turned = TestKaleidoscopes::made(size => $side, mirrors => [ 0, 5, 3, 0, 0, 0, 0, 0, 0 ])->frame(9);
    my ($differ) = flip_holds($turned, $side, sub { ($last - $_[0], $_[1]) });
    cmp_ok($differ, '>', 100, 'a rosette of 5 that is turned is not its own flip left to right');
}

# The control. With one wall moved by a pixel, the check must report
# pixels that differ, and say which is the first.
for my $case (TestKaleidoscopes::mirrors()) {
    my ($name, $mirrors) = @$case;
    for my $wall (0 .. $walls{ $mirrors->[0] } - 1) {
        my $k = TestKaleidoscopes::made(mirrors => $mirrors);
        my $frame = $k->frame(3);
        $k->_wall_moved($wall, 120);
        my $held = $k->mirrors_hold(3);
        ok(!$held->{ok} && $held->{differ} > 0, "the control: wall $wall of $name moved, and $held->{differ} of $held->{compared} pixels differ");
        my $first = $held->{first};
        is($first->{wall}, $wall, 'the first that differs is in that wall');
        is(pack('C4', @{ $first->{pixel} }), substr($frame, ($first->{down} * 64 + $first->{across}) * 4, 4), 'and its colour is the frame\'s there');
        isnt("@{ $first->{pixel} }", "@{ $first->{image} }", 'and is not the colour of its image');
        is($k->frame(3), $frame, 'the frame itself is as it was, since only the check\'s wall moved');
        $k->_wall_moved($wall, 0);
        ok($k->mirrors_hold(3)->{ok}, 'and with the wall put back the check holds');
    }
}

done_testing;
