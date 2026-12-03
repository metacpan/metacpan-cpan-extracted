use strict;
use warnings;
use File::Temp ();
use Test::More;

use Vips::Image;
use Vips::Const qw(:format);

# Every Vips::Target constructor must receive the bytes of a saver: write
# a PGM image (ppm support is built into libvips) and read it back. Perl
# callback targets are in target-custom.t.

my $img = Vips::Image->xyz(6, 4)->extract_band(0)->cast(VIPS_FORMAT_UCHAR);

# Image back from saved bytes, as an array of pixels.
sub pixels { Vips::Image->new_from_buffer($_[0], '')->to_array }
sub slurp  { my ($file) = @_; open my $f, '<:raw', $file or die "$file: $!"; local $/; <$f> }

subtest 'new_to_memory' => sub {
    plan tests => 4;

    my $target = Vips::Target->new_to_memory;
    isa_ok($target, 'Vips::Target');
    is($target->blob, '', 'empty before writing');
    ok($img->write_to_target($target, '.pgm'), 'write_to_target');
    is_deeply(pixels($target->blob), $img->to_array, 'blob holds the image');
};

subtest 'new_to_file' => sub {
    plan tests => 3;

    my $tmp = File::Temp->new(SUFFIX => '.pgm');
    $img->write_to_target(Vips::Target->new_to_file($tmp->filename), '.pgm');
    is_deeply(pixels(slurp($tmp->filename)), $img->to_array, 'file holds the image');

    my $dir = File::Temp->newdir;
    eval { Vips::Target->new_to_file("$dir/no-such-dir/x.pgm") };
    isa_ok($@, 'Vips::Error', 'unwritable path');
    like($@->message, qr/no-such-dir/, 'message names the file');
};

subtest 'new_to_descriptor' => sub {
    plan tests => 3;

    my $tmp = File::Temp->new(SUFFIX => '.pgm');
    open my $fh, '>:raw', $tmp->filename or die "open: $!";
    $img->write_to_target(Vips::Target->new_to_descriptor($fh), '.pgm');
    close $fh;
    is_deeply(pixels(slurp($tmp->filename)), $img->to_array, 'file descriptor gets the image');

    eval { Vips::Target->new_to_descriptor('not a handle') };
    isa_ok($@, 'Vips::Error', 'not a handle');
    like($@->message, qr/Not a filehandle/, 'message');
};

done_testing();
