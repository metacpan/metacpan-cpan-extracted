#!/usr/bin/perl -w
# Test origin: human

use Test2::V0;

for (1 .. 100) {
    ok(1, "pass");
}

subtest foo => sub {
    ok(1, "sub-pass");
};

done_testing;
