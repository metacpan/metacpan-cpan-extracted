package DBIx::QuickORM::ORM;
use strict;
use warnings;

our $VERSION = '0.000033';

use Carp qw/croak/;

use DBIx::QuickORM::DSL();
use DBIx::QuickORM::Dialect();

use parent 'DBIx::QuickORM';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::ORM - Base class for an ORM defined as classes.

=head1 DESCRIPTION

The C<orm> block of L<DBIx::QuickORM::DSL> makes its package a subclass of
this one. C<new> gathers what the C<orm> block and the table classes collected
into arguments for L<DBIx::QuickORM's C<new>|DBIx::QuickORM/"PUBLIC METHODS">,
then constructs the ORM with them.

The table classes are the modules directly under the ORM class's namespace
(C<My::ORM::*> for C<My::ORM>), found in C<@INC>. Every module there is
loaded, and those with a C<table> block are used. The C<tables> keyword
replaces that search with another namespace or a list of classes. A table
that needs nothing adjusted needs no class.

=head1 SYNOPSIS

    package My::ORM;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        retain_cache 1;
    };

    package main;

    my $orm = My::ORM->new(
        dbh   => $dbh,
        types => {users => {prefs => undef}},
    );

The schema building examples below use an ORM class whose table classes
define their tables (see L<DBIx::QuickORM::DSL/":schema">). Each is a file
of its own. Their identity columns need PostgreSQL 10 or later.
F<lib/My/Shop.pm>:

    package My::Shop;
    use DBIx::QuickORM::DSL qw/:orm enum/;

    enum status => [qw/open shipped/];

    orm { };

    1;

And F<lib/My/Shop/Orders.pm>:

    package My::Shop::Orders;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'orders' };

    schema {
        column 'id'     => sub { db_type 'integer'; primary_key; identity };
        column 'status' => sub { enum 'status'; not_null; default 'open' };
        column 'total'  => {
            db_type => 'numeric(10,2)',
            check   => \'total >= 0',
        };
    };

    1;

And F<lib/My/Shop/Customers.pm>:

    package My::Shop::Customers;
    use DBIx::QuickORM::DSL qw/:table :schema/;

    table { name 'customers' };

    schema {
        column 'id'   => sub { db_type 'integer'; primary_key; identity };
        column 'name' => sub { db_type 'text'; not_null };
    };

    1;

=head1 PUBLIC METHODS

=over 4

=item $orm = My::ORM->new(%args)

=item $orm = My::ORM->new(\%args)

Constructs the ORM from the collected specs and C<%args>, which takes the
arguments of L<DBIx::QuickORM's C<new>|DBIx::QuickORM/"PUBLIC METHODS">, and
one more:

=over 4

=item deploy => 1

Creates the schema the table classes define (see C<build_schema>) on the
connection's first handle, then scans the database as usual, never reusing
a scan from before:

    # A new, empty database: creates the status enum type, then the tables,
    # then scans as usual.
    my $orm = My::Shop->new(
        credentials => \%credentials,
        deploy      => 1,
    );

    my $order = $orm->insert(orders => {total => 5});    # status 'open', the default

It assumes none of the schema exists, and a failing statement croaks.

=back

Precedence, lowest to highest: the C<orm> block's keywords, its C<override>,
the table classes, then C<%args>. C<time_zone> and its alias C<tz> count as
one argument, so either spelling in C<%args> beats either in C<override>.

C<types> merge per field and C<fks> per target table: a higher source's
entry for a field (or target table) replaces the lower one's, and the rest
stay:

    package My::Blog;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        retain_cache 0;
        override(retain_cache => 1);                      # beats the keyword
        override(types => {users => {prefs => undef}});
    };

    package main;

    my $orm = My::Blog->new(
        dbh   => $dbh,
        types => {users => {created => undef}},    # merges with prefs per field
    );

    # retain_cache is 1. types merge per field: override's users.prefs entry
    # and new's users.created entry both apply, so neither field has a type.

C<omit>, C<default_fields>, and C<row_classes> apply per table: a higher
source's entry for a table replaces the lower one's entry for that table
whole. C<omit> and C<default_fields> count as one setting there, so a higher
source's C<omit> for a table also drops a lower one's C<default_fields> for
it, and the other way around.

Croaks when:

=over 4

=item *

The class has no C<orm> block of its own. Specs are not inherited, so a
subclass of an ORM class needs its own.

=item *

Two table classes name one table.

=item *

A C<view> class names a table, or a C<table> class a view.

=item *

A table class names a table the database does not have, unless the table is
elective (its C<table> block says C<elective>, or C<elective> in C<new> or
C<override> names it). Elective names from every source add up.

=item *

C<tables> lists a class without a C<table> block.

=back

=back

=cut

my %TABLE_ARG = (
    omit           => 'omit',
    default_fields => 'default_fields',
    types          => 'types',
    fks            => 'fks',
    pks            => 'pks',
    row_class      => 'row_classes',
);

my %PER_TABLE = map { $_ => 1 } values %TABLE_ARG;
my %PER_ENTRY = (types => 1, fks => 1);

sub new {
    my $class = shift;
    my %args  = @_ == 1 && ref($_[0]) eq 'HASH' ? %{$_[0]} : @_;

    my $spec = DBIx::QuickORM::DSL->orm_spec($class) or croak "$class has no orm block; DBIx::QuickORM::ORM specs are not inherited";

    my %orm      = %$spec;
    my $tables   = delete $orm{tables};
    my $override = {%{delete($orm{override}) // {}}};    # a copy: the spec's own hash stays as declared

    my ($from_tables, $claimed, $elective, $kind) = $class->_table_args($tables);

    # Elective tables add up from every source. An offline map also lacks the tables it cannot map (given as
    # SQL, or with no schema, and while views are built from handles, those not built yet).
    my %elective = map { $_ => 1 } @$elective, @{delete($override->{elective}) // []}, @{$args{elective} // []};
    if (my $offline = $args{_offline}) {
        $elective{$_} = 1 for grep { !$offline->{db_map}->table($_) } keys %$claimed;
    }
    $args{elective} = [sort keys %elective] if %elective;
    if (delete $args{deploy}) {
        my @classes = $class->_table_classes($tables);
        $args{_build_schema} = sub {
            my ($dbh) = @_;
            my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);
            $class->_run_statements($dbh, $class->_build_statements($dialect, \@classes));
        };
    }
    my $self = $class->SUPER::new($class->_merge({%orm, %$override}, $from_tables, \%args), caller => [caller]);

    for my $table (sort keys %$claimed) {
        my $record = $self->db_map->table($table);
        unless ($record) {
            next if $elective{$table};
            croak "$claimed->{$table} names the table '$table', which is not in the database map";
        }
        my $is = $record->{view} ? 'view' : 'table';
        next if $is eq $kind->{$table};
        croak "$claimed->{$table} names '$table' with a '$kind->{$table}' block, but it is a $is: use a '$is' block (import :$is)";
    }

    return $self;
}

=pod

=over 4

=item $sql = My::ORM->build_sql(dialect => $name, version => $version, tables => \@tables, pretty => $bool)

=item @sql = My::ORM->build_sql(...)

The SQL that creates the schema the table classes define, with no database:
one string of statements, or the statements in list context.

    # One string: CREATE TYPE "status" ..., then the two CREATE TABLEs
    my $sql = My::Shop->build_sql(
        dialect => 'postgresql',
        pretty  => 1,
    );

    # One statement each, for MariaDB 10.6
    my @sql = My::Shop->build_sql(
        dialect => 'mariadb',
        version => '10.6',
    );

    # Only the orders table, and the enum it uses: no customers
    my $orders = My::Shop->build_sql(
        dialect => 'postgresql',
        tables  => ['orders'],
    );

C<dialect> is required: C<postgresql>, C<mysql>, C<mariadb>, C<sqlite>, or
C<duckdb>.

C<version> is the server version to write for, such as C<'10.6'>. Without
it, the newest is assumed.

C<tables> limits it to those tables, by name. The named enums the tables
use come before the tables, so the output still creates them.

C<pretty> makes the SQL easy to read: each table's columns and constraints
on lines of their own, and in the string a blank line between groups (the
statements before the tables, each table, each view, and the SQL after).

=item $sql = My::ORM->enum_sql(dialect => $name, version => $version)

=item @sql = My::ORM->enum_sql(...)

The statements that create the named enums the ORM's columns use, as
C<build_sql> gives them: C<CREATE TYPE> on PostgreSQL and DuckDB, and none
on MySQL, MariaDB, and SQLite, whose enums are written into the column:
an C<ENUM(...)> column type on MySQL and MariaDB, a C<text> column with a
C<CHECK> on SQLite. One-off enums belong to their tables, so they are left
out.

    my $sql  = My::Shop->enum_sql(dialect => 'postgresql');    # CREATE TYPE "status" AS ENUM ('open', 'shipped');
    my @none = My::Shop->enum_sql(dialect => 'sqlite');        # (): the column is text with CHECK ("status" IN (...))

=item My::ORM->build_schema(%connection)

Creates the schema on the database a C<new> connection form names (C<dbh>,
C<connect>, or C<credentials>), without making an ORM. C<new> does the same
before scanning when given C<< deploy => 1 >>:

    My::Shop->build_schema(credentials => \%credentials);

    my $orm = My::Shop->new(credentials => \%credentials);    # the usual scan finds orders

It assumes none of the schema exists, and a failing statement croaks,
leaving what was created before it.

=back

=cut

=pod

=over 4

=item $orm = My::ORM->offline(dialect => $name, version => $version)

An ORM with no database, so no connection and no scan: its map is the one
the schema definitions describe. Handles build their SQL, and anything that
would send a query croaks.
C<dialect> and C<version> are as C<build_sql> takes them. For generating
SQL, tests, and checking definitions.

    my $orm = My::Shop->offline(dialect => 'postgresql');

    my $pk = $orm->db_map->pk('orders');    # ['id']

    # A query croaks: an offline ORM has no database.
    my $ok = eval { $orm->handle('orders')->count; 1 };    # false

Tables and views given as SQL, and tables whose class has no C<schema>, are
not in its map: a handle on one croaks, saying to define it with a
C<schema> block. Its map differs from a scan
only in what the database would write differently, such as the spelling
of column types.

=item $map = My::ORM->db_map_from_schema(dialect => $name, version => $version)

That ORM's map, a L<DBIx::QuickORM::Map>, after the usual setup.

    my $map   = My::Shop->db_map_from_schema(dialect => 'postgresql');
    my $field = $map->field(orders => 'total');    # {type => 'numeric', ...}

=back

=cut

my %OFFLINE_ARGS = map { $_ => 1 } qw/dialect version/;

sub offline {
    my $class = shift;
    my $frame = [caller];
    my $orm;
    eval { $orm = $class->_offline("$class->offline()", @_); 1 } or DBIx::QuickORM::_rethrow_at($frame, "$class->offline()", $@);
    return $orm;
}

sub db_map_from_schema {
    my $class = shift;
    my $frame = [caller];
    my $map;
    eval { $map = $class->_offline("$class->db_map_from_schema()", @_)->db_map; 1 } or DBIx::QuickORM::_rethrow_at($frame, "$class->db_map_from_schema()", $@);
    return $map;
}

sub _offline {
    my $class = shift;
    my ($what, %args) = @_;
    my @bad = sort grep { !$OFFLINE_ARGS{$_} } keys %args;
    croak "$what got unknown argument(s): " . join(', ' => @bad) if @bad;
    croak "$what needs the 'dialect'" unless defined $args{dialect};

    my $spec    = DBIx::QuickORM::DSL->orm_spec($class) or croak "$class has no orm block";
    my $dialect = DBIx::QuickORM::Dialect->for_name($args{dialect}, $args{version});
    my $build   = $class->_schema_process($dialect, [$class->_table_classes($spec->{tables})]);
    my $tables  = $build->map_tables;

    # What the map lacks: tables and views given as SQL, and tables with a table class but no schema.
    my %raw = map { $_->{name} => 'sql' } grep { !$tables->{$_->{name}} } @{$build->tables};
    for my $table_class ($class->_table_classes($spec->{tables})) {
        my $name = DBIx::QuickORM::DSL->table_spec($table_class)->{name};
        $raw{$name} //= 'none' unless $tables->{$name};
    }

    require DBIx::QuickORM::Map;
    return $class->new(_offline => {dialect => $dialect, db_map => DBIx::QuickORM::Map->new(tables => $tables), raw_tables => \%raw});
}

my %BUILD_SQL_ARGS = map { $_ => 1 } qw/dialect version tables pretty/;

sub build_sql {
    my $class = shift;
    my $frame = [caller];
    my $list  = wantarray;    # an eval block has its own context
    my @out;
    eval { @out = $class->_build_sql($list, @_); 1 } or DBIx::QuickORM::_rethrow_at($frame, "$class->build_sql()", $@);
    return $list ? @out : $out[0];
}

sub _build_sql {
    my $class = shift;
    my ($list, %args) = @_;
    my @bad = sort grep { !$BUILD_SQL_ARGS{$_} } keys %args;
    croak "build_sql() got unknown argument(s): " . join(', ' => @bad) if @bad;
    croak "build_sql() needs the 'dialect' to write for" unless defined $args{dialect};

    my $spec    = DBIx::QuickORM::DSL->orm_spec($class) or croak "$class has no orm block";
    my $dialect = DBIx::QuickORM::Dialect->for_name($args{dialect}, $args{version});
    my $build   = $class->_schema_process($dialect, [$class->_table_classes($spec->{tables})], $args{tables}, pretty => $args{pretty});
    my @groups  = $build->groups;
    return map { @$_ } @groups if $list;
    return join(
        $args{pretty} ? "\n" : '' => map {
            join '' => map { "$_;\n" }
                @$_
        } @groups
    );
}

my %ENUM_SQL_ARGS = map { $_ => 1 } qw/dialect version/;

sub enum_sql {
    my $class = shift;
    my $frame = [caller];
    my $list  = wantarray;    # an eval block has its own context
    my @out;
    eval { @out = $class->_enum_sql($list, @_); 1 } or DBIx::QuickORM::_rethrow_at($frame, "$class->enum_sql()", $@);
    return $list ? @out : $out[0];
}

sub _enum_sql {
    my $class = shift;
    my ($list, %args) = @_;
    my @bad = sort grep { !$ENUM_SQL_ARGS{$_} } keys %args;
    croak "enum_sql() got unknown argument(s): " . join(', ' => @bad) if @bad;
    croak "enum_sql() needs the 'dialect' to write for" unless defined $args{dialect};

    my $spec    = DBIx::QuickORM::DSL->orm_spec($class) or croak "$class has no orm block";
    my $dialect = DBIx::QuickORM::Dialect->for_name($args{dialect}, $args{version});
    my @sql     = $class->_schema_process($dialect, [$class->_table_classes($spec->{tables})])->enum_statements;
    return @sql if $list;
    return join '' => map { "$_;\n" } @sql;
}

my %CONNECT_ARGS = map { $_ => 1 } qw/dbh connect credentials/;

sub build_schema {
    my $class = shift;
    my $frame = [caller];
    eval { $class->_build_schema(@_); 1 } or DBIx::QuickORM::_rethrow_at($frame, "$class->build_schema()", $@);
    return;
}

sub _build_schema {
    my $class = shift;
    my %args  = @_;
    my @bad   = sort grep { !$CONNECT_ARGS{$_} } keys %args;
    croak "build_schema() takes only a connection form (dbh, connect, or credentials), got: " . join(', ' => @bad) if @bad;

    my $spec        = DBIx::QuickORM::DSL->orm_spec($class) or croak "$class has no orm block";
    my ($connector) = $class->_connector_for({%args});
    my $dbh         = $connector->();
    $class->_run_statements($dbh, $class->_build_statements(DBIx::QuickORM::Dialect->for_dbh($dbh), [$class->_table_classes($spec->{tables})]));
    return;
}

=head1 PRIVATE METHODS

=over 4

=item (\%args, \%claimed, \@elective, \%kind) = $class->_table_args($tables)

The table classes' C<new> arguments, which class named each table, the
tables marked C<elective>, and whether each class's block was C<table> or
C<view>.

=back

=cut

sub _table_args {
    my $class = shift;
    my ($tables) = @_;

    my (%args, %claimed, @elective, %kind);
    for my $table_class ($class->_table_classes($tables)) {
        my $spec = DBIx::QuickORM::DSL->table_spec($table_class);
        my $name = $spec->{name};

        croak "Both $claimed{$name} and $table_class name the table '$name'" if $claimed{$name};
        $claimed{$name} = $table_class;
        push @elective => $name if $spec->{elective};
        $kind{$name} = $spec->{kind} // 'table';

        for my $key (keys %TABLE_ARG) {
            $args{$TABLE_ARG{$key}}->{$name} = $spec->{$key} if exists $spec->{$key};
        }
    }

    return (\%args, \%claimed, \@elective, \%kind);
}

=pod

=over 4

=item @classes = $class->_table_classes($tables)

The table classes: those listed, or those found under a namespace (the class's
own unless C<$tables> names another). Loads each class it looks at.

=back

=cut

sub _table_classes {
    my $class = shift;
    my ($tables) = @_;

    if (ref($tables) eq 'ARRAY') {
        for my $table_class (@$tables) {
            $class->load_class("'tables' lists $table_class, which", $table_class) unless DBIx::QuickORM::DSL->table_spec($table_class);
            croak "'tables' lists $table_class, which has no 'table' block"        unless DBIx::QuickORM::DSL->table_spec($table_class);
        }
        return @$tables;
    }

    my $namespace = $tables // $class;
    croak "'tables' must be a namespace or an arrayref of class names" if ref($namespace) || !length($namespace);

    (my $dir = $namespace) =~ s{::}{/}g;
    my %found;
    for my $inc (grep { !ref($_) } @INC) {
        opendir(my $dh, "$inc/$dir") or next;
        $found{"${namespace}::$_"} = 1 for map { m/^(\w+)\.pm$/ ? $1 : () } readdir($dh);
    }

    my @classes = sort keys %found;
    $class->load_class("The table class '$_'", $_) for @classes;
    return grep { DBIx::QuickORM::DSL->table_spec($_) } @classes;
}

=pod

=over 4

=item $orm = $class->_offline($what, %args)

The work of C<offline> and C<db_map_from_schema> (C<$what> names the
method in errors).

=item $build = $class->_schema_process($dialect, \@table_classes, \@only, pretty => $bool)

=item @sql = $class->_build_statements($dialect, \@table_classes, \@only)

Croaks for a table class that gives an undef entry for a dialect but is not
C<elective>. The L<DBIx::QuickORM::Process::BuildSchema> for, and the schema
building statements of, the ORM's own C<schema> block and the
table classes that define a schema, through
L<DBIx::QuickORM::Process::BuildSchema>, the tables limited to those in
C<@only> when given. Croaks when there is no schema at all, and for a name in
C<@only> no table class defines.

=item @sql = $class->_build_sql($list, %args)

=item @sql = $class->_enum_sql($list, %args)

=item $class->_build_schema(%args)

The work of C<build_sql> and C<enum_sql> (C<$list> true for list context)
and C<build_schema>, which run it so any error also names the caller's line.

=item $class->_run_statements($dbh, @sql)

Runs each statement on the handle, in order, then empties the scan cache
(even when a statement fails), so no connection reuses a scan from before.
A failure dies naming the statement, since drivers do not reliably say.

=item %args = $class->_merge(\%lowest, ..., \%highest)

Merges argument sets, a higher one replacing a lower one's argument, or for
the per-table arguments its entry for each table it names. C<types> and
C<fks> go one level deeper: per field and per target table. A table named in a
higher set's C<omit> or C<default_fields> loses its entries in both from the
lower sets. C<time_zone> and its alias C<tz> count as one argument.

=back

=cut

sub _build_statements {
    my $class = shift;
    return $class->_schema_process(@_)->statements;
}

sub _schema_process {
    my $class = shift;
    my ($dialect, $table_classes, $only, %opts) = @_;
    my @tables;
    for my $table_class (@$table_classes) {
        my $schema  = DBIx::QuickORM::DSL->table_schema($table_class) or next;
        my $entries = $schema->{raw} // ($schema->{view} ? $schema->{view}->{entries} : []);
        my @skips   = sort map {
            my $e = $_;
            grep { !defined $e->{sql}->{$_} } keys %{$e->{sql}}
        } @$entries;
        croak "$table_class gives " . join(', ' => map { "$_ => undef" } @skips) . ", which builds without its table there, so its table block must say 'elective'"
            if @skips && !DBIx::QuickORM::DSL->table_spec($table_class)->{elective};
        push @tables => $schema;
    }
    my $orm = DBIx::QuickORM::DSL->orm_schema($class);
    croak "$class has no schema: no 'schema' block in its orm block, and no table class with a 'schema' block or 'schema_sql'" unless @tables || $orm;
    if ($only) {
        my %have = map { $_->{name} => 1 } @tables;
        $have{$_} or croak "build_sql() lists the table '$_', which no table class of $class defines a schema for" for @$only;
        my %want = map { $_ => 1 } @$only;
        @tables = grep { $want{$_->{name}} } @tables;
    }
    require DBIx::QuickORM::Process::BuildSchema;
    return DBIx::QuickORM::Process::BuildSchema->new(dialect => $dialect, tables => \@tables, types => $class, namespace => $class, orm => $orm, pretty => $opts{pretty});
}

sub _run_statements {
    my $class = shift;
    my ($dbh, @sql) = @_;
    # The error is rethrown below, naming the statement: DBI printing it too only doubles it.
    local $dbh->{PrintError} = 0;
    local $dbh->{RaiseError} = 1;
    # Even a failed build may have created some tables.
    my $failed;
    my $ok = eval {
        for my $sql (@sql) {
            $failed = $sql;
            $dbh->do($sql);
        }
        1;
    };
    my $err = $@;
    require DBIx::QuickORM::Connection;
    DBIx::QuickORM::Connection->_forget_scans;
    return   if $ok;
    die $err if ref $err;
    chomp($err);
    # Drivers do not reliably name the statement, and the SQL may be the user's own (raw index SQL, using, schema_sql).
    die "Building the schema failed on this statement:\n$failed\n$err\n";
}

sub _merge {
    my $class = shift;

    my %merged;
    for my $args (@_) {
        delete @merged{qw/time_zone tz/} if grep { exists $args->{$_} } qw/time_zone tz/;

        my @named = map { ref($args->{$_}) eq 'HASH' ? keys %{$args->{$_}} : () } qw/omit default_fields/;
        for my $key (grep { ref($merged{$_}) eq 'HASH' } qw/omit default_fields/) {
            my %kept = %{$merged{$key}};
            delete @kept{@named};
            $merged{$key} = \%kept;
        }

        for my $key (keys %$args) {
            my ($have, $new) = ($merged{$key}, $args->{$key});
            unless ($PER_TABLE{$key} && ref($have) eq 'HASH' && ref($new) eq 'HASH') { $merged{$key} = $new; next }

            my %both = (%$have, %$new);
            if ($PER_ENTRY{$key}) {
                for my $table (grep { ref($have->{$_}) eq 'HASH' && ref($new->{$_}) eq 'HASH' } keys %$new) {
                    $both{$table} = {%{$have->{$table}}, %{$new->{$table}}};
                }
            }
            $merged{$key} = \%both;
        }
    }

    return %merged;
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
