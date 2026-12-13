#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown;
use Rocket::Touchdown::Solver;

# A vertical descent has an answer in closed form: least thrust, then most. The
# solver, told to point nowhere but up, within 2% of it.

my $c = Rocket::Touchdown::constants();
my ($g, $ve) = @{$c}{qw/gravity exhaust/};
my ($LO, $HI, $END) = (194_400, 662_400, -1.5);

# Height, speed and mass after a time at constant thrust.
sub arc {
    my ($z, $v, $m, $thrust, $t) = @_;
    my $flow = $thrust / $ve;
    my $left = $m - $flow * $t;
    my $gain = log($m / $left);
    return ($z + $v * $t - $g * $t * $t / 2 + $ve * ($t - $left / $flow * $gain), $v - $g * $t + $ve * $gain, $left);
}

# Both arcs, the second ending at the speed asked; the first this long.
sub both {
    my ($z, $v, $m, $first) = @_;
    ($z, $v, $m) = arc($z, $v, $m, $LO, $first);
    my ($from, $to) = (0, $m * $ve / $HI * 0.999);
    for (1 .. 70) {
        my $t = ($from + $to) / 2;
        if ((arc($z, $v, $m, $HI, $t))[1] < $END) { $from = $t } else { $to = $t }
    }
    return ((arc($z, $v, $m, $HI, $from))[ 0, 2 ], $first + $from);
}

sub optimum {
    my ($z, $v, $m) = @_;
    my ($from, $to) = (0, 120);
    return if (both($z, $v, $m, 0))[0] < 0;     # not even at once
    for (1 .. 70) {
        my $t = ($from + $to) / 2;
        if ((both($z, $v, $m, $t))[0] > 0) { $from = $t } else { $to = $t }
    }
    my (undef, $left, $tf) = both($z, $v, $m, $from);
    return ($m - $left, $tf);
}

my ($tried, $worst, $late) = (0, 0, 0);
my @off;
for my $z (250, 400, 700, 1000, 1500, 2000, 3000, 4500) {
    for my $v (0, 20, 50, 80, 120, 160, 200) {
        for my $m (26_000, 29_000, 32_000) {
            my ($fuel, $tf) = optimum($z, -$v, $m) or next;
            my $plan = Rocket::Touchdown::Solver->new(
                x => 0, z => $z, vx => 0, vz => -$v, mass => $m, fuel => 8000,
                along => 0, wind => 0, tilt => 0, tilt_end => 0, tilt_rate => 0,
            )->cold->plan;
            $tried++;
            my $gap = abs($plan->{fuel} / $fuel - 1);
            $worst = $gap if $gap > $worst;
            push @off, "z $z v $v m $m: $plan->{fuel} for $fuel, $plan->{status}"
                if $gap > 0.02 || abs $plan->{miss_z} > 0.6 || abs $plan->{miss_vz} > 0.2;
            my $by = abs($plan->{tf} / $tf - 1);
            $late = $by if $by > $late;
        }
    }
}
cmp_ok($tried, '>', 100, "$tried descents");
is_deeply(\@off, [], 'every one within 2% of the bang-bang optimum, and landing');
cmp_ok($worst, '<', 0.005, sprintf 'the worst is %.3f%% from it', 100 * $worst);
cmp_ok($late, '<', 0.01, 'and so are the times of flight');

# the shape of it: least, then most, and one switch
my $plan = Rocket::Touchdown::Solver->new(
    x => 0, z => 2000, vx => 0, vz => -100, mass => 30_000, fuel => 8000,
    along => 0, wind => 0, tilt => 0, tilt_end => 0, tilt_rate => 0,
)->cold->plan;
my @share = map { ($plan->{sigma}[$_] - $plan->{lo}[$_]) / ($plan->{hi}[$_] - $plan->{lo}[$_]) } 0 .. 59;
my @between = grep { $_ > 0.02 && $_ < 0.98 } @share;
cmp_ok(scalar @between, '<', 4, 'it is bang-bang but for the nodes of the switch');
my @down = grep { $share[$_] < $share[ $_ - 1 ] - 0.02 } 1 .. 59;
is_deeply(\@down, [], 'and switches once');

done_testing;
