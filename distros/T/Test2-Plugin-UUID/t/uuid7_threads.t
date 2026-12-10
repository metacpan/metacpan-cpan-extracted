# Test origin: AI
use Test2::Require::Threads;
use threads;
use Test2::V0;

BEGIN { delete $ENV{TEST2_UUID_BACKEND} }

use Test2::Util::UUID ();

my $gen = Test2::Util::UUID->get_gen_uuid(backends => ['builtin'], _urandom => '/nonexistent/urandom')->{gen_uuid};

# Seed rand() in this thread so the threads inherit a used PRNG state.
my @main = map { $gen->() } 1 .. 100;
is(scalar(@main), 100, "Generated ids in the main thread");

my @threads = map {
    threads->create(sub { [map { $gen->() } 1 .. 1000] })
} 1 .. 2;
my @lists = map { $_->join } @threads;

is(scalar(@{$lists[$_]}), 1000, "Got the ids from thread $_") for 0 .. 1;

# Compare only the random part, so ids made in different milliseconds cannot hide shared rand() state.
my %seen;
my @dupes = grep { $seen{substr($_, 14)}++ } @main, map { @$_ } @lists;
is(\@dupes, [], "Threads using the rand() fallback generate distinct ids");

done_testing;
