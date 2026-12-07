#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Time::HiRes ();
use Video::Kaleidoscope qw(kaleidoscope);

# The video the brief describes, whole: 1080 by 1080, 30 frames a second,
# 10 seconds, written and then held to both checks. It takes minutes, and
# runs only when it is asked for by name:
#
#     KALEIDOSCOPE_FULL_VIDEO=1 prove -b xt/full-video.t
#
# KALEIDOSCOPE_FULL_VIDEO_KEEP names a path to keep the file at.

plan skip_all => 'the whole 1080 video is written only when KALEIDOSCOPE_FULL_VIDEO is set' unless $ENV{KALEIDOSCOPE_FULL_VIDEO};

my $dir  = File::Temp::tempdir(CLEANUP => 1);
my $path = $ENV{KALEIDOSCOPE_FULL_VIDEO_KEEP} // "$dir/tulip.mp4";

my $began = Time::HiRes::time();
my $k = kaleidoscope(colours => [ '#ff0044', '#ffd400', '#0b3d91' ], seed => 'tulip');
my $about = $k->about;
is_deeply([ @$about{qw(size seconds frames)} ], [ 1080, 10, 300 ], 'a kaleidoscope with no settings is 1080 a side, 10 seconds and 300 frames');
diag sprintf 'made in %.1f seconds: %s', Time::HiRes::time() - $began, $about->{mirrors};

$began = Time::HiRes::time();
my $made = $k->write($path);
my $writing = Time::HiRes::time() - $began;
is($made->{frames}, 300, 'all 300 frames are written');
is($made->{bytes}, -s $path, 'and the file is as long as was said');
diag sprintf 'written in %.1f seconds: %d bytes, level %d', $writing, $made->{bytes}, $made->{level};

$began = Time::HiRes::time();
my @held = map { $k->mirrors_hold($_) } 0, 100, 200;
is(scalar(grep { $_->{ok} } @held), 3, 'check one holds at frames 0, 100 and 200');
diag sprintf 'check one in %.1f seconds: %d pixels compared a frame', Time::HiRes::time() - $began, $held[0]{compared};

$began = Time::HiRes::time();
my $read = $k->decodes($path);
ok($read->{ok}, 'check two holds');
is($read->{exact}, 300, 'with every frame exact');
cmp_ok($read->{largest}, '<=', $read->{bound}, 'and near');
diag sprintf 'check two in %.1f seconds: the furthest frame %.2f of %.2f allowed', Time::HiRes::time() - $began, $read->{largest} / 100, $read->{bound} / 100;

done_testing;
