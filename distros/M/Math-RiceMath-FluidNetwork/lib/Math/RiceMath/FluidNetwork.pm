package Math::RiceMath::FluidNetwork;
#<<<
use strict; use warnings; use Exporter 'import';
our $VERSION   = 'v0.1.2';
use File::Basename qw(dirname);
use File::Spec ();
use Carp qw(croak);
my $module_file = File::Spec->rel2abs(__FILE__);

sub library_names {
    my ($platform) = @_;
    return qw(ricemath_fluid_network_capi.dll libricemath_fluid_network_capi.dll)
        if $platform eq 'MSWin32';
    return ('libricemath_fluid_network_capi.dylib') if $platform eq 'darwin';
    return ('libricemath_fluid_network_capi.so');
}

sub _scan_libraries {
    my ($names, @directories) = @_;
    for my $directory (@directories) {
        next if !defined $directory || !length $directory || ref $directory;
        for my $name (@{$names}) {
            my $path = File::Spec->catfile($directory, $name);
            return $path if -f $path;
        }
    }
    return;
}

sub _library_missing {
    my ($location, $names, $fallback) = @_;
    croak bless { message => "Library not found: $location; "
        . 'set RICEMATH_FLUIDNETWORK_LIB; expected ' . join(', ', @{$names})
        . "; fallback=$fallback; https://github.com/ricemath/ricemath-fluid-network/releases" },
        'Math::RiceMath::FluidNetwork::Error::LibraryNotFound';
}

sub library_path {
    my @names = library_names($^O);
    my $root = dirname($module_file);
    $root = dirname($root) for 1 .. 4;
    my $fallback = File::Spec->catdir($root, 'target', 'release');
    for my $variable (qw(RICEMATH_FLUIDNETWORK_LIB RICEMATH_FLUID_NETWORK_LIB)) {
        my $path = $ENV{$variable};
        next if !defined $path || !length $path;
        return $path if -f $path;
        _library_missing("$variable=$path", \@names, $fallback);
    }
    my @alien = eval { require Alien::RiceMath; Alien::RiceMath->dynamic_libs(); };
    for my $path (@alien) {
        return $path if defined $path && -f $path;
    }
    my @shares = map { File::Spec->catdir($_, 'auto', 'share', 'dist',
        'Math-RiceMath-FluidNetwork') } grep { !ref $_ } @INC;
    my $path = _scan_libraries(\@names, @shares);
    return $path if defined $path;
    my $checked = eval { require FFI::CheckLib;
        FFI::CheckLib::find_lib(lib => 'ricemath_fluid_network_capi'); };
    return $checked if defined $checked && -f $checked;
    my $variable = $^O eq 'MSWin32' ? 'PATH'
        : $^O eq 'darwin' ? 'DYLD_LIBRARY_PATH' : 'LD_LIBRARY_PATH';
    my $separator = $^O eq 'MSWin32' ? qr/;/msx : qr/:/msx;
    my @directories = split $separator, $ENV{$variable} // q{};
    $path = _scan_libraries(\@names, @directories,
        '/usr/local/lib', '/usr/lib', '/opt/homebrew/lib', $fallback);
    return $path if defined $path;
    _library_missing('automatic discovery', \@names, $fallback);
    return;
}

our @EXPORT_OK; use Math::RiceMath::FluidNetwork::FFI (); my @functions = (
    [ emitter_flow => 'coefficient exponent pressure', 'pair' ],
    [ pressure_demand => 'required p_min p_required pressure exponent', 'pair' ],
    [ ldlt_solve => 'a b', 'ldlt' ], [ work_len => 'junctions pipes', 'size' ],
    [ check_slices => 'net work heads flows', 'check' ],
    [ reynolds => 'q diameter viscosity', 'scalar' ],
    [ darcy_friction_factor => 're rel_roughness', 'scalar' ],
    [ darcy_weisbach_loss => 'q length diameter roughness viscosity', 'pair' ],
    [ colebrook_friction_factor => 're rel_roughness', 'pair' ],
    [ churchill_friction_factor => 're rel_roughness', 'scalar' ],
    [ haaland_friction_factor => 're rel_roughness', 'scalar' ],
    [ gga_solve => 'net loss options work heads flows', 'gga' ],
    [ hazen_williams_resistance => 'length diameter c', 'scalar' ],
    [ hazen_williams_loss => 'q length diameter c', 'pair' ],
    [ inp_counts => 'text', 'counts' ], [ inp_read => 'text tables', 'read' ],
    [ flow_unit_factor => 'units', 'scalar' ],
    [ manning_loss => 'q length diameter n', 'pair' ], [ minor_loss => 'q diameter k', 'pair' ],
    [ pipe_loss => 'law pipe q', 'pair' ],
    [ pump_curve_one_point => 'flow head', 'trio' ], [ pump_curve_three_points => 'points', 'trio' ],
    [ pump_gain => 'curve speed q', 'pair' ], [ pump_flow_at_head => 'curve speed head', 'pair' ],
    [ tank_area => 'tank', 'scalar' ], [ tank_volume => 'tank level', 'scalar' ],
    [ tank_step => 'tank level inflow dt', 'scalar' ], [ pattern_factor => 'factors step time', 'scalar' ],
    [ curve_tank_volume => 'curve level', 'scalar' ], [ curve_tank_level => 'curve volume', 'scalar' ],
    [ tank_fill_time => 'tank level inflow', 'scalar' ], [ curve_tank_fill_time => 'curve level inflow', 'scalar' ],
    [ curve_tank_step => 'curve level inflow dt', 'scalar' ],
    [ eps_run => 'model options buffers results', 'eps' ],
);
for my $row (@functions) {
    for my $single ( 0, 1 ) {
        my $name = $row->[0] . ( $single ? '_f32' : q{} );
        ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Symbol installation uses fixed API names.
    no strict 'refs';
        *{$name} = sub { return Math::RiceMath::FluidNetwork::FFI::invoke( @{$row}, $single, @_ ); };
        push @EXPORT_OK, $name;
    }
}
1;
#>>>
__END__

=head1 NAME

Math::RiceMath::FluidNetwork - Perl binding of the ricemath fluid network C library

=head1 DESCRIPTION

Positional arguments use array references for slices and hash references for
models/options with C header field names. Networks hold junctions, fixed and pipes.
Tables hold the eight arrays named in the header (hash placeholders size outputs).
Numeric pairs return array references; counts, options and statistics return hash
references. Mutable arrays and tables change on success. IDs are copied. Loss
callbacks return [loss, derivative]. Both precisions use the C library validation.

=head1 LIBRARY DISCOVERY

C<library_path()> returns the first existing native library file.
C<library_names($platform)> returns the filenames for a Perl platform name.
These helpers do not load the library.

Set C<RICEMATH_FLUIDNETWORK_LIB> to select an explicit file.
The older C<RICEMATH_FLUID_NETWORK_LIB> name is also supported.
A missing explicit file raises C<LibraryNotFound>.
The loader then checks optional Alien::RiceMath, installed share directories,
optional FFI::CheckLib, platform library paths, and standard library directories.
The repository release directory is the last fallback.
Get native archives from L<https://github.com/ricemath/ricemath-fluid-network/releases>.

=head1 FUNCTIONS

    emitter_flow / emitter_flow_f32(coefficient, exponent, pressure)
    pressure_demand / pressure_demand_f32(required, p_min, p_required, pressure, exponent)
    ldlt_solve / ldlt_solve_f32(a, b)
    work_len / work_len_f32(junctions, pipes)
    check_slices / check_slices_f32(net, work, heads, flows)
    reynolds / reynolds_f32(q, diameter, viscosity)
    darcy_friction_factor / darcy_friction_factor_f32(re, rel_roughness)
    darcy_weisbach_loss / darcy_weisbach_loss_f32(q, length, diameter, roughness, viscosity)
    colebrook_friction_factor / colebrook_friction_factor_f32(re, rel_roughness)
    churchill_friction_factor / churchill_friction_factor_f32(re, rel_roughness)
    haaland_friction_factor / haaland_friction_factor_f32(re, rel_roughness)
    gga_solve / gga_solve_f32(net, loss, options, work, heads, flows)
    hazen_williams_resistance / hazen_williams_resistance_f32(length, diameter, c)
    hazen_williams_loss / hazen_williams_loss_f32(q, length, diameter, c)
    inp_counts / inp_counts_f32(text)
    inp_read / inp_read_f32(text, tables)
    flow_unit_factor / flow_unit_factor_f32(units)
    manning_loss / manning_loss_f32(q, length, diameter, n)
    minor_loss / minor_loss_f32(q, diameter, k)
    pipe_loss / pipe_loss_f32(law, pipe, q)
    pump_curve_one_point / pump_curve_one_point_f32(flow, head)
    pump_curve_three_points / pump_curve_three_points_f32(points)
    pump_gain / pump_gain_f32(curve, speed, q)
    pump_flow_at_head / pump_flow_at_head_f32(curve, speed, head)
    tank_area / tank_area_f32(tank)
    tank_volume / tank_volume_f32(tank, level)
    tank_step / tank_step_f32(tank, level, inflow, dt)
    pattern_factor / pattern_factor_f32(factors, step, time)
    curve_tank_volume / curve_tank_volume_f32(curve, level)
    curve_tank_level / curve_tank_level_f32(curve, volume)
    tank_fill_time / tank_fill_time_f32(tank, level, inflow)
    curve_tank_fill_time / curve_tank_fill_time_f32(curve, level, inflow)
    curve_tank_step / curve_tank_step_f32(curve, level, inflow, dt)
    eps_run / eps_run_f32(model, options, buffers, results)

The C<eps_run> model is a hash reference with junctions, reservoirs, tanks,
pipes, law (kind, viscosity), pattern, pattern_step, hydraulic_step and steps;
buffers holds the array reference work; results holds the array references
heads, flows and levels, which change on success.

=head1 ERRORS

Nonzero C status throws a subclass of L<Math::RiceMath::FluidNetwork::Error>
with the per-call detail. A missing library throws LibraryNotFound and names the
environment path and repository fallback. A callback exception is caught at the
FFI boundary and rethrown unchanged after C returns.

=head1 LICENSE

MIT OR Apache-2.0

=cut
