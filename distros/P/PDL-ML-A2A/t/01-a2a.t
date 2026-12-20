#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use JSON::PP qw(encode_json);
use PDL::ML::A2A;

subtest 'AgentCard validation and JSON round-trip' => sub {
    eval { PDL::ML::A2A::AgentCard->new(url => 'http://x') };
    like($@, qr/name is required/, 'missing name croaks');
    eval { PDL::ML::A2A::AgentCard->new(name => 'x') };
    like($@, qr/url is required/, 'missing url croaks');

    my $card = PDL::ML::A2A::AgentCard->new(
        name        => 'thor-agent',
        description => 'Jetson Thor PDL::ML inference agent',
        url         => 'http://jetson-thor-00:8080',
        skills      => [ { id => 'infer', name => 'Local LLM Inference' } ],
    );
    my $round = PDL::ML::A2A::AgentCard->from_json($card->to_json);
    is($round->{name}, 'thor-agent', 'AgentCard JSON::PP round-trip');
    is($round->{skills}[0]{id}, 'infer', 'skills preserved');
};

my $card = PDL::ML::A2A::AgentCard->new(
    name => 'thor-agent', url => 'http://jetson-thor-00:8080',
);
my $srv = PDL::ML::A2A::Server->new(
    agent_card => $card,
    handler    => sub {
        my ($task) = @_;
        my $txt = $task->{message}{parts}[0]{text} // '';
        die "handler failure\n" if $txt eq 'fail';
        return { text => 'done:' . $txt };
    },
);

subtest 'Server JSON-RPC tasks/send, tasks/get, tasks/cancel, and errors' => sub {
    my $send = $srv->handle_message({
        jsonrpc => '2.0', id => 1, method => 'tasks/send',
        params  => { id => 't-1', message => { role => 'user', parts => [ { type => 'text', text => 'ping' } ] } },
    });
    is($send->{result}{status}{state}, 'completed', 'tasks/send completed');
    is($send->{result}{artifacts}[0]{parts}[0]{text}, 'done:ping', 'artifact text matches');

    my $auto = $srv->handle_message({
        jsonrpc => '2.0', id => 2, method => 'tasks/send',
        params  => { message => { role => 'user', parts => [ { type => 'text', text => 'auto' } ] } },
    });
    like($auto->{result}{id}, qr/^task-\d+$/, 'auto-generated task id');

    my $fail = $srv->handle_message({
        jsonrpc => '2.0', id => 3, method => 'tasks/send',
        params  => { id => 't-fail', message => { role => 'user', parts => [ { type => 'text', text => 'fail' } ] } },
    });
    is($fail->{result}{status}{state}, 'failed', 'dying handler sets state => failed');
    like($fail->{result}{status}{message}, qr/handler failure/, 'failure message recorded');

    my $get = $srv->handle_message({ jsonrpc => '2.0', id => 4, method => 'tasks/get', params => { id => 't-1' } });
    is($get->{result}{id}, 't-1', 'tasks/get retrieves task');

    my $miss = $srv->handle_message({ jsonrpc => '2.0', id => 5, method => 'tasks/get', params => { id => 'nope' } });
    is($miss->{error}{code}, -32001, 'unknown task returns -32001');

    my $cancel_done = $srv->handle_message({ jsonrpc => '2.0', id => 6, method => 'tasks/cancel', params => { id => 't-1' } });
    is($cancel_done->{error}{code}, -32002, 'canceling completed task returns -32002');

    # Inject a working task and cancel it
    $srv->{tasks}{'t-work'} = { id => 't-work', status => { state => 'working' }, artifacts => [] };
    my $canceled = $srv->handle_message({ jsonrpc => '2.0', id => 7, method => 'tasks/cancel', params => { id => 't-work' } });
    is($canceled->{result}{status}{state}, 'canceled', 'working task canceled');

    my $bad_json = $srv->handle_message('{invalid');
    is($bad_json->{error}{code}, -32700, 'invalid JSON returns -32700');

    my $bad_meth = $srv->handle_message({ jsonrpc => '2.0', id => 8, method => 'unknown/op' });
    is($bad_meth->{error}{code}, -32601, 'unknown method returns -32601');
};

subtest 'A2A Client with mock HTTP' => sub {
    my $mock_http = bless {}, 'MockA2AHTTP';
    {
        no strict 'refs';
        *{'MockA2AHTTP::get'} = sub {
            return { success => 1, status => 200, content => $card->to_json };
        };
        *{'MockA2AHTTP::post'} = sub {
            my ($self, $url, $opts) = @_;
            my $resp = $srv->handle_message($opts->{content});
            return { success => 1, status => 200, content => encode_json($resp) };
        };
    }

    eval { PDL::ML::A2A::Client->new };
    like($@, qr/base_url is required/, 'missing base_url croaks');

    my $client = PDL::ML::A2A::Client->new(base_url => 'http://thor:8080/', http => $mock_http);
    is($client->fetch_agent_card->{name}, 'thor-agent', 'fetch_agent_card round-trip');
    my $t = $client->send_task({ id => 'c-1', message => { role => 'user', parts => [ { type => 'text', text => 'hi' } ] } });
    is($t->{artifacts}[0]{parts}[0]{text}, 'done:hi', 'Client send_task round-trip');
    is($client->get_task('c-1')->{id}, 'c-1', 'Client get_task round-trip');

    eval { $client->get_task('missing-id') };
    like($@, qr/A2A RPC error: Task not found/, 'Client propagates RPC error');
};

subtest 'Transport::GRPC dispatch and registration' => sub {
    my $grpc = PDL::ML::A2A::Transport::GRPC->new(server => $srv);
    my $gres = $grpc->handle_unary('tasks/send', {
        id      => 't-2',
        message => { role => 'user', parts => [ { type => 'text', text => 'grpc-ping' } ] },
    });
    is($gres->{artifacts}[0]{parts}[0]{text}, 'done:grpc-ping', 'gRPC SendTask dispatches to A2A server');

    my %reg;
    my $mock_srv = bless {}, 'MockA2AGrpc';
    {
        no strict 'refs';
        *{'MockA2AGrpc::add_handler'} = sub { $reg{ $_[1] } = $_[2] };
    }
    ok($grpc->register_with_grpc_server($mock_srv), 'register_with_grpc_server via add_handler');
    ok(exists $reg{'/a2a.v1.A2AService/SendTask'}, 'SendTask handler registered');
};

done_testing();
