#!/usr/bin/env perl
use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use File::Spec ();
use Math::RiceMath::Qinfo::FFI;

my $dir   = tempdir( CLEANUP => 1 );
my $name  = ( Math::RiceMath::Qinfo::FFI::library_filenames() )[0];
my $other = File::Spec->catfile( $dir, 'libricemath_other_capi.so' );
my $mine  = File::Spec->catfile( $dir, $name );
my $share = File::Spec->catdir( $dir, 'auto', 'share', 'dist', 'Math-RiceMath-Qinfo' );
make_path($share);
my $fallback = File::Spec->catfile( $share, $name );
for my $file ( $other, $mine, $fallback ) {
    open my $fh, '>', $file or croak "open $file: $!";
    close $fh or croak "close $file: $!";
}

{

    package Alien::RiceMath;    ## no critic (Modules::ProhibitMultiplePackages) -- test stub
    our @LIBS;
    our $DIES;

    sub dynamic_libs {
        Carp::croak('broken Alien') if $DIES;
        return @LIBS;
    }
}
{

    package Alien::RiceMath::Lookup;    ## no critic (Modules::ProhibitMultiplePackages) -- test lookup
    our $LIB;

    sub library_for {
        my ( $class, $requested ) = @_;
        Carp::croak('unexpected library name') if $requested ne 'ricemath_qinfo_capi';
        return $LIB;
    }
}
local $INC{'Alien/RiceMath.pm'} = __FILE__;
local @INC                      = ( $dir, @INC );
local @Alien::RiceMath::ISA     = ();
local $ENV{RICEMATH_QINFO_LIB}  = undef;
delete $ENV{RICEMATH_QINFO_LIB};

# Given another module first, when the loader runs, then it returns this module's library.
@Alien::RiceMath::LIBS = ( $other, $mine );
is( Math::RiceMath::Qinfo::FFI::library_path(), $mine, 'own library chosen' );

# Given only another module, when the loader runs, then it continues to the share directory.
@Alien::RiceMath::LIBS = ($other);
is( Math::RiceMath::Qinfo::FFI::library_path(), $fallback, 'other library refused' );

# Given library_for, when the loader runs, then it requests this module without dynamic_libs.
{
    local @Alien::RiceMath::ISA         = ('Alien::RiceMath::Lookup');
    local $Alien::RiceMath::Lookup::LIB = $mine;
    local $Alien::RiceMath::DIES        = 1;
    is( Math::RiceMath::Qinfo::FFI::library_path(), $mine, 'library_for used' );
    $Alien::RiceMath::Lookup::LIB = $other;
    is( Math::RiceMath::Qinfo::FFI::library_path(), $fallback, 'wrong library_for result refused' );
}

# Given a dying Alien, when the loader runs, then it continues to the share directory.
{
    local $Alien::RiceMath::DIES = 1;
    is( Math::RiceMath::Qinfo::FFI::library_path(), $fallback, 'dying Alien ignored' );
}

done_testing;
