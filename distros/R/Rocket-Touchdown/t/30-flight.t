#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown::Flight;
use Rocket::Touchdown::Solver;
use Rocket::Touchdown::View;

sub flight { return Rocket::Touchdown::Flight->new(@_) }

subtest 'what a flight is made of' => sub {
    my $f = flight(seed => 5, height => '1500.50', lean => -4, wind => undef);
    is($f->seed, 5, 'its seed');
    is_deeply($f->given, { height => '1500.5', lean => '-4' }, 'what was given, in the one spelling');
    my $start = $f->start;
    is($start->{height}, 1500.5, 'the height it starts at');
    cmp_ok(abs($start->{lean} + 4), '<', 1e-6, 'leaning');
    my $s = $f->state;
    cmp_ok(abs($s->{altitude} - 1500.5), '<', 0.6, 'the feet are there');
    cmp_ok(abs($s->{pitch} + 4 * 3.14159265 / 180), '<', 1e-6, 'in radians');
    is($s->{frame}, 0, 'at frame 0');
    is($s->{outcome}, 'flying', 'and flying');
    is($f->time, 0, 'at time 0');
    is(flight()->seed, 1, 'left alone it is seed 1');
    isnt(flight(seed => 1)->start->{height}, flight(seed => 2)->start->{height}, 'a seed picks the start');
    is(scalar(Rocket::Touchdown::Flight->settings), 8, 'eight settings');
    is(scalar(Rocket::Touchdown::Flight->inputs), 9, 'nine inputs');
    my ($one) = Rocket::Touchdown::Flight->settings;
    $one->{max} = 1;
    isnt((Rocket::Touchdown::Flight->settings)[0]{max}, 1, 'which are copies');
};

subtest 'what it will not have' => sub {
    for my $case ([ [ seed => -1 ], qr/seed is not a whole number/ ], [ [ seed => '1e5' ], qr/seed is not/ ],
                  [ [ seed => 'x' ], qr/seed is not/ ], [ [ height => 'high' ], qr/height is not a number/ ],
                  [ [ height => 99 ], qr/height is not between 100 and 5000/ ],
                  [ [ fuel => 8000.000001 ], qr/fuel is not between 100 and 8000/ ],
                  [ [ colour => 1 ], qr/there is no colour to set/ ]) {
        ok(!eval { flight(@{ $case->[0] }); 1 }, "@{ $case->[0] }");
        like($@, $case->[1], 'by name');
    }
    my $f = flight();
    for my $case ([ [ wind => 41 ], qr/wind is not between -40 and 40/ ], [ [ engine => 1.5 ], qr/engine is not a whole number/ ],
                  [ [ sail => 1 ], qr/there is no sail to set/ ], [ [ undef, 1 ], qr/there is no name to set/ ], [ [ kick => undef ], qr/kick is not a number/ ]) {
        ok(!eval { $f->input(@{ $case->[0] }); 1 }, 'input ' . join ' ', map { $_ // 'undef' } @{ $case->[0] });
        like($@, $case->[1], 'by name');
    }
    is(scalar(() = $f->log), 0, 'and none of them is logged');
    $f->fly;
    ok(!eval { $f->input(wind => 1); 1 }, 'nothing goes in when it is over');
    like($@, qr/the flight is over/, 'and it says so');
    is(Rocket::Touchdown::Flight->CLONE_SKIP, 1, 'and no thread gets a copy');
};

subtest 'asked for oddly' => sub {
    my $f = flight((height => 900) x 40);
    is($f->given->{height}, 900, 'more often than there are settings');
    is($f->frames(undef), 1, 'a frame is one unless it is said');
    is(Rocket::Touchdown::Solver->new(flight => undef)->problem->{dimensions}, 2, 'a problem is of a flight, or of the first');
    my $solver = Rocket::Touchdown::Solver->new->cold;
    is($solver->warm(undef), $solver, 'and a frame later is as long as a frame');
    ok(!eval { Rocket::Touchdown::View->new(colour => 1); 1 }, 'a view is of one');
    like($@, qr/a view is of a flight/, 'and it says so');
    is(Rocket::Touchdown::View->CLONE_SKIP, 1, 'and stays in its own thread');
    my $view = Rocket::Touchdown::View->new(colour => 1, flight => $f);
    is($view->path, $f->path, 'which has its path');
    is(Rocket::Touchdown::View->new(flight => flight())->path, '', 'when there is one');
};

subtest 'frames' => sub {
    my ($one, $two) = map { flight(seed => 9) } 1, 2;
    is($one->frames, 1, 'a frame');
    is($one->frames(99), 99, 'and ninety nine');
    is($one->frame, 100, 'are a hundred');
    is($one->time, 3.125, 'and three and an eighth seconds');
    $two->frames(100);
    is($one->hash, $two->hash, 'however they are flown');
    is($one->frames(0), 0, 'none is none');
    $one->fly;
    $two->frames(1) until $two->over;
    is($one->hash, $two->hash, 'to the end');
    is($one->frame, $two->frame, 'which is at the same frame');
    is($one->frames(10), 0, 'after which there are no more');
    is_deeply([ map { $_->[0] } $one->checks ], [ map { 320 * $_ } 1 .. int($one->frame / 320) ], 'a check every ten seconds');
    is_deeply([ $one->checks ], [ $two->checks ], 'the same');
    is($one->state->{level}, 0, 'the engines are out when it is down');
    isnt(flight(seed => 9)->fly->hash, flight(seed => 10)->fly->hash, 'and another seed is another flight');
};

subtest 'inputs' => sub {
    my ($plain, $windy, $gusty) = map { flight(seed => 9) } 1 .. 3;
    $_->frames(100) for $plain, $windy, $gusty;
    is($windy->input(wind => '15.0'), $windy, 'an input');
    $gusty->input(gusts => 1)->input(kick => -30);
    is_deeply([ $windy->log ], [ [ 100, 'wind', '15' ] ], 'is logged');
    $_->frames(40) for $plain, $windy, $gusty;
    is($windy->state->{wind_mean}, 15, 'the wind is what it was set');
    cmp_ok($windy->state->{felt}, '>', $plain->state->{felt} + 1.5, 'and the guidance comes to feel it');
    cmp_ok($gusty->state->{wind}, '<', $plain->state->{wind} - 10, 'a gust blows');
    $gusty->frames(60);
    cmp_ok(abs($gusty->state->{wind}), '<', 25, 'and is gone');
    isnt($windy->hash, $plain->hash, 'and it is another flight');
};

subtest 'guidance' => sub {
    my $f = flight(seed => 12);
    $f->frames(1);
    my $first = $f->plan;
    is($first->{status}, 'good', 'there is a plan from the first frame');
    cmp_ok($f->state->{first_fuel}, '==', $first->{fuel}, 'and its fuel is remembered');
    $f->frames(160);
    my $then = $f->plan;
    cmp_ok(abs($first->{tf} - $then->{tf} - 5), '<', 4, 'time goes by it');
    $f->frames(1) until $f->state->{final};
    cmp_ok($f->state->{altitude}, '<', 30, 'the last second is near the ground');
    my $before = $f->plan->{z}[0];
    $f->frames(8);
    cmp_ok($f->plan->{evals}, '>', 0, 'and the landing is still solved in every frame');
    isnt($f->plan->{z}[0], $before, 'from where it is');
    $f->fly;
    is($f->state(1)->{fuel}, $f->state->{fuel} * 2 ** 32, 'raw is the integer itself');
    is($f->plan(1)->{tf}, $f->plan->{tf} * 2 ** 32, 'for a plan too');
    is($f->outcome, 'landed', 'and it lands');
    cmp_ok(abs $f->state->{offset}, '<', 5, 'on the middle of the pad');
    is_deeply([ sort keys %{ $f->problem } ], [ sort qw/dimensions x z vx vz y vy wind_y exhaust mass fuel tmin tmax treserve vfz tilt tilt_end tilt_rate slope slope_slack along across broad wind/ ],
        'the problem it solves is there to see');
};

subtest 'it can be flown badly' => sub {
    like(flight(seed => 1, height => 200, speed => 200)->fly->outcome, qr/^(hard|tipped)$/, 'too low, too fast');
    my $dry = flight(seed => 3, height => 4000, speed => 100, fuel => 100);
    $dry->frames(1);
    is($dry->state->{status}, 'dry', 'not enough fuel, and it knows');
    like($dry->fly->outcome, qr/^(hard|tipped)$/, 'and it does not land');
    is($dry->state->{fuel}, 0, 'with nothing left');
    my $low = flight(seed => 2, height => 100, speed => 0, downrange => 0, drift => 0, wind => 0, fuel => 2000, lean => 0);
    is($low->fly->outcome, 'landed', 'a hundred metres up, standing still, is no trouble');
};

done_testing;
