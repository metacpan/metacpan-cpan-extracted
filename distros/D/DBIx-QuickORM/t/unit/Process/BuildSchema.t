# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Process::BuildSchema;

# Enums are defined for an ORM class, so this namespace stands in for one.
{

    package BST::ORM;
    use DBIx::QuickORM::DSL qw/:orm enum/;
    enum mood => ['a', 'b'];
    enum one  => ['a'];
}

my $pg = DBIx::QuickORM::Dialect->for_name('postgresql');
my $sq = DBIx::QuickORM::Dialect->for_name('sqlite');

my $table = sub {
    my ($name, @columns) = @_;
    return {name => $name, spec => {columns => [{name => 'id', db_type => 'integer'}, @columns], pk => ['id'], indexes => []}};
};
# A table or view given as SQL, as DBIx::QuickORM::DSL's table_schema gives it: plain SQL is for any dialect.
sub raw {
    my ($name, $sql, $depends) = @_;
    $sql = {any => $sql} unless ref($sql) eq 'HASH';
    return {name => $name, raw => [{sql => $sql, depends => $depends // []}]};
}

sub view {
    my ($name, $sql, $depends, $columns) = @_;
    $sql = {any => $sql} unless ref($sql) eq 'HASH';
    return {name => $name, view => {entries => [{sql => $sql, depends => $depends // [], columns => $columns // {}}]}};
}

my $build = sub { [DBIx::QuickORM::Process::BuildSchema->new(dialect => shift, tables => [@_])->statements] };

subtest order => sub {
    my $got = $build->(
        $pg,
        $table->('c', {name => 'b', db_type => 'integer', references => {table => 'b', column => 'id'}}),
        raw('raw', {postgresql => 'CREATE TABLE raw (c integer REFERENCES c (id));'}, ['c']),
        $table->('b', {name => 'a',  db_type => 'integer', references => {table => 'a', column => 'id'}}),
        $table->('a', {name => 'me', db_type => 'integer', references => {table => 'a', column => 'id'}}),
    );
    is([map { m/^CREATE TABLE "?(\w+)/ } @$got], [qw/a b c raw/],                                  "Every table follows the tables it references, raw SQL by its depends");
    is($got->[-1],                               'CREATE TABLE raw (c integer REFERENCES c (id))', "The trailing semicolon is dropped");
    like($got->[0], qr/FOREIGN KEY \("me"\) REFERENCES "a" \("id"\)/, "A table may reference itself");
};

subtest cycles => sub {
    my @tables = ($table->('x', {name => 'y', db_type => 'integer', references => {table => 'y', column => 'id'}}), $table->('y', {name => 'x', db_type => 'integer', references => {table => 'x', column => 'id'}}));
    my $got    = $build->($pg, @tables);
    is(scalar(@$got), 3, "Two tables and one key added later");
    like($got->[2],                       qr/^ALTER TABLE "\w" ADD FOREIGN KEY/, "The key closing the cycle comes after both tables");
    like(dies { $build->($sq, @tables) }, qr/SQLite cannot add a foreign key/,   "SQLite cannot");
    for my $names (['r', 's'], ['s', 'r']) {
        my ($raw, $built) = @$names;
        my $got = $build->($pg, raw($raw, 'CREATE TABLE raw', [$built]), $table->($built, {name => 'o', db_type => 'integer', references => {table => $raw, column => 'id'}}));
        is([map { m/^(\w+ \w+)/ } @$got], ['CREATE TABLE', 'CREATE TABLE', 'ALTER TABLE'], "A cycle through raw SQL ($raw raw) adds the builder table's key later");
        like($got->[0], qr/^CREATE TABLE "$built"/, "the builder table first");
    }
    like(dies { $build->($pg, raw('r', 'x', ['s']), raw('s', 'y', ['r'])) }, qr/The tables 'r', 's' depend on each other, and raw SQL tables cannot add their keys later/, "A cycle of raw SQL alone croaks");
};

subtest resolve => sub {
    my $got = $build->($pg, $table->('t', {name => 'n', db_type => {any_mysql => 'int', postgresql => 'int4'}, collate => {postgresql => 'C'}}));
    like($got->[0],                                                                                              qr/"n" int4 COLLATE "C"/,                                                             "Types and collations are picked for the dialect");
    like(dies { $build->($sq, $table->('t', {name => 'n', db_type => 'int', collate => {postgresql => 'C'}})) }, qr/The column 'n' of the table 't' has no collation for SQLite/,                      "A missing collation croaks");
    like(dies { $build->($sq, $table->('t', {name => 'n', db_type => {postgresql => 'int4'}})) },                qr/The column 'n' has no type for SQLite/,                                            "as does a missing type");
    like(dies { $build->($sq, raw('r', {postgresql => 'x'}, [])) },                                              qr/The table 'r' gives no SQL for the SQLite dialect: give it, or 'sqlite => undef'/, "and missing raw SQL");
    like(dies { $build->($sq, $table->('t'), $table->('t')) },                                                   qr/The table 't' is defined twice/,                                                   "Two definitions of a table croak");
};

subtest views => sub {
    my $got = $build->(
        $pg,
        view('v2', {postgresql => \'SELECT * FROM v1;', mysql => 'x'}, ['v1']),
        view('v1', 'SELECT * FROM t',                                  ['t']),
        $table->('t'),
    );
    is($got, ['CREATE TABLE "t" ("id" integer, PRIMARY KEY ("id"))', 'CREATE VIEW "v1" AS SELECT * FROM t', 'CREATE VIEW "v2" AS SELECT * FROM v1'], "Views follow every table, and the views they read");
    like(dies { $build->($sq, view('v', {postgresql => 'x'}, [])) }, qr/The view 'v' gives no SQL for the SQLite dialect/, "A missing query croaks");
    like(dies { $build->($pg, view('a', 'x', ['b']), view('b', 'y', ['a'])) }, qr/The views 'a', 'b' depend on each other/, "as do views that read each other");
    like(dies { $build->($pg, $table->('t'), view('t', 'x', [])) }, qr/The table 't' is defined twice/, "A view may not share a table's name");
};

subtest orm_level => sub {
    my $orm = {
        settings   => [['search_path', 'app']],
        extensions => ['pgcrypto'],
        sql        => [{sql => {any => \'SELECT 1;'}, after => 0}, {sql => {sqlite => 'SELECT 2'}, after => 0}, {sql => {any => 'SELECT 3'}, after => 1}],
    };
    my $t   = $table->('t', {name => 'm', enum => 'mood'});
    my $got = [DBIx::QuickORM::Process::BuildSchema->new(dialect => $pg, tables => [$t, view('v', 'SELECT 9', [])], orm => $orm, namespace => 'BST::ORM')->statements];
    is(
        $got,
        [q{SET search_path = 'app'}, 'CREATE EXTENSION IF NOT EXISTS "pgcrypto"', q{CREATE TYPE "mood" AS ENUM ('a', 'b')}, 'SELECT 1', 'CREATE TABLE "t" ("id" integer, "m" "mood", PRIMARY KEY ("id"))', 'CREATE VIEW "v" AS SELECT 9', 'SELECT 3'],
        "Settings, extensions, enums, SQL, tables, views, then SQL given after, other databases' SQL left out"
    );

    my $sqlite = [DBIx::QuickORM::Process::BuildSchema->new(dialect => $sq, tables => [$t], orm => {%$orm, extensions => [], settings => []}, namespace => 'BST::ORM')->statements];
    is($sqlite, ['SELECT 1', 'SELECT 2', q{CREATE TABLE "t" ("id" integer, "m" text, PRIMARY KEY ("id"), CHECK ("m" IN ('a', 'b')))}, 'SELECT 3'], "On SQLite an enum column is text with a check");
    like(dies { DBIx::QuickORM::Process::BuildSchema->new(dialect => $pg, tables => [$table->('t', {name => 'm', enum => 'nope'})], namespace => 'BST::ORM')->statements }, qr/The column 'm' of the table 't' uses the enum 'nope', which nothing defines for BST::ORM/, "An unknown enum croaks");
    like(dies { $build->($pg, $table->('t', {name => 'm', enum => 'mood'})) },                                                                                              qr/uses the enum 'mood', but this ORM is no ORM class/,                                       "A named enum needs an ORM class");

    my $own = [DBIx::QuickORM::Process::BuildSchema->new(dialect => $pg, tables => [$table->('t', {name => 'm', enum => ['x', 'y']})])->statements];
    is($own, [q{CREATE TYPE "t_enum_1" AS ENUM ('x', 'y')}, 'CREATE TABLE "t" ("id" integer, "m" "t_enum_1", PRIMARY KEY ("id"))'], "A one-off enum is created just before its table");

    my $enums = DBIx::QuickORM::Process::BuildSchema->new(dialect => $pg, tables => [$t], namespace => 'BST::ORM');
    is([$enums->enum_statements], [q{CREATE TYPE "mood" AS ENUM ('a', 'b')}], "enum_statements gives the named enums the tables use");
};

subtest map_tables => sub {
    my $got = DBIx::QuickORM::Process::BuildSchema->new(
        dialect => $sq,
        tables  => [
            $table->('o', {name => 'name', db_type => 'text', unique => 1}),
            {name => 't', spec => {columns => [{name => 'id', db_type => 'integer'}, {name => 'o', db_type => 'integer', references => {table => 'o', column => 'id'}}, {name => 'g', db_type => 'integer', generated => \'id + 1'}, {name => 'n', db_type => 'integer', default => 0}], pk => ['id'], uniques => [{columns => ['o', 'n']}, {columns => ['id']}]}},
            raw('raw', 'CREATE TABLE raw (a int)', []),
            view('rv', 'SELECT 1',                                                       []),
            view('hv', sub { $_[0]->handle('t')->where({n => 3})->fields(['id', 'n']) }, ['t']),
        ],
    )->map_tables;

    is([sort keys %$got],                                                          [qw/hv o t/],                      "Tables and views given as SQL are left out");
    is($got->{t}->{pk},                                                            ['id'],                            "The primary key");
    is($got->{t}->{unique},                                                        [['n', 'o']],                      "unique keys, sorted, without the primary key");
    is($got->{o}->{unique},                                                        [['name']],                        "a field's unique too");
    is($got->{t}->{fk},                                                            {o => [{o => 'id'}]},              "foreign keys");
    is({map { $_ => $got->{t}->{fields}->{$_}->{db_fills} ? 1 : 0 } qw/id o g n/}, {id => 1, o => 0, g => 1, n => 1}, "Fills: the rowid alias, a generated column, a default");
    ok($got->{t}->{fields}->{g}->{db_refuses_value}, "A generated column refuses a value");
    is($got->{t}->{fields}->{n}->{affinity}, 'numeric',   "Field facts come from the dialect");
    is($got->{hv}->{view},                   1,           "A view from a handle is a view");
    is([sort keys %{$got->{hv}->{fields}}],  ['id', 'n'], "with the fields it selects");
    ok(!$got->{hv}->{fields}->{id}->{db_fills}, "and no fill facts");

    my $literal = DBIx::QuickORM::Process::BuildSchema->new(dialect => $sq, tables => [{name => 'l', spec => {columns => [{name => 'a', sql => \'int NOT NULL'}], pk => undef}}])->map_tables;
    is($literal->{l}->{fields}->{a}->{db_type}, 'int', "A column given as SQL maps with the type its SQL starts with");
    ok(!$literal->{l}->{fields}->{a}->{db_fills}, "and no fill facts");
    like(
        dies {
            DBIx::QuickORM::Process::BuildSchema->new(dialect => $sq, tables => [$table->('t'), view('hv', sub { 1 }, [])])->map_tables
        },
        qr/must return a handle/,
        "A view's code returns a handle"
    );
    like(
        dies {
            DBIx::QuickORM::Process::BuildSchema->new(dialect => $sq, tables => [$table->('t'), view('hv', sub { $_[0]->handle(\'SELECT 1') }, [])])->map_tables
        },
        qr/is built from a handle on a query, whose columns cannot be traced/,
        "A query source cannot be traced"
    );

    my @sql = DBIx::QuickORM::Process::BuildSchema->new(dialect => $sq, tables => [$table->('t', {name => 'n', db_type => 'text'}), view('hv', sub { $_[0]->handle('t')->where({n => "it's"})->fields(['id']) }, ['t'])])->statements;
    like($sql[-1], qr/^CREATE VIEW "hv" AS SELECT "id" FROM "t" WHERE .*'it''s'/, "Its statement writes the binds in");
};

subtest per_dialect => sub {
    my %d = map { ($_ => DBIx::QuickORM::Dialect->for_name($_)) } qw/postgresql mysql mariadb sqlite duckdb/;
    my $t = {name => 'r', raw => [{sql => {postgresql => 'PG', mysql => 'MY'}, depends => []}, {sql => {any_mysql => 'ANYMY', any => 'ANY'}, depends => []}]};
    is($build->($d{$_}, $t), [{postgresql => 'PG', mysql => 'MY', mariadb => 'ANYMY', sqlite => 'ANY', duckdb => 'ANY'}->{$_}], "$_ picks the exact dialect, then any_mysql, then any") for sort keys %d;

    my $only = {name => 'r', raw => [{sql => {any => undef, postgresql => 'PG'}, depends => []}]};
    is($build->($d{postgresql}, $only), ['PG'], "any => undef with a dialect builds it there");
    is($build->($d{sqlite},     $only), [],     "and leaves it out elsewhere");

    my $deps = [
        $table->('a'), $table->('b'),
        {name => 'r', raw => [{sql => {postgresql => 'CREATE TABLE r'}, depends => ['b']}, {sql => {sqlite => 'CREATE TABLE r'}, depends => []}]},
        {name => 'b', raw => [{sql => {any        => 'CREATE TABLE b'}, depends => []}]},
    ];
    shift @$deps for 1 .. 2;
    is($build->($d{postgresql}, @$deps), ['CREATE TABLE b', 'CREATE TABLE r'], "Each call's depends applies to its own dialects");

    my $v = view('v', {any => undef, sqlite => 'SELECT 1'}, []);
    is($build->($d{postgresql}, $v), [],                              "A view skipped on a dialect is left out");
    is($build->($d{sqlite},     $v), ['CREATE VIEW "v" AS SELECT 1'], "and built where given");
};

subtest view_binary_bind => sub {
    require DBIx::QuickORM::Value;
    my %literal = (postgresql => q{'\x01ff'::bytea}, sqlite => q{X'01ff'}, duckdb => q{'\x01\xFF'::BLOB}, mysql => q{X'01ff'}, mariadb => q{X'01ff'});
    for my $name (sort keys %literal) {
        my @sql = DBIx::QuickORM::Process::BuildSchema->new(
            dialect => DBIx::QuickORM::Dialect->for_name($name),
            tables  => [
                $table->('t', {name => 'data', db_type => 'blob'}),
                view('bv', sub { $_[0]->handle('t')->where({data => DBIx::QuickORM::Value::binary("\x01\xff")})->fields(['id']) }, ['t']),
            ],
        )->statements;
        like($sql[-1], qr/^CREATE VIEW \S+ AS SELECT .*= \Q$literal{$name}\E/, "$name: a view built from a handle writes a binary bind as the dialect's literal");
    }
};

subtest handle_views => sub {
    my @tables = (
        $table->('u', {name => 'n',     db_type => 'integer'}, {name => 'o', db_type => 'integer', references => {table => 'o', column => 'id'}}),
        $table->('o', {name => 'label', db_type => 'text'}),
    );
    my $join = view('jv', {any => sub { $_[0]->handle('u')->join('o')->fields({uid => 'u.id', label => 'o.label', twice => \'u.n * 2'}) }}, ['u', 'o'], {twice => 'integer'});
    my $map  = DBIx::QuickORM::Process::BuildSchema->new(dialect => $sq, tables => [@tables, $join])->map_tables;
    is([sort keys %{$map->{jv}->{fields}}],      ['label', 'twice', 'uid'], "A join's columns, aliased");
    is($map->{jv}->{fields}->{label}->{db_type}, 'text',                    "a traced column keeps its field's type");
    is($map->{jv}->{fields}->{twice}->{db_type}, 'integer',                 "a computed one takes the type given in columns");

    my $missing = view('jv', {any => sub { $_[0]->handle('u')->fields({twice => \'n * 2'}) }}, ['u']);
    like(dies { DBIx::QuickORM::Process::BuildSchema->new(dialect => $sq, tables => [@tables, $missing])->map_tables }, qr/The view 'jv' selects 'twice', which no table field gives: give the column type in 'columns'/, "An untraced column without a type croaks");
};

subtest groups => sub {
    my $orm    = {settings => [], extensions => [], sql => [{sql => {any => 'SELECT 3'}, after => 1}]};
    my @groups = DBIx::QuickORM::Process::BuildSchema->new(
        dialect   => $pg,
        orm       => $orm,
        namespace => 'BST::ORM',
        tables    => [$table->('a', {name => 'm', enum => 'one'}), $table->('b', {name => 'a', db_type => 'integer', references => {table => 'a', column => 'id'}}), view('v', 'SELECT 1', [])],
    )->groups;
    is([map { scalar @$_ } @groups], [1, 1, 1, 1, 1], "The statements before the tables, each table, each view, and the SQL after, each a group");
    like($groups[0]->[0], qr/^CREATE TYPE/, "the enum first");
    like($groups[3]->[0], qr/^CREATE VIEW/, "a view after the tables");
    is($groups[4], ['SELECT 3'], "the SQL after last");

    my @pretty = DBIx::QuickORM::Process::BuildSchema->new(dialect => $pg, tables => [$table->('a')], pretty => 1)->statements;
    like($pretty[0], qr/^CREATE TABLE "a" \(\n    "id"\s+integer\b/, "pretty reaches the tables");
};

subtest construction => sub {
    like(dies { DBIx::QuickORM::Process::BuildSchema->new(tables  => []) },  qr/'dialect' is required/,        "A dialect is required");
    like(dies { DBIx::QuickORM::Process::BuildSchema->new(dialect => $pg) }, qr/'tables' must be an arrayref/, "and the tables");
};

done_testing;
