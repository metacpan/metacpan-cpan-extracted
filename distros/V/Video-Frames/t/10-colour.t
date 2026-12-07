#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Frames;

require(File::Spec->rel2abs(File::Spec->catfile(File::Basename::dirname(__FILE__), 'colour-reference.pl')));

my $state = 20261205;
sub drawn {
    $state = ((($state >> 16) * 1103515245 % 32768) * 65536 + ($state & 65535) * 1103515245 + 12345) % 2147483648;
    return $state >> 8;
}

# A thousand colours, each a frame of 16 by 16 of one colour apart from the
# first: the colour fills the first block and the rest is whatever came.
my @colours = map { [ map { drawn() % 256 } 1 .. 3 ] } 1 .. 1000;
push @colours, [ 0, 0, 0 ], [ 255, 255, 255 ], [ 255, 0, 0 ], [ 0, 255, 0 ], [ 0, 0, 255 ], [ 128, 128, 128 ];
{
    my ($differ, $back_differ) = (0, 0);
    for my $start (map { 64 * $_ } 0 .. int($#colours / 64)) {
        my @some = @colours[ $start .. ($start + 63 > $#colours ? $#colours : $start + 63) ];
        push @some, [ 0, 0, 0 ] while @some < 64;
        my $rgba = '';
        for my $row (0 .. 15) {
            for my $col (0 .. 15) {
                my $c = $some[ int($row / 2) * 8 + int($col / 2) ];
                $rgba .= pack 'C4', @$c, 255;
            }
        }
        my @ours   = Video::Frames::_planes($rgba, 16, 16);
        my @theirs = ColourReference::planes($rgba, 16, 16);
        $differ++ if "@ours" ne "@theirs";
        $back_differ++ if Video::Frames::_rgba(@ours, 16, 16) ne ColourReference::rgba(@theirs, 16, 16);
    }
    is($differ, 0, scalar(@colours) . ' colours go to planes as the second making has them, byte for byte');
    is($back_differ, 0, 'and come back as it has them');
}

# Forty small frames of noise, of sizes that are and are not multiples of 16.
{
    my ($differ, $back_differ, $fill_differ, $tried) = (0, 0, 0, 0);
    for my $n (1 .. 40) {
        my $width  = 16 + 2 * (drawn() % 12);
        my $height = 16 + 2 * (drawn() % 12);
        my $rgba = join '', map { chr(drawn() % 256) } 1 .. $width * $height * 4;
        my @ours   = Video::Frames::_planes($rgba, $width, $height);
        my @theirs = ColourReference::planes($rgba, $width, $height);
        $differ++ if "@ours" ne "@theirs";
        $back_differ++ if Video::Frames::_rgba(@ours, $width, $height) ne ColourReference::rgba(@theirs, $width, $height);
        my @filled = Video::Frames::_filled(@ours, $width, $height);
        $fill_differ++ if $filled[0] ne ColourReference::filled($theirs[0], $width, $height, 16)
            || $filled[1] ne ColourReference::filled($theirs[1], $width / 2, $height / 2, 8)
            || $filled[2] ne ColourReference::filled($theirs[2], $width / 2, $height / 2, 8);
        $tried++;
    }
    is($differ, 0, "$tried small frames of noise go to planes as the second making has them");
    is($back_differ, 0, 'and come back as it has them');
    is($fill_differ, 0, 'and are filled out to a multiple of 16 as it fills them');
}

# Four pixels are made one: the sum of the four, plus 2, divided by 4
# rounding down. Greens of 0, 3, 6 and 9 times a step give Cb samples whose
# sum leaves each of 0, 1, 2 and 3.
{
    my %left;
    my $tried = 0;
    for my $n (1 .. 4000) {
        my @four = map { [ map { drawn() % 256 } 1 .. 3 ] } 1 .. 4;
        my @each = map { [ ColourReference::sample(1, 128, @$_), ColourReference::sample(2, 128, @$_) ] } @four;
        my @sum  = (0, 0);
        for my $e (@each) { $sum[$_] += $e->[$_] for 0, 1 }
        next if $left{ $sum[0] % 4 }++ >= 5;
        my $rgba = '';
        for my $row (0 .. 15) {
            for my $col (0 .. 15) {
                $rgba .= pack 'C4', @{ $four[ ($row & 1) * 2 + ($col & 1) ] }, 0;
            }
        }
        my (undef, $cb, $cr) = Video::Frames::_planes($rgba, 16, 16);
        $tried++;
        is(ord($cb), int(($sum[0] + 2) / 4), 'a block whose Cb samples sum to ' . ($sum[0] % 4) . ' over a multiple of 4 has their mean')
            if $left{ $sum[0] % 4 } == 1;
        fail('Cr is the mean of its four') if ord($cr) != int(($sum[1] + 2) / 4);
    }
    is(scalar keys %left, 4, 'sums that leave 0, 1, 2 and 3 were all tried');
}

# Sides.
for my $side ([ 16, 16 ], [ 18, 32 ], [ 30, 32 ], [ 1080, 1088 ], [ 4096, 4096 ]) {
    my ($from, $to) = @$side;
    my $y = join '', map { chr(($_ * 7) % 251) } 0 .. $from * 16 - 1;
    my $c = chr(1) x ($from * 4);
    my @filled = Video::Frames::_filled($y, $c, $c, $from, 16);
    is($filled[3], $to, "a side of $from is filled to $to");
    my $wrong = 0;
    for my $row (0 .. 15) {
        my $last = substr $filled[0], $row * $to + $from - 1, 1;
        $wrong++ if substr($filled[0], $row * $to + $from, $to - $from) ne $last x ($to - $from);
    }
    is($wrong, 0, 'and every filled sample is the last one of its row');
}
{
    my $y = join '', map { chr(($_ * 7) % 251) } 0 .. 16 * 18 - 1;
    my $c = join '', map { chr(($_ * 5) % 251) } 0 .. 8 * 9 - 1;
    my @filled = Video::Frames::_filled($y, $c, $c, 16, 18);
    is($filled[4], 32, 'a height of 18 is filled to 32');
    is(substr($filled[0], 16 * $_, 16), substr($y, 16 * 17, 16), "row $_ is the last row") for 18, 31;
    is(substr($filled[1], 8 * 15, 8), substr($c, 8 * 8, 8), 'and so is the last row of a colour plane');
}
for my $side (0, 14, 17, 4098) {
    is_deeply([ Video::Frames::_planes('', $side, 16) ], [], "a width of $side is refused");
    is_deeply([ Video::Frames::_planes('', 16, $side) ], [], "a height of $side is refused");
}

# The fourth byte.
{
    my $rgba = join '', map { chr(drawn() % 256) } 1 .. 16 * 16 * 4;
    (my $other = $rgba) =~ s/(...)./$1 . chr(drawn() % 256)/gse;
    isnt($other, $rgba, 'two frames that differ in every fourth byte');
    is(join('', Video::Frames::_planes($other, 16, 16)), join('', Video::Frames::_planes($rgba, 16, 16)), 'have the same planes');
    my @planes = Video::Frames::_planes($rgba, 16, 16);
    is(join('', unpack '(x3 a)*', Video::Frames::_rgba(@planes, 16, 16)), "\xFF" x 256, 'and a frame that comes back has 255 in every fourth byte');
}

# Memory.
{
    my $rgba = "\x80" x (16 * 16 * 4);
    Video::Frames::_allocator_hook(-1);
    Video::Frames::_planes($rgba, 16, 16);
    my $askings = Video::Frames::_allocator_calls();
    cmp_ok($askings, '>=', 1, "planes are made in $askings asking of memory");
    for my $n (0 .. $askings - 1) {
        Video::Frames::_allocator_hook($n);
        my @got = eval { Video::Frames::_planes($rgba, 16, 16) };
        like($@, qr/no memory/, "memory that runs out at asking $n is an answer");
        is(Video::Frames::_allocator_live(), 0, 'and nothing is left held');
    }
    Video::Frames::_allocator_restore();
}

done_testing;
