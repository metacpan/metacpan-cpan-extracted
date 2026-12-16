package DBIx::QuickORM::Manual::DBIC;
use strict;
use warnings;

our $VERSION = '0.000038';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::DBIC - Coming from DBIx::Class: the concepts mapped, and the same tasks side by side.

=head1 DESCRIPTION

This page maps DBIx::Class concepts to their DBIx::QuickORM counterparts, then
shows common tasks written both ways.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses. C<$orm> is an ORM over it. C<$schema> is a C<My::Schema>
with the Result classes shown in L</DEFINING THE SCHEMA>.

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

A row has no setters and no dirty state. C<update()> writes at once.

=item * belongs_to, has_many: scanned foreign keys, C<follow_fk()>

For keys the database does not declare, pass C<via> or C<fks> (L<DBIx::QuickORM::Manual::ForeignKeys>).

=item * create_related: C<insert_fk()>, C<insert_many_fk()>

=item * join, prefetch: C<join()>, C<left_join()>

Results are flat join rows (L<DBIx::QuickORM::Manual::Joins>).

=item * InflateColumn: types

The ORM picks each field's type from the type the database declares for it (L<DBIx::QuickORM::Manual::Types>).

=item * txn_do, txn_scope_guard: C<txn()>

A nested C<txn()> is always a savepoint (L<DBIx::QuickORM::Manual::Transactions>).

=item * deploy: schema building

An ORM class can describe its tables and create them
(L<DBIx::QuickORM::Manual::SchemaBuilding>).

=item * Independent result objects: one canonical copy per row

L<DBIx::QuickORM::Manual::Caching>, and L<DBIx::QuickORM::Manual::Glossary/"canonical copy"> for the term.

=item * get_column, select and as, group_by: computed fields in C<fields()>

L<DBIx::QuickORM::Manual::Aggregates>. C<< $row->get_column >> becomes C<raw_field()>.

=item * C<\'NOW()'>, C<\['? + 1', 2]>: C<sql()>

L<DBIx::QuickORM::Manual::Values>.

=item * new_result, insert, in_storage: C<vivify()>, C<insert()>, C<is_in_db()>

=item * find_or_create: C<find_or_insert()>

=item * HashRefInflator: C<data_only()>, C<bare()>

=item * populate: C<insert_many()>

=item * discard_changes: C<refresh()>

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

A foreign key the database does not declare:

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $entry = $orm->insert(
        audit_log => {
            user_id => $alice->field('id'),
            action  => 'login',
        },
    );
    my $by = $entry->follow_fk('users', via => {user_id => 'id'})->only;    # named for this call

    my $logged = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        fks         => {audit_log => {users => [{user_id => 'id'}]}},    # declared for every call
    );

    my @log = $logged->find(users => $alice->field('id'))->follow_fk('audit_log')->all;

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

DBIx::Class pings a connection before using it again. QuickORM does not ping by default. Pass C<< ping_after => $seconds >> to C<new()> to ping a connection that has been idle that long (L<DBIx::QuickORM::Manual::Background/LOST CONNECTIONS>).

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

C<find()> takes the primary key only (L<DBIx::QuickORM::Manual::Keys>).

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
    my $it    = $h->iter;    # an independent cursor over the same rows

    # a custom ResultSet method is a sub
    sub popular { $_[0]->and({views => {'>' => 5}}) }
    my $n = popular($hellos)->count;

    # SQL you write
    use DBIx::QuickORM::Value qw/sql/;
    my $titled = $h->and("title <> ''");
    my $short  = $h->and(sql('length(title) < ?', 8));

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
            created => sql('now()'),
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

L<DBIx::QuickORM::Manual::Optimizations> times both ORMs.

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
    my $more   = $author->insert_many_fk('posts', {title => 'A'}, {title => 'B'});

B<NOTES:>

=over 4

=item 1.

Narrow a C<follow_fk()> handle with C<and()>. C<where()> replaces the key's condition too.

=item 2.

When two keys link the same tables, use the C<link> option to choose the key (L<DBIx::QuickORM::Manual::ForeignKeys>).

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

Results are flat. A user with two posts appears in two join rows, and both hold the same user row object.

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

Types are a first-class part of QuickORM. They also apply to query values and
computed fields:

    my $since  = DateTime->now->subtract(days => 7);
    my @recent = $orm->handle('users')->where({created => {'>' => $since}})->all;    # deflated to the column's format

    my $newest = $orm->handle('users')->fields({newest => [max => 'created']})->one;
    my $when   = $newest->field('newest')->datetime_ref;    # max() keeps the field's type

B<NOTES:>

=over 4

=item 1.

QuickORM gives a field its type from the database scan, so timestamp, JSON,
UUID, and boolean fields inflate with nothing declared. DBIx::Class needs a component
and column information in each result class.

=item 2.

Values given to C<where()> are deflated with the field's type, so a DateTime
or a UUID string is converted to its stored form. DBIx::Class does
not deflate a DateTime given to C<search()>, so you format it yourself by calling
C<datetime_parser()> on the storage.

=item 3.

C<min()>, C<max()>, and the functions in C<like_aggregates> keep the field's
type, so their results inflate too. In DBIx::Class, values from
C<get_column()> or from columns added with C<+select> come back as stored.

=item 4.

Every read of a field inflates the same way: C<field()>, C<fields()>, the
rows of a join, and aggregate rows. C<raw_field()> returns the stored form when
you want it.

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

A nested C<txn()> is always a savepoint. DuckDB has no savepoints, so a nested C<txn()> croaks there.

=item 2.

If you fetched a row object before a root transaction began, C<update()> and C<delete()> on it croak inside the transaction until you call C<refresh()> on it.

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

Outside void context, C<insert_many()> returns the new rows, or their number with C<< count => 1 >> (L<DBIx::QuickORM::Manual::BulkInsert>).

=item 2.

After a bulk C<update()> or C<delete()>, C<update()> and C<delete()> croak by default on row objects you already fetched from the table, until you call C<refresh()> on them.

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

=head1 ONE COPY PER ROW

DBIx::Class:

    my $first  = $schema->resultset('User')->find($id);
    my $second = $schema->resultset('User')->find($id);    # a second, independent object

    $first->update({name => 'Ann'});
    my $old = $second->name;                        # still the name $second read
    $second->update({email => 'b@example.com'});    # writes only email: both changes survive
    $second->discard_changes;                       # now Ann

DBIx::QuickORM:

    my $first  = $orm->find(users => $id);
    my $second = $orm->find(users => $id);    # a second object over the same canonical data

    $first->update({name => 'Ann'});
    my $old     = $second->field('name');     # still the name $second read
    my $current = $second->is_canon;          # false: $first's write superseded it

    my $ok = eval { $second->update({email => 'b@example.com'}); 1 };    # croaks

    $second->refresh;                                # Ann, and canonical again
    $second->update({email => 'b@example.com'});

B<NOTES:>

=over 4

=item 1.

C<cas_update()> can write through a row object that is out of date. It writes only if the fields being changed still match the values last fetched into the object (L<DBIx::QuickORM::Manual::Caching>).

=back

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

The ORM still reads every table from the database. The schema code only writes the SQL (L<DBIx::QuickORM::Manual::SchemaBuilding>).

=back

=head1 WHAT YOU WRITE YOURSELF

To create a row with related rows:

    my $zed = $orm->txn(sub {
        my $zed = $orm->insert(users => {name => 'Zed'});
        $zed->insert_many_fk('posts', {title => 'One'}, {title => 'Two'});
        return $zed;
    });

Cascading deletes, without C<ON DELETE CASCADE> in the schema:

    $orm->txn(sub {
        $zed->refresh;    # read before the transaction, so not canonical in it
        $zed->follow_fk('posts')->delete;
        $zed->delete;
    });

B<NOTES:>

=over 4

=item 1.

DBIx::QuickORM never cascades. If you use neither form, deleting a referenced row croaks with the database's error.

=item 2.

These have no equivalent: C<many_to_many()> (join through the link table instead), C<update_or_create()>, components, and C<resultset_attributes()>.

=item 3.

C<DBI_TRACE> stands in for C<DBIC_TRACE>.

=back

=head1 PERFORMANCE COMPARISONS

These are the measured differences between QuickORM and DBIx::Class. Each
rate is one over the median time. The operations come from the
run in L<DBIx::QuickORM::Manual::Optimizations/"LOOKUP TABLES">, which has the
full tables and DBIx::Class's form of each write. Startup comes from the run
in L<DBIx::QuickORM::Manual::Optimizations/"THE NUMBERS">.

=head2 Operations

QuickORM ran with its default lookup table, C<Identity>, the slowest of the
three. Against DBIx::Class:

=over 4

=item * One-row writes with no read-back are 1.1x to 2.4x faster. Inserts with C<RETURNING> are 1.5x to 2.6x faster on PostgreSQL, the one database where DBIx::Class uses it.

=item * Writes that read the row back with a C<SELECT> (C<load> and C<load_txn>) are 2.0x to 4.9x faster. DBIx::Class's re-read costs a full C<find()>.

=item * A C<find()> by key is 5.4x to 7.8x faster, a join 5.6x to 6.2x, and iterating with C<next()> 2.0x to 2.2x.

=back

These are every row where DBIx::Class is level or ahead, all within the run's noise of about 10%:

=over 4

=item * Reading a DateTime is 0.98x to 0.99x, and 1.05x on SQLite. Both ORMs spend nearly all the time building the DateTime.

=item * On MySQL, reading JSON is 0.97x, fetching users without reading their JSON 0.97x, and fetching documents without reading their JSON 1.00x.

=back

On PostgreSQL, QuickORM is 0.92x when rebuilding the ORM in a running process,
within the noise. The comparison is not like for like. QuickORM reuses the
process's scan, while DBIx::Class clones compiled classes.

An earlier run on another machine compared plain hashrefs (see L<DBIx::QuickORM::Manual::Optimizations/"THE NUMBERS">). DBIx::Class's HashRefInflator was 1.09x to 1.30x faster than C<data_only()>, whose rows are copies. Two other QuickORM modes were faster than HashRefInflator: C<< data_only(canonical => 1) >> by 1.08x to 1.24x, and C<bare()> by 1.43x to 1.60x.

=head2 Startup

The table shows tables per second for a fresh process that loads, builds, and
finds one row. The figures come from the earlier startup run. Up to 1000
tables it used MariaDB 13.1 and MySQL 26.10, newer than the MariaDB 12.3 and
MySQL 8.4 used for the operations above.

Plain DBIx::Class classes, Schema::Loader, and QuickORM's scan without types
inflate nothing.

=over 4

=item * At 100 tables, plain DBIx::Class classes start faster than any QuickORM form with types. The scan without types is faster than all of them.

=item * At 1000 tables, every QuickORM form starts faster than either kind of DBIx::Class classes.

=item * At 10,000 tables, the scan starts 12x to 14x faster than plain DBIx::Class classes, the scan without types 13x to 17x, and table classes 7.1x to 8.0x. DBIx::Class's rate fell from about 2,500 tables a second at 1000 tables to about 470.

=item * DBIx::Class with inflation and Schema::Loader were not measured at 10,000 tables. Schema::Loader was not measured on MySQL at 1000 tables, where one run takes over 8 minutes.

=item * The 10,000-table run used MariaDB 12.3, and did not cover MySQL.

=back

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th>Setup</th><th>MariaDB</th><th>MySQL</th><th>PostgreSQL</th><th>SQLite</th><th>What it measures</th></tr>
</thead>
<tbody>
<tr><th colspan="6">100 tables</th></tr>
<tr><td>QORM scan, no types</td><td>1.74k/s</td><td>1.73k/s</td><td>1.55k/s</td><td>1.89k/s</td><td>Scan, no field types</td></tr>
<tr><td>QORM scan</td><td>764/s</td><td>770/s</td><td>716/s</td><td>799/s</td><td>Scan, with field types</td></tr>
<tr><td>QORM table classes</td><td>708/s</td><td>696/s</td><td>661/s</td><td>724/s</td><td>One class per table</td></tr>
<tr><td>DBIC classes</td><td>1.22k/s</td><td>1.22k/s</td><td>1.14k/s</td><td>1.24k/s</td><td>Hand-written result classes</td></tr>
<tr><td>DBIC + InflateColumn</td><td>686/s</td><td>683/s</td><td>666/s</td><td>708/s</td><td>Result classes with inflation</td></tr>
<tr><td>DBIC Schema::Loader</td><td>78.5/s</td><td>20.6/s</td><td>86.7/s</td><td>195/s</td><td>Classes made at startup</td></tr>
<tr><th colspan="6">1,000 tables</th></tr>
<tr><td>QORM scan, no types</td><td>6.15k/s</td><td>6.82k/s</td><td>6.72k/s</td><td>8.55k/s</td><td>Scan, no field types</td></tr>
<tr><td>QORM scan</td><td>4.08k/s</td><td>4.31k/s</td><td>4.32k/s</td><td>4.93k/s</td><td>Scan, with field types</td></tr>
<tr><td>QORM table classes</td><td>2.78k/s</td><td>2.97k/s</td><td>2.90k/s</td><td>3.08k/s</td><td>One class per table</td></tr>
<tr><td>DBIC classes</td><td>2.52k/s</td><td>2.57k/s</td><td>2.51k/s</td><td>2.57k/s</td><td>Hand-written result classes</td></tr>
<tr><td>DBIC + InflateColumn</td><td>1.88k/s</td><td>1.88k/s</td><td>1.86k/s</td><td>1.88k/s</td><td>Result classes with inflation</td></tr>
<tr><td>DBIC Schema::Loader</td><td>13.6/s</td><td>&ndash;</td><td>83.7/s</td><td>149/s</td><td>Classes made at startup</td></tr>
<tr><th colspan="6">10,000 tables</th></tr>
<tr><td>QORM scan, no types</td><td>6.21k/s</td><td>&ndash;</td><td>7.03k/s</td><td>7.86k/s</td><td>Scan, no field types</td></tr>
<tr><td>QORM scan</td><td>5.61k/s</td><td>&ndash;</td><td>6.15k/s</td><td>6.79k/s</td><td>Scan, with field types</td></tr>
<tr><td>QORM table classes</td><td>3.37k/s</td><td>&ndash;</td><td>3.58k/s</td><td>3.76k/s</td><td>One class per table</td></tr>
<tr><td>DBIC classes</td><td>471/s</td><td>&ndash;</td><td>475/s</td><td>469/s</td><td>Hand-written result classes</td></tr>
</tbody>
</table>

=end html

=head2 Schema::Loader

Schema::Loader is by far the slowest way to start. In the earlier startup run, at 1000 tables it took
6.7 s on SQLite, 12 s on PostgreSQL, and 74 s on MariaDB 13.1. That is 33x to 301x
the time of a QuickORM scan, and 17x to 186x the time of hand-written
DBIx::Class classes. On MySQL 26.10 it took 4.8 s at only 100 tables.

Its time, and how many times longer it took than the QuickORM scan, the scan
without types, and plain hand-written DBIx::Class classes:

At 10 tables:

=over 4


=item * MariaDB 13.1: 0.19 s, 1.7x the scan, 4.1x the scan without types, 3.0x plain DBIx::Class classes


=item * MySQL 26.10: 0.24 s, 1.9x the scan, 4.7x the scan without types, 3.7x plain DBIx::Class classes

=item * PostgreSQL 18: 0.27 s, 2.1x the scan, 4.5x the scan without types, 3.9x plain DBIx::Class classes

=item * SQLite: 0.17 s, 1.4x the scan, 3.5x the scan without types, 2.7x plain DBIx::Class classes

=back

At 100 tables:

=over 4


=item * MariaDB 13.1: 1.3 s, 9.7x the scan, 22x the scan without types, 16x plain DBIx::Class classes


=item * MySQL 26.10: 4.8 s, 37x the scan, 84x the scan without types, 59x plain DBIx::Class classes

=item * PostgreSQL 18: 1.2 s, 8.3x the scan, 18x the scan without types, 13x plain DBIx::Class classes

=item * SQLite: 0.51 s, 4.1x the scan, 9.7x the scan without types, 6.4x plain DBIx::Class classes

=back

At 1,000 tables:

=over 4


=item * MariaDB 13.1: 74 s, 301x the scan, 454x the scan without types, 186x plain DBIx::Class classes

=item * PostgreSQL 18: 12 s, 52x the scan, 80x the scan without types, 30x plain DBIx::Class classes

=item * SQLite: 6.7 s, 33x the scan, 58x the scan without types, 17x plain DBIx::Class classes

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
