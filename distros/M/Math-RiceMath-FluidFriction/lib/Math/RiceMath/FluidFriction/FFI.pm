package Math::RiceMath::FluidFriction::FFI;

use strict;
use warnings;

use File::Spec;
use Math::RiceMath::FluidFriction::Error;

our $VERSION = 'v0.1.2';

my $ERROR = 'Math::RiceMath::FluidFriction::Error';
my $PLATYPUS;

# Levels up to the repository root: FluidFriction, RiceMath, Math, lib, perl.
my $LEVELS_TO_ROOT = 5;

my $RELEASES = 'https://github.com/ricemath/ricemath-fluid-friction/releases';

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    if ( $os eq 'MSWin32' ) {
        return qw(ricemath_fluid_friction_capi.dll libricemath_fluid_friction_capi.dll);
    }
    if ( $os eq 'darwin' ) {
        return 'libricemath_fluid_friction_capi.dylib';
    }
    return 'libricemath_fluid_friction_capi.so';
}

sub _default_dir {
    my ( $volume, $dir ) = File::Spec->splitpath( File::Spec->rel2abs(__FILE__) );
    my $root = File::Spec->catdir( $dir, ( File::Spec->updir ) x $LEVELS_TO_ROOT );
    return File::Spec->catpath( $volume, File::Spec->catdir( $root, 'target', 'release' ), q{} );
}

sub _first_in {
    my ( $dirs, $names ) = @_;
    for my $dir ( @{$dirs} ) {
        next if !defined $dir || $dir eq q{};
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub _alien_dirs {
    my @dirs;
    if ( eval { require Alien::RiceMath; 1 } ) {
        push @dirs, eval { Alien::RiceMath->dist_dir } // ();
    }
    return grep { defined && $_ ne q{} } @dirs;
}

sub _checklib {
    if ( eval { require FFI::CheckLib; 1 } ) {
        my $found = eval { FFI::CheckLib::find_lib( lib => 'ricemath_fluid_friction_capi' ) };
        return $found if defined $found && -f $found;
    }
    return;
}

sub _search_dirs {
    my ($os) = @_;
    my $sep  = $os eq 'MSWin32' ? q{;} : q{:};
    my @vars = ( $ENV{LD_LIBRARY_PATH}, $ENV{DYLD_LIBRARY_PATH} );
    push @vars, $ENV{PATH} if $os eq 'MSWin32';
    my @dirs = map { split /\Q$sep\E/xms, $_ // q{} } @vars;
    return ( @dirs, qw(/usr/local/lib /usr/lib /opt/homebrew/lib) );
}

# Order: env, Alien, share dir, CheckLib and system dirs, repository fallback.
sub library_path {
    my %arg   = @_;
    my $os    = $arg{os} // $^O;
    my @names = library_names($os);
    my $env   = $ENV{RICEMATH_FLUID_FRICTION_LIB};
    my $class = "${ERROR}::LibraryNotFound";
    if ( defined $env && $env ne q{} ) {
        return $env if -f $env;
        return $class->throw(
            reason => "library not found: RICEMATH_FLUID_FRICTION_LIB=$env does not exist;"
                . " expected @names; download a prebuilt archive from $RELEASES" );
    }
    my $found = _first_in( [ _alien_dirs() ], \@names );
    $found //= _first_in(
        [ map { File::Spec->catdir( $_, qw(auto share dist Math-RiceMath-FluidFriction) ) } @INC ],
        \@names
    );
    $found //= _checklib();
    $found //= _first_in( [ _search_dirs($os) ], \@names );
    $found //= _first_in( [ _default_dir() ],    \@names );
    return $found if defined $found;
    return $class->throw( reason => 'library not found: set RICEMATH_FLUID_FRICTION_LIB to the path'
            . " of @names or download a prebuilt archive from $RELEASES" );
}

sub platypus {
    if ( !$PLATYPUS ) {
        require FFI::Platypus;
        FFI::Platypus->VERSION(2.00);
        $PLATYPUS = FFI::Platypus->new( api => 2, lib => [ library_path() ] );
    }
    return $PLATYPUS;
}

# Binds rm_friction_<name>; the value type is double or float.
sub value_function {
    my ( $c_name, $names, $type ) = @_;
    my @args = ( ( map { $_ eq 'method' ? 'sint32' : $type } @{$names} ), "${type}*" );
    return platypus()->function( "rm_friction_$c_name" => \@args => 'sint32' );
}

sub throw_status {
    my ($status) = @_;
    my $p        = platypus();
    my $kind     = $p->function( rm_friction_status_kind => ['sint32'] => 'sint32' )->call($status);
    my $position
        = $p->function( rm_friction_status_input => ['sint32'] => 'sint32' )->call($status);
    my $name  = $p->function( rm_friction_status_name => ['sint32'] => 'string' )->call($status);
    my $class = $ERROR->class_for($name);
    return $class->throw(
        status    => $status,
        kind      => $kind,
        kind_name => $name,
        position  => $position,
    );
}

1;

__END__

=head1 NAME

Math::RiceMath::FluidFriction::FFI - internal loader of the C library

=head1 DESCRIPTION

Internal. Finds the C library, makes the L<FFI::Platypus> object and binds
the functions. The path is C<RICEMATH_FLUID_FRICTION_LIB>, else an installed
C<Alien::RiceMath>, else the share directory, else C<FFI::CheckLib> and the
system library directories, else C<target/release/> under the repository
root. The file is a C<.so>, C<.dylib> or C<.dll> file, by platform. When
none exists, it throws
C<Math::RiceMath::FluidFriction::Error::LibraryNotFound>. The C library has
no record types: a value function returns a status and writes one number.
The subs are C<library_path>, C<platypus>, C<value_function> and C<throw_status>.

=cut
