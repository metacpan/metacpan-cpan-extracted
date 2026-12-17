package Math::RiceMath::HtConv;
use 5.020;
use strict;
use warnings;
use Carp           qw(croak);
use Exporter       qw(import);
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
use File::Spec;
use Math::RiceMath::HtConv::Error ();
use Math::RiceMath::HtConv::FFI   ();
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = ();

sub library_filenames {
    my ($os) = @_;
    return qw(ricemath_ht_conv_capi.dll libricemath_ht_conv_capi.dll) if $os eq 'MSWin32';
    return ('libricemath_ht_conv_capi.dylib')                         if $os eq 'darwin';
    return ('libricemath_ht_conv_capi.so');
}

sub _first_file {
    my @files = @_;
    return ( grep { defined $_ && length $_ && -f $_ } @files )[0];
}

sub _alien_library {
    my @files = eval {
        require Alien::RiceMath;
        Alien::RiceMath->dynamic_libs();
    };
    return _first_file(@files);
}

sub _checklib_library {
    my @files = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => 'ricemath_ht_conv_capi' );
    };
    return _first_file(@files);
}

sub library_search_dirs {
    my ($os)      = @_;
    my $separator = $os eq 'MSWin32' ? qr/;/xms : qr/:/xms;
    my @variables = $os eq 'MSWin32' ? ('PATH') : qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    return ( ( grep { length $_ } map { split $separator, $ENV{$_} // q{} } @variables ),
        qw(/usr/local/lib /usr/lib /opt/homebrew/lib) );
}

sub _repo_dir {
    return abs_path( File::Spec->catdir( dirname(__FILE__), ('..') x 4 ) ) // q{};
}

sub _missing_library {
    my ($context) = @_;
    my $names     = join q{, }, library_filenames($^O);
    Math::RiceMath::HtConv::Error::LibraryNotFound->throw(
        message => "C library not found: $context; expected $names. "
            . 'Set RICEMATH_HTCONV_LIB to a native library from '
            . 'https://github.com/ricemath/ricemath-ht-conv/releases',
        kind_name => 'LibraryNotFound',
    );
    return;    # not reached
}

sub library_path {

    # Retain the earlier override for callers that already use it.
    for my $variable (qw(RICEMATH_HTCONV_LIB RICEMATH_HT_CONV_LIB)) {
        my $path = $ENV{$variable} // q{};
        next         if !length $path;
        return $path if -f $path;
        return _missing_library("$variable=$path");
    }
    my $path = _alien_library();
    return $path if defined $path;
    my @names = library_filenames($^O);
    for my $inc (@INC) {
        next if ref $inc;
        $path = _first_file(
            map { File::Spec->catfile( $inc, 'auto', 'share', 'dist', 'Math-RiceMath-HtConv', $_ ) }
                @names
        );
        return $path if defined $path;
    }
    $path = _checklib_library();
    return $path if defined $path;
    for my $dir ( library_search_dirs($^O) ) {
        $path = _first_file( map { File::Spec->catfile( $dir, $_ ) } @names );
        return $path if defined $path;
    }
    $path
        = _first_file( map { File::Spec->catfile( _repo_dir(), 'target', 'release', $_ ) } @names );
    return $path if defined $path;
    return _missing_library('no installed native library');
}

## no critic (TestingAndDebugging::ProhibitNoStrict) -- symbol table writes make the subs from the table
{
    no strict 'refs';

    # The POD table is also the declaration table, so names and argument order stay together.
    while ( my $row = <DATA> ) {
        my ( $name, $args ) = $row =~ /^ [ ] (\w+), [ ] \w+ [ ] (?: takes [ ] )? \(([^)]+)\)/xms;
        next if !defined $name;
        my @arg_names = split /, [ ]/xms, $args;
        for my $is_f32 ( 0, 1 ) {
            my $public = $name . ( $is_f32 ? '_f32' : q{} );
            my $count  = scalar @arg_names;
            *{ __PACKAGE__ . "::$public" } = sub {
                croak "$name needs $count arguments (@arg_names)" if @_ != $count;
                return Math::RiceMath::HtConv::FFI::call_estimate( "rm_htconv_$public", $is_f32,
                    \@arg_names, @_ );
            };
            push @EXPORT_OK, $public;
        }
    }
}
## use critic
1;
__DATA__

=encoding UTF-8

=head1 NAME

Math::RiceMath::HtConv - Heat transfer by convection in tubes, ducts and around surfaces

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

 use strict;
 use warnings;
 use Math::RiceMath::HtConv qw(petukhov_friction_factor gnielinski_nusselt);
 my $fd = petukhov_friction_factor(1e4);
 my $nu = gnielinski_nusselt(1e4, 0.7, $fd->{value});
 printf "fd = %.6f\n", $fd->{value};
 printf "Nu = %.4f, out_of_range = %d\n", $nu->{value}, $nu->{out_of_range};

This prints C<fd = 0.031480> and C<Nu = 29.8174, out_of_range = 0>.

=head1 DESCRIPTION

This library estimates heat transfer between a surface and a fluid. It calculates Nusselt numbers, friction factors and geometry correction factors. It covers forced flow, natural flow, enclosures and concentric gaps. It calls the verified Rust core through the C<ricemath-ht-conv-capi> C shared library with L<FFI::Platypus>. Get prebuilt libraries at L<https://github.com/ricemath/ricemath-ht-conv/releases>. Set C<RICEMATH_HTCONV_LIB> to select a library file.

=head1 INSTALLATION

Use Perl 5.20 or later and FFI::Platypus 2.00 or later. Install a prebuilt C<ricemath-ht-conv-capi> shared library from L<https://github.com/ricemath/ricemath-ht-conv/releases>. Set C<RICEMATH_HTCONV_LIB> to its absolute file path, or install it in a system library directory. Then install the Perl module:

 cpanm Math::RiceMath::HtConv

The library loads on the first function call. A missing override raises C<LibraryNotFound>. The earlier C<RICEMATH_HT_CONV_LIB> override is also accepted. Without an override, search order is optional C<Alien::RiceMath>, share directories under C<@INC>, optional C<FFI::CheckLib>, environment paths, system directories, then the checkout C<target/release/> directory. Share directories are C<auto/share/dist/Math-RiceMath-HtConv/>. Environment paths are C<LD_LIBRARY_PATH> and C<DYLD_LIBRARY_PATH>, or C<PATH> on Windows. System directories are C</usr/local/lib>, C</usr/lib> and C</opt/homebrew/lib>. Empty path entries are ignored. Linux uses C<.so>, macOS C<.dylib>, and Windows C<.dll>.

=head1 EXPORTS

Nothing is exported by default. Select names from C<@EXPORT_OK>:

 use Math::RiceMath::HtConv qw(hausen_nusselt hausen_nusselt_f32);

You can also use a full name, such as C<Math::RiceMath::HtConv::hausen_nusselt(1000, 1, 0.008)>.

=head1 FUNCTIONS

Each call returns a hash reference. C<value> is the numeric result. C<out_of_range> is an integer: 0 means in range. A nonzero code names the first group outside the validity range. Validity limits give range flags. Domain violations throw C<InvalidInput>. A result that is not finite and positive throws C<NoValue>. See L</ERRORS> for shared errors. A wrong argument count calls C<Carp::croak> with the expected arguments. Plain names use f64. Each C<_f32> form has the same inputs, domains, limits, return fields and errors, with f32 arithmetic. The call forms below give the argument order for both precisions.

 concentric_cylinders_conductivity_ratio, concentric_cylinders_conductivity_ratio_f32 (ra, pr, diameter_ratio)
 concentric_spheres_conductivity_ratio, concentric_spheres_conductivity_ratio_f32 (ra, pr, diameter_ratio)
 churchill_bernstein_cylinder_nusselt, churchill_bernstein_cylinder_nusselt_f32 (re, pr)
 zukauskas_cylinder_nusselt, zukauskas_cylinder_nusselt_f32 (re, pr, pr_wall)
 whitaker_sphere_nusselt, whitaker_sphere_nusselt_f32 (re, pr, viscosity_ratio)
 hollands_horizontal_enclosure_nusselt, hollands_horizontal_enclosure_nusselt_f32 (ra)
 globe_dropkin_horizontal_enclosure_nusselt, globe_dropkin_horizontal_enclosure_nusselt_f32 (ra, pr)
 catton_vertical_enclosure_nusselt, catton_vertical_enclosure_nusselt_f32 (ra, pr, h_over_l)
 macgregor_emery_vertical_enclosure_nusselt, macgregor_emery_vertical_enclosure_nusselt_f32 (ra, pr, h_over_l)
 flat_plate_laminar_local_nusselt, flat_plate_laminar_local_nusselt_f32 (re, pr)
 flat_plate_laminar_average_nusselt, flat_plate_laminar_average_nusselt_f32 (re, pr)
 flat_plate_turbulent_local_nusselt, flat_plate_turbulent_local_nusselt_f32 (re, pr)
 flat_plate_mixed_average_nusselt, flat_plate_mixed_average_nusselt_f32 (re, pr, re_c)
 churchill_ozoe_flat_plate_local_nusselt, churchill_ozoe_flat_plate_local_nusselt_f32 (re, pr)
 horizontal_plate_upper_hot_nusselt, horizontal_plate_upper_hot_nusselt_f32 (ra)
 horizontal_plate_lower_hot_nusselt, horizontal_plate_lower_hot_nusselt_f32 (ra)
 sieder_tate_turbulent_nusselt, sieder_tate_turbulent_nusselt_f32 (re, pr, viscosity_ratio)
 colburn_nusselt, colburn_nusselt_f32 (re, pr)
 petukhov_nusselt, petukhov_nusselt_f32 (re, pr, fd)
 fand_cylinder_nusselt, fand_cylinder_nusselt_f32 (re, pr)
 perkins_leppert_cylinder_nusselt, perkins_leppert_cylinder_nusselt_f32 (re, pr, viscosity_ratio)
 sanitjai_goldstein_cylinder_nusselt, sanitjai_goldstein_cylinder_nusselt_f32 (re, pr)
 flat_plate_laminar_heat_flux_local_nusselt, flat_plate_laminar_heat_flux_local_nusselt_f32 (re, pr)
 flat_plate_turbulent_heat_flux_local_nusselt, flat_plate_turbulent_heat_flux_local_nusselt_f32 (re, pr)
 churchill_ozoe_heat_flux_local_nusselt, churchill_ozoe_heat_flux_local_nusselt_f32 (re, pr)
 unheated_start_laminar_factor, unheated_start_laminar_factor_f32 (xi_over_x)
 unheated_start_turbulent_factor, unheated_start_turbulent_factor_f32 (xi_over_x)
 seban_shimazaki_nusselt, seban_shimazaki_nusselt_f32 (pe)
 skupinski_nusselt, skupinski_nusselt_f32 (pe)
 lyon_nusselt, lyon_nusselt_f32 (pe)

Part 3 functions follow. C<layout>, C<heat_flow> and C<assisting> are integer
codes (layout 0 aligned, 1 staggered; heat_flow 0 to fluid, 1 from fluid;
assisting 0 opposing, 1 assisting); C<rows> is an unsigned integer.

 hausen_nusselt, hausen_nusselt_f32 takes (re, pr, d_over_l)
 sieder_tate_laminar_nusselt, sieder_tate_laminar_nusselt_f32 takes (re, pr, d_over_l, viscosity_ratio)
 vdi_laminar_mean_nusselt_t, vdi_laminar_mean_nusselt_t_f32 takes (re, pr, d_over_l)
 shah_entry_mean_nusselt_t, shah_entry_mean_nusselt_t_f32 takes (re, pr, d_over_l)
 shah_london_rectangular_nusselt_t, shah_london_rectangular_nusselt_t_f32 takes (aspect)
 shah_london_rectangular_nusselt_h1, shah_london_rectangular_nusselt_h1_f32 takes (aspect)
 rectangular_hydraulic_diameter, rectangular_hydraulic_diameter_f32 takes (width, height)
 dittus_boelter_nusselt, dittus_boelter_nusselt_f32 takes (re, pr, heat_flow)
 gnielinski_nusselt, gnielinski_nusselt_f32 takes (re, pr, fd)
 petukhov_friction_factor, petukhov_friction_factor_f32 takes (re)
 haaland_friction_factor, haaland_friction_factor_f32 takes (re, rel_roughness)
 swamee_jain_friction_factor, swamee_jain_friction_factor_f32 takes (re, rel_roughness)
 colebrook_friction_factor, colebrook_friction_factor_f32 takes (re, rel_roughness)
 churchill_chu_vertical_plate_nusselt, churchill_chu_vertical_plate_nusselt_f32 takes (ra, pr)
 churchill_chu_vertical_plate_laminar_nusselt, churchill_chu_vertical_plate_laminar_nusselt_f32 takes (ra, pr)
 churchill_chu_horizontal_cylinder_nusselt, churchill_chu_horizontal_cylinder_nusselt_f32 takes (ra, pr)
 churchill_sphere_natural_nusselt, churchill_sphere_natural_nusselt_f32 takes (ra, pr)
 mixed_convection_nusselt, mixed_convection_nusselt_f32 takes (nu_forced, nu_natural, exponent, assisting)
 richardson_number, richardson_number_f32 takes (gr, re)
 popiel_churchill_vertical_cylinder_nusselt, popiel_churchill_vertical_cylinder_nusselt_f32 takes (ra, pr, l_over_d)
 kuehn_goldstein_horizontal_cylinder_nusselt, kuehn_goldstein_horizontal_cylinder_nusselt_f32 takes (ra, pr)
 zukauskas_tube_bank_nusselt, zukauskas_tube_bank_nusselt_f32 takes (layout, re, pr, pr_wall, st_over_sl)
 zukauskas_row_correction, zukauskas_row_correction_f32 takes (layout, rows)
 tube_bank_max_velocity_ratio, tube_bank_max_velocity_ratio_f32 takes (layout, st_over_d, sl_over_d)

=head2 concentric_cylinders_conductivity_ratio, concentric_cylinders_conductivity_ratio_f32

Tells you how much better a fluid moves heat in the gap between two pipes, one inside the other, than the same fluid with no flow would. Use it for an insulated pipe with a gap. The answer is the ratio of the effective conductivity to the real conductivity. B<Inputs:> C<< ra >>: Rayleigh number, based on the gap width. Must be finite and 0 or more. The range check uses the effective Rayleigh number C<< Ra_c >>, not this input directly; see below. C<< pr >>: Prandtl number. Must be finite and greater than 0. C<< diameter_ratio >>: outer diameter divided by inner diameter. Must be finite and greater than 1. C<value> is the ratio of the effective conductivity to the fluid conductivity (dimensionless and greater than zero; it can be less than 1). With C<< r = diameter_ratio >>, C<< x = (r - 1) / 2 >>, and C<< s = 1 + r^(-3/5) >>, C<< Ra_c = ln(r)^4 * ra / (x^3 * s^5) >>. The validity range is 100 to 10^7 for C<< Ra_c >>; the flag names C<< ra >>. Example: C<< my $result = concentric_cylinders_conductivity_ratio(1e4, 0.7, 2); >> Single precision example: C<< my $single = concentric_cylinders_conductivity_ratio_f32(1e4, 0.7, 2); >>

=head2 concentric_spheres_conductivity_ratio, concentric_spheres_conductivity_ratio_f32

Tells you how much better a fluid moves heat in the gap between two balls, one inside the other, than the same fluid with no flow would. Use it for a tank within a tank. The answer is the ratio of the effective conductivity to the real conductivity. B<Inputs:> C<< ra >>: Rayleigh number, based on the gap width. Must be finite and 0 or more. The range check uses the effective Rayleigh number C<< Ra_s >>, not this input directly; see below. C<< pr >>: Prandtl number. Must be finite and greater than 0. C<< diameter_ratio >>: outer diameter divided by inner diameter. Must be finite and greater than 1. C<value> is the ratio of the effective conductivity to the fluid conductivity (dimensionless and greater than zero; it can be less than 1). With C<< r = diameter_ratio >>, C<< x = (r - 1) / 2 >>, and C<< s = 1 + r^(-7/5) >>, C<< Ra_s = x * ra / (r^4 * s^5) >>. The validity range is 100 to 10^4 for C<< Ra_s >>; the flag names C<< ra >>. Example: C<< my $result = concentric_spheres_conductivity_ratio(1e4, 0.7, 2); >> Single precision example: C<< my $single = concentric_spheres_conductivity_ratio_f32(1e4, 0.7, 2); >>

=head2 churchill_bernstein_cylinder_nusselt, churchill_bernstein_cylinder_nusselt_f32

Tells you how well heat moves between a round rod and a fluid that flows across it. Use it for a wire, a pipe in the wind or a pin in a stream. B<Inputs:> C<< re >>: Reynolds number, based on the cylinder diameter. Must be finite and greater than 0. C<< pr >>: Prandtl number. Must be finite and greater than 0. Good range: C<< re >> times C<< pr >> must be 0.2 or more. C<value> is the mean Nusselt number. The range flag C<< pe >> shows when C<< re >> times C<< pr >> is below 0.2. Example: C<< my $result = churchill_bernstein_cylinder_nusselt(1e4, 0.71); >> Single precision example: C<< my $single = churchill_bernstein_cylinder_nusselt_f32(1e4, 0.71); >>

=head2 zukauskas_cylinder_nusselt, zukauskas_cylinder_nusselt_f32

Tells you how well heat moves between a round rod and a fluid that flows across it, when the fluid changes a lot between the wall and the stream. Use it for oils and for large temperature differences. B<Inputs:> C<< re >>: Reynolds number, based on the cylinder diameter. Must be finite and greater than 0. Good range: 1 to 1 000 000. C<< pr >>: Prandtl number of the stream. Must be finite and greater than 0. Good range: 0.7 to 500. C<< pr_wall >>: Prandtl number at the wall temperature. Must be finite and greater than 0. C<value> is the mean Nusselt number. Example: C<< my $result = zukauskas_cylinder_nusselt(1e4, 0.71, 0.7); >> Single precision example: C<< my $single = zukauskas_cylinder_nusselt_f32(1e4, 0.71, 0.7); >>

=head2 whitaker_sphere_nusselt, whitaker_sphere_nusselt_f32

Tells you how well heat moves between a ball and a fluid that flows past it. Use it for a drop, a sensor bead or a ball in a stream. B<Inputs:> C<< re >>: Reynolds number, based on the sphere diameter. Must be finite and greater than 0. Good range: 3.5 to 76 000. C<< pr >>: Prandtl number. Must be finite and greater than 0. Good range: 0.71 to 380. C<< viscosity_ratio >>: viscosity of the stream divided by viscosity at the wall. Must be finite and greater than 0. Good range: 1 to 3.2. C<value> is the mean Nusselt number. Example: C<< my $result = whitaker_sphere_nusselt(1e4, 0.71, 1); >> Single precision example: C<< my $single = whitaker_sphere_nusselt_f32(1e4, 0.71, 1); >>

=head2 hollands_horizontal_enclosure_nusselt, hollands_horizontal_enclosure_nusselt_f32

Tells you how well heat crosses a flat air layer between two horizontal plates, when the lower plate is hot. Use it for a double window that lies flat or for a solar collector. B<Inputs:> C<< ra >>: Rayleigh number, based on the gap between the plates. Must be finite and 0 or more. Good range: 100 000 or less. Below about 1 708 the result is 1 (heat moves only by conduction). C<value> is the Nusselt number. Example: C<< my $result = hollands_horizontal_enclosure_nusselt(1e6); >> Single precision example: C<< my $single = hollands_horizontal_enclosure_nusselt_f32(1e6); >>

=head2 globe_dropkin_horizontal_enclosure_nusselt, globe_dropkin_horizontal_enclosure_nusselt_f32

Tells you how well heat crosses a fluid layer between two horizontal plates with a hot lower plate, when the flow is strong. Use it for gases and liquids at high Rayleigh numbers. B<Inputs:> C<< ra >>: Rayleigh number, based on the gap between the plates. Must be finite and 0 or more. Good range: 300 000 to 7 000 000 000. C<< pr >>: Prandtl number. Must be finite and greater than 0. C<value> is the Nusselt number. Example: C<< my $result = globe_dropkin_horizontal_enclosure_nusselt(1e6, 0.71); >> Single precision example: C<< my $single = globe_dropkin_horizontal_enclosure_nusselt_f32(1e6, 0.71); >>

=head2 catton_vertical_enclosure_nusselt, catton_vertical_enclosure_nusselt_f32

Tells you how well heat crosses a fluid layer between two upright plates, when the layer is not very tall. Use it for a double window or a wall cavity. B<Inputs:> C<< ra >>: Rayleigh number, based on the gap between the plates. Must be finite and 0 or more. Good range: C<< ra >> at most 10^10 and C<< ra * pr / (0.2 + pr) >> at least 1 000. C<< pr >>: Prandtl number. Must be finite and greater than 0. Good range: 0.001 to 100 000. C<< h_over_l >>: height of the layer divided by the gap. Must be finite and greater than 0. Good range: 1 to 10. C<value> is the Nusselt number. Example: C<< my $result = catton_vertical_enclosure_nusselt(1e5, 0.7, 2); >> Single precision example: C<< my $single = catton_vertical_enclosure_nusselt_f32(1e5, 0.7, 2); >>

=head2 macgregor_emery_vertical_enclosure_nusselt, macgregor_emery_vertical_enclosure_nusselt_f32

Tells you how well heat crosses a tall, narrow fluid layer between two upright plates. Use it when the layer is 10 to 40 times higher than its gap. B<Inputs:> C<< ra >>: Rayleigh number, based on the gap between the plates. Must be finite and 0 or more. Good range: 10 000 to 10 000 000. C<< pr >>: Prandtl number. Must be finite and greater than 0. Good range: 1 to 20 000. C<< h_over_l >>: height of the layer divided by the gap. Must be finite and greater than 0. Good range: 10 to 40. C<value> is the Nusselt number. Example: C<< my $result = macgregor_emery_vertical_enclosure_nusselt(1e5, 0.7, 2); >> Single precision example: C<< my $single = macgregor_emery_vertical_enclosure_nusselt_f32(1e5, 0.7, 2); >>

=head2 flat_plate_laminar_local_nusselt, flat_plate_laminar_local_nusselt_f32

Tells you how well heat moves at one spot of a flat plate, when the air or liquid flows over it in smooth layers. Use it for a spot, not for the whole plate. B<Inputs:> C<< re >>: Reynolds number at the spot, based on the distance from the front edge of the plate. Must be finite and greater than 0. Good range: 500 000 or less. C<< pr >>: Prandtl number at the film temperature. Must be finite and greater than 0. Good range: 0.6 or more. C<value> is the local Nusselt number. Example: C<< my $result = flat_plate_laminar_local_nusselt(1e5, 0.71); >> Single precision example: C<< my $single = flat_plate_laminar_local_nusselt_f32(1e5, 0.71); >>

=head2 flat_plate_laminar_average_nusselt, flat_plate_laminar_average_nusselt_f32

Tells you the mean heat transfer of a whole flat plate, when the flow stays smooth over the full length. Use it when the plate is short or the flow is slow. B<Inputs:> C<< re >>: Reynolds number based on the plate length. Must be finite and greater than 0. Good range: 500 000 or less. C<< pr >>: Prandtl number at the film temperature. Must be finite and greater than 0. Good range: 0.6 or more. C<value> is the mean Nusselt number of the plate. Example: C<< my $result = flat_plate_laminar_average_nusselt(1e5, 0.71); >> Single precision example: C<< my $single = flat_plate_laminar_average_nusselt_f32(1e5, 0.71); >>

=head2 flat_plate_turbulent_local_nusselt, flat_plate_turbulent_local_nusselt_f32

Tells you how well heat moves at one spot of a flat plate, when the flow there is rough. Use it for spots far from the front edge, or for fast flows. B<Inputs:> C<< re >>: Reynolds number at the spot, based on the distance from the front edge. Must be finite and greater than 0. Good range: 500 000 to 100 000 000. C<< pr >>: Prandtl number at the film temperature. Must be finite and greater than 0. Good range: 0.6 to 60. C<value> is the local Nusselt number. Example: C<< my $result = flat_plate_turbulent_local_nusselt(1e6, 0.71); >> Single precision example: C<< my $single = flat_plate_turbulent_local_nusselt_f32(1e6, 0.71); >>

=head2 flat_plate_mixed_average_nusselt, flat_plate_mixed_average_nusselt_f32

Tells you the mean heat transfer of a whole flat plate, when the flow starts smooth and turns rough part of the way along. Use it for long plates. B<Inputs:> C<< re >>: Reynolds number based on the plate length. Must be finite and greater than 0. Good range: from C<< re_c >> up to 100 000 000. C<< pr >>: Prandtl number at the film temperature. Must be finite and greater than 0. Good range: 0.6 to 60. C<< re_c >>: Reynolds number where the flow turns rough. Must be finite and greater than 0. Often 500 000. Good range: 100 000 to 3 000 000. C<value> is the mean Nusselt number of the plate. Example: C<< my $result = flat_plate_mixed_average_nusselt(1e6, 0.71, 5e5); >> Single precision example: C<< my $single = flat_plate_mixed_average_nusselt_f32(1e6, 0.71, 5e5); >>

=head2 churchill_ozoe_flat_plate_local_nusselt, churchill_ozoe_flat_plate_local_nusselt_f32

Tells you how well heat moves at one spot of a flat plate in smooth flow, for any fluid. Use it for liquid metals and other fluids with a very low Prandtl number. B<Inputs:> C<< re >>: Reynolds number at the spot, based on the distance from the front edge. Must be finite and greater than 0. Good range: 500 000 or less. C<< pr >>: Prandtl number at the film temperature. Must be finite and greater than 0. Good range: C<< re >> times C<< pr >> must be 100 or more. C<value> is the local Nusselt number. The range flag C<< pe >> shows when C<< re >> times C<< pr >> is below 100. Example: C<< my $result = churchill_ozoe_flat_plate_local_nusselt(1e5, 0.71); >> Single precision example: C<< my $single = churchill_ozoe_flat_plate_local_nusselt_f32(1e5, 0.71); >>

=head2 horizontal_plate_upper_hot_nusselt, horizontal_plate_upper_hot_nusselt_f32

Tells you how well heat moves for a flat plate that lies flat, when the hot side faces up or the cold side faces down. Use it for a hot table top or a cold ceiling plate. B<Inputs:> C<< ra >>: Rayleigh number, based on the plate area divided by the plate perimeter. Must be finite and 0 or more. Good range: 10 000 to 10^11. C<value> is the mean Nusselt number. Example: C<< my $result = horizontal_plate_upper_hot_nusselt(1e6); >> Single precision example: C<< my $single = horizontal_plate_upper_hot_nusselt_f32(1e6); >>

=head2 horizontal_plate_lower_hot_nusselt, horizontal_plate_lower_hot_nusselt_f32

Tells you how well heat moves for a flat plate that lies flat, when the hot side faces down or the cold side faces up. Heat moves less well in this case. B<Inputs:> C<< ra >>: Rayleigh number, based on the plate area divided by the plate perimeter. Must be finite and 0 or more. Good range: 100 000 to 10^10. C<value> is the mean Nusselt number. Example: C<< my $result = horizontal_plate_lower_hot_nusselt(1e6); >> Single precision example: C<< my $single = horizontal_plate_lower_hot_nusselt_f32(1e6); >>

=head2 sieder_tate_turbulent_nusselt, sieder_tate_turbulent_nusselt_f32

Tells you how well heat moves in a tube with rough flow when the fluid is much thicker at the wall than in the middle. Use it for oils and other fluids whose thickness changes a lot with temperature. B<Inputs:> C<< re >>: Reynolds number, based on the inner diameter. Must be finite and greater than 0. Good range: 10 000 or more. C<< pr >>: Prandtl number of the bulk fluid. Must be finite and greater than 0. Good range: 0.7 to 16 700. C<< viscosity_ratio >>: viscosity of the bulk fluid divided by the viscosity at the wall. Must be finite and greater than 0. C<value> is the Nusselt number. Example: C<< my $result = sieder_tate_turbulent_nusselt(1e4, 0.71, 1.1); >> Single precision example: C<< my $single = sieder_tate_turbulent_nusselt_f32(1e4, 0.71, 1.1); >>

=head2 colburn_nusselt, colburn_nusselt_f32

Tells you how well heat moves in a smooth tube with rough flow, when the fluid properties stay almost the same from the wall to the middle. It is a simple choice for gases and thin liquids. B<Inputs:> C<< re >>: Reynolds number, based on the inner diameter. Must be finite and greater than 0. Good range: 10 000 or more. C<< pr >>: Prandtl number. Must be finite and greater than 0. Good range: 0.7 to 160. C<value> is the Nusselt number. Example: C<< my $result = colburn_nusselt(1e4, 0.71); >> Single precision example: C<< my $single = colburn_nusselt_f32(1e4, 0.71); >>

=head2 petukhov_nusselt, petukhov_nusselt_f32

Tells you how well heat moves in a smooth tube over a very wide range of flows, when you know the friction factor. Use it when the Reynolds number is large or the Prandtl number is far from 1. B<Inputs:> C<< re >>: Reynolds number, based on the inner diameter. Must be finite and greater than 0. Good range: 10 000 to 5 000 000. C<< pr >>: Prandtl number. Must be finite and greater than 0. Good range: 0.5 to 2 000. C<< fd >>: Darcy friction factor (not the Fanning factor). Must be finite and greater than 0. C<value> is the Nusselt number. Example: C<< my $result = petukhov_nusselt(1e5, 0.71, 0.018); >> Single precision example: C<< my $single = petukhov_nusselt_f32(1e5, 0.71, 0.018); >>

=head2 fand_cylinder_nusselt, fand_cylinder_nusselt_f32

Tells you how well heat moves between a round pipe and fluid flowing across it. Use it as another estimate for flow across a cylinder. B<Inputs:> C<< re >>: Reynolds number on the cylinder diameter; finite and greater than zero. Validity range: 0.1 to 100 000. C<< pr >>: Prandtl number; finite and greater than zero. C<value> is the Nusselt number (no unit). It is the mean around the cylinder. Example: C<< my $result = fand_cylinder_nusselt(1e4, 0.71); >> Single precision example: C<< my $single = fand_cylinder_nusselt_f32(1e4, 0.71); >>

=head2 perkins_leppert_cylinder_nusselt, perkins_leppert_cylinder_nusselt_f32

Tells you how well heat moves across a pipe when fluid thickness changes between the main flow and the wall. Use it when that temperature change affects viscosity. B<Inputs:> C<< re >>: Reynolds number on the cylinder diameter; finite and greater than zero. Validity range: 2 000 to 120 000. C<< pr >>: Prandtl number; finite and greater than zero. Validity range: 1 to 7. C<< viscosity_ratio >>: viscosity in the main flow divided by viscosity at the wall; finite and greater than zero. C<value> is the Nusselt number (no unit). It is the mean around the cylinder. Example: C<< my $result = perkins_leppert_cylinder_nusselt(1e4, 0.71, 1.1); >> Single precision example: C<< my $single = perkins_leppert_cylinder_nusselt_f32(1e4, 0.71, 1.1); >>

=head2 sanitjai_goldstein_cylinder_nusselt, sanitjai_goldstein_cylinder_nusselt_f32

Tells you how well heat moves between a pipe and fluid flowing across it. Use it for a cylinder in a moderate or fast flow. B<Inputs:> C<< re >>: Reynolds number on the cylinder diameter; finite and greater than zero. Validity range: 2 000 to 90 000. C<< pr >>: Prandtl number; finite and greater than zero. Validity range: 0.7 to 176. C<value> is the Nusselt number (no unit). It is the mean around the cylinder. Example: C<< my $result = sanitjai_goldstein_cylinder_nusselt(1e4, 0.71); >> Single precision example: C<< my $single = sanitjai_goldstein_cylinder_nusselt_f32(1e4, 0.71); >>

=head2 flat_plate_laminar_heat_flux_local_nusselt, flat_plate_laminar_heat_flux_local_nusselt_f32

Tells you how well heat moves at one spot on a plate with smooth flow and a fixed heat input per unit area. Use it for a plate heated evenly. B<Inputs:> C<< re >>: Reynolds number on the distance from the front edge to the spot; finite and greater than zero. C<< pr >>: Prandtl number at the film temperature; finite and greater than zero. C<value> is the Nusselt number (no unit). It describes the spot, not the mean over the plate. Example: C<< my $result = flat_plate_laminar_heat_flux_local_nusselt(1e5, 0.71); >> Single precision example: C<< my $single = flat_plate_laminar_heat_flux_local_nusselt_f32(1e5, 0.71); >>

=head2 flat_plate_turbulent_heat_flux_local_nusselt, flat_plate_turbulent_heat_flux_local_nusselt_f32

Tells you how well heat moves at one spot on a plate with rough flow and a fixed heat input per unit area. Use it for an evenly heated plate in fast flow. B<Inputs:> C<< re >>: Reynolds number on the distance from the front edge to the spot; finite and greater than zero. C<< pr >>: Prandtl number at the film temperature; finite and greater than zero. C<value> is the Nusselt number (no unit). It describes the spot, not the mean over the plate. Example: C<< my $result = flat_plate_turbulent_heat_flux_local_nusselt(1e6, 0.71); >> Single precision example: C<< my $single = flat_plate_turbulent_heat_flux_local_nusselt_f32(1e6, 0.71); >>

=head2 churchill_ozoe_heat_flux_local_nusselt, churchill_ozoe_heat_flux_local_nusselt_f32

Tells you how well heat moves at one spot on an evenly heated plate with smooth flow. Use it when the fluid has a Prandtl number outside the range of the simpler plate formula. B<Inputs:> C<< re >>: Reynolds number on the distance from the front edge to the spot; finite and greater than zero. C<< pr >>: Prandtl number at the film temperature; finite and greater than zero. C<value> is the Nusselt number (no unit). It describes the spot, not the mean over the plate. Example: C<< my $result = churchill_ozoe_heat_flux_local_nusselt(1e5, 0.71); >> Single precision example: C<< my $single = churchill_ozoe_heat_flux_local_nusselt_f32(1e5, 0.71); >>

=head2 unheated_start_laminar_factor, unheated_start_laminar_factor_f32

Tells you how an unheated front part changes heat transfer farther along a plate with smooth flow. Multiply the local Nusselt number by this factor when heating starts after the front edge. B<Inputs:> C<< xi_over_x >>: unheated length divided by distance from the front edge to the spot; finite, at least zero, and less than 1. Both lengths use the same unit. C<value> is a factor with no unit, without an Estimate wrapper. Zero unheated length gives 1. Example: C<< my $result = unheated_start_laminar_factor(0.5); >> Single precision example: C<< my $single = unheated_start_laminar_factor_f32(0.5); >>

=head2 unheated_start_turbulent_factor, unheated_start_turbulent_factor_f32

Tells you how an unheated front part changes heat transfer farther along a plate with rough flow. Multiply the local Nusselt number by this factor when heating starts after the front edge. B<Inputs:> C<< xi_over_x >>: unheated length divided by distance from the front edge to the spot; finite, at least zero, and less than 1. Both lengths use the same unit. C<value> is a factor with no unit, without an Estimate wrapper. Zero unheated length gives 1. Example: C<< my $result = unheated_start_turbulent_factor(0.5); >> Single precision example: C<< my $single = unheated_start_turbulent_factor_f32(0.5); >>

=head2 seban_shimazaki_nusselt, seban_shimazaki_nusselt_f32

Tells you how well heat moves between a liquid metal and its tube when the wall stays at one temperature. Use it for fluids such as liquid sodium that spread heat very quickly. B<Inputs:> C<< pe >>: Péclet number on the inner diameter; finite and at least zero. Validity range: 100 to 10 000. C<value> is the Nusselt number (no unit). Example: C<< my $result = seban_shimazaki_nusselt(1000); >> Single precision example: C<< my $single = seban_shimazaki_nusselt_f32(1000); >>

=head2 skupinski_nusselt, skupinski_nusselt_f32

Tells you how well heat moves between a liquid metal and its tube when heat enters the wall at a fixed rate per unit area. Use it for fluids such as liquid sodium that spread heat very quickly. B<Inputs:> C<< pe >>: Péclet number on the inner diameter; finite and at least zero. Validity range: 100 to 10 000. C<value> is the Nusselt number (no unit). Example: C<< my $result = skupinski_nusselt(1000); >> Single precision example: C<< my $single = skupinski_nusselt_f32(1000); >>

=head2 lyon_nusselt, lyon_nusselt_f32

Tells you how well heat moves between a liquid metal and its tube when heat enters the wall at a fixed rate per unit area. Use it for fluids such as liquid sodium that spread heat very quickly. B<Inputs:> C<< pe >>: Péclet number on the inner diameter; finite and at least zero. Validity range: 100 to 10 000. C<value> is the Nusselt number (no unit). Example: C<< my $result = lyon_nusselt(1000); >> Single precision example: C<< my $single = lyon_nusselt_f32(1000); >>

=head2 hausen_nusselt, hausen_nusselt_f32

Tells you how well heat moves in a tube with smooth flow, when the fluid is still warming up along the first part of the tube. Use it for short tubes with slow flow. B<Inputs:> C<< re >>: Reynolds number, based on the inner diameter. Must be finite and greater than 0. Good range: 2 300 or less. C<< pr >>: Prandtl number. Must be finite and greater than 0. C<< d_over_l >>: inner diameter divided by tube length (both in the same unit). Must be finite and 0 or more. With 0 you get the long-tube value 3.66. C<value> is the mean Nusselt number over the tube length. Example: C<< my $result = hausen_nusselt(1000, 0.71, 0.008); >> Single precision example: C<< my $single = hausen_nusselt_f32(1000, 0.71, 0.008); >>

=head2 sieder_tate_laminar_nusselt, sieder_tate_laminar_nusselt_f32

Tells you how well heat moves in a tube with smooth flow when the fluid is much thicker at the wall than in the middle. Use it for oils in short tubes. B<Inputs:> C<< re >>: Reynolds number, based on the inner diameter. Must be finite and greater than 0. Good range: 2 300 or less. C<< pr >>: Prandtl number. Must be finite and greater than 0. Good range: 0.48 to 16 700. C<< d_over_l >>: inner diameter divided by tube length. Must be finite and 0 or more. C<< viscosity_ratio >>: bulk viscosity divided by wall viscosity. Must be finite and greater than 0. Good range: 0.0044 to 9.75. C<value> is the mean Nusselt number over the tube length. The range flag C<< gz >> is set when C<< re * pr * d_over_l >> is less than 2. Example: C<< my $result = sieder_tate_laminar_nusselt(1000, 5, 0.01, 1.1); >> Single precision example: C<< my $single = sieder_tate_laminar_nusselt_f32(1000, 5, 0.01, 1.1); >>

=head2 vdi_laminar_mean_nusselt_t, vdi_laminar_mean_nusselt_t_f32

Tells you the mean heat transfer in a short tube with smooth flow. Use it when both the flow speed across the tube and the fluid temperature are still changing along the tube. B<Inputs:> C<< re >>: Reynolds number on the inner diameter; finite and greater than zero. Validity limit: at most 2 300. C<< pr >>: Prandtl number; finite and greater than zero. Validity range: 0.1 to 1 000. C<< d_over_l >>: inner diameter divided by tube length; finite and at least zero. C<value> is the Nusselt number (no unit). At C<< d_over_l = 0 >>, the value is 3.66. Example: C<< my $result = vdi_laminar_mean_nusselt_t(1000, 5, 0.01); >> Single precision example: C<< my $single = vdi_laminar_mean_nusselt_t_f32(1000, 5, 0.01); >>

=head2 shah_entry_mean_nusselt_t, shah_entry_mean_nusselt_t_f32

Tells you the mean heat transfer as fluid warms or cools along a tube with smooth flow. Use it when the speed pattern across the tube has already settled. B<Inputs:> C<< re >>: Reynolds number on the inner diameter; finite and greater than zero. Validity limit: at most 2 300. C<< pr >>: Prandtl number; finite and greater than zero. C<< d_over_l >>: inner diameter divided by tube length; finite and at least zero. C<value> is the Nusselt number (no unit). At C<< d_over_l = 0 >>, the value is 3.657. Example: C<< my $result = shah_entry_mean_nusselt_t(1000, 5, 0.01); >> Single precision example: C<< my $single = shah_entry_mean_nusselt_t_f32(1000, 5, 0.01); >>

=head2 shah_london_rectangular_nusselt_t, shah_london_rectangular_nusselt_t_f32

Tells you the heat transfer in a rectangular duct with smooth flow, when the wall stays at one temperature. Use it after the flow and temperature patterns have settled along the duct. B<Inputs:> C<< aspect >>: shorter side divided by longer side; finite and from 0 to 1, inclusive. Zero is the limit for two very wide plates. C<value> is the Nusselt number (no unit). It uses the hydraulic diameter and has no range flag. Example: C<< my $result = shah_london_rectangular_nusselt_t(0.5); >> Single precision example: C<< my $single = shah_london_rectangular_nusselt_t_f32(0.5); >>

=head2 shah_london_rectangular_nusselt_h1, shah_london_rectangular_nusselt_h1_f32

Tells you the heat transfer in a rectangular duct with smooth flow, when heat input per unit length stays the same and the temperature is the same around each cross section. Use it after the flow and temperature patterns have settled along the duct. B<Inputs:> C<< aspect >>: shorter side divided by longer side; finite and from 0 to 1, inclusive. Zero is the limit for two very wide plates. C<value> is the Nusselt number (no unit). It uses the hydraulic diameter and has no range flag. Example: C<< my $result = shah_london_rectangular_nusselt_h1(0.5); >> Single precision example: C<< my $single = shah_london_rectangular_nusselt_h1_f32(0.5); >>

=head2 rectangular_hydraulic_diameter, rectangular_hydraulic_diameter_f32

Tells you which length to use for flow and heat transfer numbers in a rectangular duct. Use it before you form the Reynolds or Nusselt number. B<Inputs:> C<< width >>: duct width; finite and greater than zero. C<< height >>: duct height; finite and greater than zero. C<value> is the hydraulic diameter in the same unit as the inputs, without an Estimate wrapper. The unit is the length unit of C<< width >> and C<< height >>. Example: C<< my $result = rectangular_hydraulic_diameter(0.2, 0.1); >> Single precision example: C<< my $single = rectangular_hydraulic_diameter_f32(0.2, 0.1); >>

=head2 dittus_boelter_nusselt, dittus_boelter_nusselt_f32

Tells you how well heat moves between a smooth round tube and the fluid inside it, when the flow is rough and fully developed. Use it for a quick estimate. It needs only the flow and the fluid, not the friction in the tube. B<Inputs:> C<< re >>: Reynolds number of the flow, based on the inner diameter. Must be finite and greater than 0. Good range: 10 000 or more. C<< pr >>: Prandtl number of the fluid. Must be finite and greater than 0. Good range: 0.6 to 160. C<< heat_flow >>: 0 if the wall heats the fluid, 1 if the fluid gives heat to the wall. 0 or 1. C<value> is the Nusselt number, based on the inner diameter. Example: C<< my $result = dittus_boelter_nusselt(1e4, 0.71, 0); >> Single precision example: C<< my $single = dittus_boelter_nusselt_f32(1e4, 0.71, 0); >>

=head2 gnielinski_nusselt, gnielinski_nusselt_f32

C<NoValue> also occurs when C<< re <= 1000 >> or the denominator is not positive. Tells you how well heat moves between a smooth tube and the fluid in it, when you know the friction factor of the tube. Use it when you have a friction factor and need a heat transfer estimate at lower flow speeds. B<Inputs:> C<< re >>: Reynolds number, based on the inner diameter. Must be finite and greater than 0. Good range: 3 000 to 5 000 000. C<< pr >>: Prandtl number. Must be finite and greater than 0. Good range: 0.5 to 2 000. C<< fd >>: Darcy friction factor of the tube (not the Fanning factor). Must be finite and greater than 0. C<value> is the Nusselt number. Example: C<< my $result = gnielinski_nusselt(1e4, 0.71, 0.03); >> Single precision example: C<< my $single = gnielinski_nusselt_f32(1e4, 0.71, 0.03); >>

=head2 petukhov_friction_factor, petukhov_friction_factor_f32

Tells you the Darcy friction factor of a smooth tube. Use it when you must give a friction factor to another function, for example C<< gnielinski_nusselt >>. B<Inputs:> C<< re >>: Reynolds number, based on the inner diameter. Must be finite and greater than 0. Good range: 3 000 to 5 000 000. C<value> is the Darcy friction factor (dimensionless). Example: C<< my $result = petukhov_friction_factor(1e5); >> Single precision example: C<< my $single = petukhov_friction_factor_f32(1e5); >>

=head2 haaland_friction_factor, haaland_friction_factor_f32

Tells you how much a rough pipe resists the fluid flowing through it. Use the Darcy friction factor to estimate pressure loss or to supply a heat transfer function. B<Inputs:> C<< re >>: Reynolds number on the inner diameter; finite and greater than zero. Validity range: 4 000 to 10^8. C<< rel_roughness >>: wall roughness height divided by inner diameter; finite and at least zero. Validity range: 0 to 0.05. C<value> is the Darcy friction factor (no unit). Example: C<< my $result = haaland_friction_factor(1e4, 0.001); >> Single precision example: C<< my $single = haaland_friction_factor_f32(1e4, 0.001); >>

=head2 swamee_jain_friction_factor, swamee_jain_friction_factor_f32

Tells you how much a rough pipe resists the fluid flowing through it. Use the Darcy friction factor to estimate pressure loss or to supply a heat transfer function. B<Inputs:> C<< re >>: Reynolds number on the inner diameter; finite and greater than zero. Validity range: 5 000 to 10^8. C<< rel_roughness >>: wall roughness height divided by inner diameter; finite and at least zero. Validity range: 0.000001 to 0.05. C<value> is the Darcy friction factor (no unit). Example: C<< my $result = swamee_jain_friction_factor(1e4, 0.001); >> Single precision example: C<< my $single = swamee_jain_friction_factor_f32(1e4, 0.001); >>

=head2 colebrook_friction_factor, colebrook_friction_factor_f32

Tells you how much a rough pipe resists the fluid flowing through it. Use the Darcy friction factor to estimate pressure loss or to supply a heat transfer function. B<Inputs:> C<< re >>: Reynolds number on the inner diameter; finite and greater than zero. Validity range: 4 000 to 10^8. C<< rel_roughness >>: wall roughness height divided by inner diameter; finite and at least zero. Validity range: 0 to 0.05. C<value> is the Darcy friction factor (no unit). Example: C<< my $result = colebrook_friction_factor(1e4, 0.001); >> Single precision example: C<< my $single = colebrook_friction_factor_f32(1e4, 0.001); >>

=head2 churchill_chu_vertical_plate_nusselt, churchill_chu_vertical_plate_nusselt_f32

Tells you how well heat moves between a tall wall and the still air or liquid next to it. Use it for a hot or cold wall, from a smooth to a rough flow. B<Inputs:> C<< ra >>: Rayleigh number, based on the plate height and the film temperature. Must be finite and 0 or more. Good range: 1 000 000 000 000 (10^12) or less. C<< pr >>: Prandtl number. Must be finite and greater than 0. C<value> is the mean Nusselt number. Example: C<< my $result = churchill_chu_vertical_plate_nusselt(1e6, 0.7); >> Single precision example: C<< my $single = churchill_chu_vertical_plate_nusselt_f32(1e6, 0.7); >>

=head2 churchill_chu_vertical_plate_laminar_nusselt, churchill_chu_vertical_plate_laminar_nusselt_f32

Tells you how well heat moves between a tall wall and the still fluid next to it, when the flow along the wall is smooth. Use it when the Rayleigh number is below one billion. B<Inputs:> C<< ra >>: Rayleigh number, based on the plate height and the film temperature. Must be finite and 0 or more. Good range: 1 000 000 000 (10^9) or less. C<< pr >>: Prandtl number. Must be finite and greater than 0. C<value> is the mean Nusselt number. Example: C<< my $result = churchill_chu_vertical_plate_laminar_nusselt(1e6, 0.71); >> Single precision example: C<< my $single = churchill_chu_vertical_plate_laminar_nusselt_f32(1e6, 0.71); >>

=head2 churchill_chu_horizontal_cylinder_nusselt, churchill_chu_horizontal_cylinder_nusselt_f32

Tells you how well heat moves between a horizontal rod or pipe and the still fluid around it. Use it for a hot pipe in a room. B<Inputs:> C<< ra >>: Rayleigh number, based on the cylinder diameter and the film temperature. Must be finite and 0 or more. Good range: 10^12 or less. C<< pr >>: Prandtl number. Must be finite and greater than 0. C<value> is the mean Nusselt number. Example: C<< my $result = churchill_chu_horizontal_cylinder_nusselt(1e6, 0.71); >> Single precision example: C<< my $single = churchill_chu_horizontal_cylinder_nusselt_f32(1e6, 0.71); >>

=head2 churchill_sphere_natural_nusselt, churchill_sphere_natural_nusselt_f32

Tells you how well heat moves between a ball and the still fluid around it. Use it for a hot ball, a tank or a sensor head in still air. B<Inputs:> C<< ra >>: Rayleigh number, based on the sphere diameter and the film temperature. Must be finite and 0 or more. Good range: 10^11 or less. C<< pr >>: Prandtl number. Must be finite and greater than 0. Good range: 0.7 or more. C<value> is the mean Nusselt number. Example: C<< my $result = churchill_sphere_natural_nusselt(1e6, 0.71); >> Single precision example: C<< my $single = churchill_sphere_natural_nusselt_f32(1e6, 0.71); >>

=head2 mixed_convection_nusselt, mixed_convection_nusselt_f32

With positive forced flow and opposing flow, the natural term must be smaller than the forced term. Otherwise the call throws C<NoValue>. Tells you the combined heat transfer when both a fan or pump and natural flow move the fluid. Use it when the two causes of flow have similar strength. B<Inputs:> C<< nu_forced >>: Nusselt number from forced flow; finite and at least zero. C<< nu_natural >>: Nusselt number from natural flow; finite and at least zero. Use the same surface and length scale for both numbers. C<< exponent >>: combination power; finite and greater than zero. Validity range: 3 to 4. C<< assisting >>: 1 if natural flow helps forced flow, 0 if it opposes it. 0 or 1. C<value> is the Nusselt number (no unit). If C<< nu_forced >> is zero, it returns the natural value for either direction. Example: C<< my $result = mixed_convection_nusselt(50, 20, 3, 1); >> Single precision example: C<< my $single = mixed_convection_nusselt_f32(50, 20, 3, 1); >>

=head2 richardson_number, richardson_number_f32

Tells you whether natural flow matters next to a forced flow. Use it to decide whether to include both in a heat transfer estimate. B<Inputs:> C<< gr >>: Grashof number; finite and at least zero. C<< re >>: Reynolds number; finite and greater than zero. Use the same length scale and fluid properties for both. C<value> is the Richardson number (no unit). The validity range for the result is 0.1 to 10. Example: C<< my $result = richardson_number(1e8, 1e4); >> Single precision example: C<< my $single = richardson_number_f32(1e8, 1e4); >>

=head2 popiel_churchill_vertical_cylinder_nusselt, popiel_churchill_vertical_cylinder_nusselt_f32

Tells you how well heat moves between an upright pipe and still fluid around it. Use it when the curved wall makes a flat wall estimate too small. B<Inputs:> C<< ra >>: Rayleigh number on the cylinder height; finite and greater than zero. Validity limit: at most 10^12. C<< pr >>: Prandtl number at the film temperature; finite and greater than zero. Validity range: 0.01 to 100. C<< l_over_d >>: cylinder height divided by diameter; finite and greater than zero. C<value> is the Nusselt number (no unit). It uses cylinder height as its length. Example: C<< my $result = popiel_churchill_vertical_cylinder_nusselt(1e6, 0.71, 10); >> Single precision example: C<< my $single = popiel_churchill_vertical_cylinder_nusselt_f32(1e6, 0.71, 10); >>

=head2 kuehn_goldstein_horizontal_cylinder_nusselt, kuehn_goldstein_horizontal_cylinder_nusselt_f32

Tells you how well heat moves between a horizontal pipe and still fluid around it. Use it across a wide range of natural flow strengths. B<Inputs:> C<< ra >>: Rayleigh number on the cylinder diameter; finite and greater than zero. C<< pr >>: Prandtl number at the film temperature; finite and greater than zero. C<value> is the Nusselt number (no unit). It uses diameter as its length and has no range flag. Example: C<< my $result = kuehn_goldstein_horizontal_cylinder_nusselt(1e6, 0.71); >> Single precision example: C<< my $single = kuehn_goldstein_horizontal_cylinder_nusselt_f32(1e6, 0.71); >>

=head2 zukauskas_tube_bank_nusselt, zukauskas_tube_bank_nusselt_f32

Tells you how well heat moves in a bank of tubes with a fluid that flows across them. Use it for a heat exchanger with 20 rows or more. B<Inputs:> C<< layout >>: Tube layout: 0 for aligned tubes (straight lines), 1 for staggered tubes (zigzag). 0 or 1. C<< re >>: Reynolds number, based on the tube diameter and the largest velocity in the bank. Must be finite and greater than 0. Good range: 10 to 2 000 000. C<< pr >>: Prandtl number of the bulk fluid. Must be finite and greater than 0. Good range: 0.7 to 500. C<< pr_wall >>: Prandtl number at the wall. Must be finite and greater than 0. C<< st_over_sl >>: the pitch across the flow divided by the pitch along the flow. Must be finite and greater than 0. For aligned tubes, 0.7 or more. C<value> is the mean Nusselt number for a bank of 20 rows or more. Example: C<< my $result = zukauskas_tube_bank_nusselt(1, 1e4, 0.71, 0.7, 1); >> Single precision example: C<< my $single = zukauskas_tube_bank_nusselt_f32(1, 1e4, 0.71, 0.7, 1); >>

=head2 zukauskas_row_correction, zukauskas_row_correction_f32

Tells you by how much to lower the heat transfer for a bank with fewer than 20 rows. Multiply the result of C<< zukauskas_tube_bank_nusselt >> by this factor. B<Inputs:> C<< layout >>: Tube layout: 0 for aligned tubes (straight lines), 1 for staggered tubes (zigzag). 0 or 1. C<< rows >>: Number of tube rows along the flow. A whole number from 1 to 4 294 967 295. With 20 or more the factor is 1. C<value> is the factor (dimensionless, 1 or less). It has no range flag. Throws C<InvalidInput> for an invalid layout or a zero row count. Shared errors are in L</ERRORS>. Example: C<< my $result = zukauskas_row_correction(1, 5); >> Single precision example: C<< my $single = zukauskas_row_correction_f32(1, 5); >>

=head2 tube_bank_max_velocity_ratio, tube_bank_max_velocity_ratio_f32

Tells you how much faster the fluid moves in the narrow gaps of a tube bank than in front of the bank. Use it to find the speed for the Reynolds number of C<< zukauskas_tube_bank_nusselt >>. B<Inputs:> C<< layout >>: Tube layout: 0 for aligned tubes (straight lines), 1 for staggered tubes (zigzag). 0 or 1. C<< st_over_d >>: the pitch across the flow divided by the tube diameter. Must be finite and greater than 1. C<< sl_over_d >>: the pitch along the flow divided by the tube diameter. Must be finite and greater than 0. For a staggered bank, the diagonal pitch must also be greater than 1 tube diameter. C<value> is the ratio of the largest speed to the approach speed (dimensionless). It has no range flag. Example: C<< my $result = tube_bank_max_velocity_ratio(1, 1.5, 1.5); >> Single precision example: C<< my $single = tube_bank_max_velocity_ratio_f32(1, 1.5, 1.5); >>

=head1 ERRORS

A C error throws an object of L<Math::RiceMath::HtConv::Error> with one of these class suffixes:

C<Math::RiceMath::HtConv::Error::InvalidInput>: An input is outside the formula domain, or an integer code is invalid.

C<Math::RiceMath::HtConv::Error::NoValue>: Valid inputs give no finite positive result. For example, Gnielinski needs C<< re > 1000 >> and a positive denominator.

C<Math::RiceMath::HtConv::Error::OutOfRange>: The C core reports a range error. Ordinary extrapolation returns a flagged value.

C<Math::RiceMath::HtConv::Error::NullPointer>: The C library received a null pointer.

C<Math::RiceMath::HtConv::Error::Panic>: The C layer caught a panic of the core.

C<Math::RiceMath::HtConv::Error::UnknownError>: The C error kind is unknown.

C<Math::RiceMath::HtConv::Error::LibraryNotFound>: No native library was found, or an explicit override names a missing file.

Use C<eval> to catch an exception. Save C<$@> and test its class with C<< $error->isa(...) >>. An exception is true in a boolean test and stringifies to C<message>. C<throw(%fields)> creates and throws it. All fields have methods of the same name. C<status> is the full C status. C<kind> is C<< status & 255 >>. C<kind_name> is its text name. C<position> is the zero-based argument index, or undef. When known, C<status> is C<kind + 256 * (position + 1)>. C<field> names the input. C<reason> gives the cause. C<expected>, C<found>, C<index>, C<expected_value> and C<found_value> are undef unless their C detail bits are set. Each call has its own buffer. A later successful call does not change an exception. C<LibraryNotFound> has C<message> and C<kind_name>; other fields are undef. Wrong argument counts croak with a plain message.

=head1 NUMBER TYPES AND ACCURACY

Plain names pass Perl numbers as C double and compute in f64. C<_f32> names round floating inputs to C float and compute in f32. The result is a Perl number. An f32 value has about 7 decimal digits. Floating inputs are converted by FFI::Platypus. This wrapper has no separate string parser or exact-decimal interface. Give valid integer codes and counts: C<heat_flow> is 0 to the fluid or 1 from it; C<layout> is 0 aligned or 1 staggered; C<assisting> is 0 opposing or 1 assisting. C<rows> is an unsigned 32-bit count, from 1 to 4294967295. Inputs and results are dimensionless except C<width>, C<height> and hydraulic diameter, which share one length unit. Range codes are 0 in range, 1 C<re>, 2 C<pr>, 3 C<ra>, 4 C<re_c>, 5 C<viscosity_ratio>, 6 C<h_over_l>, 7 C<st_over_sl>, 8 C<pe>, 9 C<gz>, and 255 other. The wrapper returns C results without change. Tests compare result bits and range codes through Perl and C. The core was compared with an mpmath oracle at 70 digits. Each reference row has its own error bound. The validation report covers 31 functions, with 4026 rows in each precision. The other 23 Perl functions are not in that report. Its C<worst> field is the largest error divided by the allowed bound. Values at most 1 meet that bound. The largest reported values are 6.160 in f64 (C<dittus_boelter_nusselt>) and 3.887 in f32. The report does not claim that bounds hold above 1. These numerical checks do not give a guarantee of physical accuracy outside the correlation's stated range. See L<https://github.com/ricemath/ricemath-ht-conv/blob/HEAD/docs/validation-report.json> for the validation report.

=head1 SEE ALSO

L<Math::RiceMath>, L<Math::RiceMath::HtConv::Error>, L<Math::RiceMath::HtConv::FFI>, L<FFI::Platypus>, L<https://github.com/ricemath/ricemath-ht-conv/blob/HEAD/docs/perl.md>, L<https://ricemath.com/>.

=head1 SUPPORT

Report issues at L<https://github.com/ricemath/ricemath-ht-conv/issues>. See L<https://metacpan.org/pod/Math::RiceMath::HtConv> for the CPAN module page.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option. See the distribution LICENSE file and L<https://justanyone.com>.

=cut
