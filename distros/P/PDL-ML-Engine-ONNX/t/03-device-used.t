use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use PDL::ML::Engine::ONNX qw(load_session available_providers);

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
    my $shape       = _f_str(1, _f_int(1, $dim));
    my $tensor_type = _f_int(1, 1) . _f_str(2, $shape);
    my $type_proto  = _f_str(1, $tensor_type);
    return _f_str(1, $name) . _f_str(2, $type_proto);
}

my $node  = _f_str(1, 'X') . _f_str(2, 'Y') . _f_str(4, 'Identity');
my $graph = _f_str(1, $node)
          . _f_str(2, 'identity_graph')
          . _f_str(11, _value_info_f32_1d('X', 3))
          . _f_str(12, _value_info_f32_1d('Y', 3));
my $opset = _f_int(2, 13);
my $onnx  = _f_int(1, 7) . _f_str(7, $graph) . _f_str(8, $opset);

my $dir   = tempdir(CLEANUP => 1);
my $model = "$dir/identity.onnx";
open my $fh, '>:raw', $model or die "open $model: $!";
print {$fh} $onnx;
close $fh;

subtest 'CPU session and engine device_used' => sub {
    my $sess = load_session($model, 1, 0);
    is($sess->device_used, 'cpu', 'load_session CPU reports cpu');

    my $eng = PDL::ML::Engine::ONNX->load($model, device => 'cpu', threads => 1);
    is($eng->device, 'cpu', 'engine device is cpu');
    is($eng->device_used, 'cpu', 'engine device_used is cpu');
};

subtest 'uninitialized engine and direct _xs_create return undef' => sub {
    my $uninit = bless {}, 'PDL::ML::Engine::ONNX';
    is($uninit->device_used, undef, 'uninitialized engine device_used is undef');

    my $raw_sess = PDL::ML::Engine::ONNX::Session::_xs_create($model, 1, 0, undef);
    is($raw_sess->device_used, undef, 'direct _xs_create session device_used is undef');
};

subtest 'DESTROY preserves $@/$! and _xs_destroy is idempotent' => sub {
    my $sentinel_err = "keep-eval-error\n";
    my $saved_eval;
    {
        my $sess = load_session($model, 1, 0);
        is($sess->device_used, 'cpu', 'session device_used before destroy');
        $@ = $sentinel_err;
        $sess->_xs_destroy();
        $sess->_xs_destroy();
        is($sess->device_used, undef, 'destroyed session device_used is undef');
        $saved_eval = $@;
    }
    is($saved_eval, $sentinel_err, 'DESTROY does not clobber $@');
};

if (grep { $_ eq 'CoreMLExecutionProvider' } available_providers()) {
    subtest 'CoreML session device_used returns undef' => sub {
        my $eng = PDL::ML::Engine::ONNX->load($model, device => 'coreml');
        is($eng->device, 'coreml:0', 'CoreML engine device is coreml:0');
        is($eng->device_used, undef, 'CoreML engine device_used is undef');
    };
}

done_testing;
