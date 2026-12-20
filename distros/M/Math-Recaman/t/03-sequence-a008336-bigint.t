#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use SequenceChecks;

use Math::Recaman;

plan skip_all => "No Math::BigInt installed" unless $Math::Recaman::USING_BIGINT;
is(Math::Recaman::recaman_a008336(0), 0, "Correctly got 0 back for invalid input");
check_sequence(\&Math::Recaman::recaman_a008336, \@Math::Recaman::a008336_checks);
is($Math::Recaman::USING_BIGINT, 1, "Used Math::BigInt");

done_testing();
