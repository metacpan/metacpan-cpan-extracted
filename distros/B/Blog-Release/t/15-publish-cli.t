#!/usr/bin/env perl
use Test::Lib;
use Blog::Release::Test;
use Blog::Release::CLI::Publish;
use XML::LibXML;

my $tmpdir = create_test_repo();

create_config(
  site => {
    id            => 'test-site-id',
    hostname      => 'example.com',
    indexnow      => 'test-key',
    searchengines => ['api.indexnow.org'],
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

# Shared RSS fixtures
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

my $updated_rss = <<'EOF';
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
  <item>
    <title>Post 3</title>
    <link>https://example.com/post-3/</link>
    <pubDate>Mon, 15 Mar 2026 12:00:00 +0000</pubDate>
  </item>
</channel>
</rss>
EOF

my $initial_sitemap = <<'EOF';
<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url>
    <loc>https://example.com/post-1/</loc>
    <lastmod>2024-01-01</lastmod>
  </url>
  <url>
    <loc>https://example.com/post-2/</loc>
    <lastmod>2024-01-02</lastmod>
  </url>
</urlset>
EOF

# Helper: mock netlify deploy that returns required files
sub mock_netlify_deploy {
  my ($override, %args) = @_;

  my $required  = $args{required}  // [];
  my $deploy_id = $args{deploy_id} // 'test-deploy-123';

  $override->override(
    'WebService::Netlify::deploy_site' => sub {
      return { id => $deploy_id, required => $required };
    }
  );
  $override->override(
    'WebService::Netlify::deploy_file' => sub { return {} }
  );
  $override->override(
    'WebService::Netlify::cancel_deploy' => sub { return {} }
  );
}

# Helper: mock SEO notifier so we don't hit the network
sub mock_seo {
  my $override = shift;
  $override->override(
    'Blog::Release::Notifier::SEO::notify' => sub { return [] }
  );
}

# Test: first run - no baseline, fix_dates initializes it, deploy succeeds,
# update_baseline commits the baseline
{
  write_file('public/index.xml',    $initial_rss);
  write_file('public/sitemap.xml',  $initial_sitemap);

  system('git add .');
  system('git commit -q -m "Add public"');

  my $override = Sub::Override->new();
  mock_netlify_deploy($override, required => ['sha1']);
  mock_seo($override);

  # Stub deploy_file upload - needs a real file behind the sha
  write_file('public/post-1.html', '<html>post 1</html>');

  $ENV{NETLIFY_API_KEY} = 'test-key';

  my $cmd = Blog::Release::CLI::Publish->new(config => $config);
  $cmd->run();

  ok(-f 'index-publication-dates.xml', 'baseline created on first run');

  my $baseline = read_file('index-publication-dates.xml');
  like($baseline, qr/Post 1/, 'baseline contains Post 1');
  like($baseline, qr/Post 2/, 'baseline contains Post 2');
}

# Test: second run - RSS has updated dates (republish scenario),
# fix_dates restores original dates before filemap is generated
{
  write_file('public/index.xml',   $updated_rss);
  write_file('public/sitemap.xml', $initial_sitemap);

  my $override = Sub::Override->new();
  mock_netlify_deploy($override, required => ['sha1']);
  mock_seo($override);

  my $cmd = Blog::Release::CLI::Publish->new(config => $config);
  $cmd->run();

  my $fixed = 'public/index-publication-dates.xml';
  ok(-f $fixed, 'fixed RSS exists after second run');

  my $xml   = XML::LibXML->load_xml(location => $fixed);
  my @items = $xml->findnodes('//item');

  # Post 3 is new - gets the Hugo-generated date
  my ($post3) = grep { $_->findvalue('title') eq 'Post 3' } @items;
  ok($post3, 'new post present');
  is(
    $post3->findvalue('pubDate'),
    'Mon, 15 Mar 2026 12:00:00 +0000',
    'new post keeps Hugo date'
  );

  # Post 1 and 2 are republished - original dates must be restored
  my ($post1) = grep { $_->findvalue('title') eq 'Post 1' } @items;
  is(
    $post1->findvalue('pubDate'),
    'Mon, 01 Jan 2024 12:00:00 +0000',
    'republished post 1 date preserved'
  );

  my ($post2) = grep { $_->findvalue('title') eq 'Post 2' } @items;
  is(
    $post2->findvalue('pubDate'),
    'Tue, 02 Jan 2024 12:00:00 +0000',
    'republished post 2 date preserved'
  );
}

# Test: no-deploy path - Netlify says nothing needed, baseline NOT updated
{
  write_file('public/index.xml',   $updated_rss);
  write_file('public/sitemap.xml', $initial_sitemap);

  # Record whether update_baseline was called
  my $baseline_updated = 0;
  my $override = Sub::Override->new();
  mock_netlify_deploy($override, required => []);  # nothing needed
  mock_seo($override);
  $override->override(
    'Blog::Release::Publisher::CleanPublicationRSS::update_baseline' => sub {
      $baseline_updated++;
    }
  );

  my $cmd = Blog::Release::CLI::Publish->new(config => $config);
  $cmd->run();

  is($baseline_updated, 0, 'update_baseline not called when deploy cancelled');
}

done_testing();

