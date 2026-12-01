use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use Cpanel::JSON::XS ();
use EV;
use IO::Select;
use Time::HiRes ();
use App::teai::MCP;
use MCPClient;

my $MAX = 4 * 1024 * 1024;
my $JSON = Cpanel::JSON::XS->new->utf8->canonical;
my $VKEY = 'io.modelcontextprotocol/protocolVersion';

sub evt ($s) { print STDERR "evt $s\n" }

my @HOGS;

my %TOOLS = (
    echo => {
        description => 'Echo text back',
        schema => { type => 'object', properties => { text => { type => 'string' } }, required => ['text'] },
        call => sub ($args, $ctx) {
            $ctx->{on_written} = sub ($ok) { evt("echo written=$ok") };
            $ctx->{done}->({ echo => $args->{text} });
        },
    },
    fail => {
        description => 'Fail',
        schema => { type => 'object' },
        call => sub ($args, $ctx) { $ctx->{done}->(undef, 'it failed') },
    },
    sleep => {
        description => 'Sleep, settle on cancel',
        schema => {
            type => 'object',
            properties => { secs => { type => 'number' }, tag => { type => 'string' }, settle => { type => 'number' } },
            required => ['secs'],
        },
        call => sub ($args, $ctx) {
            my $tag = $args->{tag} // 'sleep';
            my %w;
            $w{run} = EV::timer $args->{secs}, 0, sub { %w = (); $ctx->{done}->({ slept => $tag }) };
            $ctx->{on_cancel} = sub {
                evt("$tag cancel");
                delete $w{run};
                $w{settle} = EV::timer $args->{settle} // 0, 0, sub {
                    %w = ();
                    evt("$tag settled");
                    $ctx->{done}->(undef, 'cancelled');
                };
            };
            $ctx->{on_written} = sub ($ok) { evt("$tag written=$ok") };
        },
    },
    stuck => {
        description => 'Never finishes',
        schema => { type => 'object' },
        call => sub ($args, $ctx) {
            $ctx->{on_cancel} = sub { evt('stuck cancel') };
            $ctx->{on_written} = sub ($ok) { evt("stuck written=$ok") };
        },
    },
    held => {
        description => 'Settles after the write',
        schema => { type => 'object' },
        call => sub ($args, $ctx) {
            my $hold = $ctx->{hold}->();
            $ctx->{on_written} = sub ($ok) {
                evt("held written=$ok");
                my $t;
                $t = EV::timer 0.5, 0, sub { undef $t; evt('held settled'); undef $hold };
            };
            $ctx->{done}->({ held => 1, (defined $args->{pad} ? (pad => $args->{pad}) : ()) });
        },
    },
    envelope => {
        description => 'Reports the envelope it was given',
        schema => { type => 'object' },
        call => sub ($args, $ctx) { $ctx->{done}->({ envelope => $ctx->{envelope} }) },
    },
    types => {
        description => 'Typed arguments',
        schema => {
            type => 'object',
            properties => {
                s => { type => 'string' },
                i => { type => 'integer' },
                n => { type => 'number' },
                b => { type => 'boolean' },
                a => { type => 'array', items => { type => 'integer' } },
                o => { type => 'object', properties => { x => { type => 'string' } }, required => ['x'] },
                u => { type => ['string', 'null'] },
            },
            additionalProperties => Cpanel::JSON::XS::false(),
        },
        call => sub ($args, $ctx) { $ctx->{done}->({ ok => 1 }) },
    },
    nested => {
        description => 'Runs a nested loop inside call',
        schema => { type => 'object' },
        call => sub ($args, $ctx) {
            my $up;
            my $t = EV::timer 0.5, 0, sub { $up = 1 };
            EV::run(EV::RUN_ONCE()) until $up;
            $ctx->{done}->({ nested => 1 });
        },
    },
    late => {
        description => 'Sets on_cancel after a nested loop',
        schema => { type => 'object' },
        call => sub ($args, $ctx) {
            my $up;
            my $t = EV::timer 0.5, 0, sub { $up = 1 };
            evt('late nesting');
            EV::run(EV::RUN_ONCE()) until $up;
            $ctx->{on_cancel} = sub { evt('late cancel'); $ctx->{done}->(undef, 'cancelled') };
            $ctx->{on_written} = sub ($ok) { evt("late written=$ok") };
        },
    },
    tagged => {
        description => 'Echo with a tag in the event log',
        schema => {
            type => 'object',
            properties => { text => { type => 'string' }, tag => { type => 'string' } },
            required => ['text', 'tag'],
        },
        call => sub ($args, $ctx) {
            my $tag = $args->{tag};
            $ctx->{on_written} = sub ($ok) { evt("$tag written=$ok") };
            $ctx->{done}->({ echo => $args->{text} });
        },
    },
    hog => {
        description => 'Never releases its hold',
        schema => { type => 'object' },
        call => sub ($args, $ctx) {
            push @HOGS, $ctx->{hold}->();
            $ctx->{on_written} = sub ($ok) { evt("hog written=$ok") };
            $ctx->{done}->({ hog => 1 });
        },
    },
    armed => {
        description => 'Sets on_cancel after call returns',
        schema => { type => 'object' },
        call => sub ($args, $ctx) {
            my $t;
            $t = EV::timer 0.3, 0, sub {
                undef $t;
                $ctx->{on_cancel} = sub { evt('armed cancel'); $ctx->{done}->(undef, 'cancelled') };
                $ctx->{on_written} = sub ($ok) { evt("armed written=$ok") };
                evt('armed');
            };
        },
    },
    twice => {
        description => 'Calls done twice',
        schema => { type => 'object' },
        call => sub ($args, $ctx) { $ctx->{done}->({ n => 1 }); $ctx->{done}->({ n => 2 }) },
    },
    unencodable => {
        description => 'Returns a result JSON cannot hold',
        schema => { type => 'object' },
        call => sub ($args, $ctx) {
            $ctx->{on_written} = sub ($ok) { evt("unencodable written=$ok") };
            $ctx->{done}->({ code => sub {} });
        },
    },
    dies => {
        description => 'Dies',
        schema => { type => 'object' },
        call => sub ($args, $ctx) { die "kaboom\n" },
    },
);

sub server (%o) {
    MCPClient->spawn(undef, sub {
        $SIG{HUP} = 'IGNORE' if $o{nohup};
        App::teai::MCP->new(
            tools => \%TOOLS, in => \*STDIN, out => \*STDOUT, log => \*STDERR,
            server => { name => 'teai', version => '9.9' },
        )->run;
    });
}

my $ID = 1000;

sub req ($c, $method, $params = undef, $id = $ID++) {
    $c->send({ jsonrpc => '2.0', id => $id, method => $method, (defined $params ? (params => $params) : ()) });
    my $r = $c->recv(10);
    is $r && $r->{id}, $id, "response to $method id $id";
    return $r // {};
}

sub tool ($c, $name, $args, $meta = undef) {
    return req($c, 'tools/call', { name => $name, arguments => $args, ($meta ? (_meta => $meta) : ()) });
}

sub modern ($v = '2026-07-28') { +{ $VKEY => $v, 'io.modelcontextprotocol/clientCapabilities' => {} } }

sub text_result ($text, %extra) { +{ content => [{ type => 'text', text => $text }], %extra } }

sub elapsed ($t0) { Time::HiRes::time() - $t0 }

sub evts ($c) { join '', grep { /^evt / } split /^/m, $c->stderr }

sub padded_ping ($id, $len) {
    my $head = qq({"jsonrpc":"2.0","id":$id,"method":"ping","params":{"pad":");
    my $tail = '"}}';
    return $head . ('x' x ($len - length($head) - length($tail))) . $tail;
}

sub vm_hwm ($pid) {
    open my $fh, '<', "/proc/$pid/status" or return undef;
    while (<$fh>) { return $1 if /^VmHWM:\s+(\d+)\s+kB/ }
    return undef;
}

my $c = server();

{
    $c->send({ jsonrpc => '2.0', id => 1, method => 'ping' });
    is $c->recv_line(10), '{"id":1,"jsonrpc":"2.0","result":{}}', 'ping before initialize: one compact line';
}

for my $v (qw(2024-11-05 2025-03-26 2025-06-18 2025-11-25)) {
    my $r = req($c, 'initialize', { protocolVersion => $v, capabilities => {}, clientInfo => { name => 't', version => '1' } });
    is_deeply $r->{result},
        { protocolVersion => $v, capabilities => { tools => {} }, serverInfo => { name => 'teai', version => '9.9' } },
        "initialize answers $v";
}

for my $v ('2026-07-28', '1999-01-01', 20251125, undef) {
    my $r = req($c, 'initialize', { (defined $v ? (protocolVersion => $v) : ()), capabilities => {} });
    is $r->{result}{protocolVersion}, '2025-11-25', 'initialize with ' . ($v // 'no version') . ' gets 2025-11-25';
}

{
    $c->send({ jsonrpc => '2.0', method => 'notifications/initialized' });
    $c->send({ jsonrpc => '2.0', method => 'no/such/notification' });
    $c->send({ jsonrpc => '2.0', method => 'notifications/cancelled', params => { requestId => 424242 } });
    $c->send_raw("\n\r\n   \n");
    my $r = req($c, 'ping');
    is_deeply $r->{result}, {}, 'notifications and blank lines get no reply';
}

{
    my $r = req($c, 'tools/list');
    my $tools = $r->{result}{tools};
    is_deeply [map { $_->{name} } @$tools], [sort keys %TOOLS], 'tools/list names, sorted';
    my ($echo) = grep { $_->{name} eq 'echo' } @$tools;
    is_deeply $echo, { name => 'echo', description => 'Echo text back', inputSchema => $TOOLS{echo}{schema} },
        'tools/list entry';
    is_deeply [sort keys %{ $r->{result} }], ['tools'], 'legacy tools/list has no resultType';
}

{
    my @bad = (
        ['{bad json', -32700, undef, 'invalid JSON'],
        ['{"jsonrpc":"2.0","id":1,"method":"ping"} x', -32700, undef, 'trailing garbage'],
        [qq({"jsonrpc":"2.0","id":2,"method":"p\xffng"}), -32700, undef, 'invalid UTF-8'],
        ['[{"jsonrpc":"2.0","id":3,"method":"ping"}]', -32600, undef, 'batch array'],
        ['"ping"', -32600, undef, 'not an object'],
        ['{"jsonrpc":"1.0","id":7,"method":"ping"}', -32600, 7, 'jsonrpc 1.0'],
        ['{"id":8,"method":"ping"}', -32600, 8, 'jsonrpc missing'],
        ['{"jsonrpc":2.0,"id":9,"method":"ping"}', -32600, 9, 'jsonrpc a number'],
        ['{"jsonrpc":"2.0","id":"a","method":5}', -32600, '"a"', 'method a number'],
        ['{"jsonrpc":"2.0","id":10}', -32600, 10, 'method missing'],
        ['{"jsonrpc":"2.0","id":{},"method":"ping"}', -32600, undef, 'object id'],
        ['{"jsonrpc":"2.0","id":null,"method":"ping"}', -32600, undef, 'null id'],
        ['{"jsonrpc":"2.0","id":true,"method":"ping"}', -32600, undef, 'boolean id'],
        ['{"jsonrpc":"2.0","id":11,"method":"nope"}', -32601, 11, 'unknown method'],
        ['{"jsonrpc":"2.0","id":"r","method":"resources/list"}', -32601, '"r"', 'resources not offered'],
    );
    for my $b (@bad) {
        my ($raw, $code, $id, $what) = @$b;
        $c->send_raw("$raw\n");
        my $line = $c->recv_line(10) // '';
        my $r = eval { $JSON->decode($line) } // {};
        is $r->{error}{code}, $code, "$what: $code";
        my $want = $id // 'null';
        like $line, qr/"id":\Q$want\E[,}]/, "$what: id " . ($id // 'null');
    }
}

{
    is_deeply tool($c, 'echo', { text => "h\x{e9}llo \x{2603}" })->{result}, text_result(qq({"echo":"h\x{e9}llo \x{2603}"})),
        'tools/call result: compact JSON text, characters intact';
    $c->send({ jsonrpc => '2.0', id => 'raw', method => 'tools/call', params => { name => 'fail', arguments => {} } });
    my $line = $c->recv_line(10);
    my $r = $JSON->decode($line);
    is_deeply $r->{result}, text_result('it failed', isError => Cpanel::JSON::XS::true()), 'tool error: text and isError';
    like $line, qr/"isError":true/, 'isError is JSON true';
    unlike $line, qr/structuredContent|resultType/, 'legacy result: no structuredContent, no resultType';

    is_deeply tool($c, 'unencodable', {})->{result},
        text_result('internal error: result not encodable', isError => Cpanel::JSON::XS::true()),
        'an unencodable result is a tool error';
    ok $c->wait_stderr(qr/^evt unencodable written=\d$/m, 5), 'its on_written runs';
    like evts($c), qr/^evt unencodable written=0$/m, 'with 0: the result was not delivered';
    ok tool($c, q(dies), {})->{result}{isError}, 'a dying tool is a tool error';
    is_deeply tool($c, 'twice', {})->{result}, text_result('{"n":1}'), 'done twice: the first wins';
    is_deeply req($c, 'ping')->{result}, {}, 'and nothing else was written';
    ok $c->wait_stderr(qr/^evt echo written=1$/m, 5), 'on_written(1) after the line is written';
}

{
    my @invalid = (
        [{ name => 'nope', arguments => {} }, 'unknown tool'],
        [{ name => 'echo', arguments => {} }, 'required argument missing'],
        [{ name => 'echo' }, 'arguments absent, required missing'],
        [{ name => 'echo', arguments => { text => 5 } }, 'number for a string'],
        [{ name => 'echo', arguments => { text => undef } }, 'null for a string'],
        [{ name => 'echo', arguments => [] }, 'arguments not an object'],
        [{ arguments => {} }, 'name missing'],
        [{ name => 5 }, 'name a number'],
        [undef, 'params missing'],
        [[], 'params an array'],
        [{ name => 'types', arguments => { i => 1.5 } }, 'fraction for an integer'],
        [{ name => 'types', arguments => { i => '3' } }, 'string for an integer'],
        [{ name => 'types', arguments => { n => '3' } }, 'string for a number'],
        [{ name => 'types', arguments => { b => 'true' } }, 'string for a boolean'],
        [{ name => 'types', arguments => { a => [1, '2'] } }, 'array item type'],
        [{ name => 'types', arguments => { a => {} } }, 'object for an array'],
        [{ name => 'types', arguments => { o => {} } }, 'nested required'],
        [{ name => 'types', arguments => { o => { x => 1 } } }, 'nested type'],
        [{ name => 'types', arguments => { u => 1 } }, 'union type'],
        [{ name => 'types', arguments => { z => 1 } }, 'additional property'],
    );
    for my $i (@invalid) {
        my ($params, $what) = @$i;
        my $r = req($c, 'tools/call', $params);
        is $r->{error}{code}, -32602, "invalid params: $what";
    }
    my $ok = tool($c, 'types', {
        s => 'x', i => 3, n => 2, b => Cpanel::JSON::XS::true(), a => [1, 2], o => { x => 'y' }, u => undef,
    });
    is_deeply $ok->{result}, text_result('{"ok":1}'), 'all types accepted';
    $c->send_raw(qq({"jsonrpc":"2.0","id":"f","method":"tools/call","params":{"name":"types","arguments":{"i":3.0,"n":1e2}}}\n));
    is_deeply $c->recv(10)->{result}, text_result('{"ok":1}'), '3.0 is an integer';
}

{
    $c->send({ jsonrpc => '2.0', id => 'slow', method => 'tools/call', params => { name => 'sleep', arguments => { secs => 1, tag => 'slow' } } });
    $c->send({ jsonrpc => '2.0', id => 'fast', method => 'tools/call', params => { name => 'sleep', arguments => { secs => 0.05, tag => 'fast' } } });
    is $c->recv(10)->{id}, 'fast', 'the fast tool answers first';
    my $r = $c->recv(10);
    is $r->{id}, 'slow', 'then the slow one';
    is_deeply $r->{result}, text_result('{"slept":"slow"}'), 'slow result';
}

{
    $c->send({ jsonrpc => '2.0', id => 70, method => 'tools/call', params => { name => 'sleep', arguments => { secs => 30, tag => 'c1' } } });
    is_deeply req($c, 'ping')->{result}, {}, 'served while a call is in flight';
    $c->send({ jsonrpc => '2.0', method => 'notifications/cancelled', params => { requestId => 70, reason => 'test' } });
    ok $c->wait_stderr(qr/^evt c1 cancel$/m, 5), 'on_cancel';
    ok $c->wait_stderr(qr/^evt c1 written=0$/m, 5), 'on_written(0) after the cancelled call is done';
    ok $c->wait_stderr(qr/^teai mcp: tools\/call sleep id=70 cancelled$/m, 5), 'logged cancelled';
    is req($c, 'ping', undef, 71)->{id}, 71, 'no response for the cancelled call';

    $c->send({ jsonrpc => '2.0', id => '80', method => 'tools/call', params => { name => 'sleep', arguments => { secs => 30, tag => 'c2' } } });
    $c->send({ jsonrpc => '2.0', method => 'notifications/cancelled', params => { requestId => 80 } });
    req($c, 'ping');
    unlike $c->stderr, qr/^evt c2 cancel$/m, 'a numeric requestId does not cancel a string id';
    $c->send({ jsonrpc => '2.0', method => 'notifications/cancelled', params => { requestId => '80' } });
    ok $c->wait_stderr(qr/^evt c2 written=0$/m, 5), 'the string requestId does';

    $c->send({ jsonrpc => '2.0', id => 90, method => 'tools/call', params => { name => 'sleep', arguments => { secs => 0.5, tag => 'd1' } } });
    $c->send({ jsonrpc => '2.0', id => 90, method => 'tools/call', params => { name => 'echo', arguments => { text => 'dup' } } });
    my $r = $c->recv(10);
    is $r->{error}{code}, -32600, 'a duplicate in-flight id is refused';
    $r = $c->recv(10);
    is_deeply $r->{result}, text_result('{"slept":"d1"}'), 'the first call with that id completes';
}

{
    $c->send({ jsonrpc => '2.0', id => 'n1', method => 'tools/call', params => { name => 'nested', arguments => {} } });
    Time::HiRes::sleep(0.2);
    $c->send({ jsonrpc => '2.0', id => 'n2', method => 'ping' });
    is $c->recv(10)->{id}, 'n1', 'a nested loop inside call does not parse the next request';
    is $c->recv(10)->{id}, 'n2', 'which is served after call returns';
}

{
    my $ping = qq({"jsonrpc":"2.0","id":"split","method":"ping"}\n);
    $c->send_raw(substr $ping, 0, 17);
    Time::HiRes::sleep(0.3);
    $c->send_raw(substr $ping, 17);
    is $c->recv(10)->{id}, 'split', 'a line split across reads';
    $c->send_raw(qq({"jsonrpc":"2.0","id":"m1","method":"ping"}\n{"jsonrpc":"2.0","id":"m2","method":"ping"}\n));
    is $c->recv(10)->{id}, 'm1', 'two lines in one write: first';
    is $c->recv(10)->{id}, 'm2', 'two lines in one write: second';
}

{
    $c->send_raw(padded_ping(201, $MAX) . "\n");
    my $r = $c->recv(20);
    is $r->{id}, 201, 'a line of exactly 4 MiB is served';
    ok !$r->{error}, 'without an error';
    $c->send_raw(padded_ping(202, $MAX + 1) . "\n" . qq({"jsonrpc":"2.0","id":203,"method":"ping"}\n));
    $r = $c->recv(20);
    is $r->{error}{code}, -32600, 'a line over 4 MiB: -32600';
    ok exists $r->{id} && !defined $r->{id}, 'with id null';
    is $c->recv(20)->{id}, 203, 'the ping after it in the same write is served';

    my $before = vm_hwm($c->pid);
    $c->send_raw('{"jsonrpc":"2.0","id":204,"method":"ping","params":{"pad":"');
    $c->send_raw('x' x (1 << 20)) for 1 .. 48;
    $c->send_raw(qq("}}\n{"jsonrpc":"2.0","id":205,"method":"ping"}\n));
    is $c->recv(20)->{error}{code}, -32600, 'a 48 MiB line: -32600';
    is $c->recv(20)->{id}, 205, 'then served';
    my $after = vm_hwm($c->pid);
    SKIP: {
        skip 'no /proc VmHWM', 1 unless defined $before && defined $after;
        cmp_ok $after - $before, '<', 24 * 1024, 'memory stays bounded' or diag "VmHWM $before -> $after kB";
    }
}

{
    is tool($c, 'echo', { text => 'SECRET-ARG-1234' })->{result}{content}[0]{text}, '{"echo":"SECRET-ARG-1234"}', 'echo';
    $c->close_in;
    is $c->wait(10), 0, 'EOF: exit 0';
    my $err = $c->stderr;
    like $err, qr/^teai mcp: tools\/call echo id=\d+ ok$/m, 'log: ok';
    like $err, qr/^teai mcp: tools\/call fail id=raw error$/m, 'log: error';
    like $err, qr/^teai mcp: tools\/call nope id=\d+ error$/m, 'log: unknown tool';
    unlike $c->stderr, qr/SECRET-ARG/, 'arguments never logged';
    my @calls = $c->stderr =~ /^teai mcp: tools\/call /mg;
    my @lines = grep { !/^evt / && !/^teai mcp: dies call died / } split /\n/, $c->stderr;
    is scalar(@lines), scalar(@calls), 'stderr carries call lines only' or diag join "\n", @lines;
}

{
    my $m = server();
    my $r = req($m, 'server/discover', { _meta => modern() });
    is_deeply $r->{result}, {
        resultType => 'complete', supportedVersions => ['2026-07-28'], capabilities => { tools => {} },
        _meta => { 'io.modelcontextprotocol/serverInfo' => { name => 'teai', version => '9.9' } },
        ttlMs => 0, cacheScope => 'private',
    }, 'server/discover result';
    is_deeply req($m, 'server/discover')->{result}{supportedVersions}, ['2026-07-28'], 'discover without _meta';

    $r = req($m, 'tools/list', { _meta => modern() });
    is $r->{result}{resultType}, 'complete', 'modern tools/list without initialize: resultType';
    is $r->{result}{ttlMs}, 0, 'ttlMs';
    is $r->{result}{cacheScope}, 'private', 'cacheScope';
    is scalar @{ $r->{result}{tools} }, scalar keys %TOOLS, 'tools';

    is_deeply tool($m, 'echo', { text => 'hi' }, modern())->{result}, text_result('{"echo":"hi"}', resultType => 'complete'),
        'modern tools/call result';
    is_deeply tool($m, 'fail', {}, modern())->{result}, text_result('it failed', isError => Cpanel::JSON::XS::true(), resultType => 'complete'),
        'modern tool error';
    is_deeply req($m, 'ping', { _meta => modern() })->{result}, { resultType => 'complete' }, 'modern ping';

    for my $v ('2025-11-25', '2099-01-01') {
        $r = req($m, 'tools/list', { _meta => modern($v) });
        is $r->{error}{code}, -32022, "modern request with $v: -32022";
        is_deeply $r->{error}{data}, { supported => ['2026-07-28'], requested => $v }, 'supported and requested';
    }
    is tool($m, 'echo', { text => 'x' }, modern('1'))->{error}{code}, -32022, 'tools/call with an unknown version';
    for my $c (['v' x 60000, ('v' x 77) . '...', 'a 60000-character version'],
        [['v' x 60000], '["' . ('v' x 75) . '...', 'a version that is an array'], [undef, undef, 'a null version']) {
        $r = req($m, 'tools/list', { _meta => modern($c->[0]) });
        is $r->{error}{code}, -32022, "$c->[2]: -32022";
        is $r->{error}{data}{requested}, $c->[1], 'requested is cut to 80 characters';
    }
    unlike $m->stderr, qr/uninitialized/, 'no warning';

    $m->send({ jsonrpc => '2.0', id => 's', method => 'tools/call',
        params => { name => 'sleep', arguments => { secs => 30, tag => 'm1' }, _meta => modern() } });
    $m->send({ jsonrpc => '2.0', method => 'notifications/cancelled', params => { requestId => 's', _meta => modern() } });
    ok $m->wait_stderr(qr/^evt m1 written=0$/m, 5), 'modern cancellation';

    is_deeply req($m, 'tools/list')->{result}, { tools => req($m, 'tools/list', { _meta => modern() })->{result}{tools} },
        'legacy and modern requests on one stream';
    $m->close_in;
    is $m->wait(10), 0, 'exit 0';
}

{
    my $s = server();
    $s->send({ jsonrpc => '2.0', id => 1, method => 'tools/call', params => { name => 'sleep', arguments => { secs => 30, tag => 'e1', settle => 0.4 } } });
    req($s, 'ping');
    my $t0 = Time::HiRes::time();
    $s->close_in;
    is $s->wait(10), 0, 'EOF with a call in flight: exit 0';
    my $took = elapsed($t0);
    cmp_ok $took, '>=', 0.35, 'waits for the cancelled call to settle';
    cmp_ok $took, '<', 4, 'within the bound';
    like evts($s), qr/^evt e1 cancel\nevt e1 settled\nevt e1 written=0\n/m, 'on_cancel, done, on_written(0)';
    like $s->stderr, qr/^teai mcp: tools\/call sleep id=1 cancelled$/m, 'logged cancelled';
    is $s->recv(0), undef, 'no response for it';
}

{
    my $s = server();
    $s->send({ jsonrpc => '2.0', id => 1, method => 'tools/call', params => { name => 'stuck', arguments => {} } });
    req($s, 'ping');
    my $t0 = Time::HiRes::time();
    $s->close_in;
    is $s->wait(10), 0, 'EOF with a call that never finishes: exit 0';
    my $took = elapsed($t0);
    cmp_ok $took, '>=', 1.9, 'after the 2 s bound';
    cmp_ok $took, '<', 5, 'not much later';
    like evts($s), qr/^evt stuck cancel\nevt stuck written=0\n/m, 'on_cancel, then on_written(0) at the bound';
    like $s->stderr, qr/^teai mcp: tools\/call stuck id=1 cancelled$/m, 'logged cancelled';
}

{
    my $s = server();
    my $t0 = Time::HiRes::time();
    $s->send({ jsonrpc => '2.0', id => 1, method => 'tools/call', params => { name => 'held', arguments => {} } });
    $s->close_in;
    is $s->wait(10), 0, 'EOF with a response queued: exit 0';
    cmp_ok elapsed($t0), '>=', 0.45, 'waits for the hold';
    like evts($s), qr/^evt held written=1\nevt held settled\n/m, 'written, then settled';
    is_deeply $s->recv(0)->{result}, text_result('{"held":1}'), 'the queued response was flushed';
}

{
    my $s = server();
    my $t0 = Time::HiRes::time();
    $s->send({ jsonrpc => '2.0', id => 1, method => 'tools/call', params => { name => 'hog', arguments => {} } });
    is $s->recv(10)->{id}, 1, 'response written';
    $s->close_in;
    is $s->wait(10), 0, 'EOF with a hold never released: exit 0';
    cmp_ok elapsed($t0), '>=', 3.9, 'at the 2 s bound for calls plus the 2 s bound for guards';
    cmp_ok elapsed($t0), '<', 8, 'not much later';
    like evts($s), qr/^evt hog written=1$/m, 'on_written(1) once written';
}

{
    my $s = server();
    $s->send({ jsonrpc => '2.0', id => 1, method => 'tools/call', params => { name => 'armed', arguments => {} } });
    $s->send({ jsonrpc => '2.0', method => 'notifications/cancelled', params => { requestId => 1 } });
    ok $s->wait_stderr(qr/^evt armed$/m, 5), 'on_cancel set after call returned';
    unlike evts($s), qr/armed cancel/, 'the cancellation came before it was set';
    my $t0 = Time::HiRes::time();
    $s->close_in;
    is $s->wait(10), 0, 'exit 0';
    cmp_ok elapsed($t0), '<', 1.5, 'EOF calls the late on_cancel, before the bound';
    like evts($s), qr/^evt armed\nevt armed cancel\nevt armed written=0\n\z/, 'on_cancel once, then on_written(0)';
}

{
    my $s = server(nohup => 1);
    $s->send({ jsonrpc => '2.0', id => 1, method => 'tools/call', params => { name => 'sleep', arguments => { secs => 30, tag => 'h1' } } });
    req($s, 'ping');
    $s->kill('HUP');
    is req($s, 'ping')->{result} && 1, 1, 'HUP ignored at the start stays ignored';
    unlike evts($s), qr/h1 cancel/, 'the call keeps running';
    $s->close_in;
    is $s->wait(10), 0, 'exit 0 at EOF';
}

{
    my $s = server();
    SKIP: {
        skip 'cannot shrink the pipe', 9 unless fcntl $s->out_fh, 1031, 4096;
        my $big = 'x' x 200_000;
        $s->send({ jsonrpc => '2.0', id => $_, method => 'tools/call',
            params => { name => 'tagged', arguments => { text => $big, tag => "b$_" } } }) for 1, 2;
        $s->send({ jsonrpc => '2.0', id => 3, method => 'ping' });
        ok IO::Select->new($s->out_fh)->can_read(10), 'the first line is being written';
        $s->send({ jsonrpc => '2.0', method => 'notifications/cancelled', params => { requestId => $_ } }) for 2, 1;
        ok $s->wait_stderr(qr/^teai mcp: tools\/call tagged id=1 cancelled$/m, 5), 'the partly written call: cancelled';
        like $s->stderr, qr/^teai mcp: tools\/call tagged id=2 cancelled$/m, 'the queued call: cancelled';
        my @got;
        while (my $r = $s->recv(2)) { push @got, $r }
        is_deeply [map { $_->{id} } @got], [1, 3], 'the partly written line is completed, the queued one dropped';
        is_deeply $got[0]{result}, text_result(qq({"echo":"$big"})), 'the completed line is whole';
        $s->close_in;
        is $s->wait(10), 0, 'exit 0';
        my $e = evts($s);
        is_deeply [$e =~ /^evt b1 written=(\d)$/mg], [0], 'partly written: on_written(0) once';
        is_deeply [$e =~ /^evt b2 written=(\d)$/mg], [0], 'queued: on_written(0) once';
        is scalar(() = $s->stderr =~ /^teai mcp: tools\/call tagged /mg), 2, 'one log line each';
    }
}

for my $sig (['TERM', 143], ['INT', 130], ['HUP', 129]) {
    my $s = server();
    $s->send({ jsonrpc => '2.0', id => 1, method => 'tools/call', params => { name => 'sleep', arguments => { secs => 30, tag => 's1', settle => 0.2 } } });
    req($s, 'ping');
    my $t0 = Time::HiRes::time();
    $s->kill($sig->[0]);
    is $s->wait(10), $sig->[1], "$sig->[0]: exit $sig->[1]";
    cmp_ok elapsed($t0), '<', 4, 'within the bound';
    like evts($s), qr/^evt s1 cancel\nevt s1 settled\nevt s1 written=0\n/m, 'the call was cancelled and settled';
}

{
    my $s = server();
    $s->send({ jsonrpc => '2.0', id => 1, method => 'tools/call', params => { name => 'late', arguments => {} } });
    ok $s->wait_stderr(qr/^evt late nesting$/m, 5), 'call is inside a nested loop';
    my $t0 = Time::HiRes::time();
    $s->kill('TERM');
    is $s->wait(10), 143, 'TERM during call: exit 143';
    cmp_ok elapsed($t0), '<', 1.5, 'before the bound';
    like evts($s), qr/^evt late cancel\nevt late written=0\n/m, 'on_cancel set after the cancellation is still called';
}

{
    my $s = server();
    SKIP: {
        skip 'cannot shrink the pipe', 6 unless fcntl $s->out_fh, 1031, 4096;
        my $big = "\x{263a}" x 50_000;
        $s->send({ jsonrpc => '2.0', id => $_, method => 'tools/call', params => { name => 'echo', arguments => { text => $big } } })
            for 1 .. 3;
        $s->send({ jsonrpc => '2.0', id => 4, method => 'ping' });
        ok !$s->wait_stderr(qr/^evt echo written=1$/m, 1), 'no on_written while the line is stuck in the pipe';
        for my $id (1 .. 3) {
            my $r = $s->recv(10);
            is_deeply [$r->{id}, $r->{result}], [$id, text_result(qq({"echo":"$big"}))], "whole line $id, in order";
        }
        is $s->recv(10)->{id}, 4, 'then the ping';
        ok $s->wait_stderr(qr/^evt echo written=1\n(?:.*\n)*evt echo written=1\n(?:.*\n)*evt echo written=1$/m, 5),
            'on_written(1) once each line is through';
    }
    $s->close_in;
    is $s->wait(10), 0, 'exit 0';
}

{
    my $s = server();
    $s->close_out;
    $s->send({ jsonrpc => '2.0', id => 1, method => 'tools/call', params => { name => 'sleep', arguments => { secs => 30, tag => 'w1' } } });
    $s->send({ jsonrpc => '2.0', id => 2, method => 'tools/call', params => { name => 'echo', arguments => { text => 'x' } } });
    my $t0 = Time::HiRes::time();
    is $s->wait(10), 3, 'closed output: exit 3';
    cmp_ok elapsed($t0), '<', 4, 'promptly';
    my $err = $s->stderr;
    like $err, qr/^evt echo written=0$/m, 'on_written(0) for the failed write';
    like $err, qr/^evt w1 cancel$/m, 'the call in flight is cancelled';
    like $err, qr/^evt w1 written=0$/m, 'and gets on_written(0)';
    like $err, qr/^teai mcp: tools\/call echo id=2 cancelled$/m, 'logged cancelled';
}

{
    my $s = server();
    for my $case ([7, undef], ['a-string-id', undef], [8, modern()], ['i' x 3000, modern()]) {
        my ($id, $meta) = @$case;
        $s->send({ jsonrpc => '2.0', id => $id, method => 'tools/call',
            params => { name => 'envelope', arguments => {}, ($meta ? (_meta => $meta) : ()) } });
        my $line = $s->recv_line(10) // '';
        my $text = $JSON->decode($line)->{result}{content}[0]{text};
        my $env = Cpanel::JSON::XS->new->decode($text)->{envelope};
        is length($line) + 1, $env + length($JSON->encode([$text])) - 4,
            'envelope: the response line is the envelope plus the escaped text (' . length($id) . '-char id'
            . ($meta ? ', modern)' : ')');
    }
    for my $p ([{ name => 'n' x 60000, arguments => {} }, 'unknown tool'], [{ name => 'types', arguments => { ('z' x 60000) => 1 } }, 'property']) {
        $s->send({ jsonrpc => '2.0', id => 'big', method => 'tools/call', params => $p->[0] });
        my $line = $s->recv_line(10) // '';
        like $line, qr/-32602/, "a 60000-character $p->[1]: -32602";
        cmp_ok length $line, '<', 300, 'with the name cut';
    }
    $s->close_in;
    is $s->wait(10), 0, 'exit 0';
}

SKIP: {
    my $s = server();
    skip 'cannot shrink the pipe', 4 unless fcntl $s->out_fh, 1031, 4096;
    my $t0 = Time::HiRes::time();
    $s->send({ jsonrpc => '2.0', id => 1, method => 'tools/call', params => { name => 'held', arguments => { pad => 'x' x 20000 } } });
    ok IO::Select->new($s->out_fh)->can_read(10), 'the response is stuck in a full pipe';
    $s->close_in;
    ok $s->wait_stderr(qr/^evt held settled$/m, 10), 'a settle started by on_written(0) at the drain bound still runs';
    like evts($s), qr/^evt held written=0\nevt held settled\n/m, 'on_written(0), then settled';
    is $s->wait(10), 0, 'exit 0';
}

{
    my $s = server();
    my ($in, $out) = ($s->in_fh, $s->out_fh);
    my $n = 200_000;
    my $data = join '', map { qq({"jsonrpc":"2.0","id":$_,"method":"ping"}\n) } 1 .. $n;
    my $before = vm_hwm($s->pid);
    my ($off, $stuck) = (0);
    {
        local $SIG{PIPE} = 'IGNORE';
        while ($off < length $data) {
            my $w = syswrite $in, $data, 65536, $off;
            if ($w) { $off += $w; $stuck = undef; next }
            last if ($stuck //= Time::HiRes::time()) < Time::HiRes::time() - 1;
            Time::HiRes::sleep(0.02);
        }
    }
    cmp_ok $off, '<', length $data, 'a client that does not read: the server stops reading ('
        . int($off / 1024) . ' of ' . int(length($data) / 1024) . ' KiB taken)';
    my $after = vm_hwm($s->pid);
    SKIP: {
        skip 'no /proc VmHWM', 1 unless defined $before && defined $after;
        cmp_ok $after - $before, '<', 32 * 1024, 'memory stays bounded' or diag "VmHWM $before -> $after kB";
    }
    my ($got, $order, $buf) = (0, 0, '');
    my $t = Time::HiRes::time() + 60;
    local $SIG{PIPE} = 'IGNORE';
    while ($got < $n && Time::HiRes::time() < $t) {
        my $ws = IO::Select->new($off < length $data ? $in : ());
        my ($r, $w) = IO::Select->select(IO::Select->new($out), $ws, undef, 1);
        if ($w && @$w) {
            my $k = syswrite $in, $data, 65536, $off;
            $off += $k if $k;
        }
        next unless $r && @$r;
        my $k = sysread $out, $buf, 1 << 20, length $buf;
        last unless $k;
        while ($buf =~ /\G\{"id":(\d+),[^\n]*\n/gc) { $order++ if $1 != ++$got }
        substr $buf, 0, pos($buf) // 0, '';
    }
    is $got, $n, 'once it reads, every request is served';
    is $order, 0, 'in order';
    $s->close_in;
    is $s->wait(10), 0, 'exit 0';
}

{
    my $s = MCPClient->spawn(undef, sub {
        App::teai::MCP->new(tools => {}, fallback => {
            schema => { type => 'object' },
            call => sub ($args, $ctx) { $ctx->{done}->(undef, 'nothing here') },
        })->run;
    });
    is_deeply req($s, 'tools/list')->{result}, { tools => [] }, 'fallback: not listed';
    for my $name ('anything', 'x' x 100) {
        is_deeply tool($s, $name, {})->{result}, text_result('nothing here', isError => Cpanel::JSON::XS::true()),
            'fallback: answers a call naming any tool';
    }
    is tool($s, 'anything', [])->{error}{code}, -32602, 'fallback: its schema still applies';
    $s->close_in;
    is $s->wait(10), 0, 'fallback: exit 0';
    like $s->stderr, qr/^teai mcp: tools\/call anything id=\d+ error$/m, 'fallback: the call is logged';
}

{
    my $s = server();
    $s->close_out;
    $s->send_raw(qq({"jsonrpc":"2.0","id":1,"method":"ping"}));
    $s->close_in;
    is $s->wait(10), 3, 'a failed write while draining at EOF: exit 3';
    like $s->stderr, qr/^teai mcp: write failed: /m, 'logged';
}

{
    my $s = MCPClient->spawn(undef, sub {
        open my $dir, '<', '/' or die "open /: $!\n";
        App::teai::MCP->new(tools => \%TOOLS, in => $dir, out => \*STDOUT, log => \*STDERR)->run;
    });
    is $s->wait(10), 3, 'a stdin read error: exit 3';
    like $s->stderr, qr/^teai mcp: read failed: /m, 'logged';
}


done_testing;
