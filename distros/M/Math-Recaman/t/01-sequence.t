#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use SequenceChecks;

use Math::Recaman;
$Math::Recaman::USING_INTSPAN=0;

check_sequence(\&Math::Recaman::recaman, \@Math::Recaman::checks);
is($Math::Recaman::USING_INTSPAN, 0, "Forced not using Set::IntSpan");

done_testing();
