use v5.40;
use Test2::V0;
use blib;
use Raylib qw[:all];
#
my $v = Vector2Add( { x => 1, y => 2 }, { x => 3, y => 4 } );
is ref($v),                                                     'HASH',   'Vector2Add returns a Color-style hash reference';
is [ $v->{x}, $v->{y} ],                                        [ 4, 6 ], 'Vector2Add adds components';
is Vector2Length( { x => 3, y => 4 } ),                         5,        'Vector2Length';
is Vector2DotProduct( { x => 1, y => 0 }, { x => 0, y => 1 } ), 0,        'Vector2DotProduct';
is Vector2Distance( { x => 0, y => 0 }, { x => 3, y => 4 } ),   5,        'Vector2Distance';
my $s = Vector2Scale( { x => 2, y => -1 }, 3 );
is [ $s->{x}, $s->{y} ], [ 6, -3 ], 'Vector2Scale';
my $n = Vector2Normalize( { x => 0, y => 7 } );
is [ int( $n->{x} ), int( $n->{y} ) ], [ 0, 1 ], 'Vector2Normalize';
my $v3 = Vector3Add( { x => 1, y => 2, z => 3 }, { x => 4, y => 5, z => 6 } );
is [ @{$v3}{qw[x y z]} ],                                                       [ 5, 7, 9 ], 'Vector3Add';
is Vector3DotProduct( { x => 1, y => 2, z => 3 }, { x => 4, y => 5, z => 6 } ), 32,          'Vector3DotProduct';
my $cross = Vector3CrossProduct( { x => 1, y => 0, z => 0 }, { x => 0, y => 1, z => 0 } );
is [ @{$cross}{qw[x y z]} ], [ 0, 0, 1 ], 'Vector3CrossProduct';
is Lerp( 0, 10, 0.25 ),      2.5,         'Lerp';
is Clamp( 15, 0, 10 ),       10,          'Clamp';
is Clamp( -5, 0, 10 ),       0,           'Clamp lower bound';
SetRandomSeed(42);
my $r = GetRandomValue( 1, 100 );
ok $r >= 1 && $r <= 100, "GetRandomValue is in range ($r)";
is GetRandomValue( 7, 7 ), 7, 'GetRandomValue with equal bounds';
#
done_testing;
