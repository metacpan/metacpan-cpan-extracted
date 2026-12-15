package main;

use strict;
use warnings;
use Test2::V0;
use File::Spec ();
use FindBin    qw($Bin);
use lib "$Bin/lib";
use Fixture                           qw(read_fixture parse_num parse_list within_o within_x);
use Math::RiceMath::FiniteMath        ();
use Math::RiceMath::FiniteMath::Error ();
use Math::RiceMath::FiniteMath::Input
    qw(check_finite check_rate check_non_negative check_positive check_count
    check_dim check_len check_values value);

my $E   = 'Math::RiceMath::FiniteMath::Error';
my $NAN = 9**9**9 / 9**9**9;
my $INF = 9**9**9;

# src/input.rs has no public function: the replay covers 0 fixture rows of its own.
my $dir  = File::Spec->catdir( $Bin, q{fixtures} );
my $rows = 0;
for my $file (qw(finite.tsv finite_f32.tsv)) {
    my $all = read_fixture("$dir/$file");
    $rows += grep { $_->{function} eq 'input' } @{$all};
    ok( scalar @{$all} > 3000, "$file is read" );
}
is( $rows, 0, 'input has 0 fixture rows' );

# Error: one class per variant, the Display text.
my $e = "${E}::InvalidInput"->new( name => 'rate', reason => 'x' );
is( "$e",                                           'invalid input rate: x',  'InvalidInput text' );
is( $e->kind,                                       'InvalidInput',           'kind' );
is( "${E}::Singular"->new . q{},                    'the matrix is singular', 'Singular text' );
is( "${E}::NoValue"->new( reason => 'r' ) . q{},    'no value: r',            'NoValue text' );
is( "${E}::NoSolution"->new( reason => 'r' ) . q{}, 'no solution: r',         'NoSolution text' );
my $lm = dies { check_len( 'a', [1], 2 ) };
is( "$lm", 'slice a has length 1, the dimensions need 2', 'LengthMismatch text' );
is( [ @{$lm}{qw(name expected found)} ], [ 'a', 2, 1 ],   'LengthMismatch fields' );
isa_ok( $lm, [$E], 'subclass of the base' );

# check_rate
is( check_rate( 'rate', 0 ), 1, 'rate 0 is valid' );
isa_ok( dies { check_rate( 'rate', -1 ) },   ["${E}::InvalidInput"], 'rate -1' );
isa_ok( dies { check_rate( 'rate', $NAN ) }, ["${E}::InvalidInput"], 'rate NaN' );
isa_ok( dies { check_rate( 'rate', $INF ) }, ["${E}::InvalidInput"], 'rate inf' );

# one edge input per check
is( check_finite( 'v', -3 ), 1, 'finite' );
ok( dies { check_finite( 'v', -$INF ) },      'finite rejects -inf' );
ok( dies { check_non_negative( 'v', -0.5 ) }, 'non-negative rejects -0.5' );
is( check_positive( 'v', 1e-300 ), 1, 'positive' );
ok( dies { check_positive( 'v', 0 ) },    'positive rejects 0' );
ok( dies { check_count( 'k', 0, 1, 3 ) }, 'count 0 outside 1..3' );
like( dies { check_dim( 'n', 0 ) }, qr/must be at least 1/, 'dim 0' );
ok( dies { check_values( 'v', [ 1, $INF ], 1 ) }, 'values reject inf' );
like( dies { check_values( 'v', [], 1 ) }, qr/too few values/, 'values need one' );
is( value(-0.5), -0.5, 'value passes a finite number' );
isa_ok( dies { value($INF) }, ["${E}::NoValue"], 'value inf' );

# When
is( Math::RiceMath::FiniteMath::When->new->variant,  'End', 'default When is End' );
is( Math::RiceMath::FiniteMath::When->begin->factor, 1,     'Begin factor' );

# Fixture helpers
ok( parse_num('nan') != parse_num('nan'), 'nan parses' );
is( parse_list('1,2.5e1'), [ 1, 25 ], 'list parses' );
ok( within_o( 1.0, 1.0 + 4e-16, 4, 2.2e-16, 1 ), 'route O inside' );
ok( within_x( 1.0, 0.0, 1.0, 1, 1e-16, 1 ),      'route X inside' );

done_testing;

1;
