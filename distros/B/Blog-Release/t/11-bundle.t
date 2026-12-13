#!/usr/bin/env perl
use Test::Lib;
use Blog::Release::Test;
use Blog::Release::Config;
use Blog::Release::CLI::Validate;
use File::Path qw(make_path);

my $tmpdir = create_test_repo();

# Create test posts - regular file
create_post(
  name => 'regular-post',
  frontmatter => {
    title => 'Regular Post',
    description => 'x' x 100,
    tags => ['test', 'regular'],
    slug => 'regular-post-slug',
    draft => 'true',
  },
);

# Create test posts - bundle
make_path('content/article/bundle-post');
write_file('content/article/bundle-post/index.md', <<'EOF');
---
title: "Bundle Post"
description: "A bundle post with enough description to pass validation checks and be considered valid content"
tags: ["test", "bundle"]
slug: "bundle-post-slug"
draft: true
---
Bundle content here
EOF

# Create config with both in queue
create_config(
  publish => [
    { name => 'regular-post', type => 'article', date => today_ymd() },
    { name => 'bundle-post', type => 'article', date => today_ymd() },
  ],
);

system('git add .') == 0 or die;
system('git commit -q -m "Initial"') == 0 or die;

my $config = new_config(config_file => 'release.yml');

# Test that both regular and bundle posts can be found from queue
{
  my $validator = Blog::Release::CLI::Validate->new(
    _cli_args => { config => 'release.yml' }
  );

  my @posts = $validator->_collect_from_queue();

  is(scalar(@posts), 2, 'collects both posts from queue');

  # Test creating posts from queue entries
  foreach my $item (@posts) {
    my $post = $validator->_create_post($item);
    ok($post, "created post for $item->{entry}{name}");

    if ($item->{entry}{name} eq 'bundle-post') {
      ok($post->is_bundle, 'bundle post detected as bundle');
      like($post->file, qr/bundle-post\/index\.md$/, 'bundle path resolved');
    }
    else {
      ok(!$post->is_bundle, 'regular post not detected as bundle');
      like($post->file, qr/regular-post\.md$/, 'regular path resolved');
    }
  }
}

# Test validation doesn't crash on bundles
{
  my $validator = Blog::Release::CLI::Validate->new(
    _cli_args => { config => 'release.yml' }
  );

  lives_ok {
    my @posts = $validator->_collect_from_queue();
    $validator->_validate_all_posts(\@posts);
  } 'validates both regular and bundle posts without error';
}

done_testing();
