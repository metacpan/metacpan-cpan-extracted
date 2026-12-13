#!/usr/bin/env perl
use 5.014;
use strict;
use warnings;

use Rocket::Touchdown::Fixed;
use Rocket::Touchdown::Solver;

# The problems the reference is asked, for seeds 0 to 999: each seed's standard
# start, in a vacuum, as the guidance would be asked it on the first frame.
#
#     cc -O3 -ffast-math -march=native -o gfold_ref xt/reference/gfold_ref.c -lm
#     perl -Mblib xt/reference/problems.pl > problems
#     ./gfold_ref < problems | sort -n > answers         # half an hour on 4 cores, in parts
#     perl -Mblib xt/reference/problems.pl --answers answers > t/data/reference.txt
#
# With -3 the problems are in space, for gfold_ref built with -DDIMS=3, and the
# answers go to t/data/reference3.txt. Those take some hours.

my $dims = @ARGV && $ARGV[0] eq '-3' ? (shift, 3)[1] : 2;
my @FIELD = (qw/x z vx vz/, ($dims == 3 ? qw/y vy/ : ()), qw/mass tmin tmax vfz tilt tilt_end tilt_rate slope slope_slack/);

# What the answers are answers to: a fingerprint of every problem.
my $print = Rocket::Touchdown::Fixed::hash(0);
my @line;
for my $seed (0 .. 999) {
    my $flight = Rocket::Touchdown::Flight->new(seed => $seed, dimensions => $dims);
    my $solver = Rocket::Touchdown::Solver->new(flight => $flight, along => 0, wind => 0, wind_y => 0);
    my ($number, $raw) = ($solver->problem, $solver->problem(1));
    $print = Rocket::Touchdown::Fixed::hash($print >> 1, @{$raw}{@FIELD});
    push @line, join ' ', $seed, map { sprintf '%.9f', $number->{$_} } @FIELD;
}

if (@ARGV && $ARGV[0] eq '--answers') {
    open my $fh, '<', $ARGV[1] or die "cannot read $ARGV[1]: $!";
    print "# fuel (kg) and time of flight (s) of the offline reference, by seed\n",
          "# see xt/reference/gfold_ref.c; problems $print\n";
    while (my $line = <$fh>) {
        my ($seed, $fuel, $tf) = split ' ', $line;
        printf "%d %.3f %.3f\n", $seed, $fuel, $tf;
    }
    exit 0;
}
print "$_\n" for @line;
