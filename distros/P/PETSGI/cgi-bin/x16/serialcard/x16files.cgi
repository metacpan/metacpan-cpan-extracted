#!/usr/bin/perl
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::RealBin/../../../lib";

my $root = "$FindBin::RealBin/../../..";
local $ENV{PETSGI_X16FILES_APP} = "$root/server/x16/apps/x16files";
local $ENV{PETSGI_X16FILES_ROOT} = $ENV{PETSGI_X16FILES_ROOT} // "$root/x16files";
my $result = do "$ENV{PETSGI_X16FILES_APP}/app.pl";
die $@ if $@;
die "load X16 Files application: $!\n" unless defined $result;
