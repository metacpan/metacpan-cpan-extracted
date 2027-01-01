package DBIx::QuickORM::Dialect::PostgreSQL;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;

use parent 'DBIx::QuickORM::Dialect';
use DBIx::QuickORM::Registry::Dialect;
use Role::Tiny::With qw/with/;
# Returning supplies the supports_returning_*() answers and returning_write_sql().
with 'DBIx::QuickORM::Role::Dialect::Returning';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::PostgreSQL - PostgreSQL dialect.

=head1 DESCRIPTION

The dialect for PostgreSQL, through L<DBD::Pg>. The ORM uses it
to write SQL, bind values, and read the catalog on PostgreSQL.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for DBD::Pg

    my $pg96 = DBIx::QuickORM::Dialect->for_name('postgresql', '9.6');

B<NOTES:>

=over 4

=item 1.

The examples on this page use the C<$dialect>, C<$dbh>, and C<$pg96> above.

=item 2.

This dialect keeps most defaults of L<DBIx::QuickORM::Dialect>, and adds isolation levels, async queries, C<bytea> binding, and PostgreSQL's own version numbers.

=back

For more details see L<DBIx::QuickORM::Manual::Dialects>.

=head1 ATTRIBUTES AND METHODS

This section lists only what this class adds or changes. See
L<DBIx::QuickORM::Dialect> for the rest, and for the arguments.

=over 4

=item $bool = $dialect->supports_upsert(\%table, $map, \@updates)

Returns true on PostgreSQL 9.5 and later, the first version with
C<INSERT ... ON CONFLICT>. Returns false for a view.

    my $map    = $orm->connection->db_map;
    my $native = $dialect->supports_upsert($map->table_ref('users'), $map, []);    # 1 on 9.5 and later

=item $n = $dialect->bind_limit

Returns 65535, the most parameters the wire protocol can number in one
statement.

    my $max = $dialect->bind_limit;    # 65535

=item $bool = $dialect->supports_isolation

=item $bool = $dialect->supports_async

Both return true.

    my $levels = $dialect->supports_isolation;    # 1
    my $async  = $dialect->supports_async;        # 1

=item $sql = $dialect->lock_select_sql($table, $select_sql)

Returns C<$select_sql> followed by C<FOR UPDATE>.

    my $sql = $dialect->lock_select_sql(posts => 'SELECT "id" FROM "posts" WHERE "views" > ?');
    # 'SELECT "id" FROM "posts" WHERE "views" > ? FOR UPDATE'

=item $level = $dialect->session_isolation_level

Returns undef. A new session starts at C<READ COMMITTED> unless the server,
database, or role sets C<default_transaction_isolation>, so the ORM always
sets the session's level.

    my $start = $dialect->session_isolation_level;    # undef

=item $attrs = $dialect->async_prepare_attrs

Returns C<< {pg_async => PG_ASYNC} >>.

    my $sth = $dbh->prepare('SELECT count(*) FROM users', $dialect->async_prepare_attrs);

B<NOTES:>

=over 4

=item 1.

Prepare each async statement fresh and execute it once. When a server-prepared async statement is executed a second time, DBD::Pg 3.21.2 can skip the execution, and the rows are lost (L<https://github.com/bucardo/dbdpg/issues/217>).

=back

=item $bool = $dialect->async_ready($dbh, $sth)

=item $dialect->async_result($dbh, $sth)

=item $dialect->cancel_async($dbh, $sth)

These call C<pg_ready()>, C<pg_result()>, and C<pg_cancel()> on the database
handle.

    $sth->execute;
    $dialect->async_result($dbh, $sth);
    my ($count) = $sth->fetchrow_array;

B<NOTES:>

=over 4

=item 1.

Canceling a query inside a transaction makes PostgreSQL abort the transaction.

=back

=item ($sql, @binds) = $dialect->insert_id_after_no_row_sql($table, $field)

Returns a query that reads the key generated for C<$field> by an insert that
reported no row.

The query returns the current value of the column's sequence, but only when
both of these are true:

=over 4

=item * The column is an C<IDENTITY> column, or its default is C<nextval()> of that sequence.

=item * The session has C<SELECT> or C<USAGE> on the sequence.

=back

    my ($sql, @binds) = $dialect->insert_id_after_no_row_sql('users', 'id');
    my ($id) = $dbh->selectrow_array($sql, undef, @binds);    # the last key generated in this session

Otherwise the query returns NULL, or no row if the column has no sequence. It
also returns NULL when PostgreSQL stores the default in another form, which
happens with C<quote_all_identifiers> on or with a backslash in the table name.

The value belongs to this insert, because PostgreSQL applies defaults before
C<BEFORE> triggers run. If a C<BEFORE> trigger draws from the same sequence
again, the query returns the value drawn by the trigger.

=back

=cut

# DBD::Pg sends characters.
sub text_to_db { }

sub db_type_keys            { ('postgresql', 'any') }
sub supports_isolation      { 1 }
sub supports_upsert         { !$_[1]->{view} && ($_[0]->server_version // 0) >= 90500 ? 1 : 0 }
sub session_isolation_level { undef }
sub lock_select_sql         { "$_[2] FOR UPDATE" }
sub bind_limit              { 65535 }
sub datetime_format         { ('DateTime::Format::Pg', 'DateTime::Format::Pg') }
sub namespace_sql           { 'current_schema()' }
sub supports_async          { 1 }
sub rereads_types           { 0 }    # DBD::Pg 3.21 returns 12 for 12.50 if the column was an INTEGER at the first run
sub async_prepare_attrs     { {pg_async => DBD::Pg::PG_ASYNC()} }
sub async_ready             { $_[1]->pg_ready }
sub async_result            { $_[1]->pg_result }
sub cancel_async            { $_[1]->pg_cancel }

# currval() is this insert's id only when the column's default (or identity) drew it. Defaults apply before BEFORE
# triggers, so this holds even if a trigger skipped or redirected the row, unless a trigger drew from the sequence
# again. The CASE calls currval() only for such a column, and only after the privilege check, so the query never fails
# and cannot abort a transaction. If the column owns no sequence, there is no row. In every other case the id is NULL
# and never wrong, even for the same default in another form (other search_path, quote_all_identifiers on).
sub insert_id_after_no_row_sql {
    my $self = shift;
    my ($table, $field) = @_;
    my $ident = ($self->server_version // 0) >= 100000 ? "a.attidentity <> ''" : 'FALSE';
    my $name  = $self->quote_identifier($table);
    my $sql   = <<"    EOT";
SELECT CASE WHEN ($ident OR pg_get_expr(d.adbin, d.adrelid) = format('nextval(%L::regclass)', s.seq::regclass::text))
             AND has_sequence_privilege(s.seq, 'SELECT,USAGE') THEN currval(s.seq) END
  FROM (SELECT pg_get_serial_sequence(?, ?) AS seq) s
  JOIN pg_attribute a ON a.attrelid = ?::regclass AND a.attname = ?
  LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
 WHERE s.seq IS NOT NULL
    EOT
    return ($sql, $name, $field, $name, $field);
}

=pod

=over 4

=item $sql = $dialect->identity_sql($table, \%field, $inline_pk)

Returns C<GENERATED BY DEFAULT AS IDENTITY>. Croaks if the server is older
than PostgreSQL 10.

    my $sql = $dialect->identity_sql('posts', {name => 'id'}, 0);    # GENERATED BY DEFAULT AS IDENTITY

    my $ok = eval { $pg96->identity_sql('posts', {name => 'id'}, 0); 1 };    # croaks

=item $sql = $dialect->generated_sql($expression)

Returns C<GENERATED ALWAYS AS ($expression) STORED>. Croaks if the server is
older than PostgreSQL 12.

    my $ok = eval { $pg96->generated_sql('views * 2'); 1 };    # croaks

=item $sql = $dialect->quote_binary($dbh, $bytes)

Returns a C<bytea> hex literal.

    my $literal = $dialect->quote_binary($dbh, "\xDE\xAD");    # '\xdead'::bytea

=item $sql = $dialect->index_using_sql($type)

Returns C<USING $type>. If given a reference, it returns C<USING> and the
reference's SQL as is.

    my $gin = $dialect->index_using_sql('gin');    # USING gin

=item $sql = $dialect->collate_sql($collation)

Returns C<COLLATE> and the name quoted as an identifier, because PostgreSQL
collation names are identifiers.

    my $sql = $dialect->collate_sql('en-US-x-icu');    # COLLATE "en-US-x-icu"

=item $sql = $dialect->extension_sql($name)

Returns C<CREATE EXTENSION IF NOT EXISTS>, since some extensions come
installed.

    my $sql = $dialect->extension_sql('citext');    # CREATE EXTENSION IF NOT EXISTS "citext"

=item $number = $dialect->version_number($string)

Returns the version in PostgreSQL's own numbering, which changed with
version 10.

    my $old = $dialect->version_number('9.6.3');    # 90603
    my $new = $dialect->version_number('17.4');     # 170004

=back

=cut

sub identity_sql {
    my $self = shift;
    croak "Identity columns need PostgreSQL 10 or later" if ($self->server_version // 0) < 100000;
    return 'GENERATED BY DEFAULT AS IDENTITY';
}

sub generated_sql {
    my $self = shift;
    croak "Generated columns need PostgreSQL 12 or later" if ($self->server_version // 0) < 120000;
    return $self->SUPER::generated_sql(@_);
}

sub quote_binary    { "'\\x" . unpack('H*', $_[2]) . "'::bytea" }
sub index_using_sql { ref($_[1]) ? "USING ${$_[1]}" : "USING $_[1]" }
sub collate_sql     { "COLLATE " . $_[0]->quote_identifier($_[1]) }
sub extension_sql   { "CREATE EXTENSION IF NOT EXISTS " . $_[0]->quote_identifier($_[1]) }

sub version_number {
    my $class = shift;
    my ($string) = @_;
    my ($major, $minor, $patch) = ($string // '') =~ m/^\s*(\d+)(?:\.(\d+))?(?:\.(\d+))?/ or return undef;
    return $major >= 10 ? $major * 10_000 + ($minor // 0) : $major * 10_000 + ($minor // 0) * 100 + ($patch // 0);
}

=pod

=over 4

=item $key = $dialect->scan_cache_key($dbh, $namespace)

Returns the base key, plus these values from the handle and the session:

=over 4

=item * The host, port, database, and user of the connection.

=item * The server's address.

=item * The session's current user, search path, and C<quote_all_identifiers>.

=back

    my $key = $dialect->scan_cache_key($dbh, $dialect->namespace($dbh));

B<NOTES:>

=over 4

=item 1.

Returns undef, so nothing is cached, if the session already has temporary tables. Temporary tables can shadow names on the search path.

=back

=back

=cut

sub scan_key_columns {
    return ('pg_my_temp_schema()', 'inet_server_addr()', 'current_user', "current_setting('search_path')", "current_setting('quote_all_identifiers')");
}

sub _scan_key {
    my $self = shift;
    my ($dbh, $namespace, $temp, @session) = @_;
    return undef if $temp;    # its temporary tables can shadow names on the search path for this session only
    my @resolved = map { $dbh->{$_} } qw/pg_host pg_port pg_db pg_user/;
    return $self->SUPER::_scan_key($dbh, $namespace, @resolved, @session);
}

=pod

=over 4

=item $attrs = $dialect->binary_bind_attrs

Returns C<< {pg_type => PG_BYTEA} >>.

    my $attrs = $dialect->binary_bind_attrs;    # {pg_type => DBD::Pg::PG_BYTEA}

=back

=cut

sub binary_bind_attrs {
    require DBD::Pg;
    return {pg_type => DBD::Pg::PG_BYTEA()};
}

=pod

=over 4

=item $dialect->release_inherited($dbh)

Lets a forked child drop a handle it inherited, without closing the parent's
session. If the handle is active, the child's copy of its socket is pointed at
F</dev/null>. Then C<InactiveDestroy> is set.

    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        $dialect->release_inherited($dbh);
        exit 0;
    }
    waitpid($pid, 0);

B<NOTES:>

=over 4

=item 1.

DBD::Pg can still read the socket from a child. If a child frees a handle with an async query pending, it can wait for the query's result and take it from the parent.

=back

=back

=cut

sub release_inherited {
    my $self = shift;
    my ($dbh) = @_;
    $self->_null_socket($dbh->{pg_socket}) if $dbh->{Active};

    # The base class would keep the handle until the process ends. Perl then frees it before the statement of a pending
    # async query, and DBD::Pg reads freed memory (https://github.com/bucardo/dbdpg/issues/218).
    $dbh->{InactiveDestroy} = 1;
    return;
}

=pod

=over 4

=item $dialect->init_session($dbh, $time_zone)

=item $dialect->init_session($dbh, $time_zone, $level)

Turns on C<pg_enable_utf8>. It then sets C<client_encoding> to C<UTF8>,
C<TimeZone> to C<$time_zone>, and C<DateStyle> to C<ISO, YMD> in one
statement. If given a level, it sends C<session_isolation_sql($level)> in the
same request.

    $dialect->init_session($dbh, 'America/New_York');

    my ($style) = $dbh->selectrow_array('SHOW DateStyle');    # 'ISO, YMD'

B<NOTES:>

=over 4

=item 1.

C<ISO, YMD> is the form read by L<DateTime::Format::Pg>.

=back

=back

=cut

sub init_session {
    my $self = shift;
    my ($dbh, $time_zone, $level) = @_;

    $dbh->{pg_enable_utf8} = 1;

    # SET changes only one setting, so one SELECT with set_config() changes all three. do() sends SQL without binds as
    # one request, so the statement for the isolation level goes in the same request.
    my $sql = "SELECT set_config('client_encoding', 'UTF8', false), set_config('TimeZone', " . $dbh->quote($time_zone) . ", false), set_config('DateStyle', 'ISO, YMD', false)";
    return $dbh->do(join '; ' => $sql, ($level ? $self->session_isolation_sql($level) : ()));
}

=pod

=over 4

=item $sql = $dialect->pk_sql($dbh, $temp)

=item $sql = $dialect->tables_sql($dbh, $temp)

=item $sql = $dialect->fields_sql($dbh, $temp)

=item $sql = $dialect->unique_sql($dbh, $temp)

=item $sql = $dialect->fk_sql($dbh, $temp)

These return the scan queries. They read the system catalogs, and cover
ordinary and partitioned tables, views, and materialized views in
C<current_schema()>. With C<$temp> they cover only the temporary object of
that name.

    $dbh->do('CREATE TEMPORARY TABLE scratch (id INTEGER PRIMARY KEY, title TEXT)');

    my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh, 'scratch'));    # [['scratch', 'id']]

B<NOTES:>

=over 4

=item 1.

A field whose type is a domain also reports the domain's base type. For a domain over another domain, that is the type at the end of the chain.

=item 2.

The queries mark a field as filled by the database if it has a default (C<serial> included), a domain default, or an identity.

=item 3.

They mark a field as refusing values if it is C<GENERATED ALWAYS AS IDENTITY> or generated.

=item 4.

Unique keys come from unique indexes, without C<INCLUDE> columns.

=item 5.

A foreign key to a table in another schema is left out.

=item 6.

PostgreSQL copies a foreign key to a partitioned table for each of its partitions, and the scan reports the copies too.

=back

=back

=cut

# relispartition is PostgreSQL 10 and later.
sub tables_sql {
    my $self      = shift;
    my $scope     = $self->_scope(@_);
    my $partition = $self->server_version >= 100000 ? 'c.relispartition' : 'FALSE';
    return <<"    EOT";
        SELECT c.relname, CASE WHEN c.relkind = 'v' THEN 'view' WHEN c.relkind = 'm' THEN 'materialized' WHEN $partition THEN 'partition' END
          FROM pg_class c
$scope
         WHERE c.relkind IN ('r', 'p', 'v', 'm')
    EOT
}

# attidentity is PostgreSQL 10 and later, attgenerated 12 and later. A domain can be over another domain, so 'domains'
# follows each one down to its real type, once for the whole scan. Its last row for a domain has that type.
sub fields_sql {
    my $self  = shift;
    my $scope = $self->_scope(@_);
    my $v     = $self->server_version;

    my ($identity, $always) = $v >= 100000 ? ("a.attidentity <> ''", "a.attidentity = 'a'") : ('FALSE', 'FALSE');
    my $generated = $v >= 120000 ? "a.attgenerated <> ''" : 'FALSE';

    return <<"    EOT";
        WITH RECURSIVE domains (oid, base, typmod) AS (
            SELECT oid, typbasetype, typtypmod FROM pg_type WHERE typtype = 'd'
         UNION ALL
            SELECT d.oid, t.typbasetype, t.typtypmod
              FROM domains d
              JOIN pg_type t ON t.oid = d.base AND t.typtype = 'd'
        )
        SELECT c.relname, a.attname, format_type(a.atttypid, a.atttypmod),
               format_type(d.base, d.typmod),
               CASE WHEN a.atthasdef OR t.typdefault IS NOT NULL OR $identity THEN 1 END,
               CASE WHEN $always OR $generated THEN 1 END
          FROM pg_attribute a
          JOIN pg_class     c ON c.oid = a.attrelid
$scope
          JOIN pg_type      t ON t.oid = a.atttypid
     LEFT JOIN (domains d JOIN pg_type b ON b.oid = d.base AND b.typtype <> 'd') ON d.oid = a.atttypid
         WHERE c.relkind IN ('r', 'p', 'v', 'm')
           AND a.attnum > 0
           AND NOT a.attisdropped
    EOT
}

sub pk_sql {
    my $self  = shift;
    my $scope = $self->_scope(@_);
    return <<"    EOT";
        SELECT c.relname, a.attname
          FROM pg_constraint con
          JOIN pg_class      c ON c.oid = con.conrelid
$scope
          JOIN generate_subscripts(con.conkey, 1) s(i) ON TRUE
          JOIN pg_attribute  a ON a.attrelid = con.conrelid AND a.attnum = con.conkey[s.i]
         WHERE con.contype = 'p'
      ORDER BY c.relname, s.i
    EOT
}

# indnkeyatts (PostgreSQL 11) leaves out INCLUDE columns. Older servers do not support INCLUDE columns.
sub unique_sql {
    my $self  = shift;
    my $scope = $self->_scope(@_);
    my $natts = $self->server_version >= 110000 ? 'indnkeyatts' : 'indnatts';

    return <<"    EOT";
        SELECT c.relname, i.indexrelid, a.attname
          FROM pg_index     i
          JOIN pg_class     c ON c.oid = i.indrelid
$scope
          JOIN generate_series(0, i.$natts - 1) s(i) ON TRUE
          JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = i.indkey[s.i]
         WHERE i.indisunique
           AND NOT i.indisprimary
           AND i.indpred IS NULL
           AND i.indexprs IS NULL
    EOT
}

sub fk_sql {
    my $self  = shift;
    my $scope = $self->_scope(@_);
    # not c.relnamespace, with which the server takes twice as long to plan the query
    my $schema = defined $_[1] ? 'pg_my_temp_schema()' : '(SELECT oid FROM pg_namespace WHERE nspname = current_schema())';
    return <<"    EOT";
        SELECT c.relname, con.oid, a.attname, oc.relname, oa.attname
          FROM pg_constraint con
          JOIN pg_class      c  ON c.oid  = con.conrelid
$scope
          JOIN pg_class      oc ON oc.oid = con.confrelid
          JOIN generate_subscripts(con.conkey, 1) s(i) ON TRUE
          JOIN pg_attribute  a  ON a.attrelid  = con.conrelid  AND a.attnum  = con.conkey[s.i]
          JOIN pg_attribute  oa ON oa.attrelid = con.confrelid AND oa.attnum = con.confkey[s.i]
         WHERE con.contype = 'f'
           AND oc.relnamespace = $schema
      ORDER BY c.relname, con.oid, s.i
    EOT
}

sub read_server_version { $_[1]->{pg_server_version} }

sub _scope {
    my $self = shift;
    my ($dbh, $temp) = @_;
    return "          JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = current_schema()\n" unless defined $temp;
    return "          JOIN pg_namespace n ON n.oid = c.relnamespace AND n.oid = pg_my_temp_schema() AND c.relname = " . $dbh->quote($temp) . "\n";
}

# Not listed: serial and its relatives, which are shorthand for an integer with a default, and the types that only the
# server's own catalog uses.
# This sub is long because it is one table, with a line for each column type.
sub db_type_map {
    my $self    = shift;
    my $version = $self->server_version // 0;

    my %types = (
        smallint           => {category => 'integer', affinity => 'numeric', bits => 16},
        integer            => {category => 'integer', affinity => 'numeric', bits => 32},
        bigint             => {category => 'integer', affinity => 'numeric', bits => 64},
        decimal            => {category => 'decimal', affinity => 'numeric', args => [qw/precision scale/], max_size => 1000},
        real               => {category => 'float',   affinity => 'numeric', bits => 32},
        'double precision' => {category => 'float',   affinity => 'numeric', bits => 64},
        money              => {category => 'decimal', affinity => 'string'},
        oid                => {category => 'integer', affinity => 'string', bits => 32, unsigned => 1},

        int2    => {alias_of => 'smallint'},
        int     => {alias_of => 'integer'},
        int4    => {alias_of => 'integer'},
        int8    => {alias_of => 'bigint'},
        numeric => {alias_of => 'decimal'},
        dec     => {alias_of => 'decimal'},
        float4  => {alias_of => 'real'},
        float8  => {alias_of => 'double precision'},
        float   => {alias_of => 'double precision'},

        varchar => {category => 'string', affinity => 'string', args => ['size'], max_size => 10_485_760},
        char    => {category => 'string', affinity => 'string', args => ['size'], needs    => 1, max_size => 10_485_760},
        text    => {category => 'string', affinity => 'string'},
        name    => {category => 'string', affinity => 'string'},

        'character varying'          => {alias_of => 'varchar'},
        'char varying'               => {alias_of => 'varchar'},
        'national character varying' => {alias_of => 'varchar'},
        'character'                  => {alias_of => 'char'},
        'national character'         => {alias_of => 'char'},
        nchar                        => {alias_of => 'char'},
        bpchar                       => {alias_of => 'char'},

        boolean       => {category => 'boolean', affinity => 'boolean'},
        bool          => {alias_of => 'boolean'},
        bit           => {category => 'bit', affinity => 'string', args => ['size'], needs    => 1, max_size => 83_886_080},
        varbit        => {category => 'bit', affinity => 'string', args => ['size'], max_size => 83_886_080},
        'bit varying' => {alias_of => 'varbit'},
        bytea         => {category => 'binary', affinity => 'binary'},
        uuid          => {category => 'uuid',   affinity => 'string'},
        json          => {category => 'json',   affinity => 'string', no_key => 1},
        xml           => {category => 'xml',    affinity => 'string', no_key => 1},

        date        => {category => 'time',     affinity => 'string', time => 'date'},
        time        => {category => 'time',     affinity => 'string', time => 'time',        args     => ['fraction'], max_size => 6},
        timetz      => {category => 'time',     affinity => 'string', time => 'time',        args     => ['fraction'], max_size => 6},
        timestamp   => {category => 'time',     affinity => 'string', time => 'timestamp',   args     => ['fraction'], max_size => 6},
        timestamptz => {category => 'time',     affinity => 'string', time => 'timestamptz', args     => ['fraction'], max_size => 6},
        interval    => {category => 'interval', affinity => 'string', args => ['fraction'],  max_size => 6},

        'time without time zone'      => {alias_of => 'time'},
        'time with time zone'         => {alias_of => 'timetz'},
        'timestamp without time zone' => {alias_of => 'timestamp'},
        'timestamp with time zone'    => {alias_of => 'timestamptz'},

        (map { $_ => {category => 'network',  affinity => 'string'} } qw/inet cidr macaddr/),
        (map { $_ => {category => 'geometry', affinity => 'string', no_key => 1} } qw/point line lseg box path polygon circle/),
        (map { $_ => {category => 'range',    affinity => 'string'} } qw/int4range int8range numrange tsrange tstzrange daterange/),
        (map { $_ => {category => 'search',   affinity => 'string'} } qw/tsvector tsquery/),
    );

    $types{oid8}     = {category => 'integer', affinity => 'string', bits => 64, unsigned => 1} if $version >= 190000;
    $types{macaddr8} = {category => 'network', affinity => 'string'}                            if $version >= 100000;
    $types{jsonpath} = {category => 'other', affinity => 'string', no_key => 1}                 if $version >= 120000;
    if ($version >= 90400) {
        $types{jsonb}  = {category => 'json',  affinity => 'string'};
        $types{pg_lsn} = {category => 'other', affinity => 'string'};
    }
    if ($version >= 140000) {
        $types{$_} = {category => 'range', affinity => 'string'} for qw/int4multirange int8multirange nummultirange tsmultirange tstzmultirange datemultirange/;
    }

    my %common = (
        uuid         => 'uuid',
        json         => $version >= 90400 ? 'jsonb' : 'json',
        datetime     => 'timestamptz',
        boolean      => 'boolean',
        text         => 'text',
        indexed_text => 'text',
        decimal      => 'numeric',
        binary       => 'bytea',
    );
    return {db_types => \%types, common_map => \%common};
}

DBIx::QuickORM::Registry::Dialect->register(drivers => ['Pg']);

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
