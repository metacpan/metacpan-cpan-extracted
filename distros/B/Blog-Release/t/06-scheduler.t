#!/usr/bin/env perl
use Test::Lib;
use Blog::Release::Test;
use DateTime;

my $tmpdir = create_test_repo();

# Create config with a post scheduled for today
create_config(
  publish => [
    { name => 'scheduled-post', type => 'article', date => today_ymd() },
    { name => 'future-post',    type => 'article', date => future_ymd() },
    { name => 'draft-post', type => 'article' },   # No date - for auto-release
  ],
);

create_post(
  name        => 'past-post',
  frontmatter => {
    title => "Yesterday's Post",
    draft => 'true',
  },
);

create_post(
  name        => 'scheduled-post',
  frontmatter => {
    title => 'Scheduled Post',
    draft => 'true',
  },
);

create_post(
  name        => 'future-post',
  frontmatter => {
    title => 'Future Post',
    draft => 'true',
  },
);

create_post(
  name        => 'draft-post',
  frontmatter => {
    title => 'Draft Post',
    draft => 'true',
  },
);

system('git add .') == 0                  or die;
system('git commit -q -m "Initial"') == 0 or die;

my $config    = new_config(config_file => 'release.yml');
my $scheduler = new_scheduler(config => $config);

# Test get_manual_posts
my $posts = $scheduler->get_manual_posts();
is(scalar(@$posts),    1,                'gets only posts for today');
is($posts->[0]->title, 'Scheduled Post', 'correct post');

# Test get_automatic_post
my $draft = $scheduler->get_automatic_post();
ok($draft, 'finds draft for auto-release');
is($draft->title, 'Draft Post', 'correct draft');

# Test get_post_for_publication
$posts = $scheduler->get_post_for_publication();
is(scalar(@$posts), 2, 'gets manual + auto posts');

# It's a branch new day ans we have added a post for yesterday
create_config(
  publish => [
    { name => 'past-post',      type => 'article', date => yesterday_ymd() },
    { name => 'scheduled-post', type => 'article', date => today_ymd() },
    { name => 'future-post',    type => 'article', date => future_ymd() },
    { name => 'draft-post', type => 'article' },   # No date - for auto-release
  ],
);
$config    = new_config(config_file => 'release.yml');
$scheduler = new_scheduler(config => $config);

# Test get_manual_posts
$posts = $scheduler->get_manual_posts();
is(scalar(@$posts),    2, 'gets posts for today and yesterdays missed post');
is($posts->[0]->title, "Yesterday's Post", 'correct post');

$draft = $scheduler->get_automatic_post();
ok($draft, 'finds draft for auto-release');
is($draft->title, 'Draft Post', 'correct draft');

$posts = $scheduler->get_post_for_publication();
is(scalar(@$posts), 3, 'gets manual + auto posts');

# Test republish detection
{
  # Create and commit a published post
  my $pub_date = past_ymd(60);

  my $dt = DateTime->now(time_zone => 'America/Aruba')->subtract(days => 1);
  my $last_mod = $dt->rfc3339;

  create_post(
    name        => "$pub_date-published",
    frontmatter => {
      title        => 'Published Post',
      draft        => 'false',
      lastmod => $last_mod,
    },
  );

  system('git add .') == 0                        or die;
  system('git commit -q -m "Add published"') == 0 or die;
  system("git tag ${pub_date}02") == 0                or die;

  # Modify the published post
  create_post(
    name        => "$pub_date-published",
    frontmatter => {
      title       => 'Published Post',
      description => 'x' x 100,
      draft        => 'false',
      lastmod => $last_mod,
    },
  );

  system('git add .') == 0                           or die;
  system('git commit -q -m "Modify published"') == 0 or die;

  # Test find_changed_posts
  my $changed = $scheduler->find_changed_posts();

  is(scalar(@$changed), 1, 'detects modified published post');
  is($changed->[0]->name, "$pub_date-published.md", 'correct file detected');
}

# Test prepare_for_publish - the path that burned us
{
  my $pub_date = past_ymd(90);

  # Post with bare date (no time component) - this is the bug trigger
  create_post(
    name        => "$pub_date-bare-date",
    frontmatter => {
      title       => 'Bare Date Post',
      description => 'x' x 100,
      date        => '2025-09-24',
      draft       => 'false',
    },
  );

  system('git add .') == 0                       or die;
  system('git commit -q -m "Add bare date"') == 0 or die;

  my $post = Blog::Release::Post->new(
    file   => "content/article/$pub_date-bare-date.md",
    config => $config,
  );

  $scheduler->prepare_for_publish($post);

  # date should be normalized to RFC3339 but preserve the original date
  like(
    $post->date,
    qr/^2025-09-24T/,
    'bare date normalized to RFC3339 but original date preserved'
  );

  # date should NOT be today
  unlike(
    $post->date,
    qr/^2026/,
    'date not overwritten with today'
  );

  # lastmod should be set to now
  like(
    $post->get('lastmod'),
    qr/^2026/,
    'lastmod is current'
  );
}

# Test prepare_for_publish - first publish, no date
{
  create_post(
    name        => 'no-date-post',
    frontmatter => {
      title       => 'No Date Post',
      description => 'x' x 100,
      draft       => 'true',
    },
  );

  my $post = Blog::Release::Post->new(
    file   => 'content/article/no-date-post.md',
    config => $config,
  );

  $scheduler->prepare_for_publish($post);

  like($post->date, qr/^2026/, 'date is current for new post');
  ok(!$post->is_draft, 'draft set to false');
}

# Test prepare_for_publish - republish with full RFC3339 date leaves date untouched
{
  my $pub_date = past_ymd(120);

  create_post(
    name        => "$pub_date-full-date",
    frontmatter => {
      title       => 'Full Date Post',
      description => 'x' x 100,
      date        => '2025-06-01T10:00:00-04:00',
      draft       => 'false',
    },
  );

  my $post = Blog::Release::Post->new(
    file   => "content/article/$pub_date-full-date.md",
    config => $config,
  );

  $scheduler->prepare_for_publish($post);

  is(
    $post->date,
    '2025-06-01T10:00:00-04:00',
    'full RFC3339 date left completely untouched on republish'
  );
}

{
  create_config(
    publish => [
      { name => 'scheduled-post', type => 'article' },
      { name => 'future-post',    type => 'article' },
      { name => 'draft-post',     type => 'article' },
    ],
    release => {
      startDate   => 20260113,
      interval    => 14,
      includeDate => [20260114],
      blockDate   => [20260210],
    },
  );

  my $config = new_config(config_file => 'release.yml');

  my $tz = 'America/Aruba';

  sub fixed_now {
    my %args = @_;
    return DateTime->new(time_zone => $tz, %args);
  }

  sub with_date {
    my ($dt, $code) = @_;
    my $override = Sub::Override->new('DateTime::now' => sub { $dt->clone });
    $code->();
  }

  with_date(
    fixed_now(year => 2026, month => 1, day => 13),
    sub {
      my $scheduler = new_scheduler(config => $config);
      ok(
        $scheduler->is_auto_release_day(),
        'Start date is an auto-release date',
      );
    }
  );

  with_date(
    fixed_now(year => 2026, month => 1, day => 13),
    sub {
      my $scheduler = new_scheduler(config => $config);
      ok($scheduler->is_auto_release_day(), 'startDate is a release day');
    }
  );

  with_date(
    fixed_now(year => 2026, month => 1, day => 27),
    sub {
      my $scheduler = new_scheduler(config => $config);
      ok($scheduler->is_auto_release_day(), '+14 days is a release day');
    }
  );

  with_date(
    fixed_now(year => 2026, month => 1, day => 14),
    sub {
      my $scheduler = new_scheduler(config => $config);
      ok(
        $scheduler->is_auto_release_day(),
        'include day is an auto-release date',
      );
    }
  );

  with_date(
    fixed_now(year => 2026, month => 2, day => 10),
    sub {
      my $scheduler = new_scheduler(config => $config);
      ok(
        !$scheduler->is_auto_release_day(),
        'blockDate suppresses a release day'
      );
    },
  );

  with_date(
    fixed_now(year => 2026, month => 12, day => 10),
    sub {
      my $x = Sub::Override->new('Blog::Release::Scheduler::is_holiday' => sub { return 1 });
      my $scheduler = new_scheduler(config => $config);
      ok(
        !$scheduler->is_auto_release_day(),
        'holiday blocks autoreleases too'
      );
    },
  );
}

{
  my $tmpdir = create_test_repo();

  my $pub_date = past_ymd(60);
  my $pub_date_iso = $pub_date =~ s/(\d{4})(\d{2})(\d{2})/$1-$2-$3/r;

  # A published post that has been modified - will be republished
  create_post(
    name        => "$pub_date-republish-me",
    frontmatter => {
      title       => 'Republish Me',
      description => 'x' x 100,
      date        => "${pub_date_iso}T10:00:00-04:00",
      draft       => 'false',
    },
  );

  create_config(
    publish => [
      { name => 'auto-post.md', type => 'article' },
    ],
  );

  write_file('.gitignore', <<'EOF');
/public/**
EOF


  $ENV{GIT_AUTHOR_DATE} = "${pub_date_iso}T00:00:01";
  system('git add .') == 0 or die;
  system('git commit -q -m "Initial commit"') == 0 or die;
  system("git tag -a ${pub_date}00 -m 'test release'") == 0 or die;

  # A draft post for auto-release
  create_post(
    name        => 'auto-post',
    frontmatter => {
      title       => 'Auto Post',
      description => 'x' x 100,
      draft       => 1,
    },
  );

  # Modify the published post after the tag - triggers republish detection
  create_post(
    name        => "$pub_date-republish-me",
    frontmatter => {
      title       => 'Republish Me',
      description => 'y' x 100,
      date        => "${pub_date_iso}T10:00:00-04:00",
      draft       => 0,
    },
  );
  system('git add .') == 0                           or die;
  system('git commit -q -m "Add new post/edit published"') == 0 or die;

  my $config    = new_config(config_file => 'release.yml');
  my $scheduler = new_scheduler(config => $config);

  my $posts = $scheduler->get_post_for_publication();
  $scheduler->publish_post($_) for @$posts;

  my @log = split /\n/, qx{git log --oneline};

  # Two new commits on top of "Modify published"
  my $republish_commit = $log[0];
  my $auto_commit      = $log[1];

  like($republish_commit, qr/↻ Republished/, 'republish commit message correct');
  like($auto_commit,      qr/⬈ Published/,   'auto publish commit message correct');
}

done_testing();

