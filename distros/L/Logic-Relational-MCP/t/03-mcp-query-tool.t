#!/usr/bin/env perl

use v5.38;
use Test2::V0 '!call';
use Logic::Relational::Syntax;
use Logic::Relational::MCP;

logic QueryToolKB {
    description 'Hospital Query Test KB';

    facts {
        employee('Alice');
        employee('Bob');
        employee('Charlie');
        employee('Diana');

        role('Alice',   'doctor');
        role('Bob',     'doctor');
        role('Charlie', 'nurse');
        role('Diana',   'doctor');

        department('Alice',   'ICU');
        department('Bob',     'Pediatrics');
        department('Charlie', 'ICU');
        department('Diana',   'ICU');

        on_leave('Bob');
    }
}

sub _call_query ($mcp, $args) {
    return $mcp->handle(
        {
            jsonrpc => '2.0',
            id      => 1,
            method  => 'tools/call',
            params  => {
                name      => 'kb_query',
                arguments => $args,
            },
        }
    );
}

subtest 'Conjunctive query with join and projection' => sub {
    my $mcp = Logic::Relational::MCP->new(program => 'QueryToolKB');
    my $res = _call_query(
        $mcp,
        {
            goals => [
                { pred => 'department', args => ['$who', 'ICU'] },
                { pred => 'role',       args => ['$who', 'doctor'] },
            ],
            select => ['$who'],
        }
    );

    ok(!$res->{result}{isError}, 'Query succeeded without error');
    my $data = $res->{result}{structuredContent};
    is($data->{ok},      1,                                        'ok is 1');
    is($data->{matched}, 1,                                        'matched is 1');
    is($data->{count},   2,                                        'Found 2 ICU doctors');
    is($data->{results}, [{ who => 'Alice' }, { who => 'Diana' }], 'Correct projected rows');
};

subtest 'Negation-as-failure and automatic goal reordering' => sub {
    my $mcp = Logic::Relational::MCP->new(program => 'QueryToolKB');
    my $res = _call_query(
        $mcp,
        {
            goals => [
                { not  => { pred => 'on_leave', args => ['$doc'] } },
                { pred => 'role', args => ['$doc', 'doctor'] },
            ],
            select => ['$doc'],
        }
    );

    ok(!$res->{result}{isError}, 'Reordered negated query succeeded');
    my $data = $res->{result}{structuredContent};
    is($data->{count},   2,                                        'Bob excluded (on leave)');
    is($data->{results}, [{ doc => 'Alice' }, { doc => 'Diana' }], 'Alice and Diana active');
};

subtest 'Deduplication (distinct) and pagination (limit + truncated)' => sub {
    my $mcp = Logic::Relational::MCP->new(program => 'QueryToolKB');
    my $res = _call_query(
        $mcp,
        {
            goals    => [{ pred => 'department', args => ['$_', '$dept'] }],
            select   => ['$dept'],
            distinct => JSON::PP::true(),
            limit    => 1,
        }
    );

    ok(!$res->{result}{isError}, 'Limited query succeeded');
    my $data = $res->{result}{structuredContent};
    is($data->{count},     1,                'Limit enforced');
    is($data->{truncated}, JSON::PP::true(), 'truncated flag set');

    my $res_multi = _call_query(
        $mcp,
        {
            goals    => [{ pred => 'department', args => ['$_', '$dept'] }],
            select   => ['$dept'],
            distinct => JSON::PP::false(),
        }
    );
    ok(!$res_multi->{result}{isError}, 'Multiset query succeeded');
    is($res_multi->{result}{structuredContent}{count}, 4, 'distinct=false preserves duplicates');
};

subtest 'Validation and safety errors surface cleanly with isError' => sub {
    my $mcp = Logic::Relational::MCP->new(program => 'QueryToolKB');

    my $r_unsafe = _call_query(
        $mcp,
        {
            goals  => [{ not => { pred => 'on_leave', args => ['$ghost'] } }],
            select => ['$ghost'],
        }
    );
    ok($r_unsafe->{result}{isError}, 'Unsafe negation flagged as isError');
    is($r_unsafe->{result}{structuredContent}{error_code},
        'UNSAFE_NEGATION', 'UNSAFE_NEGATION code');

    my $r_arity = _call_query(
        $mcp,
        {
            goals => [{ pred => 'role', args => ['Alice'] }],
        }
    );
    ok($r_arity->{result}{isError}, 'Arity mismatch flagged as isError');
    is($r_arity->{result}{structuredContent}{error_code}, 'ARITY_MISMATCH', 'ARITY_MISMATCH code');
};

subtest 'Diagnostic hint when zero matches occur with double-quoted literal arguments' => sub {
    my $mcp = Logic::Relational::MCP->new(program => 'QueryToolKB');

    my $r_quoted = _call_query(
        $mcp,
        {
            goals  => [{ pred => 'role', args => ['$who', '"doctor"'] }],
            select => ['$who'],
        }
    );
    ok(!$r_quoted->{result}{isError}, 'Query completes cleanly');
    is($r_quoted->{result}{structuredContent}{matched}, 0, 'Zero matches for quoted literal');
    like(
        $r_quoted->{result}{structuredContent}{hint},
        qr/literal\s+surrounding\s+quote\s+characters.*"doctor"/x,
        'Hint explains how to pass plain JSON string without inner quotes'
    );

    my $r_normal = _call_query(
        $mcp,
        {
            goals  => [{ pred => 'role', args => ['$who', 'nonexistent'] }],
            select => ['$who'],
        }
    );
    ok(
        !exists $r_normal->{result}{structuredContent}{hint},
        'No spurious hint when unquoted literal simply has no matches'
    );
};

subtest 'Built-in comparison and string-matching op goals over MCP' => sub {
    my $mcp = Logic::Relational::MCP->new(program => 'QueryToolKB');

    my $r_neq = _call_query(
        $mcp,
        {
            goals => [
                { pred => 'department', args => ['$a', 'ICU'] },
                { pred => 'department', args => ['$b', 'ICU'] },
                { op   => '<',          args => ['$a', '$b'] },
            ],
            select => ['$a', '$b'],
        }
    );
    ok(!$r_neq->{result}{isError}, 'Self-join with < op succeeded over MCP');
    is(
        $r_neq->{result}{structuredContent}{results},
        [
            { a => 'Alice',   b => 'Charlie' },
            { a => 'Alice',   b => 'Diana' },
            { a => 'Charlie', b => 'Diana' },
        ],
        'Returned canonical ICU colleague pairs'
    );

    my $r_contains = _call_query(
        $mcp,
        {
            goals => [
                { pred => 'department', args => ['$who',  '$dept'] },
                { op   => 'contains',   args => ['$dept', 'ped'] },
            ],
            select => ['$who'],
        }
    );
    ok(!$r_contains->{result}{isError}, 'contains op succeeded over MCP');
    is(
        $r_contains->{result}{structuredContent}{results},
        [{ who => 'Bob' }],
        'Matched Pediatrics case-insensitively'
    );

    my $r_ilike = _call_query(
        $mcp,
        {
            goals => [
                { pred => 'role',  args => ['$who',   '$title'] },
                { op   => 'ilike', args => ['$title', 'doc%'] },
            ],
            select => ['$who'],
        }
    );
    ok(!$r_ilike->{result}{isError}, 'ilike op succeeded over MCP');
    is($r_ilike->{result}{structuredContent}{count}, 3, 'Matched 3 doctors via ilike');
};

done_testing;
