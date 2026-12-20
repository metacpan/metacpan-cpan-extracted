#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use SequenceChecks;

use Math::Recaman;

plan skip_all => "No Set::IntSpan installed" unless $Math::Recaman::USING_INTSPAN;
check_sequence(\&Math::Recaman::recaman, \@Math::Recaman::checks);
is($Math::Recaman::USING_INTSPAN, 1, "Used Set::IntSpan");

done_testing();
