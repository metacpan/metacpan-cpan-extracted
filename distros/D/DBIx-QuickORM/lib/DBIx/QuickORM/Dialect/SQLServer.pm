package DBIx::QuickORM::Dialect::SQLServer;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/confess/;
use DBI();

use parent 'DBIx::QuickORM::Dialect';
use DBIx::QuickORM::Registry::Dialect;
use DBIx::QuickORM::Util qw/is_sql/;
use Role::Tiny::With qw/with/;
# DriverTransactions supplies begin_root(), commit_root(), rollback_root(), init_session_level() and
# reset_session_level().
with 'DBIx::QuickORM::Role::Dialect::DriverTransactions';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Dialect::SQLServer - Microsoft SQL Server dialect.

=head1 DESCRIPTION

The dialect for Microsoft SQL Server, through L<DBD::ODBC> and Microsoft's
ODBC driver. The ORM uses it to write SQL, bind values, and read the catalog
on SQL Server.

=head1 SYNOPSIS

=for highlighter language=perl

    my $dialect = DBIx::QuickORM::Dialect->for_dbh($dbh);    # this class for DBD::ODBC on SQL Server

    my $sqlserver = DBIx::QuickORM::Dialect->for_name('sqlserver');

The examples on this page use the C<$dialect>, C<$dbh>, and C<$sqlserver>
above. For more details see L<DBIx::QuickORM::Manual::Dialects>.

=head1 CONNECTING

QuickORM reaches SQL Server through L<DBD::ODBC> and Microsoft's ODBC Driver
for SQL Server (C<msodbcsql>). That driver is not on CPAN. Install it from
Microsoft. Build the DSN like this:

    my $driver = 'ODBC Driver 18 for SQL Server';
    my $dsn    = "dbi:ODBC:DRIVER={$driver};Server=sql.example.com,1433;Database=app;Encrypt=yes";
    my $user   = 'app_user';
    my $pass   = 'app_password';

Then give the ORM a sub that connects, and run a query:

    my $orm = DBIx::QuickORM->new(
        connect => sub { DBI->connect($dsn, $user, $pass, {RaiseError => 1, AutoCommit => 1}) },
    );

    my $count = $orm->handle('users')->count;

The DSN parts:

=over 4

=item * C<DRIVER> - The driver's name in F<odbcinst.ini>. Microsoft's package registers C<ODBC Driver 18 for SQL Server>. You can give the path of the driver's library instead, such as C</opt/microsoft/msodbcsql18/lib64/libmsodbcsql-18.7.so.2.1>.

=item * C<Server> - The host, a comma, and the port. SQL Server listens on 1433 by default.

=item * C<Database> - The database the session opens in.

=item * C<Encrypt=yes> - The connection uses TLS, and the driver checks the server's certificate against the certificates the system trusts.

=item * C<TrustServerCertificate=yes> - Skips the certificate check. Use it only for a local test server, such as a server with a self-signed certificate.

=back

Use L<DBD::ODBC> built with Unicode support, which is the default on Linux.
Store text in C<nvarchar>. A C<varchar> column holds only the characters of
the database's code page, unless its collation is a UTF-8 one.

To set the isolation level, pass C<isolation> to C<new()>. Do not send
C<SET TRANSACTION ISOLATION LEVEL> in the C<connect> sub, because the ORM does
not see a level that you set through the database handle. If the ORM's
C<isolation> is C<read committed>, the default, its transactions then run at
your level, until a transaction at another level sets the level again.

=head1 DIFFERENCES

This dialect keeps most defaults of L<DBIx::QuickORM::Dialect>. It differs
from the base in these ways:

=over 4

=item * Transactions open and end through the driver, and savepoints have no release.

=item * Writes return their rows with C<OUTPUT>, except on a table with an enabled trigger (L</"TABLES WITH TRIGGERS">).

=item * If a transaction needs another isolation level, the ORM sets the level for the session, and sets it back when the transaction ends.

=item * QuickORM cannot use SQL Server's temporary tables, and SQL Server has no temporary views.

=item * Errors are classified by their message.

=back

SQL Server itself differs from other databases in these ways:

=over 4

=item * SQL Server has no session time zone. The ORM's C<time_zone> applies only to a floating DateTime that you write to a C<datetimeoffset> field. A C<datetimeoffset> value keeps its own offset. C<SYSDATETIMEOFFSET()> uses the server's zone.

=item * A C<UNIQUE> constraint allows only one row with a NULL.

=item * When a transaction is chosen as a deadlock victim or hits a snapshot update conflict, SQL Server ends the whole transaction, even inside a nested one. The ORM then marks every enclosing transaction failed, so you can only roll them back (L<DBIx::QuickORM::Manual::Transactions/A FAILED STATEMENT>).

=back

=head1 TABLES WITH TRIGGERS

SQL Server refuses C<OUTPUT> on a table with an enabled trigger, so the ORM
writes to such a table without it. The ORM reads the row count from
C<@@ROWCOUNT> and a generated key from C<SCOPE_IDENTITY()>, then reads the row
back by its key.

A write can also run a trigger of another table. If C<posts.user_id> has
C<ON DELETE CASCADE>, deleting a user also deletes posts, and this runs the
delete trigger of C<posts>. SQL Server skips that trigger without an error if
the C<DELETE> has an C<OUTPUT> clause (tested on SQL Server 2025). So if the
deletes of a table can run such a trigger, the ORM sends all of them without
C<OUTPUT>. It does the same for updates, whichever fields they change.

The scan finds both kinds of tables. After you add or remove a trigger, or a
foreign key with an action, run the scan again:

    my $orm = DBIx::QuickORM->new(
        connect => $connect,
        rescan  => 1,
    );

These cases need extra care:

=over 4

=item * C<insert_many()> cannot return rows with generated keys, because the database cannot return the keys, and an identity column refuses a key that you give. Pass C<< count => 1 >>.

=item * If you give the ORM a C<db_map> in place of a scan, set C<< triggers => 1 >> on the record of each table with an enabled trigger. Without it, writes to the table fail with the server's error 334 about C<OUTPUT>. If the deletes or updates of a table run a trigger of another table, set C<triggers> to C<'delete'>, C<'update'>, or C<'delete update'>. Without it, the server skips that trigger.

=item * The scan does not set C<triggers> on an updatable view. In the C<db_map>, give the view's record the C<triggers> of its table.

=item * SQL Server shows a login only the triggers of tables on which it has a permission. If your login has none on the other table, the scan misses the trigger, and the server skips it without an error. Grant the login C<VIEW DEFINITION> on that table, or set C<triggers> in a C<db_map>.

=item * A view with an C<INSTEAD OF INSERT> trigger cannot return a generated key, because C<SCOPE_IDENTITY()> is NULL there. Outside a transaction, under the default C<read_back> mode, the insert croaks and nothing is written. Inside a transaction, or with C<< read_back => 'off' >>, the row is written, and the returned row has no primary key.

=back

Row counts are right for these tables and views, even when a trigger without
C<SET NOCOUNT ON> sends counts of its own. SQL with several statements given
to C<bulk_write()> on the connection gets the count of its last statement.

=head1 GEOGRAPHY, GEOMETRY, AND HIERARCHYID FIELDS

L<DBD::ODBC> 1.61 cannot fetch a C<geography> or C<geometry> value. Leave
these fields out of reads with C<auto_omit>, or with C<omit> for single fields
(L<DBIx::QuickORM/CONSTRUCTION>). Then read them as text through SQL.

In this example, the table C<places> has a C<geography> field C<loc> and a
C<hierarchyid> field C<node>:

    my $orm = DBIx::QuickORM->new(
        connect   => $connect,
        auto_omit => {db_types => ['geography', 'geometry']},
    );

    # reading the row back would fetch loc
    my $office = $orm->insert(places => {name => 'Office', loc => 'POINT(1 2)', node => '/1/2/'}, read_back => 'off');

    my $text = $orm->handle('places')->where({name => 'Office'})->fields({
        wkt  => \'loc.STAsText()',     # 'POINT (1 2)'
        path => \'node.ToString()',    # '/1/2/'
    })->only;

=over 4

=item * C<geography> and C<geometry> - Write a value as WKT text, such as C<POINT(1 2)>, and pass C<< read_back => 'off' >>. If the ORM reads the value back, the driver croaks.

=item * C<hierarchyid> - Write a value as text, such as C</1/2/>. A plain read returns the hex of its bytes, such as C<5B40>.

=item * User CLR types - QuickORM does not support writing these fields.

=back

The scan finds all of these fields, with C<string> affinity.

=head1 ATTRIBUTES AND METHODS

This section lists only what this class adds or changes. See
L<DBIx::QuickORM::Dialect> for the rest, and for the arguments.

=over 4

=item $dialect->begin_root($conn, $level)

Through ODBC, C<BEGIN TRANSACTION> fails while the handle commits
each statement, so transactions open and end through the driver (see
L<DBIx::QuickORM::Role::Dialect::DriverTransactions>). The level is set for
the session before the driver opens the transaction.

B<NOTES:>

=over 4

=item 1.

A level set by a prepared statement ends with that statement, so the ORM sends the C<SET> without preparing it. The level then lasts for the session, until the ORM sets it back.

=item 2.

The C<SET> runs before the driver opens the transaction, since SQL Server refuses C<SNAPSHOT> once a transaction has started.

=item 3.

The ORM sends the C<SET> only when a transaction needs a level other than the session's. After that transaction, it sets the session back to the ORM's default level. That is the C<isolation> given to C<new()>, or C<read committed>.

=back

=item @sql = $dialect->session_isolation_sql($level)

Returns C<SET TRANSACTION ISOLATION LEVEL $level>, which sets the level for
the session.

    my @sql = $sqlserver->session_isolation_sql('SERIALIZABLE');    # ('SET TRANSACTION ISOLATION LEVEL SERIALIZABLE')

=item $dialect->set_session_level($conn, $level)

Sets the session's isolation level. Sends the C<SET> from
C<session_isolation_sql()> unprepared, so the level lasts for the session.
Returns nothing.

=item $bool = $dialect->supports_isolation

Returns true.

    my $levels = $sqlserver->supports_isolation;    # 1

=item @levels = $dialect->isolation_levels

Returns the four standard levels and C<SNAPSHOT>.

    my @levels = $sqlserver->isolation_levels;    # ('READ UNCOMMITTED', 'READ COMMITTED', 'REPEATABLE READ', 'SERIALIZABLE', 'SNAPSHOT')

B<NOTES:>

=over 4

=item 1.

C<snapshot> needs C<ALLOW_SNAPSHOT_ISOLATION ON> for the database.

=back

=item $sql = $dialect->savepoint_sql($name)

=item @sql = $dialect->release_savepoint_sql($name)

=item $sql = $dialect->rollback_to_savepoint_sql($name)

Return C<SAVE TRANSACTION $name>, an empty list, and
C<ROLLBACK TRANSACTION $name>. A savepoint ends with its transaction.

    my $open = $sqlserver->savepoint_sql('qorm_txn_2');                # 'SAVE TRANSACTION qorm_txn_2'
    my $undo = $sqlserver->rollback_to_savepoint_sql('qorm_txn_2');    # 'ROLLBACK TRANSACTION qorm_txn_2'

=item $bool = $dialect->supports_returning_insert(\%table)

=item $bool = $dialect->supports_returning_update(\%table)

=item $bool = $dialect->supports_returning_delete(\%table)

=item $sql = $dialect->returning_write_sql($kind, $head, $tail, \@fields)

SQL Server returns written rows with an C<OUTPUT> clause, which goes before
C<VALUES> or C<WHERE>. The C<supports_returning_*()> methods return true,
except for a table with an enabled trigger, and for the updates or deletes of a
table that can run a trigger of another table through a foreign key action.
C<returning_write_sql()> puts the C<OUTPUT> clause between C<$head> and
C<$tail>.

    my $returning = $sqlserver->supports_returning_insert;    # 1
    my $sql       = $sqlserver->returning_write_sql(delete => 'DELETE FROM "users"', ' WHERE "id" = ?', ['id']);
    # 'DELETE FROM "users" OUTPUT deleted."id" WHERE "id" = ?'

B<NOTES:>

=over 4

=item 1.

For a table with an enabled trigger, see L</"TABLES WITH TRIGGERS">.

=item 2.

Confesses if C<$head> is empty, since C<OUTPUT> has no place to go.

=back

=item $bool = $dialect->supports_upsert(\%table, $map, \@updates)

=item $bool = $dialect->supports_upsert(\%table, $map, \@updates, \%row)

=item $sql = $dialect->upsert_value_sql($field)

=item ($head, $tail) = $dialect->upsert_write_sql(\%table, \@fields, \@rows, \@by, \@updates)

SQL Server writes an upsert as one C<MERGE>. C<supports_upsert()> returns false
for a view, for a table with an enabled trigger, and for a row that gives a
value for an identity field or a value with C<sql()>. C<upsert()> then reads the
row first.

    my $table = {name => 'users', fields => {email => {}, name => {}}};
    my $name  = $sqlserver->upsert_value_sql('name');    # _qorm_new."new name"
    my ($head, $tail) = $sqlserver->upsert_write_sql($table, ['email', 'name'], ['(?, ?)'], ['email'], [['name', $name]]);
    # $head:
    # MERGE INTO "users" WITH (HOLDLOCK)
    #     USING (VALUES (?, ?)) AS _qorm_new ("new email", "new name")
    #     ON ("users"."email" = _qorm_new."new email")
    #     WHEN MATCHED THEN UPDATE SET "name" = _qorm_new."new name"
    #     WHEN NOT MATCHED THEN INSERT ("email", "name")
    #         VALUES (_qorm_new."new email", _qorm_new."new name")
    # $tail: ;

B<NOTES:>

=over 4

=item 1.

SQL Server refuses a C<MERGE> that inserts a value into an identity field, even when the row is already stored.

=item 2.

C<HOLDLOCK> makes another session that writes the same key wait. Without it, both sessions could try to insert the row. It locks the gap between two stored keys, so sessions that insert different new keys can deadlock (L<DBIx::QuickORM::Manual::Upsert/CONCURRENT UPSERTS>).

=item 3.

C<VALUES> gives each column one type for all rows. A value with C<sql()> in one row could then change the value of another row, so such rows are not written with C<MERGE>.

=back

=item $sql = $dialect->lock_select_sql($table, $select_sql)

Returns C<$select_sql> rewritten so that it locks the rows it reads. SQL
Server has no C<SELECT ... FOR UPDATE>, so this adds the table hint
C<WITH (UPDLOCK, ROWLOCK)> after the first C<FROM> that names C<$table>. If
no C<FROM> names C<$table>, the query is returned unchanged. The ORM locks
rows this way in three queries:

=over 4

=item * The read of an upsert's row by its C<by> values, unless the upsert is one C<MERGE> that returns the row.

=item * The query that selects the keys for C<mark_deleted>.

=item * The read of a row by its key after a write.

=back

The last two run only for a write that cannot use C<OUTPUT>, such as a write
to a table with an enabled trigger. Under the C<read_back> mode C<'txn'>, the
read after a write runs for every table.

    my $sql = $sqlserver->lock_select_sql(posts => 'SELECT "id" FROM "posts" WHERE "views" > ?');
    # 'SELECT "id" FROM "posts" WITH (UPDLOCK, ROWLOCK) WHERE "views" > ?'

=item $case = $dialect->uuid_case

Returns C<upper>, because SQL Server returns C<uniqueidentifier> values in
upper case.

    my $case = $sqlserver->uuid_case;    # 'upper'

=item $n = $dialect->bind_limit

=item $rows = $dialect->insert_rows_limit

Return 2000 and 1000. SQL Server takes at most 2100 parameters in a request,
and the driver uses some of them. One C<INSERT ... VALUES> takes at most 1000
rows.

    my $binds = $sqlserver->bind_limit;           # 2000
    my $rows  = $sqlserver->insert_rows_limit;    # 1000

=item $bool = $dialect->reruns_failed_statements

Returns false. If a write that also selects C<@@ROWCOUNT> fails, its statement
handle keeps the connection busy until it is destroyed, and every other query
fails (L<DBD::ODBC> 1.61, Microsoft's driver 18). The ORM therefore empties its
cache of prepared statements after an error.

    my $reruns = $sqlserver->reruns_failed_statements;    # 0

=item $sql = $dialect->limit_sql($limit, $offset, $ordered)

Returns C<OFFSET $offset ROWS FETCH NEXT $limit ROWS ONLY>. The offset is 0
when not given, and C<FETCH> is left out when there is no limit.

    my $page = $sqlserver->limit_sql(10, 20, 1);    # 'OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY'
    my $any  = $sqlserver->limit_sql(10, undef, 0);
    # 'ORDER BY (SELECT NULL) OFFSET 0 ROWS FETCH NEXT 10 ROWS ONLY'

B<NOTES:>

=over 4

=item 1.

SQL Server takes C<OFFSET> only after C<ORDER BY>, so a query without an order gets C<ORDER BY (SELECT NULL)>, which keeps the database's order.

=item 2.

C<FETCH> refuses 0 rows. For a limit of 0, the clause uses the largest possible C<OFFSET> instead, so no rows come back.

=back

=back

=cut

sub db_type_keys             { ('sqlserver', 'any') }
sub bind_limit               { 2000 }
sub insert_rows_limit        { 1000 }
sub reruns_failed_statements { 0 }

# A record's triggers are 1 when the table has an enabled trigger. SQL Server refuses OUTPUT there. Otherwise they name
# the writes that can run a trigger of another table through a foreign key action. OUTPUT would keep that trigger from
# running.
sub supports_returning_insert { $_[1] && ($_[1]->{triggers} // '') eq '1'         ? 0 : 1 }
sub supports_returning_update { $_[1] && ($_[1]->{triggers} // '') =~ m/1|update/ ? 0 : 1 }
sub supports_returning_delete { $_[1] && ($_[1]->{triggers} // '') =~ m/1|delete/ ? 0 : 1 }

# MERGE cannot name an identity column in its INSERT part, even when every row is already stored. Its OUTPUT clause fails
# on a table with a trigger.
# The source of the MERGE gives each column one type for all rows, so an sql() value in one row could change the plain
# value of another. It also refuses sql('DEFAULT') and NEXT VALUE FOR.
sub supports_upsert {
    my $self = shift;
    my ($t, undef, undef, $row) = @_;
    return 0 if $t->{view} || $t->{triggers};
    return 1 unless $row;
    my $values = $row->{values};
    return (grep { is_sql($values->{$_}) || $t->{fields}->{$_}->{db_refuses_value} } keys %$values) ? 0 : 1;
}

sub upsert_value_sql { '_qorm_new.' . $_[0]->quote_identifier("new $_[1]") }

sub upsert_write_sql {
    my $self = shift;
    my ($t, $names, $rows, $by, $updates) = @_;
    my $source = '(VALUES ' . join(', ' => @$rows) . ') AS _qorm_new (' . join(', ' => map { $self->quote_identifier("new $_") } @$names) . ')';
    return ($self->_merge_sql($t, ' WITH (HOLDLOCK)', $source, $names, $by, $updates), ';');
}

sub returning_write_sql {
    my $self = shift;
    my ($kind, $head, $tail, $fields) = @_;
    confess "bulk_write() cannot mark deleted rows: the " . $self->name . " dialect needs the DELETE to start with 'DELETE FROM <table>', but it is: $tail" unless length $head;
    my $from = $kind eq 'delete' ? 'deleted' : 'inserted';
    return "$head OUTPUT " . join(', ' => map { "$from." . $self->quote_identifier($_) } @$fields) . $tail;
}

sub lock_select_sql {
    my $self = shift;
    my ($table, $sql) = @_;
    my $from = ' FROM ' . $self->quote_identifier($table);
    $sql =~ s/\Q$from\E(?=\s|\z)/$from WITH (UPDLOCK, ROWLOCK)/;
    return $sql;
}

sub supports_isolation { 1 }
sub isolation_levels   { ($_[0]->SUPER::isolation_levels, 'SNAPSHOT') }
sub uuid_case          { 'upper' }

# A SET run as a prepared statement lasts only for that statement, so this sends it unprepared and the level lasts
# for the session. It runs after a transaction too, when $conn->do() may still refuse every statement, so it goes
# straight to the handle.
sub set_session_level {
    my $self = shift;
    my ($conn, $level) = @_;
    $conn->dbh->prepare($_, {odbc_execdirect => 1})->execute for $self->session_isolation_sql($level);
    return;
}

sub session_isolation_sql {
    my $self = shift;
    my ($level) = @_;
    $self->check_isolation($level);
    return ("SET TRANSACTION ISOLATION LEVEL $level");
}

sub savepoint_sql             { "SAVE TRANSACTION $_[1]" }
sub release_savepoint_sql     { () }
sub rollback_to_savepoint_sql { "ROLLBACK TRANSACTION $_[1]" }

my $NO_ROWS = '9223372036854775807';

sub limit_sql {
    my $self = shift;
    my ($limit, $offset, $ordered) = @_;
    return '' unless defined($limit) || defined($offset);
    my $sql = $ordered ? '' : 'ORDER BY (SELECT NULL) ';

    # FETCH refuses 0 rows, but no table has a row past the largest offset.
    return $sql . "OFFSET $NO_ROWS ROWS" if defined($limit) && !$limit;

    $sql .= 'OFFSET ' . ($offset // 0) . ' ROWS';
    $sql .= " FETCH NEXT $limit ROWS ONLY" if defined $limit;
    return $sql;
}

=pod

=over 4

=item $dialect->init_session($dbh, $time_zone)

=item $dialect->init_session($dbh, $time_zone, $level)

Runs C<SET DATEFORMAT ymd>, so SQL Server reads C<2026-03-04> as March 4 in
every language. If given a level, it also runs
C<session_isolation_sql($level)>. It raises the handle's C<LongReadLen> to 64
MiB if that is still DBI's default of 80 bytes.

    $dialect->init_session($dbh, 'UTC');

    my $long = $dbh->{LongReadLen};    # 67108864

B<NOTES:>

=over 4

=item 1.

C<$time_zone> is not used, since SQL Server has no session time zone.

=item 2.

L<DBD::ODBC> refuses to fetch a C<nvarchar(max)>, C<varbinary(max)>, or C<json> value longer than C<LongReadLen>. Set C<LongReadLen> on the handle in your C<connect> sub to allow longer values.

=back

=item $ns = $dialect->namespace($dbh)

Returns C<SCHEMA_NAME()>, the session's default schema.

    my $ns = $dialect->namespace($dbh);    # 'dbo'

=item $key = $dialect->scan_cache_key($dbh, $namespace)

Returns the base key with the current database, C<DB_NAME()>, added.

    my $key = $dialect->scan_cache_key($dbh, $dialect->namespace($dbh));

=back

=cut

# DBI's default LongReadLen of 80 bytes is too small for nvarchar(max), varbinary(max), and json values. A handle
# whose LongReadLen was changed from DBI's default keeps its own.
use constant LONG_READ_LEN => 64 * 1024 * 1024;

# One batch. do() runs it without preparing it, so a level it sets lasts for the session.
sub init_session {
    my $self = shift;
    my ($dbh, undef, $level) = @_;
    $dbh->{LongReadLen} = LONG_READ_LEN if ($dbh->{LongReadLen} // 80) == 80;
    return $dbh->do(join '; ' => 'SET DATEFORMAT ymd', ($level ? $self->session_isolation_sql($level) : ()));
}

sub namespace_sql    { 'SCHEMA_NAME()' }
sub scan_key_columns { 'DB_NAME()' }

# SQL_DBMS_VER, such as 17.00.5075, needs no query.
sub read_server_version { $_[0]->version_number($_[1]->get_info(18)) }

=pod

=over 4

=item $sql = $dialect->counted_write_sql(\%table, $sql, $key_field)

If the table's record has C<triggers>, adds C<SELECT @@ROWCOUNT> to the write,
since the trigger's own row counts reach the driver first. With
C<$key_field>, the C<SELECT> also reads the key generated for that field by
the insert, since SQL Server reports it only to the statement that ran the
insert.
For any other table, returns C<$sql> unchanged.

    my $users = {name => 'users', triggers => 1};
    my $sql   = $sqlserver->counted_write_sql($users, 'DELETE FROM "users" WHERE "id" = ?');
    # DELETE FROM "users" WHERE "id" = ?
    # ; SELECT @@ROWCOUNT

=item $count = $dialect->write_count($sth, \%table)

If the table's record has C<triggers>, reads the row count that the write
selected from C<$sth>, and finishes it. For any other table, returns
C<< $sth->rows >>.

    my $count = $sqlserver->write_count($sth, $table);

=item $id = $dialect->last_insert_id($dbh, $table, $field, $sth)

Returns the key that C<write_count()> read from C<$sth>, the insert's
statement handle. Returns undef without C<$sth>.

    my $id = $sqlserver->last_insert_id($dbh, 'users', 'id');    # undef

B<NOTES:>

=over 4

=item 1.

The ORM does not use C<@@IDENTITY>. It returns the key of the last insert run by any trigger, which may be another table's.

=back

=back

=cut

# The SELECT starts on a new line, so a trailing -- comment in bulk_write() SQL does not swallow it.
sub counted_write_sql {
    my $self = shift;
    my ($t, $sql, $key_field) = @_;
    return $sql unless $t && $t->{triggers};
    my $select = '@@ROWCOUNT';
    if (defined $key_field) {
        my $object = $self->quote_literal($self->quote_identifier($t->{name}));
        my $column = $self->quote_literal($key_field);
        $select .= ", CASE WHEN COLUMNPROPERTY(OBJECT_ID($object), $column, 'IsIdentity') = 1 THEN SCOPE_IDENTITY() END";
    }
    return "$sql\n; SELECT $select";
}

# DBD::ODBC moves past the row counts of the write and its triggers to the result of the SELECT by itself. The
# SELECT holds the count, then any key the insert selected, which is kept on the handle for last_insert_id(). So the
# ORM must call write_count() before last_insert_id() on the same handle.
sub write_count {
    my $self = shift;
    my ($sth, $t) = @_;
    return $sth->rows unless $t && $t->{triggers};
    my ($count, $id) = $sth->fetchrow_array;
    $sth->finish;
    $sth->{private_quickorm_key} = $id;
    return $count;
}

# Reads the key that write_count() stored on the same handle, so write_count() must run first.
sub last_insert_id {
    my $self = shift;
    my (undef, undef, undef, $sth) = @_;
    return $sth ? $sth->{private_quickorm_key} : undef;
}

=pod

=over 4

=item $kind = $dialect->error_kind($native, $state, $errstr)

Reads the kind from the error message, since DBD::ODBC reports the same code
for every error, and its SQLSTATE often belongs to a later message.

    my $pre  = '[Microsoft][ODBC Driver 18 for SQL Server][SQL Server]';
    my $kind = $sqlserver->error_kind(1, '01000', "${pre}Cannot insert the value NULL into column 'name'");
    # 'not_null_violation'

B<NOTES:>

=over 4

=item 1.

C<error_kind()> recognizes only SQL Server's English messages. For a login whose language is not English, it returns undef, and C<txn()> with C<retry> does not run its block again after a deadlock. Send C<SET LANGUAGE us_english> in the C<connect> sub to prevent that.

=item 2.

It recognizes unique, not null, foreign key, and check violations, deadlocks, snapshot update conflicts (C<serialization_failure>), and lock timeouts. For any other error it returns undef.

=back

=back

=cut

my @MESSAGE_KIND = (
    [qr/Violation of (?:PRIMARY|UNIQUE) KEY constraint/                               => 'unique_violation'],
    [qr/Cannot insert duplicate key row in object/                                    => 'unique_violation'],
    [qr/Cannot insert the value NULL into column/                                     => 'not_null_violation'],
    [qr/conflicted with the (?:SAME TABLE )?(?:FOREIGN KEY|REFERENCE)\b.* constraint/ => 'foreign_key_violation'],
    [qr/conflicted with the CHECK constraint/                                         => 'check_violation'],
    [qr/was deadlocked on .*deadlock victim/s                                         => 'deadlock'],
    [qr/Snapshot isolation transaction aborted due to update conflict/                => 'serialization_failure'],
    [qr/Lock request time out period exceeded/                                        => 'lock_timeout'],
);

sub error_kind { $_[0]->_kind_from_text($_[3], \@MESSAGE_KIND) }

=pod

=over 4

=item ($parser, $formatter) = $dialect->datetime_format

Returns L<DateTime::Format::Pg> as the parser, and no formatter.

    my ($parser, $formatter) = $sqlserver->datetime_format;    # ('DateTime::Format::Pg', undef)

B<NOTES:>

=over 4

=item 1.

L<DBIx::QuickORM::Type::DateTime> then writes values itself, with up to 9 digits of fractional seconds. SQL Server rounds them to the column's scale, at most 7 digits.

=back

=item \%map = $dialect->db_type_map

Returns the column types of SQL Server and the ones it uses for common names, in
the form documented in L<DBIx::QuickORM::Dialect>.

    my $time = $sqlserver->type_facts('datetimeoffset')->{time};    # 'timestamptz'

B<NOTES:>

=over 4

=item 1.

C<datetime2> has no zone, so it keeps the wall clock time of the value written.

=item 2.

C<timestamp> is the old name of C<rowversion>. It holds a version number, not a time.

=back

=item $attrs = $dialect->bind_attrs(\%field)

Returns C<< {TYPE => SQL_WVARCHAR} >> for fields whose text would otherwise be
refused or stored wrong. It returns undef for every other field, binary ones included.
The fields are:

=over 4

=item * C<datetimeoffset>, so that it takes fractional seconds.

=item * C<geography>, C<geometry>, and C<hierarchyid>, so that they take text such as C<POINT(1 2)> or C</1/2/>.

=item * C<decimal>, C<numeric>, C<money>, and C<smallmoney>, so that they take every digit that the column can hold.

=item * C<sql_variant>, so that it keeps characters outside ASCII.

=back

    my $attrs = $sqlserver->bind_attrs({type => 'datetimeoffset'});    # {TYPE => SQL_WVARCHAR}

=item $attrs = $dialect->binary_bind_attrs

Returns undef. DBD::ODBC then asks the server for the parameter's type.

    my $attrs = $sqlserver->binary_bind_attrs;    # undef

B<NOTES:>

=over 4

=item 1.

C<SQL_VARBINARY> refuses a value over 8000 bytes, and C<SQL_LONGVARBINARY> cannot be compared with a C<varbinary> column.

=back

=item $affinity = $dialect->affinity($db_type)

Adds SQL Server's types to the base: C<bit> is C<boolean>, C<image> and
C<rowversion> are C<binary>, and C<money> and C<smallmoney> are C<numeric>.

    my $flag = $sqlserver->affinity('bit');           # 'boolean'
    my $raw  = $sqlserver->affinity('rowversion');    # 'binary'

=item \%field = $dialect->field_facts($db_type, $base_db_type, $db_fills, $db_refuses_value, $db_fills_after_insert, $identity)

Marks the field with C<db_refuses_value> when C<$identity> is true, since an
identity column takes no value unless C<IDENTITY_INSERT> is on.

    my $id = $sqlserver->field_facts('int', undef, 1, undef, undef, 1);
    # db_fills 1, db_refuses_value 1

=back

=cut

# With no type, DBD::ODBC asks the server for each parameter's type. A forced SQL_VARBINARY refuses values longer than
# 8000 bytes, and SQL_LONGVARBINARY cannot be compared with varbinary.
sub binary_bind_attrs { undef }
sub datetime_format   { ('DateTime::Format::Pg', undef) }

# The ODBC driver refuses some or all text for these types unless the value is bound as text. It refuses a decimal
# string longer than the column's precision, such as one with 19 digits and a decimal point for decimal(19,4). For a
# sql_variant, DBD::ODBC would send a string's internal bytes.
my %TEXT_BIND = map { $_ => 1 } qw/datetimeoffset geography geometry hierarchyid decimal numeric money smallmoney sql_variant/;

sub bind_attrs {
    my $self = shift;
    my ($field) = @_;
    return {TYPE => DBI::SQL_WVARCHAR()} if $field && $TEXT_BIND{$field->{type} // ''};
    return $self->SUPER::bind_attrs(@_);
}

sub field_facts {
    my $self  = shift;
    my $field = $self->SUPER::field_facts(@_[0 .. 4]);
    $field->{db_refuses_value} = 1 if $_[5];
    return $field;
}

# {{{ Schema building

=pod

=over 4

=item $sql = $dialect->identity_sql($table, \%field, $inline_pk)

Returns C<IDENTITY(1,1)>.

    my $sql = $sqlserver->identity_sql('posts', {name => 'id'}, 0);    # IDENTITY(1,1)

=item $sql = $dialect->generated_sql($expression)

Returns C<AS ($expression) PERSISTED>. The column is written with no type,
since a computed column takes its type from the expression.

    my $sql = $sqlserver->generated_sql('views * 2');    # AS (views * 2) PERSISTED

=item $sql = $dialect->quote_binary($dbh, $bytes)

Returns a C<0x> literal.

    my $literal = $sqlserver->quote_binary(undef, "\xDE\xAD");    # 0xdead

=item $sql = $dialect->quote_literal($value)

Adds the C<N> prefix to a string holding characters outside ASCII, so SQL
Server keeps them.

    my $text = $sqlserver->quote_literal("caf\x{e9}");    # N'café'

=item $sql = $dialect->fk_action_sql($action)

Writes C<restrict> as C<NO ACTION>. SQL Server has no C<RESTRICT>, and
C<NO ACTION> refuses the same changes.

    my $sql = $sqlserver->fk_action_sql('restrict');    # NO ACTION

=item $sql = $dialect->setting_sql($name, $value)

Returns C<SET $name $value>, with no C<=>. A number or a single word such as
C<ON> is written as given, and other text is quoted.

    my $sql = $sqlserver->setting_sql(LOCK_TIMEOUT => 5000);    # SET LOCK_TIMEOUT 5000

=item @sql = $dialect->create_enum_sql($name, \@values)

=item ($db_type, $check) = $dialect->enum_column($column, $enum, \@values)

SQL Server has no enum types. C<create_enum_sql()> returns an empty list, and
a column of the enum is an C<nvarchar> as wide as the longest value, with a
check.

    my ($type, $check) = $sqlserver->enum_column('mood', 'mood', ['happy', 'sad']);
    # 'nvarchar(5)' and q{"mood" IN ('happy', 'sad')}

=item $why = $dialect->temp_refused

Returns a string that says why the ORM cannot use SQL Server's temporary
tables. SQL Server has no temporary views.

    my $ok = eval { $sqlserver->create_table_as_sql(busy => 'SELECT 1', temp => 1); 1 };    # croaks with the reason

B<NOTES:>

=over 4

=item 1.

A temporary table's name must start with C<#>, and a table created by a prepared statement is dropped when the statement ends. The ORM prepares every statement it runs on a table.

=item 2.

This is a known limitation. Temporary tables need the ORM to create and use them through ODBC's direct execution (C<odbc_execdirect>). The ORM uses direct execution only for its session setup and transaction statements.

=back

=back

=cut

sub identity_sql  { 'IDENTITY(1,1)' }
sub generated_sql { "AS ($_[1]) PERSISTED" }
sub quote_binary  { '0x' . unpack('H*', $_[2]) }

sub quote_literal {
    my $self    = shift;
    my ($value) = @_;
    my $sql     = $self->SUPER::quote_literal($value);
    return defined($value) && $value =~ m/[^\x00-\x7F]/ ? "N$sql" : $sql;
}

sub fk_action_sql {
    my $self = shift;
    my ($action) = @_;
    return 'NO ACTION' if lc($action // '') eq 'restrict';    # refuses the same changes
    return $self->SUPER::fk_action_sql($action);
}

sub setting_sql {
    my $self = shift;
    my ($name, $value) = @_;
    # ON, OFF, and other keyword values are written bare. SQL Server refuses them quoted.
    return "SET $name " . (defined($value) && $value =~ m/^\w+\z/ ? $value : $self->_setting_value($value));
}

sub create_enum_sql { () }

sub enum_column {
    my $self = shift;
    my ($column, $enum, $values) = @_;
    my $width = 1;
    length($_) > $width and $width = length($_) for @$values;
    return ("nvarchar($width)", $self->_enum_check($column, $values));
}

# A computed column has no type of its own.
sub column_parts {
    my $self  = shift;
    my $parts = $self->SUPER::column_parts(@_);
    $parts->{type} = '' if defined $_[1]->{generated};
    return $parts;
}

sub temp_refused { "QuickORM cannot use SQL Server temporary tables: their names start with '#', and one created by a prepared statement is dropped when the statement ends" }

# }}} Schema building

# {{{ Scanning

=pod

=over 4

=item $sql = $dialect->tables_sql($dbh)

=item $sql = $dialect->fields_sql($dbh)

=item $sql = $dialect->pk_sql($dbh)

=item $sql = $dialect->unique_sql($dbh)

=item $sql = $dialect->fk_sql($dbh)

These return the scan queries. They read the C<sys> catalog views for the
tables and views of the session's default schema in the current database.

    my $rows = $dbh->selectall_arrayref($dialect->pk_sql($dbh, undef));    # [['posts', 'id'], ['users', 'id']]

B<NOTES:>

=over 4

=item 1.

A field's type is written as declared, such as C<nvarchar(50)>, C<varbinary(max)>, or C<decimal(10,2)>. A field of an alias type has the alias as its type, and its base type sets its affinity.

=item 2.

SQL Server's catalog names the C<rowversion> type C<timestamp>. The scan calls it C<rowversion>, so it is not taken for a date and time.

=item 3.

Identity, computed, and C<rowversion> fields are marked C<db_fills> and C<db_refuses_value>. A field with a default is marked C<db_fills>.

=item 4.

Unique keys come from unique constraints and unique indexes. Filtered indexes are left out, and so are C<INCLUDE> columns.

=item 5.

C<tables_sql()> also returns the C<triggers> of each record, which is 1 for a table or view with an enabled trigger. For any other table, it names the writes that run a trigger of another table through a foreign key action: C<delete>, C<update>, or C<delete update>.

=item 6.

A foreign key to a table in another schema is left out.

=back

=back

=cut

# steps lists each write that changes another table through a foreign key action, and the write that arrives there. runs
# follows them back from the enabled triggers. It needs no limit, since SQL Server refuses keys whose deletes or updates
# form a cycle. By default the server stops it with an error after 100 steps.
sub tables_sql {
    return <<"    EOT";
        WITH steps AS (
            SELECT referenced_object_id AS id, 'delete' AS event, parent_object_id AS child, CASE delete_referential_action WHEN 1 THEN 'delete' ELSE 'update' END AS effect
              FROM sys.foreign_keys
             WHERE delete_referential_action > 0 AND is_disabled = 0
             UNION ALL
            SELECT referenced_object_id, 'update', parent_object_id, 'update'
              FROM sys.foreign_keys
             WHERE update_referential_action > 0 AND is_disabled = 0
        ), runs AS (
            SELECT tr.parent_id AS id, CASE te.type WHEN 3 THEN 'delete' ELSE 'update' END AS event
              FROM sys.triggers       tr
              JOIN sys.trigger_events te ON te.object_id = tr.object_id
             WHERE tr.is_disabled = 0 AND te.type IN (2, 3)
             UNION ALL
            SELECT s.id, s.event
              FROM runs  r
              JOIN steps s ON s.child = r.id AND s.effect = r.event
        )
        SELECT o.name, CASE o.type WHEN 'V' THEN 'view' END,
               CASE WHEN EXISTS (SELECT 1 FROM sys.triggers tr WHERE tr.parent_id = o.object_id AND tr.is_disabled = 0) THEN '1'
                    WHEN r.lo <> r.hi THEN 'delete update'
                    ELSE r.lo
               END
          FROM sys.objects o
     LEFT JOIN (SELECT id, MIN(event) AS lo, MAX(event) AS hi FROM runs GROUP BY id) r ON r.id = o.object_id
         WHERE o.schema_id = SCHEMA_ID()
           AND o.type IN ('U', 'V')
           AND o.is_ms_shipped = 0
        OPTION (MAXRECURSION 0)
    EOT
}

sub fields_sql {
    my $self = shift;
    my $type = $self->_type_sql('t.name');
    my $base = $self->_type_sql('st.name');
    return <<"    EOT";
        SELECT o.name, c.name,
               CASE WHEN t.is_user_defined = 1 THEN t.name ELSE $type END,
               CASE WHEN t.is_user_defined = 1 THEN $base END,
               CASE WHEN c.is_identity = 1 OR c.is_computed = 1 OR c.default_object_id <> 0 OR st.name = 'timestamp' THEN 1 END,
               CASE WHEN c.is_identity = 1 OR c.is_computed = 1 OR st.name = 'timestamp' THEN 1 END
          FROM sys.columns c
          JOIN sys.objects o  ON o.object_id = c.object_id
          JOIN sys.types   t  ON t.user_type_id = c.user_type_id
     LEFT JOIN sys.types   st ON st.user_type_id = c.system_type_id
         WHERE o.schema_id = SCHEMA_ID()
           AND o.type IN ('U', 'V')
           AND o.is_ms_shipped = 0
    EOT
}

sub pk_sql {
    return <<"    EOT";
        SELECT o.name, c.name
          FROM sys.indexes       i
          JOIN sys.objects       o  ON o.object_id = i.object_id
          JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
          JOIN sys.columns       c  ON c.object_id = ic.object_id AND c.column_id = ic.column_id
         WHERE o.schema_id = SCHEMA_ID()
           AND i.is_primary_key = 1
      ORDER BY o.name, ic.key_ordinal
    EOT
}

sub unique_sql {
    return <<"    EOT";
        SELECT o.name, i.name, c.name
          FROM sys.indexes       i
          JOIN sys.objects       o  ON o.object_id = i.object_id
          JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
          JOIN sys.columns       c  ON c.object_id = ic.object_id AND c.column_id = ic.column_id
         WHERE o.schema_id = SCHEMA_ID()
           AND i.is_unique = 1
           AND i.is_primary_key = 0
           AND i.has_filter = 0
           AND ic.is_included_column = 0
    EOT
}

sub fk_sql {
    return <<"    EOT";
        SELECT o.name, fk.name, c.name, ro.name, rc.name
          FROM sys.foreign_keys        fk
          JOIN sys.objects             o   ON o.object_id = fk.parent_object_id
          JOIN sys.objects             ro  ON ro.object_id = fk.referenced_object_id
          JOIN sys.foreign_key_columns fkc ON fkc.constraint_object_id = fk.object_id
          JOIN sys.columns             c   ON c.object_id = fkc.parent_object_id AND c.column_id = fkc.parent_column_id
          JOIN sys.columns             rc  ON rc.object_id = fkc.referenced_object_id AND rc.column_id = fkc.referenced_column_id
         WHERE o.schema_id = SCHEMA_ID()
           AND ro.schema_id = SCHEMA_ID()
      ORDER BY o.name, fk.name, fkc.constraint_column_id
    EOT
}

# The type with its size, as it is declared: nvarchar(50), varbinary(max), decimal(10,2), datetime2(3). The catalog's
# 'timestamp' is rowversion.
sub _type_sql {
    my $self   = shift;
    my ($name) = @_;
    my $len    = "CASE WHEN c.max_length = -1 THEN 'max' ELSE CAST(c.max_length AS VARCHAR(10)) END";
    my $nlen   = "CASE WHEN c.max_length = -1 THEN 'max' ELSE CAST(c.max_length / 2 AS VARCHAR(10)) END";
    return <<"    EOT";
        CASE WHEN $name IN ('char', 'varchar', 'binary', 'varbinary') THEN $name + '(' + $len + ')'
             WHEN $name IN ('nchar', 'nvarchar') THEN $name + '(' + $nlen + ')'
             WHEN $name IN ('decimal', 'numeric') THEN $name + '(' + CAST(c.precision AS VARCHAR(10)) + ',' + CAST(c.scale AS VARCHAR(10)) + ')'
             WHEN $name IN ('datetime2', 'datetimeoffset', 'time') THEN $name + '(' + CAST(c.scale AS VARCHAR(10)) + ')'
             WHEN $name = 'timestamp' THEN 'rowversion'
             ELSE $name END
    EOT
}

# }}} Scanning

# TIMESTAMP is the old name of ROWVERSION, a row's version number, and holds no time. VARCHAR and CHAR hold only the
# characters of the column's collation.
sub db_type_map {
    my $self    = shift;
    my $version = $self->server_version // 0;

    my %types = (
        bit                => {category => 'boolean', affinity => 'boolean'},
        tinyint            => {category => 'integer', affinity => 'numeric', bits => 8, unsigned => 1},
        smallint           => {category => 'integer', affinity => 'numeric', bits => 16},
        integer            => {category => 'integer', affinity => 'numeric', bits => 32},
        bigint             => {category => 'integer', affinity => 'numeric', bits => 64},
        decimal            => {category => 'decimal', affinity => 'numeric', args => [qw/precision scale/], max_size => 38},
        money              => {category => 'decimal', affinity => 'numeric'},
        smallmoney         => {category => 'decimal', affinity => 'numeric'},
        real               => {category => 'float',   affinity => 'numeric', bits => 32},
        float              => {category => 'float',   affinity => 'numeric', bits => 64, args => ['precision'], max_size => 53},
        int                => {alias_of => 'integer'},
        numeric            => {alias_of => 'decimal'},
        dec                => {alias_of => 'decimal'},
        'double precision' => {alias_of => 'float'},

        char                         => {category => 'string', affinity => 'string', unicode => 0,        args   => ['size'], needs => 1, max_size => 8000},
        varchar                      => {category => 'string', affinity => 'string', unicode => 0,        args   => ['size'], needs => 1, max_size => 8000},
        text                         => {category => 'string', affinity => 'string', unicode => 0,        no_key => 1},
        nchar                        => {category => 'string', affinity => 'string', args    => ['size'], needs  => 1, max_size => 4000},
        nvarchar                     => {category => 'string', affinity => 'string', args    => ['size'], needs  => 1, max_size => 4000},
        ntext                        => {category => 'string', affinity => 'string', no_key  => 1},
        sysname                      => {category => 'string', affinity => 'string'},
        'character'                  => {alias_of => 'char'},
        'character varying'          => {alias_of => 'varchar'},
        'char varying'               => {alias_of => 'varchar'},
        'national character'         => {alias_of => 'nchar'},
        'national char'              => {alias_of => 'nchar'},
        'national character varying' => {alias_of => 'nvarchar'},
        'national char varying'      => {alias_of => 'nvarchar'},
        'national text'              => {alias_of => 'ntext'},

        binary           => {category => 'binary', affinity => 'binary', args => ['size'], needs => 1, max_size => 8000},
        varbinary        => {category => 'binary', affinity => 'binary', args => ['size'], needs => 1, max_size => 8000},
        'binary varying' => {alias_of => 'varbinary'},
        image            => {category => 'binary', affinity => 'binary', no_key => 1},
        rowversion       => {category => 'binary', affinity => 'binary'},
        timestamp        => {alias_of => 'rowversion'},

        date           => {category => 'time', affinity => 'string', time => 'date'},
        time           => {category => 'time', affinity => 'string', time => 'time', args => ['fraction'], max_size => 7},
        smalldatetime  => {category => 'time', affinity => 'string', time => 'timestamp'},
        datetime       => {category => 'time', affinity => 'string', time => 'timestamp'},
        datetime2      => {category => 'time', affinity => 'string', time => 'timestamp',   args => ['fraction'], max_size => 7},
        datetimeoffset => {category => 'time', affinity => 'string', time => 'timestamptz', args => ['fraction'], max_size => 7},

        uniqueidentifier => {category => 'uuid',     affinity => 'string'},
        xml              => {category => 'xml',      affinity => 'string', no_key => 1},
        sql_variant      => {category => 'other',    affinity => 'string'},
        hierarchyid      => {category => 'other',    affinity => 'string'},
        geometry         => {category => 'geometry', affinity => 'string', no_key => 1},
        geography        => {category => 'geometry', affinity => 'string', no_key => 1},
    );
    if ($version >= 17_000_000) {
        $types{json}   = {category => 'json',   affinity => 'string', no_key => 1};
        $types{vector} = {category => 'vector', affinity => 'string', args   => ['size'], needs => 1, max_size => 1998, no_key => 1};
    }

    my %common = (
        uuid         => 'uniqueidentifier',
        json         => $version >= 17_000_000 ? 'json' : 'nvarchar(max)',
        datetime     => 'datetimeoffset',
        boolean      => 'bit',
        text         => 'nvarchar(max)',
        indexed_text => 'nvarchar(450)',
        decimal      => 'decimal(38,10)',
        binary       => 'varbinary(max)',
    );
    return {db_types => \%types, common_map => \%common};
}

DBIx::QuickORM::Registry::Dialect->register(odbc => ['Microsoft SQL Server']);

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
