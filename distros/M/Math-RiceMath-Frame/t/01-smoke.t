package main;
use 5.020;
use strict;
use warnings;
use autodie qw(open close);
use Test2::V0;
use File::Spec;
use Carp                  qw(croak);
use File::Path            qw(make_path);
use File::Temp            qw(tempdir);
use Math::RiceMath::Frame qw(work_len fef_uniform local_load);
use Cwd                   qw(getcwd);

# Given each platform, when names are selected, then native suffixes and order agree.
for my $case (
    [ 'MSWin32', [qw(ricemath_frame_capi.dll libricemath_frame_capi.dll)] ],
    [ 'darwin',  ['libricemath_frame_capi.dylib'] ],
    [ 'linux',   ['libricemath_frame_capi.so'] ]
    )
{
    is( [ Math::RiceMath::Frame::library_names( $case->[0] ) ], $case->[1], $case->[0] );
}

# Given an explicit override, when discovery runs, then it wins or fails immediately.
{
    my $dir = tempdir( CLEANUP => 1 );
    local $ENV{RICEMATH_FRAME_LIB} = File::Spec->catfile( $dir, 'native' );
    my $error = dies { Math::RiceMath::Frame::library_path() };
    isa_ok( $error, ['Math::RiceMath::Frame::Error::LibraryNotFound'] );
    like( "$error", qr/RICEMATH_FRAME_LIB/msx, 'override named' );
    like( "$error", qr{https://github[.]com/ricemath/ricemath-frame/releases}msx, 'archives' );
    open my $native, '>', $ENV{RICEMATH_FRAME_LIB};
    close $native;
    is( Math::RiceMath::Frame::library_path(), $ENV{RICEMATH_FRAME_LIB}, 'override wins' );
}

# Given all discovery routes, when earlier files disappear, then the next route wins.
sub discovery_order {
    my $dir    = tempdir( CLEANUP => 1 );
    my ($name) = Math::RiceMath::Frame::library_names($^O);
    my $share  = File::Spec->catdir( $dir, qw(auto share dist Math-RiceMath-Frame) );
    make_path($share);
    my @paths = map { File::Spec->catfile( $_, $name ) } ( $dir, $share );
    for my $path (@paths) {
        open my $native, '>', $path;
        close $native;
    }
    local @INC                      = ( $dir, @INC );
    local $INC{'Alien/RiceMath.pm'} = __FILE__;
    local $INC{'FFI/CheckLib.pm'}   = __FILE__;
    my $fail_optional = 0;
    my $alien         = $paths[0];
    my $check         = $paths[0];
    local *Alien::RiceMath::dynamic_libs = sub {
        croak 'optional Alien failure' if $fail_optional;
        return $alien;
    };
    local *FFI::CheckLib::find_lib = sub {
        croak 'optional CheckLib failure' if $fail_optional;
        return $check;
    };
    local $ENV{RICEMATH_FRAME_LIB} = q{};
    is( Math::RiceMath::Frame::library_path(), $paths[0], 'Alien precedes share directory' );
    $alien = File::Spec->catfile( $dir, 'absent' );
    is( Math::RiceMath::Frame::library_path(), $paths[1], 'share precedes CheckLib' );
    unlink $paths[1] or croak "cannot unlink test library: $!";
    is( Math::RiceMath::Frame::library_path(), $paths[0], 'optional CheckLib result' );
    $check = $alien;
    local $ENV{LD_LIBRARY_PATH}   = $dir;
    local $ENV{DYLD_LIBRARY_PATH} = $dir;
    local $ENV{PATH}              = $dir;
    is( Math::RiceMath::Frame::library_path(), $paths[0], 'core environment path scan' );
    $fail_optional = 1;
    is( Math::RiceMath::Frame::library_path(), $paths[0], 'optional failures use core scan' );
    {
        local *Math::RiceMath::Frame::find_library = sub { return; };
        my $error = dies { Math::RiceMath::Frame::library_path() };
        isa_ok( $error, ['Math::RiceMath::Frame::Error::LibraryNotFound'] );
        like( "$error", qr/\Q$name\E/msx, 'exhausted search names native filename' );
    }
    return;
}
discovery_order();

# Given a relative library file, when discovery runs, then its result survives a directory change.
{
    my $dir = tempdir( CLEANUP => 1 );
    my $cwd = getcwd();
    chdir $dir or croak "cannot enter test directory: $!";
    local $ENV{RICEMATH_FRAME_LIB} = 'native';
    open my $native, '>', $ENV{RICEMATH_FRAME_LIB};
    close $native;
    my $path = Math::RiceMath::Frame::library_path();
    chdir $cwd or croak "cannot restore directory: $!";
    ok( File::Spec->file_name_is_absolute($path), 'native loader receives an absolute path' );
    ok( -f $path,                                 'discovered library remains accessible' );
}

# Given a native installation, when public functions run, then core results are returned.
my $path = eval { Math::RiceMath::Frame::library_path() };
SKIP: {
    skip 'native C library is not installed', 3 if !defined $path;
    is( work_len(3),                            12,          'work count' );
    is( fef_uniform( 0, 1 ),                    [ (0) x 6 ], 'zero uniform load' );
    is( local_load( 2, 3, [ 0, 0 ], [ 1, 0 ] ), [ 2, 3 ],    'local projection' );
}
note('Install a native C archive or set RICEMATH_FRAME_LIB for live FFI checks') if !defined $path;
done_testing;
1;
