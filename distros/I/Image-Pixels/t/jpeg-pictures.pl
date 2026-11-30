use strict;
use warnings;

# jpeg-pictures.pl
#
# Twelve made pictures of 48 by 40 pixels, for the tests of the JPEG writer.
# t/74-jpeg-write.t measures how near each comes back and keeps the digests
# of what five of them are written as. xt/jpeg-outside.t hands the same
# twelve to another program and holds its bytes to this module's. So both
# must have the very same pixels, and both load them with
#
#     my $made = do './t/jpeg-pictures.pl' or die $@ || $!;
#
# which gives two lists. pictures is pairs, a name and a picture as decode
# gives one. kept is five of them by name, each with the settings it is
# written at and the SHA-256 of the bytes it is then written as. On 29
# November 2026 those were, byte for byte, what cjpeg of libjpeg-turbo 3.2.0
# wrote for the same pixels at the same settings. One test holds this
# module to the digests on every machine, and the other holds that program
# to them where it is installed.
#
# Nothing here is a fraction that could fall either side of a whole number,
# and the numbers that are drawn come of sums that give the same on every
# perl: by multiplying and by remainders, which are whole on a perl whose
# whole numbers are 32 bits as well.

my $state = 20261129;
my $draw  = sub { $state = ($state * 1664525 + 1013904223) % 4294967296; return int($state / 65536) % 256 };

my ($wide, $high) = (48, 40);
my $made = sub {
    my ($pixel) = @_;
    return { width => $wide, height => $high, rgba => join '', map { my $y = $_; map { pack 'C4', $pixel->($_, $y) } 0 .. $wide - 1 } 0 .. $high - 1 };
};

my @pictures = (
    [ 'noise in colour'   => $made->(sub { ($draw->(), $draw->(), $draw->(), 255) }) ],
    [ 'a slope of colour' => $made->(sub { (int($_[0] * 255 / ($wide - 1)), int($_[1] * 255 / ($high - 1)), ($_[0] + $_[1]) * 2, 255) }) ],
    [ 'one colour'        => $made->(sub { (200, 100, 50, 255) }) ],
    [ 'noise in grey'     => $made->(sub { my $g = $draw->(); ($g, $g, $g, 255) }) ],
    [ 'a slope of grey'   => $made->(sub { my $g = int(($_[0] + $_[1]) * 255 / ($wide + $high - 2)); ($g, $g, $g, 255) }) ],
    [ 'squares'           => $made->(sub { ((($_[0] >> 2) + ($_[1] >> 2)) & 1 ? (255, 255, 255) : (0, 0, 0)), 255 }) ],
    [ 'a harsh chequer'   => $made->(sub { (($_[0] + $_[1]) & 1 ? (255, 0, 255) : (0, 255, 0)), 255 }) ],
    [ 'stripes down'      => $made->(sub { (($_[0] >> 1) & 1 ? (230, 40, 40) : (20, 60, 200)), 255 }) ],
    [ 'stripes across'    => $made->(sub { (($_[1] >> 1) & 1 ? (250, 250, 10) : (10, 120, 10)), 255 }) ],
    [ 'steps'             => $made->(sub { (32 * ($_[0] >> 3) + 16, 40 * ($_[1] >> 3) + 20, 20 * (($_[0] >> 3) + ($_[1] >> 3)), 255) }) ],
    [ 'marks on white'    => $made->(sub { (($_[0] * 7 + $_[1] * 13) % 11 == 0 ? (30, 30, 30) : (255, 255, 255)), 255 }) ],
    [ 'clear to a degree' => $made->(sub { ($draw->(), ($_[0] * 5) & 255, ($_[1] * 6) & 255, $draw->()) }) ],
);

my @kept = (
    [ 'noise in colour',   [ quality => 85 ],                          'fc7a31c3c0b448d771127d921f0b3f08f691cf248a50bf025ce5fc9120743c04' ],
    [ 'a slope of colour', [ quality => 60, colour => 'full' ],        'a205bfb359c9a62169ac4ccc0a69b94a88a697eca646e3232fb73ee4dded487d' ],
    [ 'noise in grey',     [ quality => 100 ],                         '9037b9399458cae9306197e7528f0821bdf187efe3596c680f741617e2dd5648' ],
    [ 'squares',           [ quality => 1 ],                           '11a1cfd3dae1b66b05ab7eaaefbe45dd60492661def4f45091c2f7ceed362d79' ],
    [ 'clear to a degree', [ quality => 75, over => [ 10, 200, 90 ] ], 'd88fe6c875ad93d1a15d18289e51e6bc4f64a7814a137681c7bf6d0d75389f5f' ],
);

{ pictures => \@pictures, kept => \@kept };
