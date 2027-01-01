# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::SchemaBuilder::Table::Temp;
use DBIx::QuickORM::Value qw/sql/;

my $orm = bless {}, 'My::FakeORM';
my $new = sub { DBIx::QuickORM::SchemaBuilder::Table->new(orm => $orm, name => 't') };

subtest construction => sub {
    ok(DBIx::QuickORM::SchemaBuilder::Table->new(name => 't'), "The base builder needs no ORM");
    like(dies { DBIx::QuickORM::SchemaBuilder::Table->new(orm => $orm) },       qr/needs a 'name'/,  "but a name");
    like(dies { DBIx::QuickORM::SchemaBuilder::Table::Temp->new(name => 't') }, qr/needs the 'orm'/, "A temporary table builder needs the ORM");
};

subtest spec => sub {
    my $b = $new->();
    ref_is($b->add_column('id', {db_type => 'integer', primary_key => 1}),                                                 $b, "Describing methods return the builder");
    ref_is($b->add_field('code', {db_type => {mysql => 'varchar(5)', postgresql => 'text'}, unique => 1, default => 'x'}), $b, "add_field is add_column by another name");
    $b->add_column('note', \'text');
    $b->add_column('n',    sql('integer DEFAULT ?', 3));
    $b->add_column('bare');
    $b->add_index('code');
    $b->add_index(['code', 'id'], {name => 'ci', unique => 1});
    $b->row_class(undef);

    is(
        $b->spec,
        {
            columns => [
                {name => 'id',   db_type => 'integer', primary_key => 1},
                {name => 'code', db_type => {mysql => 'varchar(5)', postgresql => 'text'}, unique => 1, default => 'x'},
                {name => 'note', sql     => \'text'},
                {name => 'n',    sql     => sql('integer DEFAULT ?', 3)},
                {name => 'bare'},
            ],
            indexes      => [{columns => ['code']}, {columns => ['code', 'id'], name => 'ci', unique => 1}],
            pk           => ['id'],
            checks       => [],
            uniques      => [],
            foreign_keys => [],
            row_class    => undef,
        },
        "spec() gives the description as plain data, a column given as SQL keeping its name"
    );
    ok(!exists($new->()->add_column('a')->spec->{row_class}), "row_class is in the spec only when row_class() was called");

    like(dies { $new->()->add_column(\'note text') },        qr/add_column\(\) takes the column's name first: add_column\('note', \\'text'\)/,                                                "The bare SQL form croaks, naming the new one");
    like(dies { $new->()->add_field(\'note text') },         qr/add_column\(\) takes the column's name first/,                                                                                "through add_field too");
    like(dies { $new->()->add_column('a', \'text', 'x') },   qr/add_column\('a'\) takes one hashref of options, or SQL/,                                                                      "SQL takes nothing after it");
    like(dies { $new->()->add_column('a', db_type => 'x') }, qr/add_column\('a'\) takes one hashref of options, or SQL/,                                                                      "Options are a hashref, not a list");
    like(dies { $new->()->add_column('a', 'integer') },      qr/add_column\('a'\) takes a hashref of options, \\\$sql, or an sql\(\) marker\. Write the type as \{db_type => 'integer'\} at/, "nor a plain string");
    like(dies { $new->()->add_column('') },                  qr/add_column\(\) needs a column name/,                                                                                          "A name is required");
};

subtest column_options => sub {
    my $b = $new->();
    $b->add_column('id',    {db_type => 'integer', not_null => 1, identity => 1, check => \'id > 0', collate => {postgresql => 'C', mysql => 'utf8mb4_bin'}});
    $b->add_column('tok',   {type    => 'UUID'});
    $b->add_column('at',    {db_type => 'timestamp', default   => \'CURRENT_TIMESTAMP', indexed => 1});
    $b->add_column('total', {db_type => 'integer',   generated => \'id * 2'});
    $b->add_column('body',  {db_type => 'text',      indexed   => {postgresql => {using => \'gin (body)'}, sqlite => undef}});

    is(
        $b->spec->{columns},
        [
            {name => 'id',    db_type => 'integer', not_null => 1, identity => 1, check => \'id > 0', collate => {postgresql => 'C', mysql => 'utf8mb4_bin'}},
            {name => 'tok',   type    => 'UUID'},
            {name => 'at',    db_type => 'timestamp', default   => \'CURRENT_TIMESTAMP', indexed => 1},
            {name => 'total', db_type => 'integer',   generated => \'id * 2'},
            {name => 'body',  db_type => 'text',      indexed   => {postgresql => {using => \'gin (body)'}, sqlite => undef}},
        ],
        "Each option is kept under its name"
    );

    like(dies { $new->()->add_column('a', {db_type => 'integer', null => 0}) },        qr/column 'a' got unknown option\(s\): null/,                 "The old null option is gone");
    like(dies { $new->()->add_column('a', {orm_type => 'UUID', index => 1}) },         qr/column 'a' got unknown option\(s\): index, orm_type/,      "as are orm_type and index");
    like(dies { $new->()->add_column('a', {db_type => 'integer', on_delete => 'x'}) }, qr/column 'a' got unknown option\(s\): on_delete/,            "Actions go inside references");
    like(dies { $new->()->add_column('a', {db_type => 'integer', check => 'a > 0'}) }, qr/column 'a': 'check' must be \\\$sql or an sql\(\) marker/, "check is SQL");
    like(dies { $new->()->add_column('a', {generated => 'a + 1'}) },                   qr/column 'a': 'generated' must be/,                          "as is generated");
    like(dies { $new->()->add_column('a', {collate => {no_such_db => 'x'}}) },         qr/'collate' got 'no_such_db', which is not a dialect key/,   "collate names known databases");
    like(dies { $new->()->add_column('a', {db_type => {no_such_db => 'x'}}) },         qr/'db_type' got 'no_such_db', which is not a dialect key/,   "as does db_type");
    like(dies { $new->()->add_column('a', {db_type => ['x']}) },                       qr/'db_type' must be a string, or a hashref of database/,     "which is a string or a hash");
    like(dies { $new->()->add_column('a', {identity => ['x']}) },                      qr/'identity' must be a true or false value, or a hashref/,   "identity a flag or a hash");
    like(dies { $new->()->add_column('a', {identity => {no_such_db => 1}}) },          qr/'identity' got 'no_such_db', which is not a dialect key/,  "of known databases");
};

subtest references => sub {
    my $b = $new->();
    $b->add_column('org',  {db_type => 'integer', references => 'orgs'});
    $b->add_column('user', {db_type => 'integer', references => ['users',  'id']});
    $b->add_column('team', {db_type => 'integer', references => ['teams',  'id', {on_delete => 'cascade', on_update => 'restrict'}]});
    $b->add_column('grp',  {db_type => 'integer', references => ['groups', {on_delete => 'set null'}]});

    my %refs = map { ($_->{name} => $_->{references}) } @{$b->spec->{columns}};
    is(
        \%refs,
        {
            org  => {table => 'orgs',   column => 'org'},
            user => {table => 'users',  column => 'id'},
            team => {table => 'teams',  column => 'id',  on_delete => 'cascade', on_update => 'restrict'},
            grp  => {table => 'groups', column => 'grp', on_delete => 'set null'},
        },
        "references: a table (same column), a table and column, and actions in a trailing hashref"
    );

    like(dies { $new->()->add_column('x', {references => {a => 'b'}}) }, qr/column 'x': 'references' takes a table, then optionally its column/, "The old hash form croaks");
    like(dies { $new->()->add_column('x', {references => ['a', 'b', 'c']}) },            qr/'references' takes a table/,                                                           "as do extra arguments");
    like(dies { $new->()->add_column('x', {references => ['a', 'b', {cascade => 1}]}) }, qr/'references' got unknown option\(s\): cascade\. It takes 'on_delete' and 'on_update'/, "Only actions");
};

subtest constraints => sub {
    my $b = $new->();
    $b->add_column('id',  {db_type => 'integer'});
    $b->add_column('org', {db_type => 'integer'});
    ref_is($b->add_check(\'id < org', {name => 'lt'}), $b, "add_check() returns the builder");
    $b->add_check(sql('id > ?', 0));
    $b->add_unique(['id', 'org']);
    $b->add_unique('org', {name => 'one_org'});
    ref_is($b->add_foreign_key(['id', 'org'], {table => 'pairs', columns => ['a', 'b'], name => 'pair', on_delete => 'set null'}), $b, "add_foreign_key() returns the builder");
    $b->add_foreign_key('org', {table => 'orgs'});
    $b->add_foreign_key('id',  {table => 'ids', columns => 'num', on_update => 'cascade'});

    my $spec = $b->spec;
    is($spec->{checks}, [{sql => \'id < org', name => 'lt'}, {sql => sql('id > ?', 0)}], "checks");
    is($spec->{uniques}, [{columns => ['id', 'org']}, {columns => ['org'], name => 'one_org'}], "uniques, an arrayref or one column");
    is(
        $spec->{foreign_keys},
        [
            {columns => ['id', 'org'], table => 'pairs', their_columns => ['a', 'b'], name => 'pair', on_delete => 'set null'},
            {columns => ['org'],       table => 'orgs',  their_columns => ['org']},
            {columns => ['id'],        table => 'ids',   their_columns => ['num'], on_update => 'cascade'},
        ],
        "foreign keys, their columns the same names when not given"
    );

    like(dies { $new->()->add_check('a > 0') },                                                                  qr/add_check\(\) takes \\\$sql or an sql\(\) marker, then an optional hashref/,                           "add_check() takes SQL");
    like(dies { $new->()->add_check(\'a > 0', name => 'x') },                                                    qr/add_check\(\) takes \\\$sql or an sql\(\) marker/,                                                     "then a hashref, not a list");
    like(dies { $new->()->add_check(\'a > 0', 'x') },                                                            qr/add_check\(\) takes its options as a hashref/,                                                         "nor a string");
    like(dies { $new->()->add_check(\'a > 0', {bogus => 1}) },                                                   qr/add_check\(\) got unknown option\(s\): bogus\. It takes 'name'/,                                       "and only a name");
    like(dies { $new->()->add_unique() },                                                                        qr/add_unique\(\) needs a column name or an arrayref of them/,                                            "add_unique() needs columns");
    like(dies { $new->()->add_unique([]) },                                                                      qr/add_unique\(\) needs at least one column/,                                                             "at least one");
    like(dies { $new->()->add_unique('a', 'b') },                                                                qr/add_unique\(\) takes its options as a hashref/,                                                        "The old list form croaks");
    like(dies { $new->()->add_unique(['a'], {}, 'x') },                                                          qr/add_unique\(\) takes one column or an arrayref of columns, then an optional hashref/,                  "as does more");
    like(dies { $new->()->add_unique('a', {using => 'x'}) },                                                     qr/add_unique\(\) got unknown option\(s\): using\. It takes 'name'/,                                      "Uniques take a name only");
    like(dies { $new->()->add_unique([\'a']) },                                                                  qr/add_unique\(\) takes column names as plain strings/,                                                   "Columns are names");
    like(dies { $new->()->add_foreign_key('a') },                                                                qr/add_foreign_key\(\) needs the other table: \{table => \$name\}/,                                       "add_foreign_key() needs the table");
    like(dies { $new->()->add_foreign_key(['a'], 'o', ['x']) },                                                  qr/add_foreign_key\(\) takes one column or an arrayref of columns/,                                       "The old positional form croaks");
    like(dies { $new->()->add_foreign_key('a', {table => 'o', columns => ['x', 'y']}) },                         qr/as many of the other table's columns as its own/,                                                      "Both sides have one length");
    like(dies { $new->()->add_foreign_key('a', {table => 'o', cascade => 1}) },                                  qr/got unknown option\(s\): cascade\. It takes 'table', 'columns', 'name', 'on_delete', and 'on_update'/, "with known options");
    like(dies { $new->()->add_column('a', {db_type => 'integer'})->add_unique('b')->spec },                      qr/ uses the column 'b' in a key or an index/,                                                            "Uniques name added columns");
    like(dies { $new->()->add_column('a', {db_type => 'integer'})->add_foreign_key('b', {table => 'o'})->spec }, qr/ uses the column 'b' in/,                                                                              "as do foreign keys");
};

subtest primary_key => sub {
    my $p = $new->()->add_column('a', {db_type => 'integer'})->add_column('b', {db_type => 'integer'});
    ref_is($p->primary_key(['b', 'a']), $p, "primary_key() returns the builder");
    is($p->spec->{pk}, ['b', 'a'], "and sets the key in its order");
    is($new->()->add_column('a', {db_type => 'integer'})->primary_key('a')->spec->{pk}, ['a'], "One column by name");
    is($new->()->add_column('a', {db_type => 'integer'})->spec->{pk},                   undef, "No key gives undef");
    like(dies { $new->()->primary_key('a', 'b') },                                           qr/primary_key\(\) takes one column name or an arrayref of them/,      "The old list form croaks");
    like(dies { $new->()->primary_key() },                                                   qr/primary_key\(\) takes one column name/,                             "as does none");
    like(dies { $new->()->add_column('a', {primary_key => 1})->primary_key('a')->spec },     qr/^The table 't' has its primary key both in primary_key\(\) and in/, "The key is given one way");
    like(dies { $new->()->add_column('a', {db_type => 'integer'})->primary_key('b')->spec }, qr/ uses the column 'b' in a key or an index, but has/,                "of added columns");
};

subtest enum => sub {
    is($new->()->add_column('m', {enum => 'mood'})->spec->{columns}, [{name => 'm', enum => 'mood'}], "A column may name an enum");
    is($new->()->add_column('m', {enum => ['a', 'b'], not_null => 1})->spec->{columns}, [{name => 'm', enum => ['a', 'b'], not_null => 1}], "or give its values");
    is(
        $new->()->add_column('m', {enum => {namespace => 'My::ORM', name => 'mood'}})->spec->{columns},
        [{name => 'm', enum => {namespace => 'My::ORM', name => 'mood'}}],
        "or name one of another ORM class"
    );
    my $values = ['a', 'b'];
    my $b      = $new->()->add_column('m', {enum => $values});
    push @$values => 'c';
    is($b->spec->{columns}->[0]->{enum}, ['a', 'b'], "The values are copied");

    like(dies { $new->()->add_column('m', {enum => 'mood', db_type => 'text'}) }, qr/column 'm': 'enum' sets the column's type, so it takes no 'db_type' or 'type'/, "in place of a type");
    like(dies { $new->()->add_column('m', {enum => ['a'], type => 'UUID'}) },     qr/'enum' sets the column's type/,                                                 "or an ORM type");
    like(dies { $new->()->add_column('m', {enum => []}) },                        qr/column 'm': 'enum' values must be distinct plain strings/,                      "Values are given");
    like(dies { $new->()->add_column('m', {enum => ['a', 'a']}) },                qr/'enum' values must be distinct plain strings/,                                  "distinct");
    like(dies { $new->()->add_column('m', {enum => {name => 'mood'}}) },          qr/'enum' as a hashref is \{namespace => \$class, name => \$name\}/,               "The hash form takes both keys");
    like(dies { $new->()->add_column('m', {enum => ''}) },                        qr/'enum' takes an enum's name or an arrayref of values/,                          "A name is not empty");
};

subtest indexes => sub {
    my $b = $new->();
    $b->add_column('a', {db_type => 'integer', indexed => 1});
    $b->add_column('b', {db_type => 'text', indexed => {postgresql => {using => \'gin (b)'}, sqlite => undef, any_mysql => \'CREATE INDEX x ON t (b(10))'}});
    $b->add_index(['a', 'b'], {name => 'ab', dialect => {postgresql => {using => 'brin'}, duckdb => undef}});
    $b->add_index('a', {using => \'btree (a) WHERE a > 0'});
    my $spec = $b->spec;
    is($spec->{columns}->[0]->{indexed},           1,                                                     "A column may take indexed => 1");
    is($spec->{indexes}->[0]->{dialect}->{duckdb}, undef,                                                 "add_index takes per-dialect entries");
    is($spec->{indexes}->[1],                      {columns => ['a'], using => \'btree (a) WHERE a > 0'}, "and one column by name");

    like(dies { $new->()->add_column('u', {db_type => 'text', unique => 1, indexed => 1}) },                  qr/column 'u': a 'unique' column already has an index, so it takes no 'indexed'/,             "unique with indexed croaks");
    like(dies { $new->()->add_column('i', {db_type => 'text', indexed => [1]}) },                             qr/column 'i': 'indexed' must be 1, or a hashref of dialect/,                                 "indexed is 1 or a hash");
    like(dies { $new->()->add_column('i', {db_type => 'text', indexed => {no_such_db => undef}}) },           qr/'indexed' got 'no_such_db', which is not a dialect key/,                                   "of known dialects");
    like(dies { $new->()->add_column('i', {db_type => 'text', indexed => {postgresql => 'gin'}}) },           qr/the 'postgresql' entry must be an options hash, undef, or a reference to the index's SQL/, "A plain string entry is ambiguous, so it croaks");
    like(dies { $new->()->add_column('i', {db_type => 'text', indexed => {postgresql => {kind => 'gin'}}}) }, qr/the 'postgresql' entry got unknown option\(s\): kind/,                                     "Entries take name, unique, and using");
    like(dies { $new->()->add_index(['a'], {using => 'b tree'}) },                                            qr/'using' must be an index type name, such as 'btree', or a reference to the SQL/,           "using is a word or SQL");
    like(dies { $new->()->add_index(['a'], {dialect => {any => 'x'}}) },                                      qr/add_index\(\): the 'any' entry must be an options hash/,                                   "add_index's dialect entries are checked too");
    like(dies { $new->()->add_index(['a'], {bogus => 1}) },                                                   qr/takes 'name', 'unique', 'using', and 'dialect'/,                                           "and only name, unique, using, and dialect");
    like(dies { $new->()->add_index('a', 'b') },                                                              qr/add_index\(\) takes its options as a hashref/,                                             "The old list form croaks");
    like(dies { $new->()->add_index(['a'], name => 'x') },                                                    qr/add_index\(\) takes one column or an arrayref of columns, then an optional hashref/,       "as do list options");
    like(dies { $new->()->add_column('a', {db_type => 'integer'})->add_index('b')->spec },                    qr/ uses the column 'b' in a key or an index/,                                                "Indexes name added columns");
};

subtest table_options => sub {
    my $b = $new->()->add_column('id', {db_type => 'integer'});
    ok(!exists($b->spec->{table_options}), "table_options is in the spec only when table_options() was called");
    ref_is($b->table_options(any_mysql => 'ROW_FORMAT=COMPRESSED', sqlite => undef), $b, "table_options() returns the builder");
    $b->table_options(postgresql => \'WITH (fillfactor = 70)');
    is($b->spec->{table_options}, [{any_mysql => 'ROW_FORMAT=COMPRESSED', sqlite => undef}, {postgresql => \'WITH (fillfactor = 70)'}], "Each call adds its entries, in order");

    like(dies { $new->()->table_options() }, qr/table_options\(\) takes dialect => \$sql pairs, and got none/, "table_options() croaks without dialect and SQL pairs");
    like(dies { $new->()->table_options(no_such_db => 'x') },             qr/table_options\(\) got 'no_such_db', which is not a dialect/, "keyed by dialect");
    like(dies { $new->()->table_options(any        => {a => 1}) },        qr/table_options\(\): the 'any' entry must be SQL/,             "each SQL or undef");
    like(dies { $new->()->table_options(any        => 'a', any => 'b') }, qr/table_options\(\) has 'any' twice/,                          "and each dialect once");
};

subtest croaks => sub {
    my $b = $new->()->add_column('id', {db_type => 'integer'});
    like(dies { $b->add_column('id', {db_type => 'integer'}) },       qr/The column 'id' is already added/,                                                                                                                                              "A column name once");
    like(dies { $b->add_column('id', \'text') },                      qr/The column 'id' is already added/,                                                                                                                                              "given as SQL too");
    like(dies { $b->add_column('x', {size => 3}) },                   qr/column 'x' got unknown option\(s\): size\. It takes: check, collate, db_type, default, enum, generated, identity, indexed, not_null, primary_key, references, type, unique at/, "Unknown options croak");
    like(dies { $new->()->fill('users') },                            qr/fill\(\) takes one handle/,                                                                                                                                                     "fill() takes a handle or bound SQL");
    like(dies { $new->()->fill(\['SELECT 1'])->fill(\['SELECT 2']) }, qr/fill\(\) was called already/,                                                                                                                                                   "once");
    like(dies { $new->()->row_class() },                              qr/row_class\(\) takes one class name or undef/,                                                                                                                                   "row_class() takes one");
};

# The registry is process-wide, so this dialect class has a name no other test uses.
{

    package Test::TableT::Quux;
    use parent -norequire, 'DBIx::QuickORM::Dialect';
}

subtest dialect_keys_at_call_time => sub {
    like(dies { $new->()->add_column('a', {db_type => {quux => 'x'}}) }, qr/'db_type' got 'quux', which is not a dialect key \(any, .*\)\. If it is the key of a dialect of your own, load that dialect's module first at /, "A key is refused before its dialect registers");
    like(dies { $new->()->add_column('i', {db_type => 'text', indexed => {quux => undef}}) }, qr/'indexed' got 'quux', which is not a dialect key .*If it is the key of a dialect of your own, load that dialect's module first at /, "in index dialects too");

    DBIx::QuickORM::Registry::Dialect->register(package => 'Test::TableT::Quux');
    ok(lives { $new->()->add_column('a', {db_type => {quux => 'x'}}) }, "It is accepted once the dialect registers");
    ok(lives { $new->()->add_column('i', {db_type => 'text', indexed => {quux => undef}}) }, "in index dialects too");
};

done_testing;
