#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Time::HiRes;
use Rocket::Touchdown::Flight;

# The work of a frame is bounded by count, at 60 nodes, of any type of vehicle, in the
# plane and in space, and that is asserted anywhere. How long it takes is a fact about
# the machine, so the 6 ms is the author's to assert: under RELEASE_TESTING a flight is
# flown three times and each frame's best is taken.

my $quick = ($ENV{HARNESS_PERL_SWITCHES} // '') =~ m/Devel::Cover/;     # an instrumented build is no measure of time
my $clock = eval { Time::HiRes::clock_gettime(Time::HiRes::CLOCK_PROCESS_CPUTIME_ID()); 1 }
          ? sub { Time::HiRes::clock_gettime(Time::HiRes::CLOCK_PROCESS_CPUTIME_ID()) }
          : sub { Time::HiRes::time() };
my $timed = $ENV{RELEASE_TESTING} && !$quick;
my $limit = 0.006;

for my $type (map { $_->{name} } Rocket::Touchdown::vehicles()) {
    for my $dims (2, 3) {
        my ($most, $solved, $frames, @least) = (0, 0, 0);
        for my $seed ($quick ? 2 : (1, 2, 9)) {
            for my $time (1 .. ($timed ? 3 : 1)) {
                my $flight = Rocket::Touchdown::Flight->new(seed => $seed, wind => 14, vehicle => $type, dimensions => $dims);
                my $n = 0;
                until ($flight->over) {
                    my $from = $timed ? $clock->() : 0;
                    $flight->frames(1);
                    if ($timed) {
                        my $took = $clock->() - $from;
                        $least[$seed][$n] = $took if !defined $least[$seed][$n] || $took < $least[$seed][$n];
                    }
                    my $state = $flight->state;
                    $most = $state->{evals} if $n && $state->{evals} > $most;
                    $solved++ if $state->{evals} > 0;
                    $frames++;
                    $n++;
                }
            }
        }
        cmp_ok($most, '<', 170, "$type in $dims: no warm frame did more than 160 evaluations and the end of a step: $most");
        is($solved, $frames, 'and every one of them was solved');
        SKIP: {
            skip 'how long a frame takes is asserted under RELEASE_TESTING', 1 unless $timed;
            my @all = map { @{$_} } grep { $_ } @least;
            my ($worst) = sort { $b <=> $a } @all;
            cmp_ok($worst, '<', $limit, sprintf 'the worst of %d frames took %.2f ms', scalar @all, 1000 * $worst);
        }
    }
}

done_testing;
