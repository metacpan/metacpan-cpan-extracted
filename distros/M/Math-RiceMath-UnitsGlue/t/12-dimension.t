package main;

use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use File::Spec;
use lib "$Bin/lib";
use Fixture                   qw(read_rows float_checks exact_checks code parse_number);
use Math::RiceMath::UnitsGlue qw(Dimension Error);

my $d = Dimension();
my $e = Error();
is( $d->BASE_COUNT, 7,                       'seven SI bases' );
is( $d->BASE_UNITS, [qw(kg m s A K mol cd)], 'base symbols in exponent order' );

# Given SI dimensions, when combined, then the Rust derived dimensions result.
is( $d->new( 1, 2, 3, 4, 5, 6, 7 )->{exponents}, [ 1 .. 7 ], 'fixed SI order' );
ok( $d->new()->is_dimensionless,  'default is dimensionless' );
ok( !$d->FORCE->is_dimensionless, 'force is not dimensionless' );
is( $d->LENGTH->powi(3),                           $d->VOLUME,   'integer power' );
is( $d->FORCE->div( $d->AREA ),                    $d->PRESSURE, 'force per area' );
is( $d->ENERGY->div( $d->TIME ),                   $d->POWER,    'energy per time' );
is( $d->SPEED->mul( $d->TIME ),                    $d->LENGTH,   'speed times time' );
is( $d->AREA->pow_ratio( 1, 2 ),                   $d->LENGTH,   'square root' );
is( $d->VOLUME->pow_ratio( 2, 3 ),                 $d->AREA,     'rational power' );
is( $d->AREA->pow_ratio( -3, -2 ),                 $d->VOLUME,   'negative ratio' );
is( $d->LENGTH->powi(-2147483648)->{exponents}[1], -2147483648,  'i32 minimum' );
is( $d->LENGTH->powi(2147483647)->{exponents}[1],   2147483647,  'i32 maximum' );

# Given invalid or overflowing operations, when evaluated, then typed errors survive die.
my @bad = (
    [ sub { $d->LENGTH->pow_ratio( 1, 0 ) }, 'InvalidInput', 'q' ],
    [ sub { $d->LENGTH->pow_ratio( 1, 2 ) }, 'InvalidInput', 'self' ],
    [ sub { $d->LENGTH->pow_ratio( -2147483648, -1 ) },                  'NoValue' ],
    [ sub { $d->AREA->pow_ratio( 2147483647, 2 ) },                      'NoValue' ],
    [ sub { $d->AREA->powi(2147483647) },                                'NoValue' ],
    [ sub { $d->new( 2147483647, 0, 0, 0, 0, 0, 0 )->mul( $d->MASS ) },  'NoValue' ],
    [ sub { $d->new( -2147483648, 0, 0, 0, 0, 0, 0 )->div( $d->MASS ) }, 'NoValue' ],
);
for my $case (@bad) {
    my ( $run, $kind, $name ) = @{$case};
    my $ok  = eval { $run->(); 1 };
    my $err = $@;
    ok( !$ok, 'operation throws' );
    isa_ok( $err, [ "${e}::$kind", $e ] );
    is( $err->kind, $kind, 'variant kind' );
    is( $err->name, $name, 'argument name' ) if defined $name;
}
my @errors = (
    [ 'InvalidInput', { name     => 'l', reason => 'r' }, 'invalid input l: r', 'InvalidInput:l' ],
    [ 'Syntax',       { position => 3,   reason => 'r' }, 'syntax error at byte 3: r', 'Syntax@3' ],
    [ 'UnknownUnit',  { position => 0 }, 'unknown unit at byte 0', 'UnknownUnit@0' ],
    [   'PrefixNotAllowed', { position => 1 },
        'the unit at byte 1 takes no prefix', 'PrefixNotAllowed@1'
    ],
    [   'AffineInCompound',
        { position => 2 },
        'the affine unit at byte 2 is in a compound expression (use delta_degC or delta_degF)',
        'AffineInCompound@2'
    ],
    [   'DimensionMismatch',
        { from => $d->LENGTH, to => $d->TIME },
        'dimension mismatch: [0, 1, 0, 0, 0, 0, 0] and [0, 0, 1, 0, 0, 0, 0]',
        'DimensionMismatch'
    ],
    [ 'NoValue', { reason => 'r' }, 'no value: r', 'NoValue' ],
);
for my $case (@errors) {
    my ( $kind, $fields, $text, $code ) = @{$case};
    my $err = "${e}::$kind"->new( %{$fields} );
    is( "$err",        $text, 'Rust Display text' );
    is( $err->message, $text, 'message accessor' );
    is( code($err),    $code, 'fixture error code' );
    for my $field ( sort keys %{$fields} ) {
        is( $err->$field(), $fields->{$field}, 'variant field' );
    }
    my $ok = eval { $err->throw; 1 };
    ok( !$ok, 'throw fails' );
    is( $@, $err, 'throw preserves object' );
}

# Given generated files, when decoded, then text stays exact and missing values stay absent.
my $total = 0;
for my $file (qw(exact.tsv values.tsv values_f32.tsv)) {
    my $rows = read_rows( File::Spec->catfile( $Bin, 'fixtures', $file ) );
    ok( @{$rows} > 0, "$file decoded" );
    my @dimension
        = grep { $_->{function} =~ m/\A(?:dimension|mul|div|powi|pow_ratio)\z/xms } @{$rows};
    is( scalar @dimension, 0, "$file has no dimension function rows" );
    $total += @dimension;
    for my $row ( @{$rows} ) {
        next if defined $row->{error};
        if ( exists $row->{o} ) {
            ok( float_checks( $row, $row->{o}, $file eq 'values_f32.tsv' ), 'oracle within bound' );
        }
        else { ok( exact_checks( $row, $row->{value} ), 'exact oracle text' ); }
    }
}
note("Replayed dimension rows: $total (0 generated functions)");
my $row = { o => 1, scale => 1, k => 4 };
ok( !float_checks( $row, 2,                   0 ), 'reject out of tolerance' );
ok( !float_checks( $row, parse_number('nan'), 0 ), 'reject NaN' );
ok( !float_checks( $row, parse_number('inf'), 1 ), 'reject infinity' );
ok( !exact_checks( { value => '1/2' }, '2/4' ), 'exact text required' );
is( parse_number('-'),    undef,                'missing parse_number' );
is( parse_number('-inf'), -parse_number('inf'), 'negative infinity' );
done_testing;

1;
