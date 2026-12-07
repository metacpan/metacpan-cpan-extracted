#!/usr/bin/env perl

use v5.38;
use Test2::V0 '!call';
use DBI;
use Logic::Relational::Syntax;
use Logic::Relational::DBI;

logic JoinTestKB {
    description 'Join, Self-Join, Recursion & Hybrid Test KB';

    # Hybrid KB: static in-memory priority ranks alongside SQLite operational tables
    facts {
        role_rank('surgeon', 1);
        role_rank('doctor',  2);
        role_rank('nurse',   3);
    }

    #<<<
    rule colleague($a, $b) {
        fresh my $dept;
        department($a, $dept);
        department($b, $dept);
        $a !:= $b;
    }
    #>>>

    rule reachable($x, $y) {
        edge($x, $y);
    }

    rule reachable($x, $y) {
        fresh my $mid;
        edge($x, $mid);
        reachable($mid, $y);
    }
};

my $dbh = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', { RaiseError => 1 });
$dbh->do('CREATE TABLE staff (name TEXT, role TEXT, dept TEXT, on_leave INTEGER)');
$dbh->do(<<'SQL');
INSERT INTO staff (name, role, dept, on_leave) VALUES
    ('Alice',   'doctor',  'ICU',        0),
    ('Bob',     'doctor',  'Pediatrics', 1),
    ('Charlie', 'nurse',   'ICU',        0),
    ('Diana',   'nurse',   'Emergency',  1),
    ('Edward',  'surgeon', 'Surgery',    0),
    ('Fiona',   'doctor',  'ICU',        0)
SQL

$dbh->do('CREATE TABLE edges (src TEXT, dst TEXT)');
$dbh->do(<<'SQL');
INSERT INTO edges (src, dst) VALUES
    ('A', 'B'),
    ('B', 'C'),
    ('C', 'A'),
    ('B', 'B')
SQL

my $db = Logic::Relational::DBI->new(
    program => 'JoinTestKB',
    dbh     => $dbh,
);

$db->bind_tables(
    {
        predicate => 'role',
        table     => 'staff',
        columns   => ['name', 'role'],
    },
    {
        predicate => 'department',
        table     => 'staff',
        columns   => ['name', 'dept'],
    },
    {
        predicate => 'on_leave',
        table     => 'staff',
        columns   => ['name'],
        where     => { on_leave => 1 },
    },
    {
        predicate => 'edge',
        table     => ['main', 'edges'],
        columns   => ['src',  'dst'],
    },
);

$db->program->table('reachable', 2);

subtest 'Bound-argument pushdown and multi-predicate join with negation' => sub {
    my $res = $db->program->query_data(
        {
            goals => [
                { pred => 'role', args => ['$doc', 'doctor'] },
                { not  => { pred => 'on_leave', args => ['$doc'] } },
            ],
            select => ['$doc'],
        }
    );

    ok($res->{ok}, 'Active doctor query succeeded');
    is(
        [sort map {$_->{doc}} @{ $res->{results} }],
        ['Alice', 'Fiona'],
        'Returned active doctors (Bob excluded via on_leave)'
    );
};

subtest 'Self-join via derived rule colleague/2' => sub {
    my $res = $db->program->query_data(
        {
            goals  => [{ pred => 'colleague', args => ['Alice', '$peer'] }],
            select => ['$peer'],
        }
    );

    ok($res->{ok}, 'Self-join rule query succeeded');
    is(
        [sort map {$_->{peer}} @{ $res->{results} }],
        ['Charlie', 'Fiona'],
        'Found Alice ICU colleagues without active-cursor conflicts'
    );
};

subtest 'Repeated variable pushdown (self-loop edge($x, $x))' => sub {
    my $res = $db->program->query_data(
        {
            goals  => [{ pred => 'edge', args => ['$node', '$node'] }],
            select => ['$node'],
        }
    );

    ok($res->{ok}, 'Repeated variable query succeeded');
    is($res->{results}, [{ node => 'B' }], 'Matched only self-loop node B');
};

subtest 'Cyclic recursive rule with tabling over DB-backed edges' => sub {
    my $res = $db->program->query_data(
        {
            goals  => [{ pred => 'reachable', args => ['A', '$target'] }],
            select => ['$target'],
        }
    );

    ok($res->{ok}, 'Cyclic tabled recursive query terminated cleanly');
    is(
        [sort map {$_->{target}} @{ $res->{results} }],
        ['A', 'B', 'C'],
        'Computed full transitive closure over cyclic DB graph'
    );
};

subtest 'Hybrid join between DB-backed predicate and in-memory facts' => sub {
    my $res = $db->program->query_data(
        {
            goals => [
                { pred => 'role',      args => ['$who', '$r'] },
                { pred => 'role_rank', args => ['$r',   1] },
            ],
            select => ['$who'],
        }
    );

    ok($res->{ok}, 'Hybrid DB + in-memory join succeeded');
    is($res->{results}, [{ who => 'Edward' }], 'Found rank-1 surgeon Edward');
};

$dbh->disconnect;
done_testing;
