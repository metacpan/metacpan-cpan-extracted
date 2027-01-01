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

    # SETTING THE MODE
    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        read_back   => {
            '-default' => 'full',
            posts      => 'txn',    # an AFTER trigger changes posts as they are written
        },
    );

    my $ann = $orm->insert(users => {name => 'Ann'});                         # the default mode
    my $bo  = $orm->insert(users => {name => 'Bo'}, read_back => 'off');      # {id => $new_id, name => 'Bo'}
    my $di  = $orm->insert(users => {name => 'Di'}, read_back => 'txn');      # the row as stored, read with a SELECT
    my $two = $orm->insert_many(users => [{name => 'Ed'}, {name => 'Fy'}]);

    $ann->update({name => 'Ann B'}, read_back => 'txn');

    my $users = $orm->handle('users')->read_back('off');                      # every write from this handle
    my $gus   = $users->insert({name => 'Gus'});

    ok($ann->row_data->{created}, "The default mode reads the row back");
    is($ann->field('name'), 'Ann B',                                "An update takes a mode too");
    is($bo->row_data,       {id => $bo->field('id'), name => 'Bo'}, "'off' holds the key and the values written");
    ok($di->row_data->{created}, "'txn' reads the row as stored");
    is([map { $_->field('name') } @$two],             ['Ed', 'Fy'],                             "insert_many() returns rows with generated keys");
    is($gus->row_data,                                {id => $gus->field('id'), name => 'Gus'}, "A handle's mode applies to its writes");
    is($orm->db_map->table_ref('posts')->{read_back}, 'txn',                                    "A table's mode goes into its map record");

    # WRITES THAT NEED RETURNING
    my @people = ({name => 'Hal'}, {name => 'Ivy'});
    my @ids;
    if ($orm->supports_returning(insert => 'users')) {
        my $new = $orm->insert_many(users => \@people, read_back => 'full');
        push @ids => map { $_->field('id') } @$new;
    }
    else {
        push @ids => map { $orm->insert(users => $_)->field('id') } @people;
    }
    is(scalar(@ids), 2, "Each person's key is read");

    # TABLES WITH AFTER TRIGGERS
    my $trig = DBIx::QuickORM->new(credentials => \%credentials, read_back => {posts => 'txn'});
    is($trig->db_map->table_ref('posts')->{read_back}, 'txn', "One table uses 'txn'");
};

done_testing;
