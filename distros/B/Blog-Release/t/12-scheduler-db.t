#!/usr/bin/env perl
use Test::Lib;
use Blog::Release::Test;
use Blog::Release::Config;
use Blog::Release::Database;

my $tmpdir = create_test_repo();

write_file('content/article/test-post.md', <<'EOF');
---
title: Test Post
description: "This is a test description that is intentionally made long enough to pass the validation requirements which need at least one hundred characters to be valid"
tags:
- test
- example
keywords:
- perl
- hugo
- indexnox
- automation
- deployment
- netlify
- seo
- blog
- release
- publication
slug: test-post-slug
draft: true
---
Test content
EOF

create_config(
  publish => [
    { name => 'test-post', type => 'article', date => today_ymd() },
  ],
);

system('git add .') == 0 or die;
system('git commit -q -m "Initial"') == 0 or die;

my $config = new_config(config_file => 'release.yml');
my $db = Blog::Release::Database->new(config => $config);
my $scheduler = new_scheduler(config => $config);

# Test: publish a post and verify it's recorded with correct date format
{
  my $posts = $scheduler->get_post_for_publication();
  is(scalar(@$posts), 1, 'got one post to publish');

  my $post = $posts->[0];
  $post->auto(1);

  # Publish the post
  $scheduler->publish_post($post);

  # Check database has correct date format
  my $published = $db->get_published_by_date(today_ymd());

  is(scalar(@$published), 1, 'post recorded in database');
  my $record = $published->[0];

  # Date should be YYYYMMDD format, not RFC3339
  is($record->{date}, today_ymd(), 'date matches today');

  is($record->{auto_released}, 1, 'marked as auto release');
  like($record->{filename}, qr/test-post\.md$/, 'correct filename');
}

# Test: already_published_today returns true after publishing
{
  ok($db->already_published_today(), 'detects post published today');
}

# Test: publishing same post twice doesn't create duplicate
{
  my $posts = $scheduler->get_post_for_publication();

  is(
    scalar(@$posts),
    0,
    'already published manual post is not scheduled again',
  );
}

# Test: auto-release doesn't run if already published today
{
  # Add a draft to the queue
  create_config(
    publish => [
      { name => 'test-post', type => 'article', date => today_ymd() },
      { name => 'draft-post', type => 'article' },  # No date - auto-release
    ],
  );

  write_file('content/article/draft-post.md', <<'EOF');
---
title: Draft Post
description: Draft description that is long enough to pass validation
tags: ["draft", "test"]
slug: draft-post-slug
draft: true
---
Draft content
EOF

  system('git add .') == 0 or die;
  system('git commit -q -m "Add draft"') == 0 or die;

  $config = new_config(config_file => 'release.yml');
  $scheduler = new_scheduler(config => $config);

  my $auto_post = $scheduler->get_automatic_post();

  ok(!$auto_post, 'auto-release blocked because already published today');
}

# Test: rebuild clears bad data
{
  # Manually insert bad record with RFC3339 date
  $db->dbh->do(
    'INSERT INTO published (date, filename, type, auto_released) VALUES (?, ?, ?, ?)',
    undef,
    '2026-03-10T01:14:49-04:00',
    'bad-record.md',
    'article',
    0
  );

  my $before = $db->get_published_count();

  $db->rebuild();

  my $after = $db->get_published_count();

  # Should only have records from filesystem (properly formatted)
  ok($after < $before, 'rebuild removed bad records');

  # All remaining records should have YYYYMMDD format
  my $sth = $db->dbh->prepare('SELECT date FROM published');
  $sth->execute();

  while (my $row = $sth->fetchrow_hashref) {
    like($row->{date}, qr/^\d{8}$/, 'all dates in YYYYMMDD format after rebuild');
  }
}

# Test: rebuild from scratch (no existing database)
{
  unlink '.blog-release.db';

  my $fresh_db = Blog::Release::Database->new(config => $config);

  my $count = $fresh_db->get_published_count();

  ok($count > 0, 'rebuild populates database from filesystem');

  my $published = $fresh_db->get_published_by_date(today_ymd());
  is(scalar(@$published), 1, 'found published post from filesystem');

  my $record = $published->[0];
  like($record->{filename}, qr/test-post\.md$/, 'correct filename from rebuild');
  like($record->{date}, qr/^\d{8}$/, 'date in YYYYMMDD format from rebuild');
}

done_testing();
