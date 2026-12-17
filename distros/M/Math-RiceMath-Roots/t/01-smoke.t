package main;
use strict;
use warnings;
use Carp qw(croak);
use if !$^C, 'Test2::V0';
## no critic (Modules::ProhibitConditionalUseStatements) -- Syntax checks run without optional test dependencies.
use File::Temp qw(tempdir tempfile);
use File::Path qw(make_path);
use File::Spec;
use version;
## no critic (ErrorHandling::RequireCheckingReturnValueOfEval, Subroutines::ProtectPrivateSubs) -- Discovery tests exercise private helpers without loading native code.
my $loaded = eval { require Math::RiceMath::Roots; 1; };
my $error  = $@;
ok( version::is_strict($Math::RiceMath::Roots::VERSION), 'strict CPAN version' );
is( $Math::RiceMath::Roots::VERSION, 'v0.1.2', 'release version' );
my $names = Math::RiceMath::Roots::FFI->can('_library_names');
ok( $names, 'platform filename helper exists' );

if ($names) {
    is( [ $names->('MSWin32') ],
        [qw(ricemath_roots_capi.dll libricemath_roots_capi.dll)],
        'Windows names'
    );
    is( [ $names->('darwin') ], ['libricemath_roots_capi.dylib'], 'macOS name' );
    is( [ $names->('linux') ],  ['libricemath_roots_capi.so'],    'Linux name' );
    my $dir = tempdir( CLEANUP => 1 );
    local $ENV{RICEMATH_ROOTS_LIB} = "$dir/missing";
    eval { Math::RiceMath::Roots::FFI::_find_library(); };
    isa_ok( $@, ['Math::RiceMath::Roots::Error::LibraryNotFound'] );
    my $failure = "$@";
    like( $failure, qr/RICEMATH_ROOTS_LIB/x,     'override named' );
    like( $failure, qr/libricemath_roots_capi/x, 'platform name' );
    my $releases = 'https://github.com/ricemath/ricemath-roots/releases';
    like( $failure, qr/\Q$releases\E/x, 'prebuilt archive URL' );
    my ( $handle, $path ) = tempfile( DIR => $dir );
    close $handle or croak $!;
    local $ENV{RICEMATH_ROOTS_LIB} = $path;
    is( Math::RiceMath::Roots::FFI::_find_library(), $path, 'explicit file wins' );
}
{
    my $dir      = tempdir( CLEANUP => 1 );
    my @platform = $names->($^O);
    my @dirs     = map {"$dir/$_"} qw(alien share system);
    my $share    = "$dirs[1]/auto/share/dist/Math-RiceMath-Roots";
    make_path( $dirs[0], $share, $dirs[2] );
    my @paths;
    for my $place ( $dirs[0], $share, $dirs[2] ) {
        my $path = File::Spec->catfile( $place, $platform[0] );
        open my $file, '>', $path or croak $!;
        close $file or croak $!;
        push @paths, $path;
    }
    local $ENV{RICEMATH_ROOTS_LIB} = q{};
    my $variable
        = $^O eq 'MSWin32' ? 'PATH'
        : $^O eq 'darwin'  ? 'DYLD_LIBRARY_PATH'
        :                    'LD_LIBRARY_PATH';
    local $ENV{$variable}           = $dirs[2];
    local $INC{'Alien/RiceMath.pm'} = __FILE__;
    local $INC{'FFI/CheckLib.pm'}   = __FILE__;
    my $alien_path   = $dirs[0];
    my $checked      = $paths[2];
    my $alien_method = Alien::RiceMath->can('dist_dir') ? 'override' : 'add';
    my $check_method = FFI::CheckLib->can('find_lib')   ? 'override' : 'add';
    my $alien        = mock(
        'Alien::RiceMath' => ( $alien_method => [ dist_dir => sub { return $alien_path; } ] ) );
    my $check
        = mock( 'FFI::CheckLib' => ( $check_method => [ find_lib => sub { return $checked; } ] ) );
    local @INC = ( $dirs[1] );
    is( Math::RiceMath::Roots::FFI::_find_library(), $paths[0], 'Alien precedes share and system' );
    $alien_path = "$dir/absent";
    is( Math::RiceMath::Roots::FFI::_find_library(), $paths[1], 'share precedes CheckLib' );
    local @INC = ();
    is( Math::RiceMath::Roots::FFI::_find_library(), $paths[2], 'optional CheckLib result' );
    $checked = undef;
    is( Math::RiceMath::Roots::FFI::_find_library(), $paths[2], 'core environment path scan' );
}

SKIP: {
    if ( !$loaded ) {
        croak $error if $ENV{RICEMATH_ROOTS_LIB} || "$error" !~ /LibraryNotFound/x;
        diag("Native library unavailable: $error");
        skip( 'native library is not installed', 3 );
    }
    ok( Math::RiceMath::Roots::default_options()->{max_iter} > 0, 'default options' );
    for my $method (qw(bisect brent)) {
        my $r = Math::RiceMath::Roots->can($method)->( sub { return $_[0]; }, 0, 1 );
        is( $r->{root}, 0, "$method endpoint root" );
    }
}
done_testing();
1;
