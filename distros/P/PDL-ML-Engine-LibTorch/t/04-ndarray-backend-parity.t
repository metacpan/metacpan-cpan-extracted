use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::ML::NDArray::Backend::LibTorch;

my $B = 'PDL::ML::NDArray::Backend::LibTorch';

sub _close {
    my ($got, $exp, $tol, $label) = @_;
    $tol //= 1e-5;
    my $diff = abs($got - $exp)->max->sclr;
    ok($diff <= $tol, "$label (max diff=$diff <= $tol)");
}

subtest 'from_pdl forces requires_grad => 0 and shape returns flat list' => sub {
    my $p = float([[1, 2, 3], [4, 5, 6]]);
    my $h = $B->from_pdl($p, device => 'cpu', requires_grad => 1);
    is($h->requires_grad, 0, 'from_pdl forces requires_grad to 0');
    my @s = $B->shape($h);
    is_deeply(\@s, [3, 2], 'shape returns flat list in PDL order');
};

subtest 'ones_like for N-D and 0-D scalar across dtypes' => sub {
    my $h = $B->from_pdl(double([[1, 2], [3, 4]]));
    my $o = $B->ones_like($h);
    is_deeply([ $B->shape($o) ], [2, 2], '2-D ones_like shape');
    is($B->dtype($o), 'double', '2-D ones_like dtype preserved');
    _close($B->to_pdl($o), double([[1, 1], [1, 1]]), 1e-12, '2-D ones_like values');

    my ($s) = $B->reduce('sum', $h);
    is_deeply([ $B->shape($s) ], [], 'sum produces 0-D scalar');
    my $os = $B->ones_like($s);
    is_deeply([ $B->shape($os) ], [], '0-D ones_like shape is empty');
    is($B->dtype($os), 'double', '0-D ones_like dtype preserved');
    _close($B->to_pdl($os), double(1.0), 1e-12, '0-D ones_like value');

    my $hf16 = $B->from_pdl(float([1, 2]))->to_dtype('f16');
    my ($sf16) = $B->reduce('sum', $hf16);
    my $osf16 = $B->ones_like($sf16);
    is($B->dtype($osf16), 'f16', '0-D f16 ones_like preserves f16 dtype');
    _close($osf16->to_dtype('float')->to_pdl, float(1.0), 1e-3, '0-D f16 ones_like value');
};

subtest 'binop forward and backward with broadcasting' => sub {
    my $ap = float([[1, 2, 3], [4, 5, 6]]);
    my $bp = float([10, 20, 30]);
    my $gp = float([[0.5, -1.0, 2.0], [1.5, 0.25, -0.5]]);

    my $a = $B->from_pdl($ap);
    my $b = $B->from_pdl($bp);
    my $g = $B->from_pdl($gp);

    for my $case (
        ['add', $ap + $bp, $gp, $gp->mv(1, 0)->sumover],
        ['sub', $ap - $bp, $gp, (-$gp)->mv(1, 0)->sumover],
        ['mul', $ap * $bp, $gp * $bp, ($gp * $ap)->mv(1, 0)->sumover],
        ['div', $ap / $bp, $gp / $bp, (-$gp * $ap / ($bp * $bp))->mv(1, 0)->sumover],
    ) {
        my ($op, $exp_out, $exp_ga, $exp_gb) = @$case;
        my ($out, $bwd) = $B->binop($op, $a, $b);
        _close($B->to_pdl($out), $exp_out, 1e-5, "binop $op forward");
        my ($ga, $gb) = $bwd->($g);
        is_deeply([ $B->shape($ga) ], [3, 2], "binop $op ga shape");
        is_deeply([ $B->shape($gb) ], [3], "binop $op gb unbroadcast shape");
        _close($B->to_pdl($ga), $exp_ga, 1e-5, "binop $op ga");
        _close($B->to_pdl($gb), $exp_gb, 1e-5, "binop $op gb");
    }

    ok(!eval { $B->binop('pow', $a, $b); 1 }, 'binop croaks on unsupported op');
};

subtest 'unary forward and backward' => sub {
    my $xp = float([-1.5, -0.25, 0.5, 2.0]);
    my $gp = float([0.3, -0.7, 1.2, 0.4]);
    my $x  = $B->from_pdl($xp);
    my $g  = $B->from_pdl($gp);

    my ($neg_o, $neg_b) = $B->unary('neg', $x);
    _close($B->to_pdl($neg_o), -$xp, 1e-6, 'neg forward');
    _close($B->to_pdl(($neg_b->($g))[0]), -$gp, 1e-6, 'neg backward');

    my ($relu_o, $relu_b) = $B->unary('relu', $x);
    _close($B->to_pdl($relu_o), $xp * ($xp > 0), 1e-6, 'relu forward');
    _close($B->to_pdl(($relu_b->($g))[0]), $gp * ($xp > 0), 1e-6, 'relu backward');

    my $sig_ref = 1.0 / (1.0 + exp(-$xp));
    my ($sig_o, $sig_b) = $B->unary('sigmoid', $x);
    _close($B->to_pdl($sig_o), $sig_ref, 1e-6, 'sigmoid forward');
    _close($B->to_pdl(($sig_b->($g))[0]), $gp * $sig_ref * (1.0 - $sig_ref), 1e-6, 'sigmoid backward');

    my ($silu_o, $silu_b) = $B->unary('silu', $x);
    _close($B->to_pdl($silu_o), $xp * $sig_ref, 1e-6, 'silu forward');
    my $dsilu = $sig_ref * (1.0 + $xp * (1.0 - $sig_ref));
    _close($B->to_pdl(($silu_b->($g))[0]), $gp * $dsilu, 1e-5, 'silu backward');

    my ($gelu_o, $gelu_b) = $B->unary('gelu', $x);
    ok(!defined $gelu_b, 'gelu backward is undef');
    is_deeply([ $B->shape($gelu_o) ], [4], 'gelu preserves shape');

    ok(!eval { $B->unary('tanh', $x); 1 }, 'unary croaks on unsupported op');
};

subtest 'matmul, transpose, reshape forward and backward' => sub {
    my $ap = float([[1, 2, 3], [4, 5, 6]]);
    my $bp = float([[7, 8], [9, 10], [11, 12]]);
    my $gp = float([[0.5, -1.0], [2.0, 0.25]]);

    my $a = $B->from_pdl($ap);
    my $b = $B->from_pdl($bp);
    my $g = $B->from_pdl($gp);

    my ($mm_o, $mm_b) = $B->matmul($a, $b);
    _close($B->to_pdl($mm_o), ($ap x $bp), 1e-4, 'matmul forward');
    my ($ga, $gb) = $mm_b->($g);
    _close($B->to_pdl($ga), ($gp x $bp->transpose), 1e-4, 'matmul ga');
    _close($B->to_pdl($gb), ($ap->transpose x $gp), 1e-4, 'matmul gb');

    my ($tr_o, $tr_b) = $B->transpose($a);
    _close($B->to_pdl($tr_o), $ap->transpose, 1e-6, 'transpose forward');
    my ($tr_g) = $tr_b->($tr_o);
    _close($B->to_pdl($tr_g), $ap, 1e-6, 'transpose backward');

    my ($rs_o, $rs_b) = $B->reshape($a, [2, 3]);
    is_deeply([ $B->shape($rs_o) ], [2, 3], 'reshape forward shape');
    my ($rs_g) = $rs_b->($rs_o);
    is_deeply([ $B->shape($rs_g) ], [3, 2], 'reshape backward shape');
    _close($B->to_pdl($rs_g), $ap, 1e-6, 'reshape backward values');
};

subtest 'reduce, argmax, softmax, layer_norm' => sub {
    my $ap = float([[1, 5, 2], [4, 3, 6]]);
    my $a  = $B->from_pdl($ap);

    my ($sum_o, $sum_b) = $B->reduce('sum', $a);
    _close($B->to_pdl($sum_o), $ap->sum, 1e-5, 'reduce sum forward');
    my ($sum_g) = $sum_b->($B->from_pdl(float(2.5)));
    _close($B->to_pdl($sum_g), PDL->ones(PDL::float(), 3, 2) * 2.5, 1e-5, 'reduce sum backward');

    my ($mean_o, $mean_b) = $B->reduce('mean', $a);
    _close($B->to_pdl($mean_o), $ap->avg, 1e-5, 'reduce mean forward');
    my ($mean_g) = $mean_b->($B->from_pdl(float(6.0)));
    _close($B->to_pdl($mean_g), PDL->ones(PDL::float(), 3, 2), 1e-5, 'reduce mean backward');

    my ($max_o, $max_b) = $B->reduce('max', $a);
    _close($B->to_pdl($max_o), $ap->max, 1e-5, 'reduce max forward');
    ok(!defined $max_b, 'reduce max backward is undef');

    my ($min_o, $min_b) = $B->reduce('min', $a);
    _close($B->to_pdl($min_o), $ap->min, 1e-5, 'reduce min forward');
    ok(!defined $min_b, 'reduce min backward is undef');

    is($B->argmax($a), $ap->flat->maximum_ind->sclr, 'argmax matches flat PDL');
    my ($at) = $B->transpose($a);
    is($B->argmax($at), $ap->transpose->flat->maximum_ind->sclr, 'argmax on transposed tensor matches flat PDL');

    for my $dim (0, 1, -1) {
        my $d = $dim < 0 ? 2 + $dim : $dim;
        my $moved = ($d == 0) ? $ap : $ap->mv($d, 0);
        my $ex = exp($moved - $moved->maximum->dummy(0, 1));
        my $sm = $ex / $ex->sumover->dummy(0, 1);
        my $ref = ($d == 0) ? $sm : $sm->mv(0, $d);
        my ($sm_o, $sm_b) = $B->softmax($a, $dim);
        ok(!defined $sm_b, "softmax dim=$dim backward is undef");
        _close($B->to_pdl($sm_o), $ref, 1e-5, "softmax dim=$dim forward");
    }

    my $eps = 1e-5;
    my $mean = $ap->average->dummy(0, 1);
    my $diff = $ap - $mean;
    my $var  = ($diff * $diff)->average->dummy(0, 1);
    my $ln_ref = $diff / sqrt($var + $eps);
    my ($ln_o, $ln_b) = $B->layer_norm($a, $eps);
    ok(!defined $ln_b, 'layer_norm backward is undef');
    _close($B->to_pdl($ln_o), $ln_ref, 1e-5, 'layer_norm forward');
};

done_testing;
