# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/RowData.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    # FIELDS IN ROW DATA
    my $id = $orm->insert(users => {name => 'Ann'})->field('id');    # no email

    my $all  = $orm->handle('users')->data_only->where({id => $id})->only;
    my $some = $orm->handle('users')->data_only->fields(['id', 'name'])->where({id => $id})->only;

    # $all:  {id => 1, uuid => undef, name => 'Ann', email => undef, prefs => undef, created => '...'}
    # $some: {id => 1, name => 'Ann'}

    is([sort keys %$all], [qw/created email id name prefs uuid/], "every field");
    ok(exists($all->{email}) && !defined($all->{email}), "a NULL field has its key, undef");
    is($some, {id => $id, name => 'Ann'}, "a field not fetched has no key");
    ok(!ref($all->{created}), "values are as the database sent them");

    # ROW DATA IN A ROW OBJECT
    {
        my $user = $orm->find(users => $id);
        my $data = $user->row_data;

        my $same = $orm->find(users => $id, data => 1, canonical => 1) == $data;    # true: the same hash
        my $copy = $orm->find(users => $id, data => 1);                              # a copy
        $copy->{name} = 'Changed';                                                   # does not change $data

        $user->update({name => 'Ann B'});
        my $new = $user->row_data;    # a new hash. The name in $data is still 'Ann'

        ok($same, "the row holds the cached copy");
        ok($copy != $data, "data => 1 alone gives a copy");
        ok($new != $data, "a write gives the row a new hash");
        is([$data->{name}, $new->{name}], ['Ann', 'Ann B'], "and leaves the old one as it was");
    }

    # DELETED AND ROLLED-BACK ROW DATA
    {
        my $other_id = $orm->insert(users => {name => 'Other'})->field('id');
        my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

        my $row  = $orm->insert(users => {name => 'Gone'});
        my $data = $row->row_data;

        $orm->delete_row(users => $data);
        my $gone = $row->was_deleted;    # 1, because $row holds the same hash
        my @keys = sort keys %$data;     # only the fields

        my $scoped = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Scoped');
        my $txn    = $scoped->txn;
        my $read   = $scoped->find(users => $other_id, data => 1);
        $txn->rollback;

        # croaks, because $read is from the transaction that rolled back
        my $ok = eval { $scoped->update_row(users => $read, {name => 'X'}); 1 };

        is($gone, 1, "a row object shares the state of its row data");
        is(\@keys, [qw/created email id name prefs uuid/], "the hash holds only fields");
        ok(!$ok, "a hash read in a rolled back transaction cannot write");
        like($@, qr/read or written in a transaction that rolled back/, "and the error says why");
    }

    # ROW DATA IN PLACE OF ROWS
    {
        my $data = $orm->find(users => $id, data => 1, canonical => 1);    # not a copy, so that update_row() accepts it

        my $ok    = $orm->is_canon(users => $data);
        my @posts = $orm->follow_fk(users => $data, 'posts')->all;
        my $post  = $orm->insert_fk(users => $data, posts => {title => 'Hi'});
        my $row   = $orm->update_row(users => $data, {name => 'Ann C'});    # a row, with new data

        $orm->delete_row(posts => $post->row_data);

        ok($ok, "row data is canonical");
        is(scalar(@posts), 0, "follow_fk from row data");
        is($post->field('user_id'), $id, "insert_fk from row data");
        isa_ok($row, ['DBIx::QuickORM::Row'], "update_row from row data returns a row");
        is($row->field('name'), 'Ann C', "with the new data");
        is($orm->handle('posts')->count, 0, "delete_row from row data");

        my $copy = $orm->find(users => $id, data => 1);
        like(dies { $orm->update_row(users => $copy, {name => 'Copy'}) }, qr/no longer canonical/, "update_row croaks for a copy");
        ok($orm->update_row(users => $copy, {name => 'Copy'}, enforce_canon => 0), "and accepts it with enforce_canon => 0");
        for my $lookup (qw/Scoped Unchecked/) {
            my $other = DBIx::QuickORM->new(connect => sub { $db->connect }, lookup => $lookup);
            ok($other->update_row(users => $other->find(users => $id, data => 1), {name => $lookup}), "$lookup accepts a copy");
        }
    }
};

done_testing;
