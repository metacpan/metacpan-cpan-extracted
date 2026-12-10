package DBIx::QuickORM::Manual::TempTables;
use strict;
use warnings;

our $VERSION = '0.000035';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::TempTables - Temporary tables and views, and the views the scan finds, by example.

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
        column 'token'   => sub { type 'UUID' };    # the type picks the column type
        add_index 'score';
    });

    $scores->handle->insert({user_id => $id, score => 10});
    my $user = $orm->follow_fk($scores->name, {user_id => $id}, 'users')->only;

The block takes the column keywords of
L<DBIx::QuickORM::Manual::SchemaBuilding>. C<temp_table()> returns a
L<DBIx::QuickORM::Source::Table::Temp>. Its C<name()> is made up unless you
pass C<< name => ... >>.

The block also gets the L<DBIx::QuickORM::SchemaBuilder::Table::Temp>
object, so you can call methods on it:

    my $ranks = $orm->temp_table(sub {
        my $t = shift;
        $t->add_column('user_id', {db_type => 'integer', primary_key => 1});
        $t->add_field('rank', {db_type => 'integer'});    # the same as add_column()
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

C<:temp> goes in a C<use> of its own, after any DSL blocks in the package.

=item 2.

The keywords stay in the package. In a module, put C<no DBIx::QuickORM::DSL;> after the last place you use them.

=item 3.

If you pass a hashref of columns, the columns are created in name order. Use a block for another order.

=item 4.

C<add_index> takes columns, and optionally C<name>, C<unique>, and C<using> (PostgreSQL and MySQL only). It cannot make partial or expression indexes.

=back

=head2 From a query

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

To choose the columns and keys yourself, describe the table and return what
fills it:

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

C<fill> does the same anywhere in the block, as a keyword or C<< $t->fill(...) >>.

=item 3.

When a handle fills the table, the ORM matches columns by name, so every field the handle selects must be a column. A table handle always selects its primary key.

=item 4.

When C<\[$sql, @binds]> fills the table, the ORM matches columns by position, in the order they were added.

=back

=head2 Kept on a handle

    my $h    = $orm->handle('posts')->where({views => 0});
    my $t    = $h->temp_table(pk => ['id']);    # creates it
    my $same = $h->temp_table;                  # the same object

    $t->drop;
    $t = $h->temp_table->is_live ? $h->temp_table : $h->temp_table(rebuild => 1);

B<NOTES:>

=over 4

=item 1.

The handle gives back the same object, even once its table is gone. C<< rebuild => 1 >> makes a new one.

=item 2.

C<temp_view()> on a handle works the same way.

=item 3.

A handle made from it by a modifier, such as C<where()>, does not keep the table.

=item 4.

C<temp_table()> croaks on a handle in C<async>, C<aside>, or C<forked> mode. C<sync()> gives a copy without the mode.

=back

=head2 Column types

    my $moods = $orm->temp_table(sub {
        column 'user_id' => {db_type => 'integer', primary_key => 1};
        column 'mood'    => sub { enum [qw/happy sad/]; not_null };
    });

A column's type is the first of:

=over 4

=item * C<db_type 'varchar(20)'>, as written.

=item * C<< db_type {postgresql => ..., any_mysql => ..., any => ...} >>, by dialect as in L<DBIx::QuickORM::Manual::SchemaBuilding/"Per-database values">.

=item * The column type that C<type> picks. UUID is C<uuid>, or C<binary(16)> on MySQL and on MariaDB before 10.7. JSON is C<jsonb> on PostgreSQL, C<json> elsewhere. DateTime is C<timestamptz> on PostgreSQL and DuckDB, C<datetime(6)> on MySQL and MariaDB, C<datetime> on SQLite.

=back

If none of these gives a type, the build croaks.

B<NOTES:>

=over 4

=item 1.

An enum column is C<text> with a C<CHECK> on PostgreSQL, DuckDB, and SQLite, and C<ENUM(...)> on MySQL and MariaDB. The ORM creates no enum type, since the type would outlive the table.

=item 2.

In an ORM class, C<enum 'mood'> uses the class's named enum the same way.

=item 3.

C<identity> is an identity on PostgreSQL 10+, C<AUTO_INCREMENT> on MySQL and MariaDB (the column must be a key), the rowid on SQLite (a sole C<integer> primary key only), and a temporary sequence on DuckDB.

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

C<references> and C<foreign_key> add the key to the ORM's map only. C<follow_fk()> and joins use it in either direction.

=item 2.

The ORM does not create the key in the database, so the database enforces nothing. Most databases refuse a key from a temporary table to an ordinary one.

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

MySQL and MariaDB have no temporary views, so C<temp_view()> croaks there.

=item 2.

The binds are written into the view as literals, so the view keeps the values it was created with.

=item 3.

Each C<?> in the SQL text is taken for a placeholder, so a question mark inside an SQL string cannot be used. A question mark in a bind value is fine.

=item 4.

C<pk> gives the view a primary key.

=back

=head1 LIFETIME

    my $again = $orm->temp($scores->name);
    $again->drop;

    my @names = $orm->temp_tables;    # what is left, sorted by name

C<temp()> gives a new object for a name, and C<temp_tables()> lists the names.

B<NOTES:>

=over 4

=item 1.

A temporary table or view belongs to the connection that made it, and lasts until dropped or until that connection ends. Nothing is dropped when an object goes out of scope.

=item 2.

In a long-running process, drop what you no longer need. Drop views before the tables they read.

=item 3.

Once a temporary table or view is gone, C<handle()> and C<drop()> on its object croak, and C<is_live()> returns false. C<< $orm->handle($name) >> croaks too, as does a handle made before, even when a newer table took the name.

=item 4.

If you drop a table that a temporary view reads, the database decides what happens. PostgreSQL refuses. SQLite and DuckDB leave a view that fails when used.

=item 5.

A forked child cannot use the parent's temporary tables and views. The child opens its own connection where it can (not with a given C<dbh>, an in-memory SQLite database, or DuckDB).

=item 6.

C<aside> and C<forked> queries run on a second connection, so they croak on a temporary table or view.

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

MySQL and MariaDB do not roll these back, so the ORM does it. It drops what the transaction created, and holds back drops until the outermost commit.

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

The scan finds views, and PostgreSQL's materialized views. They work as
tables for handles, joins, and aggregates.

B<NOTES:>

=over 4

=item 1.

A view has no primary key unless C<pks>, or C<pk> in its C<view> sub, gives one.

=item 2.

If a view has a key, its rows are cached, and C<find()>, C<update()>, C<delete()>, and C<refresh()> work. Whether a write through a view succeeds is up to the database.

=item 3.

The cache clears rows by table name. A write to a table does not clear rows read through its views, nor the reverse. Call C<refresh()> on rows that must be current.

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
