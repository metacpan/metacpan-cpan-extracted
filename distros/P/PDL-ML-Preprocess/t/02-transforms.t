use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::Transform;
use PDL::ML::Preprocess qw(
    standard_scale
    minmax_scale
    l2_normalize
    one_hot_encode
    t_standardize
    t_minmax
    t_l2norm
    t_onehot
);

my $X = pdl(double, [
    [1.0, 2.0, 3.0],
    [4.0, 5.0, 6.0],
    [7.0, 8.0, 9.0],
    [10.0, 11.0, 12.0],
]);

my $t_std = t_standardize($X);
isa_ok($t_std, 'PDL::Transform::Linear', 't_standardize returns PDL::Transform::Linear');
my $std_direct = standard_scale($X);
my $std_via_t  = $X->apply($t_std);
ok(all(abs($std_via_t - $std_direct) < 1e-6), 't_standardize matches standard_scale');
my $round_std = $std_via_t->invert($t_std);
ok(all(abs($round_std - $X) < 1e-6), 't_standardize round-trips via invert');

my $t_mm = t_minmax($X);
isa_ok($t_mm, 'PDL::Transform::Linear', 't_minmax returns PDL::Transform::Linear');
my $mm_direct = minmax_scale($X);
my $mm_via_t  = $X->apply($t_mm);
ok(all(abs($mm_via_t - $mm_direct) < 1e-6), 't_minmax matches minmax_scale');
my $round_mm = $mm_via_t->invert($t_mm);
ok(all(abs($round_mm - $X) < 1e-6), 't_minmax round-trips via invert');

my $t_l2 = t_l2norm();
isa_ok($t_l2, 'PDL::Transform', 't_l2norm returns PDL::Transform');
my $l2_direct = l2_normalize($X);
my $l2_via_t  = $X->apply($t_l2);
ok(all(abs($l2_via_t - $l2_direct) < 1e-6), 't_l2norm matches l2_normalize');

my $pipe = $t_l2 x $t_std;
my $pipe_out = $X->apply($pipe);
my $expected = l2_normalize($std_direct);
ok(all(abs($pipe_out - $expected) < 1e-6), 't_l2norm x t_standardize composes cleanly');

my $labels = long([0, 2, 1]);
my $t_oh   = t_onehot(3);
isa_ok($t_oh, 'PDL::Transform', 't_onehot returns PDL::Transform');
my $oh_via_t  = $labels->apply($t_oh);
my $oh_direct = one_hot_encode($labels, 3);
ok(all($oh_via_t == $oh_direct), 't_onehot matches one_hot_encode');

done_testing;
