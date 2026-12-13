#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown::Flight;

# Seeded flights, flown to the ground. All thousand when they are asked for,
# which takes some minutes; a sample when not.

my $quick = ($ENV{HARNESS_PERL_SWITCHES} // '') =~ m/Devel::Cover/;     # an instrumented build is ten times slower
my $all = $ENV{RELEASE_TESTING} || $ENV{EXTENDED_TESTING};

# The acceptance flights are the first type's in the plane. The rest are held to the same.
for my $kind (map { my $type = $_->{name}; map { [ $type, $_ ] } 2, 3 } Rocket::Touchdown::vehicles()) {
    my ($type, $dims) = @{$kind};
    my $first = $type eq 'booster' && $dims == 2;
    my $every = $quick ? 500 : $all ? 1 : $first ? 20 : 50;
    my @seed = grep { $_ % $every == 0 } 0 .. 999;
    subtest "$type in $dims" => sub {
        my ($near, $down, %outcome, @far) = (0, 0);
        my $c = Rocket::Touchdown::constants($type);
        my %over;
        for my $seed (@seed) {
            my $flight = Rocket::Touchdown::Flight->new(seed => $seed, vehicle => $type, dimensions => $dims);
            my $was;
            while ($flight->frames(8)) {
                my $s = $flight->state;
                $over{gimbal}++ if abs $s->{gimbal} > $c->{gimbal_most} + 1e-8 || abs $s->{gimbal_y} > $c->{gimbal_most} + 1e-8;
                $over{throttle}++ if $s->{fuel} && !$flight->over && ($s->{level} < $c->{throttle_least} - 1e-8 || $s->{level} > 1);
                $over{slew}++ if $was && !$flight->over && abs($s->{level} - $was->{level}) > $c->{throttle_slew} * 8 / 32 + 1e-6;
                $was = $s;
            }
            my $s = $flight->state;
            my $off = sqrt($s->{offset} ** 2 + $s->{crossoffset} ** 2);
            $outcome{ $flight->outcome }++;
            $down++ if $flight->outcome eq 'landed';
            if ($flight->outcome eq 'landed' && $off <= 5) { $near++ }
            else { push @far, sprintf 'seed %d: %s, %.1f m', $seed, $flight->outcome, $off }
        }
        if (@far < 12) { diag "$type in $dims: $_" for @far }
        cmp_ok($near, '>=', 0.95 * @seed, sprintf '%d of %d land within 5 m of the centre', $near, scalar @seed);
        cmp_ok($down, '>=', @seed > 100 ? 0.97 * @seed : @seed - 1, join ', ', map { "$outcome{$_} $_" } sort keys %outcome);
        is_deeply(\%over, {}, 'and no limit of the vehicle is passed in any of them');
    };
}

done_testing;
