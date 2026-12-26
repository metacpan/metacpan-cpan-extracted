#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown::Flight;
use Rocket::Touchdown::View;

my $V = 'Rocket::Touchdown::View';

sub seen {
    my ($frames, %start) = @_;
    my $flight = Rocket::Touchdown::Flight->new(%start);
    my $view = $V->new(flight => $flight);
    for (1 .. $frames) { $flight->frames(1) or last; $view->update }
    return ($flight, $view);
}

# Until something is so, after some things are put in.
sub seen_until {
    my ($is, $start, @put) = @_;
    my $flight = Rocket::Touchdown::Flight->new(%{$start});
    my $view = $V->new(flight => $flight);
    $flight->input(@{$_}) for @put;
    do { $flight->frames(1); $view->update } until $is->($view->state) || $flight->over;
    return $view;
}

sub gauge { my ($view, $name) = @_; return (grep { $_->{name} eq $name } $view->gauges)[0] }

subtest 'before it begins' => sub {
    my (undef, $view) = seen(0, seed => 2);
    is($view->says, 'ready', 'it is ready');
    is_deeply($view->plan, [], 'with no plan yet');
    is(scalar @{ $view->trail }, 1, 'a trail of one place');
    is_deeply($view->ghosts, [], 'nothing given up');
    is($view->moved, 0, 'nothing moved');
};

subtest 'flying' => sub {
    my ($flight, $view) = seen(200, seed => 2, wind => 12);
    is(scalar @{ $view->plan }, 61, 'the plan is 61 points');
    my ($first, $last) = @{ $view->plan }[ 0, -1 ];
    cmp_ok(abs($first->[1] - $view->state->{altitude}), '<', 6, 'from where it is');
    cmp_ok(abs($last->[1] - 2), '<', 1, 'to just above the pad');
    ok(!(grep { $_->[2] < 0 || $_->[2] > 1 } @{ $view->plan }), 'and how hard the engines work, a share');
    is(scalar @{ $view->trail }, 26, 'the trail has a place every eighth frame');
    is(scalar @{ $view->ghosts }, 6, 'six plans are remembered');
    cmp_ok($view->moved, '>', 0, 'and it has moved');
    like($view->says, qr/^(on plan: \d+ kg, [\d.]+ s|the plan )/, 'it says how it goes');
    is_deeply([ map { $_->{name} } $view->gauges ], [qw/altitude velocity fuel throttle togo lean wind replan/], 'the gauges');
    for my $gauge ($view->gauges) {
        ok($gauge->{share} >= 0 && $gauge->{share} <= 1, "$gauge->{name} is a share of something");
        like($gauge->{text}, qr/^[+-]?[\d.]+$/, 'and a text');
    }
    my $steady = (seen(200, seed => 2, wind => 0, gusts => 0))[1];
    cmp_ok($view->moved, '>', $steady->moved, 'the wind moves it');
};

subtest 'what the view does to a flight' => sub {
    my ($watched) = seen(300, seed => 8);
    my $alone = Rocket::Touchdown::Flight->new(seed => 8);
    $alone->frames(300);
    is($watched->hash, $alone->hash, 'is nothing');
};

subtest 'what it says' => sub {
    my ($flight, $view) = seen(1, seed => 3, height => 300, speed => 200);
    is($view->says, 'no plan stops in time', 'too fast');
    ($flight, $view) = seen(1, seed => 3, fuel => 500);
    like($view->says, qr/^the plan needs \d+ kg and there is not enough$/, 'too dry');
    is(gauge($view, 'fuel')->{warn}, 1, 'and the gauge says so');
    ($flight, $view) = seen(1, seed => 3, height => 500, downrange => 900, drift => 5, speed => 60);
    like($view->says, qr/^the plan falls \d+ m short of the pad$/, 'too far');
    ($flight, $view) = seen(1, seed => 3, height => 330, downrange => 0, drift => 40, speed => 60, lean => 0, wind => 0, gusts => 0);
    like($view->says, qr/^the plan (arrives drifting|falls \d+ m short of the pad)$/, 'too much drift');
    ($flight, $view) = seen(1, seed => 3, height => 400, downrange => 1000, drift => 0, speed => 100, lean => 0, wind => 0, gusts => 0);
    is($view->says, 'the plan arrives drifting', 'and when it is only that');
    ($flight, $view) = seen(60, seed => 3);
    $flight->input(manual => 1)->input(stick => -6)->input(thrust => 0.5);
    $flight->frames(1);
    $view->update;
    is($view->says, 'by hand: lean -6, throttle 50%', 'by hand');
    is_deeply([ $view->faults ], [], 'nothing is broken');
    $flight->input($_->[0], $_->[1]) for [ engine => 1 ], [ engine => 3 ], [ gimbal => 1 ], [ valve => 1 ];
    $flight->frames(1);
    $view->update;
    is_deeply([ $view->faults ], [ 'engine 1 out', 'engine 3 out', 'gimbal jammed', 'throttle stuck' ], 'and then it is');
};

subtest 'the end' => sub {
    my ($flight, $view) = seen(9999, seed => 3);
    is($flight->outcome, 'landed', 'down');
    like($view->says, qr/^LANDED, [\d.]+ m from the centre at [\d.]+ m\/s, \d+ kg left; burned \d+, planned \d+$/, 'it says how it was');
    is_deeply($view->plan, [], 'there is no plan any more');
    is_deeply([ @{ gauge($view, 'togo') }{qw/text unit/} ], [ 'final', '' ], 'nor time to go');
    is_deeply([ $view->aim ], [], 'nor anywhere it is going');
    is($view->ignition, undef, 'nor anything to light');
    my $ends = sub {
        my ($flight, $view) = seen(0, @_);
        $flight->frames(30000);
        $view->update;
        return $view->says;
    };
    like($ends->(seed => 3, height => 300, speed => 200), qr/^CRASHED: too fast, /, 'hard');
    like($ends->(seed => 3, height => 150, speed => 20, lean => 30, fuel => 100, downrange => 0, drift => 0), qr/^CRASHED: /, 'or falling');
    like($ends->(seed => 3, height => 100, downrange => 0, drift => 20, speed => 20, lean => 0, wind => 0, gusts => 0), qr/^CRASHED: too fast, 9\d/, 'or short');
    my $crash = (seen(9999, seed => 3, height => 300, speed => 200))[1];
    is_deeply($crash->plan, [], 'nor is there after a crash');
    $view->reset($flight);
    is(scalar @{ $view->ghosts }, 0, 'seen afresh there is nothing behind it');
};

subtest 'the last of it' => sub {
    my ($flight, $view) = seen(0, seed => 3);
    do { $flight->frames(1); $view->update } until $view->state->{final};
    is($view->says, 'final descent', 'the final descent');
    is(scalar @{ $view->plan }, 61, 'has a plan still');
    cmp_ok(abs $view->plan->[-1][1], '<', 1, 'down to the ground');
    my ($warned) = grep { $_->{name} eq 'velocity' } $view->gauges;
    is($warned->{warn}, 0, 'it is not too fast');
    my $fast = seen_until(sub { $_[0]{altitude} < 40 }, { seed => 3, height => 300, speed => 200 });
    is(gauge($fast, 'velocity')->{warn}, 1, 'but if it were, it would say so');
    my $blown = seen_until(sub { $_[0]{altitude} < 40 }, { seed => 3, wind => 40 });
    is(gauge($blown, 'wind')->{warn}, 1, 'and if it were blown about');
    my $hand = seen_until(sub { $_[0]{altitude} < 45 }, { seed => 3, height => 120, speed => 30 }, [ manual => 1 ], [ stick => 20 ], [ thrust => 0.3 ]);
    is(gauge($hand, 'lean')->{warn}, 1, 'or leant over');
    my $up = seen_until(sub { $_[0]{vz} > 5 }, { seed => 3, height => 900, speed => 10 }, [ manual => 1 ], [ thrust => 1 ]);
    is(gauge($up, 'throttle')->{warn}, 1, 'or flat out');
    is(gauge($up, 'velocity')->{share}, 0, 'going up is no share of going down');
    like(gauge($up, 'velocity')->{text}, qr/^-\d/, 'and says so');
    my $down = seen_until(sub { $_[0]{outcome} ne 'flying' }, { seed => 3, height => 300, speed => 200 });
    is(gauge($down, 'altitude')->{text}, '0', 'and no height is less than none');
    is(gauge(seen_until(sub { 1 }, { seed => 3, fuel => 100 }), 'fuel')->{warn}, 1, 'little fuel is marked');
    my $kicked = seen_until(sub { $_[0]{frame} > 60 }, { seed => 3, height => 500, downrange => 0 }, [ wind => 40 ], [ kick => 40 ], [ gusts => 1 ]);
    cmp_ok($kicked->moved, '>', 0, 'a plan that is blown about moves');
    cmp_ok(gauge(seen_until(sub { $_[0]{outcome} ne 'flying' }, { seed => 3, height => 300, speed => 200 }), 'replan')->{warn}, '==', 1, 'and one that jumps is marked');
};

subtest 'one plan against another' => sub {
    my $between = $V->can('between');
    my @line = map { [ 0, 100 - $_, 0 ] } 0 .. 50;
    cmp_ok(abs($between->(\@line, [ map { [ 7, 99.5 - $_, 0 ] } 0 .. 60 ]) - 7), '<', 1e-6, 'seven metres over all along is seven metres');
    cmp_ok(abs($between->(\@line, [ map { [ 3, 99.5 - $_, 0, 0, 4 ] } 0 .. 60 ]) - 5), '<', 1e-6, 'whichever way that is');
    is($between->(\@line, [ [ 3, 120, 0 ], [ 0, 90, 0 ] ]), 3, 'above where it began it is as where it began');
    is($between->(\@line, [ [ 9, 0, 0 ] ]), 0, 'and below where it ended there is nothing to say');
    is($between->([ [ 0, 50, 0 ], [ 0, 60, 0 ], [ 0, 40, 0 ] ], [ [ 2, 55, 0 ] ]), 2, 'nor does one that goes up first upset it');
    is($between->([ [ 0, 50, 0 ], [ 0, 60, 0 ] ], [ [ 2, 70, 0 ] ]), 2, 'nor does one that only goes up');
    is($between->([], [ [ 2, 70, 0 ] ]), 0, 'as there is with none before it');
    ok(!eval { $between->([ (\@line) x 62 ], []); 1 }, 'a plan has an end');
    like($@, qr/no more than 61 points/, 'and it says so');
    for my $bad ([ 3 ], [ {} ], [ undef ]) {
        ok(!eval { $between->($bad, []); 1 }, 'and points');
        like($@, qr/a point is a list/, 'which are lists');
    }
    my @gap;
    $#gap = 1;
    ok(!eval { $between->(\@gap, []); 1 }, 'all of them');
    my ($flight, $stuck) = seen(40, seed => 2);
    $flight->input(valve => 1);
    $flight->frames(1);
    $stuck->update;
    is_deeply([ grep { $_->[2] != 1 } @{ $stuck->plan } ], [], 'with a throttle that is stuck there is one place to be');
    is($stuck->plan, $stuck->plan, 'and the points are worked out once');
};

subtest 'where it is going, and when' => sub {
    my ($flight, $view) = seen(200, seed => 2, wind => 12);
    my $s = $view->state;
    cmp_ok(abs($view->apart - $s->{tf} / 60), '<', 1e-12, 'the points of the plan are a sixtieth of it apart');
    is_deeply([ $view->aim ], [ @{ $view->plan->[-1] }[ 0, 4 ] ], 'it is going where the plan ends');
    my $burn = $view->ignition;
    my ($at) = grep { $view->plan->[$_][0] == $burn->{x} } 0 .. 60;
    is($view->plan->[$at][1], $burn->{z}, 'the burn begins at a point of the plan');
    cmp_ok($view->plan->[$at][2], '>=', 0.5, 'where the engines work');
    cmp_ok($view->plan->[ $at - 1 ][2], '<', 0.5, 'and had idled');
    cmp_ok(abs($burn->{in} - $at * $view->apart), '<', 1e-9, 'so long from now');
    my $late = seen_until(sub { $_[0]{tf} < 3 }, { seed => 2 });
    is($late->ignition, undef, 'what is about to be, or has been, is not said');
};

subtest 'how it has been' => sub {
    my ($flight, $view) = seen(100, seed => 2);
    my $past = $view->past;
    is_deeply([ map { $_->[0] } @{$past} ], [ map { $_ / 8 } 0 .. 25 ], 'a moment is kept every fourth frame');
    cmp_ok(abs($past->[0][1] - 1 / 3), '<', 1e-6, 'with the throttle then');
    my $fuel = $view->history(2, 4, 1);
    is(scalar @{$fuel}, 4, 'and the gauges');
    ok($fuel->[0] > $fuel->[3], 'as they were');
    cmp_ok(abs($fuel->[3] - gauge($view, 'fuel')->{share}), '<', 1e-3, 'up to now');
    is(scalar @{ $view->history(0, 100, 5) }, 6, 'or one in so many');
    is_deeply($view->history(0, 2, 4), [ @{ $view->history(0, 26, 1) }[ 20, 24 ] ], 'the same ones whichever is the last');
    for my $bad ([ 8, 1, 1 ], [ -1, 1, 1 ], [ 0, 1, 0 ]) {
        ok(!eval { $view->history(@{$bad}); 1 }, "not @{$bad}");
        like($@, qr/there is no such history/, 'as there is none');
    }
    $view->reset($flight);
    is(scalar @{ $view->past }, 1, 'seen afresh there is only now');
};

done_testing;
