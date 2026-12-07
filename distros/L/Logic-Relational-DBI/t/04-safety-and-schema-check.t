#!/usr/bin/env perl

use v5.38;
use Test2::V0 '!call';
use DBI;
use Logic::Relational::DSL qw(call variable);
use Logic::Relational::DBI;

subtest 'Startup verify_schema catches missing table, column, and where column' => sub {
    my $dbh =
        DBI->connect('dbi:SQLite:dbname=:memory:', '', '', { RaiseError => 1, PrintError => 0 });
    $dbh->do('CREATE TABLE metrics (host TEXT, val INTEGER)');

    my $db = Logic::Relational::DBI->new(dbh => $dbh);

    like(
        dies {$db->bind_table(table => 'no_such_table', columns => ['host'])},
        qr/Schema\ verification\ failed/x,
        'Missing table fails fast on bind'
    );
    like(
        dies {
            $db->bind_table(
                predicate => 'm_bad_col',
                table     => 'metrics',
                columns   => ['nonexistent']
            )
        },
        qr/Schema\ verification\ failed/x,
        'Missing projected column fails fast on bind'
    );
    like(
        dies {
            $db->bind_table(
                predicate => 'm_bad_where',
                table     => 'metrics',
                columns   => ['host'],
                where     => { missing_filter_col => 1 },
            );
        },
        qr/Schema\ verification\ failed/x,
        'Missing where column fails fast on bind'
    );

    ok(
        lives {
            $db->bind_table(
                predicate     => 'deferred_tbl',
                table         => 'created_later',
                columns       => ['x'],
                verify_schema => 0,
            );
        },
        'verify_schema => 0 defers schema validation'
    );

    like(
        dies {$db->verify_all},
        qr/Schema\ verification\ failed/x,
        'verify_all catches missing table when checked explicitly'
    );

    $dbh->do('CREATE TABLE created_later (x TEXT)');
    ok($db->verify_all, 'verify_all succeeds once table exists');
    $dbh->disconnect;
};

subtest 'ground_required enforced both in JSON-Datalog planner and Perl query API' => sub {
    my $dbh =
        DBI->connect('dbi:SQLite:dbname=:memory:', '', '', { RaiseError => 1, PrintError => 0 });
    $dbh->do('CREATE TABLE audit_log (user TEXT, action TEXT)');
    $dbh->do("INSERT INTO audit_log VALUES ('Alice', 'login'), ('Bob', 'logout')");

    my $db = Logic::Relational::DBI->new(dbh => $dbh);
    $db->bind_table(
        table           => 'audit_log',
        columns         => ['user', 'action'],
        ground_required => [0],
    );

    my $err_res = $db->program->query_data(
        {
            goals => [{ pred => 'audit_log', args => ['$u', '$a'] }],
        }
    );
    is($err_res->{ok},         0, 'JSON-Datalog rejects unbound required argument');
    is($err_res->{error_code}, 'UNBOUND_REQUIRED_ARG', 'Returned UNBOUND_REQUIRED_ARG');

    like(
        dies {
            my $q = $db->program->query(call('audit_log', variable('u'), variable('a')));
            $q->next;
        },
        qr/requires\ ground\ argument\ 0\ \('user'\)/x,
        'Direct Perl query also enforces ground_required at runtime'
    );

    my $ok_res = $db->program->query_data(
        {
            goals  => [{ pred => 'audit_log', args => ['Alice', '$a'] }],
            select => ['$a'],
        }
    );
    ok($ok_res->{ok}, 'Bound ground_required argument succeeds');
    is($ok_res->{results}, [{ a => 'login' }], 'Returned Alice action');

    $dbh->disconnect;
};

subtest 'max_rows safety cap with croak vs truncate' => sub {
    my $dbh =
        DBI->connect('dbi:SQLite:dbname=:memory:', '', '', { RaiseError => 1, PrintError => 0 });
    $dbh->do('CREATE TABLE nums (n INTEGER)');
    for my $i (1 .. 10) {
        $dbh->do('INSERT INTO nums VALUES (?)', undef, $i);
    }

    my $db_croak = Logic::Relational::DBI->new(
        dbh         => $dbh,
        max_rows    => 5,
        on_max_rows => 'croak',
    );
    $db_croak->bind_table(table => 'nums', columns => ['n']);

    like(
        dies {
            my $q = $db_croak->program->query(call('nums', variable('n')));
            $q->next;
        },
        qr/exceeded\ max_rows\ limit\ \(5\)/x,
        'on_max_rows => croak aborts when result exceeds cap'
    );

    my $db_trunc = Logic::Relational::DBI->new(
        dbh         => $dbh,
        max_rows    => 5,
        on_max_rows => 'truncate',
    );
    $db_trunc->bind_table(table => 'nums', columns => ['n']);

    my $res = $db_trunc->program->query_data(
        {
            goals  => [{ pred => 'nums', args => ['$n'] }],
            select => ['$n'],
        }
    );
    ok($res->{ok}, 'on_max_rows => truncate succeeds cleanly');
    is($res->{count}, 5, 'Returned exactly 5 truncated rows');

    $dbh->disconnect;
};

subtest 'private => 1 metadata and RaiseError => 0 caller dbh' => sub {
    my $dbh =
        DBI->connect('dbi:SQLite:dbname=:memory:', '', '', { RaiseError => 0, PrintError => 0 });
    $dbh->do('CREATE TABLE secrets (k TEXT, v TEXT)');
    $dbh->do("INSERT INTO secrets VALUES ('api', 'xyz')");

    my $db = Logic::Relational::DBI->new(dbh => $dbh);
    $db->bind_table(
        table   => 'secrets',
        columns => ['k', 'v'],
        private => 1,
    );

    my $desc = $db->program->describe(include_stdlib => 0);
    my @pub  = map {$_->{name}} @{ $desc->{predicates} };
    is(\@pub, [], 'private => 1 DB-backed predicate omitted from default describe()');

    # Even with RaiseError => 0, missing table still croaks cleanly
    like(
        dies {$db->bind_table(table => 'missing_tbl', columns => ['a'])},
        qr/Schema\ verification\ failed/x,
        'Schema verification still croaks cleanly when caller dbh has RaiseError => 0'
    );

    $dbh->disconnect;
};

done_testing;
