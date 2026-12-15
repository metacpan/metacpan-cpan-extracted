package main;

use 5.020;
use strict;
use warnings;
use utf8;

use Test2::V0;
use File::Spec;
use FindBin qw($Bin);

use lib "$Bin/../lib", "$Bin/lib";
use Fixture qw(read_fixture bound float_failure);
use Math::RiceMath::Dimensional;

my $E = 'Math::RiceMath::Dimensional::Error';
my $D = 'Math::RiceMath::Dimensional::Dimension';
my $R = 'Math::RiceMath::Dimensional::Rational';

sub rat { my ( $num, $den ) = @_; return $R->new( $num, $den ) }
sub dim { my ($name) = @_; return $D->named($name) }

subtest 'Given the fixture files, when read, then the row counts match' => sub {
    my %want = ( 'exact.tsv' => 501, 'values.tsv' => 660, 'values_f32.tsv' => 660 );
    for my $file ( sort keys %want ) {
        my $rows = read_fixture( File::Spec->catfile( $Bin, 'fixtures', "$file" ) );
        is( scalar @{$rows}, $want{$file}, "$file has $want{$file} rows" );
    }
};

subtest 'Given the tolerance checks, when applied, then nan fails and a far value fails' => sub {
    my $row = { k => 4, scale => 2, o => 1, x => undef };
    is( bound( $row, 0.5, 1 ), 8, 'bound is k * (eps * scale + min)' );
    ok( Fixture::within( 1, 1 ) && !Fixture::within( 2, 1 ), 'within' );
    is( float_failure( $row, 1, 0.5, 1 ), undef, 'exact value has no failure' );
    like( float_failure( $row, 100, 0.5, 1 ), qr/route[ ]O/x, 'far value fails route O' );
};

subtest 'Given the errors, when thrown, then each has its kind and the Rust text' => sub {
    my $inv = dies { ( $E . '::InvalidInput' )->throw( name => 'l', reason => 'r' ) };
    isa_ok( $inv, [$E], 'invalid input is an Error' );
    is( [ $inv->kind, $inv->name, "$inv" ],
        [ 'InvalidInput', 'l', 'invalid input l: r' ], 'fields' );
    my $none = dies { ( $E . '::NoValue' )->throw( reason => 'r' ) };
    is( [ $none->kind, $none->message, "$none" ], [ 'NoValue', ('no value: r') x 2 ], 'fields' );
};

subtest 'Given derived dimensions, when combined, then they equal the Rust results' => sub {
    my $re
        = dim('DENSITY')
        ->product( dim('SPEED') )
        ->product( dim('LENGTH') )
        ->quotient( dim('DYNAMIC_VISCOSITY') );
    ok( $re->equals( dim('DIMENSIONLESS') ), 'Reynolds is dimensionless' );
    ok( dim('DIMENSIONLESS')->is_dimensionless && !dim('FORCE')->is_dimensionless,
        'dimensionless' );
    ok( dim('FORCE')->quotient( dim('AREA') )->equals( dim('PRESSURE') ), 'F/A' );
    ok( dim('LENGTH')->power(3)->equals( dim('VOLUME') ),                 'L^3' );
    is( [ $D->BASE_SYMBOLS ],     [qw(M L T I Θ N J)], 'symbols' );
    is( scalar( () = $D->names ), 25,                  'every named constant' );
};

subtest 'Given exponents at the i32 limits, when combined, then NoValue is thrown' => sub {
    my $big = $D->new( 2_147_483_647, 0, 0, 0, 0, 0, 0 );
    is( dies { $big->product( dim('MASS') ) }->kind, 'NoValue', 'product overflow' );
    my $low = $D->new( -2_147_483_648, 0, 0, 0, 0, 0, 0 );
    ok( dies { $low->quotient( dim('MASS') ) },         'quotient overflow' );
    ok( lives { dim('LENGTH')->power(-2_147_483_648) }, 'power of i32 min is exact' );
    ok( dies { dim('AREA')->power(2_147_483_647) },     'power overflow' );
};

subtest 'Given rationals, when built, then they are reduced' => sub {
    is( [ rat( 6, -4 )->numer, rat( 6, -4 )->denom ], [ -3, 2 ], '6/-4' );
    ok( rat( 0,                      -5 )->equals( $R->zero ),                    '0/-5 is zero' );
    ok( rat( 4,                      2 )->is_integer && !rat( 1, 2 )->is_integer, 'is_integer' );
    ok( rat( '-9223372036854775808', '-9223372036854775808' )->equals( $R->one ), 'min/min' );
    ok( $R->zero->is_zero && !$R->one->is_zero, 'is_zero' );
    my $err = dies { $R->new( 1, 0 ) };
    is( [ $err->kind, $err->name ], [ 'InvalidInput', 'divisor' ],             'zero divisor' );
    is( dies { $R->new( '-9223372036854775808', -1 ) }->kind, 'NoValue',       'min / -1' );
    is( [ rat( -3, 6 )->to_string, rat( 8, 2 )->to_string ],  [ '-1/2', '4' ], 'display' );
};

subtest 'Given rationals, when computed, then the digits equal the Rust values' => sub {
    my ( $a, $b ) = ( rat( 1, 2 ), rat( -2, 3 ) );
    my @got = map { $a->$_($b)->to_string } qw(checked_add checked_sub checked_mul checked_div);
    is( \@got,                      [ '-1/6', '7/6', '-1/3', '-3/4' ], 'add, sub, mul, div' );
    is( $b->checked_neg->to_string, '2/3',                             'neg' );
    ok( dies { $a->checked_div( $R->zero ) },                       'div by zero' );
    ok( dies { $R->from_int('-9223372036854775808')->checked_neg }, 'neg of min' );
    my $max = $R->from_int('9223372036854775807');
    is( dies { $max->checked_add( $R->one ) }->kind, 'NoValue', 'add overflow' );
    ok( $max->checked_mul( rat( 1, '9223372036854775807' ) )->equals( $R->one ), 'wide reduction' );
    is( $max->numer, '9223372036854775807', 'digits of i64 max' );
    ok( $R->one->sub_mul( rat( 2**40, 3 ), rat( 3, 2**40 ) )->equals( $R->zero ), 'fused 1 - f*p' );
    ok( rat( 5, 6 )->sub_mul( rat( 1, 2 ), rat( 1, 3 ) )->equals( rat( 2, 3 ) ),  '5/6 - 1/6' );
};

done_testing;
1;
