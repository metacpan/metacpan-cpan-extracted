package Math::RiceMath::Sampling::Library;

use 5.020;
use strict;
use warnings;

use File::Basename                  qw(dirname);
use File::Spec                      ();
use Math::RiceMath::Sampling::Error ();

our $VERSION = 'v0.1.2';

my $RELEASES = 'https://github.com/ricemath/ricemath-sampling/releases';

sub file_names {
    my ($os) = @_;
    $os //= $^O;
    return qw(ricemath_sampling_capi.dll libricemath_sampling_capi.dll) if $os eq 'MSWin32';
    return qw(libricemath_sampling_capi.dylib)                          if $os eq 'darwin';
    return qw(libricemath_sampling_capi.so);
}

sub _split_path {
    my ( $text, $os ) = @_;
    return () if !defined $text || !length $text;
    my $separator = $os eq 'MSWin32' ? qr/;/msx : qr/:/msx;
    return grep {length} split $separator, $text;
}

sub _first_in {
    my ( $directories, $names ) = @_;
    for my $directory ( @{$directories} ) {
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $directory, $name );
            return $path if -f $path;
        }
    }
    return;
}

# Find the C library: returns a path, or throws LibraryNotFound.
sub find {
    my $os    = $^O;
    my @names = file_names($os);

    my $explicit = $ENV{RICEMATH_SAMPLING_LIB};
    if ( defined $explicit && length $explicit ) {
        return $explicit if -f $explicit;
        Math::RiceMath::Sampling::Error::LibraryNotFound->throw(
            reason => "library not found: RICEMATH_SAMPLING_LIB=$explicit does not exist."
                . " Download a prebuilt archive from $RELEASES" );
    }
    my $path = eval {
        require Alien::RiceMath;
        ( grep {-f} Alien::RiceMath->dynamic_libs )[0];
    };
    return $path if defined $path;

    my @share = map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-Sampling' ) }
        grep { !ref } @INC;
    $path = _first_in( \@share, \@names );
    return $path if defined $path;

    $path
        = eval { require FFI::CheckLib; FFI::CheckLib::find_lib( lib => 'ricemath_sampling_capi' ) };
    return $path if defined $path;
    my @dirs = (
        _split_path( $ENV{LD_LIBRARY_PATH},   $os ),
        _split_path( $ENV{DYLD_LIBRARY_PATH}, $os ),
        ( $os eq 'MSWin32' ? _split_path( $ENV{PATH}, $os ) : () ),
        qw(/usr/local/lib /usr/lib /opt/homebrew/lib),
    );
    $path = _first_in( \@dirs, \@names );
    return $path if defined $path;

    my $repo
        = File::Spec->catdir( dirname(__FILE__), ( File::Spec->updir ) x 5, 'target', 'release' );
    $path = _first_in( [$repo], \@names );
    return $path if defined $path;
    Math::RiceMath::Sampling::Error::LibraryNotFound->throw(
        reason => "library not found: set RICEMATH_SAMPLING_LIB to $names[0]."
            . " Download a prebuilt archive from $RELEASES" );
    return;
}

1;

__END__

=head1 NAME

Math::RiceMath::Sampling::Library - Internal: finds the C library of Math::RiceMath::Sampling

=head1 DESCRIPTION

The search order is: C<RICEMATH_SAMPLING_LIB>, C<Alien::RiceMath>, the share directory,
C<FFI::CheckLib> and the system directories, then C<target/release>.
Prebuilt archives are at L<https://github.com/ricemath/ricemath-sampling/releases>.

=cut
