package main;
use 5.020;
use strict;
use warnings;
use File::Path qw(make_path);
use Test2::V0;
use Carp                      qw(croak);
use File::Temp                qw(tempdir);
use Math::RiceMath::Acoustics ();

my $ffi = 'Math::RiceMath::Acoustics::FFI';

# Given a platform name, when file names are listed, then they match the platform.
is( [ $ffi->can('library_names')->('MSWin32') ],
    [qw(ricemath_acoustics_capi.dll libricemath_acoustics_capi.dll)],
    'MSWin32 names'
);
is( [ $ffi->can('library_names')->('darwin') ],
    ['libricemath_acoustics_capi.dylib'],
    'darwin name'
);
is( [ $ffi->can('library_names')->('linux') ], ['libricemath_acoustics_capi.so'], 'linux name' );

# Given a missing override path, when the library is sought, then the message names the variable.
{
    local $ENV{RICEMATH_ACOUSTICS_LIB} = '/nonexistent/ricemath/lib.so';
    my $error = dies { $ffi->can('find_library')->() };
    isa_ok( $error, ['Math::RiceMath::Acoustics::Error::LibraryNotFound'] );
    like( "$error", qr/RICEMATH_ACOUSTICS_LIB/xms, 'message names the variable' );
    like(
        "$error",
        qr{https://github[.]com/ricemath/ricemath-acoustics/releases}xms,
        'message names the release URL'
    );
}

# Given an existing override file, when the library is sought, then that file wins.
{
    my $dir  = tempdir( CLEANUP => 1 );
    my $file = "$dir/libx.so";
    open my $handle, '>', $file or croak "Cannot write $file: $!";
    close $handle or croak "Cannot close $file: $!";
    local $ENV{RICEMATH_ACOUSTICS_LIB} = $file;
    is( $ffi->can('find_library')->()->{path}, $file, 'override file is used' );
}

# Given several discovery routes, when searched, then the first existing file wins.
{
    my $dir     = tempdir( CLEANUP => 1 );
    my @names   = $ffi->can('library_names')->();
    my $share   = "$dir/inc/auto/share/dist/Math-RiceMath-Acoustics";
    my $system  = "$dir/system";
    my $release = "$dir/target/release";
    make_path( $share, $system, $release );
    my @paths = map {"$_/$names[0]"} ( $share, $system, $release );
    for my $path (@paths) {
        open my $handle, '>', $path or croak "Cannot write $path: $!";
        close $handle or croak "Cannot close $path: $!";
    }
    local $ENV{RICEMATH_ACOUSTICS_LIB} = q{};
    local $ENV{LD_LIBRARY_PATH}        = $system;
    local $ENV{DYLD_LIBRARY_PATH}      = q{};
    local @INC                         = ( "$dir/inc", @INC );
    my $optional = mock $ffi =>
        ( override => [ alien_library => sub { return; }, checklib_library => sub { return; } ] );
    is( $ffi->can('find_library')->( undef, $dir )->{path},
        $paths[0], 'share before system and repo' );
    unlink $paths[0] or croak "Cannot unlink share library: $!";
    is( $ffi->can('find_library')->( undef, $dir )->{path},
        $paths[1], 'environment path before repo' );
    my $directories = mock $ffi => ( override => [ search_directories => sub { return; } ] );
    is( $ffi->can('find_library')->( undef, $dir )->{path}, $paths[2], 'repo fallback' );
    unlink $paths[2] or croak "Cannot unlink repo library: $!";
    my $missing = $ffi->can('find_library')->( undef, $dir );
    like( $missing->{message}, qr/\Q$names[0]\E/xms, 'missing message names platform library' );
}

# Given a native library, when core functions run, then results are right.
my $lib = $ffi->can('find_library')->()->{path};
if ( defined $lib && -f $lib ) {
    my $speed = Math::RiceMath::Acoustics::speed_of_sound_air(293.15);
    ok( $speed > 343 && $speed < 344, 'speed of sound near 343.2 m/s' );
    is( Math::RiceMath::Acoustics::db_from_power_ratio(100.0), 20.0, '100x power is 20 dB' );
    ok( Math::RiceMath::Acoustics::wavelength( 343.0, 1000.0 ) > 0.3, 'wavelength is positive' );
}
else {
    diag('No native library found: live FFI calls skipped');
}
done_testing;
1;
