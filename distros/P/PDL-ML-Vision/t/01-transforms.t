use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::ML::Vision;
use PDL::ML::Vision::Transforms qw(
    compose to_float_unit normalize center_crop resize
    imagenet_normalize clip_normalize siglip_normalize
);

my $img = byte(sequence(3, 8, 8) % 256);

my $u = to_float_unit($img);
is_deeply([$u->dims], [3, 8, 8], 'to_float_unit preserves CWH dims');
ok($u->max->sclr <= 1.0 && $u->min->sclr >= 0.0, 'to_float_unit scales to [0,1]');

my $n1 = normalize($u, mean => [0.5, 0.5, 0.5], std => [0.5, 0.5, 0.5]);
my $n2 = normalize($u, mean => float([0.5, 0.5, 0.5]), std => float([0.5, 0.5, 0.5]));
is_deeply([$n1->dims], [3, 8, 8], 'normalize preserves CWH dims');
ok(max(abs($n1 - $n2))->sclr < 1e-6, 'normalize accepts both arrayref and PDL ndarray');

my $in = imagenet_normalize($u);
is_deeply([$in->dims], [3, 8, 8], 'imagenet_normalize works on CWH');
my $cl = clip_normalize($u);
is_deeply([$cl->dims], [3, 8, 8], 'clip_normalize works on CWH');
my $sg = siglip_normalize($u);
is_deeply([$sg->dims], [3, 8, 8], 'siglip_normalize works on CWH');

my $crop = center_crop($u, 4, 4);
is_deeply([$crop->dims], [3, 4, 4], 'center_crop produces (3, 4, 4)');

my $rs = resize($u, 4, 4);
is_deeply([$rs->dims], [3, 4, 4], 'PDL::Transform resize produces (3, 4, 4)');

my $pipe = compose(
    sub { to_float_unit($_[0]) },
    sub { resize($_[0], 4, 4) },
    sub { imagenet_normalize($_[0]) },
);
my $out = $pipe->($img);
is_deeply([$out->dims], [3, 4, 4], 'compose pipeline works end-to-end');

done_testing;
