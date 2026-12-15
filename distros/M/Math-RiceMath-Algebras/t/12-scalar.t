package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use File::Basename qw(dirname);
use File::Spec;
use FindBin;
use lib File::Spec->catdir( dirname(__FILE__), 'lib' );
use Fixture                  qw(read_table rows_of num within_bound close_to eps);
use Math::RiceMath::Algebras qw(invalid no_value fit scalar_type);
my ( $max, $min ) = ( '9223372036854775807', '-9223372036854775808' );
my ( $int, $f32, $f64 ) = map { scalar_type($_) } qw(i64 f32 f64);
my $inf = 9**9**9;
my $nv  = 'Math::RiceMath::Algebras::Error::NoValue';
my $ii  = 'Math::RiceMath::Algebras::Error::InvalidInput';

# The edge inputs of the Rust unit tests of src/scalar.rs.
is( $int->checked_add( $max, 1 ),      undef, 'i64 add overflow' );
is( $int->checked_sub( $min, 1 ),      undef, 'i64 sub overflow' );
is( $int->checked_mul( 2**40, 2**30 ), undef, 'i64 mul overflow' );
is( $int->checked_neg($min),           undef, 'i64 neg overflow' );
is( [ $int->checked_mul( 6, 7 ), $int->checked_add( $max, 0 ), $int->checked_sub( -1, $max ) ],
    [ 42,                        $max,                         $min ],
    'exact digits'
);
is( $f64->checked_mul( $f64->constant('max'), 2.0 ),                   undef, 'f64 overflow' );
is( $f32->checked_add( $f32->constant('max'), $f32->constant('max') ), undef, 'f32 overflow' );
is( [ $f64->checked_sub( 1.5, 0.5 ), $f32->checked_neg(2.0) ], [ 1.0, -2.0 ], 'f64 sub, f32 neg' );
ok( $int->is_valid($min)           && $f64->is_valid(1.0),   'valid values' );
ok( !$f64->is_valid( $inf - $inf ) && !$f32->is_valid($inf), 'NaN and infinity are not valid' );
is( $int->from_sign(-1) + $f64->from_sign(1) + $int->zero + $int->one, 1.0,
    'from_sign, zero, one' );

# The error classes (the Rust NoValue and InvalidInput).
my $caught = dies { $int->add( $max, 1 ) };
isa_ok( $caught, [$nv], 'overflow throws NoValue' );
is( "$caught", 'no value: the result or an intermediate value does not fit the scalar type',
    'Display text' );
isa_ok( dies { fit(undef) }, [$nv], 'fit' );
is( [ $int->mul( 6, 7 ), fit(5) ], [ 42, 5 ], 'the throwing forms give the value' );
my $bad = invalid( 'gamma', 'must be -1, 0 or 1' );
is( [ $bad->kind,     $bad->name, "$bad" ],
    [ 'InvalidInput', 'gamma',    'invalid input gamma: must be -1, 0 or 1' ],
    'InvalidInput'
);
is( "" . no_value('norm is 0'), 'no value: norm is 0', 'NoValue Display text' );
is( dies { $bad->throw },       $bad,                  'throw dies with the object' );
isa_ok( dies { $nv->throw( reason => 'x' ) }, [$nv], 'class method throw' );
isa_ok( $_,                                   [$ii], 'InvalidInput' )
    for dies { scalar_type('i32') }, dies { $f64->elementary( nope => 1 ) },
    dies { $int->constant('pi') };

# libm_functions_are_used.
is( $f64->elementary( sqrt => 4.0 ),       2,  'f64 sqrt' );
is( $f32->elementary( sqrt => 9.0 ),       3,  'f32 sqrt' );
is( $f64->elementary( exp => 0.0 ),        1,  'exp' );
is( $f64->elementary( hypot => 3.0, 4.0 ), 5,  'hypot' );
is( $f64->elementary( scale2 => 1.5, 3 ),  12, 'scale2' );
is( $f32->exponent(12.0),                  3,  'exponent' );
is( [ $f64->elementary( powf => 2.0, 10.0 ), $f32->elementary( abs => -2.5 ) ],
    [ 1024,                                  2.5 ],
    'powf, abs'
);
is( [ map { $f64->elementary( $_ => 0.0 ) } qw(sin tan sinh tanh atan atanh exp_m1 ln_1p) ],
    [ (0.0) x 8 ],
    'the odd functions at zero'
);
is( $f64->elementary( cosh => 0.0 ) * $f64->elementary( cos => 0.0 )
        + $f64->elementary( atan2 => 0.0, 1.0 ),
    1.0,
    'cos, cosh, atan2'
);

# conversions_and_constants.
is( $f32->from_f64(0.1) != 0.1, 1, 'f32 rounds to binary32' );
is( [ map { $_->constant('mantissa_digits') } $f64, $f32 ], [ 53, 24 ], 'mantissa digits' );
is( [ $f32->constant('epsilon'), $f64->constant('max'), $f32->constant('min_positive') ],
    [ 2**-23, 1.7976931348623157e308, 2**-126 ], 'constants' );
is( $f64->constant('pi'),                                               4 * atan2( 1, 1 ), 'pi' );
is( $f64->to_f64(0.5) * $f64->constant('half') * $f64->constant('two'), 0.5, 'to_f64, half, two' );

# The fixture rows: scalar has no function rows; the error column maps to the error classes.
my %want     = ( 'exact.tsv' => 1387, 'values.tsv' => 982, 'values_f32.tsv' => 971 );
my $replayed = 0;
for my $file ( sort keys %want ) {
    my $rows = read_table( File::Spec->catfile( $FindBin::Bin, 'fixtures', $file ) );
    is( scalar @{$rows},                        $want{$file}, "$file: the number of rows" );
    is( scalar @{ rows_of( $rows, 'scalar' ) }, 0,            "$file: no scalar function rows" );
    for my $row ( grep { $_->{error} ne q{-} } @{$rows} ) {
        my ( $class, $name ) = $row->{error} =~ /\A(InvalidInput|NoValue)(?::(\w+))?\z/xms;
        my $got = $class eq 'NoValue' ? no_value('x') : invalid( $name, 'x' );
        $replayed += $got->kind eq $class;
    }
}
ok( $replayed > 0, "the error column maps to the error classes ($replayed rows)" );

# The reader and the tolerance checks.
ok( num('nan') != num('nan'), 'nan parses' );
is( scalar num('-'),            undef,         'a dash is none' );
is( [ num('inf'), num('1.5') ], [ $inf, 1.5 ], 'inf and a number' );
ok( within_bound( 1, 2 )    && !within_bound( 'nan', 1 ),        'within_bound' );
ok( eps('f32') > eps('f64') && close_to( 1.0, 1.0, 0.0, 'f64' ), 'eps and close_to' );
done_testing;
1;
