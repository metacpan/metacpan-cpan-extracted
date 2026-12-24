use strict;
use warnings;
use Test::More;
use HTTP::Tiny;
use PDL::ML::Gateway::Client;

my $url   = $ENV{OLLAMA_URL}   || 'http://127.0.0.1:11434';
my $model = $ENV{OLLAMA_MODEL} || 'gemma4-e4b-local';

my $probe = HTTP::Tiny->new(timeout => 2)->get("$url/api/tags");
plan skip_all => "No live Ollama server at $url" unless $probe->{success};

my $client = PDL::ML::Gateway::Client->new(
  url      => $url,
  provider => 'ollama',
);

my $reply = $client->chat(
  model      => $model,
  messages   => [ { role => 'user', content => 'Reply with one word: ok' } ],
  think      => 0,
  max_tokens => 16,
);
ok(length($reply->{content}), 'received non-empty response from live Ollama');
done_testing();
