# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/Optimizations.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $connect = sub { $db->connect };
    my $orm     = DBIx::QuickORM->new(connect => $connect);
    my $dbh     = $orm->connection->dbh;

    my $id  = $orm->insert(users => {name => 'Ann', prefs => {theme => 'dark'}, created => '2024-02-03 04:05:06'})->field('id');
    my $bob = $orm->insert(users => {name => 'Bob', prefs => {theme => 'light'}})->field('id');
    $orm->insert(posts => {user_id => $id, title => 'Hello', views => 3});
    my @ids = ($id, $bob);

    # Counts the queries that the ORM sends while $code runs.
    my $queries = sub {
        my ($code) = @_;
        my $count = 0;
        my $watch = on_execute { $count++ };
        $code->();
        return $count;
    };

    subtest reading_many_rows => sub {
        # READING MANY ROWS
        my @rows  = $orm->handle('posts')->all;                                # row objects, canonical, in the row cache
        my @fresh = $orm->handle('posts')->no_cache->all;                      # row objects, not in the row cache
        my @data  = $orm->handle('posts')->data_only->all;                     # copies of the row cache's hashes
        my @canon = $orm->handle('posts')->data_only(canonical => 1)->all;    # the row cache's own hashes, read-only
        my @bare  = $orm->handle('posts')->bare->all;                          # hashrefs that are never put in the row cache

        my $views = $bare[0]->{views};

        ok($rows[0]->is_canon,   "default rows are canonical");
        ok(!$fresh[0]->is_canon, "no_cache rows are not");
        is(ref($data[0]), 'HASH', "data_only gives hashrefs");
        ok(!$orm->is_canon(posts => $data[0]), "that are copies of the row cache's hashes");
        ok($orm->is_canon(posts => $canon[0]), "data_only(canonical => 1) gives the row cache's own hashes");
        is(ref($bare[0]), 'HASH', "bare gives hashrefs");
        ok(!$orm->is_canon(posts => $bare[0]), "the row cache never sees");
        is($views, 3, "with the row's values");
    };

    subtest bare_writes => sub {
        my $post_id = $orm->handle('posts')->first->field('id');
        my ($post)  = $orm->handle('posts')->where({id => $post_id})->bare->all;
        my $saved   = $orm->cas_update(posts => $post, {views => $post->{views} + 1});

        is($saved->{views}, 4, "cas_update writes a bare hashref back");
    };

    subtest reading_fields => sub {
        # READING FIELDS
        my $user  = $orm->find(users => $id);
        my $prefs = $user->field('prefs');                        # a Perl hash, decoded on every read
        my $json  = $user->raw_field('prefs');                    # the stored text
        my $year  = substr($user->raw_field('created'), 0, 4);    # no DateTime built

        is($prefs, {theme => 'dark'}, "field inflates JSON");
        $prefs->{theme} = 'light';
        is($user->field('prefs'), {theme => 'dark'}, "a copy: changing it does not change the row");
        like($json, qr/"theme"\s*:\s*"dark"/, "raw_field gives the stored text");
        is($year, '2024', "and the stored date text");
    };

    subtest leaving_fields_out => sub {
        # LEAVING FIELDS OUT
        my $lean = DBIx::QuickORM->new(
            connect   => $connect,
            auto_omit => {types => ['JSON']},    # leave JSON fields out of default selects
        );

        my @names = map { $_->field('name') } $lean->handle('users')->all;    # prefs never fetched

        # asked for up front: no extra query per row
        my @prefs = map { $_->field('prefs') } $lean->handle('users')->fields([qw/name prefs/])->all;

        is([sort @names], ['Ann', 'Bob'], "the names");
        ok(!exists(($lean->handle('users')->all)[0]->row_data->{prefs}), "auto_omit leaves JSON out of default selects");
        is([sort map { $_->{theme} } @prefs], ['dark', 'light'], "fields asks for it up front");
    };

    subtest finding_rows => sub {
        # FINDING ROWS
        my $user = $orm->find(users => $id);    # no query when the row is in the row cache

        # many rows, in as few queries as possible
        my $users = $orm->handle('users')->find_many(\@ids);
        my $name  = $users->[0]->field('name');    # the row for $ids[0]

        my $newest = $orm->handle('users')->order_by({-desc => 'id'})->one;    # LIMIT 1

        is($name,                                               'Ann',                        "the entries of find_many are in the order of the keys");
        is([map { $_->field('name') } @$users],                 ['Ann', 'Bob'],               "with one for each key");
        is($orm->handle('users')->find_many([$id, 99999])->[1], undef,                        "an entry is undef if no row has the key");
        is($newest->field('id'),                                (sort { $b <=> $a } @ids)[0], "one returns the newest user");
        like(dies { $orm->handle('users')->find_many([$id, undef]) }, qr/missing or undefined/, "find_many croaks if a key is undef");

        is($queries->(sub { $orm->find(users => $id) }),                       0, "find sends no query for a cached row");
        is($queries->(sub { $orm->handle('users')->where({id => $id})->one }), 1, "a handle with where() sends one");

        undef $_ for $user, $users, $newest;
        is($queries->(sub { $orm->handle('users')->find_many(\@ids) }), 1, "find_many sends one query for all the rows");
    };

    subtest aggregates => sub {
        # FOLLOWING KEYS AND JOINS
        # the author of each post, with one query for all of them
        my @posts   = $orm->handle('posts')->order_by({-desc => 'id'})->limit(50)->all;
        my $authors = $orm->handle('users')->find_many([map { $_->field('user_id') } @posts]);
        my $name    = $authors->[0]->field('name');    # the author of $posts[0]

        # a join to display: hashrefs with the fields that you name
        my @list = $orm->handle('posts')->join('users')->fields({
            title  => 'posts.title',
            author => 'users.name',
        })->bare->all;

        # one row for each group
        my @per_user = $orm->handle('posts')->group_by('user_id')->fields({
            user_id => 'user_id',
            n       => [count => '*'],
        })->bare->all;

        is($name,      'Ann',                                 "find_many gives the author of the post");
        is(\@list,     [{title => 'Hello', author => 'Ann'}], "fields and bare on a join give hashrefs with the fields named");
        is(\@per_user, [{user_id => $id, n => 1}],            "bare on a grouped handle gives hashrefs");
    };

    subtest writing => sub {
        my $post_id = $orm->handle('posts')->first->field('id');
        my $user    = $orm->find(users => $id);

        # WRITING
        # one statement, nothing read back
        $orm->insert_many(posts => [map { {user_id => $id, title => "Post $_"} } 1 .. 100]);

        # one UPDATE changes every matching row
        my $changed = $orm->handle('posts')->where({user_id => $id})->update({views => 0});

        # one statement for a row whose key you know
        $orm->handle('posts')->where({id => $post_id})->update({views => 1});

        # nothing read back after the update
        $user->update({name => 'Ann B'}, read_back => 'off');

        # many upserts at once, by a unique key
        $orm->upsert_many(
            users => [
                {email => 'cy@example.com', name => 'Cy'},
                {email => 'di@example.com', name => 'Di'},
            ],
            by => ['email'],
        );

        # one transaction around the loop
        $orm->txn(sub { $orm->insert(posts => {user_id => $id, title => "Draft $_"}) for 1 .. 10 });

        is($changed,                                                                       101,        "the handle's update changed every post of the user");
        is($dbh->selectrow_array("SELECT count(*) FROM posts WHERE title LIKE 'Draft %'"), 10,         "the transaction's inserts are in");
        is($dbh->selectcol_arrayref("SELECT id FROM posts WHERE views <> 0"),              [$post_id], "every post was updated, and then only the one with the key");
        is($dbh->selectrow_array("SELECT count(*) FROM users WHERE name IN ('Cy', 'Di')"), 2,          "the upserted rows are in");
        is($dbh->selectrow_array("SELECT name FROM users WHERE id = $id"),                 'Ann B',    "and so is the update");

        $dbh->do("UPDATE users SET name = 'Ann' WHERE id = $id");    # the name that the subtests below expect
    };

    subtest debug => sub {
        # DEBUG
        my $traced = DBIx::QuickORM->new(connect => $connect, debug => 1);    # records which call made a row stale

        my $first = $traced->find(users => $id);
        $traced->handle('users')->fields(['name'])->where({id => $id})->all;
        is($first->canon_status->{by}->[3], 'DBIx::QuickORM::Handle::all', "with debug, canon_status names the call");
    };

    subtest lookup_tables => sub {
        # LOOKUP TABLES
        my $scoped = DBIx::QuickORM->new(connect => $connect, lookup => 'Scoped');    # no row cache

        is($scoped->find(users => $id)->field('name'), 'Ann', "a Scoped ORM finds rows");
    };

    subtest startup => sub {
        # STARTUP
        my $quick = DBIx::QuickORM->new(connect => $connect, autotype => undef);    # no types loaded, nothing inflated

        # a later new() in the same process reuses the first scan
        my $again = DBIx::QuickORM->new(connect => $connect);

        # after changing tables in a running process
        my $fresh = DBIx::QuickORM->new(connect => $connect, rescan => 1);

        # a new connection for an ORM that you have, with nothing built again
        $orm->reconnect;

        like($quick->find(users => $id)->field('prefs'), qr/"theme"/, "with autotype off a JSON field comes back as stored");
        is($again->find(users => $id)->field('name'), 'Ann', "a reused scan works");
        is($fresh->find(users => $id)->field('name'), 'Ann', "and so does a rescan");
        is($orm->find(users => $id)->field('name'),   'Ann', "and so does a new connection");
    };
};

# IF SOMETHING FEELS SLOW, with a database of its own, since the examples change the rows.
do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $connect = sub { $db->connect };
    my $orm     = DBIx::QuickORM->new(connect => $connect);
    my $dbh     = $db->connect;

    my $id  = $orm->insert(users => {name => 'Ann', prefs => {theme => 'dark'}, created => '2024-02-03 04:05:06'})->field('id');
    my $bob = $orm->insert(users => {name => 'Bob'})->field('id');
    $orm->insert(posts => {user_id => $id, title => 'Hello', views => 3});

    my $post_id = $orm->handle('posts')->first->field('id');
    my @posts   = $orm->handle('posts')->all;
    my @people  = ({email => 'eve@example.com', name => 'Eve'}, {email => 'fay@example.com', name => 'Fay'});
    my @drafts  = map { {user_id => $bob, title => "Draft $_"} } 1 .. 3;

    my $authors = $orm->handle('users')->find_many([map { $_->field('user_id') } @posts]);

    is([map { $_->field('name') } @$authors], ['Ann'], "find_many gives the author of each post");

    $orm->insert_many(users => [{name => 'Cy'}, {name => 'Di'}]);

    $orm->handle('posts')->where({user_id => $id})->update({views => 0});

    is($dbh->selectrow_array("SELECT views FROM posts WHERE id = $post_id"), 0, "the handle's update changed the user's posts");

    $orm->upsert_many(users => \@people, by => ['email']);

    $orm->txn(sub { $orm->insert(posts => $_) for @drafts });

    {
        my @rows = $orm->handle('posts')->bare->all;

        is([map { ref } @rows], [('HASH') x 4], "bare gives hashrefs, the drafts included");
    }

    {
        my @list = $orm->handle('posts')->join('users')->fields({title => 'posts.title', author => 'users.name'})->bare->all;

        is([sort map { "$_->{title} by $_->{author}" } @list], ['Draft 1 by Bob', 'Draft 2 by Bob', 'Draft 3 by Bob', 'Hello by Ann'], "the join gives the fields named");
    }

    $orm->handle('posts')->where({id => $post_id})->update({views => 1});

    {
        my $newest = $orm->handle('posts')->order_by({-desc => 'id'})->one;

        is($newest->field('title'), 'Draft 3', "one gives the newest post");
    }

    my $user = $orm->find(users => $id);

    $user->update({name => 'Ann B'}, read_back => 'off');

    is($dbh->selectrow_array("SELECT views FROM posts WHERE id = $post_id"), 1,       "the update through a handle needs no row");
    is($dbh->selectrow_array("SELECT name FROM users WHERE id = $id"),       'Ann B', "and the update without a read-back is stored");

    my $created = $user->raw_field('created');

    like($created, qr/^2024-02-03 04:05:06/, "raw_field gives the stored text");

    {
        my $lean = DBIx::QuickORM->new(connect => $connect, auto_omit => {types => ['JSON']});

        ok(!exists(($lean->handle('users')->all)[0]->row_data->{prefs}), "auto_omit leaves JSON out");
    }

    $orm->reconnect;

    {
        my $quick = DBIx::QuickORM->new(connect => $connect, autotype => undef);

        like($quick->find(users => $id)->field('prefs'), qr/"theme"/, "with autotype off a JSON field comes back as stored");
    }

    # The shell command of the last tip:
    #     cpanm Class::XSAccessor

    is($orm->find(users => $id)->field('name'), 'Ann B', "the ORM works after reconnect");
};

done_testing;
