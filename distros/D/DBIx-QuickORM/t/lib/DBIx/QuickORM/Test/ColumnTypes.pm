package DBIx::QuickORM::Test::ColumnTypes;
use strict;
use warnings;

use Test2::V0;

use Math::BigInt;
use DBIx::QuickORM;

use Exporter qw/import/;
our @EXPORT = qw/column_type_checks listed_type_checks/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Test::ColumnTypes - Check the dialect's column types against one database.

=head1 DESCRIPTION

C<column_type_checks($db)> creates a table with a column for each common name
in the dialect's C<common_map>, keyed on its C<indexed_text> column, then writes
and reads a row. C<listed_type_checks($db)> creates a column of every type that
the dialect lists, and compares the database with the listed facts. The acceptance test runs both on every
database set, and the Oracle, SQL Server, Firebird, and Exasol docker tests run
them too.

=head1 SYNOPSIS

    use DBIx::QuickORM::Test::ColumnTypes;

    column_type_checks($db);
    listed_type_checks($db);

=head1 EXPORTS

=over 4

=item column_type_checks($db)

=item listed_type_checks($db)

C<$db> is any object with a C<connect()> method that returns a new database
handle, such as a L<DBIx::QuickDB> driver or the object from C<docker_db()>.

=back

=cut

my @NAMES = qw/uuid json datetime boolean text indexed_text decimal binary/;

sub column_type_checks {
    my ($db) = @_;

    my $orm     = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $dialect = $orm->connection->dialect;
    my %types   = %{$dialect->type_info->{common_map}};
    my $name    = $dialect->name;
    my $dbh     = $orm->connection->dbh;
    my $q       = sub { $dialect->quote_identifier($_[0]) };

    my @names = grep { defined $types{$_} } @NAMES;
    is([grep { !defined $types{$_} } @NAMES], $name eq 'Exasol' ? ['binary'] : [], "$name has a column type for every common name");

    my $columns = join ', ' => map { $q->("c_$_") . ' ' . $types{$_} } @names;
    my $key     = 'PRIMARY KEY (' . $q->('c_indexed_text') . ', ' . $q->('c_decimal') . ')';
    ok(lives { $dbh->do('CREATE TABLE ' . $q->('tm_names') . " ($columns, $key)") }, "$name creates a column for each, keyed on indexed_text") or diag $@;

    unless ($name eq 'Exasol') {    # Exasol has no unique keys
        my $unique = 'CREATE UNIQUE INDEX ' . $q->('tm_names_text') . ' ON ' . $q->('tm_names') . ' (' . $q->('c_indexed_text') . ')';
        ok(lives { $dbh->do($unique) }, "$name indexes an indexed_text column whole") or diag $@;
    }

    # DBD::DuckDB 0.16 reads DECIMAL through a double (giterlizzi/perl-DBD-DuckDB#61), and SQL Server's ODBC driver
    # refuses a 38-digit decimal string that is not bound as text. This decimal is short enough for both.
    my %row    = (c_indexed_text => 'x' x 255, c_decimal => '12345.678901', c_text => 'y' x 5000);
    my @fields = sort keys %row;
    my $insert = 'INSERT INTO ' . $q->('tm_names') . ' (' . join(', ' => map { $q->($_) } @fields) . ') VALUES (' . join(', ' => map { '?' } @fields) . ')';
    ok(lives { $dbh->do($insert, undef, @row{@fields}) }, "$name stores a 255 character indexed_text, a decimal, and long text") or diag $@;

    my ($text, $decimal, $long) = $dbh->selectrow_array('SELECT ' . join(', ' => map { $q->($_) } qw/c_indexed_text c_decimal c_text/) . ' FROM ' . $q->('tm_names'));
    is($text, $row{c_indexed_text}, "$name reads the indexed_text back");
    like($decimal, qr/^12345\.6789010*\z/, "and the decimal, exactly");
    is(length($long), 5000, "and the long text");

    my $scan     = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1, autotype => undef)->db_map;
    my %affinity = (text => 'string', indexed_text => 'string', binary => 'binary', decimal => $name eq 'SQLite' ? 'string' : 'numeric');
    for my $column (grep { $affinity{$_} && defined $types{$_} } @NAMES) {
        is($scan->field(tm_names => "c_$column")->{affinity}, $affinity{$column}, "$name scans the $column column with $affinity{$column} affinity");
    }
}

# The MySQL family stores and reports a boolean as tinyint(1), and MariaDB a json as longtext.
my %REPORTED = (mysql => {boolean => 1, bool => 1}, mariadb => {boolean => 1, bool => 1, json => 1});

# The column types a database says it has, without the ones that only its own tables use. The help tables of MySQL and
# MariaDB mix types with topics about types, so they are not used here.
my %CATALOG = (
    PostgreSQL => <<'    EOT',
        SELECT format_type(t.oid, NULL)
          FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
         WHERE n.nspname = 'pg_catalog' AND t.typtype IN ('b', 'r', 'm') AND t.typcategory <> 'A'
           AND t.typname !~ '^(_|reg|pg_(brin|dep|mcv|ndis|node|snap)|gts)'
           AND t.typname NOT IN ('char', 'aclitem', 'cid', 'refcursor', 'tid', 'txid_snapshot', 'xid', 'xid8', 'abstime', 'reltime', 'smgr', 'tinterval', 'unknown')
    EOT
    DuckDB    => q{SELECT DISTINCT type_name FROM duckdb_types() WHERE type_name NOT IN ('PARQUET_VARIANT', 'array', 'list', 'null', 'tuple', 'type', 'ARRAY', 'LIST', 'NULL', 'TUPLE', 'TYPE') AND database_name = 'system'},
    SQLServer => 'SELECT name FROM sys.types WHERE is_user_defined = 0',
    Exasol    => 'SELECT type_name FROM exa_sql_types',
);

# Values for the arguments that have no size.
my %ARG = (values => "'a', 'b'", fields => 'a integer', subtype => 'integer');

# Writes a column type with the given first argument, or with the arguments it needs. In a name of several words the
# arguments go after the first: timestamp(3) with time zone.
sub _written {
    my ($type, $facts, $first) = @_;
    my @args = @{$facts->{args} // []};
    @args = defined($first) ? ($args[0] eq 'bytes' ? "$first BYTE" : $first) : map { $ARG{$_} // 8 } @args[0 .. ($facts->{needs} // 0) - 1];
    return $type unless @args;
    return $type =~ s/^(\w+)/$1 . '(' . join(', ' => @args) . ')'/er if $type =~ m/^(?:time|timestamp|interval|char(?! varying)|varchar)\b/;
    return "$type(" . join(', ' => @args) . ')';
}

# True if a column of the type returns the value that the SQL expression gives.
sub _holds {
    my ($dbh, $q, $type, $sql, $want) = @_;
    my ($t, $c) = map { $q->($_) } 'lt_value', 'c';
    local $dbh->{PrintError} = 0;
    local $dbh->{RaiseError} = 1;
    local $SIG{__WARN__}     = sub { };
    $dbh->do("CREATE TABLE $t ($c $type)");
    my $ok = eval { $dbh->do("INSERT INTO $t VALUES ($sql)"); 1 } && eval { ($dbh->selectrow_array("SELECT $c FROM $t"))[0] eq $want };
    $dbh->do("DROP TABLE $t");
    return $ok;
}

# Returns what is wrong with the listed 'bits' and 'unsigned' of an integer, and with the listed 'unicode' of text.
sub _limits {
    my ($dbh, $q, $name, $type, $facts) = @_;
    my $written = _written($type, $facts);
    my $value   = sub { $name eq 'PostgreSQL' ? "'$_[0]'" : "$_[0]" };    # its oid8 takes no number this large
    my @wrong;
    if ($facts->{category} eq 'integer' && $facts->{bits}) {
        my $over = Math::BigInt->new(2)->bpow($facts->{bits} - ($facts->{unsigned} ? 0 : 1));
        my $max  = $over->copy->bsub(1);
        push @wrong => "$type: does not hold $max" unless _holds($dbh, $q, $written, $value->($max), "$max");
        push @wrong => "$type: holds $over" if _holds($dbh, $q, $written, $value->($over), "$over");
        push @wrong => "$type: holds -1"    if $facts->{unsigned} && _holds($dbh, $q, $written, '-1', '-1');
    }
    if ($name eq 'SQLServer' && $facts->{category} eq 'string') {
        my $holds = _holds($dbh, $q, _written($type, $facts, $facts->{args} ? 1 : undef), 'nchar(9786)', "\x{263a}");
        push @wrong => "$type: wrong 'unicode'" if !$holds == !!($facts->{unicode} // 1);
    }
    return @wrong;
}

sub listed_type_checks {
    my ($db) = @_;

    my $orm     = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $dialect = $orm->connection->dialect;
    my $name    = $dialect->name;
    my $types   = $dialect->type_info->{db_types};
    my $dbh     = $db->connect;
    my $q       = sub { $dialect->quote_identifier($_[0]) };
    my $create  = sub {
        my ($table, $db_type, $key, $alone) = @_;
        local $dbh->{PrintError} = 0;
        local $dbh->{RaiseError} = 1;
        local $SIG{__WARN__}     = sub { };
        my $not = $key ? ' NOT NULL' : '';
        my $end = $key ? ', PRIMARY KEY (' . $q->('c') . ')' : '';
        return eval { $dbh->do('CREATE TABLE ' . $q->($table) . ' (' . ($alone ? '' : $q->('id') . ' integer, ') . $q->('c') . " $db_type$not$end)"); 1 } ? undef : $@;
    };
    my $drop = sub { local $dbh->{PrintError} = 0; local $dbh->{RaiseError} = 0; $dbh->do('DROP TABLE ' . $q->($_[0])) };

    my (%table, @wrong);

    # Types that new releases of the database add show up here. An installed copy never runs this, so that a release newer
    # than this dist does not fail its tests.
    if ($CATALOG{$name} && $ENV{AUTHOR_TESTING}) {
        push @wrong => map { "$_: in the database's catalog, and not listed" } sort grep { !$dialect->type_facts(lc $_) } @{$dbh->selectcol_arrayref($CATALOG{$name})};
    }

    my $n = 0;
    for my $type (sort keys %$types) {
        my $facts = $dialect->type_facts($type);
        my $table = 'lt_' . $n++;
        if (my $err = $create->($table, _written($type, $facts))) { push @wrong => "$type: not a column type: $err" }
        else                                                      { $table{$table} = $type }
        next if $types->{$type}->{alias_of};
        push @wrong => _limits($dbh, $q, $name, $type, $facts);

        if ($name ne 'Exasol') {    # Exasol does not check keys by default
            my $err = $create->('lt_key', _written($type, $facts), 1);
            $drop->('lt_key') unless $err;
            push @wrong => "$type: cannot be a key: $err" if $err  && !$facts->{no_key};
            push @wrong => "$type: can be a key"          if !$err && $facts->{no_key};
        }

        my $max   = $facts->{max_size} or next;
        my $first = ($facts->{args} // [])->[0];
        my $err   = $create->('lt_max', _written($type, $facts, $max), 0, 1);
        $err ? push @wrong => "$type: refuses its max_size $max: $err" : $drop->('lt_max');

        # PostgreSQL lowers a fraction that is too large, with a warning.
        next if $name eq 'PostgreSQL' && $first eq 'fraction';
        $create->('lt_max', _written($type, $facts, $max + 1), 0, 1) or do { push @wrong => "$type: takes more than its max_size $max"; $drop->('lt_max') };
    }

    my $map = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1, autotype => undef)->db_map;
    for my $table (sort keys %table) {
        my $type  = $table{$table};
        my $facts = $dialect->type_facts($type);
        my $field = $map->field($table => 'c');
        my $seen  = $dialect->type_facts($field->{type});
        next if $REPORTED{lc $name}->{$type};
        push @wrong => "$type: scans as '$field->{db_type}', which is not listed" and next unless $seen;
        for my $fact (qw/category affinity bits unsigned time/) {
            my ($want, $got) = ($facts->{$fact} // '', $seen->{$fact} // '');
            push @wrong => "$type: its $fact is '$want', and '$field->{db_type}', which it scans as, has '$got'" unless $want eq $got;
        }
        push @wrong => "$type: the scan gives affinity '$field->{affinity}'" unless $field->{affinity} eq $facts->{affinity};
    }
    $drop->($_) for sort keys %table;
    s/\s+/ /g   for @wrong;
    ok(!@wrong, "$name: every listed column type is as listed") or diag join "\n" => @wrong;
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
