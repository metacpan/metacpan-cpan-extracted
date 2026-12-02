#!/usr/bin/env perl

use v5.38;
use feature 'try';
no warnings 'experimental::try';

use Test2::V0 '!call';
use JSON::PP ();
use Logic::Relational::Syntax;
use Logic::Relational::MCP;

logic TestHospitalKB {
    description 'Hospital Staffing Test KB';
    program_version '2.3.0';

    predicate employee => (
        doc  => 'Staff member',
        args => ['name'],
    );

    predicate role => (
        doc  => 'Staff clinical role',
        args => ['name', 'title'],
    );

    predicate internal_helper => (
        doc  => 'Private helper rule',
        args => ['name'],
    );

    facts {
        employee('Alice');
        employee('Bob');
        role('Alice', 'doctor');
        role('Bob',   'nurse');
    }

    rule internal_helper($x) {
        employee($x);
    }
}

subtest 'Construct from logic package name and inherit metadata' => sub {
    my $mcp = Logic::Relational::MCP->new(program => 'TestHospitalKB');

    isa_ok($mcp,          ['Logic::Relational::MCP']);
    isa_ok($mcp->program, ['Logic::Relational::Program']);
    isa_ok($mcp->server,  ['MCP::Server']);

    is($mcp->name,           'TestHospitalKB', 'Inherits program name');
    is($mcp->version,        '2.3.0',          'Inherits program_version');
    is($mcp->prefix,         'kb_',            'Default prefix is kb_');
    is($mcp->read_only,      1,                'Default read_only is 1');
    is($mcp->include_stdlib, 0,                'Default include_stdlib is 0');
    is($mcp->default_limit,  50,               'Default limit is 50');
    is($mcp->max_limit,      200,              'Default max_limit is 200');
    is($mcp->max_steps,      50_000,           'Default max_steps is 50000');
    is($mcp->max_timeout_ms, 5_000,            'Default max_timeout_ms is 5000');
    like(
        $mcp->server->instructions,
        qr/Hospital\s+Staffing\s+Test\s+KB/x,
        'Server instructions include KB description'
    );
};

subtest 'Construct from Logic::Relational::Program instance with overrides' => sub {
    my $mcp = Logic::Relational::MCP->new(
        program        => TestHospitalKB->program,
        name           => 'CustomMCP',
        version        => '9.9.9',
        prefix         => 'hosp_',
        default_limit  => 500,
        max_limit      => 100,
        max_steps      => 10_000,
        max_timeout_ms => 1_500,
        instructions   => 'Custom instructions only.',
    );

    is($mcp->name,                 'CustomMCP', 'Custom name applied');
    is($mcp->version,              '9.9.9',     'Custom version applied');
    is($mcp->prefix,               'hosp_',     'Custom prefix applied');
    is($mcp->default_limit,        100,         'default_limit clamped to max_limit');
    is($mcp->max_limit,            100,         'Custom max_limit applied');
    is($mcp->max_steps,            10_000,      'Custom max_steps applied');
    is($mcp->max_timeout_ms,       1_500,       'Custom max_timeout_ms applied');
    is($mcp->server->instructions, 'Custom instructions only.', 'Custom instructions applied');
};

subtest 'Validation errors on bad constructor arguments' => sub {
    like(
        dies {Logic::Relational::MCP->new()},
        qr/program\s+parameter\s+is\s+required/x,
        'Missing program croaks'
    );

    like(
        dies {Logic::Relational::MCP->new(program => {})},
        qr/Logic::Relational::Program/x,
        'Non-object ref program croaks'
    );

    like(
        dies {Logic::Relational::MCP->new(program => 'TestHospitalKB', read_only => 0)},
        qr/Mutations\s+are\s+not\s+yet\s+supported/x,
        'read_only => 0 rejected in v0.10'
    );

    like(
        dies {Logic::Relational::MCP->new(program => 'TestHospitalKB', expose => 'role')},
        qr/expose\s+parameter\s+must\s+be\s+an\s+arrayref/x,
        'Non-arrayref expose rejected'
    );

    like(
        dies {Logic::Relational::MCP->new(program => 'TestHospitalKB', max_steps => 0)},
        qr/max_steps\s+must\s+be\s+a\s+positive\s+integer/x,
        'max_steps => 0 rejected'
    );

    like(dies {Logic::Relational::MCP->serve('TestHospitalKB', transport => 'grpc')},
        qr/Unsupported\s+transport/x, 'Unsupported transport rejected');
};

subtest 'filtered_describe and predicate visibility (include_stdlib, expose, hide)' => sub {
    my $mcp_default = Logic::Relational::MCP->new(program => 'TestHospitalKB');
    my $desc        = $mcp_default->filtered_describe;

    is($desc->{name},                    'TestHospitalKB',  'Describe name matches');
    is($desc->{version},                 '2.3.0',           'Describe version matches');
    is($desc->{capabilities}{read_only}, JSON::PP::true(),  'capabilities.read_only is true');
    is($desc->{capabilities}{mutations}, JSON::PP::false(), 'capabilities.mutations is false');
    is($desc->{capabilities}{temporal},  JSON::PP::false(), 'capabilities.temporal is false');

    my @names = sort map {$_->{name}} @{ $desc->{predicates} };
    is(\@names, ['employee', 'internal_helper', 'role'], 'Stdlib excluded by default');

    my $mcp_hidden = Logic::Relational::MCP->new(
        program => 'TestHospitalKB',
        hide    => ['internal_helper'],
    );
    my @after_hide = sort map {$_->{name}} @{ $mcp_hidden->filtered_describe->{predicates} };
    is(\@after_hide, ['employee', 'role'], 'hide filters out internal_helper');
    ok(!$mcp_hidden->is_predicate_visible('internal_helper', 1), 'hidden predicate not visible');
    ok($mcp_hidden->is_predicate_visible('role',             2), 'other predicates remain visible');

    my $mcp_exposed = Logic::Relational::MCP->new(
        program => 'TestHospitalKB',
        expose  => ['role/2'],
    );
    my @after_expose = sort map {$_->{name}} @{ $mcp_exposed->filtered_describe->{predicates} };
    is(\@after_expose, ['role'], 'expose allowlist supports name/arity');
    ok($mcp_exposed->is_predicate_visible('role',      2), 'role/2 visible');
    ok(!$mcp_exposed->is_predicate_visible('role',     3), 'role/3 not visible');
    ok(!$mcp_exposed->is_predicate_visible('employee', 1), 'employee/1 not visible');

    my $mcp_stdlib = Logic::Relational::MCP->new(
        program        => 'TestHospitalKB',
        include_stdlib => 1,
    );
    my %stdlib_names = map {$_->{name} => 1} @{ $mcp_stdlib->filtered_describe->{predicates} };
    ok($stdlib_names{append}, 'append/3 included when include_stdlib => 1');
};

subtest 'In-process MCP JSON-RPC initialize handshake via handle()' => sub {
    my $mcp = Logic::Relational::MCP->new(program => 'TestHospitalKB');
    my $res = $mcp->handle(
        {
            jsonrpc => '2.0',
            id      => 1,
            method  => 'initialize',
            params  => {
                protocolVersion => '2024-11-05',
                capabilities    => {},
                clientInfo      => { name => 'test-client', version => '0.1' },
            },
        }
    );

    ok(defined $res, 'handle() returned a response');
    is($res->{id},                          1,                'JSON-RPC id preserved');
    is($res->{result}{serverInfo}{name},    'TestHospitalKB', 'serverInfo.name matches');
    is($res->{result}{serverInfo}{version}, '2.3.0',          'serverInfo.version matches');
};

done_testing;
