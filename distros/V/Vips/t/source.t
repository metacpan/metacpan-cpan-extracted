use strict;
use warnings;
use File::Temp ();
use FindBin qw($Bin);
use lib "$Bin/lib";
use Test::More;

use Vips::Image;
use VipsTest;
use Vips::Const qw(:format);

# Every Vips::Source constructor must deliver the bytes to a loader. The
# data is a PGM image (ppm support is built into libvips, so nothing is
# skipped); Perl callback sources are in source-custom.t.

my $img = Vips::Image->xyz(6, 4)->extract_band(0)->cast(VIPS_FORMAT_UCHAR);
my $pgm = $img->write_to_buffer('.pgm');
my $tmp = File::Temp->new(SUFFIX => '.pgm');
binmode $tmp;
print $tmp $pgm;
close $tmp;

# Load from $source and compare with $img.
sub loads_ok {
    my ($source, $name) = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my $back = Vips::Image->new_from_source($source, '');
    is_deeply($back->to_array, $img->to_array, $name);
}

subtest 'new_from_file' => sub {
    plan tests => 7;

    my $source = Vips::Source->new_from_file($tmp->filename);
    isa_ok($source, 'Vips::Source');
    ok($source->is_file, 'is_file');
    ok($source->is_mappable, 'is_mappable');
    is($source->filename, $tmp->filename, 'filename');
    loads_ok($source, 'image loaded');

    eval { Vips::Source->new_from_file($tmp->filename . '.no-such') };
    isa_ok($@, 'Vips::Error', 'missing file');
    like($@->message, qr/\.no-such/, 'message names the file');
};

subtest 'new_from_memory' => sub {
    plan tests => 4;

    my $source = Vips::Source->new_from_memory($pgm);
    ok(!$source->is_file, 'not a file');
    ok($source->is_mappable, 'memory is mappable');
    is($source->filename, undef, 'no filename');
    loads_ok($source, 'image loaded');
};

subtest 'new_from_descriptor' => sub {
    plan tests => 3;

    open my $fh, '<:raw', $tmp->filename or die "open: $!";
    loads_ok(Vips::Source->new_from_descriptor($fh), 'image loaded from a file descriptor');

    eval { Vips::Source->new_from_descriptor('not a handle') };
    isa_ok($@, 'Vips::Error', 'not a handle');
    like($@->message, qr/Not a filehandle/, 'message');
};

subtest 'new_from_handle' => sub {
    plan tests => 3;

    open my $mem, '<', \$pgm or die;
    ok(!Vips::Source->new_from_handle($mem)->is_mappable, 'a stream is not mappable');
    loads_ok(Vips::Source->new_from_handle($mem), 'in-memory handle (no file descriptor)');
    open my $fh, '<:raw', $tmp->filename or die "open: $!";
    loads_ok(Vips::Source->new_from_handle($fh), 'file handle');
};

subtest 'new_from_target' => sub {
    plan tests => 3;

    my $target = Vips::Target->new_to_memory;
    $img->write_to_target($target, '.pgm');
    loads_ok(Vips::Source->new_from_target($target), 'reads what was written to a memory target');

    eval { Vips::Source->new_from_target('not a target') };
    isa_ok($@, 'Vips::Error', 'not a target');
    like($@->message, qr/^Argument 'target' of 'new_from_target' must be a Vips::Target$/, 'message');
};

# Some formats have file loaders only: new_from_source then loads a file
# source with the file loader. Simulate that by blocking a source loader;
# libvips records the loader it used in the vips-loader field.
subtest 'file loader for a file source without a source loader' => sub {
    plan skip_all => 'libvips < 8.15.1 does not skip blocked loaders'
        unless VipsTest::skips_blocked_loaders();
    plan tests => 4;

    my $img = Vips::Image->new_from_source(Vips::Source->new_from_file($tmp->filename), '');
    is($img->get('vips-loader'), 'ppmload_source', 'source loader when there is one');

    Vips::operation_block_set('VipsForeignLoadPpmSource', 1);
    my $back = Vips::Image->new_from_source(Vips::Source->new_from_file($tmp->filename), '');
    eval { Vips::Image->new_from_source(Vips::Source->new_from_memory($pgm), '') };
    my $error = $@;
    Vips::operation_block_set('VipsForeignLoadPpmSource', 0);

    is($back->get('vips-loader'), 'ppmload', 'file loader with the file name');
    is_deeply($back->getpoint(5, 3), [5], 'image loaded');
    isa_ok($error, 'Vips::Error', 'a memory source has no file to fall back to');
};

done_testing();
