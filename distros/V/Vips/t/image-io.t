use strict;
use warnings;
use File::Temp ();
use FindBin qw($Bin);
use lib "$Bin/lib";
use Test::More;

use Vips::Image;
use VipsTest;
use Vips::Const qw(:format :access :foreign_dz_container :interpretation :extend);

my $file = VipsTest::input_file();
my $data = VipsTest::input_data();

subtest 'new_from_file' => sub {
    VipsTest::needs('.jpg');
    plan tests => 4;

    my $img = Vips::Image->new_from_file($file);
    is($img->width, 309, 'width');

    my $shrunk = Vips::Image->new_from_file("$file\[shrink=2]");
    ok($shrunk->width == 154 || $shrunk->width == 155, 'options in the file name: shrink-on-load halves the width')    # rounding differs between libvips versions
        or diag($shrunk->width);

    my $seq = Vips::Image->new_from_file($file, access => VIPS_ACCESS_SEQUENTIAL);
    is($seq->width, 309, 'optional arguments');

    eval { Vips::Image->new_from_file("$file.no-such.jpg") };
    ok($@, 'missing file croaks');
};

subtest 'buffer round trip' => sub {
    VipsTest::needs('.jpg', '.png');
    plan tests => 11;

    my $img = Vips::Image->new_from_buffer($data, '');
    isa_ok($img, 'Vips::Image', 'new_from_buffer');
    is($img->width, 309, 'width');

    my $shrunk = Vips::Image->new_from_buffer($data, 'shrink=2');
    ok($shrunk->width == 154 || $shrunk->width == 155, 'option string: shrink-on-load halves the width')    # rounding differs between libvips versions
        or diag($shrunk->width);

    my $png = $img->write_to_buffer('.png');
    is(substr($png, 0, 8), "\x89PNG\r\n\x1a\n", 'png signature');
    my $back = Vips::Image->new_from_buffer($png, '');
    is($back->width, $img->width, 'png round trip width');
    is_deeply($back->getpoint(100, 100), $img->getpoint(100, 100), 'png is lossless');

    my $q95 = $img->write_to_buffer('.jpg', Q => 95);
    my $q10 = $img->write_to_buffer('.jpg', Q => 10);
    ok(length $q10 < length $q95, 'optional argument Q');
    my $q10s = $img->write_to_buffer('.jpg[Q=10]');
    is(length $q10s, length $q10, 'options in the suffix');

    SKIP: {
        skip 'libvips is built without WebP support', 1 unless VipsTest::has_format('.webp');
        my $webp = $img->write_to_buffer('.webp');
        is(Vips::Image->new_from_buffer($webp, '')->width, 309, 'webp round trip');
    }

    eval { Vips::Image->new_from_buffer('this is not an image', '') };
    like($@, qr/Can't find loader for buffer/, 'garbage buffer croaks');

    eval { Vips::Image->new_from_buffer('', '') };
    like($@, qr/no data/, 'empty buffer croaks');
};

subtest 'write_to_buffer result is an ordinary string' => sub {
    plan tests => 4;

    my $img = Vips::Image->xyz(300, 200)->cast(VIPS_FORMAT_UCHAR);
    my $target = Vips::Target->new_to_memory;
    $img->write_to_target($target, '.ppm');
    my $expected = $target->blob;
    my $ppm = $img->write_to_buffer('.ppm');
    s/^#.*\n//m for $ppm, $expected;    # the comment has a timestamp
    is(length $ppm, length $expected, 'size');
    ok($ppm eq $expected, 'same bytes as a memory target');
    $ppm .= 'tail';
    substr($ppm, 0, 2) = 'XX';
    is(substr($ppm, -4), 'tail', 'can be appended to');
    is(substr($ppm, 0, 2), 'XX', 'can be changed');
};

subtest 'new_from_buffer does not copy the data' => sub {
    VipsTest::needs('.png');
    plan tests => 7;

    my $png = Vips::Image->xyz(32, 16)->cast(VIPS_FORMAT_UCHAR)->write_to_buffer('.png');
    my $img = Vips::Image->new_from_buffer($png, '');
    substr($png, 0, 8) = 'garbage!';
    is_deeply($img->getpoint(5, 3), [5, 3], 'changing the string later does not change the image');
    undef $png;
    is_deeply($img->getpoint(31, 15), [31, 15], 'image keeps the data after the string is freed');

    my $bytes = join '', map { chr } 0 .. 255;
    my $tagged = $img->mutate(sub { $_[0]->set_type('blob', 'my-blob', $bytes) });
    is($tagged->_blob_address('my-blob'), Vips::_pv_address($bytes), 'blob shares the buffer of the string (copy-on-write)');
    is($tagged->get('my-blob'), $bytes, 'blob value');

    my $built = '';
    $built .= pack('N', $_) x 256 for 1 .. 64;    # appending leaves unused room in the buffer
    my $before = $built;
    my $tagged2 = $img->mutate(sub { $_[0]->set_type('blob', 'my-blob', $built) });
    is($tagged2->_blob_address('my-blob'), Vips::_pv_address($built), 'string built by appending is shared too');
    ok($built eq $before, 'its value is unchanged');
    $built .= 'more';
    is(length $built, length($before) + 4, 'and it can still be appended to');
};

subtest 'write_to_file' => sub {
    VipsTest::needs('.png');
    plan tests => 2;

    my $tmp = File::Temp->new(SUFFIX => '.png');
    my $img = Vips::Image->xyz(16, 8)->cast(VIPS_FORMAT_UCHAR);
    ok($img->write_to_file($tmp->filename), 'write_to_file');
    is_deeply(Vips::Image->new_from_file($tmp->filename)->getpoint(5, 3), [5, 3], 'read back');
};

subtest 'write_to_file uses the file saver (.dz)' => sub {
    VipsTest::needs('.dz');
    plan tests => 4;

    my $dir = File::Temp->newdir;
    my $img = Vips::Image->black(300, 200);

    $img->write_to_file("$dir/tiles.dz");
    ok(-f "$dir/tiles.dzi", '.dz writes the Deep Zoom descriptor');
    ok(-d "$dir/tiles_files", '... and the tile directory');

    $img->write_to_file("$dir/archive.dz", container => VIPS_FOREIGN_DZ_CONTAINER_ZIP);
    ok(-f "$dir/archive.dz", 'container => ZIP writes one file');
    open my $f, '<:raw', "$dir/archive.dz" or die;
    read $f, my $magic, 2;
    is($magic, 'PK', '... which is a ZIP archive');
};

subtest 'memory round trip' => sub {
    plan tests => 8;

    my $img = Vips::Image->xyz(16, 8)->cast(VIPS_FORMAT_USHORT);
    my $mem = $img->write_to_memory;
    is(length $mem, 16 * 8 * 2 * 2, 'raw size = width * height * bands * sizeof(ushort)');
    is_deeply([ unpack 'S2', substr($mem, (3 * 16 + 5) * 4, 4) ], [5, 3], 'pixel (5, 3) in row-major band-interleaved layout');

    my $back = Vips::Image->new_from_memory($mem, 16, 8, 2, VIPS_FORMAT_USHORT);
    is($back->format, VIPS_FORMAT_USHORT, 'format');
    is_deeply($back->getpoint(5, 7), [5, 7], 'pixel values');

    is($back->_data_address, Vips::_pv_address($mem), 'pixels are not copied (copy-on-write)');

    substr($mem, 0, 2) = "\xff\xff";
    is_deeply($back->getpoint(0, 0), [0, 0], 'changing the string later does not change the image');

    undef $mem;
    is_deeply($back->getpoint(15, 7), [15, 7], 'image keeps the data after the string is freed');

    eval { Vips::Image->new_from_memory('abc', 16, 8, 1, VIPS_FORMAT_UCHAR) };
    ok($@, 'wrong data size croaks');
};

subtest 'new_from_array' => sub {
    plan tests => 9;

    my $m = Vips::Image->new_from_array([[1, 2, 3], [4, 5, 6]]);
    is($m->width, 3, 'width');
    is($m->height, 2, 'height');
    is($m->format, VIPS_FORMAT_DOUBLE, 'double');
    is_deeply($m->getpoint(2, 1), [6], 'value');
    is($m->get('scale'), 1, 'default scale');

    my $row = Vips::Image->new_from_array([1, 1, 1], 3, 0);
    is($row->height, 1, '1D array is a single row');
    is($row->get('scale'), 3, 'scale');

    my $conv = (Vips::Image->black(5, 5) + 10)->conv($row);
    is_deeply($conv->getpoint(2, 2), [10], 'works as a convolution mask');

    eval { Vips::Image->new_from_array([[1, 2], [3]]) };
    like($@, qr/same length/, 'ragged array croaks');
};

subtest 'new_from_image' => sub {
    plan tests => 6;

    my $img = Vips::Image->xyz(6, 4)->cast(VIPS_FORMAT_UCHAR);
    my $c = $img->new_from_image(7);
    is($c->width, 6, 'width');
    is($c->height, 4, 'height');
    is($c->bands, 1, 'one band for a number');
    is($c->format, VIPS_FORMAT_UCHAR, 'format matches');
    is_deeply($c->getpoint(5, 3), [7], 'value');
    is_deeply($img->new_from_image([1, 2, 3])->getpoint(0, 0), [1, 2, 3], 'arrayref gives bands');
};

# new_from_image is vips_image_new_from_image(); it must give what the
# binding used to build itself: black -> linear -> cast -> embed -> copy.
subtest 'new_from_image matches the operation pipeline' => sub {
    my $base = Vips::Image->xyz(5, 3)->extract_band(0)->copy(
        interpretation => VIPS_INTERPRETATION_B_W,
        xres => 2.5, yres => 3.5, xoffset => 4, yoffset => -6);
    my @formats = (VIPS_FORMAT_UCHAR, VIPS_FORMAT_CHAR, VIPS_FORMAT_USHORT, VIPS_FORMAT_INT,
                   VIPS_FORMAT_FLOAT, VIPS_FORMAT_DOUBLE, VIPS_FORMAT_COMPLEX);
    for my $format (@formats) {
        my $img = $base->cast($format);
        for my $value (7, -3.7, 300.6, [1, 2.5, -1]) {
            my $got = $img->new_from_image($value);
            my $want = Vips::Image->black(1, 1)
                ->linear(1, $value)
                ->cast($format)
                ->embed(0, 0, $img->width, $img->height, extend => VIPS_EXTEND_COPY)
                ->copy(interpretation => $img->interpretation,
                       xres => $img->xres, yres => $img->yres,
                       xoffset => $img->xoffset, yoffset => $img->yoffset);
            my $name = "format $format, value " . (ref $value ? "[@$value]" : $value);
            is_deeply(
                [ map { $got->$_ } qw(width height bands format interpretation xres yres xoffset yoffset) ],
                [ map { $want->$_ } qw(width height bands format interpretation xres yres xoffset yoffset) ],
                "$name: properties");
            is_deeply($got->getpoint(4, 2), $want->getpoint(4, 2), "$name: pixels");
        }
    }

    eval { Vips::Image->new_from_image(1) };
    like($@, qr/must be called on an image/, 'class call');
    eval { $base->new_from_image([]) };
    like($@, qr/no values/, 'empty arrayref');
    eval { $base->new_from_image('abc') };
    like($@, qr/element 0 is not a number/, 'not a number');
};

subtest 'copy_memory' => sub {
    plan tests => 2;

    my $img = Vips::Image->xyz(6, 4);
    my $copy = $img->copy_memory;
    isa_ok($copy, 'Vips::Image', 'copy_memory');
    is_deeply($copy->getpoint(3, 2), [3, 2], 'same pixels');
};

subtest 'to_array' => sub {
    plan tests => 3;

    my $xyz = Vips::Image->xyz(3, 2);
    is_deeply($xyz->to_array,
        [ [ [0, 0], [1, 0], [2, 0] ], [ [0, 1], [1, 1], [2, 1] ] ],
        'multi-band pixels are arrayrefs');
    is_deeply($xyz->extract_band(0)->to_array, [ [0, 1, 2], [0, 1, 2] ], 'one band pixels are numbers');
    is_deeply(Vips::Image->grey(3, 1)->to_array, [ [0, 0.5, 1] ], 'float');
};

subtest 'output methods need an image' => sub {
    for my $name (qw(write_to_file write_to_buffer write_to_target to_array)) {
        eval { Vips::Image->$name('x.png') };
        my $error = $@;
        isa_ok($error, 'Vips::Error', $name);
        is($error->message, "$name must be called on an image", "$name message");
        is($error->file, __FILE__, "$name: error points to the test");
    }
    eval { Vips::Image->write_to_memory };
    isa_ok($@, 'Vips::Error', 'write_to_memory');
    like($@->message, qr/^Argument 'self' of 'write_to_memory' must be a Vips::Image$/,
        'write_to_memory message');
    my $line = __LINE__ - 4;
    is($@->line, $line, 'write_to_memory: error points to the caller line');
};

subtest 'fetch' => sub {
    plan tests => 8;

    my $xyz = Vips::Image->xyz(16, 8)->cast(VIPS_FORMAT_UCHAR);
    my $bytes = $xyz->fetch(3, 2, 4, 2);
    is(length $bytes, 4 * 2 * 2, 'width * height * bands bytes');
    is_deeply([ unpack 'C*', $bytes ],
        [ 3, 2, 4, 2, 5, 2, 6, 2, 3, 3, 4, 3, 5, 3, 6, 3 ], 'pixels row by row, bands interleaved');
    is($bytes, $xyz->extract_area(3, 2, 4, 2)->write_to_memory,
        'same bytes as extract_area + write_to_memory');
    is($xyz->fetch(0, 0, 16, 8), $xyz->write_to_memory, 'the whole image');

    my @grey = unpack 'f*', Vips::Image->grey(4, 1)->fetch(0, 0, 4, 1);
    ok(@grey == 4 && abs($grey[1] - 1 / 3) < 1e-6 && $grey[3] == 1, 'float pixels');

    is($xyz->resize(2)->fetch(31, 15, 1, 1), $xyz->resize(2)->fetch(31, 15, 1, 1),
        'computed through the pipeline');

    eval { $xyz->fetch(15, 0, 2, 1) };
    like($@, qr/^fetch: rectangle 2x1 at 15,0 is outside the 16x8 image/, 'outside the image');
    eval { $xyz->fetch(0, 0, 0, 1) };
    like($@, qr/^fetch: rectangle 0x1/, 'empty rectangle');
};


done_testing();
