# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs on_execute/;

do_for_all_dbs {
    my ($db, $set) = @_;

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE users (id INTEGER NOT NULL PRIMARY KEY, email VARCHAR(40) UNIQUE, name VARCHAR(20))");
    $dbh->do("CREATE TABLE posts (id INTEGER NOT NULL PRIMARY KEY, user_id INTEGER, email VARCHAR(40), FOREIGN KEY (user_id) REFERENCES users(id), FOREIGN KEY (email) REFERENCES users(email))");
    $dbh->do("CREATE TABLE pairs (a INTEGER NOT NULL, b INTEGER NOT NULL, name VARCHAR(20), PRIMARY KEY (a, b))");
    $dbh->do("CREATE TABLE notes (id INTEGER NOT NULL PRIMARY KEY, pa INTEGER, pb INTEGER, FOREIGN KEY (pa, pb) REFERENCES pairs(a, b))");
    $dbh->do("CREATE TABLE uusers (id CHAR(36) NOT NULL PRIMARY KEY, name VARCHAR(20))");
    $dbh->do("CREATE TABLE uposts (id INTEGER NOT NULL PRIMARY KEY, user_id CHAR(36), FOREIGN KEY (user_id) REFERENCES uusers(id))");

    my $selects = sub {
        my ($code) = @_;
        my $n      = 0;
        my $guard  = on_execute { $n++ if $_[0] =~ m/^\s*SELECT\b/i };
        my @out    = $code->();
        return ($n, @out);
    };

    my $setup = sub {
        my $orm = shift;
        $orm->insert(users => {id => $_, email => "u$_\@x", name => "u$_"}) for 1, 2;
        $orm->insert(posts => {id => 1, user_id => 1, email => 'u1@x'});
        $orm->insert(posts => {id => 2, user_id => undef});
        $orm->insert(pairs => {a  => 1, b  => 2, name => 'p'});
        $orm->insert(notes => {id => 1, pa => 1, pb   => 2});
        return $orm;
    };

    my $orm  = $setup->(DBIx::QuickORM->new(dbh => $dbh));
    my $post = $orm->find(posts => 1);

    subtest hit_and_miss => sub {
        my ($n, $user) = $selects->(sub { $post->follow_fk('users', link => {user_id => 'id'})->only });
        is($n, 1, "Nothing holds the user: the follow queries");
        is($user->field('name'), 'u1');

        ($n, my $again) = $selects->(sub { $post->follow_fk('users', link => {user_id => 'id'})->only });
        is($n, 0, "A held user answers from the row cache");
        ref_is($again->row_data, $user->row_data, "with the canonical copy");
        ($n) = $selects->(sub { $post->follow_fk('users', link => {user_id => 'id'})->one });
        is($n, 0, "one() too");

        undef $user;
        undef $again;
        ($n) = $selects->(sub { $post->follow_fk('users', link => {user_id => 'id'})->only });
        is($n, 1, "Once no row holds it, the follow queries again");
    };

    subtest only_by_primary_key => sub {
        my $held = $orm->find(users => 1);
        my ($n) = $selects->(sub { $post->follow_fk('users', link => {email => 'email'})->only });
        is($n, 1, "A follow to a unique key that is not the primary key queries");

        ($n, my $data) = $selects->(sub { $post->follow_fk('users', link => {user_id => 'id'})->data_only->only });
        is($n, 0, "data_only() still answers from the cache");
        ref_is_not($data, $held->row_data, "with a copy of the row data");
        is($data->{name}, 'u1');

        for my $mod ([and => {name => 'u1'}], [fields => ['name']], [order_by => 'id'], [no_cache => ()]) {
            my ($m, @args) = @$mod;
            ($n) = $selects->(sub { $post->follow_fk('users', link => {user_id => 'id'})->$m(@args)->only });
            is($n, 1, "A follow narrowed by $m() queries");
        }

        undef $held;
        my $slim = $orm->handle('users')->fields(['name'])->where({id => 1})->only;
        ok(!exists $slim->row_data->{email}, "The held copy lacks a default field");
        ($n, my $full) = $selects->(sub { $post->follow_fk('users', link => {user_id => 'id'})->only });
        is($n,                    1,      "so the follow queries, as find() would");
        is($full->field('email'), 'u1@x', "and returns the full row");

        my $obj = bless({v => 1}, 'FollowFKCache::Num');
        ($n, my $by_obj) = $selects->(sub { $orm->follow_fk(posts => {id => 9, user_id => $obj}, 'users', link => {user_id => 'id'})->only });
        is($n,                   1, "A reference value in hand-built data queries, as before");
        is($by_obj->field('id'), 1, "and finds the row");

        ($n, my $missing) = $selects->(sub { $orm->follow_fk(posts => {id => 9, user_id => 99}, 'users', link => {user_id => 'id'})->only });
        is($n,       1,     "A link to a parent that does not exist queries");
        is($missing, undef, "and finds nothing");

    };

    subtest null_link => sub {
        my $orphan = $orm->find(posts => 2);
        my $h      = $orphan->follow_fk('users', link => {user_id => 'id'});
        is($h->state, 'single', "A NULL link gives the same handle");

        my ($n, @found) = $selects->(sub { ($h->only, $h->one, $h->first, $h->all, $h->iter->next, $h->ignore_cache->only, $h->data_only->all) });
        is([$n, grep { defined } @found], [0], "that finds nothing and sends no query");
        ($n, @found) = $selects->(sub { $orphan->follow_fk('users', link => {email => 'email'})->all });
        is([$n, @found], [0], "nor for a link to a unique key");
        ($n, @found) = $selects->(sub { $orm->follow_fk(notes => {id => 9, pa => 1, pb => undef}, 'pairs')->all });
        is([$n, @found], [0], "nor when one field of a key is NULL");
        ($n, @found) = $selects->(sub { $orm->follow_fk(users => {id => undef}, 'posts', link => {id => 'user_id'})->all });
        is([$n, @found], [0], "nor for a link to many rows, although a post has no user");

        ($n, @found) = $selects->(sub { ($h->count, $h->and({name => 'u1'})->all) });
        is([$n, @found],              [2, 0], "count() and a changed handle query, and find nothing");
        is($h->update({name => 'x'}), 0,      "and a write through the handle changes nothing");
    };

    subtest cache_off => sub {
        my $held = $orm->find(users => 1);
        $dbh->do("UPDATE users SET name = 'changed' WHERE id = 1");
        my ($n, $user) = $selects->(sub { $post->follow_fk('users', link => {user_id => 'id'})->only });
        is($n,                   0,    "The cache answers, as find() does");
        is($user->field('name'), 'u1', "with the held data, as find() gives");

        my $fresh = $orm->find(users => 1, cache => 0);
        is($fresh->field('name'),                                                     'changed', "find() with cache => 0 reads the change");
        is($post->follow_fk('users', link => {user_id => 'id'})->only->field('name'), 'changed', "and the follow then returns the copy find() replaced");
        $dbh->do("UPDATE users SET name = 'u1' WHERE id = 1");
        $orm->find(users => 1, cache => 0);
    };

    subtest composite => sub {
        my $note = $orm->find(notes => 1);
        my ($n, $pair) = $selects->(sub { $note->follow_fk('pairs')->only });
        is($n, 1, "A composite key queries when nothing holds the row");
        ($n, my $again) = $selects->(sub { $note->follow_fk('pairs')->only });
        is($n, 0, "and answers from the cache when the row is held");
        ref_is($again->row_data, $pair->row_data, "with the canonical copy");
    };

    subtest transactions => sub {
        my $outside = $orm->find(users => 2);
        my $p2      = $orm->insert(posts => {id => 3, user_id => 2});
        $orm->txn(sub {
            my ($n, $user) = $selects->(sub { $p2->follow_fk('users', link => {user_id => 'id'})->only });
            is($n, 1, "A row read before the transaction is not canonical inside it: the follow queries");
            ($n) = $selects->(sub { $p2->follow_fk('users', link => {user_id => 'id'})->only });
            is($n, 0, "then the copy the transaction read answers");
            $_[0]->rollback;
        });

        my ($n) = $selects->(sub { $p2->follow_fk('users', link => {user_id => 'id'})->only });
        ok(!$outside->is_canon, "After a rollback the copy read before the transaction is not canonical");
        is($n, 1, "so the follow queries");
        my $found = $orm->find(users => 2);
        my $user  = $p2->follow_fk('users', link => {user_id => 'id'})->only;
        ref_is($user->row_data, $found->row_data, "the same canonical copy as find()");
        $p2->delete;
    };

    subtest retain_cache => sub {
        my $keep = DBIx::QuickORM->new(dbh => $db->connect, retain_cache => 1);
        $keep->find(users => 1);    # loaded and dropped, but retained
        my ($n) = $selects->(sub { $keep->find(posts => 1)->follow_fk('users', link => {user_id => 'id'})->only });
        is($n, 1, "Only the post is read: the user loaded earlier is retained");
    };

    subtest typed_key => sub {
        my $typed = DBIx::QuickORM->new(dbh => $db->connect, types => {uusers => {id => 'UUID'}, uposts => {user_id => 'UUID'}});
        my $uuid  = '0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b';
        $typed->insert(uusers => {id => $uuid, name => 'typed'});
        $typed->insert(uposts => {id => 1, user_id => $uuid});

        my $up = $typed->find(uposts => 1);
        my ($n, $user) = $selects->(sub { $up->follow_fk('uusers')->only });
        is($n, 1, "A typed key queries when nothing holds the row");
        ($n, my $again) = $selects->(sub { $up->follow_fk('uusers')->only });
        is($n, 0, "and answers from the cache when the row is held");
        ref_is($again->row_data, $user->row_data, "with the canonical copy");
        undef $user;
        undef $again;

        my $slim    = $typed->handle('uusers')->fields(['id'])->where({id => $uuid})->only;
        my $by_hand = $typed->follow_fk(uposts => {id => 9, user_id => uc $uuid}, 'uusers')->only;
        is($by_hand->field('name'), 'typed', "Hand-built data with a typed key in Perl form finds the row through the query");
        ok($slim->is_canon, "and leaves the held copy canonical");

        my $full = $typed->find(uusers => $uuid);
        my ($m, $re_read) = $selects->(sub { $typed->follow_fk(uposts => {id => 1}, 'uusers')->only });
        is($m, 0, "Hand-built data without the link field gets the held post, then the held user, from the cache");
        ref_is($re_read->row_data, $full->row_data, "as the canonical copy");
    };

    for my $lookup (qw/Scoped Unchecked/) {
        subtest $lookup => sub {
            my $plain = DBIx::QuickORM->new(dbh => $db->connect, lookup => $lookup);
            my $p     = $plain->find(posts => 1);
            my $held  = $p->follow_fk('users', link => {user_id => 'id'})->only;
            my ($n, $user) = $selects->(sub { $p->follow_fk('users', link => {user_id => 'id'})->only });
            is($n,                   1,    "$lookup keeps no cache: the follow queries");
            is($user->field('name'), 'u1', "and finds the row");
        };
    }

    $dbh->do("DROP TABLE uposts");
    $dbh->do("DROP TABLE uusers");
    $dbh->do("DROP TABLE notes");
    $dbh->do("DROP TABLE pairs");
    $dbh->do("DROP TABLE posts");
    $dbh->do("DROP TABLE users");
};

{

    package FollowFKCache::Num;
    use overload '""' => sub { $_[0]->{v} }, fallback => 1;
}

done_testing;
