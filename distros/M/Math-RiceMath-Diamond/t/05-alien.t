package main;
use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use File::Spec;
use File::Temp qw(tempdir);
use Math::RiceMath::Diamond::FFI;

my @libraries;
my $failure;
{

    package Alien::RiceMath;    ## no critic (Modules::ProhibitMultiplePackages) -- Fake Alien provider for loader tests.

    sub dynamic_libs {
        die "Alien discovery failed\n" if $failure;
        return @libraries;
    }
}

my $tmp = tempdir( CLEANUP => 1 );
local $INC{'Alien/RiceMath.pm'} = __FILE__;
my @names = Math::RiceMath::Diamond::FFI::library_names();
my $own   = File::Spec->catfile( $tmp, $names[0] );
my $other = File::Spec->catfile( $tmp, 'libricemath_other_capi.so' );
for my $file ( $own, $other ) {
    open my $fh, '>', $file or croak "create test library: $!";
    close $fh or croak "close test library: $!";
}

# Given another library first, when Alien discovery runs, then Diamond is selected.
@libraries = ( $other, $own );
is( Math::RiceMath::Diamond::FFI::find_library( $^O, {} ),
    $own, 'Alien selects Diamond after another module' );

# Given only another library, when discovery runs, then the next loader step wins.
@libraries = ($other);
my $share = File::Spec->catdir( $tmp, 'auto', 'share', 'dist', 'Math-RiceMath-Diamond' );
require File::Path;
File::Path::make_path($share);
my $shared = File::Spec->catfile( $share, $names[0] );
open my $fh, '>', $shared or croak "create shared library: $!";
close $fh or croak "close shared library: $!";
local @INC = ( $tmp, @INC );
is( Math::RiceMath::Diamond::FFI::find_library( $^O, {} ),
    $shared, 'unrelated Alien library falls through to the share directory' );

# Given library_for, when discovery runs, then it requests the Diamond library.
{
    local *Alien::RiceMath::library_for = sub {
        my ( $class, $name ) = @_;
        is( $name, 'ricemath_diamond_capi', 'library_for receives the module name' );
        return $own;
    };
    is( Math::RiceMath::Diamond::FFI::find_library( $^O, {} ),
        $own, 'library_for takes precedence over dynamic_libs' );
}
{
    local *Alien::RiceMath::library_for = sub { return $other; };
    is( Math::RiceMath::Diamond::FFI::find_library( $^O, {} ),
        $shared, 'library_for cannot select another module' );
}
{
    local *Alien::RiceMath::library_for = sub { return; };
    is( Math::RiceMath::Diamond::FFI::find_library( $^O, {} ),
        $shared, 'empty library_for falls through' );
}
{
    local *Alien::RiceMath::library_for = sub { die "Alien lookup failed\n"; };
    is( Math::RiceMath::Diamond::FFI::find_library( $^O, {} ),
        $shared, 'library_for exception falls through' );
}

# Given Alien dies, when discovery runs, then the next loader step wins.
$failure = 1;
is( Math::RiceMath::Diamond::FFI::find_library( $^O, {} ),
    $shared, 'dynamic_libs exception falls through' );
is( Math::RiceMath::Diamond::FFI::find_library( $^O, { RICEMATH_DIAMOND_LIB => $own } ),
    $own, 'the explicit variable still wins when Alien fails' );
done_testing;
1;
