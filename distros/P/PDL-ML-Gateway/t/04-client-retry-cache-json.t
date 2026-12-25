use strict;
use warnings;
use utf8;
use File::Temp qw(tempdir);
use JSON::PP qw(encode_json);
use Test::More;
use PDL::ML::Gateway::Client;

sub _ok_openai {
  my ($text) = @_;
  return {
    success => 1,
    status  => 200,
    headers => {},
    content => encode_json({
      model   => 'test-model',
      choices => [ { message => { role => 'assistant', content => $text } } ],
    }),
  };
}

subtest 'retry and exponential backoff with Retry-After and sleep_cb' => sub {
  my @sleeps;
  my $attempts = 0;
  my $client = PDL::ML::Gateway::Client->new(
    url          => 'http://mock.local',
    retry_config => { max_retries => 3, base_delay => 2, max_delay => 10, retry_on => [ 429, 503 ] },
    sleep_cb     => sub { push @sleeps, $_[0]; return; },
    transport    => sub {
      $attempts++;
      return { success => 0, status => 429, headers => {}, content => 'rate limited' } if $attempts == 1;
      return { success => 0, status => 503, headers => { 'Retry-After' => '7' }, content => 'busy' } if $attempts == 2;
      return _ok_openai('recovered');
    },
  );

  my $reply = $client->chat(model => 'm1', messages => [ { role => 'user', content => 'hi' } ]);
  is($reply->{content}, 'recovered', 'recovered after 429 and 503 retries');
  is($attempts, 3, 'made 3 total attempts');
  is_deeply(\@sleeps, [ 2, 7 ], 'recorded exponential backoff then Retry-After delay');
};

subtest 'non-retryable 400 and 401 fail immediately' => sub {
  for my $code (400, 401) {
    my @sleeps;
    my $attempts = 0;
    my $client = PDL::ML::Gateway::Client->new(
      url          => 'http://mock.local',
      retry_config => { max_retries => 3, base_delay => 5, retry_on => [ 429, 503 ] },
      sleep_cb     => sub { push @sleeps, $_[0]; return; },
      transport    => sub {
        $attempts++;
        return { success => 0, status => $code, headers => {}, content => "err $code" };
      },
    );
    my $ok = eval { $client->chat(model => 'm1', messages => [ { role => 'user', content => 'hi' } ]); 1 };
    ok(!$ok, "HTTP $code croaks");
    is($attempts, 1, "HTTP $code did not retry");
    is_deeply(\@sleeps, [], "HTTP $code did not sleep");
  }
};

subtest 'prompt_cache_key determinism and allowlist' => sub {
  my $client = PDL::ML::Gateway::Client->new(url => 'http://mock.local');
  my $k1 = $client->prompt_cache_key('m1', 'hello', { temperature => 0.2, max_tokens => 100, api_key => 'secret1', sleep_cb => sub {} });
  my $k2 = $client->prompt_cache_key('m1', 'hello', { max_tokens => 100, temperature => 0.2, api_key => 'secret2' });
  my $k3 = $client->prompt_cache_key('m1', 'hello', { temperature => 0.9, max_tokens => 100 });
  is($k1, $k2, 'identical allowlisted opts produce identical SHA-256 key regardless of api_key/callbacks');
  isnt($k1, $k3, 'different temperature produces different cache key');
  like($k1, qr/\A [0-9a-f]{64} \z/x, 'cache key is 64-char hex SHA-256');
};

subtest 'built-in memory and file-backed cache hooks' => sub {
  my $calls = 0;
  my $dir   = tempdir(CLEANUP => 1);
  my $client = PDL::ML::Gateway::Client->new(
    url       => 'http://mock.local',
    cache_dir => $dir,
    transport => sub { $calls++; return _ok_openai('cached-answer'); },
  );
  my $r1 = $client->chat(model => 'm1', prompt => 'question');
  my $r2 = $client->chat(model => 'm1', prompt => 'question');
  is($r1->{content}, 'cached-answer', 'first call returns answer');
  is($r2->{content}, 'cached-answer', 'second call returns cached answer');
  is($calls, 1, 'transport called only once on cache hit');
};

subtest 'extract_json and validate_response (invalid responses not cached)' => sub {
  my $client = PDL::ML::Gateway::Client->new(url => 'http://mock.local');
  is_deeply($client->extract_json('{"a":1}'), { a => 1 }, 'raw JSON');
  is_deeply($client->extract_json("```json\r\n{\"a\":\"caf\x{e9}\"}\r\n```"), { a => "caf\x{e9}" }, 'fenced UTF-8 JSON with CRLF');
  is_deeply($client->extract_json("Here you go:\n{\"k\":[1,2]}\nThanks!"), { k => [ 1, 2 ] }, 'prose-wrapped JSON');
  my $bad_ok = eval { $client->extract_json('not json at all'); 1 };
  ok(!$bad_ok, 'malformed JSON croaks');

  my $calls = 0;
  my $vclient = PDL::ML::Gateway::Client->new(
    url              => 'http://mock.local',
    enable_cache     => 1,
    schema_validator => sub { my ($d) = @_; return ref($d) eq 'HASH' && defined $d->{score}; },
    transport        => sub {
      $calls++;
      return _ok_openai('{"wrong":1}') if $calls == 1;
      return _ok_openai("```json\n{\"score\":42}\n```");
    },
  );
  my $v1_ok = eval { $vclient->chat(model => 'm1', prompt => 'score', structured => 1); 1 };
  ok(!$v1_ok, 'schema validation failure croaks');
  my $v2 = $vclient->chat(model => 'm1', prompt => 'score', structured => 1);
  is($v2->{data}{score}, 42, 'invalid first response was not cached; valid second response succeeded');
  is($calls, 2, 'second call hit transport after validation failure');
};

subtest 'subclass overriding send_request' => sub {
  {
    package LocalTest::CustomGatewayClient;
    our @ISA = ('PDL::ML::Gateway::Client');
    sub send_request {
      my ($self, $method, $url, $headers, $body) = @_;
      $self->{_custom_calls}++;
      return main::_ok_openai('from-subclass');
    }
  }
  my $sub = LocalTest::CustomGatewayClient->new(url => 'http://custom.local');
  my $res = $sub->chat(model => 'm1', prompt => 'ping');
  is($res->{content}, 'from-subclass', 'subclass send_request override used');
  is($sub->{_custom_calls}, 1, 'subclass send_request invoked once');
};

done_testing;
