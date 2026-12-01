# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/AggregateRow.pm. Whenever an example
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

    my $id = $orm->insert(users => {name => 'Alice', created => '2024-02-03 04:05:06'})->field('id');
    $orm->insert(posts => {user_id => $id, title => "Post $_", views => $_}) for 1 .. 3;

    use DBIx::QuickORM::Value qw/sql/;

    my $stat = $orm->handle('posts')->group_by('user_id')->fields({
        user_id => 'user_id',
        posts   => [count => '*'],
        top     => [max   => 'views'],
    })->first;

    my $count  = $stat->field('posts');
    my $author = $stat->follow_fk('users')->only;    # user_id keeps its foreign key

    my $signups = $orm->handle('users')->fields({
        total  => sql('COUNT(*)'),
        newest => [max => 'created'],
    })->only;

    my $year = $signups->field('newest')->datetime_ref->year;    # MAX keeps the field's type: a DateTime

    is($count,                  3,       "a computed count");
    is($stat->field('top'),      3,       "a maximum");
    is($author->field('name'),   'Alice', "a grouped field follows its foreign key");
    is($signups->field('total'), 1,       "computed rows without a group");
    is($year,                    2024,    "MAX of a timestamp inflates");

    # inflated_field / inflated_fields
    {
        # $signups from the SYNOPSIS
        my $newest = $signups->inflated_field('newest');                      # through the DateTime type
        my ($total, $latest) = $signups->inflated_fields('total', 'newest');
        my @same = $signups->inflated_fields(['total', 'newest']);

        is($newest->datetime_ref->year,  2024, "inflated_field inflates the column");
        is($total,                       1,    "inflated_fields");
        is($latest->datetime_ref->year,  2024, "inflated_fields inflates each column");
        is([$same[0], $same[1]->datetime_ref->year], [1, 2024], "with an arrayref");
    }

    # raw_fields
    {
        my ($count, $when) = $signups->raw_fields('total', 'newest');    # $when is the timestamp text
        my @raw = $signups->raw_fields(['total', 'newest']);

        is($count, 1, "raw_fields");
        like($when, qr/^2024-02-03 04:05:06/, "the timestamp as the database sent it");
        is(\@raw, [$count, $when], "with an arrayref");
    }

    # follow_fk
    {
        my $bob = $orm->insert(users => {name => 'Bob'});
        $orm->insert(posts => {user_id => $bob->field('id'), title => 'Post 1'});

        use DBIx::QuickORM::Value qw/sql/;

        my $span = $orm->handle('posts')
            ->group_by('title')
            ->order_by('title')
            ->fields({
                title  => 'title',
                first  => [min => 'user_id'],     # MIN and MAX keep user_id's facts, its key included
                last   => [max => 'user_id'],
                oldest => sql('MIN(user_id)'),    # the ORM cannot read SQL, so this has no key
            })
            ->first;

        my $last   = $span->follow_fk('users', link => {last => 'id'})->only;    # first and last both reach users: name one
        my $oldest = $span->follow_fk('users', via => {oldest => 'id'})->only;   # oldest has no key: say where it points

        is($span->field('title'),  'Post 1', "the group");
        is($last->field('name'),   'Bob',    "link follows the column it names");
        is($oldest->field('name'), 'Alice',  "via follows a column with no key");
    }
};

done_testing;
