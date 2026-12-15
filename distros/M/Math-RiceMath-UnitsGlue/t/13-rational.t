package main;

use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use File::Spec;
use lib "$Bin/lib";
use Fixture                   qw(read_rows);
use Math::RiceMath::UnitsGlue qw(Rational Error);

my $R = Rational();
my $e = Error();

sub r { my ( $n, $d ) = @_; return $R->new( $n, $d ); }
sub rational_text { my ($x) = @_; return $x->to_string; }

sub fails {
    my ( $run, $kind, $name ) = @_;
    my $ok  = eval { $run->(); 1 };
    my $err = $@;
    ok( !$ok, "throws $kind" );
    isa_ok( $err, [ "${e}::$kind", $e ] );
    is( $err->name, $name, 'argument name' ) if defined $name;
    return;
}

# Given signed inputs, when built, then the form is reduced with a positive denominator.
is( [ r( 6, -4 )->numer, r( 6, -4 )->denom ], [ '-3', '2' ], 'reduced form' );
is( rational_text( r( 0, -5 ) ),              '0/1',         'zero' );
is( rational_text( $R->from_int(-7) ),        '-7/1',        'from_int' );
is( rational_text(
        r( '-170141183460469231731687303715884105728', '-170141183460469231731687303715884105728' )
    ),
    '1/1',
    'min over min'
);
is( rational_text(
        r( '170141183460469231731687303715884105727', '-170141183460469231731687303715884105727' )
    ),
    '-1/1',
    'max over negative max'
);
ok( $R->ZERO->is_zero && !$R->ONE->is_zero, 'is_zero' );
ok( r( 1, 3 )->is_positive && !r( -1, 3 )->is_positive && !$R->ZERO->is_positive, 'is_positive' );
fails( sub { r( 1, 0 ) }, 'InvalidInput', 'den' );
fails( sub { r( '-170141183460469231731687303715884105728', 1 ) }, 'NoValue' );

# Given rationals, when combined, then the Rust results and errors follow.
my ( $a, $b ) = ( r( 1, 2 ), r( -2, 3 ) );
is( rational_text( $a->checked_mul($b) ),         '-1/3', 'mul' );
is( rational_text( $a->checked_div($b) ),         '-3/4', 'div' );
is( rational_text( $a->checked_sub($b) ),         '7/6',  'sub' );
is( rational_text( $b->recip ),                   '-3/2', 'recip' );
is( rational_text( $a->checked_mul( $R->ZERO ) ), '0/1',  'mul by zero' );
fails( sub { $R->ZERO->recip },             'InvalidInput', 'divisor' );
fails( sub { $a->checked_div( $R->ZERO ) }, 'InvalidInput', 'divisor' );
my $big = r( '170141183460469231731687303715884105727', 1 );
fails( sub { $big->checked_mul( r( 2, 1 ) ) }, 'NoValue' );
is( rational_text( $big->checked_mul( r( 1, '170141183460469231731687303715884105727' ) ) ),
    '1/1', 'cancel' );
fails( sub { $big->checked_sub( r( -1, 1 ) ) }, 'NoValue' );

# Given powers, when evaluated, then the square-and-multiply results follow.
is( rational_text( r( 2, 3 )->checked_powi(3) ),         '8/27', 'cube' );
is( rational_text( r( 2, 3 )->checked_powi(-2) ),        '9/4',  'negative power' );
is( rational_text( r( -2, 1 )->checked_powi(3) ),        '-8/1', 'odd power sign' );
is( rational_text( r( 5, 7 )->checked_powi(0) ),         '1/1',  'zero power' );
is( rational_text( $R->ONE->checked_powi(-2147483648) ), '1/1',  'one to i32 min' );
is( r( 2, 1 )->checked_powi(126)->numer, '85070591730234615865843651857942052864', '2^126' );
is( r( 10, 1 )->checked_powi(38)->numer, '1' . ( '0' x 38 ),                       '10^38' );
fails( sub { r( 2, 1 )->checked_powi(127) }, 'NoValue' );
fails( sub { $R->ZERO->checked_powi(-1) }, 'InvalidInput', 'divisor' );

# Given rationals, when rounded, then one rounding to nearest even gives the Rust floats.
is( r( 1,    10 )->to_f64,    0.1,                         'f64 tenth' );
is( r( -127, 5000 )->to_f64, -0.0254,                      'f64 inch' );
is( r( 1,    10 )->to_f32,   unpack( 'f', pack 'f', 0.1 ), 'f32 tenth' );
is( $R->ZERO->to_f32, 0, 'zero float' );
ok( r( '9007199254740993', 1 )->to_f64 == 9_007_199_254_740_992, 'tie to even' );
ok( r( '9007199254740995', 1 )->to_f64 == 9_007_199_254_740_996, 'tie rounds up' );
is( $big->to_f64, 1.7014118346046923e38,                 'largest to f64' );
is( $big->to_f32, unpack( 'f', pack 'f', 1.7014118e38 ), 'largest to f32' );
ok( defined r( 1,  '170141183460469231731687303715884105727' )->to_f64, 'tiny is a normal f64' );
ok( !defined r( 1, '170141183460469231731687303715884105727' )->to_f32, 'tiny is below f32' );
is( rational_text( r( -3, 6 ) ), '-1/2', 'display' );
is( rational_text( r( 8,  2 ) ), '4/1',  'display whole' );

# Given the fixtures, when read, then no row names a rational function (0 functions).
my $total = 0;
for my $file (qw(exact.tsv values.tsv values_f32.tsv)) {
    my $rows = read_rows( File::Spec->catfile( $Bin, 'fixtures', $file ) );
    ok( @{$rows} > 0, "$file decoded" );
    my @own = grep { $_->{function} =~ m/\A(?:from_int|checked_\w+|recip|to_float)\z/xms } @{$rows};
    is( scalar @own, 0, "$file has no rational function rows" );
    $total += @own;
}
note("Replayed rational rows: $total (0 generated functions)");
done_testing;

1;
