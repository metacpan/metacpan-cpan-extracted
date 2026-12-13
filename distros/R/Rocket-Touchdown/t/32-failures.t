#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown::Flight;
use Rocket::Touchdown::Solver;

sub flight { return Rocket::Touchdown::Flight->new(@_) }

subtest 'an engine out' => sub {
    for my $engine (1 .. 3) {
        my $f = flight(seed => 4);
        $f->frames(96);
        my $before = $f->state;
        is($before->{engines}, 3, 'there are three');
        $f->input(engine => $engine)->frames(1);
        my $s = $f->state;
        is($s->{engines}, 2, "engine $engine out leaves two");
        is($s->{out}, 1 << ($engine - 1), 'and it is that one');
        is($f->fly->outcome, 'landed', 'and it still lands');
        cmp_ok(abs $f->state->{offset}, '<', 10, 'on the pad');
        cmp_ok($f->problem->{tmax} / 2 ** 32, '<', 442_000, 'for two engines');
    }
};

subtest 'the balance' => sub {
    my $f = flight(seed => 4, drift => 0, downrange => 0, lean => 0, wind => 0, gusts => 0);
    $f->frames(64);
    $f->input(engine => 1);
    $f->frames(160);
    my $s = $f->state;
    cmp_ok($s->{gimbal}, '<', -0.02, 'with the left one out the gimbal leans left, through the middle of the other two');
    cmp_ok(abs $s->{rate}, '<', 0.06, 'and it does not turn');
    my $out = 0;
    for my $seed (1 .. 12) {
        my $g = flight(seed => $seed);
        $g->frames(128);
        $g->input(engine => 3);
        $out++ if $g->fly->outcome eq 'landed';
    }
    cmp_ok($out, '>=', 10, "$out of 12 land without the right one");
};

subtest 'all of them' => sub {
    my $f = flight(seed => 4);
    $f->frames(32);
    $f->input(engine => $_) for 1 .. 3;
    $f->frames(1);
    is($f->state->{engines}, 0, 'none is left');
    my $falling = $f->state->{vz};
    $f->frames(32);
    cmp_ok($f->state->{vz}, '<', $falling - 4, 'and it falls');
    $f->input(engine => 0)->frames(1);
    is($f->state->{engines}, 3, 'and then they are back');
    ok($f->fly->over, 'and it goes on to some end');
};

subtest 'the gimbal' => sub {
    my $f = flight(seed => 4);
    $f->frames(64);
    $f->input(gimbal => 1);
    my $at = $f->state->{gimbal};
    $f->frames(64);
    is($f->state->{gimbal}, $at, 'jammed it does not move');
    is($f->state->{jammed}, 1, 'and it is jammed');
    $f->input(gimbal => 0)->frames(32);
    isnt($f->state->{gimbal}, $at, 'freed it does');
    my $stuck = flight(seed => 6);
    $stuck->frames(100);
    $stuck->input(gimbal => 1)->fly;
    isnt($stuck->outcome, 'landed', 'and jammed for good it is lost');
};

subtest 'the throttle' => sub {
    my $f = flight(seed => 4);
    $f->frames(64);
    $f->input(valve => 1);
    my $at = $f->state->{level};
    $f->frames(48);
    is($f->state->{level}, $at, 'stuck it stays');
    is($f->state->{stuck}, 1, 'and it is stuck');
    my $p = $f->problem;
    is($p->{tmin}, $p->{tmax}, 'and the plan is told there is only that');
    $f->input(valve => 0);
    $f->frames(64);
    isnt($f->state->{level}, $at, 'freed it moves');
    my $empty = flight(seed => 4, fuel => 300);
    $empty->frames(32);
    $empty->input(valve => 1)->fly;
    is($empty->state->{level}, 0, 'and stuck or not, it takes fuel');
};

done_testing;
