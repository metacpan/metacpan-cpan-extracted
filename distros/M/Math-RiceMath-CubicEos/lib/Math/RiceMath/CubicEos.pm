package Math::RiceMath::CubicEos;

use strict;
use warnings;
use Carp                  qw( croak );
use Exporter              qw( import );
use FFI::Platypus::Buffer qw( scalar_to_buffer );
use Math::RiceMath::CubicEos::Error;
use Math::RiceMath::CubicEos::FFI;

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = ();

# Argument kinds: f family, p phase, r real, c component, m mixture, v vector,
# w work vector, C components, i ignored (no C argument), o output vector,
# O output vector with length. Results: r real, mp mix_params, roots, xy,
# vec output array, pair two roots, flash record.
# Each line: name, kinds of the C arguments, names of the Perl arguments, result.
my @TABLE = (
    [ 'omega_a',                   'f',             'family',               'r' ],
    [ 'omega_b',                   'f',             'family',               'r' ],
    [ 'm_factor',                  'f r',           'family omega',         'r' ],
    [ 'alpha',                     'f r r',         'family omega tr',      'r' ],
    [ 'pure_a',                    'f c r',         'family comp t',        'r' ],
    [ 'pure_da_dt',                'f c r',         'family comp t',        'r' ],
    [ 'pure_b',                    'f c',           'family comp',          'r' ],
    [ 'mixture_params',            'm v r w',       'mix x t work',         'mp' ],
    [ 'mixture_d2a_dt2',           'm v r w',       'mix x t work',         'r' ],
    [ 'rachford_rice',             'v v',           'z k',                  'r' ],
    [ 'phase_compositions',        'v v r o O',     'z k v x y',            'xy' ],
    [ 'residual_enthalpy',         'm v r r r i',   'mix x t p z work',     'r' ],
    [ 'residual_entropy',          'm v r r r i',   'mix x t p z work',     'r' ],
    [ 'residual_gibbs',            'm v r r r i',   'mix x t p z work',     'r' ],
    [ 'z_roots',                   'f r r',         'family a b',           'roots' ],
    [ 'z_phase',                   'f r r p',       'family a b phase',     'r' ],
    [ 'pressure',                  'm v r r i',     'mix x t v work',       'r' ],
    [ 'translated_volume',         'v v r',         'x c v',                'r' ],
    [ 'ln_phi_shift',              'r r r',         'c t p',                'r' ],
    [ 'wilson_k',                  'c r r',         'comp t p',             'r' ],
    [ 'wilson_ln_k',               'c r r',         'comp t p',             'r' ],
    [ 'wilson_pressure',           'c r',           'comp t',               'r' ],
    [ 'wilson_bubble_pressure',    'C v r',         'comps x t',            'r' ],
    [ 'wilson_dew_pressure',       'C v r',         'comps y t',            'r' ],
    [ 'wilson_bubble_temperature', 'C v r',         'comps x p',            'r' ],
    [ 'wilson_dew_temperature',    'C v r',         'comps y p',            'r' ],
    [ 'wilson_vapor_fraction',     'C v r r O',     'comps z t p k',        'r' ],
    [ 'wilson_flash',              'C v r r o o O', 'comps z t p k x y',    'r' ],
    [ 'ln_phi',                    'm v r r r i O', 'mix x t p z work out', 'vec' ],
    [ 'tangent_plane_distance',    'm v v r r i',   'mix z w t p work',     'r' ],
    [ 'stability_test',            'm v r r i O',   'mix z t p work out',   'r' ],
    [ 'saturation_pressure',       'f c r',         'family comp t',        'r' ],
    [ 'saturation_z',              'f c r',         'family comp t',        'pair' ],
    [ 'saturation_temperature',    'f c r',         'family comp p',        'r' ],
    [ 'bubble_pressure',           'm v r i O',     'mix x t work y',       'r' ],
    [ 'dew_pressure',              'm v r i O',     'mix y t work x',       'r' ],
    [ 'pt_flash',                  'm v r r i o O', 'mix z t p work x y',   'flash' ],
);
my %NUMBER = ( expected => 1, found => 2, index => 4, expected_value => 8, found_value => 16 );

sub _ptr {
    my ( $call, $bytes ) = @_;
    push @{ $call->{keep} }, length $bytes ? $bytes : ( "\0" x 8 );
    my ($ptr) = scalar_to_buffer $call->{keep}[-1];
    return $ptr;
}

sub _vector {
    my ( $call, $v ) = @_;
    return ( _ptr( $call, pack "$call->{fmt}*", @{$v} ), scalar @{$v} );
}

sub _out_vector {
    my ( $call, $v ) = @_;
    my $n   = scalar @{$v};
    my $ptr = _ptr( $call, "\0" x ( $n * $call->{size} ) );
    push @{ $call->{outs} }, [ $v, $#{ $call->{keep} } ];
    return ( $ptr, $n );
}

sub _component {
    my ( $call, $c ) = @_;
    return pack $call->{fmt} x 3, @{$c}{qw( tc pc omega )};
}

sub _mixture {
    my ( $call, $m ) = @_;
    my @comps = @{ $m->{comps} };
    my $kij   = $m->{kij} // [];
    my $cp    = _ptr( $call, join q{}, map { _component( $call, $_ ) } @comps );
    my $kp    = @{$kij} ? _ptr( $call, pack "$call->{fmt}*", @{$kij} ) : undef;
    return _ptr(
        $call,    pack 'J J J J l x4',
        $cp,      scalar @comps,
        $kp // 0, scalar @{$kij},
        $m->{family}
    );
}

my %MARSHAL = (
    f => sub { my ( undef, $v ) = @_; return int $v },
    p => sub { my ( undef, $v ) = @_; return int $v },
    r => sub { my ( undef, $v ) = @_; return $v + 0 },
    c => sub { my ( $call, $v ) = @_; return _ptr( $call, _component( $call, $v ) ) },
    C => sub {
        my ( $call, $v ) = @_;
        return ( _ptr( $call, join q{}, map { _component( $call, $_ ) } @{$v} ), scalar @{$v} );
    },
    m => \&_mixture,
    v => \&_vector,
    w => \&_vector,
    i => sub {return},
    o => sub { my ( $call, $v ) = @_; my ($ptr) = _out_vector( $call, $v ); return $ptr },
    O => \&_out_vector,
);

sub _check {
    my ( $code, $d ) = @_;
    my $mask  = $d->set;
    my %extra = map { ( $mask & $NUMBER{$_} ) ? ( $_ => $d->$_ ) : () } keys %NUMBER;
    my $kind  = $code % 256;
    Math::RiceMath::CubicEos::Error->class_for_kind($kind)->throw(
        status    => $code,
        kind      => $kind,
        kind_name => Math::RiceMath::CubicEos::FFI::kind_name($code),
        field     => unpack( 'Z*', $d->field ),
        reason    => unpack( 'Z*', $d->reason ),
        position  => $code >= 256 ? int( $code / 256 ) - 1 : undef,
        set       => $mask,
        %extra,
    );
    return;
}

sub _result {
    my ( $call, $out, $rec ) = @_;
    for my $o ( @{ $call->{outs} } ) {
        @{ $o->[0] } = unpack "$call->{fmt}*", $call->{keep}[ $o->[1] ];
    }
    if ( $out eq 'pair' ) { return [ unpack "$call->{fmt}*", $call->{keep}[ $call->{scalar} ] ] }
    if ( $out eq 'vec' )  { return $call->{outs}[0][0] }
    if ( $out eq 'flash' ) {
        return { map { $_ => $rec->$_ } qw( v z_liquid z_vapor phase iterations ) };
    }
    if ( $out eq 'r' )  { return unpack $call->{fmt}, $call->{keep}[ $call->{scalar} ] }
    if ( $out eq 'mp' ) { return { a => $rec->a, b => $rec->b, da_dt => $rec->da_dt } }
    if ( $out eq 'roots' ) {
        my $n = $rec->count;
        return { count => $n, z => [ @{ $rec->z }[ 0 .. $n - 1 ] ] };
    }
    return { x => $call->{outs}[0][0], y => $call->{outs}[1][0] };
}

sub _new_out {
    my ( $call, $out, $is_f32 ) = @_;
    if ( $out eq 'r' || $out eq 'pair' ) {
        my $ptr = _ptr( $call, "\0" x ( $call->{size} * ( $out eq 'pair' ? 2 : 1 ) ) );
        $call->{scalar} = $#{ $call->{keep} };
        return $ptr;
    }
    return if $out eq 'xy' || $out eq 'vec';
    return Math::RiceMath::CubicEos::FFI::record_class( $out, $is_f32 )->new;
}

sub _make {
    my ( $name, $kind_text, $out, $is_f32 ) = @_;
    my @kinds = split /\s+/xms, $kind_text;
    my $func;
    return sub {
        my @args = @_;
        croak "$name needs " . scalar(@kinds) . ' arguments' if @args != @kinds;
        $func //= Math::RiceMath::CubicEos::FFI::function( $name, \@kinds, $out, $is_f32 );
        my $call = { fmt => $is_f32 ? 'f' : 'd', size => $is_f32 ? 4 : 8, keep => [], outs => [] };
        my @c       = map { $MARSHAL{ $kinds[$_] }->( $call, $args[$_] ) } 0 .. $#kinds;
        my @lengths = map { scalar @{ $_->[0] } } @{ $call->{outs} };
        croak "$name output lengths must match" if grep { $_ != $lengths[0] } @lengths;
        my $rec  = _new_out( $call, $out, $is_f32 );
        my $d    = Math::RiceMath::CubicEos::FFI::Detail->new;
        my $code = $func->call( @c, ( defined $rec ? $rec : () ), $d );
        _check( $code, $d ) if $code;
        return _result( $call, $out, $rec );
    };
}

for my $row (@TABLE) {
    my ( $name, $kinds, undef, $out ) = @{$row};
    for my $is_f32 ( 0, 1 ) {
        my $public = $name . ( $is_f32 ? '_f32' : q{} );
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- the subs are made from one table
        *{$public} = _make( $name, $kinds, $out, $is_f32 );
        push @EXPORT_OK, $public;
    }
}

1;

__END__

=head1 NAME

Math::RiceMath::CubicEos - Gas and liquid properties from cubic equations of state

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::CubicEos qw( omega_a z_roots rachford_rice );
    printf "PR attraction constant: %.4f\n", omega_a(2);
    my $roots = z_roots( 2, 0.1, 0.01 );
    printf "PR root count: %d\n", $roots->{count};
    printf "Vapor fraction: %.4f\n", rachford_rice( [ 0.5, 0.5 ], [ 2.0, 0.5 ] );

=head1 DESCRIPTION

This module calculates gas and liquid properties with cubic equations of state.
It provides pure and mixture parameters, phase roots, fugacity coefficients,
residual properties, volume shifts, Wilson estimates, and phase equilibrium.
You supply all component data. The library has no component database.
It calls the verified Rust core through the C<ricemath-cubic-eos-capi> shared
library with L<FFI::Platypus>. It does not repeat the equations in Perl.

Use SI units: temperature in K, pressure in Pa, and molar volume in m^3/mol.
A family code is 0 (van der Waals), 1 (SRK), 2 (PR), or 3 (PR78).
A phase selector is 0 (liquid), 1 (vapor), or 2 (stable).
A component is a hash reference with C<tc>, C<pc>, and C<omega>.
C<tc> and C<pc> must be finite and positive. C<omega> must be finite in [-1, 3].
A mixture is C<{ family =E<gt> 2, comps =E<gt> $comps, kij =E<gt> undef }>.
It has 1 to 64 components. C<kij> is undef, empty, or a flat row-major
n by n array. Its entries must be finite, less than 1, symmetric, and zero
on the diagonal.

Vectors are array references. Compositions have one finite, nonnegative entry
per component and a finite positive sum. Calls normalize them by that sum.
Temperatures C<t>, pressures C<p>, and state factors C<z> must be finite
and positive. Temperature-dependent EOS parameters require a positive alpha
root factor. The models' physical validity ranges are not checked.
Output arrays must have enough slots before the call. They change only on
success. Multiple output arrays must have equal lengths.
C<work> is an array reference. Only C<mixture_params> and C<mixture_d2a_dt2>
pass it to the C library; these need at least 3 entries per component.
Other functions accept it for the Perl API and ignore it.

The function examples use this shared setup. Import each function you call.
The component values are example inputs, not a property table.

    my $comp = { tc => 190.0, pc => 4.0e6, omega => 0.1 };
    my $comps = [ $comp, { tc => 425.0, pc => 3.8e6, omega => 0.2 } ];
    my $mix = { family => 2, comps => $comps, kij => undef };
    my $x = [ 0.4, 0.6 ];
    my $work = [ (0) x 6 ];
    my $out = [ 0, 0 ];
    my $y = [ 0, 0 ];
    my $k = [ 0, 0 ];

=head1 INSTALLATION

Use Perl 5.20 or later and L<FFI::Platypus> 2.00 or later.
Install the prebuilt C<ricemath-cubic-eos-capi> shared library from
L<https://github.com/ricemath/ricemath-cubic-eos/releases>.
Set C<RICEMATH_CUBICEOS_LIB> to its full path if it is outside the search path.
Then install the Perl distribution:

    cpanm Math::RiceMath::CubicEos

For a source build, run C<cargo build --release -p ricemath-cubic-eos-capi>
in a repository checkout. The loader also checks C<target/release> there.
A missing library throws C<Math::RiceMath::CubicEos::Error::LibraryNotFound>.
See L<Math::RiceMath::CubicEos::FFI> for the search order.

=head1 EXPORTS

Nothing is exported by default. Request functions from C<@EXPORT_OK>:

    use Math::RiceMath::CubicEos qw( pure_a pure_a_f32 );

All functions below are in C<@EXPORT_OK>. Each has an C<_f32> twin.

=head1 FUNCTIONS

Shared domains and data shapes are in L</DESCRIPTION>.
All calls can throw the loader and C boundary errors in L</ERRORS>.
C<InvalidInput>, C<NoValue>, and C<NoConvergence> below mean subclasses of
C<Math::RiceMath::CubicEos::Error>. Wrong argument counts and unequal output
lengths cause a plain Perl exception. Use the documented reference shapes.

=head2 omega_a

C<omega_a($family)>. Returns the dimensionless attraction constant as a number.
The family must be an integer from 0 to 3. Invalid codes throw C<InvalidInput>.

    my $result = omega_a( 2 );

=head2 omega_a_f32

C<omega_a_f32( 2 )>. Uses binary32. See L</omega_a> for inputs, limits, results, and errors.

=head2 omega_b

C<omega_b($family)>. Returns the dimensionless co-volume constant as a number.
The family must be an integer from 0 to 3. Invalid codes throw C<InvalidInput>.

    my $result = omega_b( 2 );

=head2 omega_b_f32

C<omega_b_f32( 2 )>. Uses binary32. See L</omega_b> for inputs, limits, results, and errors.

=head2 m_factor

C<m_factor($family, $omega)>. Returns the dimensionless alpha polynomial factor as a number.
Use a valid family and omega in [-1, 3]. Bad inputs throw C<InvalidInput>.
PR78 changes its polynomial above omega = 0.491.

    my $result = m_factor( 2, 0.1 );

=head2 m_factor_f32

C<m_factor_f32( 2, 0.1 )>. Uses binary32. See L</m_factor> for inputs, limits, results, and errors.

=head2 alpha

C<alpha($family, $omega, $tr)>. Returns the dimensionless attraction multiplier as a number.
Use a valid family, omega in [-1, 3], and finite C<tr = T/Tc> greater than zero.
The root factor must be positive. Violations throw C<InvalidInput>.
Overflow can produce infinity without an exception.

    my $result = alpha( 2, 0.1, 0.9 );

=head2 alpha_f32

C<alpha_f32( 2, 0.1, 0.9 )>. Uses binary32. See L</alpha> for inputs, limits, results, and errors.

=head2 pure_a

C<pure_a($family, $comp, $t)>. Returns the pure attraction parameter in Pa m^6/mol^2 as a number.
Use a valid family, component, and positive temperature.
Invalid domains throw C<InvalidInput>; nonfinite results throw C<NoValue>.

    my $result = pure_a( 2, $comp, 250.0 );

=head2 pure_a_f32

C<pure_a_f32( 2, $comp, 250.0 )>. Uses binary32. See L</pure_a> for inputs, limits, results, and
errors.

=head2 pure_da_dt

C<pure_da_dt($family, $comp, $t)>. Returns the temperature derivative of attraction in Pa m^6/(mol^2 K).
Use a valid family, component, and positive temperature. The result is a number.
Invalid domains throw C<InvalidInput>; nonfinite results throw C<NoValue>.

    my $result = pure_da_dt( 2, $comp, 250.0 );

=head2 pure_da_dt_f32

C<pure_da_dt_f32( 2, $comp, 250.0 )>. Uses binary32. See L</pure_da_dt> for inputs, limits, results,
and errors.

=head2 pure_b

C<pure_b($family, $comp)>. Returns the pure co-volume in m^3/mol as a number.
Use a valid family and component. Temperature is not needed.
Invalid domains throw C<InvalidInput>; nonfinite results throw C<NoValue>.

    my $result = pure_b( 2, $comp );

=head2 pure_b_f32

C<pure_b_f32( 2, $comp )>. Uses binary32. See L</pure_b> for inputs, limits, results, and errors.

=head2 mixture_params

C<mixture_params($mix, $x, $t, $work)>. Returns a hash reference with C<a>, C<b>, and C<da_dt>.
The units are Pa m^6/mol^2, m^3/mol, and Pa m^6/(mol^2 K).
Use a valid mixture, composition, positive temperature, and at least 3*n work slots.
Invalid domains throw C<InvalidInput>; nonfinite results throw C<NoValue>.

    my $result = mixture_params( $mix, $x, 250.0, $work );

=head2 mixture_params_f32

C<mixture_params_f32( $mix, $x, 250.0, $work )>. Uses binary32. See L</mixture_params> for inputs,
limits, results, and errors.

=head2 mixture_d2a_dt2

C<mixture_d2a_dt2($mix, $x, $t, $work)>. Returns the second temperature derivative of mixture attraction as a number.
Units are Pa m^6/(mol^2 K^2). Use a valid mixture, composition, positive
temperature, and at least 3*n work slots. Invalid domains throw C<InvalidInput>;
nonfinite results throw C<NoValue>.

    my $result = mixture_d2a_dt2( $mix, $x, 250.0, $work );

=head2 mixture_d2a_dt2_f32

C<mixture_d2a_dt2_f32( $mix, $x, 250.0, $work )>. Uses binary32. See L</mixture_d2a_dt2> for inputs,
limits, results, and errors.

=head2 rachford_rice

C<rachford_rice($z, $k)>. Returns the unconstrained vapor fraction as a number. It can be outside [0, 1].
Feed C<z> is a nonempty composition. Each K must be finite and positive.
Positive feed entries need K values both above and below 1. Invalid inputs
throw C<InvalidInput>. A missing root throws C<NoValue>. The limit is 200
steps; failure to converge throws C<NoConvergence>.

    my $result = rachford_rice( [ 0.5, 0.5 ], [ 2.0, 0.5 ] );

=head2 rachford_rice_f32

C<rachford_rice_f32( [ 0.5, 0.5 ], [ 2.0, 0.5 ] )>. Uses binary32. See L</rachford_rice> for inputs,
limits, results, and errors.

=head2 phase_compositions

C<phase_compositions($z, $k, $v, $x, $y)>. Fills liquid C<x> and vapor C<y>. Returns their hash reference C<{ x, y }>.
Use a nonempty feed and one finite positive K per feed entry. C<v> must be
finite; 1+v*(K-1) must be positive for each positive feed entry. Output arrays
need at least one slot per feed entry. Invalid domains throw C<InvalidInput>;
nonfinite results throw C<NoValue>.

    my $result = phase_compositions( [ 0.5, 0.5 ], [ 2.0, 0.5 ], 0.5, $out, $y );

=head2 phase_compositions_f32

C<phase_compositions_f32( [ 0.5, 0.5 ], [ 2.0, 0.5 ], 0.5, $out, $y )>. Uses binary32. See
L</phase_compositions> for inputs, limits, results, and errors.

=head2 residual_enthalpy

C<residual_enthalpy($mix, $x, $t, $p, $z, $work)>. Returns departure enthalpy in J/mol as a number.
The reference is ideal gas at the same T and P. Use a valid mixture,
composition, and positive T, P, Z with Z greater than reduced B. Work is ignored.
Invalid domains throw C<InvalidInput>; nonfinite results throw C<NoValue>.

    my $result = residual_enthalpy( $mix, $x, 250.0, 1.0e5, 1.0, $work );

=head2 residual_enthalpy_f32

C<residual_enthalpy_f32( $mix, $x, 250.0, 1.0e5, 1.0, $work )>. Uses binary32. See
L</residual_enthalpy> for inputs, limits, results, and errors.

=head2 residual_entropy

C<residual_entropy($mix, $x, $t, $p, $z, $work)>. Returns departure entropy in J/(mol K) as a number.
The reference is ideal gas at the same T and P. Use a valid mixture,
composition, and positive T, P, Z with Z greater than reduced B. Work is ignored.
Invalid domains throw C<InvalidInput>; nonfinite results throw C<NoValue>.

    my $result = residual_entropy( $mix, $x, 250.0, 1.0e5, 1.0, $work );

=head2 residual_entropy_f32

C<residual_entropy_f32( $mix, $x, 250.0, 1.0e5, 1.0, $work )>. Uses binary32. See
L</residual_entropy> for inputs, limits, results, and errors.

=head2 residual_gibbs

C<residual_gibbs($mix, $x, $t, $p, $z, $work)>. Returns departure Gibbs energy in J/mol as a number.
The reference is ideal gas at the same T and P. Use a valid mixture,
composition, and positive T, P, Z with Z greater than reduced B. Work is ignored.
Invalid domains throw C<InvalidInput>; nonfinite results throw C<NoValue>.

    my $result = residual_gibbs( $mix, $x, 250.0, 1.0e5, 1.0, $work );

=head2 residual_gibbs_f32

C<residual_gibbs_f32( $mix, $x, 250.0, 1.0e5, 1.0, $work )>. Uses binary32. See L</residual_gibbs>
for inputs, limits, results, and errors.

=head2 z_roots

C<z_roots($family, $a, $b)>. Returns a hash reference C<{ count, z }> of real compressibility roots.
C<z> is an ascending array of roots greater than B. Use a valid family,
finite reduced A >= 0, and finite reduced B > 0. Invalid inputs throw
C<InvalidInput>. No usable root or a nonfinite result throws C<NoValue>.

    my $result = z_roots( 2, 0.1, 0.01 );

=head2 z_roots_f32

C<z_roots_f32( 2, 0.1, 0.01 )>. Uses binary32. See L</z_roots> for inputs, limits, results, and
errors.

=head2 z_phase

C<z_phase($family, $a, $b, $phase)>. Returns the selected compressibility root as a number.
Use the domains of L</z_roots>. Phase 0 selects the smallest root; 1 selects
the largest; 2 selects the least residual Gibbs energy, with the first on a tie.
Invalid selectors or inputs throw C<InvalidInput>. No root throws C<NoValue>.

    my $result = z_phase( 2, 0.1, 0.01, 1 );

=head2 z_phase_f32

C<z_phase_f32( 2, 0.1, 0.01, 1 )>. Uses binary32. See L</z_phase> for inputs, limits, results, and
errors.

=head2 pressure

C<pressure($mix, $x, $t, $v, $work)>. Returns the untranslated pressure in Pa as a number. It can be negative.
Use a valid mixture, composition, positive T, and finite positive volume
greater than mixture co-volume b. Work is ignored. Invalid domains throw
C<InvalidInput>; nonfinite results throw C<NoValue>.

    my $result = pressure( $mix, $x, 250.0, 1.0e-3, $work );

=head2 pressure_f32

C<pressure_f32( $mix, $x, 250.0, 1.0e-3, $work )>. Uses binary32. See L</pressure> for inputs,
limits, results, and errors.

=head2 translated_volume

C<translated_volume($x, $c, $v)>. Returns the shifted molar volume in m^3/mol as a number.
Use a nonempty composition and one finite shift per entry. Shifts and finite
unshifted volume can have either sign. The result is v minus the weighted
shift. Invalid domains throw C<InvalidInput>; nonfinite results throw C<NoValue>.

    my $result = translated_volume( [ 0.5, 0.5 ], [ 1.0e-6, 2.0e-6 ], 1.0e-3 );

=head2 translated_volume_f32

C<translated_volume_f32( [ 0.5, 0.5 ], [ 1.0e-6, 2.0e-6 ], 1.0e-3 )>. Uses binary32. See
L</translated_volume> for inputs, limits, results, and errors.

=head2 ln_phi_shift

C<ln_phi_shift($c, $t, $p)>. Returns the dimensionless correction -c*P/(R*T) to ln(phi) as a number.
C<c> is a finite shift in m^3/mol of either sign. T and P must be positive.
Invalid domains throw C<InvalidInput>; nonfinite results throw C<NoValue>.

    my $result = ln_phi_shift( 1.0e-6, 250.0, 1.0e6 );

=head2 ln_phi_shift_f32

C<ln_phi_shift_f32( 1.0e-6, 250.0, 1.0e6 )>. Uses binary32. See L</ln_phi_shift> for inputs, limits,
results, and errors.

=head2 wilson_k

C<wilson_k($comp, $t, $p)>. Returns the dimensionless Wilson vapor/liquid ratio K as a number.
Use a valid component and positive T and P. Invalid domains throw
C<InvalidInput>; nonfinite results throw C<NoValue>. Underflow can give zero.

    my $result = wilson_k( $comp, 250.0, 1.0e6 );

=head2 wilson_k_f32

C<wilson_k_f32( $comp, 250.0, 1.0e6 )>. Uses binary32. See L</wilson_k> for inputs, limits, results,
and errors.

=head2 wilson_ln_k

C<wilson_ln_k($comp, $t, $p)>. Returns the natural logarithm of the Wilson K estimate as a number.
Use a valid component and positive T and P. Invalid domains throw
C<InvalidInput>; nonfinite results throw C<NoValue>.

    my $result = wilson_ln_k( $comp, 250.0, 1.0e6 );

=head2 wilson_ln_k_f32

C<wilson_ln_k_f32( $comp, 250.0, 1.0e6 )>. Uses binary32. See L</wilson_ln_k> for inputs, limits,
results, and errors.

=head2 wilson_pressure

C<wilson_pressure($comp, $t)>. Returns the Wilson pure-component pressure estimate in Pa as a number.
Use a valid component and positive T. Invalid domains throw C<InvalidInput>;
nonfinite results throw C<NoValue>. Underflow can give zero.

    my $result = wilson_pressure( $comp, 250.0 );

=head2 wilson_pressure_f32

C<wilson_pressure_f32( $comp, 250.0 )>. Uses binary32. See L</wilson_pressure> for inputs, limits,
results, and errors.

=head2 wilson_bubble_pressure

C<wilson_bubble_pressure($comps, $x, $t)>. Returns the Wilson bubble pressure estimate in Pa as a number.
Use a nonempty component array, matching composition, and positive T.
Invalid domains throw C<InvalidInput>; unavailable results throw C<NoValue>.

    my $result = wilson_bubble_pressure( $comps, $x, 250.0 );

=head2 wilson_bubble_pressure_f32

C<wilson_bubble_pressure_f32( $comps, $x, 250.0 )>. Uses binary32. See L</wilson_bubble_pressure>
for inputs, limits, results, and errors.

=head2 wilson_bubble_temperature

C<wilson_bubble_temperature($comps, $x, $p)>. Returns the Wilson bubble temperature estimate in K as a number.
Use a nonempty component array, matching composition, and positive P.
Invalid domains throw C<InvalidInput>; unavailable results throw C<NoValue>. The temperature solver has a 100-step limit
and throws C<NoConvergence> if it does not converge.

    my $result = wilson_bubble_temperature( $comps, $x, 1.0e6 );

=head2 wilson_bubble_temperature_f32

C<wilson_bubble_temperature_f32( $comps, $x, 1.0e6 )>. Uses binary32. See
L</wilson_bubble_temperature> for inputs, limits, results, and errors.

=head2 wilson_dew_pressure

C<wilson_dew_pressure($comps, $y, $t)>. Returns the Wilson dew pressure estimate in Pa as a number.
Use a nonempty component array, matching composition, and positive T.
Invalid domains throw C<InvalidInput>; unavailable results throw C<NoValue>.

    my $result = wilson_dew_pressure( $comps, $x, 250.0 );

=head2 wilson_dew_pressure_f32

C<wilson_dew_pressure_f32( $comps, $x, 250.0 )>. Uses binary32. See L</wilson_dew_pressure> for
inputs, limits, results, and errors.

=head2 wilson_dew_temperature

C<wilson_dew_temperature($comps, $y, $p)>. Returns the Wilson dew temperature estimate in K as a number.
Use a nonempty component array, matching composition, and positive P.
Invalid domains throw C<InvalidInput>; unavailable results throw C<NoValue>. The temperature solver has a 100-step limit
and throws C<NoConvergence> if it does not converge.

    my $result = wilson_dew_temperature( $comps, $x, 1.0e6 );

=head2 wilson_dew_temperature_f32

C<wilson_dew_temperature_f32( $comps, $x, 1.0e6 )>. Uses binary32. See L</wilson_dew_temperature>
for inputs, limits, results, and errors.

=head2 wilson_vapor_fraction

C<wilson_vapor_fraction($comps, $z, $t, $p, $k)>. Fills K estimates in C<k>. Returns an unconstrained vapor fraction as a number.
Use nonempty components, matching feed, positive T and P, and n output slots.
The domains and errors of L</rachford_rice> and L</wilson_k> apply.

    my $result = wilson_vapor_fraction( $comps, $x, 250.0, 1.0e6, $k );

=head2 wilson_vapor_fraction_f32

C<wilson_vapor_fraction_f32( $comps, $x, 250.0, 1.0e6, $k )>. Uses binary32. See
L</wilson_vapor_fraction> for inputs, limits, results, and errors.

=head2 wilson_flash

C<wilson_flash($comps, $z, $t, $p, $k, $x, $y)>. Fills K values, liquid C<x>, and vapor C<y>. Returns a vapor fraction number.
Use nonempty components, matching feed, positive T and P, and n slots in each
output. The domains and errors of L</wilson_vapor_fraction> and
L</phase_compositions> apply. The fraction can be outside [0, 1].

    my $result = wilson_flash( $comps, $x, 250.0, 1.0e6, $k, $out, $y );

=head2 wilson_flash_f32

C<wilson_flash_f32( $comps, $x, 250.0, 1.0e6, $k, $out, $y )>. Uses binary32. See L</wilson_flash>
for inputs, limits, results, and errors.

=head2 ln_phi

C<ln_phi($mix, $x, $t, $p, $z, $work, $out)>. Fills ln(phi) for each component. Returns the supplied C<out> array reference.
Use a valid mixture, matching composition, and positive T, P, Z with Z > B.
C<out> needs at least n slots. Work is ignored. Invalid domains throw
C<InvalidInput>; nonfinite results throw C<NoValue>.

    my $result = ln_phi( $mix, $x, 250.0, 1.0e5, 1.0, $work, $out );

=head2 ln_phi_f32

C<ln_phi_f32( $mix, $x, 250.0, 1.0e5, 1.0, $work, $out )>. Uses binary32. See L</ln_phi> for inputs,
limits, results, and errors.

=head2 tangent_plane_distance

C<tangent_plane_distance($mix, $z, $w, $t, $p, $work)>. Returns a dimensionless tangent-plane distance as a number.
Use a valid mixture, matching feed and trial compositions, and positive T and P.
Each positive trial entry needs positive feed. Work is ignored. Invalid domains
throw C<InvalidInput>; unavailable or nonfinite model states throw C<NoValue>.

    my $result = tangent_plane_distance( $mix, $x, $x, 250.0, 1.0e6, $work );

=head2 tangent_plane_distance_f32

C<tangent_plane_distance_f32( $mix, $x, $x, 250.0, 1.0e6, $work )>. Uses binary32. See
L</tangent_plane_distance> for inputs, limits, results, and errors.

=head2 stability_test

C<stability_test($mix, $z, $t, $p, $work, $out)>. Returns the lowest trial tangent-plane distance as a number.
Negative distance indicates instability. Fills C<out> with the trial composition.
Use a valid mixture, matching feed, positive T and P, and n output slots. Work
is ignored. Invalid domains throw C<InvalidInput>; unavailable model states
throw C<NoValue>. Trials have a 500-step limit and can throw C<NoConvergence>.

    my $result = stability_test( $mix, $x, 250.0, 1.0e6, $work, $out );

=head2 stability_test_f32

C<stability_test_f32( $mix, $x, 250.0, 1.0e6, $work, $out )>. Uses binary32. See L</stability_test>
for inputs, limits, results, and errors.

=head2 saturation_pressure

C<saturation_pressure($family, $comp, $t)>. Returns the pure saturation pressure in Pa as a number.
Use a valid family and component, with 0 < T < tc. Invalid domains throw
C<InvalidInput>; missing phase states throw C<NoValue>. The solver has a
100-step limit and can throw C<NoConvergence>.

    my $result = saturation_pressure( 2, $comp, 150.0 );

=head2 saturation_pressure_f32

C<saturation_pressure_f32( 2, $comp, 150.0 )>. Uses binary32. See L</saturation_pressure> for
inputs, limits, results, and errors.

=head2 saturation_z

C<saturation_z($family, $comp, $t)>. Returns an array reference C<[ z_liquid, z_vapor ]> at pure saturation.
Use a valid family and component, with 0 < T < tc. Invalid domains throw
C<InvalidInput>; missing phase states throw C<NoValue>. The solver has a
100-step limit and can throw C<NoConvergence>.

    my $result = saturation_z( 2, $comp, 150.0 );

=head2 saturation_z_f32

C<saturation_z_f32( 2, $comp, 150.0 )>. Uses binary32. See L</saturation_z> for inputs, limits,
results, and errors.

=head2 saturation_temperature

C<saturation_temperature($family, $comp, $p)>. Returns the pure saturation temperature in K as a number.
Use a valid family and component, with 0 < P < pc. Invalid domains throw
C<InvalidInput>; missing phase states throw C<NoValue>. The solver has a
100-step limit and can throw C<NoConvergence>.

    my $result = saturation_temperature( 2, $comp, 1.0e6 );

=head2 saturation_temperature_f32

C<saturation_temperature_f32( 2, $comp, 1.0e6 )>. Uses binary32. See L</saturation_temperature> for
inputs, limits, results, and errors.

=head2 bubble_pressure

C<bubble_pressure($mix, $x, $t, $work, $y)>. Returns bubble pressure in Pa as a number. Fills vapor composition C<y>.
Use a valid mixture, matching liquid composition, positive T, and n output
slots. For one component, T < tc. Work is ignored. Invalid domains throw
C<InvalidInput>; missing states or trivial mixture K values throw C<NoValue>.
The 500-update limit can throw C<NoConvergence>.

    my $result = bubble_pressure( $mix, $x, 250.0, $work, $y );

=head2 bubble_pressure_f32

C<bubble_pressure_f32( $mix, $x, 250.0, $work, $y )>. Uses binary32. See L</bubble_pressure> for
inputs, limits, results, and errors.

=head2 dew_pressure

C<dew_pressure($mix, $y, $t, $work, $x)>. Returns dew pressure in Pa as a number. Fills liquid composition C<x>.
Use a valid mixture, matching vapor composition, positive T, and n output
slots. For one component, T < tc. Work is ignored. Invalid domains throw
C<InvalidInput>; missing states or trivial mixture K values throw C<NoValue>.
The 500-update limit can throw C<NoConvergence>.

    my $result = dew_pressure( $mix, $x, 250.0, $work, $out );

=head2 dew_pressure_f32

C<dew_pressure_f32( $mix, $x, 250.0, $work, $out )>. Uses binary32. See L</dew_pressure> for inputs,
limits, results, and errors.

=head2 pt_flash

C<pt_flash($mix, $z, $t, $p, $work, $x, $y)>. Returns a hash reference C<{ v, z_liquid, z_vapor, phase, iterations }>.
C<v> is vapor fraction; Z values are dimensionless. Phase is 0 (liquid),
1 (vapor), 2 (two-phase), or 3 (single, trivial). Fills C<x> and C<y>.
Use a valid mixture, matching feed, positive T and P, and n slots per output.
Work is ignored. Invalid domains throw C<InvalidInput>; unavailable states
throw C<NoValue>. The 500-step limit can throw C<NoConvergence>.
This call does not run the stability test. Convergence can be slow near critical points.

    my $result = pt_flash( $mix, $x, 250.0, 1.0e6, $work, $out, $y );

=head2 pt_flash_f32

C<pt_flash_f32( $mix, $x, 250.0, 1.0e6, $work, $out, $y )>. Uses binary32. See L</pt_flash> for
inputs, limits, results, and errors.

=head1 ERRORS

Catch errors with C<eval>. Test object classes with C<< $error->isa(...) >>.
All classes below inherit from L<Math::RiceMath::CubicEos::Error>.

=over 4

=item C<Math::RiceMath::CubicEos::Error::InvalidInput>

An argument breaks a stated domain, length, or selector rule. C<kind> is 1.

=item C<Math::RiceMath::CubicEos::Error::NoValue>

A required finite value or phase root is unavailable. C<kind> is 2.

=item C<Math::RiceMath::CubicEos::Error::NoConvergence>

An iterative solver reaches its step limit. C<kind> is 3.

=item C<Math::RiceMath::CubicEos::Error::NullPointer>

The C boundary detects a null pointer. C<kind> is 4.

=item C<Math::RiceMath::CubicEos::Error::Panic>

The C panic guard catches a Rust panic. C<kind> is 5.

=item C<Math::RiceMath::CubicEos::Error::UnknownError>

The C library reports an unknown error kind. C<kind> is 6 for unknown_error.

=item C<Math::RiceMath::CubicEos::Error::LibraryNotFound>

The loader cannot find the shared library. C<kind_name> is library_not_found.
C<reason> gives the search failure and installation advice. C status and number
fields are absent for this loader error.

=back

C<status> is the full C code. C<kind> is its low-byte error kind.
C<kind_name> is its text name. C<field> is the original core argument name.
C<reason> explains the fault. C<position> is the zero-based C argument position,
or undef when the code has only a kind. This can differ from the Perl position.
C<set> is a mask: 1 marks C<expected>, 2 C<found>, 4 C<index>,
8 C<expected_value>, and 16 C<found_value>. Unmarked numeric fields are undef.
All these names are accessor methods. C<message> returns the error text.
Objects stringify to that message. C<new(%fields)> constructs an object;
C<throw(%fields)> throws it. C<class_for_kind($kind)> returns the subclass name.

Wrong argument counts and unequal output lengths cause plain Perl exceptions,
not these objects. Malformed references can also cause Perl exceptions.

=head1 NUMBER TYPES AND ACCURACY

The binding uses Perl numeric conversion. Family and phase selectors pass
through C<int> and then a signed 32-bit C argument. Supply exact integer codes
in the documented ranges. Fractional selectors are truncated before validation.
There is no separate exact-integer or numeric-string validation layer.
Numeric strings follow Perl conversion rules. Invalid strings can warn and
convert to zero; they are not a way to preserve decimal precision.

The ordinary functions pack real inputs as C<double> (binary64).
The C<_f32> forms pack them as C<float> (binary32), then return Perl numbers.
Rounding occurs at that boundary. Use a Perl build that can represent the
needed precision. Binary32 and binary64 give about seven and sixteen
significant decimal digits. Large integers used as real inputs can lose bits.
NaN and infinities fail the stated finite-input checks in the core.

The binding returns the same result bits and C error details as the Rust core
for the same packed inputs. It adds no accuracy guarantee for every valid input.
The core uses libm for elementary math. Fixture tolerances are measured per
function and precision; they are not a fixed decimal-digit guarantee.
Cancellation and slow convergence can reduce accuracy near difficult states.

=head1 SEE ALSO

L<Math::RiceMath::CubicEos::Error>, L<Math::RiceMath::CubicEos::FFI>,
L<Math::RiceMath>, L<FFI::Platypus>,
L<https://github.com/ricemath/ricemath-cubic-eos/blob/HEAD/docs/perl.md>,
and L<https://ricemath.com/>.

=head1 SUPPORT

Report issues at L<https://github.com/ricemath/ricemath-cubic-eos/issues>.
Read the package page at L<https://metacpan.org/pod/Math::RiceMath::CubicEos>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice.
Licensed under MIT OR Apache-2.0. See the distribution LICENSE file.
See also L<https://justanyone.com>.

=cut
