#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown;
use Rocket::Touchdown::CLI::Craft;
use Rocket::Touchdown::CLI::Raster;

# Each type of vehicle, drawn.

my $K = 'Rocket::Touchdown::CLI::Craft';
my $BACK = 0x00ff00;

sub how { my (%how) = @_; return { gimbal => 0, places => [ -1, 0, 1 ], lit => 1, out => 0, open => 1, fine => 1, %how } }

# One on its own, standing in the middle of a raster at so many metres to a sample.
sub drawn {
    my ($craft, $scale, %how) = @_;
    my $raster = Rocket::Touchdown::CLI::Raster->new(columns => 60, rows => 40);
    $raster->rect(0, 0, 240, 320, $BACK);
    my $place = Rocket::Touchdown::constants($craft->{name})->{places};
    $craft->draw($raster, sub {
        my @spot;
        while (@_) { my ($along, $side) = splice @_, 0, 2; push @spot, 120 + $side / $scale, 300 - $along / $scale }
        return @spot;
    }, how(places => [ map { $place->[ 2 * $_ ] } 0 .. $#{$place} / 2 ], %how));
    return $raster;
}

sub wide {
    my ($raster, $from, $to) = @_;
    my @x = grep { my $x = $_; grep { $raster->sample($x, $_) != $BACK } $from .. $to } 0 .. 239;
    return @x ? $x[-1] - $x[0] : 0;
}

sub tall {
    my ($raster) = @_;
    my @y = grep { my $y = $_; grep { $raster->sample($_, $y) != $BACK } 0 .. 239 } 0 .. 319;
    return $y[-1] - $y[0];
}

my %seen;
for my $vehicle (Rocket::Touchdown::vehicles()) {
    subtest $vehicle->{name} => sub {
        my $craft = $K->of($vehicle->{name});
        is($K->of($vehicle->{name}), $craft, 'there is one of each');
        my $c = $craft->constants;
        is($c->{vehicle}, $vehicle->{name}, 'with its own numbers');
        my $scale = $craft->tall / 200;
        my $raster = drawn($craft, $scale);
        my $high = tall($raster) * $scale;
        cmp_ok(abs($high - $craft->tall), '<', 0.22 * $craft->tall, 'it is as tall as it is');
        my $feet = wide($raster, 285, 302) * $scale;
        cmp_ok($feet, '>', 1.6 * $c->{foot_out}, 'with its feet as wide');
        $seen{ $raster->lines }++;
        isnt(drawn($craft, $scale, out => 1)->lines, '', 'an engine out');
        my $red = sub { my ($r) = @_; my $n = 0; for my $y (260 .. 315) { for (0 .. 239) { my $p = $r->sample($_, $y); $n++ if ($p >> 16) > 120 && ($p >> 8 & 255) < 60 && ($p & 255) < 60 } } return $n };
        cmp_ok($red->(drawn($craft, $scale, out => (1 << $c->{engines}) - 1, lit => 0)), '>', $red->(drawn($craft, $scale, lit => 0)), 'is red');
        isnt(drawn($craft, $scale, gimbal => 0.4)->lines . drawn($craft, $scale, gimbal => 0.4)->sample(120, 302), $raster->lines, 'a gimbal turns the bells') if $c->{engines} > 3;
        ok(drawn($craft, 4 * $scale, fine => 0), 'small');
        cmp_ok($craft->broad(0.5), '==', 1, 'no broader than it is, smaller than it is');
        cmp_ok($craft->broad(1.1), '==', 1.1, 'a little broader, a little bigger');
        cmp_ok($craft->broad(9), '<', 2, 'and no more than so much');
        cmp_ok($craft->radius, '==', $c->{radius}, 'as round as it is');
        cmp_ok($craft->engines, '==', $c->{foot_down}, 'the engines are where they are');
        cmp_ok($craft->top, '==', $c->{foot_down} + $c->{length}, 'and so is the top');
        cmp_ok($craft->unit, '>', 0, 'and it has a size');
    };
}
is(scalar keys %seen, scalar(() = Rocket::Touchdown::vehicles()), 'no two are alike');

subtest 'legs that fold' => sub {
    my $craft = $K->of('booster');
    is_deeply([ map { $craft->spread($_) } 9000, 260, 185, 110, 0 ], [ 0, 0, 0.5, 1, 1 ], 'open on the way down');
    my ($up, $half, $down) = map { wide(drawn($craft, 0.2, open => $_), 260, 302) } 0, 0.5, 1;
    cmp_ok($up, '<', $half, 'and are wider');
    cmp_ok($up, '<', $down, 'and stay so');
};

subtest 'one nobody has drawn' => sub {
    no warnings 'redefine';
    local *Rocket::Touchdown::constants = sub { return { vehicle => 'glider', foot_down => 1, length => 20, radius => 1, foot_out => 3, engines => 1, places => [ 0, 0 ] } };
    my $craft = $K->of('glider');
    is($craft->{draw}, $K->can('_booster'), 'is drawn as the first is');
};

is($K->can('blend')->(0x000000, 0xff8040, 0.5), 0x804020, 'half way between two colours');

done_testing;
