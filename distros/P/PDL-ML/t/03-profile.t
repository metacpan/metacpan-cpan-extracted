use strict;
use warnings;
use Test::More;
use PDL::ML::Profile qw(
    profile_linear
    profile_conv2d
    profile_attention
    profile_transformer_block
    profile_safetensors
    profile_gguf
    profile_onnx
    format_summary
);

subtest 'Linear layer profiling and dtypes' => sub {
    my $p = profile_linear(batch => 1, seq_len => 256, in_features => 2048, out_features => 2048, bias => 0, dtype => 'FP32');
    is($p->{macs},   256 * 2048 * 2048, 'exact MACs for 256x2048x2048 GEMM');
    is($p->{flops},  2 * 256 * 2048 * 2048, 'exact FLOPs');
    is($p->{params}, 2048 * 2048, 'exact param count without bias');
    is($p->{bytes},  2048 * 2048 * 4, 'exact FP32 weight bytes');
    like(format_summary($p), qr/Linear: 2\.147 GFLOPs/, 'formatted summary matches benchmark');

    my $pb = profile_linear(batch => 2, seq_len => 4, in_features => 16, out_features => 32, bias => 1, dtype => 'INT4');
    is($pb->{params}, 16 * 32 + 32, 'bias adds out_features params');
    is($pb->{bytes},  int((16 * 32 + 32) * 0.5), 'INT4 uses 0.5 bytes/param');
    is($pb->{flops},  2 * 2 * 4 * 16 * 32 + 2 * 4 * 32, 'bias adds batch*seq*out_f FLOPs');

    eval { profile_linear(out_features => 16) };
    like($@, qr/in_features is required/, 'missing in_features croaks');
};

subtest 'Conv2d profiling and group validation' => sub {
    my $p = profile_conv2d(in_channels => 3, out_channels => 64, out_height => 112, out_width => 112, kernel_size => 7, bias => 0);
    is($p->{params}, 64 * 3 * 7 * 7, 'ResNet stem conv params');
    ok($p->{flops} > 0, 'positive FLOPs');

    my $dw = profile_conv2d(in_channels => 16, out_channels => 16, out_height => 8, out_width => 8, kernel_h => 3, kernel_w => 5, groups => 16, bias => 0);
    is($dw->{params}, 16 * 1 * 3 * 5, 'depthwise separable non-square conv params');

    eval { profile_conv2d(in_channels => 3, out_channels => 6, out_height => 4, out_width => 4, groups => 0) };
    like($@, qr/groups must be positive/, 'groups => 0 croaks');
    eval { profile_conv2d(in_channels => 3, out_channels => 6, out_height => 4, out_width => 4, groups => 2) };
    like($@, qr/divide in_channels/, 'indivisible groups croaks');
};

subtest 'Attention, TransformerBlock, and error paths' => sub {
    my $attn = profile_attention(batch => 1, seq_len => 512, num_heads => 32, head_dim => 128, kv_heads => 8, dtype => 'FP16');
    ok($attn->{flops} > 0, 'GQA attention FLOPs > 0');

    my $gated = profile_transformer_block(hidden_size => 4096, intermediate_size => 11008, num_heads => 32, kv_heads => 8, seq_len => 512, dtype => 'FP16', gated_mlp => 1);
    my $plain = profile_transformer_block(hidden_size => 4096, intermediate_size => 11008, num_heads => 32, kv_heads => 8, seq_len => 512, dtype => 'FP16', gated_mlp => 0);
    is($gated->{params} - $plain->{params}, 4096 * 11008, 'gated MLP adds 1 extra up-projection');
    like(format_summary($gated), qr/TransformerBlock:/, 'summary formats cleanly');

    eval { profile_transformer_block(hidden_size => 100, num_heads => 3) };
    like($@, qr/divisible by num_heads/, 'non-divisible hidden_size croaks');

    for my $fn (\&profile_safetensors, \&profile_gguf, \&profile_onnx) {
        eval { $fn->('/nonexistent/model.file') };
        like($@, qr/path is required/, 'file profiler croaks on missing path');
    }

    eval { format_summary('not-a-hash') };
    like($@, qr/profile hashref required/, 'format_summary croaks on non-hashref');
};

subtest 'pdl-ml-profile CLI script' => sub {
    my $out = `$^X -Ilib bin/pdl-ml-profile linear --in-features 2048 --out-features 2048 --seq-len 256 --nobias --dtype FP32`;
    is($?, 0, 'pdl-ml-profile linear exits 0');
    like($out, qr/Linear: 2\.147 GFLOPs/, 'CLI output matches format_summary');
};

done_testing();
