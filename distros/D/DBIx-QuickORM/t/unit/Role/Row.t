# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Value qw/sql/;
use DBIx::QuickORM::DSL 'column';
use File::Temp qw/tempdir/;

package My::Row {
    use Object::HashBase qw{<orm <table row_data <qorm_table};
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Row';
}

my $BOX = '+DBIx::QuickORM::Test::Type::Box';

package DBIx::QuickORM::Test::Type::Box {
    our $INFLATED = 0;
    sub inflate                         { $INFLATED++; [split m/,/, $_[1]] }
    sub inflated_is_immutable_for_cache { 1 }
    sub inflate_on_each_read            { 0 }
    sub clone_inflated                  { [@{$_[1]}] }
    sub TO_JSON                         { [split m/,/, $_[-1]] }
}

# A row asks a type class once how reads get its values, so each answer needs a class of its own.
package My::Test::Copied {
    use parent -norequire, 'DBIx::QuickORM::Test::Type::Box';
    sub inflated_is_immutable_for_cache { 0 }
}

package My::Test::EachRead {
    use parent -norequire, 'My::Test::Copied';
    sub inflate_on_each_read { 1 }
}

package My::Test::SharedWins {
    use parent -norequire, 'DBIx::QuickORM::Test::Type::Box';
    sub inflate_on_each_read { 1 }
}

# Inflates on each read, and inflates its '-' sentinel to an empty list.
package DBIx::QuickORM::Test::Type::Maybe {
    sub deflate                         { $_[1] }
    sub inflate                         { return if $_[1] eq '-'; uc $_[1] }
    sub inflated_is_immutable_for_cache { 0 }
    sub inflate_on_each_read            { 1 }
}

# Gives its JSON form shouted, with the field's name, and keeps the connection it was given.
package DBIx::QuickORM::Test::Type::Shout {
    BEGIN { $INC{'DBIx/QuickORM/Test/Type/Shout.pm'} = __FILE__ }
    our $CONN;
    sub inflate                         { lc $_[1] }
    sub inflate_is_identity             { 1 }
    sub inflated_is_immutable_for_cache { 1 }
    sub TO_JSON                         { my ($class, $field, $conn, $raw) = @_; $CONN = $conn; uc($raw) . "!$field->{name}" }
}

# Override points: field gives the raw form, and no cached value survives new row data.
package My::RawRow {
    use Object::HashBase qw{<orm <table row_data <qorm_table};
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Row';

    sub field { my $self = shift; $self->raw_field(@_) }

    sub _inflation_cache {
        my $self = shift;
        my $data = $self->row_data;
        $self->{my_cache} = {data => $data, values => {}} unless $self->{my_cache} && $self->{my_cache}->{data} == $data;
        return $self->{my_cache}->{values};
    }
}

# Override point: hands out every typed value tagged.
package My::TagRow {
    use Object::HashBase qw{<orm <table row_data <qorm_table};
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Row';

    sub _inflated_value { my $self = shift; my $v = $self->DBIx::QuickORM::Role::Row::_inflated_value(@_); ref($v) ? [@$v, 'tagged'] : $v }
}

sub orm {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE t (id INTEGER PRIMARY KEY, tags TEXT, v TEXT, doc JSON)");
    $dbh->do("CREATE TABLE pairs (a INTEGER, b INTEGER, v TEXT, PRIMARY KEY (a, b))");
    return DBIx::QuickORM->new(dbh => $dbh, row_class => 'My::Row', types => {t => {tags => $BOX}}, @_);
}

subtest requires => sub {
    like(
        dies { Role::Tiny->apply_roles_to_package('My::Half', 'DBIx::QuickORM::Role::Row') },
        qr/missing orm, table, row_data, set_row_data, qorm_table/,
        "orm, table, row_data, set_row_data, and qorm_table are required",
    );
};

subtest accessors => sub {
    my $orm = orm();
    my $row = $orm->insert(t => {id => 1, tags => ['a', 'b'], v => 'x', doc => 'null'});

    is($row->raw_field('tags'),      'a,b',      "raw_field gives the raw value of a typed field");
    is($row->inflated_field('tags'), ['a', 'b'], "inflated_field inflates it");
    is($row->field('tags'),          ['a', 'b'], "field gives the inflated form");
    is($row->raw_field('v'),         'x',        "An untyped field's raw value");
    is($row->inflated_field('v'),    'x',        "is its inflated form too");
    is($row->raw_field('doc'),       'null',     "A JSON null reads raw as its text");
    is($row->inflated_field('doc'),  undef,      "and inflated as undef, with no fallback to the raw value");

    is([$row->raw_fields(qw/tags v/)],         ['a,b', 'x'], "raw_fields reads several");
    is([$row->raw_fields(['tags', 'v'])],      ['a,b', 'x'], "given as an arrayref too");
    is([$row->inflated_fields(qw/tags v/)],    [['a', 'b'], 'x'], "inflated_fields reads several");
    is([$row->inflated_fields(['tags', 'v'])], [['a', 'b'], 'x'], "given as an arrayref too");
    is([$row->fields(qw/tags v/)],             [['a', 'b'], 'x'], "fields gives the inflated form");

    like(dies { $row->raw_field('nope') },           qr/^The table 't' has no field 'nope'/, "raw_field croaks for an unknown field");
    like(dies { $row->inflated_field('nope') },      qr/^The table 't' has no field 'nope'/, "so does inflated_field");
    like(dies { $row->raw_fields(qw/v nope/) },      qr/^The table 't' has no field 'nope'/, "so does raw_fields, beside a present field");
    like(dies { $row->inflated_fields(qw/v nope/) }, qr/^The table 't' has no field 'nope'/, "and inflated_fields");

    my $write = q{, or update() to write a field, such as $row->update({v => $value})};
    for my $method (qw/field inflated_field raw_field/) {
        my $expect = "$method() takes one field name. Use ${method}s() to read several fields$write at " . __FILE__ . ' line ' . (__LINE__ + 1) . '.';
        like(dies { my $got = $row->$method(v => 'y') }, qr/^\Q$expect\E/, "$method() croaks for a second argument");
    }

    ref_is($orm->_table_fields('t'), $orm->db_map->table_ref('t')->{fields}, "The ORM gives rows the map's field records");
    {
        my $maps = 0;
        my $mock = mock 'DBIx::QuickORM' => (around => [db_map => sub { my $orig = shift; $maps++; $orig->(@_) }]);
        $row->field('v');
        $row->raw_field('v');
        is($maps, 0, "and keeps them, so reading a present field does not go back to the map");
    }

    my $fetches = 0;
    my $mock    = mock 'DBIx::QuickORM::Connection' => (around => [refresh_row => sub { my $orig = shift; $fetches++; $orig->(@_) }]);
    my $hmock   = mock 'DBIx::QuickORM::Handle'     => (around => [first       => sub { my $orig = shift; $fetches++; $orig->(@_) }]);    # a row that is not canon
    for my $method (qw/raw_fields inflated_fields/) {
        $fetches = 0;
        my $half = My::Row->new(orm => $orm, table => 't', row_data => {id => 1});
        my @got  = $half->$method(qw/tags v doc/);
        is($got[1],  'x', "$method fetches missing fields");
        is($fetches, 1,   "$method fetches all of them with one query");
    }
    for my $method (qw/raw_field inflated_field/) {
        $fetches = 0;
        my $half = My::Row->new(orm => $orm, table => 't', row_data => {id => 1});
        is($half->$method('v'), 'x', "$method fetches a missing field");
        is($fetches,            1,   "with one query");
        $half->$method('v');
        is($fetches, 1, "and reads it from the row data after that");
    }

    my $loose = My::Row->new(orm => $orm, table => undef, row_data => {a => 'raw', b => [1]});
    is([$loose->raw_fields(qw/a b/)],      ['raw', [1]], "A row with no table reads raw");
    is([$loose->inflated_fields(qw/a b/)], ['raw', [1]], "in both forms");
    is($loose->field('nope'),              undef, "with no field check");
    like(dies { $loose->field('a', 'b') }, qr/^field\(\) takes one field name\. Use fields\(\) to read several fields at/, "Without a table the message does not name update()");
};

subtest to_json => sub {
    my $orm = orm(types => {t => {tags => $BOX, v => '+DBIx::QuickORM::Test::Type::Shout'}});
    my $row = $orm->insert(t => {id => 1, tags => ['a', 'b'], v => 'Hi', doc => '{"k":[1]}'});
    ok($orm->db_map->field(t => 'v')->{passthrough}, "v is a passthrough field");

    is($row->TO_JSON, {id => 1, tags => ['a', 'b'], v => 'HI!v', doc => {k => [1]}}, "TO_JSON() converts each typed field with TO_JSON() on its type, including a passthrough one");
    ref_is($DBIx::QuickORM::Test::Type::Shout::CONN, $orm->connection, "which gets the connection");

    my $inflated = 0;
    my $count    = mock 'DBIx::QuickORM::Test::Type::Box' => (around => [inflate => sub { my $orig = shift; $inflated++; $orig->(@_) }]);
    $row->TO_JSON;
    is($inflated, 0, "TO_JSON() passes the raw value to the type and never inflates");

    my $part    = My::Row->new(orm => $orm, table => 't', row_data => {id => 1, v => undef});
    my $fetches = 0;
    my $mock    = mock 'DBIx::QuickORM::Connection' => (around => [refresh_row => sub { my $orig = shift; $fetches++; $orig->(@_) }]);
    is($part->TO_JSON, {id => 1, v => undef}, "TO_JSON() returns only the loaded fields, with NULL as undef and not passed to the type");
    is($fetches,       0,                     "with no fetch for the rest");

    my $loose = My::Row->new(orm => $orm, table => undef, row_data => {a => 'raw', b => [1]});
    is($loose->TO_JSON, {a => 'raw', b => [1]}, "TO_JSON() on a row with no table returns its values as they are");

    my $raw = My::RawRow->new(orm => $orm, table => 't', row_data => {%{$row->row_data}});
    is($raw->TO_JSON->{tags}, ['a', 'b'], "TO_JSON() converts the raw values, whatever field() returns");
};

subtest table_record => sub {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1, AutoCommit => 1});
    $dbh->do('CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)');
    my $orm = DBIx::QuickORM->new(dbh => $dbh);
    $orm->insert(users => {id => 1, name => 'Ann'});

    my $user = $orm->find(users => 1);
    is($user->qorm_table_record->{pk}, ['id'], "A row gives its table's record");
    ref_is($user->qorm_table_record, $orm->db_map->table_ref('users'), "the map's own");

    my $temp = $orm->temp_table(sub { column 'id' => {db_type => 'integer', primary_key => 1, references => ['users', 'id']}; column 'v' => {db_type => 'text'} }, name => 'scratch');
    $temp->handle->insert({id => 1, v => 'old'});
    my $old    = $temp->handle->where({id => 1})->only;
    my $agg    = $temp->handle->fields({total => \'count(*)'})->only;
    my $joined = $orm->handle('users')->join($temp->name, as => 's', link => {id => 'id'})->only;
    $temp->drop;

    is($old->field('v'),                'old',     "A row of a dropped temporary table still reads its fields");
    is($old->qorm_table_record->{temp}, 1,         "from its own table's record");
    is($old->pk,                        {id => 1}, "and gives its key from it");
    is($agg->field('total'),            1,         "and so does an aggregate row over it");
    is($joined->row('s')->field('v'),   'old',     "and a joined row's component");

    my $again = $orm->temp_table(sub { column 'id' => {db_type => 'integer', primary_key => 1}; column 'w' => {db_type => 'text'} }, name => 'scratch');
    like(dies { $old->field('w') }, qr/no field 'w'/, "A reused name leaves an old row with its own table's fields");
    ok($again, "beside the new table");
    $again->drop;

    my $kept = $orm->temp_table(sub { column 'id' => {db_type => 'integer', primary_key => 1} }, name => 'kept');
    my $obj  = $orm->connection->db_map->table('kept');
    my $txn  = $orm->txn;
    $kept->drop;
    ok(!$orm->connection->db_map->table('kept'), "A drop inside a transaction takes the table out of the map");
    $txn->rollback;
    ref_is($orm->connection->db_map->table('kept'), $obj, "A rolled-back drop restores the table's own object");

    # The map wraps a temporary table's record before the ORM finishes it.
    my $uuid = $orm->temp_table(sub { column 'id' => {type => 'UUID', primary_key => 1} });
    is($orm->connection->db_map->table_ref($uuid->name)->{pk_types}, ['DBIx::QuickORM::Type::UUID'], "A temporary table's typed key reaches the map");
    $uuid->drop;

    my $keyed = $orm->temp_table($orm->handle('users'), pk => ['name']);
    is($orm->connection->db_map->table_ref($keyed->name)->{pk}, ['name'], "A declared 'pk' reaches the map");
    $keyed->drop;
};

subtest given_db_map => sub {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1, AutoCommit => 1});
    $dbh->do('CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)');
    my $data = DBIx::QuickORM->new(dbh => $dbh)->db_map->dump;
    delete $_->{name} for values %$data;

    my $orm = DBIx::QuickORM->new(dbh => $dbh, db_map => $data);
    is($orm->db_map->table_ref('users')->{name}, 'users', "A given map's records are named");
    ok(!exists $data->{users}->{name}, "on a copy: the hashes given stay as they were");

    my $given = $orm->db_map;
    my $other = DBIx::QuickORM->new(dbh => $dbh, db_map => $given);
    ok($other->db_map->table_ref('users') != $given->table_ref('users'), "A given map object is copied too");

    my $mixed = DBIx::QuickORM->new(dbh => $dbh, db_map => {users => $given->table('users')});
    ok($mixed->db_map->table_ref('users') != $given->table_ref('users'), "and so is a table object in a hash");
};

subtest inflation_cache => sub {
    my $orm = orm();
    my $row = $orm->insert(t => {id => 1, tags => ['a', 'b']});
    isa_ok($row, ['My::Row'], "Any class consuming the role works as a row class");

    local $DBIx::QuickORM::Test::Type::Box::INFLATED = 0;
    my $tags = $row->field('tags');
    is($tags, ['a', 'b'], "field inflates through the type");
    ref_is($row->field('tags'), $tags, "and hands out the cached value when the type says it is immutable");
    is($DBIx::QuickORM::Test::Type::Box::INFLATED, 1,     "inflating once");
    is($row->field('v'),                           undef, "NULL reads as undef");

    {
        local $DBIx::QuickORM::Test::Type::Box::INFLATED = 0;
        my $copied = orm(types => {t => {tags => '+My::Test::Copied'}})->insert(t => {id => 1, tags => ['a', 'b']});
        my $copy   = $copied->field('tags');
        is($copy, ['a', 'b'], "A type that is not immutable hands out a copy");
        push @$copy => 'c';
        is($copied->field('tags'),                     ['a', 'b'], "so changing it does not change the next read");
        is($DBIx::QuickORM::Test::Type::Box::INFLATED, 1,          "which still comes from the cache");
    }

    my $data = $row->row_data;
    $row->set_row_data({%$data, v => 'new'});
    ref_is($row->field('tags'), $tags, "New row data keeps the cached value of a field whose raw value did not change");
    is($DBIx::QuickORM::Test::Type::Box::INFLATED, 1, "without inflating again");

    {
        my $mock = mock 'DBIx::QuickORM::LookupTable::Identity' => (override => [differ => sub { 0 }]);
        my $was  = $row->field('tags');
        $row->set_row_data({%{$row->row_data}, tags => 'z'});
        ref_is($row->field('tags'), $was, "The lookup table's differ decides what counts as changed");
        $row->set_row_data({%{$row->row_data}, tags => 'a,b'});
    }

    {
        my $kept = $row->field('tags');
        my $mock = mock 'DBIx::QuickORM' => (override => [connection => sub { die "connection() was called\n" }]);
        $row->set_row_data({%{$row->row_data}, v => 'again'});
        ref_is($row->field('tags'), $kept, "Keeping cached values reaches no connection(), so a forked child does not reconnect");
    }

    $row->set_row_data({%{$row->row_data}, tags => 'a,b,c'});
    my $new = $row->field('tags');
    is($new, ['a', 'b', 'c'], "A changed raw value is inflated again");
    ok($new != $tags, "into a new value, however the row data was set");

    $row->set_row_data({%{$row->row_data}, tags => undef});
    is($row->field('tags'), undef, "A value that became NULL reads as undef");
    ok(!exists $row->_inflation_cache->{tags}, "and is dropped from the cache");

    $row->set_row_data({id => 1, v => 'new'});
    ok(!exists $row->_inflation_cache->{tags}, "A field the new row data lacks is dropped from the cache");

    $row->set_row_data({id => 1, tags => 'q'});
    my $other = My::Row->new(orm => $orm, table => 't', row_data => $row->row_data);
    ok($other->field('tags') != $row->field('tags'), "Each row object has its own cache");
};

subtest inflate_on_each_read => sub {
    my $orm = orm(types => {t => {tags => '+My::Test::EachRead'}});
    my $row = $orm->insert(t => {id => 1, tags => ['a', 'b']});

    local $DBIx::QuickORM::Test::Type::Box::INFLATED = 0;

    my $first = $row->field('tags');
    is($first,                                     ['a', 'b'], "A type that inflates on each read gives the inflated value");
    is($DBIx::QuickORM::Test::Type::Box::INFLATED, 1,          "with one inflate, the first read included");

    push @$first => 'c';
    my $second = $row->field('tags');
    is($second, ['a', 'b'], "Changing what one read got does not change the next read");
    ok($second != $first, "which is a new value");

    is([$row->fields('tags')],                     [['a', 'b']], "fields inflates on each read too");
    is($row->inflated_field('tags'),               ['a', 'b'],   "and so does inflated_field");
    is($DBIx::QuickORM::Test::Type::Box::INFLATED, 4,            "Four reads, four inflates, never a copy of a cached value");
    ok(!exists $row->_inflation_cache->{tags}, "and nothing is cached for the field");

    $orm->clear_cache;
    my @rows = $orm->handle('t')->all;
    is($DBIx::QuickORM::Test::Type::Box::INFLATED, 4, "Fetching rows without reading the field inflates nothing");

    my $both   = orm(types => {t => {tags => '+My::Test::SharedWins'}})->insert(t => {id => 1, tags => ['a', 'b']});
    my $shared = $both->field('tags');
    ref_is($both->field('tags'), $shared, "inflated_is_immutable_for_cache wins: the cached value is shared");
    is($DBIx::QuickORM::Test::Type::Box::INFLATED, 5, "after one inflate");

    my $maybe    = orm(types => {t => {v => '+DBIx::QuickORM::Test::Type::Maybe'}});
    my $sentinel = $maybe->insert(t => {id => 7, v => '-'});
    is([$sentinel->fields('v', 'id')], [undef, 7], "An inflate returning an empty list still gives one value per field");
};

subtest direct_reads => sub {
    {

        package My::Test::Same;
        use parent -norequire, 'DBIx::QuickORM::Test::Type::Box';
        sub inflate             { die "a passthrough field is never inflated\n" }
        sub inflate_is_identity { 1 }

        package My::Test::OwnField;
        use parent -norequire, 'DBIx::QuickORM::Row';
        sub inflated_field { "own:$_[1]" }

        package My::Test::OwnValue;
        use parent -norequire, 'DBIx::QuickORM::Row';
        sub _inflated_value { "value:$_[1]" }

        package My::Test::OwnRaw;
        use parent -norequire, 'DBIx::QuickORM::Row';

        sub raw_fields {
            my $self = shift;
            map { "raw:$_" } @_;
        }
    }

    ok(DBIx::QuickORM::Row->_direct_field,           "DBIx::QuickORM::Row rows read fields directly");
    ok(!My::Test::OwnField->_direct_field,           "A subclass overriding inflated_field does not");
    ok(!My::Test::OwnValue->_direct_field,           "Nor does one overriding _inflated_value");
    ok(My::Test::OwnRaw->_direct_field,              "One overriding raw_fields still does");
    ok(!DBIx::QuickORM::AggregateRow->_direct_field, "Aggregate rows read through their own inflated_field");

    my $orm = orm(row_class => 'DBIx::QuickORM::Row', types => {t => {tags => $BOX, v => '+My::Test::Same'}});
    my $row = $orm->insert(t => {id => 1, tags => ['a', 'b'], v => 'x'});

    local $DBIx::QuickORM::Test::Type::Box::INFLATED = 0;
    my $tags = $row->field('tags');
    is($tags, ['a', 'b'], "A typed field is inflated");
    ref_is($row->field('tags'),          $tags, "and cached");
    ref_is($row->inflated_field('tags'), $tags, "the same value inflated_field gives");
    is($DBIx::QuickORM::Test::Type::Box::INFLATED, 1,                                               "inflating once");
    is($row->field('v'),                           'x',                                             "A passthrough field is not inflated");
    is($row->field('doc'),                         undef,                                           "NULL reads as undef");
    is([map { $row->field($_) } qw/id v doc/],     [map { $row->inflated_field($_) } qw/id v doc/], "Every read matches inflated_field");

    my $slim = $orm->handle('t')->fields(['tags'])->no_cache->where({id => 1})->only;
    is($slim->field('v'),       'x',   "A missing field is still fetched");
    is($slim->raw_field('doc'), undef, "in the raw form too");
    ok(exists $slim->row_data->{doc}, "which adds it to the row data");
    like(dies { $row->$_('nope') }, qr/^The table 't' has no field 'nope'/, "An unknown field still croaks in $_") for qw/field raw_field/;

    $orm->insert(t => {id => 2, v => 'y'});
    my $read = sub { $orm->handle('t')->row_class($_[0])->no_cache->where({id => 2})->only };
    is($read->('My::Test::OwnField')->field('v'),   'own:v',    "A subclass's inflated_field gives field its value");
    is($read->('My::Test::OwnValue')->field('id'),  'value:id', "and its _inflated_value too, for an untyped field");
    is($read->('My::Test::OwnRaw')->raw_field('v'), 'raw:v',    "and its raw_fields gives raw_field its value");
};

subtest override_points => sub {
    my $orm = orm(row_class => 'My::RawRow');
    my $row = $orm->insert(t => {id => 1, tags => ['a', 'b'], v => 'x'});
    is($row->field('tags'),          'a,b',      "A class overriding field changes the default form");
    is($row->inflated_field('tags'), ['a', 'b'], "and inflated_field still inflates");

    local $DBIx::QuickORM::Test::Type::Box::INFLATED = 0;
    $row->set_row_data({%{$row->row_data}, v => 'y'});
    $row->inflated_field('tags');
    is($DBIx::QuickORM::Test::Type::Box::INFLATED, 1, "A class overriding _inflation_cache sets the carry-over policy (here: none)");

    my $tag = My::TagRow->new(orm => $orm, table => 't', row_data => $row->row_data);
    is($tag->field('tags'), ['a', 'b', 'tagged'], "A class overriding _inflated_value sets what a read hands out");
    is($tag->field('v'),    'y',                  "for every field it reads");
};

subtest pk => sub {
    my $orm  = orm();
    my $pair = $orm->insert(pairs => {a => 1, b => 2, v => 'x'});
    is($pair->pk, {a => 1, b => 2}, "pk holds every primary key field");

    my $half = My::Row->new(orm => $orm, table => 'pairs', row_data => {a => 1});
    is($half->pk, {a => 1, b => undef}, "with undef for one the row data lacks");
    like(dies { $half->refresh }, qr/^Cannot refresh a row without a primary key \(table 'pairs'\)/, "which is not usable");
};

subtest primitives => sub {
    my $orm = orm();
    my $row = $orm->insert(t => {id => 1, tags => ['a']});

    my @calls;
    my $record = sub {
        my $orig = shift;
        my (undef, @args) = @_;
        shift @args if ref($args[0]) eq 'ARRAY';    # the row's frame
        my (undef, undef, $arg, @rest) = @args;
        push @calls => [$arg, @rest];
        $orig->(@_);
    };
    my $mock = mock 'DBIx::QuickORM' => (around => [_primitive => $record]);

    ref_is($row->update({tags => ['b', 'c'], v => 'box:z'}), $row, "update returns the row");
    my ($arg, $changes) = @{$calls[0]};
    ref_is($arg, $row, "after passing itself to the ORM's update_row");
    is($changes,                {tags => ['b', 'c'], v => 'box:z'}, "with the changes as given");
    is($row->raw_field('tags'), 'b,c',                              "It takes the new row data, in database form");
    is($row->field('tags'),     ['b', 'c'],                         "and a read inflates it");

    $row->update({v => 'box:y'});
    is($row->raw_field('v'), 'box:y', "In void context it takes the new row data too");

    ok($row->is_canon, "is_canon asks the Connection");
    ref_is($row->refresh,   $row, "refresh returns the row");
    ref_is($calls[-1]->[0], $row, "after passing itself to the ORM's refresh_row");

    like(dies { $row->update('x') },                       qr/^update\(\) needs a hashref of at least one change, such as \{name => 'Ann'\} at/, "Changes must be a hashref");
    like(dies { $row->update({}) },                        qr/^update\(\) needs a hashref of at least one change/,                               "that is not empty");
    like(dies { $row->update({v => 'box:x'}, data => 1) }, qr/^update\(\) always returns the row\. Call update_row\(\) on the ORM for row data/, "update takes no data option");
    like(dies { $row->refresh(data => 1) },                qr/^refresh\(\) takes no arguments/,                                                  "refresh takes no arguments");
    like(dies { $row->update({v => [1]}) },                qr/^The field .v. of .t. has no type to deflate a reference with/,                    "A reference on a field without a type croaks");
    like(dies { $row->update({nope => [1]}) },             qr/^The table 't' has no field 'nope'/,                                               "An unknown field is reported before anything is deflated");

    my $unknown = qr/^Unknown argument\(s\) to delete\(\): bogus, raw\. It takes: enforce_canon at \Q${\__FILE__}\E line ${\(__LINE__ + 1)}\.\n\z/;
    like(dies { $row->delete(raw => 1, bogus => 1) }, $unknown, "delete croaks for an unknown option at the caller's line, without a stack trace");
    ok($row->is_in_db, "and it deletes nothing");

    is($row->delete, 1, "delete calls the Connection's delete_row");
    ok($row->was_deleted && !$row->is_in_db, "and the row is marked deleted");
    like(dies { $row->update({v => 'box:x'}) }, qr/^Cannot update a row that is not in the database\. Insert it first/, "so it can no longer be updated");

    my $dir     = tempdir(CLEANUP => 1);
    my $opened  = 0;
    my $closing = DBIx::QuickORM->new(connect => sub { $opened++; DBI->connect("dbi:SQLite:dbname=$dir/t.db", '', '', {RaiseError => 1}) }, db_map => $orm->db_map);
    my $new     = $closing->vivify(t => {id => 2, v => 'one'});
    $closing->disconnect;
    like(dies { $new->update({v => 'two'}) },                    qr/^Cannot update a row that is not in the database\. Insert it first/,                 "A row that was never inserted cannot be updated either");
    like(dies { $closing->cas_update(t => $new, {v => 'two'}) }, qr/^Cannot call cas_update\(\) on a row that is not in the database\. Insert it first/, "nor with cas_update");
    is($opened, 1, "and the refusals do not open the closed connection");
};

subtest odd_options => sub {
    my $orm = orm();
    my $row = $orm->insert(t => {id => 1, v => 'one'});

    my %calls = (
        update    => sub { $row->update({v  => 'two'}, 'cas') },
        delete    => sub { $row->delete({id => 1}) },
        follow_fk => sub { $row->follow_fk('pairs', {a => 1}) },
    );
    for my $method (sort keys %calls) {
        my $warnings = warnings {
            like(dies { $calls{$method}->() }, qr/^Odd number of options to $method\(\) at \Q${\__FILE__}\E line \d+\.$/, "$method() croaks for an option without a value");
        };
        is($warnings, [], "and Perl does not warn about a line of the library");
    }
    is($orm->connection->dbh->selectall_arrayref('SELECT id, v FROM t'), [[1, 'one']], "Nothing was written or deleted");
};

subtest unknown_options => sub {
    my $orm = orm();
    my $row = $orm->insert(t => {id => 1, v => 'one'});
    my $new = $orm->vivify(t => {id => 2, v => 'two'});

    my %calls = (
        update         => [sub { $row->update({v => 'two'}, @_) },     'auto_cas, cas, enforce_canon, read_back'],
        cas_update     => [sub { $row->cas_update({v => 'two'}, @_) }, 'cas, read_back'],
        delete         => [sub { $row->delete(@_) },                   'enforce_canon'],
        insert         => [sub { $new->insert(@_) },                   'read_back'],
        upsert         => [sub { $new->upsert(@_) },                   'by, read_back, retry, update'],
        find_or_insert => [sub { $new->find_or_insert(@_) },           'by, read_back'],
    );
    for my $method (sort keys %calls) {
        my ($call, $takes) = @{$calls{$method}};
        like(dies { $call->(raw => 1) }, qr/^Unknown argument\(s\) to $method\(\): raw\. It takes: $takes at \Q${\__FILE__}\E line \d+\.\n\z/, "$method() croaks for an option of the ORM's method, and lists its own");
    }
    is($orm->connection->dbh->selectall_arrayref('SELECT id, v FROM t'), [[1, 'one']], "Nothing was written or deleted");
};

subtest update_compare_and_swap => sub {
    my $orm    = orm();
    my $dbh    = $orm->connection->dbh;
    my $stored = sub { [$dbh->selectrow_array('SELECT tags, v FROM t WHERE id = 1')] };
    my $row    = $orm->insert(t => {id => 1, tags => ['a'], v => 'one'});

    ref_is($row->update({tags => ['b']}, cas      => ['v']), $row, "A compare-and-swap that matches returns the row");
    ref_is($row->update({v    => 'two'}, auto_cas => 1),     $row, "and so does an auto_cas one");
    is($stored->(), ['b', 'two'], "both were written");

    $dbh->do("UPDATE t SET v = 'elsewhere' WHERE id = 1");
    my $data = $row->row_data;
    is($row->update({tags => ['c']},   cas      => ['v']), undef, "cas: undef once the compared field changed elsewhere");
    is($row->update({v    => 'three'}, auto_cas => 1),     undef, "auto_cas: undef once a changed field changed elsewhere");
    ref_is($row->row_data, $data, "the row is left as it was");
    is($row->field('v'), 'two',              "still holding what it read");
    is($stored->(),      ['b', 'elsewhere'], "and nothing was written");
};

subtest update_with_sql => sub {
    my $orm = orm();
    my $row = $orm->insert(t => {id => 1, v => '5'});

    my @sql;
    my $watch = mock 'DBI::st' => (around => [execute => sub { my $orig = shift; push @sql => $_[0]->{Statement}; $orig->(@_) }]);
    $row->update({v => sql('v || ?', '!')});
    my $v = $row->field('v');
    undef $watch;

    is($v,           '5!', "A field changed with sql() reads the database's new value");
    is(scalar(@sql), 1,    "in one statement");
    like($sql[0], qr/^UPDATE .* RETURNING /, "an UPDATE that reads it back");
};

done_testing;
