use strict;
use warnings;
use Test::More;

use Vips::Image;
use Vips::Const qw(:format);

# Image generators are class calls; between them they cover every kind of
# required argument a class call can get: none (identity, tonelut), gint,
# gdouble (fractsurf, gaussmat, mask_*), an enum (sdf) and a string (text),
# plus boolean / int / array options and option names with '-' in libvips
# (cell_size).
#
# [ name, \@required, \%optional, width, height, bands, format, [x, y, value] ]
# width / height undef: depends on the libvips build (fonts) or algorithm. The pixel
# check is only made where the value does not depend on the libvips version.

use constant VIPS_SDF_SHAPE_CIRCLE => 0;    # no Vips::Const group for VipsSdfShape

my @GENERATORS = (
    [ black     => [4, 3], { bands => 2 }, 4, 3, 2, VIPS_FORMAT_UCHAR, [3, 2, [0, 0]] ],
    [ grey      => [5, 2], {},             5, 2, 1, VIPS_FORMAT_FLOAT, [2, 1, [0.5]] ],
    [ grey      => [5, 2], { uchar => 1 }, 5, 2, 1, VIPS_FORMAT_UCHAR ],
    [ xyz       => [4, 3], {},             4, 3, 2, VIPS_FORMAT_UINT,  [3, 1, [3, 1]] ],
    [ gaussnoise => [8, 8], { mean => 10, sigma => 1, seed => 1 }, 8, 8, 1, VIPS_FORMAT_FLOAT ],
    [ eye       => [8, 8], { factor => 0.5 },  8, 8, 1, VIPS_FORMAT_FLOAT ],
    [ sines     => [8, 8], { hfreq => 2 },     8, 8, 1, VIPS_FORMAT_FLOAT ],
    [ zone      => [8, 8], { uchar => 1 },     8, 8, 1, VIPS_FORMAT_UCHAR ],
    [ sdf       => [9, 9, VIPS_SDF_SHAPE_CIRCLE], { a => [4, 4], r => 2 },
                                           9, 9, 1, VIPS_FORMAT_FLOAT, [4, 4, [-2]] ],
    [ perlin    => [8, 8], { cell_size => 4, seed => 1 }, 8, 8, 1, VIPS_FORMAT_FLOAT ],
    [ worley    => [8, 8], { cell_size => 4, seed => 1 }, 8, 8, 1, VIPS_FORMAT_FLOAT ],
    [ fractsurf => [8, 8, 2.5], {},        8, 8, 1, VIPS_FORMAT_FLOAT ],
    [ text      => ['Hi'], { dpi => 72 },  undef, undef, 1, VIPS_FORMAT_UCHAR ],
    [ identity  => [], {},                 256, 1, 1, VIPS_FORMAT_UCHAR, [200, 0, [200]] ],
    [ identity  => [], { ushort => 1, size => 1000 }, 1000, 1, 1, VIPS_FORMAT_USHORT, [500, 0, [500]] ],
    [ tonelut   => [], {},                 32768, 1, 1, VIPS_FORMAT_USHORT ],
    [ gaussmat  => [1, 0.1], {},           undef, undef, 1, VIPS_FORMAT_DOUBLE ],
    [ logmat    => [1, 0.1], {},           undef, undef, 1, VIPS_FORMAT_DOUBLE ],
    [ mask_ideal       => [8, 8, 0.5], {},           8, 8, 1, VIPS_FORMAT_FLOAT ],
    [ mask_butterworth => [8, 8, 2, 0.5, 0.5], {},   8, 8, 1, VIPS_FORMAT_FLOAT ],
    [ mask_gaussian    => [8, 8, 0.5, 0.5], { uchar => 1 }, 8, 8, 1, VIPS_FORMAT_UCHAR ],
);

my %have = map { $_->[0] => 1 } Vips::Operation::_operations();

for my $gen (@GENERATORS) {
    my ($name, $required, $optional, $width, $height, $bands, $format, $point) = @$gen;
    my $call = "$name(" . join(', ', @$required, map { "$_ => $optional->{$_}" } sort keys %$optional) . ')';
    $call =~ s/ARRAY\(0x[0-9a-f]+\)/[...]/g;

    subtest $call => sub {
        plan skip_all => "no $name in libvips " . Vips::version_string() unless $have{$name};
        plan tests => 6;

        my $img = Vips::Image->$name(@$required, %$optional);
        isa_ok($img, 'Vips::Image');
        if (defined $width) {
            is($img->width,  $width,  'width');
            is($img->height, $height, 'height');
        } else {
            ok($img->width > 0,  'width');
            ok($img->height > 0, 'height');
        }
        is($img->bands,  $bands,  'bands');
        is($img->format, $format, 'format');
        SKIP: {
            skip 'pixel value depends on the libvips version', 1 unless $point;
            my ($x, $y, $value) = @$point;
            is_deeply($img->getpoint($x, $y), $value, "pixel ($x, $y)");
        }
    };
}

done_testing();
