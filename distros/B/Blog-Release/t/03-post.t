#!/usr/bin/env perl
use Test::Lib;
use Blog::Release::Test;
use Blog::Release::Config;
use Blog::Release::Post;
use FindBin;

my $config = Blog::Release::Config->new(config_file => "t/fixtures/release.yml");

# Test loading a complete post
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/20260309-test-article.md",
    config => $config
  );

  isa_ok($post, 'Blog::Release::Post');
  is($post->title, 'Test Article', 'title parsed');
  is($post->slug, 'test-article-a1b2', 'slug parsed');
  like($post->description, qr/test article/, 'description parsed');
  cmp_deeply($post->tags, ['test', 'article', 'blog'], 'tags parsed');
  is($post->is_draft, 0, 'not draft');
  is($post->date, '2026-03-09', 'date parsed');
  like($post->content, qr/multiple paragraphs/, 'content parsed');
}

# Test auto-population of missing fields
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/minimal-post.md",
    config => $config
  );

  is($post->description, "", 'description auto-populated to empty string');
  cmp_deeply($post->tags, [], 'tags auto-populated to empty array');
  is($post->is_draft, 1, 'draft defaults to true');
}

# Test bundle detection
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/20260310-bundle-post/index.md",
    config => $config
  );

  ok($post->is_bundle, 'detects page bundle');
  is($post->title, 'Bundle Post', 'bundle title');
}

# Test single file detection
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/20260309-test-article.md",
    config => $config
  );

  ok(!$post->is_bundle, 'detects single file');
}

# Test date prefix detection
{
  my $dated = Blog::Release::Post->new(
    file => "t/fixtures/content/article/20260309-test-article.md",
    config => $config
  );
  ok($dated->has_date_prefix, 'detects date prefix in filename');

  my $undated = Blog::Release::Post->new(
    file => "t/fixtures/content/article/draft-article.md",
    config => $config
  );
  ok(!$undated->has_date_prefix, 'detects no date prefix');

  my $bundle = Blog::Release::Post->new(
    file => "t/fixtures/content/article/20260310-bundle-post/index.md",
    config => $config
  );
  ok($bundle->has_date_prefix, 'detects date prefix in bundle dirname');
}

# Test type inference
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/draft-article.md",
    config => $config
  );
  is($post->type, 'article', 'infers type from x-type in frontmatter');
}

# Test slug generation
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/minimal-post.md",
    config => $config
  );

  $post->set(date => '20260309');
  my $slug = $post->generate_slug();

  like($slug, qr/^minimal-post-[a-f0-9]{4}$/, 'generates slug with MD5 suffix');

  my $slug2 = $post->generate_slug('20260309');
  is($slug, $slug2, 'slug generation is deterministic');
}

# Test validation - valid post
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/20260309-test-article.md",
    config => $config
  );

  my $result = $post->validate_issues();
  cmp_deeply($result->{errors}, [], 'valid post has no errors');
  cmp_deeply($result->{warnings}, [], 'valid post has no warnings');
}

# Test validation - draft/filename mismatch
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/20260309-test-article.md",
    config => $config
  );
  $post->set(draft => 1);

  my $result = $post->validate_issues();
  cmp_deeply(
    $result->{errors},
    superbagof(re(qr/Dated file cannot have draft: true/)),
    'dated draft is always error'
  );
}

# Test validation - undated non-draft
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/draft-article.md",
    config => $config
  );
  $post->set(draft => 0);

  my $result = $post->validate_issues();
  cmp_deeply(
    $result->{errors},
    superbagof(re(qr/Undated file must have draft: true/)),
    'undated non-draft is always error'
  );
}

# Test time-aware validation - 0 days out (errors)
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/20260309-test-article.md",
    config => $config
  );

  my $today = DateTime->now(time_zone => $config->timezone)->ymd;
  $post->set(date => $today);
  $post->set(description => "Too short");
  $post->set(tags => ['one']);
  $post->set(slug => "");

  my $result = $post->validate_issues();
  cmp_deeply(
    $result->{errors},
    superbagof(
      re(qr/Description length/),
      re(qr/at least 2 tags/),
      re(qr/Missing slug/)
    ),
    'content issues are errors on publish day'
  );
  cmp_deeply($result->{warnings}, [], 'no warnings on publish day');
}

# Test time-aware validation - on warning threshold
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/20260309-test-article.md",
    config => $config
  );

  my $future = DateTime->now(time_zone => $config->timezone)->add(days => 7)->ymd;
  $post->set(date => $future);
  $post->set(description => "Too short");
  $post->set(tags => ['one']);

  my $result = $post->validate_issues();
  cmp_deeply($result->{errors}, [], 'no errors on warning threshold');
  cmp_deeply(
    $result->{warnings},
    superbagof(re(qr/Description length/), re(qr/at least 2 tags/)),
    'content issues are warnings on threshold day'
  );
}

# Test time-aware validation - not on threshold
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/20260309-test-article.md",
    config => $config
  );

  my $future = DateTime->now(time_zone => $config->timezone)->add(days => 10)->ymd;
  $post->set(date => $future);
  $post->set(description => "Too short");
  $post->set(tags => ['one']);

  my $result = $post->validate_issues();
  cmp_deeply($result->{errors}, [], 'no errors when not on threshold');
  cmp_deeply($result->{warnings}, [], 'no warnings when not on threshold');
}

# Test validation - drafts skip content validation
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/draft-article.md",
    config => $config
  );

  $post->set(tags => []);
  $post->set(description => "");

  my $result = $post->validate_issues();
  cmp_deeply($result->{errors}, [], 'drafts have no content errors');
  cmp_deeply($result->{warnings}, [], 'drafts have no content warnings');
}

# Test calculate_days_until
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/20260309-test-article.md",
    config => $config
  );

  my $today = DateTime->now(time_zone => $config->timezone)->ymd;
  $post->set(date => $today);
  is($post->calculate_days_until(), 0, 'today is 0 days');

  my $tomorrow = DateTime->now(time_zone => $config->timezone)->add(days => 1)->ymd;
  $post->set(date => $tomorrow);
  is($post->calculate_days_until(), 1, 'tomorrow is 1 day');

  my $week = DateTime->now(time_zone => $config->timezone)->add(days => 7)->ymd;
  $post->set(date => $week);
  is($post->calculate_days_until(), 7, 'week from now is 7 days');
}

# Test should_warn
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/20260309-test-article.md",
    config => $config
  );

  ok($post->should_warn(14), '14 days is on default threshold');
  ok($post->should_warn(7), '7 days is on default threshold');
  ok($post->should_warn(3), '3 days is on default threshold');
  ok($post->should_warn(2), '2 days is on default threshold');
  ok($post->should_warn(1), '1 day is on default threshold');

  ok(!$post->should_warn(10), '10 days is not on threshold');
  ok(!$post->should_warn(0), '0 days is not a warning threshold');
}

# Test slug length validation
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/20260309-test-article.md",
    config => $config
  );

  my $today = DateTime->now(time_zone => $config->timezone)->ymd;
  $post->set(date => $today);
  $post->set(slug => "short");

  my $result = $post->validate_issues();
  cmp_deeply(
    $result->{errors},
    superbagof(re(qr/Slug is too short/)),
    'detects slug shorter than 10 chars'
  );
}

# Test set method
{
  my $post = Blog::Release::Post->new(
    file => "t/fixtures/content/article/minimal-post.md",
    config => $config
  );

  $post->set(title => 'New Title');
  is($post->title, 'New Title', 'set updates frontmatter');

  $post->set(custom_field => 'custom value');
  is($post->frontmatter->{custom_field}, 'custom value', 'set adds new fields');
}

# Test save method
{
  my $tmpdir = create_test_repo();

  write_file('test-save.md', read_file("$FindBin::Bin/fixtures/content/article/minimal-post.md"));

  my $post = Blog::Release::Post->new(
    file => 'test-save.md',
    config => $config
  );

  $post->set(title => 'Updated Title');
  $post->set(description => 'Updated description');
  $post->save();

  my $post2 = Blog::Release::Post->new(
    file => 'test-save.md',
    config => $config
  );

  is($post2->title, 'Updated Title', 'save persists title');
  is($post2->description, 'Updated description', 'save persists description');
  like($post2->content, qr/minimal frontmatter/, 'save preserves content');
}

done_testing();

