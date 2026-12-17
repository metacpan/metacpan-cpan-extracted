package Math::RiceMath::MaterialsOptical;
use strict;
use warnings;
use Carp qw(croak);
use Exporter 'import';
use File::Basename qw(dirname);
use File::Spec;
use FFI::Platypus::Buffer                 qw(scalar_to_buffer buffer_to_scalar);
use Math::RiceMath::MaterialsOptical::FFI qw(ffi record_type throw_detail);
our $VERSION = 'v0.1.2';

sub library_names {
    my ($os) = @_;
    return qw(ricemath_materials_optical_capi.dll libricemath_materials_optical_capi.dll)
        if $os eq 'MSWin32';
    return 'libricemath_materials_optical_capi.dylib' if $os eq 'darwin';
    return 'libricemath_materials_optical_capi.so';
}

sub library_in_dirs {
    my ( $names, @dirs ) = @_;
    for my $dir (@dirs) {
        next if !defined $dir || ref $dir || !length $dir;
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub _alien_libraries {
    my @paths = eval {
        require Alien::RiceMath;
        Alien::RiceMath->dynamic_libs;
    };
    return @paths;
}

sub _check_libraries {
    my @paths = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => 'ricemath_materials_optical_capi' );
    };
    return @paths;
}

sub library_system_dirs {
    my ($os) = @_;
    my $variable
        = $os eq 'MSWin32' ? 'PATH'
        : $os eq 'darwin'  ? 'DYLD_LIBRARY_PATH'
        :                    'LD_LIBRARY_PATH';
    my $separator = $os eq 'MSWin32' ? qr/;/smx : qr/:/smx;
    return (
        split( $separator, $ENV{$variable} // q{} ),
        qw(/usr/local/lib /usr/lib /opt/homebrew/lib)
    );
}

sub library_path {
    my @names = library_names($^O);

    # Preserve the original binding's environment variable for existing callers.
    for my $variable (qw(RICEMATH_MATOPTICAL_LIB RICEMATH_MATERIALS_OPTICAL_LIB)) {
        my $path = $ENV{$variable};
        next         if !defined $path || !length $path;
        return $path if -f $path;
        return _library_not_found( "${variable}=$path", @names );
    }
    for my $path ( _alien_libraries() ) {
        return $path if defined $path && -f $path;
    }
    my @share = map {
        File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-MaterialsOptical' )
    } grep { !ref $_ } @INC;
    my $path = library_in_dirs( \@names, @share );
    return $path if defined $path;
    for my $found ( _check_libraries() ) {
        return $found if defined $found && -f $found;
    }
    $path = library_in_dirs( \@names, library_system_dirs($^O) );
    return $path if defined $path;
    my $root = File::Spec->catdir( dirname(__FILE__), ( File::Spec->updir ) x 4 );
    $path = library_in_dirs( \@names, File::Spec->catdir( $root, 'target', 'release' ) );
    return $path if defined $path;
    return _library_not_found( 'RICEMATH_MATOPTICAL_LIB is unset', @names );
}

sub _library_not_found {
    my ( $detail, @names ) = @_;
    return Math::RiceMath::MaterialsOptical::Error::LibraryNotFound->throw(
        kind_name => 'library_not_found',
        reason    =>
            "library not found: $detail; tried @names in Alien, share, system and target/release. "
            . 'Set RICEMATH_MATOPTICAL_LIB. Get a native archive from '
            . 'https://github.com/ricemath/ricemath-materials-optical/releases',
    );
}

# name, arguments (*N rows, =N fixed), output; C names add rm_materialsoptical_ and _f32.
my @TABLE = (
    [ 'brendel_bormann',               'omega omega_p f0 gamma0 oscillators*4', 'complex' ],
    [ 'cauchy',                        'lambda a terms*2',                      'real' ],
    [ 'conrady',                       'lambda a b c',                          'real' ],
    [ 'herzberger',                    'lambda c=6',                            'real' ],
    [ 'cauchy_derivatives',            'lambda a terms*2',                      'd3' ],
    [ 'conrady_derivatives',           'lambda a b c',                          'd3' ],
    [ 'herzberger_derivatives',        'lambda c=6',                            'd3' ],
    [ 'group_index',                   'lambda n dn_dlambda',                   'real' ],
    [ 'group_velocity_dispersion',     'lambda d2n_dlambda2',                   'real' ],
    [ 'dispersion_parameter',          'lambda d2n_dlambda2',                   'real' ],
    [ 'abbe_number',                   'n_d n_f n_c',                           'real' ],
    [ 'gas',                           'lambda a terms*2',                      'real' ],
    [ 'retro',                         'lambda c=4',                            'real' ],
    [ 'exotic',                        'lambda c=6',                            'real' ],
    [ 'gas_derivatives',               'lambda a terms*2',                      'd3' ],
    [ 'retro_derivatives',             'lambda c=4',                            'd3' ],
    [ 'exotic_derivatives',            'lambda c=6',                            'd3' ],
    [ 'parse_formula',                 'text',                                  'formula' ],
    [ 'parse_tabulated',               'text out',                              'rows' ],
    [ 'nk_from_permittivity',          'eps',                                   'complex' ],
    [ 'permittivity_from_nk',          'n k',                                   'complex' ],
    [ 'absorption_coefficient',        'k lambda',                              'real' ],
    [ 'photon_energy_ev',              'lambda_um',                             'real' ],
    [ 'wavelength_um',                 'energy_ev',                             'real' ],
    [ 'extinction_coefficient',        'alpha lambda',                          'real' ],
    [ 'wavenumber_per_cm',             'lambda_um',                             'real' ],
    [ 'wavelength_from_wavenumber_um', 'wavenumber_per_cm',                     'real' ],
    [ 'frequency_thz',                 'lambda_um',                             'real' ],
    [ 'wavelength_from_frequency_um',  'frequency_thz',                         'real' ],
    [ 'drude',                         'omega eps_inf omega_p gamma',           'complex' ],
    [ 'tauc_lorentz',                  'energy eps_inf a e0 c eg',              'complex' ],
    [ 'lorentz',                       'omega eps_inf oscillators*3',           'complex' ],
    [ 'drude_lorentz',                 'omega omega_p f0 gamma0 oscillators*3', 'complex' ],
    [ 'polynomial',                    'lambda a terms*2',                      'real' ],
    [ 'polynomial_derivatives',        'lambda a terms*2',                      'd3' ],
    [ 'sellmeier',                     'lambda a terms*2',                      'real' ],
    [ 'sellmeier2',                    'lambda a terms*2',                      'real' ],
    [ 'sellmeier_derivatives',         'lambda a terms*2',                      'd3' ],
    [ 'formula4',                      'lambda c=17',                           'real' ],
    [ 'formula4_derivatives',          'lambda c=17',                           'd3' ],
    [ 'evaluate',                      'formula coefficients*1 lambda',         'real' ],
    [ 'material',                      'index',                                 'material' ],
    [ 'find',                          'text',                                  'material' ],
    [ 'refractive_index',              'material lambda_um',                    'real' ],
    [ 'interpolate_nk',                'lambda table*3',                        'complex' ],
    [ 'kk_eps1',                       'energy eps_inf table*2',                'real' ],
);
our @EXPORT_OK = map { ( $_->[0], $_->[0] . '_f32' ) } @TABLE;

sub _buffer {
    my ( $ctx, $bytes ) = @_;
    push @{ $ctx->{bufs} }, $bytes;
    my ($ptr) = scalar_to_buffer( $ctx->{bufs}[-1] );
    return $ptr;
}

sub _marshal {
    my ( $ctx, $f32, $arg, $value ) = @_;
    return _record_arg( $ctx, $f32, $arg, $value ) if $arg eq 'eps' || $arg eq 'material';
    return $value if $arg !~ m{[*=]|\A(?:text|out)\z}smx;
    my ( $kind, $width ) = $arg =~ m{([*=])(\d+)}smx;
    if ( $arg eq 'text' ) {
        my $text = "$value";
        utf8::encode($text) if utf8::is_utf8($text);
        return ( _buffer( $ctx, $text . "\0" ), length $text );
    }
    if ( $arg eq 'out' ) {
        my $ptr = _buffer( $ctx, "\0" x ( $value * 3 * ( $f32 ? 4 : 8 ) + 1 ) );
        $ctx->{rows_at} = $#{ $ctx->{bufs} };
        return ( $ptr, $value );
    }
    my @flat = @{$value};
    croak "$arg: need rows of $width values"
        if @flat % $width || ( $kind eq '=' && @flat != $width );
    my @ptr = ( _buffer( $ctx, pack( ( $f32 ? 'f*' : 'd*' ), @flat ) . "\0" ) );
    return $kind eq '=' ? @ptr : ( @ptr, scalar(@flat) / $width );
}

sub _record_arg {
    my ( $ctx, $f32, $arg, $value ) = @_;
    my $class = 'Math::RiceMath::MaterialsOptical::FFI::'
        . ( $arg eq 'eps' ? 'Complex' . ( $f32 ? '_f32' : q{} ) : 'Material' );
    my $entry = $class->new;
    push @{ $ctx->{records} }, $entry;
    if ( $arg eq 'eps' ) {
        $entry->$_( $value->{$_} ) for qw(re im);
        return $entry;
    }
    for my $field (qw(name references)) {
        my $text = $value->{$field};
        utf8::encode($text) if utf8::is_utf8($text);
        $entry->$field( _buffer( $ctx, $text . "\0" ) );
        my $len = $field . '_len';
        $entry->$len( length $text );
    }
    $entry->formula( $value->{formula} );
    $entry->range_um( $value->{range_um} );
    $entry->coefficients( _buffer( $ctx, pack 'd*', @{ $value->{coefficients} } ) );
    $entry->coefficients_len( scalar @{ $value->{coefficients} } );
    return $entry;
}

sub _material_result {
    my ($out) = @_;
    return if !$out->present;
    my %texts;
    for my $field (qw(name references)) {
        my $len = $field . '_len';
        $texts{$field} = buffer_to_scalar( $out->$field, $out->$len );
    }
    return {
        formula      => $out->formula,
        range_um     => $out->range_um,
        coefficients =>
            [ unpack 'd*', buffer_to_scalar( $out->coefficients, 8 * $out->coefficients_len ) ],
        %texts
    };
}

sub _arg_type {
    my ( $arg, $f32 ) = @_;
    return ( 'opaque', 'size_t' )  if $arg =~ m{[*]|\A(?:text|out)\z}smx;
    return 'opaque'                if $arg =~ /=/smx;
    return 'size_t'                if $arg eq 'index';
    return 'uint8'                 if $arg eq 'formula';
    return record_type('Material') if $arg eq 'material';
    return 'record(Math::RiceMath::MaterialsOptical::FFI::Complex' . ( $f32 ? '_f32' : q{} ) . ')'
        if $arg eq 'eps';
    return $f32 ? 'float' : 'double';
}

sub _out_args {
    my ( $ctx, $f32, $kind ) = @_;
    if ( $kind eq 'complex' || $kind eq 'formula' || $kind eq 'material' ) {
        my $class
            = 'Math::RiceMath::MaterialsOptical::FFI::'
            . ucfirst($kind)
            . ( $f32 && $kind ne 'material' ? '_f32' : q{} );
        $ctx->{out} = $class->new;
        return $ctx->{out};
    }
    my $ptr = _buffer( $ctx, "\0" x 25 );
    $ctx->{out} = \$ctx->{bufs}[-1];
    return $ptr;
}

sub _result {
    my ( $ctx, $f32, $kind ) = @_;
    my $fmt = $f32 ? 'f' : 'd';
    my $out = $ctx->{out};
    return _material_result($out)             if $kind eq 'material';
    return { re => $out->re, im => $out->im } if $kind eq 'complex';
    if ( $kind eq 'formula' ) {
        return {
            ( map { $_ => $out->$_ } qw(formula range_um coefficients count) ),
            references => $out->references_len
            ? buffer_to_scalar( $out->references, $out->references_len )
            : q{}
        };
    }
    return [ unpack "${fmt}3", ${$out} ] if $kind eq 'd3';
    return unpack( $fmt, ${$out} )       if $kind eq 'real';
    my ($written) = unpack 'Q', ${$out};
    my @flat = unpack "${fmt}*", $ctx->{bufs}[ $ctx->{rows_at} ];
    return [ map { [ @flat[ 3 * $_ .. 3 * $_ + 2 ] ] } 0 .. $written - 1 ];
}

sub _make_sub {
    my ( $name, $list, $out, $f32 ) = @_;
    my @args  = split q{ }, $list;
    my $cname = 'rm_materialsoptical_' . $name . ( $f32 ? '_f32' : q{} );
    my @types = map { _arg_type( $_, $f32 ) } @args;
    my $result
        = $out =~ /\A(?:complex|formula|material)\z/smx
        ? record_type( ucfirst($out) . ( $f32 && $out ne 'material' ? '_f32' : q{} ) )
        : 'opaque';
    my $call;
    return sub {
        my @in = @_;
        croak "$name: expected " . scalar(@args) . ' arguments' if @in != @args;
        $call
            ||= ffi()->function( $cname => [ @types, $result, record_type('Detail') ] => 'sint32' );
        my $ctx = { bufs => [] };
        my @c   = map { _marshal( $ctx, $f32, $args[$_], $in[$_] ) } 0 .. $#args;
        push @c, _out_args( $ctx, $f32, $out );
        my $detail = Math::RiceMath::MaterialsOptical::FFI::Detail->new;
        my $code   = $call->call( @c, $detail );
        throw_detail( $code, $detail ) if $code;
        return _result( $ctx, $f32, $out );
    };
}
for my $row (@TABLE) {
    for my $f32 ( 0, 1 ) {
        my $full = __PACKAGE__ . q{::} . $row->[0] . ( $f32 ? '_f32' : q{} );
        ## no critic (TestingAndDebugging::ProhibitNoStrict) -- subs are made from the one table
        no strict 'refs';
        *{$full} = _make_sub( @{$row}, $f32 );
    }
}
1;
__END__

=head1 NAME

Math::RiceMath::MaterialsOptical - optical materials functions over the C library

=head1 NATIVE LIBRARY

Set C<RICEMATH_MATOPTICAL_LIB> to the full path of the C shared library.
The older C<RICEMATH_MATERIALS_OPTICAL_LIB> variable is also accepted.
A missing explicit path throws C<LibraryNotFound> without further search.
Otherwise the loader checks optional Alien::RiceMath dynamic libraries, installed
C<auto/share/dist/Math-RiceMath-MaterialsOptical> directories under C<@INC>,
optional FFI::CheckLib, platform library paths, standard library directories,
and the checkout's C<target/release> directory, in that order.
Linux uses C<.so>, macOS uses C<.dylib>, and Windows uses C<.dll>.
Alien::RiceMath and FFI::CheckLib are optional.
Get native archives from
L<https://github.com/ricemath/ricemath-materials-optical/releases>.

=head1 FUNCTIONS

Slices are flat array refs. Results are numbers, C<{re, im}> or C<[n, dn, d2n]>.

C<brendel_bormann>, C<brendel_bormann_f32>: (omega, omega_p, f0, gamma0, oscillators)
C<cauchy>, C<cauchy_f32>: (lambda, a, terms)
C<conrady>, C<conrady_f32>: (lambda, a, b, c)
C<herzberger>, C<herzberger_f32>: (lambda, c)
C<cauchy_derivatives>, C<cauchy_derivatives_f32>: (lambda, a, terms)
C<conrady_derivatives>, C<conrady_derivatives_f32>: (lambda, a, b, c)
C<herzberger_derivatives>, C<herzberger_derivatives_f32>: (lambda, c)
C<group_index>, C<group_index_f32>: (lambda, n, dn_dlambda)
C<group_velocity_dispersion>, C<group_velocity_dispersion_f32>: (lambda, d2n_dlambda2)
C<dispersion_parameter>, C<dispersion_parameter_f32>: (lambda, d2n_dlambda2)
C<abbe_number>, C<abbe_number_f32>: (n_d, n_f, n_c)
C<gas>, C<gas_f32>: (lambda, a, terms)
C<retro>, C<retro_f32>: (lambda, c)
C<exotic>, C<exotic_f32>: (lambda, c)
C<gas_derivatives>, C<gas_derivatives_f32>: (lambda, a, terms)
C<retro_derivatives>, C<retro_derivatives_f32>: (lambda, c)
C<exotic_derivatives>, C<exotic_derivatives_f32>: (lambda, c)
C<parse_formula>, C<parse_formula_f32>: (text)
C<parse_tabulated>, C<parse_tabulated_f32>: (text, out)

C<nk_from_permittivity>, C<nk_from_permittivity_f32>: (eps)
C<permittivity_from_nk>, C<permittivity_from_nk_f32>: (n, k)
C<absorption_coefficient>, C<absorption_coefficient_f32>: (k, lambda)
C<photon_energy_ev>, C<photon_energy_ev_f32>: (lambda_um)
C<wavelength_um>, C<wavelength_um_f32>: (energy_ev)
C<extinction_coefficient>, C<extinction_coefficient_f32>: (alpha, lambda)
C<wavenumber_per_cm>, C<wavenumber_per_cm_f32>: (lambda_um)
C<wavelength_from_wavenumber_um>, C<wavelength_from_wavenumber_um_f32>: (wavenumber_per_cm)
C<frequency_thz>, C<frequency_thz_f32>: (lambda_um)
C<wavelength_from_frequency_um>, C<wavelength_from_frequency_um_f32>: (frequency_thz)
C<drude>, C<drude_f32>: (omega, eps_inf, omega_p, gamma)
C<tauc_lorentz>, C<tauc_lorentz_f32>: (energy, eps_inf, a, e0, c, eg)
C<lorentz>, C<lorentz_f32>: (omega, eps_inf, oscillators)
C<drude_lorentz>, C<drude_lorentz_f32>: (omega, omega_p, f0, gamma0, oscillators)
C<polynomial>, C<polynomial_f32>: (lambda, a, terms)
C<polynomial_derivatives>, C<polynomial_derivatives_f32>: (lambda, a, terms)
C<sellmeier>, C<sellmeier_f32>: (lambda, a, terms)
C<sellmeier2>, C<sellmeier2_f32>: (lambda, a, terms)
C<sellmeier_derivatives>, C<sellmeier_derivatives_f32>: (lambda, a, terms)
C<formula4>, C<formula4_f32>: (lambda, c)
C<formula4_derivatives>, C<formula4_derivatives_f32>: (lambda, c)
C<evaluate>, C<evaluate_f32>: (formula, coefficients, lambda)
C<material>, C<material_f32>: (index)
C<find>, C<find_f32>: (name)
C<refractive_index>, C<refractive_index_f32>: (material, lambda_um)
C<interpolate_nk>, C<interpolate_nk_f32>: (lambda, table)
C<kk_eps1>, C<kk_eps1_f32>: (energy, eps_inf, table)

Complex inputs are C<{re, im}> hashes. C<material> and C<find> return undef for no match,
or a hash with C<name>, C<formula>, C<coefficients>, C<range_um> and C<references>.
Material coefficients and ranges stay double precision for both twins.
C<refractive_index> takes this material hash. C<find> uses an exact name match.

Formula hashes contain C<formula>, C<range_um>, C<coefficients>, C<count>, C<references>.
C<parse_tabulated> takes capacity C<out> and returns C<[wavelength, n, k]> rows.

=head1 ERRORS

C<InvalidInput>, C<NoValue>, C<NullPointer>, C<Panic>, C<UnknownError> and
C<LibraryNotFound> derive from L<Math::RiceMath::MaterialsOptical::Error>.
They expose C<status>, C<kind>, C<kind_name>, C<field>, C<reason>, C<position>
and the numeric fields whose C<set> bits are present.

=cut
