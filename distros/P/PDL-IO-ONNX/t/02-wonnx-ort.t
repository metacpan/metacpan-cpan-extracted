use strict;
use warnings;
use File::Temp qw(tempdir);
use Test::More;
use PDL::LiteF;
use PDL::IO::ONNX qw(ronnx wonnx);

my $dir  = tempdir(CLEANUP => 1);
my $path = "$dir/add_bias.onnx";

# Build a runnable ONNX model: y = Add(x, b) with opset_import, inputs, outputs,
# and a LeakyRelu node with a float attribute to test attribute round-tripping.
my $bias = float([10, 20, 30]);
ok(
    wonnx($path, {
        ir_version   => 8,
        opset_import => [ { domain => '', version => 17 } ],
        graph_name   => 'add_leaky_graph',
        inputs       => [ { name => 'x', elem_type => 'float', shape => [1, 3] } ],
        outputs      => [ { name => 'y', elem_type => 'float', shape => [1, 3] } ],
        initializers => { b => $bias },
        nodes        => [
            {
                name    => 'add0',
                op_type => 'Add',
                input   => ['x', 'b'],
                output  => ['h'],
            },
            {
                name       => 'act0',
                op_type    => 'LeakyRelu',
                input      => ['h'],
                output     => ['y'],
                attributes => { alpha => { type => 'float', value => 0.25 } },
            },
        ],
    }),
    'wonnx writes model with opset_import, inputs, outputs, and attributes'
);

my $m = ronnx($path);
is($m->{opset_import}[0]{version}, 17, 'opset_import version round-trips');
is($m->{inputs}[0]{name}, 'x', 'graph input name round-trips');
is_deeply($m->{inputs}[0]{shape}, [1, 3], 'graph input shape round-trips');
is($m->{outputs}[0]{name}, 'y', 'graph output name round-trips');
is($m->{nodes}[1]{attributes}{alpha}{type}, 'float', 'node attribute type round-trips');
ok(abs($m->{nodes}[1]{attributes}{alpha}{value} - 0.25) < 1e-6, 'node attribute float value round-trips');

# Verify ONNX Runtime can load and execute the Perl-generated model directly
if (eval { require PDL::ML::Engine::ONNX; 1 }) {
    my $eng = PDL::ML::Engine::ONNX->load($path, device => 'cpu');
    # PDL dims are reversed relative to ONNX [1, 3] -> (3, 1)
    my $x   = float([[-14], [-20], [5]])->transpose; # values: -14, -20, 5
    my $out = $eng->run({ x => $x });
    my @got = $out->{y}->flat->list;
    # (-14 + 10) = -4 -> LeakyRelu(0.25) = -1; (-20 + 20) = 0 -> 0; (5 + 30) = 35 -> 35
    ok(abs($got[0] - (-1.0)) < 1e-5, "ORT output[0] == -1.0 (got $got[0])");
    ok(abs($got[1] - 0.0)    < 1e-5, "ORT output[1] == 0.0 (got $got[1])");
    ok(abs($got[2] - 35.0)   < 1e-5, "ORT output[2] == 35.0 (got $got[2])");
}

done_testing;
