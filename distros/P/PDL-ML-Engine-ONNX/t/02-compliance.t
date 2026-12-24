use strict;
use warnings;
use Test::More;
use Test::PDL::ML;
use File::Temp qw(tempdir);
use PDL::LiteF;
use PDL::ML::Engine::ONNX;

# Minimal valid ONNX IR v7 opset v13 Identity model: float[3] X -> float[3] Y
sub _varint {
  my ($n) = @_;
  my $out = '';
  while ($n >= 0x80) { $out .= chr(($n & 0x7F) | 0x80); $n >>= 7; }
  return $out . chr($n & 0x7F);
}
sub _f_int { _varint(($_[0] << 3) | 0) . _varint($_[1]) }
sub _f_str { _varint(($_[0] << 3) | 2) . _varint(length($_[1])) . $_[1] }

sub _value_info_f32_1d {
  my ($name, $dim) = @_;
  my $shape       = _f_str(1, _f_int(1, $dim));            # TensorShapeProto { dim { dim_value } }
  my $tensor_type = _f_int(1, 1) . _f_str(2, $shape);      # TypeProto.Tensor { elem_type=FLOAT(1), shape }
  my $type_proto  = _f_str(1, $tensor_type);               # TypeProto { tensor_type }
  return _f_str(1, $name) . _f_str(2, $type_proto);        # ValueInfoProto { name, type }
}

my $node  = _f_str(1, 'X') . _f_str(2, 'Y') . _f_str(4, 'Identity');
my $graph = _f_str(1, $node)
          . _f_str(2, 'identity_graph')
          . _f_str(11, _value_info_f32_1d('X', 3))
          . _f_str(12, _value_info_f32_1d('Y', 3));
my $opset = _f_int(2, 13); # OperatorSetIdProto { version=13 }
my $onnx  = _f_int(1, 7) . _f_str(7, $graph) . _f_str(8, $opset);

my $dir   = tempdir(CLEANUP => 1);
my $model = "$dir/identity.onnx";
open my $fh, '>:raw', $model or die "open $model: $!";
print {$fh} $onnx;
close $fh;

is_runner_compliant(
  'PDL::ML::Engine::ONNX',
  model_path   => $model,
  sample_input => float([1.5, 2.5, 3.5]),
);

my $eng = PDL::ML::Engine::ONNX->load($model, device => 'cpu', threads => 1);
my $out = $eng->predict(float([1.5, 2.5, 3.5]));
ok(all(abs($out - float([1.5, 2.5, 3.5])) < 1e-6), 'Identity ONNX model output matches input');

subtest 'CoreML option normalization and validation' => sub {
  my $def = PDL::ML::Engine::ONNX::_normalize_coreml_opts(undef);
  is_deeply($def, { ModelFormat => 'MLProgram' }, 'defaults to MLProgram');

  my $custom = PDL::ML::Engine::ONNX::_normalize_coreml_opts({
    model_format                => 'NeuralNetwork',
    compute_units               => 'CPUAndGPU',
    require_static_input_shapes => 1,
    enable_on_subgraphs         => 0,
  });
  is_deeply($custom, {
    ModelFormat              => 'NeuralNetwork',
    MLComputeUnits           => 'CPUAndGPU',
    RequireStaticInputShapes => '1',
    EnableOnSubgraphs        => '0',
  }, 'maps snake_case coreml options to ORT keys');

  ok(!eval { PDL::ML::Engine::ONNX->load($model, device => 'cpu', coreml => 'bad'); 1 },
     'rejects non-hashref coreml option');
  ok(!eval { PDL::ML::Engine::ONNX->load($model, device => 'cpu', coreml => { bogus => 1 }); 1 },
     'rejects unknown coreml option');
  ok(!eval { PDL::ML::Engine::ONNX->load($model, device => 'cpu', coreml => { model_format => 'Legacy' }); 1 },
     'rejects invalid model_format');
  ok(!eval { PDL::ML::Engine::ONNX->load($model, device => 'cpu', coreml => { compute_units => 'TPU' }); 1 },
     'rejects invalid compute_units');
};

if (grep { $_ eq 'CoreMLExecutionProvider' } PDL::ML::Engine::ONNX::available_providers()) {
  subtest 'CoreML MLProgram dynamic-input MatMul' => sub {
    my $mk_2d = sub {
      my ($name, $r, $c) = @_;
      my $shape = _f_str(1, _f_int(1, $r)) . _f_str(1, _f_int(1, $c));
      my $tt    = _f_int(1, 1) . _f_str(2, $shape);
      return _f_str(1, $name) . _f_str(2, _f_str(1, $tt));
    };
    my $mm_node  = _f_str(1, 'A') . _f_str(1, 'B') . _f_str(2, 'C') . _f_str(4, 'MatMul');
    my $mm_graph = _f_str(1, $mm_node)
                 . _f_str(2, 'matmul_graph')
                 . _f_str(11, $mk_2d->('A', 2, 3))
                 . _f_str(11, $mk_2d->('B', 3, 2))
                 . _f_str(12, $mk_2d->('C', 2, 2));
    my $mm_path = "$dir/matmul.onnx";
    open my $mfh, '>:raw', $mm_path or die "open $mm_path: $!";
    print {$mfh} _f_int(1, 7) . _f_str(7, $mm_graph) . _f_str(8, $opset);
    close $mfh;

    my $a = float([[1, 2, 3], [4, 5, 6]]);
    my $b = float([[7, 8], [9, 10], [11, 12]]);
    my $exp = float([[58, 64], [139, 154]]);

    my $c_eng = PDL::ML::Engine::ONNX->load($mm_path, device => 'coreml');
    is($c_eng->device, 'coreml:0', 'coreml device selected');
    my $res = $c_eng->run({ A => $a, B => $b });
    ok(all(abs($res->{C} - $exp) < 1e-4), 'CoreML MLProgram dynamic MatMul matches reference');

    my $c_gpu = PDL::ML::Engine::ONNX->load(
      $mm_path, device => 'coreml', coreml => { model_format => 'MLProgram', compute_units => 'CPUAndGPU' },
    );
    my $res2 = $c_gpu->run({ A => $a, B => $b });
    ok(all(abs($res2->{C} - $exp) < 1e-4), 'CoreML MLProgram CPUAndGPU MatMul matches reference');
  };
}

done_testing;
