package DBIx::QuickORM::Manual::ReadBack;
use strict;
use warnings;

our $VERSION = '0.000039';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::ReadBack - How a row gets updated data after a write

=head1 DESCRIPTION

After C<insert()> or C<update_row()> writes a row, the ORM updates your copy of
the row. The C<read_back> setting is an ordered list of
ways to do that. This page covers the entries, how the ORM chooses between
them, how the key is read, and where the databases differ.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 ENTRIES

Each entry is a way for the row object to get its data back after a
write. The ORM uses the first entry in the list that works for the
write. Entries that read the row back by its key work only when the row
has a key, so a table with no primary key can use only C<'returning'>
and C<'as_given'>.

=over 4

=item * C<'returning'> - Works where the database supports C<RETURNING>
for the operation, with or without a key. The write statement itself
returns the stored row, so it takes one round trip.

=item * C<'batch'> - Works on MySQL, Percona and MariaDB when
C<multi_statements> is C<1> or C<'auto'> and the server allows
multi-statements. C<multi_statements> is C<0> by default.
The write and a C<SELECT> of the row are sent in one request, inside
one transaction, so it takes one round trip
(L</THE MULTI-STATEMENT BATCH>).

=item * C<'load_txn'> - Works on every database. The write and a
C<SELECT> of the row run in one transaction, so you get exactly the row
that was stored. It takes two round trips, or four outside a transaction
(C<BEGIN> and C<COMMIT> are sent separately).

=item * C<'load'> - Works on every database. The write, then a C<SELECT>
of the row, with no transaction of its own: two round trips. Outside a
transaction, another session may change the row in between.

=item * C<'as_given'> - Works on every database, with or without a key.
Nothing is read back. The row holds the values you asked to write. Only
a generated key is read back.

=item * C<'key_only'> - Works on every database. Nothing is read back.
The row holds only its key, and other fields are fetched when you read
them.

=back

The default list is C<[qw/returning batch load_txn/]>. Each of these reads
back the row stored by the write, except for some values set by triggers
(L</STORED VALUES AND TRIGGERS>). If no entry in the list applies,
C<'as_given'> is used. With the default list, C<'as_given'> is used only when
both of these hold:

=over 4

=item * The database has no C<RETURNING> for the write, such as an update on MariaDB.

=item * The table has no primary key, or a key that QuickORM cannot know.

=back

The C<'load'> entry is not in the default list, because it can read a change made
by another writer, or find that the row no longer exists.

=head1 SETTING THE LIST

=for highlighter language=perl

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        read_back   => {
            '-default' => [qw/returning batch load_txn/],
            posts      => ['load_txn'],    # an AFTER trigger changes posts as they are written
        },
    );

    my $ann = $orm->insert(users => {name => 'Ann'});                              # the default list
    my $bo  = $orm->insert(users => {name => 'Bo'}, read_back => ['as_given']);    # {id => $new_id, name => 'Bo'}, with only the key read back
    my $di  = $orm->insert(users => {name => 'Di'}, read_back => ['load']);        # the row as stored, read with a second query
    my $ed  = $orm->insert(users => {name => 'Ed'}, read_back => ['load_txn']);    # the same, with the write and the read in one transaction
    my $fy  = $orm->insert(users => {name => 'Fy'}, read_back => ['key_only']);    # {id => $new_id}

    $ann->update({name => 'Ann B'}, read_back => ['load']);
    $orm->update_row(users => $bo, {name => 'Bo B'}, read_back => ['as_given']);

Give a single list to use for every table, or a hashref, C<< {'-default' =>
\@entries, $table => \@entries} >>. A plain list sets C<-default>. A table
that you do not name uses C<-default>. If C<-default> is not set, the table
uses the default list. Each write that returns a row also takes C<read_back> as an
option. When given, it is used instead of the table's list and C<-default>. The
C<read_back> keyword of L<DBIx::QuickORM::DSL> sets the same lists in an ORM
class.

=head1 ENTRY ORDER

After a write, the ORM uses the first entry in the list that applies, and
skips entries that do not. If no entry applies, it uses C<'as_given'>.
C<'load_txn'>, C<'load'>, C<'as_given'>, and C<'key_only'> are final entries.
A final entry must be the last entry in the list. A list does not need a final
entry.

If you pass a list to the write itself, the list is treated as a firm request.
The call croaks before anything is written if C<'load_txn'>, C<'load'> or
C<'key_only'> is reached and cannot apply. A configured list
(C<-default>, a plain list, or a table's list) is more forgiving. If the ORM reaches
C<'load_txn'>, C<'load'> or C<'key_only'> in such a list and that entry cannot
apply, it uses C<'as_given'> instead. There is one exception.
C<new()> croaks if the list of a table with no primary key has C<'load_txn'>,
C<'load'> or C<'key_only'>.

=head1 LOAD AND LOAD_TXN

Both entries send the write, then a C<SELECT> of the row by its key. They
differ in autocommit.

=over 4

=item * C<'load'> - The write commits on its own, then the C<SELECT> reads whatever the row holds by then.

=item * C<'load_txn'> - The ORM sends C<BEGIN>, the write, the C<SELECT>, then C<COMMIT>. The C<SELECT> uses C<FOR UPDATE> where the database has it (PostgreSQL and the MySQL family).

=back

Inside a transaction, neither entry opens its own transaction. Both send the
write and the C<SELECT>, and C<'load_txn'> adds C<FOR UPDATE> where the database
has it.

The C<SELECT> finds the row by the key you gave, the new key of an update, or
a generated key. A generated key is read with C<RETURNING> where the dialect
supports it. Otherwise it comes from the insert id of an C<AUTO_INCREMENT>
key.

Under C<'load'> in autocommit, another session may delete the row, or change
its key, before the C<SELECT> reads it. The row is then returned without a
croak or a warning, and C<< $row->was_deleted >> returns true. Its data holds
the key and the plain values that you gave. Fields set by the database, such
as defaults and values written with C<sql()>, are missing. Under C<'batch'>
and C<'load_txn'>, a trigger that changes the key gives the same result. If
the row may still exist, fetch it again by fields that identify it.

=head1 READING THE KEY

The key is read back whenever the ORM does not already know it and the call
returns a row. This is a separate step from the C<read_back> entries, and the
list cannot turn it off. Where the dialect supports C<RETURNING>, the key
columns are returned by the write, even under C<'as_given'> or C<'key_only'>.

If the key cannot be read back, the row loses its key. This happens on MySQL
and MariaDB when an update sets the key with C<sql()>. The update is still
written. After that, reading a primary key field, fetch, update, and delete
will croak for that row. C<< $row->pk >> returns undef for each key field.
With debug enabled the error message will report the problematic call.

On MySQL the ORM can only learn a key generated by the database from the
insert id, and only an C<AUTO_INCREMENT> column sets the insert id. With the
default list, what C<insert()> returns depends on how the key is supplied:

=over 4

=item * You give the key - The row is read back by that key.

=item * You leave the key out, and the column is C<AUTO_INCREMENT> - The row is read back by the insert id.

=item * You leave the key out, and the column is not C<AUTO_INCREMENT> - The row is written, and the returned row has no primary key. Under C<'load_txn'>, which the default list uses when multi-statements are off, an insert outside a transaction croaks instead, and nothing is written.

=item * You set the key with C<sql()>, and the column is C<AUTO_INCREMENT> - The row is read back by the insert id. This insert sends no batch, so the default list uses C<'load_txn'>. If the expression stores 0, there is no insert id. Outside a transaction the insert then croaks and nothing is written. Inside a transaction the row is written, and the returned row has no primary key.

=item * You set the key with C<sql()>, and the column is not C<AUTO_INCREMENT> - The insert croaks before it writes.

=back

The ORM knows a column is C<AUTO_INCREMENT> from the database scan, or from
C<identity> in a declared schema. If it does not know, an insert that sets the
key with C<sql()> is written, and the returned row has no primary key.

To use a row that has no primary key, fetch it again by fields that identify
it.

=head1 VOID INSERTS

Nothing is read back, not even the key, when no row is returned. That is the
case for C<insert()> in void context, and for C<insert_many()> in void context
or with C<count>. C<insert()> in void context croaks before the write if you
pass it C<read_back>. C<insert_many()> takes no C<read_back> argument. A
configured list is ignored. C<insert()> on a row object always
reads the row back.

Such an insert is written even when it sets a key with C<sql()> that the
database cannot return, since it reads no key.

=head1 FIND_OR_INSERT()

C<read_back> is only used when C<find_or_insert()> inserts the row. A row that
already exists is returned as it was found. If the C<read_back> you pass
cannot apply, the call croaks before it looks for the row. That way the same
call always works or always fails, whatever is in the database.

=head1 STORED VALUES AND TRIGGERS

Under C<'as_given'> the values given are trusted. If the database stores
something other than the value written, the row holds the wrong value until it
is read again. Causes include triggers, MySQL coercion and truncation outside
strict mode, DECIMAL rounding, CHAR padding, TIMESTAMP time zone conversion,
and JSON reformatted by the database. For such a table, use an entry that
reads the row, such as C<'load_txn'>, or call C<refresh()> on the row.

C<RETURNING> can miss a value set by a trigger. To get such values, use
C<'load_txn'>, or call C<refresh()> on the row.

=over 4

=item * PostgreSQL - C<RETURNING> includes values a C<BEFORE> trigger sets on C<NEW>, but not changes an C<AFTER> trigger makes to the row.

=item * SQLite - C<RETURNING> does not include changes an C<AFTER> trigger makes to the row. SQLite triggers cannot set C<NEW>.

=item * MySQL, Percona and MariaDB - A trigger cannot update its own table, so this does not happen.

=back

C<'load_txn'> reads the row in the same transaction as the write, so no other
session can change it first. C<'load'> also reads the values set by the
trigger, but another session may change the row before the read.

=head1 INSERTS THAT REPORT NO ROW

An insert can succeed and still report that it wrote no row. A trigger causes
this. It may skip the row (SQLite's C<RAISE(IGNORE)>, a PostgreSQL C<BEFORE>
trigger that returns C<NULL>), or write it somewhere the insert's row count
does not include (a view's C<INSTEAD OF> trigger, or a trigger that routes the row into a child
table, for example in trigger-based partitioning on PostgreSQL). This can happen on any
database, with or without C<RETURNING>, and under any C<read_back> entry. The
insert does not croak.

After such an insert the ORM looks for the row once, by its key. You get back
one of these:

=over 4

=item * The row is found - You get the row, the same as if you had fetched it.

=item * No row has that key - You get a row for which C<was_deleted()> returns true.

=item * The key is not known - You get a row that holds the values you gave and has no primary key, because the ORM cannot tell whether it was written. Writes, C<refresh()>, and reading a missing field will croak for that row. With debug enabled the error message will report the insert.

=back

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

Under C<'load_txn'> in autocommit, when the ORM looks for the row by the sequence's value, that read runs after the insert's transaction has committed, and without C<FOR UPDATE>. Another session may change or delete the row before the read.

=item 3.

After a rollback, what you can do with the returned row depends on where its key came from. If you gave the key and the row was found, the ORM cannot tell whether the row existed before your insert, so the row cannot be written until you call C<refresh()>.

=over 4

=item * The ORM generated the key, or the column's sequence drew it - The rollback removed the row. Build a new row.

=item * You gave the key, and C<refresh()> finds the row - It existed before the insert. You can use it again.

=item * You gave the key, and C<refresh()> finds no row - It was the row you inserted, and the rollback removed it. Build a new row. Calling C<insert()> on the old one croaks.

=back

=back

=head1 THE MULTI-STATEMENT BATCH

When the dialect does not support C<RETURNING>, the batch is used to read back
the row in the same request as the write, saving round trips. MySQL, Percona
and MariaDB use it. The request holds the write and a C<SELECT ... FOR UPDATE>
for the row. The C<multi_statements> setting under
L<DBIx::QuickORM/CONSTRUCTION> turns the batch on and off, and it is off by
default.

In autocommit the batch is C<BEGIN>, the write, the C<SELECT ... FOR UPDATE>,
and C<COMMIT>, so no other session can change the row before it is read.
Inside a transaction it is the write and the C<SELECT>.

=head1 DIALECTS

=over 4

=item * PostgreSQL, SQLite and DuckDB - C<RETURNING> for inserts and updates.

=item * MariaDB - C<RETURNING> for inserts. For updates, the ORM uses the batch when C<multi_statements> is on, and C<'load_txn'> when it is off, which is the default.

=item * MySQL and Percona - The batch for inserts and updates when C<multi_statements> is on, and C<'load_txn'> when it is off, which is the default.

=back

L<DBIx::QuickORM::Manual::Dialects/RETURNING> has the details of each.

B<NOTES:>

=over 4

=item 1.

A row read back by C<'returning'>, C<'batch'>, C<'load_txn'> or C<'load'> holds the default fields and the fields that were written. After an update it also holds the fields already in the row.

=item 2.

With C<'as_given'> or C<'key_only'>, fields missing from the row are loaded when your code reads them. These include database defaults, generated columns, and values written with C<sql()>. On SQLite, an identity column that QuickORM numbers with a trigger is always read from the database, never taken from the value you gave (L<DBIx::QuickORM::Manual::Dialects/Identity columns>).

=item 3.

Under C<'as_given'>, reading a missing field can also correct the other fields (L<DBIx::QuickORM::Manual::Caching/FIELDS LEFT OUT OF A SELECT>).

=item 4.

C<'load_txn'> and C<'load'> cannot apply to a table with no primary key. They also cannot apply when a write sets the key with C<sql()> and the database cannot return it.

=item 5.

C<'batch'> does not apply to a table with no primary key, or to an insert or update that sets the key with C<sql()>.

=item 6.

An insert into a table with no primary key returns the values written, unless C<RETURNING> reads the row.

=item 7.

Under C<'returning'>, C<'load'>, C<'as_given'> and C<'key_only'>, a write outside a transaction is committed as soon as the database has run it. If an error is raised after that, the write stays committed, and you still get the error.

=item 8.

Outside a transaction, C<'batch'> and C<'load_txn'> run the write and the read in a transaction of their own. Under C<'load_txn'>, if an error is raised before the C<COMMIT>, such as a C<die> from a signal handler or DBI callback while the row is read, the write is rolled back. Nothing is cached until the C<COMMIT> succeeds. Under C<'batch'>, the server can finish the whole batch, including its C<COMMIT>, before Perl has read the results. If Perl then dies while reading them, such as in a signal handler or DBI callback, the write stays committed, but the ORM never gets the row, and you get the error (L<DBIx::QuickORM::Manual::Dialects/The batch>).

A successful write never croaks because the read-back failed. Instead,
the row object you get back may need fixing before you can use it: it
may report C<was_deleted()> as true, or have no primary key. See
L</LOAD AND LOAD_TXN> and L</READING THE KEY> for what to do in each case.

The one exception is an insert under C<'load_txn'> outside a transaction that reports its row written but returns no key, which happens on MySQL. It croaks, and the insert is rolled back.

=item 9.

Inside a transaction, the write and the read are part of that transaction under every entry, so a rollback undoes both. To be able to roll a write back, make it inside C<txn()>.

=item 10.

Inside a transaction on MySQL or MariaDB, if C<cas_update()> finds that the row has changed, the batch's C<SELECT ... FOR UPDATE> still locks that row until the transaction ends. To avoid the lock, pass C<< read_back => ['load'] >>. The ORM then sends no batch. If the row has changed, no lock is taken. If the update succeeds, the row is read with a second query.

=item 11.

After a write under C<'key_only'>, C<cas_update()> on the row croaks until the compared fields are read again.

=item 12.

C<new()> and every write croak if C<read_back> is not an arrayref of these entries, is empty, or has an entry after a final entry. C<new()> also croaks if it sets a list for a table that is not in the database and is not C<elective>.

=item 13.

After an insert that reports no row, the ORM does not find the row if a trigger changed its key. You then get a row for which C<was_deleted()> returns true, even though the row was written.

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
