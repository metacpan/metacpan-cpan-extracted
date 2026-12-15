package main;

use strict;
use warnings;
use Test2::V0;
use File::Spec ();
use FindBin    ();
use lib File::Spec->catdir( $FindBin::Bin, 'lib' );
use Fixture                          qw(read_rows error_matches);
use Math::RiceMath::Sequences::Error ();
use Math::RiceMath::Sequences::Uint  ();

# Replay: Uint has no function rows of its own; every row of the file must still parse.
my $path = File::Spec->catfile( $FindBin::Bin, 'fixtures', 'values.tsv' );
my $rows = read_rows($path);
is( scalar @{$rows}, 2698, 'the reader gives all 2698 fixture rows' );
is( scalar( grep { $_->{function} eq 'Uint' } @{$rows} ), 0, 'Uint has 0 fixture rows' );

# Edge input of the Rust unit test fit_refuses_a_value_above_the_type.
my $u64  = Math::RiceMath::Sequences::Uint->u64;
my $u128 = Math::RiceMath::Sequences::Uint->u128;
is( $u64->fit( '18446744073709551615', 'r' ) . q{}, '18446744073709551615', 'fit u64 max' );
my $err = dies { $u64->fit( '18446744073709551616', 'r' ) };
ok( error_matches( 'Overflow', $err ), 'fit refuses 2^64 for u64 with Overflow' );
is( "$err", 'overflow: r', 'the text of the Rust Display' );
is( $u128->fit( '340282366920938463463374607431768211455', 'r' ) . q{},
    '340282366920938463463374607431768211455',
    'fit u128 max'
);
my $ones = $u64->max_u128->as_bin;
$ones =~ s/\A0b//xms;
is( $ones,                  '1' x $u64->bits, 'MAX_U128 has BITS ones' );
is( $u64->to_u128(7) . q{}, '7',              'to_u128 is exact' );

# Error classes.
my $inv
    = dies { Math::RiceMath::Sequences::Error::InvalidInput->throw( name => 'n', reason => 'r' ) };
is( "$inv", 'invalid input n: r', 'InvalidInput text' );
ok( error_matches( 'InvalidInput:n', $inv ), 'InvalidInput name' );
is( $inv->kind, 'InvalidInput', 'kind' );
my $nv = dies { Math::RiceMath::Sequences::Error::NoValue->throw( reason => 'r' ) };
is( "$nv", 'no value: r', 'NoValue text' );

done_testing;

1;
