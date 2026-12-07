#!/usr/bin/env perl

use v5.38;
use Test2::V0 '!call';
use DBI;
use JSON::PP               qw(encode_json);
use Logic::Relational::DSL qw(call variable);
use Logic::Relational::DBI;

my $dbh = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', { RaiseError => 1 });
$dbh->do(<<'SQL');
CREATE TABLE records (
    tenant   TEXT,
    name     TEXT,
    dept     TEXT,
    score    INTEGER,
    rating   REAL,
    deleted  TEXT
)
SQL

$dbh->do(<<'SQL');
INSERT INTO records (tenant, name, dept, score, rating, deleted) VALUES
    ('t1', 'Alice',   'ICU',       10, 4.5, NULL),
    ('t1', 'Alice',   'ICU',       10, 4.5, NULL),
    ('t1', 'Bob',     'Surgery',    5, 3.2, NULL),
    ('t1', 'Charlie', NULL,         8, 4.0, NULL),
    ('t1', 'Deleted', 'ICU',        9, 4.1, '2026-01-01'),
    ('t2', 'Eve',     'ICU',       12, 4.9, NULL)
SQL

my $db = Logic::Relational::DBI->new(dbh => $dbh);

$db->bind_tables(
    {
        predicate => 't1_dept',
        table     => 'records',
        columns   => ['name', 'dept'],
        where     => { tenant => 't1', deleted => undef },
        distinct  => 1,
    },
    {
        predicate => 'selected_depts',
        table     => 'records',
        columns   => ['name', 'dept'],
        where     => { dept => ['ICU', 'Surgery'], deleted => undef },
        distinct  => 1,
    },
    {
        predicate => 'empty_in',
        table     => 'records',
        columns   => ['name'],
        where     => { dept => [] },
    },
    {
        predicate => 'high_score',
        table     => 'records',
        columns   => ['name', 'score', 'rating'],
        where     => { tenant => 't1', deleted => undef },
        where_sql => ['score >= ?', 8],
        distinct  => 1,
        args      => [
            { name => 'name',   type => 'string' },
            { name => 'score',  type => 'integer' },
            { name => 'rating', type => 'number' },
        ],
    },
    {
        predicate   => 'raw_dept',
        table       => 'records',
        columns     => ['name', 'dept'],
        where       => { tenant => 't1', deleted => undef },
        distinct    => 1,
        null_policy => 'allow',
    },
);

subtest 'Fixed where (scalar + undef IS NULL), distinct => 1, and null_policy => skip' => sub {
    my $res = $db->program->query_data(
        {
            goals  => [{ pred => 't1_dept', args => ['$name', '$dept'] }],
            select => ['$name', '$dept'],
        }
    );

    ok($res->{ok}, 't1_dept query succeeded');
    is(
        [sort {$a->{name} cmp $b->{name}} @{ $res->{results} }],
        [{ name => 'Alice', dept => 'ICU' }, { name => 'Bob', dept => 'Surgery' },],
        'Filtered tenant=t1, deleted IS NULL, skipped NULL dept (Charlie), and deduplicated Alice'
    );
};

subtest 'Fixed where arrayref IN (...) and empty arrayref' => sub {
    my $res = $db->program->query_data(
        {
            goals  => [{ pred => 'selected_depts', args => ['$name', '$dept'] }],
            select => ['$name'],
        }
    );
    is(
        [sort map {$_->{name}} @{ $res->{results} }],
        ['Alice', 'Bob', 'Eve'],
        'IN filter matched ICU and Surgery across non-deleted records'
    );

    my $empty = $db->program->query_data(
        {
            goals  => [{ pred => 'empty_in', args => ['$name'] }],
            select => ['$name'],
        }
    );
    ok($empty->{ok}, 'Empty IN arrayref executes safely without SQL syntax error');
    is($empty->{count}, 0, 'Empty IN arrayref yields 0 rows');
};

subtest 'where_sql escape hatch and declared numeric type coercion in JSON' => sub {
    my $res = $db->program->query_data(
        {
            goals  => [{ pred => 'high_score', args => ['$name', '$score', '$rating'] }],
            select => ['$name', '$score', '$rating'],
        }
    );

    ok($res->{ok}, 'high_score query succeeded');
    is(
        [sort {$a->{name} cmp $b->{name}} @{ $res->{results} }],
        [
            { name => 'Alice',   score => 10, rating => 4.5 },
            { name => 'Charlie', score => 8,  rating => 4 },
        ],
        'where_sql filtered score >= 8'
    );

    my $json = encode_json($res->{results});
    like($json, qr/"score":10/x,    'Integer column serialized as native JSON number');
    like($json, qr/"rating":4\.5/x, 'Number column serialized as native JSON float');
};

subtest 'null_policy => allow permits SQL NULL rows' => sub {
    my $d = variable('dept');
    my $q = $db->program->query(call('raw_dept', 'Charlie', $d));
    my $s = $q->next;
    ok(defined $s, 'Found Charlie row when null_policy => allow');
    is($s->value($d), undef, 'NULL dept returned as undef');
};

subtest 'Compound term argument returns empty iterator cleanly without DB error' => sub {
    my $q = $db->program->query(call('t1_dept', ['not', 'scalar'], variable('dept')));
    is($q->next, undef, 'Non-scalar argument cleanly yields no solutions');
};

subtest 'Instance-wide distinct => 1 default with per-table override' => sub {
    my $db_dist = Logic::Relational::DBI->new(dbh => $dbh, distinct => 1);
    is($db_dist->distinct, 1, 'Instance distinct default is 1');

    $db_dist->bind_table(
        predicate => 'uniq_names',
        table     => 'records',
        columns   => ['name'],
        where     => { tenant => 't1', deleted => undef },
    );
    $db_dist->bind_table(
        predicate => 'dup_names',
        table     => 'records',
        columns   => ['name'],
        where     => { tenant => 't1', deleted => undef },
        distinct  => 0,
    );

    my $u = $db_dist->program->query_data(
        {
            goals    => [{ pred => 'uniq_names', args => ['$n'] }],
            select   => ['$n'],
            distinct => 0,
        }
    );
    is($u->{count}, 3, 'Inherited distinct => 1 deduplicates Alice in SQL');

    my $d = $db_dist->program->query_data(
        {
            goals    => [{ pred => 'dup_names', args => ['$n'] }],
            select   => ['$n'],
            distinct => 0,
        }
    );
    is($d->{count}, 4, 'Per-table distinct => 0 preserves duplicate Alice row');
};

$dbh->disconnect;
done_testing;
