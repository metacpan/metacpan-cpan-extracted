#!/usr/bin/env perl
use strict;
use warnings;

use Test::More;

use_ok 'MIDI::ClockDaemon';

new_ok 'MIDI::ClockDaemon';

my $obj = new_ok 'MIDI::ClockDaemon' => [
    verbose => 1,
];

is $obj->verbose, 1, 'verbose';

done_testing();
