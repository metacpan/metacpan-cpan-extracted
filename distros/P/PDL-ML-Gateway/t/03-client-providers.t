use strict;
use warnings;
use Test::More;
use JSON::PP qw(encode_json decode_json);
use PDL::ML::Gateway;
use PDL::ML::Gateway::Client;

subtest 'OpenAI-compatible chat and embed' => sub {
  my @seen;
  my $client = PDL::ML::Gateway::Client->new(
    url       => 'http://127.0.0.1:8000',
    provider  => 'openai',
    api_key   => 'sk-test',
    transport => sub {
      my ($method, $url, $headers, $body) = @_;
      push @seen, { url => $url, headers => $headers, body => decode_json($body) };
      if ($url =~ m{/v1/chat/completions\z}) {
        return {
          success => 1,
          status  => 200,
          content => encode_json({
            model   => 'gemma-4',
            choices => [ { message => { role => 'assistant', content => 'Paris.' } } ],
          }),
        };
      }
      return {
        success => 1,
        status  => 200,
        content => encode_json({
          data => [ { embedding => [ 0.25, 0.5, 0.75 ] } ],
        }),
      };
    },
  );

  my $r = $client->chat(
    model    => 'gemma-4',
    messages => [ { role => 'user', content => 'Capital of France?' } ],
  );
  is($r->{content}, 'Paris.', 'OpenAI chat content parsed');
  is($seen[0]{headers}{Authorization}, 'Bearer sk-test', 'Bearer header set');
  like($seen[0]{url}, qr{/v1/chat/completions\z}, 'OpenAI chat endpoint');

  my $emb = $client->embed(model => 'gemma-4', input => 'hello');
  isa_ok($emb, 'PDL', 'embed returns PDL ndarray');
  is_deeply([ $emb->dims ], [3], '1D embedding shape');
};

subtest 'Ollama chat and local-to-cloud Gemini escalation' => sub {
  my $gw = PDL::ML::Gateway->new;
  $gw->add_node(
    name     => 'local-ollama',
    url      => 'http://127.0.0.1:11434',
    provider => 'ollama',
    priority => 1,
  );
  $gw->add_node(
    name     => 'cloud-gemini',
    url      => 'https://generativelanguage.googleapis.com',
    provider => 'gemini',
    api_key  => 'goog-key-123',
    priority => 10,
  );

  my @calls;
  my $client = PDL::ML::Gateway::Client->new(
    gateway   => $gw,
    transport => sub {
      my ($method, $url, $headers, $body) = @_;
      push @calls, { url => $url, headers => $headers, body => decode_json($body) };
      if ($url =~ m{/api/chat\z}) {
        return { success => 0, status => 503, content => 'ollama offline' };
      }
      return {
        success => 1,
        status  => 200,
        content => encode_json({
          modelVersion => 'gemini-2.5-flash',
          candidates   => [ { content => { parts => [ { text => 'Escalated reply.' } ] } } ],
        }),
      };
    },
  );

  my $r = $client->chat(
    model    => 'gemini-2.5-flash',
    messages => [
      { role => 'system', content => 'Be concise.' },
      { role => 'user',   content => 'Hi' },
    ],
    think    => 0,
  );
  is(scalar(@calls), 2, 'tried local Ollama first, then escalated to Gemini');
  like($calls[0]{url}, qr{/api/chat\z}, 'first call hit Ollama /api/chat');
  like($calls[1]{url}, qr{/v1beta/models/gemini-2\.5-flash:generateContent\z}, 'second call hit Gemini :generateContent');
  is($calls[1]{headers}{'x-goog-api-key'}, 'goog-key-123', 'Gemini x-goog-api-key header set');
  is($calls[1]{body}{systemInstruction}{parts}[0]{text}, 'Be concise.', 'systemInstruction translated');
  is($r->{content}, 'Escalated reply.', 'Gemini response parsed');
  is($r->{node}, 'cloud-gemini', 'resolved node reported');
  is($r->{provider}, 'gemini', 'resolved provider reported');
};

done_testing();
