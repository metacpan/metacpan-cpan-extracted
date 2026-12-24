use strict;
use warnings;

# this test was generated with Dist::Zilla::Plugin::Test::NoTabs 0.15

use Test::More 0.88;
use Test::NoTabs;

my @files = (
    'lib/Dist/AutomationPolicy.pm',
    't/00-report-prereqs.dd',
    't/00-report-prereqs.t',
    't/01-common.t',
    't/02-synopsis.t',
    't/03-from-json-keys.t'
);

notabs_ok($_) foreach @files;
done_testing;
