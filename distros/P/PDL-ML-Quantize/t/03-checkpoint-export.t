use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);
use JSON::PP qw(decode_json encode_json);
use PDL::LiteF;
use PDL::IO::Safetensors qw(wsafetensors safetensors_header rsafetensors);
use PDL::ML::Quantize qw(to_bf16 from_fp16);
use PDL::ML::Quantize::AWQ qw(quantize_awq_int4_modelopt dequantize_awq_int4_modelopt);
use PDL::ML::Quantize::NVFP4 qw(quantize_nvfp4_modelopt);
use PDL::ML::Quantize::Calibrator;
use PDL::ML::Quantize::Checkpoint qw(quantize_checkpoint);

sub _slurp_json {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "open $path: $!";
    local $/;
    return decode_json(<$fh>);
}

subtest 'ModelOpt AWQ bit-level round-trip (two-s complement, packed along N)' => sub {
    # PDL (K=128, N=64) -> C [64, 128]
    my $w = (PDL->random(float, 128, 64) - 0.5) * 2.0;
    my $s = (PDL->random(float, 128) + 0.5);
    my $q = quantize_awq_int4_modelopt($w, $s, group_size => 64);

    is_deeply [ $q->{weight}->dims ],          [ 128, 32 ], 'packed weight PDL shape is (K, N/2)';
    is_deeply [ $q->{weight_scale}->dims ],    [ 2, 64 ],   'weight_scale PDL shape is (K/g, N)';
    is_deeply [ $q->{pre_quant_scale}->dims ], [ 128 ],     'pre_quant_scale PDL shape is (K)';
    is $q->{weight}->type, byte, 'packed weight is byte (U8)';
    is $q->{weight_scale}->type, float, 'weight_scale is float (F32)';
    is $q->{pre_quant_scale}->type, ushort, 'pre_quant_scale is ushort (F16)';
    is $q->{pre_quant_scale}->hdr->{logical_dtype}, 'f16', 'pre_quant_scale logical_dtype is f16';

    my $dq = dequantize_awq_int4_modelopt($q);
    my $rmse = sqrt((($w - $dq) ** 2)->sum / ($w ** 2)->sum)->sclr;
    ok $rmse < 0.12, sprintf('ModelOpt AWQ round-trip rel RMSE %.4f < 0.12', $rmse);
};

subtest 'ModelOpt NVFP4 FP8-scale layout' => sub {
    # PDL (K=64, N=32) -> C [32, 64]
    my $w = (PDL->random(float, 64, 32) - 0.5) * 4.0;
    my $q = quantize_nvfp4_modelopt($w);
    is_deeply [ $q->{weight}->dims ],       [ 32, 32 ], 'NVFP4 weight PDL shape is (K/2, N)';
    is_deeply [ $q->{weight_scale}->dims ], [ 4, 32 ],  'NVFP4 weight_scale PDL shape is (K/16, N)';
    is $q->{weight_scale}->type, byte, 'NVFP4 weight_scale is byte (F8_E4M3)';
    is $q->{weight_scale}->hdr->{logical_dtype}, 'fp8_e4m3', 'NVFP4 weight_scale logical_dtype is fp8_e4m3';
    is $q->{weight_scale_2}->ndims, 0, 'NVFP4 weight_scale_2 is scalar F32';
};

subtest 'Checkpoint export: W4A16_AWQ + FP8 embeddings + untied lm_head' => sub {
    my $tmp = tempdir(CLEANUP => 1);
    my $in  = File::Spec->catdir($tmp, 'in');
    my $out = File::Spec->catdir($tmp, 'out');
    mkdir($in) or die $!;

    my $emb  = to_bf16((PDL->random(float, 64, 16) - 0.5) * 0.5);   # C [16, 64]
    my $ple  = to_bf16((PDL->random(float, 32, 16) - 0.5) * 0.5);   # C [16, 32]
    my $qp   = to_bf16((PDL->random(float, 128, 64) - 0.5) * 1.0);  # C [64, 128]
    my $dp   = to_bf16((PDL->random(float, 64, 128) - 0.5) * 1.0);  # C [128, 64]
    my $norm = to_bf16(ones(float, 64));

    wsafetensors(File::Spec->catfile($in, 'model.safetensors'), {
        'model.language_model.embed_tokens.weight'           => $emb,
        'model.language_model.embed_tokens_per_layer.weight' => $ple,
        'model.language_model.layers.0.self_attn.q_proj.weight' => $qp,
        'model.language_model.layers.0.mlp.down_proj.weight'    => $dp,
        'model.language_model.layers.0.input_layernorm.weight'  => $norm,
    }, { format => 'pt' });

    open my $cfh, '>:raw', File::Spec->catfile($in, 'config.json') or die $!;
    print {$cfh} '{"model_type":"gemma4","tie_word_embeddings":true,"text_config":{"final_logit_softcapping":30.0,"attention_dropout":0.0,"rope_theta":1000000.0,"scales":[1.0,2]}}';
    close $cfh;
    open my $tfh, '>:raw', File::Spec->catfile($in, 'tokenizer.json') or die $!;
    print {$tfh} '{}';
    close $tfh;

    my $cal = PDL::ML::Quantize::Calibrator->new;
    $cal->observe('model.language_model.layers.0.self_attn.q_proj', PDL->random(float, 128, 8));

    my $res = quantize_checkpoint(
        model_dir                    => $in,
        output_dir                   => $out,
        quantization                 => 'int4_awq',
        group_size                   => 64,
        token_embedding_quantization => 'fp8',
        ple_embedding_quantization   => 'fp8',
        keep_down_proj_fp16          => 1,
        cast_unquantized_fp16        => 1,
        calibrator                   => $cal,
    );

    is $res->{quant_algo}, 'MIXED_PRECISION', 'top-level quant_algo is MIXED_PRECISION';
    is $res->{quantized_layers}, 3, 'quantized 1 linear + 2 FP8 embeddings';
    ok -f File::Spec->catfile($out, 'tokenizer.json'), 'copied tokenizer.json';
    ok -f File::Spec->catfile($out, 'hf_quant_config.json'), 'wrote hf_quant_config.json';

    my $hdr = safetensors_header(File::Spec->catfile($out, 'model.safetensors'));
    is $hdr->{'model.language_model.embed_tokens.weight'}{dtype}, 'F8_E4M3', 'embed_tokens is F8_E4M3';
    is_deeply $hdr->{'model.language_model.embed_tokens.weight_scale'}{shape}, [], 'embed_tokens weight_scale is scalar';
    is $hdr->{'model.language_model.embed_tokens_per_layer.weight'}{dtype}, 'F8_E4M3', 'PLE is F8_E4M3';
    is $hdr->{'lm_head.weight'}{dtype}, 'F16', 'untied lm_head.weight emitted in F16';
    is_deeply $hdr->{'lm_head.weight'}{shape}, [ 16, 64 ], 'untied lm_head.weight shape matches [V, H]';

    is $hdr->{'model.language_model.layers.0.self_attn.q_proj.weight'}{dtype}, 'U8', 'q_proj weight is U8';
    is_deeply $hdr->{'model.language_model.layers.0.self_attn.q_proj.weight'}{shape}, [ 32, 128 ], 'q_proj weight shape is [N/2, K]';
    is $hdr->{'model.language_model.layers.0.self_attn.q_proj.weight_scale'}{dtype}, 'F32', 'q_proj weight_scale is F32';
    is_deeply $hdr->{'model.language_model.layers.0.self_attn.q_proj.weight_scale'}{shape}, [ 64, 2 ], 'q_proj weight_scale shape is [N, K/g]';
    is $hdr->{'model.language_model.layers.0.self_attn.q_proj.pre_quant_scale'}{dtype}, 'F16', 'q_proj pre_quant_scale is F16';

    is $hdr->{'model.language_model.layers.0.mlp.down_proj.weight'}{dtype}, 'F16', 'down_proj kept in F16';

    my $hfq = _slurp_json(File::Spec->catfile($out, 'hf_quant_config.json'));
    is $hfq->{producer}{name}, 'PDL::ML::Quantize', 'producer name is PDL::ML::Quantize';
    is $hfq->{quantization}{quantized_layers}{'model.language_model.layers.0.self_attn.q_proj'}{quant_algo}, 'W4A16_AWQ', 'q_proj listed as W4A16_AWQ';
    is $hfq->{quantization}{quantized_layers}{'model.language_model.embed_tokens'}{quant_algo}, 'FP8', 'embed_tokens listed as FP8';

    my $ocfg = _slurp_json(File::Spec->catfile($out, 'config.json'));
    ok !$ocfg->{tie_word_embeddings}, 'tie_word_embeddings set false after untying';
    open my $ocfh, '<:raw', File::Spec->catfile($out, 'config.json') or die $!;
    local $/;
    my $ocfg_raw = <$ocfh>;
    close $ocfh;
    like $ocfg_raw, qr/"final_logit_softcapping":\s*30\.0\b/x, 'final_logit_softcapping preserved as float 30.0';
    like $ocfg_raw, qr/"attention_dropout":\s*0\.0\b/x, 'attention_dropout preserved as float 0.0';
    like $ocfg_raw, qr/"rope_theta":\s*1000000\.0\b/x, 'rope_theta preserved as float 1000000.0';
    like $ocfg_raw, qr/"scales":\s*\[\s*1\.0,\s*2\s*\]/x, 'array float 1.0 and int 2 preserved';
};

subtest 'Checkpoint export: NVFP4 + sharded index' => sub {
    my $tmp = tempdir(CLEANUP => 1);
    my $in  = File::Spec->catdir($tmp, 'in');
    my $out = File::Spec->catdir($tmp, 'out');
    mkdir($in) or die $!;

    my $qp = to_bf16((PDL->random(float, 64, 32) - 0.5) * 2.0);
    wsafetensors(File::Spec->catfile($in, 'model-00001-of-00001.safetensors'), {
        'model.layers.0.self_attn.q_proj.weight' => $qp,
    }, { format => 'pt' });
    open my $ifh, '>:raw', File::Spec->catfile($in, 'model.safetensors.index.json') or die $!;
    print {$ifh} encode_json({
        weight_map => { 'model.layers.0.self_attn.q_proj.weight' => 'model-00001-of-00001.safetensors' },
    });
    close $ifh;
    open my $cfh, '>:raw', File::Spec->catfile($in, 'config.json') or die $!;
    print {$cfh} encode_json({ model_type => 'llama' });
    close $cfh;

    my $res = quantize_checkpoint(
        model_dir    => $in,
        output_dir   => $out,
        quantization => 'nvfp4',
    );
    is $res->{quant_algo}, 'NVFP4', 'top-level quant_algo is NVFP4';
    my $hdr = safetensors_header(File::Spec->catfile($out, 'model.safetensors'));
    is $hdr->{'model.layers.0.self_attn.q_proj.weight'}{dtype}, 'U8', 'NVFP4 weight is U8';
    is_deeply $hdr->{'model.layers.0.self_attn.q_proj.weight'}{shape}, [ 32, 32 ], 'NVFP4 weight shape is [N, K/2]';
    is $hdr->{'model.layers.0.self_attn.q_proj.weight_scale'}{dtype}, 'F8_E4M3', 'NVFP4 weight_scale is F8_E4M3';
    is_deeply $hdr->{'model.layers.0.self_attn.q_proj.weight_scale'}{shape}, [ 32, 4 ], 'NVFP4 weight_scale shape is [N, K/16]';
    is_deeply $hdr->{'model.layers.0.self_attn.q_proj.weight_scale_2'}{shape}, [], 'NVFP4 weight_scale_2 is scalar';
};

subtest 'Checkpoint export: single algo with unquantized 2D weight emits MIXED_PRECISION' => sub {
    my $tmp = tempdir(CLEANUP => 1);
    my $in  = File::Spec->catdir($tmp, 'in');
    my $out = File::Spec->catdir($tmp, 'out');
    mkdir($in) or die $!;

    wsafetensors(File::Spec->catfile($in, 'model.safetensors'), {
        'model.embed_tokens.weight'              => to_bf16(PDL->random(float, 64, 16)),
        'model.layers.0.self_attn.q_proj.weight' => to_bf16(PDL->random(float, 64, 32)),
    }, { format => 'pt' });
    open my $cfh, '>:raw', File::Spec->catfile($in, 'config.json') or die $!;
    print {$cfh} '{"model_type":"llama","tie_word_embeddings":true}';
    close $cfh;

    my $res = quantize_checkpoint(
        model_dir    => $in,
        output_dir   => $out,
        quantization => 'nvfp4',
    );
    is $res->{quant_algo}, 'MIXED_PRECISION', 'top-level quant_algo is MIXED_PRECISION when embed_tokens/lm_head left unquantized';
    my $hfq = _slurp_json(File::Spec->catfile($out, 'hf_quant_config.json'));
    is $hfq->{quantization}{quant_algo}, 'MIXED_PRECISION', 'hf_quant_config records MIXED_PRECISION';
    ok !exists $hfq->{quantization}{quantized_layers}{'model.embed_tokens'}, 'unquantized embed_tokens omitted from quantized_layers';
};

done_testing;
