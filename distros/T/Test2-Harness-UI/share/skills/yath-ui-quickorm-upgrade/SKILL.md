---
name: yath-ui-quickorm-upgrade
description: Update Perl code written against Test2-Harness-UI's old DBIx::Class schema (Test2::Harness::UI::Schema, $config->schema, resultset('Run'), UUID objects, uuid_inflate, get_all_fields, Sync with from_dbh) to the DBIx::QuickORM API ($config->orm, Test2::Harness::UI::ORM). Use when code, a plugin, a script, or a PSGI app calls the removed schema API, or when an install moves its MySQL DSN from dbi:mysql: to dbi:MariaDB:.
---

# Moving code from the old yath UI schema to the ORM

There is no compatibility shim. Code must move to `Test2::Harness::UI::ORM`,
a DBIx::QuickORM ORM. Read these as you go:

- `perldoc Test2::Harness::UI::Manual::Upgrading`: the human upgrade guide
  (install changes, UUIDs, times, before and after code).
- `perldoc DBIx::QuickORM::Manual::DBIC`: DBIx::Class to QuickORM in general
  (handles, `follow_fk`, joins, transactions, literal SQL).
- `perldoc Test2::Harness::UI::ORM` and the table classes under
  `Test2::Harness::UI::ORM::Table::` for the row methods.

## When to use

The code mentions any of these:

- `Test2::Harness::UI::Schema` (or `::Schema::MySQL`, `::Schema::PostgreSQL`,
  `::Schema::Result::*`, `::Schema::Overlay::*`, `::Schema::ResultBase`,
  `::Schema::ResultSet`)
- `$config->schema`, `->resultset(...)`, `->search(...)` with DBIC attributes,
  `->storage->dbh`, `txn_do`
- `Test2::Harness::UI::UUID` with `gen_uuid`, `gen_deflated_uuid`,
  `uuid_inflate`, `uuid_deflate`, `uuid_mass_inflate`, `uuid_mass_deflate`,
  `looks_like_uuid_36_or_16`, or `->string` / `->binary` on an id
- `get_all_fields`, `guess_db_driver`, `db_driver`, `YATH_UI_SCHEMA`
- `Test2::Harness::UI::Sync` with `from_dbh`, `to_dbh`, `dbh`, or
  `*_uuid_format`
- `dbi:mysql:` DSNs or `mysql_*` DSN attributes
- `Plack::Middleware::DBIx::DisconnectAll` (`enable "DBIx::DisconnectAll"`)
- `find_job` from `Test2::Harness::UI::Util`, `Test2::Harness::UI::Util::DateTimeFormat`,
  or `schema` on an `App::Yath::Tester::UI` server

## Checklist

1. Replace `$config->schema` with `$config->orm`, and
   `$schema->storage->dbh` with `$config->connect`.
2. Replace each `resultset('Name')` with the table name (table below):
   `find` takes the primary key, `search` becomes `handle(...)->where(...)`.
3. Replace column accessors (`$row->status`) with `$row->field('status')`,
   and `get_column` with `raw_field`.
4. Replace relationship accessors with `follow_fk('<table>')` (table below).
   It returns a handle: add `->only` for a single row, `->all` for a list.
5. Replace `get_all_fields` with `TO_JSON` (hashref) or `export_data` (raw
   values for copying).
6. Treat every UUID as a plain string. Drop `uuid_inflate`/`uuid_deflate`
   calls. For new ids, use `gen_uuid` from `Test2::Util::UUID`, or leave the
   primary key out of `insert` and let the ORM make a v7 id.
7. Wrap lookups by ids that come from outside (URLs, form fields, yath
   output, API keys) in `uuid_lookup` with `$config->legacy_uuid_lookup`.
8. Move `vague_run_search` calls from the schema to the ORM, converting
   `attrs` (see below).
9. Move `Sync` calls from handles to ORMs.
10. On MySQL, MariaDB, or Percona, change `dbi:mysql:` to `dbi:MariaDB:` and
    `mysql_*` attributes to `mariadb_*`. Drop `mysql_enable_utf8` and
    `mysql_enable_utf8mb4`. `Config->new` croaks on `dbi:mysql:`.
11. Remove `enable "DBIx::DisconnectAll"` from PSGI files and
    `YATH_UI_SCHEMA` from the environment.
12. Run the code's tests against every database it supports.

## Mapping

### Common calls

| Old (DBIx::Class) | New (QuickORM) |
|---|---|
| `$config->schema` | `$config->orm` |
| `$schema->resultset('Run')->find($id)` | `$orm->find(runs => $id)` |
| `$rs->find({name => $n})` (unique column) | `$orm->handle('projects')->where({name => $n})->first` |
| `$rs->search(\%where, {order_by => $o, rows => $n, offset => $i})` | `$orm->handle($table)->where(\%where)->order_by($o)->limit($n)->offset($i)` |
| `$rs->search(...)->count` | `$handle->count` (ignores limit and offset) |
| `$rs->create(\%data)` | `$orm->insert($table => \%data)` |
| `$rs->populate(\@rows)` | `$orm->insert_many($table => \@rows)` |
| `$rs->find_or_create(\%data)` | `$orm->find_or_insert($table => \%data, by => [...])` |
| `$row->col` | `$row->field('col')` |
| `$row->get_column('col')` | `$row->raw_field('col')` |
| `$row->update(\%changes)` | `$row->update(\%changes)` (written at once) |
| `$row->discard_changes` | `$row->refresh` |
| `$row->get_all_fields` | `$row->TO_JSON` or `$row->export_data` |
| `$schema->txn_do(sub {...})` | `$orm->txn(sub {...})` |
| `$schema->storage->dbh` | `$config->connect` |
| `$config->disconnect` | `$config->disconnect` (closes the connection, the ORM stays and connects again on its next query) |
| `columns` / `'+columns'` / `+select` | `->fields(...)` (see the QuickORM DBIC manual) |
| `join`/`prefetch` | `->join('table', as => 'alias')`, rows are join rows: `$r->row('alias')` |

### Result class to table name

| Old resultset | Table |
|---|---|
| ApiKey | api_keys |
| Binary | binaries |
| Coverage | coverage |
| CoverageManager | coverage_manager |
| Email | email |
| EmailVerificationCode | email_verification_codes |
| Event | events |
| Host | hosts |
| Job | jobs |
| JobField | job_fields |
| LogFile | log_files |
| Permission | permissions |
| PrimaryEmail | primary_email |
| Project | projects |
| Reporting | reporting |
| Resource | resources |
| ResourceBatch | resource_batch |
| Run | runs |
| RunField | run_fields |
| Session | sessions |
| SessionHost | session_hosts |
| SourceFile | source_files |
| SourceSub | source_subs |
| Sweep | sweeps |
| TestFile | test_files |
| User | users |

Table classes are `Test2::Harness::UI::ORM::Table::<OldName>` (same
CamelCase names as the old result classes).

### Relationship accessors

Every old accessor maps to `follow_fk('<other table>')`. Apart from the
events table's link to itself (`parent_id`), no two tables are linked by more
than one foreign key, so the table name alone is enough. For that link use
`$event->parent` and the `children` query in the table below.
`belongs_to` and `might_have` become `->follow_fk(...)->only` (or `->first`
when the row may be missing). `has_many` becomes the handle itself.

| Old accessor | New |
|---|---|
| `$run->user`, `->project`, `->log_file` | `$run->follow_fk('users'/'projects'/'log_files')->only` |
| `$run->jobs`, `->run_fields`, `->coverages`, `->reportings`, `->resource_batches`, `->sweeps` | `$run->follow_fk('jobs'/'run_fields'/'coverage'/'reporting'/'resource_batch'/'sweeps')` |
| `$job->run`, `->test_file` | `$job->follow_fk('runs'/'test_files')->only` |
| `$job->events`, `->job_fields`, `->coverages`, `->reportings` | `$job->follow_fk('events'/'job_fields'/'coverage'/'reporting')` |
| `$event->job_key` (returned the Job) | `$event->follow_fk('jobs')->only` |
| `$event->binaries`, `->reportings` | `$event->follow_fk('binaries'/'reporting')` |
| `$event->run`, `$event->user` (Overlay) | chain: `->follow_fk('jobs')->only->follow_fk('runs')->only` (then `follow_fk('users')`) |
| `$event->parent` | `$event->parent` (row method, undef if none) |
| `$event->children` | `$orm->handle('events')->where({parent_id => $event->field('event_id')})` |
| `$binary->event` | `$binary->follow_fk('events')->only` |
| `$coverage->run`, `->job_key`, `->test_file`, `->source_file`, `->source_sub`, `->coverage_manager` | `follow_fk('runs'/'jobs'/'test_files'/'source_files'/'source_subs'/'coverage_manager')->only` |
| `$project->owner` | `$project->follow_fk('users')->only` |
| `$project->runs`, `->permissions`, `->reportings` | `$project->follow_fk('runs'/'permissions'/'reporting')` |
| `$user->runs`, `->projects`, `->api_keys`, `->emails`, `->permissions`, `->session_hosts`, `->reportings` | `$user->follow_fk('runs'/'projects'/'api_keys'/'email'/'permissions'/'session_hosts'/'reporting')` |
| `$user->primary_email`, `$email->primary_email`, `$email->email_verification_code` | `follow_fk('primary_email' or 'email_verification_codes')->first` |
| `$x->user`, `->email`, `->session`, `->host`, `->run`, `->resource_batch` on child tables | `follow_fk('users'/'email'/'sessions'/'hosts'/'runs'/'resource_batch')->only` |
| `$host->resource_batches`, `$batch->resources`, `$session->session_hosts`, `$log_file->runs`, `$test_file->jobs` | `follow_fk('<that table>')` |

Narrow a `follow_fk` handle with `->and(\%where)`. `->where` would replace
the key condition.

### Overlay methods and where they live now

Same names and meaning unless noted. Rows of each table are blessed into its
table class.

| Old Overlay | Methods | Now |
|---|---|---|
| Run | `complete sig short_run_fields TO_JSON normalize_to_mode expanded_coverages coverage_data rerun_data` | `Test2::Harness::UI::ORM::Table::Run`. `expanded_coverages` returns join rows: `get_column('test_file')` becomes `$r->row('test_file')->field('filename')`, likewise `source_file` (`filename`), `source_sub` (`subname`), `manager` (`$r->row('coverage_manager')`, may be undef, `->field('package')`), and the coverage row itself is `$r->row('coverage')`. |
| Job | `file shortest_file short_file complete sig short_job_fields TO_JSON glance_data normalize_to_mode` | `Test2::Harness::UI::ORM::Table::Job` |
| Event | `in_mode TO_JSON line_data st_line_data` | `Test2::Harness::UI::ORM::Table::Event`, plus `parent`. `run` and `user` are gone (chain `follow_fk`). |
| Coverage | `human_fields test_filename source_filename source_subname manager_package` | `Test2::Harness::UI::ORM::Table::Coverage` (one query each: prefer `expanded_coverages` for many rows) |
| Project | `last_covered_run durations` | `Test2::Harness::UI::ORM::Table::Project` |
| User | `verify_password set_password gen_salt gen_api_key` | `Test2::Harness::UI::ORM::Table::User`. `new({password => $pw})` is gone: put `Test2::Harness::UI::ORM::Table::User->password_fields($pw)` (returns `pw_hash`, `pw_salt`) in the insert or update data. |
| JobField, RunField | `TO_JSON` (decoded `data`) | The base `TO_JSON` decodes JSON fields. |
| ResultBase | `get_all_fields` | `Test2::Harness::UI::ORM::Row`: `TO_JSON` / `export_data` |
| Schema | `vague_run_search` | `Test2::Harness::UI::ORM` (see below) |

`TO_JSON` returns the fields the row holds: UUIDs as strings, JSON decoded,
timestamps as UTC ISO 8601 strings ending in `Z`, booleans as JSON true and
false. Some table classes add keys: `Run`
adds `user`, `project`, and `fields`, `Job` adds
`short_file`, `shortest_file`, and `fields`, and `Event` adds `lines`. Values from DBIC `+columns` or
`+select` are not on rows. Use join rows (`$r->row('table')`) or computed
`fields`.

### vague_run_search

```perl
# Before
my $run  = $schema->vague_run_search(source => $src, username => $u);
my $runs = $schema->vague_run_search(
    project_name => $p,
    list         => 1,
    attrs        => {order_by => {-desc => 'run_ord'}, rows => 10},
);

# Now
my $legacy = $config->legacy_uuid_lookup;
my $run    = $orm->vague_run_search(source => $src, username => $u, legacy_uuid_lookup => $legacy);
my $runs   = $orm->vague_run_search(
    project_name       => $p,
    list               => 1,
    limit              => 10,
    legacy_uuid_lookup => $legacy,
);    # a handle, ->all for rows
```

`attrs` is gone: use `order_by` (default `{-desc => 'run_ord'}`), `limit`, and
`idx` (offset). Without `list` it returns one run row or undef. Error messages
are unchanged.

### UUIDs

| Old | New |
|---|---|
| `gen_uuid()` from `Test2::Harness::UI::UUID` (object) | `gen_uuid()` from `Test2::Util::UUID` (string), or omit the primary key |
| `gen_deflated_uuid()` | `gen_uuid()` from `Test2::Util::UUID` |
| `Test2::Harness::UI::UUID->new($s)`, `uuid_inflate($s)` | the string itself |
| `uuid_deflate($id)`, `uuid_mass_deflate`, `uuid_mass_inflate` | nothing: pass strings |
| `$id->string`, `"$id"` | `$id` |
| `$id->binary` | none needed. For bytes an older MySQL install stored: `uuid_legacy_bin($id)` |
| `looks_like_uuid_36_or_16($x)` | `looks_like_uuid($x)` from `Test2::Harness::Util` |
| `Data::GUID` | `gen_uuid` from `Test2::Util::UUID` |

Lookups by ids from outside must allow for MySQL rows stored by older
releases, which now show a different id:

```perl
use Test2::Harness::UI::UUID qw/uuid_lookup uuid_legacy_bin/;

my $legacy = $config->legacy_uuid_lookup;
my $run    = uuid_lookup($id, $legacy, sub { $orm->find(runs => $_[0]) });

# API keys stored the reordered bytes in api_keys.value itself
my $key = $orm->handle('api_keys')->where({value => $value})->first;
$key //= $orm->handle('api_keys')->where({value => uuid_legacy_bin($value)})->first if $legacy;
```

Inside a controller (`Test2::Harness::UI::Controller` subclass) use
`$self->find_uuid($table, $id)` and `$self->find_job($id, $try)`, which do
this for you.

### Sync

| Old | New |
|---|---|
| `sync(from_dbh => $a, to_dbh => $b, from_uuid_format => ..., to_uuid_format => ...)` | `sync(from_orm => $a_orm, to_orm => $b_orm)` |
| `write_sync(dbh => $dbh, ...)`, `read_sync(dbh => $dbh, ...)` | `write_sync(orm => $orm, ...)`, `read_sync(orm => $orm, ...)` |
| `get_runs($dbh)`, `run_delta($dbh_a, $dbh_b)` | `get_runs($orm)`, `run_delta($orm_a, $orm_b)` |
| `run_exists($dbh, $uuidf, $run_id)` | `run_exists($orm, $run_id)` |
| `get_or_create_id($cache, $dbh, $uuidf, $table, $uuid_field, $value_field, $value)` | `get_or_create_id($cache, $orm, $table, $id_field, $name_field, $name)` |

Sync and dump files hold string UUIDs. Files written by older releases are
not read: regenerate them from the source database with the new code.

### Config

| Old | New |
|---|---|
| `schema` | `orm` (connects on first call, reconnects in forked children) |
| `connect` | `connect` (the ORM's dbh) |
| `disconnect` | `disconnect` (closes the connection, the ORM stays) |
| `guess_db_driver`, `db_driver`, `YATH_UI_SCHEMA` | gone, the dialect is detected from the DSN |
| (none) | `legacy_uuid_lookup` (default on for `dbi:MariaDB:` DSNs) |

### Other removals

| Old | New |
|---|---|
| `find_job($schema, $id, $try)` exported by `Test2::Harness::UI::Util` | `$self->find_job($id, $try)` in a `Test2::Harness::UI::Controller` subclass (legacy ids handled) |
| `$server->schema` from `App::Yath::Tester::UI` | `$server->orm`. The `schema` argument to `start_yathui_server` still names the database kind (`postgresql`, `mysql`, `mariadb`, `sqlite`) |
| `Test2::Harness::UI::Util::DateTimeFormat` (`DTF`) | gone. `$row->utc_datetime($name)` returns the field as a UTC `DateTime` |

## Before and after

```perl
# Before
use Test2::Harness::UI::UUID qw/uuid_inflate/;

my $schema = $config->schema;
my $run    = $schema->resultset('Run')->find({run_id => uuid_inflate($id)}) or die "no run";
my $user   = $run->user->username;

my @failed = map { $_->file } $run->jobs->search({fail => 1}, {order_by => 'job_ord'})->all;

my $data = {$run->get_all_fields};
$data->{run_id} = $run->run_id->string;

$schema->txn_do(sub {
    my $run = $schema->resultset('Run')->find($run->run_id);
    $run->update({pinned => 1});
    $schema->resultset('RunField')->create({run_field_id => gen_uuid(), run_id => $run->run_id, name => 'note'});
});

# Now
use Test2::Harness::UI::UUID qw/uuid_lookup/;

my $orm = $config->orm;
my $run = uuid_lookup($id, $config->legacy_uuid_lookup, sub { $orm->find(runs => $_[0]) }) or die "no run";
my $user = $run->follow_fk('users')->only->field('username');

my @failed = map { $_->file } $run->follow_fk('jobs')->and({fail => 1})->order_by('job_ord')->all;

my $data = $run->TO_JSON;    # run_id is already a string

$orm->txn(sub {
    my $run = $orm->find(runs => $run->field('run_id'));    # a row read outside the txn croaks on update
    $run->update({pinned => 1});
    $run->insert_fk('run_fields', {name => 'note'});    # run_id and run_field_id filled in
});
```

## Pitfalls

- A handle runs its query once and keeps the rows. Build a new handle (or
  call `clear`) to read again.
- `$h->first` fetches every matching row. For one row of many, use `one()`
  (`LIMIT 1`) with an `order_by`. For exactly one row, use `only()`, which
  croaks when more than one row matches.
- On SQLite, `runs.run_ord` and `events.insert_ord` are filled by triggers:
  a row returned by `insert` holds undef there until `refresh`.
- Build new times in UTC with
  `DateTime->from_epoch(epoch => $stamp, time_zone => 'UTC')`, and read one
  with `$row->utc_datetime($name)`. Sessions run in UTC. PostgreSQL and
  SQLite return floating values that are UTC wall clocks. MySQL returns
  values in the UTC zone.
- Rows read before a root transaction, or before a bulk write, are no longer
  canonical. A write through one croaks until you call `refresh` on it.
- Do not hand-edit `share/schema/*.sql`. They are generated from the table
  classes with `qorm-generate-sql --pretty`.
