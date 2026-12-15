package main;

use strict;
use warnings;

require Test2::V0;
use FindBin qw($Bin);
use File::Spec;
use lib File::Spec->catdir( $Bin, 'lib' );
use Fixture qw(read_fixture parse_args);
use Math::RiceMath::FiniteFieldsCodes;
use Math::RiceMath::FiniteFieldsCodes::Field qw(is_prime);

my $values = File::Spec->catfile( $Bin, 'fixtures', 'values.tsv' );
my @rows   = grep { $_->{function} eq 'field::is_prime' } @{ read_fixture($values) };
Test2::V0::is( scalar @rows, 14, 'is_prime fixture rows found' );

for my $row (@rows) {
    my $arg  = parse_args( $row->{args} );
    my $want = $row->{out} eq 'value=true' ? 1 : 0;
    Test2::V0::is( is_prime( $arg->{n} ), $want, "is_prime($arg->{n})" );
}

Test2::V0::is( is_prime(4_294_967_291), 1, 'largest u32 prime' );
Test2::V0::is( is_prime(3_215_031_751), 0, 'strong pseudoprime to 2, 3, 5, 7' );

my $err = eval { Math::RiceMath::FiniteFieldsCodes::Fp->new(9); 1 } ? undef : $@;
Test2::V0::isa_ok( $err, ['Math::RiceMath::FiniteFieldsCodes::Error::InvalidInput'], 'Fp->new(9)' );
Test2::V0::is( "$err", 'invalid input p: must be a prime',                'Display text' );
Test2::V0::is( Math::RiceMath::FiniteFieldsCodes::Fp->new(7)->modulus, 7, 'modulus' );

my $f = Math::RiceMath::FiniteFieldsCodes::Factor->new( len => 2, coeffs => [ 1, 1, 0 ] );
Test2::V0::is( $f->poly, [ 1, 1 ], 'Factor poly' );
Test2::V0::is( Math::RiceMath::FiniteFieldsCodes::BinaryDecoded->new( errors => 2 )->errors,
    2, 'BinaryDecoded errors' );
Test2::V0::is( Math::RiceMath::FiniteFieldsCodes::Error::NoInverse->new . q{},
    'no inverse', 'NoInverse' );

Test2::V0::done_testing();

1;
