#!/usr/bin/perl

# bin/amberdb_cli.pl - Backward-compatibility wrapper for bin/amberdb.pl

use 5.016;
use strict;
use warnings;
use File::Basename qw(dirname);
use File::Spec;

my $target = File::Spec->catfile( dirname(__FILE__), 'amberdb.pl' );
exec( $^X, $target, @ARGV );
die "Failed to execute $target: $!\n";
