#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown::Flight;

# The script that tries the seeds.

plan skip_all => 'run from the distribution' unless -e 'bench/seeds.pl';
plan skip_all => 'no fork here' if $^O eq 'MSWin32';

delete $ENV{PERL5OPT} if ($ENV{PERL5OPT} // '') =~ m/Devel::Cover/;      # it is not what is covered
my @perl = ($^X, map { "-I$_" } @INC);

sub ran {
    open my $from, '-|', @perl, 'bench/seeds.pl', @_ or die "cannot run it: $!";
    my $out = do { local $/; <$from> };
    close $from;
    return ($? >> 8, $out);
}

my ($status, $out) = ran('--seeds', '3,5-6', '--jobs', 2);
is($status, 0, 'enough of them land');
like($out, qr/^booster in the plane: 3 of 3 land, 3 within 5 m, 100\.0%$/m, 'and it says how many');
like($out, qr/^  ms a frame /m, 'and how long a frame takes');

($status, $out) = ran('--first', 7, '--count', 2, '--vehicle', 'hopper', '--3d', '--each', '--time', '--jobs', 1);
my @line = split /\n/, $out;
is(scalar @line, 3, 'or each of them');
like($line[0], qr/^vehicle\tdimensions\tseed\toutcome\toff/, 'under what it is');
my @row = split /\t/, $line[1];
is_deeply([ @row[ 0 .. 2 ] ], [ 'hopper', 3, 7 ], 'in order');
is($row[-1], Rocket::Touchdown::Flight->new(seed => 7, vehicle => 'hopper', dimensions => 3)->fly->hash, 'and it is the flight it is');
like($row[-2], qr/\A[0-9]+\.[0-9]{3}\z/, 'timed, as finely as the clock here tells it');

($status, $out) = ran('--seeds', 3, '--height', 300, '--speed', 200, '--jobs', 1);
is($status, 1, 'too few is a failure');
like($out, qr/^  seed 3 +hard .* touchdown --seed 3 --height=300 --speed=200$/m, 'and it says how to watch it');

($status, $out) = ran('--seeds', 4, '--put', '3:engine=3', '--put', '1.5:kick=5', '--each', '--jobs', 1);
my $f = Rocket::Touchdown::Flight->new(seed => 4);
$f->frames(48);
$f->input(kick => 5)->frames(48);
$f->input(engine => 3)->fly;
like($out, qr/\t${\$f->hash}$/m, 'and things may be put in');

done_testing;
