use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::Transform;
use PDL::ML::Vision::Transforms qw(
    to_float_unit
    imagenet_normalize
    t_to_float_unit
    t_imagenet_normalize
);

my $img = byte([
    [ [ 0, 10, 200 ], [ 128, 20, 150 ] ],
    [ [ 255, 30, 100 ], [ 64, 40, 50 ] ],
]);

my $expected = imagenet_normalize(to_float_unit($img));

my $tx = t_compose(t_imagenet_normalize(), t_to_float_unit());
my $got = $tx->apply($img);

my $max_diff = abs($got - $expected)->max->sclr;
ok($max_diff < 1e-5, "fused t_compose matches functional pipeline (max_diff=$max_diff)");

my $roundtrip = $tx->invert($got);
my $rt_diff = abs($roundtrip - $img->float)->max->sclr;
ok($rt_diff < 1e-3, "fused invert round-trips uint8 image (rt_diff=$rt_diff)");

# Direct try_fuse() check
my $fused = t_imagenet_normalize()->try_fuse(t_to_float_unit());
isa_ok($fused, 'PDL::ML::Vision::Transforms::ChannelAffine', 'try_fuse returns single ChannelAffine');
my $fused_diff = abs($fused->apply($img) - $expected)->max->sclr;
ok($fused_diff < 1e-5, "direct try_fuse matches functional pipeline (diff=$fused_diff)");

done_testing;
