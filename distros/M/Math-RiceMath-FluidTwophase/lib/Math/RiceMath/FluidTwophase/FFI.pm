package Math::RiceMath::FluidTwophase::FFI;
use strict;
use warnings;

use File::Basename qw(dirname);
use File::Spec;
use Math::RiceMath::FluidTwophase::Error;

my $records_ready;

# FFI::Platypus is loaded when the library is first used, so the file compiles without it.
sub _define_records {
    return if $records_ready;
    require FFI::Platypus;
    FFI::Platypus->VERSION('2.00');
    require FFI::Platypus::Record;
    my @phase = qw(rho_liquid rho_gas mu_liquid mu_gas);
    my @detail;
    push @detail, 'sint32',     'code',           'uint32',      'set';
    push @detail, 'uint64',     'expected',       'uint64',      'found', 'uint64', 'index';
    push @detail, 'double',     'expected_value', 'double',      'found_value';
    push @detail, 'string(32)', 'field',          'string(128)', 'reason';
    {

        package Math::RiceMath::FluidTwophase::FFI::Phases;    ## no critic (Modules::ProhibitMultiplePackages) -- Record layout binds to the calling package.
        FFI::Platypus::Record::record_layout_1( map { ( 'double', $_ ) } @phase );
    }
    {

        package Math::RiceMath::FluidTwophase::FFI::PhasesF32;    ## no critic (Modules::ProhibitMultiplePackages) -- Record layout binds to the calling package.
        FFI::Platypus::Record::record_layout_1( map { ( 'float', $_ ) } @phase );
    }
    {

        package Math::RiceMath::FluidTwophase::FFI::Detail;       ## no critic (Modules::ProhibitMultiplePackages) -- Record layout binds to the calling package.
        FFI::Platypus::Record::record_layout_1(@detail);
    }
    $records_ready = 1;
    return;
}

sub library_names {
    my ($platform) = @_;
    return qw(ricemath_fluid_twophase_capi.dll libricemath_fluid_twophase_capi.dll)
        if $platform eq 'MSWin32';
    return ('libricemath_fluid_twophase_capi.dylib') if $platform eq 'darwin';
    return ('libricemath_fluid_twophase_capi.so');
}

sub _first_library {
    my ( $directories, $names ) = @_;
    for my $directory ( @{$directories} ) {
        next if ref $directory || !defined $directory || !length $directory;
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $directory, $name );
            return File::Spec->rel2abs($path) if -f $path;
        }
    }
    return;
}

sub alien_library {
    my $path;
    my $available = eval {
        require Alien::RiceMath;
        my @libraries = Alien::RiceMath->dynamic_libs;
        ($path) = grep { defined && !ref && -f } @libraries;
        1;
    };
    return $path if $available && defined $path;
    return;
}

sub checklib_library {
    my $path;
    my $available = eval {
        require FFI::CheckLib;
        $path = FFI::CheckLib::find_lib( lib => 'ricemath_fluid_twophase_capi' );
        1;
    };
    return $path if $available && defined $path && -f $path;
    return;
}

sub find_library {
    my ( $platform, $root ) = @_;
    $platform //= $^O;
    if ( !defined $root ) {
        $root = File::Spec->rel2abs( dirname(__FILE__) );
        $root = dirname($root) for 1 .. 5;
    }
    my @names   = library_names($platform);
    my $default = File::Spec->catfile( $root, 'target', 'release', $names[0] );

    # The old spelling remains supported for existing applications.
    for my $variable (qw(RICEMATH_FLUIDTWOPHASE_LIB RICEMATH_FLUID_TWOPHASE_LIB)) {
        my $override = $ENV{$variable};
        next                                  if !defined $override || !length $override;
        return File::Spec->rel2abs($override) if -f $override;
        Math::RiceMath::FluidTwophase::Error::LibraryNotFound->throw(
            message => "Library not found: $variable=$override; repository default=$default; "
                . 'get prebuilt archives at https://github.com/ricemath/ricemath-fluid-twophase/releases'
        );
    }
    my $path = alien_library();
    return $path if defined $path;
    my @shares
        = map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-FluidTwophase' ) }
        grep { !ref } @INC;
    $path = _first_library( \@shares, \@names );
    return $path if defined $path;
    $path = checklib_library();
    return $path if defined $path;
    my @variables   = $platform eq 'MSWin32' ? ('PATH') : qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    my $separator   = $platform eq 'MSWin32' ? qr/;/x   : qr/:/x;
    my @directories = map { split $separator, $ENV{$_} // q{} } @variables;
    push @directories, qw(/usr/local/lib /usr/lib /opt/homebrew/lib);
    $path = _first_library( \@directories, \@names );
    return $path if defined $path;
    $path = _first_library( [ File::Spec->catdir( $root, 'target', 'release' ) ], \@names );
    return $path if defined $path;
    return Math::RiceMath::FluidTwophase::Error::LibraryNotFound->throw(
              message => 'Library not found: set RICEMATH_FLUIDTWOPHASE_LIB to '
            . join( ' or ', @names )
            . "; repository default=$default; "
            . 'get prebuilt archives at https://github.com/ricemath/ricemath-fluid-twophase/releases'
    );
}

sub load {
    my $path = find_library();
    _define_records();
    my $ffi = FFI::Platypus->new( api => 2 );
    $ffi->lib($path);
    return $ffi;
}

sub attach {
    my ( $ffi, $name, $c_name, $arguments, $small ) = @_;
    my $scalar      = $small ? 'float' : 'double';
    my $phase_class = __PACKAGE__ . ( $small ? '::PhasesF32' : '::Phases' );
    my @types       = map { /\Aphases/x ? "record($phase_class)*" : $scalar } @{$arguments};
    $ffi->attach(
        [ $c_name => "Math::RiceMath::FluidTwophase::$name" ],
        [ @types, "$scalar*", 'record(Math::RiceMath::FluidTwophase::FFI::Detail)*' ],
        'sint32',
        sub {
            my ( $native, @values ) = @_;
            for my $i ( 0 .. $#{$arguments} ) {
                next if $arguments->[$i] !~ /\Aphases/x;
                $values[$i] = $phase_class->new( %{ $values[$i] } );
            }
            my $out    = 0;
            my $detail = Math::RiceMath::FluidTwophase::FFI::Detail->new;
            my $status = $native->( @values, \$out, $detail );
            Math::RiceMath::FluidTwophase::Error->from_detail($detail) if $status;
            return $out;
        }
    );
    return;
}
1;
__END__
=head1 NAME

Math::RiceMath::FluidTwophase::FFI - Internal Platypus loader and C records

=head1 DESCRIPTION

Loads RICEMATH_FLUIDTWOPHASE_LIB when set. The legacy spelling
RICEMATH_FLUID_TWOPHASE_LIB is also accepted. Then searches Alien::RiceMath,
installed share directories, FFI::CheckLib, system paths and target/release.
Supports Linux .so, macOS .dylib and Windows .dll libraries. Each call owns its phase and detail records.
The phase records follow the C header; the shared error detail is 208 bytes.

=cut
