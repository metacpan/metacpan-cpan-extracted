use v5.40;
use Test2::V0;
use blib;
use Raylib qw[:all];
#
ok defined PI() && PI() > 3.14 && PI() < 3.15, 'PI constant';
is [ @{ Vector3One() }{qw[x y z]} ],                                                         [ 1, 1, 1 ], 'Vector3One';
is [ @{ Vector3Add( { x => 1, y => 2, z => 3 }, { x => 4, y => 5, z => 6 } ) }{qw[x y z]} ], [ 5, 7, 9 ], 'Vector3Add';
is MatrixIdentity()->{m0},                                                                   1,           'MatrixIdentity';
is Vector3DotProduct( { x => 1, y => 0, z => 0 }, { x => 0, y => 1, z => 0 } ),              0,           'Vector3DotProduct';
is QuaternionFromEuler( 0, 0, 0 )->{w},                                                      1,           'QuaternionIdentity via Euler';
my $axisAngle = QuaternionToAxisAngle( QuaternionIdentity() );
is $axisAngle->{angle}, 0, 'QuaternionToAxisAngle wrapper';
my $decomposed = MatrixDecompose( MatrixIdentity() );
is [ @{ $decomposed->{translation} }{qw[x y z]} ], [ 0, 0, 0 ], 'MatrixDecompose wrapper';
my @v = ( { x => 1, y => 0, z => 0 }, { x => 0, y => 1, z => 0 } );
Vector3OrthoNormalize(@v);
is [ @{ $v[0] }{qw[x y z]} ], [ 1, 0, 0 ], 'Vector3OrthoNormalize wrapper';
my $vec_float = Vector3ToFloat( { x => 1, y => 2, z => 3 } );
is $vec_float, [ 1, 2, 3 ], 'Vector3ToFloat macro helper';
my $mat_float = MatrixToFloat( MatrixIdentity() );
is $mat_float->[0], 1, 'MatrixToFloat macro helper';
#
done_testing;
