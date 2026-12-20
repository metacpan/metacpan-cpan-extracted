#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::ML::NDArray;

subtest 'from_pdl, to_pdl, constructors, and data_ptr' => sub {
    my $src = float([[1, 2, 3], [4, 5, 6]]);
    my $t   = PDL::ML::NDArray->from_pdl($src, device => 'cpu');
    is_deeply([ $t->shape ], [ 3, 2 ], 'shape matches PDL dims');
    is($t->dtype,        'float', 'dtype preserved');
    is($t->device,       'cpu',   'device is cpu');
    is($t->backend_name, 'cpu',   'backend is cpu');
    is($t->nelem,        6,       'nelem == 6');
    ok($t->data_ptr > 0, 'data_ptr returns non-zero buffer address');

    my $back = $t->to_pdl;
    ok(abs(($back - $src)->abs->max->sclr) < 1e-6, 'from_pdl -> to_pdl round-trip exact');

    my $z = PDL::ML::NDArray->zeros([ 4, 2 ]);
    is($z->to_pdl->abs->max->sclr, 0, 'zeros constructor');
    my $o = PDL::ML::NDArray->ones([ 4, 2 ]);
    is($o->to_pdl->sum->sclr, 8, 'ones constructor');

    eval { PDL::ML::NDArray->from_pdl('not-a-pdl') };
    like($@, qr/PDL ndarray required/, 'from_pdl croaks on non-PDL');
};

subtest 'Operator overloading, matmul, reshape, transpose, reductions' => sub {
    my $a = PDL::ML::NDArray->from_pdl(float([ 1, 2, 3, 4 ]));
    my $b = PDL::ML::NDArray->from_pdl(float([ 2, 4, 6, 8 ]));

    is_deeply([ ($a + $b)->to_pdl->list ],   [ 3, 6, 9, 12 ],   'tensor + tensor');
    is_deeply([ ($b - $a)->to_pdl->list ],   [ 1, 2, 3, 4 ],    'tensor - tensor');
    is_deeply([ ($a * 2.0)->to_pdl->list ],  [ 2, 4, 6, 8 ],    'tensor * scalar');
    is_deeply([ (10.0 - $a)->to_pdl->list ], [ 9, 8, 7, 6 ],    'scalar - tensor');
    is_deeply([ (-$a)->to_pdl->list ],       [ -1, -2, -3, -4 ], 'unary negation');
    is_deeply([ ($b / $a)->to_pdl->list ],   [ 2, 2, 2, 2 ],    'tensor / tensor');

    my $m1 = PDL::ML::NDArray->from_pdl(float([[1, 2], [3, 4]]));
    my $m2 = PDL::ML::NDArray->from_pdl(float([[5, 6], [7, 8]]));
    my $mm = $m1->matmul($m2)->to_pdl;
    my $ex = (float([[1, 2], [3, 4]]) x float([[5, 6], [7, 8]]));
    ok(abs(($mm - $ex)->abs->max->sclr) < 1e-5, '2D matmul matches PDL x');

    is_deeply([ $m1->reshape(4)->shape ], [ 4 ], 'reshape to 1D');
    is_deeply([ $m1->transpose->to_pdl->flat->list ], [ 1, 3, 2, 4 ], 'transpose');
    is($a->argmax, 3, 'argmax index == 3');
    ok(abs($a->mean->to_pdl->sclr - 2.5) < 1e-5, 'mean == 2.5');
};

subtest 'Activations, numerically stable softmax, and layer_norm' => sub {
    my $x = PDL::ML::NDArray->from_pdl(float([ -2.0, 0.0, 2.0 ]));
    is_deeply([ $x->relu->to_pdl->list ], [ 0, 0, 2 ], 'relu');
    ok(abs($x->sigmoid->to_pdl->at(1) - 0.5) < 1e-5, 'sigmoid(0) == 0.5');
    ok($x->gelu->to_pdl->at(2) > 1.9, 'gelu(2) > 1.9');
    ok($x->silu->to_pdl->at(2) > 1.7, 'silu(2) > 1.7');

    # Numerically stable softmax on large logits
    my $big = PDL::ML::NDArray->from_pdl(float([ 1000.0, 1001.0, 1002.0 ]));
    my $sm  = $big->softmax(0)->to_pdl;
    ok(abs($sm->sum->sclr - 1.0) < 1e-5, 'softmax sums to 1.0 without overflow');
    ok($sm->at(2) > $sm->at(1) && $sm->at(1) > $sm->at(0), 'softmax monotonic');

    # LayerNorm: mean ~ 0, var ~ 1
    my $ln = PDL::ML::NDArray->from_pdl(float([ 1.0, 2.0, 3.0, 4.0 ]))->layer_norm->to_pdl;
    ok(abs($ln->avg->sclr) < 1e-5, 'layer_norm mean near 0');
    ok(abs(($ln * $ln)->avg->sclr - 1.0) < 1e-3, 'layer_norm variance near 1');
};

done_testing();
