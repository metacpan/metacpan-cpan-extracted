# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/Aggregates.pm. Whenever an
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
    my $orm = DBIx::QuickORM->new(credentials => \%credentials);

    my %id;
    $id{$_->[0]} = $orm->insert(users => {name => $_->[0], created => $_->[1]})->field('id')
        for ['Ann', '2024-01-02 03:04:05+00'], ['Bob', '2025-02-03 04:05:06+00'], ['Cy', '2026-04-05 06:07:08+00'];
    $orm->insert(posts => {user_id => $id{$_->[0]}, title => $_->[1], views => $_->[2], status => $_->[3]})
        for ['Ann', 'Hello', 10, 'published'], ['Ann', 'Again', 5, 'draft'], ['Bob', 'Bob post', 7, 'published'], ['Cy', 'Cy post', 1, 'published'];
    my $ann_id = $id{Ann};

    # COUNTING
    my $total = $orm->handle('posts')->count;                                 # SELECT COUNT(*)
    my $mine  = $orm->handle('posts')->where({user_id => $ann_id})->count;    # SELECT COUNT(*) with the WHERE clause

    is($total, 4, "count counts the table");
    is($mine,  2, "and the where applies");

    # GROUPING
    my @per_user = $orm->handle('posts')->group_by('user_id')->fields({
        user_id => 'user_id',
        posts   => [count => '*'],
        views   => [sum   => 'views'],
    })->order_by('user_id')->all;

    for my $stat (@per_user) {
        my $posts = $stat->field('posts');
        my ($user_id, $views) = $stat->fields(qw/user_id views/);
        my $user = $stat->follow_fk('users')->only;    # user_id keeps its foreign key
    }

    # without group_by, the whole table is one group
    my $all = $orm->handle('posts')->fields({
        posts => [count => '*'],
        top   => [max   => 'views'],
    })->only;

    # group_by alone selects the grouped fields
    my @statuses = $orm->handle('posts')->group_by('status')->order_by('status')->all;

    # group by several fields
    my @per_status = $orm->handle('posts')->group_by('user_id', 'status')->fields({
        user_id => 'user_id',
        status  => 'status',
        posts   => [count => '*'],
    })->order_by(['user_id', 'status'])->all;

    my @seen = map { [$_->follow_fk('users')->only->field('name'), $_->field('posts'), $_->fields(qw/user_id views/)] } @per_user;
    isa_ok($per_user[0], ['DBIx::QuickORM::AggregateRow'], "grouped rows are aggregate rows");
    is(\@seen,                                  [['Ann', 2, $id{Ann}, 15], ['Bob', 1, $id{Bob}, 7], ['Cy', 1, $id{Cy}, 1]], "one row per group, and follow_fk");
    is([$all->fields(qw/posts top/)],           [4, 10],                                                                    "no group_by: one row");
    is([map { $_->field('status') } @statuses], ['draft', 'published'],                                                     "group_by alone selects the grouped field");
    is(scalar(@per_status),                     4,                                                                          "group_by takes several fields");

    # HAVING
    use DBIx::QuickORM::Value qw/sql/;

    my @busy = $orm->handle('posts')->where({views => {'>' => 0}})    # filters rows, before grouping
        ->group_by('user_id')->fields({
        user_id => 'user_id',
        posts   => [count => '*'],
        })->having({posts => {'>' => 1}})                             # filters groups
        ->all;

    my @later = $orm->handle('posts')->group_by('user_id')->having({user_id => {'>' => 1}})    # filter on a grouped field
        ->all;

    # your own SQL, with a bound value: the users whose posts are all published
    my @done = $orm->handle('posts')
        ->group_by('user_id')
        ->having(sql('MIN(status) = ?', 'published'))
        ->all;

    is([map { $_->field('user_id') } @busy],                     [$ann_id],           "having names a computed column");
    is([sort { $a <=> $b } map { $_->field('user_id') } @done],  [$id{Bob}, $id{Cy}], "sql() with a bound value");
    is([sort { $a <=> $b } map { $_->field('user_id') } @later], [$id{Bob}, $id{Cy}], "having names a grouped field");

    # FIELD SPECS
    {
        my $stat = $orm->handle('posts')->group_by('user_id')->fields({
            user_id => 'user_id',                       # a plain field keeps its type and foreign key
            posts   => [count => '*'],                  # COUNT(*)
            titles  => sql('COUNT(DISTINCT title)'),    # any SQL, with no type or foreign key
            chars   => \'SUM(LENGTH(title))',           # short for sql(...)
            top     => [max => 'views'],                # min() and max() keep the field's type and foreign key
            views   => [sum => 'views'],                # other functions keep no type and no foreign key

            # declare a foreign key on a computed field
            latest => {
                agg => [max => 'id'],
                fk  => 'posts',
            },
        })->order_by('user_id')->one;

        my $author = $stat->follow_fk('users')->only;    # through user_id
        my $latest = $stat->follow_fk('posts')->only;    # through latest

        is([$stat->fields(qw/posts titles chars top views/)], [2, 2, 10, 10, 15], "every column form selects");
        is($author->field('name'),                            'Ann',              "a plain field keeps its foreign key");
        is($latest->field('title'),                           'Again',            "fk gives a computed column one");
    }

    # TYPES
    {
        my $signups = $orm->handle('users')->fields({
            newest => [max   => 'created'],
            total  => [count => '*'],
        })->only;

        my $year = $signups->field('newest')->datetime_ref->year;    # a DateTime, since max() keeps the type of the field
        my $text = $signups->raw_field('newest');                    # the value as fetched

        my $span = $orm->handle('users')->fields({
            # this field takes the type and keys of created
            first => {
                sql  => sql("date_trunc('day', MIN(created))"),
                like => 'created',
            },
            # or name the type yourself
            last => {
                sql     => sql("date_trunc('day', MAX(created))"),
                type    => 'DateTime',
                db_type => 'timestamptz',
            },
        })->only;

        is($year, 2026, "max keeps the DateTime type");
        like($text, qr/^2026-04-05 06:07:08/, "raw_field reads the text as fetched");
        is([map { $_->datetime_ref->ymd } $span->fields(qw/first last/)], ['2024-01-02', '2026-04-05'], "like and an explicit type both inflate");
    }

    # LIKE_AGGREGATES
    SKIP: {
        skip "ANY_VALUE needs PostgreSQL 16", 1 if $orm->connection->dialect->server_version < 160000;

        my $orm = DBIx::QuickORM->new(
            credentials     => \%credentials,
            like_aggregates => ['any_value'],    # PostgreSQL 16 and later
        );

        my @by_name = $orm->handle('users')->group_by('name')->fields({
            name   => 'name',
            joined => [any_value => 'created'],
        })->order_by('name')->all;

        my $year = $by_name[0]->field('joined')->datetime_ref->year;    # a DateTime, since any_value() keeps the type of the field

        is($year, 2024, "any_value keeps the type once listed in like_aggregates");
    }

    # AGGREGATES OVER A JOIN
    {
        my @by_author = $orm->handle('posts')->join('users')->group_by('users.id', 'users.name')->fields({
            name   => 'users.name',
            posts  => [count => '*'],
            newest => [max   => 'users.created'],
        })->order_by('name')->all;

        my ($name, $posts) = $by_author[0]->fields(qw/name posts/);

        isa_ok($by_author[0], ['DBIx::QuickORM::AggregateRow'], "a grouped join returns aggregate rows");
        is([$name, $posts],                                    ['Ann', 2], "read through fields");
        is($by_author[0]->field('newest')->datetime_ref->year, 2024,       "and types are kept over a join");
    }

    # HASHREFS AND YOUR OWN CLASS
    {
        my @data = $orm->handle('posts')->group_by('user_id')->data_only->all;    # {user_id => 1}, ...

        is(scalar(@data), 3,                                  "data_only gives one hashref per group");
        is($data[0],      hash { field user_id => D(); end }, "of the grouped field");
    }
};

done_testing;
