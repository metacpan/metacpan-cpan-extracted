package PDL::ML::Profile;

use 5.010;
use strict;
use warnings;
use Carp qw(croak);
use Exporter 'import';

our $VERSION = '0.005';

our @EXPORT_OK = qw(
    profile_linear
    profile_conv2d
    profile_attention
    profile_transformer_block
    profile_onnx
    profile_safetensors
    profile_gguf
    format_summary
);

my %DTYPE_BYTES = (
    FP32 => 4, F32 => 4, FLOAT => 4, float32 => 4,
    FP16 => 2, F16 => 2, BF16  => 2, float16 => 2, bfloat16 => 2,
    INT8 => 1, I8  => 1, FP8   => 1, uint8   => 1, int8     => 1,
    INT4 => 0.5, FP4 => 0.5, Q4_0 => 0.5, Q4_K => 0.5,
);

sub _bytes_per_elem {
    my ($dtype) = @_;
    return $DTYPE_BYTES{ $dtype // 'FP32' } // 4;
}

sub profile_linear {
    my (%opts) = @_;
    my $batch   = $opts{batch}       // 1;
    my $seq_len = $opts{seq_len}     // 1;
    my $in_f    = $opts{in_features}  or croak 'in_features is required';
    my $out_f   = $opts{out_features} or croak 'out_features is required';
    my $bias    = exists $opts{bias} ? ($opts{bias} ? 1 : 0) : 1;
    my $bpe     = _bytes_per_elem($opts{dtype});

    my $macs   = $batch * $seq_len * $in_f * $out_f;
    my $flops  = 2 * $macs + ($bias ? $batch * $seq_len * $out_f : 0);
    my $params = $in_f * $out_f + ($bias ? $out_f : 0);

    return {
        op     => 'Linear',
        macs   => $macs,
        flops  => $flops,
        params => $params,
        bytes  => int($params * $bpe),
    };
}

sub profile_conv2d {
    my (%opts) = @_;
    my $batch   = $opts{batch}        // 1;
    my $in_c    = $opts{in_channels}  or croak 'in_channels is required';
    my $out_c   = $opts{out_channels} or croak 'out_channels is required';
    my $out_h   = $opts{out_height}   or croak 'out_height is required';
    my $out_w   = $opts{out_width}    or croak 'out_width is required';
    my $kh      = $opts{kernel_h}     // $opts{kernel_size} // 3;
    my $kw      = $opts{kernel_w}     // $opts{kernel_size} // 3;
    my $groups  = $opts{groups}       // 1;
    croak 'groups must be positive and divide in_channels'
        unless $groups > 0 && ($in_c % $groups) == 0;
    my $bias    = exists $opts{bias} ? ($opts{bias} ? 1 : 0) : 1;
    my $bpe     = _bytes_per_elem($opts{dtype});

    my $k_ops  = ($in_c / $groups) * $kh * $kw;
    my $macs   = $batch * $out_c * $out_h * $out_w * $k_ops;
    my $flops  = 2 * $macs + ($bias ? $batch * $out_c * $out_h * $out_w : 0);
    my $params = $out_c * $k_ops + ($bias ? $out_c : 0);

    return {
        op     => 'Conv2d',
        macs   => $macs,
        flops  => $flops,
        params => $params,
        bytes  => int($params * $bpe),
    };
}

sub profile_attention {
    my (%opts) = @_;
    my $batch     = $opts{batch}      // 1;
    my $seq_len   = $opts{seq_len}    or croak 'seq_len is required';
    my $num_heads = $opts{num_heads}  or croak 'num_heads is required';
    my $head_dim  = $opts{head_dim}   or croak 'head_dim is required';
    my $kv_heads  = $opts{kv_heads}   // $num_heads;
    my $hidden    = $num_heads * $head_dim;
    my $kv_dim    = $kv_heads * $head_dim;
    my $bpe       = _bytes_per_elem($opts{dtype});

    # Q, K, V, O projections + QK^T + AV
    my $proj_macs = $batch * $seq_len * ($hidden * $hidden + 2 * $hidden * $kv_dim + $hidden * $hidden);
    my $sdpa_macs = 2 * $batch * $num_heads * $seq_len * $seq_len * $head_dim;
    my $macs      = $proj_macs + $sdpa_macs;
    my $params    = 2 * $hidden * $hidden + 2 * $hidden * $kv_dim;

    return {
        op     => 'Attention',
        macs   => $macs,
        flops  => 2 * $macs,
        params => $params,
        bytes  => int($params * $bpe),
    };
}

sub profile_transformer_block {
    my (%opts) = @_;
    my $hidden    = $opts{hidden_size}       or croak 'hidden_size is required';
    my $inter     = $opts{intermediate_size} // ($hidden * 4);
    my $num_heads = $opts{num_heads}         or croak 'num_heads is required';
    if (!defined $opts{head_dim} && ($hidden % $num_heads) != 0) {
        croak 'hidden_size must be divisible by num_heads when head_dim is omitted';
    }
    my $head_dim  = $opts{head_dim}          // int($hidden / $num_heads);
    my $seq_len   = $opts{seq_len}           // 512;
    my $batch     = $opts{batch}             // 1;
    my $gated_mlp = exists $opts{gated_mlp} ? ($opts{gated_mlp} ? 1 : 0) : 1;

    my $attn = profile_attention(
        batch     => $batch,
        seq_len   => $seq_len,
        num_heads => $num_heads,
        head_dim  => $head_dim,
        kv_heads  => $opts{kv_heads} // $num_heads,
        dtype     => $opts{dtype},
    );
    my $up   = profile_linear(batch => $batch, seq_len => $seq_len, in_features => $hidden, out_features => $inter, bias => 0, dtype => $opts{dtype});
    my $down = profile_linear(batch => $batch, seq_len => $seq_len, in_features => $inter,  out_features => $hidden, bias => 0, dtype => $opts{dtype});

    my $mlp_mult = $gated_mlp ? 2 : 1;
    my $macs   = $attn->{macs}   + $mlp_mult * $up->{macs}   + $down->{macs};
    my $flops  = $attn->{flops}  + $mlp_mult * $up->{flops}  + $down->{flops};
    my $params = $attn->{params} + $mlp_mult * $up->{params} + $down->{params};
    my $bytes  = $attn->{bytes}  + $mlp_mult * $up->{bytes}  + $down->{bytes};

    return {
        op     => 'TransformerBlock',
        macs   => $macs,
        flops  => $flops,
        params => $params,
        bytes  => $bytes,
    };
}

sub profile_safetensors {
    my ($path) = @_;
    croak 'path is required' unless defined $path && -f $path;
    require PDL::IO::Safetensors;
    my $st = PDL::IO::Safetensors->new($path);
    my $params = 0;
    my $bytes  = -s $path;
    my @names  = eval { $st->tensor_names } || ();
    for my $n (@names) {
        my $t = eval { $st->tensor($n) };
        $params += $t->nelem if defined $t;
    }
    return {
        op      => 'Safetensors',
        path    => $path,
        tensors => scalar(@names),
        params  => $params,
        bytes   => $bytes,
    };
}

sub profile_gguf {
    my ($path) = @_;
    croak 'path is required' unless defined $path && -f $path;
    require PDL::IO::GGUF;
    my $gguf  = PDL::IO::GGUF->new($path);
    my @names = eval { $gguf->tensor_names } || ();
    return {
        op      => 'GGUF',
        path    => $path,
        tensors => scalar(@names),
        bytes   => -s $path,
    };
}

sub profile_onnx {
    my ($path) = @_;
    croak 'path is required' unless defined $path && -f $path;
    require PDL::IO::ONNX;
    return {
        op    => 'ONNX',
        path  => $path,
        bytes => -s $path,
    };
}

sub format_summary {
    my ($p) = @_;
    croak 'profile hashref required' unless ref($p) eq 'HASH';
    my $op     = $p->{op}     // 'Model';
    my $flops  = $p->{flops}  // 0;
    my $macs   = $p->{macs}   // 0;
    my $params = $p->{params} // 0;
    my $bytes  = $p->{bytes}  // 0;
    return sprintf(
        '%s: %.3f GFLOPs (%.3f GMACs), %.2f M params, %.2f MiB',
        $op, $flops / 1e9, $macs / 1e9, $params / 1e6, $bytes / (1024 * 1024)
    );
}

1;

__END__

=head1 NAME

PDL::ML::Profile - Backend-agnostic MACs/FLOPs, parameter count, and memory profiler for PDL::ML

=head1 SYNOPSIS

    use PDL::ML::Profile qw(
        profile_linear
        profile_transformer_block
        format_summary
    );

    my $lin = profile_linear(
        batch => 1, seq_len => 256,
        in_features => 2048, out_features => 2048,
        bias => 0, dtype => 'FP16',
    );
    print format_summary($lin), "\n";

    my $blk = profile_transformer_block(
        hidden_size => 4096, intermediate_size => 11008,
        num_heads => 32, kv_heads => 8, seq_len => 512, dtype => 'FP16',
    );
    print format_summary($blk), "\n";

=head1 DESCRIPTION

C<PDL::ML::Profile> provides backend-agnostic analytical helpers for estimating
MACs, FLOPs, parameter counts, and weight memory footprints for common neural
network layers (Linear, Conv2d, Attention, Transformer blocks) and optional
model file inspection (Safetensors, GGUF, ONNX).

A command-line interface is installed as C<pdl-ml-profile>.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
