#!/usr/bin/env perl
use Test::Lib;
use Blog::Release::Test;

use Blog::Release::Publisher;
use WebService::Netlify;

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

# Mock Netlify API key
my $api_key = 'test-api-key-123';

# Test sitemap_urls
{
  write_file('test-sitemap.xml', <<'EOF');
<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url>
    <loc>https://example.com/</loc>
    <lastmod>foo</lastmod>
  </url>
  <url>
    <loc>https://example.com/post1/</loc>
    <lastmod>bar</lastmod>
  </url>
  <url>
    <loc>https://example.com/post2/</loc>
    <lastmod>baz</lastmod>
  </url>
</urlset>
EOF

  my $publisher = Blog::Release::Publisher->new(
    config  => $config,
    api_key => $api_key
  );

  my $urls = $publisher->sitemap_urls('test-sitemap.xml');

  cmp_deeply(
    $urls,
    {
      'https://example.com/'       => 'foo',
      'https://example.com/post1/' => 'bar',
      'https://example.com/post2/' => 'baz',
    },
    'sitemap_urls parses XML correctly'
  );
}

# Test sitemap_urls with missing file
{
  my $publisher = Blog::Release::Publisher->new(
    config  => $config,
    api_key => $api_key
  );

  my $urls = $publisher->sitemap_urls('nonexistent.xml');

  cmp_deeply($urls, {}, 'sitemap_urls returns empty hash for missing file');
}

# Test update_sitemap - no previous sitemap
{
  write_file('public/sitemap.xml', <<'EOF');
<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url>
    <loc>https://example.com/</loc>
    <lastmod>foo</lastmod>
  </url>
</urlset>
EOF

  system('git add .');
  system('git commit -q -m "Add sitemap"');

  my $publisher = Blog::Release::Publisher->new(
    config  => $config,
    api_key => $api_key
  );

  my $result = $publisher->update_sitemap('2026030600');

  ok($result, 'update_sitemap returns changes on first run');
  ok(-f 'sitemap.xml', 'sitemap.xml copied to root');

  cmp_deeply(
    $result,
    {
      added   => ['https://example.com/'],
      removed => [],
      updated => [],
    },
    'correct URLs added'
  );
}

# Test update_sitemap - with changes
{
  write_file('public/sitemap.xml', <<'EOF');
<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url>
    <loc>https://example.com/</loc>
    <lastmod>bar</lastmod>
  </url>
  <url>
    <loc>https://example.com/new-post/</loc>
    <lastmod>foo</lastmod>
  </url>
</urlset>
EOF

  my $publisher = Blog::Release::Publisher->new(
    config  => $config,
    api_key => $api_key
  );

  my $result = $publisher->update_sitemap('2026030601');

  cmp_deeply(
    $result,
    {
      added   => ['https://example.com/new-post/'],
      removed => [],
      updated => ['https://example.com/'],
    },
    'detects new URLs'
  );
}

# Test update_sitemap - no changes
{
  my $publisher = Blog::Release::Publisher->new(
    config  => $config,
    api_key => $api_key
  );

  my $result = $publisher->update_sitemap('2026030602');

  ok(!$result, 'update_sitemap returns false when no changes');
}


# Test deploy - no changes (cancels deployment)
{
  my $publisher = Blog::Release::Publisher->new(
    config  => $config,
    api_key => $api_key
  );

  my $deploy_called = 0;
  my $cancel_called = 0;

  my $override = Sub::Override->new();
  $override->override(
    'WebService::Netlify::deploy_site' => sub {
      $deploy_called++;
      return {
        id       => 'test-deploy-no-changes',
        required => [],  # No files needed
      };
    }
  );
  $override->override(
    'WebService::Netlify::cancel_deploy' => sub {
      my ($self, $deploy_id) = @_;
      $cancel_called++;
      is($deploy_id, 'test-deploy-no-changes', 'canceling correct deploy');
      return { state => 'canceled' };
    }
  );

  my $res = $publisher->deploy({}, {});

  ok($deploy_called, 'deploy_site was called');
  ok($cancel_called, 'cancel_deploy was called');
  is($res->{deployed}, 0, 'not deployed');
  is($res->{message}, 'No changes, deployment cancelled', 'correct message');
}

# Test deploy - with changes (uploads files)
{
  my $publisher = Blog::Release::Publisher->new(
    config  => $config,
    api_key => $api_key
  );

  my $deploy_called = 0;
  my $file_uploads = 0;
  my @uploaded_files;

  my $override = Sub::Override->new();
  $override->override(
    'WebService::Netlify::deploy_site' => sub {
      $deploy_called++;
      return {
        id       => 'test-deploy-123',
        required => ['sha1', 'sha2'],
      };
    }
  );
  $override->override(
    'WebService::Netlify::deploy_file' => sub {
      my ($self, $deploy_id, $file_info) = @_;
      $file_uploads++;
      push @uploaded_files, $file_info;
      is($deploy_id, 'test-deploy-123', 'uploading to correct deploy');
      return { state => 'uploaded' };
    }
  );

  my $sha_map = {
    sha1 => { path => 'file1.txt', sha => 'sha1' },
    sha2 => { path => 'file2.txt', sha => 'sha2' },
  };

  my $res = $publisher->deploy({}, $sha_map);

  ok($deploy_called, 'deploy_site was called');
  is($file_uploads, 2, 'uploaded 2 files');
  is($res->{deployed}, 1, 'deployed');
  is($res->{files_uploaded}, 2, 'correct file count');
  ok($res->{deploy_id}, 'has deploy ID');
}

done_testing();
