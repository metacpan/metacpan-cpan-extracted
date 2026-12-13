#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown;
use Rocket::Touchdown::Solver;

my $c = Rocket::Touchdown::constants();

sub problem {
    return Rocket::Touchdown::Solver->new(
        x => 150, z => 1800, vx => -12, vz => -110, mass => 29_500, fuel => 5500, along => 0, wind => 0, @_);
}

# Everything a plan has to be, whatever it costs.
sub sound {
    my ($solver, $name, %but) = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ($plan, $p) = ($solver->plan, $solver->problem);
    subtest $name => sub {
        is($plan->{status}, $but{status} || 'good', 'its status');
        cmp_ok(abs $plan->{miss_x}, '<', 0.5, 'it ends on the pad');
        cmp_ok(abs $plan->{miss_z}, '<', 0.5, 'and at its height');
        cmp_ok(abs $plan->{miss_vx}, '<', 0.2, 'not drifting');
        cmp_ok(abs $plan->{miss_vz}, '<', 0.2, 'and at the speed asked');
        my %bad;
        my $top = $p->{ $but{reserve} ? 'treserve' : 'tmax' };
        my ($m, $h) = ($p->{mass}, $plan->{tf} / 60);
        for my $k (0 .. 59) {
            my ($ux, $uz, $s) = map { $plan->{$_}[$k] } qw/ux uz sigma/;
            my $u = sqrt($ux ** 2 + $uz ** 2);
            my $mid = $m * exp(-$s * $h / 2 / $c->{exhaust});
            $bad{long}++ if $u > $s + 1e-5;
            $bad{low}++ if $s * $mid < $p->{tmin} * 0.999;
            $bad{high}++ if $s * $mid > $top * 1.003;
            $bad{idle}++ if $u * $mid < $c->{thrust} * $c->{throttle_least};
            $bad{lean}++ if $uz < $s * $plan->{edge}[$k] - 1e-5;
            $m *= exp(-$s * $h / $c->{exhaust});
        }
        for my $k (1 .. 59) {
            $bad{slope}++ if $plan->{z}[$k] < $p->{slope} * abs($plan->{x}[$k]) - $p->{slope_slack} - 0.6;
        }
        is_deeply(\%bad, {}, 'every node is within the thrust, the lean and the glide slope');
        cmp_ok(abs($p->{mass} - $m - $plan->{fuel}), '<', 0.5, 'and the fuel is the fuel of the thrust');
    };
    return $plan;
}

sound(problem()->cold, 'a descent');
sound(problem(x => 0, vx => 0)->cold, 'straight down');
sound(problem(x => -500, z => 2500, vx => 10, vz => -90)->cold, 'from far to the left');
sound(problem(z => 300, vz => -20, x => 20, vx => 3)->cold, 'low and slow');
sound(problem(along => 4.8, across => 8, broad => 20, wind => 8)->cold, 'through the air, in a wind', reserve => 1);

subtest 'the glide slope' => sub {
    # steep enough to be in the way, with lean enough to fly along it
    my %wide = (tilt => 0.7, tilt_end => 0.1, tilt_rate => 0.2, slope_slack => 4, fuel => 8000);
    my $above = sub {
        my ($plan, $slope) = @_;
        my ($worst) = sort { $a <=> $b } map { $plan->{z}[$_] - $slope * abs($plan->{x}[$_]) + 4 } 1 .. 59;
        return $worst;
    };
    for my $case ([ 2.1, 400, 900, 0, -60 ], [ 2.5, 200, 900, 15, -80 ], [ 3.5, 200, 900, 15, -80 ], [ 2.1, -400, 900, 0, -60 ]) {
        my ($slope, $x, $z, $vx, $vz) = @{$case};
        my %from = (%wide, x => $x, z => $z, vx => $vx, vz => $vz);
        my $free = problem(%from, slope => 0, slope_slack => 500)->cold(60, 3000)->plan;
        my $plan = problem(%from, slope => $slope)->cold(60, 3000)->plan;
        is($plan->{status}, 'good', "a slope of $slope from $x: it lands");
        cmp_ok($above->($free, $slope), '<', -1, 'it would have gone below it');
        cmp_ok($above->($plan, $slope), '>', -0.6, 'and does not');
        cmp_ok($plan->{fuel}, '>', $free->{fuel} - 1, 'which is not free');
        cmp_ok($plan->{rows}, '>', 0, 'nodes touch it');
    }
    # from beyond it no plan can keep above it, and every node that can is held
    my $beyond = problem(%wide, x => 200, z => 700, vx => 12, vz => -100, slope => 3, slope_slack => 10)->cold(40, 1500)->plan;
    is($beyond->{rows}, 8, 'at most eight nodes are held');
    is($beyond->{status}, 'good', 'and it still lands');
};

subtest 'warm' => sub {
    my $solver = problem()->cold;
    my $before = $solver->plan;
    # half a second along the plan, a frame at a time
    for my $frame (1 .. 16) {
        my $plan = $solver->plan;
        my $t = 1 / 32;
        my ($ax, $az) = ($plan->{ux}[0], $plan->{uz}[0] - $c->{gravity});
        my $p = $solver->problem;
        my $m = $p->{mass} * exp(-$plan->{sigma}[0] * $t / $c->{exhaust});
        $solver->set(map { sprintf '%s', $_ } x => sprintf('%.6f', $p->{x} + $p->{vx} * $t + $ax * $t * $t / 2),
            z => sprintf('%.6f', $p->{z} + $p->{vz} * $t + $az * $t * $t / 2),
            vx => sprintf('%.6f', $p->{vx} + $ax * $t), vz => sprintf('%.6f', $p->{vz} + $az * $t),
            mass => sprintf('%.6f', $m));
        $solver->warm;
    }
    my $after = sound($solver, 'is still sound');
    my $cold = problem(map { $_ => sprintf '%.6f', $solver->problem->{$_} } qw/x z vx vz mass/)->cold->plan;
    cmp_ok(abs($after->{fuel} - $cold->{fuel}) / $cold->{fuel}, '<', 0.004, 'and costs what a cold one does');
    cmp_ok(abs($before->{fuel} - $after->{fuel} - 29_500 + $solver->problem->{mass}), '<', 12, 'and the two halves add up');
    cmp_ok($after->{evals}, '<', 81, 'for a fifth of the work');
    is($after->{passes}, 4, 'in four passes');
    my $late = problem(z => 3, x => 0, vx => 0, vz => -2)->cold;
    $late->warm(30);
    cmp_ok($late->plan->{tf}, '>=', 0.7, 'a plan that has run out is not shifted past its end');
    ok(!eval { problem()->warm; 1 }, 'nothing to start from is an error');
    like($@, qr/nothing to start warm from/, 'and says so');
};

subtest 'what cannot be done' => sub {
    my $fast = problem(z => 300, vz => -200)->cold->plan;
    is($fast->{status}, 'hard', 'too fast and too low');
    my $short = problem(z => 500, x => 900, vx => 10, vz => -60)->cold->plan;
    is($short->{status}, 'short', 'too far to the side');
    cmp_ok(abs $short->{miss_x}, '<', 900, 'but as near as it could');
    my $dry = problem(fuel => 500)->cold->plan;
    is($dry->{status}, 'dry', 'not enough fuel');
    cmp_ok(abs $dry->{miss_x}, '<', 0.5, 'though the plan is the same plan');
    for my $plan ($fast, $short) {
        cmp_ok($plan->{tf}, '<', 150, 'and it is bounded');
        cmp_ok($plan->{evals}, '<', 420, 'and so is the work');
    }
    my $up = problem(z => 100, vz => 60, vx => 30)->cold->plan;
    is($up->{status}, 'good', 'going up is only a longer way down');
    my $down = problem(z => -5, vz => -3)->cold->plan;
    ok($down->{tf} > 0, 'from below the pad there is still an answer');
    my $heavy = problem(tmin => 300_000, tmax => 310_000, treserve => 310_000, z => 50, vz => -5, x => 0, vx => 0)->cold->plan;
    ok($heavy->{tf} > 0, 'and with more least thrust than weight');
    my $weak = problem(tmin => 50_000, tmax => 100_000, treserve => 100_000)->cold->plan;
    is($weak->{status}, 'hard', 'and with too little thrust to hang on');
};

subtest 'the reserve' => sub {
    # a little faster than the planning limit can stop
    my %fast = (x => 0, vx => 0, z => 1000, vz => -158, mass => 31_000);
    my $within = problem(%fast, treserve => 662_400)->cold->plan;
    my $beyond = problem(%fast, treserve => 720_000)->cold->plan;
    isnt($within->{status}, 'good', 'without it there is no stopping');
    is($beyond->{status}, 'good', 'with it there is');
    my ($most) = sort { $b <=> $a } map { $beyond->{sigma}[$_] / $beyond->{hi}[$_] } 0 .. 59;
    cmp_ok($most, '>', 1, 'and it is used');
};

subtest 'a budget is a budget' => sub {
    for my $evals (10, 60, 200) {
        my $plan = problem(along => 4.8, across => 8, broad => 20)->cold(24, $evals)->plan;
        cmp_ok($plan->{evals}, '<', $evals + 7, "$evals evaluations, and the end of a line search");
    }
    is(problem()->cold(7, 1000)->plan->{passes}, 7, 'seven passes');
};

subtest 'the interface' => sub {
    my $solver = problem();
    ok(!eval { $solver->plan; 1 }, 'no plan before it is solved');
    like($@, qr/nothing has been solved/, 'and says so');
    ok(!eval { problem(colour => 3); 1 }, 'a problem has no colour');
    like($@, qr/colour is not a field of a problem/, 'and says so');
    ok(!eval { $solver->set(z => 'high'); 1 }, 'nor is a height a word');
    is($solver->problem->{z}, 1800, 'the problem as numbers');
    is($solver->problem(1)->{z}, 1800 * 2 ** 32, 'and raw');
    is($solver->cold, $solver, 'solving returns the solver');
    is($solver->plan(1)->{tf}, int($solver->plan->{tf} * 2 ** 32 + 0.5), 'and so does a plan go raw');
    is(scalar @{ $solver->plan->{x} }, 61, '61 nodes');
    is(scalar @{ $solver->plan->{ux} }, 60, '60 intervals');
    is(Rocket::Touchdown::Solver->CLONE_SKIP, 1, 'and no thread gets a copy');
    my $of = Rocket::Touchdown::Solver->new;
    cmp_ok($of->problem->{z}, '>', 1000, 'left alone it is the start of seed 1');
};

done_testing;
