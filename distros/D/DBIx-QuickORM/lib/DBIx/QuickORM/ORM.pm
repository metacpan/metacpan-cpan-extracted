package DBIx::QuickORM::ORM;
use strict;
use warnings;

our $VERSION = '0.000041';

use Carp qw/croak/;

use DBIx::QuickORM::DSL();
use DBIx::QuickORM::Dialect();
use DBIx::QuickORM::Util qw/rethrow_at load_class/;

use parent 'DBIx::QuickORM';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::ORM - Base class for an ORM defined as classes.

=head1 DESCRIPTION

This is the base class of every ORM class. The C<orm> block of
L<DBIx::QuickORM::DSL> makes its package a subclass of it. C<new()> returns an
ORM built from the settings in the class's blocks. The other class methods
build the schema described by those blocks.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses. C<My::ORM> is the class it defines.

    my $orm = My::ORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
    );

    my $sql = My::ORM->build_sql(dialect => 'postgresql', pretty => 1);

For more details see L<DBIx::QuickORM::Manual::OrmClasses> and
L<DBIx::QuickORM::Manual::SchemaBuilding>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $orm = My::ORM->new(%args)

=item $orm = My::ORM->new(\%args)

Builds the ORM from the class's blocks and C<%args>.

B<Arguments:>

=over 4

=item 1.

%args - Optional: Any argument accepted by C<new()> in L<DBIx::QuickORM>.

=back

=over 4

=item * build_schema => $bool - Optional: Creates the schema first, then scans the database.

=back

    my $orm = My::ORM->new(
        dbh   => $dbh,
        types => {users => {prefs => undef}},    # prefs stays JSON text
    );

Creating the schema on a new, empty database:

    my $orm = My::ORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        build_schema => 1,
    );

B<NOTES:>

=over 4

=item 1.

Arguments apply in this order, each overriding the ones before it: the C<orm> block's keywords, then C<override>, then the tables, then C<%args>.

=item 2.

C<types> merges per field, C<fks> merges per target table, and C<column_types> merges per common name.

=item 3.

For C<omit>, C<default_fields>, C<pks>, and C<row_classes>, a later value for a table replaces the earlier value for that table. C<omit> and C<default_fields> are treated as one argument here, so setting either one for a table replaces both.

=item 4.

C<read_back> merges per key, where the keys are C<-default> and each table name. A plain mode counts as C<< {'-default' => $mode} >>, so it leaves the tables' own modes in place.

=item 5.

C<time_zone> and C<tz> count as one argument.

=item 6.

C<build_schema> assumes that no part of the schema exists yet. Croaks if a statement fails.

=item 7.

Croaks if the class has no C<orm> block of its own. A subclass does not inherit its parent's specs.

=item 8.

Croaks when a declared table is missing from the database, unless it is elective.

=item 9.

Croaks if you give a C<view> block the name of a table, or give a C<table> block the name of a view.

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
    read_back      => 'read_back',
);

my %PER_TABLE = map { $_ => 1 } values %TABLE_ARG;
my %DEFAULTS  = (read_back => 1);             # a plain mode is the -default
my %PER_ENTRY = (types     => 1, fks => 1);

# The arguments merged by table, plus column_types, merged by common name.
my %MERGED = (%PER_TABLE, column_types => 1);

sub new {
    my $class = shift;
    my %args  = @_ == 1 && ref($_[0]) eq 'HASH' ? %{$_[0]} : @_;
    my $frame = delete($args{caller}) // [caller];

    my $spec = DBIx::QuickORM::DSL->orm_spec($class) or croak "$class has no orm block. DBIx::QuickORM::ORM specs are not inherited";

    my %orm      = %$spec;
    my $tables   = delete $orm{tables};
    my $override = {%{delete($orm{override}) // {}}};    # a copy: the spec's own hash stays as declared

    my ($from_tables, $claimed, $elective, $kind, $ids) = $class->_table_args($tables);

    # Elective tables are collected from every source. An offline map has no entry for some tables, and those are
    # elective too: tables given as SQL, tables with no schema, and views built from handles that are not built yet.
    my %elective = map { $_ => 1 } @$elective, @{delete($override->{elective}) // []}, @{$args{elective} // []};
    if (my $offline = $args{_offline}) {
        $elective{$_} = 1 for grep { !$offline->{db_map}->table($_) } keys %$claimed;
    }
    $args{elective} = [sort keys %elective] if %elective;
    # deploy is the name v0.000037 shipped, kept as an alias
    my $build = delete $args{deploy};
    $build = 1 if delete $args{build_schema};
    my @classes = @$ids;
    # Returns the types that the table classes' columns declare, as {table => {column => type}}. This is a code
    # reference because reading them runs the schema blocks, which must wait until the ORM sets up its map.
    $args{_declared_types} = sub {
        my %types;
        for my $schema (map { DBIx::QuickORM::DSL->table_schema($_) // () } @classes) {
            $types{$schema->{name}}->{$_->{name}} = $_->{type} for grep { defined($_->{type}) && !exists($_->{sql}) } @{$schema->{spec} ? $schema->{spec}->{columns} : []};
        }
        return \%types;
    };
    if ($build) {
        # The dialect is built from the settings the connection gets, so both use the same one.
        $args{_build_schema} = sub {
            my ($dbh, $orm, $settings) = @_;
            my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh, $settings->{dialect});
            $class->_run_statements($dbh, $dialect, $class->_build_statements($dialect, \@classes, undef, column_types => $orm->column_types));
        };
    }
    # Checks that each table claimed by the classes is in the map, declared with the right kind (table or view). The ORM
    # calls this sub once it has a map: in new(), or at the first connect() when new() got connect_to => undef.
    $args{_check_map} = sub {
        my ($map) = @_;
        for my $table (sort keys %$claimed) {
            my $record = $map->table_ref($table);
            unless ($record) {
                next if $elective{$table};
                croak "$claimed->{$table} names the table '$table', which is not in the database map";
            }
            my $is = $record->{view} ? 'view' : 'table';
            next if $is eq $kind->{$table};
            croak "$claimed->{$table} declares '$table' with '$kind->{$table}', but it is a $is. Declare it with '$is'";
        }
    };

    return $class->SUPER::new($class->_merge(\%orm, $override, $from_tables, \%args), caller => $frame);
}

=pod

=over 4

=item $orm = My::ORM->offline(dialect => $name)

=item $orm = My::ORM->offline(dialect => $name, version => $version)

Returns an ORM with no database. Its map is built from the schema defined
by the class. Handles still build SQL, but anything that would send a
query croaks.

B<Arguments:>

=over 4

=item * dialect => $name - Required: A dialect name, such as C<postgresql> (one of the one-database keys in L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>), or your own dialect as a class name or object.

=item * version => $version - Optional: The server version to write for. Defaults to the newest.

=back

    my $orm = My::ORM->offline(dialect => 'postgresql');

    my $pk = $orm->db_map->pk('users');    # ['id']

B<NOTES:>

=over 4

=item 1.

Tables and views given as SQL, or with no schema, are not in the map. C<handle()> croaks for such a table or view.

=back

=item $map = My::ORM->db_map_from_schema(dialect => $name)

=item $map = My::ORM->db_map_from_schema(dialect => $name, version => $version)

Returns the L<DBIx::QuickORM::Map> built from the class's schema, for the
dialect you name. The default C<version> is the newest server version.

    my $map   = My::ORM->db_map_from_schema(dialect => 'postgresql');
    my $field = $map->field(users => 'email');    # {type => 'varchar', ...}

=back

=cut

my %OFFLINE_ARGS = map { $_ => 1 } qw/dialect version/;

sub offline {
    my $class = shift;
    my $frame = [caller];
    my $orm;
    eval { $orm = $class->_offline("$class->offline()", @_); 1 } or rethrow_at($frame, "$class->offline()", $@);
    return $orm;
}

sub db_map_from_schema {
    my $class = shift;
    my $frame = [caller];
    my $map;
    eval { $map = $class->_offline("$class->db_map_from_schema()", @_)->db_map; 1 } or rethrow_at($frame, "$class->db_map_from_schema()", $@);
    return $map;
}

sub _offline {
    my $class = shift;
    my ($what, %args) = @_;
    my @bad = sort grep { !$OFFLINE_ARGS{$_} } keys %args;
    croak "$what got unknown argument(s): " . join(', ' => @bad) if @bad;
    croak "$what needs the 'dialect'" unless defined $args{dialect};

    my $spec    = DBIx::QuickORM::DSL->orm_spec($class) or croak "$class has no orm block";
    my %given   = $class->_spec_args;
    my $dialect = DBIx::QuickORM::Dialect->for_name($args{dialect}, $args{version});
    my $build   = $class->_schema_process($dialect, [$class->_table_ids($spec->{tables})], undef, column_types => $given{column_types});
    my $tables  = $build->map_tables;

    # Find the tables and views missing from the map: those given as SQL, and tables with a table class but no schema.
    my %raw = map { $_->{name} => 'sql' } grep { !$tables->{$_->{name}} } @{$build->tables};
    for my $table_class ($class->_table_ids($spec->{tables})) {
        my $name = DBIx::QuickORM::DSL->table_spec($table_class)->{name};
        $raw{$name} //= 'none' unless $tables->{$name};
    }

    require DBIx::QuickORM::Map;
    return $class->new(_offline => {dialect => $dialect, db_map => DBIx::QuickORM::Map->new(tables => $tables), raw_tables => \%raw});
}

=pod

=over 4

=item $sql = My::ORM->build_sql(dialect => $name)

=item @sql = My::ORM->build_sql(dialect => $name)

=item $sql = My::ORM->build_sql(dialect => $name, version => $version, tables => \@tables, pretty => $bool)

Returns the SQL that creates the schema, without a database. In scalar
context it returns one string of statements. In list context it returns
one statement per element.

B<Arguments:>

=over 4

=item * dialect => $name - Required: A dialect name, such as C<postgresql> (one of the one-database keys in L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>), or your own dialect as a class name or object.

=item * version => $version - Optional: The server version to write for. Defaults to the newest.

=item * tables => \@tables - Optional: Builds only these tables, and the named enums they use.

=item * pretty => $bool - Optional: Writes each column and constraint on its own line, with a blank line between tables and before each statement that spans lines.

=back

    my $sql = My::ORM->build_sql(dialect => 'postgresql', pretty => 1);

    my @sql = My::ORM->build_sql(dialect => 'mariadb', version => '10.6');    # one statement each

    my $posts = My::ORM->build_sql(dialect => 'postgresql', tables => ['posts']);    # and the post_status enum

=back

=cut

my %BUILD_SQL_ARGS = map { $_ => 1 } qw/dialect version tables pretty/;

sub build_sql {
    my $class = shift;
    my $frame = [caller];
    my $list  = wantarray;    # an eval block has its own context
    my @out;
    eval { @out = $class->_build_sql($list, @_); 1 } or rethrow_at($frame, "$class->build_sql()", $@);
    return $list ? @out : $out[0];
}

sub _build_sql {
    my $class = shift;
    my ($list, %args) = @_;
    my @bad = sort grep { !$BUILD_SQL_ARGS{$_} } keys %args;
    croak "build_sql() got unknown argument(s): " . join(', ' => @bad) if @bad;
    croak "build_sql() needs the 'dialect' to write for" unless defined $args{dialect};

    my $spec    = DBIx::QuickORM::DSL->orm_spec($class) or croak "$class has no orm block";
    my %given   = $class->_spec_args;
    my $dialect = DBIx::QuickORM::Dialect->for_name($args{dialect}, $args{version});
    my $build   = $class->_schema_process($dialect, [$class->_table_ids($spec->{tables})], $args{tables}, pretty => $args{pretty}, column_types => $given{column_types});
    my @groups  = $build->groups;
    return map { @$_ } @groups if $list;
    return join '' => map { "$_;\n" } map { @$_ } @groups unless $args{pretty};

    # A blank line between groups, and before each statement that spans lines, so a statement written ahead of
    # its table (an enum type, a sequence) stands apart from it.
    my @out;
    for my $group (@groups) {
        for my $i (0 .. $#$group) {
            my $sql = $group->[$i];
            push @out => "\n" if @out && (!$i || $sql =~ m/\n/);
            push @out => "$sql;\n";
        }
    }
    return join '' => @out;
}

=pod

=over 4

=item $sql = My::ORM->enum_sql(dialect => $name)

=item @sql = My::ORM->enum_sql(dialect => $name, version => $version)

Returns the statements that create the named enums. In scalar context it
returns one string of statements. In list context it returns one statement
per element.

B<Arguments:>

=over 4

=item * dialect => $name - Required: A dialect name, such as C<postgresql> (one of the one-database keys in L<DBIx::QuickORM::Manual::Dialects/DIALECT KEYS>), or your own dialect as a class name or object.

=item * version => $version - Optional: The server version to write for. Defaults to the newest.

=back

    my $sql  = My::ORM->enum_sql(dialect => 'postgresql');    # CREATE TYPE "post_status" AS ENUM ('draft', 'published');
    my @none = My::ORM->enum_sql(dialect => 'sqlite');        # (), since SQLite writes a CHECK into the column

B<NOTES:>

=over 4

=item 1.

MySQL and MariaDB use an C<ENUM(...)> column type, and SQLite uses a C<CHECK>, so they have no enum statements.

=item 2.

A column's one-off enum belongs to its table, so it is left out.

=back

=back

=cut

my %ENUM_SQL_ARGS = map { $_ => 1 } qw/dialect version/;

sub enum_sql {
    my $class = shift;
    my $frame = [caller];
    my $list  = wantarray;    # an eval block has its own context
    my @out;
    eval { @out = $class->_enum_sql($list, @_); 1 } or rethrow_at($frame, "$class->enum_sql()", $@);
    return $list ? @out : $out[0];
}

sub _enum_sql {
    my $class = shift;
    my ($list, %args) = @_;
    my @bad = sort grep { !$ENUM_SQL_ARGS{$_} } keys %args;
    croak "enum_sql() got unknown argument(s): " . join(', ' => @bad) if @bad;
    croak "enum_sql() needs the 'dialect' to write for" unless defined $args{dialect};

    my $spec    = DBIx::QuickORM::DSL->orm_spec($class) or croak "$class has no orm block";
    my %given   = $class->_spec_args;
    my $dialect = DBIx::QuickORM::Dialect->for_name($args{dialect}, $args{version});
    my @sql     = $class->_schema_process($dialect, [$class->_table_ids($spec->{tables})], undef, column_types => $given{column_types})->enum_statements;
    return @sql if $list;
    return join '' => map { "$_;\n" } @sql;
}

=pod

=over 4

=item My::ORM->build_schema(%connection)

=item My::ORM->build_schema(%connection, dialect => $class_or_object)

Creates the schema on a database, without making an ORM.

B<Arguments:>

=over 4

=item 1.

%connection - Required: C<dbh>, C<connect>, or C<credentials>, in the forms documented for C<new()> in L<DBIx::QuickORM>.

=back

=over 4

=item * dialect => $class_or_object - Optional: Your own dialect, as a class name or object, used in place of the driver's.

=back

    My::ORM->build_schema(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
    );

B<NOTES:>

=over 4

=item 1.

C<build_schema()> assumes that no part of the schema exists yet. If a statement fails, it croaks and leaves in place what was created before it.

=back

=back

=cut

my %CONNECT_ARGS = map { $_ => 1 } qw/dbh connect credentials/;

sub build_schema {
    my $class = shift;
    my $frame = [caller];
    eval { $class->_build_schema(@_); 1 } or rethrow_at($frame, "$class->build_schema()", $@);
    return;
}

sub _build_schema {
    my $class   = shift;
    my %args    = @_;
    my $dialect = delete $args{dialect};
    my @bad     = sort grep { !$CONNECT_ARGS{$_} } keys %args;
    croak "build_schema() takes only a connection form (dbh, connect, or credentials) and 'dialect', got: " . join(', ' => @bad) if @bad;

    my $spec        = DBIx::QuickORM::DSL->orm_spec($class) or croak "$class has no orm block";
    my ($connector) = $class->_connector_for({%args});
    my $dbh         = $connector->();
    my %given       = $class->_spec_args;
    $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh, $dialect);
    $dialect->_init_text($dbh);
    $class->_run_statements($dbh, $dialect, $class->_build_statements($dialect, [$class->_table_ids($spec->{tables})], undef, column_types => $given{column_types}));
    return;
}

sub _table_args {
    my $class = shift;
    my ($tables) = @_;

    my (%args, %claimed, @elective, %kind);
    my @ids = $class->_table_ids($tables);
    for my $table_class (@ids) {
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

    return (\%args, \%claimed, \@elective, \%kind, \@ids);
}

sub _table_ids {
    my $class = shift;
    my ($tables) = @_;
    return (DBIx::QuickORM::DSL->orm_tables($class), $class->_table_classes($tables));
}

sub _table_classes {
    my $class = shift;
    my ($tables) = @_;

    if (ref($tables) eq 'ARRAY') {
        for my $table_class (@$tables) {
            load_class("'tables' lists $table_class, which", $table_class)       unless DBIx::QuickORM::DSL->table_spec($table_class);
            croak "'tables' lists $table_class, which declares no table or view" unless DBIx::QuickORM::DSL->table_spec($table_class);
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
    load_class("The table class '$_'", $_) for @classes;
    return grep { DBIx::QuickORM::DSL->table_spec($_) } @classes;
}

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
        croak "$table_class gives " . join(', ' => map { "$_ => undef" } @skips) . ", which builds without its table there, so it must say 'elective'"
            if @skips && !DBIx::QuickORM::DSL->table_spec($table_class)->{elective};
        push @tables => $schema;
    }
    my $orm = DBIx::QuickORM::DSL->orm_schema($class);
    croak "$class has no schema. Its orm block has no 'schema' block, and no table or view has a 'schema' block or 'schema_sql'" unless @tables || $orm;
    if ($only) {
        my %have = map { $_->{name} => 1 } @tables;
        $have{$_} or croak "build_sql() lists the table '$_', which $class defines no schema for" for @$only;
        my %want = map { $_ => 1 } @$only;
        @tables = grep { $want{$_->{name}} } @tables;
    }
    DBIx::QuickORM::Dialect->_check_column_types($opts{column_types}) if defined $opts{column_types};

    require DBIx::QuickORM::Process::BuildSchema;
    return DBIx::QuickORM::Process::BuildSchema->new(dialect => $dialect, tables => \@tables, types => $class, namespace => $class, orm => $orm, pretty => $opts{pretty}, column_types => $opts{column_types});
}

# The arguments given by the orm block and the table classes, for the class methods that build without an ORM.
sub _spec_args {
    my $class         = shift;
    my %orm           = %{DBIx::QuickORM::DSL->orm_spec($class)};
    my $tables        = delete $orm{tables};
    my $override      = delete($orm{override}) // {};
    my ($from_tables) = $class->_table_args($tables);
    return $class->_merge(\%orm, $override, $from_tables);
}

sub _run_statements {
    my $class = shift;
    my ($dbh, $dialect, @sql) = @_;
    # The error is rethrown below, naming the statement: DBI printing it too only doubles it.
    local $dbh->{PrintError} = 0;
    local $dbh->{RaiseError} = 1;
    my $failed;
    my $ok = eval {
        for my $sql (@sql) {
            $failed = $sql;
            my $send = $sql;
            utf8::upgrade($send);    # some drivers send a string's internal bytes, and this handle may not be set up
            $dialect->text_to_db($send);
            $dbh->do($send);
        }
        1;
    };
    my $err = $@;
    $dialect->_decode_error($err, my $errstr = $dbh->errstr) unless $ok || ref $err;
    # Scans are forgotten even after a failed build, which may have created some tables.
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
            $new = {'-default' => $new} if $DEFAULTS{$key} && ref($new) ne 'HASH';
            unless ($MERGED{$key} && ref($have) eq 'HASH' && ref($new) eq 'HASH') { $merged{$key} = $new; next }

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

no Importer;    # imported functions are not methods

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
