#!/usr/bin/env perl

use v5.38;
use Test2::V0 '!call';
use JSON::PP ();
use Logic::Relational::Syntax;
use Logic::Relational::MCP;

logic ResourcePromptKB {
    description 'Clinical Roster Resource Test KB';
    program_version '1.5.0';

    predicate clinician => (
        doc  => 'Registered clinician and specialty',
        args => ['name', 'specialty'],
    );

    facts {
        clinician('Dr. Alice', 'Cardiology');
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

subtest 'resources/list and resources/read for schema and auto-generated guide' => sub {
    my $mcp = Logic::Relational::MCP->new(
        program   => 'ResourcePromptKB',
        prefix    => 'clin_',
        max_limit => 75,
    );

    my $list = _rpc($mcp, 'resources/list');
    my @uris = sort map {$_->{uri}} @{ $list->{result}{resources} };
    is(
        \@uris,
        ['logic://resourcepromptkb/guide', 'logic://resourcepromptkb/schema'],
        'Schema and guide resources registered'
    );

    my $schema_res = _rpc($mcp, 'resources/read', { uri => 'logic://resourcepromptkb/schema' });
    my $schema_txt = $schema_res->{result}{contents}[0]{text};
    my $decoded    = JSON::PP->new->utf8->decode($schema_txt);
    is($decoded->{name},                'ResourcePromptKB', 'Schema resource JSON has KB name');
    is($decoded->{predicates}[0]{name}, 'clinician', 'Schema resource lists clinician predicate');

    my $guide_res = _rpc($mcp, 'resources/read', { uri => 'logic://resourcepromptkb/guide' });
    my $guide_txt = $guide_res->{result}{contents}[0]{text};
    like($guide_txt, qr/Query\s+Guide:\s+ResourcePromptKB/x, 'Guide header includes KB name');
    like($guide_txt, qr/clin_describe/x,                     'Guide references custom tool prefix');
    like($guide_txt, qr/"pred"\s*:\s*"clinician"/x,
        'Guide synthesizes example from real predicate');
    like($guide_txt, qr/"\$name"/x, 'Guide uses real argument names');
    like($guide_txt, qr/75/x,       'Guide reflects server max_limit');
};

subtest 'prompts/list and prompts/get for consult_knowledge_base' => sub {
    my $mcp = Logic::Relational::MCP->new(
        program => 'ResourcePromptKB',
        prefix  => 'clin_',
    );

    my $list  = _rpc($mcp, 'prompts/list');
    my @names = map {$_->{name}} @{ $list->{result}{prompts} };
    is(\@names, ['consult_knowledge_base'], 'consult_knowledge_base prompt registered');

    my $got = _rpc(
        $mcp,
        'prompts/get',
        {
            name      => 'consult_knowledge_base',
            arguments => { question => 'Who specializes in Cardiology?' },
        }
    );

    my $msg = $got->{result}{messages}[0]{content}{text};
    like($msg, qr/Who\s+specializes\s+in\s+Cardiology\?/x, 'Prompt embeds user question');
    like($msg, qr/clin_describe/x, 'Prompt references prefixed describe tool');
    like($msg, qr/clin_query/x,    'Prompt references prefixed query tool');
};

done_testing;
