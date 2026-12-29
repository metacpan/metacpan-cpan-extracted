package DBIx::QuickORM::Manual;
use strict;
use warnings;

our $VERSION = '0.000041';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual - The DBIx::QuickORM manual.

=head1 DESCRIPTION

This page lists the manual pages. Start with L<DBIx::QuickORM/QUICKSTART>.

=head1 START HERE

=over 4

=item * L<DBIx::QuickORM/QUICKSTART>

Connecting, row operations, transactions, handles, temporary tables, and
background queries, by example.

=item * L<DBIx::QuickORM::Manual::DocSchema>

The schema used by most examples in the documentation.

=item * L<DBIx::QuickORM::Manual::DocSchema::Extended>

The larger schema used by the examples that need more tables.

=item * L<DBIx::QuickORM::Manual::DBIC>

For DBIx::Class users: each task in DBIx::Class and in DBIx::QuickORM, side
by side.

=item * L<DBIx::QuickORM::Manual::Glossary>

The terms the documentation uses, such as canonical copy, lookup table, row
data, and dialect, each defined in a few sentences.

=back

=head1 QUERIES

=over 4

=item * L<DBIx::QuickORM::Manual::Joins>

Inner, left, and self joins, aliases, and join rows.

=item * L<DBIx::QuickORM::Manual::Aggregates>

C<group_by()>, C<having()>, computed fields, and aggregate rows.

=item * L<DBIx::QuickORM::Manual::ForeignKeys>

C<follow_fk()>, C<insert_fk()>, C<insert_many_fk()>, and foreign keys that
are not declared in the database.

=item * L<DBIx::QuickORM::Manual::Background>

C<async()>, C<aside()>, and C<forked()> queries.

=item * L<DBIx::QuickORM::Manual::Replicas>

Reading from read replicas with C<replica()>, and what lag means for rows.

=item * L<DBIx::QuickORM::Manual::Failover>

Moving the main connection to another server when the primary is down, with a dual-master example.

=item * L<DBIx::QuickORM::Manual::TempTables>

Temporary tables and views.

=back

=head1 WRITING

=over 4

=item * L<DBIx::QuickORM::Manual::BulkInsert>

C<insert_many()>, which inserts many rows in few statements.

=item * L<DBIx::QuickORM::Manual::Upsert>

C<upsert()>, C<upsert_many()>, and C<find_or_insert()>, which write rows by a
unique key.

=item * L<DBIx::QuickORM::Manual::Transactions>

Transactions, savepoints, and C<retry>.

=item * L<DBIx::QuickORM::Manual::Errors>

Database errors, their kinds, and retrying.

=item * L<DBIx::QuickORM::Manual::ReadBack>

How a row gets updated data after a write. Covers the C<read_back>
modes and what each database supports.

=item * L<DBIx::QuickORM::Manual::Caching>

How the ORM caches rows and tracks which copy is current, and why it can
refuse to write a stale row.

=item * L<DBIx::QuickORM::Manual::RowData>

The plain hashref behind every row: missing keys, undef values, what the ORM
keeps about it, and passing it in place of a row.

=back

=head1 FIELDS AND VALUES

=over 4

=item * L<DBIx::QuickORM::Manual::Values>

Inflation, deflation, and the C<raw()>, C<inflated()>, C<binary()>, and
C<sql()> markers.

=item * L<DBIx::QuickORM::Manual::Keys>

Primary key forms, typed keys, and generated keys.

=item * L<DBIx::QuickORM::Manual::Types>

Writing a type of your own.

=item * L<DBIx::QuickORM::Manual::MoneyTypes>

Writing a type for money. DBIx::QuickORM does not include a money type.

=back

=head1 DEFINING THE ORM

=over 4

=item * L<DBIx::QuickORM::Manual::ScanOverrides>

Changing or adding to the schema the ORM reads from the database: types,
time zones, omitted fields, keys, row classes, and missing tables.

=item * L<DBIx::QuickORM::Manual::OrmClasses>

An ORM defined in a Perl package, with tables inline or in classes of their
own.

=item * L<DBIx::QuickORM::Manual::RowClasses>

Row classes for one table, every table, or one query.

=item * L<DBIx::QuickORM::Manual::SchemaBuilding>

Writing the tables in code, and getting their SQL.

=back

=head1 DATABASES AND SPEED

=over 4

=item * L<DBIx::QuickORM::Manual::Dialects>

What differs between the supported databases.

=item * L<DBIx::QuickORM::Manual::CustomDialect>

Changing a dialect, or writing one for another database.

=item * L<DBIx::QuickORM::Manual::Optimizations>

What is fast, what is slow, and the faster forms.

=item * L<DBIx::QuickORM::Manual::Comparisons>

QuickORM against other Perl ORMs, its lookup tables against each other, and the databases against each other.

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
