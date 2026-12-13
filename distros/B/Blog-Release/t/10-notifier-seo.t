#!/usr/bin/env perl
use Test::Lib;
use Blog::Release::Test;

use Blog::Release::Notifier::SEO;

my $tmpdir = create_test_repo();

create_config(
  site => {
    hostname => 'example.com',
    indexnow => 'test-key-12345',
    searchengines => ['api.indexnow.org'],
  },
);

use LWP::UserAgent;

my $config = new_config(config_file => 'release.yml');

# Test basic construction
{
  my $notifier = Blog::Release::Notifier::SEO->new(config => $config);
  isa_ok($notifier, 'Blog::Release::Notifier::SEO');
}

# Test notify with empty array
{
  my $notifier = Blog::Release::Notifier::SEO->new(config => $config);
  my $result = $notifier->notify([]);
  ok(!defined $result, 'returns undef for empty URL list');
}

# Test methods exist
{
  my $notifier = Blog::Release::Notifier::SEO->new(config => $config);
  can_ok($notifier, 'notify');
  can_ok($notifier, 'notify_engine');
}

# Test config structure
{
  is($config->site->{hostname}, 'example.com', 'hostname configured');
  is($config->site->{indexnow}, 'test-key-12345', 'indexnow key configured');
  cmp_deeply($config->searchengines, ['api.indexnow.org'], 'search engines configured');
}

{
  my $notifier = Blog::Release::Notifier::SEO->new(config => $config);

  my $called = 0;
  my $sent_data;

  my $override = Sub::Override->new(
    'LWP::UserAgent::request' => sub {
      my $self = shift;  #user agent
      my $request = shift;

      $called++;
      $sent_data = $request;

      # Return mock response
      return bless {
        _rc => 200,
        _msg => 'OK',
      }, 'HTTP::Response';
    }
  );

  my $result = $notifier->notify(['https://example.com/test/']);

  ok($called, 'HTTP request was made');
  isa_ok($sent_data, 'HTTP::Request', '.. and is a http::request');
  is(
    $sent_data->uri,
    'https://api.indexnow.org/indexnow',
    '.. at the correct URI'
  );
  is($sent_data->method, 'POST', '.. and is a post');
  cmp_deeply(
    JSON::XS::decode_json($sent_data->decoded_content),
    {
      urlList => [qw(https://example.com/test/)],
      host    => 'example.com',
      key     => 'test-key-12345'
    },
    '.. and has the correct content'
  );

  is($sent_data->headers->header('content_type'),
    'application/json', '.. and is json');
}


done_testing();

