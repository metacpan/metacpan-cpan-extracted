use Test::Lib;
use Blog::Release::Test;
use Blog::Release::Publisher::CleanPublicationRSS;
use DateTime;
use XML::LibXML;

my $tmpdir = create_test_repo();

# Test: First run - initialize baseline
{
  # Create initial RSS
  write_file('public/index.xml', <<'EOF');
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
    <title>Post 4</title>
    <link>https://example.com/post-4/</link>
    <pubDate>Tue, 02 Jan 2024 12:00:00 +0000</pubDate>
  </item>
  <item>
    <title>Post 2</title>
    <link>https://example.com/post-2/</link>
    <pubDate>Tue, 02 Jan 2024 12:00:00 +0000</pubDate>
  </item>
</channel>
</rss>
EOF

  my $cleaner = Blog::Release::Publisher::CleanPublicationRSS->new(
    builddir => 'public'
  );

  $cleaner->fix_dates();

  ok(-f 'index-publication-dates.xml', 'baseline file created');

  # Should have copied source RSS
  my $baseline = read_file('index-publication-dates.xml');
  like($baseline, qr/Post 1/, 'baseline contains post 1');
  like($baseline, qr/Post 2/, 'baseline contains post 2');
}

# Test: Second run - restore old dates for existing posts
{
  # Update RSS with new dates (simulating Hugo rebuild with lastModified)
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
  <item>
    <title>Post 4</title>
    <link>https://example.com/post-4/</link>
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


my $cleaner = Blog::Release::Publisher::CleanPublicationRSS->new(
    builddir => 'public'
  );

  $cleaner->fix_dates();

  my $base = 'public/index-publication-dates.xml';

  ok(-f $base, 'fixed RSS created');

  my $xml = XML::LibXML->load_xml(location => $base);
  my @items = $xml->findnodes('//item');

  is(@items, 4, "Got four items");
  is($items[0]->findvalue('title'), "Post 3", "First post is 3");
  is(
    $items[0]->findvalue('pubDate'),
    "Mon, 15 Mar 2026 12:00:00 +0000",
    ".. with correct date"
  );

  is($items[1]->findvalue('title'), "Post 2", "Second post too");
  is($items[1]->findvalue('pubDate'), "Tue, 02 Jan 2024 12:00:00 +0000", ".. date matches");
  is($items[2]->findvalue('title'), "Post 4", "Fourth post too");
  is($items[2]->findvalue('pubDate'), "Tue, 02 Jan 2024 12:00:00 +0000", ".. date matches");
  is($items[3]->findvalue('title'), "Post 1", ".. and so is the first one");
  is($items[3]->findvalue('pubDate'), "Mon, 01 Jan 2024 12:00:00 +0000", ".. date matches");
}

# Test: update_baseline
{
  my $cleaner = Blog::Release::Publisher::CleanPublicationRSS->new(
    builddir => 'public'
  );

  $cleaner->update_baseline();

  my $baseline = read_file('index-publication-dates.xml');
  like($baseline, qr/Post 3/, 'baseline updated with new posts');
}

# Test: refresh_date parameter
{
  # Reset for refresh test
  write_file('index-publication-dates.xml', <<'EOF');
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0">
<channel>
  <title>Test Blog</title>
  <item>
    <title>Old Post</title>
    <link>https://example.com/old-post/</link>
    <pubDate>Mon, 01 Jan 2020 12:00:00 +0000</pubDate>
  </item>
  <item>
    <title>Recent Post</title>
    <link>https://example.com/recent-post/</link>
    <pubDate>Mon, 01 Jan 2025 12:00:00 +0000</pubDate>
  </item>
</channel>
</rss>
EOF

  write_file('public/index.xml', <<'EOF');
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0">
<channel>
  <title>Test Blog</title>
  <item>
    <title>Old Post</title>
    <link>https://example.com/old-post/</link>
    <pubDate>Mon, 15 Mar 2026 12:00:00 +0000</pubDate>
  </item>
  <item>
    <title>Recent Post</title>
    <link>https://example.com/recent-post/</link>
    <pubDate>Mon, 15 Mar 2026 12:00:00 +0000</pubDate>
  </item>
</channel>
</rss>
EOF

  # refresh items older than 3 years
  my $refresh_date = DateTime->new(year => 2023, month => 1, day => 1);

  my $cleaner = Blog::Release::Publisher::CleanPublicationRSS->new(
    builddir => 'public',
    refresh_date => $refresh_date,
  );

  $cleaner->fix_dates();

  my $base = 'public/index-publication-dates.xml';

  my $xml = XML::LibXML->load_xml(location => $base);
  my @items = $xml->findnodes('//item');

  is(@items, 2, "Got 2 items");
  is($items[0]->findvalue('title'), "Old Post", "First post is ye olde");
  is(
    $items[0]->findvalue('pubDate'),
    "Mon, 15 Mar 2026 12:00:00 +0000",
    ".. with correct date"
  );

  is($items[1]->findvalue('title'), "Recent Post", "Recent post too");
  is($items[1]->findvalue('pubDate'), "Mon, 01 Jan 2025 12:00:00 +0000", ".. date matches");

}

done_testing();

