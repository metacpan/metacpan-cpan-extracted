# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/ForeignKeys.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, read_back => 'full');

    my $ann     = $orm->insert(users => {name => 'Ann'});
    my $ann_id  = $ann->field('id');
    my $post_id = $orm->insert(posts => {user_id => $ann_id, title => 'Hello', views => 10})->field('id');
    $orm->insert(posts => {user_id => $ann_id, title => 'Quiet', views => 1});

    # FOLLOWING A KEY
    my $post = $orm->find(posts => $post_id);

    my $author = $post->follow_fk('users')->only;                     # the user posts.user_id points at
    my @posts  = $author->follow_fk('posts')->order_by('id')->all;    # the posts pointing at this user

    is($author->field('name'),              'Ann',              "follow_fk to the row the key points at");
    is([map { $_->field('title') } @posts], ['Hello', 'Quiet'], "and back to the rows pointing here");

    # SINGLE-ROW AND MULTI-ROW HANDLES
    {
        my $one  = $post->follow_fk('users');      # single: user_id reaches the users primary key
        my $many = $author->follow_fk('posts');    # multi: any number of posts may point here

        my $user  = $one->only;                    # the row, or undef
        my @all   = $many->all;
        my $state = $many->state;                  # 'multi'

        is($one->state,  'single', "a key to a primary key is single");
        is($state,       'multi',  "the other way is multi");
        is(scalar(@all), 2,        "with every row");
    }

    # NARROWING AND JOINING
    {
        my @popular = $author->follow_fk('posts')->and({views => {'>' => 5}})->all;

        my @with_author = $post->follow_fk('users')->join('posts')->order_by('posts.id')->all;

        is([map { $_->field('title') } @popular], ['Hello'], "and narrows the rows");
        is(scalar(@with_author),                  2,         "join from a followed key");
    }

    # INSERTING LINKED ROWS
    {
        my $post  = $ann->insert_fk('posts', {title => 'Hi'});                                    # user_id is Ann's id
        my $posts = $ann->insert_many_fk('posts', {title => 'A'}, {title => 'B'});                # an arrayref of rows, see note 5
        my $count = $ann->insert_many_fk('posts', count => 1, {title => 'C'}, {title => 'D'});    # 2

        my $note = $orm->insert_fk(users => {id => $ann_id}, 'posts', {title => 'Note'});         # without a row object

        is($post->field('user_id'),                $ann_id,            "insert_fk fills the key");
        is([map { $_->field('user_id') } @$posts], [$ann_id, $ann_id], "insert_many_fk too");
        is($count,                                 2,                  "count");
        is($note->field('user_id'),                $ann_id,            "and from row data");
    }

    # FOLLOWING KEYS WITHOUT ROW OBJECTS
    {
        my $data = $orm->handle('posts')->data_only->where({id => $post_id})->only;               # a hashref

        my $who    = $orm->follow_fk('posts', $data,            'users')->only;
        my $by_key = $orm->follow_fk('posts', {id => $post_id}, 'users')->only;                   # user_id is fetched first

        is(ref($data),             'HASH', "data_only gives a hashref");
        is($who->field('name'),    'Ann',  "follow_fk from row data");
        is($by_key->field('name'), 'Ann',  "and from a primary key alone");
    }

    # FOLLOWING KEYS FROM AGGREGATE AND JOIN ROWS
    {
        my $stat = $orm->handle('posts')->group_by('user_id')->fields({user_id => 'user_id', posts => [count => '*'],})->order_by('user_id')->one;

        my $user = $stat->follow_fk('users')->only;                                               # user_id kept its key

        my $pair = $orm->handle('posts')->join('users')->order_by('posts.id')->one;
        my @more = $pair->row('users')->follow_fk('posts')->all;                                  # each table's row is an ordinary row

        is($user->field('name'), 'Ann', "follow_fk from an aggregate row");
        ok(scalar(@more), "and from a join row's component");
    }
};

do_for_pg {
    my ($db) = @_;
    $db->connect->do($EXTENDED_SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, read_back => 'full');

    my $ann     = $orm->insert(users => {name => 'Ann'});
    my $ann_id  = $ann->field('id');
    my $bob     = $orm->insert(users => {name    => 'Bob', referred_by => $ann_id});
    my $post_id = $orm->insert(posts => {user_id => $ann_id, title => 'Hello'})->field('id');

    # THE link OPTION
    {
        # users.referred_by points at users.id, one key read both ways
        my $referrer  = $bob->follow_fk('users', link => {referred_by => 'id'})->only;                            # who referred Bob
        my @referrals = $ann->follow_fk('users', link => {id          => 'referred_by'})->order_by('id')->all;    # whom Ann referred

        my $nobody = $ann->follow_fk('users', link => {referred_by => 'id'})->only;                               # undef: Ann was not referred

        is($referrer->field('name'),               'Ann',   "who referred Bob");
        is([map { $_->field('name') } @referrals], ['Bob'], "whom Ann referred");
        is($nobody,                                undef,   "a NULL key points at nothing");
    }

    # UNDECLARED FOREIGN KEYS
    {
        # comments.user_id holds a users.id, but declares no foreign key
        my $comment = $orm->insert(comments => {
            post_id => $post_id,
            user_id => $ann_id,
            body    => 'Nice',
        });

        my $who  = $comment->follow_fk('users', via => {user_id => 'id'})->only;
        my @said = $ann->follow_fk('comments', via => {id => 'user_id'})->all;

        my @pairs = $orm->handle('comments')->join('users', via => {user_id => 'id'})->all;

        my $next = $ann->insert_fk(
            'comments',
            via => {id => 'user_id'},
            {post_id => $post_id, body => 'Thanks'},
        );

        is($who->field('name'),                  'Ann',   "via follows a key nothing declares");
        is(scalar(@said),                        1,       "in either direction");
        is($pairs[0]->row('users')->field('id'), $ann_id, "via joins");
        is($next->field('user_id'),              $ann_id, "and insert_fk fills it");
    }
};

done_testing;
