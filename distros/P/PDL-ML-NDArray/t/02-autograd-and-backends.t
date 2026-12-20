#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::ML::NDArray;

subtest 'Reverse-mode autograd verified against finite differences' => sub {
    my $x_pdl = double([[ 1.0, -0.5 ], [ 0.25, 2.0 ]]);
    my $w_pdl = double([[ 0.5,  1.5 ], [ -1.0, 0.75 ]]);
    my $b_pdl = double([ 0.2, -0.1 ]);

    my $x = PDL::ML::NDArray->from_pdl($x_pdl);
    my $w = PDL::ML::NDArray->from_pdl($w_pdl, requires_grad => 1);
    my $b = PDL::ML::NDArray->from_pdl($b_pdl, requires_grad => 1);

    my $loss = ($x->matmul($w) + $b)->relu->sum;
    ok($loss->requires_grad, 'output inherits requires_grad');
    ok($loss->backward, 'backward() succeeded');

    my $dw = $w->grad->to_pdl;
    my $db = $b->grad->to_pdl;
    is_deeply([ $dw->dims ], [ 2, 2 ], 'dW shape matches W');
    is_deeply([ $db->dims ], [ 2 ],    'db shape matches b (unbroadcasted)');

    # Central finite-difference check on W
    my $eps = 1e-6;
    for my $i (0 .. 1) {
        for my $j (0 .. 1) {
            my $wp = $w_pdl->copy; $wp->set($i, $j, $wp->at($i, $j) + $eps);
            my $wm = $w_pdl->copy; $wm->set($i, $j, $wm->at($i, $j) - $eps);
            my $lp = ($x->matmul(PDL::ML::NDArray->from_pdl($wp)) + $b)->relu->sum->to_pdl->sclr;
            my $lm = ($x->matmul(PDL::ML::NDArray->from_pdl($wm)) + $b)->relu->sum->to_pdl->sclr;
            my $num = ($lp - $lm) / (2 * $eps);
            ok(abs($dw->at($i, $j) - $num) < 1e-4, sprintf('dW(%d,%d) analytical=%.5f numerical=%.5f', $i, $j, $dw->at($i, $j), $num));
        }
    }

    # detach stops gradient propagation; zero_grad clears grad
    my $d = $w->detach;
    ok(!$d->requires_grad, 'detach clears requires_grad');
    eval { $d->backward };
    like($@, qr/requires_grad == 0/, 'backward() on non-grad tensor croaks');
    $w->zero_grad;
    ok(!defined $w->grad, 'zero_grad clears grad');
};

subtest 'Device routing and pluggable backend registry' => sub {
    my @b = PDL::ML::NDArray->backends;
    ok((grep { $_ eq 'cpu' } @b), 'cpu backend is always available');
    is(PDL::ML::NDArray->backend('cpu'), 'PDL::ML::NDArray::Backend::CPU', 'cpu backend resolves');

    my $t = PDL::ML::NDArray->from_pdl(float([ 1, 2 ]));
    is($t->to('cpu'), $t, 'to(same device) is a no-op');

    eval { PDL::ML::NDArray->backend('unknown_gpu') };
    like($@, qr/Unknown tensor backend/, 'unknown backend croaks');

    eval { PDL::ML::NDArray->from_pdl(float([1]), device => 'tpu:99') };
    like($@, qr/Unsupported device/, 'unsupported device croaks');

    ok(PDL::ML::NDArray->register_backend('mock_gpu', 'PDL::ML::NDArray::Backend::CPU'), 'register_backend succeeds');
    my $tm = PDL::ML::NDArray->from_pdl(float([ 1, 2 ]), device => 'cpu', backend => 'mock_gpu');
    is($tm->backend_name, 'cpu', 'custom registered backend invoked');
};

done_testing();
