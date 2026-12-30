use strict;
use warnings;
use utf8;
use Test::More;
use JSON::PP ();
use Encode qw(encode_utf8);
use QIB::OpenRouter;

{
    package FixtureTransport;
    sub new { bless { calls => [], replies => [@_[1 .. $#_]] }, $_[0] }
    sub request {
        my ($self, $method, $url, $opts) = @_;
        push @{ $self->{calls} }, [$method, $url, $opts];
        my $reply = shift @{ $self->{replies} } // die 'Unexpected request';
        my ($status, $content) = @$reply;
        my $response = { status => $status, content => '', headers => { 'retry-after-ms' => 0 } };
        if (ref($content) eq 'ARRAY') {
            my $ok = eval { $opts->{data_callback}->($_, $response) for @$content; 1 };
            return { status => 599, content => "$@" } unless $ok;
        } else {
            $response->{content} = $content;
        }
        return $response;
    }
}

local $ENV{OPENROUTER_API_KEY} = 'fixture-key';
local $ENV{OPENROUTER_X_OPEN_ROUTER_TITLE} = 'fixture application';
my $json = JSON::PP->new->utf8;
my $text = encode_utf8('café');
my @chunks = (
    ": keepalive\r\n\r\ndata: {\"id\":\"gen-stream\",\"text\":\"" . substr($text, 0, -1),
    substr($text, -1) . "\"}\r",
    "\n\r\ndata: {\"usage\":\r\ndata: {\"cost\":0.2}}\r\n\r\ndata: [DO",
    "NE]\r\n\r\n",
);
my $transport = FixtureTransport->new(
    [200, '{"id":"gen-one","usage":{"cost":0.1}}'],
    [200, \@chunks],
    [200, ['data: {"type":"response.completed","response":{"id":"resp-one","usage":{"cost":0}}}' . "\n\n"]],
    [200, '{"data":{"total_cost":0.2}}'],
    [503, '{"error":{"message":"try again"}}'],
    [200, '{"data":[{"id":"a","context_length":null,"pricing":{"prompt":"-1"}}],"total_count":2}'],
    [200, '{"data":[{"id":"b"}],"total_count":2}'],
    [200, '{"data":{"id":"author/model:free"}}'],
    [200, '{"data":[]}'],
    [200, '{"data":{"count":2}}'],
    [200, '{"data":[]}'],
    [402, '{"error":{"message":"out of credits"}}'],
    [200, ["data: {\"id\":\"interrupted\"}\n\n"]],
    [200, ["data: {\"error\":{\"message\":\"provider failed\"}}\n\n"]],
    [200, \@chunks],
);

my $client = QIB::OpenRouter->new(client => $transport, zdr => 1);
my $provider = { zdr => 0, sort => 'price' };
my $result = $client->chat->send(model => 'author/model', provider => $provider,
    messages => [{ role => 'user', content => 'café' }], x_open_router_title => 'per-call');
is($result->{id}, 'gen-one', 'chat returns decoded JSON');
my ($method, $url, $request) = @{ $transport->{calls}[0] };
is($method, 'POST', 'chat uses POST');
is($url, 'https://openrouter.ai/api/v1/chat/completions', 'chat endpoint');
is($request->{headers}{authorization}, 'Bearer fixture-key', 'environment bearer key');
is($request->{headers}{'x-openrouter-title'}, 'per-call', 'per-call attribution overrides environment');
my $body = $json->decode($request->{content});
ok(JSON::PP::is_bool($body->{provider}{zdr}) && $body->{provider}{zdr}, 'client forces JSON true for ZDR');
is($body->{provider}{sort}, 'price', 'keeps other routing preferences');
is($provider->{zdr}, 0, 'does not mutate caller routing preferences');
is($body->{messages}[0]{content}, 'café', 'request JSON is correctly encoded');

my @events;
my $summary = $client->chat->send(on_event => sub { push @events, shift });
is(scalar @events, 2, 'only decoded SSE events are delivered');
is($events[0]{text}, 'café', 'UTF-8 can cross callback boundaries');
is($summary->{usage}{cost}, 0.2, 'captures usage from a multiline SSE event');
is($transport->{calls}[1][2]{headers}{accept}, 'text/event-stream', 'requests SSE');
is($transport->{calls}[1][2]{headers}{'x-openrouter-title'}, 'fixture application', 'environment attribution');
my $response = $client->responses->send(on_event => sub {});
is($response->{id}, 'resp-one', 'Responses stream accepts its terminal event without [DONE]');
is($client->total_cost_usd, '0.3', 'adds reported decimal costs');
is($client->costed_requests, 3, 'includes an explicitly reported zero');
is($client->generations->get_generation(id => 'gen?one')->{data}{total_cost}, 0.2, 'generation lookup');
like($transport->{calls}[3][1], qr{/generation\?id=gen%3Fone\z}, 'encodes generation id');
is($client->total_cost_usd, '0.3', 'generation lookup does not double-count');

my $page = $client->models->list(zdr => 1, limit => 1, q => 'a & b');
is($transport->{calls}[4][1], 'https://openrouter.ai/api/v1/models?limit=1&offset=0&q=a%20%26%20b&zdr=true', 'sends discovery query');
is($transport->{calls}[5][1], $transport->{calls}[4][1], 'retries a GET on 5xx');
is($page->{result}{data}[0]{pricing}{prompt}, '-1', 'preserves variable pricing marker');
ok(exists($page->{result}{data}[0]{context_length}) && !defined($page->{result}{data}[0]{context_length}), 'preserves explicit null');
my $second = $page->{next}->();
is($second->{result}{data}[0]{id}, 'b', 'advances to next page');
ok(!defined($second->{next}), 'stops on total count');
like($transport->{calls}[6][1], qr/offset=1&q=a%20%26%20b&zdr=true\z/, 'pagination retains filters');
is($client->models->get(author => 'author', slug => 'model:free')->{data}{id}, 'author/model:free', 'model lookup');
like($transport->{calls}[7][1], qr{/model/author/model%3Afree\z}, 'model route and percent-encoded variant');
is_deeply($client->endpoints->list_zdr_endpoints->{data}, [], 'ZDR endpoint discovery');
is($client->models->count->{data}{count}, 2, 'model count');
my $user_page = $client->models->list_for_user;
ok(!defined($user_page->{next}), 'empty user page terminates pagination');
like($transport->{calls}[10][1], qr{/models/user\?}, 'user model route');

eval { $client->chat->send(messages => []) };
my $error = $@;
isa_ok($error, 'QIB::OpenRouter::Error');
is($error->status, 402, 'HTTP error exposes status');
is($error->payload->{error}{message}, 'out of credits', 'HTTP error exposes decoded payload');
eval { $client->chat->send(on_event => sub {}) };
like($@, qr/ended before a terminal event/, 'truncated stream fails');
eval { $client->chat->send(on_event => sub {}) };
isa_ok($@, 'QIB::OpenRouter::Error', 'SSE error survives transport wrapping');
eval { $client->chat->send(on_event => sub { die "callback stopped\n" }) };
is($@, "callback stopped\n", 'propagates exceptions thrown by callback');
is($client->costed_requests, 3, 'failed calls do not add costs');
is(scalar @{ $transport->{calls} }, 15, 'does not replay stream or failed POST');

done_testing;
