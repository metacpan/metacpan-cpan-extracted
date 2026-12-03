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

    # SYNOPSIS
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

    my $year = $signups->field('newest')->datetime_ref->year;    # MAX keeps the field's type

    is($count,                   3,       "a computed count");
    is($stat->field('top'),      3,       "a maximum");
    is($author->field('name'),   'Alice', "a grouped field follows its foreign key");
    is($signups->field('total'), 1,       "computed rows without a group");
    is($year,                    2024,    "MAX of a timestamp inflates");

    # table / set_row_data
    {
        my $table = $stat->table;         # undef
        my $obj   = $stat->qorm_table;    # undef

        is($obj, undef, "no table object");

        my $ok = eval { $stat->set_row_data({}); 1 };    # false

        is($table, undef, "no table");
        ok(!$ok, "set_row_data croaks");
    }

    # inflated_field / inflated_fields
    {
        my $newest = $signups->inflated_field('newest');    # through the DateTime type
        my ($total, $latest) = $signups->inflated_fields('total', 'newest');

        is($newest->datetime_ref->year,           2024,      "inflated_field inflates the column");
        is([$total, $latest->datetime_ref->year], [1, 2024], "inflated_fields");
    }

    # field / fields
    {
        my $count = $stat->field('posts');
        my ($posts, $top) = $stat->fields('posts', 'top');

        is([$count, $posts, $top], [3, 3, 3], "field and fields");
    }

    # raw_fields
    {
        my ($count, $when) = $signups->raw_fields('total', 'newest');    # $when is the timestamp text

        is($count, 1, "raw_fields");
        like($when, qr/^2024-02-03 04:05:06/, "the timestamp as the database sent it");
    }

    # follow_fk
    {
        my $bob = $orm->insert(users => {name => 'Bob'});
        $orm->insert(posts => {user_id => $bob->field('id'), title => 'Post 1'});

        use DBIx::QuickORM::Value qw/sql/;

        my $span = $orm->handle('posts')->group_by('title')->order_by('title')->fields({
            title  => 'title',
            first  => [min => 'user_id'],     # MIN and MAX keep user_id's foreign key
            last   => [max => 'user_id'],
            oldest => sql('MIN(user_id)'),    # raw SQL has no foreign key
        })->first;

        my $last   = $span->follow_fk('users', link => {last   => 'id'})->only;    # first and last both reach users
        my $oldest = $span->follow_fk('users', via  => {oldest => 'id'})->only;    # oldest has no key

        is($span->field('title'),  'Post 1', "the group");
        is($last->field('name'),   'Bob',    "link follows the column it names");
        is($oldest->field('name'), 'Alice',  "via follows a column with no key");
    }
};

done_testing;
