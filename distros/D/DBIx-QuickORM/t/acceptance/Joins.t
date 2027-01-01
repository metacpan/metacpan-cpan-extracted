# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test;

# Records each ingest() call. On Identity, ingest_many() calls ingest() for each row when a subclass overrides ingest().
{

    package My::Recording::Lookup;
    use parent -norequire, 'DBIx::QuickORM::LookupTable::Identity';
    our @SEEN;
    sub ingest { my ($self, $table, $data) = @_; push @SEEN => "$table:$data->{id}"; $self->SUPER::ingest($table, $data) }
}
$INC{'My/Recording/Lookup.pm'} = __FILE__;

my %BLOB = (PostgreSQL => 'BYTEA', MySQL => 'VARBINARY(20)', MariaDB => 'VARBINARY(20)', SQLite => 'BLOB', DuckDB => 'BLOB');

do_for_all_dbs {
    my ($db, $set) = @_;

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE customers (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20), badge $BLOB{$set->{family}})");
    $dbh->do("CREATE TABLE employees (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20), manager_id INTEGER)");
    $dbh->do("CREATE TABLE orders (id INTEGER NOT NULL PRIMARY KEY, customer_id INTEGER NOT NULL, rep_id INTEGER, amount INTEGER, FOREIGN KEY (customer_id) REFERENCES customers(id), FOREIGN KEY (rep_id) REFERENCES employees(id))");
    $dbh->do("CREATE TABLE notes (order_id INTEGER, body VARCHAR(20), FOREIGN KEY (order_id) REFERENCES orders(id))");

    # Table-level FOREIGN KEY clauses: older MySQL ignores inline REFERENCES. The self-reference is a
    # virtual key, since not every backend declares one.
    my $orm = DBIx::QuickORM->new(dbh => $dbh, fks => {employees => {employees => [{manager_id => 'id'}]}});

    my $bytes = "\x00\xff\xe9 \x01";
    $orm->insert(customers => {id       => 1, name => 'ann', badge => $bytes});
    $orm->insert(customers => {id       => 2, name => 'bob', badge => "\x01"});
    $orm->insert(employees => {id       => $_->[0], name => $_->[1], manager_id => $_->[2]}) for [1, 'boss', undef], [2, 'rep', 1];
    $orm->insert(orders    => {id       => $_->[0], customer_id => $_->[1], rep_id => $_->[2], amount => $_->[3]}) for [1, 1, 2, 10], [2, 1, 2, 20], [3, 2, undef, 5];
    $orm->insert(notes     => {order_id => 1, body => 'hi'});
    $orm->clear_cache;

    my $orders = $orm->handle('orders');

    subtest inner_and_left => sub {
        my @rows = $orders->join('customers')->left_join('employees', as => 'rep')->order_by('orders.id')->all;
        is(scalar(@rows), 3, "One join row per database row");
        isa_ok($rows[0], ['DBIx::QuickORM::JoinRow'], "Rows are join rows");
        is([$rows[0]->aliases],                                 ['orders', 'customers', 'rep'], "Components in join order, the table name by default");
        is([map { $_->row('orders')->field('id') } @rows],      [1, 2, 3],                      "the base rows");
        is([map { $_->row('customers')->field('name') } @rows], [qw/ann ann bob/],              "the inner-joined rows");
        is($rows[0]->row('rep')->field('name'),                 'rep',                          "a left-joined row");
        is($rows[2]->row('rep'),                                undef,                          "and undef where the left join matched nothing");
        isa_ok($rows[0]->row('customers'), ['DBIx::QuickORM::Row'], "Components use their tables' row classes");

        is([map { $_->row('orders')->field('id') } $orders->inner_join('employees', as => 'rep')->order_by('orders.id')->all], [1, 2], "inner_join drops unmatched rows");
        is($orders->join('customers')->count,                                                                                  3,      "count counts the joined rows");
    };

    subtest chained => sub {
        my $h    = $orders->left_join('employees', as => 'rep')->left_join('employees', as => 'manager', from => 'rep', link => {manager_id => 'id'})->order_by('orders.id');
        my @rows = $h->all;
        is($rows[0]->row('manager')->field('name'), 'boss', "from joins from another component: a self-join through 'as'");
        is($rows[2]->row('manager'),                undef,  "a left join from an unmatched component matches nothing");

        my $reports = $orm->handle('employees')->join('employees', as => 'report', link => {id => 'manager_id'});
        is([map { $_->row('report')->field('name') } $reports->all], ['rep'], "A link gives the direction of a self-join");
        my @notes = $orders->left_join('notes')->order_by('orders.id')->all;
        is($notes[0]->row('notes')->row_data, {order_id => 1, body => 'hi'}, "A component without a primary key is built but not ingested");
        is($notes[1]->row('notes'),           undef,                         "and undef when unmatched");
    };

    subtest names => sub {
        my $h = $orders->join('customers')->where({'customers.name' => 'ann', 'orders.amount' => {'>' => 15}});
        is([map { $_->row('orders')->field('id') } $h->all],                                                                               [2],       "where names fields as component.field");
        is([map { $_->row('orders')->field('id') } $orders->join('customers')->order_by([{-desc => 'customers.name'}, 'orders.id'])->all], [3, 1, 2], "and so does order_by");

        my $subset = $orders->join('customers')->fields(['customers.name'])->where({'orders.id' => 1})->only;
        is($subset->data,                                                                                                                         {'customers.name' => 'ann', 'customers.id' => 1, 'orders.id' => 1}, "fields selects a subset, with each primary key");
        is([map { $_->row('orders')->field('id') } $orders->join('customers')->where({'customers.badge' => $bytes})->order_by('orders.id')->all], [1, 2],                                                             "A binary field binds as binary through a join");
        is($orders->join('customers')->where({'orders.id' => 1})->only->data->{'customers.badge'},                                                $bytes,                                                             "and is fetched as bytes");

        like(dies { $orders->join('customers')->fields(['name'])->all },       qr/^A join names fields as component\.field, and 'name' is not a field of a component/, "A plain name in fields croaks");
        like(dies { $orders->join('customers')->join('customers') },           qr/^The join already has a component named 'customers'/,                                "A taken name croaks");
        like(dies { $orm->handle('employees')->join('employees', as => 'x') }, qr/^There is more than one foreign key between 'employees' and 'employees'/,            "An ambiguous link croaks");
        like(dies { $orm->handle(\'SELECT 1')->join('customers') },            qr/^Joins start from a table handle/,                                                   "Joins start from tables");
    };

    subtest rows => sub {
        $orm->clear_cache;
        my @rows = $orders->join('customers')->order_by('orders.id')->all;
        ref_is($rows[0]->row('customers'), $rows[1]->row('customers'), "A component repeated across rows is one row object within a result");
        ok($orm->is_canon(customers => $rows[0]->row('customers')), "and canon");

        my $again = $orders->join('customers')->order_by('orders.id')->first;
        ref_is($again->row('customers')->row_data, $rows[0]->row('customers')->row_data, "Another query gives the same canon hash");

        # Order 3: DuckDB refuses updates to rows another table's foreign key references.
        $rows[2]->row('orders')->update({amount => 6});
        is($orm->handle('orders')->find(3)->field('amount'), 6, "Writes go through the component rows");
        ok(!$rows[0]->can('update'), "join rows have no write methods");

        my $raw = $orders->join('customers')->row_class(undef)->order_by('orders.id')->last;
        is(ref($raw),               'HASH', "row_class undef gives each row's raw data");
        is($raw->{'orders.amount'}, 6,      "keyed component.field");
        like(dies { $orders->join('customers')->row_class('DBIx::QuickORM::Row')->first }, qr/^A join handle's row_class can only be undef/, "Any other row_class croaks");

        my $joined = $orders->join('customers')->order_by('orders.id');
        is(ref($joined->one),                              ref($joined->first),                             "one gives the same kind of row as first on a join");
        is($joined->one->data,                             $joined->first->data,                            "holding the same data");
        is($joined->row_class(undef)->one,                 $joined->row_class(undef)->first,                "and with row_class undef, the same raw data");
        is($joined->where({'orders.id' => 1})->only->data, $joined->where({'orders.id' => 1})->first->data, "only matches first on a join as well");

        $orm->clear_cache;
        my @staff = $orm->handle('employees')->left_join('employees', as => 'mgr', link => {manager_id => 'id'})->order_by('employees.id')->all;
        ref_is($staff[1]->row('mgr'), $staff[0]->row('employees'), "A row in two components of a self-join is one row object");
        ok($orm->is_canon(employees => $staff[0]->row('employees')), "and canon");

        $orm->clear_cache;
        my $txn = $orm->txn;
        my @in  = $orders->join('customers')->order_by('orders.id')->all;
        ref_is($in[0]->row('customers'), $in[1]->row('customers'), "In a transaction, a customer on two join rows is one row object");
        ok($orm->is_canon(customers => $in[0]->row('customers')), "and canon");
        $txn->rollback;
        ok(!$orm->is_canon(customers => $in[0]->row('customers')), "and no longer canon once the transaction rolls back");

        my $rec = DBIx::QuickORM->new(dbh => $db->connect, lookup => '+My::Recording::Lookup', fks => {employees => {employees => [{manager_id => 'id'}]}});
        @My::Recording::Lookup::SEEN = ();
        $rec->handle('employees')->left_join('employees', as => 'mgr', link => {manager_id => 'id'})->order_by('employees.id')->all;
        is(\@My::Recording::Lookup::SEEN, ['employees:1', 'employees:1', 'employees:2'], "When a table is in two components, the handle's own rows are ingested last, and an unmatched left join is skipped");
        @My::Recording::Lookup::SEEN = ();
        $rec->handle('orders')->left_join('employees', as => 'rep')->left_join('employees', as => 'mgr', from => 'rep', link => {manager_id => 'id'})->order_by('orders.id')->all;
        is([grep { m/^employees/ } @My::Recording::Lookup::SEEN], [map { "employees:$_" } 1, 1, 2, 2], "Two joined components of the same table are ingested in the same way, the last one first");

        $orm->clear_cache;
        my $all = $orm->handle('employees')->left_join('employees', as => 'mgr', link => {manager_id => 'id'})->order_by('employees.id');
        for my $fields (['employees.manager_id', 'mgr.name'], ['employees.name', 'mgr.name', 'mgr.manager_id'], ['employees.name', 'mgr.name']) {
            $orm->clear_cache;
            my @own = map { $_->row('employees') } $all->fields($fields)->all;
            is([map { $orm->is_canon(employees => $_) ? 1 : 0 } @own], [1, 1], "Every row of the handle's own table is canonical with the fields @$fields");
        }

        like(dies { $orders->join('customers')->insert({id => 9}) },         qr/^insert\(\) needs a handle on a table, not a query or join/,         "A join cannot be written through");
        like(dies { $orders->join('customers')->find(1) },                   qr/^find\(\) needs a handle on a table/,                                "nor looked up by primary key");
        like(dies { $orders->join('customers')->find_or_insert({id => 9}) }, qr/^find_or_insert\(\) needs a handle on a table, not a query or join/, "nor found or inserted");
    };
};

done_testing;
