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

my $state = 1817;
sub drawn {
    $state = ($state * 16807) % 2147483647;
    return $state % $_[0];
}

my %name    = (1 => 'the rectangle', 2 => 'the 45-45-90 triangle', 3 => 'the 60-60-60 triangle', 4 => 'the 30-60-90 triangle');
my %ring    = (1 => 4, 2 => 4, 3 => 12, 4 => 12);
my %corners = (1 => 4, 2 => 3, 3 => 3, 4 => 3);
my %lengths = (
    1 => [ 720, 840, 1200, 2400, 7200, 21600 ],
    2 => [ 720, 840, 1200, 2400, 7200, 21600 ],
    3 => [ 720, 1080, 1440, 2520, 7200, 21600 ],
    4 => [ 720, 1080, 1440, 2520, 7200, 21600 ],
);
# A rectangle is as high as two thirds of its width, to the step.
sub high_of { my ($kind, $length) = @_; $kind == 1 ? int($length * 2 / 3 / 120) * 120 : 0 }
sub cell    { my ($kind, $length, $turn, $corner) = @_; ($kind, $length, ($kind == 1 && high_of($kind, $length) < 720 ? 720 : high_of($kind, $length)), $turn, $corner) }

# Every corner is its own image in both walls that meet at it.
for my $kind (1 .. 4) {
    my ($off, $meet, $made) = (0, 0, 0);
    for my $length (@{ $lengths{$kind} }) {
        for my $turn (map { 2 * $_ } 0 .. $ring{$kind} - 1) {
            for my $placed (0 .. $corners{$kind} - 1) {
                my @cell = cell($kind, $length, $turn, $placed);
                my ($code, $ring, $rank, $long, $most, $corners, $walls) = Video::Kaleidoscope::_arranged(@cell, 96);
                $made++ if $code == 0 && @$corners == $corners{$kind};
                $off++ if grep { $_ } @{ $corners->[$placed] };
                for my $corner (@$corners) {
                    my @on = grep { (Video::Kaleidoscope::_point('side', @cell, 96, @$corner, $_))[1] == 0 } 0 .. $#$walls;
                    $meet++ unless @on == 2;
                    for my $wall (@on) {
                        $off++ unless join(' ', Video::Kaleidoscope::_point('image', @cell, 96, @$corner, $wall)) eq "@$corner";
                    }
                    my @fold = Video::Kaleidoscope::_point('fold', @cell, 96, @$corner);
                    $off++ unless $fold[0] == 0 && $fold[1] == 0 && "@fold[ 4 .. $#fold ]" eq "@$corner";
                }
            }
        }
    }
    is($made, 6 * $ring{$kind} * $corners{$kind}, "$name{$kind} is made at six lengths, each turn and each corner");
    is($meet, 0, 'two walls meet at every corner of it');
    is($off, 0, 'and each corner is its own image in both, its own fold, and at the middle when it is the one placed there');
}

# P20, and no gap: every pixel has a fold, inside or on every wall, and
# the image of the pixel in each wall has the same fold.
my $largest = 0;
for my $kind (1 .. 4) {
    my (%sum, $longest);
    $longest = 0;
    for my $length (@{ $lengths{$kind} }[ 0, 2, 4 ]) {
        for my $placed (0 .. $corners{$kind} - 1) {
            for my $side (48, 96, 180, 45) {
                my $turn = 2 * drawn($ring{$kind});
                my @cell = cell($kind, $length, $turn, $placed);
                my ($compared, $differ, $refused, $outside, $not_own, $on, $most, $large) = Video::Kaleidoscope::_folds_agree(@cell, $side);
                $sum{compared} += $compared;
                $sum{differ}   += $differ;
                $sum{refused}  += $refused;
                $sum{outside}  += $outside;
                $sum{not_own}  += $not_own;
                $sum{on}       += $on;
                $sum{short}++ unless $compared == ($kind == 1 ? 4 : 3) * $side * $side;
                $largest = $large if $large > $largest;
            }
        }
    }
    is($sum{differ}, 0, "$name{$kind}: the image of each of $sum{compared} pixels folds to the pixel's own fold");
    is($sum{refused}, 0, 'every pixel has a fold');
    is($sum{short} // 0, 0, 'so every pixel was compared in every wall');
    is($sum{outside}, 0, 'every fold is inside or on every wall');
    is($sum{not_own}, 0, 'and every fold is its own fold');
    cmp_ok($sum{on}, '>', 0, "$sum{on} of those pixels lie on a wall");
}
cmp_ok($largest, '<', 2 ** 31, "the largest whole number met is $largest");

# No overlap: a point inside the cell, sent through a word of up to forty
# walls, folds back to the point it began as.
for my $kind (1 .. 4) {
    my @cell = (cell($kind, $lengths{$kind}[2], 2 * drawn($ring{$kind}), drawn($corners{$kind})), 2048);
    my $walls = $kind == 1 ? 4 : 3;
    my ($tried, $lost, $moved) = (0, 0, 0);
    while ($tried < 1000) {
        my ($code, $images, $u, $v, @inside) = Video::Kaleidoscope::_point('fold_pixel', @cell, 1000 + drawn(48), 1000 + drawn(48));
        next if grep { (Video::Kaleidoscope::_point('side', @cell, @inside, $_))[1] != 1 } 0 .. $walls - 1;
        $tried++;
        my @now = @inside;
        @now = Video::Kaleidoscope::_point('image', @cell, @now, drawn($walls)) for 1 .. 1 + drawn(40);
        $moved++ if "@now" ne "@inside";
        my @fold = Video::Kaleidoscope::_point('fold', @cell, @now);
        $lost++ unless $fold[0] == 0 && "@fold[ 4 .. $#fold ]" eq "@inside";
    }
    is($lost, 0, "$name{$kind}: a thousand points inside it, each sent through a word of walls, fold back to themselves");
    cmp_ok($moved, '>', 900, "and $moved of the words did move their point");
}

# The rectangle and the 45-45-90 triangle against the fold by remainders,
# for every pixel of a frame, exactly.
for my $kind (1, 2) {
    for my $case ([ 2400, 0, 0 ], [ 840, 2, 1 ], [ 1200, 4, 2 ], [ 720, 6, $corners{$kind} - 1 ]) {
        my ($length, $turn, $placed) = @$case;
        my @cell = cell($kind, $length, $turn, $placed);
        my ($differ, $refused) = (0, 0);
        for my $side (180, 45) {
            for my $j (0 .. $side - 1) {
                for my $i (0 .. $side - 1) {
                    my ($code, $images, $u, $v, @fold) = Video::Kaleidoscope::_point('fold_pixel', @cell, $side, $i, $j);
                    $refused++ if $code;
                    my @want = FoldReference::by_remainders(@cell, $side, $i, $j);
                    $differ++ unless "@fold" eq "@want";
                }
            }
        }
        is($differ + $refused, 0, "$name{$kind} of $length, turned $turn and placed by corner $placed: every pixel folds where the remainders say");
    }
}

# The two triangles with 60 degrees in them against the fold in whole
# numbers and square roots of 3, with the walls tried the other way round.
for my $kind (3, 4) {
    my ($differ, $refused, $tried, $taken) = (0, 0, 0, 0);
    for my $case ([ 1440, 0, 0 ], [ 720, 2, 1 ], [ 2520, 10, 2 ], [ 1080, 16, 0 ], [ 7200, 22, 1 ]) {
        my ($length, $turn, $placed) = @$case;
        my @cell = cell($kind, $length, $turn, $placed);
        my $reference = FoldReference::triangle($kind, $length, $turn, $placed);
        for (1 .. 400) {
            my $side = (180, 96, 45, 48)[ $_ % 4 ];
            my ($i, $j) = (drawn($side), drawn($side));
            my ($code, $images, $u, $v, @fold) = Video::Kaleidoscope::_point('fold_pixel', @cell, $side, $i, $j);
            $refused++ if $code;
            my ($count, @want) = FoldReference::by_reflecting($reference, $side, $i, $j);
            $tried++;
            $taken += $count;
            $differ++ unless "@fold" eq "@want";
        }
    }
    is($differ + $refused, 0, "$name{$kind}: $tried pixels fold where the fold in roots of 3 says, exactly");
    cmp_ok($taken, '>', $tried, 'and that fold took images of its own to get there');
}

# A cell point is along the first wall and across it, in lengths of the
# cell, from the cell's first corner.
{
    my @cell = (1, 2400, 1200, 0, 0);
    my ($code, $images, $u, $v, @fold) = Video::Kaleidoscope::_point('fold', @cell, 96, 600, 300);
    is_deeply([ $code, $images, $u, $v, @fold ], [ 0, 0, 16384, 8192, 600, 300 ], 'a quarter of the way along a rectangle and an eighth of its length up');
    ($code, $images, $u, $v, @fold) = Video::Kaleidoscope::_point('fold', @cell, 96, 2400, 1200);
    is_deeply([ $u, $v ], [ 65536, 32768 ], 'its far corner is one along and half a length up');
    ($code, $images, $u, $v, @fold) = Video::Kaleidoscope::_point('fold', @cell, 96, 3000, -300);
    is_deeply([ $images, $u, $v, @fold ], [ 2, 49152, 8192, 1800, 300 ], 'and a point past two walls comes back through both');
    @cell = (3, 1440, 0, 0, 0);
    ($code, $images, $u, $v, @fold) = Video::Kaleidoscope::_point('fold', @cell, 96, 0, 0, 1440, 0);
    is_deeply([ $code, $images ], [ 0, 0 ], 'the top of a 60-60-60 triangle is in it');
    cmp_ok(abs($u - 32768), '<=', 1, 'half way along');
    cmp_ok(abs($v - 56756), '<=', 1, 'and half a root of 3 up');
}

# No pixel of a frame of 1080 at the smallest cell comes near the most
# images a fold may take, and a fold that may take two is refused.
for my $kind (1 .. 4) {
    my @cell = cell($kind, 720, 0, 0);
    my ($refused, $longest, $most) = Video::Kaleidoscope::_folds(@cell, 1080);
    is($refused, 0, "$name{$kind} of six pixels: every pixel of a frame of 1080 has a fold");
    cmp_ok(2 * $longest, '<', $most, "and the longest takes $longest images of the $most it may");
    ($refused) = Video::Kaleidoscope::_folds(@cell, 96, 2);
    cmp_ok($refused, '>', 0, "allowed two images, $refused pixels of a frame of 96 are refused");
}

# What is not a chamber.
{
    is((Video::Kaleidoscope::_arranged(1, 700, 720, 0, 0))[0], 1, 'a rectangle whose width is no whole number of pixels is refused');
    is((Video::Kaleidoscope::_arranged(1, 720, 600, 0, 0))[0], 1, 'and one under six pixels high');
    is((Video::Kaleidoscope::_arranged(2, 840, 0, 0, 0))[0], 0, 'a 45-45-90 triangle of seven pixels is made');
    is((Video::Kaleidoscope::_arranged(3, 840, 0, 0, 0))[0], 1, 'a 60-60-60 triangle of seven is refused, since its corners would not be exact');
    is((Video::Kaleidoscope::_arranged(4, 840, 0, 0, 0))[0], 1, 'and a 30-60-90 one');
    is((Video::Kaleidoscope::_arranged(4, 1080, 0, 0, 0))[0], 0, 'of nine pixels it is made');
    is((Video::Kaleidoscope::_arranged(2, 1200, 0, 1, 0))[0], 1, 'an odd turn is refused');
    is((Video::Kaleidoscope::_arranged(2, 1200, 0, 8, 0))[0], 1, 'and a whole turn or more');
    is((Video::Kaleidoscope::_arranged(2, 1200, 0, 0, 3))[0], 1, 'and a corner a triangle has not got');
    is((Video::Kaleidoscope::_arranged(1, 1200, 1200, 0, 3))[0], 0, 'which a rectangle has');
    is((Video::Kaleidoscope::_arranged(5, 1200, 0, 0, 0))[0], 1, 'and there is no fifth chamber');
    is(Video::Kaleidoscope::_length_near(3, 1080, 1, 3), 43200, 'a third of 1080 pixels is 360 pixels, which a triangle may have');
    is(Video::Kaleidoscope::_length_near(3, 1000, 1, 3), 39960, 'a third of 1000 is brought to the nearest three pixels');
    is(Video::Kaleidoscope::_length_near(1, 1000, 1, 3), 39960, 'and for a rectangle to the nearest one');
    is(Video::Kaleidoscope::_length_near(1, 16, 1, 6), 720, 'and no cell is under six pixels');
}

# The control, for a wall of each chamber.
for my $kind (1 .. 4) {
    for my $wall (0 .. ($kind == 1 ? 3 : 2)) {
        my ($compared, $differ) = Video::Kaleidoscope::_folds_agree(cell($kind, 1440, 0, 0), 96, $wall, 120);
        cmp_ok($differ, '>', 0, "the control: wall $wall of $name{$kind} moved, and $differ of $compared no longer agree");
    }
}

# A pixel at a corner is on two walls at once.
for my $kind (1 .. 4) {
    my @cell = (cell($kind, 1440, 2, 1), 33);
    my @fold = Video::Kaleidoscope::_point('fold_pixel', @cell, 16, 16);
    is_deeply([ @fold[ 0, 1 ] ], [ 0, 0 ], "$name{$kind}: the pixel at the corner placed at the middle is its own fold");
    my @on = grep { (Video::Kaleidoscope::_point('side', @cell, @fold[ 4 .. $#fold ], $_))[1] == 0 } 0 .. ($kind == 1 ? 3 : 2);
    is(scalar @on, 2, 'and is on two walls');
}

done_testing;
