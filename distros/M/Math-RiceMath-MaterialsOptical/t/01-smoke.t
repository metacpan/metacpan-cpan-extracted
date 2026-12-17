package main;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use Carp       qw(croak);
use FindBin;
use version ();
use lib File::Spec->catdir( $FindBin::Bin, File::Spec->updir, 'lib' );
use Math::RiceMath::MaterialsOptical;
use Math::RiceMath::MaterialsOptical::FFI qw(library_path);

# Given the release, when parsed, then each module has the strict CPAN version.
for my $value (
    $Math::RiceMath::MaterialsOptical::VERSION,
    $Math::RiceMath::MaterialsOptical::FFI::VERSION,
    $Math::RiceMath::MaterialsOptical::Error::VERSION
    )
{
    ok( version::is_strict($value), 'strict version' );
    is( $value, 'v0.1.2', 'release version' );
}

# Given an operating system, when names are selected, then native suffixes agree.
for my $os (qw(MSWin32 darwin linux)) {
    my $suffix   = $os eq 'MSWin32' ? 'dll' : $os eq 'darwin' ? 'dylib' : 'so';
    my @expected = ("libricemath_materials_optical_capi.$suffix");
    unshift @expected, 'ricemath_materials_optical_capi.dll' if $os eq 'MSWin32';
    is( [ Math::RiceMath::MaterialsOptical::library_names($os) ], \@expected, "$os filenames" );
}

# Given discovery candidates, when resolved, then the first existing file wins.
my $temp = tempdir( 'materials-optical-loader-XXXXXXXX', TMPDIR => 1, CLEANUP => 1 );
my ($native) = Math::RiceMath::MaterialsOptical::library_names($^O);

sub touch_file {
    my ($path) = @_;
    open my $fh, '>', $path or croak "create $path: $!";
    close $fh or croak "close $path: $!";
    return $path;
}
my $explicit = touch_file( File::Spec->catfile( $temp, 'explicit' ) );
my $alien    = touch_file( File::Spec->catfile( $temp, 'alien' ) );
my $checked  = touch_file( File::Spec->catfile( $temp, 'checked' ) );
my $share_dir
    = File::Spec->catdir( $temp, 'auto', 'share', 'dist', 'Math-RiceMath-MaterialsOptical' );
make_path($share_dir);
my $shared = touch_file( File::Spec->catfile( $share_dir, $native ) );
my $system = touch_file( File::Spec->catfile( $temp,      $native ) );
{
    local $ENV{RICEMATH_MATOPTICAL_LIB}        = $explicit;
    local $ENV{RICEMATH_MATERIALS_OPTICAL_LIB} = '/missing/legacy/library';
    is( library_path(), $explicit, 'explicit path has priority over legacy and all discovery' );
    local $ENV{RICEMATH_MATOPTICAL_LIB} = File::Spec->catfile( $temp, 'missing' );
    my $error = dies { library_path() };
    isa_ok(
        $error,
        ['Math::RiceMath::MaterialsOptical::Error::LibraryNotFound'],
        'missing explicit path fails immediately'
    );
    like( "$error", qr/RICEMATH_MATOPTICAL_LIB/smx, 'error names override' );
    like( "$error", qr/\Q$native\E/smx,             'error names native filename' );
    my $releases = 'https://github.com/ricemath/ricemath-materials-optical/releases';
    like( "$error", qr/\Q$releases\E/smx, 'error links native archives' );
}
{
    local $ENV{RICEMATH_MATOPTICAL_LIB}        = q{};
    local $ENV{RICEMATH_MATERIALS_OPTICAL_LIB} = q{};
    local @INC                                 = ( $temp, @INC );
    local $INC{'Alien/RiceMath.pm'}            = __FILE__;
    local $INC{'FFI/CheckLib.pm'}              = __FILE__;
    local *Alien::RiceMath::dynamic_libs       = sub { return ($alien) };
    local *FFI::CheckLib::find_lib             = sub { return ($checked) };
    is( library_path(), $alien, 'optional Alien precedes share directory' );
    {
        local *Alien::RiceMath::dynamic_libs = sub { return '/missing/alien' };
        is( library_path(), $shared, 'share directory precedes optional CheckLib' );
        local @INC = ();
        is( library_path(), $checked, 'optional CheckLib precedes core scan' );
        local *FFI::CheckLib::find_lib = sub { croak 'optional helper failed' };
        local $ENV{LD_LIBRARY_PATH}    = $temp;
        local $ENV{DYLD_LIBRARY_PATH}  = $temp;
        local $ENV{PATH}               = $temp;
        is( library_path(), $system, 'core platform scan works when optional helpers fail' );
    }
}
{
    local $ENV{PATH} = 'first;second';
    is( [ Math::RiceMath::MaterialsOptical::library_system_dirs('MSWin32') ],
        [qw(first second /usr/local/lib /usr/lib /opt/homebrew/lib)],
        'Windows path uses semicolon'
    );
    my @names     = Math::RiceMath::MaterialsOptical::library_names('MSWin32');
    my $alternate = touch_file( File::Spec->catfile( $temp, $names[1] ) );
    is( Math::RiceMath::MaterialsOptical::library_in_dirs( \@names, $temp ),
        $alternate, 'second Windows filename is accepted' );
    my $first = touch_file( File::Spec->catfile( $temp, $names[0] ) );
    is( Math::RiceMath::MaterialsOptical::library_in_dirs( \@names, $temp ),
        $first, 'first Windows filename has priority' );
}

# Given an installed native library, when called, then core functions return results.
my $path  = eval { library_path() };
my $error = $@;
SKIP: {
    if ( !defined $path ) {
        isa_ok(
            $error,
            ['Math::RiceMath::MaterialsOptical::Error::LibraryNotFound'],
            'only missing native library can skip live calls'
        );
        diag "$error";
        skip 'native library is not installed', 3;
    }
    is( Math::RiceMath::MaterialsOptical::cauchy( 2, 1.5, [] ),     1.5, 'constant index' );
    is( Math::RiceMath::MaterialsOptical::group_index( 2, 1.5, 0 ), 1.5, 'constant group index' );
    my $energy = Math::RiceMath::MaterialsOptical::photon_energy_ev(1);
    ok( $energy > 1 && $energy < 2, 'photon energy at one micrometre' );
}
done_testing;
1;
