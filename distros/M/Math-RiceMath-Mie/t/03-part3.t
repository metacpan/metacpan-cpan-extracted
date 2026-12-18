package main;

use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use FindBin;
use Math::RiceMath::Mie ();

my $native = eval { Math::RiceMath::Mie::FFI::library_path() };
plan( skip_all => 'No native library: set RICEMATH_MIE_LIB to its path' )
    if !defined $native && !( $ENV{RICEMATH_MIE_LIB} // q{} );

my @M        = ( 1.5, 0.125 );
my @ANGLE    = ( [ 0.5, \@M, 0.25 ], [ 2, \@M, 0.25 ] );
my @RAYLEIGH = ( [ 0.1, \@M ], [ 0.5, \@M ] );

# Two valid inputs per function.
my %INPUT = (
    (   map { $_ => \@ANGLE }
            qw(mueller_s11 mueller_s12 mueller_s33 mueller_s34 phase_function linear_polarization)
    ),
    (   map { $_ => \@RAYLEIGH }
            qw(rayleigh_q_sca rayleigh_q_abs rayleigh_q_ext rayleigh_q_back rayleigh_q_ext_second_order)
    ),
    henyey_greenstein_phase        => [ [ 0.5, 0.25 ],    [ -0.3, -0.5 ] ],
    henyey_greenstein_sample       => [ [ 0.5, 0.25 ],    [ -0.3, 0.75 ] ],
    rayleigh_phase                 => [ [0.25],           [-0.5] ],
    rayleigh_phase_sample          => [ [0.25],           [0.75] ],
    size_parameter                 => [ [ 1, 0.5, 1.33 ], [ 0.1, 0.55, 1 ] ],
    relative_index                 => [ [ \@M, 1.33 ],    [ [ 1.2, 0 ], 1 ] ],
    cross_section                  => [ [ 2, 1.5 ],       [ 0.5, 0.25 ] ],
    radius_from_size_parameter     => [ [ 2, 0.5, 1 ],    [ 1, 0.55, 1.33 ] ],
    wavelength_from_size_parameter => [ [ 2, 1, 1 ],      [ 1, 0.5, 1.33 ] ],
    efficiency_from_cross_section  => [ [ 3, 1.5 ],       [ 0.5, 0.25 ] ],
    mass_extinction_coefficient    => [ [ 2, 1.5, 2 ],    [ 1, 0.25, 0.5 ] ],
);

# Expected little-endian bits come from one run of each Rust core function (f64 and f32).
my %covered;
while ( my $row = <DATA> ) {
    my ( $name, $index, $hex ) = split /\s+/xms, $row;
    ( my $base = $name ) =~ s/_f32$//xms;
    my @got = Math::RiceMath::Mie->can($name)->( @{ $INPUT{$base}[$index] } );
    @got = @{ $got[0] }{qw(re im)} if ref $got[0];
    my $pack = $name =~ /_f32$/xms ? 'f<*' : 'd<*';
    is( unpack( 'H*', pack( $pack, @got ) ), $hex, "$name input $index matches Rust bits" );
    $covered{$name}++;
}
my @new = @Math::RiceMath::Mie::EXPORT_OK[ 44 .. 87 ];
is( [ sort keys %covered ],                 [ sort @new ], 'Every new export has bit checks' );
is( [ sort values %covered ],               [ (2) x 44 ],  'Two valid inputs per export' );
is( scalar @Math::RiceMath::Mie::EXPORT_OK, 88,            'Parts 2 and 3 export 88 names' );

# One error case per module keeps the class and the fields of the C detail.
my @ERRORS = (
    [ 'mueller_s11',    [ 0, \@M, 0.25 ], 'x' ],
    [ 'phase_function', [ 0, \@M, 0.25 ], 'x' ],
    [ 'rayleigh_q_sca', [ 0, \@M ],       'x' ],
    [ 'size_parameter', [ 0, 0.5, 1 ],    'radius' ],
    [ 'rayleigh_phase', [2],              'mu' ],
);
for my $case (@ERRORS) {
    my ( $name, $args, $field ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $error = dies { Math::RiceMath::Mie->can( $name . $suffix )->( @{$args} ) };
        isa_ok( $error, ['Math::RiceMath::Mie::Error::InvalidInput'], "$name$suffix" );
        is( [ $error->kind_name, $error->field ],
            [ 'invalid_input',   $field ],
            "$name$suffix detail"
        );
        ok( length $error->reason, "$name$suffix keeps the C reason" );
    }
}

open my $pod, '<', "$FindBin::Bin/../lib/Math/RiceMath/Mie.pm" or croak "Cannot open POD: $!";
my $text = do { local $/ = undef; <$pod> };
close $pod or croak "Cannot close POD: $!";
like( $text, qr/\b\Q$_\E\(/xms, "$_ has POD" ) for @Math::RiceMath::Mie::EXPORT_OK;
done_testing();

1;

__DATA__
mueller_s11 0 4100ca3279df493f
mueller_s11 1 56799a4966e3e83f
mueller_s12 0 1b819aa6809046bf
mueller_s12 1 008e13622a1cd0bf
mueller_s33 0 e25f90b60d51393f
mueller_s33 1 75b67c3e9412e33f
mueller_s34 0 10b83ad997bdd23e
mueller_s34 1 604b594ae89fdb3f
phase_function 0 beef316f20c3b03f
phase_function 1 208e6c55a720aa3f
linear_polarization 0 d7834d8474e8eb3f
linear_polarization 1 0231d7dea0b6d43f
henyey_greenstein_phase 0 c4acaea4c88eae3f
henyey_greenstein_phase 1 ae0cd1afd166ba3f
henyey_greenstein_sample 0 000000000000d03f
henyey_greenstein_sample 1 7b6e503214f6b73f
rayleigh_phase 0 c8cb7c97da3bb03f
rayleigh_phase 1 fb2bed663d19b33f
rayleigh_phase_sample 0 c0c4e6d30413e3bf
rayleigh_phase_sample 1 c0c4e6d30413e33f
size_parameter 0 a10ecc0d99b63040
size_parameter 1 e27dd46b4247f23f
relative_index 0 b920e3828c0bf23ff680d903660fb83f
relative_index 1 333333333333f33f0000000000000000
cross_section 0 bbb2ccbe3a462c40
cross_section 1 182d4454fb21b93f
radius_from_size_parameter 0 83c8c96d305fc43f
radius_from_size_parameter 1 2b6a997950d9b03f
wavelength_from_size_parameter 0 182d4454fb210940
wavelength_from_size_parameter 1 a10ecc0d99b61040
efficiency_from_cross_section 0 04b6b7e79529db3f
efficiency_from_cross_section 1 83c8c96d305f0440
mass_extinction_coefficient 0 000000000000e03f
mass_extinction_coefficient 1 0000000000001840
rayleigh_q_sca 0 a28235d7cec0f93e
rayleigh_q_sca 1 f2d1b47ddc6f8f3f
rayleigh_q_abs 0 b65500ec0280993f
rayleigh_q_abs 1 236b00a703e0bf3f
rayleigh_q_ext 0 1723b61f7386993f
rayleigh_q_ext 1 b1825b9bffe6c13f
rayleigh_q_back 0 f92168219b50033f
rayleigh_q_back 1 769d475ee593973f
rayleigh_q_ext_second_order 0 c600286accaa993f
rayleigh_q_ext_second_order 1 33c9cbbe14fdc33f
mueller_s11_f32 0 cdfb4e3a
mueller_s11_f32 1 331b473f
mueller_s12_f32 0 098434ba
mueller_s12_f32 1 52e180be
mueller_s33_f32 0 6c88ca39
mueller_s33_f32 1 a394183f
mueller_s34_f32 0 f0ec9536
mueller_s34_f32 1 43ffdc3e
phase_function_f32 0 0419863d
phase_function_f32 1 3c05513d
linear_polarization_f32 0 a5435f3f
linear_polarization_f32 1 05b5a53e
henyey_greenstein_phase_f32 0 4576743d
henyey_greenstein_phase_f32 1 9236d33d
henyey_greenstein_sample_f32 0 0000803e
henyey_greenstein_sample_f32 1 d0b0bf3d
rayleigh_phase_f32 0 d4de813d
rayleigh_phase_f32 1 ebc9983d
rayleigh_phase_sample_f32 0 279818bf
rayleigh_phase_sample_f32 1 2798183f
size_parameter_f32 0 c9b48541
size_parameter_f32 1 133a923f
relative_index_f32 0 645c903f307bc03d
relative_index_f32 1 9a99993f00000000
cross_section_f32 0 d6316241
cross_section_f32 1 db0fc93d
radius_from_size_parameter_f32 0 83f9223e
radius_from_size_parameter_f32 1 83ca863d
wavelength_from_size_parameter_f32 0 db0f4940
wavelength_from_size_parameter_f32 1 c9b48540
efficiency_from_cross_section_f32 0 af4cd93e
efficiency_from_cross_section_f32 1 83f92240
mass_extinction_coefficient_f32 0 0000003f
mass_extinction_coefficient_f32 1 0000c040
rayleigh_q_sca_f32 0 7606ce37
rayleigh_q_sca_f32 1 e27e7b3c
rayleigh_q_abs_f32 0 1700cc3c
rayleigh_q_abs_f32 1 1c00ff3d
rayleigh_q_ext_f32 0 9933cc3c
rayleigh_q_ext_f32 1 fc370f3e
rayleigh_q_back_f32 0 d9841a38
rayleigh_q_back_f32 1 299fbc3c
rayleigh_q_ext_second_order_f32 0 6356cd3c
rayleigh_q_ext_second_order_f32 1 a5e81f3e
