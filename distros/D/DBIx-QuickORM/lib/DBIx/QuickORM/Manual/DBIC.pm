package DBIx::QuickORM::Manual::DBIC;
use strict;
use warnings;

our $VERSION = '0.000042';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::DBIC - Coming from DBIx::Class: the concepts mapped, and the same tasks side by side.

=head1 DESCRIPTION

This page maps DBIx::Class concepts to DBIx::QuickORM and lists the differences
that break ported code. Then it shows common tasks written both ways.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses. C<$orm> is an ORM for that schema. C<$schema> is a
C<My::Schema> with the Result classes shown in L</DEFINING THE SCHEMA>.

=head1 CONCEPT MAP

=over 4

=item * Schema: the ORM, C<< DBIx::QuickORM->new(...) >>

The ORM holds the connection, and reads the schema from the database.

=item * Result class, ResultSource: a scanned table

You need a class only to adjust the scan or add row methods
(L<DBIx::QuickORM::Manual::OrmClasses>).

=item * ResultSet: L<DBIx::QuickORM::Handle>

Every modifier returns a new handle.

=item * Result object: L<DBIx::QuickORM::Row>

C<< $row->field('name') >> reads a field, and C<< $row->update({name => 'Ann'}) >> writes it at once.

=item * Column and relationship accessors: C<generate_row_classes>

By default, rows have no accessors (L</ACCESSORS>).

=item * belongs_to, has_many: scanned foreign keys, C<follow_fk()>

For keys the database does not declare, pass C<via> or C<fks> (L<DBIx::QuickORM::Manual::ForeignKeys>).

=item * create_related: C<insert_fk()>, C<insert_many_fk()>

=item * join, prefetch: C<join()>, C<left_join()>

A join row holds one row object for each table (L<DBIx::QuickORM::Manual::Joins>).

=item * InflateColumn: types

The ORM chooses the type of each field from its column type in the database (L<DBIx::QuickORM::Manual::Types>).

=item * txn_do, txn_scope_guard: C<txn()>

A nested C<txn()> is always a savepoint (L<DBIx::QuickORM::Manual::Transactions>).

=item * deploy: schema building

An ORM class can describe its tables and create them
(L<DBIx::QuickORM::Manual::SchemaBuilding>).

=item * Independent result objects: one canonical copy per row

The ORM treats one copy of each row's data as current, the L<canonical copy|DBIx::QuickORM::Manual::Glossary/"canonical copy">. By default, C<update()> and C<delete()> croak on a row object that holds an older copy (L<DBIx::QuickORM::Manual::Caching>).

=item * get_column, select and as, group_by: computed fields in C<fields()>

L<DBIx::QuickORM::Manual::Aggregates>. C<< $row->get_column >> becomes C<raw_field()>.

=item * C<\'NOW()'>, C<\['? + 1', 2]>: C<sql()>

L<DBIx::QuickORM::Manual::Values>.

=item * new_result, insert, in_storage: C<vivify()>, C<insert()>, C<is_in_db()>

=item * find_or_create: C<find_or_insert()>

=item * update_or_create: C<upsert()> (L<DBIx::QuickORM::Manual::Upsert>)

=item * HashRefInflator: C<data_only()>, C<bare()>

=item * populate: C<insert_many()>

=item * discard_changes: C<refresh()>

=item * dbh_do, raw SQL: C<do()>, C<handle()>

C<< $orm->do($sql, \@binds) >> runs a statement, and C<< $orm->handle(\[$sql, @binds]) >> reads the rows of a query. The DBI handle is C<< $orm->connection->dbh >>.

=item * Replicated storage: C<pool> and C<replica()> (L<DBIx::QuickORM::Manual::Replicas>)

=item * Schema::Loader: not needed, because the ORM reads the tables when it connects

=back

=head1 DIFFERENCES THAT BREAK PORTED CODE

=over 4

=item * By default, rows have no method for each field. Read a field with C<< $row->field('name') >>. Change it with C<< $row->update({name => 'Ann'}) >>, which writes at once. For methods such as C<< $row->name >>, see L</ACCESSORS>.

=item * C<find()> takes only the primary key. For another unique field, call C<< $orm->handle('users')->where({email => $email})->only >>.

=item * By default, C<update()> and C<delete()> on a row object croak if the object may be out of date. In these cases, call C<refresh()> on it first:

=over 4

=item * You wrote the row through another row object (L</ONE COPY PER ROW>).

=item * You fetched the row before the transaction began (L</TRANSACTIONS>).

=item * After you fetched the row, you called C<update()> or C<delete()> on a handle of its table (L</BULK WRITES>).

=item * The row changed in the database, and a later query fetched it again.

=item * You read or wrote the row in a transaction that rolled back.

=back

=item * A second C<where()> on a handle replaces the condition. C<and()> adds to it.

=item * The first call of C<next()>, C<all()>, or C<first()> fetches every row of the query into memory, and the handle keeps the rows. To run the query again, call C<clear()> first. To walk a large table, see C<limit()> in L<DBIx::QuickORM::Handle>.

=item * C<count()> ignores C<limit()> and C<offset()>.

=item * A join returns one join row for each row of the SQL result, so a user with two posts is returned twice (L</JOINS AND PREFETCH>).

=item * C<delete()> never deletes related rows. The database does, if the foreign key has C<ON DELETE CASCADE> (L</RELATED ROWS AND CASCADING DELETES>).

=item * If the connection is lost, every query croaks until you call C<reconnect()>. To have the ORM connect again by itself, pass C<ping_after> to C<new()> (L</CONNECTING>).

=back

=head1 DEFINING THE SCHEMA

DBIx::Class, in three files. F<lib/My/Schema/Result/User.pm>:

=for highlighter language=perl

    package My::Schema::Result::User;
    use base 'DBIx::Class::Core';

    __PACKAGE__->load_components('InflateColumn::DateTime');
    __PACKAGE__->table('users');
    __PACKAGE__->add_columns(
        id => {
            data_type         => 'integer',
            is_auto_increment => 1,
        },
        name  => {data_type => 'text'},
        email => {
            data_type   => 'text',
            is_nullable => 1,
        },
        prefs => {
            data_type   => 'json',
            is_nullable => 1,
        },
        # read back from the database after create
        created => {
            data_type          => 'timestamp',
            retrieve_on_insert => 1,
        },
    );
    __PACKAGE__->set_primary_key('id');
    __PACKAGE__->has_many(posts => 'My::Schema::Result::Post', 'user_id');

    1;

F<lib/My/Schema/Result/Post.pm>:

    package My::Schema::Result::Post;
    use base 'DBIx::Class::Core';

    __PACKAGE__->table('posts');
    __PACKAGE__->add_columns(
        id => {
            data_type         => 'integer',
            is_auto_increment => 1,
        },
        user_id => {data_type => 'integer'},
        title   => {data_type => 'text'},
        views   => {
            data_type     => 'integer',
            default_value => 0,
        },
    );
    __PACKAGE__->set_primary_key('id');
    __PACKAGE__->belongs_to(author => 'My::Schema::Result::User', 'user_id');

    1;

F<lib/My/Schema.pm>:

    package My::Schema;
    use base 'DBIx::Class::Schema';

    __PACKAGE__->load_namespaces;

    1;

DBIx::QuickORM:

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

If the database does not declare a foreign key, name its fields yourself, with
C<via> for one call or with C<fks> for every call.

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $comment = $orm->insert(
        comments => {
            post_id => $post->field('id'),
            user_id => $alice->field('id'),
            body    => 'Nice post',
        },
    );
    my $by = $comment->follow_fk('users', via => {user_id => 'id'})->only;    # for this call

    my $linked = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        fks         => {comments => {users => [{user_id => 'id'}]}},    # for every call
    );

    my @said = $linked->find(users => $alice->field('id'))->follow_fk('comments')->all;

=head1 CONNECTING

DBIx::Class:

    my $schema = My::Schema->connect($dsn, $user, $pass, {AutoCommit => 1});
    $schema = My::Schema->connect(sub { DBI->connect($dsn, $user, $pass, {RaiseError => 1}) });

DBIx::QuickORM:

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
    );
    $orm = DBIx::QuickORM->new(connect => sub { DBI->connect($dsn, $user, $pass, {RaiseError => 1}) });
    $orm = DBIx::QuickORM->new(dbh => $dbh);    # a handle you already have

B<NOTES:>

=over 4

=item 1.

Every form needs C<RaiseError> and C<AutoCommit> on. C<credentials> turns both on.

=item 2.

With C<dbh> there is no second connection, so forking, C<aside()>, and C<forked()> croak (L<DBIx::QuickORM::Manual::Background>).

=item 3.

If the connection is lost, every query croaks until you call C<reconnect()>. DBIx::Class connects again by itself, and runs the failed statement or the whole C<txn_do()> block once more.

To have QuickORM connect again by itself, pass C<< ping_after => $seconds >> to C<new()>. The ORM then pings the connection when it has been idle that long, and after a query failed. Each time the connection is lost, at most one query or one transaction fails (L<DBIx::QuickORM::Manual::Background/LOST CONNECTIONS>).

=back

=head1 CREATE, READ, UPDATE, DELETE

DBIx::Class:

    my $alice = $schema->resultset('User')->create({name => 'Alice'});
    my $found = $schema->resultset('User')->find($alice->id);
    my $bob   = $schema->resultset('User')->search({email => 'bob@example.com'})->single;

    my $name = $alice->name;
    $alice->name('Alice Smith');
    $alice->update;    # or $alice->update({name => 'Alice Smith'})
    $alice->discard_changes;
    $alice->delete;

DBIx::QuickORM:

    my $alice = $orm->insert(users => {name => 'Alice'});
    my $found = $orm->find(users => $alice->field('id'));
    my $bob   = $orm->handle('users')->where({email => 'bob@example.com'})->only;

    my $name = $alice->field('name');
    $alice->update({name => 'Alice Smith'});    # written now
    $alice->refresh;
    $alice->delete;

    my $carol = $orm->find_or_insert(
        users => {
            name  => 'Carol',
            email => 'carol@example.com',
        },
        by    => ['email'],
    );

    my $draft = $orm->vivify(users => {name => 'Draft'});    # not in the database yet
    $draft->modify({email => 'draft@example.com'});
    $draft->insert;
    my $stored = $draft->is_in_db;                           # true

B<NOTES:>

=over 4

=item 1.

C<only()> croaks when more than one row matches. In DBIx::Class, C<single()> warns and returns the first.

=item 2.

C<find()> takes only the primary key (L<DBIx::QuickORM::Manual::Keys>). For another unique field, use C<where()> and C<only()>. The example finds Bob that way.

=back

=head1 ACCESSORS

DBIx::Class:

    my $title = $post->title;
    $post->title('Hi');
    $post->update;
    my $name  = $post->author->name;
    my @posts = $post->author->posts;

DBIx::QuickORM:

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

B<NOTES:>

=over 4

=item 1.

C<< $post->title('Hi') >> croaks. To write a field, pass C<< set => 'Hi' >>.

=item 2.

The ORM names the accessor of a foreign key after its field. For C<posts.user_id>, a post has C<user()>, and a user has C<posts_via_user()>. To choose the names yourself, see L<DBIx::QuickORM::Manual::RowClasses/"GENERATED CLASSES AND ACCESSORS">.

=back

=head1 ONE COPY PER ROW

DBIx::Class:

    my $first  = $schema->resultset('User')->find($id);
    my $second = $schema->resultset('User')->find($id);    # a second, independent object

    $first->update({name => 'Ann'});
    my $old = $second->name;                        # still the old name
    $second->update({email => 'b@example.com'});    # writes only email: both changes survive
    $second->discard_changes;                       # now Ann

DBIx::QuickORM:

    my $first  = $orm->find(users => $id);
    my $second = $orm->find(users => $id);    # a second object over the same canonical data

    $first->update({name => 'Ann'});
    my $old     = $second->field('name');     # still the old name
    my $current = $second->is_canon;          # false, because $first was updated

    my $ok = eval { $second->update({email => 'b@example.com'}); 1 };    # croaks

    $second->refresh;                                # Ann, and canonical again
    $second->update({email => 'b@example.com'});

B<NOTES:>

=over 4

=item 1.

C<cas_update()> can write through a row object that is out of date. It writes only if the fields being changed still match the values last fetched into the object (L<DBIx::QuickORM::Manual::Caching>).

=back

=head1 QUERIES

DBIx::Class:

    my $rs = $schema->resultset('Post')->search(
        {views => {'>' => 5}},
        {
            order_by => {-desc => 'views'},
            rows     => 10,
            offset   => 20,
        },
    );
    my $hellos = $rs->search({title => {-like => 'Hello%'}});    # ANDed onto the condition

    my $count = $rs->count;    # applies rows and offset: at most 10
    my @all   = $rs->all;
    while (my $post = $rs->next) {
        my $title = $post->title;
    }
    my $first = $rs->first;

DBIx::QuickORM:

    my $h = $orm->handle('posts')->where({views => {'>' => 5}})->order_by({-desc => 'views'})->limit(10)->offset(20);

    my $hellos = $h->and({title => {-like => 'Hello%'}});    # and() adds to the condition, where() replaces it

    my $count = $h->count;    # ignores limit and offset, and counts every matching row
    my @all   = $h->all;
    while (my $post = $h->next) {
        my $title = $post->field('title');
    }
    my $first = $h->one;
    my $it    = $h->iter;    # a second position over the same rows

    # a custom ResultSet method is a sub. and() croaks unless the handle has a condition
    sub popular { $_[0]->and({views => {'>' => 5}}) }
    my $n = popular($hellos)->count;

    # SQL you write
    use DBIx::QuickORM::Value qw/sql/;
    my $titled = $h->and("title <> ''");
    my $hello  = $h->and(sql('lower(title) LIKE ?', 'hello%'));

B<NOTES:>

=over 4

=item 1.

A handle runs its query on the first read and keeps the rows until you call C<clear()>. C<next()>, C<all()>, and C<first()> share them.

=item 2.

C<first()> fetches every row, then returns the first. C<one()> fetches a single row with C<LIMIT 1>, unless the handle already holds the rows.

=item 3.

C<and()> and C<or()> croak if the handle has no C<where()> condition.

=item 4.

Conditions are L<SQL::Abstract> 2.x syntax.

=item 5.

Never interpolate untrusted input into a SQL string. Use binds with C<sql()>.

=back

=head2 Arrays and handles in where()

    my @some = $orm->handle('posts')->where({id => [1, 2, 3]})->all;    # "id" IN ( ?, ?, ? )

    my $alice = $orm->handle('users')->where({name => 'Alice'})->fields(['id']);
    my @hers  = $orm->handle('posts')->where({user_id => $alice})->all;    # "user_id" IN ( SELECT "id" FROM "users" ... )

An arrayref under a field is C<IN>. DBIx::Class, through L<SQL::Abstract>,
makes it an C<OR> of equalities. C<arrays_as_or()> on a handle switches arrays
to the C<OR> form. A handle given as a value is a subquery.

=head1 LITERAL SQL

DBIx::Class:

    my $ida = $schema->resultset('User')->create({name => 'Ida', created => \'NOW()'});
    $schema->resultset('Post')->search({id => $post_id})->update({views => \['views + ?', 2]});

DBIx::QuickORM:

    use DBIx::QuickORM::Value qw/sql/;

    my $ida = $orm->insert(
        users => {
            name    => 'Ida',
            created => sql('CURRENT_TIMESTAMP'),
        },
    );
    $orm->handle('posts')->where({id => $post_id})->update({views => sql('views + ?', 2)});

=head1 PLAIN HASHREFS

DBIx::Class:

    my @data = $schema->resultset('Post')->search(
        undef,
        {result_class => 'DBIx::Class::ResultClass::HashRefInflator'},
    )->all;

DBIx::QuickORM:

    my @data  = $orm->handle('posts')->data_only->all;    # copies of the row cache's hashrefs
    my @bare  = $orm->handle('posts')->bare->all;         # hashrefs that are never put in the row cache
    my $title = $data[0]->{title};

B<NOTES:>

=over 4

=item 1.

To get hashrefs from every query of one table, pass C<< row_classes => {posts => undef} >> to C<new()>. For every table, pass C<< row_class => undef >> (L<DBIx::QuickORM::Manual::RowClasses>).

=item 2.

For timings of both ORMs, see L<DBIx::QuickORM::Manual::Optimizations>.

=back

=head1 RELATIONSHIPS

DBIx::Class:

    my $author = $post->author;     # belongs_to: a Result object
    my @posts  = $author->posts;    # has_many: the rows in list context
    my $rs     = $author->posts;    # a ResultSet in scalar context
    my $busy   = $author->search_related('posts', {views => {'>' => 5}})->count;
    my $new    = $author->create_related('posts', {title => 'New'});

DBIx::QuickORM:

    my $author = $post->follow_fk('users')->only;
    my @posts  = $author->follow_fk('posts')->all;
    my $h      = $author->follow_fk('posts');                      # a handle
    my $busy   = $h->and({views => {'>' => 5}})->count;
    my $new    = $author->insert_fk('posts', {title => 'New'});    # user_id is filled in
    $author->insert_many_fk('posts', {title => 'A'}, {title => 'B'});

B<NOTES:>

=over 4

=item 1.

Narrow a C<follow_fk()> handle with C<and()>. C<where()> replaces the key's condition too.

=item 2.

When two keys link the same tables, use the C<link> option to choose the key (L<DBIx::QuickORM::Manual::ForeignKeys>).

=item 3.

Outside void context, C<insert_many_fk()> returns an arrayref of the new rows. L</BULK WRITES> says what the ORM needs to return them.

=back

=head1 JOINS AND PREFETCH

DBIx::Class:

    my @posts = $schema->resultset('Post')->search(
        {'author.name' => 'Alice'},
        {
            prefetch => 'author',
            order_by => 'me.id',
        },
    );
    for my $post (@posts) {
        my $title  = $post->title;
        my $author = $post->author->name;    # prefetched: no second query
    }

DBIx::QuickORM:

    my @pairs = $orm->handle('posts')->join('users')->where({'users.name' => 'Alice'})->order_by('posts.id')->all;

    for my $pair (@pairs) {
        my $title  = $pair->row('posts')->field('title');
        my $author = $pair->row('users')->field('name');
    }

B<NOTES:>

=over 4

=item 1.

Join fields are named C<table.field>. There is no C<me> alias.

=item 2.

A join returns one join row for each row of the SQL result. A user with two posts is in two join rows, and both hold the same user row object. To collect the posts of each user, see L<DBIx::QuickORM::Manual::Joins/"USERS WITH THEIR POSTS">.

=back

=head1 INFLATION

DBIx::Class:

    __PACKAGE__->load_components('InflateColumn::DateTime');
    __PACKAGE__->add_columns(created => {data_type => 'timestamp'});

    my $year = $alice->created->year;

DBIx::QuickORM:

    my $year  = $alice->field('created')->datetime_ref->year;    # a lazy DateTime
    my $theme = $alice->field('prefs')->{theme};                 # JSON as Perl data
    my $text  = $alice->raw_field('created');                    # as the database returned it

    my $plain = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        types       => {users => {prefs => undef}},    # prefs stays text
    );

A type also deflates a DateTime in a condition, and inflates the result of
C<max()>:

    use DateTime;

    my $since  = DateTime->now->subtract(days => 7);
    my @recent = $orm->handle('users')->where({created => {'>' => $since}})->all;    # deflated to the column's format

    my $newest = $orm->handle('users')->fields({newest => [max => 'created']})->one;
    my $when   = $newest->field('newest')->datetime_ref;    # max() keeps the field's type

    # a value inside the JSON needs SQL, here for PostgreSQL
    use DBIx::QuickORM::Value qw/sql/;
    my @dark = $orm->handle('users')->where(sql("prefs->>'theme' = ?", 'dark'))->all;

B<NOTES:>

=over 4

=item 1.

QuickORM gives a field its type from the database scan, so timestamp, JSON,
UUID, and boolean fields inflate with nothing declared. The exception is JSON
on Oracle, Firebird, Exasol, and SQL Server before 2025, which store it as plain
text. There you name the type yourself, with
C<< types => {users => {prefs => 'JSON'}} >>
(L<DBIx::QuickORM::Manual::Dialects/JSON>). DBIx::Class needs a component and
column information in each result class.

=item 2.

If you give C<where()> a DateTime, a UUID string, or a boolean, the ORM
converts it to its stored form. DBIx::Class does not deflate a DateTime given to
C<search()>, so you format it yourself by calling C<datetime_parser()> on the
storage.

=item 3.

C<where()> does not convert Perl data for a JSON field. It reads the keys of a
hashref as SQL operators, so the database reports a syntax error. It reads an
arrayref as a list of values, and looks for a field that is equal to one of them.

=item 4.

C<min()>, C<max()>, and the functions in C<like_aggregates> keep the field's
type, so their results inflate too. In DBIx::Class, values from
C<get_column()> or from columns added with C<+select> come back as stored.

=item 5.

Every read of a field inflates the same way: C<field()>, C<fields()>, the
rows of a join, and aggregate rows. C<raw_field()> returns the value as the
database returned it.

=back

=head1 TRANSACTIONS

DBIx::Class:

    $schema->txn_do(sub {
        $schema->resultset('User')->create({name => 'Dave'});
    });

    my $guard = $schema->txn_scope_guard;
    $schema->resultset('User')->create({name => 'Eve'});
    $guard->commit;    # rolled back if the guard goes out of scope first

DBIx::QuickORM:

    $orm->txn(sub {
        $orm->insert(users => {name => 'Dave'});
    });    # commits on return, rolls back and rethrows on an exception

    my $txn = $orm->txn;
    $orm->insert(users => {name => 'Eve'});
    $txn->commit;    # rolled back, with a warning, if it goes out of scope first

B<NOTES:>

=over 4

=item 1.

A nested C<txn()> is always a savepoint. DuckDB and Exasol have no savepoints, so a nested C<txn()> croaks there.

=item 2.

If you fetched a row object before a transaction began, call C<refresh()> on it before you write it in that transaction. Otherwise C<update()> and C<delete()> on it croak. A nested C<txn()> does not need this for rows that you fetched in the outer transaction.

=back

=head1 BULK WRITES

DBIx::Class:

    $schema->resultset('User')->populate([{name => 'Fay'}, {name => 'Gus'}]);
    my $changed = $schema->resultset('Post')->search({views => 0})->update({views => 1});
    my $removed = $schema->resultset('Post')->search({views => {'<' => 0}})->delete;

DBIx::QuickORM:

    $orm->insert_many(users => [{name => 'Fay'}, {name => 'Gus'}]);    # in void context, nothing is read back
    my $changed = $orm->handle('posts')->where({views => 0})->update({views => 1});
    my $removed = $orm->handle('posts')->where({views => {'<' => 0}})->delete;

B<NOTES:>

=over 4

=item 1.

Outside void context, C<insert_many()> returns the new rows. For that, give every row its whole primary key, or use a database with C<RETURNING>. By default, if you leave out the keys, the call warns on a database with C<RETURNING> and croaks on the others, such as MySQL. With C<< count => 1 >> it returns the number of rows on every database (L<DBIx::QuickORM::Manual::BulkInsert>).

=item 2.

After C<update()> or C<delete()> on a handle, every row object that you already fetched from the table may be out of date. By default, C<update()> and C<delete()> on such a row object croak until you call C<refresh()> on it, even if its row did not change.

=back

=head1 COUNTS AND AGGREGATES

DBIx::Class:

    my $n   = $schema->resultset('Post')->count;
    my $top = $schema->resultset('Post')->get_column('views')->max;

    my @per_user = $schema->resultset('Post')->search(undef, {
        select   => [
            'user_id',
            {
                count => '*',
                -as   => 'posts',
            },
        ],
        as       => ['user_id', 'posts'],
        group_by => ['user_id'],
    });
    my $posts = $per_user[0]->get_column('posts');

DBIx::QuickORM:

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

=head1 ROW METHODS

DBIx::Class:

    package My::Schema::Result::User;
    # the Result class from above

    sub display_name {
        my $self = shift;
        return $self->name . ' <' . $self->email . '>';
    }

DBIx::QuickORM:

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

For row classes named after the tables, as C<load_namespaces()> does, pass
C<row_namespace>. The C<users> table gets C<My::Rows::Users>:

    my $named = DBIx::QuickORM->new(
        credentials   => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        row_namespace => 'My::Rows',
    );

Or let an ORM class find table classes (L<DBIx::QuickORM::Manual::OrmClasses>).
F<lib/My/Blog.pm>:

    package My::Blog;
    use DBIx::QuickORM::DSL ':orm';

    orm { tables 'My::Tables' };

    1;

F<lib/My/Tables/Users.pm>:

    package My::Tables::Users;
    use DBIx::QuickORM::DSL qw/:table :row/;

    table 'users';
    row { parent };

    sub display_name {
        my $self = shift;
        return $self->field('name') . ' <' . $self->field('email') . '>';
    }

    1;

=head1 SCHEMA BUILDING

DBIx::Class:

    $schema->deploy;    # CREATE TABLE from the Result classes

DBIx::QuickORM, with C<My::ORM> from L<DBIx::QuickORM::Manual::DocSchema>:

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

B<NOTES:>

=over 4

=item 1.

The ORM still reads every table from the database. From the schema code, it uses only the C<type> of each column (L<DBIx::QuickORM::Manual::SchemaBuilding>).

=back

=head1 RELATED ROWS AND CASCADING DELETES

To create a row with related rows:

    my $zed = $orm->txn(sub {
        my $zed = $orm->insert(users => {name => 'Zed'});
        $zed->insert_many_fk('posts', {title => 'One'}, {title => 'Two'});
        return $zed;
    });

To delete a row with its related rows, when the foreign key has no C<ON DELETE CASCADE>:

    $orm->txn(sub {
        $zed->refresh;    # read before the transaction, so not canonical in it
        $zed->follow_fk('posts')->delete;
        $zed->delete;
    });

DBIx::QuickORM never deletes related rows for you. If other rows still
reference the row, C<delete()> croaks with the database's error, unless the
foreign key has an C<ON DELETE> action such as C<CASCADE> or C<SET NULL>.

=head1 FEATURES WITHOUT AN EQUIVALENT

=over 4

=item * C<many_to_many()> - Join through the link table (L<DBIx::QuickORM::Manual::Joins/"JOINING THROUGH A THIRD TABLE">).

=item * Components and C<resultset_attributes()> - There is no replacement.

=item * C<DBIC_TRACE> - Set C<DBI_TRACE=1> in the environment. L<DBI> then prints each statement and its values, and also every other driver call, so the output is long.

=back

=head1 PERFORMANCE COMPARISONS

=head2 Operations

L<DBIx::QuickORM::Manual::Comparisons> has the operation tables, for both ORMs
and four others, on localhost and over a network. In short, these are the
localhost figures for QuickORM against DBIx::Class. QuickORM ran with its
default lookup table, C<Identity>, the slowest of the three.

=over 4

=item * One-row writes with no read-back are 1.4x to 2.8x faster.

=item * Writes that read the row back with a C<SELECT> are 4.0x to 8.4x faster. DBIx::Class's re-read costs a full C<find()>.

=item * A C<find()> by key is 8.0x to 14x faster, a join 6.7x to 7.3x, iterating with C<next()> 2.4x to 2.6x, and reading JSON 1.4x to 1.5x.

=item * Reading a DateTime and fetching documents without reading their JSON are about even.

=item * Rebuilding the ORM in a running process is 1.15x to 1.17x faster in DBIx::Class on the servers, and about even on SQLite. The comparison is not like for like. QuickORM reuses its earlier scan of the database, while DBIx::Class clones its compiled classes.

=back

For queries that return plain hashrefs, compared with DBIx::Class's
HashRefInflator, in the run that
L<DBIx::QuickORM::Manual::Optimizations/"THE NUMBERS"> describes:

=over 4

=item * C<bare()> was 1.5x to 1.6x faster.

=item * C<< data_only(canonical => 1) >> was 1.2x faster.

=item * C<data_only()> was slower, because it copies each hashref. HashRefInflator was 1.13x to 1.24x faster.

=back

=head2 Startup

The numbers are tables per second, so a higher number is better. They are for a
fresh process that loads its classes, builds the ORM, finds one row, and reads a
date and a JSON value from it.

=for highlighter language=text

    100 tables                      MariaDB  MySQL  PostgreSQL  SQLite
    QuickORM scan, no field types       629    614         596     684
    QuickORM scan                       319    315         307     329
    QuickORM table classes              288    283         278     295
    DBIx::Class classes                 523    523         515     532
    DBIx::Class with InflateColumn      292    291         288     297

    1,000 tables                    MariaDB  MySQL  PostgreSQL  SQLite
    QuickORM scan, no field types     2,950  3,090       3,510   3,860
    QuickORM scan                     2,000  2,080       2,240   2,380
    QuickORM table classes            1,280  1,310       1,360   1,410
    DBIx::Class classes               1,120  1,110       1,120   1,110
    DBIx::Class with InflateColumn      796    799         793     795

    10,000 tables                   MariaDB  MySQL  PostgreSQL  SQLite
    QuickORM scan, no field types     4,230      -       5,880   5,890
    QuickORM scan                     3,860      -       5,140   5,160
    QuickORM table classes            1,840      -       2,100   2,090
    DBIx::Class classes                 207      -         208     206

=over 4

=item * With 100 tables, DBIx::Class classes that inflate nothing start faster than QuickORM with field types. The scan without field types is the fastest.

=item * With 1,000 tables or more, every form of QuickORM starts faster than DBIx::Class. With 10,000 tables, the scan starts 19x to 25x faster than DBIx::Class classes.

=item * Schema::Loader is not in the table. It was last measured in an earlier run on a faster machine, where it was the slowest. With 1,000 tables it took 6.7 s on SQLite, 12 s on PostgreSQL, and 74 s on MariaDB. On MySQL, one such run takes over 8 minutes.

=back

B<NOTES:>

=over 4

=item 1.

QuickORM table classes are an ORM class with one class for each table. DBIx::Class classes are Result classes written by hand. Schema::Loader makes the Result classes when the program starts.

=item 2.

DBIx::Class classes without InflateColumn, Schema::Loader, and the scan without field types (C<< autotype => undef >>) do not inflate values.

=item 3.

A C<-> means that the setup was not measured. DBIx::Class with InflateColumn was not measured with 10,000 tables.

=item 4.

L<DBIx::QuickORM::Manual::Optimizations/"THE NUMBERS"> describes how the numbers were measured. The databases are MariaDB 12.3, MySQL 8.4, PostgreSQL 18, and SQLite.

=item 5.

L<DBIx::QuickORM::Manual::Optimizations/STARTUP> has the times in milliseconds, also for 10 tables, and the ways to start faster.

=back

=head1 SOURCE

The source code repository for DBIx-QuickORM can be found at
L<https://github.com/exodist/DBIx-QuickORM>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
