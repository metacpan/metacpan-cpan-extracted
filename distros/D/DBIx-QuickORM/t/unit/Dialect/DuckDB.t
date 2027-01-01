# Test origin: AI
use Test2::V0;

use DBIx::QuickORM;
use DBIx::QuickORM::Dialect::DuckDB;

my $D = 'DBIx::QuickORM::Dialect::DuckDB';

isa_ok($D, ['DBIx::QuickORM::Dialect'], "Inherits the defaults");
is($D->supports_savepoints,                                                                            0,         "No savepoints");
is($D->bind_limit,                                                                                     7000,      "Bind limit");
is($D->supports_second_connection(undef),                                                              0,         "No second connection (exclusive file lock)");
is([map { $D->$_ } qw/supports_returning_insert supports_returning_update supports_returning_delete/], [1, 1, 1], "RETURNING everywhere");

like(dies { $D->check_isolation('SERIALIZABLE') }, qr/^The DuckDB dialect cannot set a transaction isolation level/, "No isolation level");
is($D->supports_isolation, 0, "and supports_isolation says so");

my @sql;
my $dbh = mock {} => (add => [do => sub { push @sql => $_[1]; 1 }, quote => sub { "'$_[1]'" }]);
$D->init_session($dbh, 'Asia/Tokyo');
is(\@sql, ["SET TimeZone = 'Asia/Tokyo'"], "The time zone is passed through as given");

subtest namespace_and_scan_key => sub {
    my $path = '(SELECT path FROM duckdb_databases() WHERE database_name = current_database())';
    my @sql;
    my $answer = sub {
        my ($ns, $file) = @_;
        return mock {} => (add => [selectrow_array => sub { push @sql => $_[1]; $_[1] =~ m/^SELECT current_schema\(\), / ? ($ns, $file) : $_[1] eq "SELECT $path" ? $file : $ns }]);
    };

    my $dbh = $answer->('main', '/data/app.duckdb');
    is([$D->_namespace_and_scan_key($dbh)],                  ['main', join("\0" => 'DuckDB', '/data/app.duckdb', 'main')], "Connecting reads the namespace and the key");
    is(\@sql,                                                ["SELECT current_schema(), $path"],                           "in one query");
    is($D->scan_cache_key($dbh, 'main'),                     join("\0" => 'DuckDB', '/data/app.duckdb', 'main'),           "the same key as scan_cache_key()");
    is([$D->_namespace_and_scan_key($answer->('main', ''))], ['main', undef],                                              "No key for an in-memory database");
};

$dbh = mock {} => (add => [selectall_arrayref => sub { [["caf\xc3\xa9", undef, 1], ['plain', "\xe2\x98\xba", 2]] }]);
is($D->_rows($dbh, 'SQL'), [["caf\x{e9}", undef, 1], ['plain', "\x{263a}", 2]], "Scan rows are decoded from UTF-8");
my %messages = (
    'Constraint Error: Duplicate key "id: 1" violates primary key constraint.'                                     => 'unique_violation',
    'Constraint Error: Duplicate key "u: 1" violates unique constraint.'                                           => 'unique_violation',
    'Constraint Error: PRIMARY KEY or UNIQUE constraint violation: duplicate key "1"'                              => 'unique_violation',
    'Constraint Error: NOT NULL constraint failed: t.n'                                                            => 'not_null_violation',
    'Constraint Error: CHECK constraint failed on table t with expression CHECK((c > 0))'                          => 'check_violation',
    'Constraint Error: Violates foreign key constraint because key "id: 9" does not exist in the referenced table' => 'foreign_key_violation',
    'TransactionContext Error: Catalog write-write conflict on alter with "t"'                                     => 'serialization_failure',
    'TransactionContext Error: Conflict on tuple deletion!'                                                        => 'serialization_failure',
    'Catalog Error: Table with name nope does not exist!'                                                          => undef,
);
is($D->error_kind(1, 'S1000', $_),    $messages{$_}, "Kind from the message: $_") for sort keys %messages;
is($D->error_kind(1, 'S1000', undef), undef,         "No message, no kind");

my @values = ("caf\xc3\xa9", undef, 1, [1], 'plain');
$D->text_from_db(@values);
is(\@values, ["caf\x{e9}", undef, 1, [1], 'plain'], "text_from_db decodes in place");

my $latin = "caf\xe9";
ok(!utf8::is_utf8($latin), "A Latin-1 string that was never upgraded");
$D->text_to_db($latin);
ok(utf8::is_utf8($latin), "is upgraded in place");
is($latin, "caf\x{e9}", "without changing its characters");

require DBIx::QuickORM::Dialect;
my $bytes = "caf\xc3\xa9";
DBIx::QuickORM::Dialect->text_from_db($bytes);
is($bytes, "caf\xc3\xa9", "The base dialect does not decode");

subtest upsert => sub {
    require DBIx::QuickORM::Map;
    my $map = DBIx::QuickORM::Map->new(
        tables => {
            parents  => {pk => ['id'], fields => {id => {}, name => {}}},
            children => {pk => ['id'], fields => {id => {}, parent_id => {}}, fk => {parents => [{parent_id => 'id'}]}},
        },
    );
    my $duck = DBIx::QuickORM::Dialect->for_name('duckdb');
    is($duck->supports_upsert($map->table_ref('children'), $map, [['parent_id', 'x']]), 1, "A table nothing references takes the native path");
    is($duck->supports_upsert($map->table_ref('parents'), $map, [['name', 'x']]),       0, "DO UPDATE on a referenced table does not");
    is($duck->supports_upsert($map->table_ref('parents'), $map, []),                    1, "DO NOTHING on it does");
    is($duck->supports_upsert({name => 'v', view => 1}, $map, []),                      0, "A view takes the composed path");
    is($duck->supports_returning_update($map->table_ref('parents'), $map),              0, "UPDATE ... RETURNING is refused on a referenced table");
    is($duck->supports_returning_update($map->table_ref('children'), $map),             1, "but not on a table nothing references");
    is($duck->supports_returning_update,                                                1, "Without a table it says what DuckDB can do");
};

subtest bind_attrs => sub {
    my $d = DBIx::QuickORM::Dialect->for_name('duckdb');
    is($d->bind_attrs({type => $_, affinity => 'string'}), {TYPE => DBI::SQL_VARCHAR()}, "$_ binds as text") for qw/varchar text json enum/;
    is($d->bind_attrs({type => $_, affinity => 'string'}), undef, "$_ does not") for 'date', 'timestamp', 'varchar[]';
    my $text = {TYPE => DBI::SQL_VARCHAR()};
    is($d->bind_attrs({type => 'bit', affinity => 'string'}), $text, "a bit string binds as text");

    my $int = $d->bind_attrs({type => 'bigint', db_type => 'BIGINT', affinity => 'numeric'});
    is($int->($_),    $text, "integer $_ binds as text") for '9007199254740993', '-9007199254740993', 12;
    is($int->($_),    undef, "integer $_ does not") for '2.4', '1e20', '1234567890123456.5', 'abc';
    is($int->(undef), undef, "nor does NULL");

    my $double = {TYPE => DBI::SQL_DOUBLE()};
    for my $type (qw/integer tinyint float double/) {
        my $pick = $d->bind_attrs({type => $type, affinity => 'numeric'});
        is($pick->($_), $double, "$type $_ is not sent as a boolean") for 0, 1;
        is($pick->($_), undef, "$type needs nothing for other values") for 2, '-1.5', undef;
    }

    my $dec = $d->bind_attrs({type => 'decimal', db_type => 'DECIMAL(10,2)', affinity => 'numeric'});
    is($dec->($_),    $text, "decimal $_ binds as text") for '1.23',  '-1.2',      5,       '00000000001.5', '1234567890123456.789';
    is($dec->($_),    undef, "decimal $_ does not")      for '1.234', '123456789', '1e-05', 'abc',           '0.0333333333333333';
    is($dec->(undef), undef, "nor does NULL");
    is($d->bind_attrs({type => 'decimal', db_type  => 'decimal'})->('1.234'),     $text,                 "A decimal with no size has 3 digits after the point");
    is($d->bind_attrs({type => 'decimal', db_type  => 'decimal(2,2)'})->(1),      $double,               "A 1 that a decimal column cannot hold is sent as a number");
    is($d->bind_attrs({type => 'decimal', db_type  => 'decimal(20)'})->('1.234'), undef,                 "A decimal with only a precision has no digits after the point");
    is($d->bind_attrs({type => 'blob',    affinity => 'binary'}),                 $d->binary_bind_attrs, "a blob binds as bytes");
};

# DBD::DuckDB is optional, so most CPAN Testers machines do not have it.
sub duckdb_or_skip {
    skip_all 'DBD::DuckDB is not installed' unless eval { require DBD::DuckDB; 1 };
    return DBI->connect('dbi:DuckDB:dbname=:memory:', '', '', {RaiseError => 1, PrintError => 0});
}

subtest compare_numbers => sub {
    my $dbh = duckdb_or_skip();
    $dbh->do('CREATE TABLE big (id BIGINT PRIMARY KEY, n INTEGER, d DECIMAL(10,2))');
    $dbh->do("INSERT INTO big VALUES (4, 1, 0.03), (9007199254740992, 2, 1), (9007199254740993, 3, 2)");
    my $big   = DBIx::QuickORM->new(connect => sub { $dbh })->handle('big');
    my $count = sub { $big->where({@_})->count };

    is($count->(id => [4, '9007199254740993']), 2, "A small and a large integer in one list");
    is($count->(id => {-between => [4, '9007199254740992']}), 2, "and in a range");
    is($count->(n  => {'<'      => '1700000000000000'}),      3, "A number too large for an INTEGER column can be compared with it");
    is($count->(d  => {'<'      => 1 / 30}),                  1, "A small Perl number is not rounded first");
    $big->where({id => [4, '9007199254740993']})->delete;
    is($dbh->selectcol_arrayref('SELECT CAST(id AS VARCHAR) FROM big'), ['9007199254740992'], "A delete leaves the other row");
};

subtest compare_with_0_and_1 => sub {
    my $dbh = duckdb_or_skip();
    $dbh->do('CREATE TABLE scores (id INTEGER PRIMARY KEY, i INTEGER, t TINYINT, b BIGINT, r REAL, d DOUBLE, m DECIMAL(10,2), s DECIMAL(2,2))');
    my $scores = DBIx::QuickORM->new(connect => sub { $dbh })->handle('scores');
    $dbh->do("INSERT INTO scores VALUES (1, -2, -2, -2, -2, -2, -2, -0.5), (2, 0, 0, 0, 0, 0, 0, 0), (3, 3, 3, 3, 3, 3, 3, 0.5)");

    for my $field (qw/i t b r d m s/) {
        my $count = sub { $scores->where({$field => $_[0]})->count };
        is($count->({'>'      => 0}),       1,                     "$field > 0");
        is($count->({'<='     => 1}),       $field eq 's' ? 3 : 2, "$field <= 1");
        is($count->({-between => [-5, 0]}), 2,                     "$field from -5 to 0");
        is($count->({-between => [0, 5]}),  2,                     "$field from 0 to 5");
        is($count->([0, 1]), 1, "$field in a list of 0 and 1");
    }

    $scores->insert({id => 4, i => 1, t => 0, b => 1, r => 0, d => 1, m => 1, s => 0});
    is($dbh->selectrow_arrayref('SELECT i, t, b, r, d FROM scores WHERE id = 4'), [1, 0, 1, 0, 1], "0 and 1 are stored as numbers");
};

done_testing;
