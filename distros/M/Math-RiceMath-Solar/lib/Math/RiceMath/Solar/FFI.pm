package Math::RiceMath::Solar::FFI;
use 5.020;
use strict;
use warnings;
use FFI::Platypus 2.00;
use FFI::Platypus::Record;
use File::Basename qw(dirname);
use File::Spec;
use Carp qw(croak);
use Math::RiceMath::Solar::Error;
## no critic (Modules::ProhibitMultiplePackages) -- ABI record classes share the internal loader.
package Math::RiceMath::Solar::FFI::Detail {
    FFI::Platypus::Record::record_layout_1(
        sint32        => 'code',
        uint32        => 'set',
        uint64        => 'expected',
        uint64        => 'found',
        uint64        => 'index',
        double        => 'expected_value',
        double        => 'found_value',
        'string(32)'  => 'field',
        'string(128)' => 'reason'
    );
}

package Math::RiceMath::Solar::FFI::Components {
    FFI::Platypus::Record::record_layout_1( map { ( 'double', $_ ) } qw(ghi dni dhi) );
}

package Math::RiceMath::Solar::FFI::ComponentsF32 {
    FFI::Platypus::Record::record_layout_1( map { ( 'float', $_ ) } qw(ghi dni dhi) );
}

package Math::RiceMath::Solar::FFI::Surface {
    FFI::Platypus::Record::record_layout_1( map { ( 'double', $_ ) }
            qw(surface_tilt surface_azimuth) );
}

package Math::RiceMath::Solar::FFI::SurfaceF32 {
    FFI::Platypus::Record::record_layout_1( map { ( 'float', $_ ) }
            qw(surface_tilt surface_azimuth) );
}

package Math::RiceMath::Solar::FFI::Site {
    FFI::Platypus::Record::record_layout_1( map { ( 'double', $_ ) }
            qw(latitude longitude elevation pressure temperature atmospheric_refraction) );
}

package Math::RiceMath::Solar::FFI::Geocentric {
    FFI::Platypus::Record::record_layout_1(
        map { ( 'double', $_ ) }
            qw(heliocentric_longitude heliocentric_latitude radius_vector nutation_longitude
            nutation_obliquity true_obliquity apparent_longitude apparent_sidereal_time
            right_ascension declination equation_of_time)
    );
}

package Math::RiceMath::Solar::FFI::Topocentric {
    FFI::Platypus::Record::record_layout_1(
        map { ( 'double', $_ ) }
            qw(hour_angle right_ascension declination elevation_uncorrected elevation zenith
            azimuth)
    );
}

package Math::RiceMath::Solar::FFI::SunTimes {
    FFI::Platypus::Record::record_layout_1( map { ( 'double', $_ ) } qw(transit sunrise sunset) );
}

package Math::RiceMath::Solar::FFI::Analytic {
    FFI::Platypus::Record::record_layout_1( map { ( 'double', $_ ) } qw(zenith azimuth) );
}

package Math::RiceMath::Solar::FFI::AnalyticF32 {
    FFI::Platypus::Record::record_layout_1( map { ( 'float', $_ ) } qw(zenith azimuth) );
}
## use critic (Modules::ProhibitMultiplePackages)
my $ffi;
my $prefix = 'Math::RiceMath::Solar::FFI::';

# Name => [ argument kinds, result record class or empty ]. T is double or float.
my %special = (
    julian_day            => [ [qw(int32 uint32 T)],  q{} ],
    unix_to_julian_day    => [ [qw(T)],               q{} ],
    spa_geocentric        => [ [qw(T T)],             'Geocentric' ],
    spa_topocentric       => [ [qw(Geocentric Site)], 'Topocentric' ],
    solar_position        => [ [qw(T T Site)],        'Topocentric' ],
    sun_rise_transit_set  => [ [qw(T T Site)],        'SunTimes' ],
    analytic_sun_position => [ [qw(T T T)],           'Analytic' ],
    sapm_iam              => [ [qw(T Fixed6)],        q{} ],
    table_iam             => [ [qw(T Array Array)],   q{} ],
);
my %fields = (
    Topocentric =>
        [qw(hour_angle right_ascension declination elevation_uncorrected elevation zenith azimuth)],
    Geocentric => [
        qw(heliocentric_longitude heliocentric_latitude radius_vector nutation_longitude
            nutation_obliquity true_obliquity apparent_longitude apparent_sidereal_time
            right_ascension declination equation_of_time)
    ],
    SunTimes => [qw(transit sunrise sunset)],
    Analytic => [qw(zenith azimuth)],
);
sub special_names { my @names = sort keys %special; return @names }
my $root = File::Spec->rel2abs(__FILE__);
$root = dirname($root) for 1 .. 6;

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return qw(ricemath_solar_capi.dll libricemath_solar_capi.dll) if $os eq 'MSWin32';
    return 'libricemath_solar_capi.dylib'                         if $os eq 'darwin';
    return 'libricemath_solar_capi.so';
}

sub search_directories {
    my ($os) = @_;
    $os //= $^O;
    my $separator = $os eq 'MSWin32' ? q{;}     : q{:};
    my @variables = $os eq 'MSWin32' ? qw(PATH) : qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    my @directories
        = grep {length} map { split /\Q$separator\E/xms, $ENV{$_} // q{} } @variables;
    push @directories, qw(/usr/local/lib /usr/lib /opt/homebrew/lib) if $os ne 'MSWin32';
    return @directories;
}

sub first_file {
    my ( $directories, $names ) = @_;
    for my $directory ( @{$directories} ) {
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $directory, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub alien_library {
    my @paths = eval {
        require Alien::RiceMath;
        Alien::RiceMath->dynamic_libs;
    };
    for my $path (@paths) {
        return $path if defined $path && -f $path;
    }
    return;
}

sub checklib_library {
    my $path = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => 'ricemath_solar_capi' );
    };
    return defined $path && -f $path ? $path : undef;
}

sub find_library {
    my ($os) = @_;
    $os //= $^O;
    my @names    = library_names($os);
    my $override = $ENV{RICEMATH_SOLAR_LIB};
    if ( defined $override && length $override ) {
        return $override if -f $override;
        return Math::RiceMath::Solar::Error::LibraryNotFound->throw(
            {   message =>
                    "Cannot find RiceMath library: RICEMATH_SOLAR_LIB=$override does not exist; "
                    . 'expected '
                    . join( q{ or }, @names ) . '; '
                    . 'get a prebuilt archive from https://github.com/ricemath/ricemath-solar/releases'
            }
        );
    }
    my $found = alien_library();
    return $found if defined $found;
    my @share = map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-Solar' ) }
        grep { !ref } @INC;
    $found = first_file( \@share, \@names );
    return $found if defined $found;
    $found = checklib_library() // first_file( [ search_directories($os) ], \@names );
    return $found if defined $found;
    $found = first_file( [ File::Spec->catdir( $root, 'target', 'release' ) ], \@names );
    return $found if defined $found;
    my $message
        = 'Cannot find RiceMath library '
        . join( q{ or }, @names )
        . '. Set RICEMATH_SOLAR_LIB to the full path, or get a prebuilt archive from '
        . 'https://github.com/ricemath/ricemath-solar/releases';
    return Math::RiceMath::Solar::Error::LibraryNotFound->throw( { message => $message } );
}

sub library { return find_library() }

sub platypus {
    $ffi //= FFI::Platypus->new( api => 2, lib => library() );
    return $ffi;
}

# C types for one argument kind, and how to turn the Perl value into C values.
sub argument_types {
    my ( $kind, $type ) = @_;
    my %types = (
        T      => [$type],
        int32  => ['sint32'],
        uint32 => ['uint32'],
        Fixed6 => ["$type\[6]"],
        Array  => [ "$type\[]", 'uint32' ],
    );
    return @{ $types{$kind} // ["record($prefix$kind)*"] };
}

sub argument_values {
    my ( $kind, $value ) = @_;
    if ( $kind eq 'Array' || $kind eq 'Fixed6' ) {
        croak "Expected an array reference for $kind" if ref $value ne 'ARRAY';
        return $kind eq 'Array' ? ( $value, scalar @{$value} ) : ($value);
    }
    return $value                               if $kind =~ /\A(?:T|int32|uint32)\z/xms;
    croak "Expected a hash reference for $kind" if ref $value ne 'HASH';
    return "$prefix$kind"->new( %{$value} );
}

sub binding_special {
    my ( $name,  $single ) = @_;
    my ( $kinds, $class )  = @{ $special{$name} };
    my $type   = $single ? 'float'                                     : 'double';
    my $layout = $class  ? "$prefix$class" . ( $single ? 'F32' : q{} ) : q{};
    my $out    = $layout ? "record($layout)*"                          : "$type*";
    my @types  = map { argument_types( $_, $type ) } @{$kinds};
    my $function
        = platypus()
        ->function( "rm_solar_$name"
            . ( $single ? '_f32' : q{} ) => [ @types, $out, "record(${prefix}Detail)*" ] =>
            'sint32' );
    return sub {
        croak 'Expected ' . scalar( @{$kinds} ) . ' arguments' if @_ != @{$kinds};
        my $detail = "${prefix}Detail"->new;
        my $result = $layout ? $layout->new : 0;
        my @c_args = map { argument_values( $kinds->[$_], $_[$_] ) } 0 .. $#{$kinds};
        my $status = $function->call( @c_args, $layout ? $result : \$result, $detail );
        Math::RiceMath::Solar::Error->from_detail( $status, $detail )->throw if $status;
        return $result                                                       if !$layout;
        return { map { $_ => $result->$_() } @{ $fields{$class} } };
    };
}

sub binding {
    my ( $c_name, $names, $single ) = @_;
    platypus();
    my $type = $single ? 'float' : 'double';
    my $class
        = $c_name =~ /tracker_surface/xms                                           ? 'Surface'
        : $c_name =~ /(?:ineichen_perez|erbs|boland|orgill_hollands)(?:_f32)?\z/xms ? 'Components'
        :                                                                             q{};
    my $record_class = $class ? __PACKAGE__ . "::$class" . ( $single ? 'F32' : q{} ) : q{};
    my @types        = map { $_ eq 'backtrack' ? 'sint32' : $type } @{$names};
    my $out_type     = $record_class ? "record($record_class)*" : "$type*";
    my $function
        = $ffi->function(
        $c_name => [ @types, $out_type, 'record(Math::RiceMath::Solar::FFI::Detail)*' ] =>
            'sint32' );
    return sub {
        croak "Expected " . scalar( @{$names} ) . " arguments" if @_ != @{$names};
        my $detail = Math::RiceMath::Solar::FFI::Detail->new;
        my $out    = $record_class ? $record_class->new : 0;
        my $status = $function->call( @_, $record_class ? $out : \$out, $detail );
        Math::RiceMath::Solar::Error->from_detail( $status, $detail )->throw if $status;
        return $out                                                          if !$record_class;
        my @fields = $class eq 'Surface' ? qw(surface_tilt surface_azimuth) : qw(ghi dni dhi);
        return { map { $_ => $out->$_() } @fields };
    };
}
1;
__END__

=head1 NAME

Math::RiceMath::Solar::FFI - Internal C library loader and ABI records

=cut
