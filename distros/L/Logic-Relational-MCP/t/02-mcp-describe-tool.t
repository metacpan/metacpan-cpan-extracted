#!/usr/bin/env perl

use v5.38;
use Test2::V0 '!call';
use JSON::PP ();
use Logic::Relational::Syntax;
use Logic::Relational::MCP;

logic DescribeKB {
    description 'Hospital Describe Test KB';
    program_version '1.2.0';

    predicate employee => (
        doc  => 'Active staff member',
        args => ['name'],
    );

    predicate role => (
        doc  => 'Clinical role title',
        args => ['name', 'title'],
    );

    predicate internal_aux => (
        doc  => 'Internal helper',
        args => ['x'],
    );

    facts {
        employee('Alice');
        role('Alice', 'doctor');
        internal_aux('secret');
    }
}

sub _rpc ($mcp, $method, $params = {}, $id = 1) {
    return $mcp->handle(
        {
            jsonrpc => '2.0',
            id      => $id,
            method  => $method,
            params  => $params,
        }
    );
}

subtest 'tools/list exposes describe and query tools with prefix' => sub {
    my $mcp = Logic::Relational::MCP->new(
        program => 'DescribeKB',
        prefix  => 'hosp_',
    );

    my $res   = _rpc($mcp, 'tools/list');
    my @names = sort map {$_->{name}} @{ $res->{result}{tools} };
    is(\@names, ['hosp_describe', 'hosp_query'], 'Expected prefixed tools registered');
};

subtest 'kb_describe returns full filtered schema' => sub {
    my $mcp = Logic::Relational::MCP->new(
        program => 'DescribeKB',
        hide    => ['internal_aux'],
    );

    my $res = _rpc($mcp, 'tools/call', { name => 'kb_describe', arguments => {} });
    ok(!$res->{result}{isError}, 'kb_describe succeeded');

    my $structured = $res->{result}{structuredContent};
    is($structured->{name},    'DescribeKB', 'Schema name matches');
    is($structured->{version}, '1.2.0',      'Schema version matches');
    ok($structured->{capabilities}{read_only}, 'read_only capability true');

    my @preds = sort map {$_->{name}} @{ $structured->{predicates} };
    is(\@preds, ['employee', 'role'], 'Hidden predicate excluded from schema');

    my $decoded_text = JSON::PP->new->utf8->decode($res->{result}{content}[0]{text});
    is($decoded_text->{name}, 'DescribeKB',
        'Text content is valid JSON matching structuredContent');
};

subtest 'kb_describe inspects a single predicate by name or name/arity' => sub {
    my $mcp = Logic::Relational::MCP->new(
        program => 'DescribeKB',
        hide    => ['internal_aux'],
    );

    my $r1 =
        _rpc($mcp, 'tools/call', { name => 'kb_describe', arguments => { predicate => 'role' } });
    ok(!$r1->{result}{isError}, 'Single predicate lookup by bare name succeeded');
    is($r1->{result}{structuredContent}{predicate}{name},  'role', 'Matched role');
    is($r1->{result}{structuredContent}{predicate}{arity}, 2,      'Arity is 2');
    is(
        $r1->{result}{structuredContent}{predicate}{description},
        'Clinical role title',
        'Docstring preserved'
    );

    my $r2 =
        _rpc($mcp, 'tools/call', { name => 'kb_describe', arguments => { predicate => 'role/2' } });
    ok(!$r2->{result}{isError}, 'Single predicate lookup by name/arity succeeded');
    is($r2->{result}{structuredContent}{predicate}{name}, 'role', 'Matched role/2');

    my $r_hidden = _rpc($mcp, 'tools/call',
        { name => 'kb_describe', arguments => { predicate => 'internal_aux' } });
    ok($r_hidden->{result}{isError}, 'Hidden predicate lookup returns isError');
    is($r_hidden->{result}{structuredContent}{error_code},
        'UNKNOWN_PREDICATE', 'UNKNOWN_PREDICATE code');
    is(
        [sort @{ $r_hidden->{result}{structuredContent}{available} }],
        ['employee/1', 'role/2'],
        'Available list excludes hidden predicates'
    );
};

done_testing;
