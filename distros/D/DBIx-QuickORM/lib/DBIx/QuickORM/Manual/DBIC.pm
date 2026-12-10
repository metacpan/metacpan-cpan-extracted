package DBIx::QuickORM::Manual::DBIC;
use strict;
use warnings;

our $VERSION = '0.000035';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::DBIC - Coming from DBIx::Class: the concepts mapped, and the same tasks side by side.

=head1 DESCRIPTION

DBIx::Class concepts mapped to DBIx::QuickORM ones, then common tasks written
both ways.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses. C<$orm> is an ORM over it. C<$schema> is a C<My::Schema>
with the Result classes L</DEFINING THE SCHEMA> shows.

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

=item * belongs_to, has_many: scanned foreign keys, C<follow_fk>

For keys the database does not declare, pass C<via> or C<fks> (L<DBIx::QuickORM::Manual::ForeignKeys>).

=item * create_related: C<insert_fk>, C<insert_many_fk>

=item * join, prefetch: C<join>, C<left_join>

Results are flat join rows (L<DBIx::QuickORM::Manual::Joins>).

=item * InflateColumn: types

The ORM picks each field's type from the type the database declares for it (L<DBIx::QuickORM::Manual::Types>).

=item * txn_do, txn_scope_guard: C<txn>

A nested C<txn()> is always a savepoint (L<DBIx::QuickORM::Manual::Transactions>).

=item * deploy: schema building

An ORM class can describe its tables and create them
(L<DBIx::QuickORM::Manual::SchemaBuilding>).

=item * Independent result objects: one canonical copy per row

L<DBIx::QuickORM::Manual::Caching>.

=item * get_column, select and as, group_by: computed fields in C<fields>

L<DBIx::QuickORM::Manual::Aggregates>. C<< $row->get_column >> becomes C<raw_field()>.

=item * C<\'NOW()'>, C<\['? + 1', 2]>: C<sql()>

L<DBIx::QuickORM::Manual::Values>.

=item * new_result, insert, in_storage: C<vivify>, C<insert>, C<is_in_db>

=item * find_or_create: C<find_or_insert>

=item * HashRefInflator: C<data_only>, C<bare>

=item * populate: C<insert_many>

=item * discard_changes: C<refresh>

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
        # read back after create, like the key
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
    my $post  = $orm->insert(posts => {user_id => $alice->field('id'), title => 'Hello'});

    my $author = $post->follow_fk('users')->only;                 # a scanned foreign key
    my $year   = $alice->field('created')->datetime_ref->year;    # a lazy DateTime, from the field's type

A foreign key the database does not declare:

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $entry = $orm->insert(audit_log => {user_id => $alice->field('id'), action => 'login'});
    my $by    = $entry->follow_fk('users', via => {user_id => 'id'})->only;    # named for this call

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

DBIx::Class pings a connection before using it again. Pass C<ping_after> to C<new()> for the same (L<DBIx::QuickORM::Manual::Background/LOST CONNECTIONS>).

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
        users => {name => 'Carol', email => 'carol@example.com'},
        by    => ['email'],
    );

    my $draft = $orm->vivify(users => {name => 'Draft'});    # not in the database yet
    $draft->modify({email => 'draft@example.com'});
    $draft->insert;
    my $stored = $draft->is_in_db;                           # true

B<NOTES:>

=over 4

=item 1.

C<only()> croaks when more than one row matches. C<single()> warns and returns the first.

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

C<first()> fetches every row, then hands out the first. C<one()> fetches a single row with C<LIMIT 1>, unless the handle already holds the rows.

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
makes it an C<OR> of equalities. C<arrays_as_or()> on a handle gives the
C<OR> form. A handle given as a value is a subquery.

=head1 LITERAL SQL

DBIx::Class:

    my $ida = $schema->resultset('User')->create({name => 'Ida', created => \'NOW()'});
    $schema->resultset('Post')->search({id => $post_id})->update({views => \['views + ?', 2]});

DBIx::QuickORM:

    use DBIx::QuickORM::Value qw/sql/;

    my $ida = $orm->insert(users => {name => 'Ida', created => sql('now()')});
    $orm->handle('posts')->where({id => $post_id})->update({views => sql('views + ?', 2)});

=head1 PLAIN HASHREFS

DBIx::Class:

    my @data = $schema->resultset('Post')->search(
        undef,
        {result_class => 'DBIx::Class::ResultClass::HashRefInflator'},
    )->all;

DBIx::QuickORM:

    my @data  = $orm->handle('posts')->data_only->all;    # copies of the row cache's hashrefs
    my @bare  = $orm->handle('posts')->bare->all;         # hashrefs the cache never sees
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

When two keys link the same tables, C<link> picks one (L<DBIx::QuickORM::Manual::ForeignKeys>).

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

A DateTime or a UUID string given to C<where()> is deflated as an insert
deflates it. DBIx::Class does not deflate a DateTime given to C<search()>, so you format it
yourself with the storage's C<datetime_parser()>.

=item 3.

C<min()>, C<max()>, and the functions in C<like_aggregates> keep the field's
type, so their results inflate too. In DBIx::Class, values from
C<get_column()> or from columns added with C<+select> come back as stored.

=item 4.

Every read of a field inflates the same way: C<field()>, C<fields()>, the
rows of a join, and aggregate rows. C<raw_field()> gives the stored form when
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

Rows read before a root transaction are not canonical inside it. A write through one croaks until you call C<refresh()> on it.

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

Outside void context, C<insert_many()> returns the new rows (L<DBIx::QuickORM::Manual::BulkInsert>).

=item 2.

After a bulk write, the row objects you hold stop being canonical, so a write through one croaks until you call C<refresh()> on it.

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

C<cas_update()> writes a stale row by comparing with the database (L<DBIx::QuickORM::Manual::Caching>).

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
        deploy      => 1,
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

These are the measured differences between QuickORM and DBIx::Class on each
database, from the runs described in
L<DBIx::QuickORM::Manual::Optimizations/"THE NUMBERS">. Each rate is one over
the median time.

=head2 Operations

=over 4

=item * The tables are HTML. They show on MetaCPAN and other HTML views of this page, not in C<perldoc>.

=item * Each database has a QuickORM (QORM) and a DBIx::Class (DBIC) column. The higher rate is in bold. Rates within 2% of each other are a tie, both in italics.

=item * The tables cover the latest version of each database measured: MariaDB 13.1, MySQL 26.10, PostgreSQL 18, and SQLite. Older versions measured within a few percent of these.

=item * Rates are in thousands a second unless marked: C</s> for under a thousand a second, C<m/s> for millions. The startup table marks every rate. Rows that read or insert many rows count rows a second. The others count operations a second.

=item * Most rows compare the default forms, row objects on both sides. The C<bare()> row compares QuickORM's hashrefs with DBIx::Class's HashRefInflator.

=back

Where QuickORM is not faster:

=over 4

=item * HashRefInflator is 1.16x to 1.36x faster than C<data_only()>, which hands out copies. C<< data_only(canonical => 1) >> is 1.07x to 1.18x faster than HashRefInflator, and C<bare()> 1.24x to 1.62x.

=item * Reading a DateTime is even (0.98x to 1.00x), except on SQLite (1.08x). Both ORMs spend nearly all the time building the DateTime.

=item * One UPDATE of 1000 rows is even on MariaDB and MySQL (1.02x). The database does most of the work. It is 1.13x on PostgreSQL and 1.21x on SQLite.

=back

=begin html

<table border="1" cellspacing="0" cellpadding="4">
<thead>
<tr><th rowspan="2">Operation</th><th colspan="2">MariaDB</th><th colspan="2">MySQL</th><th colspan="2">PostgreSQL</th><th colspan="2">SQLite</th><th rowspan="2">What it measures</th></tr>
<tr><th>QORM</th><th>DBIC</th><th>QORM</th><th>DBIC</th><th>QORM</th><th>DBIC</th><th>QORM</th><th>DBIC</th></tr>
</thead>
<tbody>
<tr><td><code>find(pk)</code></td><td><strong>56.5</strong></td><td>6.31</td><td><strong>43.1</strong></td><td>5.93</td><td><strong>54.7</strong></td><td>6.39</td><td><strong>73.2</strong></td><td>6.60</td><td>find() by primary key</td></tr>
<tr><td><code>all()</code></td><td><strong>693</strong></td><td>573</td><td><strong>629</strong></td><td>517</td><td><strong>606</strong></td><td>540</td><td><strong>655</strong></td><td>565</td><td>Rows fetched as row objects</td></tr>
<tr><td><code>bare()</code></td><td><strong>1.59m/s</strong></td><td>986</td><td><strong>1.31m/s</strong></td><td>845</td><td><strong>1.15m/s</strong></td><td>922</td><td><strong>1.38m/s</strong></td><td>971</td><td>Rows as hashrefs, no cache</td></tr>
<tr><td><code>next()</code></td><td><strong>440</strong></td><td>234</td><td><strong>403</strong></td><td>224</td><td><strong>410</strong></td><td>226</td><td><strong>424</strong></td><td>230</td><td>Rows walked with an iterator</td></tr>
<tr><td><code>follow_fk() to one</code></td><td><strong>16.0</strong></td><td>5.07</td><td><strong>14.0</strong></td><td>4.74</td><td><strong>14.0</strong></td><td>5.07</td><td><strong>16.6</strong></td><td>5.16</td><td>A post&#x27;s author, by foreign key</td></tr>
<tr><td><code>follow_fk() to many</code></td><td><strong>12.5</strong></td><td>4.78</td><td><strong>10.7</strong></td><td>4.29</td><td><strong>11.5</strong></td><td>4.74</td><td><strong>12.6</strong></td><td>4.90</td><td>A user&#x27;s 10 posts, by foreign key</td></tr>
<tr><td><code>join()</code></td><td><strong>69.6</strong></td><td>21.9</td><td><strong>67.1</strong></td><td>20.9</td><td><strong>65.3</strong></td><td>20.8</td><td><strong>65.7</strong></td><td>21.5</td><td>Rows of posts joined to authors</td></tr>
<tr><td><code>group_by()</code></td><td><strong>947/s</strong></td><td>616/s</td><td><strong>164/s</strong></td><td>148/s</td><td><strong>463/s</strong></td><td>366/s</td><td><strong>648/s</strong></td><td>475/s</td><td>GROUP BY into 1000 groups</td></tr>
<tr><td><code>count()</code></td><td><strong>54.9</strong></td><td>6.90</td><td><strong>2.24</strong></td><td>1.74</td><td><strong>2.62</strong></td><td>1.90</td><td><strong>62.7</strong></td><td>7.30</td><td>count() queries</td></tr>
<tr><td><code>DateTime field</code></td><td><i>42.2</i></td><td><i>43.0</i></td><td><i>41.3</i></td><td><i>41.3</i></td><td><i>42.3</i></td><td><i>42.2</i></td><td><strong>43.2</strong></td><td>40.0</td><td>Rows read for a DateTime</td></tr>
<tr><td><code>JSON field</code></td><td><strong>320</strong></td><td>274</td><td><strong>261</strong></td><td>240</td><td><strong>295</strong></td><td>255</td><td><strong>303</strong></td><td>265</td><td>Rows read for a JSON value</td></tr>
<tr><td><code>6 KB JSON read</code></td><td><strong>26.5</strong></td><td>14.0</td><td><strong>16.4</strong></td><td>10.7</td><td><strong>27.7</strong></td><td>14.3</td><td><strong>28.5</strong></td><td>14.8</td><td>Rows of 6 KB documents, JSON read</td></tr>
<tr><td><code>insert()</code></td><td><strong>24.4</strong></td><td>9.64</td><td><strong>21.9</strong></td><td>8.40</td><td><strong>27.4</strong></td><td>8.65</td><td><strong>27.5</strong></td><td>9.11</td><td>Insert one row, get it back</td></tr>
<tr><td><code>insert_many()</code></td><td><strong>127</strong></td><td>11.9</td><td><strong>96.3</strong></td><td>11.8</td><td><strong>96.1</strong></td><td>10.7</td><td><strong>168</strong></td><td>14.5</td><td>Insert many rows, get them back</td></tr>
<tr><td><code>insert_many(), void</code></td><td><strong>177</strong></td><td>71.8</td><td><strong>150</strong></td><td>60.3</td><td><strong>128</strong></td><td>75.3</td><td><strong>285</strong></td><td>251</td><td>Insert many rows, nothing back</td></tr>
<tr><td><code>update()</code></td><td><strong>23.3</strong></td><td>13.0</td><td><strong>17.6</strong></td><td>10.8</td><td><strong>17.6</strong></td><td>13.0</td><td><strong>20.1</strong></td><td>13.2</td><td>Update a fetched row</td></tr>
<tr><td><code>update() of many</code></td><td><i>628/s</i></td><td><i>617/s</i></td><td><i>414/s</i></td><td><i>408/s</i></td><td><strong>362/s</strong></td><td>321/s</td><td><strong>5.49</strong></td><td>4.52</td><td>One UPDATE of 1000 rows</td></tr>
<tr><td><code>txn()</code></td><td><strong>12.1</strong></td><td>7.34</td><td><strong>11.0</strong></td><td>6.40</td><td><strong>14.4</strong></td><td>7.61</td><td><strong>15.0</strong></td><td>8.27</td><td>A transaction holding one insert</td></tr>
<tr><td><code>savepoint</code></td><td><strong>14.2</strong></td><td>8.15</td><td><strong>14.4</strong></td><td>7.74</td><td><strong>14.2</strong></td><td>7.35</td><td><strong>19.4</strong></td><td>7.77</td><td>A savepoint holding one insert</td></tr>
</tbody>
</table>

=end html

=head2 Startup

Tables a second, for a fresh process that loads, builds, and finds one row.
Plain DBIx::Class classes and Schema::Loader inflate nothing, like the scan
without types.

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

Schema::Loader is by far the slowest way to start. At 1000 tables it took
6.7 s on SQLite, 12 s on PostgreSQL, and 74 s on MariaDB. That is 33x to 301x
the time of a QuickORM scan, and 17x to 186x the time of hand-written
DBIx::Class classes. On MySQL it took 4.8 s at only 100 tables.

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
