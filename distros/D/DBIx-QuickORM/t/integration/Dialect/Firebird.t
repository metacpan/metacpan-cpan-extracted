# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Value qw/sql/;
use DBIx::QuickORM::Test::Docker;
use DBIx::QuickORM::Test::Upsert;
use DBIx::QuickORM::Test::FindMany;
use DBIx::QuickORM::Test::Fork;
use DBIx::QuickORM::Test::ColumnTypes;
use DBIx::QuickORM::Test::Numbers;
use DateTime;

my $db = docker_db('firebird');

BEGIN { $INC{"FBT/$_.pm"} = 1 for qw/ORM Authors Posts Tags/ }

package FBT::Authors {
    use DBIx::QuickORM::DSL ':table';
    table authors => schema {
        column id    => sub { db_type 'integer';     primary_key; identity };
        column name  => sub { db_type 'varchar(50)'; not_null;    unique;    collate 'UNICODE_CI' };
        column level => sub { db_type 'integer';     not_null;    default 1; check \'"level" > 0' };
        column mood  => sub { enum [qw/happy sad/] };
    };
}

package FBT::Posts {
    use DBIx::QuickORM::DSL ':table';
    table posts => schema {
        column id      => sub { db_type 'bigint';  primary_key; identity };
        column author  => sub { db_type 'integer'; not_null;    references 'authors', 'id', {on_delete => 'cascade'} };
        column title   => sub { db_type 'varchar(100)'; not_null };
        column body    => sub { db_type 'blob sub_type text' };
        column live    => sub { type 'Boolean'; default \'FALSE' };
        column posted  => sub { type 'DateTime' };
        column day     => sub { db_type 'date' };
        column stamp   => sub { db_type 'timestamp' };
        column token   => sub { type 'UUID' };
        column meta    => sub { type 'JSON' };
        column picture => sub { db_type 'blob' };
        column doubled => sub { db_type 'integer'; generated \'"author" * 2' };
    };
}

package FBT::Tags {
    use DBIx::QuickORM::DSL ':table';
    table tags => schema {
        column post => {db_type => 'bigint'};
        column tag  => {db_type => 'varchar(20)'};
        primary_key ['post', 'tag'];
        foreign_key 'post' => {table => 'posts', columns => 'id', name => 'tags_post_fk', on_delete => 'restrict'};
    };
}

package FBT::ORM {
    use DBIx::QuickORM::DSL ':orm';
    orm { tables [qw/FBT::Authors FBT::Posts FBT::Tags/] };
}

package main;

my $orm = FBT::ORM->new(connect => sub { $db->connect }, build_schema => 1, read_back => 'full', types => {posts => {meta => q{JSON}, token => q{UUID}}});
my $map = $orm->db_map;

isa_ok($orm->connection->dialect, ['DBIx::QuickORM::Dialect::Firebird'], "DBD::Firebird gets the Firebird dialect");

subtest scan => sub {
    my $dbh = $orm->connection->dbh;
    $dbh->do('CREATE VIEW "live_posts" AS SELECT "id", "title" FROM "posts" WHERE "live"');
    my $scan = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1)->db_map;

    ok($scan->table_ref($_),                   "The table '$_' is scanned") for qw/authors posts tags/;
    ok($scan->table_ref('live_posts')->{view}, "The view is scanned as a view");
    is($scan->pk('tags'),                     ['post', 'tag'],                 "A compound primary key, in key order");
    is($scan->table_ref('authors')->{unique}, [['name']],                      "The unique key");
    is($scan->table_ref('posts')->{fk},       {authors => [{author => 'id'}]}, "A foreign key");
    is($scan->table_ref('tags')->{fk},        {posts => [{post => 'id'}]},     "A named foreign key");

    my $f = sub { $scan->field(@_) };
    is($f->(authors => 'id'),    hash { field db_type => 'INTEGER'; field affinity => 'numeric'; field db_fills => 1; etc }, "An identity is filled by the database");
    is($f->(authors => 'name'),  hash { field db_type => 'VARCHAR(50)'; field size => 50; field affinity => 'string'; etc }, "VARCHAR with its size");
    is($f->(authors => 'level'), hash { field db_fills => 1; etc },                                                          "A default is filled by the database");
    is($f->(posts => 'body'),    hash { field db_type => 'BLOB SUB_TYPE TEXT'; field affinity => 'string'; etc },            "A text BLOB is a string");
    is($f->(posts => 'picture'), hash { field db_type => 'BLOB'; field affinity => 'binary'; etc },                          "A BLOB is binary");
    is($f->(posts => 'live'),    hash { field db_type => 'BOOLEAN'; field affinity => 'boolean'; etc },                      "BOOLEAN");
    is($f->(posts => 'posted'),  hash { field db_type => 'TIMESTAMP WITH TIME ZONE'; etc },                                  "The DateTime column");
    is($f->(posts => 'token'),   hash { field db_type => 'BINARY(16)'; field affinity => 'binary'; field size => 16; etc },  "The UUID column is 16 bytes");
    is($f->(posts => 'doubled'), hash { field db_fills => 1; field db_refuses_value => 1; etc },                             "A computed column refuses a value");
    ok(!$f->(live_posts => 'id')->{db_fills}, "A view's field is never filled by the database");
};

subtest crud => sub {
    my $ann = $orm->insert(authors => {name => 'Ann'});
    ok($ann->field('id'), "The identity key comes back");
    is($ann->field('level'), 1, "and the default, through RETURNING");

    for my $entry (qw/compat strict txn full off/) {
        my $row = $orm->insert(authors => {name => "rb_$entry"}, read_back => $entry);
        ok($row->field('id'), "'$entry': the key comes back");
        is($orm->handle('authors')->find($row->field('id'))->field('name'), "rb_$entry", "'$entry': the row is there");
    }

    my $post = $orm->insert(posts => {author => $ann->field('id'), title => 'first'});
    is($post->field('doubled'), $ann->field('id') * 2, "A computed column reads back");
    $orm->insert(posts => {author => $ann->field('id'), title => "p$_"}) for 2 .. 6;

    my $posts = $orm->handle('posts');
    is([map { $_->field('title') } $posts->where({title => {'like' => 'p%'}})->order_by('id')->all],                      [map { "p$_" } 2 .. 6], "where and order_by");
    is([map { $_->field('title') } $posts->where({title => {'like' => 'p%'}})->order_by('id')->limit(2)->offset(1)->all], ['p3', 'p4'],           "limit and offset");
    is([map { $_->field('title') } $posts->where({title => {'like' => 'p%'}})->order_by('id')->offset(3)->all],           ['p5', 'p6'],           "offset alone");
    is([map { $_->field('title') } $posts->where({title => {'like' => 'p%'}})->order_by('id')->limit(1)->all],            ['p2'],                 "limit alone");
    is($posts->where({title => {'like' => 'p%'}})->count,                                                                 5,                      "count, whose alias is a reserved word");

    $post->update({title => 'renamed'});
    is($posts->find($post->field('id'))->field('title'), 'renamed', "update");
    is($posts->where({title => {'like' => 'p%'}})->update({live => 1}), 5, "a handle update of several rows");
    is($posts->where({live  => 1})->count,                              5, "wrote them all");

    $posts->where({title => 'p6'})->delete;
    is($posts->where({title => 'p6'})->count, 0, "delete");

    my @prepared;
    {
        local $orm->connection->dbh->{Callbacks} = {prepare => sub { push @prepared => $_[1]; return }};
        my $many = $orm->insert_many(authors => [map { {name => "many$_"} } 1 .. 3]);
        is([map { $_->field('name') } @$many], [qw/many1 many2 many3/], "insert_many, one row per statement");
        ok(!(grep { !$_->field('id') } @$many), "with every key from RETURNING");
        is($orm->insert_many(authors => [map { {name => "count$_"} } 1 .. 4], count => 1), 4, "insert_many with count");
    }
    is(scalar(grep { m/^INSERT/ } @prepared), 2, "Each call prepares one statement for all of its rows");
    my $err = dies {
        $orm->insert_many(authors => [map { {name => $_} } qw/new1 count2 new2/], count => 1)
    };
    is(ref($err) && $err->kind,                                                            'unique_violation', "A repeated name in the middle keeps its kind");
    is($orm->handle('authors')->where({name => {'-in' => [qw/new1 count2 new2/]}})->count, 1,                  "and no row of the failed call is stored");

    # DDL ends the prepared statements of its connection.
    my $other  = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $nested = sub { $other->txn(sub { $other->txn(sub { 'done' }) }) };
    for my $when (qw/before after/) {
        is($nested->(), 'done', "A nested txn() works $when DDL");
        is($other->insert_many(authors => [map { {name => "$when$_"} } 1, 2], count => 1), 2, "insert_many() works $when DDL");
        $other->do(qq{CREATE TABLE "$when" ("id" INTEGER)});
    }

    # insert() keeps its statement, so it can die once. It must not die for good.
    my $insert = sub { $other->insert(authors => {name => $_[0]}) };
    $insert->('ddl1');
    $other->do('CREATE TABLE "other" ("id" INTEGER)');
    my @died = map {
        my $name = $_;
        (dies { $insert->($name) }) ? 1 : 0;
    } qw/ddl2 ddl3/;
    is($died[1], 0, "insert() works again after DDL ended its prepared statement");

    # An open statement would keep its table from being dropped, and its row from being committed.
    my $dbh    = $db->connect;
    my $before = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
    my $row    = $before->insert_many(before => [{id => 7}], read_back => 'full');
    is($dbh->selectcol_arrayref('SELECT "id" FROM "before"'), [7], "Another connection sees the row as soon as insert_many() returns");
    ok(lives { $dbh->do('DROP TABLE "before"') }, "and can drop the table") or note($@);
};

subtest transactions => sub {
    my $authors = $orm->handle('authors');

    $orm->txn(sub { $orm->insert(authors => {name => 'kept'}) });
    ok($authors->where({name => 'kept'})->count, "A transaction commits");

    $orm->txn(sub { $orm->insert(authors => {name => 'undone'}); $_[0]->rollback });
    is($authors->where({name => 'undone'})->count, 0, "and rolls back");

    $orm->txn(sub {
        $orm->insert(authors => {name => 'outer'});
        $orm->txn(sub { $orm->insert(authors => {name => 'inner'}); $_[0]->rollback });
        $orm->txn(sub { $orm->insert(authors => {name => 'inner2'}) });
    });
    is([map { $authors->where({name => $_})->count } qw/outer inner inner2/], [1, 0, 1], "Savepoints roll back and release");

    ok(
        dies {
            $orm->txn(sub { $orm->insert(authors => {name => 'lost'}); $orm->insert(authors => {name => undef}) })
        },
        "A failed statement fails the block"
    );
    is($authors->where({name => 'lost'})->count, 0, "which rolls back");

    $orm->txn(sub {
        $orm->insert(authors => {name => 'nested'});
        ok(
            dies {
                $orm->txn(sub { $orm->insert(authors => {name => 'nested'}) })
            },
            "A failed statement in a nested transaction"
        );
        $orm->insert(authors => {name => 'after'});
    });
    is([map { $authors->where({name => $_})->count } qw/nested after/], [1, 1], "rolls back to its savepoint, and the outer transaction goes on");

};

# DBD::Firebird commits an INSERT ... RETURNING only when its handle is finished.
subtest insert_commits => sub {
    my $other  = $db->connect;
    my $stored = sub { scalar $other->selectrow_array('SELECT COUNT(*) FROM "authors" WHERE "name" = ?', undef, $_[0]) };

    for my $mode (qw/compat strict full txn off/) {
        my $row = $orm->insert(authors => {name => "seen_$mode"}, read_back => $mode);
        is($stored->("seen_$mode"), 1, "'$mode': another connection sees the row as soon as insert() returns");
    }

    my $row = $orm->insert(authors => {name => 'stays'});
    is(
        dies {
            $orm->txn(sub { die "stop\n" })
        },
        "stop\n",
        "A later transaction dies"
    );
    is($stored->('stays'), 1, "and its rollback leaves the row in place");
};

# MON$ISOLATION_MODE: 0 is snapshot table stability, 1 snapshot, 2 and 3 read committed, 4 read consistency.
subtest isolation => sub {
    my $mode = sub { $orm->connection->dbh->selectrow_array('SELECT MON$ISOLATION_MODE FROM MON$TRANSACTIONS WHERE MON$TRANSACTION_ID = CURRENT_TRANSACTION') };
    my $rc   = $mode->();
    ok($rc == 2 || $rc == 4, "Outside a transaction, statements run at read committed");
    is($orm->txn(sub { $mode->() }),                                 $rc, "and so does a transaction");
    is($orm->txn(isolation => 'repeatable read', sub { $mode->() }), 1,   "repeatable read is a snapshot");
    is($mode->(),                                                    $rc, "and the session returns to read committed after it");
    is($orm->txn(isolation => 'serializable', sub { $mode->() }),    0,   "serializable is snapshot table stability");
    is($mode->(),                                                    $rc, "and the session returns again");
    like(
        dies {
            $orm->txn(isolation => 'read uncommitted', sub { 1 })
        },
        qr/The Firebird dialect has no 'read uncommitted' isolation level/,
        "Croaks for read uncommitted"
    );

    my $server = DBIx::QuickORM->new(connect => sub { $db->connect }, isolation => 'server');
    is($server->connection->dbh->selectrow_array('SELECT MON$ISOLATION_MODE FROM MON$TRANSACTIONS WHERE MON$TRANSACTION_ID = CURRENT_TRANSACTION'), 1, "Under 'server', the session keeps the driver's snapshot");
};

# Under 'server' the ORM never calls fb_set_tx_param(), so the transaction parameters set on the handle stay.
subtest server_keeps_tx_params => sub {
    my $calls  = 0;
    my $guard  = mock 'DBIx::QuickORM::Dialect::Firebird' => (around => [_set_tx_isolation => sub { $calls++; my $orig = shift; $orig->(@_) }]);
    my $server = DBIx::QuickORM->new(
        isolation => 'server',
        connect   => sub {
            my $dbh = $db->connect;
            $dbh->func(-isolation_level => ['read_committed', 'record_version'], -lock_resolution => {wait => 7}, 'fb_set_tx_param') or die $dbh->errstr;
            return $dbh;
        },
    );
    my $params = sub { [$server->connection->dbh->selectrow_array('SELECT MON$ISOLATION_MODE, MON$LOCK_TIMEOUT FROM MON$TRANSACTIONS WHERE MON$TRANSACTION_ID = CURRENT_TRANSACTION')] };

    my $set = $params->();
    ok($set->[0] == 2 || $set->[0] == 4, "Connecting keeps the read committed level set on the handle");
    is($set->[1],                         7,    "and its lock timeout");
    is($server->txn(sub { $params->() }), $set, "A transaction runs with the handle's parameters");
    is(
        dies {
            $server->txn(sub { die "rolled back\n" })
        },
        "rolled back\n",
        "A transaction rolls back"
    );
    is($params->(), $set, "and the parameters stay after it");
    is(
        $server->txn(sub {
            $server->txn(sub { $params->() });
        }),
        $set,
        "A nested transaction runs with them too"
    );
    is($params->(), $set, "and they stay after it");
    is($calls,      0,    "fb_set_tx_param() was never called");
};

subtest error_kinds => sub {
    my $ann  = $orm->handle('authors')->where({name => 'Ann'})->one;
    my $kind = sub {
        my ($code) = @_;
        my $err = dies { $code->() };
        ref($err) ? $err->kind : "not an exception: $err";
    };
    is($kind->(sub { $orm->insert(authors => {name => 'Ann'}) }),                        'unique_violation',      "unique");
    is($kind->(sub { $orm->insert(authors => {name => undef}) }),                        'not_null_violation',    "not null");
    is($kind->(sub { $orm->insert(posts   => {author => $ann->field('id')}) }),          'not_null_violation',    "a missing NOT NULL value, refused by the server");
    is($kind->(sub { $orm->insert(posts   => {author => 999_999, title => 'orphan'}) }), 'foreign_key_violation', "foreign key");
    is($kind->(sub { $orm->insert(authors => {name => 'neg', level => -1}) }),           'check_violation',       "check");
    is($kind->(sub { $orm->insert(authors => {name => 'meh', mood => 'meh'}) }),         'check_violation',       "a value not in the enum");
    is($orm->insert(authors => {name => 'Glad', mood => 'happy'})->field('mood'), 'happy', "an enum value");

    my $post = $orm->insert(posts => {author => $ann->field('id'), title => 'tagged'});
    $orm->insert(tags => {post => $post->field('id'), tag => 'x'});
    is($kind->(sub { $post->delete }), 'foreign_key_violation', "restrict, written as NO ACTION, refuses the delete");
    ok($orm->find(posts => $post->field('id'), cache => 0), "and keeps the referenced row");

    # Firebird waits for a lock by default. These two handles do not wait, so the conflict raises at once.
    my ($one, $two) = map { $db->connect } 1, 2;
    $_->func(-access_mode => 'read_write', -isolation_level => 'snapshot', -lock_resolution => 'no_wait', 'fb_set_tx_param') for $one, $two;
    $_->begin_work                                                                                                           for $one, $two;
    $one->do('UPDATE "authors" SET "level" = 2 WHERE "id" = ?', undef, $ann->field('id'));
    ok(!eval { $two->do('UPDATE "authors" SET "level" = 3 WHERE "id" = ?', undef, $ann->field('id')); 1 }, "Two transactions update one row");
    is($orm->connection->dialect->error_kind($two->err, $two->state, $two->errstr), 'deadlock', "an update conflict");
    $_->rollback for $one, $two;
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
    my $ann = $orm->handle('authors')->where({name => 'Ann'})->one;

    my $text  = "caf\x{e9} \x{263a} \x{1F600}";
    my $latin = "caf\xe9";
    my $bytes = join '' => map { chr } 0 .. 255;
    my $uuid  = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
    my $when  = DateTime->new(year => 2026, month => 6, day => 1, hour => 12, minute => 34, second => 56, nanosecond => 123_456_789, time_zone => '+02:00');

    my $row = $orm->insert(posts => {author => $ann->field('id'), title => $text, body => $text, live => 1, posted => $when, day => $when, stamp => $when, token => $uuid, meta => {list => [1, 2], name => $text}, picture => $bytes});
    my $got = $orm->handle('posts')->find($row->field('id'));
    $got->refresh;

    is($got->field('title'),                                     $text,       "Unicode text, astral too, in VARCHAR");
    is($got->field('body'),                                      $text,       "and in a text BLOB");
    is($orm->insert(authors => {name => $latin})->field('name'), "caf\x{e9}", "A Latin-1 string that was never upgraded");
    ok($got->field('live'), "A boolean");
    is($got->field('picture'), $bytes,                          "Binary data");
    is($got->field('token'),   $uuid,                           "A UUID in BINARY(16)");
    is($got->field('meta'),    {list => [1, 2], name => $text}, "JSON in a text BLOB");

    my $back = $got->field('posted')->datetime;
    is($back->offset,     7200,         "The offset is kept");
    is($back->epoch,      $when->epoch, "and the instant");
    is($back->nanosecond, 123_400_000,  "with fractions cut to a ten-thousandth of a second");

    is($got->field('day')->datetime->ymd,                                                          '2026-06-01',                    "A DATE");
    is($got->field('stamp')->datetime->iso8601 . '.' . $got->field('stamp')->datetime->nanosecond, '2026-06-01T12:34:56.123400000', "A TIMESTAMP keeps its wall clock");
    ok($got->field('stamp')->datetime->time_zone->is_floating, "with no zone");

    my $found = $orm->handle('posts')->where({posted => $when->clone->set_time_zone('UTC')})->count;
    is($found,                                                 1, "A DateTime in where() is cut to the same precision, so it finds the row");
    is($orm->handle('posts')->where({posted => $back})->count, 1, "and finds the stored value");

    my $false = $orm->insert(posts => {author => $ann->field('id'), title => 'off'});
    ok(!$false->field('live'), "A boolean default");
};

# DBD::Firebird cannot bind a BLOB to UPDATE ... RETURNING.
subtest blob_updates => sub {
    my $ann  = $orm->handle('authors')->where({name => 'Ann'})->one;
    my %post = (author => $ann->field('id'), title => 'blobs');
    my $post = $orm->insert(posts => {%post, body => 'one', meta => {n => 1}, picture => "\x00\x01"});
    $post->update({body => 'two', meta => {n => 2}, picture => "\x02\x03"});
    is([map { $post->field($_) } qw/body meta picture/],                                         ['two', {n => 2}, "\x02\x03"], "update() writes a text, a JSON, and a binary field");
    is($orm->upsert(posts => {id => $post->field('id'), %post, body => 'three'})->field('body'), 'three',                       "and upsert() a text field of a stored row");
    is($orm->find(posts => $post->field('id'), cache => 0)->field('body'),                       'three',                       "which is stored");

    my $dbh = $db->connect;
    $dbh->do('CREATE DOMAIN "long_text" AS BLOB SUB_TYPE TEXT');
    $dbh->do('CREATE DOMAIN "amount" AS NUMERIC(12, 2)');
    $dbh->do('CREATE TABLE "notes" ("id" INTEGER GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, "body" "long_text")');
    $dbh->do('CREATE TABLE "prices" ("id" INTEGER PRIMARY KEY, "price" "amount")');
    my $scan = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
    my $note = $scan->insert(notes => {body => 'one'});
    $note->update({body => 'two'});
    is($note->field('body'), 'two', "update() writes a field of a domain over BLOB");

    is([map { $scan->supports_returning(update => $_) } qw/authors prices posts notes/], [1, 1, 0, 0], "An update uses RETURNING only on a table without such fields");
    like(dies { $note->update({id => sql('"id" + 100')}) }, qr/^update\(\) of 'notes' can return its row only through RETURNING: the primary key field 'id' is set with sql\(\)/, "so a key set with sql() croaks");
};

subtest unsupported => sub {
    like(dies { $orm->temp_table({id => {db_type => 'integer'}}) },                               qr/^Firebird has no temporary tables or views that belong to one connection/, "temp_table() croaks");
    like(dies { $orm->temp_table(\'CREATE GLOBAL TEMPORARY TABLE x (id integer)', name => 'x') }, qr/^Firebird has no temporary tables/,                                        "even with SQL");
    like(dies { $orm->temp_view(\['SELECT "id" FROM "authors"']) },                               qr/The Firebird dialect has no temporary views/,                              "temp_view() croaks");
};

subtest find_many    => sub { find_many_checks($db) };
subtest column_types => sub { column_type_checks($db) };
subtest listed_types => sub { listed_type_checks($db) };
subtest numbers      => sub { number_checks($db) };
subtest money        => sub { money_checks($db) };
subtest forks        => sub { fork_checks($db) };

subtest triggers => sub {
    my $dbh = $db->connect;
    $dbh->do('CREATE TABLE "trig" ("id" INTEGER NOT NULL PRIMARY KEY, "early" VARCHAR(10), "late" VARCHAR(10))');
    $dbh->do('CREATE TRIGGER "trig_early" FOR "trig" BEFORE INSERT AS BEGIN NEW."early" = \'set\'; END');
    $dbh->do('CREATE TRIGGER "trig_late" FOR "trig" AFTER INSERT AS BEGIN UPDATE "trig" SET "late" = \'set\' WHERE "id" = NEW."id"; END');

    my $orm  = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
    my $read = sub {
        my $row = $orm->insert(trig => {id => $_[0], early => 'given', late => 'given'}, read_back => $_[1]);
        [map { $row->field($_) } qw/early late/];
    };
    is($read->(1, 'compat'), ['set', 'given'], "RETURNING sees what a BEFORE trigger sets, not an AFTER trigger's update");
    is($read->(2, 'txn'),    ['set', 'set'],   "'txn' sees both");
};

subtest upsert => sub { upsert_checks($db, identity => 'INTEGER GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY', race_at => {'repeatable read' => 'unique_violation'}) };

done_testing;
