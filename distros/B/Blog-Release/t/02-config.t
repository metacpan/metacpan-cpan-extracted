#!/usr/bin/env perl
use Test::Lib;
use Blog::Release::Test;
use Blog::Release::Config;

# Test loading config
my $config = Blog::Release::Config->new(config_file => "t/fixtures/release.yml");
isa_ok($config, 'Blog::Release::Config');

# Test basic accessors
is($config->timezone, 'America/Aruba', 'timezone loaded');
is($config->builddir, 'public', 'builddir loaded');
is($config->filemap, 'filemap', 'filemap loaded');

# Test site config
my $site = $config->site;
is($site->{hostname}, 'example.com', 'site hostname');
is($site->{id}, 'test-site-id', 'site id');
is($site->{indexnow}, 'test-key-123', 'indexnow key');

# Test defaults
my $defaults = $config->defaults;
ok(!$defaults->{draft}, 'default draft is false');
ok(!$defaults->{announce}, 'default announce is false');

# Test type config
my $article_cfg = $config->type_config('article');
is($article_cfg->{path}, 'article', 'article path');

my ($min, $max) = $config->description_limits('article');
is($min, 100, 'article desc min');
is($max, 180, 'article desc max');

($min, $max) = $config->description_limits('devnull');
is($min, 30, 'devnull desc min');
is($max, 180, 'devnull desc max');

# Test queues
my $publish = $config->publish_queue;
cmp_deeply(
  $publish,
  [
    { name => 'test-article.md', type => 'article', date => '20260309' },
    ignore()
  ],
  "Publish queue"
);

my $announce = $config->announce_queue;
cmp_deeply(
  $announce,
  [
    {
      announce => 'This is a test announcement',
      name => 'test-article.md',
      type => 'article',
      date => '20260315'
    },
  ],
  "Announce queue"
);

# Test searchengines
my $engines = $config->searchengines;
cmp_deeply($engines, [qw(api.indexnow.org www.bing.com)], "search engines");

throws_ok(
  sub { Blog::Release::Config->new(config_file => 'nonexistent.yml'); },
  qr/not found/,
  'dies on missing config file',
);

done_testing();

