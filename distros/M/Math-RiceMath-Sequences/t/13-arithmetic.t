package main;

use strict;
use warnings;
use Test2::V0;
use File::Spec ();
use FindBin    ();
use lib File::Spec->catdir( $FindBin::Bin, 'lib' );
use Fixture qw(read_rows error_matches);
use Math::BigInt;
use Math::RiceMath::Sequences       qw(totient mobius divisor_count divisor_sigma omega big_omega);
use Math::RiceMath::Sequences::Uint ();

my $path = File::Spec->catfile( $FindBin::Bin, 'fixtures', 'values.tsv' );
my $rows = read_rows($path);
my $u64  = Math::RiceMath::Sequences::Uint->u64;

my %call = (
    totient       => sub { totient( $_[0] ) },
    mobius        => sub { mobius( $_[0] ) },
    divisor_count => sub { divisor_count( $_[0] ) },
    omega         => sub { omega( $_[0] ) },
    big_omega     => sub { big_omega( $_[0] ) },
    divisor_sigma => sub { divisor_sigma( $_[0], $_[1] ) },
);

# Given a composite with two primes above trial division, both factors contribute.
# When the recursive quotient is split, Then it must reach the same output hash.
my ( $p, $q ) = ( 1009, 1013 );
is( totient( $p * $q ),       ( $p - 1 ) * ( $q - 1 ), 'recursive quotient contributes' );
is( divisor_count( $p * $p ), 3,                       'large prime square keeps its exponent' );
is( big_omega( $p * $p ),     2,                       'large prime square counts multiplicity' );

my $replayed = 0;
for my $row ( @{$rows} ) {
    my $code = $call{ $row->{function} } or next;
    my @arg  = split /;/xms, $row->{args};
    $replayed++;
    my $got = eval { $code->(@arg) };
    my $err = $@;
    if ( defined $row->{error} ) {
        ok( error_matches( $row->{error}, $err ),
            "$row->{function}($row->{args}) error $row->{error}" )
            or diag("$err");
        next;
    }
    is( $err,   q{},       "$row->{function}($row->{args}) does not throw" );
    is( "$got", $row->{o}, "$row->{function}($row->{args})" );
    if ( $row->{function} eq 'divisor_sigma' ) {
        my $big = Math::BigInt->new( $row->{o} )->bcmp( $u64->max_u128 ) > 0;
        my $fit = dies { $u64->fit( $got, 'r' ) };
        is( defined $fit ? 1 : 0, $big ? 1 : 0, "u64 replay of divisor_sigma($row->{args})" );
    }
}
is( $replayed, 790, "replayed $replayed rows" );

# Edge inputs of the Rust unit tests.
ok( error_matches( 'InvalidInput:n', dies { totient(0) } ), 'totient(0)' );
is( mobius(1),        1,   'mobius(1)' );
is( divisor_count(1), '1', 'divisor_count(1)' );
ok( error_matches( 'Overflow', dies { divisor_sigma( 4_000_000_000, 2 ) } ), 'sigma overflow' );
is( omega(1),      0, 'omega(1)' );
is( big_omega(12), 3, 'big_omega(12)' );

done_testing;

1;
