# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs/;
use DBIx::QuickORM::Value qw/binary/;

# insert_many() and upsert_many() keep the statement handle of each number of rows for the next call with as many.

do_for_all_dbs {
    my ($db, $set) = @_;

    my $text = $set->{family} =~ m/^(?:MySQL|MariaDB)\z/ ? 'LONGTEXT' : 'TEXT';
    $db->connect->do("CREATE TABLE people (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20), note $text)");
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $dbh = $orm->connection->dbh;

    my $id   = 0;
    my $rows = sub {
        my ($count, %with) = @_;
        return [map { $id++; {id => $id, name => "p$id", note => 'short', %with} } 1 .. $count];
    };

    # Runs the code and returns how many INSERT statements were prepared.
    my $prepared = sub {
        my ($code) = @_;
        my $count = 0;
        local $dbh->{Callbacks} = {prepare => sub { $count++ if $_[1] =~ m/^INSERT/; return }};
        $code->();
        return $count;
    };
    my $names = sub {
        my (@ids) = @_;
        return [map { $_->{name} } $orm->handle('people')->where({id => \@ids})->order_by('id')->bare->all];
    };

    subtest insert_many => sub {
        my $first = $id + 1;
        is($prepared->(sub { $orm->insert_many(people => $rows->(2)); 1 }), 1, "the first call prepares the statement");
        is($prepared->(sub { $orm->insert_many(people => $rows->(2)); 1 }), 0, "the next one with as many rows runs it again");
        is($prepared->(sub { $orm->insert_many(people => $rows->(3)); 1 }), 1, "another number of rows needs a statement of its own");
        is($prepared->(sub { $orm->insert_many(people => $rows->(2)); 1 }), 0, "the first statement is still kept");
        is($names->($first .. $id), [map { "p$_" } $first .. $id], "every row was stored");

        for my $call (1, 2) {
            my $given = $rows->(2);
            my $got   = $orm->insert_many(people => $given);
            is([map { $_->field('name') } @$got], [map { $_->{name} } @$given], "call $call returns its own rows");
        }
    };

    subtest upsert_many => sub {
        my $two = $rows->(2);
        is($prepared->(sub { $orm->upsert_many(people => $two); 1 }), 1, "the first call prepares the statement");
        $_->{name} = "new $_->{id}" for @$two;
        is($prepared->(sub { $orm->upsert_many(people => $two); 1 }), 0,                              "the next one with as many rows runs it again");
        is($names->(map { $_->{id} } @$two),                          [map { "new $_->{id}" } @$two], "the second call changed the rows");
    };

    subtest 'a failed statement' => sub {
        my $good = $rows->(4);
        $orm->insert_many(people => $good);
        like(dies { $orm->insert_many(people => $good); 1 }, qr/duplicate|unique/i, "a duplicate key dies");
        my $next = $rows->(4);
        is($prepared->(sub { $orm->insert_many(people => $next); 1 }), 1,                           "its handle is not used again");
        is($names->(map { $_->{id} } @$next),                          [map { $_->{name} } @$next], "the next call works");
    };

    subtest 'returned rows that cannot be read' => sub {
        skip_all "SQLite only" unless $set->{family} eq 'SQLite';
        $dbh->do(q{CREATE TABLE odd (id INTEGER PRIMARY KEY, note TEXT DEFAULT (CAST(x'61ff62' AS TEXT)))});
        my $reader = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
        my $other  = $db->connect;
        $other->sqlite_busy_timeout(100);
        for my $method (qw/insert_many upsert_many/) {
            my $got;
            my $err = dies { $got = $reader->$method(odd => [{id => ++$id}, {id => ++$id}]) };
            like($err, qr/invalid UTF-8/i, "$method() dies when a returned row holds text that is not UTF-8");
            ok(lives { $other->do("INSERT INTO odd (id) VALUES (?)", undef, ++$id) }, "and leaves the database unlocked") or note($@);
        }
    };

    subtest 'much data' => sub {
        my $long = 'x' x 60_000;
        $orm->insert_many(people => $rows->(5, note => $long));
        is($prepared->(sub { $orm->insert_many(people => $rows->(5)); 1 }), 1, "a handle that holds more than 250,000 characters is not kept");
    };

    subtest 'a value with a marker' => sub {
        my $rows_of = sub { my ($note) = @_; $rows->(2, note => $note) };
        for my $method (qw/insert_many upsert_many/) {
            $orm->$method(people => $rows_of->(binary('ab')));
            my $plain = $rows_of->("\x{20ac}");
            $orm->$method(people => $plain);
            my @notes = map { $_->{note} } $orm->handle('people')->where({id => [map { $_->{id} } @$plain]})->bare->all;
            is(\@notes, [("\x{20ac}") x 2], "$method() sends the plain text after it as text");
        }
    };

    # Perl frees objects in any order when a program ends, and DBD::SQLite crashes if a statement goes after its
    # connection. DBI empties its cache before it frees the connection, so a handle in there is safe.
    subtest 'the end of the program' => sub {
        $orm->insert_many(people => $rows->($_)) for 2, 3;
        $orm->upsert_many(people => $rows->(2));
        is($dbh->{Kids}, scalar(keys %{$dbh->{CachedKids}}), "DBI's cache holds every handle that stays open");
    };

    subtest 'many numbers of rows' => sub {
        my $before = $dbh->{Kids};
        $orm->insert_many(people => $rows->($_)) for 1 .. 40;
        cmp_ok($dbh->{Kids} - $before, '<=', 30, "at most 30 handles are kept");

        my $own = $db->connect;
        DBIx::QuickORM->new(dbh => $own)->insert_many(people => $rows->($_), void => 1) for 1 .. 40;
        my $kept = grep { m/^INSERT/ } keys %{$own->{CachedKids}};
        ok($kept > 0 && $kept <= 30, "also when many ORMs use one database handle in turn") or diag("$kept handles are kept");
    };

    subtest 'a temporary table made again' => sub {
        my $why = $orm->connection->dialect->temp_refused;
        skip_all $why if $why;
        for my $case ([INTEGER => 10, 20], ['VARCHAR(20)' => 'ten', 'twenty']) {
            my ($type, @what) = @$case;
            my $temp = $orm->temp_table(name => 'again', {id => {db_type => 'INTEGER', primary_key => 1}, what => {db_type => $type}});
            my $got  = $orm->insert_many(again => [map { {id => $_ + 1, what => $what[$_]} } 0, 1]);
            is([map { $_->field('what') } @$got],                                     \@what, "insert_many() returns the values of the new table with a field of the type $type");
            is([map { $_->{what} } $orm->handle('again')->order_by('id')->bare->all], \@what, "the rows go to that table");
            $temp->drop;
        }
    };

    # DBD::Pg reads all rows of a statement handle by the column types of its first run.
    subtest 'a column that gets another type' => sub {
        skip_all "only PostgreSQL has this syntax" unless $set->{family} eq 'PostgreSQL';
        $db->connect->do('CREATE TABLE prices (id INTEGER PRIMARY KEY, price INTEGER)');
        my $priced  = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
        my @methods = ('insert_many', $priced->connection->dialect->supports_upsert ? 'upsert_many' : ());
        my $id      = 0;
        my $two     = sub { [map { {id => ++$id, price => $_} } @_] };
        my @first   = map { $priced->$_(prices => $two->(5, 6)) } @methods, @methods;
        $db->connect->do('ALTER TABLE prices ALTER COLUMN price TYPE NUMERIC(10,2)');
        for my $method (@methods) {
            my $got = $priced->$method(prices => $two->('3.50', '4.75'));
            is([map { $_->field('price') } @$got], ['3.50', '4.75'], "$method() returns the values as they are stored");
        }
    };

    subtest 'the server' => sub {
        skip_all "only DBD::Pg prepares statements on the server by default" unless $set->{family} eq 'PostgreSQL';
        $orm->insert_many(people => $rows->(7)) for 1 .. 3;
        my ($sent) = $db->connect->selectrow_array('SELECT query FROM pg_stat_activity WHERE pid = ?', undef, $dbh->{pg_pid});
        like($sent, qr/VALUES \(\$1, /, "gets the values as parameters. DBD::Pg takes 10 times as long to write bytes into the SQL text");

        my ($kept) = $dbh->selectrow_array(q{SELECT COUNT(*) FROM pg_prepared_statements WHERE statement LIKE 'INSERT%), (%'});
        is($kept, 0, "keeps none of these statements, since freeing one would roll back a failed transaction");
    };

    subtest 'a forked child' => sub {
        skip_all "a forked child cannot open this database" if $set->{family} eq 'DuckDB';
        $orm->insert_many(people => $rows->(2));
        my ($childs, $parents) = map { $rows->(2) } 1 .. 2;
        my $pid = fork // die "Could not fork: $!";
        unless ($pid) {
            my $ok = eval { $orm->insert_many(people => $childs); 1 } or print STDERR "child died: $@";
            exit($ok ? 0 : 1);
        }
        waitpid($pid, 0);
        is($?, 0, "prepares a statement of its own");
        $orm->insert_many(people => $parents);
        is($names->(map { $_->{id} } @$childs, @$parents), [map { $_->{name} } @$childs, @$parents], "and leaves the parent's statement usable");
    };

    subtest 'a database handle that the program closes' => sub {
        my $own    = $db->connect;
        my $closed = DBIx::QuickORM->new(dbh => $own);
        $closed->insert_many(people => $rows->(2), void => 1) for 1 .. 2;
        $own->disconnect;
        ok(
            dies {
                $closed->insert_many(people => $rows->(2), void => 1)
            },
            "insert_many() dies, and does not crash DBD::MariaDB"
        );
    };

    subtest reconnect => sub {
        skip_all "a second connection cannot open this database" if $set->{family} eq 'DuckDB';
        $orm->insert_many(people => $rows->(2));
        $orm->reconnect;
        my $new = $rows->(2);
        $orm->insert_many(people => $new);
        is($names->(map { $_->{id} } @$new), [map { $_->{name} } @$new], "a new connection prepares its own statements");

        my $old = $orm->connection;
        $old->txn(sub { $old->insert(people => $rows->(1)->[0]) });
        $orm->reconnect;
        ok(
            dies {
                $old->txn(sub { 1 })
            },
            "a Connection from before that refuses a transaction"
        );
        ok(dies { $old->insert(people => $rows->(1)->[0]) }, "and an insert, and does not crash the driver");

        # DBD::Pg asks the server to free each statement of an open session. A server that is gone never answers.
        $orm->insert(people => $rows->(1)->[0]);
        my ($kids, $held) = tied(%{$orm->connection->dbh})->{CachedKids};
        local $orm->connection->dbh->{Callbacks} = {disconnect => sub { $held = keys %$kids; return }};
        $orm->disconnect;
        ok($held, "disconnect() ends the session first");
        is($kids, {}, "and then frees its statements");
    };
};

done_testing;
