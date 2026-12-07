package WrittenFiles;
use 5.010;
use strict;
use warnings;
use Digest::SHA ();

# The files whose bytes are promised: six seeds at 64 a side and 30
# frames, two at 180 a side and 60 frames, one 96 by 64 and one 64 by 96,
# and a chain of three seeds at 64 a side. Each is a name and what it
# is made with. The digests of them, as one build wrote them, are in
# t/data/written/manifest.txt, and every other build is held to them.

my @lists = (
    [ '#ff0044', '#ffd400', '#0b3d91' ],
    [ '#0d1b2a', '#e0e1dd', '#f77f00', '#2a9d8f', '#e63946' ],
    [ '#111111', '#f5f5f5' ],
);

sub list {
    my @list;
    my $n = 0;
    for my $seed (qw(tulip amber 7 glass north-kite 2026)) {
        push @list, [ "$seed-64.mp4", colours => $lists[ $n++ % 3 ], seed => $seed, size => 64, seconds => 1 ];
    }
    push @list, [ 'tulip-180.mp4', colours => $lists[0], seed => 'tulip', size => 180, seconds => 2 ];
    push @list, [ 'loom-180-q40.mp4', colours => $lists[1], seed => 'loom', size => 180, seconds => 2, quality => 40 ];
    # One wider than it is high and one higher than it is wide.
    push @list, [ 'tulip-96x64.mp4', colours => $lists[0], seed => 'tulip', width => 96, height => 64, seconds => 1 ];
    push @list, [ 'amber-64x96.mp4', colours => $lists[1], seed => 'amber', width => 64, height => 96, seconds => 1 ];
    # A chain of three seeds, two with lengths of their own, each blended
    # into the next over a second.
    push @list, [ 'chain-64.mp4', colours => $lists[0], seeds => [ 'tulip', [ 'amber', 2 ], [ 'glass', 1 ] ], size => 64, seconds => 1, blend => 1 ];
    return @list;
}

sub digest_of {
    my ($path) = @_;
    my $sha = Digest::SHA->new(256);
    $sha->addfile($path, 'b');
    return $sha->hexdigest;
}

# A file written, the SHA-256 of all of it, and what the writing said.
sub digest {
    my ($path, %how) = @_;
    my $about = Video::Kaleidoscope::kaleidoscope(%how)->write($path);
    return (digest_of($path), $about);
}

1;
