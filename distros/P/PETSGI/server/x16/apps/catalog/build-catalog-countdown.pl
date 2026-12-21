#!/usr/bin/perl
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::RealBin/../../../../lib";
use PETSGI::BASIC::Program;

my $program = PETSGI::BASIC::Program->new(start => 0x0801);
$program->lines(<<'ENDBASIC');
10 PRINT "PETSGI COUNTDOWN"
20 FOR N=5 TO 1 STEP -1
30 PRINT N
40 NEXT N
50 PRINT "LIFTOFF!"
ENDBASIC
binmode STDOUT, ':raw' or die "binmode: $!\n";
print $program->prg or die "write: $!\n";
