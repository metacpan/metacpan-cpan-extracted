use strict;
use warnings;
use Test::More tests => 8;
use JSON::PP qw(encode_json);
use WebService::Movoa;

{
    package MockHTTP;
    sub new { bless { calls => [] }, shift }
    sub post {
        my ($self, $url, $opts) = @_;
        push @{ $self->{calls} }, { method => 'POST', url => $url, opts => $opts };
        if ($url =~ m{/api/mcp$}) {
            return {
                status  => 200,
                success => 1,
                content => "event: message\ndata: " . JSON::PP::encode_json({ jsonrpc => '2.0', id => 1, result => { tools => [ { name => 'generate_video' } ] } }) . "\n",
            };
        }
        return {
            status  => 200,
            success => 1,
            content => JSON::PP::encode_json({ code => 0, data => { task_id => 'task_123' } }),
        };
    }
    sub get {
        my ($self, $url, $opts) = @_;
        push @{ $self->{calls} }, { method => 'GET', url => $url, opts => $opts };
        return { status => 200, success => 1, content => JSON::PP::encode_json({ code => 0, data => { status => 'completed' } }) };
    }
}

my $mock   = MockHTTP->new;
my $client = WebService::Movoa->new(api_key => 'test-key', http => $mock);

isa_ok($client, 'WebService::Movoa');
is($client->endpoints->{mcp}, 'https://movoa.ai/api/mcp', 'MCP endpoint URL');

my $payload = $client->build_video_payload(prompt => 'Rain falling on neon pavement with distant thunder');
is($payload->{mediaType}, 'video', 'mediaType is video');
is($payload->{model}, 'minimax-h3', 'default model is minimax-h3');
ok($payload->{options}{sound}, 'native audio enabled by default');

my $tools = $client->list_mcp_tools;
ok($tools->{success}, 'list_mcp_tools parses SSE JSON-RPC response');
is($tools->{data}{result}{tools}[0]{name}, 'generate_video', 'discovered generate_video tool');

my $gen = $client->generate_video(prompt => 'Sunrise over mountain ridge with wind foley');
is($gen->{data}{data}{task_id}, 'task_123', 'generate_video returns task_id');
