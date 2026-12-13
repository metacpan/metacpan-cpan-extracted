#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown::Fixed;
use Rocket::Touchdown::Solver;

# The solver against an interior point solution of the same cone program, made
# once, offline and slowly, for the starts of a thousand seeds: its fuel is
# within 1% of it on at least 99% of them, and a plan that does not land does
# not count however little it burns.

my $quick = ($ENV{HARNESS_PERL_SWITCHES} // '') =~ m/Devel::Cover/;     # an instrumented build is ten times slower
plan skip_all => 'run from the distribution' unless -e 't/data/reference.txt';

for my $case ([ 2, 't/data/reference.txt', 'in the plane' ], [ 3, 't/data/reference3.txt', 'in space' ]) {
    my ($dims, $data, $where) = @{$case};
    subtest $where => sub {
        my @field = (qw/x z vx vz/, ($dims == 3 ? qw/y vy/ : ()), qw/mass tmin tmax vfz tilt tilt_end tilt_rate slope slope_slack/);
        my @miss = (qw/miss_x miss_z miss_vx miss_vz/, $dims == 3 ? qw/miss_y miss_vy/ : ());
        my ($made, %want);
        open my $fh, '<', $data or die "cannot read $data: $!";
        while (my $line = <$fh>) {
            $made = $1 if $line =~ m/problems (\d+)/;
            next if $line =~ m/^#/;
            my ($seed, $fuel) = split ' ', $line;
            $want{$seed} = $fuel;
        }
        is(scalar keys %want, 1000, 'there is a reference for each of 1000 seeds');

        my $every = $quick ? 20 : 1;
        my ($print, $tried, $good, $worst, $sum) = (Rocket::Touchdown::Fixed::hash(0), 0, 0, 0, 0);
        for my $seed (0 .. 999) {
            my $solver = Rocket::Touchdown::Solver->new(along => 0, wind => 0, wind_y => 0,
                flight => Rocket::Touchdown::Flight->new(seed => $seed, dimensions => $dims));
            my $raw = $solver->problem(1);
            $print = Rocket::Touchdown::Fixed::hash($print >> 1, @{$raw}{@field});
            next if $seed % $every;
            my $plan = $solver->cold->plan;
            $tried++;
            my $gap = $plan->{fuel} / $want{$seed} - 1;
            my $lands = !grep { abs $plan->{$_} >= 1 } @miss;
            if ($lands && abs $gap < 0.01) { $good++ }
            else { diag sprintf 'seed %d: %.3f%% off, missing by %s', $seed, 100 * $gap, join ' ', map { sprintf '%.2f', $plan->{$_} } @miss }
            $worst = abs $gap if $lands && abs $gap > $worst;
            $sum += $gap;
        }
        is($print, $made, 'they are the same problems the reference was asked');
        cmp_ok($good, '>=', 0.99 * $tried, "$good of $tried are within 1% and land");
        cmp_ok($worst, '<', 0.01, sprintf 'the worst that lands is %.2f%% off, the mean %.3f%%', 100 * $worst, 100 * $sum / $tried);
    };
}

done_testing;
