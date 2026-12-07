use 5.010;
use strict;
use warnings;

# The files whose bytes are promised: the test frames at three sizes and
# three qualities, and one at a rate that is a fraction. Each is a name
# and what it is made with. The digests of them, as one build wrote them,
# are in t/data/written/manifest.txt, and every other build is held to
# them.

package WrittenFiles;

use Digest::SHA ();

sub list {
    my @list;
    for my $side (16, 64, 304) {
        for my $quality (40, 70, 100) {
            push @list, [ "frames-$side-q$quality.mp4", width => $side, height => $side, quality => $quality ];
        }
    }
    push @list, [ 'frames-70x50-ntsc.mp4', width => 70, height => 50, rate => [ 30000, 1001 ] ];
    push @list, [ 'frames-64-q1.mp4', width => 64, height => 64, quality => 1 ];
    return @list;
}

# A file written, and the SHA-256 of all of it.
sub digest {
    my ($path, %how) = @_;
    my @frames = map { TestFrames::frame($_, $how{width}, $how{height}) } TestFrames::names();
    my $video = Video::Frames::writer($path, %how, frames => scalar @frames);
    $video->frame($_) for @frames;
    my $about = $video->end;
    my $sha = Digest::SHA->new(256);
    $sha->addfile($path, 'b');
    return ($sha->hexdigest, $about);
}

1;
