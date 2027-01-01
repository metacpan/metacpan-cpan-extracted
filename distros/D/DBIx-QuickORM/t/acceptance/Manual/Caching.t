# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/Caching.pm. Whenever an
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

    my $id      = $orm->insert(users => {name    => 'Ann'})->field('id');
    my $post_id = $orm->insert(posts => {user_id => $id, title => 'Hello'})->field('id');

    # ONE COPY PER ROW
    my $one = $orm->find(users => $id);
    my $two = $orm->handle('users')->where({id => $id})->only;

    my $shared = $one->row_data == $two->row_data;    # true: one copy

    $one->update({name => 'Ann B'});
    my $stale = $two->is_canon;                       # false: $one's write replaced the canonical copy
    my $name  = $two->field('name');                  # 'Ann': the data $two read

    my $ok = eval { $two->update({email => 'b@example.com'}); 1 };    # croaks: $two is stale

    $two->refresh;                                                    # canonical again
    $two->update({email => 'b@example.com'});

    ok($shared, "two row objects for one row share its data");
    ok(!$stale, "a write through one leaves the other stale");
    is($name, 'Ann', "which still reads its data");
    ok(!$ok, "writing through it croaks");
    is($orm->find(users => $id, cache => 0)->field('email'), 'b@example.com', "the write after refresh goes through");

    # ENFORCE_CANON
    $one->refresh;
    $two->update({email => 'c@example.com'}, enforce_canon => 0);     # by primary key alone

    my $lax = DBIx::QuickORM->new(
        credentials   => \%credentials,
        enforce_canon => 0,                                           # for every write outside a transaction
    );

    is($orm->find(users => $id, cache => 0)->field('email'), 'c@example.com', "writes with enforce_canon => 0");
    my $lax_row = $lax->find(users => $id);
    $lax->clear_cache;
    ok(lives { $lax_row->update({name => 'Ann E'}) }, "an ORM with enforce_canon => 0 writes stale rows");

    # READS
    $one->refresh;
    my $queries = 0;
    my $watch   = on_execute { $queries++ if $_[0] =~ m/^SELECT/ };

    my $ann   = $orm->find(users => $id);
    my $again = $orm->find(users => $id);                # no query: the row is in the cache
    my $fresh = $orm->find(users => $id, cache => 0);    # reads the database

    my $users = $orm->handle('users')->ignore_cache;
    my $now   = $users->find($id);                       # so does every find on this handle

    is($queries, 2, "only find with cache => 0, or on an ignore_cache handle, reads the database");
    ref_is($again->row_data, $ann->row_data, "the second find returns the canonical copy");
    ref_is($fresh->row_data, $ann->row_data, "and so does the read when the data matches");

    $db->connect->do("UPDATE users SET name = 'Changed' WHERE id = $id");    # another process

    my $changed = $orm->find(users => $id, cache => 0);                      # new data: the new canonical copy
    my $old     = $ann->is_canon;                                            # false
    $ann->refresh;                                                           # true again

    is($changed->field('name'), 'Changed', "a read finding changed data");
    ok(!$old,          "makes the old copy stale");
    ok($ann->is_canon, "refresh makes the row canonical again");

    $queries = 0;
    my $apart = $orm->handle('users')->no_cache;
    my @rows  = $apart->all;                                                 # not canonical, and the cache does not change
    my $row   = $apart->where({id => $id})->one;                             # the same for one row

    ok(!$rows[0]->is_canon, "a no_cache handle's rows are not canonical");
    ok(!$row->is_canon,     "nor is the one row");
    ok($ann->is_canon,      "and the canonical copy stays");
    is($queries, 2, "both read the database");
    undef $watch;

    # FIELDS LEFT OUT OF A SELECT
    {
        my $full = $orm->find(users => $id);                                             # every field
        my $slim = $orm->handle('users')->fields(['name'])->where({id => $id})->only;    # fewer fields

        my $canon = $full->is_canon;                                                     # false: $slim's read replaced the canonical copy

        my $refused = !eval { $full->update({name => 'Ann F'}); 1 };                     # true: the row is stale

        $full->refresh;                                                                  # canonical again, prefs included
        $full->update({name => 'Ann F'});

        ok(!$canon,                         "a read lacking a field replaces the canonical copy");
        ok($refused,                        "so a write through the earlier row croaks");
        ok(exists $full->row_data->{prefs}, "refresh keeps the row's fields");
        is($full->field('name'), 'Ann F', "and the write goes through");
    }

    # WHY A ROW IS NOT CANONICAL
    {
        my $line = __LINE__ + 7;                                                         # the line of the narrower read below
        my $orm  = DBIx::QuickORM->new(
            credentials => \%credentials,
            debug       => 1,                                                            # record which call makes a row stale
        );

        my $full = $orm->find(users => $id);
        my $slim = $orm->handle('users')->fields(['name'])->where({id => $id})->only;

        my $why = $full->canon_status;
        # {cause => 'replaced', by => ['main', 'app.pl', 7, 'DBIx::QuickORM::Handle::only']}

        eval { $full->update({name => 'Ann F'}) };
        # $@: The row data for 'users' is no longer canonical: ... Last replaced by
        # DBIx::QuickORM::Handle::only call in app.pl at line 7. Refresh the row ...
        my $err = $@;

        is($why, {cause => 'replaced', by => ['main', __FILE__, $line, 'DBIx::QuickORM::Handle::only']}, "canon_status names the cause and the call");
        like($err, qr/Last replaced by DBIx::QuickORM::Handle::only call in \Q${\__FILE__}\E at line $line\./, "the croak names them too");
    }

    # HOW LONG ROWS STAY IN CACHE
    {
        my $tmp_id = $orm->insert(users => {name => 'Tmp'})->field('id');     # the row object is gone at once
        my $held   = $orm->refresh_row(users => {id => $tmp_id}, db => 0);    # undef: nothing holds it

        my $keeper = DBIx::QuickORM->new(
            credentials  => \%credentials,
            retain_cache => 1,
        );

        my $kept_id = $keeper->insert(users => {name => 'Kept'})->field('id');
        my $kept    = $keeper->refresh_row(users => {id => $kept_id}, db => 0);    # in cache until you call clear_cache()

        is($held,                undef,  "by default a row nothing holds is let go");
        is($kept->field('name'), 'Kept', "retain_cache keeps it");
    }

    # CACHE HITS
    {
        my $orm     = DBIx::QuickORM->new(credentials => \%credentials);
        my @queries = ();
        my $watch   = on_execute { push @queries => $_[0] =~ m/\bFROM\s+"?(\w+)/ if $_[0] =~ m/^SELECT/ };

        my $ann  = $orm->find(users => $id);                                       # a query
        my $same = $orm->find(users => $id);                                       # a hit: $ann holds the canonical copy

        my $post   = $orm->find(posts => $post_id);
        my $author = $post->follow_fk('users')->only;                              # a hit too: the link is the user's primary key

        undef $_ for $ann, $same, $author;
        my $back = $orm->find(users => $id);                                       # a query: nothing kept the copy in cache

        is(\@queries, [qw/users posts users/], "the second find and the follow are hits");
        undef $watch;
    }

    # CLEAR_CACHE
    {
        $ann->refresh;
        $orm->clear_cache(users => $id);                                           # one row, with the key in any form find takes
        $orm->clear_cache('users');                                                # one table
        $orm->clear_cache;                                                         # everything

        my $current = $ann->is_canon;                                              # false until refreshed

        my $post = $orm->find(posts => $post_id);
        $orm->handle('posts')->where({views => 0})->update({views => 1});          # a bulk write drops the table's copies
        my $dropped = $post->is_canon;                                             # false

        my $temp = $orm->insert(
            posts => {
                user_id => $ann->field('id'),
                title   => 'Temp',
            },
        );
        $orm->handle('posts')->where({title => 'Temp'})->delete(mark_deleted => 1);
        my $deleted = $temp->was_deleted;                                          # true: mark_deleted marks the cached rows it deleted

        ok(!$current, "clear_cache drops the canonical copy");
        ok(!$dropped, "a bulk update drops the table's canonical copies");
        ok($deleted,  "mark_deleted marks the deleted rows");
    }

    # LOOKUP TABLES
    {
        my $plain = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Scoped');

        my $one  = $plain->find(users => $id);
        my $two  = $plain->find(users => $id);                                     # new row data: nothing is cached
        my $both = $one->is_canon && $two->is_canon;                               # true outside a transaction

        ok($one->row_data != $two->row_data, "Scoped gives new row data for each read");
        ok($both,                            "and every copy is canonical outside a transaction");
    }
};

done_testing;
