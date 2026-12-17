package main;

use strict;
use warnings;

use Test2::V0;
use Carp                          qw( croak );
use English                       qw( -no_match_vars );
use File::Path                    qw( make_path );
use File::Spec                    ();
use File::Temp                    qw( tempdir );
use version 0.77                  ();
use Math::RiceMath::CubicEos      qw( omega_a omega_b );
use Math::RiceMath::CubicEos::FFI ();

# Given a strict version, version::is_strict is true.
ok version::is_strict($Math::RiceMath::CubicEos::VERSION), 'the version is strict';

# Given each platform, the file names follow the platform.
is [ Math::RiceMath::CubicEos::FFI::library_names('MSWin32') ],
    [ 'ricemath_cubic_eos_capi.dll', 'libricemath_cubic_eos_capi.dll' ], 'Windows names';
is [ Math::RiceMath::CubicEos::FFI::library_names('darwin') ],
    ['libricemath_cubic_eos_capi.dylib'], 'macOS name';
is [ Math::RiceMath::CubicEos::FFI::library_names('linux') ],
    ['libricemath_cubic_eos_capi.so'], 'Linux name';

# Given a missing path in RICEMATH_CUBICEOS_LIB, the loader throws at once.
{
    local $ENV{RICEMATH_CUBICEOS_LIB} = '/nonexistent/ricemath/lib.so';
    my $err = dies { Math::RiceMath::CubicEos::FFI::find_library() };
    ok $err, 'a missing override path dies';
    my $text = "$err";
    like $text, qr/RICEMATH_CUBICEOS_LIB/xms, 'the message names the variable';
    like $text, qr{https://github[.]com/ricemath/ricemath-cubic-eos/releases}xms,
        'the message names the release page';
    isa_ok $err, ['Math::RiceMath::CubicEos::Error::LibraryNotFound'];
}

# Given optional providers and installed files, discovery uses the first existing file.
{
    my $temp  = tempdir( CLEANUP => 1 );
    my $share = File::Spec->catdir( $temp, 'auto', 'share', 'dist', 'Math-RiceMath-CubicEos' );
    make_path( "$temp/Alien", "$temp/FFI", $share );
    my ($name) = Math::RiceMath::CubicEos::FFI::library_names();
    my $shared = File::Spec->catfile( $share, $name );
    for my $file ( "$temp/alien", "$temp/checklib", "$temp/$name", $shared ) {
        write_file( $file, q{} );
    }
    write_file( "$temp/Alien/RiceMath.pm",
        'package Alien::RiceMath; sub dynamic_libs { return $ENV{RICEMATH_TEST_ALIEN_LIB} } 1;' );
    write_file( "$temp/FFI/CheckLib.pm",
        'package FFI::CheckLib; sub find_lib { return $ENV{RICEMATH_TEST_CHECKLIB} } 1;' );
    local @INC = ( $temp, @INC );
    local %ENV = %ENV;
    delete @ENV{qw( RICEMATH_CUBICEOS_LIB RICEMATH_CUBIC_EOS_LIB )};
    local $ENV{RICEMATH_TEST_ALIEN_LIB} = "$temp/alien";
    local $ENV{RICEMATH_TEST_CHECKLIB}  = "$temp/checklib";
    is Math::RiceMath::CubicEos::FFI::find_library(), "$temp/alien", 'Alien returns a library file';
    local $ENV{RICEMATH_CUBICEOS_LIB} = "$temp/checklib";
    is Math::RiceMath::CubicEos::FFI::find_library(), "$temp/checklib", 'override precedes Alien';
    delete $ENV{RICEMATH_CUBICEOS_LIB};
    local $ENV{RICEMATH_TEST_ALIEN_LIB} = "$temp/missing";
    is Math::RiceMath::CubicEos::FFI::find_library(), $shared, 'share directory precedes CheckLib';
    unlink $shared or croak "Cannot remove sample: $OS_ERROR";
    is Math::RiceMath::CubicEos::FFI::find_library(), "$temp/checklib", 'CheckLib finds a file';
    local $ENV{RICEMATH_TEST_CHECKLIB} = "$temp/missing";
    local $ENV{LD_LIBRARY_PATH}        = $temp;
    is Math::RiceMath::CubicEos::FFI::find_library(), "$temp/$name",
        'missing optional result falls through to the system path';
}

sub write_file {
    my ( $path, $text ) = @_;
    open my $fh, '>', $path or croak "Cannot write $path: $OS_ERROR";
    print {$fh} $text or croak "Cannot write $path: $OS_ERROR";
    close $fh         or croak "Cannot close $path: $OS_ERROR";
    return;
}

# Given a found library, the core functions answer.
SKIP: {
    my $path = eval { Math::RiceMath::CubicEos::FFI::find_library() };
    if ( !defined $path ) {
        diag 'No native library found: the live FFI calls are skipped.';
        skip 'native library not installed', 2;
    }
    my $a = omega_a(2);
    my $b = omega_b(2);
    ok $a > 0 && $a < 1, 'omega_a is a fraction';
    ok $b > 0 && $b < 1, 'omega_b is a fraction';
}

done_testing;

1;
