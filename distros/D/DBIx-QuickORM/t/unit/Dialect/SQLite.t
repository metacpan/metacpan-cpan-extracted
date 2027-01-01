# Test origin: AI
use Test2::V0;

use DBD::SQLite::Constants qw/DBD_SQLITE_STRING_MODE_UNICODE_STRICT/;

use DBIx::QuickORM::Dialect::SQLite;

my $D = 'DBIx::QuickORM::Dialect::SQLite';

isa_ok($D, ['DBIx::QuickORM::Dialect'], "Inherits the defaults");
is($D->namespace(undef),                                                                                                   'main',                          "The namespace is always main");
is($D->quote_char,                                                                                                         '`',                             "Names are quoted with backticks, since SQLite reads an unknown name in double quotes as a string");
is($D->quote_identifier('a`b"c'),                                                                                          '`a``b"c`',                      "A backtick inside the name is doubled, a double quote is not");
is([map { $D->$_ } qw/supports_savepoints supports_returning_insert supports_returning_update supports_returning_delete/], [1, 1, 1, 1],                    "Savepoints and RETURNING everywhere");
is($D->bind_limit,                                                                                                         32766,                           "SQLite's limit since 3.32.0");
is([$D->datetime_format],                                                                                                  ['DateTime::Format::Pg', undef], "DateTime::Format::Pg parses dates; no formatter, so the type formats them");

like(dies { $D->check_isolation('SERIALIZABLE') }, qr/^The SQLite dialect cannot set a transaction isolation level/, "No isolation level");
is($D->supports_isolation, 0, "and supports_isolation says so");

my @sql;
my $dbh = mock {} => (add => [do => sub { push @sql => $_[1]; 1 }]);
$D->init_session($dbh, 'America/New_York');
is(\@sql,                                ['PRAGMA foreign_keys = ON'],          "Foreign keys are turned on, the only SQL sent");
is($dbh->{sqlite_string_mode},           DBD_SQLITE_STRING_MODE_UNICODE_STRICT, "Strict Unicode string mode, and no session time zone set");
is($dbh->{sqlite_extended_result_codes}, 1,                                     "Extended result codes");

my $id = {name => 'id', db_type => 'integer', identity => 1};
is($D->identity_sql('t', $id, 1), undef, "An identity that is the inline integer primary key needs no clause");
is($D->identity_sql('t', $id, 0), undef, "nor does any other, which a trigger numbers");

subtest numbered_by_trigger => sub {
    my $spec = {
        columns => [
            {name => 'id',  db_type => 'text'},
            {name => 'ord', db_type => 'integer', identity => 1, unique => 1},
        ],
        pk => ['id'],
    };
    is(
        [$D->create_table_sql('runs', $spec)],
        [
            'CREATE TABLE `runs_ord_seq_34b4440c` (`n` integer PRIMARY KEY AUTOINCREMENT)',
            'CREATE TABLE `runs` (`id` text, `ord` integer UNIQUE, PRIMARY KEY (`id`))',
            'CREATE TRIGGER `runs_ord_identity_34b4440c` AFTER INSERT ON `runs` FOR EACH ROW WHEN NEW.`ord` IS NULL BEGIN INSERT INTO `runs_ord_seq_34b4440c` (`n`) VALUES (NULL); UPDATE `runs` SET `ord` = last_insert_rowid() WHERE rowid = NEW.rowid; DELETE FROM `runs_ord_seq_34b4440c`; END',
        ],
        "A helper table, the table, then the trigger that numbers it"
    );

    my @temp = $D->create_table_sql('runs', $spec, temp => 1);
    like($temp[0], qr/^CREATE TEMPORARY TABLE `runs_ord_seq_34b4440c`/,        "A temporary table gets a temporary helper");
    like($temp[2], qr/^CREATE TEMPORARY TRIGGER `runs_ord_identity_34b4440c`/, "and a temporary trigger");
    is([$D->drop_sql('runs', 'table', $spec, temp => 1)], ['DROP TABLE `runs`', 'DROP TABLE `runs_ord_seq_34b4440c`'], "Dropping it drops the helper too");
    is([$D->drop_sql('runs', 'table', undef, temp => 1)], ['DROP TABLE `runs`'],                                       "Without a spec only the table");

    my $helper = $D->identity_helper_table('runs', 'ord');
    is($helper,                                  'runs_ord_seq_34b4440c',                                            "identity_helper_table() names the helper table");
    is(($D->create_table_sql('runs', $spec))[0], qq{CREATE TABLE `$helper` (`n` integer PRIMARY KEY AUTOINCREMENT)}, "the one create_table_sql() makes");

    my $pretty = ($D->create_table_sql('runs', $spec, pretty => 1))[2];
    is($pretty, <<'    SQL' =~ s/^ {4}//mgr =~ s/\n\z//r, "Pretty SQL puts the trigger's statements on their own lines");
    CREATE TRIGGER `runs_ord_identity_34b4440c` AFTER INSERT ON `runs`
    FOR EACH ROW WHEN NEW.`ord` IS NULL
    BEGIN
        INSERT INTO `runs_ord_seq_34b4440c` (`n`) VALUES (NULL);
        UPDATE `runs` SET `ord` = last_insert_rowid() WHERE rowid = NEW.rowid;
        DELETE FROM `runs_ord_seq_34b4440c`;
    END
    SQL

    my $clash = sub { my ($t, $c) = @_; my @sql = $D->create_table_sql($t, {columns => [{name => $c, db_type => 'integer', identity => 1}]}); [$sql[0], $sql[2] =~ m/^(CREATE TRIGGER `[^`]+`)/] };
    is($clash->('run',   'x_ord'), ['CREATE TABLE `run_x_ord_seq_085aa726` (`n` integer PRIMARY KEY AUTOINCREMENT)', 'CREATE TRIGGER `run_x_ord_identity_085aa726`'], "The names end with a hash of the table and column");
    is($clash->('run_x', 'ord'),   ['CREATE TABLE `run_x_ord_seq_b1a19e8c` (`n` integer PRIMARY KEY AUTOINCREMENT)', 'CREATE TRIGGER `run_x_ord_identity_b1a19e8c`'], "so a pair that joins to the same text gets other names");

    my $rowid = {columns => [{%$id}], pk => ['id']};
    is(scalar(my @one = $D->create_table_sql('t', $rowid)), 1, "The rowid alias needs no trigger");

    like(dies { $D->create_table_sql('t', {columns => [{name => 'id', db_type => 'bigint', identity => 1}], pk => ['id']}) }, qr/^SQLite cannot number the identity column 'id', because an identity column in a primary key must be the key's only column, with the db_type 'integer' at /, "An identity key that is not the rowid alias croaks");
    like(dies { $D->create_table_sql('t', {columns => [{name => 'n', db_type => 'integer', identity => 1, not_null => 1}]}) }, qr/^SQLite numbers the identity column 'n' with a trigger after the row goes in, so it cannot be NOT NULL at /, "and so does a NOT NULL one");
};

my %kinds = (5 => 'lock_timeout', 517 => 'lock_timeout', 6 => 'lock_timeout', 2067 => 'unique_violation', 1555 => 'unique_violation', 787 => 'foreign_key_violation', 1299 => 'not_null_violation', 275 => 'check_violation');
is($D->error_kind($_, 'S1000', 'text'), $kinds{$_}, "native $_ is $kinds{$_}") for sort keys %kinds;
is($D->error_kind(19, 'S1000', 'text'), undef,      "A plain SQLITE_CONSTRAINT has no kind");

my %affinity = (
    'INT'              => 'numeric',
    'BIGINT UNSIGNED'  => 'numeric',
    'POINT'            => 'numeric',    # INT inside
    'VARCHAR(10)'      => 'string',
    'CLOB'             => 'string',
    'TEXT'             => 'string',
    'BLOB'             => 'binary',
    ''                 => 'binary',
    'DOUBLE PRECISION' => 'numeric',
    'FLOAT'            => 'numeric',
    'DATE'             => 'string',
    'BOOLEAN'          => 'boolean',
    'JSON'             => 'string',
    'WHATEVER'         => 'numeric',
);
is($D->new->affinity($_),    $affinity{$_},                                     "affinity of '$_'") for sort keys %affinity;
is($D->new->field_facts(''), {db_type => '', type => '', affinity => 'binary'}, "A field with no declared type");

my $file = mock {Active => 1} => (add => [sqlite_db_filename => sub { '/tmp/x.db' }]);
my $mem  = mock {Active => 1} => (add => [sqlite_db_filename => sub { '' }]);
is($D->supports_second_connection($file), 1, "A database file can be opened by a second connection");
is($D->supports_second_connection($mem),  0, "an in-memory database cannot");

my $closed_file = mock {Active => 0, private_quickorm_db_file => '/tmp/x.db'};
my $closed_mem  = mock {Active => 0, private_quickorm_db_file => ''};
my $closed_raw  = mock {Active => 0};
is($D->supports_second_connection($closed_file), 1, "A closed handle uses the file name recorded by init_session()");
is($D->supports_second_connection($closed_mem),  0, "a recorded empty name is in-memory");
is($D->supports_second_connection($closed_raw),  0, "and a closed handle with no record counts as in-memory");

subtest upsert => sub {
    my $t = {name => 'users', pk => ['id']};
    is($D->supports_upsert($t,               undef, []), 1, "SQLite has ON CONFLICT DO UPDATE");
    is($D->supports_upsert({%$t, view => 1}, undef, []), 0, "A view takes the composed path");
};

done_testing;
