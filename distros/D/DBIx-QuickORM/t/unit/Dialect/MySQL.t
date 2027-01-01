# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::StubConn;
use DBIx::QuickORM::Dialect::MySQL;

my $D = 'DBIx::QuickORM::Dialect::MySQL';

# A handle that records the SQL it is given and answers queries from %answers.
sub fake_dbh {
    my (%answers) = @_;
    my @sql;
    my $dbh = mock {} => (
        add => [
            do              => sub { push @sql => $_[1]; 1 },
            quote           => sub { "'$_[1]'" },
            selectrow_array => sub { push @sql => $_[1]; my $got = $answers{$_[1]}; ref($got) ? @$got : $got },
        ],
    );
    return ($dbh, \@sql);
}

subtest facts => sub {
    is($D->quote_char,                                                                                     '`',                                                    "Backtick quoting");
    is($D->quote_identifier('a`b'),                                                                        '`a``b`',                                               "Doubles a backtick inside the name");
    is([map { $D->$_ } qw/supports_returning_insert supports_returning_update supports_returning_delete/], [0, 0, 0],                                              "No RETURNING");
    is($D->supports_savepoints,                                                                            1,                                                      "Savepoints");
    is($D->bind_limit,                                                                                     65535,                                                  "Prepared statement placeholder limit");
    is([$D->datetime_format],                                                                              ['DateTime::Format::MySQL', 'DateTime::Format::MySQL'], "DateTime::Format::MySQL parses and formats dates");
    is($D->new->field_facts('timestamp')->{time},                                                          'timestamptz',                                          "TIMESTAMP stores an instant");
    is($D->new->field_facts('datetime')->{time},                                                           'timestamp',                                            "DATETIME does not");
};

subtest begin_root => sub {
    my $d    = $D->new;
    my $conn = DBIx::QuickORM::Test::StubConn->new;
    $d->begin_root($conn);
    $d->begin_root($conn, 'READ COMMITTED');
    is($conn->log, ['BEGIN (AutoCommit 1)', 'SET TRANSACTION ISOLATION LEVEL READ COMMITTED (AutoCommit 1)', 'BEGIN (AutoCommit 1)'], "BEGIN, after the next transaction's level when given one");

    is($D->supports_isolation, 1, "Levels can be set");
    like(dies { $D->check_isolation('SNAPSHOT') }, qr/^The MySQL dialect has no 'snapshot' isolation level/, "Another level croaks");
    is($D->session_isolation_level,                                                 undef,                                                      "A server may start sessions at any level");
    is([$D->session_isolation_sql('READ COMMITTED')],                               ['SET SESSION TRANSACTION ISOLATION LEVEL READ COMMITTED'], "The session's level");
    is(DBIx::QuickORM::Dialect->for_name('mysql')->_isolation_variable,             'transaction_isolation',                                    "The newest version holds the level in transaction_isolation");
    is(DBIx::QuickORM::Dialect->for_name('mysql', '5.7.19')->_isolation_variable,   'tx_isolation',                                             "and older ones in tx_isolation");
    is(DBIx::QuickORM::Dialect->for_name('mariadb', '11.1.1')->_isolation_variable, 'transaction_isolation',                                    "MariaDB has transaction_isolation from 11.1.1");
    is(DBIx::QuickORM::Dialect->for_name('mariadb', '11.0.6')->_isolation_variable, 'tx_isolation',                                             "and tx_isolation before");
};

subtest dialect_choice => sub {
    my $q = 'SELECT version(), @@max_allowed_packet';
    my ($dbh, $sql) = fake_dbh($q => ['8.4.0', 67108864]);
    is($D->dialect_for_dbh($dbh), $D,   "A MySQL server gets the MySQL dialect");
    is($sql,                      [$q], "decided by the server version");

    ($dbh, $sql) = fake_dbh($q => ['11.8.2-MariaDB-log', 16777216]);
    is([$D->_dialect_and_facts($dbh)], ['DBIx::QuickORM::Dialect::MariaDB', server_version => 11_008_002, byte_limit => 8388608, dbd_mysql => 0], "Connecting gets the dialect, the version, and half the packet size");
    is($sql,                           [$q],                                                                                                      "from one query");

    ($dbh, $sql) = fake_dbh($q => ['8.4.0', 1048576]);
    is({$D->_server_facts($dbh)}, {server_version => 8_004_000, byte_limit => 524288, dbd_mysql => 0}, "A given dialect reads the same facts");
    is($sql,                      [$q],                                                                "in the same query");

    ($dbh) = fake_dbh($q => ['8.4.0', undef]);
    is({$D->_server_facts($dbh)}->{byte_limit}, undef, "No packet size, no byte limit");

    is($D->byte_limit,                                   undef, "A dialect made without a connection has no byte limit");
    is($D->new(server_version => 8_004_000)->byte_limit, undef, "nor does one made by new()");

    ($dbh) = fake_dbh($q => ['8.4.11-11', 1048576]);
    is($D->dialect_for_dbh($dbh), $D, "Percona is MySQL");

    ($dbh) = fake_dbh($q => ['11.8.2-MariaDB-log', 1048576]);
    is($D->dialect_for_dbh($dbh), 'DBIx::QuickORM::Dialect::MariaDB', "A MariaDB server gets the MariaDB dialect");
};

subtest namespace => sub {
    my ($dbh, $sql) = fake_dbh('SELECT DATABASE()' => 'quickdb');
    is($D->namespace($dbh), 'quickdb', "The current database");
    ($dbh) = fake_dbh();
    is($D->namespace($dbh), undef, "undef when none is selected");
};

subtest namespace_and_scan_key => sub {
    my $key_sql = 'SELECT @@hostname, @@port, @@socket, CURRENT_USER(), CURRENT_ROLE()';
    my $both    = 'SELECT DATABASE(), @@hostname, @@port, @@socket, CURRENT_USER(), CURRENT_ROLE()';
    my $dialect = $D->new(server_version => 8_000_020);
    my @session = ('db1', 3306, undef, 'app@%', 'NONE');

    my $dbh = mock {Driver => {Name => 'MariaDB'}, Name => 'database=app', Username => 'app'} => (
        add => [selectrow_array => sub { $_[1] eq $both ? ('app', @session) : $_[1] eq $key_sql ? @session : () }],
    );
    my @got = $dialect->_namespace_and_scan_key($dbh);
    is(\@got, ['app', $dialect->scan_cache_key($dbh, 'app')], "Connecting reads the namespace and the same key as scan_cache_key()");

    my ($fake, $sql) = fake_dbh($both => 'app');
    $dialect->_namespace_and_scan_key($fake);
    is($sql, [$both], "in one query");

    ($fake, $sql) = fake_dbh();
    is([$dialect->_namespace_and_scan_key($fake)], [undef, undef], "No key without a database");

    {

        package My::Test::MySQLKey;
        our @ISA = ('DBIx::QuickORM::Dialect::MySQL');
        sub scan_cache_key { 'mine' }
    }
    ($fake, $sql) = fake_dbh('SELECT DATABASE()' => 'app');
    is([My::Test::MySQLKey->new(server_version => 8_000_020)->_namespace_and_scan_key($fake)], ['app', 'mine'],       "A subclass's scan_cache_key() is used");
    is($sql,                                                                                   ['SELECT DATABASE()'], "after namespace()");
};

subtest init_session => sub {
    my ($dbh, $sql) = fake_dbh();
    $D->init_session($dbh, 'UTC');
    is($sql,                              ["SET NAMES utf8mb4, time_zone = '+00:00', sql_mode = CONCAT_WS(',', NULLIF(\@\@session.sql_mode, ''), 'NO_AUTO_VALUE_ON_ZERO')"], "utf8mb4, UTC as an offset, and NO_AUTO_VALUE_ON_ZERO, in one statement");
    is($dbh->{private_DBIx_QuickORM_pid}, $$,                                                                                                                                "Records the owning pid");
    is($dbh->{mariadb_auto_reconnect},    0,                                                                                                                                 "Turns the driver's auto-reconnect off");

    ($dbh, $sql) = fake_dbh();
    $dbh->{Driver} = {Name => 'mysql'};
    $D->init_session($dbh, 'UTC');
    is([@{$dbh}{qw/mysql_auto_reconnect mysql_enable_utf8mb4 mariadb_auto_reconnect/}], [0, 1, undef], "On DBD::mysql, turns auto-reconnect off and UTF-8 on, under that driver's names");

    ($dbh, $sql) = fake_dbh();
    $D->init_session($dbh, 'Europe/Paris');
    is($sql->[-1], "SET NAMES utf8mb4, time_zone = 'Europe/Paris', sql_mode = CONCAT_WS(',', NULLIF(\@\@session.sql_mode, ''), 'NO_AUTO_VALUE_ON_ZERO')", "Other names are passed through");

    ($dbh, $sql) = fake_dbh();
    DBIx::QuickORM::Dialect->for_name('mysql')->init_session($dbh, 'UTC', 'READ COMMITTED');
    is($sql, ["SET NAMES utf8mb4, time_zone = '+00:00', sql_mode = CONCAT_WS(',', NULLIF(\@\@session.sql_mode, ''), 'NO_AUTO_VALUE_ON_ZERO'), transaction_isolation = 'READ-COMMITTED'"], "A level goes in the same statement");
    like(dies { $D->init_session((fake_dbh())[0], 'UTC', 'SNAPSHOT') }, qr/^The MySQL dialect has no 'snapshot' isolation level/, "A level the dialect lacks croaks");
};

subtest error_kind => sub {
    my %kinds = (
        1205 => 'lock_timeout',
        1213 => 'deadlock',
        1062 => 'unique_violation',
        1452 => 'foreign_key_violation',
        1451 => 'foreign_key_violation',
        1048 => 'not_null_violation',
        1364 => 'not_null_violation',
        3819 => 'check_violation',
    );
    is($D->error_kind($_,   'HY000', 'text'), $kinds{$_},              "native $_ is $kinds{$_}") for sort keys %kinds;
    is($D->error_kind(1213, '40001', 'text'), 'deadlock',              "The native code beats the SQLSTATE");
    is($D->error_kind(1146, '42S02', 'text'), undef,                   "An unknown code has no kind");
    is($D->error_kind(1146, '40001', 'text'), 'serialization_failure', "An unknown native code falls back to the SQLSTATE");
};

subtest release_inherited => sub {
    my $disconnects = 0;
    my $dbh         = mock {Active => 0} => (add => [disconnect => sub { $disconnects++ }]);
    $D->release_inherited($dbh);
    is($disconnects, 0, "An inactive handle is left alone");

    $dbh = mock {Active => 1, Warn => 1} => (add => [disconnect => sub { $disconnects++ }]);
    $D->release_inherited($dbh);
    is($disconnects, 1, "An active handle is disconnected");
    is($dbh->{Warn}, 0, "without warnings about the parent's statements");
};

subtest index_using_sql => sub {
    is($D->index_using_sql('btree'),          'USING BTREE',         "A named index type in upper case");
    is($D->index_using_sql(\'BTREE (n(10))'), 'USING BTREE (n(10))', "a reference's SQL as is");
};

subtest quote_literal => sub {
    my $handle = sub {
        my ($active) = @_;
        return mock {Active => $active} => (add => [quote => sub { "<$_[1]>" }]);
    };

    my $live = $handle->(1);
    is($D->new(dbh => $live)->quote_literal("it's"),        "<it's>",              "A dialect with a live handle quotes through it, so the session's SQL mode applies");
    is($D->new(dbh => $live)->quote_literal(undef),         'NULL',                "undef is NULL without asking the handle");
    is($D->new(dbh => $handle->(0))->quote_literal("it's"), q{'it\'s'},            "An inactive handle is not used");
    is($D->new->quote_literal("it's C:\\temp"),             q{'it\'s C:\\\\temp'}, "Without a handle it escapes as the default SQL mode does");
    is($D->quote_literal("it's"),                           q{'it\'s'},            "and so does the class");
};

subtest field_facts => sub {
    is($D->new->field_facts('int(11) unsigned'), {db_type => 'int(11) unsigned', type => 'int',     affinity => 'numeric'}, "An integer's display width is not a size");
    is($D->new->field_facts('tinyint(1)'),       {db_type => 'tinyint(1)',       type => 'tinyint', affinity => 'numeric'}, "Nor tinyint's");
    is($D->new->field_facts('varchar(20)'),      {db_type => 'varchar(20)', type => 'varchar', affinity => 'string', size => 20}, "Other sizes stay");
};

subtest json_text => sub {
    is([$D->text_columns({mariadb_type => [3, 245, 252, 245]}, {})], [1, 3], "The columns of driver type 245 (JSON) are text to decode");
    is([$D->text_columns({},                                   {})], [],     "None without type information");

    my @values = ("{\"n\":\"Zo\xC3\xAB\"}", "{\"n\":\"Zo\x{eb}\"}", undef);
    $D->text_from_db(@values);
    is($values[0], "{\"n\":\"Zo\x{eb}\"}", "UTF-8 bytes decode");
    is($values[1], "{\"n\":\"Zo\x{eb}\"}", "Characters stay as they are");
    is($values[2], undef,                  "undef stays undef");
};

subtest upsert => sub {
    my $t   = {name => 'users', pk => ['id']};
    my $new = DBIx::QuickORM::Dialect->for_name('mysql', '8.0.19');
    my $old = DBIx::QuickORM::Dialect->for_name('mysql', '8.0.18');
    is($new->supports_upsert($t, undef, []),               1,                                                 "Every MySQL has ON DUPLICATE KEY UPDATE");
    is($new->supports_upsert({%$t, view => 1}, undef, []), 0,                                                 "except for a view");
    is($new->upsert_any_key,                               1,                                                 "It fires on any unique key");
    is($new->lock_select_sql(t => 'SELECT `id` FROM `t`'), 'SELECT `id` FROM `t` FOR UPDATE',                 "A locking read adds FOR UPDATE");
    is($new->upsert_value_sql('name'),                     '_qorm_new.`name`',                                "8.0.19 reads the proposed value through the row alias");
    is($old->upsert_value_sql('name'),                     'VALUES(`name`)',                                  "older MySQL through VALUES()");
    is($new->upsert_sql($t, ['email'], [['name', '?']]),   'AS _qorm_new ON DUPLICATE KEY UPDATE `name` = ?', "The alias comes first");
    is($old->upsert_sql($t, ['email'], []),                'ON DUPLICATE KEY UPDATE `id` = `users`.`id`',     "No updates set the first primary key field to itself");
    is($old->upsert_sql({name => 'nk'}, ['email'], []),    'ON DUPLICATE KEY UPDATE `email` = `nk`.`email`',  "or the first by field without a primary key");
};

subtest upsert_row => sub {
    my $fields = {map { $_ => {name => $_} } qw/id email name a b/};
    my $none   = {name => 'none', pk => ['id'], fields => $fields};
    my $one    = {%$none, name => 'one',  unique => [['email']]};
    my $many   = {%$none, name => 'many', unique => [['email'], ['name'], ['a', 'b']]};
    my $ok     = sub { my ($t, $by, $values, $generated) = @_; $D->supports_upsert($t, undef, [], {by => $by, values => $values, generated => $generated // {}}) };

    is($ok->($none, ['id'], {id => 1, email => 'e'}),              1, "With only a primary key, no other key can collide");
    is($ok->($one, ['email'], {email => 'e'}),                     0, "A primary key left out and not AUTO_INCREMENT can collide");
    is($ok->($one, ['email'], {id => 1, email => 'e'}),            0, "and so can one that is given");
    is($ok->($one, ['email'], {id => undef, email => 'e'}),        1, "but not one given as undef");
    is($ok->($one, ['email'], {id => 1, email => 'e'}, {id => 1}), 1, "or one generated by the ORM");
    is($ok->($one, ['id'], {id => 1, email => 'e'}),               0, "Writing by the primary key, a given unique field can collide");
    is($ok->($one, ['id'], {id => 1}),                             0, "and so can one left out that is not AUTO_INCREMENT");
    is($ok->({%$none, unlisted_unique => 1}, ['id'], {id => 1}),   0, "A unique key that the map leaves out can collide");

    local $fields->{id}->{auto_increment} = 1;
    is($ok->($one,                ['email'],  {email => 'e'}),                                      1, "An AUTO_INCREMENT key left out cannot collide");
    is($ok->($many,               ['email'],  {email => 'e', name => undef, a => 'x'}),             0, "With several unique keys, a key left out and not AUTO_INCREMENT can collide");
    is($ok->($many,               ['email'],  {email => 'e', name => undef, a => undef, b => 'y'}), 1, "but not when each other key has an undef field");
    is($ok->($many,               ['b', 'a'], {a => 'x', b => 'y', email => undef, name => undef}), 1, "The by fields match a key in any order");
    is($ok->({%$many, view => 1}, ['email'],  {email => 'e', name => undef, a => undef}),           0, "A view takes the composed path");
};

subtest dbd_mysql => sub {
    my $new = sub {
        my ($driver) = @_;
        my ($dbh)    = fake_dbh('SELECT version(), @@max_allowed_packet' => ['8.4.0', 1000]);
        $dbh->{Driver} = {Name => $driver};
        return $D->new($D->_server_facts($dbh));
    };
    my ($mysql, $maria) = map { $new->($_) } qw/mysql MariaDB/;

    is($mysql->async_prepare_attrs, {async         => 1}, "DBD::mysql has its own async attribute");
    is($maria->async_prepare_attrs, {mariadb_async => 1}, "and DBD::MariaDB keeps its own");
    is([$mysql->text_columns({mysql_type => [3, 245]}, {})], [1], "The JSON columns come from mysql_type");

    my ($wide, $plain, $undef) = ("caf\x{e9}", 'cafe', undef);
    $maria->text_to_db($wide, $plain, $undef);
    ok(!utf8::is_utf8($wide), "DBD::MariaDB takes a Latin-1 string as it is");
    $mysql->text_to_db($wide, $plain, $undef);
    ok(utf8::is_utf8($wide), "DBD::mysql needs it upgraded");
    is([$wide, $plain, $undef], ["caf\x{e9}", 'cafe', undef], "The strings are the same");

    my $binary = {affinity => 'binary'};
    is($mysql->bind_attrs({affinity => 'string'}), undef, "Only binary fields have bind attributes");
    my $bytes = "\x{e9}\x00";
    utf8::upgrade($bytes);
    is($mysql->bind_attrs($binary)->($bytes), $maria->bind_attrs($binary), "The attributes of a binary field are the same");
    ok(!utf8::is_utf8($bytes), "and the value was made bytes, which DBD::mysql needs");
};

done_testing;
