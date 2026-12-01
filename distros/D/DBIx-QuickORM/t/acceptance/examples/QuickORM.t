# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM.pm. Whenever an example there
# changes, change its copy here to match: t/acceptance/Examples.t fails while any example has no copy
# in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM::Test::Examples;

# Classes the examples name.
package My::Type::Trimmed {
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub matches                         { $_[1] eq 'title' }
    sub inflate                         { $_[1] }
    sub deflate                         { $_[1] =~ s/^\s+|\s+\z//gr }
    sub is_inflated                     { 1 }
    sub inflated_is_immutable_for_cache { 1 }
}

package My::App::User      { our @ISA = ('DBIx::QuickORM::Row') }
package My::App::Row::Users { our @ISA = ('DBIx::QuickORM::Row') }
package My::App::Row::User  { our @ISA = ('DBIx::QuickORM::Row') }
package My::SQLBuilder {
    our @ISA = ('DBIx::QuickORM::SQLBuilder::SQLAbstract');
    our $SELECTS = 0;
    sub select { $SELECTS++; my $self = shift; $self->SUPER::select(@_) }
}

package main;

do_for_pg {
    my ($db) = @_;
    my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);
    $db->connect->do($SCHEMA);

    # For the fks, follow_fk, and pks examples, before the first scan.
    $db->connect->do('CREATE TABLE audit (id SERIAL PRIMARY KEY, user_id INTEGER, action TEXT)');
    $db->connect->do('CREATE VIEW user_names AS SELECT id, name FROM users');
    $db->connect->do('CREATE TABLE files (id SERIAL PRIMARY KEY, name TEXT, payload BYTEA)');    # for the auto_omit example

    # For the types example. gen_random_uuid() is PostgreSQL 13 and later: older servers get another
    # database default, which is all the example needs.
    {
        my $dbh     = $db->connect;
        my $default = $dbh->{pg_server_version} >= 130000 ? 'gen_random_uuid()' : 'md5(random()::text)::uuid';
        $dbh->do("CREATE TABLE sessions (id UUID PRIMARY KEY DEFAULT $default, note TEXT)");
    }

    # SYNOPSIS
    use DBIx::QuickORM;

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
    );

    my $bob = $orm->insert(users => {name => 'Bob'});
    my $row = $orm->find(users => $bob->field('id'));

    $bob->update({name => 'Robert'});

    my @roberts = $orm->handle('users')->where({name => 'Robert'})->all;

    $orm->txn(sub {
        $orm->insert(users => {name => 'Ann'});
        $orm->insert(users => {name => 'Cy'});
    });

    $bob->delete;

    is($row->field('name'),                                  'Bob',    "find read Bob before the update");
    is(scalar(@roberts),                                     1,        "the handle finds the updated row");
    is($bob->field('name'),                                  'Robert', "update changed it");
    is($orm->handle('users')->where({name => 'Ann'})->count, 1,        "the transaction inserted Ann");
    is($orm->handle('users')->where({name => 'Cy'})->count,  1,        "and Cy");
    ok($bob->was_deleted, "delete removed Bob");

    # The examples below start from Bob, renamed Robert, and no Ann or Cy.
    $orm->handle('users')->where({name => $_})->delete for qw/Ann Cy/;
    $bob = $orm->insert(users => {name => 'Robert'});

    # new
    {
        my $orm = DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            omit         => {users => ['prefs']},    # selected only when asked for
            row_classes  => {posts => undef},        # posts come back as plain hashrefs
            retain_cache => 1,                       # keep rows cached until clear_cache()
        );

        is($orm->db_map->table('users')->{default_fields}, [qw/created email id name referred_by/], "omit sets the default fields");
        is($orm->retain_cache,                             1,                                       "retain_cache");
        my $post = $orm->insert(posts => {user_id => $bob->field('id'), title => 'Hi'});
        is(ref($post), 'HASH', "posts are hashrefs");
        $orm->delete_row(posts => $post);
    }

    # datetime_parsers
    {
        use DateTime::Format::Strptime;

        my $orm = DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            datetime_parsers => [
                DateTime::Format::Strptime->new(pattern => '%d/%m/%Y %H:%M'),
                # epoch seconds
                sub { $_[0] =~ m/^\d+\z/ ? DateTime->from_epoch(epoch => $_[0]) : undef },
            ],
        );

        my $field = {affinity => 'string', type => 'timestamp'};
        my $type  = 'DBIx::QuickORM::Type::DateTime';
        is($type->inflate('03/02/2024 04:05', $field, $orm->connection)->datetime_ref->ymd, '2024-02-03', "the Strptime object reads its pattern");
        is($type->inflate('86400',            $field, $orm->connection)->datetime_ref->ymd, '1970-01-02', "and the code reference epoch seconds");
    }

    # clear_cache
    {
        my $id = $bob->field('id');

        my $user = $orm->find(users => $id);
        my $held = $orm->is_canon(users => $user);    # true: $user's data is the canonical copy

        $orm->clear_cache(users => $id);              # or clear_cache('users'), or clear_cache()
        my $still = $orm->is_canon(users => $user);   # false
        $user->refresh;                               # canonical again

        ok($held,           "a row found is canonical");
        ok(!$still,         "not once the cache forgets it");
        ok($user->is_canon, "and canonical again after refresh");
    }

    # lookup_class
    {
        my %credentials = (dsn => $dsn, user => $user, pass => $pass);

        my $orm = DBIx::QuickORM->new(credentials => \%credentials, lookup => 'Identity');

        is($orm->lookup_class, 'DBIx::QuickORM::LookupTable::Identity', "lookup names the lookup table class");
    }

    # debug, and canon_status
    {
        my %credentials = (dsn => $dsn, user => $user, pass => $pass);
        my $id          = $bob->field('id');

        my $orm = DBIx::QuickORM->new(credentials => \%credentials, debug => 1);
        ok($orm->debug, "debug => 1 turns recording on");

        # with debug => 1
        my $one = $orm->find(users => $id);
        my $two = $orm->handle('users')->fields(['name'])->where({id => $id})->only;

        my $why = $orm->canon_status(users => $one);
        # {cause => 'replaced', by => ['main', 'app.pl', 3, 'DBIx::QuickORM::Handle::only']}

        is($why->{cause},                     'replaced',                     "canon_status gives the cause");
        is($why->{by}->[3],                   'DBIx::QuickORM::Handle::only', "and the call");
        is($orm->canon_status(users => $two), undef,                          "undef for the canonical copy");
    }

    # CRUD operations
    {
        # a row object
        my $ann = $orm->insert(
            users => {
                name  => 'Ann',
                prefs => {theme => 'dark'},
            },
        );

        # row data: a hashref
        my $ben = $orm->insert(
            users => {name => 'Ben'},
            data  => 1,
        );

        $orm->insert(users => {name => 'Cy'});    # void: nothing read back

        # compare-and-swap on any hashref, a bare one included: undef if the name
        # changed since it was read
        my ($cy) = $orm->handle('users')->where({name => 'Cy'})->bare->all;
        my $renamed = $orm->cas_update(users => $cy, {name => 'Cyrus'});

        # an arrayref of rows, or with count => 1, how many went in
        my $rows = $orm->insert_many(users => [{name => 'Di'}, {name => 'Ed'}]);
        my $n    = $orm->insert_many(
            users => [{name => 'Flo'}],
            count => 1,
        );

        $orm->update_row(users => $ann, {name => 'Anne'});    # updates the row object given

        my $fresh = $orm->update_row(
            users => $ben,
            {email => 'ben@example.com'},
            cas => ['email'],
        );

        my $again = $orm->refresh_row(users => {id => $ben->{id}});    # a row object, from the cache
        my $gone  = $orm->delete_row(users => $fresh);                 # 1

        # rows have the same operations as methods
        $ann->update({email => 'ann@example.com'});                    # $orm->update_row(users => $ann, {...})
        $ann->refresh;                                                 # $orm->refresh_row(users => $ann, cache => 0)
        $ann->delete;                                                  # $orm->delete_row(users => $ann)

        isa_ok($ann, ['DBIx::QuickORM::Row'], "insert returns a row object");
        is(ref($ben),                 'HASH',            "data => 1 returns row data");
        is($rows->[1]->field('name'), 'Ed',              "insert_many returns the rows");
        is($n,                        1,                 "or the count");
        is($ann->field('name'),       'Anne',            "update_row updates the row object");
        is($fresh->field('email'),    'ben@example.com', "and returns a row for row data");
        ref_is($again->row_data, $fresh->row_data, "refresh_row uses the cache");
        is($gone,                1,                 "delete_row returns the count");
        is($ann->field('email'), 'ann@example.com', "the row method updates");
        ok($ann->was_deleted, "and deletes");
        is($cy->{name},      'Cy',    "a void insert still inserts");
        is(ref($renamed),    'HASH',  "cas_update gives row data back for a hashref");
        is($renamed->{name}, 'Cyrus', "with the change");
    }

    # CRUD operations: value markers
    {
        use DBIx::QuickORM::Value qw/raw inflated sql/;

        my $dee = $orm->insert(
            users => {
                name    => 'Dee',
                prefs   => raw('{"theme":"dark"}'),    # already JSON text: sent as is
                created => sql('now()'),               # literal SQL
            },
        );

        # raw => 1 for every value, but deflate this one
        my $eli = $orm->insert(
            users => {
                name  => 'Eli',
                prefs => inflated({theme => 'light'}),
            },
            raw => 1,
        );

        is($dee->raw_field('prefs'), '{"theme":"dark"}', "raw() sends one value as given");
        is($dee->field('prefs'),     {theme => 'dark'},  "and it inflates on read");
        isa_ok($dee->field('created'), ['DBIx::QuickORM::Type::DateTime::Lazy'], "sql() set the value the database computed");
        is($eli->raw_field('prefs'), '{"theme":"light"}', "inflated() deflates one value under raw => 1");
    }

    # Finding by primary key
    {
        my $id = $bob->field('id');

        my $user = $orm->find(users => $id);
        my $data = $orm->find(users => $id, data => 1);    # row data
        my $none = $orm->find(users => -1);                # undef

        is($user->field('name'), 'Robert', "find returns the row");
        is(ref($data),           'HASH',   "data => 1 returns row data");
        is($none,                undef,    "a missing key returns undef");
    }

    # Finding or inserting
    {
        my $gil = $orm->find_or_insert(
            users => {
                name  => 'Gil',
                email => 'gil@example.com',
            },
            by => ['email'],
        );
        my $same = $orm->find_or_insert(
            users => {email => 'gil@example.com'},
            by    => ['email'],
        );

        is($gil->field('name'), 'Gil', "find_or_insert inserts a missing row");
        ref_is($same->row_data, $gil->row_data, "and finds it the next time");
    }

    # find_or_insert: by and raw
    {
        use DateTime;
        my $id    = $bob->field('id');
        my $users = $orm->handle('users')->count;

        # no by: matched by the primary key. The row exists, so it is returned
        # as it is: name is neither compared nor written.
        my $robert = $orm->find_or_insert(
            users => {
                id   => $id,
                name => 'Someone',
            },
        );

        # by email: only email is matched. The other fields are used only when
        # inserting, so Gil keeps the name Gil.
        my $gil = $orm->find_or_insert(
            users => {
                email => 'gil@example.com',
                name  => 'Someone',
            },
            by => ['email'],
        );

        # without raw, values are deflated: prefs goes in as JSON text, and the
        # DateTime is matched and inserted as the database's text
        my $when = DateTime->new(
            year  => 2025,
            month => 3,
            day   => 4,
            hour  => 5,
        );
        my $kit = $orm->find_or_insert(
            users => {
                name    => 'Kit',
                created => $when,
                prefs   => {theme => 'dark'},
            },
            by => ['name', 'created'],
        );

        # raw => 1: every value, by values included, is sent as given, so each
        # must already be database text. This finds Kit.
        my $same = $orm->find_or_insert(
            users => {
                name    => 'Kit',
                created => '2025-03-04 05:00:00',
                prefs   => '{"theme":"dark"}',
            },
            by  => ['name', 'created'],
            raw => 1,
        );

        is($robert->field('name'), 'Robert', "the found row keeps its name");
        is($gil->field('name'),    'Gil',    "Gil keeps his name");

        is($orm->handle('users')->count, $users + 1, "Kit was inserted once");
        is($kit->raw_field('created'), '2025-03-04 05:00:00', "the DateTime went in as the database's text");
        is($kit->raw_field('prefs'),   '{"theme":"dark"}',    "prefs went in as JSON text");
        is($kit->field('prefs'),       {theme => 'dark'},     "and reads back as a hashref");
        ref_is($same->row_data, $kit->row_data, "raw => 1 with the database's text finds the same row");
        $orm->delete_row(users => $kit);
    }

    # is_canon
    {
        my $id = $bob->field('id');

        my $user = $orm->find(users => $id);
        my $obj  = $orm->is_canon(users => $user);              # a row object: true
        my $data = $orm->is_canon(users => $user->row_data);    # its row data: true

        # a hashref the row cache never saw: false
        my ($bare) = $orm->handle('users')
            ->where({id => $id})
            ->bare
            ->all;
        my $other = $orm->is_canon(users => $bare);

        ok($obj,    "a canonical row object");
        ok($data,   "its row data");
        ok(!$other, "a bare hashref is not canonical");
        is($bare->{id}, $id, "though it holds the same row");
    }

    # insert_many
    {
        my $users = $orm->handle('users')->count;

        # an arrayref of row objects
        my $rows = $orm->insert_many(
            users => [
                {name => 'Ola'},
                {name => 'Pia'},
            ],
        );

        # an arrayref of row data (hashrefs)
        my $data = $orm->insert_many(
            users => [{name => 'Quin'}],
            data  => 1,
        );

        # how many went in: 2, nothing read back
        my $count = $orm->insert_many(
            users => [
                {name => 'Rae'},
                {name => 'Sol'},
            ],
            count => 1,
        );

        # raw => 1: every value is sent as given, so prefs must be JSON text
        my $raw = $orm->insert_many(
            users => [
                {
                    name  => 'Tam',
                    prefs => '{"theme":"dark"}',
                },
            ],
            raw => 1,
        );

        # void context: inserts, reads nothing back
        $orm->insert_many(users => [{name => 'Uma'}]);

        is(ref($rows), 'ARRAY', "an arrayref");
        isa_ok($rows->[0], ['DBIx::QuickORM::Row'], "of row objects");
        is([map { $_->field('name') } @$rows], ['Ola', 'Pia'], "the rows inserted");
        is(ref($data->[0]), 'HASH', "data => 1 gives row data");
        is($data->[0]->{name}, 'Quin', "holding the row");
        is($count, 2, "count => 1 gives the count");
        is($raw->[0]->raw_field('prefs'), '{"theme":"dark"}', "raw => 1 sent the JSON text as given");
        is($raw->[0]->field('prefs'), {theme => 'dark'}, "which reads back as a hashref");
        is($orm->handle('users')->count, $users + 7, "seven rows went in");
        $orm->handle('users')->where({name => [qw/Ola Pia Quin Rae Sol Tam Uma/]})->delete;
    }

    # Following foreign keys
    {
        my $id = $bob->field('id');

        my $post = $orm->insert(
            posts => {
                user_id => $id,
                title   => 'Hi',
            },
        );

        my $author = $orm->follow_fk(posts => $post,   'users')->only;
        my @posts  = $orm->follow_fk(users => $author, 'posts')->order_by('id')->all;

        # the same, as a row method: no table needed
        my $writer = $post->follow_fk('users')->only;

        is($author->field('name'),              'Robert', "a foreign key to one row");
        is([map { $_->field('title') } @posts], ['Hi'],   "and back to many");
        ref_is($writer->row_data, $author->row_data, "the row method follows the same link");
    }

    # Inserting linked rows
    {
        my $alice = $bob;

        my $post  = $orm->insert_fk(users => $alice, 'posts', {title => 'One'});
        my $posts = $orm->insert_many_fk(users => $alice, 'posts', {title => 'A'}, {title => 'B'});

        # the same, as row methods
        my $draft = $alice->insert_fk('posts', {title => 'Draft'});

        $alice->insert_fk('posts', link => {id => 'user_id'}, {title => 'Linked'});

        is($post->field('user_id'),              $alice->field('id'), "insert_fk fills the link from the row");
        is([map { $_->field('title') } @$posts], ['A', 'B'],          "insert_many_fk returns the rows");
        is($draft->field('user_id'),             $alice->field('id'), "the row method links to the row");
        $orm->handle('posts')->where({title => ['One', 'A', 'B', 'Draft', 'Linked']})->delete;
    }

    # Handles
    {
        $orm->insert_many(users => [map { +{name => "Extra $_"} } 1 .. 5]);    # ids past 10 for the query

        my @bobs = $orm->handle('users')->where({name => 'Bob'})->order_by('id')->all;
        my @rows = $orm->handle(\['SELECT id, name FROM users WHERE id > ?', 10])->all;

        is(scalar(@bobs), 0, "Bob was renamed, so the table handle finds none");
        my @over = grep { $_->field('id') > 10 } $orm->handle('users')->all;
        ok(scalar(@over), "some ids are past 10");
        is(scalar(@rows), scalar(@over), "the SQL handle runs with its binds");
    }

    # Transactions
    {
        $orm->txn(sub {
            $orm->insert(users => {name => 'Outer'});
            eval {
                $orm->txn(sub {
                    $orm->insert(users => {name => 'Inner'});
                    die "undo only the inner work\n";
                });
            };
        });    # Outer is committed, Inner was rolled back with its savepoint

        my $count = $orm->txn(
            sub { $orm->handle('users')->count },    # the block's return value
            isolation => 'serializable',
            retry     => 3,
        );

        is($orm->handle('users')->where({name => 'Outer'})->count, 1, "the outer transaction committed");
        is($orm->handle('users')->where({name => 'Inner'})->count, 0, "the savepoint rolled back");
        is($count, $orm->handle('users')->count, "txn returns the block's value");
    }

    # Temporary tables and views
    {
        my $t = $orm->temp_table(sub {
            my $t = shift;
            $t->add_column(
                id => {
                    db_type     => 'integer',
                    primary_key => 1,
                },
            );
            $t->add_column(name => {db_type => 'varchar(50)'});
        });
        $t->handle->insert({
            id   => 1,
            name => 'Alice',
        });

        my $v     = $orm->temp_view($orm->handle('posts')->where({views => 0}));
        my @names = $orm->temp_tables;
        $orm->temp($v->name)->drop;

        is($orm->find($t->name => 1)->field('name'), 'Alice',                   "the temporary table holds its row");
        is(\@names,                                  [sort $t->name, $v->name], "temp_tables lists the table and the view");
        ok(!$v->is_live, "the view is dropped");
        ok($t->is_live,  "the table is not");
    }

    my %credentials = (dsn => $dsn, user => $user, pass => $pass);
    my $id          = $bob->field('id');

    # new: credentials with attrs
    {
        my $orm = DBIx::QuickORM->new(
            credentials => {
                dsn   => $dsn,
                user  => $user,
                pass  => $pass,
                attrs => {pg_server_prepare => 0},    # more DBI attributes
            },
        );

        is($orm->connection->dbh->{pg_server_prepare}, 0, "the attribute reaches the handle");
    }

    # new: dbh
    {
        my $dbh = DBI->connect(
            $dsn, $user, $pass,
            {
                RaiseError => 1,
                AutoCommit => 1,
            },
        );
        my $orm = DBIx::QuickORM->new(dbh => $dbh);

        is($orm->find(users => $id)->field('name'), 'Robert', "an ORM on a dbh");
    }

    # new: connect
    {
        my $orm = DBIx::QuickORM->new(
            connect => sub {
                DBI->connect(
                    $dsn, $user, $pass,
                    {
                        RaiseError => 1,
                        AutoCommit => 1,
                    },
                );
            },
        );

        is($orm->find(users => $id)->field('name'), 'Robert', "an ORM on a connector");
    }

    # new: db_map
    {
        # A source ORM with a feature a scan would not give: a declared view key.
        my $orm = DBIx::QuickORM->new(credentials => \%credentials, pks => {user_names => ['id']});
        is([$orm->temp_tables], [], "no temporary table is alive on the source");

        # no scan: start from another ORM's map. Take it while that ORM has no
        # temporary tables or views, or the copy holds their records too.
        my $copy = DBIx::QuickORM->new(
            credentials => \%credentials,
            db_map      => $orm->db_map,
        );

        is($copy->db_map->table('user_names')->{pk}, ['id'], "the copy keeps the source map's declared key");
        is([$copy->temp_tables], [], "and holds no temporary table");
    }

    # new: rescan
    {
        my $migration_dbh = $db->connect;

        # a migration, through its own database handle
        $migration_dbh->do('CREATE TABLE tags (id SERIAL PRIMARY KEY, name TEXT NOT NULL)');

        # without rescan, the map would come from this process's first scan: no tags
        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            rescan      => 1,
        );
        my $tag = $orm->insert(tags => {name => 'perl'});

        is($tag->field('name'), 'perl', "rescan sees the new table");
    }

    # new: autotype
    {
        # JSON only: created comes back as the database's text, not a DateTime
        my $json_only = DBIx::QuickORM->new(
            credentials => \%credentials,
            autotype    => ['JSON'],
        );

        # no types at all: the ORM inflates nothing, so a non-NULL prefs comes
        # back as the JSON text the database gives, not a hashref
        my $untyped = DBIx::QuickORM->new(
            credentials => \%credentials,
            autotype    => undef,
        );

        # the default list, then a type of your own for the fields it claims
        my $more = DBIx::QuickORM->new(
            credentials     => \%credentials,
            append_autotype => ['+My::Type::Trimmed'],
        );

        is($json_only->db_map->field(users => 'prefs')->{orm_type}, 'DBIx::QuickORM::Type::JSON', "JSON still applies");
        is($json_only->db_map->field(users => 'created')->{orm_type}, undef, "DateTime does not");
        is($untyped->db_map->field(users => 'prefs')->{orm_type},     undef, "autotype => undef types nothing");
        is($more->db_map->field(posts => 'title')->{orm_type}, 'My::Type::Trimmed', "append_autotype adds a type");
        is($more->db_map->field(users => 'created')->{orm_type}, 'DBIx::QuickORM::Type::DateTime', "after the default list");

        my $pid = $orm->insert(users => {name => 'Pat', prefs => {theme => 'dark'}})->field('id');
        is($untyped->find(users => $pid)->field('prefs'), '{"theme":"dark"}', "untyped, a populated prefs is the database's JSON text");
        is($json_only->find(users => $pid)->field('prefs'), {theme => 'dark'}, "typed, it is inflated");
        $orm->handle('users')->where({id => $pid})->delete;
    }

    # new: types, type_options
    {
        use DateTime;
        my $when = DateTime->new(year => 2024, month => 1, day => 2, hour => 3, minute => 4, second => 5, nanosecond => 500_000_000);

        {
            # CREATE TABLE sessions (id UUID PRIMARY KEY DEFAULT gen_random_uuid(), note TEXT)
            # -- gen_random_uuid() is built in from PostgreSQL 13, from pgcrypto before
            my $orm = DBIx::QuickORM->new(
                credentials => \%credentials,
                types       => {
                    users => {
                        # no type: the database's JSON text in and out
                        prefs => undef,

                        # no class, so it stays DateTime. format gets the text the type
                        # deflated to, such as '2024-01-02 03:04:05.5', and returns the
                        # text to write: whole seconds
                        created => {
                            format => sub {
                                my ($text) = @_;
                                return $text =~ s/\.\d+//r;
                            },
                        },
                    },

                    # a type the scan would not choose
                    posts => {title => '+My::Type::Trimmed'},

                    # the ORM's version 7 UUIDs, not the database's default
                    sessions => {
                        id => {
                            class    => 'UUID',
                            generate => 'prefer_orm',
                        },
                    },
                },
            );

            my $tess = $orm->insert(users => {name => 'Tess', prefs => '{"a":1}', created => $when});
            is($tess->field('prefs'),       '{"a":1}',             "prefs has no type");
            is($tess->raw_field('created'), '2024-01-02 03:04:05', "format sent whole seconds");
            isa_ok($tess->field('created'), ['DBIx::QuickORM::Type::DateTime::Lazy'], "created keeps its type");

            is($orm->db_map->field(posts => 'title')->{orm_type}, 'My::Type::Trimmed', "title has the type given");
            my $post = $orm->insert(posts => {user_id => $id, title => '  Spaced  '});
            is($post->field('title'), 'Spaced', "and the type deflates what is written");
            $orm->delete_row(posts => $post);

            my $session = $orm->insert(sessions => {note => 'x'});
            like($session->raw_field('id'), qr/^[0-9a-f]{8}-[0-9a-f]{4}-7/, "generate => 'prefer_orm' sent a version 7 UUID");
            $orm->delete_row(users => $tess);
        }

        {
            # a DateTime the ORM deflates, on any field, is written without
            # fractional seconds
            my $orm = DBIx::QuickORM->new(
                credentials  => \%credentials,
                type_options => {
                    DateTime => {
                        format => sub {
                            my ($text) = @_;
                            return $text =~ s/\.\d+//r;
                        },
                    },
                },
            );

            my $tess = $orm->insert(users => {name => 'Tess', created => $when});
            is($tess->raw_field('created'), '2024-01-02 03:04:05', "type_options formats every field of the type");
            $orm->delete_row(users => $tess);
        }
    }

    # new: fks
    {
        # CREATE TABLE audit (id SERIAL PRIMARY KEY, user_id INTEGER, action TEXT)
        # -- audit.user_id holds a users.id, but declares no key
        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            fks         => {audit => {users => [{user_id => 'id'}]}},
        );

        my $entry = $orm->insert(
            audit => {
                user_id => $id,
                action  => 'login',
            },
        );
        my $who = $orm->follow_fk(audit => $entry, 'users')->only;

        is($who->field('name'), 'Robert', "the added key is followed");
        $orm->delete_row(audit => $entry);
    }

    # new: elective
    {
        # only some installs have legacy_log
        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            elective    => ['legacy_log'],
            omit        => {legacy_log => ['payload']},
        );

        my $has_log = $orm->db_map->table('legacy_log') ? 1 : 0;

        is($has_log, 0, "the absent table's arguments were dropped, not a croak");
    }

    # new: pks
    {
        # CREATE VIEW user_names AS SELECT id, name FROM users
        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            pks         => {user_names => ['id']},
        );

        my $named = $orm->find(user_names => $id);

        is($named->field('name'), 'Robert', "find works on the view");
    }

    # new: omit, default_fields
    {
        my $orm = DBIx::QuickORM->new(
            credentials    => \%credentials,
            omit           => {users => ['prefs']},    # every users field but prefs
            default_fields => {posts => ['title']},    # id and title
        );

        is($orm->db_map->table('users')->{default_fields}, [qw/created email id name referred_by/], "omit leaves prefs out");
        is($orm->db_map->table('posts')->{default_fields}, [qw/id title/],                         "default_fields adds the key");
    }

    # new: auto_omit
    {
        # CREATE TABLE files (id SERIAL PRIMARY KEY, name TEXT, payload BYTEA)
        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            auto_omit   => {
                types    => ['JSON'],     # users.prefs
                db_types => ['bytea'],    # files.payload
            },
        );

        my $user = $orm->find(users => $id);    # selects every field but prefs

        # reading a field left out fetches it from the database
        my $prefs = $user->field('prefs');

        is($orm->db_map->table('users')->{default_fields}, [qw/created email id name referred_by/], "auto_omit leaves the JSON field out");
        is($orm->db_map->table('files')->{default_fields}, [qw/id name/], "db_types leaves the bytea field out");
        is($prefs, undef, "prefs was fetched (NULL for this user)");
        ok(exists($user->row_data->{prefs}), "and is held now");
    }

    # new: row_classes
    {
        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            row_classes => {
                users => 'My::App::User',    # loaded from My/App/User.pm
                posts => undef,              # plain hashrefs
            },
        );

        isa_ok($orm->find(users => $id), ['My::App::User'], "users rows get the class");
        my $first = $orm->handle('posts')->first;
        ok($first, "posts has a row");
        is(ref($first), 'HASH', "posts rows are hashrefs");
    }

    # new: row_namespace
    {
        # users rows are My::App::Row::Users, where that module exists
        my $orm = DBIx::QuickORM->new(
            credentials   => \%credentials,
            row_namespace => 'My::App::Row',
        );

        isa_ok($orm->find(users => $id), ['My::App::Row::Users'], "users gets its namespace class");
        my $post = $orm->insert(posts => {user_id => $id, title => 'Ns'});
        is(ref($post), 'DBIx::QuickORM::Row', "posts has no module, so keeps the default row class");
        $orm->delete_row(posts => $post);
    }

    # new: row_class_name
    {
        # users gets My::App::Row::User, posts My::App::Row::Post, where each exists
        my $orm = DBIx::QuickORM->new(
            credentials    => \%credentials,
            row_namespace  => 'My::App::Row',
            row_class_name => sub {
                my ($table) = @_;
                return ucfirst($table =~ s/s\z//r);
            },
        );

        isa_ok($orm->find(users => $id), ['My::App::Row::User'], "the code names the class");
    }

    # insert: as_given
    {
        # the fields as sent, plus the new id: no read back
        my $hal = $orm->insert(
            users    => {name => 'Hal'},
            as_given => 1,
        );
        # created was not sent, so reading it fetches it from the database
        my $created = $hal->field('created');

        is($hal->field('name'), 'Hal', "the copy holds the fields sent");
        ok($created, "a field not sent is fetched");
    }

    # update_row: auto_cas
    {
        my $user = $orm->find(users => $id);    # holds email, a default field

        # writes only while email still holds what $user read, else undef
        my $done = $orm->update_row(
            users => $user,
            {email => 'new@example.com'},
            auto_cas => 1,
        );

        ref_is($done, $user, "the update went through, and returns the row");
        is($user->field('email'), 'new@example.com', "with the change");
    }

    # cas_update: a row object
    {
        # a row object: set the email only while the name is still what it read
        my $user = $orm->find(users => $id);
        my $same = $orm->cas_update(
            users => $user,
            {email => 'robert@example.com'},
            cas => ['name'],
        );

        ref_is($same, $user, "returns the row object given");
        is($user->field('email'), 'robert@example.com', "holding the new data");
    }

    # refresh_row: options
    {
        my $user = $orm->find(users => $id);    # held, so the cache keeps its canonical copy

        # always a query
        my $fresh = $orm->refresh_row(
            users => $id,
            cache => 0,
        );

        # never a query: the canonical copy, or undef
        my $cached = $orm->refresh_row(
            users => $id,
            db    => 0,
        );

        # a query for the key and name only
        my $named = $orm->refresh_row(
            users  => $id,
            fields => ['name'],
            cache  => 0,
        );

        # a row object takes the new data, and data => 1 returns it as a hashref
        my $data = $orm->refresh_row(
            users => $user,
            data  => 1,
            cache => 0,
        );

        is($fresh->field('name'), 'Robert', "cache => 0 reads the row");
        ref_is($cached->row_data, $fresh->row_data, "db => 0 gives the canonical copy");
        is($named->field('name'), 'Robert', "fields => ['name'] reads the name");
        is(ref($data), 'HASH', "data => 1 returns a hashref");
        ref_is($user->row_data, $data, "which the row object now holds");
    }

    # vivify
    {
        my $ivy = $orm->vivify(users => {name => 'Ivy'});
        $ivy->modify({email => 'ivy@example.com'});    # still nothing written
        $ivy->insert;                                  # now in the database

        # the row data, not a row object
        my $data = $orm->vivify(
            users     => {name => 'Jo'},
            row_class => undef,
        );

        is($orm->handle('users')->where({name => 'Jo'})->count, 0, "vivify writes nothing");
        ok($ivy->is_in_db, "insert writes it");
        is($orm->find(users => $ivy->field('id'))->field('email'), 'ivy@example.com', "with the modified email");
        is(ref($data),  'HASH', "row_class => undef gives the row data");
        is($data->{name}, 'Jo', "holding the fields");
    }

    # follow_fk: link, via
    {
        my $ann   = $orm->insert(users => {name => 'Annie', referred_by => $id});
        my $kid   = $orm->insert(users => {name => 'Kid',   referred_by => $ann->field('id')});
        my $entry = $orm->insert(audit => {user_id => $id, action => 'login'});

        # users.referred_by points at users.id: link gives the direction

        # the user $ann points to: who referred her
        my $referrer = $orm->follow_fk(
            users => $ann,
            'users',
            link => {referred_by => 'id'},
        )->only;

        # the users pointing to $ann: whom she referred
        my @referred = $orm->follow_fk(
            users => $ann,
            'users',
            link => {id => 'referred_by'},
        )->all;

        # audit.user_id declares no key: via gives the mapping
        my $who = $orm->follow_fk(
            audit => $entry,
            'users',
            via => {user_id => 'id'},
        )->only;

        is($referrer->field('name'),                'Robert', "link to the row it points at");
        is([map { $_->field('name') } @referred], ['Kid'],   "link to the rows pointing at it");
        is($who->field('name'),                     'Robert', "via follows a key the map lacks");
    }

    # handle: \$sql, a source
    {
        # SQL with no binds
        my @all = $orm->handle(\'SELECT id, name FROM users')->all;

        # a source object, such as a temporary table
        my $temp = $orm->temp_table($orm->handle('posts'));
        my @copy = $orm->handle($temp)->all;

        is(scalar(@all),  $orm->handle('users')->count, "the SQL handle reads every user");
        is(scalar(@copy), $orm->handle('posts')->count, "the source handle reads the temporary table");
        $temp->drop;
    }

    # txn: the object form
    {
        # the object form: finish it yourself
        my $txn = $orm->txn;
        $orm->insert(users => {name => 'Kim'});
        $txn->commit;    # or $txn->rollback

        # an outermost transaction at another level
        my $strict = $orm->txn(isolation => 'serializable');
        my $count  = $orm->handle('users')->count;
        $strict->commit;

        is($orm->handle('users')->where({name => 'Kim'})->count, 1, "the commit kept Kim");
        ok($count, "the serializable transaction read the users");
    }

    # temp_table: the other forms
    {
        $orm->insert(posts => {user_id => $id, title => 'Big', views => 500});

        # no block: a builder, built when you say
        my $builder = $orm->temp_table(name => 'staged');
        $builder->add_column(
            id => {
                db_type     => 'integer',
                primary_key => 1,
            },
        );
        my $staged = $builder->build;

        # from a query's rows
        my $busy = $orm->temp_table(
            $orm->handle('posts')->where({views => {'>' => 100}}),
            pk => ['id'],
        );
        my $mine = $orm->temp_table(
            \['SELECT id, title FROM posts WHERE user_id = ?', $id],
            name => 'mine',
            pk   => ['id'],
        );

        # a whole CREATE statement
        my $scratch = $orm->temp_table(
            \'CREATE TEMPORARY TABLE scratch (k TEXT PRIMARY KEY, v TEXT)',
            name => 'scratch',
        );

        isa_ok($builder, ['DBIx::QuickORM::SchemaBuilder::Table::Temp'], "no block gives a builder");
        is($staged->name,       'staged', "build creates the table");
        is($staged->pk,         ['id'],   "with its key");
        is($busy->pk,           ['id'],   "pk declares a query table's key");
        is([map { $_->field('title') } $busy->handle->all], ['Big'], "the handle's rows filled it");
        is(
            [sort { $a <=> $b } map { $_->field('id') } $mine->handle->all],
            [sort { $a <=> $b } map { $_->field('id') } $orm->handle('posts')->where({user_id => $id})->all],
            "the SELECT filled it with this user's posts only",
        );
        is($scratch->pk,        ['k'],    "the database reports the CREATE statement's key");
        $_->drop for $staged, $busy, $mine, $scratch;
    }

    # temp_view: SQL
    {
        my $blank = $orm->insert(posts => {user_id => $id, title => ''});

        my $popular = $orm->temp_view(
            \['SELECT id, title FROM posts WHERE views > ?', 100],
            name => 'popular',
            pk   => ['id'],
        );

        # no binds
        my $untitled = $orm->temp_view(\"SELECT id FROM posts WHERE title = ''");

        is([map { $_->field('title') } $popular->handle->all], ['Big'], "the view keeps its bind");
        is($popular->pk, ['id'], "with the declared key");
        is([map { $_->{id} } $untitled->handle->data_only->all], [$blank->field('id')], "the SQL view without binds");
        $_->drop for $popular, $untitled;
        $orm->delete_row(posts => $blank);
    }

    # load_class
    {
        # 1, or croaks "The JSON type could not be loaded: ..."
        my $ok = DBIx::QuickORM->load_class('The JSON type', 'DBIx::QuickORM::Type::JSON');

        # 0 when the module is not installed
        my $have = DBIx::QuickORM->load_class('My plugin', 'My::Optional::Plugin', 1);

        is($ok,   1, "loads a class");
        is($have, 0, "a missing module with \$missing_ok is false");
    }

    # require_type
    {
        my $json = $orm->require_type('JSON');    # 'DBIx::QuickORM::Type::JSON'

        # 'My::Type::Trimmed', or croaks "'my config' names the type ..."
        my $class = $orm->require_type('+My::Type::Trimmed', 'my config');

        is($json,  'DBIx::QuickORM::Type::JSON', "a bare name is under DBIx::QuickORM::Type");
        is($class, 'My::Type::Trimmed',          "+ marks a full class name");
    }

    # sql_builder
    {
        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            sql_builder => 'My::SQLBuilder',    # or My::SQLBuilder->new(...)
        );

        isa_ok($orm->sql_builder, ['My::SQLBuilder'], "the class is built");
        my $before = $My::SQLBuilder::SELECTS;
        is($orm->handle('users')->where({id => $id})->only->field('name'), 'Robert', "a handle query works");
        ok($My::SQLBuilder::SELECTS > $before, "and went through My::SQLBuilder");
    }

    # where_builders
    {
        # SQL::Abstract conditions only
        my $orm = DBIx::QuickORM->new(
            credentials    => \%credentials,
            where_builders => ['DBIx::QuickORM::WhereBuilder::SQLAbstract'],
        );

        is($orm->where_builders, ['DBIx::QuickORM::WhereBuilder::SQLAbstract'], "the list given");
        is($orm->handle('users')->where({name => 'Robert'})->count, 1, "renders a where");
    }

    # like_aggregates
    SKIP: {
        skip "ANY_VALUE needs PostgreSQL 16", 1 if $orm->connection->dialect->server_version < 160000;

        my $orm = DBIx::QuickORM->new(
            credentials     => \%credentials,
            like_aggregates => ['any_value'],    # PostgreSQL 16 and later
        );

        my ($group) = $orm->handle('users')
            ->group_by('name')
            ->fields({
                name   => 'name',
                joined => [any_value => 'created'],
            })
            ->all;

        # a lazy DateTime (DBIx::QuickORM::Type::DateTime::Lazy), as created gives
        my $year = $group->field('joined')->datetime_ref->year;

        isa_ok($group->field('joined'), ['DBIx::QuickORM::Type::DateTime::Lazy'], "the computed column keeps the DateTime type");
        like($year, qr/^\d{4}\z/, "with a year");
    }
};

done_testing;
