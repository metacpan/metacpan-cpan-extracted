#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown;
use Rocket::Touchdown::Vehicle;

# The rigid body in space: against the one in the plane, against itself turned about
# the vertical, and against what a body that nothing pushes has to keep.

my $HIGH = 100_000;
my $V = 'Rocket::Touchdown::Vehicle';

sub near {
    my ($got, $want, $within, $name) = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    ok(abs($got - $want) <= $within, $name) or diag("got $got, wanted $want within $within");
    return;
}

sub length_of { my $sum = 0; $sum += $_ ** 2 for @_; return sqrt $sum }

subtest 'in the plane it is the one in the plane' => sub {
    for my $type (map { $_->{name} } Rocket::Touchdown::vehicles()) {
        my @at = (type => $type, z => 900, x => 40, vx => 12, vz => -80, pitch => 0.15, rate => -0.05, fuel => 300, level => 0.6);
        my ($flat, $space) = ($V->new(@at), $V->new(@at, dimensions => 3));
        for my $v ($flat, $space) { $v->step(throttle => 0.8, gimbal => 0.02, wind => 9, steps => 512) }
        my ($f, $s) = ($flat->state, $space->state);
        near($s->{$_}, $f->{$_}, 2e-3 * (1 + abs $f->{$_}), "$type: $_") for qw/x z vx vz pitch rate fuel level gimbal clearance foot_x/;
        is($s->{y}, 0, "$type: and it stays there");
        is($s->{crosspitch}, 0, "$type: upright the other way");
    }
};

subtest 'turned about the vertical it is itself turned' => sub {
    my ($c, $s) = (cos 0.7, sin 0.7);
    my @at = (type => 'hopper', dimensions => 3, z => 500, vz => -40, fuel => 400, level => 0.5);
    my $one = $V->new(@at, x => 30, vx => 9)->step(throttle => 0.5, wind => 12, steps => 400)->state;
    my $two = $V->new(@at, map({ sprintf '%.6f', $_ } ()), x => sprintf('%.6f', 30 * $c), y => sprintf('%.6f', 30 * $s),
        vx => sprintf('%.6f', 9 * $c), vy => sprintf('%.6f', 9 * $s))
        ->step(throttle => 0.5, wind => sprintf('%.6f', 12 * $c), crosswind => sprintf('%.6f', 12 * $s), steps => 400)->state;
    near($two->{x}, $one->{x} * $c, 0.001, 'across');
    near($two->{y}, $one->{x} * $s, 0.001, 'and away');
    near($two->{z}, $one->{z}, 0.001, 'as high');
    near($two->{axis}[2], $one->{axis}[2], 1e-5, 'leaning as much');
    near($two->{axis}[1] * $c, $two->{axis}[0] * $s, 1e-5, 'the way it was turned');
};

subtest 'left alone' => sub {
    my $v = $V->new(dimensions => 3, z => $HIGH, rate => 0.3, crossrate => -0.2, roll => 0.1, pitch => 0.4, crosspitch => -0.3);
    my $was = $v->state;
    my $s = $v->step(steps => 256 * 4)->state;
    near(length_of(@{ $s->{axis} }), 1, 1e-6, 'the axis is as long as it was');
    near(length_of(@{ $s->{$_} }), 1, 1e-6, "and so is $_") for qw/body_x body_y nozzle/;
    near($s->{axis}[0] * $s->{body_x}[0] + $s->{axis}[1] * $s->{body_x}[1] + $s->{axis}[2] * $s->{body_x}[2], 0, 1e-6, 'square to one another');
    cmp_ok(abs $s->{roll}, '<', 0.01, 'the roll thrusters stop it rolling');
    my $still = $V->new(dimensions => 3, z => $HIGH, rate => 0.3, pitch => 0.4)->step(steps => 1024)->state;
    near($still->{rate}, 0.3, 1e-5, 'a turn goes on');
    near(atan2($still->{axis}[0], $still->{axis}[2]), 0.4 + 0.3 * 4, 1e-3, 'as far as it would');
    my $lean = $V->new(dimensions => 3, pitch => 0.2, crosspitch => 0.1)->state;
    near($lean->{pitch}, 0.2, 1e-4, 'it leans as it is asked to');
    near($lean->{crosspitch}, 0.1, 1e-4, 'both ways');
};

subtest 'engines' => sub {
    my $askew = $V->new(type => 'lander', dimensions => 3, z => $HIGH, fuel => 3000, level => 1, out => 1)->step(throttle => 1, steps => 64)->state;
    cmp_ok($askew->{rate}, '<', 0, 'one out at a corner turns it towards that corner');
    cmp_ok($askew->{crossrate}, '<', 0, 'both ways');
    near($askew->{rate}, $askew->{crossrate}, 1e-4, 'the same');
    my $turned = $V->new(type => 'lander', dimensions => 3, z => $HIGH, fuel => 3000, level => 1)
        ->step(throttle => 1, gimbal => 0.05, crossgimbal => 0.1, steps => 128)->state;
    cmp_ok($turned->{rate}, '<', 0, 'a gimbal turns it');
    cmp_ok($turned->{crossrate}, '<', $turned->{rate}, 'the more for more');
    cmp_ok($turned->{ax}, '>', 0, 'and pushes');
    cmp_ok($turned->{ay}, '>', $turned->{ax}, 'likewise');
};

subtest 'held' => sub {
    for my $type (map { $_->{name} } Rocket::Touchdown::vehicles()) {
        my $c = Rocket::Touchdown::constants($type);
        my $v = $V->new(type => $type, dimensions => 3, z => $HIGH, fuel => $c->{fuel_most} / 2, level => 0.6);
        my $s = $v->hold(pitch => 0.12, crosspitch => -0.08, lift => 10.5, steps => 256 * 9)->state;
        near($s->{pitch}, 0.12, 0.006, "$type leans");
        near($s->{crosspitch}, -0.08, 0.006, "$type leans away");
        near($s->{az} + $c->{gravity}, 10.5, 0.1, "$type lifts as it is asked");
    }
    my $none = $V->new(dimensions => 3, z => $HIGH, gimbal => 0.05, gimbal_y => 0.05);
    my $s = $none->hold(pitch => 0.5, lift => 10, steps => 512)->state;
    is_deeply([ @{$s}{qw/gimbal gimbal_y/} ], [ 0, 0 ], 'with nothing to steer by the gimbal is centred');
    my $there = $V->new(dimensions => 3, z => $HIGH, fuel => 4000, level => 0.6);
    near($there->hold(lift => 10, steps => 64)->state->{pitch}, 0, 1e-6, 'and what is there stays there');
};

subtest 'touching down' => sub {
    my %at = (dimensions => 3, z => 13, fuel => 0);
    my $out = sub { return $V->new(%at, @_)->state->{outcome} };
    is($out->(vz => -2), 'landed', 'gently, upright, on the pad');
    is($out->(vz => -2, x => 12, y => -12), 'missed', 'off the pad, which is round');
    is($out->(vz => -2, x => 10, y => -10), 'landed', 'or not');
    is($out->(vz => -9), 'hard', 'too fast down');
    is($out->(vz => -1, vx => 1.6, vy => 1.6), 'hard', 'too fast across');
    is($out->(vz => -1, pitch => 0.11, crosspitch => 0.11), 'tipped', 'leaning');
    is($out->(vz => -1, rate => 0.13, crossrate => 0.13), 'tipped', 'turning');
    my $lean = $V->new(dimensions => 3, z => 20, pitch => 0.2, crosspitch => 0.2)->state;
    my $slant = length_of(@{ $lean->{axis} }[ 0, 1 ]);
    near($lean->{clearance}, 20 - 13 * $lean->{axis}[2] - 6 * $slant, 1e-5, 'the lower foot is the nearer');
    near($lean->{foot_y}, -13 * $lean->{axis}[1], 1e-5, 'and the foot of the axis is behind');
};

subtest 'what it will not have' => sub {
    for my $bad ([ [ dimensions => 4 ], qr/the dimensions are 2 or 3/ ], [ [ type => 'glider' ], qr/there is no glider to fly/ ],
                 [ [ type => undef ], qr/there is no name to fly/ ], [ [ roll => 'x' ], qr/roll is not a number/ ]) {
        ok(!eval { $V->new(@{ $bad->[0] }); 1 }, "not $bad->[0][0]");
        like($@, $bad->[1], 'and it says why');
    }
    ok(!eval { $V->new->step(sail => 1); 1 }, 'nor anything to fly with');
    like($@, qr/sail is nothing to fly with/, 'by name');
};

done_testing;
