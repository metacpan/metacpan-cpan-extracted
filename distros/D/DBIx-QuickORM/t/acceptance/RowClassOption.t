# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs/;

{

    package My::OptRow;
    use parent 'DBIx::QuickORM::Row';
}

do_for_all_dbs {
    my ($db, $set) = @_;

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE items (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20))");
    $dbh->do("CREATE TABLE parts (id INTEGER NOT NULL PRIMARY KEY, item_id INTEGER NOT NULL, label VARCHAR(20), FOREIGN KEY (item_id) REFERENCES items(id))");

    my $orm = DBIx::QuickORM->new(dbh => $dbh);

    subtest absent => sub {
        isa_ok($orm->insert(items => {id => 1, name => 'a'}), ['DBIx::QuickORM::Row'], "No row_class: the ORM's row class");
        isa_ok($orm->find(items => 1),                        ['DBIx::QuickORM::Row'], "and for find");
    };

    subtest class => sub {
        my %rc = (row_class => 'My::OptRow');
        isa_ok($orm->insert(items => {id => 2, name => 'b'}, %rc), ['My::OptRow'], "insert builds the row with the class given");
        is([map { ref } @{$orm->insert_many(items => [{id => 3, name => 'c'}, {id => 4, name => 'd'}], %rc)}], ['My::OptRow', 'My::OptRow'], "insert_many too");
        isa_ok($orm->find(items => 2, %rc),                                                   ['My::OptRow'], "find");
        isa_ok($orm->refresh_row(items => {id => 2}, %rc),                                    ['My::OptRow'], "refresh_row");
        isa_ok($orm->update_row(items => {id => 2}, {name => 'bb'}, %rc, enforce_canon => 0), ['My::OptRow'], "update_row");
        isa_ok($orm->find_or_insert(items => {id => 5, name => 'e'}, %rc),                    ['My::OptRow'], "find_or_insert");
        isa_ok($orm->vivify(items => {id => 6, name => 'f'}, %rc),                            ['My::OptRow'], "vivify");
        isa_ok($orm->cas_update(items => {id => 2, name => 'bb'}, {name => 'b2'}, %rc),       ['My::OptRow'], "cas_update on a hashref builds the class given");
        is(ref($orm->cas_update(items => {id => 2, name => 'b2'}, {name => 'b3'})), 'HASH', "and without row_class returns the row data, as before");
        isa_ok($orm->insert_fk(items => {id => 2}, parts => {id => 1, label => 'x'}, %rc), ['My::OptRow'], "insert_fk");
        is([map { ref } @{$orm->insert_many_fk(items => {id => 2}, parts => {id => 2, label => 'y'}, {id => 3, label => 'z'}, %rc)}], ['My::OptRow', 'My::OptRow'], "insert_many_fk");
    };

    subtest undef => sub {
        my $got = $orm->find(items => 1, row_class => undef);
        is(ref($got),                                                 'HASH', "row_class => undef gives the row data");
        is($got->{name},                                              'a',    "the row's data");
        is(ref($orm->vivify(items => {id => 7}, row_class => undef)), 'HASH', "vivify too");
    };

    subtest data_wins => sub {
        is(ref($orm->find(items => 1, row_class => 'My::OptRow',            data => 1)), 'HASH', "With data => 1 too, data wins");
        is(ref($orm->find(items => 1, row_class => 'My::Missing::RowClass', data => 1)), 'HASH', "and the class it overrides is not loaded");
        is(ref($orm->find_or_insert(items => {id => 1}, row_class => 'My::Missing::RowClass', data => 1)), 'HASH', "find_or_insert too");
    };

    subtest given_row => sub {
        my $row = $orm->find(items => 1);
        ref_is($orm->refresh_row(items => $row, row_class => undef), $row, "A given row object still takes the new data");
    };

    subtest handles => sub {
        my $h = $orm->handle('items')->row_class('My::OptRow');
        isa_ok($h->find(1), ['My::OptRow'], "A handle passes its row_class");
        is(ref($h->find(1, row_class => undef)), 'HASH', "a call's own row_class replaces the handle's");
        isa_ok($h->update_row({id => 1}, {name => 'aa'}, enforce_canon => 0), ['My::OptRow'], "update_row through the handle");
        is(ref($h->find_or_insert({id => 1, name => 'aa'}, row_class => undef)), 'HASH', "find_or_insert through the handle with its own row_class");
    };

    subtest bad => sub {
        like(dies { $orm->find(items => 1, row_class => []) },                      qr/'row_class' must be a class name or undef/, "A reference croaks");
        like(dies { $orm->find(items => 1, row_class => 'My::Missing::RowClass') }, qr/The row class 'My::Missing::RowClass'/,     "A class that cannot be loaded croaks");
        like(dies { $orm->vivify(items => {}, bogus => 1) }, qr/Unknown argument\(s\) to vivify\(\): bogus\. It takes: row_class at/, "vivify croaks on other options");

        like(dies { $orm->insert(items => {id => 90}, 'row_class') }, qr/^Odd number of options to insert\(\)/, "A dangling option croaks");
        is($orm->find(items => 90, row_class => undef), undef, "before anything is written");
        like(dies { $orm->find_or_insert(items => {id => 90}, 'row_class') },                    qr/^Odd number of options to find_or_insert\(\)/, "find_or_insert too");
        like(dies { $orm->vivify(items => {}, 'row_class') },                                    qr/^Odd number of options to vivify\(\)/,         "and vivify");
        like(dies { $orm->cas_update(items => {id => 1, name => 'aa'}, {name => 'zz'}, 'cas') }, qr/^Odd number of options to cas_update\(\)/,     "cas_update too");
        like(dies { $orm->find(items => 1)->cas_update({name => 'zz'}, 'cas') },                 qr/^Odd number of options to cas_update\(\)/,     "and a row's cas_update");

        my $row = $orm->find(items => 1);
        like(dies { $row->update({name => 'zz'}, row_class => undef) }, qr/^update\(\) always returns the row itself, so it takes no row_class/, "A row's update croaks on row_class");
        is($orm->find(items => 1, row_class => undef)->{name}, 'aa', "before writing");
    };
};

done_testing;
