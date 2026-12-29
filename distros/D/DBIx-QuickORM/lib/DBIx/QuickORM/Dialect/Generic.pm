package DBIx::QuickORM::Dialect::Generic;
use strict;
use warnings;

our $VERSION = '0.000041';

use Carp qw/carp croak/;

use parent 'DBIx::QuickORM::Dialect';
use Object::HashBase qw/<limit <datetime <savepoints <returning <schema +quote/;
use Role::Tiny::With qw/with/;
# DriverTransactions supplies begin_root(), commit_root() and rollback_root().
with 'DBIx::QuickORM::Role::Dialect::DriverTransactions';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::Generic - Basic dialect for databases that have no dialect of their own.

=head1 DESCRIPTION

A dialect for any database with a L<DBI> driver. It sends only plain SQL, and
reads the tables, keys, and foreign keys through DBI's own catalog methods.
Use it when QuickORM has no dialect for your database, or as the base class
of a dialect you write.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    use DBIx::QuickORM;
    use DBIx::QuickORM::Dialect::Generic;

    my $orm = DBIx::QuickORM->new(
        connect => $connect,
        dialect => DBIx::QuickORM::Dialect::Generic->new(
            limit      => 'fetch',
            datetime   => 'DateTime::Format::Pg',
            savepoints => 1,
            returning  => 1,
        ),
    );

    my $user = $orm->insert(users => {name => 'Ann', email => 'ann@example.com'});

B<NOTES:>

=over 4

=item 1.

This dialect is untested on your database. Test your application against it before you rely on it. If QuickORM has a dialect for the database, use that dialect.

=item 2.

The ORM never chooses this dialect. Pass it in the C<dialect> argument. Pass an object to set options, or the class name to leave every option off.

=item 3.

Every option is off by default. C<limit()>, nested transactions, and reading or writing a date croak until you set the option for them.

=item 4.

Set up text encoding and the session's time zone in your C<connect> callback. This dialect sets nothing on the session. If the driver can only send and return text as bytes, write a subclass with C<text_from_db()> and C<text_to_db()> (L<DBIx::QuickORM::Dialect>). With such a driver, the names of tables and columns must be ASCII. Using a table or column with any other name fails.

=item 5.

If the C<returning> option is off, the ORM gets the key of a new row from C<last_insert_id()> on the database handle. This works only when the key is a number and the driver supports that method. Otherwise, give the key yourself, or use a type that generates it, such as L<DBIx::QuickORM::Type::UUID>.

=item 6.

B<Without C<returning>, give the key yourself if a default expression or a trigger fills a number key.> The driver's C<last_insert_id()> may then return a number that is not the key, and the ORM returns the wrong row.

=item 7.

C<upsert()> does not lock the row. If another session changes the row at the same time, C<upsert()> can overwrite that change. If another session deletes it, C<upsert()> can croak.

=item 8.

C<insert_many()> sends one C<INSERT> for each row.

=item 9.

The ORM cannot create tables or views through this dialect, temporary ones included.

=back

=head1 ATTRIBUTES AND METHODS

This section lists only what this class adds or changes. See
L<DBIx::QuickORM::Dialect> for the rest.

=over 4

=item $dialect = DBIx::QuickORM::Dialect::Generic->new(%options)

Croaks if C<limit> or C<returning> is not one of the values below.

B<Options:>

=over 4

=item * limit => 'limit' - Optional: Limit rows with C<LIMIT 10 OFFSET 20>.

=item * limit => 'fetch' - Optional: Limit rows with C<OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY>, the standard SQL form.

=item * limit => \&code - Optional: A sub that returns the clause. It is called with the arguments of C<limit_sql()>.

=item * datetime => $class - Optional: The class that reads and writes dates and times, such as L<DateTime::Format::MySQL>.

=item * savepoints => $bool - Optional: Set this to true to allow nested transactions, which use C<SAVEPOINT>.

=item * returning => $bool - Optional: Set this to 1 to use C<RETURNING> on C<INSERT>, C<UPDATE>, and C<DELETE>. The default is 0. An empty string, which Perl returns for a false comparison, also means 0.

=item * returning => \@kinds - Optional: Use C<RETURNING> only on these kinds of write. The kinds are C<insert>, C<update>, and C<delete>.

=item * returning => \%kinds - Optional: Set each kind of write to a true value to use C<RETURNING>, or to a sub if the database has its own syntax. The sub is called with the write's SQL and the quoted field list, and returns the whole statement.

=item * schema => $name - Optional: The schema to scan. Set it if the ORM croaks because it cannot tell which schema to use, or warns that the tables are in other schemas. The ORM writes table names without a schema, so your C<connect> callback must also make this the session's current schema.

=back

DB2 returns the fields of a new row through C<SELECT ... FROM FINAL TABLE>.
This dialect object writes that statement:

    my $db2 = DBIx::QuickORM::Dialect::Generic->new(
        limit     => 'fetch',
        returning => {
            insert => sub {
                my ($sql, $fields) = @_;
                return "SELECT $fields FROM FINAL TABLE ($sql)";
            },
        },
    );

    my $sql = $db2->returning_write_sql('insert', 'INSERT INTO "tags" ("name")', ' VALUES (?)', ['id']);
    # 'SELECT "id" FROM FINAL TABLE (INSERT INTO "tags" ("name") VALUES (?))'

=item $limit = $dialect->limit

=item $class = $dialect->datetime

=item $bool = $dialect->savepoints

=item $schema = $dialect->schema

These return the options.

=item \%kinds = $dialect->returning

Returns a hash with a true value or a sub for each kind of write that uses
C<RETURNING>.

    my $fetch     = $db2->limit;              # 'fetch'
    my $datetime  = $db2->datetime;           # undef
    my $nested    = $db2->savepoints;         # undef
    my $schema    = $db2->schema;             # undef
    my @returning = keys %{$db2->returning};  # ('insert')

=back

=cut

my @KINDS   = qw/insert update delete/;
my %IS_KIND = map { $_ => 1 } @KINDS;

sub init {
    my $self = shift;

    my $limit = $self->{+LIMIT};
    croak "'limit' must be 'limit', 'fetch', or a sub, not '$limit'" if defined($limit) && ref($limit) ne 'CODE' && $limit !~ m/^(?:limit|fetch)\z/;

    # The ORM copies this object by passing its fields to new(), so 'returning' may already be the hash built here.
    my $given = $self->{+RETURNING} // 0;
    my $ref   = ref $given;
    croak "'returning' must be 1, 0, an arrayref, or a hashref, not '$given'" unless $ref ? $ref =~ m/^(?:ARRAY|HASH)\z/ : $given =~ m/^[01]?\z/;
    my %kinds = $ref eq 'HASH' ? %$given : map { $_ => 1 } ($ref ? @$given : $given ? @KINDS : ());
    my @bad   = sort grep { !$IS_KIND{$_} } keys %kinds;
    croak "'returning' got unknown kind(s) of write: " . join(', ' => @bad) . ". The kinds are: " . join(', ' => @KINDS) if @bad;
    $self->{+RETURNING} = \%kinds;
}

=pod

=over 4

=item $bool = $dialect->supports_limit

Returns true if the C<limit> option is set.

=item $sql = $dialect->limit_sql($limit, $offset, $ordered)

Returns the clause that limits a query's rows, in the form set by the
C<limit> option. Croaks if that option is not set.

    my $page = $db2->limit_sql(10, 20, 1);    # 'OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY'

=item $bool = $dialect->supports_savepoints

Returns the C<savepoints> option.

=item @sql = $dialect->release_savepoint_sql($name)

Returns nothing, since some databases have no C<RELEASE SAVEPOINT>. A savepoint
lasts until the transaction ends.

=item $bool = $dialect->supports_returning_insert

=item $bool = $dialect->supports_returning_update

=item $bool = $dialect->supports_returning_delete

These return true if the C<returning> option covers that kind of write.

=item $sql = $dialect->returning_write_sql($kind, $head, $tail, \@fields)

Returns the SQL of the write with C<RETURNING> at the end. If the C<returning>
option has a sub for this kind of write, returns the statement that the sub
builds.

=item ($parser, $formatter) = $dialect->datetime_format

Returns the C<datetime> class twice, once as the parser and once as the
formatter. Croaks if the option is not set.

    my $user_dates = DBIx::QuickORM::Dialect::Generic->new(datetime => 'DateTime::Format::Pg');
    my ($parser, $formatter) = $user_dates->datetime_format;    # ('DateTime::Format::Pg', 'DateTime::Format::Pg')

=back

=cut

sub release_savepoint_sql { () }

sub supports_temp_views       { 0 }
sub insert_rows_limit         { 1 }
sub init_session              { }
sub quote_char                { (ref($_[0]) ? $_[0]->{+QUOTE} : undef) // '"' }
sub supports_limit            { defined $_[0]->{+LIMIT}       ? 1 : 0 }
sub supports_savepoints       { $_[0]->{+SAVEPOINTS}          ? 1 : 0 }
sub supports_returning_insert { $_[0]->{+RETURNING}->{insert} ? 1 : 0 }
sub supports_returning_update { $_[0]->{+RETURNING}->{update} ? 1 : 0 }
sub supports_returning_delete { $_[0]->{+RETURNING}->{delete} ? 1 : 0 }

sub limit_sql {
    my $self = shift;
    my ($limit, $offset) = @_;
    my $form = $self->{+LIMIT} // croak $self->_needs('how to limit rows', "limit => 'limit' or limit => 'fetch'");
    return $form->(@_)                 if ref $form;
    return $self->SUPER::limit_sql(@_) if $form eq 'limit';
    return join ' ' => (defined($offset) ? "OFFSET $offset ROWS" : ()), (defined($limit) ? "FETCH NEXT $limit ROWS ONLY" : ());
}

sub returning_write_sql {
    my $self = shift;
    my ($kind, $head, $tail, $fields) = @_;
    my $form = $self->{+RETURNING}->{$kind};
    my $list = join(', ' => map { $self->quote_identifier($_) } @$fields);
    return ref($form) ? $form->("$head$tail", $list) : "$head$tail RETURNING $list";
}

sub datetime_format {
    my $self  = shift;
    my $class = $self->{+DATETIME} // croak $self->_needs('how the database writes dates', "datetime => 'DateTime::Format::...'");
    return ($class, $class);
}

sub _needs {
    my $self = shift;
    my ($what, $option) = @_;
    return "The " . $self->name . " dialect does not know $what. Pass $option to " . ref($self) . "->new()";
}

# Called on the class, before the dialect is built.
sub _server_facts {
    my $class = shift;
    my ($dbh) = @_;
    my $quote = $dbh->get_info(29);    # SQL_IDENTIFIER_QUOTE_CHAR, a space when the database quotes nothing
    return ($class->SUPER::_server_facts($dbh), quote => defined($quote) && $quote =~ m/\S/ ? $quote : undef);
}

sub read_server_version {
    my $class = shift;
    my ($dbh) = @_;
    return $class->version_number($dbh->get_info(18));    # SQL_DBMS_VER
}

=pod

=over 4

=item $count = $dialect->write_count($sth)

Returns C<rows()> from the statement handle. Croaks if the driver does not
know the count of an C<UPDATE> or C<DELETE>, since the ORM needs it to tell
whether a row was there. By then the statement has already run.

=item $id = $dialect->last_insert_id($dbh, $table, $field, $sth, \%table)

Returns C<last_insert_id()> from the database handle when the field holds
numbers. For any other field it returns undef, since some drivers return a
row number that is not the key. Override this method if your driver's value is
not always the key of the new row.

=back

=cut

sub write_count {
    my $self  = shift;
    my ($sth) = @_;
    my $count = $sth->rows;
    return $count if defined($count) && $count >= 0;
    return 1      if ($sth->{Statement} // '') =~ m/^\s*INSERT\b/i;    # one row each, and it did not fail
    croak "The statement ran, but the driver DBD::$sth->{Database}->{Driver}->{Name} did not report how many rows it wrote, which the ORM needs to know";
}

sub last_insert_id {
    my $self = shift;
    my (undef, undef, $field, undef, $t) = @_;
    return undef if $t && $t->{fields}->{$field}->{affinity} ne 'numeric';
    return $self->SUPER::last_insert_id(@_);
}

=pod

=head2 SCANNING

=over 4

=item $schema = $dialect->namespace($dbh)

Returns the name of the schema that holds your tables:

=over 4

=item * The C<schema> option, when you set it.

=item * The schema where the driver lists tables, when there is only one. The database's system schemas are ignored.

=item * An empty string, when the driver names no schema or finds no tables at all.

=back

Croaks if there are several schemas. Set the C<schema> option to choose one.

=item $key = $dialect->scan_cache_key($dbh, $namespace)

Returns a cache key that includes the class name, so this dialect never uses a
scan cached by another dialect. Returns undef if the handle names no database
or C<:memory:>, so the ORM scans it on every connection.

=item \%tables = $dialect->scan($dbh)

Returns the schema's tables and views, with their fields and keys. It reads
them through L<DBI>'s C<table_info()>, C<column_info()>,
C<primary_key_info()>, C<foreign_key_info()>, and C<statistics_info()>.
Croaks if the driver does not support C<table_info()> or C<column_info()>.

If it finds no tables, but the driver lists some in other schemas, it warns and
names those schemas. DBD::DB2 lists no tables until you set the C<schema> option.

    my $tables = $dialect->scan($dbh);
    my $pk     = $tables->{users}->{pk};    # ['id']

B<NOTES:>

=over 4

=item 1.

Scanning a large schema is slow, because the dialect makes four DBI calls for each table.

=item 2.

The scan finds each kind of key through its own method: C<primary_key_info()> for primary keys, C<foreign_key_info()> for foreign keys, and C<statistics_info()> for unique keys. If the driver does not support one of them, declare those keys in the ORM (L<DBIx::QuickORM::Manual::ScanOverrides>).

=item 3.

A unique index with a C<WHERE> clause is left out only when the driver reports the clause. If the driver does not, the scan lists the index as a unique key. Do not use that key in C<upsert()>.

=back

=back

=cut

# Schemas that belong to the database, in lower case.
my %SYSTEM_SCHEMA = map { $_ => 1 } qw/information_schema mysql performance_schema pg_catalog pg_toast sys syscat sysfun sysibm sysibmadm sysproc sysstat systools/;

sub namespace {
    my $self = shift;
    my ($dbh) = @_;
    return $self->{+SCHEMA} if defined $self->{+SCHEMA};

    my @names = $self->_schema_names($dbh, undef);
    return $names[0] // '' if @names < 2;
    croak "DBD::$dbh->{Driver}->{Name} lists tables in several schemas: " . join(', ' => @names) . '. Pass ' . $self->_schema_advice;
}

sub _schema_advice { "schema => \$name to " . ref($_[0]) . "->new(), and make it the session's current schema in your connect callback" }

# DBD::DB2 lists no tables until it is given a schema, so when a scan finds no tables, this looks again with '%'. It
# only suggests the schemas, since DBD::MariaDB takes '%' to mean every database on the server.
sub _warn_other_schemas {
    my $self  = shift;
    my ($dbh) = @_;
    my @other = eval {
        grep { length } $self->_schema_names($dbh, '%');
    } or return;    # a driver may refuse '%'
    carp "DBD::$dbh->{Driver}->{Name} lists no tables in the default schema, but it lists some in: " . join(', ' => @other) . '. If your tables are there, pass ' . $self->_schema_advice;
}

sub _schema_names {
    my $self = shift;
    my ($dbh, $schema) = @_;
    my %names = map       { ($_->{TABLE_SCHEM} // '') => 1 } @{$self->_table_rows($dbh, $schema)};
    my @names = sort grep { !$SYSTEM_SCHEMA{lc $_} } keys %names;
    return @names;
}

sub scan_cache_key {
    my $self = shift;
    my ($dbh, $namespace) = @_;
    return undef if ($dbh->{Name} // '') =~ m/^$|:memory:/;
    return join "\0" => ref($self), $self->SUPER::scan_cache_key(@_);
}

sub scan {
    my $self = shift;
    my ($dbh) = @_;

    my $schema = $self->namespace($dbh);
    $schema = undef unless length $schema;

    my (%tables, %unique, %fks);
    for my $row (@{$self->_table_rows($dbh, $schema)}) {
        next if defined($schema) && defined($row->{TABLE_SCHEM}) && $row->{TABLE_SCHEM} ne $schema;
        my $name = $row->{TABLE_NAME};
        my @at   = ($row->{TABLE_CAT}, $row->{TABLE_SCHEM}, $name);
        my $t    = $tables{$name} = {fields => $self->_scan_fields($dbh, @at), pk => undef, unique => [], fk => {}};
        if ($row->{TABLE_TYPE} =~ m/VIEW/i) {
            $t->{view}         = 1;
            $t->{materialized} = 1 if $row->{TABLE_TYPE} =~ m/MATERIALIZED/i;
            delete $_->{db_fills} for values %{$t->{fields}};    # a base table's default shows through a view
            next;
        }
        my $pk = $self->_info($dbh, primary_key_info => @at) // [];
        $t->{pk} = [map { $_->{COLUMN_NAME} } sort { $a->{KEY_SEQ} <=> $b->{KEY_SEQ} } @$pk] if @$pk;
        $unique{$name} = $self->_scan_unique($dbh, @at);
        $self->_scan_fks($dbh, \%fks, undef, undef, undef, @at);
    }
    $self->_warn_other_schemas($dbh) unless %tables || defined $schema;
    # DBD::DB2 lists foreign keys only for the table that they reference.
    unless (%fks) {
        $self->_scan_fks($dbh, \%fks, undef, $schema, $_, undef, undef, undef) for grep { !$tables{$_}->{view} } sort keys %tables;
    }

    $self->_add_unique(\%tables, \%unique);
    $self->_add_fks(\%tables, \%fks);
    return \%tables;
}

# Runs one of DBI's catalog methods. Returns its rows with upper-case keys, or undef if the driver does not support it.
sub _info {
    my $self = shift;
    my ($dbh, $method, @args) = @_;
    my $sth;
    unless (eval { $sth = $dbh->$method(@args); 1 }) {
        my $err = $@;
        return undef if ($dbh->state // '') =~ m/^(?:IM001|HYC00)\z/;    # ODBC: the driver does not support the function
        die $err;
    }
    return undef unless $sth;

    my $q = quotemeta $self->quote_char;
    my @rows;
    for my $row (@{$sth->fetchall_arrayref({})}) {
        my %row = map { uc($_) => $row->{$_} } keys %$row;

        # DBD::Pg returns a name that needs quoting with the quotes around it.
        for my $name (@row{grep { m/(?:NAME|SCHEM)\z/ && $_ ne 'TYPE_NAME' } keys %row}) {
            next unless defined($name) && $name =~ m/^$q(.+)$q\z/s;
            $name = $1 =~ s/$q$q/$self->quote_char/ger;
        }
        push @rows => \%row;
    }
    return \@rows;
}

# The tables and views, without the indexes, temporary tables, and system tables that some drivers list with them.
sub _table_rows {
    my $self = shift;
    my ($dbh, $schema) = @_;
    my $rows = $self->_info($dbh, table_info => undef, $schema, '%', undef) // croak $self->_cannot_scan($dbh, 'table_info');
    return [grep { $_->{TABLE_TYPE} =~ m/\b(?:TABLE|VIEW)\b/i && $_->{TABLE_TYPE} !~ m/\b(?:SYSTEM|TEMPORARY)\b/i } @$rows];
}

sub _cannot_scan {
    my $self = shift;
    my ($dbh, $method) = @_;
    return "DBD::$dbh->{Driver}->{Name} does not support $method(), so the " . $self->name . " dialect cannot scan the database. Use a subclass with a scan() of its own";
}

# DBI's type codes, for column types whose names the base dialect does not know.
my %CODE_AFFINITY = (
    (map { $_ => 'binary' } -2, -3, -4, 30),
    (map { $_ => 'numeric' } -7, -6, -5, 2 .. 8),
    16 => 'boolean',
);
my %CODE_TIME = (9 => 'date', 91 => 'date', 11 => 'timestamp', 93 => 'timestamp', 95 => 'timestamptz');

sub _scan_fields {
    my $self = shift;
    my ($dbh, @at) = @_;
    my %fields;
    for my $row (@{$self->_info($dbh, column_info => @at, '%') // croak $self->_cannot_scan($dbh, 'column_info')}) {
        # The schema and table are LIKE patterns, so a name with _ in it also matches others.
        next if $row->{TABLE_NAME} ne $at[2] || (defined($at[1]) && defined($row->{TABLE_SCHEM}) && $row->{TABLE_SCHEM} ne $at[1]);
        my $name    = $row->{COLUMN_NAME};
        my $type    = $self->_db_type($row);
        my $default = $row->{COLUMN_DEF};
        my $f       = $fields{$name} = {%{$self->field_facts($type, undef, defined($default) && uc($default) ne 'NULL')}, table => $at[2], name => $name};
        my $code    = $row->{DATA_TYPE} // next;
        $f->{affinity} = $CODE_AFFINITY{$code} if $CODE_AFFINITY{$code} && !defined $self->_known_affinity($type);
        # Some databases have a DATE that holds a time of day. The code says so, and the name does not.
        my $time = $CODE_TIME{$code} // next;
        $f->{time} = $time if !$f->{time} || $f->{time} eq 'date';
    }
    return \%fields;
}

# The column's type, with its size when the driver reports that apart from the name.
sub _db_type {
    my $self = shift;
    my ($row) = @_;
    my ($type, $size, $scale) = @{$row}{qw/TYPE_NAME COLUMN_SIZE DECIMAL_DIGITS/};
    $type //= '';
    return $type                                if !$size || $type =~ m/\(/;
    return "$type($size)"                       if $type           =~ m/char|binary/i;
    return "$type($size," . ($scale // 0) . ")" if $type           =~ m/^(?:dec|num)/i;
    return $type;
}

# Returns the unique keys of one table: key => [[$field], ...]. _add_unique() reads this structure.
sub _scan_unique {
    my $self = shift;
    my ($dbh, @at) = @_;
    my (%keys, %partial);
    for my $row (@{$self->_info($dbh, statistics_info => @at, 1, 1) // []}) {
        next                             if $row->{NON_UNIQUE} || !defined $row->{INDEX_NAME};    # a row about the table itself has no index name
        $partial{$row->{INDEX_NAME}} = 1 if defined $row->{FILTER_CONDITION};
        push @{$keys{$row->{INDEX_NAME}}} => [$row->{COLUMN_NAME}];
    }
    delete @keys{keys %partial};
    return \%keys;
}

# Adds the foreign keys from one foreign_key_info() call to $keys: table => key => [[$field, $other, $other_field], ...].
# DBI documents two sets of column names for that method, and drivers use either. Some leave the key unnamed, so a new
# key also starts when the sequence starts again.
sub _scan_fks {
    my $self = shift;
    my ($dbh, $keys, @args) = @_;
    my $last;
    my $n = 0;
    for my $row (@{$self->_info($dbh, foreign_key_info => @args) // []}) {
        my $other = $row->{PKTABLE_NAME} // $row->{UK_TABLE_NAME}    // next;    # MySQL also lists the table's own keys
        my $seq   = $row->{KEY_SEQ}      // $row->{ORDINAL_POSITION} // 1;
        $n++ if !defined($last) || $seq <= $last;
        $last = $seq;

        # a table in another schema is not in the map
        my @in = grep { defined } $row->{PKTABLE_SCHEM} // $row->{UK_TABLE_SCHEM}, $row->{FKTABLE_SCHEM} // $row->{FK_TABLE_SCHEM};
        next if @in == 2 && $in[0] ne $in[1];

        my $table = $row->{FKTABLE_NAME} // $row->{FK_TABLE_NAME} // next;
        push @{$keys->{$table}->{$row->{FK_NAME} // "unnamed $other $n"}} => [$row->{FKCOLUMN_NAME} // $row->{FK_COLUMN_NAME}, $other, $row->{PKCOLUMN_NAME} // $row->{UK_COLUMN_NAME}];
    }
    return;
}

=pod

=head2 SCHEMA BUILDING

=over 4

=item $dialect->create_table_sql(...)

=item $dialect->create_table_as_sql(...)

=item $dialect->create_view_sql(...)

=item $dialect->scan_temp(...)

These croak. Column types and table syntax differ too much between databases,
so create your tables and views with your own SQL.

=back

=cut

for my $method (qw/create_table_sql create_table_as_sql create_view_sql scan_temp/) {
    no strict 'refs';
    *{$method} = sub { croak "The " . $_[0]->name . " dialect cannot create tables or views, since their SQL differs between databases. Create them with your own SQL" };
}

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
