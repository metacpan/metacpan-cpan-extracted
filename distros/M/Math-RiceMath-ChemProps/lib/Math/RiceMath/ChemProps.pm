package Math::RiceMath::ChemProps;

use strict;
use warnings;

use Exporter 'import';
use Math::RiceMath::ChemProps::Error ();
use Math::RiceMath::ChemProps::FFI   ();
use Symbol                           qw(qualify_to_ref);

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = ();
our %SPEC;

# Names (C function rm_chemprops_<name>[_f32]) and arguments: name:N array of N, name* list, name$ text.
my @TABLE = (
    [ 'is_inchikey',                             'key$' ],
    [ 'cg_tc cg_pc cg_vc cg_tb cg_tm cg_omega',  'sum' ],
    [ 'rackett_volume',                          'tc pc zra t' ],
    [ 'rackett_volume_ref',                      'tc zra t_ref v_ref t' ],
    [ 'costald_volume',                          'tc v_star omega t' ],
    [ 'dippr_100 dippr_101 dippr_104 dippr_107', 'c:5 t' ],
    [ 'dippr_102 dippr_105',                     'c:4 t' ],
    [ 'dippr_106',                               'c:5 tc t' ],
    [ 'group_sum',                               'counts* values*' ],
    [ 'joback_tb joback_tm joback_vc joback_hf joback_gf joback_hvap joback_hfus', 'sum' ],
    [ 'joback_tc',                                                                 'tb sum' ],
    [ 'joback_pc',                                                                 'atoms sum' ],
    [ 'joback_cp',                                                                 'sums:4 t' ],
    [ 'joback_viscosity',                                                          'mw sums:2 t' ],
    [ 'lydersen_tc',                                                               'tb sum' ],
    [ 'lydersen_pc',                                                               'mw sum' ],
    [ 'lydersen_vc',                                                               'sum' ],
    [ 'nasa7_cp_r nasa7_h_rt nasa7_s_r',                                           'a:7 t' ],
    [ 'nasa9_cp_r nasa9_h_rt nasa9_s_r',                                           'a:9 t' ],
    [ 'shomate_cp shomate_enthalpy shomate_entropy',                               'c:8 t' ],
    [ 'letsou_stiel_viscosity',                            'tc pc omega mw t' ],
    [ 'chapman_enskog_viscosity',                          'mw sigma eps_k t' ],
    [ 'sato_riedel_conductivity',                          'tc tb mw t' ],
    [ 'eucken_conductivity eucken_modified_conductivity',  'mw cv eta' ],
    [ 'antoine_pressure',                                  'a b c t' ],
    [ 'antoine_temperature',                               'a b c p' ],
    [ 'wagner_pressure wagner36_pressure',                 'coef:4 tc pc t' ],
    [ 'parse_record',                                      'line$' ],
    [ 'record_eval',                                       'record@ t' ],
    [ 'lee_kesler_pressure ambrose_walton_pressure',       'tc pc omega t' ],
    [ 'acentric_factor',                                   'pc psat' ],
    [ 'lee_kesler_acentric riedel_enthalpy chen_enthalpy', 'tc pc tb' ],
    [ 'watson_enthalpy',                                   'tc t_ref h_ref n t' ],
    [ 'pitzer_enthalpy',                                   'tc omega t' ],
);

for my $row (@TABLE) {
    my @specs = split q{ }, $row->[1];
    for my $name ( split q{ }, $row->[0] ) {
        $SPEC{$name} = \@specs;
        for my $twin ( [ $name, 'double' ], [ $name . '_f32', 'float' ] ) {
            my ( $perl_name, $real ) = @{$twin};
            my $c_name = 'rm_chemprops_' . $perl_name;
            *{ qualify_to_ref( $perl_name, __PACKAGE__ ) } = sub {
                return Math::RiceMath::ChemProps::FFI::call( $c_name, $real, \@specs, @_ );
            };
            push @EXPORT_OK, $perl_name;
        }
    }
}

1;

__END__

=head1 NAME

Math::RiceMath::ChemProps - Chemical property calculations (vapor pressure, density, viscosity, heat capacity and more) from a verified Rust core

=head1 VERSION

This document describes version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::ChemProps qw(antoine_pressure group_sum rackett_volume);

    # Invented inputs show the API. They are not property data for a fluid.
    printf "Antoine pressure: %.6f\n", antoine_pressure( 4.5, 1500, -60, 400 );
    printf "Group sum: %.6f\n", group_sum( [ 2, 1 ], [ 10, 5 ] );
    printf "Rackett volume: %.9f m^3/mol\n", rackett_volume( 600, 5e6, 0.25, 300 );

    # A bad input throws an error object.
    my $ok = eval { antoine_pressure( 4.5, 1500, -60, 0 ); 1 };
    my $error = $@;
    if ( !$ok && ref $error && $error->isa('Math::RiceMath::ChemProps::Error::InvalidInput') ) {
        printf "Caught %s: %s\n", $error->kind_name, $error->field;
    }

=head1 DESCRIPTION

C<Math::RiceMath::ChemProps> calculates the properties of chemicals. It has
correlations for vapor pressure (Antoine, Wagner, Lee-Kesler, Ambrose-Walton),
liquid density (Rackett, COSTALD), the DIPPR equations, group-contribution
methods (Joback, Lydersen, Constantinou-Gani), NASA and Shomate thermodynamic
polynomials, viscosity, thermal conductivity, and enthalpy of vaporization.

The module has no formulas of its own. It calls the verified Rust core through
the C<ricemath-chem-props-capi> C shared library with L<FFI::Platypus>. The
project publishes prebuilt binaries at
L<https://github.com/ricemath/ricemath-chem-props/releases>. You can also set
C<RICEMATH_CHEM_PROPS_LIB> to the path of the shared library.

All coefficients are inputs of the caller. The module has no property data.
Each function has the arguments of the Rust function of the same name. The
suffix C<_f32> calls the single-precision C entry of the function. An array
argument is an array reference. The library is found with
C<RICEMATH_CHEM_PROPS_LIB> (a path), else by the search order of
C<Math::RiceMath::ChemProps::FFI>: C<Alien::RiceMath>, the share directory,
C<FFI::CheckLib>, system directories, then C<target/release> under the
repository root.

=head1 INSTALLATION

First install the prebuilt C<ricemath-chem-props-capi> shared library from
L<https://github.com/ricemath/ricemath-chem-props/releases>. Or set
C<RICEMATH_CHEM_PROPS_LIB> to the path of the library. Then run:

    cpanm Math::RiceMath::ChemProps

The module needs Perl 5.20 or later and C<FFI::Platypus> 2.00 or later.

=head1 EXPORTS

The module exports nothing by default. Every function is in C<@EXPORT_OK>.
Name the functions that you need:

    use Math::RiceMath::ChemProps qw(antoine_pressure dippr_100);

=head1 FUNCTIONS

Arguments are positional. An array argument is an array reference of exactly
the length that the function needs. Each function has a twin with the suffix
C<_f32>. Inputs follow the domain rules of the Rust function of the same
name. Temperatures are in K, pressures in Pa, molar mass in g/mol, viscosity
in Pa s, and conductivity in W/(m K), unless the function says otherwise.

C<Compound::new> of the Rust crate has no Perl function. Use C<is_inchikey>
to check an InChIKey.

=head2 Records

C<parse_record> returns a numeric record object with the accessors
C<present>, C<form>, C<count>, C<tmin>, C<tmax>, and C<coefficients> (an array
reference of 8 doubles). It takes a UTF-8 text line in the semicolon-separated
format of the core loader. A blank or comment line returns a zeroed record
with C<present> equal to 0. C<record_eval> needs a record with C<present>
equal to 1. Form codes 0 through 11 are Antoine, Wagner25, Wagner36, Dippr100,
Dippr101, Dippr102, Dippr104, Dippr105, Dippr106, Dippr107, Nasa7, and
Shomate. A record owns its numeric fields.

=head2 acentric_factor

Tells you the acentric factor of a chemical. You need its critical pressure and its vapor pressure at 0.7 times its critical temperature.

Call form: C<my $value = acentric_factor($pc, $psat);> The twin C<acentric_factor_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<pc>: type number; critical pressure; limits: above 0

C<psat>: type number; unit unit of your numbers; vapor pressure at C<t = 0.7 tc>, in the same unit as C<pc>; limits: above 0

Return value: A Perl number (a double). The acentric factor. It has no unit.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<pc> or C<psat> is not finite or is 0 or less. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(acentric_factor);
    printf "%.10f\n", acentric_factor( 5e6, 2.5e5 );

Printed result:

    0.3010299957

=head2 acentric_factor_f32

The single-precision twin of L</acentric_factor>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 ambrose_walton_pressure

Gives a rough vapor pressure from the critical point and the acentric factor. It is another way to do what C<lee_kesler_pressure> does.

Call form: C<my $value = ambrose_walton_pressure($tc, $pc, $omega, $t);> The twin C<ambrose_walton_pressure_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<tc>: type number; unit K; critical temperature in K; limits: above 0

C<pc>: type number; unit Pa; critical pressure in Pa; limits: above 0

C<omega>: type number; acentric factor; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0, not above C<tc>

Return value: A Perl number (a double). The vapor pressure in Pa.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, C<tc>, C<pc> or C<t> is 0 or less, C<t> is above C<tc>, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(ambrose_walton_pressure);
    printf "%.10f\n", ambrose_walton_pressure( 600, 5e6, 0.25, 400 );

Printed result:

    172048.9212103893

=head2 ambrose_walton_pressure_f32

The single-precision twin of L</ambrose_walton_pressure>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 antoine_pressure

Tells you the vapor pressure of a liquid at a given temperature. You need the three Antoine numbers of the liquid.

Call form: C<my $value = antoine_pressure($a, $b, $c, $t);> The twin C<antoine_pressure_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<a>: type number; unit unit of your numbers; the Antoine numbers; limits: finite; their unit follows your source

C<b>: type number; unit unit of your numbers; the Antoine numbers; limits: finite; their unit follows your source

C<c>: type number; unit unit of your numbers; the Antoine numbers; limits: finite; their unit follows your source

C<t>: type number; unit unit of your numbers; the temperature, in the unit of your numbers; limits: finite, and C<t + c> must be above 0

Return value: A Perl number (a double). The vapor pressure, in the pressure unit of your numbers.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not a finite number, C<t + c> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(antoine_pressure);
    printf "%.10f\n", antoine_pressure( 4.5, 1500, -60, 400 );

Printed result:

    1.2252798574

=head2 antoine_pressure_f32

The single-precision twin of L</antoine_pressure>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 antoine_temperature

Tells you at which temperature a liquid has a given vapor pressure. It is the reverse of C<antoine_pressure>. You need the same three Antoine numbers.

Call form: C<my $value = antoine_temperature($a, $b, $c, $p);> The twin C<antoine_temperature_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<a>: type number; the Antoine numbers; limits: finite

C<b>: type number; the Antoine numbers; limits: finite

C<c>: type number; the Antoine numbers; limits: finite

C<p>: type number; unit unit of your numbers; the pressure, in the unit of your numbers; limits: finite, above 0

Return value: A Perl number (a double). The temperature, in the unit of your numbers.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not a finite number, C<p> is 0 or less, or no temperature with C<t + c> above 0 gives that pressure. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(antoine_temperature);
    printf "%.10f\n", antoine_temperature( 4.5, 1500, -60, 1.5 );

Printed result:

    406.9083391599

=head2 antoine_temperature_f32

The single-precision twin of L</antoine_temperature>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 cg_omega

Estimates the acentric factor of a chemical from its groups, by the Constantinou-Gani method.

Call form: C<my $value = cg_omega($sum);> The twin C<cg_omega_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<sum>: type number; the group sum; limits: finite, above 0

Return value: A Perl number (a double). The acentric factor. It has no unit.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<sum> is not finite or is 0 or less, or the result is 0 or less or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(cg_omega);
    printf "%.10f\n", cg_omega( 1.5 );

Printed result:

    0.3883859890

=head2 cg_omega_f32

The single-precision twin of L</cg_omega>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 cg_pc

Estimates the critical pressure of a chemical from its groups, by the Constantinou-Gani method.

Call form: C<my $value = cg_pc($sum);> The twin C<cg_pc_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<sum>: type number; the group sum; limits: finite

Return value: A Perl number (a double). The critical pressure in Pa.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<sum> is not finite, or the result is 0 or less or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(cg_pc);
    printf "%.10f\n", cg_pc( 1.5 );

Printed result:

    176101.7600276701

=head2 cg_pc_f32

The single-precision twin of L</cg_pc>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 cg_tb

Estimates the normal boiling point of a chemical from its groups, by the Constantinou-Gani method.

Call form: C<my $value = cg_tb($sum);> The twin C<cg_tb_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<sum>: type number; the group sum; limits: finite, above 0

Return value: A Perl number (a double). The normal boiling point in K.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<sum> is not finite or is 0 or less, or the result is 0 or less or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(cg_tb);
    printf "%.10f\n", cg_tb( 1.5 );

Printed result:

    82.8604440279

=head2 cg_tb_f32

The single-precision twin of L</cg_tb>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 cg_tc

Estimates the critical temperature of a chemical from its groups, by the Constantinou-Gani method.

Call form: C<my $value = cg_tc($sum);> The twin C<cg_tc_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<sum>: type number; the group sum; limits: finite, above 0

Return value: A Perl number (a double). The critical temperature in K.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<sum> is not finite or is 0 or less, or the result is 0 or less or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(cg_tc);
    printf "%.10f\n", cg_tc( 1.5 );

Printed result:

    73.4410841014

=head2 cg_tc_f32

The single-precision twin of L</cg_tc>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 cg_tm

Estimates the melting point of a chemical from its groups, by the Constantinou-Gani method.

Call form: C<my $value = cg_tm($sum);> The twin C<cg_tm_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<sum>: type number; the group sum; limits: finite, above 0

Return value: A Perl number (a double). The melting point in K.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<sum> is not finite or is 0 or less, or the result is 0 or less or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(cg_tm);
    printf "%.10f\n", cg_tm( 1.5 );

Printed result:

    41.5297636980

=head2 cg_tm_f32

The single-precision twin of L</cg_tm>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 cg_vc

Estimates the volume of one mole of a chemical at its critical point, by the Constantinou-Gani method.

Call form: C<my $value = cg_vc($sum);> The twin C<cg_vc_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<sum>: type number; the group sum; limits: finite

Return value: A Perl number (a double). The critical volume in m?^3/mol.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<sum> is not finite, or the result is 0 or less or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(cg_vc);
    printf "%.10f\n", cg_vc( 1.5 );

Printed result:

    0.0014956500

=head2 cg_vc_f32

The single-precision twin of L</cg_vc>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 chapman_enskog_viscosity

Estimates the viscosity of a dilute gas at a given temperature. You need the size and the stickiness of the molecule.

Call form: C<my $value = chapman_enskog_viscosity($mw, $sigma, $eps_k, $t);> The twin C<chapman_enskog_viscosity_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<mw>: type number; unit g/mol; molar mass in g/mol; limits: above 0

C<sigma>: type number; unit angstrom; molecule diameter in angstrom; limits: above 0

C<eps_k>: type number; unit K; energy ratio ??/k in K; limits: above 0

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). The viscosity in Pa s.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, an input is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(chapman_enskog_viscosity);
    printf "%.10f\n", chapman_enskog_viscosity( 28, 3.7, 90, 300 );

Printed result:

    0.0000176646

=head2 chapman_enskog_viscosity_f32

The single-precision twin of L</chapman_enskog_viscosity>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 chen_enthalpy

Tells you the heat that turns one mole of liquid into gas at the normal boiling point. It is another way to do what C<riedel_enthalpy> does.

Call form: C<my $value = chen_enthalpy($tc, $pc, $tb);> The twin C<chen_enthalpy_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<tc>: type number; unit K; critical temperature in K; limits: above 0

C<pc>: type number; unit Pa; critical pressure in Pa; limits: above 0

C<tb>: type number; unit K; normal boiling point in K; limits: above 0, below C<tc>

Return value: A Perl number (a double). The enthalpy of vaporization at C<tb> in J/mol.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, one is 0 or less, C<tb> is not below C<tc>, or the result is below 0. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(chen_enthalpy);
    printf "%.10f\n", chen_enthalpy( 600, 5e6, 400 );

Printed result:

    39391.5527383863

=head2 chen_enthalpy_f32

The single-precision twin of L</chen_enthalpy>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 costald_volume

Tells you the volume of one mole of a liquid at a given temperature. Use it when you have the COSTALD characteristic volume and the acentric factor.

Call form: C<my $value = costald_volume($tc, $v_star, $omega, $t);> The twin C<costald_volume_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<tc>: type number; unit K; critical temperature in K; limits: above 0

C<v_star>: type number; unit m?^3/mol; the characteristic volume in m?^3/mol; limits: above 0

C<omega>: type number; acentric factor; limits: finite

C<t>: type number; unit K; temperature in K. The ratio C<t / tc> must be from 0.25 to 0.95; limits: above 0

Return value: A Perl number (a double). The molar volume in m?^3/mol.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, C<tc>, C<v_star> or C<t> is 0 or less, C<t / tc> is outside 0.25 to 0.95, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(costald_volume);
    printf "%.10f\n", costald_volume( 600, 2.5e-4, 0.25, 300 );

Printed result:

    0.0000851011

=head2 costald_volume_f32

The single-precision twin of L</costald_volume>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 dippr_100

Works out a property at a temperature from a polynomial. It is a plain sum of powers of the temperature.

Call form: C<my $value = dippr_100($c, $t);> The twin C<dippr_100_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<c>: type arrayref of 5 numbers; five coefficients C<[A, B, C, D, E]>; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). The property, in the unit of your coefficients.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient or C<t> is not finite, C<t> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(dippr_100);
    printf "%.10f\n", dippr_100( [ 1, 0.01, 0, 0, 0 ], 300 );

Printed result:

    4.0000000000

=head2 dippr_100_f32

The single-precision twin of L</dippr_100>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 dippr_101

Works out a property that changes by a large factor with temperature, such as vapor pressure or viscosity of a liquid.

Call form: C<my $value = dippr_101($c, $t);> The twin C<dippr_101_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<c>: type arrayref of 5 numbers; five coefficients C<[A, B, C, D, E]>; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). The property, in the unit of your coefficients. It is always above 0.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient or C<t> is not finite, C<t> is 0 or less, or the result is 0 or less or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(dippr_101);
    printf "%.10f\n", dippr_101( [ 50, -5000, -5, 1e-5, 2 ], 300 );

Printed result:

    303.2085825868

=head2 dippr_101_f32

The single-precision twin of L</dippr_101>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 dippr_102

Works out a property of a gas, such as viscosity or thermal conductivity, at a given temperature.

Call form: C<my $value = dippr_102($c, $t);> The twin C<dippr_102_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<c>: type arrayref of 4 numbers; four coefficients C<[A, B, C, D]>; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). The property, in the unit of your coefficients.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient or C<t> is not finite, C<t> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(dippr_102);
    printf "%.10f\n", dippr_102( [ 1e-6, 0.5, 100, 0 ], 300 );

Printed result:

    0.0000129904

=head2 dippr_102_f32

The single-precision twin of L</dippr_102>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 dippr_104

Works out a property that has terms in inverse powers of the temperature, such as the second virial coefficient of a gas.

Call form: C<my $value = dippr_104($c, $t);> The twin C<dippr_104_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<c>: type arrayref of 5 numbers; five coefficients C<[A, B, C, D, E]>; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). The property, in the unit of your coefficients.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient or C<t> is not finite, C<t> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(dippr_104);
    printf "%.10f\n", dippr_104( [ 1, -100, 1e5, -1e7, 1e9 ], 300 );

Printed result:

    0.6703703704

=head2 dippr_104_f32

The single-precision twin of L</dippr_104>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 dippr_105

Works out the density of a liquid at a given temperature. You need it to stay at or below the critical temperature of your fit.

Call form: C<my $value = dippr_105($c, $t);> The twin C<dippr_105_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<c>: type arrayref of 4 numbers; four coefficients C<[A, B, C, D]>; limits: finite; C<B> and C<C> above 0

C<t>: type number; unit K; temperature in K; limits: above 0, not above C<C>

Return value: A Perl number (a double). The property, in the unit of your coefficients.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient or C<t> is not finite, C<B> or C<C> is 0 or less, C<t> is 0 or less or above C<C>, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(dippr_105);
    printf "%.10f\n", dippr_105( [ 1, 0.3, 600, 0.28 ], 300 );

Printed result:

    8.9849772749

=head2 dippr_105_f32

The single-precision twin of L</dippr_105>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 dippr_106

Works out a property that falls to zero at the critical temperature, such as the enthalpy of vaporization or the surface tension.

Call form: C<my $value = dippr_106($c, $tc, $t);> The twin C<dippr_106_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<c>: type arrayref of 5 numbers; five coefficients C<[A, B, C, D, E]>; limits: finite

C<tc>: type number; unit K; critical temperature in K; limits: finite, above 0

C<t>: type number; unit K; temperature in K; limits: above 0, not above C<tc>

Return value: A Perl number (a double). The property, in the unit of your coefficients.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient, C<tc> or C<t> is not finite, C<tc> or C<t> is 0 or less, C<t> is above C<tc>, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(dippr_106);
    printf "%.10f\n", dippr_106( [ 1e5, 0.38, 0, 0, 0 ], 600, 300 );

Printed result:

    76843.7590644006

=head2 dippr_106_f32

The single-precision twin of L</dippr_106>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 dippr_107

Works out the heat capacity of an ideal gas at a given temperature. Use it when your source gives the Aly-Lee form.

Call form: C<my $value = dippr_107($c, $t);> The twin C<dippr_107_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<c>: type arrayref of 5 numbers; five coefficients C<[A, B, C, D, E]>; limits: finite; C<C> and C<E> above 0

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). The property, in the unit of your coefficients.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient or C<t> is not finite, C<C> or C<E> is 0 or less, C<t> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(dippr_107);
    printf "%.10f\n", dippr_107( [ 3e4, 1e5, 1500, 5e4, 700 ], 300 );

Printed result:

    40503.5836364123

=head2 dippr_107_f32

The single-precision twin of L</dippr_107>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 eucken_conductivity

Estimates how well a dilute gas carries heat. You know its viscosity and its heat capacity.

Call form: C<my $value = eucken_conductivity($mw, $cv, $eta);> The twin C<eucken_conductivity_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<mw>: type number; unit g/mol; molar mass in g/mol; limits: above 0

C<cv>: type number; unit J/(mol K); heat capacity at constant volume in J/(mol K); limits: above 0

C<eta>: type number; unit Pa s; viscosity in Pa s; limits: above 0

Return value: A Perl number (a double). The thermal conductivity in W/(m K).

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, an input is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(eucken_conductivity);
    printf "%.10f\n", eucken_conductivity( 28, 20.8, 1.8e-5 );

Printed result:

    0.0253977049

=head2 eucken_conductivity_f32

The single-precision twin of L</eucken_conductivity>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 eucken_modified_conductivity

Estimates how well a dilute gas carries heat. It is a closer fit than C<eucken_conductivity> for molecules with more than one atom.

Call form: C<my $value = eucken_modified_conductivity($mw, $cv, $eta);> The twin C<eucken_modified_conductivity_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<mw>: type number; unit g/mol; molar mass in g/mol; limits: above 0

C<cv>: type number; unit J/(mol K); heat capacity at constant volume in J/(mol K); limits: above 0

C<eta>: type number; unit Pa s; viscosity in Pa s; limits: above 0

Return value: A Perl number (a double). The thermal conductivity in W/(m K).

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, an input is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(eucken_modified_conductivity);
    printf "%.10f\n", eucken_modified_conductivity( 28, 20.8, 1.8e-5 );

Printed result:

    0.0271109564

=head2 eucken_modified_conductivity_f32

The single-precision twin of L</eucken_modified_conductivity>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 group_sum

Adds up the parts of a molecule. For each kind of group you give the count and the amount that one group adds.

Call form: C<my $value = group_sum($counts, $values);> The twin C<group_sum_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<counts>: type arrayref of numbers; how many groups of each kind; limits: finite, not below 0; fractions are allowed

C<values>: type arrayref of numbers; the amount of each kind; limits: finite; the same length as C<counts>

Return value: A Perl number (a double). The sum of each count times its amount. An empty list gives 0.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A count is not finite or is below 0, the lists differ in length, a value is not finite, or the sum does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(group_sum);
    printf "%.10f\n", group_sum( [ 2, 1 ], [ 10, 5 ] );

Printed result:

    25.0000000000

=head2 group_sum_f32

The single-precision twin of L</group_sum>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 is_inchikey

Tells you if a text has the form of an InChIKey. Use it to catch a typing mistake before you look up a chemical.

Call form: C<my $flag = is_inchikey($key);> The twin C<is_inchikey_f32> takes the same arguments and gives the same result.

Inputs:

C<key>: type text; the text to check; limits: see meaning

Return value: An integer: 1 when the text has the form of an InChIKey, 0 when it has not. It does not check that the chemical exists.

Errors: None. The function gives 0 for a text of the wrong form.

Example:

    use Math::RiceMath::ChemProps qw(is_inchikey);
    print is_inchikey("AAAAAAAAAAAAAA-BBBBBBBBBB-N"), "\n";

Printed result:

    1

=head2 is_inchikey_f32

The single-precision twin of L</is_inchikey>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 joback_cp

Estimates the heat capacity of an ideal gas at a given temperature from the groups in its molecule.

Call form: C<my $value = joback_cp($sums, $t);> The twin C<joback_cp_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<sums>: type arrayref of 4 numbers; four Joback group sums for the heat-capacity terms; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). The heat capacity in J/(mol K).

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A sum or C<t> is not finite, C<t> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(joback_cp);
    printf "%.10f\n", joback_cp( [ 50, -0.1, 0.0005, -1e-6 ], 300 );

Printed result:

    33.4420000000

=head2 joback_cp_f32

The single-precision twin of L</joback_cp>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 joback_gf

Estimates the Gibbs energy of formation of an ideal gas. It tells you if a chemical forms on its own from its elements.

Call form: C<my $value = joback_gf($sum);> The twin C<joback_gf_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<sum>: type number; the Joback group sum for Gibbs energy; limits: finite

Return value: A Perl number (a double). The Gibbs energy of formation in J/mol. It can be negative.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<sum> is not finite, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(joback_gf);
    printf "%.10f\n", joback_gf( -30 );

Printed result:

    23880.0000000000

=head2 joback_gf_f32

The single-precision twin of L</joback_gf>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 joback_hf

Estimates the heat that is set free or taken in when one mole of an ideal gas forms from its elements.

Call form: C<my $value = joback_hf($sum);> The twin C<joback_hf_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<sum>: type number; the Joback group sum for enthalpy of formation; limits: finite

Return value: A Perl number (a double). The enthalpy of formation in J/mol. It can be negative.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<sum> is not finite, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(joback_hf);
    printf "%.10f\n", joback_hf( -50 );

Printed result:

    18290.0000000000

=head2 joback_hf_f32

The single-precision twin of L</joback_hf>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 joback_hfus

Estimates the heat that melts one mole of a solid at its melting point.

Call form: C<my $value = joback_hfus($sum);> The twin C<joback_hfus_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<sum>: type number; the Joback group sum for enthalpy of fusion; limits: finite

Return value: A Perl number (a double). The enthalpy of fusion in J/mol.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<sum> is not finite, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(joback_hfus);
    printf "%.10f\n", joback_hfus( 5 );

Printed result:

    4120.0000000000

=head2 joback_hfus_f32

The single-precision twin of L</joback_hfus>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 joback_hvap

Estimates the heat that turns one mole of liquid into gas at the normal boiling point.

Call form: C<my $value = joback_hvap($sum);> The twin C<joback_hvap_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<sum>: type number; the Joback group sum for enthalpy of vaporization; limits: finite

Return value: A Perl number (a double). The enthalpy of vaporization in J/mol.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<sum> is not finite, or the result is below 0 or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(joback_hvap);
    printf "%.10f\n", joback_hvap( 10 );

Printed result:

    25300.0000000000

=head2 joback_hvap_f32

The single-precision twin of L</joback_hvap>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 joback_pc

Estimates the critical pressure of a chemical. You need the number of atoms in a molecule and its group sum.

Call form: C<my $value = joback_pc($atoms, $sum);> The twin C<joback_pc_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<atoms>: type number; the number of atoms in the molecule; limits: finite, above 0

C<sum>: type number; the Joback group sum for critical pressure; limits: finite

Return value: A Perl number (a double). The critical pressure in Pa.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<atoms> or C<sum> is not finite, C<atoms> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(joback_pc);
    printf "%.10f\n", joback_pc( 10, 0.02 );

Printed result:

    6399999.9999999972

=head2 joback_pc_f32

The single-precision twin of L</joback_pc>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 joback_tb

Estimates the normal boiling point of a chemical from the groups in its molecule.

Call form: C<my $value = joback_tb($sum);> The twin C<joback_tb_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<sum>: type number; the Joback group sum for boiling point; limits: finite

Return value: A Perl number (a double). The normal boiling point in K.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<sum> is not finite, or the result is below 0 or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(joback_tb);
    printf "%.10f\n", joback_tb( 100 );

Printed result:

    298.0000000000

=head2 joback_tb_f32

The single-precision twin of L</joback_tb>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 joback_tc

Estimates the critical temperature of a chemical. You need its boiling point and its group sum.

Call form: C<my $value = joback_tc($tb, $sum);> The twin C<joback_tc_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<tb>: type number; unit K; normal boiling point in K; limits: above 0

C<sum>: type number; the Joback group sum for critical temperature; limits: finite

Return value: A Perl number (a double). The critical temperature in K.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<tb> or C<sum> is not finite, C<tb> is 0 or less, or the result is below 0 or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(joback_tc);
    printf "%.10f\n", joback_tc( 400, 0.5 );

Printed result:

    489.8958971219

=head2 joback_tc_f32

The single-precision twin of L</joback_tc>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 joback_tm

Estimates the melting point of a chemical from the groups in its molecule.

Call form: C<my $value = joback_tm($sum);> The twin C<joback_tm_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<sum>: type number; the Joback group sum for melting point; limits: finite

Return value: A Perl number (a double). The melting point in K.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<sum> is not finite, or the result is below 0 or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(joback_tm);
    printf "%.10f\n", joback_tm( 50 );

Printed result:

    172.5000000000

=head2 joback_tm_f32

The single-precision twin of L</joback_tm>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 joback_vc

Estimates the volume of one mole of a chemical at its critical point.

Call form: C<my $value = joback_vc($sum);> The twin C<joback_vc_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<sum>: type number; the Joback group sum for critical volume; limits: finite

Return value: A Perl number (a double). The critical volume in m?^3/mol.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<sum> is not finite, or the result is below 0 or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(joback_vc);
    printf "%.10f\n", joback_vc( 100 );

Printed result:

    0.0001175000

=head2 joback_vc_f32

The single-precision twin of L</joback_vc>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 joback_viscosity

Estimates the viscosity of a liquid at a given temperature from the groups in its molecule.

Call form: C<my $value = joback_viscosity($mw, $sums, $t);> The twin C<joback_viscosity_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<mw>: type number; unit g/mol; molar mass in g/mol; limits: above 0

C<sums>: type arrayref of 2 numbers; two Joback group sums for viscosity; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). The viscosity in Pa s.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, C<mw> or C<t> is 0 or less, or the result is below 0 or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(joback_viscosity);
    printf "%.10f\n", joback_viscosity( 100, [ 500, -2 ], 300 );

Printed result:

    0.0001333016

=head2 joback_viscosity_f32

The single-precision twin of L</joback_viscosity>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 lee_kesler_acentric

Estimates the acentric factor when you know the critical point and the normal boiling point. Use it when you have no vapor pressure at 0.7 times the critical temperature.

Call form: C<my $value = lee_kesler_acentric($tc, $pc, $tb);> The twin C<lee_kesler_acentric_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<tc>: type number; unit K; critical temperature in K; limits: above 0

C<pc>: type number; unit Pa; critical pressure in Pa; limits: above 0

C<tb>: type number; unit K; normal boiling point in K; limits: above 0, below C<tc>

Return value: A Perl number (a double). The acentric factor. It has no unit.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, one is 0 or less, C<tb> is not below C<tc>, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(lee_kesler_acentric);
    printf "%.10f\n", lee_kesler_acentric( 600, 5e6, 400 );

Printed result:

    0.4385597652

=head2 lee_kesler_acentric_f32

The single-precision twin of L</lee_kesler_acentric>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 lee_kesler_pressure

Gives a rough vapor pressure when you know only the critical point and the acentric factor. You need no fitted numbers.

Call form: C<my $value = lee_kesler_pressure($tc, $pc, $omega, $t);> The twin C<lee_kesler_pressure_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<tc>: type number; unit K; critical temperature in K; limits: above 0

C<pc>: type number; unit Pa; critical pressure in Pa; limits: above 0

C<omega>: type number; acentric factor; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0, not above C<tc>

Return value: A Perl number (a double). The vapor pressure in Pa.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, C<tc>, C<pc> or C<t> is 0 or less, C<t> is above C<tc>, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(lee_kesler_pressure);
    printf "%.10f\n", lee_kesler_pressure( 600, 5e6, 0.25, 400 );

Printed result:

    171107.0204056975

=head2 lee_kesler_pressure_f32

The single-precision twin of L</lee_kesler_pressure>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 letsou_stiel_viscosity

Estimates the viscosity of a liquid at a high temperature. Use it when you know the critical point and the acentric factor.

Call form: C<my $value = letsou_stiel_viscosity($tc, $pc, $omega, $mw, $t);> The twin C<letsou_stiel_viscosity_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<tc>: type number; unit K; critical temperature in K; limits: above 0

C<pc>: type number; unit Pa; critical pressure in Pa; limits: above 0

C<omega>: type number; acentric factor; limits: finite

C<mw>: type number; unit g/mol; molar mass in g/mol; limits: above 0

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). The viscosity in Pa s.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, C<tc>, C<pc>, C<mw> or C<t> is 0 or less, or the result is 0 or less (the temperature is above the range of the method). Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(letsou_stiel_viscosity);
    printf "%.10f\n", letsou_stiel_viscosity( 600, 5e6, 0.25, 100, 300 );

Printed result:

    0.0004421438

=head2 letsou_stiel_viscosity_f32

The single-precision twin of L</letsou_stiel_viscosity>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 lydersen_pc

Estimates the critical pressure of a chemical. You need its molar mass and its Lydersen group sum.

Call form: C<my $value = lydersen_pc($mw, $sum);> The twin C<lydersen_pc_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<mw>: type number; unit g/mol; molar mass in g/mol; limits: above 0

C<sum>: type number; the Lydersen group sum; limits: finite

Return value: A Perl number (a double). The critical pressure in Pa.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, C<mw> is 0 or less, or the result is 0 or less or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(lydersen_pc);
    printf "%.10f\n", lydersen_pc( 100, 5 );

Printed result:

    355331.8183731011

=head2 lydersen_pc_f32

The single-precision twin of L</lydersen_pc>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 lydersen_tc

Estimates the critical temperature of a chemical. You need its boiling point and its Lydersen group sum.

Call form: C<my $value = lydersen_tc($tb, $sum);> The twin C<lydersen_tc_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<tb>: type number; unit K; normal boiling point in K; limits: above 0

C<sum>: type number; the Lydersen group sum; limits: finite

Return value: A Perl number (a double). The critical temperature in K.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, C<tb> is 0 or less, or the result is 0 or less or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(lydersen_tc);
    printf "%.10f\n", lydersen_tc( 400, 1 );

Printed result:

    705.4673721340

=head2 lydersen_tc_f32

The single-precision twin of L</lydersen_tc>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 lydersen_vc

Estimates the volume of one mole of a chemical at its critical point.

Call form: C<my $value = lydersen_vc($sum);> The twin C<lydersen_vc_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<sum>: type number; the Lydersen group sum; limits: finite

Return value: A Perl number (a double). The critical volume in m?^3/mol.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<sum> is not finite, or the result is 0 or less or does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(lydersen_vc);
    printf "%.10f\n", lydersen_vc( 100 );

Printed result:

    0.0001400000

=head2 lydersen_vc_f32

The single-precision twin of L</lydersen_vc>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 nasa7_cp_r

Tells you how much heat an ideal gas needs to warm up by 1 K, as a ratio to the gas constant. You need the 7 NASA numbers of the right temperature range.

Call form: C<my $value = nasa7_cp_r($a, $t);> The twin C<nasa7_cp_r_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<a>: type arrayref of 7 numbers; seven coefficients; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). C<cp / R>. It has no unit.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient or C<t> is not finite, C<t> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(nasa7_cp_r);
    printf "%.10f\n", nasa7_cp_r( [ 3.5, 1e-3, 0, 0, 0, -1000, 2 ], 300 );

Printed result:

    3.8000000000

=head2 nasa7_cp_r_f32

The single-precision twin of L</nasa7_cp_r>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 nasa7_h_rt

Tells you the enthalpy of an ideal gas, as a ratio to C<R t>. Use it to find the heat that a gas stream carries.

Call form: C<my $value = nasa7_h_rt($a, $t);> The twin C<nasa7_h_rt_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<a>: type arrayref of 7 numbers; seven coefficients; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). C<h / (R t)>. It has no unit.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient or C<t> is not finite, C<t> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(nasa7_h_rt);
    printf "%.10f\n", nasa7_h_rt( [ 3.5, 1e-3, 0, 0, 0, -1000, 2 ], 300 );

Printed result:

    0.3166666667

=head2 nasa7_h_rt_f32

The single-precision twin of L</nasa7_h_rt>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 nasa7_s_r

Tells you the entropy of an ideal gas, as a ratio to the gas constant. Use it for balances of energy that need entropy.

Call form: C<my $value = nasa7_s_r($a, $t);> The twin C<nasa7_s_r_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<a>: type arrayref of 7 numbers; seven coefficients; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). C<s / R>. It has no unit.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient or C<t> is not finite, C<t> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(nasa7_s_r);
    printf "%.10f\n", nasa7_s_r( [ 3.5, 1e-3, 0, 0, 0, -1000, 2 ], 300 );

Printed result:

    22.2632386613

=head2 nasa7_s_r_f32

The single-precision twin of L</nasa7_s_r>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 nasa9_cp_r

Tells you how much heat an ideal gas needs to warm up by 1 K, as a ratio to the gas constant. Use it when your source gives 9 NASA numbers.

Call form: C<my $value = nasa9_cp_r($a, $t);> The twin C<nasa9_cp_r_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<a>: type arrayref of 9 numbers; nine coefficients; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). C<cp / R>. It has no unit.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient or C<t> is not finite, C<t> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(nasa9_cp_r);
    printf "%.10f\n", nasa9_cp_r( [ 0, 0, 3.5, 1e-3, 0, 0, 0, -1000, 2 ], 300 );

Printed result:

    3.8000000000

=head2 nasa9_cp_r_f32

The single-precision twin of L</nasa9_cp_r>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 nasa9_h_rt

Tells you the enthalpy of an ideal gas, as a ratio to C<R t>. Use it when your source gives 9 NASA numbers.

Call form: C<my $value = nasa9_h_rt($a, $t);> The twin C<nasa9_h_rt_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<a>: type arrayref of 9 numbers; nine coefficients; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). C<h / (R t)>. It has no unit.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient or C<t> is not finite, C<t> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(nasa9_h_rt);
    printf "%.10f\n", nasa9_h_rt( [ 0, 0, 3.5, 1e-3, 0, 0, 0, -1000, 2 ], 300 );

Printed result:

    0.3166666667

=head2 nasa9_h_rt_f32

The single-precision twin of L</nasa9_h_rt>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 nasa9_s_r

Tells you the entropy of an ideal gas, as a ratio to the gas constant. Use it when your source gives 9 NASA numbers.

Call form: C<my $value = nasa9_s_r($a, $t);> The twin C<nasa9_s_r_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<a>: type arrayref of 9 numbers; nine coefficients; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). C<s / R>. It has no unit.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient or C<t> is not finite, C<t> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(nasa9_s_r);
    printf "%.10f\n", nasa9_s_r( [ 0, 0, 3.5, 1e-3, 0, 0, 0, -1000, 2 ], 300 );

Printed result:

    22.2632386613

=head2 nasa9_s_r_f32

The single-precision twin of L</nasa9_s_r>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 parse_record

Reads one line of text with the coefficients of one chemical and one property. Use it to load your own data file line by line.

Call form: C<my $record = parse_record($line);> The twin C<parse_record_f32> takes the same arguments and gives the same result.

Inputs:

C<line>: type text; text with 8 fields separated by C<;>: name, InChIKey, PubChem CID, property, form, C<tmin>, C<tmax> and the coefficients. InChIKey and CID may be empty. C<tmin> must be above 0 and C<tmax> above C<tmin>; limits: see meaning

Return value: A C<Math::RiceMath::ChemProps::FFI::Record> object. An empty line or a line that starts with C<#> gives a blank object. Its fields are C<present> (1 for a record, 0 for a blank object), C<form> (a code from 0 to 11: Antoine, Wagner25, Wagner36, Dippr100, Dippr101, Dippr102, Dippr104, Dippr105, Dippr106, Dippr107, Nasa7, Shomate), C<count> (how many coefficients), C<tmin> and C<tmax> (K), and C<coefficients> (an arrayref of eight numbers). The object holds numbers only. It does not keep the text of the line or the name of the chemical.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: The line has not 8 fields, the name, InChIKey or CID is not valid, the form is not known, C<tmin> or C<tmax> is not a valid number in order, or the count of the coefficients is wrong for the form or one of them is not a finite number. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(parse_record);
    my $record = parse_record("example;;;cp J/(mol K);dippr100;200;400;30 0.01 0 0 0");
    print join( q{ }, $record->present, $record->form, $record->count, $record->tmin, $record->tmax ), "\n";

Printed result:

    1 3 5 200 400

=head2 parse_record_f32

The single-precision twin of L</parse_record>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 pitzer_enthalpy

Tells you the heat that turns one mole of liquid into gas at a given temperature. You need only the critical temperature and the acentric factor.

Call form: C<my $value = pitzer_enthalpy($tc, $omega, $t);> The twin C<pitzer_enthalpy_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<tc>: type number; unit K; critical temperature in K; limits: above 0

C<omega>: type number; acentric factor; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0, not above C<tc>

Return value: A Perl number (a double). The enthalpy of vaporization in J/mol.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, C<tc> or C<t> is 0 or less, C<t> is above C<tc>, or the result is below 0. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(pitzer_enthalpy);
    printf "%.10f\n", pitzer_enthalpy( 600, 0.25, 400 );

Printed result:

    32214.7298074546

=head2 pitzer_enthalpy_f32

The single-precision twin of L</pitzer_enthalpy>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 rackett_volume

Tells you the volume of one mole of a liquid at a given temperature. You need the critical point and the Rackett factor of the liquid.

Call form: C<my $value = rackett_volume($tc, $pc, $zra, $t);> The twin C<rackett_volume_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<tc>: type number; unit K; critical temperature in K; limits: above 0

C<pc>: type number; unit Pa; critical pressure in Pa; limits: above 0

C<zra>: type number; the Rackett factor; limits: above 0, no unit

C<t>: type number; unit K; temperature in K; limits: above 0, not above C<tc>

Return value: A Perl number (a double). The molar volume in m?^3/mol.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, one is 0 or less, C<t> is above C<tc>, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(rackett_volume);
    printf "%.10f\n", rackett_volume( 600, 5e6, 0.25, 300 );

Printed result:

    0.0000799953

=head2 rackett_volume_f32

The single-precision twin of L</rackett_volume>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 rackett_volume_ref

Tells you the volume of one mole of a liquid at a new temperature. You know its volume at one other temperature.

Call form: C<my $value = rackett_volume_ref($tc, $zra, $t_ref, $v_ref, $t);> The twin C<rackett_volume_ref_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<tc>: type number; unit K; critical temperature in K; limits: above 0

C<zra>: type number; the Rackett factor; limits: above 0

C<t_ref>: type number; unit K; the known temperature in K; limits: above 0, not above C<tc>

C<v_ref>: type number; unit m?^3/mol; the volume at C<t_ref> in m?^3/mol; limits: above 0

C<t>: type number; unit K; new temperature in K; limits: above 0, not above C<tc>

Return value: A Perl number (a double). The molar volume at C<t> in m?^3/mol.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, one is 0 or less, C<t_ref> or C<t> is above C<tc>, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(rackett_volume_ref);
    printf "%.10f\n", rackett_volume_ref( 600, 0.25, 300, 8e-5, 350 );

Printed result:

    0.0000847538

=head2 rackett_volume_ref_f32

The single-precision twin of L</rackett_volume_ref>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 record_eval

Works out the property of a record at a temperature. It picks the right equation from the form of the record.

Call form: C<my $value = record_eval($record, $t);> The twin C<record_eval_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<record>: type record object; a record from C<parse_record>; limits: see meaning

C<t>: type number; unit K; temperature in K; limits: above 0, from C<tmin> to C<tmax> of the record

Return value: A Perl number (a double). The property, in the unit of the coefficients of the record.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: C<t> is not finite, is 0 or less or is outside the range of the record, or the equation of the form fails. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(parse_record record_eval);
    my $record = parse_record("example;;;cp J/(mol K);dippr100;200;400;30 0.01 0 0 0");
    printf "%.10f\n", record_eval( $record, 300 );

Printed result:

    33.0000000000

=head2 record_eval_f32

The single-precision twin of L</record_eval>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 riedel_enthalpy

Tells you the heat that turns one mole of liquid into gas at the normal boiling point. You need the critical point and the boiling point.

Call form: C<my $value = riedel_enthalpy($tc, $pc, $tb);> The twin C<riedel_enthalpy_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<tc>: type number; unit K; critical temperature in K; limits: above 0

C<pc>: type number; unit Pa; critical pressure in Pa; limits: above 0

C<tb>: type number; unit K; normal boiling point in K; limits: above 0, below C<tc>

Return value: A Perl number (a double). The enthalpy of vaporization at C<tb> in J/mol.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, one is 0 or less, C<tb> is not below C<tc>, or the result is below 0. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(riedel_enthalpy);
    printf "%.10f\n", riedel_enthalpy( 600, 5e6, 400 );

Printed result:

    40018.4407894539

=head2 riedel_enthalpy_f32

The single-precision twin of L</riedel_enthalpy>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 sato_riedel_conductivity

Estimates how well a liquid carries heat. You need its critical and boiling temperatures.

Call form: C<my $value = sato_riedel_conductivity($tc, $tb, $mw, $t);> The twin C<sato_riedel_conductivity_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<tc>: type number; unit K; critical temperature in K; limits: above 0

C<tb>: type number; unit K; normal boiling point in K; limits: above 0, below C<tc>

C<mw>: type number; unit g/mol; molar mass in g/mol; limits: above 0

C<t>: type number; unit K; temperature in K; limits: above 0, not above C<tc>

Return value: A Perl number (a double). The thermal conductivity in W/(m K).

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, an input is 0 or less, C<tb> is not below C<tc>, C<t> is above C<tc>, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(sato_riedel_conductivity);
    printf "%.10f\n", sato_riedel_conductivity( 600, 400, 100, 300 );

Printed result:

    0.1372582448

=head2 sato_riedel_conductivity_f32

The single-precision twin of L</sato_riedel_conductivity>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 shomate_cp

Tells you how much heat one mole of an ideal gas needs to warm up by 1 K. Use it when your source gives Shomate numbers.

Call form: C<my $value = shomate_cp($c, $t);> The twin C<shomate_cp_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<c>: type arrayref of 8 numbers; eight coefficients C<[A, B, C, D, E, F, G, H]>; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). The heat capacity in J/(mol K).

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient or C<t> is not finite, C<t> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(shomate_cp);
    printf "%.10f\n", shomate_cp( [ 25, 10, 2, -1, 0.1, -200, 200, -5 ], 300 );

Printed result:

    29.2641111111

=head2 shomate_cp_f32

The single-precision twin of L</shomate_cp>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 shomate_enthalpy

Tells you how much heat one mole of an ideal gas gains when it warms from 298.15 K to the temperature C<t>.

Call form: C<my $value = shomate_enthalpy($c, $t);> The twin C<shomate_enthalpy_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<c>: type arrayref of 8 numbers; eight coefficients; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). The enthalpy change from 298.15 K, in kJ/mol.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient or C<t> is not finite, C<t> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(shomate_enthalpy);
    printf "%.10f\n", shomate_enthalpy( [ 25, 10, 2, -1, 0.1, -200, 200, -5 ], 300 );

Printed result:

    -187.3673583333

=head2 shomate_enthalpy_f32

The single-precision twin of L</shomate_enthalpy>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 shomate_entropy

Tells you the entropy of one mole of an ideal gas at the temperature C<t>.

Call form: C<my $value = shomate_entropy($c, $t);> The twin C<shomate_entropy_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<c>: type arrayref of 8 numbers; eight coefficients; limits: finite

C<t>: type number; unit K; temperature in K; limits: above 0

Return value: A Perl number (a double). The entropy in J/(mol K).

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: A coefficient or C<t> is not finite, C<t> is 0 or less, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(shomate_entropy);
    printf "%.10f\n", shomate_entropy( [ 25, 10, 2, -1, 0.1, -200, 200, -5 ], 300 );

Printed result:

    172.4261243363

=head2 shomate_entropy_f32

The single-precision twin of L</shomate_entropy>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 wagner36_pressure

Tells you the vapor pressure from the critical point and four Wagner numbers of the second form. Use it when your Wagner fit is of the 3-6 form.

Call form: C<my $value = wagner36_pressure($coef, $tc, $pc, $t);> The twin C<wagner36_pressure_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<coef>: type arrayref of 4 numbers; four Wagner numbers C<[A, B, C, D]>; limits: finite, no unit

C<tc>: type number; unit K; critical temperature in K; limits: finite, above 0

C<pc>: type number; critical pressure; limits: finite, above 0

C<t>: type number; unit K; temperature in K; limits: finite, above 0, not above C<tc>

Return value: A Perl number (a double). The vapor pressure, in the unit of C<pc>.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, C<tc>, C<pc> or C<t> is 0 or less, C<t> is above C<tc>, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(wagner36_pressure);
    printf "%.10f\n", wagner36_pressure( [ -7.5, 1.5, -2.5, -3 ], 600, 5e6, 400 );

Printed result:

    156827.1376852588

=head2 wagner36_pressure_f32

The single-precision twin of L</wagner36_pressure>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 wagner_pressure

Tells you the vapor pressure of a liquid from its critical point and four Wagner numbers. Use it when you have a Wagner fit and not an Antoine fit.

Call form: C<my $value = wagner_pressure($coef, $tc, $pc, $t);> The twin C<wagner_pressure_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<coef>: type arrayref of 4 numbers; four Wagner numbers C<[A, B, C, D]>; limits: finite, no unit

C<tc>: type number; unit K; critical temperature in K; limits: finite, above 0

C<pc>: type number; critical pressure; limits: finite, above 0

C<t>: type number; unit K; temperature in K; limits: finite, above 0, not above C<tc>

Return value: A Perl number (a double). The vapor pressure, in the unit of C<pc>. At C<t = tc> the result is C<pc>.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, C<tc>, C<pc> or C<t> is 0 or less, C<t> is above C<tc>, or the result does not fit in the number type. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(wagner_pressure);
    printf "%.10f\n", wagner_pressure( [ -7.5, 1.5, -2.5, -3 ], 600, 5e6, 400 );

Printed result:

    139927.5463573542

=head2 wagner_pressure_f32

The single-precision twin of L</wagner_pressure>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head2 watson_enthalpy

Tells you the heat that turns one mole of liquid into gas at a new temperature. You know this heat at one other temperature.

Call form: C<my $value = watson_enthalpy($tc, $t_ref, $h_ref, $n, $t);> The twin C<watson_enthalpy_f32> takes the same arguments, rounds the real inputs to single precision (a C C<float>) and returns the result as a Perl number.

Inputs:

C<tc>: type number; unit K; critical temperature in K; limits: above 0

C<t_ref>: type number; unit K; the known temperature in K; limits: above 0, below C<tc>

C<h_ref>: type number; unit J/mol; the heat at C<t_ref> in J/mol; limits: above 0

C<n>: type number; the Watson exponent; limits: above 0; 0.38 is common

C<t>: type number; unit K; new temperature in K; limits: above 0, not above C<tc>

Return value: A Perl number (a double). The enthalpy of vaporization at C<t>, in the unit of C<h_ref>.

Errors: The call throws an error object (see Errors), usually C<Math::RiceMath::ChemProps::Error::InvalidInput>. Cause: An input is not finite, one is 0 or less, C<t_ref> is not below C<tc>, C<t> is above C<tc>, or the result is below 0. Correct the input that the error names in its C<field>.

Example:

    use Math::RiceMath::ChemProps qw(watson_enthalpy);
    printf "%.10f\n", watson_enthalpy( 600, 350, 30000, 0.38, 400 );

Printed result:

    27561.0303778975

=head2 watson_enthalpy_f32

The single-precision twin of L</watson_enthalpy>. It takes the same arguments, rounds each real input to a C C<float>, and returns the result as a Perl number.

=head1 ERRORS

A failed call throws an object. Its class is
C<Math::RiceMath::ChemProps::Error> or one of its subclasses in the namespace
C<Math::RiceMath::ChemProps::Error::>:

=over 4

=item C<InvalidInput>

An input is wrong.

=item C<NoValue>

The inputs are valid, but the result has no value. For example, it does not
fit the number type.

=item C<NullPointer>, C<Panic> and C<UnknownError>

Faults of the C library. You should not see them.

=item C<LibraryNotFound>

No C library file was found. It gives C<kind_name> and C<reason>. Its other
fields are C<undef>.

=back

The error object has these methods:

=over 4

=item C<status>

The full status code of the C call.

=item C<kind> and C<kind_name>

The kind as a number and as a word, for example C<invalid_input>.

=item C<position>

The zero-based position of the argument in the call, or -1 when there is none.

=item C<field>

The name of the input that is wrong, for example C<t>.

=item C<reason>

A short text of what is wrong.

=item C<expected>, C<found>, C<index>, C<expected_value> and C<found_value>

Always C<undef> for now, because the C library does not set them.

=item C<message>

A readable text. The object gives the same text when you print it.

=back

Catch a call with C<eval>. Save C<$@> at once. Then test it with C<ref> and
C<isa> before you call a method:

    my $value = eval { antoine_pressure( 4.5, 1500, -60, 60 ) };
    my $error = $@;
    if ( ref $error && $error->isa('Math::RiceMath::ChemProps::Error::InvalidInput') ) {
        print "Bad input: ", $error->field, "\n";
    }

A wrong count of arguments or a wrong array length can also die with a plain
text message, not an object.

=head1 NUMBER TYPES AND ACCURACY

Every number is a Perl number. The module passes it to the C library as a
double (64 bits). Use a Perl built with double-precision numbers.

Each function has a twin with the suffix C<_f32>. The twin rounds each real
input to a single-precision C<float> (32 bits), computes, and returns the
result as a Perl number. The Rust core computes in double precision and rounds
the result to C<float>. Arrays are array references of exactly the length that
the function needs. Text is encoded as UTF-8 before the call. C<is_inchikey>
returns the integer 1 or 0. C<parse_record> returns an object that holds
doubles. C<record_eval_f32> rounds only the temperature and the result to
C<float>.

The module has no formulas of its own. It calls the same Rust core as the
other languages, and the results are the same numbers. A C<_f32> twin has the
error of single precision (about 1 part in 10 million) in its result.

=head1 SEE ALSO

L<Math::RiceMath::ChemProps::Error>, L<Math::RiceMath::ChemProps::FFI>,
L<Math::RiceMath>, L<FFI::Platypus>.

L<https://github.com/ricemath/ricemath-chem-props/blob/HEAD/docs/perl.md>

L<https://ricemath.com/>

=head1 SUPPORT

Report bugs and requests at
L<https://github.com/ricemath/ricemath-chem-props/issues>.

Read the documentation at
L<https://metacpan.org/pod/Math::RiceMath::ChemProps>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) Kevin J. Rice. All rights reserved.

This library is free software. You can use it under the terms of
C<MIT OR Apache-2.0>.

L<https://justanyone.com>

=cut
