package Math::RiceMath::Steam::FFI;

use strict;
use warnings;
use File::Basename qw(dirname);
use File::Spec     ();
use Math::RiceMath::Steam::Error;

our @FIELDS = qw(p t rho v u h s cp cv w);

my $loaded;

# FFI::Platypus is loaded on the first call of load(), not at compile time.
sub _layout {
    my ( $class, @spec ) = @_;
    require FFI::Platypus::Record;
    ## no critic (BuiltinFunctions::ProhibitStringyEval) -- Platypus declares a record layout in the calling package.
    my $ok = eval "package $class; FFI::Platypus::Record->import; record_layout_1(\@spec); 1";
    if ( !$ok ) {
        die $@;    ## no critic (ErrorHandling::RequireCarping) -- Pass the Platypus error on.
    }
    return;
}

sub _records {
    _layout( 'Math::RiceMath::Steam::FFI::State',   map { ( double => $_ ) } @FIELDS );
    _layout( 'Math::RiceMath::Steam::FFI::State32', map { ( float  => $_ ) } @FIELDS );
    _layout(
        'Math::RiceMath::Steam::FFI::Detail',
        sint32        => 'code',
        uint32        => 'set',
        uint64        => 'expected',
        uint64        => 'found',
        uint64        => 'index',
        double        => 'expected_value',
        double        => 'found_value',
        'string(32)'  => 'field',
        'string(128)' => 'reason',
    );
    return;
}

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return ( 'ricemath_steam_capi.dll', 'libricemath_steam_capi.dll' ) if $os eq 'MSWin32';
    return ('libricemath_steam_capi.dylib')                            if $os eq 'darwin';
    return ('libricemath_steam_capi.so');
}

sub _first_in {
    my ( $names, @dirs ) = @_;
    for my $dir ( grep { defined && length } @dirs ) {
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub _alien {
    my $found;
    eval {
        require Alien::RiceMath;
        my @libs = Alien::RiceMath->dynamic_libs;
        $found = ( grep {-f} @libs )[0];
        1;
    } or return;
    return $found;
}

sub _checklib {
    my $found;
    eval {
        require FFI::CheckLib;
        $found = FFI::CheckLib::find_lib( lib => 'ricemath_steam_capi' );
        1;
    } or return;
    return $found;
}

sub _path_dirs {
    my ($os) = @_;
    my $sep  = $os eq 'MSWin32' ? ';' : ':';
    my @dirs = map { split /\Q$sep\E/xms, $_ // q{} } @ENV{qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH)};
    push @dirs, split /;/xms, $ENV{PATH} // q{} if $os eq 'MSWin32';
    push @dirs, qw(/usr/local/lib /usr/lib /opt/homebrew/lib);
    return @dirs;
}

sub find_library {
    my (%args) = @_;
    my $os     = $args{os} // $^O;
    my @names  = library_names($os);
    my $env    = $ENV{RICEMATH_STEAM_LIB};
    if ( defined $env && length $env ) {
        return $env if -f $env;
        Math::RiceMath::Steam::Error::LibraryNotFound->throw(
            message => "Library not found: RICEMATH_STEAM_LIB=$env does not exist" );
    }
    my $found = _alien();
    return $found if $found;
    my @share
        = map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-Steam' ) } @INC;
    $found = _first_in( \@names, @share );
    return $found if $found;
    $found = _checklib() // _first_in( \@names, _path_dirs($os) );
    return $found if $found;
    my $root = File::Spec->rel2abs( dirname(__FILE__) );
    $root  = dirname($root) for 1 .. 5;
    $found = _first_in( \@names, File::Spec->catdir( $root, 'target', 'release' ) );
    return $found if $found;
    Math::RiceMath::Steam::Error::LibraryNotFound->throw(
              message => 'Library not found: set RICEMATH_STEAM_LIB to '
            . $names[0]
            . '; prebuilt archives: https://github.com/ricemath/ricemath-steam/releases' );
    return;
}

sub load {
    return $loaded if $loaded;
    my $path = find_library();
    require FFI::Platypus;
    FFI::Platypus->VERSION('2.00');
    _records();
    my $ffi = FFI::Platypus->new( api => 2, lib => $path );
    $ffi->type( 'record(Math::RiceMath::Steam::FFI::Detail)*'  => 'detail' );
    $ffi->type( 'record(Math::RiceMath::Steam::FFI::State)*'   => 'state' );
    $ffi->type( 'record(Math::RiceMath::Steam::FFI::State32)*' => 'state32' );
    $loaded = $ffi;
    return $ffi;
}

1;

__END__

=head1 NAME

Math::RiceMath::Steam::FFI - Internal C library loader and ABI records

=head1 DESCRIPTION

Finds the C library in this order: C<RICEMATH_STEAM_LIB>, L<Alien::RiceMath> (optional),
the installed share directory, L<FFI::CheckLib> (optional) and system directories,
and the repository C<target/release> directory.
The file name is C<.so> on Linux, C<.dylib> on macOS and C<.dll> on Windows.
Records follow the C header.
L<FFI::Platypus> is loaded on the first call of C<load>.

=cut
