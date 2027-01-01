package DBIx::QuickORM::Dialect::Oracle;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;

use parent 'DBIx::QuickORM::Dialect';
use DBIx::QuickORM::Registry::Dialect;
use Role::Tiny::With qw/with/;
# DriverTransactions supplies commit_root(), rollback_root(), init_session_level() and reset_session_level(). This class
# defines its own begin_root().
with 'DBIx::QuickORM::Role::Dialect::DriverTransactions';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::Oracle - Oracle dialect.

=head1 DESCRIPTION

The dialect for Oracle Database 23ai and later, through L<DBD::Oracle>. The
ORM uses it to write SQL, bind values, and read the catalog on Oracle.

=head1 SYNOPSIS

=for highlighter language=perl

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for DBD::Oracle

    my $oracle = DBIx::QuickORM::Dialect->for_name('oracle');

    my $page = $oracle->limit_sql(10, 20, 1);    # 'OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY'

B<NOTES:>

=over 4

=item 1.

Set C<NLS_LANG> to C<AMERICAN_AMERICA.AL32UTF8> before the first connect, or
pass C<< ora_charset => 'AL32UTF8' >> in the connect attributes. Without
either, DBD::Oracle mangles text that is not ASCII.

=item 2.

Oracle stores an empty string as NULL. A row written with C<''> in a field
reads back with undef there.

=item 3.

Oracle has no session temporary tables or views that fit the ORM, so
C<temp_table()> and C<temp_view()> croak. A global temporary table is a
permanent table that every session sees. A private temporary table needs the
C<ORA$PTT_> name prefix and takes no constraints. Oracle has no temporary
views.

=item 4.

Oracle commits before and after each statement that creates, changes, or
drops a table, even inside a transaction.

=item 5.

C<insert_many()> writes one row per C<INSERT>. DBD::Oracle sends bind values
of a multi-row C<VALUES> list as empty strings for every column that is not
text.

=item 6.

DBD::Oracle 1.95 cannot read a column of Oracle's C<JSON> type. Store JSON
in a C<CLOB>.

=back

For more details see L<DBIx::QuickORM::Manual::Dialects>.

=head1 ATTRIBUTES AND METHODS

This section lists only what this class adds or changes. See
L<DBIx::QuickORM::Dialect> for the rest, and for the arguments.

=over 4

=item $why = $dialect->unsupported

Returns undef if QuickORM can use the server. If the server is older than
Oracle 23ai, it returns a string that says why QuickORM cannot use it.
QuickORM needs the C<BOOLEAN> type and the catalog columns that 23ai added.

    my $old = DBIx::QuickORM::Dialect->for_name('oracle', '19.0.0');
    my $why = $old->unsupported;    # 'QuickORM needs Oracle 23ai or later for BOOLEAN columns and the catalog it reads, found 19.0.0'

=item $bool = $dialect->supports_isolation

Returns true. A transaction can ask for C<READ COMMITTED> or C<SERIALIZABLE>.

    my $levels = $oracle->supports_isolation;    # 1

=item $bool = $dialect->restates_isolation

Returns false, since stating the level takes a statement of its own, and the
session already has the ORM's level.

    my $always = $oracle->restates_isolation;    # 0

=item $sql = $dialect->lock_select_sql($table, $select_sql)

Returns C<$select_sql> followed by C<FOR UPDATE>.

    my $sql = $oracle->lock_select_sql(posts => 'SELECT "id" FROM "posts" WHERE "views" > ?');
    # 'SELECT "id" FROM "posts" WHERE "views" > ? FOR UPDATE'

=item $why = $dialect->temp_refused

Returns a string that says why the ORM cannot make temporary tables or views
on Oracle.

    my $why = $oracle->temp_refused;    # 'Oracle has no session temporary tables or views that QuickORM can use'

=item @levels = $dialect->isolation_levels

Returns C<READ COMMITTED> and C<SERIALIZABLE>, the two levels Oracle has.

    my @levels = $oracle->isolation_levels;    # ('READ COMMITTED', 'SERIALIZABLE')

=item $dialect->begin_root($conn, $level)

Oracle has no C<BEGIN> statement, so this turns C<AutoCommit> off on the
handle (see L<DBIx::QuickORM::Role::Dialect::DriverTransactions>). If given a
level, it then sends C<SET TRANSACTION ISOLATION LEVEL $level>. If that fails,
it rolls the transaction back and dies with the error. If the rollback fails
too, it also closes the connection.

=item @sql = $dialect->session_isolation_sql($level)

Returns C<ALTER SESSION SET ISOLATION_LEVEL = $level>. Croaks for a level that
is not in C<isolation_levels()>.

    my @sql = $oracle->session_isolation_sql('SERIALIZABLE');    # ('ALTER SESSION SET ISOLATION_LEVEL = SERIALIZABLE')

=item @sql = $dialect->release_savepoint_sql($name)

Returns an empty list. Oracle releases a savepoint when its transaction ends.

    my @sql = $oracle->release_savepoint_sql('one');    # ()

=item $sql = $dialect->limit_sql($limit, $offset, $ordered)

Returns C<OFFSET $offset ROWS FETCH NEXT $limit ROWS ONLY>. If an argument is undef, its part is left out.

    my $page = $oracle->limit_sql(10, 20,    1);    # 'OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY'
    my $top  = $oracle->limit_sql(10, undef, 1);    # 'FETCH NEXT 10 ROWS ONLY'

=item $bool = $dialect->supports_returning_insert

=item $bool = $dialect->supports_returning_update

=item $bool = $dialect->supports_returning_delete

All return false. Oracle returns values only into output binds, which the ORM
does not use. The ORM reads a written row back by its key.

    my $returning = $oracle->supports_returning_insert;    # 0

=item $n = $dialect->bind_limit

Returns 1000. Oracle accepts up to 65535 values in one C<IN> list, but the
time per value grows with the length of the list.

    my $max = $oracle->bind_limit;    # 1000

=item $rows = $dialect->insert_rows_limit

Returns 1, so C<insert_many()> sends one C<INSERT> for each row.

    my $rows = $oracle->insert_rows_limit;    # 1

=back

=cut

sub db_type_keys          { ('oracle', 'any') }
sub supports_isolation    { 1 }
sub restates_isolation    { 0 }
sub lock_select_sql       { "$_[2] FOR UPDATE" }
sub temp_refused          { 'Oracle has no session temporary tables or views that QuickORM can use' }
sub bind_limit            { 1000 }
sub insert_rows_limit     { 1 }
sub release_savepoint_sql { () }
sub unsupported           { $_[0]->_too_old(23_000_000, 'Oracle 23ai', 'BOOLEAN columns and the catalog it reads') }

sub isolation_levels { ('READ COMMITTED', 'SERIALIZABLE') }

sub session_isolation_sql {
    my $self = shift;
    my ($level) = @_;
    $self->check_isolation($level);
    return ("ALTER SESSION SET ISOLATION_LEVEL = $level");
}

sub begin_root {
    my $self = shift;
    my ($conn, $level) = @_;
    my @sql = $self->begin_sql($level);    # croaks on a bad level, before the handle changes
    $conn->guard_statement('BEGIN');
    my $dbh = $conn->dbh;
    $dbh->{AutoCommit} = 0;
    my $err;
    {
        local $@;                          # a caller may still be reading $@ from an earlier failure
        return if eval { $conn->do($_) for @sql; 1 };
        $err = $@;
    }
    unless (eval { $dbh->rollback; 1 }) {
        $conn->lose_session;               # ends a transaction that may still be open
        die $err;
    }
    $dbh->{AutoCommit} = 1;
    die $err;
}

sub begin_sql {
    my $self = shift;
    my ($level) = @_;
    $self->check_isolation($level);
    return $level ? ("SET TRANSACTION ISOLATION LEVEL $level") : ();
}

sub limit_sql {
    my $self = shift;
    my ($limit, $offset) = @_;
    return join ' ' => (defined($offset) ? "OFFSET $offset ROWS" : ()), (defined($limit) ? "FETCH NEXT $limit ROWS ONLY" : ());
}

=pod

=over 4

=item ($parser, $formatter) = $dialect->datetime_format

Returns L<DateTime::Format::Pg> to read values and no formatter, so
L<DBIx::QuickORM::Type::DateTime> writes them in ISO form.

    my ($parser, $formatter) = $oracle->datetime_format;    # ('DateTime::Format::Pg', undef)

B<NOTES:>

=over 4

=item 1.

An Oracle C<DATE> holds a time of day, to the second, so its C<time> fact is C<timestamp>. Oracle refuses a value with fractional seconds for it.

=item 2.

C<TIMESTAMP WITH LOCAL TIME ZONE> stores an instant and takes no offset. The DateTime type writes a value converted to the session's time zone, which is the ORM's C<time_zone>, and reads it back in that zone. Use C<TIMESTAMP WITH TIME ZONE> to keep the offset a value was written with.

=back

=item $dialect->init_session($dbh, $time_zone)

=item $dialect->init_session($dbh, $time_zone, $level)

Sets the session's time zone, ISO formats for dates and timestamps, and C<.>
as the decimal mark. If given a level, it then runs
C<session_isolation_sql($level)>.

It also raises the handle's C<LongReadLen> to 16 MiB if that is still DBI's
default of 80 bytes. The ORM can then read C<CLOB> and C<BLOB> values up to
that size.

    $oracle->init_session($dbh, 'America/New_York');
    my ($zone) = $dbh->selectrow_array('SELECT SESSIONTIMEZONE FROM dual');    # 'America/New_York'

=back

=cut

sub datetime_format { ('DateTime::Format::Pg', undef) }

# DBD::Oracle reads a LOB only up to LongReadLen, and DBI's default is 80 bytes. A LONG column takes a buffer of
# LongReadLen per row fetched, so the size stays moderate.
my $LONG_READ_LEN = 16 * 1024 * 1024;

my $NLS = join ' ' => (
    q{NLS_DATE_FORMAT = 'YYYY-MM-DD HH24:MI:SS'},
    q{NLS_TIMESTAMP_FORMAT = 'YYYY-MM-DD HH24:MI:SS.FF'},
    q{NLS_TIMESTAMP_TZ_FORMAT = 'YYYY-MM-DD HH24:MI:SS.FFTZH:TZM'},
    q{NLS_NUMERIC_CHARACTERS = '.,'},
);

sub init_session {
    my $self = shift;
    my ($dbh, $time_zone, $level) = @_;
    $dbh->{LongReadLen} = $LONG_READ_LEN if $dbh->{LongReadLen} == 80;
    my $ret = $dbh->do("ALTER SESSION SET TIME_ZONE = " . $dbh->quote($time_zone) . " $NLS");
    $dbh->do($_) for $level ? $self->session_isolation_sql($level) : ();
    return $ret;
}

=pod

=over 4

=item $ns = $dialect->namespace($dbh)

Returns the session's current schema.

    my $schema = $dialect->namespace($dbh);    # 'APP'

=item $sql = $dialect->counted_write_sql(\%table, $sql, $key_field)

Adds a C<RETURNING ... INTO> clause for the key to an insert that generates it.
Returns C<$sql> unchanged when C<$key_field> is not given.

    my $posts = $orm->db_map->table_ref('posts');
    my $sql   = $dialect->counted_write_sql($posts, 'INSERT INTO "posts" ("title") VALUES (?)', 'id');
    # 'INSERT INTO "posts" ("title") VALUES (?) RETURNING "id" INTO ?'

=item $dialect->bind_output($sth, $n)

Binds placeholder C<$n> to the place where C<last_insert_id()> finds the key.

    my $sth = $dbh->prepare($sql);
    $sth->bind_param(1, 'Hello');
    $dialect->bind_output($sth, 2);
    $sth->execute;

=item $id = $dialect->last_insert_id

Returns the key that the last insert returned through C<bind_output()>, and
forgets it. Returns undef after an insert that did not use C<bind_output()>,
such as one that you sent through the database handle.

    my $id = $dialect->last_insert_id;    # 1

=back

=cut

my $CURRENT_SCHEMA = q{SYS_CONTEXT('USERENV', 'CURRENT_SCHEMA')};

sub namespace {
    my $self  = shift;
    my ($dbh) = @_;
    my ($ns)  = $dbh->selectrow_array("SELECT $CURRENT_SCHEMA FROM dual");
    return $ns;
}

# An insert that does not know its key returns it into an output bind, which last_insert_id() reads. So the key is found
# whether an identity column, a default, or a BEFORE trigger filled it.
sub counted_write_sql {
    my $self = shift;
    my ($t, $sql, $id_field) = @_;
    return defined($id_field) ? "$sql RETURNING " . $self->quote_identifier($id_field) . ' INTO ?' : $sql;
}

sub bind_output {
    my $self = shift;
    my ($sth, $n) = @_;
    $sth->bind_param_inout($n, \$self->{last_id}, 4000);
    return;
}

sub last_insert_id { delete $_[0]->{last_id} }

sub read_server_version {
    my $class   = shift;
    my ($dbh)   = @_;
    my $version = $dbh->func('ora_server_version') or return undef;
    return $version->[0] * 1_000_000 + $version->[1] * 1_000 + ($version->[2] // 0);
}

=pod

=over 4

=item $attrs = $dialect->binary_bind_attrs

Returns C<< {ora_type => ORA_RAW} >>, which DBD::Oracle accepts for a C<BLOB>
column of any size.

    my $attrs = $oracle->binary_bind_attrs;    # {ora_type => 23}

=back

=cut

sub binary_bind_attrs {
    require DBD::Oracle;
    return {ora_type => DBD::Oracle::ORA_RAW()};
}

=pod

=over 4

=item $kind = $dialect->error_kind($native, $state, $errstr)

Reads the kind from the C<ORA-> error number, since DBD::Oracle reports the
SQLSTATE C<S1000> for every error.

    my $kind = $oracle->error_kind(1, 'S1000', 'ORA-00001: unique constraint violated');    # 'unique_violation'

=back

=cut

my %NATIVE_KIND = (
    1     => 'unique_violation',
    54    => 'lock_timeout',
    60    => 'deadlock',
    1400  => 'not_null_violation',
    1407  => 'not_null_violation',
    2290  => 'check_violation',
    2291  => 'foreign_key_violation',
    2292  => 'foreign_key_violation',
    8177  => 'serialization_failure',
    30006 => 'lock_timeout',
);

sub native_error_kinds { \%NATIVE_KIND }

=pod

=over 4

=item $affinity = $dialect->affinity($db_type)

Adds Oracle's types to the base list. C<BINARY_FLOAT> and C<BINARY_DOUBLE> are
C<numeric>, and C<LONG RAW> is C<binary>.

    my $numeric = $oracle->affinity('BINARY_DOUBLE');    # 'numeric'
    my $string  = $oracle->affinity('RAW(16)');          # 'string'

B<NOTES:>

=over 4

=item 1.

C<RAW> is C<string>. DBD::Oracle reads a C<RAW> value as hexadecimal text, and Oracle accepts hexadecimal text written to a C<RAW> column.

=back

=back

=over 4

=item $sql = $dialect->pk_sql($dbh, $temp)

=item $sql = $dialect->tables_sql($dbh, $temp)

=item $sql = $dialect->fields_sql($dbh, $temp)

=item $sql = $dialect->unique_sql($dbh, $temp)

=item $sql = $dialect->fk_sql($dbh, $temp)

These return the scan queries. They read the C<ALL_*> catalog views for the
session's current schema.

    my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh));    # [['posts', 'id'], ['users', 'id']]

B<NOTES:>

=over 4

=item 1.

A field's C<db_type> is written from the catalog, such as C<VARCHAR2(50)>, C<VARCHAR2(50 CHAR)>, C<NUMBER(10,2)>, or C<TIMESTAMP(6) WITH TIME ZONE>.

=item 2.

Global temporary tables, nested tables, and tables in the recycle bin are left out.

=item 3.

Unique keys come from enabled C<UNIQUE> constraints and from unique indexes on plain columns.

=item 4.

A foreign key to a table in another schema is left out.

=back

=back

=cut

sub tables_sql {
    return <<"    EOT";
        SELECT t.TABLE_NAME, NULL
          FROM ALL_TABLES t
         WHERE t.OWNER = $CURRENT_SCHEMA
           AND t.TEMPORARY = 'N'
           AND t.NESTED = 'NO'
           AND t.DROPPED = 'NO'
           AND t.SECONDARY = 'N'
           AND (t.IOT_TYPE IS NULL OR t.IOT_TYPE = 'IOT')
           AND NOT EXISTS (SELECT 1 FROM ALL_MVIEWS m WHERE m.OWNER = t.OWNER AND m.MVIEW_NAME = t.TABLE_NAME)
     UNION ALL
        SELECT VIEW_NAME, 'view' FROM ALL_VIEWS WHERE OWNER = $CURRENT_SCHEMA
     UNION ALL
        SELECT MVIEW_NAME, 'materialized' FROM ALL_MVIEWS WHERE OWNER = $CURRENT_SCHEMA
    EOT
}

sub fields_sql {
    return <<"    EOT";
        SELECT TABLE_NAME, COLUMN_NAME,
               CASE
                   WHEN DATA_TYPE IN ('VARCHAR2', 'CHAR') AND CHAR_USED = 'C' THEN DATA_TYPE || '(' || CHAR_LENGTH || ' CHAR)'
                   WHEN DATA_TYPE IN ('VARCHAR2', 'CHAR', 'NVARCHAR2', 'NCHAR') THEN DATA_TYPE || '(' || CHAR_LENGTH || ')'
                   WHEN DATA_TYPE = 'RAW'                                       THEN 'RAW(' || DATA_LENGTH || ')'
                   WHEN DATA_TYPE = 'FLOAT'                                     THEN 'FLOAT(' || DATA_PRECISION || ')'
                   WHEN DATA_TYPE = 'NUMBER' AND DATA_PRECISION IS NOT NULL
                       THEN 'NUMBER(' || DATA_PRECISION || CASE WHEN DATA_SCALE <> 0 THEN ',' || DATA_SCALE END || ')'
                   WHEN DATA_TYPE = 'NUMBER' AND DATA_SCALE = 0                 THEN 'NUMBER(*,0)'
                   ELSE DATA_TYPE
               END,
               NULL,
               CASE WHEN IDENTITY_COLUMN = 'YES' OR VIRTUAL_COLUMN = 'YES' OR UPPER(TRIM(DATA_DEFAULT_VC)) <> 'NULL' THEN 1 END,
               CASE WHEN VIRTUAL_COLUMN = 'YES'
                      OR EXISTS (SELECT 1 FROM ALL_TAB_IDENTITY_COLS i
                                  WHERE i.OWNER = c.OWNER AND i.TABLE_NAME = c.TABLE_NAME AND i.COLUMN_NAME = c.COLUMN_NAME
                                    AND i.GENERATION_TYPE = 'ALWAYS')
                    THEN 1 END
          FROM ALL_TAB_COLS c
         WHERE OWNER = $CURRENT_SCHEMA
           AND HIDDEN_COLUMN = 'NO'
    EOT
}

sub pk_sql {
    return <<"    EOT";
        SELECT c.TABLE_NAME, cc.COLUMN_NAME
          FROM ALL_CONSTRAINTS c
          JOIN ALL_CONS_COLUMNS cc ON cc.OWNER = c.OWNER AND cc.CONSTRAINT_NAME = c.CONSTRAINT_NAME
         WHERE c.OWNER = $CURRENT_SCHEMA
           AND c.CONSTRAINT_TYPE = 'P'
      ORDER BY c.TABLE_NAME, cc.POSITION
    EOT
}

sub unique_sql {
    return <<"    EOT";
        SELECT c.TABLE_NAME, 'constraint ' || c.CONSTRAINT_NAME, cc.COLUMN_NAME
          FROM ALL_CONSTRAINTS c
          JOIN ALL_CONS_COLUMNS cc ON cc.OWNER = c.OWNER AND cc.CONSTRAINT_NAME = c.CONSTRAINT_NAME
         WHERE c.OWNER = $CURRENT_SCHEMA
           AND c.CONSTRAINT_TYPE = 'U'
           AND c.STATUS = 'ENABLED'
     UNION ALL
        SELECT i.TABLE_NAME, 'index ' || i.INDEX_NAME, ic.COLUMN_NAME
          FROM ALL_INDEXES i
          JOIN ALL_IND_COLUMNS ic ON ic.INDEX_OWNER = i.OWNER AND ic.INDEX_NAME = i.INDEX_NAME
         WHERE i.TABLE_OWNER = $CURRENT_SCHEMA
           AND i.UNIQUENESS = 'UNIQUE'
           AND i.INDEX_TYPE = 'NORMAL'
    EOT
}

sub fk_sql {
    return <<"    EOT";
        SELECT c.TABLE_NAME, c.CONSTRAINT_NAME, cc.COLUMN_NAME, r.TABLE_NAME, rc.COLUMN_NAME
          FROM ALL_CONSTRAINTS c
          JOIN ALL_CONS_COLUMNS cc ON cc.OWNER = c.OWNER AND cc.CONSTRAINT_NAME = c.CONSTRAINT_NAME
          JOIN ALL_CONSTRAINTS r   ON r.OWNER = c.R_OWNER AND r.CONSTRAINT_NAME = c.R_CONSTRAINT_NAME
          JOIN ALL_CONS_COLUMNS rc ON rc.OWNER = r.OWNER AND rc.CONSTRAINT_NAME = r.CONSTRAINT_NAME AND rc.POSITION = cc.POSITION
         WHERE c.OWNER = $CURRENT_SCHEMA
           AND c.R_OWNER = $CURRENT_SCHEMA
           AND c.CONSTRAINT_TYPE = 'R'
      ORDER BY c.TABLE_NAME, c.CONSTRAINT_NAME, cc.POSITION
    EOT
}

=pod

=over 4

=item $sql = $dialect->identity_sql($table, \%field, $inline_pk)

Returns C<GENERATED BY DEFAULT AS IDENTITY>.

    my $identity = $oracle->identity_sql('posts', {name => 'id'}, 0);    # 'GENERATED BY DEFAULT AS IDENTITY'

=item $sql = $dialect->generated_sql($expression)

Returns C<GENERATED ALWAYS AS ($expression) VIRTUAL>, since Oracle does not
store generated columns.

    my $generated = $oracle->generated_sql('"views" * 2');    # 'GENERATED ALWAYS AS ("views" * 2) VIRTUAL'

=item $sql = $dialect->foreign_key_sql(\%fk)

Writes C<ON DELETE CASCADE> or C<ON DELETE SET NULL>. For C<restrict> and
C<no action>, in C<on_delete> or C<on_update>, it writes nothing, because
Oracle refuses the change by default. Croaks for any other action, which
Oracle does not have.

    my $sql = $oracle->foreign_key_sql({
        columns       => ['user_id'],
        table         => 'users',
        their_columns => ['id'],
        on_delete     => 'cascade',
    });    # 'FOREIGN KEY ("user_id") REFERENCES "users" ("id") ON DELETE CASCADE'

=item ($db_type, $check) = $dialect->enum_column($column, $enum, \@values)

Returns C<VARCHAR2(n CHAR)>, sized for the longest value, and a check that
allows only the values. C<create_enum_sql()> returns nothing, since Oracle has
no enum types.

    my ($db_type, $check) = $oracle->enum_column('mood', 'mood', ['happy', 'sad']);
    # ('VARCHAR2(5 CHAR)', q{"mood" IN ('happy', 'sad')})

=item $sql = $dialect->setting_sql($name, $value)

Returns C<ALTER SESSION SET $name = $value>.

    my $sql = $oracle->setting_sql(ddl_lock_timeout => 5);    # 'ALTER SESSION SET ddl_lock_timeout = 5'

=item $sql = $dialect->quote_binary($dbh, $bytes)

Returns C<HEXTORAW('...')>.

    my $literal = $oracle->quote_binary($dbh, "\xDE\xAD");    # HEXTORAW('dead')

=back

=cut

sub identity_sql    { 'GENERATED BY DEFAULT AS IDENTITY' }
sub generated_sql   { "GENERATED ALWAYS AS ($_[1]) VIRTUAL" }
sub create_enum_sql { () }
sub quote_binary    { "HEXTORAW('" . unpack('H*', $_[2]) . "')" }
sub setting_sql     { my $self = shift; my ($name, $value) = @_; "ALTER SESSION SET $name = " . $self->_setting_value($value) }

my %DELETE_ACTION = ('cascade' => 'CASCADE', 'set null' => 'SET NULL', 'no action' => undef, 'restrict' => undef);

sub foreign_key_sql {
    my $self = shift;
    my ($fk) = @_;
    # Oracle always refuses a change to a referenced key, which is what these two ask for.
    croak "Oracle has no ON UPDATE actions, so 'on_update' can only be 'restrict' or 'no action'"
        if defined($fk->{on_update}) && lc($fk->{on_update}) !~ m/^(?:restrict|no action)\z/;
    my %plain  = %$fk;
    my $action = delete $plain{on_delete};
    delete $plain{on_update};
    my $sql = $self->SUPER::foreign_key_sql(\%plain);
    return $sql                                                                                                unless defined $action;
    croak "Oracle has no ON DELETE " . uc($action) . ". Use 'cascade', 'set null', 'restrict', or 'no action'" unless exists $DELETE_ACTION{lc $action};
    my $sql_action = $DELETE_ACTION{lc $action} // return $sql;
    return "$sql ON DELETE $sql_action";
}

sub enum_column {
    my $self = shift;
    my ($column, $enum, $values) = @_;
    my $size = 1;
    length($_) > $size and $size = length($_) for @$values;
    return ("VARCHAR2($size CHAR)", $self->_enum_check($column, $values));
}

# INTEGER, NUMERIC and their relatives are names for NUMBER, and REAL and DOUBLE PRECISION for FLOAT, which holds decimal
# digits. An Oracle DATE has a time of day.
sub db_type_map {
    my %types = (
        number        => {category => 'decimal', affinity => 'numeric', args => [qw/precision scale/], max_size => 38},
        float         => {category => 'float',   affinity => 'numeric', args => ['precision'],         max_size => 126},
        binary_float  => {category => 'float',   affinity => 'numeric', bits => 32},
        binary_double => {category => 'float',   affinity => 'numeric', bits => 64},
        (map { $_ => {alias_of => 'number'} } qw/integer int smallint decimal dec numeric/),
        real               => {alias_of => 'float'},
        'double precision' => {alias_of => 'float'},

        varchar2            => {category => 'string', affinity => 'string', args   => ['size'], needs => 1, max_size => 4000},
        nvarchar2           => {category => 'string', affinity => 'string', args   => ['size'], needs => 1, max_size => 2000},
        char                => {category => 'string', affinity => 'string', args   => ['size'], needs => 1, max_size => 2000},
        nchar               => {category => 'string', affinity => 'string', args   => ['size'], needs => 1, max_size => 1000},
        clob                => {category => 'string', affinity => 'string', no_key => 1},
        nclob               => {category => 'string', affinity => 'string', no_key => 1},
        long                => {category => 'string', affinity => 'string', no_key => 1},
        varchar             => {alias_of => 'varchar2'},
        'character'         => {alias_of => 'char'},
        'character varying' => {alias_of => 'varchar2'},

        raw        => {category => 'binary', affinity => 'string', args   => ['size'], needs => 1, max_size => 2000},
        blob       => {category => 'binary', affinity => 'binary', no_key => 1},
        'long raw' => {category => 'binary', affinity => 'binary', no_key => 1},
        bfile      => {category => 'other',  affinity => 'string', no_key => 1},

        date                             => {category => 'time',     affinity => 'string', time => 'timestamp'},
        timestamp                        => {category => 'time',     affinity => 'string', time => 'timestamp',         args => ['fraction'], max_size => 9},
        'timestamp with time zone'       => {category => 'time',     affinity => 'string', time => 'timestamptz',       args => ['fraction'], max_size => 9, no_key => 1},
        'timestamp with local time zone' => {category => 'time',     affinity => 'string', time => 'timestamptz_local', args => ['fraction'], max_size => 9},
        'interval year to month'         => {category => 'interval', affinity => 'string'},
        'interval day to second'         => {category => 'interval', affinity => 'string'},

        boolean => {category => 'boolean', affinity => 'boolean'},
        bool    => {alias_of => 'boolean'},
        rowid   => {category => 'other',  affinity => 'string'},
        urowid  => {category => 'other',  affinity => 'string', args   => ['size'], max_size => 4000},
        xmltype => {category => 'xml',    affinity => 'string', no_key => 1},
        json    => {category => 'json',   affinity => 'string', no_key => 1},
        vector  => {category => 'vector', affinity => 'string', args   => ['size'], max_size => 65_535, no_key => 1},
    );

    my %common = (
        uuid         => 'varchar2(36)',
        json         => 'clob',
        datetime     => 'timestamp with time zone',
        boolean      => 'boolean',
        text         => 'clob',
        indexed_text => 'varchar2(255 char)',
        decimal      => 'number',
        binary       => 'blob',
    );
    return {db_types => \%types, common_map => \%common};
}

DBIx::QuickORM::Registry::Dialect->register(drivers => ['Oracle']);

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
