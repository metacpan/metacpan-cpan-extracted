use strict;
use warnings;

# this test was generated with Dist::Zilla::Plugin::Test::EOL 0.19

use Test::More 0.88;
use Test::EOL;

my @files = (
    'lib/HTTP/Message/Signature.pm',
    't/00-report-prereqs.dd',
    't/00-report-prereqs.t',
    't/01-base-plack.t',
    't/01-base.t',
    't/01-public_keys.t',
    't/02-test-data.t',
    't/web_bot_auth_architecture_v1.json',
    't/web_bot_auth_architecture_v2.json'
);

eol_unix_ok($_, { trailing_whitespace => 1 }) foreach @files;
done_testing;
