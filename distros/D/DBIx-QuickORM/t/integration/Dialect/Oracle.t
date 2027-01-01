# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM::Test::Docker;
use DBIx::QuickORM::Test::Upsert;
use DBIx::QuickORM::Test::FindMany;
use DBIx::QuickORM::Test::Fork;
use DBIx::QuickORM::Test::ColumnTypes;
use DBIx::QuickORM::Test::Numbers;
use DBIx::QuickORM;
use DateTime;

BEGIN { $INC{"OraT/$_.pm"} = 1 for qw/ORM Authors Posts Kinds Moments/ }

package OraT::Authors {
    use DBIx::QuickORM::DSL ':table';
    table authors => schema {
        column 'id'   => sub { db_type 'NUMBER(10)'; primary_key; identity };
        column 'name' => {db_type => 'VARCHAR2(50 CHAR)', not_null => 1};
        column 'code' => {db_type => 'VARCHAR2(10)',      default  => 'none'};
        unique 'name';
    };
}

package OraT::Posts {
    use DBIx::QuickORM::DSL ':table';
    table posts => schema {
        column 'id'     => sub { db_type 'NUMBER(10)'; primary_key; identity };
        column 'author' => sub { db_type 'NUMBER(10)'; not_null;    references 'authors', 'id', {on_delete => 'cascade'} };
        column 'title'  => {db_type => 'VARCHAR2(100 CHAR)', not_null => 1};
        column 'views'  => sub { db_type 'NUMBER(10)'; not_null; default 0; check \'"views" >= 0' };
        column 'double' => {db_type => 'NUMBER(10)', generated => \'"views" * 2'};
        add_index 'title';
    };
}

package OraT::Kinds {
    use DBIx::QuickORM::DSL ':table';
    table kinds => schema {
        column 'id'    => sub { db_type 'NUMBER(10)'; primary_key; identity };
        column 'flag'  => {type    => 'Boolean'};
        column 'at'    => {type    => 'DateTime'};
        column 'day'   => {db_type => 'DATE'};
        column 'body'  => {db_type => 'VARCHAR2(200 CHAR)'};
        column 'blob'  => {db_type => 'BLOB'};
        column 'doc'   => {type    => 'JSON'};
        column 'token' => {type    => 'UUID'};
    };
}

package OraT::Moments {
    use DBIx::QuickORM::DSL ':table';
    table moments => schema {
        column 'id' => sub { db_type 'NUMBER(10)'; primary_key; identity };
        column 'at' => {db_type => 'TIMESTAMP(6) WITH LOCAL TIME ZONE'};
    };
}

package OraT::ORM {
    use DBIx::QuickORM::DSL qw/:orm/;
    orm { tables [qw/OraT::Authors OraT::Posts OraT::Kinds OraT::Moments/] };
}

package main;

my $db = docker_db('oracle');

ok(lives { OraT::ORM->build_schema(dbh => $db->connect) }, "The schema builds") or diag($@);

my $dbh = $db->connect;
$dbh->do(q{CREATE VIEW "busy" AS SELECT "id", "title" FROM "posts" WHERE "views" > 5});
$dbh->do(q{CREATE TABLE plain_upper (id NUMBER PRIMARY KEY, label VARCHAR2(10))});
$dbh->do(q{CREATE TABLE "organized" ("id" NUMBER PRIMARY KEY, "label" VARCHAR2(10)) ORGANIZATION INDEX});

my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });
isa_ok($orm->connection->dialect, ['DBIx::QuickORM::Dialect::Oracle'], "The Oracle dialect is chosen");
ok($orm->connection->dialect->server_version >= 23_000_000, "The server version is read");

subtest scan => sub {
    my $map = $orm->db_map->dump;
    is([sort keys %$map],    [qw/PLAIN_UPPER authors busy kinds moments organized posts/], "Tables, an index-organized table, and the view, unquoted names in upper case");
    is($map->{busy}->{view}, 1,                                                            "The view is marked");

    my $authors = $map->{authors};
    is($authors->{pk},     ['id'],     "Primary key");
    is($authors->{unique}, [['name']], "Unique key");
    like(
        $authors->{fields},
        {
            id   => {db_type => 'NUMBER(10)',        type     => 'number',   affinity => 'numeric', db_fills => 1},
            name => {db_type => 'VARCHAR2(50 CHAR)', type     => 'varchar2', size     => 50,        affinity => 'string'},
            code => {db_type => 'VARCHAR2(10)',      db_fills => 1},
        },
        "Field facts",
    );
    ok(!$authors->{fields}->{name}->{db_fills}, "A field without a default is not filled");

    my $posts = $map->{posts};
    is($posts->{fk}, {authors => [{author => 'id'}]}, "Foreign key");
    like($posts->{fields}->{double}, {db_fills => 1, db_refuses_value => 1}, "A virtual column refuses a value");

    like(
        $map->{kinds}->{fields},
        {
            flag  => {type     => 'boolean',                  affinity => 'boolean'},
            at    => {type     => 'timestamp with time zone', orm_type => 'DBIx::QuickORM::Type::DateTime'},
            day   => {type     => 'date',                     time     => 'timestamp', orm_type => 'DBIx::QuickORM::Type::DateTime'},
            blob  => {affinity => 'binary'},
            doc   => {db_type  => 'CLOB'},
            token => {db_type  => 'VARCHAR2(36)'},
        },
        "Types",
    );
};

my $orm2 = DBIx::QuickORM->new(
    connect => sub { $db->connect },
    types   => {kinds => {flag => 'Boolean', doc => 'JSON', token => 'UUID'}},
);

subtest crud => sub {
    my $ann = $orm->insert(authors => {name => 'Ann'});
    ok($ann->field('id'), "The generated key is read back");
    is($ann->field('code'), 'none', "The default is read back");

    my $bob = $orm->insert(authors => {name => 'Bob'}, read_back => 'off');
    ok($bob->field('id'), "'off' still reads the key");
    isnt($bob->field('id'), $ann->field('id'), "Each insert gets its own key");

    my $load = $orm->insert(authors => {name => 'Di'}, read_back => 'txn');
    is($load->field('code'), 'none', "'txn' reads the row");

    my $given = $orm->insert(authors => {id => 100, name => 'Ed'});
    is($given->field('id'), 100, "A given key is kept");

    $orm->insert(posts => {author => $ann->field('id'), title => "P$_", views => $_}) for 1 .. 9;

    my @page = $orm->handle('posts')->where({views => {'>' => 2}})->order_by('views')->limit(3)->offset(2)->all;
    is([map { $_->field('views') } @page],                                                   [5, 6, 7], "where, order_by, limit, offset");
    is([map { $_->field('views') } $orm->handle('posts')->order_by('views')->limit(2)->all], [1, 2],    "limit alone");
    is(scalar($orm->handle('posts')->order_by('views')->offset(7)->all),                     2,         "offset alone");
    is($orm->handle('posts')->where({views => {'>' => 4}})->count,                           5,         "count");
    is($page[0]->field('double'),                                                            10,        "The virtual column is read");

    my $post = $page[0];
    $post->update({title => 'Changed'});
    is($post->field('title'),                                               'Changed', "update");
    is($orm->find(posts => $post->field('id'), cache => 0)->field('title'), 'Changed', "The update is stored");

    $post->delete;
    ok(!$orm->find(posts => $post->field('id'), cache => 0), "delete");

    is($orm->handle('busy')->count, 4, "The view reads");

    my $rows = $orm->insert_many(authors => [map { {id => 200 + $_, name => "Many $_"} } 1 .. 5]);
    is([map { $_->field('id') } @$rows],                                                [201 .. 205], "insert_many returns rows with the keys given");
    is($orm->handle('authors')->where({name => {-like => 'Many %'}})->count,            5,            "and stores them");
    is($orm->insert_many(authors => [map { {name => "Count $_"} } 1 .. 3], count => 1), 3,            "insert_many with count");

    my $doomed = $orm->insert(posts => {author => $ann->field('id'), title => 'Doomed', views => 77});
    is($orm->handle('posts')->where({views => 77})->delete(mark_deleted => 1), 1, "delete with mark_deleted, which selects the keys with FOR UPDATE, runs");
    ok($doomed->was_deleted, "and marks the fetched row deleted");

    is($orm->handle('authors')->where({name => 'Ann'})->one->field('id'), $ann->field('id'), "one()");
    is($orm->handle('posts')->where({views => {'<' => 3}})->update({title => 'Low'}), 2, "A handle updates rows");
    is($orm->handle('posts')->where({title => 'Low'})->delete,                        2, "A handle deletes rows");

    my $plain = $orm->insert(PLAIN_UPPER => {ID => 1, LABEL => 'x'});
    is($plain->field('LABEL'), 'x', "Upper-case names work");
};

subtest key_starts_at_zero => sub {
    $dbh->do('CREATE TABLE "zeros" ("id" NUMBER(10) GENERATED BY DEFAULT AS IDENTITY (START WITH 0 MINVALUE 0) PRIMARY KEY, "name" VARCHAR2(20))');
    my $zeros = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1)->handle('zeros');
    my @rows  = map { $zeros->insert({name => $_}) } qw/first second/;
    is([map { [$_->field('id'), $_->field('name')] } @rows], [[0, 'first'], [1, 'second']], "A generated key may be 0");
    $dbh->do('DROP TABLE "zeros"');
};

subtest keys_not_from_an_identity => sub {
    $dbh->do('CREATE TABLE "guids" ("id" RAW(16) DEFAULT SYS_GUID() PRIMARY KEY, "name" VARCHAR2(20))');
    $dbh->do('CREATE TABLE "filled" ("id" NUMBER(10) PRIMARY KEY, "name" VARCHAR2(20))');
    $dbh->do('CREATE SEQUENCE "filled_seq" START WITH 40');
    $dbh->do('CREATE TRIGGER "filled_bi" BEFORE INSERT ON "filled" FOR EACH ROW BEGIN :NEW."id" := "filled_seq".NEXTVAL; END;');
    my $o = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);

    my $row = $o->insert(filled => {name => 'x'});
    is([$row->field('id'), $row->field('name')],                              [40, 'x'], "A key from a trigger is read");
    is($o->insert(filled => {name => 'y'}, read_back => 'off')->field('id'), 41,        "also under 'off'");

    my $guid = $o->insert(guids => {name => 'g'});
    ok(length($guid->field('id')), "A key from a default is read");
    is($guid->refresh->field('name'), 'g', "and finds the row");

    $dbh->do($_) for 'DROP TABLE "guids"', 'DROP TABLE "filled"', 'DROP SEQUENCE "filled_seq"';
};

subtest insert_many => sub {
    $dbh->do('CREATE TABLE "lots" ("id" NUMBER(10) PRIMARY KEY, "name" VARCHAR2(40 CHAR), "body" CLOB)');
    $dbh->do('CREATE TABLE "lines" ("id" NUMBER(10) PRIMARY KEY, "line" NUMBER(10))');
    $dbh->do('CREATE TRIGGER "lines_bi" BEFORE INSERT ON "lines" FOR EACH ROW BEGIN SELECT COALESCE(MAX("line"), 0) + 1 INTO :NEW."line" FROM "lines"; END;');
    my $o    = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
    my $lots = $o->handle('lots');

    my @rows = map { {id => $_, name => $_ % 2 ? "caf\xe9 $_" : undef, body => $_ % 7 ? "\x{263a}" x ($_ % 7 * 900) : undef} } 1 .. 20;
    my @prepared;
    {
        local $o->connection->dbh->{Callbacks} = {prepare => sub { push @prepared => $_[1]; return }};
        is($lots->insert_many(\@rows, count => 1), 20, "insert_many() counts its rows");
    }
    is(scalar(grep { m/^INSERT/ } @prepared),   1,      "which share one prepared statement");
    is([$lots->order_by('id')->data_only->all], \@rows, "and stores the values of each row");

    my $err = dies {
        $lots->insert_many([map { {id => $_, name => "n$_", body => undef} } 21, 22, 5, 23])
    };
    is(ref($err) && $err->kind, 'unique_violation', "A repeated key keeps its kind");
    like($err, qr/ORA-00001.*:p2=5, :p3='n5'/s, "and the error shows the values of its row");
    is($lots->count, 20, "No row of the failed call is stored");

    # Oracle lets a trigger read its own table only in an INSERT of a single row.
    $o->insert_many(lines => [map { {id => $_} } 1 .. 3]);
    is([map { $_->{line} } $o->handle('lines')->order_by('id')->data_only->all], [1, 2, 3], "A trigger sees the rows written before");
    $dbh->do(qq{DROP TABLE "$_"}) for qw/lots lines/;
};

subtest transactions => sub {
    my $count = sub { $orm->handle('authors')->where({name => $_[0]})->count };

    $orm->txn(sub { $orm->insert(authors => {name => 'Kept'}) });
    is($count->('Kept'), 1, "commit");

    $orm->txn(sub { $orm->insert(authors => {name => 'Gone'}); $_[0]->rollback });
    is($count->('Gone'), 0, "rollback");

    $orm->txn(sub {
        $orm->insert(authors => {name => 'Outer'});
        $orm->txn(sub { $orm->insert(authors => {name => 'Inner'}); $_[0]->rollback });
        $orm->txn(sub { $orm->insert(authors => {name => 'Inner2'}) });
    });
    is([map { $count->($_) } qw/Outer Inner Inner2/], [1, 0, 1], "nested transactions use savepoints");

    my $txn = $orm->txn;
    ok(dies { $orm->insert(authors => {name => 'Kept'}) }, "A failing statement");
    like(dies { $txn->commit }, qr/rolled back instead of committed/, "fails the transaction");
    is($orm->connection->dbh->{AutoCommit}, 1, "The handle is back in autocommit");

    $orm->txn(isolation => 'serializable', sub { $orm->insert(authors => {name => 'Serial'}) });
    is($count->('Serial'), 1, "serializable");
    like(
        dies {
            $orm->txn(isolation => 'repeatable read', sub { 1 })
        },
        qr/The Oracle dialect has no 'repeatable read' isolation level/,
        "Oracle has no repeatable read"
    );

    # A session at SERIALIZABLE reads from a snapshot taken when its transaction starts, even one the ORM did not open.
    my $session_reads = sub {
        my ($o) = @_;
        my $h = $o->connection->dbh;
        $h->{AutoCommit} = 0;
        $h->selectrow_array(q{SELECT count(*) FROM "authors"});
        $db->connect->do(q{INSERT INTO "authors" ("name") VALUES ('Snapshot ' || DBMS_RANDOM.STRING('X', 8))});
        my ($n) = $h->selectrow_array(q{SELECT count(*) FROM "authors"});
        $h->rollback;
        $h->{AutoCommit} = 1;
        my ($now) = $h->selectrow_array(q{SELECT count(*) FROM "authors"});
        return $now - $n;
    };
    is($session_reads->($orm), 0, "By default the session is at read committed, so it sees another session's commit");
    my $strict = DBIx::QuickORM->new(connect => sub { $db->connect }, isolation => 'serializable');
    is($session_reads->($strict), 1, "An ORM-wide serializable sets the session's level");
};

subtest isolation_ends_with_the_transaction => sub {
    # A second session changes the row between two reads. Only a serializable transaction keeps the first value.
    my $other = $db->connect;
    $dbh->do('CREATE TABLE "levels" ("id" NUMBER(10) PRIMARY KEY, "n" NUMBER(10))');
    $dbh->do('INSERT INTO "levels" VALUES (1, 0)');
    my $sees_change = sub {
        my ($end, @opts) = @_;
        my @n;
        $orm->txn(@opts, sub {
            my $read = sub { ($orm->connection->dbh->selectrow_array('SELECT "n" FROM "levels" WHERE "id" = 1'))[0] };
            push @n => $read->();
            $other->do('UPDATE "levels" SET "n" = "n" + 1 WHERE "id" = 1');
            push @n => $read->();
            $_[0]->rollback if $end eq 'rollback';
        });
        return $n[1] - $n[0];
    };
    for my $end (qw/commit rollback/) {
        is($sees_change->($end, isolation => 'serializable'), 0, "a level named for a transaction applies to it ($end)");
        is($sees_change->('commit'),                          1, "and the next transaction is back at read committed ($end)");
    }
    $dbh->do('DROP TABLE "levels"');
};

subtest errors => sub {
    my $kind = sub {
        my ($code) = @_;
        my $err = dies { $code->() };
        ref($err) ? $err->kind : "not an object: $err";
    };
    is($kind->(sub { $orm->insert(authors => {name => 'Ann'}) }),                            'unique_violation',      "unique");
    is($kind->(sub { $orm->insert(authors => {name => undef}) }),                            'not_null_violation',    "not null");
    is($kind->(sub { $orm->insert(authors => {name => ''}) }),                               'not_null_violation',    "an empty string is NULL");
    is($kind->(sub { $orm->insert(posts   => {author => 9999, title => 'x'}) }),             'foreign_key_violation', "foreign key");
    is($kind->(sub { $orm->insert(posts   => {author => 100, title => 'x', views => -1}) }), 'check_violation',       "check");

    # At serializable, another session changes the row after this transaction's first read, so locking the row fails.
    my $other  = $db->connect;
    my $tries  = 0;
    my $upsert = sub {
        $orm->handle('authors')->count;
        $other->do(q{UPDATE "authors" SET "code" = 'other' WHERE "name" = 'Ann'}) unless $tries++;
        $orm->upsert(authors => {name => 'Ann', code => 'mine'}, by => ['name'], data => 1);
    };
    my $err = dies { $orm->txn(isolation => 'serializable', $upsert) };
    is(ref($err) && $err->kind,      'serialization_failure', "ORA-08177 at serializable");
    is(ref($err) && $err->retriable, 1,                       "which txn() can retry");
    $tries = 0;
    is($orm->txn(isolation => 'serializable', retry => 1, $upsert)->{code}, 'mine', "and a retry succeeds");
    is($tries,                                                              2,      "on the second try");

    $tries = 0;
    my $many = sub {
        $orm->handle('authors')->count;
        $other->do(q{INSERT INTO "authors" ("name") VALUES ('Early')}) unless $tries++;
        $orm->insert_many(authors => [map { {name => "Late $_"} } 1, 2], count => 1);
    };
    is($orm->txn(isolation => 'serializable', retry => 1, $many), 2, "insert_many() is retried too");
    is($tries,                                                    2, "on the second try");
};

subtest joins => sub {
    my $writer = $orm->insert(authors => {name => 'Joiner'});
    my $quiet  = $orm->insert(authors => {name => 'Quiet'});
    $orm->insert(posts => {author => $writer->field('id'), title => "joined $_"}) for 1, 2;

    my @rows = $orm->handle('posts')->join('authors', as => 'writer')->where({'writer.name' => 'Joiner'})->order_by('posts.title')->all;
    is([map { $_->data->{'posts.title'} } @rows], ['joined 1', 'joined 2'], "An inner join with an alias");
    is($rows[0]->row('writer')->field('id'),      $writer->field('id'),     "returns the joined row");

    my @left = $orm->handle('authors')->left_join('posts')->where({'authors.name' => ['Joiner', 'Quiet']})->order_by('authors.name')->all;
    is(scalar(grep { !$_->row('posts') } @left), 1, "A left join keeps the author with no posts");
};

subtest types => sub {
    my $when  = DateTime->new(year => 2026, month => 3, day => 4, hour => 5,  minute => 6,  second => 7, nanosecond => 123456000, time_zone => 'America/New_York');
    my $day   = DateTime->new(year => 2026, month => 1, day => 2, hour => 13, minute => 14, second => 15);
    my $text  = "caf\x{e9} \x{263a} \x{1F600}";
    my $latin = "caf\xe9";
    my $bytes = join '' => map { chr } 0 .. 255;
    my $uuid  = '0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b';

    my $row = $orm2->insert(kinds => {flag => 1, at => $when, day => $day, body => $text, blob => $bytes x 100, doc => {a => [1, "\x{263a}"]}, token => $uuid});
    my $got = $orm2->find(kinds => $row->field('id'), cache => 0);

    ok($got->field('flag'), "A boolean reads back true");
    is($got->raw_field('flag'),                 'TRUE',            "DBD::Oracle reads a BOOLEAN as text");
    is($got->field('at')->datetime->epoch,      $when->epoch,      "A timestamp with time zone keeps the instant");
    is($got->field('at')->datetime->nanosecond, $when->nanosecond, "and the fraction");
    is($got->field('day')->datetime->hms,       '13:14:15',        "A DATE keeps its time of day");
    is($got->field('body'),                     $text,             "Unicode text, astral too");
    is(length($got->field('blob')),             25600,             "Binary data length");
    ok($got->field('blob') eq $bytes x 100, "Binary data");
    is($got->field('doc'),   {a => [1, "\x{263a}"]}, "JSON in a CLOB");
    is($got->field('token'), $uuid,                  "UUID as text");

    my $false = $orm2->insert(kinds => {flag => 0, body => $latin});
    $got = $orm2->find(kinds => $false->field('id'), cache => 0);
    ok(!$got->field('flag'), "A boolean reads back false");
    is($got->field('body'), "caf\x{e9}", "A Latin-1 string that was never upgraded");

    is($orm2->handle('kinds')->where({at => $when})->count, 1, "A DateTime in a where clause");

    my $whole = DateTime->new(year => 2026, month => 5, day => 6, hour => 7, minute => 8, second => 9, time_zone => 'UTC');
    my $round = $orm2->insert(kinds => {at => $whole});
    is($orm2->find(kinds => $round->field('id'), cache => 0)->field('at')->datetime->epoch, $whole->epoch, "A whole-second timestamp with time zone");
    is($orm2->handle('kinds')->where({at => $whole})->count,                                1,             "and in a where clause");

    my $long = {text => "\x{263a}" x 3000};
    my $big  = $orm2->insert(kinds => {doc => $long});
    is($orm2->find(kinds => $big->field('id'), cache => 0)->field('doc'), $long, "A JSON CLOB of more than 4000 bytes");
};

subtest local_time_zone => sub {
    my $tokyo = DBIx::QuickORM->new(connect => sub { $db->connect }, time_zone => 'Asia/Tokyo');
    like($orm->db_map->field(moments => 'at'), {type => 'timestamp with local time zone', orm_type => 'DBIx::QuickORM::Type::DateTime'}, "The field gets the DateTime type");

    my %when = (
        fractional => DateTime->new(year => 2026, month => 3, day => 4, hour => 5, minute => 6,  second => 7,  nanosecond => 123456000, time_zone => 'America/New_York'),
        whole      => DateTime->new(year => 2026, month => 7, day => 8, hour => 9, minute => 10, second => 11, time_zone  => 'America/New_York'),
        past_2038  => DateTime->new(year => 2050, month => 7, day => 8, hour => 9, minute => 10, second => 11, time_zone  => 'America/New_York'),
    );

    for my $name (sort keys %when) {
        my $when = $when{$name};
        my $id   = $orm->insert(moments => {at => $when})->field('id');

        my $got = $orm->find(moments => $id, cache => 0)->field('at')->datetime;
        is($got->epoch,           $when->epoch,      "$name: the instant reads back");
        is($got->nanosecond,      $when->nanosecond, "$name: with its fraction");
        is($got->time_zone->name, 'UTC',             "$name: in the session zone");

        my $far = $tokyo->find(moments => $id, cache => 0)->field('at')->datetime;
        is($far->epoch,           $when->epoch, "$name: a session in another zone reads the same instant");
        is($far->time_zone->name, 'Asia/Tokyo', "$name: in its own zone");

        is($orm->handle('moments')->where({at => $when})->count,   1, "$name: a DateTime in a where clause");
        is($tokyo->handle('moments')->where({at => $when})->count, 1, "$name: also from the other zone");
    }
};

subtest temp => sub {
    like(
        dies {
            $orm->temp_table(sub { $_[0]->add_column('id', {db_type => 'NUMBER'}) })
        },
        qr/Oracle has no session temporary tables/,
        "temp_table croaks"
    );
    like(dies { $orm->temp_view(\'SELECT 1 AS "x" FROM dual') }, qr/The Oracle dialect has no temporary views/, "temp_view croaks");
};

subtest find_many    => sub { find_many_checks($db) };
subtest column_types => sub { column_type_checks($db) };
subtest listed_types => sub { listed_type_checks($db) };
subtest numbers      => sub { number_checks($db) };
subtest money        => sub { money_checks($db) };
subtest forks        => sub { fork_checks($db) };

subtest upsert => sub { upsert_checks($db, identity => 'NUMBER GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY', lock => qr{ FOR UPDATE\z}, race_at => {serializable => 'unique_violation'}) };

done_testing;
