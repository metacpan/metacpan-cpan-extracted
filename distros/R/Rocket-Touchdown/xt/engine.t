#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use File::Temp ();
use Rocket::Touchdown::Flight;
use Rocket::Touchdown::Record;

# The engine from every compiler here, at every optimisation: one set of
# flights. And under a build that checks every product fits, with sanitizers.

plan skip_all => 'run from the distribution' unless -e 'xt/engine.c';
my $dir = File::Temp::tempdir(CLEANUP => 1);

sub built {
    my ($how) = @_;
    my $program = "$dir/engine";
    my $log = `$how -w -Iinclude -o $program xt/engine.c -lm 2>&1`;
    return $? ? undef : $program;
}

# The first type is a thousand flights' worth of hashes, in the plane and in space, and
# the others as much as that they are the same everywhere.
my @KIND = map { my $type = $_; map { "$type $_" } 2, 3 } 0 .. scalar(() = Rocket::Touchdown::vehicles()) - 1;

sub flown {
    my ($program) = @_;
    return join '', `$program 0 12`, `$program 0 12 wild`,
        map { (`$program 0 3 tame $_`, `$program 0 3 wild $_`) } @KIND;
}

my $same;
for my $cc (qw/cc gcc clang/) {
    for my $how ("$cc -O0", "$cc -O1", "$cc -O2", "$cc -O2 -DRT_PORTABLE", "$cc -O3", "$cc -O3 -march=native -funroll-loops",
                 "$cc -Os -ffast-math", "$cc -O2 -m32") {
        my $program = built($how) or next;
        my $out = flown($program);
        $same //= $out;
        ok($out eq $same, $how);
    }
}

for my $line (grep { length } (split /\n/, $same)[ 0 .. 11 ]) {
    my ($seed, undef, $frames, $hash) = split ' ', $line;
    my $flight = Rocket::Touchdown::Flight->new(seed => $seed)->fly;
    is($flight->hash, $hash, "seed $seed is that flight in perl");
    is($flight->frame, $frames, 'as long');
}

# A flight kept by C is one perl can read, and the other way about.
{
    my $program = built('cc -O2') or die 'no compiler';
    my $out = `$program keep $dir/c.flight`;
    is($?, 0, 'C flies, saves, links, replays and watches');
    my ($link, $says) = split /\n/, $out;
    my $record = Rocket::Touchdown::Record->load("$dir/c.flight");
    is_deeply([ $record->verify ], [ 1, 'landed' ], 'and perl has the same flight of the file');
    is($record->link, $link, 'and of the link');
    like($says, qr/^LANDED, /, 'and it says how it went');
}

SKIP: {
    my $program = built('cc -O2 -g -DRT_CHECKED -fsanitize=undefined,address -fno-sanitize-recover=all')
        or skip 'no sanitizers here', 2 + 2 * $#KIND;
    my $many = $ENV{EXTENDED_TESTING} ? 1000 : 40;
    my $out = `$program 0 $many 2>&1`;
    is($?, 0, "$many flights in which every product fits") or diag substr $out, -400;
    $out = `$program 0 $many wild 2>&1`;
    is($?, 0, "and $many with nonsense put in") or diag substr $out, -400;
    my $few = $many / 10;
    for my $kind (@KIND[ 1 .. $#KIND ]) {
        for my $how (qw/tame wild/) {
            $out = `$program 0 $few $how $kind 2>&1`;
            is($?, 0, "and $few $how of $kind") or diag substr $out, -400;
        }
    }
}

done_testing;
