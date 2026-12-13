#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown;
use Rocket::Touchdown::Vehicle;

# The physics against closed forms, with nobody flying it.

my $c = Rocket::Touchdown::constants();
my ($g, $ve) = @{$c}{qw/gravity exhaust/};
my $HIGH = 100_000;                         # where there is next to no air

sub near {
    my ($got, $want, $within, $name) = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    ok(abs($got - $want) <= $within, $name) or diag("got $got, wanted $want within $within");
    return;
}

sub vehicle { return Rocket::Touchdown::Vehicle->new(z => $HIGH, @_) }

subtest 'it falls' => sub {
    my $s = vehicle(vx => 30, vz => -10)->step(steps => 256 * 10)->state;
    near($s->{vz}, -10 - $g * 10, 0.02, 'gaining g a second');
    near($s->{z}, $HIGH - 100 - $g * 50, 1, 'and half g t squared');
    near($s->{x}, 300, 0.2, 'and goes on sideways');
    near($s->{pitch}, 0, 1e-4, 'and does not turn');
    is($s->{level}, 0, 'with no fuel there is no thrust');
};

subtest 'it burns' => sub {
    my $v = vehicle(fuel => 5000, level => 1);
    my $s = $v->step(throttle => 1, steps => 256 * 10)->state;
    my $flow = $c->{thrust} / $ve;
    near($s->{fuel}, 5000 - 10 * $flow, 0.01, 'as much as the thrust takes');
    near($s->{vz}, $ve * log(29_000 / (29_000 - 10 * $flow)) - $g * 10, 0.05, 'and gains what the rocket equation says');
    near($s->{mass}, 24_000 + $s->{fuel}, 1e-6, 'the mass falls with the fuel');
    $s = $v->step(throttle => 1, steps => 256 * 30)->state;
    is($s->{fuel}, 0, 'until there is none');
    is($s->{level}, 0, 'and the engines are out');
    is($s->{mass}, 24_000, 'and it weighs what it weighs dry');
};

subtest 'the throttle and the gimbal take their time' => sub {
    my $v = vehicle(fuel => 8000, level => 0.5);
    my ($level, $gimbal) = (0.5, 0);
    my ($fast, $turn) = (0, 0);
    for my $i (1 .. 400) {
        my $s = $v->step(throttle => $i < 200 ? 3 : -3, gimbal => $i < 200 ? 1 : -1)->state;
        $fast = abs($s->{level} - $level) if abs($s->{level} - $level) > $fast;
        $turn = abs($s->{gimbal} - $gimbal) if abs($s->{gimbal} - $gimbal) > $turn;
        ($level, $gimbal) = @{$s}{qw/level gimbal/};
        is($level, 1, 'no more than flat out') if $i == 199;
        near($gimbal, $c->{gimbal_most}, 1e-8, 'nor past the stop') if $i == 199;
    }
    is($level, 0.25, 'no less than a quarter');
    near($gimbal, -$c->{gimbal_most}, 1e-8, 'nor past the other stop');
    near($fast, $c->{throttle_slew} / 256, 1e-8, 'no faster than the throttle slews');
    near($turn, $c->{gimbal_slew} / 256, 1e-8, 'no faster than the gimbal does');
};

subtest 'the gimbal turns it' => sub {
    my $v = vehicle(fuel => 4000, level => 0.6, gimbal => 0.05);
    my $before = $v->state;
    my $s = $v->step(throttle => 0.6, gimbal => 0.05, steps => 26)->state;
    my $spin = -$c->{thrust} * 0.6 * $before->{com} * sin(0.05) / $before->{inertia};
    near($s->{rate}, $spin * 26 / 256, abs($spin) * 0.003, 'at the torque over the inertia, the other way');
    cmp_ok($s->{vx}, '>', 0, 'and the foot is pushed first, the way the gimbal points');
    my $free = vehicle(rate => 0.2)->step(steps => 512)->state;
    near($free->{rate}, 0.2, 1e-4, 'with no torque the rate stays');
    near($free->{pitch}, 0.4, 1e-3, 'and the pitch goes on');
};

subtest 'the mass moves with the fuel' => sub {
    my ($dry, $wet) = map { vehicle(fuel => $_)->state } 0, 8000;
    is($dry->{com}, 11.5, 'dry, the middle of the mass is 11.5 m up');
    near($wet->{com}, (24 * 11.5 + 8 * 8) / 32, 1e-6, 'and lower with fuel below it');
    cmp_ok($wet->{inertia}, '>', $dry->{inertia}, 'and it is harder to turn');
};

subtest 'the air' => sub {
    my $v = Rocket::Touchdown::Vehicle->new(z => 2000, vz => -60);
    my $rho = 1.225 * exp(-2000 / 8500);
    my $drag = $rho * 60 ** 2 * $c->{air_along} / 24_000;
    near($v->step->state->{az}, $drag - $g, 0.01, 'slows it along the body');
    my $tilt = Rocket::Touchdown::Vehicle->new(z => 2000, vz => -60, pitch => 0.1)->step->state;
    cmp_ok($tilt->{rate}, '<', 0, 'turns a lean back, the foot into the flow');
    cmp_ok($tilt->{ax}, '<', 0, 'and pushes it the way it does not lean');
    my $spin = Rocket::Touchdown::Vehicle->new(z => 100, vz => -90, rate => 0.5)->step(steps => 128)->state;
    cmp_ok($spin->{rate}, '<', 0.48, 'damps a turn');
    my $blown = Rocket::Touchdown::Vehicle->new(z => 50)->step(wind => 20)->state;
    my $side = 1.225 * exp(-50 / 8500) * (20 ** 2 * ($c->{air_across} + $c->{air_broad})) / 24_000;
    near($blown->{ax}, $side, 0.01, 'pushes it downwind');
    my $most = sqrt(24_000 * $g / (1.225 * exp(-1000 / 8500) * $c->{air_along}));
    my $fall = Rocket::Touchdown::Vehicle->new(z => 1000, vz => sprintf '%.6f', -$most);
    near($fall->step->state->{az}, 0, 1e-4, 'and at one speed of falling drag is weight');
};

subtest 'the step is short enough' => sub {
    # the same second in steps of 1/256, against a fine integration of the same model in the clear
    my $v = vehicle(fuel => 6000, level => 0.7, gimbal => 0.02, vz => -80);
    my $s = $v->step(throttle => 0.7, gimbal => 0.02, steps => 256)->state;
    my ($x, $z, $vx, $vz, $p, $w, $m) = (0, $HIGH, 0, -80, 0, 0, 30_000);
    my ($T, $n) = (0.7 * $c->{thrust}, 25_600);
    for (1 .. $n) {
        my $fuel = $m - 24_000;
        my $com = 11.5 - 3.5 * $fuel / $m;
        my $I = 1_400_000 + 3 * $fuel + $fuel / $m * 24_000 * 12.25;
        $w += -$T * $com * sin(0.02) / $I / $n;
        $p += $w / $n;
        $vx += $T * sin($p + 0.02) / $m / $n;
        $vz += ($T * cos($p + 0.02) / $m - $g) / $n;
        $x += $vx / $n; $z += $vz / $n;
        $m -= $T / $ve / $n;
    }
    near($s->{x}, $x, 0.005, 'x within 5 mm after a second');
    near($s->{z}, $z, 0.06, 'z within 6 cm');
    near($s->{pitch}, $p, 0.0005, 'pitch within half a milliradian');
};

subtest 'touching down' => sub {
    my %at = (z => 13, fuel => 0);
    my $out = sub { Rocket::Touchdown::Vehicle->new(%at, @_)->state->{outcome} };
    is($out->(vz => -2), 'landed', 'gently, upright, on the pad');
    is($out->(vz => -2, x => 40), 'missed', 'off the pad');
    is($out->(vz => -9), 'hard', 'too fast down');
    is($out->(vz => -1, vx => 3), 'hard', 'too fast across');
    is($out->(vz => -1, pitch => 0.3), 'tipped', 'leaning');
    is($out->(vz => -1, rate => -0.4), 'tipped', 'turning');
    my $flat = Rocket::Touchdown::Vehicle->new(z => 13)->state;
    near($flat->{clearance}, 0, 1e-6, 'the feet are 13 m below the middle of the mass, dry');
    my $lean = Rocket::Touchdown::Vehicle->new(z => 20, pitch => 0.2)->state;
    near($lean->{clearance}, 20 - 13 * cos(0.2) - 6 * sin(0.2), 1e-6, 'leaning, the lower foot is nearer');
    near($lean->{foot_x}, -13 * sin(0.2), 1e-6, 'and the foot of the axis is behind');
};

subtest 'what it will not have' => sub {
    ok(!eval { Rocket::Touchdown::Vehicle->new(colour => 1); 1 }, 'a field there is not');
    like($@, qr/colour is not a field of a vehicle/, 'by name');
    ok(!eval { Rocket::Touchdown::Vehicle->new(x => 'left'); 1 }, 'a word');
    like($@, qr/x is not a number/, 'by name');
    ok(!eval { Rocket::Touchdown::Vehicle::state('Rocket::Touchdown::Vehicle'); 1 }, 'a class for an object');
    like($@, qr/not a Rocket::Touchdown::Vehicle/, 'and says so');
    ok(!eval { Rocket::Touchdown::Vehicle::state(bless {}, 'Other'); 1 }, 'or another object');
    is(Rocket::Touchdown::Vehicle->CLONE_SKIP, 1, 'and no thread gets a copy');
    is(vehicle()->state(1)->{z}, $HIGH * 2 ** 32, 'raw is the integer itself');
};

done_testing;
