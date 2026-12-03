use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Test::More;

use Vips::Image;
use VipsTest;
use Vips::Const qw(:format);

my $img = Vips::Image->xyz(64, 32)->cast(VIPS_FORMAT_UCHAR);

subtest 'write and end callbacks' => sub {
    VipsTest::needs('.png');
    plan tests => 4;

    my $out = '';
    my $ended = 0;
    my $target = Vips::Target->new_to_callbacks(
        write => sub { $out .= $_[0]; return length $_[0] },
        end   => sub { $ended++ },
    );
    isa_ok($target, 'Vips::Target', 'new_to_callbacks');
    ok($img->write_to_target($target, '.png'), 'write_to_target');
    is($ended, 1, 'end called once');
    is_deeply(Vips::Image->new_from_buffer($out, '')->getpoint(10, 20), [10, 20], 'data round trip');
};

subtest 'write returning undef means all bytes' => sub {
    VipsTest::needs('.png');
    plan tests => 1;

    my $out = '';
    my $target = Vips::Target->new_to_callbacks(write => sub { $out .= $_[0]; undef });
    $img->write_to_target($target, '.png');
    is(Vips::Image->new_from_buffer($out, '')->width, 64, 'complete output');
};

subtest 'errors in callbacks' => sub {
    VipsTest::needs('.png');
    plan tests => 3;

    my $target = Vips::Target->new_to_callbacks(write => sub { die "disk full\n" });
    eval { $img->write_to_target($target, '.png') };
    like($@, qr/write callback died: disk full/, 'die in write callback');

    eval { Vips::Target->new_to_callbacks(end => sub { 0 }) };
    like($@, qr/'write' callback is required/, 'write is required');

    eval { Vips::Target->new_to_callbacks(write => 'not code') };
    like($@, qr/'write' callback is required/, 'write must be a code ref');
};

subtest 'new_to_handle' => sub {
    VipsTest::needs('.png', '.tif');
    plan tests => 3;

    my $png = '';
    open my $fh, '>', \$png or die;
    $img->write_to_target(Vips::Target->new_to_handle($fh), '.png');
    close $fh;
    is(substr($png, 0, 4), "\x89PNG", 'in-memory filehandle');

    # TIFF needs read and seek on the target
    my $tif = '';
    open my $rw, '+>', \$tif or die;
    $img->write_to_target(Vips::Target->new_to_handle($rw), '.tif');
    close $rw;
    my $back = Vips::Image->new_from_buffer($tif, '');
    is($back->width, 64, 'tiff written through a handle');
    is_deeply($back->getpoint(5, 6), [5, 6], 'tiff pixels');
};

done_testing();
