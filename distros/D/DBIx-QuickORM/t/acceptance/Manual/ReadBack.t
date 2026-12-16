# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/ReadBack.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);
    $db->connect->do($SCHEMA);

    # SETTING THE LIST
    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        read_back   => {
            '-default' => [qw/returning batch load_txn/],
            posts      => ['load_txn'],                     # an AFTER trigger changes posts as they are written
        },
    );

    my $ann = $orm->insert(users => {name => 'Ann'});                              # the default list
    my $bo  = $orm->insert(users => {name => 'Bo'}, read_back => ['as_given']);    # {id => $new_id, name => 'Bo'}, with only the key read back
    my $di  = $orm->insert(users => {name => 'Di'}, read_back => ['load']);        # the row as stored, read with a second query
    my $ed  = $orm->insert(users => {name => 'Ed'}, read_back => ['load_txn']);    # the same, with the write and the read in one transaction
    my $fy  = $orm->insert(users => {name => 'Fy'}, read_back => ['key_only']);    # {id => $new_id}

    $ann->update({name => 'Ann B'}, read_back => ['load']);
    $orm->update_row(users => $bo, {name => 'Bo B'}, read_back => ['as_given']);

    ok($ann->row_data->{created}, "The default list reads the row with RETURNING");
    is($bo->row_data, {id => $bo->field('id'), name => 'Bo B'}, "'as_given' holds the key and the values written");
    ok($di->row_data->{created}, "'load' reads the row as stored");
    ok($ed->row_data->{created}, "'load_txn' reads the row as stored");
    is([keys %{$fy->row_data}],                        ['id'],   "'key_only' holds only the key");
    is($orm->connection->_table('posts')->{read_back}, ['load_txn'], "A table's list goes into its map record");
    is($ann->field('name'),                            'Ann B',  "An update takes a list too");
};

done_testing;
