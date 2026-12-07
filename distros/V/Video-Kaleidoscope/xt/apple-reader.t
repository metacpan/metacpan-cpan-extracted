#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use File::Temp ();
use Video::Frames ();
use Video::Kaleidoscope qw(kaleidoscope);

# A reader from outside: the one macOS has, through the small Swift tool
# that Video::Frames keeps among its own tools. It opens a video a
# kaleidoscope wrote, says its size, its rate and its frames, and reads it
# to its end. Every frame it gives is held, to the byte, to what the
# encoder says a decoder will give for the frame drawn again.
#
# The tool is not shipped with either dist. VIDEO_FRAMES_TOOLS names the
# directory it is in, and the tree beside this one is looked in otherwise.

plan skip_all => 'this is for macOS, whose reader it asks' unless $^O eq 'darwin';
my $tools = $ENV{VIDEO_FRAMES_TOOLS} // File::Spec->catdir(File::Spec->updir, 'Video-Frames', 'tools');
my $tool = File::Spec->catfile($tools, 'apple-frames.swift');
plan skip_all => "the tool that asks Apple's reader is not at $tool" unless -f $tool;
chomp(my $swiftc = `which swiftc 2>/dev/null`);
plan skip_all => 'there is no swiftc here' unless $swiftc;

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub slurp { my ($p) = @_; open my $in, '<:raw', $p or die "cannot read $p: $!"; local $/; return scalar <$in> }

my $log = `"$swiftc" -O -o "$dir/apple-frames" "$tool" 2>&1`;
is($?, 0, 'the tool compiles') or BAIL_OUT($log);

my @colours = ('#ff0044', '#ffd400', '#0b3d91');
for my $case ([ 'tulip', size => 64, seconds => 1 ], [ 'amber', size => 180, seconds => 2 ], [ 'glass', size => 240, seconds => 1, quality => 40 ],
              [ 'north-kite', size => 64, seconds => 2, rate => [ 30000, 1001 ] ], [ '7', size => 16, seconds => 1, quality => 100 ]) {
    my ($seed, %how) = @$case;
    my $k = kaleidoscope(colours => \@colours, seed => $seed, %how);
    my $about = $k->about;
    my $made = $k->write(path('ours.mp4'));
    my $said = `"$dir/apple-frames" "${\ path('ours.mp4') }" "${\ path('out.yuv') }" 2>/dev/null`;
    is($?, 0, "the seed $seed at $how{size}: Apple's reader opens the video and reads it to its end");
    is($said, "$about->{size} $about->{size} $about->{frames} $about->{rate}[0] $about->{rate}[1]\n", 'and says its size, its frames and its rate');
    my $planes = slurp(path('out.yuv'));
    my $size = $about->{size} ** 2 * 3 / 2;
    is(length $planes, $size * $about->{frames}, 'it gives every frame');
    my $wrong = 0;
    for my $n (0 .. $about->{frames} - 1) {
        my $coded = Video::Frames::coded($k->frame($n), width => $about->{size}, height => $about->{size}, quality => $about->{quality});
        $wrong++ if substr($planes, $n * $size, $size) ne join '', @$coded{qw(y cb cr)};
    }
    is($wrong, 0, 'and each is exactly what the encoder said a decoder would give for the frame drawn again');
}

done_testing;
