use strict;
use warnings;

# this test was generated with Dist::Zilla::Plugin::Test::NoTabs 0.15

use Test::More 0.88;
use Test::NoTabs;

my @files = (
    'lib/Hash/Util/Merge.pm',
    't/00-report-prereqs.dd',
    't/00-report-prereqs.t',
    't/01-simple.t',
    't/02-free-argument-list.t',
    't/03-locked.t',
    't/etc/perlcritic.rc'
);

notabs_ok($_) foreach @files;
done_testing;
