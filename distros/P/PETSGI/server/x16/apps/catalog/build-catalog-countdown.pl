#!/usr/bin/perl
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::RealBin/../../../../lib";
use PETSGI::BASIC::Program;

my $program = PETSGI::BASIC::Program->new(start => 0x0801);
$program->line(10, 'PRINT "PETSGI COUNTDOWN"');
$program->line(20, 'FOR N=5 TO 1 STEP -1');
$program->line(30, 'PRINT N');
$program->line(40, 'NEXT N');
$program->line(50, 'PRINT "LIFTOFF!"');
binmode STDOUT, ':raw' or die "binmode: $!\n";
print $program->prg or die "write: $!\n";
