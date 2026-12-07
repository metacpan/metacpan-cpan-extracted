#!/usr/bin/env perl

use v5.38;
use feature 'try';
use Test2::V0 '!call';
no warnings 'experimental::try';
use DBI;
use FindBin qw($RealBin);
use lib ("$RealBin/../examples");
use HospitalDBKB;

my $dbh = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', { RaiseError => 1 });
$dbh->do(<<'SQL');
CREATE TABLE staff (
    name        TEXT PRIMARY KEY,
    role        TEXT NOT NULL,
    dept        TEXT NOT NULL,
    years_exp   INTEGER NOT NULL,
    on_leave    INTEGER NOT NULL DEFAULT 0,
    salary_band TEXT NOT NULL
)
SQL

$dbh->do(<<'SQL');
INSERT INTO staff (name, role, dept, years_exp, on_leave, salary_band) VALUES
    ('Alice',   'doctor',  'ICU',        12, 0, 'G8'),
    ('Bob',     'doctor',  'Pediatrics',  5, 1, 'G6'),
    ('Charlie', 'nurse',   'ICU',         8, 0, 'G7'),
    ('Diana',   'nurse',   'Emergency',  15, 1, 'G8'),
    ('Edward',  'surgeon', 'Surgery',    10, 0, 'G9'),
    ('Fiona',   'doctor',  'ICU',        11, 0, 'G8')
SQL

my $db = HospitalDBKB->bind_database(dbh => $dbh, replace => 1);

subtest 'JSON-Datalog query_data with op goals on DB-backed HospitalDBKB' => sub {
    my $res = $db->program->query_data(
        {
            goals => [
                { pred => 'experience', args => ['$name',  '$years'] },
                { op   => '>=',         args => ['$years', 11] },
                { not  => { pred => 'on_leave', args => ['$name'] } },
            ],
            select => ['$name', '$years'],
        }
    );

    ok($res->{ok}, 'Combined DB predicate, op >=, and negation succeeded');
    is(
        [sort {$a->{name} cmp $b->{name}} @{ $res->{results} }],
        [{ name => 'Alice', years => 12 }, { name => 'Fiona', years => 11 },],
        'Returned active staff with >= 11 years experience (Diana excluded on leave)'
    );

    my $search = $db->program->query_data(
        {
            goals => [
                { pred => 'department', args => ['$name', '$dept'] },
                { op   => 'contains',   args => ['$dept', 'surg'] },
            ],
            select => ['$name', '$dept'],
        }
    );
    ok($search->{ok}, 'contains op goal succeeded on DB-backed predicate');
    is($search->{results}, [{ name => 'Edward', dept => 'Surgery' }], 'Matched Surgery');
};

subtest 'End-to-end Logic::Relational::MCP integration (if installed)' => sub {
    my $has_mcp = 0;
    try {
        require Logic::Relational::MCP;
        $has_mcp = 1;
    } catch ($e) {
        $has_mcp = 0;
    }

    if (!$has_mcp) {
        skip_all('Logic::Relational::MCP not installed');
    }

    my $mcp = Logic::Relational::MCP->new(program => $db->program);

    my $desc_res = $mcp->handle(
        {
            jsonrpc => '2.0',
            id      => 1,
            method  => 'tools/call',
            params  => { name => 'kb_describe', arguments => {} },
        }
    );
    my @exposed = sort map {$_->{name}} @{ $desc_res->{result}{structuredContent}{predicates} };
    is(
        \@exposed,
        ['colleague', 'department', 'employee', 'experience', 'on_leave', 'role'],
        'MCP kb_describe exposes DB-backed predicates + rules and hides private salary_band'
    );

    my $query_res = $mcp->handle(
        {
            jsonrpc => '2.0',
            id      => 2,
            method  => 'tools/call',
            params  => {
                name      => 'kb_query',
                arguments => {
                    goals => [
                        { pred => 'colleague',  args => ['Alice',  '$peer'] },
                        { pred => 'experience', args => ['$peer',  '$years'] },
                        { op   => '>=',         args => ['$years', 10] },
                    ],
                    select => ['$peer', '$years'],
                },
            },
        }
    );
    ok(!$query_res->{result}{isError}, 'MCP kb_query succeeded');
    is(
        $query_res->{result}{structuredContent}{results},
        [{ peer => 'Fiona', years => 11 }],
        'MCP kb_query returned Alice colleague with >= 10 years experience (Fiona)'
    );

    my $priv_res = $mcp->handle(
        {
            jsonrpc => '2.0',
            id      => 3,
            method  => 'tools/call',
            params  => {
                name      => 'kb_query',
                arguments => {
                    goals => [{ pred => 'salary_band', args => ['$who', '$band'] }],
                },
            },
        }
    );
    ok($priv_res->{result}{isError}, 'MCP blocks query against private DB-backed salary_band');
    is($priv_res->{result}{structuredContent}{error_code},
        'UNKNOWN_PREDICATE', 'Private DB predicate reports UNKNOWN_PREDICATE');
};

$dbh->disconnect;
done_testing;
