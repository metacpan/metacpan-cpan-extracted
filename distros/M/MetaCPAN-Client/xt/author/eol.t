use strict;
use warnings;

# this test was generated with Dist::Zilla::Plugin::Test::EOL 0.19

use Test::More 0.88;
use Test::EOL;

my @files = (
    'lib/MetaCPAN/Client.pm',
    'lib/MetaCPAN/Client/Author.pm',
    'lib/MetaCPAN/Client/Cover.pm',
    'lib/MetaCPAN/Client/Cve.pm',
    'lib/MetaCPAN/Client/Distribution.pm',
    'lib/MetaCPAN/Client/DownloadURL.pm',
    'lib/MetaCPAN/Client/Favorite.pm',
    'lib/MetaCPAN/Client/File.pm',
    'lib/MetaCPAN/Client/Mirror.pm',
    'lib/MetaCPAN/Client/Module.pm',
    'lib/MetaCPAN/Client/Package.pm',
    'lib/MetaCPAN/Client/Permission.pm',
    'lib/MetaCPAN/Client/Pod.pm',
    'lib/MetaCPAN/Client/Release.pm',
    'lib/MetaCPAN/Client/Request.pm',
    'lib/MetaCPAN/Client/ResultSet.pm',
    'lib/MetaCPAN/Client/Role/Entity.pm',
    'lib/MetaCPAN/Client/Role/HasUA.pm',
    'lib/MetaCPAN/Client/Scroll.pm',
    'lib/MetaCPAN/Client/Types.pm',
    't/00-compile.t',
    't/00-report-prereqs.dd',
    't/00-report-prereqs.t',
    't/api/_get.t',
    't/api/_get_or_search.t',
    't/api/_search.t',
    't/api/author.t',
    't/api/count.t',
    't/api/cover.t',
    't/api/cve.t',
    't/api/distribution.t',
    't/api/download_url.t',
    't/api/favorite.t',
    't/api/file.t',
    't/api/module.t',
    't/api/package.t',
    't/api/permission.t',
    't/api/pod.t',
    't/api/release.t',
    't/api/reverse-dependencies.t',
    't/entity.t',
    't/lib/MCTest.pm',
    't/query_boolean.t',
    't/request.t',
    't/result_custom.t',
    't/resultset.t',
    't/scroll.t',
    't/ua_trap.t'
);

eol_unix_ok($_, { trailing_whitespace => 1 }) foreach @files;
done_testing;
