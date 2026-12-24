
use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::ML::Engine::LibTorch;
use PDL::ML::Engine::LibTorch::Tensor;
use PDL::ML::Engine::LibTorch::AdamW;
use PDL::ML::Engine::LibTorch::LoRA;

my $T = 'PDL::ML::Engine::LibTorch::Tensor';

subtest 'from_pdl, to_pdl, constructors, and data_ptr' => sub {
    for my $case (
        [ 'float',    float([ 1.5, -2.25, 3.0 ]) ],
        [ 'double',   double([ 1.25, -2.5, 3.75 ]) ],
        [ 'long',     long([ -10, 0, 42 ]) ],
        [ 'longlong', longlong([ -10000000000, 0, 10000000000 ]) ],
    ) {
        my ($name, $p) = @$case;
        my $t = $T->from_pdl($p);
        is($t->dtype, $name, "dtype $name preserved");
        is_deeply([ $t->shape ], [ $p->dims ], "shape $name preserved");
        is($t->device, 'cpu', "device is cpu for $name");
        ok($t->data_ptr > 0, "data_ptr non-zero for $name");
        ok(all($t->to_pdl == $p), "from_pdl -> to_pdl exact for $name");
    }

    my $z = $T->zeros([ 3, 2 ]);
    is_deeply([ $z->shape ], [ 3, 2 ], 'zeros shape matches PDL dims');
    ok(all($z->to_pdl == zeroes(float, 3, 2)), 'zeros values');

    my $o = $T->ones([ 2, 3 ], dtype => 'double');
    is($o->dtype, 'double', 'ones dtype');
    ok(all($o->to_pdl == ones(double, 2, 3)), 'ones values');

    eval { $T->from_pdl([ 1, 2, 3 ]) };
    like($@, qr/PDL ndarray/, 'from_pdl croaks on non-PDL');

    eval { $T->zeros([ 2 ], dtype => 'bogus') };
    like($@, qr/Unsupported dtype/, 'unknown dtype croaks');
};

subtest 'Ops, activations, softmax, layer_norm, and losses' => sub {
    my $a = $T->from_pdl(float([ 1, 2, 3, 4 ]));
    my $b = $T->from_pdl(float([ 10, 20, 30, 40 ]));

    ok(all(($a + $b)->to_pdl == float([ 11, 22, 33, 44 ])), 'add');
    ok(all(($b - $a)->to_pdl == float([ 9, 18, 27, 36 ])), 'sub');
    ok(all(($a * 2)->to_pdl == float([ 2, 4, 6, 8 ])), 'scalar mul');
    ok(all((10 - $a)->to_pdl == float([ 9, 8, 7, 6 ])), 'reversed scalar sub');
    ok(all((-$a)->to_pdl == float([ -1, -2, -3, -4 ])), 'unary neg');
    ok(all(($b / $a)->to_pdl == float([ 10, 10, 10, 10 ])), 'div');
    is($a->argmax, 3, 'argmax == 3');
    ok(abs($a->mean->to_pdl->sclr - 2.5) < 1e-6, 'mean == 2.5');

    my $m1 = float([ [ 1, 2 ], [ 3, 4 ], [ 5, 6 ] ]);
    my $m2 = float([ [ 1, 0, -1 ], [ 0, 2, 1 ] ]);
    my $mm = $T->from_pdl($m1)->matmul($T->from_pdl($m2));
    ok(all(abs($mm->to_pdl - ($m1 x $m2)) < 1e-5), '2D matmul matches PDL x');

    my $tr = $T->from_pdl($m1)->transpose;
    ok(all($tr->to_pdl == $m1->transpose), '2D transpose matches PDL transpose');

    my $rs = $T->from_pdl($m1)->reshape(6);
    is_deeply([ $rs->shape ], [ 6 ], 'reshape to 1-D');

    my $v = $T->from_pdl(float([ -2.0, 0.0, 2.0 ]));
    ok(all($v->relu->to_pdl == float([ 0.0, 0.0, 2.0 ])), 'relu');
    ok(abs($v->sigmoid->to_pdl->at(1) - 0.5) < 1e-6, 'sigmoid(0) == 0.5');
    ok($v->gelu->to_pdl->at(2) > 1.9, 'gelu(2) > 1.9');
    ok($v->silu->to_pdl->at(2) > 1.7, 'silu(2) > 1.7');

    my $sm = $T->from_pdl(float([ 100.0, 101.0, 102.0 ]))->softmax(0)->to_pdl;
    ok(abs($sm->sum->sclr - 1.0) < 1e-5, 'softmax sums to 1');
    ok($sm->at(2) > $sm->at(1) && $sm->at(1) > $sm->at(0), 'softmax monotonic');

    my $ln = $T->from_pdl(float([ 1.0, 2.0, 3.0, 4.0 ]))->layer_norm->to_pdl;
    ok(abs($ln->avg->sclr) < 1e-5, 'layer_norm mean near 0');

    my $logits  = $T->from_pdl(float([ [ 2.0, 0.5, -1.0 ], [ -1.0, 0.5, 2.0 ] ]));
    my $targets = $T->from_pdl(longlong([ 0, 2 ]));
    my $ce      = $logits->cross_entropy($targets)->to_pdl->sclr;
    ok($ce > 0 && $ce < 0.5, "cross_entropy on confident logits is small ($ce)");
};

subtest 'C++ torch::autograd verified against finite differences' => sub {
    my $x_pdl = double([ [ 1.0, -0.5 ], [ 0.25, 2.0 ] ]);
    my $w_pdl = double([ [ 0.5, -0.25 ], [ 1.0, 0.75 ] ]);
    my $b_pdl = double([ 0.1, -0.2 ]);

    my $x = $T->from_pdl($x_pdl);
    my $w = $T->from_pdl($w_pdl, requires_grad => 1);
    my $b = $T->from_pdl($b_pdl, requires_grad => 1);

    my $y = ($x->matmul($w) + $b)->relu->sum;
    ok($y->requires_grad, 'output tracks autograd');
    $y->backward;

    my $dw = $w->grad->to_pdl;
    my $db = $b->grad->to_pdl;
    is_deeply([ $dw->dims ], [ $w_pdl->dims ], 'dW shape matches W');
    is_deeply([ $db->dims ], [ $b_pdl->dims ], 'db shape matches b');

    my $eps = 1e-6;
    for my $i (0 .. 1) {
        for my $j (0 .. 1) {
            my $wp = $w_pdl->copy; $wp->set($i, $j, $wp->at($i, $j) + $eps);
            my $wm = $w_pdl->copy; $wm->set($i, $j, $wm->at($i, $j) - $eps);
            my $fp = ($T->from_pdl($x_pdl)->matmul($T->from_pdl($wp)) + $T->from_pdl($b_pdl))->relu->sum->to_pdl->sclr;
            my $fm = ($T->from_pdl($x_pdl)->matmul($T->from_pdl($wm)) + $T->from_pdl($b_pdl))->relu->sum->to_pdl->sclr;
            my $num = ($fp - $fm) / (2 * $eps);
            my $ana = $dw->at($i, $j);
            ok(abs($ana - $num) < 1e-5,
                sprintf('dW(%d,%d) analytical=%.5f numerical=%.5f', $i, $j, $ana, $num));
        }
    }

    my $det = $w->detach;
    ok(!$det->requires_grad, 'detach clears requires_grad');
};

subtest 'AdamW + LoRA fine-tuning converges with frozen base weights' => sub {
    PDL::ML::Engine::LibTorch::manual_seed(42);

    # Base frozen linear layer: in=4, out=3 (PDL dims: 3, 4)
    my $w_base = float([
        [  0.5, -0.2,  0.1 ],
        [ -0.3,  0.4,  0.2 ],
        [  0.1,  0.3, -0.5 ],
        [  0.2, -0.1,  0.4 ],
    ]);
    # True target weight = w_base + rank-2 perturbation
    my $delta_true = float([
        [  0.6, -0.4,  0.2 ],
        [ -0.3,  0.2, -0.1 ],
        [  0.9, -0.6,  0.3 ],
        [ -0.6,  0.4, -0.2 ],
    ]);
    my $w_true = $w_base + $delta_true;

    my $x_pdl = $T->randn([ 4, 16 ])->to_pdl;
    my $y_pdl = $x_pdl x $w_true;

    my $x = $T->from_pdl($x_pdl);
    my $y = $T->from_pdl($y_pdl);

    my $lora = PDL::ML::Engine::LibTorch::LoRA->new(
        weight => $w_base,
        rank   => 2,
        alpha  => 4.0,
    );
    my $opt = PDL::ML::Engine::LibTorch::AdamW->new(
        params       => $lora->parameters,
        lr           => 0.05,
        weight_decay => 0.0,
    );

    my $first_loss = $lora->forward($x)->mse_loss($y)->to_pdl->sclr;
    my $last_loss  = $first_loss;
    for my $step (1 .. 60) {
        $opt->zero_grad;
        my $pred = $lora->forward($x);
        my $loss = $pred->mse_loss($y);
        $last_loss = $loss->to_pdl->sclr;
        $loss->backward;
        $opt->step;
    }

    ok($last_loss < $first_loss * 0.05,
        sprintf('LoRA + AdamW MSE dropped: %.6f -> %.6f', $first_loss, $last_loss));
    ok(!defined $lora->weight->grad, 'frozen base weight has no grad');
    ok(all(abs($lora->weight->to_pdl - $w_base) < 1e-6), 'frozen base weight unchanged');

    my $merged_out  = $x->matmul($lora->merge)->to_pdl;
    my $forward_out = $lora->forward($x)->to_pdl;
    ok(all(abs($merged_out - $forward_out) < 1e-5), 'LoRA merge() matches forward()');

    my $sd = $lora->state_dict;
    is_deeply([ $sd->{lora_A}->dims ], [ 2, 4 ], 'state_dict lora_A shape');
    is_deeply([ $sd->{lora_B}->dims ], [ 3, 2 ], 'state_dict lora_B shape');

    eval { PDL::ML::Engine::LibTorch::AdamW->new(params => []) };
    like($@, qr/params/, 'AdamW croaks on empty params');

    eval { PDL::ML::Engine::LibTorch::LoRA->new(weight => float([1, 2, 3]), rank => 2) };
    like($@, qr/2-D/, 'LoRA croaks on 1-D weight');
};

subtest 'native to_dtype conversion' => sub {
    my $x = $T->from_pdl(float([ 1.5, -2.0, 0.0, 3.25 ]), requires_grad => 1);

    my $f16 = $x->to_dtype('f16');
    is($f16->dtype, 'f16', 'to_dtype f16 reports dtype f16');
    is($f16->requires_grad, 1, 'to_dtype f16 preserves leaf requires_grad');
    my @f16_bits = unpack('v*', ${ $f16->to_pdl->make_physical->get_dataref });
    is($f16_bits[0], 0x3e00, 'f16 bit pattern for 1.5 is 0x3e00');
    is($f16_bits[1], 0xc000, 'f16 bit pattern for -2.0 is 0xc000');
    ok(all(abs($f16->to_dtype('f32')->to_pdl - float([ 1.5, -2.0, 0.0, 3.25 ])) < 1e-3),
        'f32 -> f16 -> f32 round-trip preserves values');

    my $bf16 = $x->to_dtype('bf16');
    is($bf16->dtype, 'bf16', 'to_dtype bf16 reports dtype bf16');
    is($bf16->requires_grad, 1, 'to_dtype bf16 preserves leaf requires_grad');
    my @bf16_bits = unpack('v*', ${ $bf16->to_pdl->make_physical->get_dataref });
    is($bf16_bits[0], 0x3fc0, 'bf16 bit pattern for 1.5 is 0x3fc0');
    is($bf16_bits[1], 0xc000, 'bf16 bit pattern for -2.0 is 0xc000');
    ok(all(abs($bf16->to_dtype('f32')->to_pdl - float([ 1.5, -2.0, 0.0, 3.25 ])) < 1e-2),
        'f32 -> bf16 -> f32 round-trip preserves values');

    my $i32 = $x->to_dtype('i32');
    is($i32->dtype, 'long', 'to_dtype i32 reports dtype long');
    is($i32->requires_grad, 0, 'to_dtype i32 clears requires_grad');

    my $b = $x->to_dtype('bool');
    is($b->dtype, 'bool', 'to_dtype bool reports dtype bool');
    is($b->requires_grad, 0, 'to_dtype bool clears requires_grad');

    eval { $x->to_dtype('bogus_dtype') };
    like($@, qr/Unsupported dtype/, 'to_dtype croaks on unknown dtype');
};

done_testing();
