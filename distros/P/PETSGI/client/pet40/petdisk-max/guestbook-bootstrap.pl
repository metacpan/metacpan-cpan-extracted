#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/../../../lib";
use PETSGI::BASIC::Program;
my $p=PETSGI::BASIC::Program->new(start=>0x0401);
$p->line(10,'LOAD"GUESTBOOK",8');
binmode STDOUT;
print $p->prg;
