use strict;
use warnings;
use Config;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Test::More;
use Scalar::Util ();

BEGIN {
    plan skip_all => 'perl without ithreads' unless $Config{useithreads};
    plan skip_all => 'threads.pm not available' unless eval { require threads; 1 };
}

use Vips::Image;
use VipsTest;

VipsTest::needs('.jpg', '.png');
use Vips::Const qw(:format);

my $data = VipsTest::input_data();

# Work done in every thread: callbacks, zero-copy memory, operators, draw.
sub work {
    my $img = Vips::Image->new_from_source(VipsTest::callback_source($data), '');
    my $raw = $img->extract_band(0)->write_to_memory;
    my $mem = Vips::Image->new_from_memory($raw, $img->width, $img->height, 1, VIPS_FORMAT_UCHAR);
    my $out = '';
    $mem->draw_circle(255, 10, 10, 5)->write_to_target(
        Vips::Target->new_to_callbacks(write => sub { $out .= $_[0]; length $_[0] }), '.png');
    return sprintf '%dx%d %.3f %d', $img->width, $img->height,
        ($mem * 1)->avg, Vips::Image->new_from_buffer($out, '')->width;
}

my $expected = work();

subtest 'objects are not cloned into new threads' => sub {
    plan tests => 4;
    my $img = Vips::Image->black(4, 4);
    my $source = Vips::Source->new_from_memory($data);
    my $thr = threads->create(sub {
        # CLONE_SKIP: the clone is an unblessed reference to undef, so no
        # DESTROY (and no second g_object_unref) runs in the thread
        return join ',', map { Scalar::Util::blessed($_) // (defined $$_ ? 'value' : 'undef') } $img, $source;
    });
    is($thr->join, 'undef,undef', 'thread sees undef instead of a copy');
    isa_ok($img, 'Vips::Image', 'parent image');
    is($img->width, 4, 'parent image still usable after the thread exits');
    is(Vips::Image->new_from_source($source, '')->width, 309, 'parent source still usable');
};

subtest 'threads working at the same time' => sub {
    plan tests => 4;
    my @threads = map { threads->create(sub { [ map { work() } 1 .. 5 ] }) } 1 .. 4;
    for my $thr (@threads) {
        my $results = $thr->join;
        is_deeply($results, [ ($expected) x 5 ], 'thread results');
    }
};

done_testing();
