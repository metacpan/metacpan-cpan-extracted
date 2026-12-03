# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/JoinRow.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    my $id = $orm->insert(users => {name => 'Alice'})->field('id');
    $orm->insert(posts => {user_id => $id, title => 'Hello'});

    # SYNOPSIS
    {
        my $jrow = $orm->handle('posts')->join('users')->first;

        my $post  = $jrow->row('posts');
        my $name  = $jrow->row('users')->field('name');
        my @names = $jrow->aliases;                       # ('posts', 'users')
        my $title = $jrow->data->{'posts.title'};

        $post->update({views => 1});

        is($post->field('title'),                        'Hello',            "a component row");
        is($name,                                        'Alice',            "the joined row");
        is(\@names,                                      ['posts', 'users'], "aliases in join order");
        is($title,                                       'Hello',            "the raw data");
        is($orm->handle('posts')->first->field('views'), 1,                  "written through the component row");
    }

    # row
    {
        $orm->insert(users => {name => 'Bob'});

        my @rows  = $orm->handle('users')->left_join('posts')->all;
        my @quiet = grep { !defined $_->row('posts') } @rows;         # users with no posts

        is([map { $_->row('users')->field('name') } @quiet], ['Bob'], "a left join that matched nothing gives undef");
    }
};

done_testing;
