#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use File::Temp ();
use Rocket::Touchdown::Flight;
use Rocket::Touchdown::Record;
use Rocket::Touchdown::Session;
use Rocket::Touchdown::View;

sub flight { return Rocket::Touchdown::Flight->new(dimensions => 3, @_) }

subtest 'a flight in space' => sub {
    my $f = flight(seed => 5, crossrange => -120, crosslean => '3.50', crosswind => 6);
    is($f->dimensions, 3, 'is in three dimensions');
    is(Rocket::Touchdown::Flight->new(seed => 5)->dimensions, 2, 'as one is not that is not asked to be');
    is_deeply($f->given, { crossrange => '-120', crosslean => '3.5', crosswind => '6' }, 'with more that may be set');
    my $s = $f->state;
    cmp_ok(abs($s->{crossoffset} + 120), '<', 1.5, 'off to the other side');
    cmp_ok(abs($s->{crosspitch} - 3.5 / 57.29578), '<', 1e-4, 'leaning that way');
    is($f->start->{crosswind}, 6, 'and blown');
    is(scalar(Rocket::Touchdown::Flight->settings(dimensions => 3)), 12, 'twelve settings');
    is(scalar(Rocket::Touchdown::Flight->inputs(dimensions => 3)), 12, 'and twelve inputs');
    my ($flat, $space) = map { Rocket::Touchdown::Flight->new(seed => 9, dimensions => $_)->start } 2, 3;
    is_deeply({ map { $_ => $space->{$_} } keys %{$flat} }, $flat, 'a seed is the same across the screen in both');
    $f->fly;
    is($f->outcome, 'landed', 'it lands');
    $s = $f->state;
    cmp_ok(sqrt($s->{offset} ** 2 + $s->{crossoffset} ** 2), '<', 5, 'on the middle of the pad');
    is(length $f->path, 61 * 24, 'and its path has more to it');
    for my $bad ([ crosswind => 41 ], [ crossrange => 'x' ]) {
        ok(!eval { flight(@{$bad}); 1 }, "@{$bad}");
    }
    ok(!eval { Rocket::Touchdown::Flight->new(crosswind => 4); 1 }, 'none of which there is in the plane');
    like($@, qr/there is no crosswind to set/, 'and it says so');
    ok(!eval { Rocket::Touchdown::Flight->new->input(crosskick => 4); 1 }, 'to put in, either');
};

subtest 'the wind the other way' => sub {
    my ($still, $blown) = map { flight(seed => 3, wind => 0, crosswind => $_, gusts => 0, crossdrift => 0, drift => 0, downrange => 0, crossrange => 0) } 0, 15;
    $_->frames(200) for $still, $blown;
    cmp_ok($blown->state->{crossfelt}, '>', 8, 'is felt');
    cmp_ok(abs $still->state->{crossfelt}, '<', 1, 'or is not');
    cmp_ok(abs $blown->state->{felt}, '<', 1.5, 'for what it is');
    my $kicked = flight(seed => 3);
    $kicked->frames(60);
    my $before = $kicked->state->{crosswind};
    $kicked->input(crosskick => 30)->frames(32);
    cmp_ok($kicked->state->{crosswind}, '>', $before + 15, 'a gust blows that way');
    $kicked->input(crosswind => -10)->frames(1);
    is($kicked->state->{crosswind_mean}, -10, 'and it can be turned');
    is($kicked->fly->outcome, 'landed', 'and it lands all the same');
};

subtest 'by hand' => sub {
    my $f = flight(seed => 3);
    $f->frames(32);
    $f->input(manual => 1)->input(stick => 6)->input(crossstick => -8)->input(thrust => 0.7);
    $f->frames(96);
    my $s = $f->state;
    cmp_ok(abs($s->{pitch} * 57.29578 - 6), '<', 1.5, 'it leans as it is asked');
    cmp_ok(abs($s->{crosspitch} * 57.29578 + 8), '<', 1.5, 'both ways');
    my $view = Rocket::Touchdown::View->new(flight => $f);
    like($view->says, qr/^by hand: lean \+6 and -8 away, throttle 70%$/, 'and it says so');
    $f->input(manual => 0)->frames(1);
    is($f->state->{crossstick}, 0, 'handed back');
    is($f->fly->outcome, 'landed', 'it lands');
};

subtest 'broken' => sub {
    my $f = flight(seed => 4);
    $f->frames(96);
    $f->input(engine => 2);
    is($f->fly->outcome, 'landed', 'it lands on the engines it has left');
    my $j = flight(seed => 4);
    $j->frames(64);
    my @was = @{ $j->state }{qw/gimbal gimbal_y/};
    $j->input(gimbal => 1)->frames(8);
    is_deeply([ @{ $j->state }{qw/gimbal gimbal_y/} ], \@was, 'a gimbal jammed is jammed both ways');
};

subtest 'kept' => sub {
    my $f = flight(seed => 21, vehicle => 'hopper', crosswind => 3);
    $f->frames(50);
    $f->input(crosskick => -12);
    $f->fly;
    my $r = $f->record;
    like($r->text, qr/^vehicle hopper\ndimensions 3\nstart crosswind 3\ninput 50 crosskick -12$/m, 'a record says what and where');
    is($r->vehicle, 'hopper', 'what');
    is($r->dimensions, 3, 'and where');
    is_deeply([ Rocket::Touchdown::Record->parse($r->text)->verify ], [ 1, $f->outcome ], 'and is the same flight');
    like($r->link, qr/^1~1~21_hopper_3d~crosswind3~50crosskick-12~/, 'and so does a link');
    is_deeply([ Rocket::Touchdown::Record->from_link($r->link)->verify ], [ 1, $f->outcome ], 'and is');
    my $plain = Rocket::Touchdown::Flight->new(seed => 21)->record;
    unlike($plain->text, qr/vehicle|dimensions/, 'the booster in the plane is what a record is that does not say');
    is($plain->vehicle, 'booster', 'which it is');
    is($plain->dimensions, 2, 'there');
    like($plain->link, qr/^1~1~21~/, 'and a link');
    my ($same, $says) = Rocket::Touchdown::Record->parse($r->text =~ s/hopper/glider/r)->verify;
    ok(!$same, 'a type there is not');
    is($says, 'there is no glider to fly', 'is said');
    for my $bad (['a second vehicle', $r->text =~ s/(vehicle hopper\n)/$1$1/r, qr/line 5: a second vehicle/],
                 [ 'four dimensions', $r->text =~ s/dimensions 3/dimensions 4/r, qr/line 5: this is not understood/ ],
                 [ 'a long name', $r->text =~ s/hopper/hopperhopperhopper/r, qr/line 4: this is not understood/ ]) {
        ok(!eval { Rocket::Touchdown::Record->parse($bad->[1]); 1 }, $bad->[0]);
        like($@, $bad->[2], 'and it says where');
    }
    my $s = Rocket::Touchdown::Session->new(record => $r);
    1 while $s->advance;
    is($s->flight->hash, $f->hash, 'watched, it is the same');
    is($s->flight->vehicle, 'hopper', 'in what it was');
    my $live = Rocket::Touchdown::Session->new(seed => 2, vehicle => 'heavy', dimensions => 3, chaos => 1);
    my ($when, $which) = $live->trouble;
    ok($which >= 1 && $which <= 5, 'trouble has an engine of it');
    $live->advance for 1 .. $when + 1;
    is_deeply([ $live->trouble ], [], 'and comes');
    is($live->flight->state->{engines}, 4, 'once');
    is($live->again->flight->vehicle, 'heavy', 'again it is the same one');
    is($live->flight->dimensions, 3, 'in the same space');
};

subtest 'seen' => sub {
    my $f = flight(seed => 5);
    my $view = Rocket::Touchdown::View->new(flight => $f);
    for (1 .. 120) { $f->frames(1); $view->update }
    my $point = $view->plan->[0];
    is(scalar @{$point}, 6, 'a point has two more numbers');
    cmp_ok(abs($point->[4] - $f->state->{y}), '<', 3, 'how far away it is');
    cmp_ok(abs($view->trail->[0][2] - $f->start->{crossrange}), '<', 3, 'and so has where it has been');
    my %gauge = map { $_->{name} => $_ } $view->gauges;
    my $s = $f->state;
    my $lean = 57.29578 * atan2(sqrt($s->{axis}[0] ** 2 + $s->{axis}[1] ** 2), $s->{axis}[2]);
    cmp_ok(abs($gauge{lean}{value} - $lean), '<', 0.01, 'a lean is how far, whichever way');
    cmp_ok(abs($gauge{wind}{value} - sqrt($s->{wind} ** 2 + $s->{crosswind} ** 2)), '<', 0.01, 'and so is the wind');
    my ($x, $y) = $view->aim;
    ok(abs $x < 3 && abs $y < 3, 'it is going to the pad');
    my $burn = $view->ignition;
    ok(!$burn || exists $burn->{y}, 'and what it will do is somewhere');
    is($f->hash, flight(seed => 5)->fly->record->replay(120)->hash, 'seen it is the same flight');
};

done_testing;
