package DBIx::QuickORM::Manual::Upsert;
use strict;
use warnings;

our $VERSION = '0.000041';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Upsert - Writing rows by a unique key, by example.

=head1 DESCRIPTION

C<upsert()> inserts a row, or updates the stored row that has the same values
for a unique key. C<upsert_many()> does the same for many rows.
C<find_or_insert()> inserts a row, or returns the stored row unchanged.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 UPSERTING A ROW

=for highlighter language=perl

    # no user has this email yet, so the row is inserted
    my $ann = $orm->upsert(users => {email => 'ann@example.com', name => 'Ann'}, by => ['email']);

    # the email is taken now, so the stored row gets the new name
    $ann = $orm->upsert(users => {email => 'ann@example.com', name => 'Ann B'}, by => ['email']);

    # the same, on a table handle
    $ann = $orm->handle('users')->upsert({email => 'ann@example.com', name => 'Ann C'}, by => ['email']);

B<NOTES:>

=over 4

=item 1.

The C<by> option lists the fields of the primary key or of one unique key. The default is the primary key.

=item 2.

C<upsert()> returns the stored row, and reads it back in void context too. The exception is an C<update> that sets a primary key field with C<sql()>. That is allowed only in void context or with C<< void => 1 >>. The row is then not read back, and row objects you already fetched from the table are no longer canonical.

=item 3.

Nothing reports whether the row was inserted or updated.

=back

=head1 CHOOSING WHAT CHANGES

Use the C<update> option to choose what changes when a row with the C<by>
values already exists. By default every given field changes, except the C<by>
fields and the primary key.

    my $id = $orm->insert(posts => {user_id => $ann->field('id'), title => 'Hello'})->field('id');

    my %post = (id => $id, user_id => $ann->field('id'), title => 'Hi', status => 'published');

    # change only the title
    $orm->upsert(posts => \%post, update => ['title']);

    # set fields to the values given here, such as one that reads the stored value
    $orm->upsert(posts => \%post, update => {views => sql('posts.views + 1')});

    # change nothing: insert the row, or leave the stored row as it is
    $orm->upsert(posts => \%post, update => []);

B<NOTES:>

=over 4

=item 1.

In C<sql()>, qualify a field with the table name to read the stored value. PostgreSQL rejects an unqualified name there as ambiguous.

=item 2.

The C<update> option cannot change a C<by> field, since the row is read back by those values.

=back

=head1 FIND OR INSERT

C<find_or_insert()> keeps the stored row as it is. C<upsert()> with
C<< update => [] >> also leaves it unchanged, and writes with one C<INSERT>
where the database allows it.

    # the stored row keeps the name Ann C
    my $found = $orm->find_or_insert(users => {email => 'ann@example.com', name => 'Someone'}, by => ['email']);

    # the same result
    my $kept = $orm->upsert(users => {email => 'ann@example.com', name => 'Someone'}, by => ['email'], update => []);

B<NOTES:>

=over 4

=item 1.

Another session can delete the stored row after C<< update => [] >> leaves it unchanged and before C<upsert()> reads it back. On PostgreSQL, SQLite and DuckDB, C<upsert()> then croaks, and nothing was written to the table. On PostgreSQL and SQLite, a C<BEFORE INSERT> trigger runs even though the insert is skipped, so it may have written to other tables. Pass C<< retry => $count >> to send the C<INSERT> again, up to C<$count> more times. For more details see L<DBIx::QuickORM/upsert>.

=back

=head1 ROWS NOT IN THE DATABASE YET

A row from C<vivify()> can be written either way. C<upsert()> keeps the row's
values. C<find_or_insert()> keeps the stored values and replaces the row's
own.

    my $bo = $orm->vivify(users => {email => 'bo@example.com', name => 'Bo'});
    $bo->upsert(by => ['email']);    # the row's values win

    my $again = $orm->vivify(users => {email => 'bo@example.com', name => 'Robert'});
    $again->find_or_insert(by => ['email']);    # the stored row wins: the name is Bo

=head1 UPSERTING MANY ROWS

    my $rows = $orm->upsert_many(
        users => [
            {email => 'bo@example.com', name => 'Bo B'},
            {email => 'cy@example.com', name => 'Cy'},
        ],
        by => ['email'],
    );    # an arrayref, in input order

    # the number of rows given, instead of the rows
    my $count = $orm->upsert_many(users => [{email => 'di@example.com', name => 'Di'}], by => ['email'], count => 1);

B<NOTES:>

=over 4

=item 1.

Every row must give the same fields, and no two rows may have the same C<by> values. Otherwise C<upsert_many()> croaks before anything is sent.

=item 2.

Each statement holds as many rows as the database allows (L<DBIx::QuickORM::Manual::BulkInsert>). The call runs in one transaction when it returns rows or sends several statements. Where C<upsert()> reads the row first, C<upsert_many()> writes the rows one at a time.

=item 3.

With C<< count => 1 >> or C<< void => 1 >>, or in void context, no rows are returned. Row objects you already fetched from the table are then no longer canonical, since any of them may have been updated.

=back

=head1 HOW EACH DATABASE RUNS AN UPSERT

On PostgreSQL 9.5 and later, SQLite 3.24 and later, and DuckDB, C<upsert()> sends
C<INSERT ... ON CONFLICT>. On MySQL and MariaDB it sends
C<INSERT ... ON DUPLICATE KEY UPDATE>. Elsewhere it reads the row first, then
updates or inserts it in a transaction. The read locks the row with
C<SELECT ... FOR UPDATE>, or on SQL Server with a table hint. On DuckDB,
SQLite, Firebird, and Exasol the read takes no lock. If another session
inserts the row first, the insert fails, and the row is read again, then
updated or returned as it is. The result is the same either way.

B<NOTES:>

=over 4

=item 1.

C<ON DUPLICATE KEY UPDATE> fires on a conflict with any unique key. So on MySQL and MariaDB, C<upsert()> reads the row first, then updates or inserts it, whenever a unique key other than C<by>, the primary key included, could also match a stored row. A key cannot match when one of its fields is given as undef, is generated by the ORM, or is a left-out C<AUTO_INCREMENT> field. If that other key then conflicts, C<upsert()> croaks with a unique violation and changes no other row.

=item 2.

DuckDB raises a foreign key error for C<ON CONFLICT DO UPDATE> on a table that is referenced by a foreign key in another table, even when no key field changes. So on DuckDB, an upsert into such a table that changes fields reads the row first, then updates or inserts it. DuckDB also refuses C<UPDATE ... RETURNING> on such a table, so the updated row is read back with a second query.

=item 3.

On MySQL and MariaDB, C<< update => [] >> behaves like a plain C<INSERT> on a data error. It is never written as C<INSERT IGNORE>, which turns data errors into warnings.

=item 4.

In a C<REPEATABLE READ> transaction, a C<SERIALIZABLE> one on PostgreSQL or Oracle, or a C<SNAPSHOT> one on SQL Server, a row that another session inserted after the transaction began can be hidden from C<upsert()>, C<upsert_many()>, and C<find_or_insert()>. The call may then die with one of these errors:

=over 4

=item * A serialization failure, on PostgreSQL 9.5 and later. On SQL Server at C<SNAPSHOT>, C<upsert()> and C<upsert_many()> die with this error when reading the row again after the failed insert.

=item * Error 1020 at C<REPEATABLE READ>, on MariaDB when the C<innodb_snapshot_isolation> setting is on, which it is by default from 11.6.2.

=item * The unique key error from the insert. You get this error on Oracle at C<SERIALIZABLE> and on Firebird at C<REPEATABLE READ>. On SQL Server at C<SNAPSHOT>, you get it only from C<find_or_insert()>.

=back

On MySQL and Percona, C<upsert()> and C<upsert_many()> find the row and update it, since they read it back with C<SELECT ... FOR UPDATE>. On SQL Server at C<SERIALIZABLE>, the locked read also locks the key's range. The other session's insert waits for the transaction, and the upsert writes the row as usual. Once the transaction has read the table, Firebird at C<SERIALIZABLE> behaves the same way, since C<snapshot_table_stability> reserves the tables the transaction reads. A row committed after the transaction began but before that first read stays hidden, and the insert dies with the unique key error.

On Oracle at C<SERIALIZABLE>, if another session changed the row after the transaction began, the read cannot lock it. The call dies with a serialization failure, ORA-08177.

C<< txn(retry => $n) >> runs the block again after a serialization failure or error 1020. It does not retry the unique key error. If other sessions may insert the same rows at the same time, run the upserts at C<READ COMMITTED>, the ORM's default isolation level on every database that has levels.

=item 5.

On Exasol, if two sessions upsert the same row at once, one of them can die with a transaction collision. That is a serialization failure, so C<< txn(retry => $n) >> runs the block again.

=back

=head1 READING THE ROW BACK

The row returned is read back in every C<read_back> mode, C<'off'> included. It is
found by its C<by> values (L<DBIx::QuickORM::Manual::ReadBack/UPSERT()>).

    my $row = $orm->upsert(users => {email => 'eve@example.com', name => 'Eve'}, by => ['email'], read_back => 'txn');

If the row was written but the read-back finds no row by the C<by> values,
such as when a trigger changes a C<by> field, the row comes back with
C<was_deleted()> true. It holds the values you gave. C<upsert_many()> does
the same for each such row.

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
