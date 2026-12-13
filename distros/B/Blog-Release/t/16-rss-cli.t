#!/usr/bin/env perl
use Test::Lib;
use Blog::Release::Test;
use Blog::Release::CLI::RSS;

my $tmpdir = create_test_repo();

create_config(
  site => {
    id       => 'test-site-id',
    hostname => 'example.com',
  },
);

write_file('.gitignore', <<'EOF');
/.hugo_build.lock
/public/**
/resources/**
EOF

system('git add .') == 0                  or die;
system('git commit -q -m "Initial"') == 0 or die;

my $config = new_config(config_file => 'release.yml');

my $initial_rss = <<'EOF';
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0">
<channel>
  <title>Test Blog</title>
  <item>
    <title>Post 1</title>
    <link>https://example.com/post-1/</link>
    <pubDate>Mon, 01 Jan 2024 12:00:00 +0000</pubDate>
  </item>
  <item>
    <title>Post 2</title>
    <link>https://example.com/post-2/</link>
    <pubDate>Tue, 02 Jan 2024 12:00:00 +0000</pubDate>
  </item>
</channel>
</rss>
EOF

# Test: first run - baseline gets created
{
  write_file('public/index.xml', $initial_rss);

  my $cmd = Blog::Release::CLI::RSS->new(config => $config);
  $cmd->run();

  ok(-f 'index-publication-dates.xml', 'baseline created on first run');
  ok(-f 'public/index-publication-dates.xml', 'fixed RSS written to builddir');
}

# Test: second run - existing posts get dates restored
{
  write_file('public/index.xml', <<'EOF');
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0">
<channel>
  <title>Test Blog</title>
  <item>
    <title>Post 1</title>
    <link>https://example.com/post-1/</link>
    <pubDate>Mon, 15 Mar 2026 12:00:00 +0000</pubDate>
  </item>
  <item>
    <title>Post 2</title>
    <link>https://example.com/post-2/</link>
    <pubDate>Mon, 15 Mar 2026 12:00:00 +0000</pubDate>
  </item>
</channel>
</rss>
EOF

  my $cmd = Blog::Release::CLI::RSS->new(config => $config);
  $cmd->run();

  ok(-f 'public/index-publication-dates.xml', 'fixed RSS still present');

  # Dates were restored - the domain logic is tested in 14-rss-feed.t
  # Just prove the command ran and produced output
  my $content = read_file('public/index-publication-dates.xml');
  like($content, qr/Post 1/, 'fixed RSS contains posts');
  unlike($content, qr/Mon, 15 Mar 2026/, 'Hugo dates were overwritten');
}

# Test: no git commits made (this is a preview command)
{
  my $log_before = `git log --oneline`;

  write_file('public/index.xml', $initial_rss);

  my $cmd = Blog::Release::CLI::RSS->new(config => $config);
  $cmd->run();

  my $log_after = `git log --oneline`;
  is($log_before, $log_after, 'no git commits made');
}

done_testing();
