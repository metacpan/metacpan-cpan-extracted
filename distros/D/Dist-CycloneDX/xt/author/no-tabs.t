use strict;
use warnings;

# this test was generated with Dist::Zilla::Plugin::Test::NoTabs 0.15

use Test::More 0.88;
use Test::NoTabs;

my @files = (
    'lib/Dist/CycloneDX.pm',
    't/00-report-prereqs.dd',
    't/00-report-prereqs.t',
    't/data/4484f92cbc7c0459.json',
    't/simple-live.t',
    't/simple-simulated.t'
);

notabs_ok($_) foreach @files;
done_testing;
