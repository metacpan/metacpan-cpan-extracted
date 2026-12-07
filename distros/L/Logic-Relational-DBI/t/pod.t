#!/usr/bin/env perl

use v5.38;
use feature 'try';
no warnings 'experimental::try';
use Test::More;

if (!$ENV{RELEASE_TESTING}) {
    plan(skip_all => 'Author tests not required for installation');
}

my $min_tp = 1.22;
try {
    require Test::Pod;
    Test::Pod->VERSION($min_tp);
    Test::Pod->import;
} catch ($e) {
    plan(skip_all => "Test::Pod $min_tp required for testing POD");
}

all_pod_files_ok();
