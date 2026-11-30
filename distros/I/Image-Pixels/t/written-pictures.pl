use strict;
use warnings;

# written-pictures.pl
#
# Four made pictures of 256 by 240 pixels, for the list of what encode
# writes, t/data/written/manifest.txt. The pictures of the two lists are
# small: the largest is 30,720 bytes of pixels, which is less than one block
# of a packed stream and less than the distance a PNG can point back over.
# These are 245,760 bytes each, so a writer that goes wrong only where a
# stream has a second block, or where a run lies a long way back, or where
# a list of codes fills many times, is seen by them. tools/writer-oracle.pl
# writes their digests into the list and t/77-written.t holds encode to
# them, so both must have the very same pixels, and both load them with
#
#     my $made = do './t/written-pictures.pl' or die $@ || $!;
#
# which gives a hash of four pictures by name, each as decode gives one.
#
# Nothing here is a fraction, and the numbers that are drawn come of sums
# that give the same on every perl: by multiplying and by remainders, which
# are whole on a perl whose whole numbers are 32 bits as well. The list
# keeps the digest of each picture's pixels beside the digests of its
# files, so that a perl which made other pixels is told from a writer that
# wrote other bytes.

my $state = 20261209;
my $draw  = sub { $state = ($state * 1664525 + 1013904223) % 4294967296; return int($state / 65536) % $_[0] };

my ($wide, $high) = (256, 240);
my $made = sub {
    my ($pixel) = @_;
    return { width => $wide, height => $high, rgba => join '', map { my $y = $_; map { pack 'C4', $pixel->($_, $y) } 0 .. $wide - 1 } 0 .. $high - 1 };
};

# Forty-eight rows of colours drawn once, for the picture whose rows come
# again.
my @rows = map { [ map { [ $draw->(256), $draw->(256), $draw->(256) ] } 1 .. $wide ] } 1 .. 48;

my @pictures = (
    # More colours than a table holds, each pixel near its neighbours: what
    # a photograph is to a writer.
    'a-slope-under-noise' => $made->(sub { (($_[0] + $draw->(24)) & 255, ($_[1] + $draw->(24)) & 255, ((($_[0] + $_[1]) >> 1) + $draw->(24)) & 255, 255) }),
    # 200 colours in small patches: a table of colours, and a list of codes
    # that fills many times.
    'patches-of-200-colours' => $made->(sub { my $c = (($_[0] >> 3) * 7 + ($_[1] >> 2) * 13 + $draw->(3)) % 200; (($c * 37) & 255, $c, 255 - $c, 255) }),
    # Every degree of solid, the clear among them, over colour that changes.
    'clear-to-a-degree' => $made->(sub { (($_[0] * 3) & 255, $draw->(256), ($_[1] * 2) & 255, ($_[0] + $_[1] + $draw->(8)) & 255) }),
    # Forty-eight rows of noise that come again and again. A solid pixel is
    # three bytes in a PNG and a row one more, so a row lies 36,912 bytes
    # after the one it repeats, which is further than a PNG can point back.
    # In a WebP it lies 12,288 pixels after, which is not too far.
    'rows-that-come-again' => $made->(sub { (@{ $rows[ $_[1] % 48 ][ $_[0] ] }, 255) }),
);

+{@pictures};
