# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the DBIx::QuickORM code examples in lib/DBIx/QuickORM/Manual/DBIC.pm.
# Whenever an example there changes, change its copy here to match: t/acceptance/Examples.t fails
# while any example has no copy in an example test. The DBIx::Class examples on that page are not
# run (DBIx::Class is not a dependency). t/acceptance/Examples.t lists them in %SKIP.
use Test2::V0;

use lib 't/lib';

use DBI;
use File::Path qw/make_path/;
use File::Temp qw/tempdir/;

# The ROW METHODS section's DSL modules, written where Perl finds them, since an ORM class finds its
# table classes on disk.
my $LIB;

BEGIN {
    $LIB = tempdir(CLEANUP => 1);
    my %modules = (
        'My/Blog.pm' => <<'PERL',
package My::Blog;
use DBIx::QuickORM::DSL ':orm';

orm { tables 'My::Tables' };

1;
PERL
        'My/Tables/Users.pm' => <<'PERL',
package My::Tables::Users;
use DBIx::QuickORM::DSL qw/:table :row/;

table 'users';
row { parent };

sub display_name {
    my $self = shift;
    return $self->field('name') . ' <' . $self->field('email') . '>';
}

1;
PERL
    );

    for my $file (sort keys %modules) {
        make_path("$LIB/" . ($file =~ s{/[^/]+$}{}r));
        open(my $fh, '>', "$LIB/$file") or die "Could not write $file: $!";
        print $fh $modules{$file};
        close($fh);
    }
}

use lib $LIB;

use DBIx::QuickORM;
use DateTime;
use DBIx::QuickORM::Test::Examples;

# SCHEMA BUILDING: My::ORM from DBIx::QuickORM::Manual::DocSchema.
{

    package My::ORM;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        enum post_status => [qw/draft published/];

        table users => schema {
            column id      => sub { db_type 'integer';      primary_key; identity };
            column uuid    => sub { type 'UUID';            unique };
            column name    => sub { db_type 'text';         not_null };
            column email   => sub { db_type 'varchar(255)'; unique };
            column prefs   => sub { type 'JSON' };
            column created => sub { type 'DateTime'; not_null; default \'CURRENT_TIMESTAMP' };
        };

        table posts => schema {
            column id      => {db_type => 'integer',     primary_key => 1, identity   => 1};
            column user_id => {db_type => 'integer',     not_null    => 1, references => ['users', 'id'], indexed => 1};
            column title   => {db_type => 'text',        not_null    => 1};
            column status  => {enum    => 'post_status', not_null    => 1, default => 'draft'};
            column views   => {db_type => 'integer',     not_null    => 1, default => 0};
        };
    };
}

do_for_pg {
    my ($db) = @_;
    my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);

    $db->connect->do($EXTENDED_SCHEMA);

    # DEFINING THE SCHEMA
    # scans the tables, fields, keys, and types
    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
    );

    my $alice = $orm->insert(users => {
        name  => 'Alice',
        email => 'alice@example.com',
        prefs => {theme => 'dark'},
    });
    my $post = $orm->insert(
        posts => {
            user_id => $alice->field('id'),
            title   => 'Hello',
        },
    );

    my $author = $post->follow_fk('users')->only;                 # a scanned foreign key
    my $year   = $alice->field('created')->datetime_ref->year;    # a lazy DateTime, from the field's type

    is($author->field('name'), 'Alice', "the scanned foreign key links the post to its author");
    like($year, qr/^\d{4}$/, "the timestamp column inflates to a DateTime");

    {
        my $comment = $orm->insert(
            comments => {
                post_id => $post->field('id'),
                user_id => $alice->field('id'),
                body    => 'Nice post',
            },
        );
        my $by = $comment->follow_fk('users', via => {user_id => 'id'})->only;                     # for this call

        my $linked = DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            fks         => {comments => {users => [{user_id => 'id'}]}},                              # for every call
        );

        my @said = $linked->find(users => $alice->field('id'))->follow_fk('comments')->all;

        is($by->field('name'),                'Alice',       "via follows a key nobody declared");
        is([map { $_->field('body') } @said], ['Nice post'], "a key given with fks is followed like a scanned one");
        $orm->handle('comments')->delete;
    }

    my $id = $alice->field('id');

    # CONNECTING
    {
        my $dbh = $db->connect;

        my $orm = DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
        );
        $orm = DBIx::QuickORM->new(connect => sub { DBI->connect($dsn, $user, $pass, {RaiseError => 1}) });
        $orm = DBIx::QuickORM->new(dbh     => $dbh);                                                          # a handle you already have

        ref_is($orm->connection->dbh, $dbh, "the dbh form uses the handle it was given");
    }

    # CREATE, READ, UPDATE, DELETE
    {
        my $alice = $orm->insert(users => {name => 'Alice'});
        my $found = $orm->find(users => $alice->field('id'));
        my $bob   = $orm->handle('users')->where({email => 'bob@example.com'})->only;

        my $name = $alice->field('name');
        $alice->update({name => 'Alice Smith'});                                                              # written now
        $alice->refresh;
        $alice->delete;

        my $carol = $orm->find_or_insert(
            users => {
                name  => 'Carol',
                email => 'carol@example.com',
            },
            by    => ['email'],
        );

        my $draft = $orm->vivify(users => {name => 'Draft'});                                                 # not in the database yet
        $draft->modify({email => 'draft@example.com'});
        $draft->insert;
        my $stored = $draft->is_in_db;                                                                        # true

        is($found->field('name'),                                        'Alice',             "find looks the row up by primary key");
        is($bob,                                                         undef,               "only is undef when nothing matches");
        is($name,                                                        'Alice',             "field reads a field");
        is($orm->handle('users')->where({name => 'Alice Smith'})->count, 0,                   "update wrote at once, and delete removed the row");
        is($carol->field('email'),                                       'carol@example.com', "find_or_insert inserts");
        is($stored,                                                      1,                   "a vivified row is in the database once inserted");
        like(dies { $orm->handle('users')->only }, qr/found more than one row/, "only croaks on more than one row");
        $_->delete for $carol, $draft;
    }

    # ACCESSORS
    {
        my $post_id = $post->field('id');

        my $app = DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            generate_row_classes => {
                namespace => 'My::Gen',
                accessors => 1,
            },
        );

        my $post  = $app->find(posts => $post_id);
        my $title = $post->title;
        $post->title(set => 'Hi');                       # writes at once
        my $name  = $post->user->name;                   # through the foreign key posts.user_id
        my @posts = $post->user->posts_via_user->all;    # posts_via_user() returns a handle

        is($title,                                                    'Hello',    "an accessor reads a field");
        is($orm->find(posts => $post_id, cache => 0)->field('title'), 'Hi',       "set wrote it at once");
        is($name,                                                     'Alice',    "a foreign key has an accessor");
        is([map { $_->id } @posts],                                   [$post_id], "and the table it points at has one for the way back");
        like(dies { $post->title('Hi') }, qr/title\(\) takes options, such as set => \$value, not a lone value/, "a lone value croaks");
        $post->title(set => 'Hello');
    }
    $post->refresh;

    # QUERIES
    $orm->insert_many(posts => [map { {user_id => $id, title => "Hello $_", views => $_ + 5} } 1 .. 25]);
    {
        my $h = $orm->handle('posts')->where({views => {'>' => 5}})->order_by({-desc => 'views'})->limit(10)->offset(20);

        my $hellos = $h->and({title => {-like => 'Hello%'}});    # and() adds to the condition, where() replaces it

        my $count = $h->count;                                   # ignores limit and offset, and counts every matching row
        my @all   = $h->all;
        while (my $post = $h->next) {
            my $title = $post->field('title');
        }
        my $first = $h->one;
        my $it    = $h->iter;                                    # a second position over the same rows

        # a custom ResultSet method is a sub. and() croaks unless the handle has a condition
        sub popular { $_[0]->and({views => {'>' => 5}}) }
        my $n = popular($hellos)->count;

        # SQL you write
        use DBIx::QuickORM::Value qw/sql/;
        my $titled = $h->and("title <> ''");
        my $hello  = $h->and(sql('lower(title) LIKE ?', 'hello%'));

        is($count,                            25,               "count counts every match, ignoring limit and offset");
        is([map { $_->field('views') } @all], [10, 9, 8, 7, 6], "limit and offset page the ordered rows");
        is($first->field('views'),            10,               "first is the first row of the page");
        is($it->next->field('views'),         10,               "iter starts at the first row");
        is($hellos->count,                    25,               "and() keeps the first condition");
        is($n,                                25,               "a sub narrows the handle it is given");
        is($titled->count,                    25,               "a plain string is SQL as written");
        is($hello->count,                     25,               "sql() takes binds");
    }

    # Arrays and handles in where()
    {
        my @some = $orm->handle('posts')->where({id => [1, 2, 3]})->all;    # "id" IN ( ?, ?, ? )

        my $alice = $orm->handle('users')->where({name => 'Alice'})->fields(['id']);
        my @hers  = $orm->handle('posts')->where({user_id => $alice})->all;    # "user_id" IN ( SELECT "id" FROM "users" ... )

        is([sort map { $_->field('id') } @some], [1, 2, 3], "an arrayref is IN");
        is(scalar(@hers),                        26,        "a handle is a subquery");
    }

    # LITERAL SQL
    {
        my $post_id = $orm->insert(posts => {user_id => $id, title => 'Literal'})->field('id');

        use DBIx::QuickORM::Value qw/sql/;

        my $ida = $orm->insert(
            users => {
                name    => 'Ida',
                created => sql('CURRENT_TIMESTAMP'),
            },
        );
        $orm->handle('posts')->where({id => $post_id})->update({views => sql('views + ?', 2)});

        like($ida->field('created')->datetime_ref->year, qr/^\d{4}$/, "sql() is sent as SQL in an insert");
        is($orm->find(posts => $post_id, cache => 0)->field('views'), 2, "and in an update, with binds");
        $orm->handle('posts')->where({id => $post_id})->delete;
        $ida->delete;
    }

    # PLAIN HASHREFS
    {
        my @data  = $orm->handle('posts')->data_only->all;    # copies of the row cache's hashrefs
        my @bare  = $orm->handle('posts')->bare->all;         # hashrefs that are never put in the row cache
        my $title = $data[0]->{title};

        ref_ok($data[0], 'HASH', "data_only gives hashrefs");
        ref_ok($bare[0], 'HASH', "so does bare");
        like($title, qr/^Hello/, "with the row's data");
    }

    # RELATIONSHIPS
    {
        my $author = $post->follow_fk('users')->only;
        my @posts  = $author->follow_fk('posts')->all;
        my $h      = $author->follow_fk('posts');                                        # a handle
        my $busy   = $h->and({views => {'>' => 5}})->count;
        my $new    = $author->insert_fk('posts', {title => 'New'});                      # user_id is filled in
        $author->insert_many_fk('posts', {title => 'A'}, {title => 'B'});

        is($new->field('user_id'), $author->field('id'), "insert_fk links the new post to the author");
        my @more = $orm->handle('posts')->where({title => ['A', 'B']})->all;
        is([map { $_->field('user_id') } @more], [($author->field('id')) x 2], "insert_many_fk inserts several");
        is(scalar(@posts),         26,                   "follow_fk reaches every post of the author");
        is($busy,                  25,                   "which and() narrows");
        $_->delete for $new, @more;
    }

    # JOINS AND PREFETCH
    {
        my @pairs = $orm->handle('posts')->join('users')->where({'users.name' => 'Alice'})->order_by('posts.id')->all;

        for my $pair (@pairs) {
            my $title  = $pair->row('posts')->field('title');
            my $author = $pair->row('users')->field('name');
        }

        is(scalar(@pairs),                          26,      "one join row per post");
        is($pairs[0]->row('posts')->field('title'), 'Hello', "each with its post");
        ref_is($pairs[0]->row('users'), $pairs[1]->row('users'), "the same user row object in every row");
    }

    # INFLATION
    {
        my $year  = $alice->field('created')->datetime_ref->year;    # a lazy DateTime
        my $theme = $alice->field('prefs')->{theme};                 # JSON as Perl data
        my $text  = $alice->raw_field('created');                    # as the database returned it

        my $plain = DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            types       => {users => {prefs => undef}},                     # prefs stays text
        );

            use DateTime;

            my $since  = DateTime->now->subtract(days => 7);
            my @recent = $orm->handle('users')->where({created => {'>' => $since}})->all;    # deflated to the column's format

            my $newest = $orm->handle('users')->fields({newest => [max => 'created']})->one;
            my $when   = $newest->field('newest')->datetime_ref;    # max() keeps the field's type

            # a value inside the JSON needs SQL, here for PostgreSQL
            use DBIx::QuickORM::Value qw/sql/;
            my @dark = $orm->handle('users')->where(sql("prefs->>'theme' = ?", 'dark'))->all;

        is([map { $_->field('name') } @dark], ['Alice'], "SQL finds a value inside the JSON");
        like(dies { $orm->handle('users')->where({prefs => {theme => 'dark'}})->all }, qr/syntax error/, "a hashref for a JSON field is a syntax error");
        is([map { $_->field('name') } $orm->handle('users')->where({prefs => ['1', '{"theme":"dark"}']})->all], ['Alice'], "and an arrayref is a list of values");
        ok(scalar(@recent), "a DateTime works in where()");
        isa_ok($when, ['DateTime'], "max() keeps the timestamp type");

        like($year, qr/^\d{4}$/, "created inflates to a DateTime");
        is($theme, 'dark', "prefs inflates to Perl data");
        like($text,                                      qr/^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d/, "raw_field gives the database's text");
        like($plain->find(users => $id)->field('prefs'), qr/^\{.*"theme".*\}$/,               "with the type removed, prefs is JSON text");
    }

    # TRANSACTIONS
    {
        $orm->txn(sub {
            $orm->insert(users => {name => 'Dave'});
        });    # commits on return, rolls back and rethrows on an exception

        my $txn = $orm->txn;
        $orm->insert(users => {name => 'Eve'});
        $txn->commit;    # rolled back, with a warning, if it goes out of scope first

        is($orm->handle('users')->where({name => ['Dave', 'Eve']})->count, 2, "both forms committed");
        like(
            dies {
                $orm->txn(sub { $orm->insert(users => {name => 'Oops'}); die "boom\n" })
            },
            qr/^boom$/,
            "an exception in the block is rethrown"
        );
        is($orm->handle('users')->where({name => 'Oops'})->count, 0, "after rolling back");
        like(warnings { my $dropped = $orm->txn; $orm->insert(users => {name => 'Dropped'}) }, [match qr/rolled back/], "an unfinished transaction object warns");
    }

    # BULK WRITES
    {
        $orm->insert_many(users => [{name => 'Fay'}, {name => 'Gus'}]);    # in void context, nothing is read back
        my $changed = $orm->handle('posts')->where({views => 0})->update({views => 1});
        my $removed = $orm->handle('posts')->where({views => {'<' => 0}})->delete;

        is($orm->handle('users')->where({name => ['Fay', 'Gus']})->count, 2,      "a void insert_many inserts");
        is([$changed, $removed],                                          [1, 0], "bulk writes return counts");
    }

    # COUNTS AND AGGREGATES
    {
        use DBIx::QuickORM::Value qw/sql/;

        my $n   = $orm->handle('posts')->count;
        my $top = $orm->handle('posts')->fields({top => [max => 'views']})->only->field('top');

        my @per_user = $orm->handle('posts')
            ->group_by('user_id')
            ->fields({
                user_id => 'user_id',
                posts   => [count => '*'],
                views   => sql('SUM(views)'),
            })
            ->order_by('user_id')
            ->all;

        my $posts = $per_user[0]->field('posts');

        is($n,                           26,                         "count counts the rows");
        is($top,                         30,                         "a computed column holds the aggregate");
        is($posts,                       26,                         "with the group's count");
        is($per_user[0]->field('views'), 1 + 25 * 5 + (25 * 26) / 2, "and a sql() column");
    }

    # ONE COPY PER ROW
    {
        my $first  = $orm->find(users => $id);
        my $second = $orm->find(users => $id);    # a second object over the same canonical data

        $first->update({name => 'Ann'});
        my $old     = $second->field('name');     # still the old name
        my $current = $second->is_canon;          # false, because $first was updated

        my $ok = eval { $second->update({email => 'b@example.com'}); 1 };    # croaks

        $second->refresh;                                                    # Ann, and canonical again
        $second->update({email => 'b@example.com'});

        is($old, 'Alice', "the second still holds the name it read");
        ok(!$current, "and is not canonical after the first one's write");
        ok(!$ok,      "so its write croaks");
        is($second->field('name'),  'Ann',           "refresh takes the canonical data");
        is($second->field('email'), 'b@example.com', "and the write goes through");
    }

    # ROW METHODS
    {

        package My::User;
        use parent 'DBIx::QuickORM::Row';

        sub display_name {
            my $self = shift;
            return $self->field('name') . ' <' . $self->field('email') . '>';
        }

        package main;

        my $orm = DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            row_classes => {users => 'My::User'},
        );

        my $label = $orm->find(users => $id)->display_name;

        is($label, 'Ann <b@example.com>', "rows of the table get the class's methods");

        {

            package My::Rows::Users;
            use parent 'DBIx::QuickORM::Row';
        }

        my $named = DBIx::QuickORM->new(
            credentials   => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            row_namespace => 'My::Rows',
        );

        isa_ok($named->find(users => $id), ['My::Rows::Users'], "row_namespace names the class after the table");

        require My::Blog;
        my $blog = My::Blog->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
        );
        my $ann  = $blog->find(users => $id);
        isa_ok($ann, ['My::Tables::Users', 'DBIx::QuickORM::Row'], "tables loads the namespace's table classes as row classes");
        is($ann->display_name, 'Ann <b@example.com>', "with their methods");
    }

    # RELATED ROWS AND CASCADING DELETES
    {
        my $zed = $orm->txn(sub {
            my $zed = $orm->insert(users => {name => 'Zed'});
            $zed->insert_many_fk('posts', {title => 'One'}, {title => 'Two'});
            return $zed;
        });

        is($zed->follow_fk('posts')->count, 2, "the related rows are inserted");

        $orm->txn(sub {
            $zed->refresh;    # read before the transaction, so not canonical in it
            $zed->follow_fk('posts')->delete;
            $zed->delete;
        });

        is($orm->handle('users')->where({name => 'Zed'})->count, 0, "deleting the posts first lets the user go");
    }

    # SCHEMA BUILDING, last, on an emptied database
    {
        $db->connect->do('DROP VIEW popular_posts; DROP TABLE audit_log, sessions, files, post_tags, comments, posts, users; DROP TYPE post_status');

        # creates the tables, then scans them
        my $orm = My::ORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            build_schema => 1,
        );

        # or get only the SQL
        my $sql = My::ORM->build_sql(dialect => 'postgresql', pretty => 1);

        ok($orm->db_map->table_ref('posts'), "build_schema created the tables, and the ORM scanned them");
        like($sql, qr/CREATE TABLE "users"/, "build_sql gives the SQL");

    }

};

done_testing;
