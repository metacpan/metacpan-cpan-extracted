# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Dialect/SQLite.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Test qw/do_for_all_dbs db_sets/;

# The examples that need no database.
{
    my $sqlite = DBIx::QuickORM::Dialect->for_name('sqlite');

    # quote_char
    {
        my $users = $sqlite->quote_identifier('users');    # `users`

        is($users, '`users`', "backtick quoting");
    }

    # unsupported
    {
        my $old = DBIx::QuickORM::Dialect->for_name('sqlite', '3.34');
        my $why = $old->unsupported;                                     # 'QuickORM needs SQLite 3.35 or later for RETURNING, found 3.34.0'

        is($why, 'QuickORM needs SQLite 3.35 or later for RETURNING, found 3.34.0', "too old");
    }

    # datetime_format
    {
        my ($parser, $formatter) = $sqlite->datetime_format;             # ('DateTime::Format::Pg', undef)

        is([$parser, $formatter], ['DateTime::Format::Pg', undef], "a parser and no formatter");
    }

    # bind_limit
    {
        my $max = $sqlite->bind_limit;                                   # 32766

        is($max, 32766, "SQLite's limit since 3.32.0");
    }

    # identity_sql
    {
        my $field = {
            name     => 'id',
            db_type  => 'integer',
            identity => 1,
        };

        my $none = $sqlite->identity_sql('drafts', $field, 1);    # undef: `id` integer PRIMARY KEY is enough

        is($none, undef, "no clause for the inline integer key");
    }

    # create_table_sql and drop_sql
    {
        my $spec = {
            columns => [
                {
                    name    => 'id',
                    db_type => 'text',
                },
                {
                    name     => 'ord',
                    db_type  => 'integer',
                    identity => 1,
                },
            ],
            pk => ['id'],
        };

        my @sql = $sqlite->create_table_sql('runs', $spec, pretty => 1);

        my @want = split m/\n\n(?=CREATE)/, <<'        SQL' =~ s/^        //gmr =~ s/\n+\z//r;
        CREATE TABLE `runs_ord_seq_34b4440c` (`n` integer PRIMARY KEY AUTOINCREMENT)

        CREATE TABLE `runs` (
            `id`     text,

            `ord`    integer,

            PRIMARY KEY (`id`)
        )

        CREATE TRIGGER `runs_ord_identity_34b4440c` AFTER INSERT ON `runs`
        FOR EACH ROW WHEN NEW.`ord` IS NULL
        BEGIN
            INSERT INTO `runs_ord_seq_34b4440c` (`n`) VALUES (NULL);
            UPDATE `runs` SET `ord` = last_insert_rowid() WHERE rowid = NEW.rowid;
            DELETE FROM `runs_ord_seq_34b4440c`;
        END
        SQL
        is(\@sql, \@want, "the helper table, the table, and the trigger");

        my @drop = $sqlite->drop_sql('runs', 'table', $spec, temp => 1);    # ('DROP TABLE `runs`', 'DROP TABLE `runs_ord_seq_34b4440c`')

        is(\@drop, ['DROP TABLE `runs`', 'DROP TABLE `runs_ord_seq_34b4440c`'], "dropping drops the helper too");
    }

    # identity_helper_table
    {
        my $helper = $sqlite->identity_helper_table('runs', 'ord');         # 'runs_ord_seq_34b4440c'

        is($helper, 'runs_ord_seq_34b4440c', "the helper table's name");
    }

    # quote_binary
    {
        my $dbh;
        my $literal = $sqlite->quote_binary($dbh, "\xDE\xAD");              # X'dead'

        is($literal, q{X'dead'}, "a blob literal");
    }

    # setting_sql
    {
        my $sql = $sqlite->setting_sql(busy_timeout => 5000);               # PRAGMA busy_timeout = 5000

        is($sql, 'PRAGMA busy_timeout = 5000', "a pragma");
    }

    # rowid_alias
    {
        my $spec = {
            pk      => ['id'],
            columns => [
                {
                    name    => 'id',
                    db_type => 'integer',
                },
            ],
        };

        my $rowid = $sqlite->rowid_alias($spec);    # 'id'

        is($rowid, 'id', "the integer primary key is the row id");
    }

    # create_enum_sql, enum_column
    {
        my @none = $sqlite->create_enum_sql(post_status => ['draft', 'live']);    # ()

        my ($type, $check) = $sqlite->enum_column('status', 'post_status', ['draft', 'live']);
        # 'text' and q{`status` IN ('draft', 'live')}

        is(\@none, [],                               "no enum type is created");
        is($type,  'text',                           "the column is text");
        is($check, q{`status` IN ('draft', 'live')}, "with a check");
    }

    # supports_early_fks, add_foreign_key_sql
    {
        my $early = $sqlite->supports_early_fks;                                  # 1

        is($early, 1, "a key may name a table that does not exist yet");

        my $ok = eval { $sqlite->add_foreign_key_sql(posts => {}); 1 };           # croaks

        ok(!$ok, "croaks");
    }

    # native_error_kinds
    {
        my $kind = $sqlite->error_kind(2067, undef);                              # 'unique_violation'

        is($kind, 'unique_violation', "an extended result code");
    }

    # The extended result codes, checked entry by entry.
    {
        my $table = <<'        TABLE';
        SQLITE_BUSY (5) and its extended codes    lock_timeout
        SQLITE_LOCKED (6) and its extended codes  lock_timeout
        SQLITE_CONSTRAINT_UNIQUE (2067)           unique_violation
        SQLITE_CONSTRAINT_PRIMARYKEY (1555)       unique_violation
        SQLITE_CONSTRAINT_FOREIGNKEY (787)        foreign_key_violation
        SQLITE_CONSTRAINT_NOTNULL (1299)          not_null_violation
        SQLITE_CONSTRAINT_CHECK (275)             check_violation
        TABLE

        my $kinds = $sqlite->native_error_kinds;
        my @lines = grep { m/\S/ } split m/\n/, $table;
        is(scalar(@lines), 7, "every row");
        for my $line (@lines) {
            my ($code, $kind) = $line =~ m/\((\d+)\).*\s(\w+)\s*$/ or die "bad line '$line'";
            is($kinds->{$code}, $kind, "code $code is $kind");
        }
        is($kinds->{$_}, 'lock_timeout', "the extended busy or locked code $_ too") for 261, 517, 773, 262, 518;
    }

    # error_kind
    {
        my $restrict = $sqlite->error_kind(1811, undef, 'FOREIGN KEY constraint failed');    # 'foreign_key_violation'
        my $trigger  = $sqlite->error_kind(1811, undef, 'this row must stay');               # undef

        is([$restrict, $trigger], ['foreign_key_violation', undef], "the message tells ON DELETE RESTRICT from a trigger's error");
    }

    # affinity
    {
        my $string = $sqlite->affinity('VARCHAR(20)');    # 'string'
        my $binary = $sqlite->affinity('');               # 'binary'
        my $known  = $sqlite->affinity('boolean');        # 'boolean', from the inherited lookup
        my $other  = $sqlite->affinity('geometry');       # 'numeric'

        is([$string, $binary, $known, $other], ['string', 'binary', 'boolean', 'numeric'], "the affinities");
    }

    # SQLite's affinity rules, checked rule by rule.
    {
        my $table = <<'        TABLE';
        INT                 numeric
        CHAR, CLOB, TEXT    string
        BLOB, or no type    binary
        REAL, FLOA, DOUB    numeric
        TABLE

        for my $line (grep { m/\S/ } split m/\n/, $table) {
            my ($names, $affinity) = $line =~ m/^\s*(.+?)\s{2,}(\w+)\s*$/ or die "bad line '$line'";
            for my $name (split m/,\s*/, $names) {
                my $type = $name eq 'or no type' ? '' : $name;
                is($sqlite->affinity($type), $affinity, "'$type' is $affinity");
            }
        }
    }
}

my @names = map { $_->{name} } grep { $_->{family} eq 'SQLite' } db_sets();
local $ENV{QORM_TEST_SETS} = join ',' => @names;

@names and do_for_all_dbs {
    my ($db) = @_;
    my $dbh = $db->connect;

    # SYNOPSIS
    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for DBD::SQLite

    my $sqlite = DBIx::QuickORM::Dialect->for_name('sqlite');

    isa_ok($dialect, ['DBIx::QuickORM::Dialect::SQLite'], "the dialect for DBD::SQLite");

    my $in_memory = !length($dbh->sqlite_db_filename // '');

    # namespace
    {
        my $ns = $dialect->namespace($dbh);    # 'main'

        is($ns, 'main', "always main");
    }

    # init_session
    {
        $dialect->init_session($dbh, 'UTC');

        my ($enforced) = $dbh->selectrow_array('PRAGMA foreign_keys');    # 1

        is($enforced, 1, "foreign keys enforced");
    }

    # supports_upsert
    {
        $dbh->do("CREATE TABLE users (id INTEGER NOT NULL PRIMARY KEY, email VARCHAR(100) UNIQUE, name VARCHAR(100))");
        $dbh->do("CREATE TABLE posts (id INTEGER NOT NULL PRIMARY KEY, user_id INTEGER REFERENCES users (id), title VARCHAR(100))");
        my $orm = DBIx::QuickORM->new(dbh => $dbh);

        my $map    = $orm->connection->db_map;
        my $native = $sqlite->supports_upsert($map->table_ref('users'), $map, []);    # 1

        is($native, 1, "ON CONFLICT");
    }

    # supports_second_connection
    {
        my $shared = $dialect->supports_second_connection($dbh);                      # 0 for an in-memory database

        is($shared, $in_memory ? 0 : 1, "only a database file");
    }

    # scan_cache_key
    {
        my $key = $dialect->scan_cache_key($dbh, 'main');                             # undef for an in-memory database

        is(defined($key), !$in_memory, "a key only for a database file");
    }

    # identity_helper_table, raising the counter
    {
        my $spec = {
            columns => [
                {
                    name    => 'id',
                    db_type => 'text',
                },
                {
                    name     => 'ord',
                    db_type  => 'integer',
                    identity => 1,
                },
            ],
            pk => ['id'],
        };
        $dbh->do($_) for $dialect->create_table_sql('runs', $spec, temp => 1);
        $dbh->do(q{INSERT INTO "runs" ("id", "ord") VALUES ('loaded', 40)});

        my $helper = $sqlite->identity_helper_table('runs', 'ord');

        my $h = $dbh->quote_identifier($helper);
        my ($max) = $dbh->selectrow_array('SELECT MAX("ord") FROM "runs"');
        $dbh->do(qq{INSERT INTO $h ("n") VALUES (?)}, undef, $max);
        $dbh->do(qq{DELETE FROM $h});

        $dbh->do(q{INSERT INTO "runs" ("id") VALUES ('next')});
        my ($next) = $dbh->selectrow_array(q{SELECT "ord" FROM "runs" WHERE "id" = 'next'});
        is($next, 41, "the next row is numbered after the loaded one");
    }

    # pk_sql
    {
        $dbh->do('CREATE TEMPORARY TABLE scratch (id INTEGER PRIMARY KEY, title TEXT)');

        my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh, 'scratch'));    # [['scratch', 'id']]

        is($rows, [['scratch', 'id']], "the temporary table's key");
    }
};

done_testing;
