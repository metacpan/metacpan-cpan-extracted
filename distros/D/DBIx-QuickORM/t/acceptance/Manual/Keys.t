# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/Keys.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DateTime;

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

# KEYLESS TABLES AND VIEWS: the ORM class
my $class = <<'PERL';
package My::ORM;
use DBIx::QuickORM::DSL ':orm';

orm {
    table audit_log     => sub { pk 'user_id', 'logged_at' };
    view  popular_posts => sub { pk 'id' };
};

1;
PERL
eval "$class; 1" or die $@;

do_for_pg {
    my ($db) = @_;
    my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);
    $db->connect->do($EXTENDED_SCHEMA);

    {
        my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

        # KEY FORMS
        my $ann = $orm->insert(users => {name => 'Ann'});
        my $id  = $ann->field('id');

        my $row = $orm->find(users => $id);         # a value
        $row = $orm->find(users => [$id]);          # an arrayref, in the key's order
        $row = $orm->find(users => {id => $id});    # a hashref, other fields ignored
        $row = $orm->find(users => $ann);           # a row object, or its row data

        $orm->clear_cache(users => $id);            # clear_cache() and refresh_row() accept the same forms

        ref_is($row->row_data, $ann->row_data, "every form finds the held row");
        ok(!$ann->is_canon, "clear_cache takes a key");

        # MANY KEYS AT ONCE
        {
            my $other_id = $orm->insert(users => {name => 'Other'})->field('id');
            $orm->insert(posts => {user_id => $_, title => 'Many'}) for $other_id, $id, $other_id;

            my $users = $orm->handle('users')->find_many([$id, $other_id]);
            my $first = $users->[0];    # the row for $id, or undef if no row has that key

            # the author of each post, without one query for each post
            my @posts   = $orm->handle('posts')->all;
            my $authors = $orm->handle('users')->find_many([map { $_->field('user_id') } @posts]);
            my $name    = $authors->[0]->field('name');    # the author of $posts[0]

            is($first->field('name'), 'Ann', "find_many finds the first key");
            is([map { $_->field('id') } @$authors], [map { $_->field('user_id') } @posts], "and returns the rows in the order of the keys");
            is($name, $posts[0]->field('user_id') == $id ? 'Ann' : 'Other', "so the first author is the author of the first post");
            is($orm->handle('users')->find_many([0, $id])->[0], undef, "a key that no row has gives undef");
            $orm->handle('posts')->where({title => 'Many'})->delete;
        }

        # COMPOSITE KEYS
        my $post_id = $orm->insert(posts => {user_id => $id, title => 'Hello'})->field('id');

        my $tag = $orm->insert(post_tags => {post_id => $post_id, tag => 'perl'});

        $tag = $orm->find(post_tags => {post_id => $post_id, tag => 'perl'});
        $tag = $orm->find(post_tags => [$post_id, 'perl']);                     # post_id, then tag, in the declared order

        my $pk = $tag->pk;                                                      # {post_id => $post_id, tag => 'perl'}

        is($pk, {post_id => $post_id, tag => 'perl'}, "pk gives the key fields");
        like(dies { $orm->find(post_tags => $post_id) }, qr/compound primary key/, "a single value croaks for a composite key");

        # GENERATED KEYS
        my $post = $orm->insert(posts => {user_id => $id, title => 'Hello'});
        my $pid  = $post->field('id');                                          # filled by the database, read back

        like($pid, qr/^\d+$/, "the generated id is read back");

        like(dies { $orm->find(audit_log => 1) }, qr/has no primary key/, "a keyless table cannot be found by key");
    }

    # KEYLESS TABLES AND VIEWS
    my $id      = DBIx::QuickORM->new(connect => sub { $db->connect })->insert(users => {name    => 'Bob'})->field('id');
    my $post_id = DBIx::QuickORM->new(connect => sub { $db->connect })->insert(posts => {user_id => $id, title => 'Hit', views => 150})->field('id');

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        pks         => {
            audit_log     => ['user_id', 'logged_at'],    # a table with no primary key
            popular_posts => ['id'],                      # a view
        },
    );

    my $hit = $orm->find(popular_posts => $post_id);

    is($hit->field('title'), 'Hit', "pks keys a view");

    my $dsl = My::ORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
    );
    is($dsl->find(popular_posts => $post_id)->field('views'), 150, "so does pk in an ORM class");

    # TYPED KEYS
    use DateTime;

    # the $orm above, whose audit_log key is user_id and logged_at
    my $entry = $orm->insert(audit_log => {
        user_id   => $id,
        logged_at => '2024-01-02 03:04:05',
        action    => 'login',
    });

    # finds the row inserted above, since the DateTime and the text are the same key
    my $logged = DateTime->new(
        year   => 2024,
        month  => 1,
        day    => 2,
        hour   => 3,
        minute => 4,
        second => 5,
    );
    my $same   = $orm->find(audit_log => [$id, $logged]);

    ref_is($same->row_data, $entry->row_data, "a DateTime finds the row inserted with text");

    # TYPED KEYS: a UUID key in either case
    {
        my $sid     = '0190A4C2-7B3E-7C4D-8E5F-1A2B3C4D5E6F';
        my $session = $orm->insert(sessions => {id => $sid, user_id => $id});

        my $found = $orm->find(sessions => lc $sid);    # the row inserted above

        ref_is($found->row_data, $session->row_data, "a UUID key matches in either case");
    }

    # TYPED KEYS: the format hint
    {
        my @sent;
        my $guard = mock 'DBI::st' => (around => [execute => sub { my $orig = shift; push @sent => values %{$_[0]->{ParamValues} // {}}; $orig->(@_) }]);

        my $orm = DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            types       => {
                sessions => {
                    id => {
                        class  => 'UUID',
                        format => sub { "{$_[0]}" },
                    },
                },
            },
        );

        # sends '{0190a4c2-7b3e-7c4d-8e5f-1a2b3c4d5e6f}'
        my $found = $orm->find(sessions => '0190a4c2-7b3e-7c4d-8e5f-1a2b3c4d5e6f');

        ok($found,                                                                  "the formatted key finds the row");
        ok((grep { ($_ // '') eq '{0190a4c2-7b3e-7c4d-8e5f-1a2b3c4d5e6f}' } @sent), "format changes the text sent");
    }

    # GENERATED KEYS: a version 7 UUID
    {
        my $session = $orm->insert(sessions => {user_id => $id});
        my $sid     = $session->field('id');                        # '01a2334f-6fc3-7f70-...'

        like($sid, qr/^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-/, "the ORM generates a version 7 UUID");
    }

    # GENERATED KEYS: generate => 'none'
    my $err = dies {
        my $orm = DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            types       => {sessions => {id => {generate => 'none'}}},
        );

        $orm->insert(sessions => {user_id => $id});                 # croaks, since id cannot be NULL. SQLite stores the row with a NULL id instead
    };
    like($err, qr/null value in column "id"/, "generate => 'none' sends no key");

    $dsl->insert(audit_log => {user_id => $id, logged_at => '2024-01-03 00:00:00', action => 'logout'});
    is($dsl->find(audit_log => [$id, '2024-01-03 00:00:00'])->field('action'), 'logout', "pk keys a keyless table in an ORM class");
};

done_testing;
