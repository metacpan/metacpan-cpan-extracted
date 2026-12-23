#!/usr/bin/env perl
use strict;
use warnings;
use WebService::OEIS qw(oeis);

my $seq   = shift || 40;
my $limit = shift || 10;

my @oeis = oeis($seq, $limit);

print "OEIS for $seq, $limit: @oeis\n";