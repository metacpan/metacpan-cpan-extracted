package DBIx::QuickORM::Manual::ReadBack;
use strict;
use warnings;

our $VERSION = '0.000042';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::ReadBack - How a row gets updated data after a write

=head1 DESCRIPTION

After C<insert()> or C<update_row()> writes a row, the ORM updates your copy of
the row with what the database stored. The C<read_back> mode decides how. This
page covers the modes, where to set them, the writes that not every database
can read back, and how the key is read.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 READING THE ROW BACK

There are two ways to read back a row:

=over 4

=item * C<RETURNING> - The write itself returns the stored row. This takes one
round trip.

=item * A C<SELECT> - After the write, a C<SELECT> reads the row by its key.
Both run in one transaction, so no other session can change the row in
between. If you already have a transaction open, this takes two round trips.
If not, the ORM also sends C<BEGIN> and C<COMMIT>, which makes four.

=back

The C<SELECT> locks the row on databases that can do so. The lock is
C<FOR UPDATE> on PostgreSQL, MySQL, MariaDB, and Oracle, and
C<WITH (UPDLOCK, ROWLOCK)> on SQL Server. C<insert_many()> runs all its
statements and the C<SELECT> in one transaction.

The ORM uses C<RETURNING> wherever the database supports it for the write,
because it is faster. Each dialect uses it for these writes:

=over 4

=item * PostgreSQL and SQLite - Every write.

=item * DuckDB - Every write, except an update or upsert of a table that is
referenced by a foreign key, in another table or in the table itself.

=item * Firebird - Every write, except an update or upsert of a table that has
a C<BLOB> field, or a field whose type is a domain that does not hold numbers
or booleans.

=item * SQL Server - Every write, except on a table with an enabled trigger. If
the updates or deletes of a table can run a trigger of another table through a
foreign key action, such as C<ON DELETE CASCADE>, the ORM does not use
C<RETURNING> for them either.

=item * MariaDB - Inserts only.

=item * MySQL, Oracle and Exasol - Never.

=back

=head1 MODES

Under C<'compat'>, C<'full'> and C<'strict'>, the ORM reads the row back with
C<RETURNING> where the database supports it, and with a C<SELECT> elsewhere.
These modes differ only for a write that
L<needs C<RETURNING>|/WRITES THAT NEED RETURNING>.

=over 4

=item * C<'compat'> - The default. If a write needs C<RETURNING>, the ORM
warns every time it runs. If the database does not support C<RETURNING> for
that write, the ORM croaks.

=item * C<'full'> - If a write needs C<RETURNING>, it runs without a warning.
If the database does not support C<RETURNING> for that write, the ORM croaks.
Use this mode when your application only ever runs on databases with
C<RETURNING>.

=item * C<'strict'> - If a write needs C<RETURNING>, the ORM croaks on every
database. Use this mode to keep an application portable.

=item * C<'txn'> - The ORM always reads the row back with a C<SELECT>, even
where the database has C<RETURNING>. If a write needs C<RETURNING>, the ORM
croaks on every database. See L</TABLES WITH AFTER TRIGGERS>.

=item * C<'off'>, or any false value - Reads nothing back except a key the
database generated. The row holds the values you gave, and other fields are
fetched when you read them. If a write needs C<RETURNING>, it still runs on
every database, but the row you get back may have no primary key
(L</READING THE KEY>).

=back

C<'off'> is close to what L<DBIx::Class> always does. After an insert,
DBIx::Class reads back the generated key and any column marked
C<retrieve_on_insert>. After an update, it reads nothing back. The difference
is in the other fields. QuickORM fetches them when you read them, and
DBIx::Class returns undef until you fetch the row again.

=head1 SETTING THE MODE

=for highlighter language=perl

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        read_back   => {
            '-default' => 'full',
            posts      => 'txn',    # an AFTER trigger changes posts as they are written
        },
    );

    my $ann = $orm->insert(users => {name => 'Ann'});                         # the default mode
    my $bo  = $orm->insert(users => {name => 'Bo'}, read_back => 'off');      # {id => $new_id, name => 'Bo'}
    my $di  = $orm->insert(users => {name => 'Di'}, read_back => 'txn');      # the row as stored, read with a SELECT
    my $two = $orm->insert_many(users => [{name => 'Ed'}, {name => 'Fy'}]);

    $ann->update({name => 'Ann B'}, read_back => 'txn');

    my $users = $orm->handle('users')->read_back('off');                      # every write from this handle
    my $gus   = $users->insert({name => 'Gus'});

Pass one mode for every table, or a hashref with a mode per table. A plain mode
sets C<-default>, and a table you do not name uses C<-default>. In an ORM class,
the C<read_back> keyword of L<DBIx::QuickORM::DSL> sets the mode of the ORM or
of a table.

The ORM uses the first of these that is set:

=over 4

=item 1.

The C<read_back> option of the write.

=item 2.

The handle's mode.

=item 3.

The table's mode.

=item 4.

The ORM's mode, which is C<'compat'> unless you set it.

=back

The ORM croaks if C<read_back> is an unknown name, an arrayref, or a number
other than 0. C<new()> also croaks if you set a mode for a table that is not in
the database, unless you listed that table in C<elective>.

=head1 FIELDS IN THE RETURNED ROW

=over 4

=item * A row that was read back holds the table's default fields and the fields that were written. After an update it also holds the fields that were already in the row.

=item * Under C<'off'>, the ORM loads a field missing from the row when your code reads it. Such fields include database defaults, generated columns, and values written with C<sql()>.

=item * Under C<'off'>, reading a missing field can also correct the other fields (L<DBIx::QuickORM::Manual::Caching/FIELDS LEFT OUT OF A SELECT>).

=back

=head1 WRITES THAT NEED RETURNING

A C<SELECT> finds the row by its key. When the ORM cannot know the key, only
C<RETURNING> can return the row. These writes need it:

=over 4

=item * An insert into a table with no primary key.

=item * An insert or update that sets a primary key field with C<sql()>.

=item * An insert that leaves out part of a compound primary key.

=item * An C<insert_many()> that returns its rows and leaves the primary key
for the database to generate.

=back

L</MODES> says what each mode does with such a write. If the ORM croaks, it does
so before it writes anything. The warning and the error tell you the method, the
table, the reason, and the line of your code that made the call. The ORM warns
on every call, so you can find each place that would croak on a database without
C<RETURNING>.

C<insert()>, C<insert_many()> and C<find_or_insert()> in void context return
no row, so they never need C<RETURNING>. For C<insert_many()>, pass
C<< count => 1 >> to get the number of rows instead.

If a write must work differently on each kind of database, ask the ORM first:

    if ($orm->supports_returning(insert => 'users')) {
        my $new = $orm->insert_many(users => \@people, read_back => 'full');
        push @ids => map { $_->field('id') } @$new;
    }
    else {
        push @ids => map { $orm->insert(users => $_)->field('id') } @people;
    }

=head1 TABLES WITH AFTER TRIGGERS

C<RETURNING> gives the row as the write left it. If an C<AFTER> trigger then
changes the row, the ORM's copy holds the values from before the trigger.
C<'txn'> reads the row after the trigger ran, so set it on such a table:

    my $trig = DBIx::QuickORM->new(credentials => \%credentials, read_back => {posts => 'txn'});

C<'txn'> costs extra round trips, so set it for the tables that need it rather
than for the whole ORM. L</STORED VALUES AND TRIGGERS> lists what
C<RETURNING> misses on each database.

=head1 READING THE KEY

The key is read back whenever the call returns a row and the ORM does not
already know the key. This happens in every mode, C<'off'> included. The key
comes from C<RETURNING> where the database supports it, and otherwise from the
insert id. An C<insert_many()> has no insert id for each row, so only
C<RETURNING> can give it the keys.

The insert id is known only when an C<AUTO_INCREMENT> column (MySQL) or an
identity column (Exasol and SQL Server) generated the key. On Oracle, the insert
itself returns the key, so it is known whatever filled it. On the others, if you
leave out the key and a trigger or another kind of default fills it, the ORM
cannot read the key:

=over 4

=item * Outside a transaction, the insert croaks and nothing is written.

=item * Inside a transaction, or under C<'off'>, the row is written, and the
returned row has no primary key.

=back

Under C<'off'>, the returned row can also have no primary key in two more cases:

=over 4

=item * The write is listed in L</WRITES THAT NEED RETURNING>, and the database
does not support C<RETURNING> for it.

=item * You insert on Exasol outside a transaction, and the database generates
the key.

=back

If a row has lost its key, you cannot use it to fetch, update or delete, and
you cannot read its primary key fields. Each of these will croak.
C<< $row->pk >> returns undef for each key field. With debug enabled, the error message
reports the write that lost it. To use such a row, fetch it again by fields
that identify it.

=head1 VOID INSERTS

These calls read nothing back, not even the key, and ignore the mode:

=over 4

=item * C<insert()>, C<insert_many()>, C<upsert_many()> and
C<find_or_insert()> in void context.

=item * C<insert_many()> and C<upsert_many()> with C<count>.

=back

C<update_row()> and C<upsert()> read the row back in void context too, with two
exceptions for C<upsert()>:

=over 4

=item * On MySQL and MariaDB, an C<upsert()> by an integer primary key reads
nothing back, unless the column is C<ZEROFILL>. It sends one statement if no other unique key could match a stored
row (L<DBIx::QuickORM::Manual::Upsert/HOW EACH DATABASE RUNS AN UPSERT>).

=item * An C<upsert()> whose C<update> sets a primary key field with C<sql()>
reads nothing back on any database (L<DBIx::QuickORM::Manual::Upsert>).

=back

A row object that you already have for the row is then no longer canonical. Call
C<refresh()> before you update it.

C<insert()> and C<find_or_insert()> on a row object are different. The object
keeps the new data, so the mode applies in void context too.

=head1 FIND_OR_INSERT()

C<find_or_insert()> uses the mode only when it inserts the row. A row that
already exists is returned as it was found. The ORM checks the mode before it
looks for the row. If the insert would croak or warn under the mode,
C<find_or_insert()> croaks or warns even when the row already exists.

=head1 UPSERT()

C<upsert()> and C<upsert_many()> find the row by its C<by> values. They never
need C<RETURNING>, so they never warn.

The returned row is read back in every mode, C<'off'> included, because it may
hold more than the values you gave. If the ORM can use C<RETURNING> for both
C<INSERT> and C<UPDATE>, it does. Otherwise, and always under C<'txn'>, it
uses a C<SELECT>. The ORM does not use C<UPDATE ... RETURNING> on MariaDB, so
there it is always a C<SELECT> (L<DBIx::QuickORM::Manual::Upsert>).

=head1 ERRORS AFTER THE WRITE

Inside C<txn()>, the write and the read are part of your transaction in every
mode, so a rollback undoes both. Use C<txn()> when you must be able to undo a
write.

Outside a transaction, the result depends on how the row is read back:

=over 4

=item * With C<RETURNING>, or under C<'off'>, the write is committed as soon as the database has run it. If an error is raised after that, you get the error and the write stays.

=item * With a C<SELECT>, the ORM opens a transaction for the write. An error before the C<COMMIT> rolls the write back. For example, a signal handler or a DBI callback may C<die> while the row is read. The ORM adds the row to the row cache only after the C<COMMIT>.

=back

=head1 STORED VALUES AND TRIGGERS

Under C<'off'> the row holds the values you gave. If the database stores
something else, the row holds the wrong value until it is read again. Causes
include triggers, MySQL coercion and truncation outside strict mode, DECIMAL
rounding, CHAR padding, TIMESTAMP time zone conversion, and JSON reformatted by
the database. For such a table, use another mode, or call C<refresh()> on the
row.

C<RETURNING> can miss a value set by a trigger. To get such values, use C<'txn'>,
or call C<refresh()> on the row.

=over 4

=item * PostgreSQL - C<RETURNING> includes values a C<BEFORE> trigger sets on C<NEW>, but not changes an C<AFTER> trigger makes to the row.

=item * SQLite - C<RETURNING> does not include changes an C<AFTER> trigger makes to the row. SQLite triggers cannot set C<NEW>.

=item * Firebird - C<RETURNING> includes values a C<BEFORE> trigger sets on C<NEW>, but not changes an C<AFTER> trigger makes to the row.

=item * SQL Server - A table with an enabled trigger is always read back with a C<SELECT>, so this does not happen.

=item * MySQL and MariaDB - A trigger cannot update its own table, so this does not happen.

=item * DuckDB - It has no triggers.

=item * Oracle and Exasol - The ORM always uses a C<SELECT>, so this does not happen.

=back

If a trigger changes the key of the row, the C<SELECT> finds no row. The write
does not croak. You get a row for which C<was_deleted()> returns true, even
though the row was written.

=head1 INSERTS THAT REPORT NO ROW

An insert can succeed and still report that it wrote no row. The cause is a
trigger that does one of these:

=over 4

=item * It skips the row. SQLite's C<RAISE(IGNORE)> does this, and so does a PostgreSQL C<BEFORE> trigger that returns C<NULL>.

=item * It writes the row somewhere that the insert's row count does not include. Examples are an C<INSTEAD OF> trigger on a view, and a trigger that partitions a PostgreSQL table by writing each row to a child table.

=back

Such an insert does not croak, in any mode. The ORM looks for the row once, by
its key, and you get back one of these:

=over 4

=item * The row is found - You get the row, the same as if you had fetched it.

=item * No row has that key - You get a row for which C<was_deleted()> returns true.

=item * The key is not known - You get a row that holds the values you gave and has no primary key, because the ORM cannot tell whether it was written. Writes, C<refresh()>, and reading a missing field will croak for that row. With debug enabled the error message will report the insert.

=back

SQLite can store a row with a C<NULL> primary key, unless the key is an
C<INTEGER PRIMARY KEY>. If you leave such a key out of an insert, or give it as
undef, you get a row like the one in the last case above. It has no primary key,
and writes, C<refresh()>, and reading a missing field croak for it.

The key is known when you gave it, or when the ORM generated it. On
PostgreSQL it is also known when the column's own default drew it from a
sequence (C<SERIAL> or C<IDENTITY>).

This section does not apply to an insert in void context, because nothing is
read back.

B<NOTES:>

=over 4

=item 1.

On PostgreSQL the ORM can find the key only for a plain C<SERIAL> or C<IDENTITY> column. See C<insert_id_after_no_row_sql()> in L<DBIx::QuickORM::Dialect::PostgreSQL> for the exact conditions.

=item 2.

Outside a transaction, when the ORM looks for the row by the sequence's value, that read runs after the insert has committed, and without C<FOR UPDATE>. Another session may change or delete the row before the read.

=item 3.

When C<insert_many()> uses C<RETURNING>, the list it returns leaves out the rows that a trigger skipped or wrote to another table. Under C<'off'>, it looks for such rows only when it knows the key of every row.

=item 4.

On a PostgreSQL table that a trigger partitions, C<insert_many()> therefore returns an empty list, although all rows are stored, and C<< count => 1 >> returns 0. To get the rows, give each one its primary key and pass C<< read_back => 'txn' >>. PostgreSQL's own partitions (C<PARTITION BY>) do not have this problem.

=item 5.

After a rollback, what you can do with the returned row depends on where its key came from. If you gave the key and the row was found, the ORM cannot tell whether the row existed before your insert, so the row cannot be written until you call C<refresh()>.

=over 4

=item * The ORM generated the key, or the column's sequence drew it - The rollback removed the row. Build a new row.

=item * You gave the key, and C<refresh()> finds the row - It existed before the insert. You can use it again.

=item * You gave the key, and C<refresh()> finds no row - It was the row you inserted, and the rollback removed it. Build a new row. Calling C<insert()> on the old one croaks.

=back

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
