package DBIx::QuickORM::Manual::Upsert;
use strict;
use warnings;

our $VERSION = '0.000042';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Upsert - Writing rows by a unique key, by example.

=head1 DESCRIPTION

C<upsert()> inserts a row, or updates the stored row that has the same values
for a unique key. C<upsert_many()> writes many rows this way in one call.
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

C<upsert()> returns the stored row, and reads it back in void context too. On MySQL and MariaDB, it does not read the row back in void context if C<by> is an integer primary key (L<DBIx::QuickORM::Manual::ReadBack/VOID INSERTS>).

=item 3.

Nothing reports whether the row was inserted or updated.

=back

=head1 CHOOSING WHAT CHANGES

Use the C<update> option to choose what changes when a row with the C<by>
values already exists. By default every given field changes, except the C<by>
fields and the primary key.

    use DBIx::QuickORM::Value qw/sql/;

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

=item 3.

If C<update> sets a primary key field with C<sql()>, the ORM cannot read the row back. It allows that only in void context or with C<< void => 1 >>. Row objects that you already fetched from the table are then no longer canonical.

=back

=head1 FIND OR INSERT

    # the stored row keeps the name Ann C
    my $found = $orm->find_or_insert(users => {email => 'ann@example.com', name => 'Someone'}, by => ['email']);

    # the same result
    my $kept = $orm->upsert(users => {email => 'ann@example.com', name => 'Someone'}, by => ['email'], update => []);

Both calls insert a new row, or return the stored row unchanged. The faster
one depends on your rows:

=over 4

=item * Most of the rows exist already

Use C<find_or_insert()>. It reads the row first, so a stored row takes one statement. A new row takes four or five, because the ORM then inserts it in a transaction.

=item * Most of the rows are new

On PostgreSQL 9.5 and later, SQLite, and DuckDB, use C<upsert()> with C<< update => [] >>. It sends the C<INSERT> first, so a new row takes one statement, and a stored row takes two. The same is true of the C<MERGE> on SQL Server, unless you give a value for an identity field. On other databases, C<upsert()> opens a transaction for every row. It then saves at most one statement compared with C<find_or_insert()>, and on some databases it takes more.

=back

B<NOTES:>

=over 4

=item 1.

On PostgreSQL 9.5 and later, MySQL, MariaDB, and DuckDB, and on SQLite tables with C<AUTOINCREMENT>, an C<upsert()> that finds a stored row uses up a generated key if it sends the C<INSERT> first (L</HOW EACH DATABASE RUNS AN UPSERT>). Some numbers are then missing from the keys of the new rows. C<find_or_insert()> uses up a key only when it sends an C<INSERT>.

=item 2.

If another session may insert or delete the row at the same time, see L</CONCURRENT UPSERTS> and L</WHEN THE STORED ROW DISAPPEARS>.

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

=head1 CONCURRENT UPSERTS

Another session may insert the same row at the same time. At C<read committed>,
C<upsert()>, C<upsert_many()>, and C<find_or_insert()> then find that row, and
update it or return it. C<read committed> is the ORM's default level on every
database that has isolation levels.

At a stricter level, your transaction does not see a row that another session
inserted after the transaction began, so the call may die. At such a level, use
C<upsert()> or C<upsert_many()>, and let C<txn()> run the block again:

    my $fay = $orm->txn(
        isolation => 'repeatable read',
        retry     => 3,
        sub { $orm->upsert(users => {email => 'fay@example.com', name => 'Fay'}, by => ['email']) },
    );

The C<retry> option of C<txn()> runs the block again after a serialization
failure, but not after a unique key error. So whether it helps depends on the
call and the database:

=over 4

=item * C<find_or_insert()>

The error is the unique key error, so C<retry> does not help. Use C<upsert()> with C<< update => [] >> instead.

=item * C<upsert()> and C<upsert_many()> on PostgreSQL 9.5 and later, MariaDB, and SQL Server

The error is a serialization failure, so C<retry> works. On MariaDB it is error 1020, and you get it only when the C<innodb_snapshot_isolation> setting is on, as it is by default from 11.6.2. On SQL Server you can get the failure at C<snapshot>.

=item * C<upsert()> and C<upsert_many()> on MySQL, and on MariaDB with that setting off

They work without a retry. They read the row back with C<SELECT ... FOR UPDATE>, which sees the new row.

=item * C<upsert()> and C<upsert_many()> on PostgreSQL before 9.5, on Oracle at C<serializable>, and on Firebird at C<repeatable read>

The error is the unique key error, so C<retry> does not help. Run these calls at C<read committed>.

=back

B<NOTES:>

=over 4

=item 1.

On SQL Server, two sessions that insert new rows at the same time can deadlock, even if their keys differ. This can happen with C<upsert_many()>, or with several C<upsert()> calls in one transaction, and not with a single C<upsert()> on its own. One session then dies with a serialization failure. Put the calls in a C<txn()> with C<retry>.

=item 2.

On SQL Server at C<serializable>, C<upsert()> and C<upsert_many()> work. They lock the key's range, so the other session's insert waits for your transaction.

=item 3.

Firebird at C<serializable> reserves each table that your transaction reads (C<snapshot_table_stability>). After the first read of the table, the other session's insert waits, and the upsert works. A row that was committed after your transaction began but before that read stays hidden, and the upsert dies with the unique key error.

=item 4.

On Oracle at C<serializable>, if another session changed the stored row after your transaction began, the upsert cannot lock it. It dies with a serialization failure, ORA-08177, so C<retry> works.

=item 5.

On Exasol, every transaction is serializable. Two sessions can upsert the same row at once, and one waits for the other. But if your transaction reads the table before the upsert, it can die with a transaction collision. That is a serialization failure, so C<retry> works. Use a high number, such as C<< retry => 40 >>, because a transaction can collide many times in a row. C<find_or_insert()> also reads the table first.

=item 6.

On SQLite with a WAL journal, the call dies if your transaction read the database before the other session wrote to it. The error says that the database is locked, and C<retry> works.

=back

=head1 WHEN THE STORED ROW DISAPPEARS

With C<< update => [] >>, C<upsert()> leaves a stored row unchanged. The same is
true if you do not pass C<update>, and every field you give is a C<by> field or
a primary key field. If another session then deletes the row before C<upsert()>
reads it, the call croaks, and nothing was written to the table. Pass C<retry> to
C<upsert()> to send the C<INSERT> again, here up to two more times:

    my $row = $orm->upsert(
        users  => {email => 'ann@example.com', name => 'Ann'},
        by     => ['email'],
        update => [],
        retry  => 2,
    );

If the row is still missing after the last try, C<upsert()> croaks.

B<NOTES:>

=over 4

=item 1.

The call can croak like this only on PostgreSQL, SQLite, DuckDB, and SQL Server. On other databases, C<retry> has no effect.

=item 2.

On PostgreSQL and SQLite, a C<BEFORE INSERT> row trigger fires on every try, even when the C<INSERT> skips the row. The trigger may then write to other tables, although the call croaks. Each try may also use up a sequence value, such as the next key of a C<SERIAL> column.

=item 3.

On PostgreSQL and SQLite, C<upsert()> also croaks if a trigger skips the insert, such as a SQLite trigger that calls C<RAISE(IGNORE)>. The ORM cannot tell this apart from a deleted row. With C<retry>, the trigger runs again on every try.

=item 4.

When a conflict changes fields, as it does by default, C<retry> does not apply. If a trigger skips the insert of a new row, C<upsert()> croaks. If the row already exists, the trigger skips the update too, and C<upsert()> returns the stored row unchanged.

=back

=head1 HOW EACH DATABASE RUNS AN UPSERT

=over 4

=item * PostgreSQL 9.5 and later, SQLite, and DuckDB - C<upsert()> sends C<INSERT ... ON CONFLICT>.

=item * MySQL and MariaDB - C<upsert()> sends C<INSERT ... ON DUPLICATE KEY UPDATE>.

=item * SQL Server and Exasol - C<upsert()> sends C<MERGE>.

=item * Every other database, and older PostgreSQL - C<upsert()> opens a transaction, reads the row, then updates or inserts it.

=back

The result is the same on every database. When C<upsert()> reads the row first,
it locks the row with C<SELECT ... FOR UPDATE>, or on SQL Server with a table
hint. On DuckDB, SQLite, and Firebird the read takes no lock. If another
session inserts the row first, the insert fails, and the row is read again, then
updated or returned as it is.

B<NOTES:>

=over 4

=item 1.

C<ON DUPLICATE KEY UPDATE> fires on a conflict with any unique key. So on MySQL and MariaDB, C<upsert()> reads the row first, then updates or inserts it, whenever a unique key other than C<by>, the primary key included, could also match a stored row. A key cannot match when one of its fields is given as undef, is generated by the ORM, or is a left-out C<AUTO_INCREMENT> field. C<upsert()> also reads the row first when the table has a unique index over a column prefix, such as C<UNIQUE (url(100))>, or over an expression. If that other key then conflicts, C<upsert()> croaks with a unique violation and changes no other row.

=item 2.

DuckDB can raise a foreign key error for C<ON CONFLICT DO UPDATE> on a table that is referenced by a foreign key, in another table or in the table itself. It can raise the error even when no key field changes. So on DuckDB, an upsert into such a table that changes fields reads the row first, then updates or inserts it. DuckDB also refuses C<UPDATE ... RETURNING> on such a table, so the updated row is read back with a second query.

=item 3.

On a view, C<upsert()> reads the row first on every database.

=item 4.

On SQL Server, C<upsert()> also reads the row first if the table has an enabled trigger, or if you give a value for an identity field, such as C<id>. SQL Server refuses that value in a C<MERGE>.

=item 5.

On SQL Server and Exasol, C<upsert()> reads the row first if a value to insert is C<sql()>. C<upsert_many()> then writes all rows one at a time. C<sql()> in C<update> does not change how the row is written.

=item 6.

SQL Server compares text without regard to case by default. C<upsert_many()> dies there if the C<by> values of two rows differ only in case.

=item 7.

On MySQL and MariaDB, C<< update => [] >> behaves like a plain C<INSERT> on a data error. It is never written as C<INSERT IGNORE>, which turns data errors into warnings.

=back

=head1 READING THE ROW BACK

The row returned is read back in every C<read_back> mode, C<'off'> included. It is
found by its C<by> values (L<DBIx::QuickORM::Manual::ReadBack/UPSERT()>).

    my $row = $orm->upsert(users => {email => 'eve@example.com', name => 'Eve'}, by => ['email'], read_back => 'txn');

The read-back may find no row by the C<by> values, for example because a
trigger changed a C<by> field. You then get a row that holds the values you
gave, and C<was_deleted()> on it returns true. C<upsert_many()> returns such a
row for each row that it cannot read back.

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
