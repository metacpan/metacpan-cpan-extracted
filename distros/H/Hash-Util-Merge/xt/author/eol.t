use strict;
use warnings;

# this test was generated with Dist::Zilla::Plugin::Test::EOL 0.19

use Test::More 0.88;
use Test::EOL;

my @files = (
    'lib/Hash/Util/Merge.pm',
    't/00-report-prereqs.dd',
    't/00-report-prereqs.t',
    't/01-simple.t',
    't/02-free-argument-list.t',
    't/03-locked.t',
    't/etc/perlcritic.rc'
);

eol_unix_ok($_, { trailing_whitespace => 1 }) foreach @files;
done_testing;
