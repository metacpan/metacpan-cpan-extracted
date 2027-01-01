# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Value qw/sql/;
use DBIx::QuickORM::RowState;
use DBIx::QuickORM::Test::Docker;
use DBIx::QuickORM::Test::Upsert;
use DBIx::QuickORM::Test::FindMany;
use DBIx::QuickORM::Test::Fork;
use DBIx::QuickORM::Test::ColumnTypes;
use DBIx::QuickORM::Test::Numbers;
use DateTime;

my $db = docker_db('exasol');

BEGIN { $INC{"EXT/$_.pm"} = 1 for qw/ORM Authors Posts Tags/ }

package EXT::Authors {
    use DBIx::QuickORM::DSL ':table';
    table authors => schema {
        column id    => sub { db_type 'DECIMAL(18,0)'; primary_key; identity };
        column name  => sub { db_type 'VARCHAR(50)';   not_null };
        column level => sub { db_type 'INTEGER';       not_null; default 1 };
    };
}

package EXT::Posts {
    use DBIx::QuickORM::DSL ':table';
    table posts => schema {
        column id      => sub { db_type 'BIGINT';        primary_key; identity };
        column author  => sub { db_type 'DECIMAL(18,0)'; not_null;    references 'authors', 'id' };
        column title   => sub { db_type 'VARCHAR(100)';  not_null };
        column live    => sub { type 'Boolean';          default \'FALSE' };
        column posted  => sub { type 'DateTime' };
        column created => sub { db_type 'TIMESTAMP'; default \'CURRENT_TIMESTAMP' };
        column token   => sub { type 'UUID' };
        column meta    => sub { type 'JSON' };
        add_index 'title' => {dialect => {exasol => \'ENFORCE LOCAL INDEX ON "posts" ("title")'}};
    };
}

package EXT::Tags {
    use DBIx::QuickORM::DSL ':table';
    table tags => schema {
        column post => {db_type => 'BIGINT'};
        column tag  => {db_type => 'VARCHAR(20)'};
        primary_key ['post', 'tag'];
        foreign_key 'post' => {table => 'posts', columns => 'id', name => 'tags_post_fk'};
        add_index 'tag' => {dialect => {exasol => undef}};
    };
}

package EXT::ORM {
    use DBIx::QuickORM::DSL ':orm';
    orm { tables [qw/EXT::Authors EXT::Posts EXT::Tags/] };
}

package main;

my $orm = EXT::ORM->new(connect => sub { $db->connect }, build_schema => 1, types => {posts => {meta => q{JSON}, token => q{UUID}}});

isa_ok($orm->connection->dialect, ['DBIx::QuickORM::Dialect::Exasol'], "DBD::ODBC reaching Exasol gets the Exasol dialect");
ok($orm->connection->dialect->server_version >= 2_026_000_000, "The server version is read");

subtest scan => sub {
    my $dbh = $orm->connection->dbh;
    $dbh->do('CREATE VIEW "live_posts" AS SELECT "id", "title" FROM "posts" WHERE "live"');
    my $scan = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1)->db_map;

    ok($scan->table_ref($_),                   "The table '$_' is scanned") for qw/authors posts tags/;
    ok($scan->table_ref('live_posts')->{view}, "The view is scanned as a view");
    is($scan->pk('authors'),                  ['id'],                          "A primary key");
    is($scan->pk('tags'),                     ['post', 'tag'],                 "A compound primary key, in key order");
    is($scan->table_ref('authors')->{unique}, [],                              "No unique keys");
    is($scan->table_ref('posts')->{fk},       {authors => [{author => 'id'}]}, "A foreign key");
    is($scan->table_ref('tags')->{fk},        {posts => [{post => 'id'}]},     "A named foreign key");

    my $f = sub { $scan->field(@_) };
    is($f->(authors => 'id'),    hash { field db_type => 'DECIMAL(18,0)'; field affinity => 'numeric'; field db_fills => 1; etc },                         "An identity is filled by the database");
    is($f->(authors => 'name'),  hash { field db_type => 'VARCHAR(50) UTF8'; field type => 'varchar'; field size => 50; field affinity => 'string'; etc }, "VARCHAR with its size and character set");
    is($f->(authors => 'level'), hash { field db_type => 'DECIMAL(18,0)'; field db_fills => 1; etc },                                                      "A default is filled by the database, and INTEGER is DECIMAL(18,0)");
    is($f->(posts => 'live'),    hash { field db_type => 'BOOLEAN'; field affinity => 'boolean'; etc },                                                    "BOOLEAN");
    is($f->(posts => 'posted'),  hash { field db_type => 'TIMESTAMP(6) WITH LOCAL TIME ZONE'; field type => 'timestamp with local time zone'; etc },       "The DateTime column");
    is($f->(posts => 'token'),   hash { field db_type => 'HASHTYPE(16 BYTE)'; field affinity => 'string'; etc },                                           "The UUID column");
    is($f->(posts => 'meta'),    hash { field db_type => 'VARCHAR(2000000) UTF8'; etc },                                                                   "The JSON column");
    ok(!$f->(authors    => 'name')->{db_fills}, "A plain column is not filled by the database");
    ok(!$f->(live_posts => 'id')->{db_fills},   "A view's field is never filled by the database");
    is($scan->table_ref('posts')->{fields}->{posted}->{orm_type}, 'DBIx::QuickORM::Type::DateTime', "A local time zone timestamp gets the DateTime type");
};

subtest crud => sub {
    my $ann = $orm->insert(authors => {name => 'Ann'});
    ok($ann->field('id'), "The identity key comes back under the default read_back");
    is($ann->field('level'), 1, "and the default, read back by key");

    my $row = $orm->insert(authors => {name => 'rb_txn'}, read_back => 'txn');
    ok($row->field('id'), "'txn': the key comes back");

    my $lost = $orm->insert(authors => {name => "rb_off"}, read_back => 'off');
    is(DBIx::QuickORM::RowState->state($lost->row_data),          'key_lost', "'off' outside a transaction: the key cannot be learned");
    is($orm->handle('authors')->where({name => "rb_off"})->count, 1,          "'off': the row is written");

    $orm->txn(sub {
        my $kept = $orm->insert(authors => {name => "txn_off"}, read_back => 'off');
        ok($kept->field('id'), "'off' inside a transaction: the key comes back");
        is($orm->handle('authors')->find($kept->field('id'))->field('name'), "txn_off", "'off': the row is found by it");
    });

    my $given = $orm->insert(authors => {id => 5000, name => 'given'});
    is($given->field('id'), 5000, "A given key");
    my $next = $orm->insert(authors => {name => 'after given'});
    ok($next->field('id') < 5000, "A given key does not move the counter");
    is($orm->handle('authors')->find($next->field('id'))->field('name'), 'after given', "and the key read is this row's");

    my $post = $orm->insert(posts => {author => $ann->field('id'), title => 'first'});
    ok($post->field('id'),      "A BIGINT identity");
    ok($post->field('created'), "A TIMESTAMP(3) default reads back through ODBC");
    $orm->insert(posts => {author => $ann->field('id'), title => "p$_"}) for 2 .. 6;

    my $posts = $orm->handle('posts');
    my $p     = $posts->where({title => {'like' => 'p%'}});
    is([map { $_->field('title') } $p->order_by('id')->all],                      [map { "p$_" } 2 .. 6], "where and order_by");
    is([map { $_->field('title') } $p->order_by('id')->limit(2)->offset(1)->all], ['p3', 'p4'],           "limit and offset");
    is([map { $_->field('title') } $p->order_by('id')->offset(3)->all],           ['p5', 'p6'],           "offset alone");
    is([map { $_->field('title') } $p->order_by('id')->limit(1)->all],            ['p2'],                 "limit alone");
    is(scalar(my @two = $p->limit(2)->offset(1)->all),                            2,                      "an offset without order_by");
    is($p->count,                                                                 5,                      "count");

    $post->update({title => 'renamed'});
    is($posts->find($post->field('id'))->field('title'), 'renamed', "update");
    is($p->update({live => 1}),                          5,         "a handle update of several rows");
    is($posts->where({live => 1})->count,                5,         "wrote them all");

    $posts->where({title => 'p6'})->delete;
    is($posts->where({title => 'p6'})->count, 0, "delete");

    my $many = $orm->insert_many(authors => [map { {id => 6000 + $_, name => "many$_"} } 1 .. 3]);
    is([map { $_->field('name') } @$many],                                             [qw/many1 many2 many3/], "insert_many with the keys given returns the rows");
    is($orm->insert_many(authors => [map { {name => "count$_"} } 1 .. 4], count => 1), 4,                       "insert_many with count");
    is($orm->handle('authors')->where({name => {like => 'count%'}})->count,            4,                       "the rows are written");
    like(dies { my $rows = $orm->insert_many(authors => [{name => 'nokey'}]) }, qr/can return its rows only through RETURNING/, "Rows without their keys cannot come back");
};

# Exasol prepares a DELETE only when every placeholder is in a "column = ?" condition.
subtest deletes => sub {
    $db->connect->do('CREATE TABLE "logs" ("id" DECIMAL(18,0) IDENTITY PRIMARY KEY, "age" DECIMAL(9,0), "live" BOOLEAN, "note" VARCHAR(20) UTF8)');
    my $logs = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1)->handle('logs');
    my @rows = map { {age => $_, live => $_ % 2, note => "note $_?"} } 1 .. 4;

    my @cases = (
        [[1, 3, 4], {age => 2},                                 "an equal value"],
        [[1, 2, 3], {age => 4, live => 0},                      "two equal values, one of them a BOOLEAN"],
        [[1, 3],    {live => 0},                                "a BOOLEAN"],
        [[3, 4],    {age => {'<' => 3}},                        "a lower value"],
        [[2, 3],    {age => [1, 4]},                            "a list of values"],
        [[2, 3, 4], {note => {-like => '%1?'}},                 "a pattern"],
        [[1, 2],    {-or => [{age => 3}, {note => "note 4?"}]}, "either of two conditions"],
        [[1, 2, 4], \q{"note" = 'note 3?'},                     "a question mark inside a quoted text"],
        [[3, 4],    \[q{"age" < ? OR 'a' = ';'}, [age => 3]],   "a semicolon inside a quoted text"],
    );
    for my $case (@cases) {
        my ($left, $where, $what) = @$case;
        for my $mark ([], [mark_deleted => 1]) {
            $logs->delete;
            $logs->insert_many(\@rows, count => 1);
            is($logs->where($where)->delete(@$mark),                   4 - @$left, "delete(@$mark) by $what counts its rows");
            is([map { $_->field('age') } $logs->order_by('age')->all], $left,      "and deletes only those");
        }
    }
};

subtest transactions => sub {
    my $authors = $orm->handle('authors');

    $orm->txn(sub { $orm->insert(authors => {name => 'kept'}) });
    is($authors->where({name => 'kept'})->count, 1, "A transaction commits");

    $orm->txn(sub { $orm->insert(authors => {name => 'undone'}); $_[0]->rollback });
    is($authors->where({name => 'undone'})->count, 0, "and rolls back");

    like(
        dies {
            $orm->txn(sub {
                $orm->txn(sub { 1 });
            })
        },
        qr/The Exasol dialect has no savepoints, so transactions cannot be nested/,
        "A nested transaction croaks",
    );

    ok(
        dies {
            $orm->txn(sub { $orm->insert(authors => {name => 'lost'}); $orm->insert(authors => {name => undef}) })
        },
        "A failed statement fails the block"
    );
    is($authors->where({name => 'lost'})->count, 0, "which rolls back");

    like(
        dies {
            $orm->txn(isolation => 'serializable', sub { 1 })
        },
        qr/cannot set a transaction isolation level, and was given 'serializable'\. Use 'server'\. Every Exasol transaction is serializable/,
        "An isolation level croaks"
    );
    like(
        dies {
            DBIx::QuickORM->new(connect => sub { $db->connect }, isolation => 'serializable')->connection
        },
        qr/Every Exasol transaction is serializable/,
        "and so does one given to new(), on connecting"
    );
};

subtest error_kinds => sub {
    my $ann  = $orm->handle('authors')->where({name => 'Ann'})->one;
    my $kind = sub {
        my ($code) = @_;
        my $err = dies { $code->() };
        ref($err) ? $err->kind : "not an exception: $err";
    };
    is($kind->(sub { $orm->insert(authors => {id     => $ann->field('id'), name => 'dup'}) }), 'unique_violation',      "a duplicate primary key");
    is($kind->(sub { $orm->insert(authors => {name   => undef}) }),                            'not_null_violation',    "not null");
    is($kind->(sub { $orm->insert(posts   => {author => 999_999, title => 'orphan'}) }),       'foreign_key_violation', "foreign key");

    my $post = $orm->insert(posts => {author => $ann->field('id'), title => 'tagged'});
    $orm->insert(tags => {post => $post->field('id'), tag => 'x'});
    is($kind->(sub { $post->delete }), 'foreign_key_violation', "a referenced row cannot be deleted");

    # A transaction that read a table collides with another session's committed write to it.
    my ($one, $two) = map { $db->connect } 1, 2;
    $one->begin_work;
    $one->selectall_arrayref('SELECT COUNT(*) FROM "tags"');
    $two->do(q{INSERT INTO "tags" VALUES (?, 'y')}, undef, $post->field('id'));
    ok(!eval { $one->do(q{INSERT INTO "tags" VALUES (?, 'z')}, undef, $post->field('id')); 1 }, "A write after another session's commit");
    is($orm->connection->dialect->error_kind($one->err, $one->state, $one->errstr), 'serialization_failure', "is a transaction collision");
    $one->rollback;

    # In a transaction, Exasol may report a duplicate key only at COMMIT, and its driver cannot run the insert again.
    my %new = (id => 900_001, name => 'next');
    ok(
        dies {
            $orm->txn(sub { $orm->insert(authors => {%new, id => $ann->field('id')}); return })
        },
        "A duplicate key fails its transaction"
    );
    ok(lives { $orm->insert(authors => \%new); 1 }, "and the next insert works") or diag $@;
    $orm->handle('authors')->where({id => $new{id}})->delete;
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

    my $text = "caf\x{e9} \x{263a} \x{1F600}";
    my $uuid = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
    my $when = DateTime->new(year => 2026, month => 6, day => 1, hour => 12, minute => 34, second => 56, nanosecond => 123_456_000, time_zone => '+02:00');

    my $row = $orm->insert(posts => {author => $ann->field('id'), title => $text, live => 1, posted => $when, token => $uuid, meta => {list => [1, 2], name => $text}});
    my $got = $orm->handle('posts')->find($row->field('id'));
    $got->refresh;

    is($got->field('title'),                                               $text,            "Unicode text, astral too");
    is($orm->insert(authors => {name => "\x{1F600}" x 50})->field('name'), "\x{1F600}" x 50, "astral text filling its column");
    ok($got->field('live'), "A boolean");
    is($got->field('token'),                                  $uuid,                           "A UUID in HASHTYPE(16 BYTE)");
    is($orm->handle('posts')->where({token => $uuid})->count, 1,                               "found by its UUID");
    is($got->field('meta'),                                   {list => [1, 2], name => $text}, "JSON in VARCHAR");

    my $back = $got->field('posted')->datetime;
    is($back->epoch,                                           $when->epoch, "The instant is kept");
    is($back->nanosecond,                                      123_456_000,  "with microseconds");
    is($orm->handle('posts')->where({posted => $when})->count, 1,            "A DateTime in where() finds the row");

    my $false = $orm->insert(posts => {author => $ann->field('id'), title => 'off'});
    ok(!$false->field('live'), "A boolean default");

    my $ny    = EXT::ORM->new(connect => sub { $db->connect }, time_zone => 'America/New_York');
    my $there = $ny->handle('posts')->find($row->field('id'))->field('posted')->datetime;
    is($there->epoch, $when->epoch, "Another session time zone reads the same instant");
    is($there->hour,  6,            "in its own wall clock");
};

subtest uuid_key => sub {
    my $dbh = $orm->connection->dbh;
    $dbh->do('CREATE TABLE "devices" ("uuid" HASHTYPE(16 BYTE) PRIMARY KEY, "digest" HASHTYPE(16 BYTE), "tag_uuid" VARCHAR(16))');

    my $scan  = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
    my %types = map { $_ => $scan->db_map->field(devices => $_)->{orm_type} } qw/uuid digest tag_uuid/;
    is(\%types, {uuid => 'DBIx::QuickORM::Type::UUID', digest => undef, tag_uuid => undef}, "The scan gives a HASHTYPE(16 BYTE) field the UUID type by its name");

    my $row = $scan->insert(devices => {tag_uuid => 'ABCDEF0123456789'});
    like($row->field('uuid'), qr/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/, "so a row gets its key");
    is($scan->find(devices => $row->field('uuid'))->field('tag_uuid'), 'ABCDEF0123456789', "and is found by it");
    $dbh->do('DROP TABLE "devices"');
};

# When DBD::ODBC sends a long text in pieces, Exasol's driver stores the text of the statement's first run.
subtest long_text => sub {
    $db->connect->do('CREATE TABLE "reports" ("id" DECIMAL(18,0) IDENTITY PRIMARY KEY, "body" VARCHAR(2000000) UTF8)');
    my $reports = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1)->handle('reports');
    my $brief   = sub { sprintf '%d times U+%04X', length($_[0]), ord($_[0]) };
    my $stored  = sub { $brief->($reports->find($_[0]->field('id'), cache => 0)->field('body')) };

    my @bodies = map { $_ x 100_000 } qw/A B C/;
    my @rows   = map { $reports->insert({body => $_}) } @bodies;
    is([map { $stored->($_) } @rows], [map { $brief->($_) } @bodies], "Each insert stores its own text");

    $rows[$_]->update({body => $bodies[$_ - 1]}) for 0 .. 2;
    is([map { $stored->($_) } @rows], [map { $brief->($_) } @bodies[2, 0, 1]], "and so does each update");

    # Characters outside Latin-1 need more bytes. The last text is the longest that the column takes.
    for my $body ("\x{263a}" x 20_000, "\x{263b}" x 20_000, "\x{1F600}" x 2_000_000) {
        $rows[0]->update({body => $body});
        is($stored->($rows[0]), $brief->($body), $brief->($body));
    }
};

# Exasol's driver refuses a string that DBD::ODBC sends as Latin-1 bytes.
subtest latin1_text => sub {
    my $sql = qq{CREATE TABLE "folk" ("id" DECIMAL(18,0) IDENTITY PRIMARY KEY, "pr\xe9nom" VARCHAR(20) UTF8)};
    utf8::upgrade($sql);
    $db->connect->do($sql);
    my $folk = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1)->handle('folk');
    my $row  = $folk->insert({"pr\xe9nom" => "Ren\xe9"});
    $folk->insert_many([{"pr\xe9nom" => "Zo\xeb"}, {"pr\xe9nom" => "Andr\xe9"}], count => 1);
    is([map { $_->field("pr\xe9nom") } $folk->order_by('id')->all], ["Ren\xe9", "Zo\xeb", "Andr\xe9"], "Latin-1 text is stored, in a field with a Latin-1 name");
    $row->update({"pr\xe9nom" => "Andr\xe9"});
    is($folk->where({"pr\xe9nom" => "Andr\xe9"})->count, 2, "update() writes it and where() finds it");
};

subtest unsupported => sub {
    like(dies { $orm->temp_table({id => {db_type => 'INTEGER'}}) },              qr/^Exasol has no temporary tables/,           "temp_table() croaks");
    like(dies { $orm->temp_table(\'CREATE TABLE x (id INTEGER)', name => 'x') }, qr/^Exasol has no temporary tables/,           "even with SQL");
    like(dies { $orm->temp_view(\['SELECT "id" FROM "authors"']) },              qr/The Exasol dialect has no temporary views/, "temp_view() croaks");
};

subtest find_many    => sub { find_many_checks($db) };
subtest column_types => sub { column_type_checks($db) };
subtest listed_types => sub { listed_type_checks($db) };
subtest numbers      => sub { number_checks($db) };
subtest money        => sub { money_checks($db) };
subtest forks        => sub { fork_checks($db) };

subtest upsert => sub { upsert_checks($db, native => 1, identity => 'DECIMAL(18,0) IDENTITY PRIMARY KEY', unique => 0, race => 'collides') };

# Exasol takes the placeholders of the statement as text, so each value is cast to the type of its field.
subtest upsert_types => sub {
    my $dbh = $db->connect;
    $dbh->do('CREATE TABLE "merge_types" ("id" HASHTYPE(16 BYTE) PRIMARY KEY, "at" TIMESTAMP(9), "spot" GEOMETRY)');
    $dbh->do('CREATE TABLE "merge_big" ("id" DECIMAL(36,0) PRIMARY KEY, "name" VARCHAR(40))');
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);

    my %row = (id => '6f9619ff-8b86-d011-b42d-00c04fc964ff', at => '2026-01-02 03:04:05.123456789', spot => 'POINT (1 2)');
    is($orm->upsert(merge_types => \%row, data => 1, raw => 1),                       {%row, at => D()}, "a new row");
    is($orm->upsert(merge_types => {%row, spot => 'POINT (3 4)'}, data => 1)->{spot}, 'POINT (3 4)',     "a HASHTYPE key finds the stored row");
    is($orm->handle('merge_types')->count,                                            1,                 "one row");
    is($orm->upsert(merge_types => \%row, update => {spot => 'POINT (5 6)'}, data => 1)->{spot}, 'POINT (5 6)', "a GEOMETRY value given in update");

    # The rows of one MERGE must have the same types, which an sql() value can break.
    my @two = ({id => 'a' x 32, at => sql('CURRENT_TIMESTAMP')}, {id => 'b' x 32, at => '2026-01-01 10:00:00.123'});
    $orm->upsert_many(merge_types => \@two);
    is($orm->handle('merge_types')->count, 3, "sql() in one row and a plain value in another");

    my @ids = ('123456789012345678901234567890123456', '123456789012345678901234567890123457');
    $orm->upsert(merge_big => {id => $_, name => $_}) for @ids;
    is([map { $orm->find(merge_big => $_)->field('name') } @ids], \@ids, "two large keys that differ in the last digit are two rows");
};

done_testing;
