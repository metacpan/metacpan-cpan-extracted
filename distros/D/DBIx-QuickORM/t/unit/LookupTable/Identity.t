# Test origin: AI
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM::Debug;
use DBIx::QuickORM::LookupTable::Identity;
use DBIx::QuickORM::Map;
use DBIx::QuickORM::RowState;
use DBIx::QuickORM::Test::LookupConformance;

my $MAP = DBIx::QuickORM::Map->new(
    tables => {
        users => {pk => ['id']},
        pairs => {pk => ['a', 'b']},
        nopk  => {pk => undef},
        codes => {pk => ['id'], pk_types => ['My::Key::Type'], fields => {id => {type => 'text'}}},
    },
);

sub rs { DBIx::QuickORM::RowState->new(@_) }

# A stand-in for the Connection the lookup table takes its settings from.
{

    package My::Stub::Connection;
    sub db_map       { $MAP }
    sub retain_cache { 0 }
    sub debug        { undef }
    sub row_states   { DBIx::QuickORM::RowState->new }

    package Some::Connection;
    our @ISA = ('My::Stub::Connection');
}
my $STUB = bless {}, 'My::Stub::Connection';

sub lookup {
    my %args = @_;
    DBIx::QuickORM::LookupTable::Identity->new(connection => $STUB, row_states => rs(debug => $args{debug}), %args);
}

subtest construction => sub {
    like(dies { DBIx::QuickORM::LookupTable::Identity->new }, qr/^'connection' is required/, "connection is required");
    my $lt = lookup();
    is($lt->stack,   [{}], "Starts with one empty level");
    is($lt->_in_txn, 0,    "Not in a transaction");
};

subtest keys => sub {
    my $lt = lookup(retain => 1);

    my $row = $lt->store(users => {id => 1, name => 'bob'});
    ref_is($lt->lookup(users => {id => 1}),                  $row, "Keys are the key-field hash");
    ref_is($lt->lookup(users => {id => '1'}),                $row, "Stringified pk matches");
    ref_is($lt->lookup(users => {id => 1, name => 'other'}), $row, "The hash may hold other fields, so row data works");
    is($lt->lookup(users => {id => 2}), undef, "Miss");

    my $p1 = $lt->store(pairs => {a => 'x:', b => 'y'});
    my $p2 = $lt->store(pairs => {a => 'x',  b => ':y'});
    ref_is($lt->lookup(pairs => {a => 'x:', b => 'y'}),  $p1, "Compound key");
    ref_is($lt->lookup(pairs => {a => 'x',  b => ':y'}), $p2, "Length prefix keeps similar keys apart");
    is([sort keys %{$lt->stack->[0]->{pairs}}], ['1:x2::y', '2:x:1:y'], "Compound key format");

    like(dies { $lt->store(users => {id => bless({}, 'Some::Value')}) }, qr/^The primary key field 'id' of the table 'users' has no type, so its value cannot be a reference/, "A reference on an untyped key field croaks");

    like(dies { $lt->lookup(nopk => {id => 1}) },      qr/^The table 'nopk' has no primary key/,                                     "No pk croaks");
    like(dies { $lt->lookup(users => {id => undef}) }, qr/^The primary key field 'id' of the table 'users' is missing or undefined/, "Undef croaks");
    like(dies { $lt->lookup(users => {name => 'x'}) }, qr/^The primary key field 'id' of the table 'users' is missing/,              "Missing field croaks");
    like(dies { $lt->is_canon(pairs => {a => 1}) },    qr/^The primary key field 'b' of the table 'pairs' is missing/,               "is_canon croaks without pk");
    like(dies { $lt->clear(nopk => {}) },              qr/^The table 'nopk' has no primary key/,                                     "Clearing a row croaks without a pk");
};

{

    package My::Key::Type;
    our @CALLS;
    sub canonical_key_value { my ($class, $value, $field, $conn) = @_; push @CALLS => [$value, $field, $conn]; lc $value }
}

subtest typed_keys => sub {
    my $map = DBIx::QuickORM::Map->new(
        tables => {
            tags  => {pk => ['name'],     pk_types => ['My::Key::Type'], fields => {name => {type => 'text'}}},
            links => {pk => ['tag', 'n'], pk_types => ['My::Key::Type', undef], fields => {tag => {type => 'text'}, n => {type => 'int'}}},
            plain => {pk => ['id'], fields => {id => {}, note => {orm_type => 'My::Key::Type'}}},
        },
    );
    my $conn = bless {}, 'Some::Connection';
    my $lt   = DBIx::QuickORM::LookupTable::Identity->new(db_map => $map, connection => $conn, retain => 1, row_states => rs());

    my $tag = $lt->store(tags => {name => 'Perl'});
    ref_is($lt->lookup(tags => {name => 'PERL'}), $tag, "A typed key field is keyed by its type's canonical_key_value");
    is([keys %{$lt->stack->[0]->{tags}}], ['perl'],                                     "which gives the key string");
    is($My::Key::Type::CALLS[0],          ['Perl', $map->field(tags => 'name'), $conn], "The type gets the value, the field record, and the connection");

    my $link = $lt->store(links => {tag => 'Perl', n => 1});
    ref_is($lt->lookup(links => {tag => 'perl', n => 1}), $link, "In a compound key only the typed field goes through the type");

    @My::Key::Type::CALLS = ();
    my $row = $lt->store(plain => {id => 1, note => 'X'});
    ref_is($lt->lookup(plain => {id => 1}), $row, "An untyped key works as before");
    is(\@My::Key::Type::CALLS, [], "without calling any type, even one on another field");
};

subtest canon => sub {
    my $lt  = lookup(retain => 1);
    my $row = $lt->store(users => {id => 1});
    ok($lt->is_canon(users  => $row), "Same ref is canon");
    ok(!$lt->is_canon(users => {id => 1}), "Equal copy is not canon");
    ok(!$lt->is_canon(users => {id => 2}), "No entry is not canon");
};

subtest differ => sub {
    my $LT = 'DBIx::QuickORM::LookupTable::Identity';
    ok(!$LT->differ(undef, undef), "NULL equals NULL");
    ok($LT->differ(undef,  ''),    "NULL differs from an empty string");
    ok($LT->differ('0',    undef), "A value differs from NULL");
    ok(!$LT->differ(1,     '1'),   "Equal as strings do not differ");
    ok($LT->differ('1.0',  1),     "Values unequal as strings differ, even when numerically equal");
    ok($LT->differ('a',    'b'),   "Different strings differ");
    ok(!lookup()->differ('x', 'x'), "Callable on an instance");
};

subtest ingest => sub {
    my $lt = lookup(retain => 1);

    my $first = {id => 1, name => 'bob', age => undef};
    ref_is($lt->ingest(users => $first), $first, "No entry stores the given hash");
    ref_is($lt->ingest(users => $first), $first, "Ingesting canon returns it");

    my $got = $lt->ingest(users => {id => '1', name => 'bob', email => 'b@x', age => undef});
    ref_is($got, $first, "No difference keeps the canon hash");
    is($first, {id => 1, name => 'bob', age => undef, email => 'b@x'}, "New fields added in place");

    my $fewer = {id => 1, name => 'bob'};
    ref_is($lt->ingest(users => $fewer), $fewer, "A read lacking a field the entry holds replaces it, even unchanged");
    ok(!$lt->is_canon(users => $first), "the old hash keeps its fields but is no longer canon");
    is($first, {id => 1, name => 'bob', age => undef, email => 'b@x'}, "and is left as it was");

    my $new = {id => 1, name => 'robert'};
    ref_is($lt->ingest(users => $new), $new, "A difference replaces the entry");
    is($new, {id => 1, name => 'robert'}, "Replacement holds only fetched fields");
    ok(!$lt->is_canon(users => $first), "Old hash is no longer canon");

    my $null = {id => 1, name => undef};
    ref_is($lt->ingest(users => $null), $null, "NULL differs from a value");
    my $val = {id => 1, name => ''};
    ref_is($lt->ingest(users => $val), $val, "A value differs from NULL");
};

subtest ingest_many => sub {
    # The same reads through ingest one at a time and through ingest_many must leave the same entries and return
    # the same choice for each row: the row read, or the entry it matched.
    my @reads = (
        [users => {id => 1,   name => 'a'}],              # new
        [users => {id => 1,   name => 'a'}],              # same: keeps the entry
        [users => {id => 1,   name => 'a', age => 3}],    # more fields, same values: merges
        [users => {id => 1,   name => 'b', age => 3}],    # a differing value: replaces
        [users => {id => 1,   name => 'b'}],              # fewer fields: replaces
        [users => {id => 2,   name => undef}],            # NULL
        [users => {id => 2,   name => undef}],            # NULL equals NULL
        [users => {id => 2,   name => ''}],               # but not the empty string
        [pairs => {a  => 'x', b    => 'y', v => 1}],      # compound key: through _key
        [pairs => {a  => 'x', b    => 'y', v => 1}],
        [codes => {id => 'A', name => 'a'}],              # typed key: through its type
        [codes => {id => 'A', name => 'a'}],
        [codes => {id => 'a', name => 'a'}],              # the same key in another form: replaces
    );

    my $run = sub {
        my ($many) = @_;
        my $lt = lookup(retain => 1);
        my (@got, @rows);
        for my $read (@reads) {
            my $row = {%{$read->[1]}};
            push @rows => $row;    # held, so the entries outlive the loop
            my $canon = $many ? $lt->ingest_many($read->[0], [$row])->[0] : $lt->ingest($read->[0], $row);
            push @got => $canon == $row ? 'read' : 'entry';
        }
        my @status = map { my $st = $lt->canon_status($_->[0], $_->[1]); $st ? $st->{cause} : 'canon' } map { [$reads[$_]->[0], $rows[$_]] } 0 .. $#rows;
        return ($lt, \@got, \@status);
    };

    my ($one,  $one_got,  $one_status)  = $run->(0);
    my ($many, $many_got, $many_status) = $run->(1);
    is($many_status, $one_status,                                                                 "Each read's hash ends canon or replaced as with ingest");
    is($many_got,    $one_got,                                                                    "Each row is kept or matched as ingest decides");
    is($many->stack, $one->stack,                                                                 "and the entries end the same");
    is($one_got,     [qw/read entry entry read read read entry read read entry read entry read/], "with the expected choices");

    my $lt   = lookup(retain => 1);
    my $rows = [{id => 5, name => 'a'}, {id => 5, name => 'a', age => 1}, {id => 6, name => 'c'}, {id => 5, name => 'z'}];
    my $got  = $lt->ingest_many(users => $rows);
    ref_is($got->[0], $rows->[0], "In one batch, the first read of a key becomes the entry");
    ref_is($got->[1], $rows->[0], "a later read that agrees matches it");
    is($rows->[0]->{age}, 1, "adding its new fields");
    ref_is($got->[3],                       $rows->[3], "and a later read that differs replaces it");
    ref_is($lt->lookup(users => {id => 5}), $rows->[3], "as the entry");
    is($lt->ingest_many(users => []), [], "An empty batch gives an empty list");

    my $weak = lookup();
    my $kept = $weak->ingest_many(users => [{id => 9}]);
    ok($weak->lookup(users => {id => 9}), "Outside a transaction the entry is held while a row holds it");
    undef $kept;
    is($weak->lookup(users => {id => 9}), undef, "and weakly, as ingest stores it");

    my $txn  = lookup();
    my $held = $txn->ingest(users => {id => 7, name => 'a'});
    $txn->begin_root;
    $txn->push_level;
    my $in = $txn->ingest_many(users => [{id => 7, name => 'a'}, {id => 8, name => 'b'}]);
    ref_is($in->[0],                        $held, "Inside a transaction a batch reuses the outside entry as ingest does");
    ref_is($txn->stack->[-1]->{users}->{7}, $held, "in the top level");

    my $bad = lookup();
    like(dies { $bad->ingest_many(users => [{name => 'x'}]) }, qr/^The primary key field 'id' of the table 'users' is missing or undefined/, "A row without its key croaks as ingest does");
    is($bad->stack, [{}], "leaving no trace in the levels");
    my $rows_in = [undef];
    ok(dies { $bad->ingest_many(users => $rows_in) }, "An undef row croaks");
    is($rows_in,                             [undef], "and is left as given");
    is(lookup()->ingest_many(nowhere => []), [],      "An empty batch of any table gives an empty list");

    my $again = lookup();
    my $first = $again->ingest_many(users => [{id => 4}])->[0];
    undef $first;
    my $second = {id => 4, name => 'back'};
    ref_is($again->ingest_many(users => [$second])->[0], $second, "A collected weak entry is replaced by the next read of its key");

    my $map   = DBIx::QuickORM::Map->new(tables => {tags => {pk => ['name'], pk_types => ['My::Key::Type'], fields => {name => {type => 'text'}}}});
    my $typed = DBIx::QuickORM::LookupTable::Identity->new(db_map => $map, connection => $STUB, retain => 1, row_states => rs());
    my $tag   = $typed->ingest_many(tags => [{name => 'Perl'}])->[0];
    is([keys %{$typed->stack->[0]->{tags}}], ['perl'],                                     "A typed key goes through its type, as ingest does");
    is($My::Key::Type::CALLS[-1],            ['Perl', $map->field(tags => 'name'), $STUB], "with the field record and the connection");
    ref_is($typed->ingest_many(tags => [{name => 'Perl', n => 1}])->[0], $tag, "and a later read of it matches the entry");

    {

        package My::Loose::Lookup;
        our @ISA = ('DBIx::QuickORM::LookupTable::Identity');
        sub differ { lc($_[1] // '') eq lc($_[2] // '') ? 0 : 1 }
    }
    my $loose = My::Loose::Lookup->new(db_map => $MAP, connection => $STUB, retain => 1, row_states => rs());
    my $orig  = $loose->ingest(users => {id => 1, name => 'A'});
    ref_is($loose->ingest_many(users => [{id => 1, name => 'a'}])->[0], $orig, "A subclass's differ is honored");

    {

        package My::Merging::Lookup;
        our @ISA = ('DBIx::QuickORM::LookupTable::Identity');
        sub merge_or_replace { 'merge' }
    }
    my $merging = My::Merging::Lookup->new(db_map => $MAP, connection => $STUB, retain => 1, row_states => rs());
    my $merged  = $merging->ingest(users => {id => 1, name => 'a'});
    ref_is($merging->ingest(users => {id => 1, name => 'b', age => 3}),   $merged, "A subclass's merge_or_replace decides for ingest");
    ref_is($merging->ingest_many(users => [{id => 1, name => 'c'}])->[0], $merged, "and for ingest_many, which leaves its fast path");
    is($merged, {id => 1, name => 'a', age => 3}, "A merge despite a difference keeps the held value and adds only new fields");

    {

        package My::Spy::Lookup;
        our @ISA = ('DBIx::QuickORM::LookupTable::Identity');
        our @SEEN;
        sub _replace { push @SEEN => $_[4]; shift->SUPER::_replace(@_) }
    }
    my $spy  = My::Spy::Lookup->new(db_map => $MAP, connection => $STUB, retain => 1, row_states => rs());
    my $keep = $spy->ingest_many(users => [{id => 1, name => 'a'}, {id => 1, name => 'b'}, {id => 1}]);
    is(\@My::Spy::Lookup::SEEN, [1, 1], "Each replacement in a batch goes through _replace");

    {

        package My::Clearing::Lookup;
        our @ISA = ('DBIx::QuickORM::LookupTable::Identity');
        sub _replace { my $self = shift; $self->clear; $self->SUPER::_replace(@_) }
    }
    my $clearing = My::Clearing::Lookup->new(db_map => $MAP, connection => $STUB, retain => 1, row_states => rs());
    $clearing->ingest_many(users => [{id => 1, v => 1}, {id => 1, v => 2}, {id => 2}]);
    is([sort keys %{$clearing->stack->[0]->{users}}], [1, 2], "A replacement that clears the cache does not lose the rows after it");

    {

        package My::Opening::Lookup;
        our @ISA = ('DBIx::QuickORM::LookupTable::Identity');

        sub _replace {
            my $self = shift;
            unless ($self->_in_txn) { $self->begin_root; $self->push_level }
            $self->SUPER::_replace(@_);
        }
    }
    my $opening = My::Opening::Lookup->new(db_map => $MAP, connection => $STUB, retain => 1, row_states => rs());
    $opening->ingest_many(users => [{id => 1, v => 1}, {id => 1, v => 2}, {id => 3}]);
    ok(!$opening->stack->[0]->{users}->{3}, "A replacement that opens a transaction sends the rows after it into the transaction");

    like(dies { lookup()->ingest_many(nopk => [{id => 1}]) }, qr/^The table 'nopk' has no primary key/, "and so does a table without one");
};

subtest lookup_value => sub {
    {

        package My::Counting::Lookup;
        our @ISA   = ('DBIx::QuickORM::LookupTable::Identity');
        our $CALLS = 0;
        sub lookup { $CALLS++; shift->SUPER::lookup(@_) }
    }
    my $counting = My::Counting::Lookup->new(db_map => $MAP, connection => $STUB, retain => 1, row_states => rs());
    my $counted  = $counting->store(users => {id => 1});
    ref_is($counting->lookup_value(users => id => 1), $counted, "lookup_value finds the entry");
    is($My::Counting::Lookup::CALLS, 1, "through a subclass's lookup");
};

subtest writes => sub {
    my $lt  = lookup(retain => 1);
    my $old = $lt->store(users => {id => 1, name => 'a'});
    my $new = $lt->store(users => {id => 1, name => 'a'});
    ok($lt->is_canon(users => $new) && !$lt->is_canon(users => $old), "store replaces without comparing");

    $lt->clear(users => {id => 1});
    $new->{id} = 2;
    $lt->store(users => $new);
    is($lt->lookup(users => {id => 1}), undef, "Old key gone after re-key");
    ref_is($lt->lookup(users => {id => 2}), $new, "New key holds the row");

    $lt->clear(users => {id => 2});
    is($lt->lookup(users => {id => 2}), undef, "Clearing a row deletes the entry");
    ok(lives { $lt->clear(pairs => {a => 1, b => 1}) }, "Clearing a row in a table with no entries is a no-op");

    my $pair = $lt->store(pairs => {a => 1, b => 2});
    $lt->clear(pairs => {a => 1, b => 2});
    is($lt->lookup(pairs => {a => 1, b => 2}), undef, "clear takes a compound key");
    $lt->store(pairs => $pair);
    $lt->forget(pairs => {a => 1, b => 2});
    is($lt->lookup(pairs => {a => 1, b => 2}), undef, "and so does forget");
};

subtest weak_outside => sub {
    my $lt = lookup();
    {
        my $row = $lt->store(users => {id => 1});
        ref_is($lt->lookup(users => {id => 1}), $row, "Held while referenced");
    }
    ok(exists $lt->stack->[0]->{users}->{1}, "Freed slot still present");
    is($lt->lookup(users => {id => 1}), undef, "Freed slot reads as a miss");
    ok(!exists $lt->stack->[0]->{users}->{1}, "Freed slot deleted when met");

    my $lr = lookup(retain => 1);
    $lr->store(users => {id => 1});
    is($lr->lookup(users => {id => 1}), {id => 1}, "retain keeps unreferenced rows");
};

subtest levels => sub {
    my $lt      = lookup();
    my $outside = $lt->store(users => {id => 9});
    $lt->begin_root;
    is($lt->lookup(users => {id => 9}), undef, "Rows from before the root are not canon inside it");
    $lt->rollback_level;

    $lt->begin_root;
    ok($lt->_in_txn, "In a transaction");
    is(scalar @{$lt->stack}, 2,  "Root begin pushes a level above the outside one");
    is($lt->stack->[-1],     {}, "The root level starts empty");
    like(dies { $lt->begin_root }, qr/^A transaction is already open/, "No nested root");

    $lt->store(users => {id => 1});
    is($lt->lookup(users => {id => 1}), {id => 1}, "Strong inside a transaction");
    my $one = $lt->lookup(users => {id => 1});

    $lt->push_level;
    is(scalar @{$lt->stack}, 3, "Savepoint pushes a level");
    ref_is($lt->lookup(users => {id => 1}), $one, "Parent's canon rows are canon in the child");
    $lt->store(users => {id => 2});
    $lt->clear(users => {id => 1});
    $lt->rollback_level;
    ref_is($lt->lookup(users => {id => 1}), $one, "Rollback restores a cleared entry");
    is($lt->lookup(users => {id => 2}), undef, "Rollback drops the child's entries");

    $lt->push_level;
    $lt->store(users => {id => 3});
    $lt->clear;
    $lt->store(users => {id => 4});
    $lt->commit_level;
    is(scalar @{$lt->stack}, 2, "Savepoint commit pops");
    is($lt->lookup(users => {id => 1}), undef,     "Commit keeps the child's clear");
    is($lt->lookup(users => {id => 4}), {id => 4}, "Commit keeps the child's entries");

    my $held = $lt->lookup(users => {id => 4});
    $lt->commit_level;
    ok(!$lt->_in_txn, "Root commit ends the transaction");
    is(scalar @{$lt->stack}, 1, "Root commit pops");
    ref_is($lt->lookup(users => {id => 4}), $held, "Root commit merges its level outside");
    $held = undef;
    is($lt->lookup(users => {id => 4}), undef, "Root commit weakens what it merges");

    $lt->begin_root;
    $lt->store(users => {id => 5});
    $lt->rollback_level;
    ok(!$lt->_in_txn, "Root rollback ends the transaction");
    is(scalar @{$lt->stack},            1,     "Root rollback pops");
    is($lt->lookup(users => {id => 5}), undef, "Root rollback drops the transaction's entries");

    like(dies { $lt->commit_level },   qr/^No transaction is open/, "commit outside a transaction croaks");
    like(dies { $lt->rollback_level }, qr/^No transaction is open/, "rollback outside a transaction croaks");
    like(dies { $lt->push_level },     qr/^No transaction is open/, "push outside a transaction croaks");

    my $lr = lookup(retain => 1);
    $lr->begin_root;
    $lr->store(users => {id => 1});
    $lr->commit_level;
    is($lr->lookup(users => {id => 1}), {id => 1}, "retain keeps the committed level strong");
};

subtest clear => sub {
    my $lt = lookup(retain => 1);
    $lt->store(users => {id => $_}) for 1 .. 3;
    $lt->store(pairs => {a  => 1, b => 2});

    $lt->clear(users => {id => 1});
    is($lt->lookup(users => {id => 1}), undef, "Clear one row");
    $lt->clear(users => {id => 2});
    is($lt->lookup(users => {id => 2}), undef, "Clear one row by hash");
    ok($lt->lookup(users => {id => 3}), "Other rows stay");
    is([keys %{$lt->stack->[0]->{users}}], [3], "and nothing stays of the cleared ones");

    $lt->clear("temp_$_") for 1 .. 3;
    $lt->begin_root;
    $lt->clear('temp_4');
    $lt->commit_level;
    is($lt->{cleared}, [{}], "The names of cleared tables do not stay, so many temporary tables do not take memory");

    $lt->clear('users');
    is($lt->lookup(users => {id => 3}), undef, "Clear one table");
    ok($lt->lookup(pairs => {a  => 1, b => 2}), "Other tables stay");

    $lt->clear;
    is($lt->stack, [{}], "Clear everything");

    $lt->begin_root;
    $lt->store(users => {id => 1});
    $lt->push_level;
    $lt->clear;
    is($lt->lookup(users => {id => 1}), undef, "Clear inside a savepoint empties the top");
    $lt->rollback_level;
    is($lt->lookup(users => {id => 1}), {id => 1}, "Rollback restores the parent's entries");
};

subtest layering => sub {
    my $lt   = lookup();
    my $kept = $lt->store(users => {id => 1, name => 'a'});

    $lt->begin_root;
    ok(!$lt->is_canon(users => $kept), "A pre-transaction row is not canon inside it");
    $lt->store(users => {id => 2});
    $lt->commit_level;
    ok($lt->is_canon(users => $kept), "An untouched pre-transaction row is canon again after commit");

    $lt->begin_root;
    $lt->store(users => {id => 3});
    $lt->rollback_level;
    ok($lt->is_canon(users => $kept), "and after rollback");
    is($lt->lookup(users => {id => 3}), undef, "Rollback drops the transaction's rows");
};

subtest touch => sub {
    my $lt  = lookup(retain => 1);
    my $old = $lt->store(users => {id => 1, name => 'a'});
    $lt->store(users => {id => $_}) for 2 .. 4;
    $lt->store(pairs => {a  => 1, b => 2});
    my $outside = $lt->stack->[0];

    $lt->begin_root;
    my $new = $lt->store(users => {id => 1, name => 'b'});
    ok(!exists $outside->{users}->{1}, "A store inside a transaction removes the key from the outside level");
    $lt->forget(users => {id => 2});
    ok(!exists $outside->{users}->{2}, "So does forgetting a row");
    $lt->clear(users => {id => 3});
    ok(exists $outside->{users}->{3}, "A plain clear leaves the outside level alone");
    $lt->clear;
    ok(exists $outside->{users}->{4}, "even of everything");
    $lt->forget('pairs');
    ok(!exists $outside->{pairs}, "Forgetting a table removes it from the outside level");

    $lt->push_level;
    $lt->store(users => {id => 4});
    ok(!exists $outside->{users}->{4}, "A store in a savepoint touches the outside level too");
    $lt->rollback_level;

    $lt->store(users => $new);
    $lt->commit_level;
    ok(!$lt->is_canon(users => $old), "The old object of a row updated in the transaction is not canon after commit");
    ref_is($lt->lookup(users => {id => 1}), $new, "The transaction's row replaces it");
    is($lt->lookup(users => {id => 4}), undef, "A key touched only in a rolled back savepoint stays removed");

    $lt->begin_root;
    $lt->forget;
    is($lt->stack, [{}, {}], "Forgetting everything inside a transaction empties the outside level too");
    $lt->commit_level;
    is($lt->stack, [{}], "and the commit brings nothing back");

    my $lo = lookup();
    $lo->store(users => {id => 1});
    $lo->forget(users => {id => 1});
    is($lo->lookup(users => {id => 1}), undef, "Outside a transaction forget clears the row");
};

subtest verified_reuse => sub {
    my $lt  = lookup();
    my $pre = $lt->store(users => {id => 1, name => 'a'});
    my $chg = $lt->store(users => {id => 2, name => 'a'});

    $lt->begin_root;
    ref_is($lt->ingest(users => {id => 1, name => 'a', age => 5}), $pre, "Reading identical data inside the transaction reuses the outside hash");
    is($pre, {id => 1, name => 'a', age => 5}, "adding the new fields in place");
    ok($lt->is_canon(users => $pre), "The pre-transaction row is canon inside it");
    ref_is($lt->stack->[1]->{users}->{1}, $pre, "and moves it into the transaction's level");
    ok(!$lt->stack->[0]->{users}->{1}, "out of the outside level");

    my $got = {id => 2, name => 'b'};
    ref_is($lt->ingest(users => $got), $got, "Reading different data stores a new hash");
    ok(!$lt->is_canon(users => $chg),         "the old one is not canon");
    ok(!exists $lt->stack->[0]->{users}->{2}, "and the outside entry is removed");

    $lt->commit_level;
    ok($lt->is_canon(users => $pre), "The reused row is canon after commit");

    $lt->begin_root;
    $lt->ingest(users => {id => 1, name => 'a', age => 5});
    ok(!$lt->stack->[0]->{users}->{1}, "A reused hash moves into the transaction's level");
    $lt->rollback_level;
    ok(!$lt->stack->[0]->{users}->{1}, "so a rollback leaves no level holding it, and the next read builds a new hash");

    my $deep = $lt->store(users => {id => 3, name => 'c'});
    $lt->begin_root;
    $lt->push_level;
    ref_is($lt->ingest(users => {id => 3, name => 'c'}), $deep, "Reading inside a savepoint compares against the outside level");
    $lt->rollback_level;
    $lt->rollback_level;
};

subtest read_in_an_inner_savepoint => sub {
    my $lt = lookup();
    $lt->begin_root;
    my $old = $lt->store(users => {id => 1, name => 'old'});
    $lt->push_level;
    my $new = $lt->store(users => {id => 1, name => 'new'});
    $lt->push_level;
    ref_is($lt->ingest(users => {id => 1, name => 'new'}), $new, "An inner savepoint reads the hash its parent stored");
    $lt->rollback_level;
    is($lt->lookup(users => {id => 1}), undef, "Once it rolls back, no level finds the row");
    ok(!$lt->is_canon(users => $old), "so the hash from before the write stays hidden");
    $lt->rollback_level;
    ref_is($lt->lookup(users => {id => 1}), $old, "until the write rolls back too");
};

subtest forget_in_savepoint => sub {
    for my $end (qw/commit rollback/) {
        my $lt  = lookup();
        my $pre = $lt->store(users => {id => 1, name => 'a'});
        $lt->begin_root;
        $lt->ingest(users => {id => 1, name => 'a'});
        $lt->push_level;
        $lt->forget(users => {id => 1});
        $lt->rollback_level;
        ok($lt->is_canon(users => $pre), "A savepoint rollback restores a re-read row forgotten in it ($end)");

        if ($end eq 'commit') {
            $lt->commit_level;
            ok($lt->is_canon(users => $pre), "and the root commit merges it back outside");
        }
        else {
            $lt->rollback_level;
            ok(!$lt->is_canon(users => $pre), "but a root rollback does not bring it back outside");
        }
    }
};

subtest clear_txn_levels => sub {
    my $lt   = lookup();
    my $kept = $lt->store(users => {id => 1});
    $lt->begin_root;
    my $in = $lt->store(users => {id => 2});
    $lt->push_level;
    $lt->clear_txn_levels;
    is(scalar @{$lt->stack},  3,        "Keeps the number of levels");
    is([@{$lt->stack}[1, 2]], [{}, {}], "Empties every transaction level");
    ref_is($lt->stack->[0]->{users}->{1}, $kept, "Keeps the outside level");
};

subtest savepoint_scaling => sub {
    my $lt = lookup();
    $lt->begin_root;
    my @held = map { $lt->store(users => {id => $_}) } 1 .. 10_000;
    my $root = $lt->stack->[1];

    $lt->push_level;
    is($lt->stack->[-1], {}, "A savepoint starts empty, however many rows the transaction holds");
    ref_is($lt->lookup(users => {id => 5000}), $held[4999], "and reads through to the root level");

    my $new = $lt->store(users => {id => 7});
    is($lt->stack->[-1], {users => {7 => $new}}, "A write goes to the savepoint level only");
    ref_is($root->{users}->{7}, $held[6], "leaving the root level as it was");

    $lt->commit_level;
    ref_is($lt->stack->[1],     $root, "A savepoint commit merges into the root level in place");
    ref_is($root->{users}->{7}, $new,  "carrying the savepoint's entries");
    is(scalar(keys %{$root->{users}}), 10_000, "and nothing else");
    $lt->rollback_level;
};

subtest savepoint_marks => sub {
    my $lt = lookup();
    $lt->begin_root;
    my $one = $lt->store(users => {id => 1});
    my $two = $lt->store(users => {id => 2});
    my $p   = $lt->store(pairs => {a  => 1, b => 2});

    $lt->push_level;
    $lt->forget(users => {id => 1});
    is($lt->lookup(users => {id => 1}), undef, "Forgetting a row in a savepoint hides the root's entry");
    ref_is($lt->lookup(users => {id => 2}), $two, "but no other");
    my $again = $lt->store(users => {id => 1});
    ref_is($lt->lookup(users => {id => 1}), $again, "A write after the mark is read before it");

    $lt->push_level;
    $lt->forget('users');
    is($lt->lookup(users => {id => 2}), undef, "Forgetting a table hides it below");
    ref_is($lt->lookup(pairs => {a => 1, b => 2}), $p, "but not other tables");
    $lt->commit_level;
    is($lt->lookup(users => {id => 2}), undef, "A savepoint commit carries the table mark into its savepoint parent");
    $lt->rollback_level;
    ref_is($lt->lookup(users => {id => 1}), $one, "Rolling the parent back shows the root's entries again");
    ref_is($lt->lookup(users => {id => 2}), $two, "for the whole table");

    $lt->push_level;
    $lt->forget;
    is($lt->lookup(pairs => {a => 1, b => 2}), undef, "Forgetting everything hides every table below");
    my $three = $lt->store(users => {id => 3});
    $lt->commit_level;
    is($lt->stack->[1], {users => {3 => $three}}, "A commit into the root level clears what the marks name and adds the entries");
    $lt->rollback_level;

    $lt->begin_root;
    $lt->store(users => {id => 1});
    $lt->push_level;
    $lt->push_level;
    $lt->forget(users => {id => 1});
    $lt->commit_level;
    is($lt->lookup(users => {id => 1}), undef, "A row mark carried into a savepoint parent still hides the root's entry");
    $lt->rollback_level;
    ok($lt->lookup(users => {id => 1}), "until that parent rolls back");
    $lt->rollback_level;
};

subtest root_marks => sub {
    my $lt   = lookup(retain => 1);
    my @rows = map { $lt->store(users => {id => $_}) } 1 .. 3;
    my $p    = $lt->store(pairs => {a => 1, b => 2});

    $lt->begin_root;
    $lt->clear(users => {id => 1});
    $lt->clear('pairs');
    ok($lt->stack->[0]->{users}->{1}, "A clear in the root level leaves the outside level alone at once");
    $lt->commit_level;
    is($lt->lookup(users => {id => 1}),         undef, "A root commit clears the marked row from the outside level");
    is($lt->lookup(pairs => {a  => 1, b => 2}), undef, "and the marked table");
    ok($lt->is_canon(users => $rows[1]), "but nothing else");

    $lt->begin_root;
    $lt->clear(users => {id => 2});
    $lt->clear;
    $lt->rollback_level;
    ok($lt->is_canon(users => $rows[1]), "A root rollback leaves the outside level as it was");
    ok($lt->is_canon(users => $rows[2]), "even after clearing everything");

    $lt->begin_root;
    $lt->clear(users => {id => 2});
    my $again = $lt->store(users => {id => 2});
    $lt->commit_level;
    ref_is($lt->lookup(users => {id => 2}), $again, "A root commit merges its entries after applying its marks");

    $lt->begin_root;
    $lt->push_level;
    $lt->clear(users => {id => 3});
    $lt->commit_level;
    ref_is($lt->stack->[0]->{users}->{3}, $rows[2], "A savepoint's clear carried into the root level does not touch the outside level yet");
    $lt->commit_level;
    is($lt->lookup(users => {id => 3}), undef, "but the root commit clears it there");

    $lt->store(users => {id => 3});
    $lt->begin_root;
    $lt->clear;
    $lt->commit_level;
    is($lt->stack, [{}], "Clearing everything in the root level empties the outside level on commit");
};

subtest canon_status => sub {
    my $lt  = lookup(retain => 1, debug => DBIx::QuickORM::Debug->new);
    my $one = ['main', 'one.pl', 1, 'DBIx::QuickORM::find'];
    my $two = ['main', 'two.pl', 2, 'DBIx::QuickORM::Handle::all'];

    my $old = $lt->ingest(users => {id => 1, name => 'a'});
    is($lt->canon_status(users => $old), undef, "Canon data has no status");

    {
        local $lt->debug->{caller} = $two;
        $lt->ingest(users => {id => 1, name => 'b'});
    }
    is($lt->canon_status(users => $old), {cause => 'replaced', by => $two}, "An ingest of changed data notes the old hash with the caller slot");
    is($lt->debug->{caller},             undef,                             "The slot clears with its scope");

    my $wide = $lt->lookup(users => {id => 1});
    $lt->ingest(users => {id => 1});
    is($lt->canon_status(users => $wide), {cause => 'replaced', by => ['main', __FILE__, __LINE__ - 1, 'DBIx::QuickORM::LookupTable::Identity::ingest']}, "So does an ingest of fewer fields, with the call itself when the slot is empty");

    my $held = $lt->lookup(users => {id => 1});
    { local $lt->debug->{caller} = $one; $lt->store(users => {id => 1, name => 'c'}) }
    is($lt->canon_status(users => $held), {cause => 'replaced', by => $one}, "A store over an entry notes it");

    my $kept = $lt->lookup(users => {id => 1});
    { local $lt->debug->{caller} = $one; $lt->forget(users => {id => 1}) }
    is($lt->canon_status(users => $kept), {cause => 'cache_cleared', by => $one}, "Clearing one key notes its entry");

    my $row = $lt->store(users => {id => 2});
    { local $lt->debug->{caller} = $two; $lt->clear('users') }
    is($lt->canon_status(users => $row), {cause => 'not_cached', last_clear => $two}, "Clearing a table walks no entries, and is given as the last clear");
    { local $lt->debug->{caller} = $one; $lt->clear }
    is($lt->canon_status(users => $row), {cause => 'not_cached', last_clear => $one}, "Clearing everything replaces the per-table records");
    is($lt->canon_status(users => {id => 3}), {cause => 'not_cached', last_clear => $one}, "Data never cached gives the same, which it cannot tell apart");
    is(lookup()->canon_status(users => {id => 3}), {cause => 'not_cached'}, "With no clear there is no last_clear");
    $lt->clear('users');
    is($lt->canon_status(users => $row), {cause => 'not_cached', last_clear => ['main', __FILE__, __LINE__ - 1, 'DBIx::QuickORM::LookupTable::Identity::clear']}, "A table clear is the last clear for its table, hiding the earlier clear of everything");

    my $cause = $lt->store(users => {id => 8});
    { local $lt->debug->{caller} = $two; $lt->forget(users => {id => 8}) }
    is($lt->canon_status(users => $cause), {cause => 'cache_cleared', by => $two}, "A keyed forget notes its entry as cleared");

    my $gone = $lt->store(users => {id => 4});
    { local $lt->debug->{caller} = $two; $lt->gone(users => {id => 4}) }
    is($lt->canon_status(users => $gone), {cause => 'deleted', by => $two}, "A row found gone is deleted, naming the call that marked it");

    my $new = {id => 5};
    DBIx::QuickORM::RowState->mark_vivified($new);
    is($lt->canon_status(users => $new), {cause => 'not_in_db'}, "A vivified hash is not in the database");

    my $before = $lt->store(users => {id => 6});
    $lt->begin_root;
    $lt->row_states->push_level;
    is($lt->canon_status(users => $before), {cause => 'txn'}, "Inside a transaction, the outside entry is not canon");
    my $marked = $lt->store(users => {id => 7});
    { local $lt->debug->{caller} = $one; $lt->row_states->mark_deleted($marked) }
    $lt->rollback_level;
    $lt->row_states->rollback_level;
    is($lt->canon_status(users => $before),      undef,         "and is again after it");
    is(DBIx::QuickORM::RowState->state($marked), 'rolled_back', "A rollback unmarks a delete, and the hash its level stored is rolled_back");

    $lt->begin_root;
    my $root = $lt->store(users => {id => 9});
    $lt->push_level;
    { local $lt->debug->{caller} = $one; $lt->clear(users => {id => 9}) }
    is($lt->canon_status(users => $root), {cause => 'cache_cleared', by => $one}, "Clearing a key in a savepoint notes the enclosing level's hash its mark hides");
    $lt->rollback_level;
    $lt->rollback_level;
};

subtest canon_status_without_debug => sub {
    my $lt  = lookup(retain => 1);
    my $one = ['main', 'one.pl', 1, 'DBIx::QuickORM::find'];

    my $finds = 0;
    my $mock  = mock 'DBIx::QuickORM::LookupTable::Identity' => (around => [_find => sub { my $orig = shift; $finds++; $orig->(@_) }]);

    my $old = $lt->store(users => {id => 1, name => 'a'});
    $lt->store(users => {id => 1, name => 'b'});
    is($lt->canon_status(users => $old), {cause => 'replaced'}, "A replaced hash says so without debug, worked out from the other hash holding its key, with no call");

    my $kept = $lt->lookup(users => {id => 1});
    $finds = 0;
    $lt->forget(users => {id => 1});
    is($finds,                            0,                       "Clearing a key looks for no hash to note");
    is($lt->canon_status(users => $kept), {cause => 'not_cached'}, "so it can only say no entry holds it");

    $finds = 0;
    $lt->store(users => {id => 2});
    is($finds, 0, "A store looks for no entry to note");

    my $row = $lt->store(users => {id => 3, name => 'x'});
    $finds = 0;
    my $new = $lt->update_entry(users => {id => 3}, $row, {id => 3, name => 'y'});
    is($finds,                           0,                     "Nor does an update's entry");
    is($lt->canon_status(users => $row), {cause => 'replaced'}, "and the old hash is replaced");
    $finds = 0;
    $lt->update_entry(users => {id => 3}, $new, {id => 30, name => 'y'});
    is($finds,                           0,                       "even through a key change");
    is($lt->lookup(users => {id => 30}), {id => 30, name => 'y'}, "A changed key re-keys the entry");
    is($lt->lookup(users => {id => 3}),  undef,                   "leaving the old key empty");
    is($lt->canon_status(users => $new), {cause => 'not_cached'}, "so the old hash has no entry holding its key");

    my $copy = {%{$lt->lookup(users => {id => 2})}};
    is($lt->canon_status(users => $copy), {cause => 'replaced'}, "A copy of the canon hash cannot be told from a replaced one without debug");

    $lt->clear('users');
    is($lt->canon_status(users => {id => 9}), {cause => 'not_cached'}, "A table clear records no last clear");

    my $traced  = lookup(retain => 1, debug => DBIx::QuickORM::Debug->new);
    my $deleted = $traced->store(users => {id => 1, name => 'a'});
    { local $traced->debug->{caller} = $one; $traced->store(users => {id => 1, name => 'b'}); $traced->row_states->mark_deleted($deleted) }
    is($traced->canon_status(users => $deleted), {cause => 'deleted', by => $one}, "A lookup table with debug notes who deleted a hash");
    is($lt->canon_status(users => $deleted),     {cause => 'deleted'},             "and one without leaves out the call another one noted");

    my $replaced = $traced->store(users => {id => 2, name => 'a'});
    { local $traced->debug->{caller} = $one; $traced->store(users => {id => 2, name => 'b'}) }
    is($lt->canon_status(users => $replaced), {cause => 'not_cached'}, "nor reads its notes, holding no entry of its own for the key");
};

subtest update_entry_bad_key => sub {
    my $lt  = lookup(retain => 1);
    my $old = $lt->store(users => {id => 1, name => 'a'});
    like(dies { $lt->update_entry(users => {id => 1}, $old, {id => undef, name => 'a'}) }, qr/primary key field 'id' of the table 'users' is missing or undefined/, "A write that leaves a key the row cache cannot hold croaks");
    is($lt->lookup(users => {id => 1}), undef, "after dropping the old key's entry, so it is not read again");

    my $row = $lt->store(users => {id => 2});
    local $@ = 'kept';
    $lt->update_entry(users => {id => 2}, $row, {id => 2, name => 'b'});
    is($@, 'kept', "A key that can be built leaves \$@ alone");
};

subtest update_entry => sub {
    my $lt = lookup(debug => DBIx::QuickORM::Debug->new);
    my $by = ['main', 'up.pl', 1, 'DBIx::QuickORM::Role::Row::update'];

    my $old = $lt->store(users => {id => 1, name => 'a'});
    my $new;
    { local $lt->debug->{caller} = $by; $new = $lt->update_entry(users => {id => 1}, $old, {id => 1, name => 'b'}) }
    ref_is($lt->lookup(users => {id => 1}), $new, "The new hash is the entry");
    is($lt->canon_status(users => $old), {cause => 'replaced', by => $by}, "and the old one is noted once as replaced, by the caller");

    my $other = $lt->store(users => {id => 2});
    { local $lt->debug->{caller} = $by; $lt->update_entry(users => {id => 1}, $new, {id => 2, name => 'b'}) }
    is($lt->canon_status(users => $other), {cause => 'replaced', by => $by}, "A key changed onto another entry notes that entry too");
    is($lt->lookup(users => {id => 1}),    undef,                            "and the old key is empty");

    my $rs = $lt->row_states;
    $lt->begin_root;
    $rs->push_level;
    my $ins = $lt->store(users => {id => 5});
    $rs->mark_inserted($ins);
    my $upd = $lt->update_entry(users => {id => 5}, $ins, {id => 5, name => 'x'});
    is($rs->state($upd), undef, "Updating from the canonical copy itself leaves carrying its insert mark to the caller");
    $rs->carry_inserted($ins, $upd);    # as the Connection does
    my $bare = $lt->update_entry(users => {id => 5}, {%$upd}, {id => 5, name => 'y'});
    $lt->push_level;
    $lt->update_entry(users => {id => 5}, $bare, {id => 5, name => 'z'});
    $lt->rollback_level;
    ref_is($lt->lookup(users => {id => 5}), $bare, "A savepoint rollback brings back the enclosing level's entry");
    $lt->rollback_level;
    $rs->rollback_level;
    is([map { $rs->state($_) } $ins, $upd, $bare], ['rolled_back', 'rolled_back', 'rolled_back'], "An update from another hash carries the canonical copy's insert mark to the new entry");

    my $outside = $lt->store(users => {id => 6});
    $lt->begin_root;
    my $in = $lt->update_entry(users => {id => 6}, $outside, {id => 6, name => 'z'});
    is($lt->stack->[0]->{users}->{6}, undef, "Inside a transaction the outside entry is dropped");
    $lt->commit_level;
    ref_is($lt->lookup(users => {id => 6}), $in, "and a root commit keeps the new entry");

    my $weak = lookup();
    my $kept = $weak->update_entry(users => {id => 7}, {id => 7}, {id => 7, name => 'w'});
    ref_is($weak->lookup(users => {id => 7}), $kept, "Outside a transaction without retain, the entry is held while something holds it");
    undef $kept;
    is($weak->lookup(users => {id => 7}), undef, "and weakly");
};

lookup_conformance('DBIx::QuickORM::LookupTable::Identity');

subtest freed_rows_leave_no_keys => sub {
    my $entries = sub { scalar keys %{$_[0]->stack->[0]->{users}} };
    my %store   = (
        store       => sub { my $lt = shift; $lt->store(users => {id => $_}) for @_ },
        ingest_many => sub {
            my $lt = shift;
            $lt->ingest_many(users => [map { {id => $_} } @_]);
        },
        transaction => sub { my $lt = shift; $lt->begin_root; $lt->store(users => {id => $_}) for @_; $lt->commit_level },
    );
    for my $how (sort keys %store) {
        my $lt   = lookup();
        my @held = map { $lt->store(users => {id => $_, name => 'held'}) } 1 .. 10;
        $store{$how}->($lt, map { $_ * 100 + 1 .. $_ * 100 + 100 } $_ * 10 .. $_ * 10 + 9) for 1 .. 5;
        ok($entries->($lt) <= 2000, "$how: the keys of 5000 freed rows do not pile up") or diag($entries->($lt));
        ref_is($lt->lookup(users => {id => $_->{id}}), $_, "$how: held row $_->{id} is still cached") for @held;
    }

    my $lt = lookup(retain => 1);
    $lt->store(users => {id => $_}) for 1 .. 3000;
    is($entries->($lt), 3000, "With retain, every row stays");
};

subtest unknown_outcome_blocks_stored => sub {
    my $lt = lookup();
    my $rs = $lt->row_states;
    $lt->begin_root;
    $rs->push_level;
    my $read = $lt->ingest(users => {id => 50});
    $lt->push_level;
    $rs->push_level;
    my $sp = $lt->ingest(users => {id => 51});
    $lt->clear_txn_levels;
    $rs->clear_levels;
    ok(DBIx::QuickORM::RowState->blocked($read), "A row the root read is blocked when a savepoint's outcome is unknown");
    ok(DBIx::QuickORM::RowState->blocked($sp),   "and so is a row the savepoint read");
};

done_testing;
