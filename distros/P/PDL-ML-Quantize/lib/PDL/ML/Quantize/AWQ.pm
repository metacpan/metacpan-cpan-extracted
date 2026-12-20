package PDL::ML::Quantize::AWQ;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter 'import';
use PDL::LiteF;

our $VERSION = '0.015';

our @EXPORT_OK = qw(
    search_awq_scales
    quantize_awq_int4
    dequantize_awq_int4
);

=head1 NAME

PDL::ML::Quantize::AWQ - Vectorized Activation-Aware Weight Quantization (AWQ) in PDL

=head1 DESCRIPTION

Implements chunked, fully vectorized AWQ scale search and symmetric
group-wise INT4 weight quantization/dequantization over C<PDL> ndarrays.

=cut

sub _fake_quant_group_int4 {
    my ($w, $group_size) = @_;
    my ($in_f, $out_f) = $w->dims;
    my $n_groups = int(($in_f + $group_size - 1) / $group_size);
    my $pad      = $n_groups * $group_size - $in_f;
    my $wp       = $pad > 0 ? $w->append(zeroes(float, $pad, $out_f)) : $w;
    my $g        = $wp->reshape($group_size, $n_groups, $out_f);
    my $amax     = abs($g)->maximum->dummy(0, 1);
    my $scale    = ($amax / 7.0)->clip(1e-8, undef);
    my $q        = ($g / $scale)->rint->clip(-8, 7);
    my $dq       = ($q * $scale)->reshape($n_groups * $group_size, $out_f);
    return $pad > 0 ? $dq->slice([0, $in_f - 1], ':')->sever : $dq;
}

# Search optimal alpha in [0, 1] for s = (act_mean ^ alpha) minimizing
# || W * X - Q(W * diag(s)) * diag(s)^-1 * X ||_2^2 in chunked float32.
sub search_awq_scales {
    my ($w, $act_mean, %opts) = @_;
    croak '2D weight ndarray (in_features, out_features) required' unless $w->ndims == 2;
    my $group_size = $opts{group_size} // 128;
    my $n_grid     = $opts{n_grid}     // 20;
    my $chunk_rows = $opts{chunk_rows} // 1024;

    my $wf = $w->float;
    my $am = $act_mean->float->clip(1e-6, undef);
    my ($in_f, $out_f) = $wf->dims;

    my $best_alpha = 0.0;
    my $best_err   = 1e38;
    my $best_scale = ones(float, $in_f);

    for my $step (0 .. $n_grid) {
        my $alpha = $step / $n_grid;
        my $s     = ($am ** $alpha);
        my $s_norm = $s / sqrt($s->max * $s->min)->clip(1e-6, undef);
        my $inv_s  = 1.0 / $s_norm;

        my $total_err = 0.0;
        for (my $r = 0; $r < $out_f; $r += $chunk_rows) {
            my $end = $r + $chunk_rows - 1;
            $end = $out_f - 1 if $end >= $out_f;
            my $wc  = $wf->slice(':', [$r, $end]);
            my $ws  = $wc * $s_norm;
            my $dq  = _fake_quant_group_int4($ws, $group_size) * $inv_s;
            my $diff = ($wc - $dq) * $am;
            $total_err += ($diff * $diff)->sum->sclr;
        }
        if ($total_err < $best_err) {
            $best_err   = $total_err;
            $best_alpha = $alpha;
            $best_scale = $s_norm->sever;
        }
    }

    return {
        alpha  => $best_alpha,
        scales => $best_scale,
        mse    => $best_err,
    };
}

# Quantizes (in_features, out_features) float32 weights into packed INT4 + FP32 group scales
sub quantize_awq_int4 {
    my ($w, $awq_scales, %opts) = @_;
    my $group_size = $opts{group_size} // 128;
    croak 'even positive group_size required for INT4 packing'
        unless $group_size > 0 && ($group_size % 2) == 0;
    my $wf = $w->float;
    $wf = $wf * $awq_scales->float if defined $awq_scales;

    my ($in_f, $out_f) = $wf->dims;
    my $n_groups = int(($in_f + $group_size - 1) / $group_size);
    my $pad      = $n_groups * $group_size - $in_f;
    my $wp       = $pad > 0 ? $wf->append(zeroes(float, $pad, $out_f)) : $wf;
    my $g        = $wp->reshape($group_size, $n_groups, $out_f);

    my $amax   = abs($g)->maximum; # (n_groups, out_f)
    my $scales = ($amax / 7.0)->clip(1e-8, undef);
    my $u4     = (($g / $scales->dummy(0, 1))->rint->clip(-8, 7) + 8)->byte->reshape($n_groups * $group_size, $out_f);

    # Pack 2 x 4-bit values per byte along dim 0
    my $lo     = $u4->slice('0:-1:2,:');
    my $hi     = $u4->slice('1:-1:2,:');
    my $packed = ($lo | ($hi << 4))->sever;

    return {
        qweight     => $packed,
        scales      => $scales->sever,
        awq_scales  => defined $awq_scales ? $awq_scales->float->sever : ones(float, $in_f),
        group_size  => $group_size,
        in_features => $in_f,
        out_features => $out_f,
    };
}

sub dequantize_awq_int4 {
    my ($qobj) = @_;
    my $packed = $qobj->{qweight};
    my $scales = $qobj->{scales};
    my $awq_s  = $qobj->{awq_scales};
    my $gs     = $qobj->{group_size};
    my $in_f   = $qobj->{in_features};
    my $out_f  = $qobj->{out_features};
    my $n_g    = $scales->dim(0);

    my $lo = ($packed & 0x0F)->float - 8.0;
    my $hi = (($packed >> 4) & 0x0F)->float - 8.0;
    my $unpacked = PDL::cat($lo, $hi)->mv(2, 0)->reshape($n_g * $gs, $out_f);
    my $g = $unpacked->reshape($gs, $n_g, $out_f) * $scales->dummy(0, 1);
    my $w = $g->reshape($n_g * $gs, $out_f);
    $w = $w->slice([0, $in_f - 1], ':')->sever if $n_g * $gs > $in_f;
    $w = $w / $awq_s if defined $awq_s;
    return $w->sever;
}

1;
