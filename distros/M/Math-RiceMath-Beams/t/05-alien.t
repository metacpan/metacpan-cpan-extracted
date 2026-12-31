#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use Test2::V0;
use Math::RiceMath::Beams::FFI ();

my $dir   = tempdir( CLEANUP => 1, TMPDIR => 1 );
my ($own) = Math::RiceMath::Beams::FFI::library_filenames('linux');
my $mine  = File::Spec->catfile( $dir, $own );
my $other = File::Spec->catfile( $dir, 'libricemath_other_capi.so' );
for my $file ( $mine, $other ) {
    open my $out, '>', $file or croak "$file: $!";
    close $out or croak "$file: $!";
}

# A made-up Alien::RiceMath is put in %INC and is configured by the package variables below.
our ( @LIBS, $DIES );
{

    package Alien::RiceMath;
    sub dynamic_libs { die "boom\n" if $main::DIES; return @main::LIBS; }
}
local $INC{'Alien/RiceMath.pm'} = __FILE__;

# The isolated helper avoids unrelated installed-library fallback steps.
sub alien { return Math::RiceMath::Beams::FFI->can('_alien_library')->( [$own] ); }

# Given an Alien that lists another module's library first, when the loader runs, then it returns this one.
@LIBS = ( $other, $mine );
is( alien(), $mine, 'own library chosen from the list' );

# Given an Alien that lists only another module's library, when the loader runs, then it is not returned.
@LIBS = ($other);
ok( !defined alien(), 'other library refused' );

# Given an Alien with library_for, when the loader runs, then that answer is used.
{
    ## no critic (TestingAndDebugging::ProhibitNoWarnings) -- Localize the optional Alien method for this case.
    no warnings 'once', 'redefine';
    local *Alien::RiceMath::library_for = sub { return $mine };
    @LIBS = ($other);
    is( alien(), $mine, 'library_for used' );
}
{
    ## no critic (TestingAndDebugging::ProhibitNoWarnings) -- Localize the optional Alien method for this case.
    no warnings 'once', 'redefine';
    local *Alien::RiceMath::library_for = sub { return $other };
    @LIBS = ($other);
    ok( !defined alien(), 'library_for answer with a foreign name refused' );
}

# Given an Alien that dies, when the loader runs, then it goes on without an error.
$DIES = 1;
ok( lives { alien() }, 'dying Alien does not die the loader' );
ok( !defined alien(),  'dying Alien gives no path' );

# Given perl/Makefile.PL, when it is read, then Alien::RiceMath is a runtime prerequisite.
open my $in, '<', "$Bin/../Makefile.PL" or croak "Makefile.PL: $!";
my $text = do { local $/ = undef; <$in> };
close $in or croak "Makefile.PL: $!";
like(
    $text,
    qr/PREREQ_PM \s* => \s* [{] [^}]* 'Alien::RiceMath'/xms,
    'PREREQ_PM names Alien::RiceMath'
);
done_testing;
