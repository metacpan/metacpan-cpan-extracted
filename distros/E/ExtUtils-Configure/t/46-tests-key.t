use strict;
use warnings;
use Test::More;
use ExtUtils::Configure ();

sub args { return ExtUtils::Configure::arguments(NAME => 'Some::Dist', @_) }

is(args(tests => 'recursive')->{test}{TESTS}, 't/*.t t/*/*.t', 'recursive takes in a level below t/');
is(args(tests => 'recursive', test => { TESTS => 't/only.t' })->{test}{TESTS}, 't/only.t',
    'a TESTS the file gave is left');
is(args(tests => 'recursive', test => { TEST_VERBOSE => 1 })->{test}{TEST_VERBOSE}, 1,
    'and other keys of test are kept');
ok(!exists args()->{test}, 'no key, no test');

done_testing;
