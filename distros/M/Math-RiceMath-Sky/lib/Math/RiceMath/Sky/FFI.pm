package Math::RiceMath::Sky::FFI;

use strict;
use warnings;

use Exporter 'import';
use File::Basename ();
use File::Spec     ();
use Math::RiceMath::Sky::Error;

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(ffi library_path library_names find_library record_class fields_of);

my $DOUBLE = 'double';
my %LAYOUT = (
    Equatorial           => [ $DOUBLE => 'right_ascension', $DOUBLE => 'declination' ],
    Horizontal           => [ $DOUBLE => 'azimuth',         $DOUBLE => 'altitude' ],
    Nutation             => [ $DOUBLE => 'longitude',       $DOUBLE => 'obliquity' ],
    Observer             => [ $DOUBLE => 'rho_sin',         $DOUBLE => 'rho_cos' ],
    Ecliptic             => [ $DOUBLE => 'longitude',       $DOUBLE => 'latitude' ],
    HourAngleDeclination => [ $DOUBLE => 'hour_angle',      $DOUBLE => 'declination' ],
    Galactic             => [ $DOUBLE => 'longitude',       $DOUBLE => 'latitude' ],
    DayEvents            => [
        $DOUBLE => 'rise',
        $DOUBLE => 'transit',
        $DOUBLE => 'set',
        sint32  => 'has_rise',
        sint32  => 'has_transit',
        sint32  => 'has_set',
    ],
    CalendarDate => [ sint32 => 'year', uint32 => 'month', $DOUBLE => 'day' ],
    SunPosition  => [
        map { ( $DOUBLE => $_ ) }
            qw(true_longitude apparent_longitude distance right_ascension declination)
    ],
    MoonPosition => [
        map { ( $DOUBLE => $_ ) }
            qw(longitude latitude distance parallax apparent_longitude right_ascension declination)
    ],
    MoonIllumination =>
        [ map { ( $DOUBLE => $_ ) } qw(elongation phase_angle illuminated_fraction) ],
    MoonQuarter  => [ sint32  => 'quarter',   $DOUBLE => 'jd_tt' ],
    MonthDay     => [ uint32  => 'month',     uint32  => 'day' ],
    ShadowRadii  => [ $DOUBLE => 'umbra',     $DOUBLE => 'penumbra' ],
    MoonApsis    => [ sint32  => 'perigee',   $DOUBLE => 'jd_tt', $DOUBLE => 'distance' ],
    MoonNode     => [ sint32  => 'ascending', $DOUBLE => 'jd_tt' ],
    LunarEclipse => [
        sint32 => 'kind',
        map { ( $DOUBLE => $_ ) } qw(jd_tt separation umbral_magnitude penumbral_magnitude)
    ],
    SolarEclipse => [ sint32 => 'kind', $DOUBLE => 'jd_tt', $DOUBLE => 'axis_distance' ],
    Detail       => [
        sint32        => 'code',
        uint32        => 'set',
        uint64        => 'expected',
        uint64        => 'found',
        uint64        => 'index',
        $DOUBLE       => 'expected_value',
        $DOUBLE       => 'found_value',
        'string(32)'  => 'field',
        'string(128)' => 'reason',
    ],
);

sub record_class { return "Math::RiceMath::Sky::Rec::$_[0]" }

sub fields_of {
    my ($name) = @_;
    my @pairs = @{ $LAYOUT{$name} };
    return map { $pairs[ 2 * $_ + 1 ] } 0 .. $#pairs / 2;
}

my $RELEASES = 'https://github.com/ricemath/ricemath-sky/releases';

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return qw(ricemath_sky_capi.dll libricemath_sky_capi.dll) if $os eq 'MSWin32';
    return 'libricemath_sky_capi.dylib'                       if $os eq 'darwin';
    return 'libricemath_sky_capi.so';
}

sub _first_file {
    my ( $dirs, $names ) = @_;
    for my $dir ( @{$dirs} ) {
        next if !defined $dir || !length $dir;
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub _from_alien {
    my @files = eval {
        require Alien::RiceMath;
        Alien::RiceMath->dynamic_libs;
    };
    my ($found) = grep { defined && -f } @files;
    return $found;
}

sub _from_check_lib {
    my $found = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => 'ricemath_sky_capi' );
    };
    return $found && -f $found ? $found : undef;
}

sub _system_dirs {
    my ($os) = @_;
    my $sep  = $os eq 'MSWin32' ? q{;} : q{:};
    my @dirs = map { split /\Q$sep\E/msx, $ENV{$_} // q{} } qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    push @dirs, split /\Q$sep\E/msx, $ENV{PATH} // q{} if $os eq 'MSWin32';
    return ( @dirs, qw(/usr/local/lib /usr/lib /opt/homebrew/lib) );
}

sub find_library {
    my ($os) = @_;
    $os //= $^O;
    my @names = library_names($os);
    my $env   = $ENV{RICEMATH_SKY_LIB};
    return -f $env ? $env : undef if defined $env && length $env;
    my @share = map { File::Spec->catdir( $_, qw(auto share dist Math-RiceMath-Sky) ) } @INC;
    my $here  = File::Basename::dirname( File::Spec->rel2abs(__FILE__) );
    my $root  = File::Spec->catdir( $here, ( File::Spec->updir ) x 5 );
    return _from_alien() // _first_file( \@share, \@names ) // _from_check_lib()
        // _first_file( [ _system_dirs($os) ],                                \@names )
        // _first_file( [ File::Spec->catdir( $root, 'target', 'release' ) ], \@names );
}

sub library_path {
    my $found = find_library();
    return $found if defined $found;
    my $env = $ENV{RICEMATH_SKY_LIB};
    my $why
        = defined $env && length $env
        ? "RICEMATH_SKY_LIB points to a missing file: $env"
        : 'RICEMATH_SKY_LIB is not set';
    Math::RiceMath::Sky::Error::LibraryNotFound->throw(
        kind_name => 'library_not_found',
        reason    => "$why; library file "
            . join( ' or ', library_names() )
            . " not found; get a prebuilt archive at $RELEASES",
    );
    return;
}

my $FFI;

sub ffi {
    return $FFI if $FFI;
    require FFI::Platypus;
    FFI::Platypus->VERSION('2.00');
    my $ffi = FFI::Platypus->new( api => 2, lib => [ library_path() ] );
    for my $name ( sort keys %LAYOUT ) {
        my $class = record_class($name);
        require FFI::Platypus::Record;

        # Both package and layout come only from the fixed internal table.
        my $definition
            = "package $class; FFI::Platypus::Record::record_layout_1(\@{\$LAYOUT{'$name'}}); 1;";
        my $ok = eval $definition;    ## no critic (BuiltinFunctions::ProhibitStringyEval) -- fixed internal record layout
        die $@ if !$ok;               ## no critic (ErrorHandling::RequireCarping) -- preserve definition error
        $ffi->type( 'record(' . record_class($name) . ')' => "rec_$name" );
    }
    $ffi->type( '(opaque,double,opaque)->int' => 'body_fn' );
    $FFI = $ffi;
    return $FFI;
}

1;

__END__

=head1 NAME

Math::RiceMath::Sky::FFI - internal FFI::Platypus plumbing

=head1 DESCRIPTION

Internal. It finds the C library, defines the record classes of the result
structs and of the error detail, and gives the shared FFI::Platypus object.
FFI::Platypus loads on the first call of C<ffi>.

=head1 FUNCTIONS

=head2 library_names

The library file names for a platform name (default C<$^O>). Windows gives
C<ricemath_sky_capi.dll> and C<libricemath_sky_capi.dll>. macOS gives
C<libricemath_sky_capi.dylib>. Other systems give C<libricemath_sky_capi.so>.

=head2 find_library

The first library file found, or undef. The order is: C<RICEMATH_SKY_LIB>
(alone, when set), optional C<Alien::RiceMath>, the share directory
F<auto/share/dist/Math-RiceMath-Sky> in C<@INC>, optional C<FFI::CheckLib>,
the library path variables and standard directories, and last
F<target/release> under the repository root.

=head2 library_path

The result of C<find_library>. It throws
C<Math::RiceMath::Sky::Error::LibraryNotFound> when there is none. The message
names C<RICEMATH_SKY_LIB>, the file name and the release page
L<https://github.com/ricemath/ricemath-sky/releases>.

=head2 ffi

The shared FFI::Platypus object (C<< api => 2 >>) with the record types.

=head2 record_class

The record class of a layout name.

=head2 fields_of

The field names of a layout, in order.

=cut
