#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 86;

use_ok('Music::AirGuitar');

my $guitar = Music::AirGuitar->new;
isa_ok($guitar, 'Music::AirGuitar');

foreach my $vector (
    [ 1,  0],
    [ 8,  1],
    [ 0,  2],
    [ 7,  3],
    [ 6,  4],
    [13,  5],
    [ 5,  6],
    [ 4,  7],
    [89,  8],
    [ 3,  9],
    [ 2, 10],
    [17, 10], # limited!
) {
    srand($vector->[0]);
    my $performance = $guitar->perform;
    isa_ok($performance, 'Music::AirGuitar::Performance');
    is($performance->guitar, $guitar, 'check guitar');

    my $rating = $performance->rating; # default scale is 'of10'.
    ok(defined($rating), 'defined rating');
    ok($rating >=  0, 'rating is >=  0');
    ok($rating <= 10, 'rating is <= 10');

    $rating = int $rating;
    ok($rating >= ($vector->[1] - 0.01), 'rating is >= (v - 0.01)');
    ok($rating <= ($vector->[1] + 0.01), 'rating is <= (v + 0.01)');
}

exit 0;
