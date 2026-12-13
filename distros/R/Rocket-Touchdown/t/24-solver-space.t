#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown;
use Rocket::Touchdown::Flight;
use Rocket::Touchdown::Solver;

# The solver in space: against itself in the plane, and against what any plan has to be.

my $S = 'Rocket::Touchdown::Solver';
my $c = Rocket::Touchdown::constants();

sub six { return map { sprintf '%.6f', $_ } @_ }

subtest 'a problem in a plane, whichever way that is' => sub {
    my $worst = 0;
    for my $seed (1 .. 12) {
        my $flat = $S->new(flight => Rocket::Touchdown::Flight->new(seed => $seed), along => 0, wind => 0);
        my $p = $flat->problem;
        my $want = $flat->cold->plan;
        for my $way (0, 0.9, 2.2, 4) {
            my ($cos, $sin) = (cos $way, sin $way);
            my ($x, $y, $vx, $vy) = six($p->{x} * $cos, $p->{x} * $sin, $p->{vx} * $cos, $p->{vx} * $sin);
            my $got = $S->new(flight => Rocket::Touchdown::Flight->new(seed => $seed, dimensions => 3), along => 0, wind => 0, wind_y => 0,
                mass => six($p->{mass}), fuel => six($p->{fuel}), z => six($p->{z}), vz => six($p->{vz}), x => $x, y => $y, vx => $vx, vy => $vy)->cold->plan;
            my $off = abs($got->{fuel} / $want->{fuel} - 1);
            $worst = $off if $off > $worst;
            is($got->{status}, 'good', "seed $seed turned by $way lands") if $off > 0.003;
        }
    }
    cmp_ok($worst, '<', 0.003, sprintf 'burns what it burns in the plane, within %.3f%%', 100 * $worst);
};

subtest 'sound' => sub {
    my %bad;
    for my $seed (20 .. 40) {
        my $solver = $S->new(flight => Rocket::Touchdown::Flight->new(seed => $seed, dimensions => 3), along => 0, wind => 0, wind_y => 0);
        my ($plan, $p) = ($solver->cold->plan, $solver->problem);
        is($plan->{status}, 'good', "seed $seed is solved") or next;
        is($p->{dimensions}, 3, 'in space') if $seed == 20;
        my ($m, $h) = ($p->{mass}, $plan->{tf} / 60);
        $bad{miss}++ if grep { abs $plan->{$_} > 0.5 } qw/miss_x miss_y miss_z miss_vx miss_vy miss_vz/;
        for my $k (0 .. 59) {
            my ($ux, $uy, $uz, $sigma) = map { $plan->{$_}[$k] } qw/ux uy uz sigma/;
            my $u = sqrt($ux ** 2 + $uy ** 2 + $uz ** 2);
            my $mid = $m * exp(-$sigma * $h / 2 / $c->{exhaust});
            $bad{long}++ if $u > $sigma + 1e-5;
            $bad{low}++ if $sigma * $mid < $p->{tmin} * 0.999;
            $bad{high}++ if $sigma * $mid > $p->{treserve} * 1.003;
            $bad{lean}++ if $uz < $sigma * $plan->{edge}[$k] - 1e-5;
            $m *= exp(-$sigma * $h / $c->{exhaust});
        }
        for my $k (1 .. 59) {
            $bad{slope}++ if $plan->{z}[$k] < $p->{slope} * sqrt($plan->{x}[$k] ** 2 + $plan->{y}[$k] ** 2) - $p->{slope_slack} - 0.6;
        }
    }
    is_deeply(\%bad, {}, 'every bound is kept');
};

subtest 'the glide slope is a cone' => sub {
    my %wide = (dimensions => 3, tilt => 0.7, tilt_end => 0.1, tilt_rate => 0.2, slope_slack => 4, fuel => 8000,
        mass => 29_500, along => 0, wind => 0, wind_y => 0);
    my $lowest = sub { my ($plan, $slope) = @_;
        my ($low) = sort { $a <=> $b } map { $plan->{z}[$_] + 4 - $slope * sqrt($plan->{x}[$_] ** 2 + $plan->{y}[$_] ** 2) } 1 .. 59;
        return $low };
    for my $way (0.3, 1.1, 2.5, 3.9, 5.6) {
        my ($x, $y) = six(600 * cos $way, 600 * sin $way);
        my ($vx, $vy) = six(40 * cos($way + 1), 40 * sin($way + 1));        # and not straight in
        my %from = (%wide, x => $x, y => $y, z => 700, vx => $vx, vy => $vy, vz => -60);
        my $free = $S->new(%from, slope => 0, slope_slack => 500)->cold(60, 3000)->plan;
        my $solver = $S->new(%from, slope => 0.9)->cold(60, 3000);
        my $plan = $solver->plan;
        is($plan->{status}, 'good', "from $way round: it lands");
        cmp_ok($lowest->($free, 0.9), '<', -1, 'it would have gone below it');
        cmp_ok($lowest->($plan, 0.9), '>', -1, 'and does not');
        cmp_ok($plan->{rows}, '>', 0, 'held by planes');
        cmp_ok($plan->{fuel}, '>', $free->{fuel} - 1, 'which costs something');
    }
};

subtest 'what cannot be' => sub {
    my $fast = $S->new(dimensions => 3, z => 200, vz => -200, x => 0, y => 40)->cold->plan;
    is($fast->{status}, 'hard', 'too fast');
    my $far = $S->new(dimensions => 3, z => 300, vz => -60, x => 0, y => 900, vx => 0, vy => 0)->cold->plan;
    is($far->{status}, 'short', 'too far');
    cmp_ok(abs($far->{miss_y}) + abs $far->{miss_vy}, '>', 1, 'short of it, or drifting, that way');
    cmp_ok(abs($far->{miss_x}) + abs $far->{miss_vx}, '<', 1, 'and no other');
    my $down = $S->new(dimensions => 3, x => 0, y => 0, vx => 0, vy => 0, wind => 0, wind_y => 0, along => 0)->cold->plan;
    is($down->{status}, 'good', 'straight down has no way to lean');
    ok(!(grep { abs > 1e-6 } @{ $down->{ux} }, @{ $down->{uy} }), 'and does not');
};

subtest 'air, and wind' => sub {
    my %still = (dimensions => 3, x => 0, y => 0, vx => 0, vy => 0, wind => 0);
    my $none = $S->new(%still, wind_y => 0)->cold->plan;
    my $blown = $S->new(%still, wind_y => 20)->cold->plan;
    my $flat = $S->new(x => 0, vx => 0, wind => 20)->cold->plan;
    cmp_ok($none->{fuel}, '<', $S->new(%still, wind_y => 0, along => 0)->cold->plan->{fuel}, 'the air brakes it');
    cmp_ok($blown->{uy}[5], '<', -0.1, 'and the wind is leant on');
    cmp_ok(abs($blown->{fuel} / $flat->{fuel} - 1), '<', 0.003, 'at what that costs in the plane');
};

done_testing;
