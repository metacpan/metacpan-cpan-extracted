use v5.40;
use Test::More;
use File::Temp qw(tempfile);
use HTTP::Response;
use JSON::MaybeXS qw(encode_json decode_json);
use XML::Feed;
use App::FeedDeduplicator;

my %feeds = (
  'https://example.com/a' => atom_feed(
    ['Duplicate', '2025-01-06'],
    ['Duplicate', '2025-01-05'],
    ['A older',   '2025-01-03'],
  ),
  'https://example.com/b' => atom_feed(
    ['B newest', '2025-01-02'],
    ['B older',  '2025-01-01'],
  ),
);

sub atom_feed (@items) {
  my $entries = join '', map {
    my ($title, $date) = @$_;
    qq{<entry><title>$title</title><id>urn:$date</id>}
      . qq{<updated>${date}T00:00:00Z</updated><summary>Summary</summary></entry>}
  } @items;
  return qq{<?xml version="1.0"?><feed xmlns="http://www.w3.org/2005/Atom">}
    . qq{<title>Test</title><id>urn:test</id><updated>2025-01-06T00:00:00Z</updated>}
    . $entries . '</feed>';
}

sub published_titles ($format, $global, $override, $overall = 10) {
  my @configured_feeds = (
    { name => 'Same name', feed => 'https://example.com/a' },
    { name => 'Same name', feed => 'https://example.com/b' },
  );
  $configured_feeds[0]{max_entries} = $override if defined $override;
  my $config = {
    feeds => \@configured_feeds,
    output_format => $format,
    max_entries => $overall,
  };
  $config->{max_entries_per_feed} = $global if defined $global;
  my ($fh, $file) = tempfile();
  print $fh encode_json($config);
  close $fh;

  no warnings 'redefine';
  local *LWP::UserAgent::get = sub ($ua, $url, @rest) {
    return HTTP::Response->new(200, 'OK', ['Content-Type' => 'application/atom+xml'], $feeds{$url})
      if exists $feeds{$url};
    return HTTP::Response->new(404, 'Not Found');
  };
  my $output = '';
  {
    open my $stdout, '>', \$output or die $!;
    local *STDOUT = $stdout;
    App::FeedDeduplicator->new(config_file => $file)->run;
  }
  if (lc($format) eq 'json') {
    return [map { $_->{title} } @{decode_json($output)}];
  }
  my $feed = XML::Feed->parse(\$output) or die 'Unable to parse Atom output';
  return [map { $_->title } $feed->entries];
}

for my $format ('json', 'JSON', 'Atom') {
  subtest $format => sub {
    is_deeply published_titles($format, undef, undef),
      ['Duplicate', 'A older', 'B newest', 'B older'],
      'without per-feed limits, all deduplicated entries remain sorted';
    is_deeply published_titles($format, 1, undef),
      ['Duplicate', 'B newest'],
      'global per-feed limit keeps the newest entry from each feed';
    is_deeply published_titles($format, 1, 2),
      ['Duplicate', 'A older', 'B newest'],
      'feed override is applied after deduplication';
    is_deeply published_titles($format, 1, undef, 2),
      ['Duplicate', 'B newest'],
      'overall limit is applied after per-feed limits';
    is_deeply published_titles($format, 2, 0),
      ['B newest', 'B older'],
      'zero override excludes only that feed';
    is_deeply published_titles($format, undef, 1),
      ['Duplicate', 'B newest', 'B older'],
      'an override works without a global per-feed limit';
  };
}

done_testing();
