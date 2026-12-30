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

subtest
    'Actionable diagnostics for malformed op, bare underscore, unknown pred, and arity mismatch' =>
    sub {
    my $mcp = Logic::Relational::MCP->new(program => 'QueryToolKB');

    # IMP-01: 1-arg op reaches query handler with specific INVALID_SPEC instead of JSON-RPC -32602
    my $bad_op = _call_query(
        $mcp,
        {
            goals => [
                { pred => 'role', args => ['$who', '$title'] },
                { op   => '>=',   args => ['$title'] },
            ],
        }
    );
    ok(!exists $bad_op->{error},
        'Malformed op arity returns structured tool error, not opaque JSON-RPC -32602');
    ok($bad_op->{result}{isError}, 'Malformed op flagged as isError');
    is($bad_op->{result}{structuredContent}{error_code},
        'ARITY_MISMATCH', 'Returned ARITY_MISMATCH');
    like($bad_op->{result}{structuredContent}{error},
        qr/2/x, 'Error explains 2 arguments required');

    # IMP-02: Zero-match hint for literal "_" wildcard
    my $bare_us = _call_query(
        $mcp,
        {
            goals  => [{ pred => 'role', args => ['$who', '_'] }],
            select => ['$who'],
        }
    );
    ok(!$bare_us->{result}{isError}, 'Bare underscore query completes cleanly');
    is($bare_us->{result}{structuredContent}{count}, 0, 'Zero matches for literal "_"');
    like($bare_us->{result}{structuredContent}{hint},
        qr/\$_/x, 'Hint advises using $_ for anonymous wildcard');

    # IMP-04: UNKNOWN_PREDICATE includes available list & hint
    my $unk = _call_query(
        $mcp,
        {
            goals => [{ pred => 'nonexistent_pred', args => ['$x'] }],
        }
    );
    ok($unk->{result}{isError}, 'Unknown predicate flagged as isError');
    is($unk->{result}{structuredContent}{error_code},
        'UNKNOWN_PREDICATE', 'UNKNOWN_PREDICATE code');
    ok(
        ref($unk->{result}{structuredContent}{available}) eq 'ARRAY'
            && scalar(@{ $unk->{result}{structuredContent}{available} }) >= 4,
        'UNKNOWN_PREDICATE includes available predicates list'
    );
    like(
        $unk->{result}{structuredContent}{hint},
        qr/Available\ predicates:/x,
        'UNKNOWN_PREDICATE includes helpful hint'
    );

    # IMP-04: ARITY_MISMATCH includes expected signature & hint
    my $arity = _call_query(
        $mcp,
        {
            goals => [{ pred => 'role', args => ['$x'] }],
        }
    );
    ok($arity->{result}{isError}, 'Arity mismatch flagged as isError');
    is($arity->{result}{structuredContent}{error_code}, 'ARITY_MISMATCH', 'ARITY_MISMATCH code');
    like(
        $arity->{result}{structuredContent}{hint},
        qr/Expected\ signature:\ role\/2/x,
        'ARITY_MISMATCH includes expected signature hint'
    );

    # IMP-07: Zero-match hint when an argument is JSON null (undef)
    my $null_arg = _call_query(
        $mcp,
        {
            goals  => [{ pred => 'role', args => ['$who', undef] }],
            select => ['$who'],
        }
    );
    ok(!$null_arg->{result}{isError}, 'Null argument query completes cleanly');
    is($null_arg->{result}{structuredContent}{count}, 0, 'Zero matches for undef arg');
    like(
        $null_arg->{result}{structuredContent}{hint},
        qr/JSON\ null.*\$_/x,
        'Hint advises using $_ instead of JSON null'
    );

    # IMP-08: Built-in operator mistakenly passed in pred instead of op
    my $op_in_pred = _call_query(
        $mcp,
        {
            goals => [
                { pred => 'role', args => ['$who',   '$title'] },
                { pred => '=',    args => ['$title', 'doctor'] },
            ],
        }
    );
    ok($op_in_pred->{result}{isError}, 'Operator in pred flagged as isError');
    is($op_in_pred->{result}{structuredContent}{error_code},
        'UNKNOWN_PREDICATE', 'UNKNOWN_PREDICATE code for operator in pred');
    like(
        $op_in_pred->{result}{structuredContent}{hint},
        qr/Built-in\ operator\ '='\ must\ use\ \{"op":\ "="/x,
        'Hint advises using op instead of pred for built-in operator'
    );
    };

subtest 'Analytical group_by, aggregates, order_by, and offset over MCP' => sub {
    my $mcp = Logic::Relational::MCP->new(program => 'QueryToolKB');

    my $grp = _call_query(
        $mcp,
        {
            goals      => [{ pred => 'department', args => ['$who', '$dept'] }],
            group_by   => ['$dept'],
            aggregates => [{ fn  => 'count', var => '$who', as => 'staff_count' }],
            order_by   => [{ var => 'staff_count', dir => 'desc' }],
        }
    );
    ok(!$grp->{result}{isError}, 'Grouped count + order_by succeeded over MCP');
    is(
        $grp->{result}{structuredContent}{results},
        [{ dept => 'ICU', staff_count => 3 }, { dept => 'Pediatrics', staff_count => 1 },],
        'Returned department headcounts sorted descending'
    );

    my $paged = _call_query(
        $mcp,
        {
            goals    => [{ pred => 'department', args => ['$who', 'ICU'] }],
            select   => ['$who'],
            order_by => [{ var => '$who', dir => 'asc' }],
            offset   => 1,
            limit    => 2,
        }
    );
    ok(!$paged->{result}{isError}, 'Ordered offset pagination succeeded over MCP');
    is(
        $paged->{result}{structuredContent}{results},
        [{ who => 'Charlie' }, { who => 'Diana' }],
        'Offset 1 over sorted ICU staff skipped Alice and returned Charlie, Diana'
    );
};

done_testing;
