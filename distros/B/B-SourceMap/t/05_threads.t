use v5.38;
use Test2::Require::Threads;
use Test2::V0;
use threads;

use lib 't/lib';
use Compiled qw(write_module);
use B::SourceMap;

my @paths = map { write_module('sub { $_[0] && $_[1] || 1 }') } 1 .. 3;

my sub count ($path, $code = sub { do $path }) { return scalar B::SourceMap->record($path, $code)->@* }

# Test2 has to be loaded before the first thread, which its first test does
is count($paths[0]), 2, 'recorded in the first thread';
is threads->create(sub { count($paths[0]) })->join, 2, 'recorded in another thread';

my $inside;
my $outside = count(
    $paths[1],
    sub {
        do $paths[1];
        # The same file, once left out and once recorded by the thread itself
        $inside = threads->create(sub { do $paths[1]; return count($paths[1]) + count($paths[2]) })->join;
    }
);
is $outside, 2, 'what the other thread compiles is left out';
is $inside, 4, 'the other thread records at the same time';

my @threads = map { my $path = $_; threads->create(sub { return map { count($path) } 1 .. 50 }) } @paths;
is [ map { $_->join } @threads ], [ (2) x 150 ], 'several threads at once';

done_testing;
