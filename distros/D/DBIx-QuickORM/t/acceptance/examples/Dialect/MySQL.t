# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Dialect/MySQL.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Test qw/do_for_all_dbs db_sets/;

# The examples that need no database.
{
    my $mysql = DBIx::QuickORM::Dialect->for_name('mysql');

    # quote_char
    {
        my $users = $mysql->quote_identifier('users');    # `users`

        is($users, '`users`', "backtick quoting");
    }

    # text_columns, text_from_db
    {
        my $dialect = $mysql;

        my @row = ("{\"name\":\"Zo\xC3\xAB\"}");
        $dialect->text_from_db(@row);                     # $row[0] is now "{\"name\":\"Zo\x{eb}\"}"

        is(\@row, ["{\"name\":\"Zo\x{eb}\"}"], "the JSON bytes decode in place");
    }

    # lock_select_sql
    {
        my $sql = $mysql->lock_select_sql(posts => 'SELECT `id` FROM `posts` WHERE `views` > ?');
        # 'SELECT `id` FROM `posts` WHERE `views` > ? FOR UPDATE'

        is($sql, 'SELECT `id` FROM `posts` WHERE `views` > ? FOR UPDATE', "the lock");
    }

    # session_isolation_level
    {
        my $start = $mysql->session_isolation_level;    # undef

        is($start, undef, "the level of a new session is not known");
    }

    # text_to_db
    {
        my $dialect = DBIx::QuickORM::Dialect::MySQL->new(dbd_mysql => 1);    # as for a DBD::mysql handle

        my @binds = ("caf\xE9");
        $dialect->text_to_db(@binds);                                         # with DBD::mysql, its internal bytes are now UTF-8

        ok(utf8::is_utf8($binds[0]), "the text is upgraded");
        is(\@binds, ["caf\xE9"], "and still the same text");
    }

    # bind_attrs
    {
        my $blob = $mysql->bind_attrs({affinity => 'binary'});                # {TYPE => SQL_BLOB}
        my $text = $mysql->bind_attrs({affinity => 'string'});                # undef

        is([$blob, $text], [{TYPE => DBI::SQL_BLOB()}, undef], "only a binary field has attributes");
    }

    # supports_returning_*
    {
        my $returning = $mysql->supports_returning_insert;                    # 0

        is([map { $mysql->$_ } qw/supports_returning_insert supports_returning_update supports_returning_delete/], [0, 0, 0], "no RETURNING");
        is($returning,                                                                                             0,         "none for INSERT");
    }

    # supports_isolation, supports_async
    {
        my $levels = $mysql->supports_isolation;                              # 1
        my $async  = $mysql->supports_async;                                  # 1

        is([$levels, $async], [1, 1], "both true");
    }

    # restates_isolation
    {
        my $always = $mysql->restates_isolation;                              # 0

        is($always, 0, "the level is stated only when the txn() call names it");
    }

    # session_isolation_sql
    {
        my @set = $mysql->session_isolation_sql('READ COMMITTED');
        # ('SET SESSION TRANSACTION ISOLATION LEVEL READ COMMITTED')

        is(\@set, ['SET SESSION TRANSACTION ISOLATION LEVEL READ COMMITTED'], "the session's level");
    }

    # having_uses_alias
    {
        my $alias = $mysql->having_uses_alias;    # 1

        is($alias, 1, "HAVING takes the alias");
    }

    # bind_limit
    {
        my $max = $mysql->bind_limit;             # 65535

        is($max, 65535, "the bind limit");
    }

    # byte_limit, as connecting to a server with a 64 MB packet sets it
    {
        my $dialect = DBIx::QuickORM::Dialect::MySQL->new(byte_limit => 32 * 1024 * 1024);

        my $bytes = $dialect->byte_limit;         # 33554432 with a 64 MB packet
        my $none  = $mysql->byte_limit;           # undef

        is($bytes, 33554432, "half the packet");
        is($none,  undef,    "none without a connection");
    }

    # datetime_format
    {
        my ($parser, $formatter) = $mysql->datetime_format;    # DateTime::Format::MySQL twice

        is([$parser, $formatter], ['DateTime::Format::MySQL', 'DateTime::Format::MySQL'], "the classes");
    }

    # db_type_map
    {
        my $time = $mysql->type_facts('timestamp')->{time};    # 'timestamptz'

        is($time, 'timestamptz', "an instant");
    }

    # async_prepare_attrs
    {
        my $attrs = $mysql->async_prepare_attrs;               # {mariadb_async => 1}

        is($attrs, {mariadb_async => 1}, "the async attributes");
    }

    # supports_temp_views, temp_ddl_transactional
    {
        my $views  = $mysql->supports_temp_views;              # 0
        my $undone = $mysql->temp_ddl_transactional;           # 0

        is([$views, $undone], [0, 0], "both false");
    }

    # identity_sql
    {
        my $sql = $mysql->identity_sql('posts', {name => 'id'}, 0);    # AUTO_INCREMENT

        is($sql, 'AUTO_INCREMENT', "auto-increment");
    }

    # create_enum_sql, enum_column
    {
        my @none = $mysql->create_enum_sql(post_status => ['draft', 'live']);    # ()

        my ($type, $check) = $mysql->enum_column('status', 'post_status', ['draft', 'live']);
        # "ENUM('draft', 'live')" and undef

        is(\@none, [],                       "no enum type is created");
        is($type,  q{ENUM('draft', 'live')}, "the column is an inline ENUM");
        is($check, undef,                    "with no check");
    }

    # fk_action_sql
    {
        my $ok = eval { $mysql->fk_action_sql('set default'); 1 };               # croaks

        ok(!$ok, "no SET DEFAULT");
    }

    # db_type_keys
    {
        my @keys = $mysql->db_type_keys;                                         # ('mysql', 'any_mysql', 'any')

        is(\@keys, ['mysql', 'any_mysql', 'any'], "MySQL's keys");
    }

    # quote_literal
    {
        my $text = $mysql->quote_literal("it's C:\\temp");                       # 'it\'s C:\\temp'

        is($text, q{'it\'s C:\\\\temp'}, "the quote and the backslash escaped");
    }

    # quote_binary
    {
        my $dbh;
        my $literal = $mysql->quote_binary($dbh, "\xDE\xAD");                    # X'dead'

        is($literal, q{X'dead'}, "a hex literal");
    }

    # index_using_sql
    {
        my $using = $mysql->index_using_sql('hash');                             # USING HASH

        is($using, 'USING HASH', "the type in upper case");
    }

    # native_error_kinds
    {
        my $kind = $mysql->error_kind(1062, 'HY000');                            # 'unique_violation'

        is($kind, 'unique_violation', "a native code");
    }

    # The native codes, checked entry by entry.
    {
        my $table = <<'        TABLE';
        1205                    lock_timeout           (lock wait timeout)
        1213                    deadlock
        1062, 1169, 1586        unique_violation       (duplicate key)
        1216, 1217, 1451, 1452  foreign_key_violation  (missing or still-referenced parent row)
        1048, 1364              not_null_violation     (NULL, or no value and no default)
        3819                    check_violation        (failed CHECK)
        TABLE

        my %want;
        for my $line (grep { m/\S/ } split m/\n/, $table) {
            my ($codes, $kind) = $line =~ m/^\s*([\d, ]+?)\s{2,}(\w+)/ or die "bad line '$line'";
            $want{$_} = $kind for split m/,\s*/, $codes;
        }
        is($mysql->native_error_kinds, \%want, "the table lists every native code MySQL maps");
    }

    # drop_sql
    {
        my @sql = $mysql->drop_sql('busy', 'table', undef, temp => 1);    # ('DROP TEMPORARY TABLE `busy`')

        is(\@sql, ['DROP TEMPORARY TABLE `busy`'], "a temporary drop");
    }

    # field_facts
    {
        my $count = $mysql->field_facts('int(11) unsigned');              # no size
        my $title = $mysql->field_facts('varchar(255)');                  # size 255

        is($count,         {db_type => 'int(11) unsigned', type => 'int', affinity => 'numeric'}, "a display width is not a size");
        is($title->{size}, 255,                                                                   "a length is");
    }
}

# Both families connect through DBD::MariaDB, and the server picks the dialect.
my %family = map { $_->{name} => $_->{family} } grep { $_->{family} eq 'MySQL' || $_->{family} eq 'MariaDB' } db_sets();
local $ENV{QORM_TEST_SETS} = join ',' => sort keys %family;

# Run them only where such a set is available: an empty QORM_TEST_SETS means every set.
%family and do_for_all_dbs {
    my ($db, $set) = @_;
    my $want = "DBIx::QuickORM::Dialect::$set->{family}";
    my $dbh  = $db->connect;

    # SYNOPSIS
    # this class, or MariaDB for a MariaDB server
    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);

    my $mysql = DBIx::QuickORM::Dialect->for_name('mysql');

    isa_ok($dialect, [$want], "the dialect for the server");

    # async_ready, async_result, cancel_async
    {
        my $sth = $dbh->prepare('SELECT 1', $dialect->async_prepare_attrs);
        $sth->execute;
        $dialect->async_result($dbh, $sth);
        my ($one) = $sth->fetchrow_array;

        is($one, 1, "the async result");
    }

    # dialect_for_dbh
    {
        my $class = DBIx::QuickORM::Dialect::MySQL->dialect_for_dbh($dbh);
        # DBIx::QuickORM::Dialect::MariaDB on a MariaDB server

        is($class, $want, "the class for the server");
    }

    # supports_upsert, upsert_sql, upsert_value_sql
    {
        $dbh->do("CREATE TABLE users (id INTEGER NOT NULL PRIMARY KEY, email VARCHAR(100) UNIQUE, name VARCHAR(100))");
        $dbh->do("CREATE TABLE posts (id INTEGER NOT NULL PRIMARY KEY, user_id INTEGER REFERENCES users (id), title VARCHAR(100))");
        my $orm = DBIx::QuickORM->new(dbh => $dbh);

        my $map    = $orm->connection->db_map;
        my $native = $mysql->supports_upsert($map->table_ref('users'), $map, []);    # 1

        is($native, 1, "ON DUPLICATE KEY UPDATE");

        my $users = $orm->connection->db_map->table_ref('users');
        my $sql   = $mysql->upsert_sql($users, ['email'], [['name', $mysql->upsert_value_sql('name')]]);
        # AS _qorm_new ON DUPLICATE KEY UPDATE `name` = _qorm_new.`name`

        my $none = $mysql->upsert_sql($users, ['email'], []);                        # AS _qorm_new ON DUPLICATE KEY UPDATE `id` = `users`.`id`

        is($sql,  'AS _qorm_new ON DUPLICATE KEY UPDATE `name` = _qorm_new.`name`', "the clause");
        is($none, 'AS _qorm_new ON DUPLICATE KEY UPDATE `id` = `users`.`id`',       "the clause with no updates");

        $dbh->do("DROP TABLE $_") for qw/posts users/;                               # later examples scan the database
    }

    # upsert_any_key
    {
        my $any = $mysql->upsert_any_key;                                            # 1

        is($any, 1, "the clause fires on any unique key");
    }

    # namespace
    {
        my $ns = $dialect->namespace($dbh);                                          # the database the DSN selects

        is($ns, ($dbh->selectrow_array('SELECT DATABASE()'))[0], "the selected database");
    }

    # scan_cache_key
    {
        my $key = $dialect->scan_cache_key($dbh, $dialect->namespace($dbh));

        ok(defined($key), "a key");
    }

    # init_session
    {
        $dialect->init_session($dbh, 'UTC');

        my ($zone) = $dbh->selectrow_array('SELECT @@session.time_zone');    # '+00:00'
        my ($mode) = $dbh->selectrow_array('SELECT @@session.sql_mode');     # ends in NO_AUTO_VALUE_ON_ZERO

        is($zone, '+00:00', "UTC as an offset");
        like($mode, qr/\bNO_AUTO_VALUE_ON_ZERO\b/, "0 is an ordinary key value");
    }

    # release_inherited
    {
        my $pid = fork // die "Could not fork: $!";
        unless ($pid) {
            $dialect->release_inherited($dbh);
            exit 0;
        }
        waitpid($pid, 0);

        is($?,                                     0, "the child exited cleanly");
        is(($dbh->selectrow_array('SELECT 1'))[0], 1, "the parent's session survived the child");
    }

    # pk_sql
    {
        $dbh->do('CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT)');

        my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh, undef));    # [['notes', 'id']]

        is($rows, [['notes', 'id']], "the table's key");
    }

    # scan_temp
    {
        $dbh->do('CREATE TEMPORARY TABLE scratch (id INTEGER PRIMARY KEY, title TEXT)');

        my $scratch = $dialect->scan_temp($dbh, 'scratch');                    # its record, with temp => 1

        like($scratch, {temp => 1, pk => ['id'], fields => {title => {type => 'text'}}}, "the temporary table's record");
    }

};

done_testing;
