use strict;
use warnings;

# This test was generated with Dist::Zilla::Plugin::Test::MixedScripts v0.2.4.

use Test2::Tools::Basic 1.302200;

use Test::MixedScripts qw( file_scripts_ok );

my @scxs = (  );

my @files = (
    'lib/Hash/Util/Merge.pm',
    't/00-report-prereqs.dd',
    't/00-report-prereqs.t',
    't/01-simple.t',
    't/02-free-argument-list.t',
    't/03-locked.t',
    't/etc/perlcritic.rc'
);

file_scripts_ok($_, { scripts => \@scxs } ) for @files;

done_testing;
