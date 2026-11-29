#!/usr/bin/env perl
# Records what Acme::PrettyCure 1.0.0 prints and returns, into t/data/golden.json, so that the rewrite
# on `feature 'class'` (#8) can be checked to behave the same (t/40_golden.t).
#
# It was run once, on the code of 1.0.0, before the rewrite:
#
#     perl -Ilib -It/lib -Ilocal/lib/perl5 author/record-golden.pl > t/data/golden.json
#
# Do not run it again on the new code: the file is the record of the old behavior.
use strict;
use warnings;
use utf8;
use JSON::PP;

use Test::PrettyCure::Golden qw(collect);

print JSON::PP->new->utf8->canonical->pretty->encode(collect());
