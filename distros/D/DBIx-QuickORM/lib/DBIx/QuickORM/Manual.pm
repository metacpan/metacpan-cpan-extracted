package DBIx::QuickORM::Manual;
use strict;
use warnings;

our $VERSION = '0.000042';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual - The DBIx::QuickORM manual.

=head1 DESCRIPTION

This page lists the manual pages by task. If you are new to DBIx::QuickORM,
read L<DBIx::QuickORM/QUICKSTART> first.

=head1 START HERE

=over 4

=item * L<DBIx::QuickORM/QUICKSTART>

Connecting, row operations, transactions, handles, temporary tables, and
background queries, by example.

=item * L<DBIx::QuickORM::Manual::DBIC>

For DBIx::Class users: each task in DBIx::Class and in DBIx::QuickORM, side by
side, and the differences that break ported code.

=item * L<DBIx::QuickORM::Manual::Glossary>

The terms the documentation uses, such as canonical copy, lookup table, row
data, and dialect, each defined in a few sentences.

=item * L<DBIx::QuickORM::Manual::DocSchema>

The tables that most examples in the documentation use.

=item * L<DBIx::QuickORM::Manual::DocSchema::Extended>

The tables for the examples that need more than users and posts.

=back

=head1 READING ROWS

=over 4

=item * L<DBIx::QuickORM::Handle>

Queries: conditions, order, limits, and every method that reads or writes the
matching rows.

=item * L<DBIx::QuickORM::Manual::Keys>

Finding rows by primary key, one at a time or many at once, keys made of
several fields, and keys that the ORM generates.

=item * L<DBIx::QuickORM::Manual::Joins>

Rows of several tables in one query, with inner, left, and self joins.

=item * L<DBIx::QuickORM::Manual::ForeignKeys>

Going from a row to its linked rows with C<follow_fk()>, and inserting linked
rows with C<insert_fk()> and C<insert_many_fk()>. It also covers foreign keys
that are not declared in the database.

=item * L<DBIx::QuickORM::Manual::Aggregates>

Counting and grouping rows, and fields computed by the database, with
C<group_by()> and C<having()>.

=item * L<DBIx::QuickORM::Manual::TempTables>

Temporary tables and views.

=item * L<DBIx::QuickORM::Manual::Background>

C<async()>, C<aside()>, and C<forked()> queries, which run while your code goes
on. It also covers lost connections, and processes that fork.

=back

=head1 WRITING ROWS

=over 4

=item * L<DBIx::QuickORM/"CRUD operations">

The methods of the ORM for single rows, such as C<insert()>, C<update_row()>,
and C<delete_row()>, and the options that they share.

=item * L<DBIx::QuickORM::Manual::BulkInsert>

C<insert_many()>, which inserts many rows in few statements.

=item * L<DBIx::QuickORM::Manual::Upsert>

C<upsert()>, C<upsert_many()>, and C<find_or_insert()>, for rows that may
already be in the database.

=item * L<DBIx::QuickORM::Manual::ReadBack>

How a row object gets the values that the database set during a write, the
C<read_back> modes, and which writes need C<RETURNING>.

=item * L<DBIx::QuickORM::Manual::Transactions>

Transactions, savepoints, isolation levels, and running a failed transaction
again with C<retry>.

=item * L<DBIx::QuickORM::Manual::Errors>

Catching a database error, telling a duplicate key from a deadlock, and trying
again.

=back

=head1 ROWS AND VALUES

=over 4

=item * L<DBIx::QuickORM::Manual::RowClasses>

Methods and accessors on rows, plain hashrefs instead of rows, rows that are
not in the database yet, and rows as JSON.

=item * L<DBIx::QuickORM::Manual::RowData>

The hashref behind every row object, and how to use it in place of a row.

=item * L<DBIx::QuickORM::Manual::Caching>

How the ORM caches rows and tracks which copy is current, and why it can
refuse to write a stale row.

=item * L<DBIx::QuickORM::Manual::Values>

What C<field()> returns for dates, JSON, UUIDs, and booleans, and what you can
pass to C<insert()>, C<update()>, and C<where()>. It also covers the markers
C<raw()>, C<inflated()>, C<binary()>, and C<sql()>.

=item * L<DBIx::QuickORM::Manual::Types>

Writing a type of your own.

=item * L<DBIx::QuickORM::Manual::MoneyTypes>

Writing a type for money. DBIx::QuickORM does not include a money type.

=back

=head1 DEFINING THE ORM

=over 4

=item * L<DBIx::QuickORM::Manual::ScanOverrides>

Changing or adding to the schema the ORM reads from the database: types, time
zones, omitted fields, keys, row classes, and tables that may be missing.

=item * L<DBIx::QuickORM::Manual::OrmClasses>

An ORM defined in a Perl package, with its tables in the same package or in
classes of their own.

=item * L<DBIx::QuickORM::Manual::SchemaBuilding>

Defining tables in Perl, then creating them or printing their SQL.

=back

=head1 DATABASES, SERVERS, AND SPEED

=over 4

=item * L<DBIx::QuickORM::Manual::Dialects>

What differs between the supported databases.

=item * L<DBIx::QuickORM::Manual::CustomDialect>

Changing a dialect, or writing one for another database.

=item * L<DBIx::QuickORM::Manual::Replicas>

Sending reads to replicas with C<replica()>. A replica may be behind the
primary server.

=item * L<DBIx::QuickORM::Manual::Failover>

Moving the main connection to another server when the primary is down, with a
dual-master example.

=item * L<DBIx::QuickORM::Manual::Optimizations>

What is fast, what is slow, and the faster forms.

=item * L<DBIx::QuickORM::Manual::Comparisons>

QuickORM against other Perl ORMs, its lookup tables against each other, and the
databases against each other.

=back

=head1 OTHER REFERENCE PAGES

=over 4

=item * L<DBIx::QuickORM>

Every argument of C<new()>, and every method of the ORM.

=item * L<DBIx::QuickORM::Role::Row>

Every method of a row.

=item * L<DBIx::QuickORM::DSL>

Every keyword of an ORM class, a table class, and a row class.

=item * L<DBIx::QuickORM::Exception::DB>

Every method of a database error.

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
