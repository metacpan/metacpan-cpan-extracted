#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use version 0.77 ();
use Test2::V0;
use Math::RiceMath::Beams      qw(influence_moment influence_reaction_a_f32);
use Math::RiceMath::Beams::FFI ();

# Given each platform name, when filenames are asked, then the native names are listed.
for my $case (
    [ 'MSWin32', qw(ricemath_beams_capi.dll libricemath_beams_capi.dll) ],
    [ 'darwin',  'libricemath_beams_capi.dylib' ],
    [ 'linux',   'libricemath_beams_capi.so' ]
    )
{
    my ( $os, @names ) = @{$case};
    is( [ Math::RiceMath::Beams::FFI::library_filenames($os) ], \@names, "$os names" );
}
ok( version::is_strict($Math::RiceMath::Beams::VERSION), 'version is strict' );

# Given RICEMATH_BEAMS_LIB names a missing file, when the loader runs, then it throws LibraryNotFound.
{
    local $ENV{RICEMATH_BEAMS_LIB} = '/nonexistent/libricemath_beams_capi.so';
    my $error = dies { Math::RiceMath::Beams::FFI::find_library('linux') };
    isa_ok( $error, ['Math::RiceMath::Beams::Error::LibraryNotFound'], 'error class' );
    like( "$error", qr/RICEMATH_BEAMS_LIB/xms, 'message names the variable' );
    like( "$error", qr{https://github[.]com/ricemath/ricemath-beams/releases}xms, 'releases URL' );
}

# Given a native library, when core functions run, then they return numbers.
my $found      = eval { Math::RiceMath::Beams::FFI::find_library() };
my $no_library = $found ? q{} : 'C library not installed: set RICEMATH_BEAMS_LIB';
SKIP: {
    skip $no_library, 2 if !$found;
    is( influence_moment( 6, 3, 2 ), 1, 'influence_moment result' );
    ok( defined influence_reaction_a_f32( 6, 2 ), 'influence_reaction_a_f32 returns a value' );
}
done_testing;
