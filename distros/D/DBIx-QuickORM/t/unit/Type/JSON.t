# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;
use DBIx::QuickORM::Test::TypeMapper;

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Type::JSON;
use DBIx::QuickORM::Dialect;

my $T      = 'DBIx::QuickORM::Type::JSON';
my %STRING = (affinity => 'string');

subtest claims => sub {
    my $D = DBIx::QuickORM::Dialect->for_name('mariadb');
    ok(takes($T,  $D, 'prefs',     {type => $_}), "A '$_' field is claimed") for qw/json jsonb/;
    ok(takes($T,  $D, $_,          \%STRING),     "'$_' matches by name")    for qw/json data_json json_data a_json_b JSON_x/;
    ok(!takes($T, $D, $_,          \%STRING),     "'$_' does not")           for qw/jsonish xjson data/;
    ok(!takes($T, $D, 'data_json', {affinity => 'numeric'}), "A field that is not a string does not match");
    is(warnings { ok(!takes($T, $D, 'data_json', {}), "nor does a record with no affinity") }, [], "which gives no warnings");
};

subtest convert => sub {
    my $data = {b => [1, "caf\x{e9}"], a => undef};
    my $text = $T->deflate($data, \%STRING);
    is($text,                        qq/{"a":null,"b":[1,"caf\x{e9}"]}/, "A reference deflates to canonical JSON text, as characters");
    is($T->inflate($text, \%STRING), $data,                              "which inflates back");

    my $bytes = $text;
    utf8::encode($bytes);
    is($T->inflate($bytes, \%STRING), $data, "Text returned as UTF-8 bytes inflates too");

    is($T->deflate('{"x":1}', \%STRING), '{"x":1}', "A plain value is taken as encoded and sent as given");
    is($T->inflate('"hi"', \%STRING),    'hi',      "Any JSON value inflates, including a top-level string");
    is($T->is_inflated('{"x":1}'),       undef,     "A plain value may be JSON text or not, so is_inflated cannot tell");
    is($T->is_inflated('hi'),            undef,     "even one that is not JSON text");
    is($T->is_inflated({x => 1}),        1,         "A reference is inflated");
    is($T->is_inflated([1]),             1,         "an array too");

    ok(!$T->inflated_is_immutable_for_cache, "Inflated data can change, so rows hand out copies");
    ok($T->inflate_on_each_read,             "made by decoding the JSON again, which is faster than copying");
    my $wide = qq/{"k":"caf\x{e9} \x{263a}"}/;
    ok(utf8::is_utf8($wide), "(wide text carries the UTF-8 flag)");
    is($T->inflate($wide, \%STRING), {k => "caf\x{e9} \x{263a}"}, "Text with the UTF-8 flag decodes as characters");
    my $encoded = $wide;
    utf8::encode($encoded);
    is($T->inflate($encoded, \%STRING), {k => "caf\x{e9} \x{263a}"}, "and the same text as UTF-8 bytes decodes the same");
    my $copy = $T->clone_inflated($data);
    is($copy, $data, "clone_inflated copies inflated data");
    ok($copy != $data && $copy->{b} != $data->{b}, "deeply");
    my $bools = $T->inflate('{"t":true,"f":false}', \%STRING);
    is($T->deflate($T->clone_inflated($bools), \%STRING), '{"f":false,"t":true}', "Copied booleans still deflate as booleans");
};

subtest TO_JSON => sub {
    is($T->TO_JSON(\%STRING, undef, '{"a":[1,2]}'), {a => [1, 2]}, "The JSON text decodes to its data");
    is($T->TO_JSON('[null]'),                       [undef],       "with only the raw value given too");
    my $data = {a => 1};
    ref_is($T->TO_JSON(\%STRING, undef, $data), $data, "Data already decoded is returned unchanged");
};

subtest through_the_orm => sub {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE docs (id INTEGER PRIMARY KEY, data JSON, extra_json TEXT, note TEXT)");
    my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);

    is($orm->db_map->field(docs  => $_)->{orm_type}, $T, "'$_' is autotyped") for qw/data extra_json/;
    ok(!$orm->db_map->field(docs => 'note')->{orm_type}, "'note' is not");

    $orm->insert(docs => {id => 1, data => {k => [1, 2]}, extra_json => '[3]'});
    is([$dbh->selectrow_array('SELECT data, extra_json FROM docs')], ['{"k":[1,2]}', '[3]'], "The ORM deflates references and sends plain values as given");
};

subtest column_types => sub {
    my %d = map {
        $_ => do { require "DBIx/QuickORM/Dialect/$_.pm"; "DBIx::QuickORM::Dialect::$_"->new(server_version => $_ eq 'MariaDB' ? 10_007_000 : $_ eq 'PostgreSQL' ? 170000 : 1) }
    } qw/PostgreSQL MySQL MariaDB SQLite DuckDB/;
    my $column = sub { column_for($T, @_) };
    is({map { $_ => $column->($d{$_}) } keys %d},                                    {PostgreSQL => 'jsonb', MySQL => 'json', MariaDB => 'json', SQLite => 'json', DuckDB => 'json'}, "The column type for each backend");
    is($column->(DBIx::QuickORM::Dialect::PostgreSQL->new(server_version => 90300)), 'json',                                                                                          "PostgreSQL before 9.4 has no jsonb");

    is($column->($d{SQLite}, {json => undef}), 'text', "With json skipped, the column is text");
};

# Test origin: AI
subtest validate_raw => sub {
    ok($T->validate_raw('{"a":1}'), "JSON text fits");
    ok($T->validate_raw('"x"'),     "a JSON string too");
    ok(!$T->validate_raw('{a:1}'),  "Other text does not");
    ok(!$T->validate_raw({a => 1}), "nor does a reference");
};

done_testing;
