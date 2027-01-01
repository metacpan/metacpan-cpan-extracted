# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/Upsert.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Value qw/sql/;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    # UPSERTING A ROW
    # no user has this email yet, so the row is inserted
    my $ann = $orm->upsert(users => {email => 'ann@example.com', name => 'Ann'}, by => ['email']);

    # the email is taken now, so the stored row gets the new name
    $ann = $orm->upsert(users => {email => 'ann@example.com', name => 'Ann B'}, by => ['email']);

    # the same, on a table handle
    $ann = $orm->handle('users')->upsert({email => 'ann@example.com', name => 'Ann C'}, by => ['email']);

    is($ann->field('name'),          'Ann C', "the stored row has the last name");
    is($orm->handle('users')->count, 1,       "one row");

    # CHOOSING WHAT CHANGES
    {
        use DBIx::QuickORM::Value qw/sql/;

        my $id = $orm->insert(posts => {user_id => $ann->field('id'), title => 'Hello'})->field('id');

        my %post = (id => $id, user_id => $ann->field('id'), title => 'Hi', status => 'published');

        # change only the title
        $orm->upsert(posts => \%post, update => ['title']);

        # set fields to the values given here, such as one that reads the stored value
        $orm->upsert(posts => \%post, update => {views => sql('posts.views + 1')});

        # change nothing: insert the row, or leave the stored row as it is
        $orm->upsert(posts => \%post, update => []);

        my $stored = $orm->find(posts => $id);
        is([map { $stored->field($_) } qw/title status views/], ['Hi', 'draft', 1], "the title changed, the status did not, and the views went up once");
    }

    # FIND OR INSERT
    {
        # the stored row keeps the name Ann C
        my $found = $orm->find_or_insert(users => {email => 'ann@example.com', name => 'Someone'}, by => ['email']);

        # the same result
        my $kept = $orm->upsert(users => {email => 'ann@example.com', name => 'Someone'}, by => ['email'], update => []);

        is([$found->field('name'), $kept->field('name')], ['Ann C', 'Ann C'], "both leave the stored row as it is");
    }

    # ROWS NOT IN THE DATABASE YET
    {
        my $bo = $orm->vivify(users => {email => 'bo@example.com', name => 'Bo'});
        $bo->upsert(by => ['email']);    # the row's values win

        my $again = $orm->vivify(users => {email => 'bo@example.com', name => 'Robert'});
        $again->find_or_insert(by => ['email']);    # the stored row wins: the name is Bo

        is($again->field('name'), 'Bo', "find_or_insert() takes the stored values");
        ok($again->is_in_db, "and the row is in the database");
    }

    # UPSERTING MANY ROWS
    {
        my $rows = $orm->upsert_many(
            users => [
                {email => 'bo@example.com', name => 'Bo B'},
                {email => 'cy@example.com', name => 'Cy'},
            ],
            by => ['email'],
        );    # an arrayref, in input order

        # the number of rows given, instead of the rows
        my $count = $orm->upsert_many(users => [{email => 'di@example.com', name => 'Di'}], by => ['email'], count => 1);

        is([map { $_->field('name') } @$rows], ['Bo B', 'Cy'], "the rows, in input order");
        is($count,                             1,              "the count");
    }

    # CONCURRENT UPSERTS
    {
        my $fay = $orm->txn(
            isolation => 'repeatable read',
            retry     => 3,
            sub { $orm->upsert(users => {email => 'fay@example.com', name => 'Fay'}, by => ['email']) },
        );

        is($fay->field('name'), 'Fay', "an upsert at a stricter level, with a retry");
    }

    # WHEN THE STORED ROW DISAPPEARS
    {
        my $row = $orm->upsert(
            users  => {email => 'ann@example.com', name => 'Ann'},
            by     => ['email'],
            update => [],
            retry  => 2,
        );

        is($row->field('name'), 'Ann C', "the stored row is returned unchanged");
    }

    # READING THE ROW BACK
    {
        my $row = $orm->upsert(users => {email => 'eve@example.com', name => 'Eve'}, by => ['email'], read_back => 'txn');

        is($row->field('name'), 'Eve', "read back with a SELECT");
    }
};

done_testing;
