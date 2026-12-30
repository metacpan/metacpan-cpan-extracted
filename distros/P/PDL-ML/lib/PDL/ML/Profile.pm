package PDL::ML::Profile;

use 5.010;
use strict;
use warnings;
use Carp qw(croak);
use Exporter 'import';

our $VERSION = '0.007';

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

=head1 FUNCTIONS

The layer functions, L</profile_linear> to L</profile_transformer_block>,
return a hashref with these keys:

=over 4

=item * C<op>: name of the layer type

=item * C<macs>: multiply-accumulate operations

=item * C<flops>: floating-point operations, two per MAC plus one per bias
addition

=item * C<params>: number of parameters

=item * C<bytes>: size of the parameters

=back

Their C<dtype> option sets the bytes per parameter. The default is C<FP32>.
Names are case-sensitive, and an unknown name counts as 4 bytes:

=over 4

=item * 4 bytes: C<FP32>, C<F32>, C<FLOAT>, C<float32>

=item * 2 bytes: C<FP16>, C<F16>, C<BF16>, C<float16>, C<bfloat16>

=item * 1 byte: C<INT8>, C<I8>, C<FP8>, C<int8>, C<uint8>

=item * half a byte: C<INT4>, C<FP4>, C<Q4_0>, C<Q4_K>

=back

=head2 profile_linear

=for ref

Estimate the cost of a linear (fully connected) layer.

=for usage

    my $p = profile_linear(in_features => 2048, out_features => 2048,
        batch => 1, seq_len => 256, bias => 0, dtype => 'FP16');

C<batch> and C<seq_len> default to 1, and C<bias> to true. C<op> is C<Linear>.
Dies without C<in_features> or C<out_features>.

=head2 profile_conv2d

=for ref

Estimate the cost of a 2-D convolution layer.

=for usage

    my $p = profile_conv2d(in_channels => 3, out_channels => 64,
        out_height => 112, out_width => 112, kernel_size => 7);

C<out_height> and C<out_width> are the size of the output, not the input.
C<kernel_size> defaults to 3; C<kernel_h> and C<kernel_w> override it for one
direction. C<batch> and C<groups> default to 1, and C<bias> to true. C<op> is
C<Conv2d>.

Dies if a channel count or output size is missing, or if C<groups> does not
divide C<in_channels>. It does not check that C<groups> divides
C<out_channels>.

=head2 profile_attention

=for ref

Estimate the cost of a multi-head attention layer.

=for usage

    my $p = profile_attention(seq_len => 512, num_heads => 32,
        head_dim => 128, kv_heads => 8, dtype => 'FP16');

Counts the query, key, value, and output projections, without bias, and the two
matrix products of the attention itself. The softmax is not counted.
C<kv_heads> is the number of key and value heads, C<num_heads> by default.
C<batch> defaults to 1. C<op> is C<Attention>. Dies without C<seq_len>,
C<num_heads>, or C<head_dim>.

=head2 profile_transformer_block

=for ref

Estimate the cost of a transformer block: attention plus MLP.

=for usage

    my $p = profile_transformer_block(hidden_size => 4096,
        intermediate_size => 11008, num_heads => 32, kv_heads => 8,
        seq_len => 512, dtype => 'FP16');

Adds up L</profile_attention> and the linear layers of the MLP, without bias.
Normalization and activation functions are not counted. Defaults:

=over 4

=item * C<intermediate_size>: four times C<hidden_size>

=item * C<head_dim>: C<hidden_size> divided by C<num_heads>

=item * C<kv_heads>: C<num_heads>

=item * C<seq_len>: 512

=item * C<batch>: 1

=item * C<gated_mlp>: true, which counts a second up-projection

=back

C<op> is C<TransformerBlock>. Dies without C<hidden_size> or C<num_heads>, or
if C<head_dim> is not given and C<num_heads> does not divide C<hidden_size>.

=head2 profile_safetensors

=for ref

Count the ndarrays and parameters of a Safetensors file.

=for usage

    my $p = profile_safetensors($file);

Meant to return a hashref with C<op>, C<path>, C<tensors>, C<params>, and
C<bytes>, the file size. It calls C<< PDL::IO::Safetensors->new >>, which
L<PDL::IO::Safetensors> 0.018 does not have, so it dies with that version. It
also dies if the file does not exist.

=head2 profile_gguf

=for ref

Count the ndarrays of a GGUF file.

=for usage

    my $p = profile_gguf($file);

Meant to return a hashref with C<op>, C<path>, C<tensors>, and C<bytes>, the
file size. It calls C<< PDL::IO::GGUF->new >>, which L<PDL::IO::GGUF> 0.016
does not have, so it dies with that version. It also dies if the file does not
exist.

=head2 profile_onnx

=for ref

Return the size of an ONNX file.

=for usage

    my $p = profile_onnx($file);

Returns a hashref with C<op> (C<ONNX>), C<path>, and C<bytes>, the file size.
The file is not parsed, so there are no parameter or operation counts. Dies if
the file does not exist or L<PDL::IO::ONNX> is not installed.

=head2 format_summary

=for ref

Format a profile as one line of text.

=for usage

    print format_summary($p), "\n";

Takes a hashref from any of the functions above. Returns a string with
GFLOPs, GMACs, millions of parameters, and MiB. Missing values are shown as 0.
Dies if the argument is not a hashref.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
