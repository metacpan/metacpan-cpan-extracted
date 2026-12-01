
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
    'lib/App/BatchRelease.pm',
    'lib/App/BatchRelease/Credentials.pm',
    'lib/App/BatchRelease/MetaCPAN.pm',
    'lib/App/BatchRelease/Prereqs.pm',
    'lib/App/BatchRelease/Prompt.pm',
    'lib/App/BatchRelease/Release.pm',
    'lib/App/BatchRelease/Source/Git.pm',
    'lib/App/BatchRelease/State.pm',
    't/00-compile.t',
    't/App-BatchRelease-Credentials.t',
    't/App-BatchRelease-MetaCPAN.t',
    't/App-BatchRelease-Prereqs.t',
    't/App-BatchRelease-Prompt.t',
    't/App-BatchRelease-Release.t',
    't/App-BatchRelease-Source-Git.t',
    't/App-BatchRelease-State.t',
    't/App-BatchRelease.t',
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
