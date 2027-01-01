# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Handle.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;
use DBIx::QuickORM::Value qw/sql/;

my $polls = 0;
sub do_something_else { $polls++ }

sub names { [map { ref($_) eq 'HASH' ? $_->{name} : $_->field('name') } @_] }

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);

    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, read_back => 'full');

    # Alice (two posts with views, one without), Amy (no email, one post without views), Bob (no posts).
    my $id     = $orm->insert(users => {name => 'Alice', email => 'alice@example.com'})->field('id');
    my $amy_id = $orm->insert(users => {name => 'Amy'})->field('id');
    $orm->insert(users => {name => 'Bob', email => 'bob@example.com'});
    $orm->insert(posts => {user_id => $id, title => "Alice $_", views => $_}) for 60, 70;

    # SYNOPSIS
    {
        my $h = $orm->handle('users')->where({name => {-like => 'A%'}})->order_by('name')->limit(10);

        my $n   = $h->count;
        my @all = $h->all;

        while (my $user = $h->next) {
            my $name = $user->field('name');
        }

        my $user = $orm->handle('users')->find($id);
        $orm->handle('posts')->where({views => 0})->delete;

        is($n,                           2,                "count");
        is(names(@all),                  ['Alice', 'Amy'], "all");
        is($user->field('name'),         'Alice',          "find");
        is($orm->handle('posts')->count, 2,                "delete");
    }

    # Posts without views, for the examples below.
    $orm->insert(posts => {user_id => $id,     title => 'Alice 0', views => 0});
    $orm->insert(posts => {user_id => $amy_id, title => 'Amy 0',   views => 0});

    # Building a query
    {
        my $users  = $orm->handle('users');
        my $recent = $users->order_by({-desc => 'created'})->limit(5);    # $users is unchanged
        my $limit  = $recent->limit;                                      # 5

        is($limit,        5,     "a modifier without an argument returns the setting");
        is($users->limit, undef, "the original handle is unchanged");
    }

    # where
    {
        my $users = $orm->handle('users');
        my $posts = $orm->handle('posts');

        my $alice  = $users->where({name  => 'Alice'});                      # "name" = ?
        my $silent = $users->where({email => undef});                        # "email" IS NULL
        my $mailed = $users->where({email => {'!='  => undef}});             # "email" IS NOT NULL
        my $like   = $users->where({name  => {-like => 'A%'}});              # "name" LIKE ?
        my $range  = $posts->where({views => {'>='  => 10, '<' => 100}});    # both conditions
        my $listed = $users->where({id    => [1, 2, 3]});                    # "id" IN ( ?, ?, ? )
        my $others = $users->where({id    => {-not_in => [1, 2]}});          # "id" NOT IN ( ?, ? )
        my $either = $users->where([{name => 'Alice'}, {name => 'Bob'}]);    # "name" = ? OR "name" = ?

        # ( "id" = ? OR "email" IS NULL ) AND "name" = ?
        my $mixed = $users->where({
            name => 'Alice',
            -or  => [{id => 1}, {email => undef}],
        });

        use DBIx::QuickORM::Value qw/sql/;

        my $null  = $users->where('email IS NULL');                          # a string, used as written
        my $lower = $users->where(sql('lower(name) = ?', 'alice'));          # with a bind

        my @old = $users->where({created => {'<' => sql("now() - interval '30 days'")}})->all;

        is(names($alice->all),            ['Alice'],               "a hashref");
        is(names($silent->all),           ['Amy'],                 "undef is IS NULL");
        is([sort @{names($mailed->all)}], ['Alice', 'Bob'],        "IS NOT NULL");
        is([sort @{names($like->all)}],   ['Alice', 'Amy'],        "LIKE");
        is($range->count,                 2,                       "both operators apply");
        is([sort @{names($listed->all)}], ['Alice', 'Amy', 'Bob'], "a list of values is IN");
        is(names($others->all),           ['Bob'],                 "NOT IN");
        is([sort @{names($either->all)}], ['Alice', 'Bob'],        "an arrayref is OR");
        is(names($mixed->all),            ['Alice'],               "an OR beside another condition");
        is(names($null->all),             ['Amy'],                 "a string of SQL");
        is(names($lower->all),            ['Alice'],               "sql() with a bind");
        is(\@old,                         [],                      "sql() as a value");

        is($users->where({id => []})->count,              0, "an empty list matches no rows");
        is($users->where({id => {-not_in => []}})->count, 3, "and every row with -not_in");
    }

    # where: subqueries
    {
        my $users = $orm->handle('users');

        my $posters = $orm->handle('posts')->fields(['user_id'])->where({views => {'>' => 100}});

        my @popular = $users->where({id => $posters})->all;                 # "id" IN ( SELECT "user_id" FROM "posts" WHERE ... )
        my @quiet   = $users->where({id => {-not_in => $posters}})->all;    # NOT IN

        $orm->handle('posts')->where({user_id => $users->fields(['id'])->where({name => 'Spam'})})->delete;

        is(\@popular,                    [], "no post has over 100 views");
        is(scalar(@quiet),               3,  "so NOT IN gives every user");
        is($orm->handle('posts')->count, 4,  "no user is named Spam, so nothing was deleted");
    }

    # and, or
    {
        my $alice   = $orm->handle('users')->where({name => 'Alice'});
        my $emailed = $alice->and({email => {'!=' => undef}});              # both conditions
        my $either  = $alice->or({name => 'Bob'});                          # either condition

        # (name = 'Amy' OR name = 'Bob') AND email IS NOT NULL
        my $amy_or_bob = $orm->handle('users')->where(q{name = 'Amy' OR name = 'Bob'})->and({email => {'!=' => undef}});

        is(names($emailed->all),          ['Alice'],        "and");
        is([sort @{names($either->all)}], ['Alice', 'Bob'], "or");
        is(names($amy_or_bob->all),       ['Bob'],          "the string's OR stays grouped");
    }

    # order_by
    {
        use DBIx::QuickORM::Value qw/sql/;

        my @by_name = $orm->handle('users')->order_by('name')->all;
        my @newest  = $orm->handle('users')->order_by([{-desc => 'created'}, 'name'])->all;
        my @no_case = $orm->handle('users')->order_by(sql('LOWER(name)'))->all;

        is(names(@by_name), ['Alice', 'Amy', 'Bob'], "by name");
        is(scalar(@newest), 3,                       "by a list of orders");
        is(names(@no_case), ['Alice', 'Amy', 'Bob'], "by an expression");
    }

    # limit, offset
    {
        my @page_3 = $orm->handle('users')->order_by('name')->limit(20)->offset(40)->all;

        my $last = 0;
        while (my @part = $orm->handle('posts')->where({id => {'>' => $last}})->order_by('id')->limit(1000)->all) {
            # ... use the rows in @part
            $last = $part[-1]->field('id');
        }

        is($last,                                                                    $orm->handle('posts')->order_by({-desc => 'id'})->one->field('id'), 'the walk ends at the last key');
        is(\@page_3,                                                                 [],                                                                 "past the last row");
        is(names($orm->handle('users')->order_by('name')->limit(1)->offset(1)->all), ['Amy'],                                                            "limit and offset");
    }

    # fields
    {
        $orm->clear_cache;

        my @users = $orm->handle('users')->fields(['name'])->all;    # name, plus the primary key
        my $email = $users[0]->field('email');                       # a field not fetched loads on first read

        ok(!exists($users[1]->row_data->{email}), "only the fields asked for are fetched");
        ok(exists($users[0]->row_data->{email}),  "a missing field loads when read");
    }

    # fields: computed columns
    {
        use DBIx::QuickORM::Value qw/sql/;

        my @per_user = $orm->handle('posts')->group_by('user_id')->order_by('user_id')->fields({
            user_id => 'user_id',                      # with its type and foreign key
            posts   => [count => '*'],                 # COUNT(*)
            titles  => sql('COUNT(DISTINCT title)'),
            views   => [sum => 'views'],
            latest  => {                               # MAX(id), followed to that post
                agg => [max => 'id'],
                fk  => 'posts',
            },
        })->all;

        my $count  = $per_user[0]->field('posts');
        my $user   = $per_user[0]->follow_fk('users')->only;
        my $latest = $per_user[0]->follow_fk('posts')->only;

        is($count,                        3,         "a computed count");
        is($per_user[0]->field('views'),  130,       "a sum");
        is($per_user[0]->field('titles'), 3,         "an sql() column");
        is($user->field('name'),          'Alice',   "a grouped field follows its foreign key");
        is($latest->field('title'),       'Alice 0', "a column given a foreign key follows it");
    }

    # fields: adjusted facts
    {
        use DBIx::QuickORM::Value qw/sql/;

        my $stats = $orm->handle('users')->fields({
            users  => \'COUNT(*)',
            newest => {
                sql     => sql('CAST(MAX(created) AS date)'),
                like    => 'created',                           # inflates to a DateTime
                db_type => 'date',
            },
            first => {
                sql => sql('MIN(id)'),
                fk  => ['users', 'id'],
            },
            names => {
                sql  => sql('json_agg(name ORDER BY name)'),
                type => 'JSON',                                 # an arrayref
            },
        })->only;

        my $day   = $stats->field('newest')->datetime_ref->ymd;
        my $names = $stats->field('names');                       # ['Alice', 'Bob', ...]
        my $first = $stats->follow_fk('users')->only;             # the first user's row

        is($stats->field('users'), 3, "\\'SQL' is an sql() column");
        like($day, qr/^\d{4}-\d\d-\d\d$/, "like gives the field's type");
        is($names,                ['Alice', 'Amy', 'Bob'], "type gives the type chosen");
        is($first->field('name'), 'Alice',                 "fk follows to the row");
    }

    # group_by, having
    {
        use DBIx::QuickORM::Value qw/sql/;

        # one row per user with more than two posts, holding user_id
        my @busy = $orm->handle('posts')->group_by('user_id')->having(sql('COUNT(*) > 2'))->all;

        my @read = $orm->handle('posts')->group_by('user_id')->fields({
            user_id     => 'user_id',
            total_views => [sum => 'views'],
        })->having({total_views => {'>' => 100}})->all;

        is([map { $_->field('user_id') } @busy],                             [$id],        "having with an sql() marker");
        is([map { [$_->field('user_id'), $_->field('total_views')] } @read], [[$id, 130]], "having on a computed field");
    }

    # row_class
    {

        package My::User;
        use parent 'DBIx::QuickORM::Row';

        sub greeting { 'Hello, ' . $_[0]->field('name') }

        package main;

        my $user  = $orm->handle('users')->row_class('My::User')->find($id);
        my $hello = $user->greeting;

        my $data = $orm->handle('users')->row_class(undef)->find($id);    # a hashref

        isa_ok($user, ['My::User'], "rows of the class");
        is($hello,        'Hello, Alice', "with its methods");
        is(ref($data),    'HASH',         "undef gives row data");
        is($data->{name}, 'Alice',        "of the row");
    }

    # Row objects, hashrefs, and the row cache
    {
        my $users = $orm->handle('users');

        my $data  = $users->data_only;                                    # hashrefs, copied from the row cache
        my $apart = $users->no_cache;                                     # row objects that stay out of the row cache
        my $bare  = $users->bare;                                         # hashrefs that stay out of the row cache
        my $fresh = $users->ignore_cache;                                 # find() reads the database, even for a row in the row cache

        my %get = (data => $data, apart => $apart, bare => $bare, fresh => $fresh);
        my %row = map { $_ => ($get{$_}->order_by('id')->all)[0] } keys %get;

        is({map { $_ => (ref($row{$_}) eq 'HASH'           ? 1 : 0) } keys %row}, {data => 1, apart => 0, bare => 1, fresh => 0}, "which handles return hashrefs");
        is({map { $_ => ($orm->is_canon(users => $row{$_}) ? 1 : 0) } keys %row}, {data => 0, apart => 0, bare => 0, fresh => 1}, "which rows are canonical");
        for my $name (qw/data apart bare/) {
            like(dies { $orm->update_row(users => $row{$name}, {name => 'x'}) }, qr/no longer canonical/, "updating a row from $name croaks");
        }
    }

    # data_only
    {
        my @data = $orm->handle('users')->data_only->all;
        my $name = $data[0]->{name};
        $data[0]->{name} = 'Changed';    # changes nothing the ORM holds

        is(ref($data[0]), 'HASH', "rows are hashrefs");
        ok(length($name), "holding the row data");
        is($orm->handle('users')->data_only->find($data[0]->{id})->{name}, $name, "changing a copy changes nothing the ORM holds");
    }

    # data_only(canonical => 1)
    {
        my $canon = $orm->handle('users')->data_only(canonical => 1)->find($id);
        $orm->update_row(users => $canon, {email => 'alice@example.org'});

        is($orm->find(users => $id)->field('email'), 'alice@example.org', "the row cache's own hash, which the write accepts");
    }

    # no_cache, cache
    {
        my $fresh = $orm->handle('users')->no_cache;
        my @seen  = $fresh->all;                       # as fetched, not canonical
        my $user  = $fresh->where({id => $id})->one;    # the same for one row

        ok(!$seen[0]->is_canon, "no_cache rows are not canonical");
        ok(!$user->is_canon,    "nor is a single row");

        my $held = $orm->find(users => $id);
        $orm->handle('users')->where({id => $id})->no_cache->one;
        ok($held->is_canon, "and a row object you have stays canonical");
        $db->connect->do('UPDATE users SET email = ? WHERE id = ?', undef, 'elsewhere@example.org', $id);
        ok($fresh->find($id, cache => 0)->is_canon, "find still adds its row to the row cache");
        ok(!$held->is_canon,                        "so a row object you have can become stale");

        my @canon = $fresh->cache->all;                 # canonical rows

        ok($canon[0]->is_canon, "cache brings the row cache back");
    }

    # bare
    {
        my @bare = $orm->handle('users')->bare->all;
        $bare[0]->{name} = 'Changed';                  # changes nothing the ORM holds

        ok(!$orm->is_canon(users => $bare[0]), "the cache never saw it");
        is($orm->handle('users')->where({name => 'Changed'})->count, 0, "nothing changed");
    }

    # ignore_cache, read_cache
    {
        my $users = $orm->handle('users')->ignore_cache;
        my $user  = $users->find($id);                     # always queries the database

        my $cached = $users->read_cache->find($id);        # no query if the row is in the row cache

        is($user->field('name'), 'Alice', "ignore_cache() finds the row");
        ref_is($cached->row_data, $user->row_data, "and read_cache() finds the same canonical row");
    }

    # replica, no_replica
    {
        my $orm = DBIx::QuickORM->new(
            pool => [
                {dsn => $db->connect_string, user => $db->username, pass => $db->password},
                main => {primary => 1},
                map { ($_ => {replica => 1}) } qw/a reports audit/,
            ],
        );
        my $id    = $orm->handle('users')->where({name => 'Alice'})->one->field('id');
        my $total = $orm->handle('users')->count;

        my $users = $orm->handle('users');

        my @all  = $users->replica->all;                              # replica_assignment chooses the replica
        my $n    = $users->replica('reports')->count;                 # this replica, or croak
        my @some = $users->replica(rr => 'reports', 'audit')->all;    # round robin over these replicas

        my $user = $users->replica->no_replica->find($id);            # canonical

        is([scalar(@all), $n, scalar(@some)], [$total, $total, $total], "replica() reads every row");
        ok(!$orm->is_canon(users => $all[0]), "and the rows are not canonical");
        ok($orm->is_canon(users  => $user),   "no_replica() reads canonical rows");
    }

    # where_builders
    {
        my $h = $orm->handle('users')->where_builders(['DBIx::QuickORM::WhereBuilder::SQLAbstract'])->where({name => 'Bob'});

        is($h->where_builders, ['DBIx::QuickORM::WhereBuilder::SQLAbstract'], "the handle's own list");
        is(names($h->all),     ['Bob'],                                       "renders the where");
    }

    # arrays_as_in, arrays_as_or
    {
        my $ids = $orm->handle('users')->where({id => [1, 2, 3]});    # "id" IN ( ?, ?, ? )
        my $ors = $ids->arrays_as_or;                                 # ( "id" = ? OR "id" = ? OR "id" = ? )
        my $ins = $ors->arrays_as_in;                                 # IN again

        is($ids->count, 3, "IN");
        is($ors->count, 3, "OR matches the same rows");
        is($ins->count, 3, "and IN again");
    }

    # join
    {
        my @rows = $orm->handle('posts')->join('users', as => 'author')->where({
            'author.name' => 'Alice',
            'posts.views' => {'>' => 10},
        })->order_by('posts.id')->all;

        for my $row (@rows) {
            my $post   = $row->row('posts');
            my $author = $row->row('author');
            my $title  = $row->data->{'posts.title'};
        }

        is([map { [$_->row('posts')->field('title'), $_->row('author')->field('name'), $_->data->{'posts.title'}] } @rows], [['Alice 60', 'Alice', 'Alice 60'], ['Alice 70', 'Alice', 'Alice 70']], "the joined rows");

        my @users = $orm->handle('users')->left_join('posts')->order_by('users.name')->all;

        my @quiet = grep { !$_->row('posts') } @users;    # users without posts

        is([map { $_->row('users')->field('name') } @quiet], ['Bob'], "a left join keeps users without posts");

        $orm->insert(users => {name => 'Amy', email => 'amy@example.com'});

        my @same = $orm->handle('users')->inner_join(
            'users',
            as  => 'twin',
            via => {name => 'name'},
        )->where('users.id <> twin.id')->data_only->all;

        my $twin = $same[0]->{'twin.name'};               # row data, keyed component.field

        is(scalar(@same), 2,     "each Amy pairs with the other");
        is($twin,         'Amy', "keyed component.field");
    }

    # Reading: one, only
    {
        my $newest = $orm->handle('posts')->order_by({-desc => 'id'})->one;
        my $bob    = $orm->handle('users')->where({email => 'bob@example.com'})->only;

        is($newest->field('id'), $orm->handle('posts')->order_by({-desc => 'id'})->first->field('id'), "one");
        is($bob->field('name'),  'Bob',                                                                "only");
    }

    # first, last
    {
        my $h = $orm->handle('users')->order_by('name');

        my $first = $h->first;    # runs the query
        my $last  = $h->last;     # same rows, no second query

        is([$first->field('name'), $last->field('name')], ['Alice', 'Bob'], "first and last");
    }

    # all
    {
        my @all = $orm->handle('users')->all;
        is(scalar(@all), 4, "all");
    }

    # next, reset
    {
        my $h = $orm->handle('users')->order_by('name');

        my @names;
        while (my $user = $h->next) {
            push @names => $user->field('name');
        }

        $h->reset;
        my $again = $h->next;    # the first row again

        is(\@names,               ['Alice', 'Amy', 'Amy', 'Bob'], "next");
        is($again->field('name'), 'Alice',                        "reset");
    }

    # ready
    {
        my $h = $orm->handle('posts')->async;
        do_something_else() until $h->ready;
        my @posts = $h->all;

        is(scalar(@posts), 4, "the rows of a background handle");
    }

    # iter
    {
        my $h = $orm->handle('posts')->order_by('id');

        my @pairs;
        my $outer = $h->iter;
        while (my $left = $outer->next) {
            my $inner = $h->iter;    # the same rows, no second query
            while (my $right = $inner->next) {
                push @pairs => [$left->field('id'), $right->field('id')];
            }
        }

        is(scalar(@pairs), 16, "every pair of the four posts");
    }

    # clear
    {
        my $h      = $orm->handle('users');
        my @before = $h->all;

        $orm->insert(users => {name => 'New'});
        $h->clear;
        my @after = $h->all;    # includes New

        is(scalar(@after), scalar(@before) + 1, "the next read runs the query again");
    }

    # count
    {
        my $n = $orm->handle('users')->where({email => undef})->count;
        is($n, 2, "count");
    }

    # read_back
    {
        my $posts = $orm->handle('posts')->read_back('txn');
        my $post  = $posts->insert({user_id => $id, title => 'Draft'});    # read back with a SELECT

        is([$posts->read_back, $post->field('title')], ['txn', 'Draft'], "read_back");
        $post->delete;
    }

    # update
    {
        my $changed = $orm->handle('posts')->where({user_id => $id})->update({views => 0});
        is($changed, 3, "how many rows changed");
    }

    # delete
    {
        my $deleted = $orm->handle('posts')->where({views => 0})->delete;
        is($deleted, 4, "how many rows went");

        my $post_id = $orm->insert(posts => {user_id => $id, title => 'Quiet'})->field('id');
        $orm->insert(posts => {user_id => $id, title => 'Read', views => 3});

        my $held = $orm->find(posts => $post_id);
        $orm->handle('posts')->where({views => 0})->delete(mark_deleted => 1);
        my $gone = $held->was_deleted;    # true if that post had no views

        ok($gone, "mark_deleted marks the held row");
        is($orm->handle('posts')->count, 1, "and deletes only the matching rows");
    }

    # Finding and writing single rows
    {
        my $users = $orm->handle('users')->row_class('My::User');

        my $user = $users->find($id);
        my $new  = $users->insert({name => 'Hal'});

        is([map { $_->greeting } $user, $new], ['Hello, Alice', 'Hello, Hal'], "find() and insert() build rows of the handle's class");
        $new->delete;
    }

    # insert
    {
        my $post = $orm->handle('posts')->insert({user_id => $id, title => 'Draft'});
        is($post->field('title'), 'Draft', "insert");
    }

    # insert_many
    {
        my $count = $orm->handle('posts')->insert_many(
            [
                {user_id => $id, title => 'Post 1'},
                {user_id => $id, title => 'Post 2'},
            ],
            count => 1,
        );    # 2

        is($count, 2, "how many rows went in");
    }

    # upsert
    {
        my $users = $orm->handle('users');
        my $ann   = $users->upsert({email => 'ann@example.com', name => 'Ann'}, by => ['email']);

        is($ann->field('name'), 'Ann', "the row");

        $ann->delete;
    }

    # upsert_many
    {
        my $users = $orm->handle('users')->upsert_many(
            [
                {email => 'ann@example.com', name => 'Ann D'},
                {email => 'di@example.com',  name => 'Di'},
            ],
            by => ['email'],
        );

        is([map { $_->field('name') } @$users], ['Ann D', 'Di'], "the rows, in input order");

        $_->delete for @$users;
    }

    # find
    {
        my $users = $orm->handle('users');

        my $user = $users->find($id);         # a single value, for a single-field key
        $user = $users->find([$id]);          # an arrayref of the values
        $user = $users->find({id => $id});    # a hashref of the key fields

        my $data = $users->data_only->find($id);    # a hashref

        is($user->field('name'), 'Alice', "find takes the key in each form");
        is($data->{name},        'Alice', "data_only");
    }

    # find_many
    {
        my @posts = $orm->handle('posts')->all;
        my @ids   = map { $_->field('user_id') } @posts;
        my $users = $orm->handle('users')->find_many(\@ids);

        # $users->[$i] is the author of $posts[$i], or undef
        my $name = $users->[0]->field('name');

        my $first = $orm->find(users => $posts[0]->field('user_id'));
        is(scalar(@$users), scalar(@posts),        "one slot per key");
        is($name,           $first->field('name'), "the author of the first post");
    }

    # refresh_row
    {
        $db->connect->do(q{UPDATE users SET name = 'Alicia' WHERE id = } . $id);

        my $users = $orm->handle('users');
        my $user  = $users->refresh_row($users->find($id), cache => 0);    # read from the database

        is($user->field('name'), 'Alicia', "refresh_row reads the database");
    }

    # update_row, delete_row
    {
        my $posts = $orm->handle('posts');
        my $post  = $posts->insert({user_id => $id, title => 'Draft'});

        $posts->update_row($post, {title => 'Final'});

        is($post->field('title'), 'Final', "update_row");

        $posts->delete_row($post);

        ok($post->was_deleted, "delete_row");
    }

    # find_or_insert
    {
        my $users = $orm->handle('users');

        my $gil = $users->find_or_insert(
            {
                name  => 'Gil',
                email => 'gil@example.com',
            },
            by => ['email'],
        );

        # found, so no insert and no name needed
        my $same = $users->find_or_insert({email => 'gil@example.com'}, by => ['email']);

        is($gil->field('name'), 'Gil',             "inserted");
        is($same->field('id'),  $gil->field('id'), "then found");
    }

    # temp_table
    {
        $orm->handle('posts')->update({views => 0});

        my $h = $orm->handle('posts')->where({views => 0});

        my $t    = $h->temp_table(name => 'unread', pk => ['id']);
        my $kept = $h->temp_table;                                   # the same table, not a new one
        my @rows = $t->handle->all;

        my $v = $h->temp_view;                                       # a view of the same query, kept beside the table

        ok($kept == $t, "a call without arguments returns the kept table");
        is(scalar(@rows), $orm->handle('posts')->count, "it holds the query's rows");
        is($v->kind,      'view',                       "temp_view keeps a view");

        $t->drop;
        my $live = $h->temp_table->is_live ? $h->temp_table : $h->temp_table(rebuild => 1);

        ok($live->is_live && $live != $t, "a dropped kept table is rebuilt");
        $v->drop;
        $live->drop;
    }

    # async, aside, forked
    {
        my $count = $orm->handle('posts')->count;

        my $it = $orm->handle('posts')->async->iter;    # the query starts, iter returns at once
        do_something_else() until $it->ready;
        my @posts = $it->all;

        my $aside  = $orm->handle('posts')->aside->iter;     # on a second connection
        my $forked = $orm->handle('posts')->forked->iter;    # in a child process
        $orm->insert(users => {name => 'Busy'});             # the ORM's own connection stays free
        my @all = ($aside->all, $forked->all);

        is(scalar(@posts), $count,     "async rows");
        is(scalar(@all),   $count * 2, "aside and forked rows");
    }

    # can_*
    {
        my $dbh = $db->connect;

        my $posts = $orm->handle('posts');
        my $h     = $posts->can_forked ? $posts->forked : $posts->sync;

        my $given = DBIx::QuickORM->new(dbh => $dbh);
        my $async = $given->handle('posts')->can_async;    # true: its own connection
        my $aside = $given->handle('posts')->can_aside;    # false: no second connection

        is($h->mode, 'forked', "forked can run here");
        ok($async,  "an ORM given a dbh can still run async");
        ok(!$aside, "but not aside");
    }

    # maybe_*
    {
        my @all = $orm->handle('posts')->maybe_forked->all;
        is(scalar(@all), $orm->handle('posts')->count, "maybe_forked reads the rows");
    }

    # sync
    {
        my $aside = $orm->handle('posts')->aside;
        my $now   = $aside->sync;                   # $now->mode is undef

        my $t = $orm->temp_table($aside->sync);     # a temporary table needs an ordinary handle

        is($aside->mode,      'aside',                      "the original keeps its mode");
        is($now->mode,        undef,                        "sync clears it");
        is($t->handle->count, $orm->handle('posts')->count, "the temporary table holds the rows");
        $t->drop;
    }
};

do_for_pg {
    my ($db) = @_;
    $db->connect->do($EXTENDED_SCHEMA);

    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, read_back => 'full');

    my $alice = $orm->insert(users => {name => 'Alice'});
    my $amy   = $orm->insert(users => {name => 'Amy', referred_by => $alice->field('id')});
    $orm->insert(posts => {user_id => $amy->field('id'), title => 'Hi'});

    # join: from
    {
        # posts, their author, and whoever referred the author
        my @chain = $orm->handle('posts')->join('users', as => 'author')->left_join(
            'users',
            as   => 'referrer',
            from => 'author',
            link => {referred_by => 'id'},
        )->all;

        my $referrer = $chain[0]->row('referrer');    # undef when nobody referred the author

        is($chain[0]->row('author')->field('name'), 'Amy',   "the post's author");
        is($referrer->field('name'),                'Alice', "and who referred her");
    }
};

done_testing;
