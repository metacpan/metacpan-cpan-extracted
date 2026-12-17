#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Test2::V0;
use Math::RiceMath::OptimSmall qw(golden lm_work_len);
use Math::RiceMath::OptimSmall::FFI;

# Given a platform name, when file names are asked, then they match the platform.
is [ Math::RiceMath::OptimSmall::FFI::library_names('MSWin32') ],
    [ 'ricemath_optim_small_capi.dll', 'libricemath_optim_small_capi.dll' ],
    'Windows names';
is [ Math::RiceMath::OptimSmall::FFI::library_names('darwin') ],
    ['libricemath_optim_small_capi.dylib'], 'macOS name';
is [ Math::RiceMath::OptimSmall::FFI::library_names('linux') ],
    ['libricemath_optim_small_capi.so'], 'Linux name';

# Given a path list, when split, then the platform separator is used.
is [ Math::RiceMath::OptimSmall::FFI::env_dirs( 'a;b', 'MSWin32' ) ], [ 'a', 'b' ],
    'Windows separator';
is [ Math::RiceMath::OptimSmall::FFI::env_dirs( 'a:b', 'linux' ) ], [ 'a', 'b' ], 'Unix separator';

# Given a version, when checked, then it is strict.
require version;
ok version::is_strict($Math::RiceMath::OptimSmall::VERSION), 'VERSION is strict';

# Given a missing RICEMATH_OPTIMSMALL_LIB path, when the library is resolved, then LibraryNotFound names it.
{
    local $ENV{RICEMATH_OPTIMSMALL_LIB} = '/nonexistent/ricemath-library';
    my $error = dies { Math::RiceMath::OptimSmall::FFI::find_library('linux') };
    isa_ok $error, ['Math::RiceMath::OptimSmall::Error::LibraryNotFound'];
    like "$error", qr/RICEMATH_OPTIMSMALL_LIB/xms, 'message names the variable';
    like "$error", qr{https://github[.]com/ricemath/ricemath-optim-small/releases}xms,
        'message names the release URL';
    like "$error", qr/libricemath_optim_small_capi[.]so/xms, 'message names the file';
}

# Given a found library, when core functions run, then they return numbers.
my $found = eval { Math::RiceMath::OptimSmall::FFI::find_library(); };
if ( !defined $found ) {
    diag 'No native library found; live FFI calls are skipped.';
}
else {
    my $minimum = golden( sub { ( $_[0] - 2 )**2 }, 0, 4 );
    ok abs( $minimum->{x} - 2 ) < 1e-3, 'golden finds 2';
    ok lm_work_len( 3, 2 ) > 0,         'lm_work_len is positive';
}

done_testing;
