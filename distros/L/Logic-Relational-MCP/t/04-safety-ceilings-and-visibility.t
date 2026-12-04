#!/usr/bin/env perl

use v5.38;
use Test2::V0 '!call';
use Logic::Relational::Syntax;
use Logic::Relational::MCP;

logic GuardrailKB {
    predicate private_note => (
        doc     => 'Internal private predicate',
        args    => ['note'],
        private => 1,
    );

    facts {
        item('i1');
        item('i2');
        item('i3');
        item('i4');
        item('i5');

        secret_token('tok_abc');
        private_note('internal_only');
    }

    generator nats(1), sub ($n) {
        my $curr = 0;
        return sub {
            return [$curr++];
        };
    };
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

subtest 'Server max_limit clamps client-supplied limit' => sub {
    my $mcp = Logic::Relational::MCP->new(
        program       => 'GuardrailKB',
        default_limit => 2,
        max_limit     => 3,
    );

    my $res = _call_query(
        $mcp,
        {
            goals  => [{ pred => 'item', args => ['$x'] }],
            select => ['$x'],
            limit  => 9999,
        }
    );

    ok(!$res->{result}{isError}, 'Query succeeded');
    my $data = $res->{result}{structuredContent};
    is($data->{count},     3,                'Client limit 9999 clamped to server max_limit 3');
    is($data->{truncated}, JSON::PP::true(), 'truncated is true');
};

subtest 'Server max_steps cannot be bypassed by client passing max_steps => 0' => sub {
    my $mcp = Logic::Relational::MCP->new(
        program   => 'GuardrailKB',
        max_limit => 1000,
        max_steps => 15,
    );

    my $res = _call_query(
        $mcp,
        {
            goals     => [{ pred => 'nats', args => ['$n'] }],
            select    => ['$n'],
            limit     => 500,
            max_steps => 0,
        }
    );

    ok($res->{result}{isError}, 'Runaway generator halted by server max_steps ceiling');
    is($res->{result}{structuredContent}{error_code},
        'MAX_STEPS_EXCEEDED',
        'Returned MAX_STEPS_EXCEEDED despite client requesting max_steps => 0');
};

subtest 'hide and expose block direct and negated queries against hidden predicates' => sub {
    my $mcp_hide = Logic::Relational::MCP->new(
        program => 'GuardrailKB',
        hide    => ['secret_token'],
    );

    my $r_direct = _call_query(
        $mcp_hide,
        {
            goals  => [{ pred => 'secret_token', args => ['$t'] }],
            select => ['$t'],
        }
    );
    ok($r_direct->{result}{isError}, 'Direct query against hidden predicate rejected');
    is($r_direct->{result}{structuredContent}{error_code},
        'UNKNOWN_PREDICATE', 'Hidden predicate reports UNKNOWN_PREDICATE');

    my $r_neg = _call_query(
        $mcp_hide,
        {
            goals => [
                { pred => 'item', args => ['$x'] },
                { not  => { pred => 'secret_token', args => ['$x'] } },
            ],
            select => ['$x'],
        }
    );
    ok($r_neg->{result}{isError}, 'Negated query against hidden predicate rejected');
    is($r_neg->{result}{structuredContent}{error_code},
        'UNKNOWN_PREDICATE', 'Hidden predicate inside not{} also rejected');

    my $mcp_expose = Logic::Relational::MCP->new(
        program => 'GuardrailKB',
        expose  => ['item/1'],
    );
    my $r_ok = _call_query(
        $mcp_expose,
        {
            goals  => [{ pred => 'item', args => ['$x'] }],
            select => ['$x'],
            limit  => 2,
        }
    );
    ok(!$r_ok->{result}{isError}, 'Exposed predicate item/1 allowed');

    my $r_blocked = _call_query(
        $mcp_expose,
        {
            goals  => [{ pred => 'nats', args => ['$n'] }],
            select => ['$n'],
        }
    );
    ok($r_blocked->{result}{isError}, 'Unexposed predicate nats/1 rejected');
    is($r_blocked->{result}{structuredContent}{error_code},
        'UNKNOWN_PREDICATE', 'UNKNOWN_PREDICATE');

    my $r_wrong_arity = _call_query(
        $mcp_expose,
        {
            goals  => [{ pred => 'item', args => ['$x', '$y'] }],
            select => ['$x'],
        }
    );
    ok($r_wrong_arity->{result}{isError}, 'Exposed predicate with wrong arity rejected');
    is($r_wrong_arity->{result}{structuredContent}{error_code},
        'ARITY_MISMATCH',
        'Exposed predicate with wrong arity returns ARITY_MISMATCH (not UNKNOWN_PREDICATE)');
    like(
        $r_wrong_arity->{result}{structuredContent}{error},
        qr/expects\s+arity\s+1,\s+got\s+2/x,
        'Error specifies expected and actual arity'
    );
};

subtest 'Predicates marked private => 1 are automatically hidden and blocked' => sub {
    my $mcp  = Logic::Relational::MCP->new(program => 'GuardrailKB');
    my $desc = $mcp->filtered_describe;
    my %seen = map {$_->{name} => 1} @{ $desc->{predicates} };
    ok(!$seen{private_note}, 'private_note omitted from filtered_describe automatically');

    my $r_priv = _call_query(
        $mcp,
        {
            goals  => [{ pred => 'private_note', args => ['$x'] }],
            select => ['$x'],
        }
    );
    ok($r_priv->{result}{isError}, 'Query against private => 1 predicate rejected');
    is($r_priv->{result}{structuredContent}{error_code},
        'UNKNOWN_PREDICATE', 'Private predicate returns UNKNOWN_PREDICATE');
};

done_testing;
