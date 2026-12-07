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

# A frame is its colours, its seed, its settings and its number, and
# nothing else.
{
    my $k = TestKaleidoscopes::made();
    my $frames = $k->about->{frames};
    is($frames, 30, 'a second at 30 frames a second is 30 frames');
    my @in_order = map { $k->frame($_) } 0 .. $frames - 1;
    is(length $in_order[0], 64 * 64 * 4, 'a frame of 64 is four bytes a pixel');
    is($k->frame(7), $in_order[7], 'a frame drawn twice is the same bytes');
    my @order = map { ($_ * 17 + 5) % $frames } 0 .. $frames - 1;
    is(scalar(keys %{ { map { $_ => 1 } @order } }), $frames, 'a shuffled order has every frame once');
    my $again = TestKaleidoscopes::made();
    my @differ = grep { $again->frame($_) ne $in_order[$_] } @order;
    is(scalar @differ, 0, 'frames asked for in a shuffled order, of another kaleidoscope made the same, are the same as in order');
    is(scalar(keys %{ { map { $_ => 1 } @in_order } }), $frames, 'and no two frames of the loop are the same picture');
    isnt(TestKaleidoscopes::made(seed => 'amber')->frame(0), $in_order[0], 'another seed is another picture');
    isnt(TestKaleidoscopes::made(colours => [ '#ff0044', '#ffd400', '#0b3d92' ])->frame(0), $in_order[0], 'and so is another colour, by one part in 256');
    isnt(TestKaleidoscopes::made(seconds => 2)->frame(1), $in_order[1], 'a loop twice as long moves half as far in a frame');
    is(TestKaleidoscopes::made(seconds => 2)->frame(0), $in_order[0], 'and begins where the shorter one does');
    is(TestKaleidoscopes::made(quality => 20)->frame(3), $in_order[3], 'the quality of the video is nothing to a frame');
    is(TestKaleidoscopes::made(rate => [ 60, 2 ])->frame(3), $in_order[3], 'and 60 frames in 2 seconds are 30 in 1');
}

# Frame n + N is frame n. A loop of N frames a second long, and the same
# loop two seconds long at half the rate of change, share every other
# frame: frame 2n of 2N is frame n of N.
for my $seed (qw(tulip amber 7)) {
    my $short = TestKaleidoscopes::made(seed => $seed);
    my $long  = TestKaleidoscopes::made(seed => $seed, seconds => 2);
    my @differ = grep { $short->frame($_) ne $long->frame(2 * $_) } 0 .. 29;
    is(scalar @differ, 0, "the seed $seed: every frame of a loop is the frame at the same part of a loop twice as long");
    # The scene one frame past the end is the scene at the start, which
    # Phase 22 holds for every shape. Here it is held for the picture: the
    # last frame is as near the first as any frame is to the next.
    my @frames = map { $short->frame($_) } 0 .. 29;
    my $apart = sub {
        my ($a, $b) = @_;
        my ($sum, @a, @b) = (0);
        @a = unpack 'C*', $a;
        @b = unpack 'C*', $b;
        $sum += abs($a[$_] - $b[$_]) for 0 .. $#a;
        return $sum;
    };
    my @steps = map { $apart->($frames[$_], $frames[ ($_ + 1) % 30 ]) } 0 .. 29;
    my $wrap = pop @steps;
    my ($least, $most) = (sort { $a <=> $b } @steps)[ 0, -1 ];
    cmp_ok($wrap, '<=', 2 * $most, "and its last frame leads into its first ($wrap apart, where two frames in a row are $least to $most)");
}

# Every pixel is the bytes worked out from its weights, and its weights
# sum to 65,536.
for my $case (TestKaleidoscopes::mirrors()) {
    my ($name, $mirrors) = @$case;
    my $colours = $lists[1];
    my $k = TestKaleidoscopes::made(colours => $colours, mirrors => $mirrors);
    my @rgb = TestKaleidoscopes::palette(@$colours);
    my $frame = $k->frame(11);
    my ($short, $wrong, $beside, $alpha) = (0, 0, 0, 0);
    for my $j (0 .. 63) {
        for my $i (0 .. 63) {
            my @w = $k->_pixel('weights', 11, $i, $j);
            my $sum = 0;
            $sum += $_ for @w;
            $short++ unless @w == @$colours + 2 && $sum == 65536;
            my @bytes = map { my $b = $_; my $t = 32768; $t += $w[$_] * $rgb[$_][$b] for 0 .. $#w; int($t / 65536) } 0 .. 2;
            my $pixel = substr $frame, ($j * 64 + $i) * 4, 4;
            $wrong++ unless $pixel eq pack 'C4', @bytes, 255;
            $alpha++ unless ord(substr $pixel, 3, 1) == 255;
            # The picture asked for at a pixel's own centre is that pixel.
            $beside++ unless pack('C4', $k->_pixel('at', 11, $i, $j)) eq $pixel;
        }
    }
    is($short, 0, "$name: the weights of every pixel of a frame sum to 65,536");
    is($wrong, 0, 'every pixel is the bytes its weights give');
    is($alpha, 0, 'and its fourth byte is 255');
    is($beside, 0, 'and the picture asked for at a pixel\'s own centre is that pixel');
    cmp_ok(TestKaleidoscopes::different($frame), '>=', 50, 'and the frame has at least fifty different pixels');
}

# A frame at another side.
{
    my $k = TestKaleidoscopes::made();
    my $own = $k->frame(5);
    my $small = $k->frame(5, size => 32);
    is(length $small, 32 * 32 * 4, 'a frame asked for at 32 a side is 32 a side');
    is($k->frame(5, size => 32), $small, 'and is the same when asked for again');
    is($k->frame(5), $own, 'the frame at the kaleidoscope\'s own side is as it was');
    is($k->frame(5, size => 64), $own, 'and is the frame asked for at that side by name');
    is(TestKaleidoscopes::made(size => 32)->frame(5), $small, 'and a kaleidoscope made at 32 draws the same 32');
    my $large = $k->frame(5, size => 180);
    is(length $large, 180 * 180 * 4, 'then one at 180');
    is($k->frame(5, size => 32), $small, 'and the one at 32 again, in any order');
}

# The memory a kaleidoscope asks for does not grow with its frames.
{
    my %asked;
    for my $seconds (1, 10) {
        Video::Kaleidoscope::_allocator_hook(-1);
        {
            my $k = TestKaleidoscopes::made(seconds => $seconds);
            $k->frame($_) for 0, 7, $k->about->{frames} - 1;
            $asked{$seconds} = [ Video::Kaleidoscope::_allocator_bytes(), Video::Kaleidoscope::_allocator_calls() ];
            cmp_ok(Video::Kaleidoscope::_allocator_live(), '>', 0, "a kaleidoscope of $seconds seconds holds memory while it lives");
        }
        is(Video::Kaleidoscope::_allocator_live(), 0, 'and none once it is gone');
        Video::Kaleidoscope::_allocator_restore();
    }
    is_deeply($asked{1}, $asked{10}, "the bytes asked of the allocator are the same for 30 frames and for 300 ($asked{1}[0] in $asked{1}[1] askings)");
    cmp_ok($asked{1}[0], '<', 64 * 64 * 12 + 32768, 'which is the fold and one frame and little more');
}

done_testing;
