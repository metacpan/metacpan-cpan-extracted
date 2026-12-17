package main;
use 5.020;
use strict;
use warnings;
use autodie;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Test2::V0;
use version              ();
use Math::RiceMath::HtHx ();

# Given the release version, when parsed strictly, then it retains its CPAN form.
ok( version::is_strict($Math::RiceMath::HtHx::VERSION), 'strict version' );
is( $Math::RiceMath::HtHx::VERSION, 'v0.1.2', 'release version' );

# Given each platform, when filenames are requested, then native suffixes are used.
for my $case (
    [ 'linux',   ['libricemath_ht_hx_capi.so'] ],
    [ 'darwin',  ['libricemath_ht_hx_capi.dylib'] ],
    [ 'MSWin32', [ 'ricemath_ht_hx_capi.dll', 'libricemath_ht_hx_capi.dll' ] ],
    )
{
    is( [ Math::RiceMath::HtHx::library_names( $case->[0] ) ], $case->[1], $case->[0] );
}

# Given an explicit missing path, when resolved, then no fallback hides the error.
{
    local $ENV{RICEMATH_HT_HX_LIB} = '/nonexistent/ricemath-library';
    my $error = dies { Math::RiceMath::HtHx::find_library() };
    isa_ok( $error, ['Math::RiceMath::HtHx::Error::LibraryNotFound'] );
    like( "$error", qr/RICEMATH_HT_HX_LIB/x, 'override is named' );
    like( "$error", qr{https://github[.]com/ricemath/ricemath-ht-hx/releases}x, 'release help' );
}

# Given all discovery routes, when files compete, then the documented order wins.
{
    my $temporary   = tempdir( CLEANUP => 1 );
    my ($name)      = Math::RiceMath::HtHx::library_names($^O);
    my $share       = File::Spec->catdir( $temporary, qw(auto share dist Math-RiceMath-HtHx) );
    my @directories = ( $share, map { File::Spec->catdir( $temporary, $_ ) } qw(alien check env) );
    my @paths;
    for my $directory (@directories) {
        make_path($directory);
        my $path = File::Spec->catfile( $directory, $name );
        open my $file, '>', $path;
        close $file;
        push @paths, $path;
    }
    local $INC{'Alien/RiceMath.pm'} = __FILE__;
    local $INC{'FFI/CheckLib.pm'}   = __FILE__;
    my @alien_libraries = ( $paths[1] );
    local *Alien::RiceMath::dynamic_libs = sub { return @alien_libraries; };
    my @check_libraries = ( $paths[2] );
    local *FFI::CheckLib::find_lib = sub { return @check_libraries; };
    local @INC                     = ($temporary);
    local $ENV{RICEMATH_HT_HX_LIB} = $paths[3];
    is( Math::RiceMath::HtHx::find_library(), $paths[3], 'explicit file before Alien' );
    local $ENV{RICEMATH_HT_HX_LIB} = q{};
    is( Math::RiceMath::HtHx::find_library(), $paths[1], 'Alien before share' );
    local *Alien::RiceMath::dynamic_libs = sub { return '/nonexistent/alien'; };
    is( Math::RiceMath::HtHx::find_library(), $paths[0], 'share before CheckLib' );
    local @INC = ();
    is( Math::RiceMath::HtHx::find_library(), $paths[2], 'CheckLib before environment' );
    @check_libraries = ();
    local $ENV{LD_LIBRARY_PATH}   = $directories[3];
    local $ENV{DYLD_LIBRARY_PATH} = $directories[3];
    local $ENV{PATH}              = $directories[3];
    is( Math::RiceMath::HtHx::find_library(), $paths[3], 'core environment scan' );
}

# Given an available native library, when public functions run, then core results agree.
SKIP: {
    my $path = eval { Math::RiceMath::HtHx::find_library() };
    skip 'native library is not installed; set RICEMATH_HT_HX_LIB', 3 if !defined $path;
    is( Math::RiceMath::HtHx::counterflow_effectiveness( 1, 1 ),         0.5, 'counterflow' );
    is( Math::RiceMath::HtHx::phase_change_effectiveness(0),             0,   'phase change' );
    is( Math::RiceMath::HtHx::log_mean_temperature_difference( 60, 60 ), 60,  'LMTD' );
}
done_testing;
1;

