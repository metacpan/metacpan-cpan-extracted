#!/usr/bin/perl
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::RealBin/../../../lib";
my $app = "$FindBin::RealBin/../../../server/x16/apps/wikipedia/app.pl";
my $result = do $app;
die $@ if $@;
die "load Wikipedia application: $!\n" unless defined $result;

