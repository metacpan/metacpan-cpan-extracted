#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown::Record;

# Flights that were flown once, on one machine, and come out the same on this
# one. When the engine is meant to differ its version changes and so do they.

my @file = glob('t/data/golden/*.flight');
plan skip_all => 'run from the distribution' unless @file;
is(scalar @file, 14, 'fourteen flights');

for my $file (@file) {
    my $record = Rocket::Touchdown::Record->load($file);
    my ($same, $says) = $record->verify;
    ok($same, "$file: $says");
    my ($linked) = Rocket::Touchdown::Record->from_link($record->link)->verify;
    ok($linked, 'and by its link');
}

done_testing;
