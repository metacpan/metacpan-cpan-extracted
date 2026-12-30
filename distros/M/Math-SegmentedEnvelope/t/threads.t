use strict;
use warnings;
use Config;
BEGIN {
    unless ($Config{useithreads} && eval { require threads; threads->import; 1 }) {
        print "1..0 # SKIP needs a perl built with ithreads\n";
        exit 0;
    }
}
use Test::More;
use Math::SegmentedEnvelope qw(env bundle);

my @formulas = ('t^2', 'sin(t)/2', 'smoothstep');
my @envelopes = map { env([[0, 1], [1], [1]], morpher_formula => $_) } @formulas;
my @statics   = map { $_->static } @envelopes;
my @before    = map { $_->at(0.5) } @envelopes;

for my $round (1 .. 3) {
    my @kids = map {
        threads->create(sub {
            my $sum = 0;
            for my $i (1 .. 50) {
                $sum += env([[0, 1], [1], [1]], morpher_formula => $_)->clone->at(0.5) for @formulas;
            }
            return $sum;
        });
    } 1 .. 4;
    my $want = 0;
    $want += $_ for @before;
    for my $kid (@kids) {
        my $got = $kid->join;
        ok(abs($got - 50 * $want) < 1e-6, "round $round: envelopes made inside a thread work");
    }
}

is_deeply([map { $_->at(0.5) } @envelopes], \@before, 'envelopes survive thread exit');
is_deeply([map { $_->(0.5) } @statics], \@before, 'static evaluators survive thread exit');

my $bundle = bundle(a => $envelopes[0]);
is(threads->create(sub { defined $$bundle ? 1 : 0 })->join, 0, 'bundles are not copied into threads');
is($bundle->at(0.5), $before[0], 'and survive thread exit');

done_testing;
