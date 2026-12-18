package DBIx::QuickORM::Manual::Glossary;
use strict;
use warnings;

our $VERSION = '0.000039';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Glossary - The terms the DBIx::QuickORM documentation uses.

=head1 DESCRIPTION

This page defines the words the documentation uses with a meaning of its own
in QuickORM, in alphabetical order. Each entry links to the page that covers
the topic in depth.

=head1 TERMS

=head2 background queries

C<async()>, C<aside()>, and C<forked()> on a handle run its query in the
background while your code goes on. See L<DBIx::QuickORM::Manual::Background>.

=head2 bare

C<bare()> on a handle returns rows as plain hashrefs of the values read from
the database, and does not add them to the L</row cache>. See C<bare()> in
L<DBIx::QuickORM::Handle>.

=head2 batch

On MySQL, Percona and MariaDB, the ORM can read a row back in the same request
as the write. That request is the batch, and it needs L</multi-statements>.
See L<DBIx::QuickORM::Manual::Dialects/"The batch">.

=head2 canonical copy

The copy of a row's data that the ORM treats as current, also called the
canon. A row object is canonical while it holds this copy, even if the
database has changed since, and stale once another copy replaces it.
C<is_canon()> on a row tells you whether it is canonical, and
L</enforce_canon> decides whether you can write it when it is not. See
L<DBIx::QuickORM::Manual::Caching>.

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

A row object whose row the ORM knows is gone from the database. That happens
when you delete it, when C<delete()> on a handle with
C<< mark_deleted => 1 >> removes its row (only under the default C<Identity>
L</lookup table>), or when the ORM tries to read the row and does not find it.
C<was_deleted()> on the row returns true. See L<DBIx::QuickORM::RowState>.

=head2 dialect

The object that holds what QuickORM needs to know about one database: how to
quote names, which features the database supports, how to write its SQL, and
how to L</scan> its schema. See L<DBIx::QuickORM::Manual::Dialects>.

=head2 elective table

A table that may be missing from the database. If it is missing, C<new()> does
not croak. See L<DBIx::QuickORM::Manual::ScanOverrides/"TABLES THAT MAY BE MISSING">.

=head2 enforce_canon

An ORM option, also accepted by the write methods, that stops writes from
stale row data. It is on by default, so C<update()> and C<delete()> croak for
row data that is not the L</canonical copy>. Inside a transaction the ORM's
setting is ignored, and only C<< enforce_canon => 0 >> passed to the write
call turns the check off. See L<DBIx::QuickORM::Manual::Caching/ENFORCE_CANON>.

=head2 handle

The object you build and run a query with. Its L</source> is a table, an SQL
query, or a join. Each modifier, such as C<where()>, returns a new handle.
Reading methods run the query, and writing methods insert rows or update or
delete the rows it matches. See L<DBIx::QuickORM::Handle>.

=head2 held row

A row is held while it is in the L</row cache>. C<find()> sends no query for a
held row whose cached copy has every field asked for. See L<DBIx::QuickORM::Manual::Caching/HOW LONG ROWS ARE HELD>.

=head2 key_lost

A row whose primary key is unknown. This happens when the ORM cannot learn the
key stored by the database:

=over 4

=item * A write set the key with C<sql()> and the database cannot return it.

=item * An insert wrote no row and no key was known.

=item * On MySQL, an insert left out a key that has no C<AUTO_INCREMENT>.

=back

After that, reading a primary key field, fetching, updating, or deleting the
row will croak. See
L<DBIx::QuickORM::Manual::ReadBack/READING THE KEY>.

=head2 lookup table

The object that decides which copy of a row's data is the L</canonical copy>,
and whether rows are cached. Each L</connection> builds one, from the class
named by the ORM's C<lookup> argument:

=over 4

=item * C<Identity> - The default and the safest. It caches one copy per row and refuses writes from stale or rolled-back row data.

=item * C<Scoped> - It caches nothing. Inside a transaction, it refuses writes from row data read outside that transaction, and from rolled-back row data.

=item * C<Unchecked> - It caches nothing and checks nothing, so it has no safety net.

=back

See L<DBIx::QuickORM::Manual::Caching/LOOKUP TABLES> and
L<DBIx::QuickORM::LookupTable>.

=head2 map

The ORM's record of the tables, fields, primary keys, and foreign keys it
knows about, built by the L</scan>, built from an L</ORM class>'s schema by C<offline()>, or given to C<new()> as C<db_map>. C<db_map()> on the ORM returns it. See
L<DBIx::QuickORM::Map>.

=head2 markers

Functions that wrap one value to change how the ORM sends it to the database:
C<sql()>, C<raw()>, C<inflated()>, and C<binary()>, from
L<DBIx::QuickORM::Value>. See L<DBIx::QuickORM::Manual::Values>.

=head2 multi-statements

A connection setting that lets the ORM send several SQL statements in one
request. Only MySQL, Percona and MariaDB use it, and the ORM's
C<multi_statements> option controls it. See
L<DBIx::QuickORM::Manual::Dialects/"SQL WITH SEVERAL STATEMENTS">.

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
It is an ordered list of entries: C<'returning'>, C<'batch'>, C<'load_txn'>,
C<'load'>, C<'as_given'>, and C<'key_only'>. The ORM uses the first entry that
applies. See L<DBIx::QuickORM::Manual::ReadBack>.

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

Facts the ORM keeps about each row data hash, stored outside the hash. They are
also called the row metadata. They say whether the row was deleted, was built by
L</vivify> and not inserted yet, was read or written in a transaction that
rolled back, or has lost its key (L</key_lost>). C<is_in_db()> and
C<was_deleted()> on a row object read them. See L<DBIx::QuickORM::RowState>
and L<DBIx::QuickORM::Manual::RowData/"WHAT THE ORM KEEPS ABOUT A HASH">.

=head2 scan

When the ORM is built without a map, it reads the tables, columns, keys, and
foreign keys from the database. That is the scan, and it builds the L</map>. See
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
