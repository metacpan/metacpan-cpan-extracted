#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use PDL::LiteF;

PDL::srandom(42) if PDL->can('srandom');

use PDL::ML::Quantize::Calibrator;
use PDL::ML::Quantize::AWQ qw(search_awq_scales quantize_awq_int4 dequantize_awq_int4);
use PDL::ML::Quantize::NVFP4 qw(quantize_nvfp4 dequantize_nvfp4);

subtest 'Streaming O(1) Calibrator (1D, 2D, 3D, reset, errors)' => sub {
    my $cal = PDL::ML::Quantize::Calibrator->new;
    $cal->observe('layer0.q_proj', float([[1, -3, 2, 0], [3, -1, 0, 4]]));
    $cal->observe('layer0.q_proj', float([[2, -5, 2, 2], [2, -3, 4, 2]]));

    is($cal->amax('layer0.q_proj'), 5, 'tracks global amax across batches');
    my $mean = $cal->channel_mean_abs('layer0.q_proj');
    is($mean->nelem, 4, 'per-channel mean(|x|) has C=4 elements');
    ok(abs($mean->at(1) - 3.0) < 1e-5, 'channel 1 streaming mean(|x|) == 3.0');

    # 1D and 3D observations
    $cal->observe('vec1d', float([-2, 4, -6]));
    is($cal->amax('vec1d'), 6, '1D amax');
    ok(abs($cal->channel_mean_abs('vec1d')->at(2) - 6.0) < 1e-5, '1D channel mean');

    $cal->observe('act3d', ones(float, 4, 3, 2) * 2.5);
    is($cal->amax('act3d'), 2.5, '3D amax');
    ok(abs($cal->channel_mean_abs('act3d')->at(0) - 2.5) < 1e-5, '3D channel mean');

    $cal->reset('layer0.q_proj');
    is_deeply([ $cal->layers ], [ 'act3d', 'vec1d' ], 'single-layer reset removes only target');
    $cal->reset;
    is_deeply([ $cal->layers ], [], 'full reset clears all layers');

    eval { $cal->amax('missing') };
    like($@, qr/No observations/, 'missing layer croaks');
    eval { $cal->observe('x', 'not-a-pdl') };
    like($@, qr/PDL ndarray required/, 'non-PDL croaks');
};

subtest 'AWQ scale search, padding, and INT4 quantize/dequantize' => sub {
    my $w   = (grandom(float, 128, 64) * 0.25)->sever;
    my $act = ones(float, 128);
    $act->slice('0:7') .= 10.0;

    my $res = search_awq_scales($w, $act, group_size => 64, n_grid => 10, chunk_rows => 32);
    ok($res->{alpha} >= 0 && $res->{alpha} <= 1, 'found valid AWQ alpha: ' . $res->{alpha});
    is($res->{scales}->nelem, 128, 'AWQ per-channel scales shape matches in_features');

    my $q  = quantize_awq_int4($w, $res->{scales}, group_size => 64);
    is_deeply([ $q->{qweight}->dims ], [ 64, 64 ], 'packed 2xINT4 per byte');
    my $dq = dequantize_awq_int4($q);
    is_deeply([ $dq->dims ], [ 128, 64 ], 'dequantized shape matches original');
    my $rel_err = sqrt((($w - $dq) ** 2)->avg->sclr) / sqrt(($w ** 2)->avg->sclr);
    ok($rel_err < 0.15, sprintf('AWQ INT4 relative RMSE %.4f < 0.15', $rel_err));

    # Non-divisible in_features (100 with group_size 64 -> exercises pad/unpad) + undef scales
    my $wp  = (grandom(float, 100, 16) * 0.5)->sever;
    my $qp  = quantize_awq_int4($wp, undef, group_size => 64);
    my $dqp = dequantize_awq_int4($qp);
    is_deeply([ $dqp->dims ], [ 100, 16 ], 'padded AWQ round-trip restores (100, 16)');

    eval { quantize_awq_int4($wp, undef, group_size => 63) };
    like($@, qr/even positive group_size/, 'odd group_size croaks');
};

subtest 'Blackwell NVFP4 E2M1 quantize/dequantize, padding, zeros, and codebook' => sub {
    my $w  = (grandom(float, 256, 128) * 1.5)->sever;
    my $q  = quantize_nvfp4($w);
    is($q->{data}->nelem, (256 * 128) / 2, 'packed 2xFP4 per byte');
    is($q->{block_scales}->nelem, (256 * 128) / 16, 'block-16 micro-scales');
    my $dq = dequantize_nvfp4($q);
    is_deeply([ $dq->dims ], [ 256, 128 ], 'dequantized shape matches original');
    my $rel_err = sqrt((($w - $dq) ** 2)->avg->sclr) / sqrt(($w ** 2)->avg->sclr);
    ok($rel_err < 0.12, sprintf('NVFP4 relative RMSE %.4f < 0.12', $rel_err));

    # Non-multiple-of-16 3D shape (exercises pad + unpad + reshape)
    my $t3  = (grandom(float, 3, 7, 2) * 2.0)->sever;
    my $dq3 = dequantize_nvfp4(quantize_nvfp4($t3));
    is_deeply([ $dq3->dims ], [ 3, 7, 2 ], 'non-multiple-of-16 3D shape preserved');

    # All-zeros tensor
    my $z   = zeroes(float, 32);
    my $dqz = dequantize_nvfp4(quantize_nvfp4($z));
    is($dqz->abs->max->sclr, 0, 'all-zeros tensor round-trips cleanly to 0');

    # Exact E2M1 codebook values (both signs)
    my $cb   = float([-6, -4, -3, -2, -1.5, -1, -0.5, 0, 0.5, 1, 1.5, 2, 3, 4, 6, 0]);
    my $dqcb = dequantize_nvfp4(quantize_nvfp4($cb));
    ok(abs(($cb - $dqcb)->abs->max->sclr) < 1e-4, 'exact E2M1 codebook values (pos & neg) round-trip');
};

done_testing();
