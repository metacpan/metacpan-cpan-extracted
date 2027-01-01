# Test origin: AI
use Test2::V0;
use Test2::Tools::Mock qw/mock/;
use lib 't/lib';

use POSIX();
use Scalar::Util qw/blessed/;
use DBIx::QuickORM;
use DBIx::QuickORM::Exception::DB;
use DBIx::QuickORM::Test qw/do_for_all_dbs on_execute pg_extension_works/;
use DBIx::QuickORM::Value qw/sql/;

# upsert() on the ORM, Connection, and table handles: every update form, every by form, the refusals, the native
# and composed paths, the MySQL any-key case, DuckDB's foreign key rule, the race, read-back, and canon.

my %AUTO_PK = (
    PostgreSQL => 'SERIAL PRIMARY KEY',
    MySQL      => 'INTEGER AUTO_INCREMENT PRIMARY KEY',
    MariaDB    => 'INTEGER AUTO_INCREMENT PRIMARY KEY',
    SQLite     => 'INTEGER PRIMARY KEY AUTOINCREMENT',
    DuckDB     => "INTEGER PRIMARY KEY DEFAULT nextval('users_seq')",
);

# Stores names in upper case, so a test can tell whether a value was deflated.
package Upsert::Type::Upper {
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub inflate                         { $_[1] }
    sub deflate                         { defined($_[1]) ? uc($_[1]) : undef }
    sub is_inflated                     { 1 }
    sub inflated_is_immutable_for_cache { 1 }
}

# Keys an email without case, so two spellings of one address are the same key.
package Upsert::Type::Email {
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub inflate                         { $_[1] }
    sub deflate                         { $_[1] }
    sub is_inflated                     { 1 }
    sub inflated_is_immutable_for_cache { 1 }
    sub canonical_key_value             { lc $_[1] }
}

# A table whose unique key compares text without case. PostgreSQL needs the citext extension.
my %CI = (
    PostgreSQL => 'id SERIAL PRIMARY KEY, email CITEXT UNIQUE, name VARCHAR(40)',
    SQLite     => 'id INTEGER PRIMARY KEY, email TEXT UNIQUE COLLATE NOCASE, name TEXT',
    MySQL      => 'id INTEGER AUTO_INCREMENT PRIMARY KEY, email VARCHAR(100) COLLATE utf8mb4_general_ci UNIQUE, name VARCHAR(40)',
    MariaDB    => 'id INTEGER AUTO_INCREMENT PRIMARY KEY, email VARCHAR(100) COLLATE utf8mb4_general_ci UNIQUE, name VARCHAR(40)',
);

my $V7 = qr/^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/;

# Returns true if it created the case-blind table.
sub build_schema {
    my ($dbh, $family) = @_;
    $dbh->do("CREATE SEQUENCE users_seq") if $family eq 'DuckDB';
    my $ci = $CI{$family};
    $ci = undef if $family eq 'PostgreSQL' && !pg_extension_works($dbh, 'citext');
    $dbh->do('CREATE EXTENSION IF NOT EXISTS citext') if $ci && $family eq 'PostgreSQL';
    $dbh->do("CREATE TABLE ci ($ci)") if $ci;
    $dbh->do($_)
        for (
        "CREATE TABLE users (id $AUTO_PK{$family}, email VARCHAR(100) UNIQUE, name VARCHAR(100), visits INTEGER DEFAULT 0 NOT NULL)",
        "CREATE TABLE pairs (a INTEGER NOT NULL, b INTEGER NOT NULL, val VARCHAR(20), PRIMARY KEY (a, b))",
        "CREATE TABLE uukeys (key_uuid VARCHAR(36) NOT NULL PRIMARY KEY, email VARCHAR(100) UNIQUE, name VARCHAR(40))",
        "CREATE TABLE twokeys (id INTEGER NOT NULL PRIMARY KEY, code VARCHAR(20) UNIQUE, email VARCHAR(100) UNIQUE, name VARCHAR(20))",
        "CREATE TABLE nokey (email VARCHAR(100) UNIQUE, name VARCHAR(40))",
        "CREATE TABLE codes (id $AUTO_PK{$family}, code VARCHAR(20) UNIQUE, email VARCHAR(100) UNIQUE, name VARCHAR(20))",
        "CREATE TABLE parents (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20))",
        "CREATE TABLE children (id INTEGER NOT NULL PRIMARY KEY, parent_id INTEGER REFERENCES parents (id))",
        );
    # A trigger that diverts each insert to another table and skips it
    $dbh->do($_)
        for $family ne 'SQLite' ? () : (
        "CREATE TABLE diverted (id INTEGER PRIMARY KEY, email TEXT UNIQUE NOT NULL, name TEXT)",
        "CREATE TABLE side (email TEXT)",
        "CREATE TRIGGER divert BEFORE INSERT ON diverted BEGIN INSERT INTO side VALUES (NEW.email); SELECT RAISE(IGNORE); END",
        );
    return $ci ? 1 : 0;
}

# The SQL of every statement sent while $code runs.
sub sql_of {
    my ($code) = @_;
    my @sql;
    my $guard = on_execute { push @sql => $_[0] };
    $code->();
    return \@sql;
}

sub native_sent {
    (grep { m/ON CONFLICT|ON DUPLICATE KEY/ } @{$_[0]}) ? 1 : 0;
}

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};
    my $dbh    = $db->connect;
    my $has_ci = build_schema($dbh, $family);

    my $orm     = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);
    my $dialect = $orm->connection->dialect;
    my $native  = $dialect->supports_upsert($orm->db_map->table_ref('users'), $orm->db_map, [['name', 'x']]);
    my $row_of  = sub { $dbh->selectrow_hashref("SELECT * FROM $_[0] WHERE $_[1] = ?", undef, $_[2]) };

    is($native, ($family eq 'PostgreSQL' && $dbh->{pg_server_version} < 90500) ? 0 : 1, "$set->{name}: the native path applies where the dialect has it");

    subtest update_forms => sub {
        my $ann = $orm->upsert(users => {email => 'ann@x', name => 'Ann'}, by => ['email'], data => 1);
        like($ann, {id => D(), email => 'ann@x', name => 'Ann', visits => 0}, "a new row is inserted and read back");

        my $again = $orm->upsert(users => {email => 'ann@x', name => 'Ann B'}, by => ['email'], data => 1);
        is($again, {%$ann, name => 'Ann B'}, "the default update set changes the given fields other than the key");

        $orm->upsert(users => {email => 'ann@x', name => 'Ann C', visits => 5}, by => ['email'], update => ['visits']);
        is($row_of->('users', email => 'ann@x'), {%$ann, name => 'Ann B', visits => 5}, "an arrayref changes only the fields it names");

        my $bumped = $orm->upsert(users => {email => 'ann@x', name => 'Ann D'}, by => ['email'], update => {visits => sql('users.visits + 1')}, data => 1);
        is($bumped, {%$ann, name => 'Ann B', visits => 6}, "a hashref sets its own values, and sql() reads the stored value through the table name");

        my $kept = $orm->upsert(users => {email => 'ann@x', name => 'Ann E'}, by => ['email'], update => [], data => 1);
        is($kept, {%$ann, name => 'Ann B', visits => 6}, "[] leaves the stored row as it is, and reads it back");

        my $new = $orm->upsert(users => {email => 'bo@x', name => 'Bo'}, by => ['email'], update => [], data => 1);
        like($new, {email => 'bo@x', name => 'Bo'}, "[] still inserts a new row");

        my $only = $orm->upsert(users => {email => 'bo@x'}, by => ['email'], data => 1);
        is($only->{name}, 'Bo', "with only the by fields given, the default update set is empty, and a conflict changes nothing");

        my $cy = $orm->upsert(users => {email => 'cy@x', name => 'Cy'}, by => ['email'], update => {visits => sql('users.visits + 1')}, data => 1);
        is($cy->{visits}, 0, "on the insert path the hashref update is not applied");
    };

    subtest by_forms => sub {
        my $id  = $orm->insert(users => {email => 'pk@x', name => 'Pk'}, data => 1)->{id};
        my $got = $orm->upsert(users => {id => $id, email => 'pk@x', name => 'Pk 2'}, data => 1);
        is($got->{name}, 'Pk 2', "by defaults to the primary key");

        $orm->upsert(pairs => {a => 1, b => 2, val => 'one'});
        my $pair = $orm->upsert(pairs => {b => 2, a => 1, val => 'two'}, by => ['b', 'a'], data => 1);
        is($pair,                                               {a => 1, b => 2, val => 'two'}, "a compound key, in any order");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM pairs"), 1,                              "one row");

        my $err = dies { $orm->upsert(users => {email => 'x@x', name => 'X'}, by => ['name']) };
        like($err,                                                                                   qr/needs 'by' to be the primary key or a unique key, and \(name\) is neither\. The table's keys: \(id\), \(email\)/, "a set that is not a key croaks and lists the keys");
        like(dies { $orm->upsert(users => {email => undef, name => 'X'}, by => ['email']) },         qr/needs a defined value that is not sql\(\) for each 'by' field: \(email\)/,                                        "an undef by value croaks");
        like(dies { $orm->upsert(users => {email => sql(q{'s@x'}), name => 'X'}, by => ['email']) }, qr/needs a defined value that is not sql\(\)/,                                                                       "a sql() by value croaks");
        like(dies { $orm->upsert(users => {name => 'X'}, by => ['email']) },                         qr/looks for a stored row by its primary key, unless 'by' names other fields, and the given fields have no 'email'/, "a missing by field croaks");
        like(dies { $orm->upsert(nokey => {email => 'x@x'}) },                                       qr/needs 'by': the table has no primary key/,                                                                        "a keyless table needs by");
        like(dies { $orm->upsert(users => {email => 'x@x'}, by => []) },                             qr/'by' must be a non-empty arrayref/,                                                                               "an empty by croaks");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM users WHERE email IN ('x\@x', 's\@x')"), 0, "nothing was written");
    };

    subtest update_refusals => sub {
        my $fields = {email => 'r@x', name => 'R'};
        like(dies { $orm->upsert(users => $fields, by => ['email'], update => ['email']) },      qr/cannot change the 'by' field\(s\): email/,         "update may not name a by field");
        like(dies { $orm->upsert(users => $fields, by => ['email'], update => {email => 'z'}) }, qr/cannot change the 'by' field\(s\): email/,         "update may not set a by field either");
        like(dies { $orm->upsert(users => $fields, by => ['email'], update => {}) },             qr/must not be an empty hashref/,                     "an empty hashref croaks");
        like(dies { $orm->upsert(users => $fields, by => ['email'], update => ['visits']) },     qr/ got no value for 'visits', which 'update' names/, "an arrayref names given fields only");
        like(dies { $orm->upsert(users => $fields, by => ['email'], update => {nope => 1}) },    qr/has no field 'nope'/,                              "a hashref names fields of the table");
        like(dies { $orm->upsert(users => $fields, by => ['email'], update => 'name') },         qr/must be an arrayref of field names or a hashref/,  "other shapes croak");
        like(dies { my $r = $orm->upsert(users => $fields, by => ['email'], update => {id => sql('1')}) }, qr/can set the primary key field 'id' with sql\(\) on a conflict only in void context/,                                            "a primary key set with sql() croaks outside void context");
        like(dies { $orm->upsert(users => $fields, bogus => 1) },                                          qr/Unknown argument\(s\) to upsert\(\): bogus\. It takes: by, canonical, data, raw, read_back, retry, row_class, update, void at/, "unknown options croak");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM users WHERE email = 'r\@x'"), 0, "nothing was written");
    };

    subtest pk_sql => sub {
        my $bump = {id => sql('users.id + 1000')};
        my $held = DBIx::QuickORM->new(dbh => $dbh);
        my $row  = $held->insert(users => {email => 'pks@x', name => 'P'});
        my $id   = $row->field('id');

        $held->upsert(users => {email => 'pks@x', name => 'P'}, by => ['email'], update => $bump);
        is($row_of->('users', email => 'pks@x')->{id}, $id + 1000, "in void context, a conflict sets the primary key with sql()");
        ok(!$row->is_canon, "and the lookup table forgets the table's rows");

        $held->upsert(users => {email => 'pks2@x', name => 'P2'}, by => ['email'], update => $bump);
        ok($row_of->('users', email => 'pks2@x'), "with no conflict, the row is inserted");

        is([$orm->connection->upsert(users => {email => 'pks@x', name => 'P'}, by => ['email'], update => $bump, void => 1)], [],         "the Connection takes void => 1 and returns nothing");
        is($row_of->('users', email => 'pks@x')->{id},                                                                        $id + 2000, "and sets the key");

        {
            my $mock = mock ref($dialect) => (override => [supports_upsert => sub { 0 }]);
            my $sql  = sql_of(sub { $orm->upsert(users => {email => 'pks@x', name => 'P'}, by => ['email'], update => $bump) });
            is($row_of->('users', email => 'pks@x')->{id}, $id + 3000, "the composed path sets the key too");
            is(scalar(grep { m/^SELECT/ } @$sql),          1,          "and reads only the row it finds first");
        }

        is($orm->upsert_many(users => [{email => 'pks@x', name => 'P'}], by => ['email'], update => $bump, count => 1), 1,          "upsert_many() sets the key with count");
        is($row_of->('users', email => 'pks@x')->{id},                                                                  $id + 4000, "and writes it");
        like(dies { my $r = $orm->upsert_many(users => [{email => 'pks@x', name => 'P'}], by => ['email'], update => $bump) }, qr/only with count, with void => 1, or in void context/, "and croaks when it returns rows");

        $orm->upsert_many(users => [{email => 'pks@x', name => 'P'}], by => ['email'], update => $bump);
        is($row_of->('users', email => 'pks@x')->{id}, $id + 5000, "upsert_many() sets the key in void context");
        my $none = $orm->upsert_many(users => [{email => 'pks@x', name => 'P'}], by => ['email'], update => $bump, void => 1);
        is($none,                                      undef,      "and with void => 1, returning nothing");
        is($row_of->('users', email => 'pks@x')->{id}, $id + 6000, "and writes it");

        my $orm_none = $orm->upsert(users => {email => 'pks@x', name => 'P'}, by => ['email'], update => $bump, void => 1);
        is($orm_none,                                  undef,      "the ORM's upsert() takes void => 1 and returns nothing");
        is($row_of->('users', email => 'pks@x')->{id}, $id + 7000, "and sets the key");

        like(dies { $held->vivify(users => {email => 'pks@x', name => 'P'})->upsert(by => ['email'], update => $bump) }, qr/upsert\(\) on a row cannot set the primary key field 'id' with sql\(\)/, "a row's upsert() always croaks");
        like(
            dies { $held->vivify(users => {id => sql('users.id + 1000'), email => 'pks@x', name => 'P'})->upsert(by => ['email'], update => ['id']) },
            qr/upsert\(\) on a row cannot set the primary key field 'id' with sql\(\), since the row must be read back/,
            "an arrayref update that names a primary key set with sql() croaks the same way",
        );
    };

    subtest default_set_keeps_generated_keys => sub {
        my $first = $orm->upsert(uukeys => {email => 'u@x', name => 'U'}, by => ['email'], data => 1);
        like($first->{key_uuid}, $V7, "the ORM generates the key on insert");
        my $second = $orm->upsert(uukeys => {email => 'u@x', name => 'U 2'}, by => ['email'], data => 1);
        is($second,                                                                   {%$first, name => 'U 2'}, "a conflict leaves the stored key alone");
        is($dbh->selectrow_array("SELECT key_uuid FROM uukeys WHERE email = 'u\@x'"), $first->{key_uuid},       "in the database too");
    };

    subtest any_key => sub {
        $orm->insert(twokeys => {id => 1, code => 'x', email => 'e1@x', name => 'one'});
        my $err = dies {
            $orm->upsert(twokeys => {id => 2, code => 'x', email => 'e2@x', name => 'two'}, by => ['email']);
        };
        is($err->kind,                                            'unique_violation',                                     "a conflict with another unique key croaks as a unique violation");
        is($row_of->('twokeys', id => 1),                         {id => 1, code => 'x', email => 'e1@x', name => 'one'}, "and the other row is untouched");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM twokeys"), 1,                                                      "nothing was inserted");

        my $ok = $orm->upsert(twokeys => {id => 1, code => undef, email => 'e1@x', name => 'uno'}, by => ['email'], data => 1);
        is($ok->{name}, 'uno', "with code undef and the primary key matching the same row, the upsert by email updates it");
    };

    # The map leaves out a unique index over a column prefix or an expression, but ON DUPLICATE KEY UPDATE fires on it.
    # '/usr/share/a' and '/usr/share/b' are the same key in each of these.
    subtest unlisted_unique_key => sub {
        skip_all "the MySQL family only" unless $family eq 'MySQL' || $family eq 'MariaDB';

        my %columns = (
            prefix     => "id INTEGER NOT NULL PRIMARY KEY, path VARCHAR(50) NOT NULL, name VARCHAR(20), UNIQUE KEY (path(10))",
            prefix_pk  => "id INTEGER, path VARCHAR(50) NOT NULL, name VARCHAR(20), PRIMARY KEY (path(10))",
            expression => "id INTEGER NOT NULL PRIMARY KEY, path VARCHAR(50) NOT NULL, name VARCHAR(20), UNIQUE KEY ((left(path, 10)))",
        );
        delete $columns{expression} if $family eq 'MariaDB';    # it has no such indexes
        my @tables = sort keys %columns;

        $dbh->do("CREATE TABLE $_ ($columns{$_})") for @tables;
        my $scan = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, rescan => 1);
        $scan->temp_table(\"CREATE TEMPORARY TABLE temp_$_ ($columns{$_})", name => "temp_$_") for @tables;

        for my $table (map { ($_, "temp_$_") } @tables) {
            my $stored = {id => 1, path => '/usr/share/a', name => 'stored'};
            my $other  = {id => 2, path => '/usr/share/b', name => 'other'};
            my $rows   = sub { $dbh->selectall_arrayref("SELECT id, path, name FROM $table ORDER BY id", {Slice => {}}) };
            $scan->insert($table => $stored);

            my $err = dies { $scan->upsert($table => $other) };
            is(blessed($err) && $err->kind, 'unique_violation', "$table: a row that conflicts with another row croaks");
            $err = dies { $scan->upsert_many($table => [$other]) };
            is(blessed($err) && $err->kind, 'unique_violation', "$table: also from upsert_many()");
            is($rows->(),                   [$stored],          "$table: and the other row is untouched");

            my $new = {%$stored, name => 'new'};
            is($scan->upsert($table => $new), $new, "$table: an upsert of the stored row updates it");
        }

        ok(!$scan->db_map->table_ref('users')->{unlisted_unique}, "A table with plain unique keys is not marked");
    };

    subtest referenced_row => sub {
        $orm->insert(parents  => {id => 1, name      => 'old'});
        $orm->insert(children => {id => 1, parent_id => 1});
        my $got;
        my $sql = sql_of(sub { $got = $orm->upsert(parents => {id => 1, name => 'new'}) });
        is($got,                                  {id => 1, name => 'new'},                "the returned row holds the update");
        is($row_of->('parents', id => 1)->{name}, 'new',                                   "a row another table references is updated with the default read_back");
        is(native_sent($sql),                     $family eq 'DuckDB' || !$native ? 0 : 1, "DuckDB, or a dialect with no native upsert, reads first, then updates");
        ok(!(grep { m/^UPDATE .* RETURNING / } @$sql), "DuckDB reads the update back with a second query") if $family eq 'DuckDB';

        if ($family eq 'DuckDB') {
            my $given = $orm->upsert(parents => {id => 1, name => 'given'}, read_back => 'full', data => 1);
            is($given, {id => 1, name => 'given'}, "so does one under 'full'");

            my $upd = $orm->connection->update_row(parents => {id => 1}, {name => 'by update_row'}, enforce_canon => 0);
            is($upd, {id => 1, name => 'by update_row'}, "and so does update_row(), with the default mode");
        }

        my $kept = sql_of(sub { $orm->upsert(parents => {id => 1, name => 'newer'}, update => []) });
        is(native_sent($kept), $native ? 1 : 0, "a conflict that changes nothing still takes the native path");
    };

    subtest native_cases => sub {
        skip_all "no native upsert" unless $native;

        my $sql = sql_of(sub { $orm->upsert(codes => {code => undef, email => 'cd@x', name => 'Cd'}, by => ['email']) });
        is(native_sent($sql), 1, "a unique key whose field is given as undef cannot collide, so the native path applies");
        $sql = sql_of(sub { $orm->upsert(codes => {code => undef, email => 'cd@x', name => 'Cd 2'}, by => ['email']) });
        is([native_sent($sql), $row_of->('codes', email => 'cd@x')->{name}], [1, 'Cd 2'], "and the conflict updates the row");

        my $nk = sql_of(sub {
            $orm->upsert(nokey => {email => 'nn@x', name => 'Nn'},   by => ['email']);
            $orm->upsert(nokey => {email => 'nn@x', name => 'Nn 2'}, by => ['email']);
        });
        is(native_sent($nk),                                                          1,      "a table without a primary key takes the native path");
        is($row_of->('nokey', email => 'nn@x')->{name},                               'Nn 2', "and the conflict updates the row");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM nokey WHERE email = 'nn\@x'"), 1,      "one row");

        $orm->upsert(nokey => {email => 'nl@x', name => 'Nl'}, by => ['email'], read_back => 'txn');
        is($orm->db_map->pk('nokey'), undef, "a read back by load leaves the keyless table without a primary key in the map");
    };

    subtest deflate => sub {
        my $upper = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {users => {name => '+Upsert::Type::Upper'}});
        $upper->upsert(users => {email => 'df@x', name => 'a'}, by => ['email']);
        $upper->upsert(users => {email => 'df@x', name => 'b'}, by => ['email'], update => {name => 'low'});
        is($row_of->('users', email => 'df@x')->{name}, 'LOW', "a hashref update is deflated");
        $upper->upsert(users => {email => 'df@x', name => 'b'}, by => ['email'], update => {name => 'raw'}, raw => 1);
        is($row_of->('users', email => 'df@x')->{name}, 'raw', "and with raw => 1 it is not");
    };

    subtest composed => sub {
        my $mock = mock ref($dialect) => (override => [supports_upsert => sub { 0 }]);

        my $sql = sql_of(sub {
            my $one = $orm->upsert(users => {email => 'co@x', name => 'Co'}, by => ['email'], data => 1);
            like($one, {id => D(), email => 'co@x', name => 'Co', visits => 0}, "keyed: inserted");
            my $two = $orm->upsert(users => {email => 'co@x', name => 'Co 2'}, by => ['email'], data => 1);
            is($two, {%$one, name => 'Co 2'}, "keyed: updated");
            my $three = $orm->upsert(users => {email => 'co@x', name => 'Co 3'}, by => ['email'], update => {visits => sql('users.visits + 1')}, data => 1);
            is($three, {%$one, name => 'Co 2', visits => 1}, "keyed: a hashref with sql()");
            my $four = $orm->upsert(users => {email => 'co@x', name => 'Co 4'}, by => ['email'], update => [], data => 1);
            is($four, $three, "keyed: [] reads the stored row");
            my $five = $orm->upsert(users => {email => 'co@x', name => 'Co 5', visits => 9}, by => ['email'], update => ['name'], data => 1);
            is($five, {%$three, name => 'Co 5'}, "keyed: an arrayref changes only the fields it names");

            my $nk = $orm->upsert(nokey => {email => 'nk@x', name => 'Nk'}, by => ['email'], data => 1);
            is($nk, {email => 'nk@x', name => 'Nk'}, "keyless: inserted");
            $nk = $orm->upsert(nokey => {email => 'nk@x', name => 'Nk 2'}, by => ['email'], data => 1);
            is($nk,                                                                       {email => 'nk@x', name => 'Nk 2'}, "keyless: updated");
            is($dbh->selectrow_array("SELECT COUNT(*) FROM nokey WHERE email = 'nk\@x'"), 1,                                 "keyless: one row");

            $orm->txn(sub { $orm->upsert(users => {email => 'co@x', name => 'Co 6'}, by => ['email']) });
            is($row_of->('users', email => 'co@x')->{name}, 'Co 6', "inside a transaction");
        });
        is(native_sent($sql), 0, "no native statement was sent");
        ok((grep { m/FOR UPDATE/ } @$sql), "the row is read under FOR UPDATE") if $dialect->lock_select_sql(users => 'SELECT 1') =~ m/FOR UPDATE/;
    };

    subtest old_postgresql => sub {
        skip_all "PostgreSQL before 9.5 only" unless $family eq 'PostgreSQL' && $dbh->{pg_server_version} < 90500;
        my $sql = sql_of(sub { $orm->upsert(users => {email => 'old@x', name => 'Old'}, by => ['email']) });
        is(native_sent($sql), 0, "PostgreSQL before 9.5 takes the composed path");
    };

    subtest race => sub {
        skip_all "needs a second connection" unless $dialect->supports_second_connection($dbh);
        $dbh->sqlite_busy_timeout(10_000) if $family eq 'SQLite';

        pipe(my $r, my $w) or die "pipe: $!";
        my $pid = fork // die "Could not fork: $!";
        unless ($pid) {
            close($w);
            my $ok = eval {
                my $child = DBIx::QuickORM->new(connect => sub { my $h = $db->connect; $h->sqlite_busy_timeout(10_000) if $family eq 'SQLite'; $h }, row_class => undef);
                $child->connection;
                <$r>;
                $child->upsert(users => {email => "race$_\@x", name => 'child'}, by => ['email']) for 1 .. 20;
                1;
            };
            warn $@ unless $ok;
            POSIX::_exit($ok ? 0 : 1);
        }
        close($r);
        print $w "go\n";
        close($w);
        my $ok = eval { $orm->upsert(users => {email => "race$_\@x", name => 'parent'}, by => ['email']) for 1 .. 20; 1 };
        ok($ok, "every upsert in this process succeeded") or diag($@);
        waitpid($pid, 0);
        is($?,                                                                           0,  "every upsert in the other process succeeded");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM users WHERE email LIKE 'race%'"), 20, "one row per key");
    };

    subtest composed_race => sub {
        skip_all "needs a second connection, and SQLite cannot write from one while the other reads in a transaction"
            if $family eq 'SQLite' || !$dialect->supports_second_connection($dbh);

        my $mock  = mock ref($dialect) => (override => [supports_upsert => sub { 0 }]);
        my $other = $db->connect;
        my $done  = 0;
        my $guard = on_execute {
            return unless $_[0] =~ m/^INSERT INTO\s+\W?users\W?\s/ && !$done++;
            $other->do("INSERT INTO users (email, name) VALUES ('cr\@x', 'other')");
        };
        my $row = $orm->upsert(users => {email => 'cr@x', name => 'mine'}, by => ['email'], data => 1);
        undef $guard;
        is($done,                                                                     1,      "the other connection inserted the row between the read and the insert");
        is($row->{name},                                                              'mine', "the insert failed, the row was read again, and updated");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM users WHERE email = 'cr\@x'"), 1,      "one row");
    };

    subtest composed_reread_error => sub {
        my $mock = mock ref($dialect) => (override => [supports_upsert => sub { 0 }]);
        $orm->insert(users => {email => 'rr@x', name => 'stored'});

        # The first read misses the stored row, so the insert fails, and the second read throws $second.
        my $second;
        my $reads = 0;
        my $conn  = mock 'DBIx::QuickORM::Connection' => (
            around => [
                _upsert_read => sub {
                    my $orig = shift;
                    return undef if $reads++ % 2 == 0;
                    die $second;
                },
            ],
        );
        my $upsert = sub {
            dies { $orm->upsert(users => {email => 'rr@x', name => 'mine'}, by => ['email']) }
        };

        $second = DBIx::QuickORM::Exception::DB->new(kind => 'serialization_failure', message => "injected\n");
        my $err = $upsert->();
        is(blessed($err) && $err->kind, 'serialization_failure', "A retriable error from the second read is thrown");

        $second = "not retriable\n";
        $err    = $upsert->();
        is(blessed($err) && $err->kind, 'unique_violation', "With any other error from the second read, the insert's error is thrown");
    };

    subtest snapshot_read_back => sub {
        my $sql   = sql_of(sub { $orm->upsert(users => {email => 'snap@x', name => 'S'}, by => ['email'], update => [], read_back => 'txn') });
        my $locks = $dialect->lock_select_sql(users => 'SELECT 1') =~ m/FOR UPDATE/ ? 1 : 0;
        is((grep { m/^SELECT .* FOR UPDATE$/ } @$sql) ? 1 : 0, $locks, "under 'txn', the read-back locks only where the dialect says so") if $native;
        my $many = sql_of(sub { my $rows = $orm->upsert_many(users => [{email => 'snap@x', name => 'S'}], by => ['email'], update => []) });
        is((grep { m/^SELECT .* FOR UPDATE$/ } @$many) ? 1 : 0, $locks, "so does the read-back of upsert_many()") if $native;

        skip_all "the snapshot race applies to the MySQL family" unless $family eq 'MySQL' || $family eq 'MariaDB';
        my $snapshot = 0;
        if ($family eq 'MariaDB') {
            local $dbh->{PrintError} = 0;
            ($snapshot) = eval { $dbh->selectrow_array('SELECT @@innodb_snapshot_isolation') };
        }

        my $other = $db->connect;
        my %calls = (
            upsert      => sub { $orm->upsert(users => {email => $_[0], name => 'mine'}, by => ['email'], update => [], read_back => 'txn', data => 1) },
            upsert_many => sub { $orm->upsert_many(users => [{email => $_[0], name => 'mine'}], by => ['email'], update => [], savepoint => 0, data => 1)->[0] },
        );
        for my $call (sort keys %calls) {
            my $email = "snap_$call\@x";
            my ($row, $err);
            eval {
                $orm->txn(
                    isolation => 'repeatable read',
                    sub {
                        $dbh->selectall_arrayref("SELECT * FROM users");    # the snapshot
                        $other->do("INSERT INTO users (email, name) VALUES (?, 'other')", undef, $email);
                        $row = $calls{$call}->($email);
                    },
                );
                1;
            } or $err = $@;

            if ($snapshot) {
                ok(blessed($err) && $err->retriable, "$call: MariaDB with innodb_snapshot_isolation raises a retriable error") or diag($err // 'no error');
                next;
            }
            ok(!$err, "$call: a row another session inserted after the snapshot is read back") or diag($err);
            is($row->{name}, 'other', "$call: and it is the stored row");
        }
    };

    subtest read_back => sub {
        my $returning = $dialect->supports_returning_insert && $dialect->supports_returning_update;
        for my $entry (qw/compat strict txn full off/) {
            my $email = "rb_$entry\@x";
            my $first = $orm->upsert(users => {email => $email, name => 'A'}, by => ['email'], read_back => $entry, data => 1);
            like($first, {id => D(), email => $email, name => 'A', visits => 0}, "$entry: the inserted row");
            my $second = $orm->upsert(users => {email => $email, name => 'B'}, by => ['email'], read_back => $entry, data => 1);
            is($second, {%$first, name => 'B'}, "$entry: the updated row");
            my $same = $orm->upsert(users => {email => $email, name => 'B'}, by => ['email'], read_back => $entry, data => 1);
            is($same, $second, "$entry: a row left unchanged is read back");
            my $kept = $orm->upsert(users => {email => $email, name => 'C'}, by => ['email'], update => [], read_back => $entry, data => 1);
            is($kept, $second, "$entry: a row the statement skipped is read back");
        }

        if ($native && $returning) {
            my $sql = sql_of(sub { $orm->upsert(users => {email => 'rb_full@x', name => 'D'}, by => ['email'], update => []) });
            like($sql->[-1], qr/^SELECT .* FOR UPDATE$/, "a row skipped by DO NOTHING is read under FOR UPDATE") if $dialect->lock_select_sql(users => 'SELECT 1') =~ m/FOR UPDATE/;
            is(scalar(grep { m/^SELECT/ } @$sql), 1, "with one SELECT, and the write is not sent again");
        }

        my $given = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, read_back => 'off');
        my $sql   = sql_of(sub { $given->upsert(users => {email => 'q@x', name => 'Q'}, by => ['email']) });
        my @want  = $returning ? (match qr/^INSERT .* RETURNING /) : (match(qr/^INSERT /), match(qr/^SELECT /));
        is([grep { !m/^(?:BEGIN|COMMIT)/ } @$sql], \@want, "an ORM under 'off' still reads the row back") if $native;
    };

    subtest retry => sub {
        for my $bad (-1, 'x', 1.5) {
            like(dies { $orm->upsert(users => {email => 'rt@x'}, by => ['email'], update => [], retry => $bad) }, qr/'retry' must be a count of retries/, "retry => '$bad' croaks");
        }
        like(dies { $orm->upsert(users => {email => 'rt@x'}, by => ['email'], update => [], retry => "\x{663}") }, qr/'retry' must be a count of retries/, "croaks on a non-ASCII digit");
        like(dies { $orm->connection->upsert(users => {email => 'rt@x'}, by => ['email'], retry => -1) },          qr/'retry' must be a count of retries/, "on the Connection too");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM users WHERE email = 'rt\@x'"), 0, "nothing was written");

        skip_all "needs the native path" unless $native;

        # Deletes the row before each of the first $deletes SELECTs, as another session could. With $reseed, it stores the
        # row again before each INSERT. Returns the guard and the list of INSERTs sent.
        my $race = sub {
            my ($email, $deletes, $reseed) = @_;
            my ($busy, @inserts);
            my $guard = on_execute {
                return if $busy;
                $busy = 1;
                if ($_[0] =~ m/^INSERT/) {
                    push @inserts => $_[0];
                    $dbh->do("INSERT INTO users (email, name) VALUES (?, 'stored')", undef, $email) if $reseed;
                }
                elsif ($_[0] =~ m/^SELECT/ && $deletes-- > 0) {
                    $dbh->do("DELETE FROM users WHERE email = ?", undef, $email);
                }
                $busy = 0;
            };
            return ($guard, \@inserts);
        };
        my $seed  = sub { $dbh->do("INSERT INTO users (email, name) VALUES (?, 'stored')", undef, $_[0]) };
        my $count = sub { $dbh->selectrow_array("SELECT COUNT(*) FROM users WHERE email = ?", undef, $_[0]) };

        $seed->('rt_write@x');
        my ($guard, $inserts) = $race->('rt_write@x', 1);
        my $gone = $orm->upsert(users => {email => 'rt_write@x', name => 'mine'}, by => ['email'], update => ['name'], read_back => 'txn', retry => 3);
        undef $guard;
        is($gone->{name},     'mine', "after a real write, upsert() returns the values given if the row is gone at the read-back");
        is(scalar(@$inserts), 1,      "and the write is not sent again");

        skip_all "the MySQL family writes pk = pk, never DO NOTHING" if $dialect->upsert_any_key;
        for my $entry (qw/full txn/) {
            my @back = (read_back => $entry);

            $seed->("rt_none_$entry\@x");
            ($guard, $inserts) = $race->("rt_none_$entry\@x", 1);
            like(
                dies { $orm->upsert(users => {email => "rt_none_$entry\@x", name => 'mine'}, by => ['email'], update => [], @back) },
                qr/upsert\(\) into 'users' found no row by \(email\) after its statement\. Either the stored row was deleted before the read-back, or a trigger skipped the insert/,
                "$entry: by default, upsert() croaks if the row is deleted before the read-back",
            );
            undef $guard;
            is(scalar(@$inserts),             1, "$entry: the INSERT was sent once");
            is($count->("rt_none_$entry\@x"), 0, "$entry: and nothing was written");

            $seed->("rt_key_$entry\@x");
            ($guard, $inserts) = $race->("rt_key_$entry\@x", 1);
            like(
                dies { $orm->upsert(users => {email => "rt_key_$entry\@x"}, by => ['email'], @back) },
                qr/found no row by \(email\) after its statement\. Either the stored row was deleted before the read-back/,
                "$entry: with no update option, and only the 'by' fields given, upsert() croaks too",
            );
            undef $guard;
            is(scalar(@$inserts), 1, "$entry: the INSERT was sent once");

            $seed->("rt_one_$entry\@x");
            ($guard, $inserts) = $race->("rt_one_$entry\@x", 1);
            my $row = $orm->upsert(users => {email => "rt_one_$entry\@x", name => 'mine'}, by => ['email'], update => [], retry => 1, data => 1, @back);
            undef $guard;
            is($row->{name},                 'mine', "$entry: with retry => 1, the second INSERT inserts the row");
            is(scalar(@$inserts),            2,      "$entry: after two INSERTs");
            is($count->("rt_one_$entry\@x"), 1,      "$entry: as one row");

            ($guard, $inserts) = $race->("rt_all_$entry\@x", 3, 1);
            like(
                dies { $orm->upsert(users => {email => "rt_all_$entry\@x", name => 'mine'}, by => ['email'], update => [], retry => 2, @back) },
                qr/found no row by \(email\) after its statement\. Either the stored row was deleted/,
                "$entry: upsert() croaks if the row is deleted before every read-back",
            );
            undef $guard;
            is(scalar(@$inserts), 3, "$entry: after three INSERTs");
        }
    };

    # A write that ran, then a read-back that finds no row, returns the row in the gone state instead of croaking.
    subtest gone_after_write => sub {
        my $rows = DBIx::QuickORM->new(dbh => $dbh);

        # Deletes the rows of $table with $email at the first SELECT after an INSERT or UPDATE, as another session could.
        my $vanish = sub {
            my ($table, $email) = @_;
            my ($busy, $wrote);
            return on_execute {
                return if $busy;
                $busy  = 1;
                $wrote = 1 if $_[0] =~ m/^(?:INSERT|UPDATE)/;
                if ($wrote && $_[0] =~ m/^SELECT/) {
                    $dbh->do("DELETE FROM $table WHERE email = ?", undef, $email);
                    $wrote = 0;
                }
                $busy = 0;
            };
        };

        if ($native) {
            my $guard = $vanish->(users => 'gw_native@x');
            my $row   = $rows->upsert(users => {email => 'gw_native@x', name => 'native'}, by => ['email'], read_back => 'txn');
            undef $guard;
            ok($row->was_deleted, "native: the row comes back deleted");
            is($row->field('name'), 'native', "native: with the values given");
        }

        {
            my $mock  = mock ref($dialect) => (override => [supports_upsert => sub { 0 }]);
            my $guard = $vanish->(users => 'gw_insert@x');
            my $row   = $rows->upsert(users => {email => 'gw_insert@x', name => 'inserted'}, by => ['email']);
            undef $guard;
            ok($row->was_deleted, "composed insert: the row comes back deleted");
            is($row->field('name'), 'inserted', "composed insert: with the values given");
        }

        {
            $dbh->do("INSERT INTO nokey (email, name) VALUES ('gw_nokey\@x', 'stored')");
            my $mock  = mock ref($dialect) => (override => [supports_upsert => sub { 0 }]);
            my $guard = $vanish->(nokey => 'gw_nokey@x');
            my $row   = $rows->upsert(nokey => {email => 'gw_nokey@x', name => 'updated'}, by => ['email']);
            undef $guard;
            ok($row->was_deleted, "composed update on a table with no primary key: the row comes back deleted");
            is($row->field('name'), 'updated', "composed update: with the stored row and the changes");
        }

        {
            my $mock  = mock ref($dialect) => (override => [supports_returning_insert => sub { 0 }]);
            my $guard = $vanish->(users => 'gw_many@x');
            my $got   = $rows->upsert_many(users => [{email => 'gw_kept@x', name => 'kept'}, {email => 'gw_many@x', name => 'many'}], by => ['email']);
            undef $guard;
            ok(!$got->[0]->was_deleted, "upsert_many(): a row the read finds is stored");
            ok($got->[1]->was_deleted,  "upsert_many(): a row the read misses comes back deleted");
            is($got->[1]->field('name'), 'many', "upsert_many(): with the values given");
        }

        {
            my $guard = $vanish->(users => 'gw_void@x');
            ok(lives { $rows->upsert(users => {email => 'gw_void@x', name => 'void'}, by => ['email'], read_back => 'txn'); return }, "in void context it returns nothing and does not croak");
        }

        if ($family eq 'SQLite') {
            $dbh->do("CREATE TRIGGER gw_lower AFTER INSERT ON users WHEN NEW.email LIKE 'GW_TRIG%' BEGIN UPDATE users SET email = lower(NEW.email) WHERE id = NEW.id; END");
            my $row = $rows->upsert(users => {email => 'GW_TRIG@X', name => 'trig'}, by => ['email'], read_back => 'txn');
            $dbh->do("DROP TRIGGER gw_lower");
            ok($row->was_deleted, "a trigger that changes the 'by' field: the row comes back deleted");
            is($row->field('email'),                                                           'GW_TRIG@X', "with the values given");
            is($dbh->selectrow_array("SELECT COUNT(*) FROM users WHERE email = 'gw_trig\@x'"), 1,           "and the write stays");
        }
    };

    subtest skipping_trigger => sub {
        skip_all "SQLite only" unless $family eq 'SQLite';
        my $side = sub { $dbh->selectrow_array("SELECT COUNT(*) FROM side WHERE email = ?", undef, $_[0]) };
        for my $entry (qw/full txn/) {
            for my $retry (0, 2) {
                my $email = "tr_${entry}_$retry\@x";
                like(
                    dies { $orm->upsert(diverted => {email => $email, name => 'A'}, by => ['email'], update => [], retry => $retry, read_back => $entry) },
                    qr/found no row by \(email\) after its statement\. Either the stored row was deleted before the read-back, or a trigger skipped the insert/,
                    "$entry, retry => $retry: upsert() croaks if a trigger skips the insert",
                );
                is($side->($email), $retry + 1, "$entry, retry => $retry: the trigger ran once per try");
            }
        }

        for my $entry (qw/full txn/) {
            my $email = "tr_update_$entry\@x";
            like(
                dies { $orm->upsert(diverted => {email => $email, name => 'A'}, by => ['email'], update => ['name'], retry => 2, read_back => $entry) },
                qr/upsert\(\) into 'diverted' found no row by \(email\) after its statement\. A trigger may have skipped the insert/,
                "$entry, with an update set: upsert() croaks if a trigger skips the insert",
            );
            is($side->($email), 1, "$entry, with an update set: upsert() does not retry");
        }
    };

    subtest canon => sub {
        my $rows = DBIx::QuickORM->new(dbh => $dbh);
        my $row  = $rows->upsert(users => {email => 'ca@x', name => 'Ca'}, by => ['email']);
        my $held = $rows->find(users => $row->field('id'));
        ok($held->is_canon, "the upserted row is cached");

        $rows->upsert(users => {email => 'ca@x', name => 'Ca 2'}, by => ['email']);
        ok(!$held->is_canon, "an upsert in void context replaces the cached row");
        is($rows->find(users => $row->field('id'))->field('name'), 'Ca 2', "with the stored data");

        # By an integer primary key, the MySQL family sends the INSERT alone, unless another unique key could match.
        my $beside = $rows->insert(parents => {id => 901, name => 'other'});
        $rows->insert(parents => {id => 900, name => 'first'});
        for my $in_txn (0, 1) {
            my $copy  = $rows->find(parents => 900);
            my $write = sub { $rows->upsert(parents => {id => 900, name => "by key $in_txn"}); return };
            my $sql   = sql_of(sub { $in_txn ? $rows->txn($write) : $write->() });
            is(scalar(grep { m/^\s*SELECT/i } @$sql), 0, "a void upsert by an integer key reads nothing back") if $family =~ m/^(?:MySQL|MariaDB)/;
            ok(!$copy->is_canon, "a void upsert by the primary key leaves no stale copy canonical");
            is($rows->find(parents => 900)->field('name'), "by key $in_txn", "and a find reads the stored row");
        }
        ok($beside->is_canon, "the other rows of the table stay canonical");
        my $by_id = $rows->find(users => $row->field('id'));
        $rows->upsert(users => {id => $row->field('id'), name => 'Ca 2'});
        ok(!$by_id->is_canon, "also when the table has another unique key");

        my ($new, $kept);
        ok(
            !eval {
                $rows->txn(sub { $new = $rows->upsert(users => {email => 'cb@x', name => 'Cb'}, by => ['email']); die "roll back\n" });
            },
            "the transaction rolled back"
        );
        like(dies { $new->refresh }, qr/no longer in the table/, "after a rollback, refresh() finds an inserted row gone");
        ok($new->was_deleted, "and marks it deleted");

        ok(
            !eval {
                $rows->txn(sub { $kept = $rows->upsert(users => {email => 'ca@x', name => 'Ca 3'}, by => ['email']); die "roll back\n" });
            },
            "the transaction rolled back"
        );
        $kept->refresh;
        is($kept->field('name'), 'Ca 2', "after a rollback, refresh() finds an updated row with its old data");

        my $old_id = $row->field('id');
        my $moved  = $rows->find(users => $old_id);
        $rows->upsert(users => {email => 'ca@x', id => $old_id + 1000}, by => ['email'], update => ['id']);
        is($rows->connection->lookup->lookup(users => {id => $old_id}), undef, "an update of the primary key forgets the old cached entry");
        ok(!$moved->is_canon, "so a row fetched before is not canonical");

        # The composed path reads the old key, so it drops only that entry.
        my $mock  = mock ref($dialect) => (override => [supports_upsert => sub { 0 }]);
        my $other = $rows->insert(users => {email => 'cc@x', name => 'Cc'});
        $moved = $rows->upsert(users => {email => 'ca@x', id => $old_id + 2000}, by => ['email'], update => ['id']);
        ok($moved->is_canon, "a composed update of the primary key caches the row under its new key");
        ok($other->is_canon, "and the other rows of the table stay canonical");
    };

    subtest row_methods => sub {
        my $rows = DBIx::QuickORM->new(dbh => $dbh, types => {users => {name => '+Upsert::Type::Upper'}});

        my $viv = $rows->vivify(users => {email => 'rm@x', name => 'rm'});
        is($viv->upsert(by => ['email']), exact_ref($viv), "upsert() returns the row");
        ok($viv->is_in_db, "the row is in the database");
        like($viv->field('id'), qr/^\d+$/, "with the stored key");
        is($viv->field('name'), 'RM', "and the stored values");

        my $again = $rows->vivify(users => {email => 'rm@x', name => 'other'});
        $again->upsert(by => ['email'], update => {visits => sql('users.visits + 5'), name => 'zed'});
        is([$again->field('id'), $again->field('name'), $again->field('visits')], [$viv->field('id'), 'ZED', 5], "a hashref update is deflated, and the row holds the stored data");

        my $void = $rows->vivify(users => {email => 'rv@x', name => 'rv'});
        $void->upsert(by => ['email']);
        ok($void->is_in_db, "in void context too");

        like(dies { $viv->upsert(by => ['email']) },                                          qr/Cannot upsert a row that is already in the database \(table 'users'\)\. Use update\(\)/,    "a stored row croaks");
        like(dies { $viv->find_or_insert(by => ['email']) },                                  qr/Cannot call find_or_insert\(\) on a row that is already in the database \(table 'users'\)/, "for find_or_insert() too");
        like(dies { $rows->vivify(users => {email => 'x@x'})->upsert(raw => 1) },             qr/^Unknown argument\(s\) to upsert\(\): raw\. It takes: by, read_back, retry, update at/,     "upsert() takes four options");
        like(dies { $rows->vivify(users => {email => 'x@x'})->upsert(retry => -1) },          qr/'retry' must be a count of retries/,                                                        "retry is passed on");
        like(dies { $rows->vivify(users => {email => 'x@x'})->find_or_insert(update => []) }, qr/^Unknown argument\(s\) to find_or_insert\(\): update\. It takes: by, read_back at/,         "find_or_insert() takes two");
        like(dies { $rows->vivify(users => {email => 'x@x'})->upsert('by') },                 qr/Odd number of options to upsert\(\)/,                                                       "an odd list croaks");

        my $found = $rows->vivify(users => {email => 'rm@x', name => 'mine'});
        is($found->find_or_insert(by => ['email']),      exact_ref($found),          "find_or_insert() returns the row");
        is([$found->field('id'), $found->field('name')], [$viv->field('id'), 'ZED'], "a found row's stored values replace the row's own");

        my $made = $rows->vivify(users => {email => 'fi@x', name => 'fi'});
        $made->find_or_insert(by => ['email']);
        ok($made->is_in_db, "a row not found is inserted");
        is($made->field('name'), 'FI', "with its values");

        my $gone = $rows->insert(users => {email => 'dl@x', name => 'dl'});
        $gone->delete;
        $gone->upsert(by => ['email']);
        ok($gone->is_in_db, "a deleted row is upserted back");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM users WHERE email = 'dl\@x'"), 1, "as one row");

        my $lost;
        ok(
            !eval {
                $rows->txn(sub { $lost = $rows->vivify(users => {email => 'rb@x', name => 'rb'}); $lost->upsert(by => ['email']); die "roll back\n" });
            },
            "the transaction rolled back"
        );
        like(dies { $lost->upsert(by => ['email']) },         qr/Cannot upsert the row: /,              "rolled-back row data croaks");
        like(dies { $lost->find_or_insert(by => ['email']) }, qr/call find_or_insert\(\) on the row: /, "for find_or_insert() too");
    };

    subtest upsert_many => sub {
        $orm->insert(users => {email => 'm1@x', name => 'old'});

        my $rows = $orm->upsert_many(users => [{email => 'm2@x', name => 'two'}, {email => 'm1@x', name => 'one'}, {email => 'm3@x', name => 'three'}], by => ['email'], data => 1);
        is([map { [$_->{email}, $_->{name}] } @$rows], [['m2@x', 'two'], ['m1@x', 'one'], ['m3@x', 'three']], "the rows come back in input order, inserted or updated");
        like($rows->[0]->{id}, qr/^\d+$/, "with their stored keys");

        my $kept;
        my $sql = sql_of(sub { $kept = $orm->upsert_many(users => [{email => 'm1@x', name => 'no'}, {email => 'm4@x', name => 'four'}], by => ['email'], update => [], data => 1) });
        is([map { $_->{name} } @$kept], ['one', 'four'], "[] leaves stored rows as they are and reads them back");
        ok((grep { m/ IN \(/ } @$sql), "rows the statement skipped are read with an IN query") if $native;

        my $bumped = $orm->upsert_many(users => [{email => 'm1@x', name => 'x'}, {email => 'm2@x', name => 'x'}], by => ['email'], update => {visits => sql('users.visits + 1')}, data => 1);
        is([map { $_->{visits} } @$bumped], [1, 1], "a hashref update applies to each row");

        is($orm->upsert_many(users => [{email => 'm5@x', name => 'five'}, {email => 'm1@x', name => 'uno'}], by => ['email'], count => 1), 2,     "count returns the number of rows given");
        is($row_of->('users', email => 'm1@x')->{name},                                                                                    'uno', "and the rows were written");

        is($orm->upsert_many(users => [], by => ['email']), [], "an empty list returns []");
        is($orm->upsert_many(users => [], by => ['email'], count => 1), 0, "or 0 with count");
        like(dies { $orm->upsert_many(users => [], by => ['name']) }, qr/needs 'by' to be the primary key or a unique key/, "an empty list still checks the by option");

        like(dies { $orm->upsert_many(users => [{email => 'dup1@x', name => 'a'}, {email => 'dup2@x'}],              by => ['email']) }, qr/ needs the same fields in every row, but the row at index 1 lacks \(name\) at /, "rows with different fields croak");
        like(dies { $orm->upsert_many(users => [{}],                                                                 by => ['email']) }, qr/^upsert_many\(\) into 'users' needs at least one field in each row/,             "so does a row without fields");
        like(dies { $orm->upsert_many(users => [{email => 'dup1@x', name => 'a'}, {email => 'dup1@x', name => 'b'}], by => ['email']) }, qr/has the rows at index 0 and 1 with the same 'by' values/,                        "a repeated key croaks");

        like(dies { $orm->upsert_many(users => [{email => 'dup1@x', name => 'a'}, {email => undef, name => 'b'}], by => ['email']) }, qr/needs a defined value that is not sql\(\) for each 'by' field: \(email\)/, "the 'by' values of every row are checked");
        my @ids = ({email => 'dup1@x', id => 9001}, {email => 'dup2@x', id => sql('9002')});
        like(dies { my $r = $orm->upsert_many(users => \@ids, by => ['email'], update => ['id']) }, qr/can set the primary key field 'id' with sql\(\) on a conflict only/, "and so is the key that each row sets");
        is($dbh->selectrow_array("SELECT COUNT(*) FROM users WHERE email LIKE 'dup%'"), 0, "nothing was written");

        my $cased = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {users => {email => '+Upsert::Type::Email'}});
        like(dies { $cased->upsert_many(users => [{email => 'Case@x', name => 'a'}, {email => 'case@x', name => 'b'}], by => ['email']) }, qr/with the same 'by' values/, "keys are compared with canonical_key_value()");

        {
            my $mock = mock ref($dialect) => (override => [bind_limit => sub { 4 }]);
            my @five = map { {email => "b$_\@x", name => "b$_"} } 1 .. 5;
            my $got;
            my $sent = sql_of(sub { $got = $orm->upsert_many(users => \@five, by => ['email'], data => 1) });
            is(scalar(grep { m/^INSERT/ } @$sent), $native ? 3 : 5,             "statements hold as many rows as the bind limit allows");
            is([map { $_->{email} } @$got],        [map { $_->{email} } @five], "in input order");
            ok((grep { m/\bBEGIN\b|^SAVEPOINT/ } @$sent), "in one transaction");
        }

        my $rows_orm = DBIx::QuickORM->new(dbh => $dbh);
        my $held     = $rows_orm->find(users => $rows->[1]->{id});
        $rows_orm->upsert_many(users => [{email => 'm1@x', name => 'void'}], by => ['email']);
        ok(!$held->is_canon, "in void context the cached rows are forgotten");
        is($rows_orm->find(users => $rows->[1]->{id})->field('name'), 'void', "so a find reads the stored row");

        if ($dialect->supports_savepoints) {
            my $none = sql_of(sub {
                $orm->txn(sub { $orm->upsert_many(users => [{email => 'sp@x', name => 'sp'}], by => ['email'], savepoint => 0) });
            });
            ok(!(grep { m/^SAVEPOINT/ } @$none), "savepoint => 0 writes in the open transaction") if $native;
            my $some = sql_of(sub {
                $orm->txn(sub { $orm->upsert_many(users => [{email => 'sp@x', name => 'sp'}], by => ['email']) });
            });
            ok((grep { m/^SAVEPOINT/ } @$some), "by default it takes a savepoint");
        }

        {
            my $mock = mock ref($dialect) => (override => [supports_upsert => sub { 0 }]);
            my $got;
            my $sent = sql_of(sub { $got = $orm->upsert_many(users => [{email => 'c1@x', name => 'c1'}, {email => 'm1@x', name => 'composed'}], by => ['email'], data => 1) });
            is([map { $_->{name} } @$got], ['c1', 'composed'], "the composed path writes each row");
            is(native_sent($sent),         0,                  "with no native statement");
        }

        my $users = $orm->handle('users')->upsert_many([{email => 'h1@x', name => 'h1'}], by => ['email']);
        is($users->[0]->{name},                                                                                     'h1', "a table handle upserts many");
        is($orm->connection->upsert_many(users => [{email => 'h1@x', name => 'h2'}], by => ['email'])->[0]->{name}, 'h2', "the Connection too");
    };

    subtest collation => sub {
        skip_all "needs a case-blind unique key" unless $has_ci;
        skip_all "needs the native path"         unless $native;
        $orm->insert(ci => {email => 'ann@x', name => 'Ann'});

        my $rows;
        my $sql = sql_of(sub { $rows = $orm->upsert_many(ci => [{email => 'ANN@x', name => 'many'}, {email => 'bo@x', name => 'Bo'}], by => ['email'], data => 1) });
        is([map { [$_->{email}, $_->{name}] } @$rows],      [['ann@x', 'many'], ['bo@x', 'Bo']], "a row the database matched under another spelling of its key is read back on its own");
        is(scalar(grep { m/^SELECT/ && !m/ IN \(/ } @$sql), 1,                                   "with one extra read, for that row only");
        ok((grep { m/\bBEGIN\b/ } @$sql), "in one transaction with the write, though the rows fit in one statement");
    };

    subtest handle => sub {
        my $users = $orm->handle('users');
        my $row   = $users->upsert({email => 'h@x', name => 'H'}, by => ['email']);
        is($row->{name}, 'H', "a table handle upserts");
        like(dies { $users->where({name => 'H'})->upsert({email => 'h@x'}, by => ['email']) }, qr/upsert\(\) works on the whole table/, "a handle with a condition croaks");
        my $conn = $orm->connection->upsert(users => {email => 'h@x', name => 'H 2'}, by => ['email']);
        is($conn->{name}, 'H 2', "the Connection upserts too");
    };
};

done_testing;
