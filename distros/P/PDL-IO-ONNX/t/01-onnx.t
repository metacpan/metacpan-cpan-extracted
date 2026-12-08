use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use PDL::LiteF;
use PDL::IO::ONNX qw(ronnx wonnx);

sub is_pdl {
  my ($got, $exp, $opts) = @_;
  my $atol = $opts->{atol} // 1e-6;
  my $name = $opts->{test_name} // 'ndarrays match';
  ok(all(abs($got - $exp) <= $atol), $name);
}

my $dir  = tempdir(CLEANUP => 1);
my $file = "$dir/tiny.onnx";
my $w    = float([ [ 1.0, 2.0, 3.0 ], [ 4.0, 5.0, 6.0 ] ]);

ok wonnx($file, {
  ir_version    => 9,
  producer_name => 'PDL::IO::ONNX',
  graph_name    => 'test_matmul',
  nodes         => [
    { name => 'n0', op_type => 'MatMul', input => ['X', 'W'], output => ['Y'] },
  ],
  initializers  => { W => $w },
}), 'wonnx wrote ONNX file';

my $m = ronnx($file);
is $m->{ir_version}, 9, 'ir_version round-trips';
is $m->{producer_name}, 'PDL::IO::ONNX', 'producer_name round-trips';
is $m->{graph_name}, 'test_matmul', 'graph_name round-trips';
is $m->{nodes}[0]{op_type}, 'MatMul', 'node op_type round-trips';
is_pdl $m->{initializers}{W}, $w, { atol => 0, test_name => 'initializer tensor round-trips' };

done_testing;
