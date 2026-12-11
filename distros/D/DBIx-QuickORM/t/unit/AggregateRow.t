# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::AggregateRow;

my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
$dbh->do("CREATE TABLE c (id INTEGER PRIMARY KEY, code TEXT UNIQUE)");
$dbh->do("INSERT INTO c (id, code) VALUES (1, 'a'), (2, 'b')");
my $orm = DBIx::QuickORM->new(dbh => $dbh);

my $JSON = 'DBIx::QuickORM::Type::JSON';
my $DT   = 'DBIx::QuickORM::Type::DateTime';
require DBIx::QuickORM::Type::JSON;
require DBIx::QuickORM::Type::DateTime;

sub agg_row {
    my ($data, %columns) = @_;
    return DBIx::QuickORM::AggregateRow->new(orm => $orm, source => $orm->handle('c')->source, columns => \%columns, row_data => $data);
}

subtest construction => sub {
    like(dies { DBIx::QuickORM::AggregateRow->new(columns => {},   row_data => {}) }, qr/^An 'orm' is required/,         "orm is required");
    like(dies { DBIx::QuickORM::AggregateRow->new(orm     => $orm, row_data => {}) }, qr/^'columns' must be a hashref/,  "columns must be a hashref");
    like(dies { DBIx::QuickORM::AggregateRow->new(orm     => $orm, columns  => {}) }, qr/^'row_data' must be a hashref/, "row_data must be a hashref");

    my $row = agg_row({n => 1}, n => {});
    ok($row->DOES('DBIx::QuickORM::Role::Row'), "An aggregate row does the row role");
    is($row->table, undef, "It has no table");
    is($row->pk,    undef, "and no primary key");
    like(dies { $row->set_row_data({}) }, qr/^An aggregate row's data cannot be replaced/, "Its data cannot be replaced");
};

subtest fields => sub {
    my $row = agg_row({doc => '{"a":1}', n => 3, nothing => undef}, doc => {orm_type => $JSON, affinity => 'string'}, n => {}, nothing => {orm_type => $JSON});

    is($row->raw_field('doc'),           '{"a":1}',      "raw_field gives the fetched value");
    is($row->field('doc'),               {a => 1},       "field inflates through the column's type");
    is([$row->fields(qw/doc n/)],        [{a => 1}, 3],  "fields too; an untyped column reads as fetched");
    is($row->field('nothing'),           undef,          "NULL stays undef");
    is([$row->raw_fields(['n', 'doc'])], [3, '{"a":1}'], "raw_fields takes an arrayref");

    $row->field('doc')->{a} = 99;
    is($row->field('doc'), {a => 1}, "A JSON value is handed out as a copy");

    my $day = agg_row({d => '2026-01-05'}, d => {orm_type => $DT, type => 'date', db_type => 'date', affinity => 'string'});
    isa_ok($day->field('d'), ['DBIx::QuickORM::Type::DateTime::Lazy'], "A DateTime column inflates");
    ref_is($day->field('d'), $day->field('d'), "and an immutable type's cached value is handed out itself");

    like(dies { $row->field('bogus') },     qr/^The aggregate row has no field 'bogus'/, "An unknown column croaks");
    like(dies { $row->raw_field('bogus') }, qr/^The aggregate row has no field 'bogus'/, "in the raw form too");
};

subtest to_json => sub {
    my $row = agg_row({doc => '{"a":1}', n => 3, at => '2026-01-05', nothing => undef}, doc => {orm_type => $JSON, affinity => 'string'}, n => {}, at => {orm_type => $DT, type => 'date', affinity => 'string'}, nothing => {orm_type => $DT});
    is($row->TO_JSON, {doc => {a => 1}, n => 3, at => '2026-01-05', nothing => undef}, "TO_JSON() converts each typed value with TO_JSON() on its column's type");
};

subtest direct_reads => sub {
    my $row = agg_row({n => 3, doc => '{"a":1}', nothing => undef}, n => {}, doc => {orm_type => $JSON, affinity => 'string'}, nothing => {orm_type => $JSON});
    ok(DBIx::QuickORM::AggregateRow->_direct_columns, "The class keeps its own reads, so field reads directly");
    is($row->field('n'),       3,        "An untyped column is read as fetched");
    is($row->field('doc'),     {a => 1}, "A typed column still inflates");
    is($row->field('nothing'), undef,    "NULL in a typed column stays undef");
    my $warned = warnings {
        like(dies { $row->field(undef) }, qr/^The aggregate row has no field 'undef'/, "A missing name croaks as before")
    };
    is(scalar(@$warned), 1, "with the same uninitialized-value warning as before");

    {

        package My::Test::TrimSelf;
        our @ISA = ('DBIx::QuickORM::Type::JSON');
        sub inflate { my ($class, $raw) = @_; $_ = 'clobbered'; return $class->SUPER::inflate($raw) }
    }
    my $trim  = agg_row({doc => '{"a":1}'}, doc => {orm_type => 'My::Test::TrimSelf', affinity => 'string'});
    my @items = ('keep');
    $trim->field('doc') for @items;
    is(\@items, ['keep'], "A type's methods cannot change the caller's \$_ through a typed read");

    my @kept = ('keep');
    {
        local $SIG{__WARN__} = sub { $_ = 'clobbered' };
        for (@kept) {
            eval { $row->field(undef) }
        }
    }
    is(\@kept, ['keep'], "nor can a warning handler during a read");

    {

        package My::Agg::OwnInflate;
        our @ISA = ('DBIx::QuickORM::AggregateRow');

        sub inflated_fields {
            my $self = shift;
            map { "via:$_" } (ref($_[0]) ? @{$_[0]} : @_);
        }
    }
    my $own = My::Agg::OwnInflate->new(orm => $orm, source => undef, columns => {n => {}}, row_data => {n => 3});
    ok(!My::Agg::OwnInflate->_direct_columns, "A subclass overriding inflated_fields turns direct reads off");
    is($own->field('n'), 'via:n', "so field goes through its own method");

    {

        package My::Agg::Init;
        our @ISA   = ('DBIx::QuickORM::AggregateRow');
        our $INITS = 0;
        sub init { $INITS++; my $self = shift; $self->SUPER::init(@_) }
    }
    {

        package My::Agg::OwnData;
        our @ISA = ('DBIx::QuickORM::AggregateRow');
        sub row_data { {n => 77} }
    }
    my $data = My::Agg::OwnData->new(orm => $orm, source => undef, columns => {n => {}}, row_data => {n => 5});
    ok(!My::Agg::OwnData->_direct_columns, "Overriding row_data turns direct reads off");
    is($data->field('n'), $data->inflated_field('n'), "so field reads what inflated_field reads");

    is($row->field(['n']),      3,     "An arrayref of names goes through inflated_field, as before");
    is(scalar($row->field([])), undef, "an empty one reads undef");
    like(dies { $row->field(['n', 'bogus']) }, qr/^The aggregate row has no field 'bogus'/, "and a missing name in it croaks by name");

    {

        package My::Test::TwoValues;
        our @ISA = ('DBIx::QuickORM::Type::JSON');
        sub inflate_on_each_read { 0 }
        sub clone_inflated       { my ($class, $v) = @_; return ({%$v}, 'meta') }
    }
    my $two = agg_row({doc => '{"a":1}'}, doc => {orm_type => 'My::Test::TwoValues', affinity => 'string'});
    is([$two->field('doc')], [{a => 1}], "A typed field returns one value in list context, as before");

    my $made = My::Agg::Init->new(orm => $orm, source => undef, columns => {n => {}}, row_data => {n => 4});
    is($My::Agg::Init::INITS, 1, "A row built by hand still runs init");
    is($made->field('n'),     4, "and reads directly, since init is not a read method");
};

subtest follow_fk => sub {
    my $row = agg_row({cid => 1, other => 2, code => 'b', none => undef}, cid => {fk => {c => [{cid => 'id'}]}}, other => {fk => {c => [{other => 'id'}]}}, code => {fk => {c => [{code => 'code'}]}}, none => {fk => {gone => [{none => 'id'}]}});

    like(dies { $row->follow_fk('c') }, qr/^More than one field of the aggregate row has a foreign key to 'c'. Choose one with 'link'/, "Several columns with a key to the table croak");
    my $h = $row->follow_fk('c', link => {cid => 'id'});
    isa_ok($h, ['DBIx::QuickORM::Handle'], "follow_fk returns a handle");
    is($h->where,                                                        {'c.id' => 1}, "whose where holds the column's value, qualified");
    is($h->state,                                                        'single',      "single for a primary key target");
    is($h->only->field('code'),                                          'a',           "finding the row");
    is($row->follow_fk('c', link => {code => 'code'})->state,            'single',      "single for a unique key target too");
    is($row->follow_fk('c', link => {other => 'id'})->only->field('id'), 2,             "link picks the column");

    my $multi = agg_row({n => 1}, n => {fk => {c => [{n => 'id'}]}});
    is($multi->follow_fk('c')->only->field('id'), 1, "Without link the only column with a key is used");

    my $null = agg_row({n => undef}, n => {fk => {c => [{n => 'id'}]}})->follow_fk('c');
    is($null->state, 'single', "A NULL value keeps the state");
    is([$null->all], [],       "and matches nothing");

    my $plain = agg_row({total => 2}, total => {});
    is($plain->follow_fk('c', via => {total => 'id'})->only->field('code'), 'b', "via follows a column with no key");
    like(dies { $plain->follow_fk('c',    via => {totl  => 'id'}) },  qr/^'via' names 'totl', which is not a field of the aggregate row/, "via checks the column");
    like(dies { $plain->follow_fk('nope', via => {total => 'id'}) },  qr/^The table 'nope' is not in the database map/,                    "and the table");
    like(dies { $plain->follow_fk('c',    via => {total => 'idd'}) }, qr/^'via' names 'idd', which is not a field of 'c'/,                 "and the target field");
    like(dies { $plain->follow_fk('c',    via => {total => 'id', x => 'id'}) }, qr/^'via' must be one \{field => target_field\}/, "one pair");
    like(dies { $row->follow_fk('c', link => {cid => 'id'}, via => {cid => 'id'}) }, qr/^Give 'link' or 'via', not both/, "not with link");

    like(dies { $row->follow_fk('c', link => {cid => 'code'}) },              qr/^The link \(cid => code\) matches no foreign key from a field to 'c'/, "A link matching no key croaks");
    like(dies { $row->follow_fk('c', link => {cid => 'id', other => 'id'}) }, qr/^'link' must be one \{field => target_field\}/,                        "link names one column");
    like(dies { $row->follow_fk('nope') },                                    qr/^No field of the aggregate row has a foreign key to 'nope'/,           "No key to the table croaks");
    like(dies { $row->follow_fk('gone') },                                    qr/^The table 'gone' is not in the database map/,                          "A key to a table outside the map croaks");
    like(dies { $row->follow_fk('c', bogus => 1) },                           qr/^Unknown argument\(s\) to follow_fk\(\): bogus/,                        "Unknown arguments croak");
    like(dies { $row->follow_fk(undef) },                                     qr/^follow_fk\(\) needs the table to follow to/,                           "The table is required");
};

subtest no_pk => sub {
    my $row = agg_row({n => 1}, n => {});
    like(dies { $row->update({n => 2}) }, qr/^Cannot update a row without a primary key/, "update croaks");
    like(dies { $row->$_ },               qr/^Cannot $_ a row without a primary key/,     "$_ croaks") for qw/delete refresh is_canon/;
};

# Last: a replaced method or registered hook stays for the rest of the file.
subtest replaced_before_first_read => sub {
    no warnings 'redefine', 'once';
    local *DBIx::QuickORM::AggregateRow::row_data = sub { {n => 77} };
    {

        package My::Agg::Late;
        our @ISA = ('DBIx::QuickORM::AggregateRow');
    }
    my $late = My::Agg::Late->new(orm => $orm, source => undef, columns => {n => {}}, row_data => {n => 3});
    is($late->field('n'), 77, "A read method replaced on AggregateRow before a class's first read is seen");
};

subtest replaced_constructor => sub {
    no warnings 'redefine', 'once';
    my $h = sub { $orm->handle('c')->group_by('code')->fields({code => 'code', n => [count => 'id']}) };

    my ($inits, $orig_init) = (0, \&DBIx::QuickORM::AggregateRow::init);
    {
        local *DBIx::QuickORM::AggregateRow::init = sub { $inits++; $orig_init->(@_) };
        $h->()->first;
    }
    is($inits, 1, "A replaced init makes a handle build its rows through new");

    my ($news, $orig_new) = (0, DBIx::QuickORM::AggregateRow->can('new'));
    {
        local *DBIx::QuickORM::AggregateRow::new = sub { $news++; $orig_new->(@_) };
        $h->()->first;
    }
    is($news, 1, "and so does a replaced new");
};

subtest init_hooks => sub {
    my $h = $orm->handle('c')->group_by('code')->fields({code => 'code', n => [count => 'id']});
    ok(!exists $h->first->{hooked}, "Without HashBase init hooks a handle blesses its aggregate rows");

    ok(DBIx::QuickORM::AggregateRow->_bless_ok, "Rows may be blessed while new, init, and the hooks are as shipped");
    DBIx::QuickORM::AggregateRow::add_post_init(sub { $_[0]->{hooked} = 1 });
    ok(!DBIx::QuickORM::AggregateRow->_bless_ok, "not once a hook is registered");
    my $h2 = $orm->handle('c')->group_by('code')->fields({code => 'code', n => [count => 'id']});
    ok($h2->first->{hooked}, "With a post-init hook registered, handle-built rows go through new and run it");
};

done_testing;
