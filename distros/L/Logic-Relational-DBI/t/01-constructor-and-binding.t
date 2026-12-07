#!/usr/bin/env perl

use v5.38;
use Test2::V0 '!call';
use DBI;
use Logic::Relational::Syntax;
use Logic::Relational::Program;
use Logic::Relational::DBI;

logic BindTestKB {
    description 'Constructor and Binding Test KB';
    program_version '2.1.0';
};

sub _make_dbh () {
    my $dbh = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', { RaiseError => 1 });
    $dbh->do('CREATE TABLE staff (name TEXT, role TEXT, years_exp INTEGER)');
    $dbh->do("INSERT INTO staff VALUES ('Alice', 'doctor', 12), ('Bob', 'nurse', 5)");
    return $dbh;
}

subtest 'Construct from logic package name and bind tables' => sub {
    my $dbh = _make_dbh();
    my $db  = Logic::Relational::DBI->new(
        program => 'BindTestKB',
        dbh     => $dbh,
        tables  => [
            {
                predicate => 'role',
                table     => 'staff',
                columns   => ['name', 'role'],
                doc       => 'Staff role classification',
            },
        ],
    );

    isa_ok($db,          'Logic::Relational::DBI');
    isa_ok($db->program, 'Logic::Relational::Program');
    is($db->program->name, 'BindTestKB', 'Bound to BindTestKB program');
    is($db->read_only,     1,            'Default read_only is 1');
    is($db->verify_schema, 1,            'Default verify_schema is 1');
    is($db->null_policy,   'skip',       'Default null_policy is skip');
    is($db->max_rows,      10_000,       'Default max_rows is 10_000');
    is($db->on_max_rows,   'croak',      'Default on_max_rows is croak');
    ok(exists $db->bindings->{'role/2'}, 'role/2 recorded in bindings');

    my $meta = $db->program->predicate_metadata('role', 2);
    is($meta->{description}, 'Staff role classification', 'Metadata docstring registered');
    is(
        $meta->{args},
        [{ name => 'name' }, { name => 'role' }],
        'Args auto-derived from columns when omitted'
    );

    # Caller-provided dbh must stay active after $db is destroyed
    undef $db;
    ok($dbh->{Active}, 'Caller-provided dbh is not disconnected when adapter goes out of scope');
    $dbh->disconnect;
};

subtest 'Construct without program (auto-created Program) and via DSN' => sub {
    my $prog;
    {
        my $db = Logic::Relational::DBI->new(
            dsn         => 'dbi:SQLite:dbname=:memory:',
            name        => 'AutoProg',
            description => 'Auto-created DBI program',
            version     => '0.5.0',
        );
        $db->dbh->do('CREATE TABLE items (sku TEXT, qty INTEGER)');
        $db->dbh->do("INSERT INTO items VALUES ('A1', 7), ('B2', 3)");

        $db->bind_table(
            table   => 'items',
            columns => ['sku',                               'qty'],
            args    => [{ name => 'sku', type => 'string' }, { name => 'qty', type => 'integer' }],
        );

        $prog = $db->program;
        is($prog->name,        'AutoProg',                 'Auto-created program name set');
        is($prog->description, 'Auto-created DBI program', 'Auto-created program description set');
    }

    # Even after $db lexical goes out of scope, the owned handle stays alive via generator guard
    my $res = $prog->query_data(
        {
            goals  => [{ pred => 'items', args => ['$sku', '$qty'] }],
            select => ['$sku', '$qty'],
        }
    );
    ok($res->{ok}, 'DSN-backed program still queries cleanly after adapter lexical exits scope');
    is(
        [sort {$a->{sku} cmp $b->{sku}} @{ $res->{results} }],
        [{ sku => 'A1', qty => 7 }, { sku => 'B2', qty => 3 }],
        'Returned expected rows from DSN-backed database'
    );
};

subtest 'Conflict guard, replace => 1, and validation errors' => sub {
    my $dbh  = _make_dbh();
    my $prog = Logic::Relational::Program->new(name => 'ValidationKB');
    $prog->fact(existing => 'x');

    like(
        dies {Logic::Relational::DBI->new(program => $prog)},
        qr/Either\ 'dbh'\ or\ 'dsn'\ is\ required/x,
        'Missing dbh and dsn croaks'
    );
    like(
        dies {
            Logic::Relational::DBI->new(
                program => $prog,
                dbh     => $dbh,
                dsn     => 'dbi:SQLite:dbname=:memory:'
            )
        },
        qr/Specify\ either\ 'dbh'\ or\ 'dsn',\ not\ both/x,
        'Both dbh and dsn croaks'
    );
    like(
        dies {Logic::Relational::DBI->new(program => $prog, dbh => $dbh, read_only => 0)},
        qr/Write\ mode\ .*\ not\ yet\ supported/x,
        'read_only => 0 rejected in v0.01'
    );
    like(
        dies {Logic::Relational::DBI->new(program => $prog, dbh => $dbh, null_policy => 'bogus')},
        qr/Invalid\ null_policy/x,
        'Invalid null_policy rejected'
    );
    like(
        dies {Logic::Relational::DBI->new(program => $prog, dbh => $dbh, on_max_rows => 'panic')},
        qr/Invalid\ on_max_rows/x,
        'Invalid on_max_rows rejected'
    );

    my $db = Logic::Relational::DBI->new(program => $prog, dbh => $dbh);

    like(
        dies {$db->bind_table(table => 'staff', columns => ['name'], writable => 1)},
        qr/Writable\ table\ bindings\ .*\ not\ yet\ supported/x,
        'writable => 1 rejected in v0.01'
    );
    like(
        dies {$db->bind_table(predicate => 'existing', table => 'staff', columns => ['name'])},
        qr/already\ has\ clauses/x,
        'Refuses to shadow existing in-memory predicate without replace => 1'
    );
    ok(
        lives {
            $db->bind_table(
                predicate => 'existing',
                table     => 'staff',
                columns   => ['name'],
                replace   => 1,
            );
        },
        'replace => 1 allows overriding existing predicate'
    );
    like(
        dies {$db->bind_table(predicate => 'existing', table => 'staff', columns => ['name'])},
        qr/already\ bound/x,
        'Double-binding without replace => 1 croaks'
    );
    like(
        dies {$db->bind_table(table => 'main.staff', columns => ['name'])},
        qr/requires\ explicit\ 'predicate'/x,
        'Schema-qualified table requires explicit predicate name'
    );
    like(
        dies {
            $db->bind_table(
                predicate => 'bad_args',
                table     => 'staff',
                columns   => ['name'],
                args      => ['a', 'b']
            )
        },
        qr/Argument\ count\ mismatch/x,
        'Mismatched args and columns count croaks'
    );

    $dbh->disconnect;
};

done_testing;
