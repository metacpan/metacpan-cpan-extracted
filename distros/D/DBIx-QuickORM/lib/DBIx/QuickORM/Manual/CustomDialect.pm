package DBIx::QuickORM::Manual::CustomDialect;
use strict;
use warnings;

our $VERSION = '0.000042';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::CustomDialect - How to write a dialect of your own

=head1 DESCRIPTION

A dialect tells the ORM what one database can do and how to write SQL for it.
Use the first of these that fits:

=over 4

=item 1.

To change how the ORM works with a supported database, subclass the dialect of that database (L</CHANGING A SHIPPED DIALECT>).

=item 2.

For another database, use L<DBIx::QuickORM::Dialect::Generic> and set its options. You do not write a dialect (L<DBIx::QuickORM::Manual::Dialects/OTHER DATABASES>).

=item 3.

If the options are not enough, subclass L<DBIx::QuickORM::Dialect::Generic> (L</STARTING FROM THE GENERIC DIALECT>).

=item 4.

If the L<DBI> driver cannot list the tables and columns, or the ORM must create tables on that database, subclass L<DBIx::QuickORM::Dialect> (L</STARTING FROM THE BASE CLASS>).

=back

L<DBIx::QuickORM::Dialect> documents every method.

=head1 CHANGING A SHIPPED DIALECT

Subclass the dialect and override what differs:

=for highlighter language=perl

    package My::Dialect::Lite;
    use parent 'DBIx::QuickORM::Dialect::SQLite';
    use DBIx::QuickORM::Registry::Dialect;

    sub name         { 'Lite' }
    sub db_type_keys { ('lite', 'sqlite', 'any') }
    sub bind_limit   { 100 }    # smaller multi-row statements

    sub db_type_map {
        my $self = shift;
        my $map  = $self->SUPER::db_type_map;
        $map->{common_map}->{json} = 'text';
        return $map;
    }

    DBIx::QuickORM::Registry::Dialect->register();

    1;

Example of using it:

    my $orm = DBIx::QuickORM->new(
        connect => sub { DBI->connect('dbi:SQLite:dbname=:memory:', '', '', {RaiseError => 1}) },
        dialect => 'My::Dialect::Lite',
    );

    my $dialect = $orm->connection->dialect;
    my $limit   = $dialect->bind_limit;    # 100
    my $types   = $dialect->type_info->{common_map};    # json => 'text', and SQLite's other column types

=over 4

=item * C<name()> - The short name, used in error messages and by C<for_name()>. The default is the last part of the class name.

=item * C<db_type_keys()> - Some settings can differ per database, such as C<< db_type => {sqlite => 'text collate nocase', any => 'text'} >>. This method lists the names to look for in such a hash. The ORM uses the first one it finds. This dialect includes C<sqlite>, so it also uses settings written for SQLite. See L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>.

=item * C<bind_limit()> - The most binds one statement may hold.

=item * C<register()> - Makes the name and the dialect keys known. L<DBIx::QuickORM::Registry::Dialect> says when you need it.

=item * C<db_type_map()> - The column types of the database, and the ones that schema building uses for common names such as C<json>. This dialect calls the method through C<SUPER>, so it keeps every entry of SQLite's map and changes only C<json>.

=back

You must provide the new dialect to the ORM constructor
(L<DBIx::QuickORM/CONSTRUCTION>). Otherwise the original SQLite dialect is used,
because the ORM chooses a dialect from the DBD driver of the connection.

=head1 STARTING FROM THE GENERIC DIALECT

If the database's L<DBI> driver supports C<table_info()> and C<column_info()>,
the generic dialect reads the schema through the driver, so you do not write the
queries in L</METHODS YOU MUST DEFINE>. Subclass it, and override only what your
database does differently:

    package My::Dialect::DB2;
    use parent 'DBIx::QuickORM::Dialect::Generic';

    sub savepoint_sql { "SAVEPOINT $_[1] ON ROLLBACK RETAIN CURSORS" }

    1;

You can still pass its options when you use the subclass:

    my $db2 = My::Dialect::DB2->new(
        schema     => 'APP',
        limit      => 'fetch',
        savepoints => 1,
    );

    my $savepoint = $db2->savepoint_sql('one');    # 'SAVEPOINT one ON ROLLBACK RETAIN CURSORS'

=head1 STARTING FROM THE BASE CLASS

If the generic dialect does not fit, subclass L<DBIx::QuickORM::Dialect> and
write the queries that read the tables yourself. This is a complete dialect that
can read and write rows. It runs on SQLite, which stands in for a database that
the ORM does not know:

    package My::Dialect::Tiny;
    use parent 'DBIx::QuickORM::Dialect';
    use DBIx::QuickORM::Registry::Dialect;

    # Names to look for in per-database settings, such as {tiny => 'text', any => 'varchar(50)'}
    sub db_type_keys { ('tiny', 'any') }

    # SQLite stores a time as the text it is given. DateTime::Format::Pg keeps the time zone offset and fractions of a
    # second. DateTime::Format::SQLite converts times to UTC, drops the fractions, and cannot read an offset such as
    # -08:00.
    sub datetime_format { ('DateTime::Format::Pg', 'DateTime::Format::Pg') }
    sub namespace       { 'main' }
    sub init_session    { }

    sub read_server_version {
        my ($class, $dbh) = @_;
        my ($version) = $dbh->selectrow_array('SELECT sqlite_version()');
        return $class->version_number($version);
    }

    sub tables_sql {
        return "SELECT name, CASE type WHEN 'view' THEN 'view' END FROM sqlite_master WHERE type IN ('table', 'view')";
    }

    sub fields_sql {
        return <<"    SQL";
            SELECT m.name, f.name, f.type, NULL, f.pk, NULL
              FROM sqlite_master m
              JOIN pragma_table_info(m.name) f
        SQL
    }

    sub pk_sql {
        return <<"    SQL";
            SELECT m.name, f.name
              FROM sqlite_master m
              JOIN pragma_table_info(m.name) f
             WHERE f.pk > 0
          ORDER BY m.name, f.pk
        SQL
    }

    # This database has no unique or foreign keys to report
    sub unique_sql { 'SELECT NULL, NULL, NULL WHERE 1 = 0' }
    sub fk_sql     { 'SELECT NULL, NULL, NULL, NULL, NULL WHERE 1 = 0' }

    DBIx::QuickORM::Registry::Dialect->register(drivers => ['Tiny']);

    1;

Example of using it:

    my $dbh = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', {RaiseError => 1});
    $dbh->do('CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)');

    my $orm = DBIx::QuickORM->new(dbh => $dbh, dialect => 'My::Dialect::Tiny');
    my $ann = $orm->insert(users => {name => 'Ann'});
    $ann->update({name => 'Ann B'});

    my $id   = $ann->field('id');      # 1
    my $name = $ann->field('name');    # 'Ann B'

With a real C<DBD::Tiny>, the C<drivers> argument makes the ORM choose this
dialect for its handles.

=head1 METHODS YOU MUST DEFINE

The version of each of these in the base class croaks or returns undef:

=over 4

=item * C<init_session()> - Sets up a new session, such as its time zone.

=item * C<namespace()> or C<namespace_sql()> - The current schema or database, or the SQL expression that gives it. The ORM does not connect without one.

=item * C<datetime_format()> - The classes that read and write dates and times.

=item * C<tables_sql()>, C<fields_sql()>, C<pk_sql()>, C<unique_sql()>, C<fk_sql()> - The queries that read the database's tables.

=item * C<async_prepare_attrs()>, C<async_ready()>, C<async_result()>, C<cancel_async()> - Only when C<supports_async()> returns true.

=back

=head1 METHODS YOU MAY NEED TO OVERRIDE

The base class has a default for each of these. Check that it suits your database:

=over 4

=item * Version - C<read_server_version()> runs C<SELECT version()>. Override it if the result does not start with the version number.

=item * Scan cache - C<scan_key_columns()> returns an empty list. Name the settings that change which tables a session sees, such as a search path.

=item * Quoting - C<quote_char()> returns a double quote.

=item * C<HAVING> - C<having_number_sql()> returns the SQL of an aggregate as it is. Override it if your database does not compare a number with a bound value as numbers.

=item * Row limits - C<limit_sql()> writes C<LIMIT> and C<OFFSET>.

=item * Bulk inserts - C<bind_limit()> returns 999.

=item * Transactions - C<begin_sql()> writes C<BEGIN>. C<supports_savepoints()> returns true, and C<supports_isolation()> returns false. If your database has isolation levels, see also C<isolation_levels()> and C<restates_isolation()>.

=item * Locks - C<lock_select_sql()> adds no lock. PostgreSQL, MySQL, MariaDB, and Oracle add C<FOR UPDATE>, and SQL Server adds a table hint.

=item * Upserts - C<supports_upsert()> returns false, so C<upsert()> reads the row first, then updates or inserts it. Return true if one statement can do both. C<upsert_sql()> adds C<ON CONFLICT ... DO UPDATE> to the C<INSERT>. Override it if your database has another clause. If it needs another statement, such as C<MERGE>, override C<upsert_write_sql()> and C<upsert_value_sql()>.

=item * Generated keys - C<last_insert_id()> asks the driver.

=item * Temporary tables - C<temp_refused()> returns undef, which allows temporary tables and views. C<temp_ddl_transactional()> returns true, which means that a rollback undoes creating or dropping a temporary table.

=item * Prepared statements - C<reruns_failed_statements()> returns true. Override it if the driver cannot run a prepared statement again after it failed. C<keeps_handles()> returns true. Override it if an open statement handle blocks other connections. C<rereads_types()> returns true. Override it if a prepared statement keeps the old type of a column whose type changed. C<commits_at_finish()> returns false. Override it if a write with C<RETURNING> is committed only at C<finish()>.

=item * Errors - C<error_kind()> reads the SQLSTATE, and C<native_error_kinds()> maps the database's own codes. C<error_is_bytes()> returns false. Override it if the driver returns error texts as UTF-8 bytes.

=item * Text - C<text_to_db()> prepares text for a driver that sends a string's internal bytes, and C<text_from_db()> is for a driver that returns bytes instead of characters.

=back

Schema building and scanning have more methods to override, such as
C<identity_sql()>, C<index_sql()> and C<base_type()>. See
L<DBIx::QuickORM::Dialect/SCHEMA BUILDING> and
L<DBIx::QuickORM::Dialect/SCANNING>.

=head1 ROLES

Two roles hold behavior shared by several databases:

=over 4

=item * L<DBIx::QuickORM::Role::Dialect::Returning> - For a database with C<RETURNING> after the write. If the database takes the clause in another place or form, override C<returning_write_sql()>.

=item * L<DBIx::QuickORM::Role::Dialect::DriverTransactions> - For a database with no C<BEGIN> statement that works while the handle commits each statement. Transactions open and end through the driver instead.

=back

=head1 READING ROWS BACK

After a write, the ORM gets the stored row with C<RETURNING> if
C<supports_returning_insert()> or C<supports_returning_update()> returns true,
and with a C<SELECT> by key otherwise. Both default to false, which works on any
database that can select a row by its key. See
L<DBIx::QuickORM::Manual::ReadBack>.

=head1 COLUMN TYPES

C<db_type_map()> connects a dialect to the field types. It returns a hashref with
two sections:

=over 4

=item * C<db_types> - Every column type of the database, with facts about each (L<DBIx::QuickORM::Dialect>). List them all, since a type may need any of them.

=item * C<common_map> - The column type that the database normally uses for each common name, such as C<uuid> or C<json> (L<DBIx::QuickORM::Manual::Dialects/Common names>).

=back

Both sections only describe the database. They never name a type class. In the
base class both are empty, because it does not know your database.

This dialect is for a database that stores a UUID as C<guid> and has a
C<currency> column type:

    package My::Dialect::Bank;
    use parent 'DBIx::QuickORM::Dialect';

    sub db_type_map {
        my $self = shift;

        my %types = (
            integer  => {category => 'integer', affinity => 'numeric', bits => 64},
            dec      => {category => 'decimal', affinity => 'numeric', args => ['precision', 'scale'], max_size => 38},
            currency => {category => 'decimal', affinity => 'numeric'},
            varchar  => {category => 'string',  affinity => 'string', args => ['size'], max_size => 4000},
            guid     => {category => 'uuid',    affinity => 'string'},
            uuid     => {alias_of => 'guid'},
        );
        $types{json} = {category => 'json', affinity => 'string', no_key => 1} if ($self->server_version // 0) >= 5_000_000;

        my %common = (
            uuid         => 'guid',
            decimal      => 'dec(38,10)',
            text         => 'varchar(4000)',
            money_amount => 'currency',
        );
        return {db_types => \%types, common_map => \%common};
    }

    1;

The dialect adds a common name of its own, C<money_amount>. A type can look for
that name, and say what to use on databases that do not have it. The type below
is only an outline. See L<DBIx::QuickORM::Manual::MoneyTypes> for what a type
for money needs:

    package My::Type::Amount;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub inflate { my ($class, $raw)   = @_; $raw }
    sub deflate { my ($class, $value) = @_; $value }

    sub db_type_map {
        return {
            common_names => ['money_amount', 'decimal'],
            dialects     => {any_mysql => 'decimal(18,2)'},
            claims       => ['currency'],    # under autotype, take these fields
        };
    }

    1;

Example of using them:

    use DBIx::QuickORM::Process::TypeMapper;

    my %column = (name => 'total', type => 'My::Type::Amount');
    my %written;
    for my $dialect (My::Dialect::Bank->new, map { DBIx::QuickORM::Dialect->for_name($_) } 'postgresql', 'mysql', 'sqlite') {
        my $mapper = DBIx::QuickORM::Process::TypeMapper->new(dialect => $dialect);
        $written{$dialect->name} = $mapper->db_type_for(\%column);
    }
    # Bank 'currency', PostgreSQL 'numeric', MySQL 'decimal(18,2)', SQLite 'text'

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
