package Math::RiceMath::FluidChannel;
use 5.020;
use strict;
use warnings;
use Exporter                          qw(import);
use Math::RiceMath::FluidChannel::FFI ();
our $VERSION = 'v0.1.2';
use File::Basename qw(dirname);
use File::Spec     ();
my $root = File::Spec->rel2abs(__FILE__);
$root = dirname($root) for 1 .. 5;

sub library_names {
    my ($os) = @_;
    return qw(ricemath_fluid_channel_capi.dll libricemath_fluid_channel_capi.dll)
        if $os eq 'MSWin32';
    return 'libricemath_fluid_channel_capi.dylib' if $os eq 'darwin';
    return 'libricemath_fluid_channel_capi.so';
}

sub _first_library {
    my ( $names, @dirs ) = @_;
    for my $dir (@dirs) {
        next if !defined $dir || ref $dir || $dir eq q{};
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return File::Spec->rel2abs($path) if -f $path;
        }
    }
    return;
}

sub _alien_library {
    my ($names) = @_;
    my $path = eval {
        require Alien::RiceMath;
        my @paths = Alien::RiceMath->can('dynamic_libs') ? Alien::RiceMath->dynamic_libs() : ();
        my ($file) = grep { defined $_ && !ref $_ && -f $_ } @paths;
        if ( defined $file ) { File::Spec->rel2abs($file) }
        else {
            my $dir = Alien::RiceMath->dist_dir();
            _first_library( $names, $dir, File::Spec->catdir( $dir, 'lib' ) );
        }
    };
    return $path;
}

sub _check_library {
    my $path = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => 'ricemath_fluid_channel_capi' );
    };
    return defined $path && -f $path ? File::Spec->rel2abs($path) : undef;
}

sub library_path {
    my @names    = library_names($^O);
    my $override = $ENV{RICEMATH_FLUID_CHANNEL_LIB};
    if ( defined $override && length $override ) {
        return File::Spec->rel2abs($override) if -f $override;
        return _missing_library( \@names, $override );
    }
    my $path = _alien_library( \@names );
    return $path if defined $path;
    $path = _first_library(
        \@names,
        map {
            ref $_ ? () : File::Spec->catdir( $_, qw(auto share dist Math-RiceMath-FluidChannel) )
        } @INC
    );
    return $path if defined $path;
    $path = _check_library();
    return $path if defined $path;
    my @vars      = $^O eq 'MSWin32' ? ('PATH') : qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    my $separator = $^O eq 'MSWin32' ? qr/;/xms : qr/:/xms;
    my @dirs      = map { split $separator, $ENV{$_} // q{} } @vars;
    $path = _first_library( \@names, @dirs, qw(/usr/local/lib /usr/lib /opt/homebrew/lib) );
    return $path if defined $path;
    $path = _first_library( \@names, File::Spec->catdir( $root, qw(target release) ) );
    return $path if defined $path;
    return _missing_library( \@names, '(unset)' );
}

sub _missing_library {
    my ( $names, $override ) = @_;
    return Math::RiceMath::FluidChannel::Error::LibraryNotFound->throw(
              message => 'Library not found: RICEMATH_FLUID_CHANNEL_LIB='
            . $override
            . '; expected '
            . join( ', ', @{$names} )
            . '; repository fallback target/release; get the C library from '
            . 'https://github.com/ricemath/ricemath-fluid-channel/releases' );
}

our @EXPORT_OK;
my @functions = (
    [qw(normal_depth section discharge n slope k)],
    [qw(chezy_normal_depth section discharge c slope)],
    [qw(culvert_full_flow_loss culvert discharge k g)],
    [qw(culvert_outlet_control_headwater culvert discharge k g outlet_depth slope)],
    [qw(flow_area section depth)],
    [qw(wetted_perimeter section depth)],
    [qw(top_width section depth)],
    [qw(hydraulic_radius section depth)],
    [qw(centroid_depth section depth)],
    [qw(froude_number section depth discharge g)],
    [qw(critical_depth section discharge g)],
    [qw(specific_energy section depth discharge g)],
    [qw(alternate_depth section depth discharge g)],
    [qw(specific_force section depth discharge g)],
    [qw(sequent_depth section depth discharge g)],
    [qw(jump_head_loss section depth discharge g)],
    [qw(culvert_full_flow_discharge culvert loss k g)],
    [qw(culvert_outlet_control_discharge culvert headwater k g outlet_depth slope)],
    [qw(minimum_specific_energy section discharge g)],
    [qw(energy_discharge section depth energy g)],
    [qw(max_discharge_at_energy section energy g)],
    [qw(friction_slope section depth discharge n k)],
    [qw(gvf_slope section depth discharge n slope k g)],
    [qw(direct_step_length section discharge n slope k g depths steps)],
    [qw(profile_class section depth discharge n slope k g)],
    [qw(standard_step_depth section discharge n slope k g depth dx)],
    [qw(standard_step_profile section reach depth stations depths)],
    [qw(manning_discharge section depth n slope k)],
    [qw(chezy_discharge section depth c slope)],
    [qw(critical_slope section discharge n k g)],
    [qw(manning_roughness section depth discharge slope k)],
    [qw(chezy_coefficient section depth discharge slope)],
    [qw(mean_boundary_shear_stress section depth slope density g)],
    [qw(rectangular_weir_discharge width head cd g)],
    [qw(v_notch_weir_discharge angle head cd g)],
    [qw(broad_crested_weir_discharge width head cd g)],
    [qw(rectangular_weir_head width discharge cd g)],
    [qw(trapezoidal_weir_discharge width side_slope head cd g)],
    [qw(trapezoidal_weir_head width side_slope discharge cd g)],
    [qw(v_notch_weir_head angle discharge cd g)],
);
{
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install only the fixed function table names.
    for my $row (@functions) {
        my ( $base, @args ) = @{$row};
        for my $suffix ( q{}, '_f32' ) {
            push @EXPORT_OK, my $name = $base . $suffix;
            *{ __PACKAGE__ . "::$name" }
                = Math::RiceMath::FluidChannel::FFI::make_function( "rm_fluidchannel_$base$suffix",
                \@args, $suffix );
        }
    }
}
1;
__END__
=head1 NAME

Math::RiceMath::FluidChannel - Open-channel hydraulics (section geometry, uniform and gradually varied flow, weirs and culverts) from a verified Rust core

=head1 VERSION

This document describes version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FluidChannel qw(flow_area manning_discharge froude_number);

    # SI inputs: lengths in metres, discharge in cubic metres per second, k = 1.
    my $section   = { kind => 0, width => 3 };
    my $depth     = 1;
    my $discharge = manning_discharge( $section, $depth, 0.03, 0.001, 1 );
    printf "Area: %.3f m^2\n", flow_area( $section, $depth );
    printf "Manning discharge: %.6f m^3/s\n", $discharge;
    printf "Froude number: %.6f\n", froude_number( $section, $depth, $discharge, 9.81 );

    # A bad input throws an error object.
    my $ok = eval { flow_area( $section, -1 ); 1 };
    if ( !$ok && ref $@ ) {
        printf "Caught %s for %s\n", $@->kind_name, $@->field;
    }

=head1 DESCRIPTION

This module calculates open-channel hydraulics. It covers section geometry,
critical flow, uniform flow, specific energy, hydraulic jumps, gradually
varied flow, weirs and culverts under outlet control.

The formulas are in a verified Rust core. This module calls the core through
the C<ricemath-fluid-channel-capi> C shared library. It uses L<FFI::Platypus>
for the calls. The Perl code has no formula of its own. Prebuilt binaries are at
L<https://github.com/ricemath/ricemath-fluid-channel/releases>. You can also
set C<RICEMATH_FLUID_CHANNEL_LIB> to the native library file.

Functions take positional arguments. Section and culvert arguments are hash
references with C fields. Section kind: 0 rectangle, 1 trapezoid, 2 triangle,
3 circle. Culvert barrel: 0 circle, 1 box. Use one set of units in each call.
The caller gives g, k and every roughness or weir coefficient. Each C<_f32>
twin uses single precision.

Set C<RICEMATH_FLUID_CHANNEL_LIB> to the native library file to select it
explicitly. A missing explicit file raises C<LibraryNotFound>. An empty override
uses discovery. The loader then checks optional L<Alien::RiceMath>
(C<dynamic_libs> or C<dist_dir>), installed distribution share directories under
each entry in C<@INC>, optional L<FFI::CheckLib>, system search paths, and the
repository C<target/release> directory, in that order. Linux uses F<.so>, macOS
uses F<.dylib>, and Windows uses F<.dll>. Neither optional discovery module is
required.

=head1 INSTALLATION

First, install the prebuilt C<ricemath-fluid-channel-capi> shared library from
L<https://github.com/ricemath/ricemath-fluid-channel/releases>. As an
alternative, set C<RICEMATH_FLUID_CHANNEL_LIB> to the library file. Then install
the module:

    cpanm Math::RiceMath::FluidChannel

The module needs Perl 5.20 or newer and L<FFI::Platypus> 2.00 or newer.

=head1 EXPORTS

The module exports nothing by default. Each function in C<@EXPORT_OK> is
available on request:

    use Math::RiceMath::FluidChannel qw(flow_area flow_area_f32);

Every function listed under L</FUNCTIONS> has a double-precision name and a
second name with the suffix C<_f32>. Both names are in C<@EXPORT_OK>.

=head1 FUNCTIONS

All functions take positional arguments. A scalar function returns a number and
throws an exception on failure. C<standard_step_profile> writes an array and
returns 1. Depth is above the invert, which is the lowest point of the section.
A side slope is horizontal over vertical. A V-notch angle is the full angle in
radians. C<profile_class> returns an integer from 0 to 11 for the classes M1,
M2, M3, S1, S2, S3, C1, C3, H2, H3, A2 and A3 in this order.

C<section> is a hash reference. Kind 0 (rectangle) needs C<width>. Kind 1
(symmetric trapezoid) needs C<bottom_width> and C<side_slope>. Kind 2
(triangle) needs C<side_slope>. Kind 3 (part-full circle) needs C<diameter>.
C<culvert> is a hash reference with C<barrel>, C<length>, C<n> and
C<entrance_loss>. A circle uses C<diameter>. A box uses C<span> and C<rise>.
C<reach> is a hash reference with C<discharge>, C<n>, C<slope>, C<k> and C<g>.
A field that you omit is 0, so give every field that the function reads.

=head2 flow_area

Tells you how big the cross section of the water is, when you know the shape of the channel and the depth of the water.

Call form: C<< flow_area( $section, $depth ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(flow_area); >>. For single precision, call C<< flow_area_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0; for a circle at most the diameter.

Returns: A number. The area of the water, in length squared.

Errors: An input is not a finite number, a size is out of range, or the depth is 0, negative or above the diameter of a circle. It also fails when the result is too large for the number type. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>, C<< Math::RiceMath::FluidChannel::Error::NoValue >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = flow_area( $section, 1.0 );
    printf "%.6g\n", $value;

    # prints: 3

=head2 wetted_perimeter

Tells you how much of the channel wall the water touches, when you know the shape and the depth.

Call form: C<< wetted_perimeter( $section, $depth ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(wetted_perimeter); >>. For single precision, call C<< wetted_perimeter_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0; for a circle at most the diameter.

Returns: A number. The length of the wet wall, in length units.

Errors: An input is not finite, a size is out of range, or the depth is out of range. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = wetted_perimeter( $section, 1.0 );
    printf "%.6g\n", $value;

    # prints: 5

=head2 top_width

Tells you how wide the water surface is, when you know the shape and the depth.

Call form: C<< top_width( $section, $depth ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(top_width); >>. For single precision, call C<< top_width_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0; for a circle at most the diameter.

Returns: A number. The width of the surface, in length units.

Errors: An input is not finite, a size is out of range, or the depth is out of range. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = top_width( $section, 1.0 );
    printf "%.6g\n", $value;

    # prints: 3

=head2 hydraulic_radius

Tells you how well the channel shape carries water at a given depth. You need it for flow calculations.

Call form: C<< hydraulic_radius( $section, $depth ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(hydraulic_radius); >>. For single precision, call C<< hydraulic_radius_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0; for a circle at most the diameter.

Returns: A number. The hydraulic radius, in length units.

Errors: An input is not finite, a size is out of range, or the depth is out of range. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = hydraulic_radius( $section, 1.0 );
    printf "%.6g\n", $value;

    # prints: 0.6

=head2 centroid_depth

Tells you how far below the water surface the centre of the water area lies. You need it to find the push of the water.

Call form: C<< centroid_depth( $section, $depth ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(centroid_depth); >>. For single precision, call C<< centroid_depth_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0; for a circle at most the diameter.

Returns: A number. The depth of the centre of the water area below the surface, in length units.

Errors: An input is not finite, a size is out of range, or the depth is out of range. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = centroid_depth( $section, 1.0 );
    printf "%.6g\n", $value;

    # prints: 0.5

=head2 froude_number

Tells you how fast the water moves compared with a small surface wave, when you know the depth and the discharge. A result below 1 means slow flow. A result above 1 means fast flow.

Call form: C<< froude_number( $section, $depth, $discharge, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(froude_number); >>. For single precision, call C<< froude_number_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0.

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: volume each unit of time, 0 or more.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The Froude number, a number without unit.

Errors: An input is not finite, the section or the depth is out of range, the discharge is negative, or C<< g >> is 0 or negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = froude_number( $section, 1.0, 2.5, 9.81 );
    printf "%.6g\n", $value;

    # prints: 0.266063

=head2 critical_depth

Tells you the depth at which the water is at the limit between slow and fast flow, when you know the discharge.

Call form: C<< critical_depth( $section, $discharge, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(critical_depth); >>. For single precision, call C<< critical_depth_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: volume each unit of time, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The critical depth, in length units.

Errors: An input is not finite, the section is out of range, the discharge or C<< g >> is 0 or negative, or the solver does not find an answer. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = critical_depth( $section, 2.5, 9.81 );
    printf "%.6g\n", $value;

    # prints: 0.413672

=head2 manning_discharge

Tells you how much water a channel carries at a steady depth, when you know its shape, slope and wall roughness.

Call form: C<< manning_discharge( $section, $depth, $n, $slope, $k ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(manning_discharge); >>. For single precision, call C<< manning_discharge_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0.

Input C<< n >>. Type: C<< number >>. Unit: none (see the meaning). Manning roughness. You give it. Limits: Manning roughness, above 0.

Input C<< slope >>. Type: C<< number >>. Unit: none. Bed slope. Limits: bed slope, 0 or more.

Input C<< k >>. Type: C<< number >>. Unit: none. Unit factor: 1 for SI, 1.486 for US customary units. Limits: unit factor, above 0; 1 for SI.

Returns: A number. The discharge, in volume each unit of time.

Errors: An input is not finite, the section or the depth is out of range, C<< n >> or C<< k >> is 0 or negative, or the slope is negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = manning_discharge( $section, 1.0, 0.03, 0.001, 1 );
    printf "%.6g\n", $value;

    # prints: 2.24958

=head2 chezy_discharge

Tells you how much water a channel carries at a steady depth, when you give the Chezy coefficient for the wall drag.

Call form: C<< chezy_discharge( $section, $depth, $c, $slope ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(chezy_discharge); >>. For single precision, call C<< chezy_discharge_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0.

Input C<< c >>. Type: C<< number >>. Unit: square root of length per time. Chezy coefficient. Limits: Chezy coefficient, square root of length per time, above 0.

Input C<< slope >>. Type: C<< number >>. Unit: none. Bed slope. Limits: bed slope, 0 or more.

Returns: A number. The discharge, in volume each unit of time.

Errors: An input is not finite, the section or the depth is out of range, C<< c >> is 0 or negative, or the slope is negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = chezy_discharge( $section, 1.0, 40, 0.001 );
    printf "%.6g\n", $value;

    # prints: 2.93939

=head2 critical_slope

Tells you the bed slope at which the water flows at the critical depth for a given discharge. Use it to compare the bed slope with the slope for critical flow.

Call form: C<< critical_slope( $section, $discharge, $n, $k, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(critical_slope); >>. For single precision, call C<< critical_slope_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: above 0.

Input C<< n >>. Type: C<< number >>. Unit: none (see the meaning). Manning roughness. You give it. Limits: Manning roughness, above 0.

Input C<< k >>. Type: C<< number >>. Unit: none. Unit factor: 1 for SI, 1.486 for US customary units. Limits: unit factor, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The critical slope, a number without unit.

Errors: An input is not finite, the section is out of range, or the discharge, C<< n >>, C<< k >> or C<< g >> is 0 or negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = critical_slope( $section, 2.5, 0.03, 1, 9.81 );
    printf "%.6g\n", $value;

    # prints: 0.0163956

=head2 manning_roughness

Tells you the Manning roughness of a channel, when you measured the discharge, the depth and the slope.

Call form: C<< manning_roughness( $section, $depth, $discharge, $slope, $k ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(manning_roughness); >>. For single precision, call C<< manning_roughness_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0.

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: above 0.

Input C<< slope >>. Type: C<< number >>. Unit: none. Bed slope. Limits: no unit, above 0.

Input C<< k >>. Type: C<< number >>. Unit: none. Unit factor: 1 for SI, 1.486 for US customary units. Limits: unit factor, above 0.

Returns: A number. The Manning roughness C<< n >>, in s/m^(1/3) with SI inputs.

Errors: An input is not finite, the section or the depth is out of range, or the discharge, the slope or C<< k >> is 0 or negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = manning_roughness( $section, 1.0, 2.5, 0.001, 1 );
    printf "%.6g\n", $value;

    # prints: 0.0269949

=head2 chezy_coefficient

Tells you the Chezy coefficient of a channel, when you measured the discharge, the depth and the slope.

Call form: C<< chezy_coefficient( $section, $depth, $discharge, $slope ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(chezy_coefficient); >>. For single precision, call C<< chezy_coefficient_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0.

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: above 0.

Input C<< slope >>. Type: C<< number >>. Unit: none. Bed slope. Limits: no unit, above 0.

Returns: A number. The Chezy coefficient, in square root of length per time.

Errors: An input is not finite, the section or the depth is out of range, or the discharge or the slope is 0 or negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = chezy_coefficient( $section, 1.0, 2.5, 0.001 );
    printf "%.6g\n", $value;

    # prints: 34.0207

=head2 mean_boundary_shear_stress

Tells you the average drag force of the water on the channel wall, for each unit of wall area. You need it to check if the wall will wear away.

Call form: C<< mean_boundary_shear_stress( $section, $depth, $slope, $density, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(mean_boundary_shear_stress); >>. For single precision, call C<< mean_boundary_shear_stress_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0.

Input C<< slope >>. Type: C<< number >>. Unit: none. Bed slope. Limits: no unit, 0 or more.

Input C<< density >>. Type: C<< number >>. Unit: mass per volume. Density of water. Limits: mass of water for each unit of volume, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The shear stress, in force for each unit of area.

Errors: An input is not finite, the section or the depth is out of range, the slope is negative, or the density or C<< g >> is 0 or negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = mean_boundary_shear_stress( $section, 1.0, 0.001, 1000, 9.81 );
    printf "%.6g\n", $value;

    # prints: 5.886

=head2 normal_depth

Tells you how deep the water is when it flows at a steady speed down a channel, when you know the discharge, the slope and the roughness.

Call form: C<< normal_depth( $section, $discharge, $n, $slope, $k ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(normal_depth); >>. For single precision, call C<< normal_depth_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: above 0.

Input C<< n >>. Type: C<< number >>. Unit: none (see the meaning). Manning roughness. You give it. Limits: Manning roughness, above 0.

Input C<< slope >>. Type: C<< number >>. Unit: none. Bed slope. Limits: no unit, above 0.

Input C<< k >>. Type: C<< number >>. Unit: none. Unit factor: 1 for SI, 1.486 for US customary units. Limits: unit factor, above 0.

Returns: A number. The normal depth, in length units. For a circle, it gives the shallower root, up to the depth of largest discharge.

Errors: An input is not finite, the section is out of range, or the discharge, C<< n >>, C<< slope >> or C<< k >> is 0 or negative. For a circle, it also fails when the discharge is more than the pipe can carry. It fails when the solver does not find an answer. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = normal_depth( $section, 2.5, 0.03, 0.001, 1 );
    printf "%.6g\n", $value;

    # prints: 1.07866

=head2 chezy_normal_depth

Tells you how deep the water is when it flows at a steady speed, when you use the Chezy coefficient for the wall drag.

Call form: C<< chezy_normal_depth( $section, $discharge, $c, $slope ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(chezy_normal_depth); >>. For single precision, call C<< chezy_normal_depth_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: above 0.

Input C<< c >>. Type: C<< number >>. Unit: square root of length per time. Chezy coefficient. Limits: Chezy coefficient, square root of length per time, above 0.

Input C<< slope >>. Type: C<< number >>. Unit: none. Bed slope. Limits: no unit, above 0.

Returns: A number. The normal depth, in length units. For a circle, it gives the shallower root, up to the depth of largest discharge.

Errors: An input is not finite, the section is out of range, or the discharge, C<< c >> or C<< slope >> is 0 or negative. For a circle, it also fails when the discharge is more than the pipe can carry. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = chezy_normal_depth( $section, 2.5, 40, 0.001 );
    printf "%.6g\n", $value;

    # prints: 0.883517

=head2 specific_energy

Tells you how much energy the water has, as a height, when you know the depth and the discharge.

Call form: C<< specific_energy( $section, $depth, $discharge, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(specific_energy); >>. For single precision, call C<< specific_energy_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0.

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: 0 or more.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The specific energy, in length units.

Errors: An input is not finite, the section or the depth is out of range, the discharge is negative, or C<< g >> is 0 or negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = specific_energy( $section, 1.0, 2.5, 9.81 );
    printf "%.6g\n", $value;

    # prints: 1.03539

=head2 alternate_depth

Tells you the second depth at which the water has the same energy. Water can flow slowly and deep, or fast and shallow, with the same energy.

Call form: C<< alternate_depth( $section, $depth, $discharge, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(alternate_depth); >>. For single precision, call C<< alternate_depth_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0.

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The alternate depth, in length units.

Errors: An input is not finite, the section or the depth is out of range, or the discharge or C<< g >> is 0 or negative. For a circle, it fails when no other depth has this energy. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = alternate_depth( $section, 1.0, 2.5, 9.81 );
    printf "%.6g\n", $value;

    # prints: 0.206663

=head2 minimum_specific_energy

Tells you the smallest energy at which a given discharge can flow in the channel.

Call form: C<< minimum_specific_energy( $section, $discharge, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(minimum_specific_energy); >>. For single precision, call C<< minimum_specific_energy_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The minimum specific energy, in length units.

Errors: An input is not finite, the section is out of range, or the discharge or C<< g >> is 0 or negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = minimum_specific_energy( $section, 2.5, 9.81 );
    printf "%.6g\n", $value;

    # prints: 0.620508

=head2 energy_discharge

Tells you how much water flows at a given depth, when the water has a given energy.

Call form: C<< energy_discharge( $section, $depth, $energy, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(energy_discharge); >>. For single precision, call C<< energy_discharge_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0.

Input C<< energy >>. Type: C<< number >>. Unit: length. Specific energy. Limits: above 0, and not below the depth.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The discharge, in volume each unit of time.

Errors: An input is not finite, the section or the depth is out of range, the energy is below the depth, or C<< energy >> or C<< g >> is 0 or negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = energy_discharge( $section, 1.0, 1.5, 9.81 );
    printf "%.6g\n", $value;

    # prints: 9.39628

=head2 max_discharge_at_energy

Tells you the largest discharge that a channel can pass at a given energy. A bigger discharge needs more energy.

Call form: C<< max_discharge_at_energy( $section, $energy, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(max_discharge_at_energy); >>. For single precision, call C<< max_discharge_at_energy_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< energy >>. Type: C<< number >>. Unit: length. Specific energy. Limits: above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The largest discharge, in volume each unit of time.

Errors: An input is not finite, the section is out of range, or C<< energy >> or C<< g >> is 0 or negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = max_discharge_at_energy( $section, 1.5, 9.81 );
    printf "%.6g\n", $value;

    # prints: 9.39628

=head2 specific_force

Tells you how hard the water pushes, at a given depth and discharge. You use it to study a hydraulic jump.

Call form: C<< specific_force( $section, $depth, $discharge, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(specific_force); >>. For single precision, call C<< specific_force_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0.

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: 0 or more.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The specific force, in length cubed.

Errors: An input is not finite, the section or the depth is out of range, the discharge is negative, or C<< g >> is 0 or negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = specific_force( $section, 1.0, 2.5, 9.81 );
    printf "%.6g\n", $value;

    # prints: 1.71237

=head2 sequent_depth

Tells you how deep the water is after a hydraulic jump, when you know the depth before the jump.

Call form: C<< sequent_depth( $section, $depth, $discharge, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(sequent_depth); >>. For single precision, call C<< sequent_depth_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0.

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The sequent depth, in length units.

Errors: An input is not finite, the section or the depth is out of range, or the discharge or C<< g >> is 0 or negative. For a circle, it fails when no depth has the same specific force. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>, C<< Math::RiceMath::FluidChannel::Error::NoValue >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = sequent_depth( $section, 0.3, 2.5, 9.81 );
    printf "%.6g\n", $value;

    # prints: 0.553157

=head2 jump_head_loss

Tells you how much energy the water loses in a hydraulic jump, when you know the depth before the jump.

Call form: C<< jump_head_loss( $section, $depth, $discharge, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(jump_head_loss); >>. For single precision, call C<< jump_head_loss_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0.

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The energy loss, in length units.

Errors: An input is not finite, the section or the depth is out of range, the discharge or C<< g >> is 0 or negative, or there is no sequent depth. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = jump_head_loss( $section, 0.3, 2.5, 9.81 );
    printf "%.6g\n", $value;

    # prints: 0.0244422

=head2 friction_slope

Tells you how much energy the water loses to wall drag for each unit of channel length, at a given depth and discharge.

Call form: C<< friction_slope( $section, $depth, $discharge, $n, $k ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(friction_slope); >>. For single precision, call C<< friction_slope_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0.

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: 0 or more.

Input C<< n >>. Type: C<< number >>. Unit: none (see the meaning). Manning roughness. You give it. Limits: Manning roughness, above 0.

Input C<< k >>. Type: C<< number >>. Unit: none. Unit factor: 1 for SI, 1.486 for US customary units. Limits: unit factor, above 0.

Returns: A number. The friction slope, a number without unit.

Errors: An input is not finite, the section or the depth is out of range, the discharge is negative, or C<< n >> or C<< k >> is 0 or negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = friction_slope( $section, 1.0, 2.5, 0.03, 1 );
    printf "%.6g\n", $value;

    # prints: 0.00123503

=head2 gvf_slope

Tells you how fast the depth of the water changes along the channel, at one place.

Call form: C<< gvf_slope( $section, $depth, $discharge, $n, $slope, $k, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(gvf_slope); >>. For single precision, call C<< gvf_slope_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0.

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: 0 or more.

Input C<< n >>. Type: C<< number >>. Unit: none (see the meaning). Manning roughness. You give it. Limits: Manning roughness, above 0.

Input C<< slope >>. Type: C<< number >>. Unit: none. Bed slope. Limits: bed slope, any finite number.

Input C<< k >>. Type: C<< number >>. Unit: none. Unit factor: 1 for SI, 1.486 for US customary units. Limits: unit factor, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The change of depth for each unit of length, a number without unit.

Errors: An input is not finite, the section or the depth is out of range, the discharge is negative, or C<< n >>, C<< k >> or C<< g >> is 0 or negative. It fails when the flow is exactly critical. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>, C<< Math::RiceMath::FluidChannel::Error::NoValue >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = gvf_slope( $section, 1.0, 2.5, 0.03, 0.001, 1, 9.81 );
    printf "%.6g\n", $value;

    # prints: -0.000252938

=head2 direct_step_length

Tells you how far along the channel the water goes from one depth to another depth. Use it to draw the water surface.

Call form: C<< direct_step_length( $section, $discharge, $n, $slope, $k, $g, $depths, $steps ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(direct_step_length); >>. For single precision, call C<< direct_step_length_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: above 0.

Input C<< n >>. Type: C<< number >>. Unit: none (see the meaning). Manning roughness. You give it. Limits: Manning roughness, above 0.

Input C<< slope >>. Type: C<< number >>. Unit: none. Bed slope. Limits: bed slope, any finite number.

Input C<< k >>. Type: C<< number >>. Unit: none. Unit factor: 1 for SI, 1.486 for US customary units. Limits: unit factor, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Input C<< depths >>. Type: C<< array reference >>. Unit: length. Start depth and end depth. Limits: the start depth and the end depth, each above 0.

Input C<< steps >>. Type: C<< unsigned integer >>. Unit: none. Number of equal depth steps. Limits: number of equal depth steps, an integer from 1 to 4294967295; no unit.

Returns: A number. The distance along the channel, in length units.

Errors: An input is not finite, the section or a depth is out of range, the discharge, C<< n >>, C<< k >> or C<< g >> is 0 or negative, C<< steps >> is 0, or the average friction slope equals the bed slope in a step. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>, C<< Math::RiceMath::FluidChannel::Error::NoValue >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = direct_step_length( $section, 2.5, 0.03, 0.001, 1, 9.81, [ 0.9, 1.0 ], 10 );
    printf "%.6g\n", $value;

    # prints: -230.658

=head2 profile_class

Tells you the type of the water surface curve, for example M1 or S2, when you know the depth, the discharge and the bed. The type shows if the water rises or falls along the channel.

Call form: C<< profile_class( $section, $depth, $discharge, $n, $slope, $k, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(profile_class); >>. For single precision, call C<< profile_class_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: above 0.

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: above 0.

Input C<< n >>. Type: C<< number >>. Unit: none (see the meaning). Manning roughness. You give it. Limits: Manning roughness, above 0.

Input C<< slope >>. Type: C<< number >>. Unit: none. Bed slope. Limits: bed slope, any finite number, negative for an adverse bed.

Input C<< k >>. Type: C<< number >>. Unit: none. Unit factor: 1 for SI, 1.486 for US customary units. Limits: unit factor, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: An integer from 0 to 11. The class, one of the 12 classes: M1, M2, M3, S1, S2, S3, C1, C3, H2, H3, A2 and A3. M means a mild slope, S a steep slope, C a critical slope, H a level bed and A a bed that rises along the flow. Zone 1 is above both normal and critical depths, zone 2 is between them, and zone 3 is below both. For a level or rising bed, zone 2 is above critical depth and zone 3 is below it.

Errors: An input is not finite, the section or the depth is out of range, or the discharge, C<< n >>, C<< k >> or C<< g >> is 0 or negative. It fails when the depth equals the normal depth or the critical depth exactly. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>, C<< Math::RiceMath::FluidChannel::Error::NoValue >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = profile_class( $section, 1.0, 2.5, 0.03, 0.001, 1, 9.81 );
    printf "%.6g\n", $value;

    # prints: 1

=head2 standard_step_depth

Tells you the depth of the water at the next place along the channel, when you know the depth at this place and the distance between them.

Call form: C<< standard_step_depth( $section, $discharge, $n, $slope, $k, $g, $depth, $dx ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(standard_step_depth); >>. For single precision, call C<< standard_step_depth_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: above 0.

Input C<< n >>. Type: C<< number >>. Unit: none (see the meaning). Manning roughness. You give it. Limits: Manning roughness, above 0.

Input C<< slope >>. Type: C<< number >>. Unit: none. Bed slope. Limits: bed slope, any finite number.

Input C<< k >>. Type: C<< number >>. Unit: none. Unit factor: 1 for SI, 1.486 for US customary units. Limits: unit factor, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: known depth, above 0.

Input C<< dx >>. Type: C<< number >>. Unit: length. Distance to the next place. Limits: distance in length units; not 0; positive upstream for slow flow, negative downstream for fast flow.

Returns: A number. The depth at the new place, in length units.

Errors: An input is not finite, the section or the depth is out of range, the discharge, C<< n >>, C<< k >> or C<< g >> is 0 or negative, or C<< dx >> is 0. It fails when C<< dx >> has the wrong sign for the flow, or when no depth fits. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>, C<< Math::RiceMath::FluidChannel::Error::NoValue >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $value = standard_step_depth( $section, 2.5, 0.03, 0.001, 1, 9.81, 1.0, 50 );
    printf "%.6g\n", $value;

    # prints: 1.01158

=head2 standard_step_profile

Tells you the depth of the water at a list of places along the channel, when you know the depth at the start.

Call form: C<< standard_step_profile( $section, $reach, $depth, $stations, $depths ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(standard_step_profile); >>. For single precision, call C<< standard_step_profile_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< section >>. Type: C<< hash reference >>. Unit: none. Channel shape. Limits: Each width or diameter is above 0. A side slope is 0 or more for a trapezoid and above 0 for a triangle..

Input C<< reach >>. Type: C<< hash reference >>. Unit: none. Reach description. Limits: The limits of C<< standard_step_depth >>..

Input C<< depth >>. Type: C<< number >>. Unit: length. Water depth. Limits: start depth, above 0.

Input C<< stations >>. Type: C<< array reference >>. Unit: length. Places along the channel. Limits: distances from the start in length units; a nonempty list of finite nonzero values of one sign and strictly growing size; positive upstream for slow flow, negative downstream for fast flow.

Input C<< depths >>. Type: C<< array reference >>. Unit: length. Start depth and end depth. Limits: a writable output list as long as C<< stations >>; initial values are unused; output values use length units.

Returns: The number 1. The function writes one depth for each station into C<< depths >>.

Errors: A reach value or the start depth is out of range, C<< stations >> is empty or has a bad value, or C<< depths >> has a different length. A failed step stops the work. The depths written before it stay. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>, C<< Math::RiceMath::FluidChannel::Error::OutOfRange >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $section = { kind => 0, width => 3 };
    my $reach = { discharge => 2.5, n => 0.03, slope => 0.001, k => 1, g => 9.81 };
    my @stations = ( 50, 100, 150 );
    my @depths   = ( 0, 0, 0 );
    my $status = standard_step_profile( $section, $reach, 1.0, \@stations, \@depths );
    printf "%d %s\n", $status, join q{ }, map { sprintf "%.6g", $_ } @depths;

    # prints: 1 1.01158 1.02124 1.02936

=head2 rectangular_weir_discharge

Tells you how much water flows over a rectangular weir, when you know its width and the water head.

Call form: C<< rectangular_weir_discharge( $width, $head, $cd, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(rectangular_weir_discharge); >>. For single precision, call C<< rectangular_weir_discharge_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< width >>. Type: C<< number >>. Unit: length. Width. Limits: above 0.

Input C<< head >>. Type: C<< number >>. Unit: length. Water head above the crest. Limits: 0 or more.

Input C<< cd >>. Type: C<< number >>. Unit: none. Weir coefficient. You give it. Limits: weir coefficient, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The discharge, in volume each unit of time.

Errors: An input is not finite, C<< width >>, C<< cd >> or C<< g >> is 0 or negative, or C<< head >> is negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $value = rectangular_weir_discharge( 2, 0.5, 0.6, 9.81 );
    printf "%.6g\n", $value;

    # prints: 1.25284

=head2 v_notch_weir_discharge

Tells you how much water flows through a V-shaped notch in a weir, when you know the notch angle and the head.

Call form: C<< v_notch_weir_discharge( $angle, $head, $cd, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(v_notch_weir_discharge); >>. For single precision, call C<< v_notch_weir_discharge_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< angle >>. Type: C<< number >>. Unit: radians. Full angle of the notch. Limits: the full angle of the notch, in radians, above 0 and below pi.

Input C<< head >>. Type: C<< number >>. Unit: length. Water head above the crest. Limits: 0 or more.

Input C<< cd >>. Type: C<< number >>. Unit: none. Weir coefficient. You give it. Limits: weir coefficient, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The discharge, in volume each unit of time.

Errors: An input is not finite, the angle is outside the range, C<< cd >> or C<< g >> is 0 or negative, or C<< head >> is negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $value = v_notch_weir_discharge( 1.5708, 0.5, 0.6, 9.81 );
    printf "%.6g\n", $value;

    # prints: 0.250568

=head2 broad_crested_weir_discharge

Tells you how much water flows over a wide, flat-topped weir, when you know its width and the head.

Call form: C<< broad_crested_weir_discharge( $width, $head, $cd, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(broad_crested_weir_discharge); >>. For single precision, call C<< broad_crested_weir_discharge_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< width >>. Type: C<< number >>. Unit: length. Width. Limits: above 0.

Input C<< head >>. Type: C<< number >>. Unit: length. Water head above the crest. Limits: 0 or more.

Input C<< cd >>. Type: C<< number >>. Unit: none. Weir coefficient. You give it. Limits: weir coefficient, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The discharge, in volume each unit of time.

Errors: An input is not finite, C<< width >>, C<< cd >> or C<< g >> is 0 or negative, or C<< head >> is negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $value = broad_crested_weir_discharge( 2, 0.5, 0.6, 9.81 );
    printf "%.6g\n", $value;

    # prints: 0.723326

=head2 trapezoidal_weir_discharge

Tells you how much water flows over a weir with a trapezoid opening, when you know its width, side slope and head.

Call form: C<< trapezoidal_weir_discharge( $width, $side_slope, $head, $cd, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(trapezoidal_weir_discharge); >>. For single precision, call C<< trapezoidal_weir_discharge_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< width >>. Type: C<< number >>. Unit: length. Width. Limits: bottom width, length, above 0.

Input C<< side_slope >>. Type: C<< number >>. Unit: none. Side slope, horizontal over vertical. Limits: horizontal over vertical, 0 or more.

Input C<< head >>. Type: C<< number >>. Unit: length. Water head above the crest. Limits: 0 or more.

Input C<< cd >>. Type: C<< number >>. Unit: none. Weir coefficient. You give it. Limits: weir coefficient, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The discharge, in volume each unit of time.

Errors: An input is not finite, C<< width >>, C<< cd >> or C<< g >> is 0 or negative, or C<< side_slope >> or C<< head >> is negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $value = trapezoidal_weir_discharge( 2, 0.5, 0.5, 0.6, 9.81 );
    printf "%.6g\n", $value;

    # prints: 1.37812

=head2 rectangular_weir_head

Tells you how high the water rises over a rectangular weir, when you know the discharge and the width.

Call form: C<< rectangular_weir_head( $width, $discharge, $cd, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(rectangular_weir_head); >>. For single precision, call C<< rectangular_weir_head_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< width >>. Type: C<< number >>. Unit: length. Width. Limits: above 0.

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: 0 or more.

Input C<< cd >>. Type: C<< number >>. Unit: none. Weir coefficient. You give it. Limits: weir coefficient, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The head, in length units.

Errors: An input is not finite, C<< width >>, C<< cd >> or C<< g >> is 0 or negative, or C<< discharge >> is negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $value = rectangular_weir_head( 2, 0.8, 0.6, 9.81 );
    printf "%.6g\n", $value;

    # prints: 0.370766

=head2 v_notch_weir_head

Tells you how high the water rises in a V-notch, when you know the discharge and the notch angle.

Call form: C<< v_notch_weir_head( $angle, $discharge, $cd, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(v_notch_weir_head); >>. For single precision, call C<< v_notch_weir_head_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< angle >>. Type: C<< number >>. Unit: radians. Full angle of the notch. Limits: in radians, above 0 and below pi.

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: 0 or more.

Input C<< cd >>. Type: C<< number >>. Unit: none. Weir coefficient. You give it. Limits: weir coefficient, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The head, in length units.

Errors: An input is not finite, the angle is outside the range, C<< cd >> or C<< g >> is 0 or negative, or C<< discharge >> is negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $value = v_notch_weir_head( 1.5708, 0.8, 0.6, 9.81 );
    printf "%.6g\n", $value;

    # prints: 0.795492

=head2 trapezoidal_weir_head

Tells you how high the water rises over a trapezoid weir, when you know the discharge, the width and the side slope.

Call form: C<< trapezoidal_weir_head( $width, $side_slope, $discharge, $cd, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(trapezoidal_weir_head); >>. For single precision, call C<< trapezoidal_weir_head_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< width >>. Type: C<< number >>. Unit: length. Width. Limits: bottom width, length, above 0.

Input C<< side_slope >>. Type: C<< number >>. Unit: none. Side slope, horizontal over vertical. Limits: 0 or more.

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: 0 or more.

Input C<< cd >>. Type: C<< number >>. Unit: none. Weir coefficient. You give it. Limits: weir coefficient, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The head, in length units.

Errors: An input is not finite, C<< width >>, C<< cd >> or C<< g >> is 0 or negative, or C<< side_slope >> or C<< discharge >> is negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $value = trapezoidal_weir_head( 2, 0.5, 0.8, 0.6, 9.81 );
    printf "%.6g\n", $value;

    # prints: 0.354228

=head2 culvert_full_flow_loss

Tells you how much energy the water loses as it goes through a full culvert, when you know the discharge. The result gives this loss as a height.

Call form: C<< culvert_full_flow_loss( $culvert, $discharge, $k, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(culvert_full_flow_loss); >>. For single precision, call C<< culvert_full_flow_loss_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< culvert >>. Type: C<< hash reference >>. Unit: none. Culvert description. Limits: Barrel size above 0, C<< length >> 0 or more, C<< n >> above 0, C<< entrance_loss >> 0 or more..

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: 0 or more.

Input C<< k >>. Type: C<< number >>. Unit: none. Unit factor: 1 for SI, 1.486 for US customary units. Limits: unit factor, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The head loss, in length units.

Errors: An input is not finite, the culvert has a bad size, the discharge is negative, or C<< k >> or C<< g >> is 0 or negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $culvert = { barrel => 0, diameter => 1.2, length => 20, n => 0.013, entrance_loss => 0.5 };
    my $value = culvert_full_flow_loss( $culvert, 1.0, 1, 9.81 );
    printf "%.6g\n", $value;

    # prints: 0.0729284

=head2 culvert_outlet_control_headwater

Tells you how high the water rises upstream of a culvert, when the outlet limits the flow and you know the discharge.

Call form: C<< culvert_outlet_control_headwater( $culvert, $discharge, $k, $g, $outlet_depth, $slope ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(culvert_outlet_control_headwater); >>. For single precision, call C<< culvert_outlet_control_headwater_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< culvert >>. Type: C<< hash reference >>. Unit: none. Culvert description. Limits: Barrel size above 0, C<< length >> 0 or more, C<< n >> above 0, C<< entrance_loss >> 0 or more..

Input C<< discharge >>. Type: C<< number >>. Unit: volume per time. Volume of water that passes each unit of time. Limits: 0 or more.

Input C<< k >>. Type: C<< number >>. Unit: none. Unit factor: 1 for SI, 1.486 for US customary units. Limits: unit factor, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Input C<< outlet_depth >>. Type: C<< number >>. Unit: length. Water depth above the outlet floor. Limits: water depth above the outlet floor, length, 0 or more.

Input C<< slope >>. Type: C<< number >>. Unit: none. Bed slope. Limits: barrel slope, any finite number.

Returns: A number. The headwater level, in length units.

Errors: An input is not finite, the culvert has a bad size, the discharge or the outlet depth is negative, or C<< k >> or C<< g >> is 0 or negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $culvert = { barrel => 0, diameter => 1.2, length => 20, n => 0.013, entrance_loss => 0.5 };
    my $value = culvert_outlet_control_headwater( $culvert, 1.0, 1, 9.81, 0.8, 0.002 );
    printf "%.6g\n", $value;

    # prints: 0.832928

=head2 culvert_full_flow_discharge

Tells you how much water a full culvert carries, when you know how much head it loses.

Call form: C<< culvert_full_flow_discharge( $culvert, $loss, $k, $g ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(culvert_full_flow_discharge); >>. For single precision, call C<< culvert_full_flow_discharge_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< culvert >>. Type: C<< hash reference >>. Unit: none. Culvert description. Limits: Barrel size above 0, C<< length >> 0 or more, C<< n >> above 0, C<< entrance_loss >> 0 or more..

Input C<< loss >>. Type: C<< number >>. Unit: length. Head loss. Limits: head loss, length, 0 or more.

Input C<< k >>. Type: C<< number >>. Unit: none. Unit factor: 1 for SI, 1.486 for US customary units. Limits: unit factor, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Returns: A number. The discharge, in volume each unit of time.

Errors: An input is not finite, the culvert has a bad size, the loss is negative, or C<< k >> or C<< g >> is 0 or negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $culvert = { barrel => 0, diameter => 1.2, length => 20, n => 0.013, entrance_loss => 0.5 };
    my $value = culvert_full_flow_discharge( $culvert, 0.2, 1, 9.81 );
    printf "%.6g\n", $value;

    # prints: 1.65602

=head2 culvert_outlet_control_discharge

Tells you how much water a culvert carries, when you know the headwater level and the outlet depth.

Call form: C<< culvert_outlet_control_discharge( $culvert, $headwater, $k, $g, $outlet_depth, $slope ) >> from C<< Math::RiceMath::FluidChannel >>. Import it with C<< use Math::RiceMath::FluidChannel qw(culvert_outlet_control_discharge); >>. For single precision, call C<< culvert_outlet_control_discharge_f32 >> with the same arguments.

Inputs, units and limits:

Input C<< culvert >>. Type: C<< hash reference >>. Unit: none. Culvert description. Limits: Barrel size above 0, C<< length >> 0 or more, C<< n >> above 0, C<< entrance_loss >> 0 or more..

Input C<< headwater >>. Type: C<< number >>. Unit: length. Water level above the inlet floor. Limits: water level above the inlet floor, length, any finite number.

Input C<< k >>. Type: C<< number >>. Unit: none. Unit factor: 1 for SI, 1.486 for US customary units. Limits: unit factor, above 0.

Input C<< g >>. Type: C<< number >>. Unit: length per time squared. Gravity. Limits: gravity, above 0.

Input C<< outlet_depth >>. Type: C<< number >>. Unit: length. Water depth above the outlet floor. Limits: 0 or more.

Input C<< slope >>. Type: C<< number >>. Unit: none. Bed slope. Limits: barrel slope, any finite number.

Returns: A number. The discharge, in volume each unit of time.

Errors: An input is not finite, the culvert has a bad size, the outlet depth is negative, C<< k >> or C<< g >> is 0 or negative, or the available head is negative. The call throws an exception object of one of these classes: C<< Math::RiceMath::FluidChannel::Error::InvalidInput >>. Catch it with C<< eval >>, and read C<< kind_name >>, C<< field >> and C<< reason >>.

Example:

    my $culvert = { barrel => 0, diameter => 1.2, length => 20, n => 0.013, entrance_loss => 0.5 };
    my $value = culvert_outlet_control_discharge( $culvert, 2.0, 1, 9.81, 0.8, 0.001 );
    printf "%.6g\n", $value;

    # prints: 4.09008

=head1 ERRORS

A failed call throws an object of a class under
C<Math::RiceMath::FluidChannel::Error>. Catch it with C<eval>. Save C<$@> at
once. Check C<ref> before you call C<< ->isa >>. The classes are listed here.

=over 4

=item C<Math::RiceMath::FluidChannel::Error::InvalidInput>

An input is not valid, for example not a finite number.

=item C<Math::RiceMath::FluidChannel::Error::OutOfRange>

An input is outside its limits.

=item C<Math::RiceMath::FluidChannel::Error::NoValue>

The calculation has no value for the inputs.

=item C<Math::RiceMath::FluidChannel::Error::NoConvergence>

An iterative calculation did not converge.

=item C<Math::RiceMath::FluidChannel::Error::NullPointer>

The C library got a null pointer.

=item C<Math::RiceMath::FluidChannel::Error::Panic>

The Rust core panicked.

=item C<Math::RiceMath::FluidChannel::Error::UnknownError>

The C library returned a status that has no other class.

=item C<Math::RiceMath::FluidChannel::Error::LibraryNotFound>

The native library is missing. The message names the override path and the
default path.

=back

The object has these methods: C<status>, C<kind>, C<kind_name>, C<field>,
C<reason>, C<position>, C<expected>, C<found>, C<index>, C<expected_value> and
C<found_value>. The C<position> is zero-based and is C<undef> when no argument
applies. The last five methods return C<undef> unless the C library sets the
matching detail bit. Converting the object to text gives the kind, the field and
the reason. Each call owns its error detail, so a later call cannot change an
earlier exception. See L<Math::RiceMath::FluidChannel::Error>.

The wrapper can also throw a plain text error for a wrong argument count, a
wrong reference type or a bad integer.

=head1 NUMBER TYPES AND ACCURACY

Perl passes numbers as scalars. The double-precision functions use C
C<double>. The C<_f32> functions pass inputs and results through C C<float>.
The C<steps> argument of C<direct_step_length> is an unsigned 32-bit integer and
must be above 0. C<profile_class> returns an integer. C<standard_step_profile>
returns 1.

The Perl code passes the numbers to the C library and has no formula of its own.
The Perl tests replay the reference rows of the Rust tests and compare each
status and result bit with the Rust result. These checks show agreement on the
reference rows only. They do not show accuracy for all inputs.

=head1 SEE ALSO

L<Math::RiceMath::FluidChannel::Error>, L<Math::RiceMath::FluidChannel::FFI>,
L<Math::RiceMath>, L<FFI::Platypus>.

L<https://github.com/ricemath/ricemath-fluid-channel/blob/HEAD/docs/perl.md>

L<https://ricemath.com/>

=head1 SUPPORT

Report bugs at L<https://github.com/ricemath/ricemath-fluid-channel/issues>.
Read this documentation at L<https://metacpan.org/pod/Math::RiceMath::FluidChannel>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) Kevin J. Rice. L<https://justanyone.com>

This library is free software. You can use it under the terms of
MIT OR Apache-2.0.

=cut
