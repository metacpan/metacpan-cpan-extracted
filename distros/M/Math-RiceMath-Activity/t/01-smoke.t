package main;

use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Path qw(make_path);
use File::Spec;
use File::Temp               qw(tempdir);
use version                  ();
use Math::RiceMath::Activity qw(margules_ln_gamma margules_gibbs_excess margules_stability);
use Math::RiceMath::Activity::FFI;

# Given each platform name, when the file names are listed, then they match the platform.
is( [ Math::RiceMath::Activity::FFI::library_names('MSWin32') ],
    [qw(ricemath_activity_capi.dll libricemath_activity_capi.dll)],
    'MSWin32 names'
);
is( [ Math::RiceMath::Activity::FFI::library_names('darwin') ],
    ['libricemath_activity_capi.dylib'],
    'darwin name'
);
is( [ Math::RiceMath::Activity::FFI::library_names('linux') ],
    ['libricemath_activity_capi.so'],
    'linux name'
);

# Given RICEMATH_ACTIVITY_LIB names a missing file, when the library is sought, then LibraryNotFound names it.
{
    local $ENV{RICEMATH_ACTIVITY_LIB} = '/nonexistent/ricemath/missing-library';
    my $error = dies { Math::RiceMath::Activity::FFI::find_library() };
    isa_ok( $error, ['Math::RiceMath::Activity::Error::LibraryNotFound'], 'error class' );
    like( "$error", qr{RICEMATH_ACTIVITY_LIB}xms, 'message names the variable' );
    like(
        "$error",
        qr{https://github[.]com/ricemath/ricemath-activity/releases}xms,
        'message names the releases URL'
    );
}

# Given several installed libraries, when searched, then each earlier route wins.
{
    my $temp = tempdir( CLEANUP => 1 );
    my @paths;
    for my $dir ( 'override', 'alien', 'auto/share/dist/Math-RiceMath-Activity', 'system', 'env' ) {
        make_path("$temp/$dir");
        my $path = File::Spec->catfile( $temp, $dir,
            ( Math::RiceMath::Activity::FFI::library_names() )[0] );
        open my $fh, '>', $path or croak "create library placeholder: $!";
        close $fh or croak "close library placeholder: $!";
        push @paths, $path;
    }
    local $INC{'Alien/RiceMath.pm'} = __FILE__;
    local $INC{'FFI/CheckLib.pm'}   = __FILE__;
    my @alien   = ( "$temp/missing", $paths[1] );
    my $checked = $paths[3];
    sub Alien::RiceMath::dynamic_libs;
    local *Alien::RiceMath::dynamic_libs = sub { return @alien };
    local *FFI::CheckLib::find_lib       = sub { return $checked };
    local @INC                           = ($temp);
    local $ENV{RICEMATH_ACTIVITY_LIB}    = $paths[0];
    local $ENV{LD_LIBRARY_PATH}          = "$temp/env";
    local $ENV{DYLD_LIBRARY_PATH}        = q{};
    is( Math::RiceMath::Activity::FFI::find_library(), $paths[0], 'override wins' );
    local $ENV{RICEMATH_ACTIVITY_LIB} = q{};
    is( Math::RiceMath::Activity::FFI::find_library(), $paths[1], 'Alien wins over share' );
    @alien = ("$temp/missing");
    is( Math::RiceMath::Activity::FFI::find_library(), $paths[2], 'share wins over system' );
    local @INC = ();
    is( Math::RiceMath::Activity::FFI::find_library(), $paths[3], 'CheckLib wins over env' );
    $checked = "$temp/missing";
    is( Math::RiceMath::Activity::FFI::find_library(), $paths[4], 'core env scan finds library' );
    local $ENV{LD_LIBRARY_PATH}   = q{};
    local $ENV{DYLD_LIBRARY_PATH} = "$temp/env";
    is( Math::RiceMath::Activity::FFI::find_library(), $paths[4], 'DYLD path finds library' );
    local $ENV{RICEMATH_ACTIVITY_LIB} = "$temp/missing";
    isa_ok(
        dies { Math::RiceMath::Activity::FFI::find_library() },
        ['Math::RiceMath::Activity::Error::LibraryNotFound'],
        'override never falls through'
    );
}

# Given the strict version, when it is checked, then it is accepted.
ok( version::is_strict($Math::RiceMath::Activity::VERSION), 'VERSION is strict' );

# Given a native library, when core functions run, then they return numbers.
my $found = eval { Math::RiceMath::Activity::FFI::find_library() };
SKIP: {
    skip 'no native ricemath library is installed', 3 if !defined $found;
    my $gamma = margules_ln_gamma( 1.0, 1.5, 0.4 );
    is( scalar @{$gamma}, 2, 'margules_ln_gamma returns two values' );
    ok( margules_gibbs_excess( 1.0, 1.5, 0.4 ) > 0,  'margules_gibbs_excess is positive' );
    ok( defined margules_stability( 1.0, 1.5, 0.4 ), 'margules_stability returns a value' );
}
diag('no native ricemath library found; live FFI calls skipped') if !defined $found;

done_testing;

1;
