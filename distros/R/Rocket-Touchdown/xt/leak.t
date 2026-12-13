#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

eval { require Test::LeakTrace; Test::LeakTrace->import; 1 } or plan skip_all => 'Test::LeakTrace is needed';

use Rocket::Touchdown::CLI::Raster;
use Rocket::Touchdown::Record;
use Rocket::Touchdown::Session;
use Rocket::Touchdown::Solver;
use Rocket::Touchdown::Vehicle;
use Rocket::Touchdown::View;

Rocket::Touchdown::Flight->new->frames(1);      # what is loaded once

no_leaks_ok(sub {
    my $f = Rocket::Touchdown::Flight->new(seed => 2, wind => 5);
    $f->frames(3);
    $f->input(kick => 3);
    $f->frames(2);
    $f->state; $f->state(1); $f->plan; $f->plan(1); $f->problem; $f->hash;
}, 'a flight');
no_leaks_ok(sub {
    my $f = Rocket::Touchdown::Flight->new(seed => 2, vehicle => 'lander', dimensions => 3, crosswind => 4);
    $f->frames(3);
    $f->given; $f->start; $f->log; $f->checks; $f->settings; $f->inputs(vehicle => 'heavy'); $f->path; $f->record;
}, 'one in space');
no_leaks_ok(sub { eval { Rocket::Touchdown::Flight->new(seed => 2, wind => 900) } }, 'a flight that is refused');
no_leaks_ok(sub {
    my $s = Rocket::Touchdown::Session->new(seed => 3, chaos => 1);
    $s->advance for 1 .. 4;
    $s->input(kick => 3);
    my $r = $s->record;
    $s->restart(record => $r);
    $s->advance;
    $s->again;
    $s->flight->frames(1);
    $s->take_over;
    eval { $s->restart(seed => 'x') };
}, 'a session');
no_leaks_ok(sub {
    my $f = Rocket::Touchdown::Flight->new(seed => 2);
    my $v = Rocket::Touchdown::View->new(flight => $f);
    for (1 .. 40) { $f->frames(1); $v->update }
    $v->plan; $v->plan; $v->ghosts; $v->trail; $v->past; $v->history(1, 5, 2); $v->gauges; $v->says; $v->faults;
    $v->state; $v->ignition; $v->aim; $v->path; $v->flight;
    $v->reset($f);
}, 'a view');
no_leaks_ok(sub {
    my $f = Rocket::Touchdown::Flight->new(seed => 2);
    my $r = $f->record;
    $r->inputs; $r->checks; $r->start; $r->verify; $r->compare($f);
    Rocket::Touchdown::Record->from_link($r->link);
    eval { Rocket::Touchdown::Record->from_link('x') };
    eval { Rocket::Touchdown::Record->parse("rocket-touchdown 1\nseed 1\n") };
}, 'records');
no_leaks_ok(sub { Rocket::Touchdown::constants('hopper'); Rocket::Touchdown::vehicles(); Rocket::Touchdown::plainly("x at y line 3.\n") }, 'what is said of them');
no_leaks_ok(sub { my $v = Rocket::Touchdown::Vehicle->new(z => 100); $v->step(steps => 3)->hold(steps => 3); $v->state }, 'a vehicle');
no_leaks_ok(sub { my $s = Rocket::Touchdown::Solver->new(z => 900); $s->cold(3, 30); $s->warm; $s->plan; $s->problem }, 'a solver');
no_leaks_ok(sub { eval { Rocket::Touchdown::Vehicle->new(colour => 1) } }, 'a vehicle that is refused');
no_leaks_ok(sub { eval { Rocket::Touchdown::Solver->new(z => 1)->plan } }, 'a solver with no plan');
no_leaks_ok(sub {
    my $f = Rocket::Touchdown::Flight->new(seed => 2);
    $f->frames(3);
    Rocket::Touchdown::Record->parse($f->record->text)->replay;
}, 'a record');
no_leaks_ok(sub {
    my $r = Rocket::Touchdown::CLI::Raster->new(columns => 9, rows => 4);
    $r->poly([ 0, 0, 30, 3, 9, 30 ], 0xff8040);
    $r->keep; $r->back; $r->text(1, 1, 'abc', 0xffffff);
    $r->changes; $r->lines; $r->sample(1, 1);
    my @cell = $r->cell(1, 1);
}, 'a raster');
no_leaks_ok(sub { my $r = Rocket::Touchdown::CLI::Raster->new(columns => 9, rows => 4); eval { $r->poly([ 1, 2 ], 0) } }, 'a polygon that is refused');
no_leaks_ok(sub { Rocket::Touchdown::Fixed::unit(1 << 33, 5); Rocket::Touchdown::Fixed::random(1, 5); Rocket::Touchdown::Fixed::parse('1.5') }, 'the arithmetic');

done_testing;
