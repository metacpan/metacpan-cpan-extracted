package main;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use File::Spec;
use File::Temp                  qw(tempdir);
use Cwd                         qw(abs_path);
use FindBin                     qw($Bin);
use Math::RiceMath::HtConv      ();
use Math::RiceMath::HtConv::FFI ();
require Test2::V0;
Test2::V0->import();

plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' );

my $pm = File::Spec->catfile( $Bin, '..', 'lib', 'Math', 'RiceMath', 'HtConv.pm' );
open my $pm_fh, '<', $pm or croak "Cannot open $pm: $!";
my $text = do { local $/ = undef; <$pm_fh> };
close $pm_fh or croak "Cannot close $pm: $!";

# Two valid input sets for each function of this part, in the order of its arguments.
my %inputs = (
    hausen_nusselt                               => [ [ 1000, 0.7, 0.01 ],   [ 500, 5, 0.02 ] ],
    sieder_tate_laminar_nusselt                  => [ [ 1000, 1, 0.008, 1 ], [ 800, 5, 0.01, 2 ] ],
    vdi_laminar_mean_nusselt_t                   => [ [ 1000, 0.7, 0.01 ],   [ 500, 5, 0.02 ] ],
    shah_entry_mean_nusselt_t                    => [ [ 1000, 0.7, 0.01 ],   [ 500, 5, 0.02 ] ],
    shah_london_rectangular_nusselt_t            => [ [0.5],                 [0.25] ],
    shah_london_rectangular_nusselt_h1           => [ [0.5],                 [0.25] ],
    rectangular_hydraulic_diameter               => [ [ 2, 1 ],              [ 0.3, 0.1 ] ],
    dittus_boelter_nusselt                       => [ [ 1e4, 0.7, 0 ],       [ 2e4, 7, 1 ] ],
    gnielinski_nusselt                           => [ [ 1e4, 0.7, 0.03 ],    [ 2e4, 7, 0.02 ] ],
    petukhov_friction_factor                     => [ [1e4],                 [1e5] ],
    haaland_friction_factor                      => [ [ 1e5, 0.001 ], [ 5e4, 0.0001 ] ],
    swamee_jain_friction_factor                  => [ [ 1e5, 0.001 ], [ 5e4, 0.0001 ] ],
    colebrook_friction_factor                    => [ [ 1e5, 0.001 ], [ 5e4, 0.0001 ] ],
    churchill_chu_vertical_plate_nusselt         => [ [ 1e5, 0.7 ],   [ 1e6, 7 ] ],
    churchill_chu_vertical_plate_laminar_nusselt => [ [ 1e5, 0.7 ],   [ 1e6, 7 ] ],
    churchill_chu_horizontal_cylinder_nusselt    => [ [ 1e5, 0.7 ],   [ 1e6, 7 ] ],
    churchill_sphere_natural_nusselt             => [ [ 1e5, 0.7 ],   [ 1e6, 7 ] ],
    mixed_convection_nusselt                     => [ [ 10, 5, 3, 1 ],  [ 20, 8, 3.5, 0 ] ],
    richardson_number                            => [ [ 1e6, 1e3 ],     [ 1e5, 500 ] ],
    popiel_churchill_vertical_cylinder_nusselt   => [ [ 1e6, 0.7, 10 ], [ 1e5, 7, 5 ] ],
    kuehn_goldstein_horizontal_cylinder_nusselt  => [ [ 1e6, 0.7 ],     [ 1e5, 7 ] ],
    zukauskas_tube_bank_nusselt  => [ [ 0, 1e4, 0.7, 0.7, 1.5 ], [ 1, 2e4, 7, 5, 1.2 ] ],
    zukauskas_row_correction     => [ [ 0, 5 ],                  [ 1, 10 ] ],
    tube_bank_max_velocity_ratio => [ [ 0, 2, 2 ],               [ 1, 3, 2 ] ],
);
my %arg_names;
while ( $text =~ /^ [ ] (\w+), [ ] \w+ [ ] takes [ ] \(([^)]+)\)/xmsg ) {
    $arg_names{$1} = [ split /, [ ]/xms, $2 ];
}
is( [ sort keys %arg_names ], [ sort keys %inputs ], 'POD lists exactly the 24 functions' );

# One literal of the Rust core call: integer codes become the enum, flag or unsigned value.
sub literal {
    my ( $arg, $value, $type ) = @_;
    return $value ? 'TubeLayout::Staggered' : 'TubeLayout::Aligned' if $arg eq 'layout';
    return $value ? 'HeatFlow::FromFluid'   : 'HeatFlow::ToFluid'   if $arg eq 'heat_flow';
    return $value ? 'true'                  : 'false'               if $arg eq 'assisting';
    return "${value}_u32" if $arg eq 'rows';
    return "${value}_$type";
}
my @cases;
for my $name ( sort keys %inputs ) {
    for my $single ( 0, 1 ) {
        push @cases, [ $name, $single, $_ ] for @{ $inputs{$name} };
    }
}

# The expected bits come from one run of the Rust core functions (cargo, offline).
# f32 values are compared as single-precision words through pack 'f'.
sub core_bits {
    my ($cases) = @_;
    my $dir     = tempdir( CLEANUP => 1 );
    my $source  = File::Spec->catfile( $dir, 'core.rs' );
    my $program = 'use ricemath_ht_conv::{internal_laminar::*, internal_turbulent::*, '
        . "natural_external::*, tube_bank::*, HeatFlow, TubeLayout}; fn main() {\n";
    for my $case ( @{$cases} ) {
        my ( $name, $single, $values ) = @{$case};
        my $type  = $single ? 'f32' : 'f64';
        my @names = @{ $arg_names{$name} };
        my $call  = join q{,}, map { literal( $names[$_], $values->[$_], $type ) } 0 .. $#names;
        my $value = $name eq 'rectangular_hydraulic_diameter' ? q{} : '.value';
        $program .= qq{println!("{:016x}", ${name}::<$type>($call).unwrap()$value.to_bits());\n};
    }
    $program .= "}\n";
    open my $fh, '>', $source or croak "Cannot open $source: $!";
    print {$fh} $program;
    close $fh or croak "Cannot close $source: $!";
    my $manifest = File::Spec->catfile( $dir, 'Cargo.toml' );
    my $root     = abs_path( File::Spec->catdir( $Bin, '..', '..' ) );
    open my $toml, '>', $manifest or croak "Cannot open $manifest: $!";
    print {$toml}
        qq{[workspace]\n[package]\nname = "perl-core-proof"\nversion = "0.0.0"\nedition = "2024"\n[[bin]]\nname = "core"\npath = "core.rs"\n[dependencies]\nricemath-ht-conv = { path = "$root" }\n};
    close $toml or croak "Cannot close $manifest: $!";
    open my $out, '-|', 'nice', '-n', '10', 'cargo', 'run', '--offline', '--quiet', '-j', '2',
        '--manifest-path', $manifest
        or croak 'Cannot run Rust reference';
    my @bits = <$out>;
    close $out or croak 'Rust reference execution failed';
    chomp @bits;
    return \@bits;
}
my $bits = core_bits( \@cases );
for my $case (@cases) {
    my ( $name, $single, $values ) = @{$case};
    my $public   = $name . ( $single ? '_f32' : q{} );
    my $result   = Math::RiceMath::HtConv->can($public)->( @{$values} );
    my $expected = reverse pack 'H*', substr shift( @{$bits} ), $single ? -8 : -16;
    is( pack( $single ? 'f<' : 'd<', $result->{value} ),
        $expected, "$public Rust bits (@{$values})" );
}

# One error case per module: a negative first float argument is invalid input.
my %error_case = (
    internal_laminar   => [ 'hausen_nusselt',                   [ -1, 1, 0.01 ], 257, 're', 0 ],
    internal_turbulent => [ 'gnielinski_nusselt',               [ -1, 1, 0.03 ], 257, 're', 0 ],
    natural_external   => [ 'churchill_sphere_natural_nusselt', [ -1, 0.7 ],     257, 'ra', 1 ],
    tube_bank          => [ 'zukauskas_tube_bank_nusselt', [ 0, -1, 1, 1, 1.5 ], 513, 're', 0 ],
);
for my $module ( sort keys %error_case ) {
    my ( $name, $values, $status, $field, $at_least ) = @{ $error_case{$module} };
    for my $public ( $name, "${name}_f32" ) {
        my $err = eval { Math::RiceMath::HtConv->can($public)->( @{$values} ); 1 } ? undef : $@;
        isa_ok( $err, ['Math::RiceMath::HtConv::Error::InvalidInput'], "$module $public" );
        my %expected = (
            status    => $status,
            kind      => 1,
            kind_name => 'invalid_input',
            position  => ( $status >> 8 ) - 1,
            field     => $field,
            reason    => 'must be finite and ' . ( $at_least ? 'at least 0' : 'greater than 0' ),
            map { $_ => undef } qw(expected found index expected_value found_value)
        );
        is( { map { $_ => $err->$_ } keys %expected }, \%expected, "$public detail" );
    }
}
my $rows_err = eval { Math::RiceMath::HtConv::zukauskas_row_correction( 0, 0 ); 1 } ? undef : $@;
isa_ok( $rows_err, ['Math::RiceMath::HtConv::Error::InvalidInput'], 'rows of zero' );
is( [ $rows_err->field, $rows_err->status ], [ 'rows', 513 ], 'rows of zero detail' );
my $flag_err
    = eval { Math::RiceMath::HtConv::mixed_convection_nusselt( 10, 5, 3, 2 ); 1 }
    ? undef
    : $@;
is( [ $flag_err->field, $flag_err->status ], [ 'assisting', 1025 ], 'assisting code detail' );

like( $text, qr/^ [ ] .* \b \Q$_\E (?: [,\s] | $ )/xms, "POD for $_" )
    for @Math::RiceMath::HtConv::EXPORT_OK;
done_testing();
1;
