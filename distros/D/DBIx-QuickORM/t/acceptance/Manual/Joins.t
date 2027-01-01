# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/Joins.pm. Whenever an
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

    my %id;
    $id{$_} = $orm->insert(users => {name => $_})->field('id') for qw/Ann Bob Cy/;
    $orm->insert(posts => {user_id => $id{$_->[0]}, title => $_->[1], views => $_->[2]}) for ['Ann', 'Hello', 10], ['Ann', 'Again', 5], ['Bob', 'Bob post', 7];

    # INNER AND LEFT JOINS
    {
        my $joined = $orm->handle('posts')->join('users')->order_by('posts.id');

        my @pairs = $joined->all;
        my $count = $joined->count;

        my $it = $joined->iter;
        while (my $pair = $it->next) {
            my $post   = $pair->row('posts');                  # a full posts row
            my $author = $pair->row('users')->field('name');
            my @names  = $pair->aliases;                       # ('posts', 'users')
        }

        # every user, with or without posts. row('posts') is undef for users without posts
        my @everyone = $orm->handle('users')->left_join('posts')->order_by('users.id')->all;

        isa_ok($pairs[0], ['DBIx::QuickORM::JoinRow'], "a join hands out join rows");
        is([map { [$_->row('posts')->field('title'), $_->row('users')->field('name')] } @pairs], [['Hello', 'Ann'], ['Again', 'Ann'], ['Bob post', 'Bob']], "each post with its author");
        is([$pairs[0]->aliases],                                                                 ['posts', 'users'],                                        "aliases in join order");
        is($count,                                                                               3,                                                         "count counts the joined rows");
        is(scalar(@everyone),                                                                    4,                                                         "a left join keeps the user without posts");
        is($everyone[-1]->row('users')->field('name'),                                           'Cy',                                                      "that user is there");
        is($everyone[-1]->row('posts'),                                                          undef,                                                     "with no post row");
    }

    # USERS WITH THEIR POSTS
    {
        my (@users, %posts_of);
        for my $pair ($orm->handle('users')->left_join('posts')->order_by(['users.id', 'posts.id'])->all) {
            my $user = $pair->row('users');
            my $post = $pair->row('posts');    # undef for a user without posts
            my $id   = $user->field('id');

            push @users => $user unless $posts_of{$id};
            $posts_of{$id} //= [];
            push @{$posts_of{$id}} => $post if $post;
        }

        my $count = @{$posts_of{$users[0]->field('id')}};    # the number of posts of the first user

        is([map { $_->field('name') } @users], ['Ann', 'Bob', 'Cy'], "each user once");
        is($count,                             2,                    "with the posts of the first user");
        is($posts_of{$id{Cy}},                 [],                   "and no posts for a user without any");
    }

    # FILTERING, ORDERING, AND FIELDS
    {
        my @popular = $orm->handle('posts')->join('users')->where({
            'users.name'  => 'Ann',
            'posts.views' => {'>' => 5},
        })->order_by([{-desc => 'posts.views'}, 'posts.id'])->fields(['posts.title', 'users.name'])    # each primary key is added
            ->all;

        is($popular[0]->data, {'posts.title' => 'Hello', 'users.name' => 'Ann', 'posts.id' => 1, 'users.id' => $id{Ann}}, "where, and fields plus each primary key");
        is(scalar(@popular),  1,                                                                                          "the where names fields of both tables");
    }

    # ALIASES
    {
        my @by_author = $orm->handle('posts')->join('users', as => 'author')->order_by('author.name')->all;

        my $writer = $by_author[0]->row('author')->field('name');

        is($writer, 'Ann', "as names the joined table");
    }

    # JOIN ROWS
    {
        my @pairs = $orm->handle('users')->join('posts')->order_by('posts.id')->all;    # one per post

        my $data = $pairs[0]->data;                                                     # {'users.id' => 1, 'users.name' => 'Ann', 'posts.title' => 'Hello', ...}

        my @raw = $orm->handle('users')->join('posts')->row_class(undef)->all;          # hashrefs keyed by table.field

        $pairs[0]->row('posts')->update({views => 11});                                 # write through a table's row

        is($data->{'users.name'},   'Ann',   "data is keyed table.field");
        is($data->{'posts.title'},  'Hello', "for every table");
        is(ref($raw[0]),            'HASH',  "row_class(undef) gives hashrefs");
        is($raw[0]->{'users.name'}, 'Ann',   "keyed table.field");
        ref_is($pairs[0]->row('users'), $pairs[1]->row('users'), "two join rows share one user row");
        is($orm->find(posts => 1, cache => 0)->field('views'), 11, "the write goes through");
    }
};

do_for_pg {
    my ($db) = @_;
    $db->connect->do($EXTENDED_SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    my $ann = $orm->insert(users => {name => 'Ann'})->field('id');
    my $bob = $orm->insert(users => {name => 'Bob', referred_by => $ann})->field('id');
    $orm->insert(posts => {user_id => $_, title => "Post $_"}) for $ann, $bob;

    # SELF JOINS
    {
        # each referred user with whoever referred them
        my @referred = $orm->handle('users')->join(
            'users',
            as   => 'referrer',
            link => {referred_by => 'id'},
        )->order_by('users.id')->all;

        my $who = $referred[0]->row('users')->field('name');
        my $by  = $referred[0]->row('referrer')->field('name');

        # the other way: each referrer with the users they referred
        my @referrals = $orm->handle('users')->join(
            'users',
            as   => 'referral',
            link => {id => 'referred_by'},
        )->order_by('referral.id')->all;

        is([$who, $by],                                                                                ['Bob', 'Ann'],   "Bob was referred by Ann");
        is([map { [$_->row('users')->field('name'), $_->row('referral')->field('name')] } @referrals], [['Ann', 'Bob']], "Ann referred Bob");
    }

    # JOINING FROM A JOINED TABLE
    {
        my @chain = $orm->handle('posts')->join('users')->left_join(
            'users',
            as   => 'referrer',
            from => 'users',
            link => {referred_by => 'id'},
        )->order_by('posts.id')->all;

        my $referrer = $chain[0]->row('referrer');    # undef when the author was not referred

        is($referrer,                                 undef, "Ann was not referred");
        is($chain[1]->row('referrer')->field('name'), 'Ann', "Bob's referrer");
    }

    # JOINING THROUGH A THIRD TABLE
    {
        my ($post_id, $other_id) = map { $_->field('id') } $orm->handle('posts')->order_by('id')->all;
        $orm->insert(comments => {post_id => $_->[0], user_id => $_->[1], body => 'Hi'}) for [$post_id, $bob], [$post_id, $ann], [$post_id, $bob], [$other_id, $ann];

        my @commenters = map { $_->row('users') } $orm->handle('comments')
            ->join('users', via => {user_id => 'id'})
            ->where({'comments.post_id' => $post_id})
            ->order_by('users.name')
            ->all;    # one user for each comment on the post

        is([map { $_->field('name') } @commenters], ['Ann', 'Bob', 'Bob'], "the users of the post's comments, one for each comment");
    }
};

done_testing;
