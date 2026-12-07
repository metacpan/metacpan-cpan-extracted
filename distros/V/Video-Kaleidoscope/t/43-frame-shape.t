#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Kaleidoscope qw(kaleidoscope);

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(kaleidoscopes.pl written-files.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }

my @colours = ('#ff0044', '#ffd400', '#0b3d91');
my %how = (colours => \@colours, seed => 'tulip', seconds => 1);

# A frame is square unless it is said how wide or how high it is. Each of
# the two is the size where it is not given, and the size is 1080 where
# that is not given.
{
    my $wide = kaleidoscope(%how, width => 96, height => 64);
    is_deeply([ @{ $wide->about }{qw(width height size)} ], [ 96, 64, 64 ], 'a kaleidoscope 96 wide and 64 high says so, and its size is its shorter side');
    is(length $wide->frame(0), 96 * 64 * 4, 'a frame of it is 96 by 64 pixels');
    my $tall = kaleidoscope(%how, width => 64, height => 96);
    is_deeply([ @{ $tall->about }{qw(width height size)} ], [ 64, 96, 64 ], 'and one 64 wide and 96 high');
    is(length $tall->frame(0), 64 * 96 * 4, 'whose frame is 64 by 96');
    isnt($tall->frame(0), $wide->frame(0), 'and is another picture');
    is(kaleidoscope(%how, size => 64, width => 96)->frame(7), $wide->frame(7), 'a width with a size is that width and the size high');
    is(kaleidoscope(%how, size => 96, height => 64)->frame(7), $wide->frame(7), 'and a height with a size is the size wide and that height');
    is(kaleidoscope(%how, width => 64, height => 64)->frame(7), kaleidoscope(%how, size => 64)->frame(7), 'a width and a height that are the same are a square of that size');
    is_deeply([ @{ kaleidoscope(%how, width => 96)->about }{qw(width height size)} ], [ 96, 1080, 96 ], 'a width alone is that wide and 1080 high');
    is_deeply([ @{ kaleidoscope(%how, height => 96)->about }{qw(width height size)} ], [ 1080, 96, 96 ], 'and a height alone 1080 wide and that high');
    is_deeply([ @{ kaleidoscope(%how, size => 64)->about }{qw(width height size)} ], [ 64, 64, 64 ], 'a square one says its width and its height too');
    is($wide->frame(3), kaleidoscope(%how, width => 96, height => 64)->frame(3), 'a kaleidoscope of a shape made twice is the same kaleidoscope');
}

# The mirrors are placed at the middle of the frame and measured against
# its shorter side. So for the four chambers a wide frame is the square
# one with more of the plane at its sides, pixel for pixel, and a tall one
# with more above and below.
for my $case (grep { $_->[0] !~ /rosette/ } TestKaleidoscopes::mirrors()) {
    my ($name, $mirrors) = @$case;
    my %made = (%how, mirrors => $mirrors);
    my $square = Video::Kaleidoscope::_kaleidoscope(%made, size => 64)->frame(11);
    my $wide = Video::Kaleidoscope::_kaleidoscope(%made, width => 96, height => 64)->frame(11);
    my $tall = Video::Kaleidoscope::_kaleidoscope(%made, width => 64, height => 96)->frame(11);
    is(join('', map { substr $wide, ($_ * 96 + 16) * 4, 64 * 4 } 0 .. 63), $square, "$name: the middle of a wide frame is the square frame");
    is(substr($tall, 16 * 64 * 4, 64 * 64 * 4), $square, 'and so is the middle of a tall one');
}

# A rosette's shapes are laid out as far as the frame's corner, so a wide
# rosette is its own picture. It still has the rosette's symmetry: a half
# turn about the middle of the frame leaves it as it was.
{
    my $k = Video::Kaleidoscope::_kaleidoscope(%how, width => 96, height => 64, mirrors => [ 0, 6, 0, 0, 0, 0, 0, 0, 0 ]);
    my $frame = $k->frame(5);
    my $turned = join '', reverse unpack '(a4)*', $frame;
    is($turned, $frame, 'a wide rosette of 6 turned half way round is itself');
    isnt(join('', map { substr $frame, ($_ * 96 + 16) * 4, 64 * 4 } 0 .. 63),
        Video::Kaleidoscope::_kaleidoscope(%how, size => 64, mirrors => [ 0, 6, 0, 0, 0, 0, 0, 0, 0 ])->frame(5), 'and its middle is not the square rosette, whose shapes reach less far');
}

# Check one, and a pixel as its weights, for every arrangement in a wide
# frame and in a tall one.
for my $case (TestKaleidoscopes::mirrors()) {
    my ($name, $mirrors) = @$case;
    for my $shape ([ 96, 64 ], [ 64, 96 ]) {
        my ($width, $height) = @$shape;
        my $k = Video::Kaleidoscope::_kaleidoscope(%how, width => $width, height => $height, mirrors => $mirrors);
        my $held = $k->mirrors_hold(4);
        ok($held->{ok}, "$name, $width by $height: check one holds") or diag "$held->{differ} differ";
        is($held->{compared}, $held->{walls} * $width * $height, 'with every pixel of the frame compared in every mirror');
        my $frame = $k->frame(4);
        my @rgb = TestKaleidoscopes::palette(@colours);
        my ($wrong, $beside) = (0, 0);
        for my $at ([ 0, 0 ], [ $width - 1, 0 ], [ 0, $height - 1 ], [ $width - 1, $height - 1 ], [ 40, 33 ], [ 63, 63 ]) {
            my ($i, $j) = @$at;
            my @w = $k->_pixel('weights', 4, $i, $j);
            my @bytes = map { my $b = $_; my $t = 32768; $t += $w[$_] * $rgb[$_][$b] for 0 .. $#w; int($t / 65536) } 0 .. 2;
            my $pixel = substr $frame, ($j * $width + $i) * 4, 4;
            $wrong++ unless $pixel eq pack 'C4', @bytes, 255;
            $beside++ unless pack('C4', $k->_pixel('at', 4, $i, $j)) eq $pixel;
        }
        is($wrong + $beside, 0, 'and a pixel at each corner and inside is the bytes of its weights, and the picture at its own centre');
        is(scalar(() = $k->_pixel('weights', 4, $width, 0)), 0, 'a pixel past its width has no weights');
        is(scalar(() = $k->_pixel('fold', 4, 0, $height)), 0, 'and one past its height no fold');
    }
}

# A frame at another size has the kaleidoscope's own shape. The size asked
# for is its shorter side.
{
    my $wide = kaleidoscope(%how, width => 96, height => 64);
    is(length $wide->frame(0, size => 32), 48 * 32 * 4, 'a frame of a 96 by 64 kaleidoscope at size 32 is 48 by 32');
    is(length $wide->frame(0, size => 20), 30 * 20 * 4, 'and at size 20 is 30 by 20');
    is(length $wide->frame(0, size => 22), 34 * 22 * 4, 'and at size 22 is 34 by 22: the longer side is the nearest even number');
    is($wide->frame(0, size => 64), $wide->frame(0), 'at its own size it is its own frame');
    my $held = $wide->mirrors_hold(0, size => 32);
    ok($held->{ok} && $held->{compared} == $held->{walls} * 48 * 32, 'check one holds at another size, over a frame of that shape');
    my $tall = kaleidoscope(%how, width => 64, height => 96);
    is(length $tall->frame(0, size => 32), 32 * 48 * 4, 'a frame of a 64 by 96 kaleidoscope at size 32 is 32 by 48');
}

# The video is as wide and as high, and check two holds on it.
{
    my $wide = kaleidoscope(%how, width => 96, height => 64);
    my $made = $wide->write(path('wide.mp4'));
    is($made->{frames}, 30, 'a wide video is written');
    my $read = $wide->decodes(path('wide.mp4'));
    ok($read->{ok} && $read->{said} && $read->{exact} == 30, 'check two holds on it, every frame exact');
    my $tall = kaleidoscope(%how, width => 64, height => 96);
    my $other = $tall->decodes(path('wide.mp4'));
    ok(!$other->{ok} && !$other->{said}, 'a kaleidoscope 64 by 96 says the file is not of its size');
    ok(!kaleidoscope(%how, size => 64)->decodes(path('wide.mp4'))->{said}, 'and so does a square one');
    $tall->write(path('tall.mp4'));
    ok($tall->decodes(path('tall.mp4'))->{ok}, 'a tall video is written and read back as well');
    require Video::Frames;
    my $file = Video::Frames::reader(path('wide.mp4'));
    my $info = $file->info;
    is_deeply([ @$info{qw(width height frames)} ], [ 96, 64, 30 ], 'and Video::Frames reads the wide file as 96 by 64, with 30 frames');
}

# A chain has one shape for all its seeds, and plays like any other.
{
    my $chain = kaleidoscope(colours => \@colours, seeds => [ 'tulip', 'amber' ], seconds => 1, blend => 1, width => 96, height => 64);
    is(length $chain->frame(40), 96 * 64 * 4, 'a frame of a chain where two seeds blend is of the chain\'s shape');
    ok($chain->mirrors_hold(40)->{ok}, 'and check one holds there');
    is($chain->play(out => fileno(STDERR), in => fileno(STDERR)), undef, 'with no terminal it is not played') unless -t STDERR;
}

done_testing;
