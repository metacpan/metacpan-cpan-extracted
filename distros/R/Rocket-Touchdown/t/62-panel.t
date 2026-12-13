#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown::CLI::Panel;
use Rocket::Touchdown::CLI::Raster;
use Rocket::Touchdown::Flight;
use Rocket::Touchdown::View;

my $P = 'Rocket::Touchdown::CLI::Panel';

binmode $_, ':encoding(UTF-8)' for \*STDOUT, \*STDERR, map { Test::More->builder->$_ } qw/output failure_output todo_output/;

sub seen {
    my ($frames, %start) = @_;
    my $flight = Rocket::Touchdown::Flight->new(%start);
    my $view = Rocket::Touchdown::View->new(flight => $flight);
    for (1 .. $frames) { $flight->frames(1) or last; $view->update }
    return $view;
}

sub panel {
    my (%option) = @_;
    my $raster = Rocket::Touchdown::CLI::Raster->new(columns => delete $option{wide} || 100, rows => 30, depth => $option{plain} ? 0 : 24);
    my $panel = $P->new(raster => $raster, columns => 32, %option);
    return ($panel, $raster);
}

sub lines { return split /\n/, $_[0]->lines }

# How far along a row there is light, in samples.
sub reach {
    my ($raster, $row, $from, $to, $down) = @_;
    my @lit = grep { my $c = $raster->sample($_, $row * 8 + $down); ($c >> 16) + ($c >> 8 & 255) + ($c & 255) > 200 } $from .. $to;
    return scalar @lit;
}

subtest 'the frame of it' => sub {
    my ($panel, $raster) = panel();
    is($panel->backdrop, $panel, 'is drawn');
    is($raster->sample(0, 0), 0x141b2a, 'a bar at the top');
    is($raster->sample(0, 239), 0x141b2a, 'and at the bottom');
    is($raster->sample(0, 100), 0x0a0e16, 'and nothing much between');
    is($panel->legend([ q => 'quit' ], [ 'g h' => 'gust' ]), $panel, 'the keys');
    like((lines($raster))[-1], qr/^ q quit  g h gust +$/, 'say what they do');
    my ($small, $narrow) = panel(wide => 40);
    $small->legend(map { [ $_ x 3 => 'something' ] } 'a' .. 'f');
    like((lines($narrow))[-1], qr/^ aaa something  bbb something +$/, 'as many as there is room for');
    my ($plain, $dark) = panel(plain => 1);
    $plain->backdrop;
    is($dark->sample(0, 0), 0, 'without colour it is dark');
};

subtest 'the top' => sub {
    my ($panel, $raster) = panel();
    is($panel->header('seed 3', 'T+ 1.0 s', 'REPLAY', 'key'), $panel, 'is drawn');
    like((lines($raster))[0], qr/^ TOUCHDOWN  seed 3 +T\+ 1\.0 s +REPLAY  $/, 'with what it is, when, and how');
    is(($raster->cell(95, 0))[2], 0x8fd0ff, 'in its colour');
    my ($plain, $dark) = panel(plain => 1);
    $plain->header('seed 3', 'T+ 1.0 s', 'x 1', 'good');
    like((lines($dark))[0], qr/ x 1  $/, 'or without');
};

subtest 'gauges' => sub {
    my $view = seen(160, seed => 2, wind => 10);
    for my $tall (0, 1) {
        my ($panel, $raster) = panel();
        is($panel->gauges($view, 1, $tall), 1 + 8 * (1 + $tall), 'eight, on a row or on two');
        my @line = lines($raster);
        my $at = 1;
        for my $gauge ($view->gauges) {
            like($line[$at], qr/\Q$gauge->{label}\E +\Q$gauge->{text}\E \Q$gauge->{unit}\E/, "$gauge->{name} says what it is");
            my ($from, $wide) = $tall ? (70 * 4, 29 * 4) : (86 * 4, 13 * 4);
            my $long = reach($raster, $at + $tall, $from, $from + $wide - 1, $tall ? 2 : 6);
            cmp_ok(abs($long - $gauge->{share} * $wide), '<', 3 + 0.4 * $wide, 'and shows it');
            $at += 1 + $tall;
        }
        my $history = reach($raster, 1, 87 * 4, 99 * 4, 6);
        if ($tall) { cmp_ok($history, '>', 10, 'with how it has been') }
    }
    my ($panel, $raster) = panel();
    $panel->gauges(seen(1, seed => 2, fuel => 100), 1, 0);
    is(($raster->cell(79, 3))[1], 0xff5a4a, 'one that is wrong is red');
    my ($plain, $dark) = panel(plain => 1);
    is($plain->gauges($view, 1, 1), 17, 'and without colour there is light');
    is($dark->sample(70 * 4 + 2, 2 * 8 + 2), 0xffffff, 'where there is some');
    my ($new) = panel();
    is($new->gauges(seen(0, seed => 2), 1, 1), 17, 'at the start there is no more than now');
};

subtest 'words' => sub {
    my ($panel, $raster) = panel();
    is($panel->says(3, 3, 'the quick brown fox jumps over the lazy dog', 'text'), 6, 'in so many rows');
    my @line = map { substr $_, 70 } lines($raster);
    like($line[3], qr/^the quick brown fox jumps +$/, 'broken between words');
    like($line[4], qr/^over the lazy dog +$/, 'as they have to be');
    $panel->says(10, 1, 'one two three four five six seven eight', 'bad');
    @line = map { substr $_, 70 } lines($raster);
    unlike($line[11], qr/\S/, 'and no more than there are');
    $panel->says(14, 1, 'x' x 50, 'note');
    like((lines($raster))[14], qr/x{29} $/, 'a word too long is cut');
    is($panel->says(20, 2, '', 'text'), 22, 'and nothing is nothing');
};

subtest 'the strip' => sub {
    my $view = seen(200, seed => 2);
    for my $plain (0, 1) {
        my ($panel, $raster) = panel(plain => $plain);
        $panel->strip($view, 24, 4, 68);
        my @line = lines($raster);
        like($line[24], qr/^ THR .* +\d+ %/, 'says how hard they work');
        my $all = $view->state->{frame} / 32 + $view->state->{tf};
        my $takes = sprintf '%.1f s', $all;
        like($line[25], qr/\Q$takes\E/, 'and how long all of it takes');
        my $now = int(24 + 54 * 4 * ($view->state->{frame} / 32) / $all);
        is($raster->sample($now, 24 * 8 + 2), 0xffffff, 'now is where now is');
        my $past = $raster->sample($now - 8, 27 * 8);
        my $next = $raster->sample($now + 60, 27 * 8);
        cmp_ok(($past >> 8 & 255), '>', ($next >> 8 & 255), 'what was is bright and what will be is not');
    }
    my ($panel, $raster) = panel();
    $panel->strip(seen(0, seed => 2), 24, 4, 68);
    like((lines($raster))[25], qr/ 1\.0 s/, 'before it begins there is a second of it');
    my $down = seen(9999, seed => 2);
    $panel->strip($down, 24, 4, 68);
    my $took = sprintf '%.1f s', $down->state->{frame} / 32;
    like((lines($raster))[25], qr/\Q$took\E/, 'and when it is over there is no more of it');
};

done_testing;
