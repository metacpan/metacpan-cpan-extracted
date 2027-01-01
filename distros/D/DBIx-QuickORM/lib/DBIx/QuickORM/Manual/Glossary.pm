package DBIx::QuickORM::Manual::Glossary;
use strict;
use warnings;

our $VERSION = '0.000042';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Glossary - The terms the DBIx::QuickORM documentation uses.

=head1 DESCRIPTION

This page lists, in alphabetical order, the terms that have a special meaning
in this documentation. Each entry links to the page that explains the topic.

=head1 TERMS

=head2 background queries

C<async()>, C<aside()>, and C<forked()> on a handle run its query in the
background while your code goes on. See L<DBIx::QuickORM::Manual::Background>.

=head2 bare

C<bare()> on a handle returns rows as plain hashrefs of the values read from
the database, and does not add them to the L</row cache>. See C<bare()> in
L<DBIx::QuickORM::Handle>.

=head2 cached row

A row in the L</row cache>. C<find()> sends no query for a cached row that has
every field asked for. See L<DBIx::QuickORM::Manual::Caching/HOW LONG ROWS STAY IN CACHE>.

=head2 canonical copy

The copy of a row's data that the ORM treats as current, also called the
canon. A row object is canonical while it holds this copy, even if the
database has changed since, and stale once another copy replaces it.
C<is_canon()> on a row returns true if the row is canonical. By default, the
ORM refuses to write a stale row (L</enforce_canon>). See
L<DBIx::QuickORM::Manual::Caching>.

=head2 common name

A name for a kind of column that means the same on every database, such as
C<json>, C<uuid>, or C<indexed_text>. Each L</dialect> has its own column type
for a common name. For example, C<json> is C<jsonb> on PostgreSQL. See
L<DBIx::QuickORM::Manual::Dialects/"COLUMN TYPES">.

=head2 component

One table of a join, with its name in that join. The name is the table name,
unless you pass C<as> to C<join()>. Write a field of a join as
C<component.field>, such as C<author.name>. See L<DBIx::QuickORM::Manual::Joins>.

=head2 computed field

A field you select with an SQL expression or an aggregate function in
C<fields()> on a handle, such as C<< posts => [count => '*'] >>. See
L<DBIx::QuickORM::Manual::Aggregates/"FIELD SPECS">.

=head2 connection

A L<DBIx::QuickORM::Connection> holds one DBI connection to the database, with
its L</dialect>, its open transactions, and its L</lookup table>.
C<connection()> on the ORM returns the current connection, and connects first
if this process is not connected yet.

=head2 data_only

C<data_only()> on a handle returns rows as plain hashrefs instead of row
objects. Each hashref is a shallow copy of the L</row data>, so you may change
it. With C<< canonical => 1 >>, you get the cached hashes themselves instead of
copies. See C<data_only()> in L<DBIx::QuickORM::Handle>.

=head2 deflate and inflate

A field's type converts values between their Perl form and their database
form. Deflating gives the database form, for writes and conditions.
Inflating gives the Perl form, such as a L<DateTime>, when you read the field.
See L<DBIx::QuickORM::Manual::Values>.

=head2 deleted row

A row object for a row that is no longer in the database, as far as the ORM
knows. C<was_deleted()> on it returns true. This happens in one of these ways:

=over 4

=item * You delete it with C<delete()> on the row, or with C<delete_row()> on the ORM.

=item * You call C<< delete(mark_deleted => 1) >> on a handle that matches its row. This works only with the default L</lookup table>, C<Identity>.

=item * The ORM reads the row by its primary key, such as in C<refresh()>, and the row is not there. A handle that finds no row does not count.

=back

See L<DBIx::QuickORM::RowState>.

=head2 dialect

The object for one kind of database, such as PostgreSQL or SQLite. The ORM uses
it to quote names, to write SQL, to L</scan> the schema, and to check which
features the database supports. See L<DBIx::QuickORM::Manual::Dialects>.

=head2 elective table

A table that may be missing from the database. If it is missing, C<new()> does
not croak. See L<DBIx::QuickORM::Manual::ScanOverrides/"TABLES THAT MAY BE MISSING">.

=head2 enforce_canon

An option of the ORM and of the write methods. It is on by default, so
C<update()> and C<delete()> croak for row data that is not the
L</canonical copy>. The check is about the copy, not about its fields. Inside a
transaction the ORM's setting is ignored, and only C<< enforce_canon => 0 >>
passed to the write call turns the check off. See L<DBIx::QuickORM::Manual::Caching/ENFORCE_CANON>.

=head2 handle

The object you build and run a query with. Its L</source> is a table, an SQL
query, or a join. Each modifier, such as C<where()>, returns a new handle.
Reading methods run the query, and writing methods insert rows or update or
delete the rows it matches. See L<DBIx::QuickORM::Handle>.

=head2 key_lost

A row whose primary key is NULL or not known to the ORM. Reading a primary key
field, fetching, updating, or deleting such a row croaks.

For example, a write set the key with C<sql()>, and the database cannot return
it. L<DBIx::QuickORM::Manual::ReadBack/READING THE KEY> and
L<DBIx::QuickORM::Manual::ReadBack/INSERTS THAT REPORT NO ROW> list the other
causes.

=head2 lookup table

The object that decides which copy of a row's data is the L</canonical copy>,
and whether rows are cached. Each L</connection> builds one, from the class
named by the ORM's C<lookup> argument:

=over 4

=item * C<Identity> - The default and the safest. It caches one copy per row and refuses writes from stale or rolled-back row data.

=item * C<Scoped> - It caches nothing. Inside a transaction, it refuses writes from row data read outside that transaction, and from rolled-back row data.

=item * C<Unchecked> - It caches nothing and does not check whether row data is current, so it has no safety net.

=back

See L<DBIx::QuickORM::Manual::Caching/LOOKUP TABLES> and
L<DBIx::QuickORM::LookupTable>.

=head2 map

The tables, fields, primary keys, and foreign keys that the ORM knows about.
The ORM builds the map with the L</scan>. C<offline()> builds it from the code
of an L</ORM class> instead, and you can also pass a map to C<new()> as
C<db_map>. C<db_map()> on the ORM returns it. See L<DBIx::QuickORM::Map>.

=head2 markers

Functions that wrap one value to change how the ORM sends it to the database:
C<sql()>, C<raw()>, C<inflated()>, and C<binary()>, from
L<DBIx::QuickORM::Value>. See L<DBIx::QuickORM::Manual::Values>.

=head2 omitted fields

Fields left out of the default C<SELECT> of a table, through the C<omit>,
C<default_fields>, or C<auto_omit> options. A row object fetches such a field
the first time you read it. See
L<DBIx::QuickORM::Manual::ScanOverrides/"FIELDS SELECTED BY DEFAULT">.

=head2 ORM

The L<DBIx::QuickORM> object you build with C<new()>, or with an L</ORM class>.
It holds your settings and the L</map>, and runs each operation on its current
L</connection>. See L<DBIx::QuickORM>.

=head2 ORM class

A package whose C<orm> block holds the arguments you would otherwise pass to
C<new()>. See L<DBIx::QuickORM::Manual::OrmClasses>.

=head2 read_back

The setting that controls how a row object gets updated data after a write.
Its modes are C<'compat'>, C<'full'>, C<'strict'>, C<'txn'> and C<'off'>. See L<DBIx::QuickORM::Manual::ReadBack>.

=head2 row cache

The rows the L</lookup table> keeps. With C<Identity>, a row stays cached
while your code holds a row object or the row data for it, and inside a
transaction until the transaction ends. If the ORM has C<retain_cache> set,
the row stays cached until you call C<clear_cache()>, unless it is deleted,
rolled back, or its table gets a bulk write. C<Scoped> and
C<Unchecked> keep no rows. See L<DBIx::QuickORM::Manual::Caching>.

=head2 row class

The class of the row objects the ORM builds for a table, by default
L<DBIx::QuickORM::Row>. See L<DBIx::QuickORM::Manual::RowClasses>.

=head2 row data

The plain hashref of field names to values that the ORM keeps for each row.
Row objects hold it, and most methods on the ORM accept it wherever they
accept a row object. See L<DBIx::QuickORM::Manual::RowData>.

=head2 row object

An object of a L</row class> that holds one row's L</row data>. Its methods
come from L<DBIx::QuickORM::Role::Row>.

=head2 row state

Something that the ORM remembers about a row, but does not store in its
L</row data>:

=over 4

=item * The row was deleted. C<was_deleted()> on the row returns true.

=item * The row is not in the database yet (L</vivify>). C<is_in_db()> on the row returns false.

=item * The row was read or written in a transaction that rolled back.

=item * The ORM does not know the primary key of the row (L</key_lost>).

=back

See L<DBIx::QuickORM::RowState> and
L<DBIx::QuickORM::Manual::RowData/"DELETED AND ROLLED-BACK ROW DATA">.

=head2 scan

Reading the tables, columns, keys, and foreign keys from the database. The
result is the L</map>. If you pass a map to C<new()>, the ORM does not scan.

A process scans each database once, when an ORM first connects to it. A second
ORM uses the same scan, so it does not know a table that was created later. To
scan again, pass C<< rescan => 1 >> to C<new()>. An in-memory SQLite or DuckDB
database is scanned again by each C<new()>. See
L<DBIx::QuickORM::Manual::ScanOverrides>.

=head2 schema building

Defining tables and views in Perl, then creating them in a database or
printing their SQL. See L<DBIx::QuickORM::Manual::SchemaBuilding>.

=head2 source

What a L</handle> queries: a table, an SQL query, or a join. See C<source()>
in L<DBIx::QuickORM::Handle>.

=head2 typed key

A primary key whose field has a type, such as a UUID or a timestamp. You can
give a typed key in any form its type accepts. See
L<DBIx::QuickORM::Manual::Keys/TYPED KEYS>.

=head2 vivify

C<vivify()> on the ORM returns a row object that is not in the database yet.
C<is_in_db()> returns false for it until you call C<insert()> on it. See
C<vivify()> in L<DBIx::QuickORM>.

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
