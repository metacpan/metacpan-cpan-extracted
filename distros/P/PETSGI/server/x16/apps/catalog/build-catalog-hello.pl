#!/usr/bin/perl
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::RealBin/../../../../lib";
use PETSGI::Page qw(page text);
use PETSGI::Target::X16 ();

binmode STDOUT, ':raw' or die "binmode: $!\n";
print PETSGI::Target::X16::render(page { text 'HELLO FROM THE SD CARD CATALOG'; })
    or die "write: $!\n";
