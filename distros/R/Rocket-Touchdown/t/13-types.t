#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown;
use Rocket::Touchdown::Flight;

# The types of vehicle: that each is a thing that can be, and lands.

my $quick = ($ENV{HARNESS_PERL_SWITCHES} // '') =~ m/Devel::Cover/;
my $count = $quick ? 3 : 12;
my @type = map { $_->{name} } Rocket::Touchdown::vehicles();
is($type[0], 'booster', 'the first is the booster');
is_deeply([ sort @type ], [qw/booster heavy hopper lander/], 'and there are four');
is(scalar Rocket::Touchdown::vehicles(), 4, 'which is how many there are');

for my $type (@type) {
    subtest $type => sub {
        my $c = Rocket::Touchdown::constants($type);
        is($c->{vehicle}, $type, 'its numbers');
        cmp_ok($c->{throttle_least} * $c->{thrust}, '<', $c->{dry} * $c->{gravity}, 'it can come down: idling, empty, it weighs more than it pushes');
        cmp_ok($c->{thrust}, '>', 1.4 * ($c->{dry} + $c->{fuel_most}) * $c->{gravity}, 'and stop, full');
        cmp_ok($c->{plan_least}, '>', $c->{throttle_least}, 'the plan has less at one end');
        cmp_ok($c->{plan_most}, '<', 1, 'and the other');
        is(scalar @{ $c->{places} }, 2 * $c->{engines}, 'its engines have places');
        my @sum = (0, 0);
        $sum[ $_ % 2 ] += $c->{places}[$_] for 0 .. $#{ $c->{places} };
        is_deeply([ map { sprintf '%.6f', abs } @sum ], [ '0.000000', '0.000000' ], 'about the axis');
        my ($fuel) = grep { $_->{name} eq 'fuel' } Rocket::Touchdown::Flight->settings(vehicle => $type);
        is($fuel->{max}, $c->{fuel_most}, 'it holds what it holds');
        my ($out) = grep { $_->{name} eq 'engine' } Rocket::Touchdown::Flight->inputs(vehicle => $type);
        is($out->{max}, $c->{engines}, 'and can lose what it has');
        my ($thrust) = grep { $_->{name} eq 'thrust' } Rocket::Touchdown::Flight->inputs(vehicle => $type);
        cmp_ok(abs($thrust->{min} - $c->{throttle_least}), '<', 1e-9, 'and idle as it does');
        for my $dims (2, 3) {
            my $near = 0;
            for my $seed (1 .. $count) {
                my $f = Rocket::Touchdown::Flight->new(seed => $seed, vehicle => $type, dimensions => $dims);
                is($f->vehicle, $type, 'it flies') if $seed == 1;
                $f->fly;
                my $s = $f->state;
                $near++ if $f->outcome eq 'landed' && sqrt($s->{offset} ** 2 + $s->{crossoffset} ** 2) <= 5;
            }
            cmp_ok($near, '>=', 0.9 * $count, "$near of $count land within 5 m in $dims dimensions");
        }
    };
}

for my $bad ([ [ vehicle => 'glider' ], qr/there is no glider to fly/ ], [ [ vehicle => 'hopper', fuel => 700 ], qr/fuel is not between 7\.5 and 600/ ]) {
    ok(!eval { Rocket::Touchdown::Flight->new(@{ $bad->[0] }); 1 }, "@{ $bad->[0] }");
    like($@, $bad->[1], 'and it says why');
}
ok(!eval { Rocket::Touchdown::constants('glider'); 1 }, 'nor has one any numbers');
ok(!eval { Rocket::Touchdown::Flight->new(vehicle => 'hopper')->input(engine => 2); 1 }, 'and an engine there is not does not go out');
like($@, qr/engine is not between 0 and 1/, 'and it says so');
ok(!eval { Rocket::Touchdown::Flight->settings(colour => 1); 1 }, 'settings are of a vehicle');
like($@, qr/there is no colour to ask of/, 'and dimensions, and nothing else');

done_testing;
