#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Frames qw(writer reader planes rgba coded);

require(File::Spec->catfile(File::Basename::dirname(File::Spec->rel2abs(__FILE__)), 'frames.pl'));

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub held { opendir my $d, $dir or die; return [ sort grep { !/^\.\.?$/ } readdir $d ] }

# A video written, read, and each frame exactly coded() of what went in,
# at three sizes.
for my $case ([ 64, 48, 12, 30, 70 ], [ 16, 16, 3, [ 30000, 1001 ], 100 ], [ 304, 304, 4, 25, 40 ]) {
    my ($width, $height, $count, $rate, $quality) = @$case;
    my @names = TestFrames::names();
    my @frames = map { TestFrames::frame($names[ ($_ * 5) % @names ], $width, $height) } 0 .. $count - 1;
    my $path = path("round-$width.mp4");
    my $video = writer($path, width => $width, height => $height, frames => $count, rate => $rate, quality => $quality);
    isa_ok($video, 'Video::Frames::Writer', 'what writer gives');
    is_deeply([ map { $video->frame($_) } @frames ], [ 1 .. $count ], "$count frames of $width by $height: frame says how many have been written");
    ok(!-e $path, 'the file is not at its path until it is ended');
    my $about = $video->end;
    is_deeply([ sort keys %$about ], [qw(bytes frames level)], 'end says three things');
    is($about->{bytes}, -s $path, 'the bytes of the file');
    is($about->{frames}, $count, 'its frames');
    like($about->{level}, qr/\A\d\d\z/, 'and its level, as ten times what it is');
    is_deeply(held(), [ map { "round-$_.mp4" } sort grep { -e path("round-$_.mp4") } 16, 304, 64 ], 'nothing else is left beside it');

    my $back = reader($path);
    isa_ok($back, 'Video::Frames::Reader', 'what reader gives');
    my ($upper, $lower) = ref $rate ? @$rate : ($rate, 1);
    is_deeply($back->info, { width => $width, height => $height, rate => [ $upper, $lower ], frames => $count, rotation => 0 }, 'info is what was asked');
    my ($wrong_planes, $wrong_frames, $near) = (0, 0, 0);
    for my $n (0 .. $count - 1) {
        my $want = coded($frames[$n], width => $width, height => $height, quality => $quality);
        my $got = $back->planes($n);
        $wrong_planes++ unless is_deeply_quiet($got, $want);
        $wrong_frames++ if $back->frame($n) ne rgba($want);
        # And near what went in: the planes of the frame itself.
        my $source = planes($frames[$n], width => $width, height => $height);
        $near++ if length $got->{y} == length $source->{y};
    }
    is($wrong_planes, 0, 'every frame read back is exactly coded() of the frame that went in');
    is($wrong_frames, 0, 'and frame() is rgba() of those planes');
    is($near, $count, 'with planes of the size of the frame\'s own');
}

sub is_deeply_quiet {
    my ($got, $want) = @_;
    return 0 if join(',', sort keys %$got) ne join(',', sort keys %$want);
    return !grep { $got->{$_} ne $want->{$_} } keys %$want;
}

# planes and rgba are each other's way back, to within what colour loses.
{
    my $frame = TestFrames::frame('bars', 32, 16);
    my $p = planes($frame, width => 32, height => 16);
    is_deeply([ sort keys %$p ], [qw(cb cr height width y)], 'planes are five things');
    is_deeply([ $p->{width}, $p->{height}, length $p->{y}, length $p->{cb}, length $p->{cr} ], [ 32, 16, 512, 128, 128 ], 'of the sizes the frame has');
    my $again = rgba($p);
    is(length $again, length $frame, 'rgba gives a frame of the same size');
    my $far = 0;
    my @was = unpack 'C*', $frame;
    my @is = unpack 'C*', $again;
    for my $i (grep { $_ % 4 != 3 } 0 .. $#was) {
        $far = abs($was[$i] - $is[$i]) if abs($was[$i] - $is[$i]) > $far;
    }
    cmp_ok($far, '<=', 2, 'which, for a frame whose colour is flat in each block of four, is within 2 of every byte that went in');
    is(join('', unpack '(x3 a)*', $again), "\xFF" x 512, 'and whose every fourth byte is 255');
}

# coded depends on the frame and the settings and on nothing else.
{
    my $frame = TestFrames::frame('blend', 48, 32);
    my $one = coded($frame, width => 48, height => 32, quality => 60);
    my $two = coded($frame, width => 48, height => 32, quality => 60, frames => 300, rate => 24);
    is_deeply($two, $one, 'coded is the same whatever count and rate are given with it');
    ok(coded($frame, width => 48, height => 32, quality => 30)->{y} ne $one->{y}, 'and not the same at another quality');
    is_deeply(coded($frame, width => 48, height => 32), coded($frame, width => 48, height => 32, quality => 70, coding => 1), 'quality is 70 and coding is 1 when they are not given');
}

done_testing;
