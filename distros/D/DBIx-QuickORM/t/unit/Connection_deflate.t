# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DateTime;
use DBI;
use JSON::PP();
use DBIx::QuickORM;
use DBIx::QuickORM::Test::Type::Box;
use DBIx::QuickORM::Value qw/raw inflated binary sql/;

my $BOX = '+DBIx::QuickORM::Test::Type::Box';

@My::Moment::ISA = ('DateTime');

sub orm {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE things (id INTEGER PRIMARY KEY, tags TEXT, plain TEXT)");
    $dbh->do("CREATE TABLE boxed (k TEXT PRIMARY KEY, v TEXT)");
    return DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {things => {tags => $BOX}, boxed => {k => $BOX}});
}

sub stored {
    my ($orm, $sql, @binds) = @_;
    return $orm->connection->dbh->selectrow_array($sql, undef, @binds);
}

subtest insert => sub {
    my $orm = orm();
    @DBIx::QuickORM::Test::Type::Box::CALLS = ();

    $orm->insert(things => {id => 1, tags => ['a', 'b']});
    is(stored($orm, 'SELECT tags FROM things WHERE id = 1'), 'a,b', "A reference on a typed field is deflated");
    my ($call) = @DBIx::QuickORM::Test::Type::Box::CALLS;
    ref_is($call->[1], $orm->db_map->field(things => 'tags'), "The type gets the map's field record");
    ref_is($call->[2], $orm->connection,                      "and the Connection");

    $orm->insert(things => {id => 2, tags => 'box:c'});
    is(stored($orm, 'SELECT tags FROM things WHERE id = 2'), 'c', "A plain value the type calls inflated is deflated");

    $orm->insert(things => {id => 3, tags => 'd', plain => 'box:e'});
    is([stored($orm, 'SELECT tags, plain FROM things WHERE id = 3')], ['d', 'box:e'], "Other plain values are sent as given, typed or not");

    my $advice = sub { qr/^\QThe field 'plain' of 'things' has no type to deflate a reference with. Give the field a type in 'types', such as {things => {plain => '$_[0]'}}, or pass the value as a string. For SQL use sql('...'), and for a PostgreSQL array raw([...]), both from DBIx::QuickORM::Value at / };
    like(dies { $orm->insert(things => {id => 4, plain => ['x']}) }, $advice->('JSON'), "A reference on a field without a type croaks, and the message shows how to declare the type");
    my $dt = DateTime->new(year => 2026);
    like(dies { $orm->insert(things => {id => 4, plain => $dt}) },                                $advice->('DateTime'),  "For a DateTime object the message shows that type");
    like(dies { $orm->insert(things => {id => 4, plain => bless($dt->clone, 'My::Moment')}) },    $advice->('DateTime'),  "and for a subclass of DateTime");
    like(dies { $orm->insert(things => {id => 4, plain => JSON::PP::true()}) },                   $advice->('Boolean'),   "For a JSON boolean it shows Boolean");
    like(dies { $orm->insert(things => {id => 4, plain => DateTime::Duration->new(days => 1)}) }, $advice->('+My::Type'), "For an object that no type of the library takes, it shows a class of your own");

    $orm->insert(things => {id => 5, tags => 'box:f'}, raw => 1);
    is(stored($orm, 'SELECT tags FROM things WHERE id = 5'), 'box:f', "raw => 1 sends values as given");
};

subtest update_and_cas => sub {
    my $orm = orm();
    my $row = $orm->insert(things => {id => 1, tags => ['a']});

    my $new = $orm->update_row('things', $row, {tags => ['b', 'c']});
    is(stored($orm, 'SELECT tags FROM things WHERE id = 1'), 'b,c', "Changes are deflated");

    ok($orm->update_row('things', {id => 1, tags => ['b', 'c']}, {tags => 'z'}, cas => ['tags'], enforce_canon => 0), "Compare-and-swap values are deflated");
    is($orm->update_row('things', {id => 1, tags => 'box:z'}, {tags => 'y'}, cas => ['tags'], enforce_canon => 0, raw => 1), undef, "but not with raw");

    $orm->update_row('things', {id => 1}, {tags => 'box:w'}, enforce_canon => 0, raw => 1);
    is(stored($orm, 'SELECT tags FROM things WHERE id = 1'), 'box:w', "raw changes are sent as given");
};

subtest primary_keys => sub {
    my $orm = orm();
    my $row = $orm->insert(boxed => {k => ['p', 'q'], v => 1});
    is($row->{k}, 'p,q', "A typed primary key is deflated on insert, and the row data holds the database form");

    ref_is($orm->refresh_row('boxed', {k => ['p', 'q']}), $row, "Primary key values are deflated for lookups");
    my $moved = $orm->update_row('boxed', {k => 'box:p,q'}, {k => ['r']}, enforce_canon => 0);
    is($moved->{k},                                                 'r',   "and for updates, including the new key");
    is($orm->refresh_row('boxed', {k => 'p,q'}, db => 0),           undef, "which re-keys the lookup table under database forms");
    is($orm->delete_row('boxed', {k => ['r']}, enforce_canon => 0), 1,     "and for deletes");
};

subtest markers => sub {
    my $orm  = orm();
    my $conn = $orm->connection;

    $orm->insert(things => {id => 1, tags => raw('box:x'), plain => sql('upper(?)', 'abc')});
    is([stored($orm, 'SELECT tags, plain FROM things WHERE id = 1')], ['box:x', 'ABC'], "raw() is never deflated; sql() is inlined with its binds");

    $orm->insert(things => {id => 2, tags => inflated(['m', 'n']), plain => inflated('p')}, raw => 1);
    is([stored($orm, 'SELECT tags, plain FROM things WHERE id = 2')], ['m,n', 'p'], "inflated() is deflated even under raw => 1; on an untyped field it is sent as given");
    like(dies { $orm->insert(things => {id => 3, plain => inflated(['x'])}) }, qr/has no type to deflate a reference with/, "an inflated reference without a type croaks");

    $orm->insert(things => {id => 4, plain => binary("\x00\xff")});
    is(stored($orm, 'SELECT typeof(plain) FROM things WHERE id = 4'),               'blob',                  "binary() is bound as binary on any field");
    is($orm->insert(things => {id => 5, plain => binary('b')}, read_back => 'off'), {id => 5, plain => 'b'}, "row data under 'off' holds the plain value given with binary()");

    $orm->update_row('things', {id => 1}, {plain => sql('plain || ?', '!')}, enforce_canon => 0);
    is(stored($orm, 'SELECT plain FROM things WHERE id = 1'), 'ABC!', "sql() in changes is inlined");

    like(dies { $orm->update_row('things', {id => 1, plain => sql('x')}, {plain => 'y'}, cas => ['plain'], enforce_canon => 0) }, qr/^sql\(\) cannot be used in a primary key or compare-and-swap value \(the field 'plain'\)/, "sql() in a cas value croaks");
    like(dies { $orm->refresh_row('things', {id => sql('1')}) },                                                                  qr/^sql\(\) cannot be used in a primary key/,                                                 "and in a primary key lookup");

    my $boxed = $orm->insert(boxed => {k => 'p,q', v => 1});
    ref_is($orm->refresh_row('boxed', {k => raw('p,q')}),      $boxed, "A raw() primary key is looked up as given");
    ref_is($orm->refresh_row('boxed', {k => inflated('p,q')}), $boxed, "and an inflated() one deflated first");
    is($orm->refresh_row('boxed', {k => binary('p,q')}, cache => 0), undef, "a binary() key is bound as binary, which SQLite does not match to text");

    my $plain = {id => 9};
    ref_is($conn->deflate(things => $plain, raw => 1), $plain, "Under raw, values without a marker are returned as they are");
    like(dies { $conn->deflate(nope   => {id   => 1}) }, qr/^The table 'nope' is not in the database map/, "A table not in the map croaks");
    like(dies { $conn->deflate(things => {nope => 1}) }, qr/^The table 'things' has no field 'nope'/,      "and so does a field the table does not have");

    subtest without_returning => sub {
        my $mock = mock 'DBIx::QuickORM::Dialect::SQLite' => (override => [supports_returning_insert => sub { 0 }, supports_returning_update => sub { 0 }]);
        is($conn->insert(things => {id => sql('?', 7), plain => 'x'}, read_back => 'off'), {plain => 'x'}, "A primary key from sql() is not taken as given");
        my $lost = $conn->update_row('things', {id => 7}, {id => sql('8')}, enforce_canon => 0, read_back => 'off');
        is($lost,                                                                                               {},         "and set without RETURNING, it leaves the new row data with no key");
        is(DBIx::QuickORM::RowState->state($lost),                                                              'key_lost', "marked key_lost");
        is(stored($orm, 'SELECT id FROM things WHERE id = 8'),                                                  8,          "after the write");
        is($orm->update_row('boxed', {k => 'p,q'}, {k => binary('z')}, enforce_canon => 0, read_back => 'off'), {k => 'z'}, "a binary() key is unwrapped in the new row data");
    };
};

subtest format => sub {
    my $U   = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE tokens (id CHAR(36) PRIMARY KEY, owner_uuid CHAR(36), bin_uuid BLOB)");
    my $orm = DBIx::QuickORM->new(
        dbh          => $dbh,
        row_class    => undef,
        type_options => {UUID   => {format => sub { "{$_[0]}" }}},
        types        => {tokens => {id     => {class => 'UUID', format => sub { uc $_[0] }}}},
    );

    my $row = $orm->insert(tokens => {id => $U, owner_uuid => $U, bin_uuid => $U});
    is([stored($orm, 'SELECT id, owner_uuid, length(bin_uuid) FROM tokens')], [uc($U), "{$U}", 16], "format runs on what the type deflated: the field's own, else type_options'; binary fields never");
    ref_is($orm->refresh_row(tokens => {id => $U}, db => 0), $row, "The row cache still keys the canonical value");

    $orm->clear_cache;
    is($orm->handle('tokens')->find($U)->{id}, uc($U), "A key value is formatted before it is sent");
    my $U2 = '0190a6e8-1d2c-7c3b-9f00-cba987654321';
    ok($orm->update_row(tokens => {id => $U, owner_uuid => $U}, {owner_uuid => $U2}, cas => ['owner_uuid'], enforce_canon => 0), "Compare-and-swap values are formatted, so they match");
    is(stored($orm, 'SELECT owner_uuid FROM tokens'), "{$U2}", "and so are changes");
    $orm->insert(tokens => {id => raw('raw-id'), owner_uuid => 'not a uuid'});
    is([stored($orm, "SELECT id, owner_uuid FROM tokens WHERE id = 'raw-id'")], ['raw-id', 'not a uuid'], "Values the type does not deflate are sent as given");
};

subtest format_returns_one_value => sub {
    my $U   = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE tokens (id INTEGER PRIMARY KEY, token CHAR(36), note TEXT)");
    my %format = (
        0 => sub { $_[0] =~ m/^(\d+)\z/ },       # a match that fails returns an empty list
        2 => sub { $_[0] =~ m/^(\w+)-(\w+)/ },
        1 => sub { $_[0] =~ m/^(\w+)/ },         # the sub is called in list context, so this returns the capture
    );

    for my $count (0, 2) {
        my $orm   = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {tokens => {token => {class => 'UUID', format => $format{$count}}}});
        my $error = qr/^The 'format' hint of the field 'token' of 'tokens' must return one value, but it returned $count at /;
        $dbh->do("DELETE FROM tokens");
        $dbh->do("INSERT INTO tokens (id, token, note) VALUES (1, 'old', 'old')");

        like(dies { $orm->insert(tokens => {token => $U, note => 'new'}) },                                    $error, "insert() croaks for $count values");
        like(dies { $orm->insert_many(tokens => [{token => $U, note => 'new'}]) },                             $error, "and so does insert_many()");
        like(dies { $orm->update_row(tokens => {id => 1}, {token => $U, note => 'new'}, enforce_canon => 0) }, $error, "and update_row()");
        like(dies { $orm->handle('tokens')->where({token => $U})->all },                                       $error, "and a condition");
        is($dbh->selectall_arrayref("SELECT id, token, note FROM tokens"), [[1, 'old', 'old']], "and nothing is written");
    }

    my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {tokens => {token => {class => 'UUID', format => $format{1}}}});
    is($orm->insert(tokens => {token => $U, note => 'new'}), hash { field token => '0190a6e8'; field note => 'new'; etc }, "One captured value is stored");
};

subtest format_where_and_raw => sub {
    my $U   = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE tokens (token CHAR(36) PRIMARY KEY, note TEXT)");
    $dbh->do("INSERT INTO tokens (token, note) VALUES (?, 'legacy')", undef, uc $U);

    my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {tokens => {token => {class => 'UUID', format => sub { uc $_[0] }}}});
    my $h   = $orm->handle('tokens');

    is($h->find($U, cache => 0)->{note},                 'legacy', "A key is formatted before it is sent");
    is($h->where({token => $U})->only->{note},           'legacy', "A where value is deflated and formatted, since UUID deflates query values");
    is($h->where({token => inflated($U)})->only->{note}, 'legacy', "inflated() in a where is deflated and formatted");
    is($h->find($U, cache => 0, raw => 1),               undef,    "A raw key bypasses the format");
    is($h->find(uc($U), cache => 0, raw => 1)->{note},   'legacy', "so it must be given in stored form");

    my $lower = DBIx::QuickORM->new(
        dbh          => $dbh,
        row_class    => undef,
        types        => {tokens => {token  => {class => 'UUID', format => sub { lc $_[0] }}}},
        type_options => {UUID   => {format => sub { uc $_[0] }}},
    );
    is($lower->find(tokens => uc($U), cache => 0), undef, "The field's own format wins over type_options', whatever case the key is given in");
};

# Test origin: AI
subtest qorm_deflate => sub {

    package My::Test::SelfDeflating {
        our @CALLS;
        sub new          { my ($class, $v)      = @_; bless {v => $v}, $class }
        sub qorm_deflate { my ($self,  %params) = @_; push @CALLS => \%params; $self->{v} }
    }
    my $S   = 'My::Test::SelfDeflating';
    my $orm = orm();
    my $U   = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
    $orm->connection->dbh->do("CREATE TABLE ids (id INTEGER PRIMARY KEY, bin BINARY(16), txt CHAR(36), flag INTEGER)");
    $orm = DBIx::QuickORM->new(dbh => $orm->connection->dbh, row_class => undef, rescan => 1, types => {things => {tags => $BOX}, ids => {bin => 'UUID', txt => 'UUID', flag => 'Boolean'}});
    my $conn = $orm->connection;

    @My::Test::SelfDeflating::CALLS = ();
    $orm->insert(things => {id => $S->new(1), tags => $S->new('t'), plain => $S->new('p')});
    is([stored($orm, 'SELECT id, tags, plain FROM things')], [1, 't', 'p'], "An insert calls qorm_deflate(), on typed and untyped fields, and the type does not deflate the result");
    my ($call) = grep { $_->{field}->{name} eq 'tags' } @My::Test::SelfDeflating::CALLS;
    ref_is($call->{field},      $orm->db_map->field(things => 'tags'), "It gets the field record");
    ref_is($call->{connection}, $conn,                                 "and the Connection");

    $orm->insert(things => {id => 2, plain => $S->new('q')}, raw => 1);
    is(stored($orm, 'SELECT plain FROM things WHERE id = 2'), 'q', "under raw => 1 too");
    $orm->insert(things => {id => 3, plain => inflated($S->new('r'))}, raw => 1);
    is(stored($orm, 'SELECT plain FROM things WHERE id = 3'), 'r', "and inside inflated()");

    $orm->update_row(things => {id => 1}, {plain => $S->new('u')}, enforce_canon => 0);
    is(stored($orm, 'SELECT plain FROM things WHERE id = 1'), 'u', "An update calls it");

    my $h = $orm->handle('things');
    is($h->where({plain => $S->new('u')})->count, 1, "A where() value calls it on an untyped field");
    is($h->where({tags  => $S->new('t')})->count, 1, "and on a typed one whose type does not deflate query values");

    @My::Test::SelfDeflating::CALLS = ();
    is($h->where(sql('plain = ?', $S->new('u')))->count,                             1,                                                  "An sql() bind calls it");
    is(\@My::Test::SelfDeflating::CALLS,                                             [{field => undef, connection => exact_ref($conn)}], "with an undef field");
    is($orm->handle(\['SELECT * FROM things WHERE plain = ?', $S->new('u')])->count, 1,                                                  "So does a bind of an SQL handle");

    $orm->insert(things => {id => 6, plain => sql('upper(?)', $S->new('s'))});
    is(stored($orm, 'SELECT plain FROM things WHERE id = 6'), 'S', "An sql() bind in an insert value calls it");
    $orm->update_row(things => {id => 6}, {plain => sql('lower(?)', $S->new('V'))}, enforce_canon => 0);
    is(stored($orm, 'SELECT plain FROM things WHERE id = 6'), 'v', "and in an update_row() value");
    $orm->insert_many(things => [{id => 7, plain => sql('?', $S->new('m'))}, {id => 8, plain => 'n'}], count => 1);
    is(stored($orm, 'SELECT plain FROM things WHERE id = 7'), 'm', "and in insert_many()");

    $orm->insert(ids => {id => 1, bin => $S->new(pack('H*', $U =~ s/-//gr)), txt => $S->new($U)});
    is($orm->handle('ids')->where({bin => $U, txt => $U})->count, 1, "On a typed field the result goes as it is when validate_raw() accepts it");
    like(
        dies { $orm->insert(ids => {id => 2, bin => $S->new($U)}) },
        qr/^The value from My::Test::SelfDeflating->qorm_deflate\(\) does not fit the field 'bin' of 'ids' \(BINARY\(16\)\)/,
        "and croaks when it does not",
    );
    like(dies { $orm->insert(ids => {id => 2, txt => $S->new(uc $U)}) },    qr/does not fit the field 'txt' of 'ids'/, "such as an upper-case text UUID");
    like(dies { $orm->handle('ids')->where({txt => $S->new('x')})->count }, qr/does not fit the field 'txt'/,          "in a where() too");
    ok(lives { $orm->insert(ids => {id => 2, txt => $S->new(undef)}) }, "undef is not checked") or note $@;
    like(dies { $orm->insert(ids => {id => 3, flag => $S->new('')}) }, qr/does not fit the field 'flag' of 'ids'/, "a Boolean field takes only 1 or 0, so an empty string croaks");

};

subtest type_loading => sub {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)");
    ok(!DBIx::QuickORM::Test::Type::Upper->can('deflate'), "The type is not loaded yet");
    my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, types => {t => {v => '+DBIx::QuickORM::Test::Type::Upper'}});
    ok(DBIx::QuickORM::Test::Type::Upper->can('deflate'), "A type named by 'types' is loaded at construction");
    $orm->insert(t => {id => 1, v => \'abc'});
    is(stored($orm, 'SELECT v FROM t'), 'ABC', "and used");

    like(
        dies { DBIx::QuickORM->new(dbh => $dbh, types => {t => {v => '+No::Such::Type'}}) },
        qr{^The field 'v' of the table 't' in 'types' has the type '\+No::Such::Type', which could not be loaded: Can't locate No/Such/Type\.pm},
        "A type that cannot be loaded croaks in new()",
    );
    like(
        dies { DBIx::QuickORM->new(dbh => $dbh, db_map => {t => {fields => {v => {affinity => 'string', db_type => 'text', type => 'text', orm_type => 'No::Such::Type'}}, pk => undef, unique => [], fk => {}}}) },
        qr{^The field 'v' of the table 't' in 'db_map' has the type '\+No::Such::Type', which could not be loaded},
        "and so does a type a given map names",
    );
};

done_testing;
