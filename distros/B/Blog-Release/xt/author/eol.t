use strict;
use warnings;

# this test was generated with Dist::Zilla::Plugin::Test::EOL 0.19

use Test::More 0.88;
use Test::EOL;

my @files = (
    'bin/blog-release',
    'lib/Blog/Release.pm',
    'lib/Blog/Release/CLI.pm',
    'lib/Blog/Release/CLI/Init.pm',
    'lib/Blog/Release/CLI/Lingua.pm',
    'lib/Blog/Release/CLI/Main.pm',
    'lib/Blog/Release/CLI/Publish.pm',
    'lib/Blog/Release/CLI/RSS.pm',
    'lib/Blog/Release/CLI/Role/Base.pm',
    'lib/Blog/Release/CLI/Schedule.pm',
    'lib/Blog/Release/CLI/Validate.pm',
    'lib/Blog/Release/Config.pm',
    'lib/Blog/Release/Database.pm',
    'lib/Blog/Release/FileMap.pm',
    'lib/Blog/Release/Git.pm',
    'lib/Blog/Release/Notifier/SEO.pm',
    'lib/Blog/Release/Post.pm',
    'lib/Blog/Release/Post/Lingua.pm',
    'lib/Blog/Release/Publisher.pm',
    'lib/Blog/Release/Publisher/CleanPublicationRSS.pm',
    'lib/Blog/Release/Scheduler.pm',
    'lib/Blog/Release/Shortcode/Color.pm',
    'lib/Blog/Release/Shortcode/Details.pm',
    'lib/Blog/Release/Shortcode/Links.pm',
    't/00-compile.t',
    't/01-basic.t',
    't/02-config.t',
    't/03-post.t',
    't/04-git.t',
    't/06-scheduler.t',
    't/07-database.t',
    't/08-filemap.t',
    't/09-publisher.t',
    't/10-notifier-seo.t',
    't/11-bundle.t',
    't/12-scheduler-db.t',
    't/13-tags-keywords.t',
    't/14-rss-feed.t',
    't/15-publish-cli.t',
    't/16-rss-cli.t',
    't/fixtures/content/article/20260309-test-article.md',
    't/fixtures/content/article/20260310-bundle-post/index.md',
    't/fixtures/content/article/draft-article.md',
    't/fixtures/content/article/minimal-post.md',
    't/fixtures/release.yml',
    't/lib/Blog/Release/Test.pm',
    't/lib/Blog/Release/Test/Fixtures.pm',
    't/lib/Blog/Release/Test/Repo.pm',
    't/lib/Blog/Release/Test/Util.pm',
    't/scheduler-fixtures/content/article/test-schedule.md',
    't/scheduler-fixtures/release.yml'
);

eol_unix_ok($_, { trailing_whitespace => 1 }) foreach @files;
done_testing;
