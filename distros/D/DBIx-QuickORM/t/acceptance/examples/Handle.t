# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Handle.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

my $polls = 0;
sub do_something_else { $polls++ }

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);

    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    my $alice = $orm->insert(users => {name => 'Alice', email => 'alice@example.com'});
    my $id    = $alice->field('id');
    $orm->insert(users => {name    => 'Amy'});
    $orm->insert(users => {name    => 'Bob', email => 'bob@example.com'});
    $orm->insert(posts => {user_id => $id, title => "Hello $_", views => $_ * 10}) for 0 .. 2;

    # SYNOPSIS
    {
        my $h = $orm->handle('users')->where({name => {-like => 'A%'}})->order_by('name')->limit(10);

        my $n   = $h->count;
        my @all = $h->all;

        my $user = $orm->handle('users')->find($id);
        $orm->handle('posts')->where({views => 0})->delete;

        is($n,                               2,                "count");
        is([map { $_->field('name') } @all], ['Alice', 'Amy'], "all");
        is($user->field('name'),             'Alice',          "find");
        is($orm->handle('posts')->count,     2,                "delete");
    }

    # EXAMPLES: Filter, sort, and page
    {
        # Two A names a day with an email (Abe and Ann), and on the same days rows the filter drops: an A
        # name without one (Ada) and a B name (Ben). With Alice (created now) first, 45 rows match, and
        # rows 41 to 45 are the last page.
        $db->connect->do(q{
            INSERT INTO users (name, email, created)
            SELECT v.n || ' ' || i, CASE WHEN v.e THEN lower(v.n) || i || '@example.com' END, timestamp '2000-01-01' + i * interval '1 day'
              FROM generate_series(1, 22) AS i, (VALUES ('Ann', true), ('Abe', true), ('Ada', false), ('Ben', true)) AS v(n, e)
        });

        my @page = $orm->handle('users')->where({
            name  => {-like => 'A%'},
            email => {'!='  => undef},
        })->order_by([{-desc => 'created'}, 'name'])->limit(20)->offset(40)->all;

        is([map { $_->field('name') } @page], ['Ann 3', 'Abe 2', 'Ann 2', 'Abe 1', 'Ann 1'], "the filtered rows, newest first and then by name, from row 41");

        $db->connect->do("DELETE FROM users WHERE created < '2001-01-01'");
    }

    # EXAMPLES: Narrow or widen a condition
    {
        my $alice   = $orm->handle('users')->where({name => 'Alice'});
        my $emailed = $alice->and({email => {'!=' => undef}});           # both conditions
        my $either  = $alice->or({name => 'Bob'});                       # either condition
        my $bob     = $alice->where({name => 'Bob'});                    # where replaces the condition

        is([map { $_->field('name') } $emailed->all],                      ['Alice'],        "and");
        is([sort map { $_->field('name') } $either->all],                  ['Alice', 'Bob'], "or");
        is([map { $_->field('name') } $bob->all],                          ['Bob'],          "where");
    }

    # EXAMPLES: Compare with SQL
    {
        use DBIx::QuickORM::Value qw/sql/;

        my @old = $orm->handle('users')->where({created => {'<' => sql("now() - interval '30 days'")}})->all;

        is(\@old, [], "an sql() marker in a where");
    }

    # EXAMPLES: Read only some fields
    {
        $orm->clear_cache;

        my @users = $orm->handle('users')->fields(['name'])->all;    # name, plus the primary key

        # a field not fetched loads on first read
        my $email = $users[0]->field('email');

        ok(!exists($users[1]->row_data->{email}), "only the fields asked for are fetched");
        ok(exists($users[0]->row_data->{email}),  "a missing field loads when read");
    }

    # EXAMPLES: Get plain hashrefs instead of row objects
    {
        my @data = $orm->handle('users')->data_only->all;
        my $name = $data[0]->{name};

        # hashrefs the row cache never sees
        my @bare = $orm->handle('users')->bare->all;

        is(ref($data[0]), 'HASH', "rows are hashrefs");
        ok(length($name),                     "holding the row data");
        is([sort map { $_->{name} } @bare], [sort map { $_->{name} } @data], "bare gives the same rows");
        ok(!$orm->is_canon(users => $bare[0]), "which the cache never saw");
    }

    # EXAMPLES: Query with your own SQL
    {
        $orm->insert(users => {name => 'Alice'});

        my $dupes = $orm->handle(
            \['SELECT name, COUNT(*) AS n FROM users GROUP BY name HAVING COUNT(*) > ?', 1],
        );
        my @dupes = $dupes->all;
        my @named = $dupes->where({name => 'Alice'})->all;    # the query becomes a subquery

        is([map { [$_->field('name'), $_->field('n')] } @dupes], [['Alice', 2]], "the query runs as written");
        is(scalar(@named),                                       1,              "and narrows as a subquery");
    }

    # EXAMPLES: Insert many rows and get them back
    {
        my $posts = $orm->handle('posts')->insert_many(
            [
                map {
                    +{
                        user_id => $id,
                        title   => "Post $_",
                    }
                } 1 .. 3
            ],
        );    # an arrayref of the new rows

        is([map { $_->field('title') } @$posts], ['Post 1', 'Post 2', 'Post 3'], "insert_many gives the rows");
    }

    # EXAMPLES: Loop over the same rows twice at once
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

        is(scalar(@pairs), 25, "every pair of the five posts");
    }

    # Modifiers
    {
        my $users  = $orm->handle('users');
        my $recent = $users->order_by({-desc => 'created'})->limit(5);    # $users is unchanged

        # 5: without an argument, the setting
        my $limit = $recent->limit;

        is($limit,           5,     "a modifier without an argument returns the setting");
        is($users->limit,    undef, "the original handle is unchanged");
        is($users->order_by, undef, "entirely");
    }

    # Computed columns
    {
        use DBIx::QuickORM::Value qw/sql/;

        my @per_user = $orm->handle('posts')->group_by('user_id')->order_by('user_id')->fields({
            # the field itself, with its type and foreign key
            user_id => 'user_id',
            # COUNT(*)
            posts => [count => '*'],
            # an SQL expression: no type, no foreign key
            titles => sql('COUNT(DISTINCT title)'),
            # SUM(views)
            views => [sum => 'views'],
            # MAX(id), followed to that post
            latest => {
                agg => [max => 'id'],
                fk  => 'posts',
            },
        })->all;

        my $count  = $per_user[0]->field('posts');
        my $user   = $per_user[0]->follow_fk('users')->only;
        my $latest = $per_user[0]->follow_fk('posts')->only;

        is($count,                        5,        "a computed count");
        is($per_user[0]->field('views'),  30,       "a sum");
        is($per_user[0]->field('titles'), 5,        "an sql() column");
        is($user->field('name'),          'Alice',  "a grouped field follows its foreign key");
        is($latest->field('title'),       'Post 3', "a column given a foreign key follows it");
    }

    # Running elsewhere
    {
        # the query starts, and iter() returns at once
        my $it = $orm->handle('posts')->async->iter;
        do_something_else() until $it->ready;
        my @posts = $it->all;

        my $aside  = $orm->handle('posts')->aside->iter;     # on a second connection
        my $forked = $orm->handle('posts')->forked->iter;    # in a child process
        $orm->insert(users => {name => 'Busy'});             # the ORM's own connection stays free
        my @all = ($aside->all, $forked->all);

        is(scalar(@posts), 5,     "async rows");
        is(scalar(@all),   5 + 5, "aside and forked rows");
    }

    # Joins
    {
        $orm->handle('posts')->where({title => 'Post 3'})->update({views => 50});

        my @rows = $orm->handle('posts')->join('users', as => 'author')->where({
            'author.name' => 'Alice',
            'posts.views' => {'>' => 10},
        })->order_by('posts.id')->all;

        for my $row (@rows) {
            my $post   = $row->row('posts');
            my $author = $row->row('author');
            my $title  = $row->data->{'posts.title'};
        }

        # Every user and their posts, keeping users without any.
        my @users = $orm->handle('users')->left_join('posts', link => {id => 'user_id'})->order_by('users.name')->all;

        is([map { [$_->row('posts')->field('title'), $_->row('author')->field('name')] } @rows],          [['Hello 2', 'Alice'], ['Post 3', 'Alice']], "the joined rows");
        is($rows[0]->data->{'posts.title'},                                                               'Hello 2',                                   "and their raw data");
        is([map { $_->row('posts') ? 1 : 0 } grep { $_->row('users')->field('name') ne 'Alice' } @users], [0, 0, 0],                                   "users without posts");
        is(scalar(@users),                                                                                5 + 4,                                       "one row per post, and one per user without any");
    }

    # Fetching
    {
        my $h = $orm->handle('users')->order_by('name');

        my $first = $h->first;    # runs the query
        my $last  = $h->last;     # same rows, no second query
        my @all   = $h->all;

        my $bob = $h->where({email => 'bob@example.com'})->only;    # one row or undef, croaks on more

        my @names;
        while (my $user = $h->next) {                               # the handle's own position
            push @names => $user->field('name');
        }
        $h->reset;
        my $again = $h->next;                                       # the first row again

        my $it = $h->iter;                                          # a new position over the same rows
        $h->clear;                                                  # forget the rows, so the next read runs the query again

        is($first->field('name'),    'Alice',                                  "first");
        is($last->field('name'),     'Busy',                                   "last");
        is(scalar(@all),             5,                                        "all");
        is(\@names,                  ['Alice', 'Alice', 'Amy', 'Bob', 'Busy'], "next on the handle");
        is($it->next->field('name'), 'Alice',                                  "iter starts at the first row");
        is($again->field('id'),      $first->field('id'),                      "reset goes back to the first row");
        is($bob->field('name'),      'Bob',                                    "only");
    }

    # Writing
    {
        my $posts = $orm->handle('posts');

        my $post = $posts->insert({
            user_id => $id,
            title   => 'Draft',
        });
        $posts->update_row($post, {title => 'Final'});
        $posts->delete_row($post);

        my $changed = $posts->where({user_id => $id})->update({views => 0});    # how many rows changed
        my $deleted = $posts->where({views   => 0})->delete;                    # how many rows went

        is($post->field('title'), 'Final', "update_row changes the row");
        is([$changed, $deleted],  [5, 5],  "the bulk writes report their counts");
        is($posts->count,         0,       "and every post is gone");

        my $post_id = $posts->insert({user_id => $id, title => 'Quiet'})->field('id');
        $posts->insert({user_id => $id, title => 'Read', views => 3});

        my $stale = $posts->find($post_id);
        $posts->where({views => 0})->delete(mark_deleted => 1);
        my $gone = $stale->was_deleted;                                         # true if that post had no views

        ok($gone, "mark_deleted marks the held row of a deleted post");
        is($posts->count, 1, "and deletes only the matching rows");
    }

    # find
    {
        my $users = $orm->handle('users');
        my $user  = $users->find({id => $id});                                  # a hashref of the key fields (row data works)
        $user = $users->find([$id]);                                            # an arrayref of the values
        $user = $users->find($id);                                              # a single value, for a single-field key

        is($user->field('name'), 'Alice', "find takes the key in each form");
    }

    # Start over with a small known set of rows for the remaining examples.
    $orm->clear_cache;
    $db->connect->do('TRUNCATE posts, users RESTART IDENTITY');
    {
        my $alice = $orm->insert(users => {name => 'Alice', email => 'alice@example.com'});
        $orm->insert(users => {name => 'Amy', referred_by => $alice->field('id')});
        $orm->insert(users => {name => 'Bob', email => 'bob@example.com'});
        $orm->insert(users => {name => 'Amy', email => 'amy@example.com'});
        $orm->insert(posts => {user_id => 1, title => "Alice $_", views => $_}) for 0, 60, 70;
        $orm->insert(posts => {user_id => 2, title => 'Amy 0', views => 0});
    }
    $id = 1;

    # temp_table
    {
        my $h = $orm->handle('posts')->where({views => 0});

        my $t = $h->temp_table(
            name => 'unread',
            pk   => ['id'],
        );
        my $kept = $h->temp_table;    # the same table, not a new one
        my @rows = $t->handle->all;

        $t->drop;
        my $live = $h->temp_table->is_live ? $h->temp_table : $h->temp_table(rebuild => 1);

        my $v = $h->temp_view;    # a view over the same query, kept beside the table

        ok($kept == $t,                     "a call without arguments returns the kept table itself");
        is(scalar(@rows),     2,             "the table holds the query's rows");
        ok(!$t->is_live,                    "the dropped one is gone");
        ok($live->is_live && $live != $t,   "a dropped kept table is rebuilt");
        ok($h->temp_table == $live,         "and kept");
        is($v->kind,          'view',        "temp_view keeps a view");
        is(scalar($v->handle->all), 2,       "over the same query");
        $v->drop;
        $live->drop;
    }

    # where
    {
        use DBIx::QuickORM::Value qw/sql/;

        my $users  = $orm->handle('users');
        my $alice  = $users->where({name => 'Alice'});
        my $either = $users->where([{name => 'Alice'}, {name => 'Bob'}]);    # an arrayref is OR
        my $lower  = $users->where(sql('lower(name) = ?', 'alice'));    # SQL with binds
        my $silent = $users->where('email IS NULL');                     # SQL used as written
        my $where  = $alice->where;                                      # {name => 'Alice'}

        is([map { $_->field('name') } $alice->all],  ['Alice'],         "a hashref where");
        is([sort map { $_->field('name') } $either->all], ['Alice', 'Bob'], "an arrayref is OR");
        is([map { $_->field('name') } $lower->all],  ['Alice'],         "an sql() where with a bind");
        is([map { $_->field('id') } $silent->all],   [2],               "a plain SQL string");
        is($where,                                   {name => 'Alice'}, "without an argument, the condition");
    }

    # and, or
    {
        # the string goes in parentheses, so its OR stays grouped:
        # (name = 'Amy' OR name = 'Bob') AND email IS NOT NULL
        my $emailed = $orm->handle('users')
            ->where(q{name = 'Amy' OR name = 'Bob'})
            ->and({email => {'!=' => undef}});

        is([sort map { $_->field('id') } $emailed->all], [3, 4], "the string's OR stays grouped");
    }

    # group_by, having
    {
        use DBIx::QuickORM::Value qw/sql/;

        # one row per user with more than two posts, holding user_id
        my @busy = $orm->handle('posts')
            ->group_by('user_id')
            ->having(sql('COUNT(*) > ?', 2))
            ->all;

        # a computed field's name works in having
        my @read = $orm->handle('posts')
            ->group_by('user_id')
            ->fields({
                user_id     => 'user_id',
                total_views => [sum => 'views'],
            })
            ->having({total_views => {'>' => 100}})
            ->all;

        # several fields are a list, not an arrayref
        my @pairs = $orm->handle('posts')
            ->group_by('user_id', 'views')
            ->all;    # one row per user and view count

        is([map { $_->field('user_id') } @busy],                   [1],         "having with an sql() marker");
        is([map { [$_->field('user_id'), $_->field('total_views')] } @read], [[1, 130]], "having on a computed field");
        is([sort { $a->[0] <=> $b->[0] || $a->[1] <=> $b->[1] } map { [$_->field('user_id'), $_->field('views')] } @pairs], [[1, 0], [1, 60], [1, 70], [2, 0]], "grouped by both fields");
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
        is($hello,      'Hello, Alice', "with its methods");
        is(ref($data),  'HASH',         "undef gives row data");
        is($data->{name}, 'Alice',      "of the row");
    }

    # no_cache, cache
    {
        my $fresh = $orm->handle('users')->no_cache;
        my @seen  = $fresh->all;            # as fetched, not canonical
        my $user  = $fresh->find($id);      # find still gives the canonical row
        my @canon = $fresh->cache->all;     # back through the lookup table

        ok(!$seen[0]->is_canon, "no_cache rows are not canonical");
        ok($user->is_canon,     "find gives the canonical row");
        ok($canon[0]->is_canon, "cache brings the lookup table back");
    }

    # where_builders
    {
        # this handle's where always goes to SQL::Abstract
        my $h = $orm->handle('users')
            ->where_builders(['DBIx::QuickORM::WhereBuilder::SQLAbstract'])
            ->where({name => 'Bob'});
        my $builders = $h->where_builders;    # the handle's own list

        is($builders,                             ['DBIx::QuickORM::WhereBuilder::SQLAbstract'], "the handle's own list");
        is([map { $_->field('name') } $h->all],   ['Bob'],                                       "renders the where");
    }

    # Computed columns: a column with its facts adjusted
    {
        use DBIx::QuickORM::Value qw/sql/;

        my $stats = $orm->handle('users')
            ->fields({
                # \'SQL' is short for sql('SQL')
                users    => \'COUNT(*)',
                # the created field's type (a lazy DateTime), declared as a date
                newest   => {
                    sql     => sql('CAST(MAX(created) AS date)'),
                    like    => 'created',
                    db_type => 'date',
                },
                # a foreign key to a field: [$table, $field] or {$table => $field}
                referrer => {
                    sql => sql('MIN(referred_by)'),
                    fk  => ['users', 'id'],
                },
                # a type of your choosing: an arrayref from JSON
                names    => {
                    sql  => sql('json_agg(name ORDER BY name)'),
                    type => 'JSON',
                },
            })
            ->only;

        my $newest = $stats->field('newest');
        my $day    = $newest->datetime_ref->ymd;              # datetime_ref gives the DateTime
        my $names  = $stats->field('names');                  # ['Alice', 'Amy', ...]
        my $first  = $stats->follow_fk('users')->only;        # the referrer's row

        is($stats->field('users'),          4,                               "\\'SQL' is an sql() column");
        isa_ok($newest->datetime_ref, ['DateTime'], "like gives the field's type");
        is($day, $orm->handle('users')->order_by({-desc => 'created'})->first->field('created')->datetime_ref->ymd, "the newest row's date");
        is($first->field('name'), 'Alice', "an fk given as [\$table, \$field] follows to that row");
        is($names,                          ['Alice', 'Amy', 'Amy', 'Bob'], "type gives the type chosen");
    }

    # maybe_*, can_*
    {
        my $dbh = $db->connect;

        my $posts = $orm->handle('posts');

        # in a child process where this database and ORM allow one
        my $it  = $posts->maybe_forked->iter;
        my @all = $it->all;

        # the same choice by hand
        my $h = $posts->can_forked ? $posts->forked : $posts->sync;

        # an ORM given a dbh has no second connection
        my $given = DBIx::QuickORM->new(dbh => $dbh);
        my $async = $given->handle('posts')->can_async;    # true: its own connection
        my $aside = $given->handle('posts')->can_aside;    # false

        is(scalar(@all),               4,        "maybe_forked reads the rows");
        is($posts->maybe_forked->mode, 'forked', "maybe_forked picks forked where it can run");
        is($h->mode,                   'forked', "as the choice by hand does");
        ok($async,                               "an ORM given a dbh can still run async");
        ok(!$aside,                              "but not aside");
    }

    # sync
    {
        my $aside = $orm->handle('posts')->aside;
        my $now   = $aside->sync;    # $now->mode is undef

        # a temporary table needs an ordinary handle
        my $t = $orm->temp_table($aside->sync);

        is($aside->mode,       'aside', "the original keeps its mode");
        is($now->mode,         undef,   "sync clears it");
        is($t->handle->count,  4,       "the temporary table holds the rows");
        $t->drop;
    }

    # join options
    {
        # Posts, their author, and whoever referred the author.
        my @rows = $orm->handle('posts')
            ->join('users', as => 'author')
            ->left_join(
                'users',
                as   => 'referrer',
                from => 'author',
                link => {referred_by => 'id'},
            )
            ->all;
        my $referrer = $rows[0]->row('referrer');    # undef when nobody referred the author

        # Different users sharing a name. No key links the names, so via names the fields.
        my @same = $orm->handle('users')
            ->inner_join(
                'users',
                as  => 'twin',
                via => {name => 'name'},
            )
            ->where('users.id <> twin.id')
            ->data_only
            ->all;
        my $twin = $same[0]->{'twin.name'};    # row data, keyed component.field

        is(
            [sort { $a->[0] cmp $b->[0] || ($a->[1] // '') cmp ($b->[1] // '') } map { [$_->row('author')->field('name'), $_->row('referrer') ? $_->row('referrer')->field('name') : undef] } @rows],
            [['Alice', undef], ['Alice', undef], ['Alice', undef], ['Amy', 'Alice']],
            "each post's author and the author's referrer",
        );
        is([sort map { $_->{'users.id'} . '-' . $_->{'twin.id'} } @same], ['2-4', '4-2'], "every pair of different users sharing a name");
        is(ref($same[0]),                          'HASH', "data_only gives row data");
        ok(defined($twin),                         "keyed component.field");
        is([grep { $_->{'users.name'} ne $_->{'twin.name'} } @same], [], "only matching names pair");
    }

    # CRUD on a handle
    {
        # Hold Alice's row so the cache keeps it, then rename her through another connection: only a
        # read of the database sees the change.
        my $held = $orm->handle('users')->find($id);
        $db->connect->do(q{UPDATE users SET name = 'Alicia' WHERE id = 1});
        is($orm->handle('users')->find($id)->field('name'), 'Alice', "find gives the cached row");

        my $users = $orm->handle('users');
        my $user  = $users->find($id);
        $user = $users->refresh_row($user, cache => 0);    # read again from the database

        my $data = $users->data_only->find($id);    # data_only makes rows plain hashrefs

        is($user->field('name'), 'Alicia', "refresh_row reads the database");
        is(ref($data),           'HASH',  "data_only on a handle gives row data");
        is($data->{name},        'Alicia', "of the row");
    }

    # find_or_insert
    {
        my $users = $orm->handle('users');
        my $gil   = $users->find_or_insert(
            {
                name  => 'Gil',
                email => 'gil@example.com',
            },
            by => ['email'],
        );
        my $same = $users->data_only->find_or_insert(
            {email => 'gil@example.com'},
            by => ['email'],
        );    # finds Gil's row as row data: no insert, so no name needed

        is($gil->field('name'), 'Gil',              "inserted");
        is(ref($same),          'HASH',             "the handle's row class");
        is($same->{id},         $gil->field('id'),  "the same row, found");
        is($users->count,       5,                  "inserted once");
    }
};

done_testing;
