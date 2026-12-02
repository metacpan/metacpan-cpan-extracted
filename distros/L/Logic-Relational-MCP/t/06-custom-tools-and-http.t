#!/usr/bin/env perl

use v5.38;
use Carp       qw(croak);
use Config     qw(%Config);
use FindBin    qw($RealBin);
use IPC::Open2 qw(open2);
use JSON::PP   ();
use Mojolicious;
use Test2::V0 '!call';
use Test::Mojo;

use lib "$RealBin/../examples";
use HospitalKB;
use Logic::Relational::MCP;

subtest 'Custom domain tools coexist with built-in kb_describe and kb_query' => sub {
    my $mcp = Logic::Relational::MCP->new(program => 'HospitalKB');

    $mcp->server->tool(
        name         => 'kb_staff_count',
        description  => 'Returns total number of staff members in the roster.',
        input_schema => { type => 'object', properties => {} },
        code         => sub ($tool, $args) {
            my $res = $mcp->program->query_data(
                {
                    goals  => [{ pred => 'employee', args => ['$n'] }],
                    select => ['$n'],
                }
            );
            my $payload = { ok => 1, staff_count => $res->{count} };
            my $out     = $tool->text_result(JSON::PP->new->encode($payload), 0);
            $out->{structuredContent} = $payload;
            return $out;
        },
    );

    my $list = $mcp->handle(
        {
            jsonrpc => '2.0',
            id      => 1,
            method  => 'tools/list',
            params  => {},
        }
    );
    my @names = sort map {$_->{name}} @{ $list->{result}{tools} };
    is(
        \@names,
        ['kb_describe', 'kb_query', 'kb_staff_count'],
        'Custom tool appears alongside kb_describe and kb_query'
    );

    my $call = $mcp->handle(
        {
            jsonrpc => '2.0',
            id      => 2,
            method  => 'tools/call',
            params  => { name => 'kb_staff_count', arguments => {} },
        }
    );
    ok(!$call->{result}{isError}, 'Custom tool call succeeded');
    is($call->{result}{structuredContent}{staff_count}, 6, 'Custom tool counted 6 staff members');
};

subtest 'HTTP transport mounted in Mojolicious via to_action' => sub {
    my $mcp = Logic::Relational::MCP->new(program => 'HospitalKB');
    my $app = Mojolicious->new;
    $app->log->level('fatal');
    $app->routes->any('/mcp' => $mcp->to_action);

    my $t = Test::Mojo->new($app);

    $t->post_ok(
        '/mcp' => { Accept => 'application/json' } => json => {
            jsonrpc => '2.0',
            id      => 1,
            method  => 'initialize',
            params  => {
                protocolVersion => '2024-11-05',
                capabilities    => {},
                clientInfo      => { name => 'http-test', version => '0.1' },
            },
        }
    )->status_is(200)->json_is('/result/serverInfo/name' => 'HospitalKB');

    my $session_id = $t->tx->res->headers->header('Mcp-Session-Id');
    my %hdrs       = (Accept => 'application/json');
    $hdrs{'Mcp-Session-Id'} = $session_id if defined $session_id;

    $t->post_ok(
        '/mcp' => \%hdrs => json => {
            jsonrpc => '2.0',
            id      => 2,
            method  => 'tools/call',
            params  => {
                name      => 'kb_query',
                arguments => {
                    goals => [
                        { pred => 'department', args => ['$who', 'ICU'] },
                        { pred => 'role',       args => ['$who', 'nurse'] },
                    ],
                    select => ['$who'],
                },
            },
        }
        )
        ->status_is(200)
        ->json_is('/result/structuredContent/ok'      => 1)
        ->json_is('/result/structuredContent/count'   => 1)
        ->json_is('/result/structuredContent/results' => [{ who => 'Charlie' }]);
};

subtest 'CLI launcher bin/logic-relational-mcp over stdio' => sub {
    my $perl = $Config{perlpath} || $^X;
    my $bin  = "$RealBin/../bin/logic-relational-mcp";
    my $lib  = "$RealBin/../lib";
    my $ex   = "$RealBin/../examples";

    open my $help_fh, '-|', $perl, "-I$lib", $bin, '--help'
        or croak "Failed to run CLI --help: $!";
    my $help_out = do {local $/ = undef; <$help_fh>};
    close $help_fh;
    is($?, 0, 'CLI --help exited 0');
    like($help_out, qr/Usage:\s+logic-relational-mcp/x, 'CLI --help prints usage');

    my ($child_out, $child_in);
    my $pid =
        open2($child_out, $child_in, $perl, "-I$lib", $bin, '-I', $ex, '--module', 'HospitalKB');

    my $json = JSON::PP->new->utf8;

    my $init_req = $json->encode(
        {
            jsonrpc => '2.0',
            id      => 10,
            method  => 'initialize',
            params  => {
                protocolVersion => '2024-11-05',
                capabilities    => {},
                clientInfo      => { name => 'cli-stdio-test', version => '0.1' },
            },
        }
    );
    print {$child_in} "$init_req\n";
    $child_in->flush;

    my $init_line = <$child_out>;
    my $init_res  = $json->decode($init_line);
    is($init_res->{id},                       10,           'Stdio initialize id matches');
    is($init_res->{result}{serverInfo}{name}, 'HospitalKB', 'Stdio server loaded HospitalKB');

    my $query_req = $json->encode(
        {
            jsonrpc => '2.0',
            id      => 11,
            method  => 'tools/call',
            params  => {
                name      => 'kb_query',
                arguments => {
                    goals => [
                        { pred => 'role', args => ['$doc', 'doctor'] },
                        { not  => { pred => 'on_leave', args => ['$doc'] } },
                    ],
                    select => ['$doc'],
                },
            },
        }
    );
    print {$child_in} "$query_req\n";
    $child_in->flush;

    my $query_line = <$child_out>;
    my $query_res  = $json->decode($query_line);
    is($query_res->{id}, 11, 'Stdio query id matches');
    is(
        $query_res->{result}{structuredContent}{results},
        [{ doc => 'Alice' }, { doc => 'Fiona' }],
        'Stdio CLI returned active doctors (Alice, Fiona)'
    );

    close $child_in;
    close $child_out;
    waitpid $pid, 0;
};

done_testing;
