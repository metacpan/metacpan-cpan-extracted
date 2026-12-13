#!/usr/bin/env perl
use 5.014;
use strict;
use warnings;

use Time::HiRes qw/clock_gettime CLOCK_PROCESS_CPUTIME_ID/;
use Getopt::Long qw/GetOptions/;
use Rocket::Touchdown::Flight;

# How long a frame takes: every frame of many flights. A frame is the solve,
# the controller, eight steps of physics and the hash, so this bounds the solve
# from above. A flight is the same flight every time, so each is flown several
# times and the least time of each frame is kept: what is left is the frame and
# not what else the machine was doing.
#
#     perl -Mblib bench/solver.pl --flights 200
#     perl -Mblib bench/solver.pl --vehicle heavy --3d

my $vehicle = 'booster';
my $space;
GetOptions('vehicle=s' => \$vehicle, '3d' => \$space, 'flights=i' => \(my $flights = 100), 'first=i' => \(my $first = 0),
           'times=i' => \(my $times = 3), 'wind=i' => \my $wind) or die "no such option\n";

my (@cold, @warm, $evals, $most);
for my $seed ($first .. $first + $flights - 1) {
    my @least;
    for my $time (1 .. $times) {
        my $flight = Rocket::Touchdown::Flight->new(seed => $seed, vehicle => $vehicle, dimensions => $space ? 3 : 2, defined $wind ? (wind => $wind) : ());
        my $n = 0;
        until ($flight->over) {
            my $from = clock_gettime(CLOCK_PROCESS_CPUTIME_ID);
            $flight->frames(1);
            my $took = 1000 * (clock_gettime(CLOCK_PROCESS_CPUTIME_ID) - $from);
            $least[$n] = $took if !defined $least[$n] || $took < $least[$n];
            $n++;
            if ($time == 1) {
                my $used = $flight->state->{evals};
                $evals += $used;
                $most = $used if !defined $most || $used > $most;
            }
        }
    }
    push @cold, shift @least;
    push @warm, @least;
}

sub show {
    my ($what, @took) = @_;
    @took = sort { $a <=> $b } @took;
    my $sum = 0;
    $sum += $_ for @took;
    printf "%-22s %7d frames  mean %.3f  median %.3f  p99 %.3f  worst %.3f ms\n", $what, scalar @took,
        $sum / @took, $took[ @took / 2 ], $took[ 0.99 * $#took ], $took[-1];
    return $took[-1];
}

my $worst = show('cold (first frame)', @cold);
my $warm = show('warm (all the rest)', @warm);
$worst = $warm if $warm > $worst;
printf "evaluations of the dual: %.1f a frame, %d at most\n", $evals / (@cold + @warm), $most;
printf "%s: the worst frame took %.3f ms of 6\n", $worst < 6 ? 'good' : 'SLOW', $worst;
exit($worst < 6 ? 0 : 1);
