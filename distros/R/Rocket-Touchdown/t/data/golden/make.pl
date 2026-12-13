#!/usr/bin/env perl
use 5.014;
use strict;
use warnings;

use Rocket::Touchdown::Flight;

# The flights that must come out the same for as long as the engine's version
# is what it is. Run when it changes, and only then; or to add some, by name.
#
#     perl -Mblib t/data/golden/make.pl [name ...]

my %flight = (
    plain  => [ { seed => 1 } ],
    windy  => [ { seed => 42, wind => 17, gusts => '0.8' }, [ 100, kick => 25 ], [ 200, wind => -12 ], [ 300, gusts => 0 ] ],
    given  => [ { seed => 7, height => 3200, speed => 180, downrange => '-412.5', drift => 12, lean => -9, fuel => 7600 } ],
    engine => [ { seed => 4 }, [ 120, engine => 3 ] ],
    broken => [ { seed => 9 }, [ 64, gimbal => 1 ], [ 90, gimbal => 0 ], [ 200, valve => 1 ], [ 260, valve => 0 ], [ 300, engine => 2 ], [ 420, engine => 0 ] ],
    hand   => [ { seed => 3 }, [ 40, manual => 1 ], [ 41, stick => '-6.5' ], [ 60, thrust => '0.8' ], [ 120, stick => 3 ], [ 200, manual => 0 ] ],
    crash  => [ { seed => 5, height => 400, speed => 190 } ],
    dry    => [ { seed => 6, fuel => 900 } ],
    gone   => [ { seed => 8, fuel => 8000, height => 5000, speed => 0 }, [ 0, manual => 1 ], [ 0, thrust => 1 ] ],
    aloft  => [ { seed => 11 }, [ 150, kick => -30 ] ],
    space  => [ { seed => 5, dimensions => 3 } ],
    hopper => [ { seed => 2, vehicle => 'hopper' }, [ 90, kick => 15 ] ],
    heavy  => [ { seed => 13, vehicle => 'heavy', dimensions => 3 }, [ 100, engine => 4 ], [ 180, crosskick => -20 ] ],
    lander => [ { seed => 8, vehicle => 'lander', dimensions => 3, crosswind => 9, crosslean => -4 }, [ 60, manual => 1 ], [ 61, crossstick => 5 ], [ 62, stick => -3 ], [ 120, manual => 0 ] ],
);

for my $name (@ARGV ? @ARGV : sort keys %flight) {
    my ($start, @input) = @{ $flight{$name} };
    my $f = Rocket::Touchdown::Flight->new(%{$start});
    for my $input (@input) {
        my ($frame, @put) = @{$input};
        $f->frames($frame - $f->frame);
        $f->input(@put);
    }
    $name eq 'aloft' ? $f->frames(50) : $f->fly;
    $f->record->save("t/data/golden/$name.flight");
    printf "%-8s %-7s %s\n", $name, $f->outcome, $f->hash;
}
