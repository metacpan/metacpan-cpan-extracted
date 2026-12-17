package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin                              ();
use Math::RiceMath::FluidFittings        ();
use Math::RiceMath::FluidFittings::Error ();

plan skip_all => 'repository checkout required for replay results'
    if !defined $ENV{RICEMATH_FLUID_FITTINGS_RESULTS}
    && !-e "$FindBin::Bin/../../.git";

my %names = (
    0  => 'cv_to_kv',
    1  => 'kv_to_cv',
    2  => 'k_to_kv',
    3  => 'kv_to_k',
    4  => 'k_to_cv',
    5  => 'cv_to_k',
    9  => 'expansion_sudden',
    22 => 'orifice_expansibility',
    23 => 'orifice_pressure_loss',
    24 => 'orifice_loss_coefficient',
    25 => 'isa_1932_nozzle_coefficient',
    26 => 'long_radius_nozzle_coefficient',
    27 => 'venturi_nozzle_coefficient',
    28 => 'nozzle_expansibility',
    29 => 'orifice_coefficient',
    30 => 'mass_flow',
    31 => 'differential_pressure',
    36 => 'orifice_quarter_circle_coefficient',
    37 => 'orifice_coefficient_from_loss',
);
my $text = do { local ( @ARGV, $/ ) = "$FindBin::Bin/../lib/Math/RiceMath/FluidFittings.pm"; <> };
my %exported = map { $_ => 1 } @Math::RiceMath::FluidFittings::EXPORT_OK;

for my $name ( map { ( $_, "${_}_f32" ) } values %names ) {
    ok( $exported{$name}, "$name is public" );
    like( $text, qr/^=head2 [^\n]* \b\Q$name\E\b/xm, "$name has POD" );
}

# Rust bits come from one run of wasm/examples/fixture_results.rs by the gate.
# Its native calls dispatch directly to the Rust core, independently of this binding.
my @rows = do { local @ARGV = $ENV{RICEMATH_FLUID_FITTINGS_RESULTS} // croak 'no results'; <> };
my %seen;
for my $line (@rows) {
    chomp $line;
    my ( $tag, $type, $id, $case, $args, $bits, $status ) = split /\t/xms, $line;
    next if $tag ne 'R' || !exists $names{$id} || $status;
    my $name = $names{$id} . ( $type eq 'f32' ? '_f32' : q{} );
    next if ( $seen{$name} // 0 ) >= 2;
    my @args = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $args;
    my $fn   = Math::RiceMath::FluidFittings->can($name);
    ok( $fn, "$name exists" ) or next;
    my $got    = $fn->(@args);
    my $want   = unpack 'd>', pack 'H*', $bits;
    my $format = $type eq 'f32' ? 'f' : 'd';
    is( pack( $format, $got ), pack( $format, $want ), "$name $case Rust bits" );
    $seen{$name}++;
}
for my $name ( map { ( $_, "${_}_f32" ) } values %names ) {
    ok( ( $seen{$name} // 0 ) >= 2, "$name has native coverage" );
}

# One error case per module: expansion, nozzle, orifice, flow, valve.
for my $case (
    [ 'expansion_sudden',           [ 0, 1 ],                          'd1' ],
    [ 'venturi_nozzle_coefficient', [ 0, 0.05 ],                       'd' ],
    [ 'orifice_loss_coefficient',   [ 0, 0.05, 0.6 ],                  'd' ],
    [ 'mass_flow',                  [ 0, 0, 0.05, 100, 998, 1e-3, 1 ], 'd' ],
    [ 'cv_to_kv',                   [-1],                              'cv' ],
    )
{
    my ( $name, $args, $field ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $fn    = Math::RiceMath::FluidFittings->can( $name . $suffix );
        my $error = dies { $fn->( @{$args} ) };
        isa_ok( $error, ['Math::RiceMath::FluidFittings::Error::InvalidInput'] );
        is( [ $error->status & 255, $error->kind_name, $error->field ],
            [ 1,                    'invalid_input',   $field ],
            "$name$suffix detail fields"
        );
        like( "$error", qr/\Q$field\E/xms, 'message includes field' );
    }
}
my $wrong = dies { Math::RiceMath::FluidFittings::cv_to_kv() };
like( $wrong, qr/expects \s 1 \s arguments/xms, 'argument count is checked' );
done_testing;
1;
