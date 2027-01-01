# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Dialect::Generic;
use DBIx::QuickORM::Test qw/do_for_all_dbs on_execute/;

# These tests run the Generic dialect on databases that have a dialect of their own, so the two dialects can be compared.

my $GENERIC = 'DBIx::QuickORM::Dialect::Generic';

my %AUTO_PK = (
    PostgreSQL => 'SERIAL PRIMARY KEY',
    MySQL      => 'INTEGER AUTO_INCREMENT PRIMARY KEY',
    MariaDB    => 'INTEGER AUTO_INCREMENT PRIMARY KEY',
    SQLite     => 'INTEGER PRIMARY KEY',
);

sub build_schema {
    my ($dbh, $family) = @_;
    # MySQL's TIMESTAMP is an instant in the session's zone, which Generic does not know.
    my $timestamp = $family =~ m/^M/ ? 'DATETIME' : 'TIMESTAMP';
    $dbh->do("CREATE TABLE users (id $AUTO_PK{$family}, name VARCHAR(40) NOT NULL, email VARCHAR(100) UNIQUE, score DECIMAL(8,2) DEFAULT 3, seen $timestamp)");
    $dbh->do("CREATE TABLE posts (id $AUTO_PK{$family}, user_id INTEGER NOT NULL, title VARCHAR(40) NOT NULL, FOREIGN KEY (user_id) REFERENCES users (id))");
    $dbh->do('CREATE TABLE codes (code VARCHAR(10) PRIMARY KEY, label VARCHAR(40))');
    $dbh->do('CREATE TABLE pairs (a INTEGER NOT NULL, b INTEGER NOT NULL, note VARCHAR(40), PRIMARY KEY (a, b))');
    $dbh->do('CREATE TABLE notes (id INTEGER PRIMARY KEY, a INTEGER, b INTEGER, body VARCHAR(40), FOREIGN KEY (a, b) REFERENCES pairs (a, b))');
    my ($mixed, $order, $user) = map { $dbh->quote_identifier($_) } qw/Mixed order userName/;
    $dbh->do("CREATE TABLE $mixed (id INTEGER PRIMARY KEY, $order INTEGER UNIQUE, $user VARCHAR(40))");
    $dbh->do('CREATE VIEW names AS SELECT id, name FROM users');
}

# The parts of a scan that both dialects should agree on. Column type names are not compared, since DBI may
# report another name for the same type.
sub shape {
    my ($tables) = @_;
    my %out;
    for my $name (keys %$tables) {
        my $t = $tables->{$name};
        $out{$name} = {
            fields => {map { my $f = $t->{fields}->{$_}; ($_ => {affinity => $f->{affinity}, time => $f->{time}}) } keys %{$t->{fields}}},
            pk     => $t->{pk},
            fk     => $t->{fk},
            view   => $t->{view},
            unique => $t->{unique},
        };
    }
    return \%out;
}

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};
    skip_all "DuckDB has a dialect of its own, and its driver has faults that Generic does not work around" if $family eq 'DuckDB';

    subtest other_databases => sub {
        skip_all 'DBD::MariaDB lists the other databases of the server' unless $family eq 'MariaDB' || $family eq 'MySQL';
        my $dbh = $db->connect;
        $dbh->do('CREATE DATABASE qorm_other');
        $dbh->do('CREATE TABLE qorm_other.things (id INTEGER PRIMARY KEY)');
        my $empty;
        like(
            warnings {
                $empty = DBIx::QuickORM->new(connect => sub { $db->connect }, dialect => $GENERIC);
                $empty->connection
            },
            [qr/lists no tables in the default schema, but it lists some in: qorm_other\./],
            "Connecting to an empty database warns once when another database has tables"
        );
        ok(!$empty->connection->db_map->table_ref('things'), "whose tables it does not use");
        $dbh->do('DROP DATABASE qorm_other');
        DBIx::QuickORM::Connection->_forget_scans;    # the empty scan is cached
    };

    build_schema($db->connect, $family);

    my $orm = sub {
        my (%opts) = @_;
        return DBIx::QuickORM->new(
            connect   => sub { $db->connect },
            dialect   => $GENERIC->new(%opts),
            read_back => 'full',
        );
    };

    subtest scan => sub {
        my $native  = DBIx::QuickORM::Dialect->for_dbh(my $dbh = $db->connect);
        my $generic = DBIx::QuickORM::Dialect->for_dbh($dbh, $GENERIC);
        isa_ok($generic, [$GENERIC], "the given class");
        is(shape($generic->scan($dbh)), shape($native->scan($dbh)), "The scan matches the scan of the database's own dialect");
        # DBD::SQLite reports a double quote. The SQLite dialect uses a backtick.
        my $quote = $family eq 'SQLite' ? '"' : $native->quote_char;
        is($generic->quote_char, $quote, "The quote character comes from the driver");
        ok($generic->server_version, "The server version comes from the driver");
        isnt($generic->scan_cache_key($dbh, 'x'), $native->scan_cache_key($dbh, 'x'), "The two dialects do not share cached scans") if defined $generic->scan_cache_key($dbh, 'x');
    };

    subtest without_options => sub {
        my $orm = $orm->();

        my $ann = $orm->insert(users => {name => 'Ann', email => 'ann@example.com'});
        ok($ann->field('id'), "The new row has its key");
        is($ann->field('score') + 0,                              3,     "and the default filled by the database");
        is($orm->find(users => $ann->field('id'))->field('name'), 'Ann', "It is found by its key");

        $ann->update({name => 'Anne'});
        is($orm->connection->dbh->selectrow_array('SELECT name FROM users WHERE email = ?', undef, 'ann@example.com'), 'Anne', "update() wrote the row");

        my $code = $orm->insert(codes => {code => 'x', label => 'X'});
        is($code->field('code'), 'x', "A text key keeps the value it was given");

        my $mixed = $orm->insert(Mixed => {id => 1, order => 5, userName => 'ann'});
        is([$mixed->field('order'), $mixed->field('userName')], [5, 'ann'], "Names that need quoting work");

        $orm->insert_many(pairs => [map { {a => 1, b => $_, note => "n$_"} } 1 .. 3]);
        is($orm->handle('pairs')->count, 3, "insert_many() wrote every row");

        my @sql;
        {
            my $watch = on_execute { push @sql => $_[0] };
            is($orm->handle('pairs')->order_by('b')->one->field('b'),                         1,     "one() works with no limit option");
            is($orm->handle('pairs')->where({b => 2})->only->field('note'),                   'n2',  "and so does only()");
            is($orm->find_or_insert(pairs => {a => 1, b => 2, note => 'new'})->field('note'), 'n2',  "find_or_insert() finds a row");
            is($orm->find_or_insert(pairs => {a => 2, b => 1, note => 'new'})->field('note'), 'new', "and inserts one");
            $orm->find(pairs => {a => 2, b => 1})->delete;
            like(dies { $orm->find_or_insert(pairs => {a => 1}, by => ['a']) }, qr/found more than one row in 'pairs'/, "and croaks when it finds several");
        }
        unlike($_, qr/LIMIT|FETCH/, "The query has no limit") for @sql;
        like(dies { $orm->handle('pairs')->limit(2)->all }, qr/^The Generic dialect does not know how to limit rows\. Pass limit => 'limit' or limit => 'fetch' to \Q$GENERIC\E->new\(\)/, "limit() croaks");

        is($orm->upsert(codes => {code => 'x', label => 'Y'})->field('label'), 'Y', "upsert() updates");
        is($orm->upsert(codes => {code => 'z', label => 'Z'})->field('label'), 'Z', "and inserts");

        $orm->txn(sub { $orm->insert(codes => {code => 'kept', label => 'K'}) });
        ok($orm->find(codes => 'kept'), "txn() commits");
        like(
            dies {
                $orm->txn(sub { $orm->insert(codes => {code => 'gone', label => 'G'}); die "undo\n" })
            },
            qr/^undo/,
            "txn() throws the error from its block"
        );
        ok(!$orm->find(codes => 'gone'), "and the write was rolled back");
        like(
            dies {
                $orm->txn(sub {
                    $orm->txn(sub { 1 });
                })
            },
            qr/The Generic dialect has no savepoints, so transactions cannot be nested/,
            "A nested txn() croaks"
        );

        ok($orm->find(codes  => 'x')->delete, "delete() works");
        ok(!$orm->find(codes => 'x'),         "and the row is gone");

        my $post = $orm->insert(posts => {user_id => $ann->field('id'), title => 'Hi'});
        is($post->follow_fk('users')->one->field('name'), 'Anne', "A foreign key is followed");
    };

    subtest insert_many => sub {
        my $orm    = $orm->(savepoints => 1);
        my $dbh    = $orm->connection->dbh;
        my $labels = sub { [map { $_->field('label') } $orm->handle('codes')->where({code => {-like => $_[0]}})->order_by('code')->all] };

        my @prepared;
        {
            local $dbh->{Callbacks} = {prepare => sub { push @prepared => $_[1]; return }};
            is($orm->insert_many(codes => [map { {code => "many$_", label => "L$_"} } 1 .. 5], count => 1), 5, "insert_many() counts its rows");
        }
        is(scalar(grep { m/^INSERT/ } @prepared), 1,                      "which share one prepared statement");
        is($labels->('many%'),                    [map { "L$_" } 1 .. 5], "and each row has its own values");

        # The third row repeats a key. The transaction around a failed one goes on.
        my @rows = map { {code => $_, label => 'new'} } qw/new1 new2 many3 new4/;
        for my $savepoint (1, 0) {
            my %opts = (count => 1, savepoint => $savepoint);
            my $error;
            $orm->txn(sub {
                $orm->insert(codes => {code => "around$savepoint.1", label => 'before'});
                $error = dies {
                    $orm->txn(sub { $orm->insert_many(codes => \@rows, %opts) })
                };
                $orm->insert(codes => {code => "around$savepoint.2", label => 'after'});
            });
            isa_ok($error, ['DBIx::QuickORM::Exception::DB'], "savepoint => $savepoint: the error of a repeated key");
            like($error->errstr, qr/unique|duplicate/i, "names its cause");
            is($labels->("around$savepoint%"), ['before', 'after'], "and the rows around the failed call are stored");
        }
        like(
            dies {
                $orm->txn(sub {
                    eval { $orm->insert_many(codes => \@rows, count => 1, savepoint => 0) };
                })
            },
            qr/^The transaction .* was rolled back instead of committed, since a statement in it failed\.\s+The failure: .*(?:unique|duplicate)/is,
            "A transaction that goes on without a savepoint says why it failed"
        );
        is($labels->('new%'), [], "No row of a failed call is stored");
    };

    subtest datetime => sub {
        my $class = $family =~ m/^M/ ? 'DateTime::Format::MySQL' : 'DateTime::Format::Pg';
        my $orm   = $orm->(datetime => $class);
        require DateTime;
        my $when = DateTime->new(year => 2026, month => 5, day => 4, hour => 3);
        my $bob  = $orm->insert(users => {name => 'Bob', email => 'bob@example.com', seen => $when});
        like($orm->connection->dbh->selectrow_array("SELECT seen FROM users WHERE name = 'Bob'"), qr/^2026-05-04 03:00:00/, "A date is written");
        is($bob->field('seen')->datetime->iso8601, '2026-05-04T03:00:00', "and read");

        my $plain = DBIx::QuickORM->new(connect => sub { $db->connect }, dialect => $GENERIC->new, read_back => 'full');
        like(dies { $plain->find(users => $bob->field('id'))->field('seen')->datetime }, qr/^The Generic dialect does not know how the database writes dates\. Pass datetime => /, "Reading a date croaks without the option");
    };

    subtest options => sub {
        my $returns = $family !~ m/^M/;
        my $orm     = $orm->(limit => 'limit', savepoints => 1, returning => $returns);
        is([map { $_->field('b') } $orm->handle('pairs')->order_by('b')->limit(1)->offset(1)->all], [2], "limit => 'limit' pages");

        if ($family eq 'PostgreSQL') {
            my $fetch = DBIx::QuickORM->new(connect => sub { $db->connect }, dialect => $GENERIC->new(limit => 'fetch'));
            is([map { $_->field('b') } $fetch->handle('pairs')->order_by('b')->limit(1)->offset(1)->all], [2], "limit => 'fetch' pages");
        }

        $orm->txn(sub {
            $orm->insert(codes => {code => 'outer', label => 'O'});
            eval {
                $orm->txn(sub { $orm->insert(codes => {code => 'inner', label => 'I'}); die "undo\n" });
            };
        });
        ok($orm->find(codes => 'outer') && !$orm->find(codes => 'inner'), "The nested transaction rolls back, and the outer one commits");

        return unless $returns;
        my @sql;
        my $watch = on_execute { push @sql => $_[0] };
        my $cat   = $orm->insert(users => {name => 'Cat', email => 'cat@example.com'});
        ok($cat->field('id'), "The key comes from RETURNING");
        is(scalar(@sql), 1, "in one statement");
        like($sql[0], qr/ RETURNING /, "that has RETURNING");
        @sql = ();
        $cat->update({name => 'Cath'});
        is(scalar(@sql), 1, "update() sends one statement");
    };
};

done_testing;
