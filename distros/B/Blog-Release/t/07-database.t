#!/usr/bin/env perl
use Test::Lib;
use Blog::Release::Test;
use Blog::Release::Config;
use Blog::Release::Database;
use File::Path qw(make_path);

my $tmpdir = create_test_repo();

# Create some test posts
write_file('content/article/20260301-test-post.md', <<'EOF');
---
title: Test
---
Content
EOF

write_file('content/article/20260302-another-post.md', <<'EOF');
---
title: Another
---
Content
EOF

# Create a bundle
make_path('content/article/20260303-bundle-post');
write_file('content/article/20260303-bundle-post/index.md', <<'EOF');
---
title: Bundle
---
Content
EOF

# Create draft (no date prefix)
write_file('content/article/draft-post.md', <<'EOF');
---
title: Draft
---
Content
EOF

create_config();

my $config = new_config(config_file => 'release.yml');

# Test database creation
{
  my $db = Blog::Release::Database->new(config => $config);

  ok(-f '.blog-release.db', 'database file created');
  isa_ok($db, 'Blog::Release::Database');
}

# Test schema initialization
{
  my $db = Blog::Release::Database->new(config => $config);

  lives_ok {
    $db->get_published_count();
    $db->get_announced_count();
  } 'tables created';
}

# Test rebuild from filesystem
{
  unlink '.blog-release.db';

  my $db = Blog::Release::Database->new(config => $config);

  my $published = $db->get_published_by_date('20260301');
  cmp_deeply(
    $published,
    [
      superhashof({
        filename => '20260301-test-post.md',
        type => 'article',
        auto_released => 0,
      })
    ],
    'rebuilt from filesystem'
  );

  is($db->get_published_count(), 3, 'found all 3 dated posts');
}

# Test record_published
{
  my $db = Blog::Release::Database->new(config => $config);

  lives_ok {
    $db->record_published('20260304', 'new-post.md', 'article', 1);
  } 'records published post';

  my $result = $db->get_published_by_date('20260304');
  cmp_deeply(
    $result,
    [
      superhashof({
        filename => 'new-post.md',
        type => 'article',
        auto_released => 1,
      })
    ],
    'published post recorded with auto_released flag'
  );
}

# Test already_published_today
{
  my $db = Blog::Release::Database->new(config => $config);

  # Clear and add non-auto post
  $db->delete_published_by_date('20260305');
  $db->record_published('20260305', 'manual.md', 'article', 0);

  ok(!$db->already_published_today(), 'manual post doesnt count as auto-released');

  # Add auto-released post
  $db->record_published('20260305', 'auto.md', 'article', 1);

  # Mock today to be 20260305
  no warnings 'redefine';
  local *DateTime::now = sub {
    my $dt = DateTime->new(
      year => 2026,
      month => 3,
      day => 5,
      time_zone => 'America/Aruba'
    );
    return $dt;
  };

  ok($db->already_published_today(), 'detects auto-released post today');
}

# Test get_auto_released
{
  my $db = Blog::Release::Database->new(config => $config);

  my $auto = $db->get_auto_released();

  ok(scalar(@$auto) >= 2, 'returns auto-released posts');

  my $all_auto = 1;
  foreach my $post (@$auto) {
    $all_auto = 0 unless $post->{filename} =~ /auto|new-post/;
  }
  ok($all_auto, 'only auto-released posts returned');
}

# Test record_announced
{
  my $db = Blog::Release::Database->new(config => $config);

  lives_ok {
    $db->record_announced('20260305', 'test-post', ['mastodon', 'reddit']);
  } 'records announcement';

  ok($db->was_announced('20260305', 'test-post'), 'detects announced post');
  ok(!$db->was_announced('20260305', 'other-post'), 'detects not announced');
}

# Test get_announced_by_date
{
  my $db = Blog::Release::Database->new(config => $config);

  my $announced = $db->get_announced_by_date('20260305');

  cmp_deeply(
    $announced,
    [
      superhashof({
        post_name => 'test-post',
        platforms => 'mastodon,reddit',
      })
    ],
    'retrieves announced posts'
  );
}

# Test duplicate handling (UNIQUE constraint)
{
  my $db = Blog::Release::Database->new(config => $config);

  $db->record_published('20260306', 'dupe.md', 'article', 0);

  lives_ok {
    $db->record_published('20260306', 'dupe.md', 'article', 0);
  } 'ignores duplicate publishes';

  my $result = $db->get_published_by_date('20260306');
  is(scalar @$result, 1, 'only one record for duplicate');
}

# Test rebuild method
{
  my $db = Blog::Release::Database->new(config => $config);

  $db->record_published('20260307', 'manual.md', 'article', 0);

  my $before = $db->get_published_count();

  $db->rebuild();

  my $after = $db->get_published_count();

  is($after, 3, 'rebuild repopulates from filesystem');

  my $result = $db->get_published_by_date('20260307');
  is(scalar @$result, 0, 'rebuild clears manual entries');
}

done_testing();
