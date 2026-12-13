#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown::CLI::Raster;
use Rocket::Touchdown::CLI::Scene;
use Rocket::Touchdown::Flight;
use Rocket::Touchdown::View;

binmode $_, ':encoding(UTF-8)' for \*STDOUT, \*STDERR, map { Test::More->builder->$_ } qw/output failure_output todo_output/;

my $S = 'Rocket::Touchdown::CLI::Scene';

# A view with some of what it says put in its mouth.
{
    package Seen;
    our $AUTOLOAD;
    sub of { my ($class, $view, %says) = @_; return bless { view => $view, says => \%says }, $class }
    sub DESTROY { }
    sub AUTOLOAD {
        my ($self, @with) = @_;
        my ($name) = $AUTOLOAD =~ m/(\w+)\z/;
        my $says = $self->{says}{$name};
        return !$says ? $self->{view}->$name(@with) : ref $says eq 'CODE' ? $says->() : $says;
    }
}

# The same with its plan moved, and come down somewhere.
sub moved {
    my ($view, $by, $aim, $away) = @_;
    my @plan = map { [ $_->[0] + $by, @{$_}[ 1 .. 5 ] ] } @{ $view->plan };
    @{ $plan[-1] }[ 0, 4 ] = ($aim, $away // 0) if defined $aim;
    return Seen->of($view, plan => \@plan, aim => sub { @{ $plan[-1] }[ 0, 4 ] }, state => $view->state);
}

sub seen {
    my ($frames, %start) = @_;
    my $flight = Rocket::Touchdown::Flight->new(%start);
    my $view = Rocket::Touchdown::View->new(flight => $flight);
    for (1 .. $frames) { $flight->frames(1) or last; $view->update }
    return wantarray ? ($view, $flight) : $view;
}

sub scene {
    my (%option) = @_;
    my ($columns, $rows) = map { delete $option{$_} } qw/columns rows/;
    my $raster = Rocket::Touchdown::CLI::Raster->new(columns => $columns || 100, rows => $rows || 40, depth => $option{plain} ? 0 : 24);
    my $scene = $S->new(raster => $raster, column => 0, row => 0, columns => $columns || 100, rows => $rows || 40, %option);
    return ($scene, $raster);
}

# The samples there are of a kind.
sub count {
    my ($raster, $is) = @_;
    my $n = 0;
    for my $y (0 .. $raster->height - 1) {
        for my $x (0 .. $raster->width - 1) {
            my $c = $raster->sample($x, $y);
            $n++ if $is->($c >> 16, $c >> 8 & 255, $c & 255);
        }
    }
    return $n;
}

# What a picture has that the one behind it has not.
sub differ {
    my ($one, $two, $where) = @_;
    my $n = 0;
    for my $y (0 .. $one->height - 1) {
        for my $x (0 .. $one->width - 1) {
            next if $where && !$where->($x, $y);
            $n++ if $one->sample($x, $y) != $two->sample($x, $y);
        }
    }
    return $n;
}

sub drawn {
    my ($view, %option) = @_;
    my ($scene, $raster) = scene(%option);
    $scene->backdrop;
    $scene->draw($view);
    return wantarray ? ($raster, $scene) : $raster;
}

sub dots { return scalar(() = $_[0]->lines =~ m/[\x{2801}-\x{28ff}]/g) }

my $white  = sub { my ($r, $g, $b) = @_; return $r > 190 && $g > 190 && $b > 190 };
my $flame  = sub { my ($r, $g, $b) = @_; return $r > 200 && $b < 0.75 * $r };
my $bright = sub { my ($r, $g, $b) = @_; return $r > 245 && $g > 225 && $b > 150 };

subtest 'what never changes' => sub {
    my ($scene, $raster) = scene();
    is($scene->backdrop, $scene, 'is drawn');
    my $top = $raster->sample(3, 1);
    my $low = $raster->sample(3, 300 - 18);
    cmp_ok($low >> 16, '>', $top >> 16, 'the sky is lighter where the sun went down');
    cmp_ok(dots($raster), '>', 40, 'with stars in it');
    my ($again, $same) = scene();
    $again->backdrop;
    is($raster->lines, $same->lines, 'the same every time');
};

subtest 'the whole descent' => sub {
    my ($view, $flight) = seen(200, seed => 2, wind => 12);
    my $hash = $flight->hash;
    my $raster = drawn($view);
    is($flight->hash, $hash, 'is drawn, and the flight none the wiser');
    cmp_ok(count($raster, $white), '>', 60, 'the vehicle is big enough to see');
    cmp_ok(count($raster, $bright), '>', 20, 'and its flame');
    cmp_ok(count($raster, sub { $_[2] > 200 && $_[0] < 110 }), '>', 40, 'the plan is blue where it idles');
    cmp_ok(count($raster, sub { $_[0] > 210 && $_[1] < 110 && $_[2] < 110 }), '>', 20, 'and red where it burns');
    my $text = $raster->lines;
    like($text, qr/burn in \d+\.\d s/, 'it says when it will burn');
    like($text, qr/-10 s/, 'and what is when');
    like($text, qr/on the centre|\d m (?:left|right)/, 'and where it will touch');
    like($text, qr/1500/, 'and how high that is');
    is(drawn($view)->lines, $text, 'the same scene is the same picture');
};

subtest 'the camera' => sub {
    my ($scene) = scene();
    my $view = seen(10, seed => 2, downrange => 100, drift => 0);
    my $far = $scene->camera($view);
    $scene->{camera} = $far;
    my (undef, $top) = $scene->_spot($view->state->{offset}, $view->state->{altitude} + 34.5 * $far->{big});
    cmp_ok($top, '>', 0, 'it sees as high as the vehicle');
    cmp_ok($top, '<', 100, 'which is near the top');
    cmp_ok(34.5 * $far->{big} / $far->{scale}, '>', 80, 'and as big as it has to be');
    local @{ $view->state }{qw/altitude offset/} = (-0.5, 0);
    my $near = $scene->camera($view);
    cmp_ok($near->{scale}, '<', $far->{scale}, 'closer as it comes down');
    is($near->{big}, 1, 'until it is as big as it is');
    local @{ $view->state }{qw/altitude offset/} = (10, 900);
    cmp_ok($scene->camera($view)->{scale} * 400, '>', 1800, 'and wide for one far off');
};

subtest 'heat' => sub {
    is($S->can('heat')->(0), 0x3f8cff, 'blue is idling');
    is($S->can('heat')->(1), 0xff4a3c, 'red is flat out');
    my $half = $S->can('heat')->(0.5);
    is($half, 0xf4d35e, 'yellow is half');
    is($S->can('heat')->(0.375), 0x95d293, 'and between them are the rest');
};

subtest 'what is broken' => sub {
    my ($view, $flight) = seen(120, seed => 2);
    my $whole = count(scalar drawn($view), $bright);
    $flight->input(engine => 1);
    $flight->frames(1);
    $view->update;
    my $raster = drawn($view, columns => 160, rows => 60);
    cmp_ok(count($raster, sub { $_[0] > 120 && $_[1] < 60 && $_[2] < 60 }), '>', 2, 'an engine that is out is red');
    $flight->input(engine => $_) for 2, 3;
    $flight->frames(1);
    $view->update;
    cmp_ok(count(scalar drawn($view), $bright), '<', $whole, 'and with none there is no flame');
};

subtest 'near the ground' => sub {
    my $view = seen(0, seed => 5);
    my $flight = $view->flight;
    do { $flight->frames(1); $view->update } until $view->state->{altitude} < 14;
    my ($raster, $scene) = drawn($view);
    cmp_ok(count($raster, $white), '>', 300, 'it is large');
    my ($behind, $bare) = scene();
    $behind->backdrop;
    my $lit = differ($raster, $bare, sub { my ($x, $y) = @_; return $y > $scene->{horizon} + 4 && $y < $scene->{horizon} + 8 });
    cmp_ok($lit, '>', 30, 'and lights the ground up');
    my @on = map { local $view->state->{frame} = $_; drawn($view)->sample(397, 3); drawn($view)->lines } 0, 16;
    isnt($on[0], $on[1], 'and the lamps go on and off');
    local $view->state->{wind} = -30;
    isnt(drawn($view)->lines, $on[0], 'a windsock says how the wind is');
    local $view->state->{wind} = 30;
    ok(drawn($view), 'either way');
};

subtest 'wind' => sub {
    my $view = seen(100, seed => 2);
    my $long = sub { local $view->state->{wind} = $_[0]; return dots(scalar drawn($view)) };
    cmp_ok($long->(30), '>', $long->(0) + 40, 'can be seen');
    cmp_ok($long->(-30), '>', $long->(0) + 40, 'from either side');
};

subtest 'where it goes' => sub {
    my $view = seen(100, seed => 2);
    my $says = sub { my ($x) = @_; return drawn(moved($view, 0, $x)) };
    like($says->(0)->lines, qr/on the centre/, 'the centre');
    like($says->(-8.26)->lines, qr/8\.3 m left/, 'or one side of it');
    like($says->(400)->lines, qr/400\.0 m right/, 'or the other');
    my $edge = seen(100, seed => 2, downrange => 900);
    for my $x (-5000, 5000) {
        like(drawn(moved($edge, 0, $x))->lines, qr/5000\.0 m/, 'said in the picture however far off that is');
    }
    my $seconds = seen(20, seed => 2);
    like(drawn($seconds, columns => 32, rows => 15)->lines, qr/burn in/, 'in a small one too');
    like(drawn(moved($view, 700))->lines, qr/-10 s/, 'a time where there is room');
    unlike(drawn(moved($view, 2200))->lines, qr/-10 s/, 'and none where there is not');
    unlike(drawn(Seen->of($view, ignition => sub { undef }))->lines, qr/burn in/, 'what is about to be is not said');
};

subtest 'in any size' => sub {
    my $view = seen(100, seed => 2);
    for my $size ([ 32, 15 ], [ 60, 30 ], [ 220, 80 ]) {
        my $raster = drawn($view, columns => $size->[0], rows => $size->[1]);
        cmp_ok(count($raster, $white), '>', 10, "@{$size}: the vehicle is there");
    }
    my ($scene, $raster) = scene();
    my $part = $S->new(raster => $raster, column => 20, row => 10, columns => 40, rows => 20);
    $part->backdrop;
    $part->draw($view);
    my $outside = 0;
    for my $y (0 .. 319) { for my $x (0 .. 399) {
        $outside++ if $raster->sample($x, $y) && ($x < 80 || $x >= 240 || $y < 80 || $y >= 240);
    } }
    is($outside, 0, 'it keeps to where it was put');
};

subtest 'without colour' => sub {
    for my $view (scalar seen(100, seed => 2, wind => 20), scalar seen(9999, seed => 2), scalar seen(9999, seed => 3, height => 300, speed => 200)) {
        my $raster = drawn($view, plain => 1);
        my $dark = count($raster, sub { $_[0] + $_[1] + $_[2] < 60 });
        cmp_ok($dark, '>', 100_000, 'the sky and the ground are dark, so what is lit is what matters');
    }
};

subtest 'close up' => sub {
    my $view = seen(100, seed => 2, wind => 0, gusts => 0);
    my ($scene, $raster) = scene(columns => 28, rows => 20);
    is($scene->draw_close($view), $scene, 'is drawn');
    cmp_ok(count($raster, $white), '>', 60, 'big');
    like($raster->lines, qr/speed/, 'with how it moves');
    like($raster->lines, qr/thrust/, 'and how it is pushed');
    unlike($raster->lines, qr/wind/, 'and no wind when there is none');
    my $says = sub { my ($change, $plain) = @_; local @{ $view->state }{ keys %{$change} } = values %{$change};
                     my ($s, $r) = scene(columns => 28, rows => 20, plain => $plain); $s->draw_close($view); return $r };
    like($says->({ wind => $_ })->lines, qr/wind/, "a wind of $_ shows") for -40, 12, 40;
    unlike($says->({ vx => 0, vz => 0 })->lines, qr/speed/, 'nothing that is not');
    ok($says->({ vz => -200 }), 'nor more than there is room for');
    for my $plain (0, 1) {
        isnt($says->({ altitude => -0.2 }, $plain)->lines, $says->({ altitude => 5000 }, $plain)->lines, 'on the ground there is some');
    }
    ok($says->({ altitude => -30 }), 'and under it there is nothing wrong');
    my $down = seen(9999, seed => 2);
    my ($s, $r) = scene(columns => 28, rows => 20);
    $s->draw_close($down);
    unlike($r->lines, qr/speed/, 'down, there is nothing to say');
};

subtest 'down' => sub {
    my $view = seen(9999, seed => 2);
    my $raster = drawn($view);
    cmp_ok(count($raster, $white), '>', 150, 'it stands there');
    cmp_ok(count($raster, sub { $_[1] > 240 && $_[0] < 100 && $_[2] < 170 }), '>', 500, 'and that is said, large');
    my %lit = map {
        local $view->state->{outcome} = $_;
        ($_ => [ count(scalar drawn($view), $flame), count(scalar drawn($view), $white), drawn($view)->lines ]);
    } qw/landed missed hard tipped gone/;
    cmp_ok($lit{missed}[1], '>', 150, 'off the pad too');
    cmp_ok($lit{hard}[0], '>', 200, 'hard is a fire');
    cmp_ok($lit{hard}[1], '<', $lit{landed}[1], 'and nothing standing');
    isnt($lit{tipped}[2], $lit{landed}[2], 'tipped it lies there');
    cmp_ok($lit{gone}[1], '<', $lit{tipped}[1], 'and gone it does not');
    for my $craft (qw/hopper lander heavy/) {
        local @{ $view->state }{qw/outcome vehicle/} = ('hard', $craft);
        ok(drawn($view), "a $craft burns");
    }
    my @fell = map { local @{ $view->state }{qw/outcome axis/} = ('tipped', [ $_ * 0.3, 0, 0.9 ]); drawn($view)->lines } -1, 1;
    isnt($fell[0], $fell[1], 'on the side it fell');
    local $view->state->{outcome} = 'gone';
    ok(drawn($view, columns => 20, rows => 10), 'as large as there is room for');
    ok(drawn($view, columns => 260, rows => 100), 'and no larger');
    ok(drawn($view, columns => 260, rows => 30), 'across or down');
};

subtest 'in space' => sub {
    my ($view, $flight) = seen(200, seed => 5, dimensions => 3);
    my ($raster, $scene) = drawn($view, space => 1);
    my $text = $raster->lines;
    like($text, qr/top, \d+ m/, 'it is seen from the top as well');
    like($text, qr/m off|on the centre/, 'and where it goes has no left and right');
    cmp_ok(count($raster, $white), '>', 60, 'the vehicle is big enough to see');
    cmp_ok($scene->{ground}, '>', $scene->{horizon}, 'the pad is out on the ground');
    is($scene->turn, 0.5, 'it is looked at from a little round');
    is($scene->turn(0.3), 0.8, 'or further');
    my $other = Rocket::Touchdown::CLI::Raster->new(columns => 100, rows => 40);
    my $round = $S->new(raster => $other, column => 0, row => 0, columns => 100, rows => 40, space => 1);
    $round->turn(1.5);
    $round->backdrop->draw($view);
    isnt($other->lines, $text, 'which is another picture');
    my @was = $round->_spot(0, 100, 0);
    is_deeply([ map { sprintf '%.3f', $_ } $round->_seen(0, 1, 0) ], [ '0.000', sprintf '%.3f', cos 0.2 ], 'up is nearly up');
    my ($across, $up) = $round->_seen(cos 2, 0, sin 2);
    ok(abs($across - 1) < 1e-9 && abs $up < 1e-9, 'and what is across the picture is across it');
    unlike(drawn($view, space => 1, columns => 60, rows => 20)->lines, qr/top,/, 'a small one has no room for the top');
    my $low = seen(0, seed => 5, dimensions => 3);
    my $f = $low->flight;
    do { $f->frames(1); $low->update } until $low->state->{altitude} < 14;
    my $near = drawn($low, space => 1);
    cmp_ok(count($near, sub { $_[0] > 200 && $_[1] > 180 && $_[2] < 140 }), '>', 20, 'the pad is round, and marked');
    $f->fly;
    $low->update;
    for my $how (qw/landed tipped hard/) {
        local $low->state->{outcome} = $how;
        ok(drawn($low, space => 1), "$how");
    }
    my $still = seen(100, seed => 5, dimensions => 3);
    local @{ $still->state }{qw/vx vy/} = (0, 0);
    ok(drawn($still, space => 1), 'and still');
    for my $plain (0, 1) {
        my ($s, $r) = scene(columns => 28, rows => 20, space => 1, plain => $plain);
        $s->draw_close($view);
        like($r->lines, qr/speed/, 'close up too');
        ok(drawn($view, space => 1, plain => $plain), 'with colours or without');
    }
    my $low_close = sub { my ($s, $r) = scene(columns => 28, rows => 20, space => 1); $s->draw_close($low); return $r };
    ok($low_close->(), 'close up on the ground');
    unlike(drawn($view, space => 1, columns => 120, rows => 22)->lines, qr/top,/, 'nor has a wide one');
    local $view->state->{axis} = [ 0, 0, 0 ];
    ok(drawn($view, space => 1), 'seen end on it is nothing worse than short');
};

done_testing;
