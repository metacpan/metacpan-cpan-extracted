use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Test::More;

use Vips::Image;
use VipsTest;
use Vips::Const qw(:format :interpretation :coding);

subtest 'generated image' => sub {
    plan tests => 5;

    my $black = Vips::Image->black(10, 20);
    is($black->width,      10, 'width');
    is($black->height,     20, 'height');
    is($black->bands,       1, 'bands');
    is($black->format, VIPS_FORMAT_UCHAR, 'format');
    is($black->coding, VIPS_CODING_NONE, 'coding');
};

subtest 'loaded image' => sub {
    VipsTest::needs('.jpg');
    plan tests => 9;

    my $file = VipsTest::input_file();
    my $img = Vips::Image->new_from_file($file);
    is($img->bands, 3, 'bands');
    is($img->format, VIPS_FORMAT_UCHAR, 'format');
    is($img->interpretation, VIPS_INTERPRETATION_SRGB, 'interpretation');
    ok($img->xres > 0 && $img->yres > 0, 'resolution');
    is($img->xoffset, 0, 'xoffset');
    is($img->yoffset, 0, 'yoffset');
    is($img->filename, $file, 'filename');
    ok(!$img->hasalpha, 'jpeg has no alpha');
    ok($img->bandjoin(255)->hasalpha, 'four bands have alpha');
};

subtest 'get' => sub {
    plan tests => 6;

    my $img = Vips::Image->xyz(5, 7);
    is($img->get('width'),  5, 'get width');
    is($img->get('height'), 7, 'get height');
    is($img->get('format'), $img->format, 'get enum field as integer');
    is($img->get('bands'),  2, 'get bands');

    my @fields = $img->get_fields;
    ok((grep { $_ eq 'width' } @fields), 'get_fields contains width');

    eval { $img->get('no-such-field') };
    like($@, qr/Can't get metadata field 'no-such-field'/, 'missing field croaks');
};

subtest 'set / set_type / remove inside mutate' => sub {
    plan tests => 19;

    my $orig = Vips::Image->black(4, 4);
    my $result = $orig->mutate(sub {
        my $img = shift;
        isa_ok($img, 'Vips::MutableImage', 'mutate passes a mutable image');

        is($img->set('my-int', 42), $img, 'set returns the image');
        is($img->get('my-int'), 42, 'int');
        is($img->_get_typeof('my-int'), 'gint', 'int inferred as gint');

        $img->set('my-double', 1.5);
        is($img->get('my-double'), 1.5, 'double');

        $img->set('my-string', 'hello');
        is($img->get('my-string'), 'hello', 'string');

        $img->set('my-array', [1, 2.5]);
        is_deeply($img->get('my-array'), [1, 2.5], 'arrayref as array_double');

        $img->set('my-image', $orig);
        isa_ok($img->get('my-image'), 'Vips::Image', 'image value');

        $img->set_type('blob', 'my-blob', "\0\1\2\xff");
        is($img->get('my-blob'), "\0\1\2\xff", 'blob keeps binary data');

        $img->set_type('array_int', 'my-ints', [3, 4, 5]);
        is_deeply($img->get('my-ints'), [3, 4, 5], 'array_int');

        $img->set_type('double', 'my-d', 2);
        $img->set('my-d', 3);
        is($img->_get_typeof('my-d'), 'gdouble', 'set keeps the type of an existing field');
        is($img->get('my-d'), 3, 'value updated');

        ok($img->remove('my-int'), 'remove returns true');
        eval { $img->get('my-int') };
        ok($@, 'removed field is gone');
        ok(!$img->remove('my-int'), 'remove of missing field returns false');

        eval { $img->set_type('nonsense', 'x', 1) };
        like($@, qr/Unknown metadata type 'nonsense'/, 'bad type croaks');
    });

    eval { $orig->get('my-string') };
    ok($@, 'original image is not changed');
    is($result->get('my-string'), 'hello', 'mutate returns the changed image');
    eval { $result->set('x', 1) };
    like($@, qr/images can't be changed in place, use \$image->mutate/, 'result is read-only again');
};

subtest 'metadata survives save/load' => sub {
    plan tests => 1;

    my $img = Vips::Image->black(4, 4)->mutate(sub { $_[0]->set('my-field', 'value') });
    require File::Temp;
    my $tmp = File::Temp->new(SUFFIX => '.v');
    $img->write_to_file($tmp->filename);
    my $back = Vips::Image->new_from_file($tmp->filename);
    is($back->get('my-field'), 'value', 'string field round trip through .v file');
};

subtest 'get_typeof and describe' => sub {
    plan tests => 5;

    my $img = Vips::Image->xyz(5, 7);
    is($img->get_typeof('width'), 'gint', 'type name of an int field');
    is($img->get_typeof('no-such-field'), undef, 'undef for a missing field');
    my $noted = $img->mutate(sub { $_[0]->set('note', 'x') });
    is($noted->get_typeof('note'), 'VipsRefString', 'type name of a string field');

    is($img->describe, '5x7 uint, 2 bands, multiband', 'describe');
    like(Vips::Image->black(1, 1)->describe, qr/^1x1 uchar, 1 band, [\w-]+$/, 'describe: singular band');
};


done_testing();
