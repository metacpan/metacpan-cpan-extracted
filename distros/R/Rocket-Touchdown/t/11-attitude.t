#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown;
use Rocket::Touchdown::Vehicle;

# The controller alone: hold a lean, hold a lift.

my $c = Rocket::Touchdown::constants();
my $HIGH = 100_000;

sub response {
    my ($to, %with) = @_;
    my $v = Rocket::Touchdown::Vehicle->new(z => $HIGH, fuel => 4000, level => 0.6, %{ delete $with{from} || {} });
    my @pitch;
    for (1 .. 256 * 6) {
        $v->hold(pitch => $to, lift => $with{lift} // 9.8);
        my $s = $v->state;
        push @pitch, $s->{pitch};
        $with{each}->($s) if $with{each};
    }
    return ($v, @pitch);
}

subtest 'a turn of ten degrees' => sub {
    my ($gimbal, $slew, $was) = (0, 0, 0);
    my ($v, @pitch) = response(0.174533, each => sub {
        my $now = $_[0]{gimbal};
        $gimbal = abs $now if abs $now > $gimbal;
        $slew = abs($now - $was) if abs($now - $was) > $slew;
        $was = $now;
    });
    my ($most) = sort { $b <=> $a } @pitch;
    cmp_ok($most, '<', 0.174533 * 1.08, 'it goes past by less than a twelfth');
    my ($there) = grep { $pitch[$_] > 0.174533 * 0.9 } 0 .. $#pitch;
    cmp_ok($there / 256, '<', 2.6, 'it is nine tenths there in two and a half seconds');
    cmp_ok(abs($pitch[-1] - 0.174533), '<', 0.004, 'and settles');
    cmp_ok($gimbal, '<=', $c->{gimbal_most} + 1e-8, 'within the gimbal');
    cmp_ok($slew, '<=', $c->{gimbal_slew} / 256 + 1e-8, 'and its slew');
};

subtest 'the other way, from a lean and a spin' => sub {
    my (undef, @pitch) = response(-0.1, from => { pitch => 0.2, rate => 0.1 });
    cmp_ok(abs($pitch[-1] + 0.1), '<', 0.004, 'it gets there');
    my ($least) = sort { $a <=> $b } @pitch;
    cmp_ok($least, '>', -0.13, 'without going far past');
};

subtest 'the lift' => sub {
    my ($v) = response(0.15, lift => 12);
    my $s = $v->state;
    cmp_ok(abs($s->{az} + $c->{gravity} - 12), '<', 0.05, 'is what was asked, leaning or not');
    my $flat = Rocket::Touchdown::Vehicle->new(z => $HIGH, fuel => 4000, level => 0.6, pitch => 1.5);
    cmp_ok($flat->hold(pitch => 0, lift => 30, steps => 200)->state->{level}, '<=', 1, 'and no more than there is, lying flat');
};

subtest 'with nothing to steer by' => sub {
    my $v = Rocket::Touchdown::Vehicle->new(z => $HIGH, gimbal => 0.05);
    is($v->hold(pitch => 0.5, lift => 10, steps => 512)->state->{gimbal}, 0, 'the gimbal is centred');
};

done_testing;
