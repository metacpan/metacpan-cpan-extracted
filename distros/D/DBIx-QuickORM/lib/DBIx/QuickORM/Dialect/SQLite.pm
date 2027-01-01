package DBIx::QuickORM::Dialect::SQLite;
use strict;
use warnings;

our $VERSION = '0.000042';

use DBD::SQLite::Constants qw/DBD_SQLITE_STRING_MODE_UNICODE_STRICT/;

use Carp qw/croak/;

use parent 'DBIx::QuickORM::Dialect';
use DBIx::QuickORM::Registry::Dialect;
use Role::Tiny::With qw/with/;
# Returning supplies the supports_returning_*() answers and returning_write_sql().
with 'DBIx::QuickORM::Role::Dialect::Returning';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::SQLite - SQLite dialect.

=head1 DESCRIPTION

The dialect for SQLite, through L<DBD::SQLite>. The ORM uses it
to write SQL, bind values, and read the catalog on SQLite.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for DBD::SQLite

    my $sqlite = DBIx::QuickORM::Dialect->for_name('sqlite');

B<NOTES:>

=over 4

=item 1.

The examples on this page use the C<$dialect>, C<$dbh>, and C<$sqlite> above.

=item 2.

This dialect keeps most defaults of L<DBIx::QuickORM::Dialect>, and adds backtick quoting, strict UTF-8 sessions, enforced foreign keys, SQLite's type affinity rules, and its extended result codes.

=item 3.

SQLite has no session time zone.

=back

For more details see L<DBIx::QuickORM::Manual::Dialects>.

=head1 ATTRIBUTES AND METHODS

This section lists only what this class adds or changes. See
L<DBIx::QuickORM::Dialect> for the rest, and for the arguments.

=over 4

=item $char = $dialect->quote_char

Returns a backtick.

    my $users = $sqlite->quote_identifier('users');    # `users`

B<NOTES:>

=over 4

=item 1.

SQLite also takes names in double quotes, but it reads such a name as a string if no column has that name. With backticks, a misspelled field name is an error.

=back

=item $ns = $dialect->namespace($dbh)

Always returns C<main>.

    my $ns = $dialect->namespace($dbh);    # 'main'

B<NOTES:>

=over 4

=item 1.

Attached databases and C<temp> are not part of the namespace.

=back

=item $why = $dialect->unsupported

Returns undef if the SQLite library is supported. If it is older than 3.35,
the first version with C<RETURNING>, it returns a string that says why.

    my $old = DBIx::QuickORM::Dialect->for_name('sqlite', '3.34');
    my $why = $old->unsupported;    # 'QuickORM needs SQLite 3.35 or later for RETURNING, found 3.34.0'

=item ($parser, $formatter) = $dialect->datetime_format

Returns L<DateTime::Format::Pg> as the parser, and undef as the formatter.

    my ($parser, $formatter) = $sqlite->datetime_format;    # ('DateTime::Format::Pg', undef)

B<NOTES:>

=over 4

=item 1.

L<DBIx::QuickORM::Type::DateTime> then writes values itself. It writes an offset with a colon, such as C<+05:30>, because SQLite's date functions need the colon.

=back

=item $n = $dialect->bind_limit

Returns 32766, SQLite's default limit since 3.32.0.

    my $max = $sqlite->bind_limit;    # 32766

=item $bool = $dialect->supports_upsert(\%table, $map, \@updates)

Returns true, except for a view.

    my $map    = $orm->connection->db_map;
    my $native = $sqlite->supports_upsert($map->table_ref('users'), $map, []);    # 1

=back

=cut

# DBD::SQLite sends characters.
sub text_to_db { }

# SQLite reads "nmae" as the string 'nmae' if no column has that name. It never reads a name in backticks as a string.
sub quote_char      { '`' }
sub db_type_keys    { ('sqlite', 'any') }
sub namespace       { 'main' }
sub unsupported     { $_[0]->_too_old(3_035_000, 'SQLite 3.35', 'RETURNING') }
sub datetime_format { ('DateTime::Format::Pg', undef) }
sub bind_limit      { 32766 }
sub supports_upsert { $_[1]->{view} ? 0 : 1 }

=pod

=over 4

=item $sql = $dialect->identity_sql($table, \%field, $inline_pk)

Returns undef. The rowid alias, a single C<integer> primary key, needs no
clause, and C<create_table_sql()> numbers any other identity column with a
trigger.

    my $field = {
        name     => 'id',
        db_type  => 'integer',
        identity => 1,
    };

    my $none = $sqlite->identity_sql('drafts', $field, 1);    # undef: `id` integer PRIMARY KEY is enough

=item @sql = $dialect->create_table_sql($name, \%spec, %opts)

Returns the inherited statements. For each identity column other than the
rowid alias, they are preceded by a helper table and followed by a trigger
that numbers new rows from it.

    my $spec = {
        columns => [
            {
                name    => 'id',
                db_type => 'text',
            },
            {
                name     => 'ord',
                db_type  => 'integer',
                identity => 1,
            },
        ],
        pk => ['id'],
    };

    my @sql = $sqlite->create_table_sql('runs', $spec, pretty => 1);

C<@sql> holds these statements:

=for highlighter language=sql

    CREATE TABLE `runs_ord_seq_34b4440c` (`n` integer PRIMARY KEY AUTOINCREMENT)

    CREATE TABLE `runs` (
        `id`     text,

        `ord`    integer,

        PRIMARY KEY (`id`)
    )

    CREATE TRIGGER `runs_ord_identity_34b4440c` AFTER INSERT ON `runs`
    FOR EACH ROW WHEN NEW.`ord` IS NULL
    BEGIN
        INSERT INTO `runs_ord_seq_34b4440c` (`n`) VALUES (NULL);
        UPDATE `runs` SET `ord` = last_insert_rowid() WHERE rowid = NEW.rowid;
        DELETE FROM `runs_ord_seq_34b4440c`;
    END

=for highlighter language=perl

B<NOTES:>

=over 4

=item 1.

Numbers are never reused, even after the newest row is deleted. If a value is given, the trigger keeps it.

=item 2.

The helper table's and trigger's names end with the first 8 hex digits of the SHA-1 of the table and column names, so two columns never share them.

=item 3.

Croaks if such a column is part of the primary key, or is C<NOT NULL>, since the trigger fills it after the row goes in.

=back

=item @sql = $dialect->drop_sql($name, $kind, \%spec, temp => 1)

Returns the inherited statement, then a C<DROP TABLE> for the helper table of
each identity column that C<create_table_sql()> numbers with a trigger.

    my @drop = $sqlite->drop_sql('runs', 'table', $spec, temp => 1);    # ('DROP TABLE `runs`', 'DROP TABLE `runs_ord_seq_34b4440c`')

=item $table_name = $dialect->identity_helper_table($table, $column)

Returns the name of the helper table that C<create_table_sql()> creates to
number an identity column.

B<Arguments:>

=over 4

=item 1.

$table - Required: The name of the table.

=item 2.

$column - Required: The name of an identity column numbered by a trigger, not the rowid alias.

=back

    my $helper = $sqlite->identity_helper_table('runs', 'ord');    # 'runs_ord_seq_34b4440c'

If you load rows that bring their own numbers, raise the counter past them.
Insert the highest number into the helper table, then delete it, and the next
row is numbered after it.

    my $h = $dbh->quote_identifier($helper);
    my ($max) = $dbh->selectrow_array('SELECT MAX("ord") FROM "runs"');
    $dbh->do(qq{INSERT INTO $h ("n") VALUES (?)}, undef, $max);
    $dbh->do(qq{DELETE FROM $h});

=item $sql = $dialect->quote_binary($dbh, $bytes)

Returns a blob literal.

    my $literal = $sqlite->quote_binary($dbh, "\xDE\xAD");    # X'dead'

=item $sql = $dialect->setting_sql($name, $value)

Returns C<PRAGMA $name = $value>, since SQLite's settings are pragmas.

    my $sql = $sqlite->setting_sql(busy_timeout => 5000);    # PRAGMA busy_timeout = 5000

=item $column = $dialect->rowid_alias(\%spec)

Returns the name of the column that is the table's single C<integer> primary
key, or undef if the table has no such key. That column is the row id, so
SQLite fills it.

    my $spec = {
        pk      => ['id'],
        columns => [
            {
                name    => 'id',
                db_type => 'integer',
            },
        ],
    };

    my $rowid = $sqlite->rowid_alias($spec);    # 'id'

=item @sql = $dialect->create_enum_sql($name, \@values)

=item ($db_type, $check) = $dialect->enum_column($column, $enum, \@values, temp => $bool)

SQLite has no enum types. An enum column is C<text> with a check that the
value is one of the enum's values, and nothing is created for the enum.

    my @none = $sqlite->create_enum_sql(post_status => ['draft', 'live']);    # ()

    my ($type, $check) = $sqlite->enum_column('status', 'post_status', ['draft', 'live']);
    # 'text' and q{`status` IN ('draft', 'live')}

=item $bool = $dialect->supports_early_fks

Returns 1. SQLite accepts a foreign key to a table that does not exist yet, so
schema building creates tables that reference each other with their keys.

    my $early = $sqlite->supports_early_fks;    # 1

=item $sql = $dialect->add_foreign_key_sql($table, \%fk)

Croaks, since SQLite cannot add a foreign key to a table already created.

    my $ok = eval { $sqlite->add_foreign_key_sql(posts => {}); 1 };    # croaks

=back

=cut

sub identity_sql { undef }

# SQLite numbers only the rowid. Any other identity column gets an AUTOINCREMENT helper table and a trigger that takes
# the helper's next rowid for each new row. AUTOINCREMENT keeps its high-water mark in sqlite_sequence, so emptying the
# helper never lets a number come back, where MAX(column) + 1 would reuse the number of a deleted newest row.
sub create_table_sql {
    my $self = shift;
    my ($name, $spec, %opts) = @_;
    my @numbered = $self->fills_after_insert($spec);
    return $self->SUPER::create_table_sql(@_) unless @numbered;

    my $temp = $opts{temp} ? 'TEMPORARY ' : '';
    my $n    = $self->quote_identifier('n');
    return (
        (map { "CREATE ${temp}TABLE " . $self->quote_identifier($self->identity_helper_table($name, $_)) . " ($n integer PRIMARY KEY AUTOINCREMENT)" } @numbered),
        $self->SUPER::create_table_sql(@_),
        (map { $self->_counter_trigger_sql($name, $_, $temp, $opts{pretty}) } @numbered),
    );
}

sub drop_sql {
    my $self = shift;
    my ($name, $kind, $spec) = @_;
    my @numbered = $kind eq 'table' ? $self->fills_after_insert($spec) : ();
    return ($self->SUPER::drop_sql(@_), map { "DROP TABLE " . $self->quote_identifier($self->identity_helper_table($name, $_)) } @numbered);
}

sub identity_helper_table { $_[0]->_identity_helper_name($_[1], $_[2], 'seq') }

sub quote_binary    { "X'" . unpack('H*', $_[2]) . "'" }
sub setting_sql     { "PRAGMA $_[1] = " . $_[0]->_setting_value($_[2]) }
sub create_enum_sql { () }
sub enum_column     { ('text', $_[0]->_enum_check(@_[1, 3])) }

# A bound number arrives as text, and SQLite sorts every number before any text. The cast gives the aggregate numeric
# affinity, so SQLite converts the text before it compares.
sub having_number_sql { "CAST($_[1] AS NUMERIC)" }

sub rowid_alias {
    my $self   = shift;
    my ($spec) = @_;
    my $pk     = $spec->{pk};
    return undef unless $pk && @$pk == 1;
    my ($column) = grep { $_->{name} eq $pk->[0] } @{$spec->{columns}};
    return $column && lc($column->{db_type} // '') eq 'integer' ? $pk->[0] : undef;
}

sub supports_early_fks  { 1 }
sub add_foreign_key_sql { croak "SQLite cannot add a foreign key to an existing table" }

=pod

=over 4

=item $dialect->init_session($dbh, $time_zone)

Sets C<sqlite_string_mode> to C<DBD_SQLITE_STRING_MODE_UNICODE_STRICT>, turns
on C<sqlite_extended_result_codes>, and turns on foreign keys. It also stores
the database file name in the handle attribute C<private_quickorm_db_file>,
including on a handle the user passes in. The time zone is not used.

    $dialect->init_session($dbh, 'UTC');

    my ($enforced) = $dbh->selectrow_array('PRAGMA foreign_keys');    # 1

B<NOTES:>

=over 4

=item 1.

In strict mode, the driver croaks if it reads invalid UTF-8 from the database.

=item 2.

With extended result codes, the code of an error shows which kind of constraint failed, such as a unique key or C<NOT NULL>.

=item 3.

SQLite enforces foreign keys only on a connection that turns them on. The ORM turns them on for every connection that it opens or is given.

=back

=back

=cut

sub init_session {
    my $self = shift;
    my ($dbh) = @_;
    $dbh->{sqlite_string_mode}           = DBD_SQLITE_STRING_MODE_UNICODE_STRICT;
    $dbh->{sqlite_extended_result_codes} = 1;
    $dbh->do('PRAGMA foreign_keys = ON');
    # Kept for supports_second_connection(), since sqlite_db_filename() returns undef once the handle is closed.
    $dbh->{private_quickorm_db_file} = $dbh->sqlite_db_filename;
    return;
}

sub error_is_bytes { 1 }

my %NATIVE_KIND = (
    (map { $_ => 'lock_timeout' } 5, 261, 517, 773, 6, 262, 518),
    2067 => 'unique_violation',
    1555 => 'unique_violation',
    787  => 'foreign_key_violation',
    1299 => 'not_null_violation',
    275  => 'check_violation',
);

=pod

=over 4

=item \%kinds = $dialect->native_error_kinds

Returns kinds for SQLite's extended result codes.

    my $kind = $sqlite->error_kind(2067, undef);    # 'unique_violation'

The codes:

=for highlighter language=text

    SQLITE_BUSY (5) and its extended codes    lock_timeout
    SQLITE_LOCKED (6) and its extended codes  lock_timeout
    SQLITE_CONSTRAINT_UNIQUE (2067)           unique_violation
    SQLITE_CONSTRAINT_PRIMARYKEY (1555)       unique_violation
    SQLITE_CONSTRAINT_FOREIGNKEY (787)        foreign_key_violation
    SQLITE_CONSTRAINT_NOTNULL (1299)          not_null_violation
    SQLITE_CONSTRAINT_CHECK (275)             check_violation

=back

=cut

sub native_error_kinds { \%NATIVE_KIND }

=pod

=over 4

=item $kind = $dialect->error_kind($native, $state, $errstr)

Returns the kind from C<native_error_kinds()>. When C<ON DELETE RESTRICT> or
C<ON UPDATE RESTRICT> stops a statement, SQLite reports code 1811, the code of
an error raised by a trigger. For that code, C<error_kind()> returns
C<foreign_key_violation> if the message is SQLite's own.

    my $restrict = $sqlite->error_kind(1811, undef, 'FOREIGN KEY constraint failed');    # 'foreign_key_violation'
    my $trigger  = $sqlite->error_kind(1811, undef, 'this row must stay');               # undef

=back

=cut

sub error_kind {
    my $self = shift;
    my ($native, undef, $errstr) = @_;
    return 'foreign_key_violation' if ($native // 0) == 1811 && ($errstr // '') =~ m/^FOREIGN KEY constraint failed/;
    return $self->SUPER::error_kind(@_);
}

=pod

=over 4

=item $bool = $dialect->supports_second_connection($dbh)

Returns true only for a database file.

=for highlighter language=perl

    my $shared = $dialect->supports_second_connection($dbh);    # 0 for an in-memory database

B<NOTES:>

=over 4

=item 1.

Another connection to C<:memory:>, an empty file name, C<mode=memory>, or C<vfs=memdb> would open a new, empty database.

=item 2.

A shared in-memory database counts as in-memory too.

=item 3.

If the handle is closed, the answer comes from the file name that C<init_session()> stored. A closed handle that C<init_session()> never set up counts as in-memory.

=back

=back

=cut

sub supports_second_connection {
    my $self  = shift;
    my ($dbh) = @_;
    my $file  = $dbh->{Active} ? $dbh->sqlite_db_filename : $dbh->{private_quickorm_db_file};
    return defined($file) && length($file) ? 1 : 0;
}

=pod

=over 4

=item $key = $dialect->scan_cache_key($dbh, $namespace)

Returns a key built from the database file's absolute path, or undef for an in-memory database.

    my $key = $dialect->scan_cache_key($dbh, 'main');    # undef for an in-memory database

B<NOTES:>

=over 4

=item 1.

The scan of an in-memory database is never cached. Each connection to C<:memory:> opens a different database, and there is no file name to tell them apart.

=back

=back

=cut

sub scan_cache_key {
    my $self  = shift;
    my ($dbh) = @_;
    my $file  = $dbh->sqlite_db_filename;
    return undef unless defined($file) && length($file);
    return join "\0" => 'SQLite', $file;
}

=pod

=over 4

=item $sql = $dialect->pk_sql($dbh, $temp)

=item $sql = $dialect->tables_sql($dbh, $temp)

=item $sql = $dialect->fields_sql($dbh, $temp)

=item $sql = $dialect->unique_sql($dbh, $temp)

=item $sql = $dialect->fk_sql($dbh, $temp)

These return the scan queries. They read C<main.sqlite_master> and the table
pragmas. With C<$temp> they read C<temp.sqlite_master> for that one table or
view.

    $dbh->do('CREATE TEMPORARY TABLE scratch (id INTEGER PRIMARY KEY, title TEXT)');

    my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh, 'scratch'));    # [['scratch', 'id']]

B<NOTES:>

=over 4

=item 1.

SQLite's own C<sqlite_*> tables are left out, and so is the helper table C<create_table_sql()> makes for an identity column. A table named C<< <table>_<column>_seq_<hash> >> is treated as a helper table if C<< <table> >> has a trigger named C<< <table>_<column>_identity_<hash> >> with the same hash.

=item 2.

Fields come from C<pragma_table_xinfo>. Generated fields are included, but the hidden columns of virtual tables are not.

=item 3.

The queries mark a field as filled by the database if it has a default, is generated, or is the rowid alias. They mark generated fields as refusing values. If an identity column is not the rowid alias, C<create_table_sql()> makes a trigger that numbers it, and the queries mark the field as filled after the insert. They do not find triggers of your own.

=item 4.

The scan finds the rowid alias by SQLite's own rule: it is the key column of a table that has no C<pk> index. C<INT PRIMARY KEY>, C<INTEGER PRIMARY KEY DESC>, C<WITHOUT ROWID> tables, and compound keys have no rowid alias.

=item 5.

A foreign key may spell the other table and its fields in another letter case. The scan reports the names as that table declares them.

=back

=back

=cut

sub tables_sql {
    my $self = shift;
    my ($from, $where) = $self->_scope(@_);
    return "SELECT m.name, CASE m.type WHEN 'view' THEN 'view' END\n$from$where";
}

# hidden = 1 marks the hidden columns of virtual tables. Generated columns use 2 and 3.
sub fields_sql {
    my $self = shift;
    my ($from, $where, $schema) = $self->_scope(@_);
    return <<"    EOT";
        SELECT m.name, x.name, x.type, NULL,
               CASE WHEN x.hidden IN (2, 3)
                      OR upper(x.dflt_value) <> 'NULL'
                      OR (x.pk > 0 AND NOT EXISTS (SELECT 1 FROM pragma_index_list(m.name, '$schema') il WHERE il.origin = 'pk'))
                      OR g.name IS NOT NULL
                    THEN 1 END,
               CASE WHEN x.hidden IN (2, 3) THEN 1 END,
               CASE WHEN g.name IS NOT NULL THEN 1 END
$from
          JOIN pragma_table_xinfo(m.name, '$schema') x
     LEFT JOIN $schema.sqlite_master g ON g.type = 'trigger' AND g.tbl_name = m.name AND g.name = m.name || '_' || x.name || '_identity_' || substr(g.name, -8)
$where
           AND x.hidden != 1
    EOT
}

sub pk_sql {
    my $self = shift;
    my ($from, $where, $schema) = $self->_scope(@_);
    return <<"    EOT";
        SELECT m.name, x.name
$from
          JOIN pragma_table_xinfo(m.name, '$schema') x
$where
           AND x.pk > 0
      ORDER BY m.name, x.pk
    EOT
}

# An expression column has no name.
sub unique_sql {
    my $self = shift;
    my ($from, $where, $schema) = $self->_scope(@_);
    return <<"    EOT";
        SELECT m.name, il.name, ii.name
$from
          JOIN pragma_index_list(m.name, '$schema') il
          JOIN pragma_index_info(il.name, '$schema') ii
$where
           AND il."unique" = 1
           AND il.partial = 0
    EOT
}

# SQLite compares names without case, and keeps a REFERENCES clause as written. So the other table and its field are
# looked up, to return their names as they were declared.
sub fk_sql {
    my $self = shift;
    my ($from, $where, $schema) = $self->_scope(@_);
    return <<"    EOT";
        SELECT m.name, fk.id, fk."from", COALESCE(o.name, fk."table"),
               COALESCE((SELECT c.name FROM pragma_table_xinfo(o.name, '$schema') c WHERE c.name = fk."to" COLLATE NOCASE), fk."to")
$from
          JOIN pragma_foreign_key_list(m.name, '$schema') fk
     LEFT JOIN $schema.sqlite_master o ON o.type = 'table' AND o.name = fk."table" COLLATE NOCASE
$where
      ORDER BY m.name, fk.id, fk.seq
    EOT
}

=pod

=over 4

=item $affinity = $dialect->affinity($db_type)

Returns the affinity of a declared type. SQLite's own rules are tried first,
then the inherited lookup. If neither matches, it returns C<numeric>.

    my $string = $sqlite->affinity('VARCHAR(20)');    # 'string'
    my $binary = $sqlite->affinity('');               # 'binary'
    my $known  = $sqlite->affinity('boolean');        # 'boolean', from the inherited lookup
    my $other  = $sqlite->affinity('geometry');       # 'numeric'

The rules, in order:

=for highlighter language=text

    INT                 numeric
    CHAR, CLOB, TEXT    string
    BLOB, or no type    binary
    REAL, FLOA, DOUB    numeric

=back

=cut

sub affinity {
    my $self = shift;
    my ($db_type) = @_;

    my $t = uc($db_type);
    return 'numeric' if $t =~ m/INT/;
    return 'string'  if $t =~ m/CHAR|CLOB|TEXT/;
    return 'binary'  if $t =~ m/BLOB/ || $t !~ m/\S/;
    return 'numeric' if $t =~ m/REAL|FLOA|DOUB/;

    return $self->_known_affinity($db_type) // 'numeric';
}

sub read_server_version { $_[0]->version_number($_[1]->{sqlite_version}) }

# Returns the identity columns numbered by a trigger: all but the rowid alias and columns given as raw SQL.
sub fills_after_insert {
    my $self = shift;
    my ($spec) = @_;
    return () unless $spec;

    my %inline = map { $_ => 1 } $self->inline_pk($spec);
    my %pk     = map { $_ => 1 } @{$spec->{pk} // []};
    my @names;
    for my $column (grep { $_->{identity} && !exists($_->{sql}) && !$inline{$_->{name}} } @{$spec->{columns} // []}) {
        croak "SQLite cannot number the identity column '$column->{name}', because an identity column in a primary key must be the key's only column, with the db_type 'integer'" if $pk{$column->{name}};
        croak "SQLite numbers the identity column '$column->{name}' with a trigger after the row goes in, so it cannot be NOT NULL"                                               if $column->{not_null};
        push @names => $column->{name};
    }
    return @names;
}

sub _counter_trigger_sql {
    my $self = shift;
    my ($table, $column, $temp, $pretty) = @_;
    my ($t, $c, $n) = map { $self->quote_identifier($_) } $table, $column, 'n';
    my $counter = $self->quote_identifier($self->identity_helper_table($table, $column));
    my @body    = (
        "INSERT INTO $counter ($n) VALUES (NULL);",
        "UPDATE $t SET $c = last_insert_rowid() WHERE rowid = NEW.rowid;",
        "DELETE FROM $counter;",
    );
    my $head = "CREATE ${temp}TRIGGER " . $self->quote_identifier($self->_identity_helper_name($table, $column, 'identity')) . " AFTER INSERT ON $t";
    my $when = "FOR EACH ROW WHEN NEW.$c IS NULL";
    return join "\n" => $head, $when, 'BEGIN', (map { "    $_" } @body), 'END' if $pretty;
    return join ' ' => $head, $when, 'BEGIN', @body, 'END';
}

sub inline_pk {
    my $self     = shift;
    my ($spec)   = @_;
    my $alias    = $self->rowid_alias($spec) // return ();
    my ($column) = grep { $_->{name} eq $alias } @{$spec->{columns}};
    return $column->{identity} ? ($alias) : ();
}

sub _scope {
    my $self = shift;
    my ($dbh, $temp) = @_;
    my $schema = defined($temp) ? 'temp' : 'main';
    my $where  = "         WHERE m.type IN ('table', 'view')\n";
    return ("          FROM $schema.sqlite_master m\n", $where . "           AND m.name = " . $dbh->quote($temp) . "\n", $schema) if defined $temp;

    # Leave out SQLite's own tables, and the helper table of each identity trigger written by create_table_sql().
    $where .= <<"    EOT";
           AND m.name NOT LIKE 'sqlite\\_%' ESCAPE '\\'
           AND m.name NOT IN (
               SELECT substr(h.name, 1, length(h.name) - 18) || '_seq_' || substr(h.name, -8)
                 FROM main.sqlite_master h
                WHERE h.type = 'trigger'
                  AND substr(h.name, 1, length(h.tbl_name) + 1) = h.tbl_name || '_'
                  AND substr(h.name, -18, 10) = '_identity_'
           )
    EOT
    return ("          FROM $schema.sqlite_master m\n", $where, $schema);
}

# SQLite accepts any name as a column type. These are its own storage classes, the names in its documentation, and a few
# names of other databases. A NUMERIC or DECIMAL column stores a number with a fraction as a floating point number, so
# it is not exact.
sub db_type_map {
    my %types = (
        integer => {category => 'integer', affinity => 'numeric', bits    => 64},
        real    => {category => 'float',   affinity => 'numeric', bits    => 64},
        numeric => {category => 'decimal', affinity => 'numeric', inexact => 1},
        decimal => {category => 'decimal', affinity => 'numeric', inexact => 1, args => [qw/precision scale/]},
        text    => {category => 'string',  affinity => 'string'},
        blob    => {category => 'binary',  affinity => 'binary'},
        any     => {category => 'other',   affinity => 'numeric'},

        int                => {alias_of => 'integer'},
        tinyint            => {alias_of => 'integer'},
        smallint           => {alias_of => 'integer'},
        mediumint          => {alias_of => 'integer'},
        bigint             => {alias_of => 'integer'},
        'big int'          => {alias_of => 'integer'},
        'unsigned big int' => {alias_of => 'integer'},
        int2               => {alias_of => 'integer'},
        int8               => {alias_of => 'integer'},
        double             => {alias_of => 'real'},
        'double precision' => {alias_of => 'real'},
        float              => {alias_of => 'real'},

        varchar             => {category => 'string', affinity => 'string', args => ['size']},
        'character'         => {category => 'string', affinity => 'string', args => ['size']},
        'varying character' => {category => 'string', affinity => 'string', args => ['size']},
        nchar               => {category => 'string', affinity => 'string', args => ['size']},
        'native character'  => {category => 'string', affinity => 'string', args => ['size']},
        nvarchar            => {category => 'string', affinity => 'string', args => ['size']},
        char                => {category => 'string', affinity => 'string', args => ['size']},
        clob                => {category => 'string', affinity => 'string'},

        boolean  => {category => 'boolean', affinity => 'boolean'},
        json     => {category => 'json',    affinity => 'string'},
        jsonb    => {category => 'json',    affinity => 'string'},
        uuid     => {category => 'uuid',    affinity => 'string'},
        date     => {category => 'time',    affinity => 'string', time => 'date'},
        time     => {category => 'time',    affinity => 'string', time => 'time'},
        datetime => {category => 'time',    affinity => 'string', time => 'timestamp'},
    );

    my %common = (
        uuid         => 'uuid',
        json         => 'json',
        datetime     => 'datetime',
        boolean      => 'boolean',
        text         => 'text',
        indexed_text => 'text',
        decimal      => 'text',       # a column with numeric affinity may store a decimal as a floating point number
        binary       => 'blob',
    );
    return {db_types => \%types, common_map => \%common};
}

DBIx::QuickORM::Registry::Dialect->register(drivers => ['SQLite']);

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
