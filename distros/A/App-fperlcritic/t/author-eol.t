
BEGIN {
  unless ($ENV{AUTHOR_TESTING}) {
    print qq{1..0 # SKIP these tests are for testing by the author\n};
    exit
  }
}

use strict;
use warnings;

# this test was generated with Dist::Zilla::Plugin::Test::EOL 0.19

use Test::More 0.88;
use Test::EOL;

my @files = (
    'lib/App/fperlcritic.pm',
    'lib/App/fperlcritic/Index.pm',
    'lib/App/fperlcritic/Isolated.pm',
    'lib/App/fperlcritic/Runner.pm',
    'lib/App/fperlcritic/Worker.pm',
    't/00-compile.t',
    't/App-fperlcritic-Index.t',
    't/App-fperlcritic-Isolated.t',
    't/App-fperlcritic-Runner.t',
    't/App-fperlcritic-Worker.t',
    't/App-fperlcritic.t',
    't/author-critic.t',
    't/author-distmeta.t',
    't/author-eol.t',
    't/author-minimum-version.t',
    't/author-mojibake.t',
    't/author-no-tabs.t',
    't/author-pod-coverage-more.t',
    't/author-pod-linkcheck.t',
    't/author-pod-syntax.t',
    't/author-synopsis.t',
    't/author-test-version.t',
    't/release-cpan-changes.t',
    't/release-dist-manifest.t',
    't/release-kwalitee.t',
    't/release-meta-json.t',
    't/release-unused-vars.t'
);

eol_unix_ok($_, { trailing_whitespace => 1 }) foreach @files;
done_testing;
