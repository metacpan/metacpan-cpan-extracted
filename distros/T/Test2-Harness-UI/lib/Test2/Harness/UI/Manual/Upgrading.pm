package Test2::Harness::UI::Manual::Upgrading;
use strict;
use warnings;

our $VERSION = '0.001000';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Manual::Upgrading - Upgrading an install, and code written for the DBIx::Class schema.

=head1 DESCRIPTION

What to change when you move from a release built on DBIx::Class to one built
on L<DBIx::QuickORM>. L</UPGRADING AN INSTALL> is for people who run the UI.
L</UPDATING CODE> is for code that used the old database API.

=head1 SYNOPSIS

=for highlighter language=perl

    # Before
    my $config = Test2::Harness::UI::Config->new(
        dbi_dsn  => 'dbi:mysql:database=yath_ui;host=db.example.com',
        dbi_user => 'yath',
        dbi_pass => $pass,
    );

    my $run     = $config->schema->resultset('Run')->find($run_id);
    my $project = $run->project->name;
    my @failed  = $run->jobs->search({fail => 1})->all;

    # Now
    my $config = Test2::Harness::UI::Config->new(
        dbi_dsn  => 'dbi:MariaDB:database=yath_ui;host=db.example.com',
        dbi_user => 'yath',
        dbi_pass => $pass,
    );

    my $run     = $config->orm->find(runs => $run_id);
    my $project = $run->follow_fk('projects')->only->field('name');
    my @failed  = $run->follow_fk('jobs')->and({fail => 1})->all;

=head1 UPGRADING AN INSTALL

=for highlighter language=bash

    cpanm DBD::MariaDB    # MySQL, MariaDB, and Percona
    cpanm DBD::Pg         # PostgreSQL
    cpanm DBD::SQLite     # SQLite

=over 4

=item 1.

Use Perl 5.14 or newer.

=item 2.

On MySQL, MariaDB, or Percona, change the DSN to C<dbi:MariaDB:>
(L</MySQL, MariaDB, and Percona>).

=item 3.

Remove C<YATH_UI_SCHEMA> from the environment. The UI now detects the kind of
database from the DSN.

=item 4.

In your PSGI file, build the app once per worker process and remove
C<enable "DBIx::DisconnectAll"> (L</PSGI files>).

=item 5.

On MySQL, MariaDB, or Percona, decide how long to keep C<legacy_uuid_lookup>
on (L</UUIDs on MySQL and MariaDB>).

=item 6.

On MySQL, MariaDB, or Percona, apply F<schema/changes/MySQL.sql> and
F<schema/changes/column_defaults/MySQL.sql> if your database never had them
(L</Upgrade SQL>).

=item 7.

Optionally, apply the rest of the upgrade SQL for your database.

=back

If you run the UI from a checkout, it serves the templates and JavaScript of
the checkout's F<share/> directory, even when an older release is installed.

=head2 MySQL, MariaDB, and Percona

=for highlighter language=perl

    # Before
    dbi_dsn => 'dbi:mysql:database=yath_ui;mysql_socket=/run/mysqld/mysqld.sock;mysql_enable_utf8mb4=1',

    # Now
    dbi_dsn => 'dbi:MariaDB:database=yath_ui;mariadb_socket=/run/mysqld/mysqld.sock',

=for highlighter language=bash

    yath test -pYathUIDB --yathui-db-driver MariaDB --yathui-db-name yath_ui ...

The UI connects to all three through L<DBD::MariaDB>, and no longer uses
DBD::mysql. Rename C<mysql_> attributes in the DSN to C<mariadb_>. Drop
C<mysql_enable_utf8> and C<mysql_enable_utf8mb4>, because DBD::MariaDB always
handles Unicode.

Every machine that records runs with C<--yathui-db> needs DBD::MariaDB too. If
your site lists its dependencies in its own F<cpanfile>, add it there.

If the DSN still starts with C<dbi:mysql:>, C<< Test2::Harness::UI::Config->new >> croaks:

=for highlighter language=text

    The UI connects to MySQL through DBD::MariaDB only. Start the DSN with 'dbi:MariaDB:' instead of 'dbi:mysql:'

=head2 PSGI files

=for highlighter language=perl

    # Before
    builder {
        enable "DBIx::DisconnectAll";
        mount '/' => sub {
            my $config = Test2::Harness::UI::Config->new(...);
            Test2::Harness::UI->new(config => $config)->to_app->(@_);
        };
    };

    # Now
    my $app;
    builder {
        mount '/' => sub {
            $app //= Test2::Harness::UI->new(config => Test2::Harness::UI::Config->new(...))->to_app;
            $app->(@_);
        };
    };

Each worker process keeps one database connection for all its requests. The
files under C<share/psgi/> do this. The UI no longer needs or installs
Plack::Middleware::DBIx::DisconnectAll.

See L<Test2::Harness::UI::Config> for what happens when the database drops a
connection.

=head2 Choosing a database

=for highlighter language=bash

    yath ui --schema sqlite path/to/log.jsonl
    yath test -pYathUIDB --yathui-render --yathui-schema mariadb

=for highlighter language=perl

    my $config = Test2::Harness::UI::Config->new(
        dbi_dsn  => 'dbi:SQLite:dbname=/var/lib/yath-ui/ui.sqlite',
        dbi_user => '',
        dbi_pass => '',
    );

The UI supports PostgreSQL, MySQL, MariaDB, and SQLite. The options that start
a temporary database take C<postgresql>, C<mysql>, C<mariadb>, or C<sqlite>.

=head2 Creating a database

    use Test2::Harness::UI::ORM;

    Test2::Harness::UI::ORM->build_schema(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
    );

To create the tables by hand, load the SQL for your database from the
distribution's share directory. F<schema/postgresql.sql>,
F<schema/mysql.sql>, F<schema/mariadb.sql>, and F<schema/sqlite.sql> replace
F<schema/PostgreSQL.sql> and F<schema/MySQL.sql>. They are generated from
L<Test2::Harness::UI::ORM>. F<mariadb.sql> uses MariaDB's C<uuid> type, so it
needs MariaDB 10.7 or newer.

=for highlighter language=bash

    SHARE=$(perl -MFile::ShareDir=dist_dir -e 'print dist_dir(q{Test2-Harness-UI})')
    psql yath_ui < "$SHARE/schema/postgresql.sql"

=head2 Upgrade SQL

=for highlighter language=bash

    mysql yath_ui < "$SHARE/schema/changes/analytics_indexes/MySQL.sql"
    mysql yath_ui < "$SHARE/schema/changes/api_key_value/MySQL.sql"
    mysql yath_ui < "$SHARE/schema/changes/lookup_indexes/MySQL.sql"
    mysql yath_ui < "$SHARE/schema/changes/report_indexes/MySQL.sql"

    psql yath_ui < "$SHARE/schema/changes/analytics_indexes/PostgreSQL.sql"
    psql yath_ui < "$SHARE/schema/changes/lookup_indexes/PostgreSQL.sql"
    psql yath_ui < "$SHARE/schema/changes/report_indexes/PostgreSQL.sql"

F<schema/changes/> in the share directory holds upgrade SQL for databases
built by older releases, with a file for each kind of database. It adds the
indexes and column changes that newer databases have, and drops indexes they
no longer have.

=for highlighter language=bash

    yath-ui-index-check.pl 'dbi:MariaDB:database=yath_ui;host=db.example.com' reader "$PASSWORD"

Most of the upgrade SQL adds indexes. A long-lived database may already have
some of them, under these names or others, or indexes of its own on the same
columns. Applied as it is, a script then adds duplicates, or stops at a name
already in use. Check before you apply any of it. F<yath-ui-index-check.pl>
compares the database's indexes with the ones the schema declares, by their
columns. It reports indexes present under another name, covered by a longer
index, missing, clashing with our name, or duplicated, and prints SQL tailored
to the database. It only reads, and runs none of that SQL.
L<Test2::Harness::UI::Manual::IndexMigration> walks through deciding on each
finding and applying the result.

=over 4

=item * F<PostgreSQL.sql> and F<MySQL.sql> directly in F<schema/changes/> update databases built before 0.000146. Apply them first. Until F<MySQL.sql> is applied, the sweeper warns and does not delete old sessions.

On MySQL, the foreign keys F<MySQL.sql> adds make the server copy each table,
C<events> included, unless foreign key checks are off. Turn them off in the
session that applies it:

=for highlighter language=bash

    ( echo 'SET foreign_key_checks = 0;'; cat "$SHARE/schema/changes/MySQL.sql" ) | mysql yath_ui

Re-adding a foreign key renames the index that serves it to the constraint's
name, so C<binaries (event_id)> and C<reporting (event_id)> can come back as
C<binaries_ibfk_1> and C<reporting_ibfk_6>. The index check reports them as
rename candidates, and its rename SQL restores our names.

On a server with C<explicit_defaults_for_timestamp> off, any statement that
makes MySQL rebuild C<resource_batch> can give C<stamp> an C<ON UPDATE
CURRENT_TIMESTAMP>. The UI never updates those rows, so it has no effect. The
statement below removes it. It leaves C<stamp> with a default that new
databases do not declare, which is harmless because the UI always sets
C<stamp>.

=for highlighter language=sql

    ALTER TABLE resource_batch MODIFY stamp TIMESTAMP(4) NOT NULL DEFAULT CURRENT_TIMESTAMP(4);

=item * F<column_defaults/> (MySQL and MariaDB only) gives C<users.role>, C<api_keys.status>, C<runs.status>, C<runs.mode>, and C<jobs.status> the defaults new databases have. The schema of older releases declared none. The UI always sets these columns. If other code leaves C<role> out, a server not in strict mode makes the new user an admin.

=item * F<analytics_indexes/> speeds up project reports.

=item * F<api_key_value/> (MySQL and MariaDB only) lets the API key column hold new keys. Apply it before creating API keys.

=item * F<coverage_exports/> adds the C<coverage_exports> table, which keeps each finished run's coverage as the coverage route sends it. Without it the route reads all of the run's coverage rows on every request, as yath asks for it on nearly every run. Restart the UI after applying it.

=for highlighter language=bash

    mysql yath_ui < "$SHARE/schema/changes/coverage_exports/MySQL.sql"
    psql  yath_ui < "$SHARE/schema/changes/coverage_exports/PostgreSQL.sql"

=item * F<drop_unused_indexes/> drops indexes that no query uses or that a longer index covers, which saves space and writes on large tables. This release and older ones both work with or without them. Apply F<lookup_indexes/>, F<analytics_indexes/>, and the indexes new databases have from F<event_poll_indexes/> and F<run_field_filter_indexes/> first. The index check confirms their indexes are present, but does not see the ones this script drops. Your database may name those differently, so find them by their columns first (C<SHOW INDEX FROM> each table on MySQL, C<\d> in psql), and drop them by the names it has. On MySQL, remove the statements for indexes your database lacks before running the file, or it stops at the first one. A dropped index's space stays in its table's file and is reused as the table grows. The file only shrinks when the table is rebuilt (C<OPTIMIZE TABLE> or C<ALTER TABLE ... FORCE> on MySQL, C<VACUUM FULL> on PostgreSQL), which takes a long time on C<reporting> and C<events>.

=for highlighter language=bash

    mysql yath_ui < "$SHARE/schema/changes/drop_unused_indexes/MySQL.sql"
    psql  yath_ui < "$SHARE/schema/changes/drop_unused_indexes/PostgreSQL.sql"

=item * F<event_poll_indexes/> adds C<events (job_key, nested, event_ord)>, which new databases have in place of C<event_job (job_key)>, for a finished job's page of events. Its second index, C<(job_key, insert_ord)>, is optional and serves live pages of large running jobs. Keep it only if they poll slowly, as when C<EXPLAIN> shows the poll walking another index or sorting the job's events, and otherwise remove its statement before you run the file. New databases do not get it.

=for highlighter language=bash

    mysql yath_ui < "$SHARE/schema/changes/event_poll_indexes/MySQL.sql"
    psql  yath_ui < "$SHARE/schema/changes/event_poll_indexes/PostgreSQL.sql"

=item * F<lookup_indexes/> speeds up run lists, the sweeper, deleting runs, and finding a project's latest runs.

=item * F<report_indexes/> speeds up project statistics and the durations lookup. It adds C<jobs (run_id, duration, test_file_id)>, which new databases have in place of C<job_runs>. Once that index is built, you can drop C<job_runs>. On MySQL 8 and MariaDB, give each statement C<ALGORITHM=INPLACE> and C<LOCK=NONE>, as in the example, so it runs without blocking writes.

=for highlighter language=sql

    -- MySQL and MariaDB
    CREATE INDEX run_project_added ON runs(project_id, added) ALGORITHM=INPLACE LOCK=NONE;
    ALTER TABLE jobs DROP INDEX job_runs, ALGORITHM=INPLACE, LOCK=NONE;

    -- PostgreSQL
    DROP INDEX job_runs;

=item * F<run_field_filter_indexes/> adds two indexes that new databases have: C<runs (user_id, run_ord)> for the user filter, which replaces C<run_user (user_id)>, and C<runs (pinned, run_ord)> for the pinned filter. Its optional C<run_fields (name, raw)> index serves the machine and branch filters of run lists and the values offered for them. Keep that one only if those filters are slow on a large database, as when C<EXPLAIN> shows a machine or branch filter reading every C<sys> or C<git> run field, and otherwise remove its statement before you run the file. It makes rare values fast and a common machine's first page slower. New databases do not get it. On MySQL and MariaDB the index covers the first 191 characters of C<raw>. On PostgreSQL it covers only the C<sys> and C<git> fields, and serves the prefix search of offered values under any collation.

=for highlighter language=bash

    mysql yath_ui < "$SHARE/schema/changes/run_field_filter_indexes/MySQL.sql"
    psql  yath_ui < "$SHARE/schema/changes/run_field_filter_indexes/PostgreSQL.sql"

=back

The UI works without these changes, only slower.

=head2 UUIDs on MySQL and MariaDB

=for highlighter language=perl

    # Find rows by the ids older releases showed. This is the default for dbi:MariaDB: DSNs.
    my $config = Test2::Harness::UI::Config->new(%db, legacy_uuid_lookup => 1);

    # Once the rows stored by older releases are gone
    my $config = Test2::Harness::UI::Config->new(%db, legacy_uuid_lookup => 0);

=for highlighter language=bash

    yath test -pYathUIDB --no-yathui-db-legacy-uuid-lookup ...

Older releases stored UUIDs on MySQL with their bytes reordered, and showed
them in the original order. The UI now reads the stored bytes in plain order,
so a row stored by an older release shows a different id than it did. The
stored bytes are not changed, and nothing needs migrating.

Users will notice this. A run recorded before the upgrade shows a different id
than yath printed for it, as C<ccccbbbb-aaaa-aaaa-...> in place of
C<aaaaaaaa-bbbb-cccc-...>. Looking it up by the id yath printed still finds it.

Upgrade every UI process and the Sync job that use the same MySQL, MariaDB,
or Percona data at the same time. An older release looks ids up in the legacy
order only, so it cannot open runs this release wrote. This release still
opens the older ones.

With C<legacy_uuid_lookup> on, an id that matches no row is tried again the
way an older release stored it. Old URLs, ids printed by yath, old API keys,
and old login sessions still find their rows. Turn it off once your sweeper has
removed every run stored by an older release, or right away on a new database,
to skip the second query on a miss.

Once it is off, ids from before the upgrade stop working:

=over 4

=item 1.

Uploads with an API key created before the upgrade fail with a 401. Create new
keys for their users before you turn it off.

=item 2.

Login sessions from before the upgrade end, and their users log in again.

=item 3.

Old URLs and ids printed by yath find nothing.

=back

New ids are UUID version 7 on every database. Ids stored on PostgreSQL show as before.

Older releases declared C<events.trace_id> on MySQL as C<CHAR(36)>. The UI
reads and writes such a column as UUID text, so it needs no migration. New
databases store it like every other UUID.

=head2 Hand-written SQL on MySQL

=for highlighter language=sql

    -- Before: every id was stored in the legacy order
    SELECT BIN_TO_UUID(run_id, 1) FROM runs WHERE run_id = UUID_TO_BIN(?, 1);

    -- Now: print ids in plain order, and match an id in both orders (bind it twice)
    SELECT BIN_TO_UUID(run_id) FROM runs WHERE run_id IN (UUID_TO_BIN(?), UUID_TO_BIN(?, 1));

=for highlighter language=perl

    use DBI qw/:sql_types/;
    use Test2::Harness::UI::UUID qw/uuid_stored_forms/;

    my $sth = $dbh->prepare('SELECT BIN_TO_UUID(run_id) FROM runs WHERE run_id IN (?, ?)');
    my @ids = uuid_stored_forms($id);
    $sth->bind_param($_ + 1, $ids[$_], SQL_BLOB) for 0, 1;
    $sth->execute;

Bind raw id bytes with the C<SQL_BLOB> type, as above, or bind the id as text
through C<UUID_TO_BIN(?)> or C<UNHEX(?)>. DBD::MariaDB sends an untyped
string as UTF-8 text, which matches no row.

This section applies to MySQL and Percona. After the upgrade the database holds ids in two
byte orders. Rows an older release stored keep the legacy order of
C<UUID_TO_BIN($id, 1)>, and rows this release stores are in plain order, so
neither C<UUID_TO_BIN(?)> nor C<UUID_TO_BIN(?, 1)> alone finds every row.

=over 4

=item 1.

Print ids with plain C<BIN_TO_UUID(x)>. That is the spelling the UI shows.

=item 2.

Match an id from outside, in either spelling, against both orders.
C<uuid_stored_forms()> in L<Test2::Harness::UI::UUID> returns the bytes of
both, the more likely match first.

=item 3.

The version of an id does not tell which order its row has. Older releases
stored the version 7 ids of newer yath in the legacy order, and this release
stores the version 1 and 4 ids of older yath in plain order.

=back

=head2 Times

=for highlighter language=json

    {"run_id": "...", "added": "2026-12-03T15:19:07Z"}

The UI stores every new time in UTC on every database, and the JSON routes
send times as UTC ISO 8601 text. Pages show them in the viewer's own zone,
with the zone's name. No database change is needed.

=over 4

=item 1.

On PostgreSQL the database session runs in UTC, so column defaults such as
C<runs.added> are UTC. Older releases wrote the server's or the importing
host's wall clock. Those rows are read as UTC now, so they show off by that
zone's offset.

=item 2.

On MySQL and MariaDB the session runs in UTC, which needs no time zone tables.
C<TIMESTAMP> columns hold instants, so older rows show correctly.

=item 3.

Imported times come from yath's epoch stamps, so the zone of the machine that
ran yath or the importer does not matter.

=item 4.

C<added> in the C</recent/...> JSON is UTC ISO 8601 text too. Older releases
sent C<2026-12-03 03:19pm>. C<yath recent> shows it in the local zone, and
prints the older format as it comes from an older server. C<last_run_stamp> in
the C</files/...> and C</failed/...> JSON is the run's epoch time.

=back

=head2 Sync and dump files

Files written by L<Test2::Harness::UI::Sync> and L<Test2::Harness::UI::Dumper>
hold UUIDs as strings. Files written by older releases are not read. Write
them again with this release, which reads databases built by older releases.

If two installs sync with each other, upgrade both at the same time, or pause
the sync until both run this release. Neither end reads what the other writes
while their releases differ.

Older releases' Sync left out every row without a test file: the run's own
C<reporting> row and the harness-output job. Runs it copied lack both on the
receiving database. This release's Sync copies them. On a database that
received runs that way, the figures built from run rows count only the runs
recorded there or synced after the upgrade: all of "Users Most Impacted By
Test Expense (In Time)", and the user and run figures of "Dataset Summary For
Selected Runs and Users". That summary's job and subtest figures still count
every run, and it shows only "No run data." when none of the selected runs has
its run row.

Older releases' Sync copied C<reporting.run_ord> from the source database,
while the destination numbers its own runs. Synced reporting rows can hold
the other database's numbers. This release does not read C<reporting.run_ord>,
so nothing needs repair. If your own queries use it, repair it a range of runs
at a time, since one statement over a large C<reporting> table locks every row
it changes until it ends. Repeat with the next range (C<BETWEEN 1001 AND 2000>,
and so on) up to the highest C<runs.run_ord>.

=for highlighter language=sql

    -- MySQL and MariaDB
    UPDATE reporting r JOIN runs u ON u.run_id = r.run_id
       SET r.run_ord = u.run_ord
     WHERE u.run_ord BETWEEN 1 AND 1000 AND r.run_ord <> u.run_ord;

    -- PostgreSQL
    UPDATE reporting r SET run_ord = u.run_ord
      FROM runs u
     WHERE u.run_id = r.run_id AND u.run_ord BETWEEN 1 AND 1000 AND r.run_ord <> u.run_ord;

=head2 Single-user installs

In single-user mode every request acts as the user C<root>. If the database has
no user by that name, pinning, canceling, and deleting runs answer 401, as in
older releases. Create a C<root> user to use them.

=head2 The sweeper script

=for highlighter language=bash

    yath-ui-sweeper.pl 'dbi:Pg:dbname=yath' '' '' '30 days'

F<yath-ui-sweeper.pl> takes its arguments by position: DSN, USER, PASSWORD,
INTERVAL. Pass C<''> for a USER or PASSWORD you do not need. Older releases
took the last argument as the interval. If no fourth argument is given and a
USER or PASSWORD starts with a number followed by a letter, as an interval
does, the script refuses to run rather than sweep with the default interval.

=head1 UPDATING CODE

There is no compatibility layer. The C<Test2::Harness::UI::Schema> tree is
gone, and code uses L<Test2::Harness::UI::ORM>, a L<DBIx::QuickORM> ORM.
L<DBIx::QuickORM::Manual::DBIC> maps DBIx::Class to QuickORM in general. This
section covers what is specific to the UI.

=head2 Common code

=for highlighter language=perl

    # Before
    my $schema = $config->schema;
    my $run    = $schema->resultset('Run')->find($run_id);
    my $status = $run->status;
    my @jobs   = $schema->resultset('Job')->search({run_id => $run_id}, {order_by => 'job_ord'})->all;
    my $user   = $schema->resultset('User')->create({username => 'bob', password => $password});
    my %data   = $run->get_all_fields;
    my $dbh    = $schema->storage->dbh;

    $schema->txn_do(sub {
        my $run = $schema->resultset('Run')->find($run_id);
        $run->update({pinned => 1});
    });

    # Now
    my $orm    = $config->orm;
    my $run    = $orm->find(runs => $run_id);
    my $status = $run->field('status');
    my @jobs   = $orm->handle('jobs')->where({run_id => $run_id})->order_by('job_ord')->all;
    my $user   = $orm->insert(users => {username => 'bob', role => 'user', Test2::Harness::UI::ORM::Table::User->password_fields($password)});
    my $data   = $run->TO_JSON;
    my $dbh    = $config->connect;

    $orm->txn(sub {
        my $run = $orm->find(runs => $run_id);    # rows read before the transaction croak on update
        $run->update({pinned => 1});
    });

=head2 Tables and relationships

Result class names became table names:

=for highlighter language=text

    ApiKey                  api_keys
    Binary                  binaries
    Coverage                coverage
    CoverageManager         coverage_manager
    Email                   email
    EmailVerificationCode   email_verification_codes
    Event                   events
    Host                    hosts
    Job                     jobs
    JobField                job_fields
    LogFile                 log_files
    Permission              permissions
    PrimaryEmail            primary_email
    Project                 projects
    Reporting               reporting
    Resource                resources
    ResourceBatch           resource_batch
    Run                     runs
    RunField                run_fields
    Session                 sessions
    SessionHost             session_hosts
    SourceFile              source_files
    SourceSub               source_subs
    Sweep                   sweeps
    TestFile                test_files
    User                    users

Relationship accessors became C<follow_fk()> with the other table's name. It
returns a handle.

    # Before                          # Now
    $run->user                        $run->follow_fk('users')->only
    $run->jobs                        $run->follow_fk('jobs')
    $job->run                         $job->follow_fk('runs')->only
    $event->job_key                   $event->follow_fk('jobs')->only
    $project->owner                   $project->follow_fk('users')->only
    $event->run                       $event->follow_fk('jobs')->only->follow_fk('runs')->only
    $event->children                  $orm->handle('events')->where({parent_id => $event->field('event_id')})

The row methods the old schema added keep their names, on the table classes
under C<Test2::Harness::UI::ORM::Table::>. C<expanded_coverages()> returns
join rows:

=for highlighter language=perl

    # Before
    my $test = $coverage->get_column('test_file');

    # Now
    my $test = $coverage->row('test_file')->field('filename');

C<get_all_fields()> is replaced by C<TO_JSON()>, which returns a hashref of
the row's fields with UUIDs as strings, JSON decoded, booleans as JSON true
and false, and timestamps as UTC ISO 8601 text ending in C<Z>. Runs, jobs, and events add the values their pages need, such as a run's
C<user> and C<project> and an event's C<lines>. For values as the database
returned them, use C<export_data()> (L<Test2::Harness::UI::ORM::Row>).

C<vague_run_search()> moved to L<Test2::Harness::UI::ORM>. It takes
C<order_by> and C<limit> in place of C<attrs>, and with C<list> returns a
handle.

=head2 UUIDs

    # Before
    use Test2::Harness::UI::UUID qw/gen_uuid uuid_inflate/;

    my $id  = gen_uuid();
    my $run = $schema->resultset('Run')->find({run_id => uuid_inflate($string)});
    print $run->run_id->string;

    # Now
    use Test2::Util::UUID qw/gen_uuid/;
    use Test2::Harness::UI::UUID qw/uuid_lookup/;

    my $id  = gen_uuid();    # or leave the primary key out, and insert() makes one
    my $run = uuid_lookup($string, $config->legacy_uuid_lookup, sub { $orm->find(runs => $_[0]) });
    print $run->field('run_id');

UUIDs are plain strings everywhere. The UUID object class is gone, along with
C<gen_uuid()>, C<gen_deflated_uuid()>, C<uuid_inflate()>, C<uuid_deflate()>,
C<uuid_mass_inflate()>, C<uuid_mass_deflate()>, and
C<looks_like_uuid_36_or_16()>. Use C<looks_like_uuid()> from
L<Test2::Harness::Util> to check a string.

=head2 Sync

    # Before
    $sync->sync(
        from_dbh => $from_dbh,
        to_dbh   => $to_dbh,
        run_ids  => \@run_ids,
    );

    # Now
    $sync->sync(
        from_orm => $from_config->orm,
        to_orm   => $to_config->orm,
        run_ids  => \@run_ids,
    );

Every method of L<Test2::Harness::UI::Sync> that took a database handle takes
an ORM. The UUID format arguments are gone.

=head2 Removed

=over 4

=item * C<Test2::Harness::UI::Schema> and every module under it.

=item * C<schema()>, C<guess_db_driver()>, and C<db_driver()> in L<Test2::Harness::UI::Config>. C<orm()> replaces C<schema()>.

=item * The UUID object class and its exports (L</UUIDs>).

=item * The C<YATH_UI_SCHEMA> environment variable.

=item * C<find_job()> in L<Test2::Harness::UI::Util>. Controllers call C<< $self->find_job($id, $try) >> (L<Test2::Harness::UI::Controller>).

=item * C<schema()> in L<App::Yath::Tester::UI>. C<orm()> replaces it. The C<schema> argument to C<start_yathui_server()> still names the kind of database.

=item * C<Test2::Harness::UI::Util::Errors>, which nothing used.

=item * C<Test2::Harness::UI::Util::DateTimeFormat>. C<utc_datetime()> in L<Test2::Harness::UI::ORM::Row> returns a field as a UTC L<DateTime>.

=back

=head1 SEE ALSO

L<DBIx::QuickORM::Manual::DBIC>, L<Test2::Harness::UI::ORM>,
L<Test2::Harness::UI::Config>, L<Test2::Harness::UI::UUID>.

=head1 SOURCE

The source code repository for Test2-Harness-UI can be found at
L<https://github.com/Test-More/Test2-Harness-UI/>.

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
