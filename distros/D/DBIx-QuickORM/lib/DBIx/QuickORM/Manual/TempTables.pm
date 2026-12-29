package DBIx::QuickORM::Manual::TempTables;
use strict;
use warnings;

our $VERSION = '0.000041';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::TempTables - Temporary tables and views, and database views found by the scan, by example.

=head1 DESCRIPTION

This manual shows how to make temporary tables and views from a definition
or a query, and use them like any table. It also covers the database's own
views, which the scan finds and you query like tables.

=head1 TEMPORARY TABLES

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses. C<$id> is a user's id.

=for highlighter language=perl

    use DBIx::QuickORM::DSL ':temp';

    my $scores = $orm->temp_table(sub {
        column 'user_id' => sub { db_type 'integer'; primary_key; references 'users', 'id' };
        column 'score'   => {db_type => 'integer'};
        column 'token'   => sub { type 'UUID' };    # no db_type: the column type comes from the type class
        add_index 'score';
    });

    $scores->handle->insert({user_id => $id, score => 10});
    my $user = $orm->follow_fk($scores->name, {user_id => $id}, 'users')->only;

The block takes the column keywords of
L<DBIx::QuickORM::Manual::SchemaBuilding>. C<temp_table()> returns a
L<DBIx::QuickORM::Source::Table::Temp>. A generated table name is the default.
Pass C<< name => ... >> to choose the name, and call C<name()> to read it.

The block also gets the L<DBIx::QuickORM::SchemaBuilder::Table::Temp>
object, so you can call methods on it:

    my $ranks = $orm->temp_table(sub {
        my $t = shift;
        $t->add_column('user_id', {db_type => 'integer', primary_key => 1});
        $t->add_field('rank', {db_type => 'integer'});    # adds a column
    });

Without the DSL or a block, pass a hashref of columns:

    my $visits = $orm->temp_table(
        pk => ['user_id', 'day'],
        {
            user_id => {
                db_type    => 'integer',
                not_null   => 1,
                references => ['users', 'id'],
            },
            day     => {db_type => 'date',    not_null => 1},
            count   => {db_type => 'integer', default  => 0},
        },
    );

B<NOTES:>

=over 4

=item 1.

Import C<:temp> with a C<use> statement of its own, after any DSL blocks in the package.

=item 2.

The keywords stay in the package. In a module, put C<no DBIx::QuickORM::DSL;> after the last place you use them.

=item 3.

If you pass a hashref of columns, the columns are created in name order. Use a block for another order.

=item 4.

C<add_index> takes columns, and optionally C<name>, C<unique>, C<dialect>, and C<using> (PostgreSQL, MySQL and MariaDB only). It cannot make partial indexes. On PostgreSQL, pass the C<using> option as C<\$sql>, such as C<\q{btree (lower(name))}>, for an expression index.

=back

=head2 Temporary tables from a query

    my $busy = $orm->temp_table(
        pk => ['id'],
        $orm->handle('posts')->where({views => {'>' => 100}}),
    );
    my $mine = $orm->temp_table(name => 'mine', \['SELECT id, title FROM posts WHERE user_id = ?', $id]);

B<NOTES:>

=over 4

=item 1.

Wrap a C<SELECT> as C<\[$sql]> even with no binds. A plain C<\$sql> is a whole C<CREATE TEMPORARY TABLE> statement.

=item 2.

The database picks the column types, which may not match the source's. SQLite keeps few of them.

=item 3.

The query copies no key. C<pk> tells the ORM which fields identify a row, so it can cache rows and C<find()> them. The database does not enforce it.

=back

To choose the columns and keys yourself, describe the table in the block, and
return the handle or SQL whose rows fill it:

    my $staged = $orm->temp_table(sub {
        column 'id'    => {db_type => 'integer', primary_key => 1};
        column 'title' => {db_type => 'text'};
        $orm->handle('posts')->fields(['id', 'title']);
    });

B<NOTES:>

=over 4

=item 1.

The block may return a handle or C<\[$sql, @binds]>. Anything else it returns is ignored.

=item 2.

Instead of returning the handle or C<\[$sql, @binds]> from the block, you can pass it to the C<fill> keyword, or to C<< $t->fill(...) >>, anywhere in the block.

=item 3.

When a handle fills the table, the ORM matches columns by name, so every field the handle selects must be a column. A table handle always selects its primary key.

=item 4.

When C<\[$sql, @binds]> fills the table, the ORM matches columns by position, in the order they were added.

=back

=head2 Temporary tables kept on a handle

    my $h    = $orm->handle('posts')->where({views => 0});
    my $t    = $h->temp_table(pk => ['id']);    # creates it
    my $same = $h->temp_table;                  # the same object

    $t->drop;
    $t = $h->temp_table->is_live ? $h->temp_table : $h->temp_table(rebuild => 1);

B<NOTES:>

=over 4

=item 1.

C<temp_table()> on the same handle returns the same object, even after its table is dropped. Pass C<< rebuild => 1 >> to create the table again.

=item 2.

C<temp_view()> on the same handle also returns the same object, even after its view is dropped. Pass C<< rebuild => 1 >> to create the view again.

=item 3.

If you call a modifier such as C<where()> on the handle, the new handle does not keep the table.

=item 4.

C<temp_table()> croaks on a handle in C<async>, C<aside>, or C<forked> mode. C<sync()> returns a copy of the handle without the mode.

=back

=head2 Column types

    my $moods = $orm->temp_table(sub {
        column 'user_id' => {db_type => 'integer', primary_key => 1};
        column 'mood'    => sub { enum [qw/happy sad/]; not_null };
    });

A column's type is the first of:

=over 4

=item * C<db_type 'varchar(20)'>, as written.

=item * C<< db_type {postgresql => ..., any_mysql => ..., any => ...} >>, keyed by dialect key (L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>).

=item * The column type for the C<type> class (L<DBIx::QuickORM::Manual::Dialects/"COLUMN TYPES">). UUID is C<uuid>, or C<binary(16)> on MySQL and on MariaDB before 10.7. JSON is C<jsonb> on PostgreSQL, C<json> elsewhere. DateTime is C<timestamptz> on PostgreSQL and DuckDB, C<datetime(6)> on MySQL and MariaDB, C<datetime> on SQLite.

=back

If none of these sets a type, the build croaks.

B<NOTES:>

=over 4

=item 1.

An enum column is C<text> with a C<CHECK> on PostgreSQL, DuckDB, and SQLite, and C<ENUM(...)> on MySQL and MariaDB. The ORM creates no enum type, since the type would outlive the table.

=item 2.

In an ORM class, C<enum 'mood'> in a column uses the values of the class's named enum C<mood>.

=item 3.

C<identity> is an identity on PostgreSQL 10+, C<AUTO_INCREMENT> on MySQL and MariaDB (the column must be a key), and a temporary sequence on DuckDB. On SQLite it is the rowid when the column is the sole C<integer> primary key. On SQLite, an identity column outside the primary key is numbered by a trigger and a helper table. An identity column in the primary key must be its sole C<integer> column.

=item 4.

C<generated \'score * 2'> computes a column. DuckDB computes it on read, and the other databases store it. PostgreSQL needs 12+.

=back

=head2 Foreign keys

    my $teams = $orm->temp_table(
        name => 'teams',
        sub {
            column 'id'   => {db_type => 'integer', primary_key => 1};
            column 'name' => {db_type => 'text'};
        },
    );

    my $roster = $orm->temp_table(
        name => 'roster',
        sub {
            column 'user_id' => sub { db_type 'integer'; primary_key; references 'users', 'id' };
            column 'team_id' => sub { db_type 'integer'; references 'teams', 'id' };
        },
    );

    $teams->handle->insert({id => 1, name => 'Blue'});
    $roster->handle->insert({user_id => $id, team_id => 1});

    my $entry  = $orm->find(roster => $id);
    my $member = $entry->follow_fk('users')->only;    # an ordinary table
    my $team   = $entry->follow_fk('teams')->only;    # another temporary table
    my @pairs  = $orm->handle('roster')->join('teams')->all;

B<NOTES:>

=over 4

=item 1.

C<references> and C<foreign_key> declare the key to the ORM only, so the database does not enforce it. C<follow_fk()> and joins use the key in either direction.

=item 2.

Most databases refuse a key from a temporary table to an ordinary one.

=item 3.

Since no database key exists to carry them out, C<on_delete> and C<on_update> croak.

=back

=head1 TEMPORARY VIEWS

C<$post_id> is the id of one of the user's posts.

    my $quiet  = $orm->temp_view($orm->handle('posts')->where({views => 0}));
    my @titles = map { $_->field('title') } $quiet->handle->all;

    my $named = $orm->temp_view(
        name => 'by_author',
        pk   => ['id'],
        \['SELECT id, title FROM posts WHERE user_id = ?', $id],
    );
    my $post = $orm->find(by_author => $post_id);

C<temp_view()> takes C<\$sql>, C<\[$sql, @binds]>, or a handle. A view
reads its tables each time you query it. A temporary table made from a query
holds the rows of one read.

B<NOTES:>

=over 4

=item 1.

MySQL and MariaDB have no temporary views, so C<temp_view()> croaks there. On Oracle, SQL Server, Firebird, and Exasol, both C<temp_table()> and C<temp_view()> croak (L<DBIx::QuickORM::Manual::Dialects/TEMPORARY TABLES AND VIEWS>).

=item 2.

The binds are written into the view as literals, so the view keeps the values it was created with.

=item 3.

Each C<?> in the SQL text is taken for a placeholder, so a question mark inside an SQL string cannot be used. A question mark in a bind value is fine.

=item 4.

Pass C<pk> to set the view's primary key.

=back

=head1 LIFETIME

    my $again = $orm->temp($scores->name);
    $again->drop;

    my @names = $orm->temp_tables;    # what is left, sorted by name

C<temp()> returns a new object for a name, and C<temp_tables()> returns the names.

B<NOTES:>

=over 4

=item 1.

A temporary table or view belongs to the connection that made it, and lasts until dropped or until that connection ends. Nothing is dropped when an object goes out of scope.

=item 2.

In a long-running process, drop what you no longer need. Drop views before the tables they read.

=item 3.

Once a temporary table or view is gone, C<handle()> and C<drop()> on its object croak, and C<is_live()> returns false. C<< $orm->handle($name) >> croaks too. A handle made before the drop croaks as well, even when a newer table took the name.

=item 4.

If you drop a table that a temporary view reads, the database decides what happens. PostgreSQL refuses. SQLite and DuckDB leave a view that fails when used.

=item 5.

A forked child cannot use the parent's temporary tables and views. The child opens its own connection where it can (not with a given C<dbh>, an in-memory SQLite database, or DuckDB).

=item 6.

C<aside> and C<forked> queries run on a second connection, so they croak on a temporary table or view.

=item 7.

Dropping a temporary table or view through the ORM also drops the prepared statements that name it, so a new table or view under that name can safely use other column types. If you drop and create the table again with SQL on the C<dbh>, the old statements stay, and PostgreSQL refuses them once a column's type has changed ("cached plan must not change result type").

=back

=head1 TRANSACTIONS

    my $txn = $orm->txn;
    my $t   = $orm->temp_table(sub { column 'n' => {db_type => 'integer'} });
    $txn->rollback;
    my $live = $t->is_live;    # false: the rollback removed the table, on every database

A rollback restores the temporary tables and views that existed when its
transaction or savepoint began.

B<NOTES:>

=over 4

=item 1.

A temporary table or view created and dropped inside the transaction stays gone.

=item 2.

MySQL and MariaDB do not roll these back, so the ORM does it. On rollback it drops the temporary tables and views created in the transaction. A temporary table or view that you drop inside a transaction is not dropped until the outermost commit.

=item 3.

A name dropped inside a transaction cannot be reused until that transaction ends.

=back

=head1 VIEWS IN THE SCAN

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        pks         => {popular_posts => ['id']},
    );

    my $post = $orm->find(popular_posts => $post_id);

The scan finds views, and PostgreSQL's materialized views. Handles, joins,
and aggregates work on them too.

B<NOTES:>

=over 4

=item 1.

A view has no primary key unless you set one with C<pks>, or with C<pk> in its C<view> sub.

=item 2.

If a view has a key, its rows are cached, and C<find()>, C<update()>, C<delete()>, and C<refresh()> work on them. Whether a write through a view succeeds is up to the database.

=item 3.

A write to a table does not update rows read through its views, and a write through a view does not update rows read from the table. Row objects you already fetched keep the old values, and C<find()> can return the old values too while the row is cached. Call C<refresh()> on rows that must be current.

=back

=cut

1;

__END__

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
