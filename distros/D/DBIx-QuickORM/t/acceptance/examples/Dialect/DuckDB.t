# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Dialect/DuckDB.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Test qw/do_for_all_dbs db_sets/;

# The examples that need no database.
{
    my $duckdb = DBIx::QuickORM::Dialect->for_name('duckdb');

    # supports_savepoints
    {
        my $nests = $duckdb->supports_savepoints;    # 0

        is($nests, 0, "no savepoints");
    }

    # bind_limit
    {
        my $max = $duckdb->bind_limit;               # 7000

        is($max, 7000, "the bind limit");
    }

    # identity_sql
    {
        my $default = $duckdb->identity_sql('drafts', {name => 'id'}, 0);
        # DEFAULT nextval('drafts_id_seq_6d86f120')

        is($default, q{DEFAULT nextval('drafts_id_seq_6d86f120')}, "a default from the table's sequence");
    }

    # generated_sql
    {
        my $sql = $duckdb->generated_sql('views * 2');    # GENERATED ALWAYS AS (views * 2) VIRTUAL

        is($sql, 'GENERATED ALWAYS AS (views * 2) VIRTUAL', "a virtual column");
    }

    # fk_action_sql, add_foreign_key_sql
    {
        my $ok = eval { $duckdb->fk_action_sql('cascade'); 1 };    # croaks

        ok(!$ok, "no foreign key actions");
    }

    # extension_sql
    {
        my @sql = $duckdb->extension_sql('json');                  # ('INSTALL "json"', 'LOAD "json"')

        is(\@sql, ['INSTALL "json"', 'LOAD "json"'], "install, then load");
    }

    # quote_binary
    {
        my $dbh;
        my $literal = $duckdb->quote_binary($dbh, "\xDE\xAD");     # '\xDE\xAD'::BLOB

        is($literal, q{'\xDE\xAD'::BLOB}, "a blob literal");
    }
}

my @names = map { $_->{name} } grep { $_->{family} eq 'DuckDB' } db_sets();
local $ENV{QORM_TEST_SETS} = join ',' => @names;

@names and do_for_all_dbs {
    my ($db) = @_;
    my $dbh = $db->connect;

    # SYNOPSIS
    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for DBD::DuckDB

    my $duckdb = DBIx::QuickORM::Dialect->for_name('duckdb');

    isa_ok($dialect, ['DBIx::QuickORM::Dialect::DuckDB'], "the dialect for DBD::DuckDB");

    # supports_upsert
    {
        $dbh->do("CREATE TABLE users (id INTEGER NOT NULL PRIMARY KEY, email VARCHAR(100) UNIQUE, name VARCHAR(100))");
        $dbh->do("CREATE TABLE posts (id INTEGER NOT NULL PRIMARY KEY, user_id INTEGER REFERENCES users (id), title VARCHAR(100))");
        my $orm = DBIx::QuickORM->new(dbh => $dbh);

        my $map   = $orm->connection->db_map;
        my $posts = $duckdb->supports_upsert($map->table_ref('posts'), $map, [['title', 'excluded."title"']]);    # 1
        my $users = $duckdb->supports_upsert($map->table_ref('users'), $map, [['name',  'excluded."name"']]);     # 0, posts references users
        my $kept  = $duckdb->supports_upsert($map->table_ref('users'), $map, []);                                 # 1

        is([$posts, $users, $kept], [1, 0, 1], "DO UPDATE only on a table nothing references");

        # update_returning_refused
        my $refused = $duckdb->update_returning_refused($map->table_ref('users'), $map);                          # 1, posts references users

        is($refused, 1, "UPDATE ... RETURNING is refused on a referenced table");
    }

    # supports_second_connection
    {
        my $shared = $dialect->supports_second_connection($dbh);                                                  # 0

        is($shared, 0, "no second connection");
    }

    # drop_sql
    {
        my $spec = {
            columns => [
                {
                    name     => 'id',
                    db_type  => 'integer',
                    identity => 1,
                },
            ],
            pk => ['id'],
        };

        $dbh->do($_) for $dialect->create_table_sql('drafts', $spec, temp => 1);    # the sequence, then the table

        my @drop = $dialect->drop_sql('drafts', 'table', $spec, temp => 1);
        # ('DROP TABLE "drafts"', 'DROP SEQUENCE "drafts_id_seq_6d86f120"')
        $dbh->do($_) for @drop;

        is(\@drop, ['DROP TABLE "drafts"', 'DROP SEQUENCE "drafts_id_seq_6d86f120"'], "the table, then its sequence");
    }

    # scan_cache_key
    {
        my $key = $dialect->scan_cache_key($dbh, $dialect->namespace($dbh));        # undef for an in-memory database

        my ($path) = $dbh->selectrow_array('SELECT path FROM duckdb_databases() WHERE database_name = current_database()');
        is(defined($key), !!length($path // ''), "a key only for a database file");
    }

    # init_session
    {
        $dialect->init_session($dbh, 'UTC');

        my ($zone) = $dbh->selectrow_array(q{SELECT current_setting('TimeZone')});    # 'UTC'

        is($zone, 'UTC', "the session's time zone");
    }

    # text_from_db
    {
        my @row = ("caf\xC3\xA9", 'plain', undef);
        $dialect->text_from_db(@row);                                                 # $row[0] is now "caf\x{e9}"

        is(\@row, ["caf\x{e9}", 'plain', undef], "decoded in place");
    }

    # text_to_db
    {
        my @binds = ("caf\xE9");
        $dialect->text_to_db(@binds);                                                 # its internal bytes are now UTF-8

        ok(utf8::is_utf8($binds[0]), "upgraded");
        is($binds[0], "caf\x{e9}", "the same characters");
    }

    # error_kind
    {
        local $dbh->{PrintError} = 0;

        $dbh->do('CREATE TEMPORARY TABLE notes (body TEXT NOT NULL)');

        eval { $dbh->do('INSERT INTO notes VALUES (NULL)') };
        my $kind = $dialect->error_kind($dbh->err, $dbh->state, $dbh->errstr);    # 'not_null_violation'

        is($kind, 'not_null_violation', "the kind, from the message");
    }

    # pk_sql
    {
        $dbh->do('CREATE TEMPORARY TABLE scratch (id INTEGER PRIMARY KEY, title TEXT)');

        my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh, 'scratch'));    # [['scratch', 'id']]

        is($rows, [['scratch', 'id']], "the temporary table's key");
    }

    # unique_index_sql
    {
        $dbh->do('CREATE TEMPORARY TABLE tags (label TEXT)');
        $dbh->do('CREATE UNIQUE INDEX tags_label ON tags (label)');

        my $rows = $dbh->selectall_arrayref($dialect->unique_index_sql($dbh, 'tags'));    # [['tags', 'tags_label', q{['"label"']}]]

        is($rows, [['tags', 'tags_label', q{['"label"']}]], "the unique index");
    }
};

# bind_attrs
{
    my $duckdb = DBIx::QuickORM::Dialect->for_name('duckdb');
    my $attrs  = $duckdb->bind_attrs({type => 'varchar', affinity => 'string'});    # {TYPE => SQL_VARCHAR}

    my $pick  = $duckdb->bind_attrs({type => 'bigint', affinity => 'numeric'});
    my $large = $pick->('9007199254740993');                                        # {TYPE => SQL_VARCHAR}
    my $other = $pick->('2.4');                                                     # undef
    is([$large, $other], [{TYPE => DBI::SQL_VARCHAR()}, undef], "A whole number goes as text, a fraction does not");

    is($attrs, {TYPE => DBI::SQL_VARCHAR()}, "text binds as text");
}

done_testing;
