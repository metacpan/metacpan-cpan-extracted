package WrittenFiles;
use 5.010;
use strict;
use warnings;
use Digest::SHA ();

# The files whose bytes are promised: six seeds at 64 a side and 30
# frames, two at 180 a side and 60 frames, one 96 by 64 and one 64 by 96,
# and a chain of three seeds at 64 a side. Then the solid ones, all at 64
# a side: one room of each family, and a chain of a flat seed and a solid
# one. Then three seen down a tube, a chain of all three kinds, and two
# that zoom in. Each is a name and what it is made with. The digests of them, as one build wrote them, are in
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
    # Mirrors in space: a room that fills space on the cube's own
    # coordinates, one on a floor of 60 degrees, a tetrahedral room, a
    # jewel of the cube, the jewel of the icosahedron and a rosette on a
    # floor, and then a flat seed blended into a solid one.
    my @rooms = ([ tulip => 'box' ], [ amber => 'prism 30-60-90' ], [ glass => 'tetrahedron 3' ], [ 7 => 'jewel octahedron' ],
        [ loom => 'jewel icosahedron' ], [ 'north-kite' => 'rosette 7 floor' ]);
    $n = 0;
    for my $room (@rooms) {
        (my $name = $room->[1]) =~ tr/ /-/;
        push @list, [ "solid-$room->[0]-$name-64.mp4", colours => $lists[ $n++ % 3 ], seed => $room->[0], solid => 1, mirrors => $room->[1], size => 64, seconds => 1 ];
    }
    push @list, [ 'solid-chain-64.mp4', colours => $lists[0], seeds => [ 'tulip', { seed => 'amber', solid => 1, mirrors => 'rosette 5' } ], size => 64, seconds => 1, blend => 1 ];
    # Down a tube: two mirrors, a rectangle and a triangle on a floor of 60
    # degrees, and then a flat seed, one down a tube and a solid one.
    push @list, [ 'tube-tulip-rosette-64.mp4', colours => $lists[0], seed => 'tulip', tube => 1, mirrors => 'rosette 7', size => 64, seconds => 1 ];
    push @list, [ 'tube-amber-rectangle-64.mp4', colours => $lists[1], seed => 'amber', tube => 1, mirrors => 'rectangle', size => 64, seconds => 1 ];
    push @list, [ 'tube-glass-30-60-90-64.mp4', colours => $lists[2], seed => 'glass', tube => 1, mirrors => '30-60-90', length => 500, size => 64, seconds => 1 ];
    push @list, [ 'three-kinds-64.mp4', colours => $lists[0], seeds => [ 'tulip', { seed => 'amber', tube => 1 }, { seed => 'glass', solid => 1, mirrors => 'box' } ], size => 64, seconds => 1, blend => 1 ];
    # Zooming in: three realms made from one seed, and a realm for each of
    # three seeds, each twice the one inside it.
    push @list, [ 'zoom-tulip-64.mp4', colours => $lists[0], seed => 'tulip', zoom => 1, realms => 3, size => 64, seconds => 1 ];
    push @list, [ 'zoom-three-seeds-64.mp4', colours => $lists[1], seeds => [ 'amber', 'glass', 'loom' ], zoom => 1, ratio => 2, size => 64, seconds => 1 ];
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
