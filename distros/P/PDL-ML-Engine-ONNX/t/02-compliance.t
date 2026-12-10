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

done_testing;
