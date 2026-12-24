
use strict;
use warnings;
use Test::More;
use JSON::PP qw(encode_json decode_json);
use PDL::ML::MCP::Server;
use PDL::ML::MCP::Client;
use PDL::ML::MCP::Transport::GRPC;

my $srv = PDL::ML::MCP::Server->new(name => 'test-mcp');
$srv->register_tool(
    name        => 'echo',
    description => 'Echo text',
    cb          => sub { my ($args) = @_; return 'echo:' . ($args->{text} // ''); },
);
$srv->register_tool(
    name        => 'struct',
    description => 'Return hashref',
    cb          => sub { return { ok => 1 }; },
);
$srv->register_tool(
    name        => 'boom',
    description => 'Throws',
    cb          => sub { die "tool exploded\n" },
);

subtest 'Server JSON-RPC 2.0 methods and notifications' => sub {
    my $init = $srv->handle_message({ jsonrpc => '2.0', id => 1, method => 'initialize' });
    is($init->{result}{serverInfo}{name}, 'test-mcp', 'initialize returns serverInfo');

    my $notif = $srv->handle_message({ jsonrpc => '2.0', method => 'notifications/initialized' });
    ok(!defined $notif, 'JSON-RPC notification returns undef (no response)');

    my $list = $srv->handle_message({ jsonrpc => '2.0', id => 2, method => 'tools/list' });
    is(scalar(@{ $list->{result}{tools} }), 3, 'tools/list returns all 3 tools');

    my $call = $srv->handle_message({
        jsonrpc => '2.0', id => 3, method => 'tools/call',
        params  => { name => 'echo', arguments => { text => 'hello' } },
    });
    is($call->{result}{content}[0]{text}, 'echo:hello', 'tools/call invokes tool callback');

    my $scall = $srv->handle_message({
        jsonrpc => '2.0', id => 4, method => 'tools/call',
        params  => { name => 'struct', arguments => {} },
    });
    is_deeply(decode_json($scall->{result}{content}[0]{text}), { ok => 1 }, 'structured ref return JSON-encoded');
};

subtest 'Server error paths and stdio framing' => sub {
    my $unk_tool = $srv->handle_message({
        jsonrpc => '2.0', id => 5, method => 'tools/call', params => { name => 'missing' },
    });
    is($unk_tool->{error}{code}, -32602, 'unknown tool returns -32602');

    my $err_tool = $srv->handle_message({
        jsonrpc => '2.0', id => 6, method => 'tools/call', params => { name => 'boom' },
    });
    is($err_tool->{error}{code}, -32000, 'dying tool returns -32000');
    like($err_tool->{error}{message}, qr/tool exploded/, 'error message propagated');

    my $unk_meth = $srv->handle_message({ jsonrpc => '2.0', id => 7, method => 'nope/method' });
    is($unk_meth->{error}{code}, -32601, 'unknown method returns -32601');

    # stdio loop: malformed JSON -> -32700, notification -> no output line
    my $in_buf  = "{bad json\n" . encode_json({ jsonrpc => '2.0', method => 'notifications/initialized' }) . "\n";
    my $out_buf = '';
    open my $in_fh,  '<', \$in_buf  or die $!;
    open my $out_fh, '>', \$out_buf or die $!;
    $srv->run_stdio($in_fh, $out_fh);
    my @lines = grep { /\S/ } split /\n/, $out_buf;
    is(scalar(@lines), 1, 'stdio emitted 1 response (parse error) and 0 for notification');
    is(decode_json($lines[0])->{error}{code}, -32700, 'malformed JSON yields -32700');
};

subtest 'Transport::GRPC dispatch and registration' => sub {
    my $grpc = PDL::ML::MCP::Transport::GRPC->new(server => $srv);
    my $g_res = $grpc->handle_unary('tools/call', { name => 'echo', arguments => { text => 'grpc' } });
    is($g_res->{content}[0]{text}, 'echo:grpc', 'gRPC transport dispatches CallTool');

    eval { $grpc->handle_unary('tools/call', { name => 'missing' }) };
    like($@, qr/gRPC MCP error \(-32602\)/, 'gRPC transport croaks on MCP error');

    my %registered;
    my $mock_srv = bless {}, 'MockGrpcSrv';
    {
        no strict 'refs';
        *{'MockGrpcSrv::register_method'} = sub { $registered{ $_[1] } = $_[2] };
    }
    ok($grpc->register_with_grpc_server($mock_srv), 'register_with_grpc_server succeeds');
    ok(exists $registered{'/pdl.ml.mcp.v1.MCPService/CallTool'}, 'CallTool registered');

    eval { $grpc->register_with_grpc_server(bless {}, 'BadGrpcSrv') };
    like($@, qr/register_method or add_handler/, 'invalid grpc_server croaks');
};

subtest 'MCP::Client stdio and HTTP transports' => sub {
    if ($^O eq 'MSWin32') {
        # Strawberry Perl 5.26 IPC::Open2 deadlocks on bidirectional Win32 pipes;
        # exercise the Client stdio framing path directly via in_fh / out_fh.
        my $s = PDL::ML::MCP::Server->new(name => 'child');
        $s->register_tool(name => 'ping', cb => sub { 'pong' });
        my $resp_buf = join "\n", map { encode_json($s->handle_message($_)) } (
            { jsonrpc => '2.0', id => 1, method => 'initialize', params => {} },
            { jsonrpc => '2.0', id => 2, method => 'tools/list', params => {} },
            { jsonrpc => '2.0', id => 3, method => 'tools/call', params => { name => 'ping', arguments => {} } },
        );
        $resp_buf .= "\n";
        my $req_buf = '';
        open my $in_fh,  '<', \$resp_buf or die $!;
        open my $out_fh, '>', \$req_buf  or die $!;
        my $client = PDL::ML::MCP::Client->new(in_fh => $in_fh, out_fh => $out_fh);
        my $c_init = $client->initialize;
        is($c_init->{serverInfo}{name}, 'child', 'MCP::Client stdio initialize round-trip');
        my $tools = $client->list_tools;
        is($tools->[0]{name}, 'ping', 'MCP::Client stdio list_tools round-trip');
        my $c_call = $client->call_tool('ping', {});
        is($c_call->{content}[0]{text}, 'pong', 'MCP::Client stdio call_tool round-trip');
        $client->close;
    } else {
        require File::Temp;
        my ($tfh, $child_pl) = File::Temp::tempfile(SUFFIX => '.pl', UNLINK => 1);
        print {$tfh} "use strict; use warnings; use PDL::ML::MCP::Server;\n";
        print {$tfh} "\$| = 1; binmode(STDIN); binmode(STDOUT);\n";
        print {$tfh} "my \$s = PDL::ML::MCP::Server->new(name => 'child');\n";
        print {$tfh} "\$s->register_tool(name => 'ping', cb => sub { 'pong' });\n";
        print {$tfh} "\$s->run_stdio;\n";
        close $tfh;

        my $client = PDL::ML::MCP::Client->new(
            command => [ $^X, '-Iblib/lib', $child_pl ],
        );
        my $c_init = $client->initialize;
        is($c_init->{serverInfo}{name}, 'child', 'MCP::Client stdio initialize round-trip');
        my $tools = $client->list_tools;
        is($tools->[0]{name}, 'ping', 'MCP::Client stdio list_tools round-trip');
        my $c_call = $client->call_tool('ping', {});
        is($c_call->{content}[0]{text}, 'pong', 'MCP::Client stdio call_tool round-trip');
        $client->close;
    }

    # HTTP transport with mock client
    my $mock_http = bless {}, 'MockMcpHTTP';
    {
        no strict 'refs';
        *{'MockMcpHTTP::post'} = sub {
            my ($self, $url, $opts) = @_;
            my $resp = $srv->handle_message($opts->{content});
            return { success => 1, status => 200, content => encode_json($resp) };
        };
    }
    my $hc = PDL::ML::MCP::Client->new(url => 'http://127.0.0.1:9999/mcp', http => $mock_http);
    is($hc->call_tool('echo', { text => 'http' })->{content}[0]{text}, 'echo:http', 'MCP::Client HTTP transport round-trip');
    eval { $hc->call_tool('missing', {}) };
    like($@, qr/MCP RPC error: Unknown tool/, 'MCP::Client HTTP propagates RPC error');
};

done_testing();
