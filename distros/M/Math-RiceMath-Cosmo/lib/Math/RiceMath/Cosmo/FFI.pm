package Math::RiceMath::Cosmo::FFI;

use strict;
use warnings;
use FFI::Platypus 2.00;
use File::Basename               qw(dirname);
use File::Spec                   ();
use Math::RiceMath::Cosmo::Error ();

package Math::RiceMath::Cosmo::FFI::Params;    ## no critic (Modules::ProhibitMultiplePackages) -- ABI records stay with the loader.
use FFI::Platypus::Record;
record_layout_1(
    ( map { ( double => $_ ) } qw(h0 om0 ode0 t_cmb0 n_eff w0 wa) ),
    ( map { ( sint32 => $_ ) } qw(kind dark_energy) )
);

package Math::RiceMath::Cosmo::FFI::Params32;    ## no critic (Modules::ProhibitMultiplePackages) -- ABI records stay with the loader.
use FFI::Platypus::Record;
record_layout_1(
    ( map { ( float  => $_ ) } qw(h0 om0 ode0 t_cmb0 n_eff w0 wa) ),
    ( map { ( sint32 => $_ ) } qw(kind dark_energy) )
);

package Math::RiceMath::Cosmo::FFI::Values;      ## no critic (Modules::ProhibitMultiplePackages) -- ABI records stay with the loader.
use FFI::Platypus::Record;
record_layout_1( ( map { ( double => $_ ) } qw(h0 om0 ode0 ogamma0 onu0 or0 ok0) ),
    sint32 => 'flat' );

package Math::RiceMath::Cosmo::FFI::Values32;    ## no critic (Modules::ProhibitMultiplePackages) -- ABI records stay with the loader.
use FFI::Platypus::Record;
record_layout_1( ( map { ( float => $_ ) } qw(h0 om0 ode0 ogamma0 onu0 or0 ok0) ),
    sint32 => 'flat' );

package Math::RiceMath::Cosmo::FFI::Detail;      ## no critic (Modules::ProhibitMultiplePackages) -- ABI records stay with the loader.
use FFI::Platypus::Record;
record_layout_1(
    sint32 => 'code',
    uint32 => 'set',
    ( map { ( uint64 => $_ ) } qw(expected found index) ),
    double        => 'expected_value',
    double        => 'found_value',
    'string(32)'  => 'field',
    'string(128)' => 'reason'
);

package Math::RiceMath::Cosmo::FFI;              ## no critic (Modules::ProhibitMultiplePackages) -- Restore loader namespace.

my $ffi;
my $root = File::Spec->rel2abs( File::Spec->catdir( dirname(__FILE__), ('..') x 5 ) );

my $releases = 'https://github.com/ricemath/ricemath-cosmo/releases';

# File names of the C library for one operating system name.
sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return ( 'ricemath_cosmo_capi.dll', 'libricemath_cosmo_capi.dll' ) if $os eq 'MSWin32';
    return ('libricemath_cosmo_capi.dylib')                            if $os eq 'darwin';
    return ('libricemath_cosmo_capi.so');
}

# Directories named by path-list variables of the environment.
sub _env_dirs {
    my ( $os, @names ) = @_;
    my $sep = $os eq 'MSWin32' ? q{;} : q{:};
    return grep {length} map { split /\Q$sep\E/x, $ENV{$_} // q{} } @names;
}

# The first existing file of the names in a list of directories.
sub _scan {
    my ( $dirs, $names ) = @_;
    for my $dir ( @{$dirs} ) {
        for my $name ( @{$names} ) {
            my $file = File::Spec->catfile( $dir, $name );
            return $file if -f $file;
        }
    }
    return;
}

# Optional Alien::RiceMath: use its dynamic library when it is installed.
sub _alien_path {
    my $found = eval {
        require Alien::RiceMath;
        ( Alien::RiceMath->dynamic_libs )[0];
    };
    return $found && -f $found ? $found : undef;
}

# Optional FFI::CheckLib: ask it when it is installed.
sub _checklib_path {
    my $found = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => 'ricemath_cosmo_capi' );
    };
    return $found && -f $found ? $found : undef;
}

sub _system_dirs {
    my ($os) = @_;
    my @dirs = _env_dirs( $os, 'LD_LIBRARY_PATH', 'DYLD_LIBRARY_PATH' );
    push @dirs, _env_dirs( $os, 'PATH' ) if $os eq 'MSWin32';
    return ( @dirs, '/usr/local/lib', '/usr/lib', '/opt/homebrew/lib' );
}

# Find the C library in a fixed order; return the path or undef.
sub find_library {
    my ($os) = @_;
    $os //= $^O;
    my @names = library_names($os);
    my $file  = _alien_path();
    return $file if defined $file;
    my @share = map { File::Spec->catdir( $_, qw(auto share dist Math-RiceMath-Cosmo) ) } @INC;
    $file = _scan( \@share, \@names );
    return $file if defined $file;
    $file = _checklib_path();
    return $file if defined $file;
    $file = _scan( [ _system_dirs($os) ], \@names );
    return $file if defined $file;
    return _scan( [ File::Spec->catdir( $root, 'target', 'release' ) ], \@names );
}

# The path of the C library, or a LibraryNotFound error.
sub library_path {
    my @names = library_names();
    my $given = $ENV{RICEMATH_COSMO_LIB};
    if ( defined $given && length $given ) {
        return $given if -f $given;
        Math::RiceMath::Cosmo::Error::LibraryNotFound->throw(
            {   message => "C library not found: RICEMATH_COSMO_LIB names a missing file ($given);"
                    . " prebuilt archives are at $releases"
            }
        );
    }
    my $found = find_library();
    return $found if defined $found;
    my $text
        = 'C library not found: set RICEMATH_COSMO_LIB to the path of '
        . join( ' or ', @names )
        . "; prebuilt archives are at $releases";
    return Math::RiceMath::Cosmo::Error::LibraryNotFound->throw( { message => $text } );
}

sub library {
    return $ffi if $ffi;
    my $path   = library_path();
    my $loaded = FFI::Platypus->new( api => 2 );
    $loaded->lib($path);
    $ffi = $loaded;
    return $ffi;
}

sub binding {
    my ( $name, $args, $single ) = @_;
    my $suffix = $single ? '32'    : q{};
    my $number = $single ? 'float' : 'double';
    my $params = __PACKAGE__ . '::Params' . $suffix;
    my $values = __PACKAGE__ . '::Values' . $suffix;
    my $detail = __PACKAGE__ . '::Detail';
    my $model  = $name =~ /_model(?:_f32)?$/x;
    my $output = $model ? "record($values)*" : "$number*";
    my $fn
        = library()
        ->function( $name,
        [ "record($params)*", ( map {$number} @{$args} ), $output, "record($detail)*" ], 'sint32' );
    return sub {
        my ( $c, @input ) = @_;
        my $p    = $params->new( %{$c} );
        my $d    = $detail->new;
        my $out  = $model ? $values->new : 0;
        my $code = $fn->call( $p, @input, $model ? $out : \$out, $d );
        Math::RiceMath::Cosmo::Error->from_detail($d)->throw if $code;
        return $model ? { map { $_ => $out->$_ } qw(h0 om0 ode0 ogamma0 onu0 or0 ok0 flat) } : $out;
    };
}

1;

__END__

=head1 NAME

Math::RiceMath::Cosmo::FFI - Internal FFI loader and C records

=cut
