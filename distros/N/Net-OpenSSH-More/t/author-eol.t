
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
    'lib/Net/OpenSSH/More.pm',
    'lib/Net/OpenSSH/More/Linux.pm',
    't/00-compile.t',
    't/Net-OpenSSH-More-Linux.t',
    't/Net-OpenSSH-More-badcreds.t',
    't/Net-OpenSSH-More-cache.t',
    't/Net-OpenSSH-More-options.t',
    't/Net-OpenSSH-More-perms.t',
    't/Net-OpenSSH-More-reconnect.t',
    't/Net-OpenSSH-More-resolve.t',
    't/Net-OpenSSH-More-retry.t',
    't/Net-OpenSSH-More-stderr.t',
    't/Net-OpenSSH-More-write.t',
    't/Net-OpenSSH-More.t',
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
