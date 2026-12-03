use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Test::More;

use Vips::Image;
use VipsTest;

VipsTest::needs('.jpg');
use Vips::Const qw(:access);

my $data = VipsTest::input_data();

subtest 'read and seek callbacks' => sub {
    plan tests => 5;

    my $pos = 0;
    my ($reads, $seeks) = (0, 0);
    my $source = Vips::Source->new_from_callbacks(
        read => sub {
            my ($length) = @_;
            $reads++;
            my $chunk = substr($data, $pos, $length);
            $pos += length $chunk;
            return $chunk;
        },
        seek => sub {
            my ($offset, $whence) = @_;
            $seeks++;
            $pos = $whence == 0 ? $offset : $whence == 1 ? $pos + $offset : length($data) + $offset;
            return $pos;
        },
    );
    isa_ok($source, 'Vips::Source', 'new_from_callbacks');

    my $img = Vips::Image->new_from_source($source, '');
    is($img->width, 309, 'image loaded from callbacks');
    ok($img->avg > 0, 'pixels decoded');
    ok($reads > 0, 'read callback called');
    ok($seeks >= 0, 'seek callback may be called');
};

subtest 'read only (pipe-like) source' => sub {
    plan tests => 2;

    my $source = VipsTest::callback_source($data, seek => 0);
    my $img = Vips::Image->new_from_source($source, '', access => VIPS_ACCESS_SEQUENTIAL);
    is($img->width, 309, 'loaded without seek');
    ok($img->avg > 0, 'pixels decoded');
};

subtest 'errors in callbacks' => sub {
    plan tests => 5;

    my $dies = Vips::Source->new_from_callbacks(read => sub { die "boom\n" });
    eval { Vips::Image->new_from_source($dies, '') };
    like($@, qr/read callback died: boom/, 'die in callback becomes a croak');

    my $undef = Vips::Source->new_from_callbacks(read => sub { undef });
    eval { Vips::Image->new_from_source($undef, '') };
    like($@, qr/read callback returned undef/, 'undef means error');

    my $wide = Vips::Source->new_from_callbacks(read => sub { "\x{263a}" });
    eval { Vips::Image->new_from_source($wide, '') };
    like($@, qr/read callback returned wide characters/, 'wide characters are an error, not a crash');

    eval { Vips::Source->new_from_callbacks(seek => sub { 0 }) };
    like($@, qr/'read' callback is required/, 'read is required');

    eval { Vips::Source->new_from_callbacks(read => sub { '' }, bogus => sub { 0 }) };
    like($@, qr/unknown callbacks: bogus/, 'unknown callback name');
};

subtest 'new_from_handle' => sub {
    plan tests => 3;

    open my $fh, '<', \$data or die;
    my $img = Vips::Image->new_from_source(Vips::Source->new_from_handle($fh), '');
    is($img->width, 309, 'in-memory filehandle');
    ok($img->avg > 0, 'pixels decoded');

    open my $file, '<', VipsTest::input_file() or die;
    my $img2 = Vips::Image->new_from_source(Vips::Source->new_from_handle($file), '');
    is($img2->height, 309, 'real filehandle');
};

subtest 'new_from_memory keeps the data' => sub {
    plan tests => 2;

    my $copy = $data;
    my $source = Vips::Source->new_from_memory($copy);
    $copy = 'changed';
    ok(1, 'caller may change its string');
    undef $copy;
    my $img = Vips::Image->new_from_source($source, '');
    ok($img->avg > 0, 'image decoded after the Perl string was freed');
};

subtest 'several callback sources read by parallel libvips workers' => sub {
    plan tests => 1;

    # Sequential access streams the jpegs from the worker threads, so the
    # read callbacks of the three sources run at the same time. Without the
    # callback lock two threads would run the interpreter at once (segfault).
    my $big = Vips::Image->gaussnoise(1500, 1500)->cast(0)->write_to_buffer('.jpg');

    my ($reference, $stable) = (undef, 1);
    for (1 .. 4) {
        my @img = map { Vips::Image->new_from_source(VipsTest::callback_source($big, seek => 0), '', access => VIPS_ACCESS_SEQUENTIAL) } 1 .. 3;
        my $avg = $img[0]->bandjoin(@img[1, 2])->avg;
        $reference //= $avg;
        $stable &&= abs($avg - $reference) < 1e-9;
    }
    ok($stable, 'same result every time, no crash');
};

done_testing();
