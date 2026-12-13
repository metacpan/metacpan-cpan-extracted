#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown::Flight;

sub flight { return Rocket::Touchdown::Flight->new(@_) }

my $DEGREE = 3.14159265358979 / 180;

subtest 'by hand' => sub {
    my $f = flight(seed => 3);
    $f->frames(32);
    $f->input(manual => 1);
    my $s = $f->state;
    is($s->{manual}, 1, 'it is in the viewer\'s hands');
    is($s->{stick}, 0, 'upright');
    is($s->{thrust}, $s->{level}, 'and the throttle is left where it was');
    $f->input(stick => 8)->input(thrust => 0.8);
    $f->frames(80);
    $s = $f->state;
    cmp_ok(abs($s->{pitch} - 8 * $DEGREE), '<', 1.5 * $DEGREE, 'it leans as it is asked');
    cmp_ok(abs($s->{level} - 0.8), '<', 1e-6, 'and burns as it is asked');
    cmp_ok($f->plan->{evals}, '>', 0, 'the plan goes on being solved');
    is($f->plan->{status}, 'good', 'and is advice');
    $f->input(manual => 0);
    $f->frames(1);
    $s = $f->state;
    is($s->{manual}, 0, 'handed back');
    cmp_ok($s->{evals}, '>', 60, 'the guidance starts again from cold');
    is($f->fly->outcome, 'landed', 'and lands it');
};

subtest 'near the ground' => sub {
    my $f = flight(seed => 3);
    $f->frames(1) until $f->state->{final};
    $f->input(manual => 1)->input(thrust => 1);
    $f->frames(40);
    is($f->state->{final}, 0, 'taken in the last second it is not the last second any more');
    cmp_ok($f->state->{vz}, '>', 0, 'and it can be flown away');
    $f->input(manual => 1);
    is($f->state->{thrust}, $f->state->{level}, 'taking what is taken changes the levers and nothing else');
    $f->input(manual => 0);
    is($f->fly->outcome, 'landed', 'and handed back it comes down again');
};

subtest 'left alone' => sub {
    my $f = flight(seed => 8);
    $f->frames(10);
    $f->input(manual => 1)->input(thrust => 0.25)->fly;
    isnt($f->outcome, 'landed', 'nobody lands it');
};

subtest 'away' => sub {
    my $off = flight(seed => 8, fuel => 8000, height => 5000, speed => 0, drift => 60, downrange => 1000, wind => 40);
    $off->input(manual => 1)->input(stick => 20)->input(thrust => 0.5)->fly;
    is($off->outcome, 'gone', 'flown off it is gone');
    cmp_ok($off->state->{x}, '>', 12_000, 'beyond twelve kilometres');
    my $up = flight(seed => 8, fuel => 8000, height => 5000, speed => 0, drift => 0, downrange => 0, wind => 0);
    $up->input(manual => 1)->input(thrust => 1)->fly;
    is($up->outcome, 'gone', 'and so it is flown up');
    cmp_ok($up->state->{z}, '>', 11_999, 'above twelve kilometres');
    cmp_ok(abs $up->state->{x}, '<', 5000, 'and not only off');
};

done_testing;
