#!/usr/bin/env perl
use 5.014;
use strict;
use warnings;

use Getopt::Long qw/GetOptions/;
use Rocket::Touchdown::Flight;

# How the guidance fares as things get worse: of so many seeds, how many land,
# and within 5 m, in a wind of so much, or with an engine out so long after the
# start. Across as many processes as are asked for.
#
#     perl -Mblib bench/wind.pl --flights 200 --jobs 4

GetOptions('flights=i' => \(my $flights = 200), 'jobs=i' => \(my $jobs = 1)) or die "no such option\n";

sub tried {
    my ($name, $fly) = @_;
    my (@read, $landed, $near);
    for my $job (0 .. $jobs - 1) {
        pipe my $from, my $to or die "pipe: $!";
        my $pid = fork // die "fork: $!";
        if (!$pid) {
            my ($l, $n) = (0, 0);
            for my $seed (grep { $_ % $jobs == $job } 0 .. $flights - 1) {
                my $flight = $fly->($seed)->fly;
                next unless $flight->outcome eq 'landed';
                $l++;
                $n++ if abs $flight->state->{offset} <= 5;
            }
            print {$to} "$l $n\n";
            close $to;
            exit 0;
        }
        close $to;
        push @read, $from;
    }
    for my $from (@read) {
        my ($l, $n) = split ' ', <$from>;
        $landed += $l;
        $near += $n;
    }
    1 while wait != -1;
    printf "%-28s %3d of %d land, %3d within 5 m\n", $name, $landed, $flights, $near;
    return;
}

for my $wind (0, 5, 10, 15, 20, 25, 30, 35, 40) {
    tried("a wind of $wind m/s", sub {
        my ($seed) = @_;
        return Rocket::Touchdown::Flight->new(seed => $seed, wind => $seed % 2 ? $wind : -$wind);
    });
}
for my $after (1, 3, 6, 10) {
    tried("an outer engine out at $after s", sub {
        my ($seed) = @_;
        my $flight = Rocket::Touchdown::Flight->new(seed => $seed);
        $flight->frames(32 * $after);
        $flight->input(engine => $seed % 2 ? 1 : 3) unless $flight->over;
        return $flight;
    });
}
