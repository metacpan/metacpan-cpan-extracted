# DBD::Patroni

A Perl DBI driver for PostgreSQL with Patroni cluster support. Automatically routes queries to the appropriate node:
- **SELECT** queries go to replicas (read scaling), outside transactions
- **INSERT/UPDATE/DELETE** queries, and every statement of a transaction, go to the leader

## Features

- Automatic leader discovery via Patroni REST API
- Read/write query routing
- Configurable load balancing (round-robin, random, leader-only)
- Automatic failover with retry on connection errors (never inside a transaction)
- HTTPS / mutual TLS for the Patroni REST API
- Optional process-wide cache of the cluster topology
- Fallback to the DSN `host=` when the Patroni API is unreachable (degraded mode)
- Pure Perl implementation (wraps DBD::Pg)

## Installation

```bash
cpanm DBD::Patroni
```

Or from source:

```bash
perl Makefile.PL
make
make test
make install
```

## Usage

```perl
use DBI;

# Connect using standard DBI syntax with patroni_url in DSN
my $dbh = DBI->connect(
    "dbi:Patroni:dbname=mydb;patroni_url=http://patroni1:8008/cluster,http://patroni2:8008/cluster",
    $user, $password
);

# Or with attributes hash
my $dbh = DBI->connect(
    "dbi:Patroni:dbname=mydb",
    $user, $password,
    {
        patroni_url => "http://patroni1:8008/cluster,http://patroni2:8008/cluster",
        patroni_lb  => "round_robin",  # round_robin | random | leader_only
    }
);

# SELECT queries go to replica
my $sth = $dbh->prepare("SELECT * FROM users WHERE id = ?");
$sth->execute(1);
my $row = $sth->fetchrow_hashref;

# INSERT/UPDATE/DELETE queries go to leader
$dbh->do("INSERT INTO users (name) VALUES (?)", undef, "John");

# Inside a transaction, every statement (reads included) uses the leader
$dbh->begin_work;
$dbh->do("UPDATE accounts SET balance = balance - 100 WHERE id = ?", undef, 1);
$dbh->do("UPDATE accounts SET balance = balance + 100 WHERE id = ?", undef, 2);
$dbh->commit;

$dbh->disconnect;
```

## Connection Attributes

All Patroni attributes can be specified either in the DSN string or in the attributes hash. Attributes hash takes precedence.

| Attribute | Description | Default |
|-----------|-------------|---------|
| `patroni_url` | Comma-separated Patroni REST API endpoints | **required** |
| `patroni_lb` | Load balancing mode: `round_robin`, `random`, `leader_only` | `round_robin` |
| `patroni_timeout` | HTTP timeout for Patroni API calls (seconds) | `3` |
| `patroni_ssl_verify` | Verify the Patroni API certificate: `0`/`1`, `no`/`yes`, `off`/`on`, `false`/`true` | LWP default |
| `patroni_ssl_ca_file` | CA certificate file for the Patroni API | |
| `patroni_ssl_cert_file` | Client certificate for Patroni API mutual TLS (requires `patroni_ssl_key_file`) | |
| `patroni_ssl_key_file` | Client private key for Patroni API mutual TLS (requires `patroni_ssl_cert_file`) | |
| `patroni_shared_cache` | Share the discovered topology between all handles of the process using the same `patroni_url` | `0` |
| `patroni_cache_ttl` | Lifetime of shared cache entries (seconds, non-negative integer) | `30` |

Example with all attributes in DSN:
```perl
my $dbh = DBI->connect(
    "dbi:Patroni:dbname=mydb;patroni_url=http://host:8008/cluster;patroni_lb=random;patroni_timeout=5",
    $user, $password
);
```

If `connect` fails (invalid parameter, Patroni unreachable, leader unreachable),
the reason is in `$DBI::errstr` and `$DBD::Patroni::errstr`.

### Patroni API over HTTPS

The `patroni_ssl_*` options only apply to the Patroni REST API calls. Use the
usual DBD::Pg parameters (`sslmode`, ...) for the PostgreSQL connections.

```perl
# Self-signed certificates (no verification)
my $dbh = DBI->connect(
    "dbi:Patroni:dbname=mydb;patroni_url=https://patroni1:8008/cluster;patroni_ssl_verify=0",
    $user, $password
);

# Custom CA and client certificate (mutual TLS)
my $dbh = DBI->connect(
    "dbi:Patroni:dbname=mydb;sslmode=require",
    $user, $password,
    {
        patroni_url           => "https://patroni1:8008/cluster",
        patroni_ssl_verify    => 1,
        patroni_ssl_ca_file   => "/etc/ssl/patroni-ca.pem",
        patroni_ssl_cert_file => "/etc/ssl/client.pem",
        patroni_ssl_key_file  => "/etc/ssl/client.key",
    }
);
```

### Shared discovery cache

With `patroni_shared_cache=1`, the first connection queries the Patroni API and
stores the topology in a process-wide cache; later connections to the same
`patroni_url` reuse it for `patroni_cache_ttl` seconds instead of calling the
API again. The entry is dropped whenever a connection error triggers a
rediscovery, and when a new connection cannot reach the cached leader (a fresh
discovery is then made before `connect` gives up).

## Query Routing

Queries are automatically routed based on their type:

- **Inside a transaction**, every statement goes to the leader: with
  `AutoCommit` off (such applications never use the replica, although a
  replica connection is still opened), after
  `begin_work` until `commit`/`rollback`, and between `BEGIN` and
  `COMMIT`/`ROLLBACK` sent as SQL. Reads see the transaction's own writes and
  row locks work.
- **Read queries** (SELECT, WITH...SELECT) outside a transaction: routed to a
  replica, except locking reads (`FOR UPDATE`, `FOR NO KEY UPDATE`,
  `FOR SHARE`, `FOR KEY SHARE`), `SELECT ... INTO`, data-modifying CTEs and
  SELECTs calling `nextval`, `setval`, `currval`, `lastval`, `pg_advisory_*`,
  `txid_current`/`pg_current_xact_id`, which go to the leader.
- **Write queries** (INSERT, UPDATE, DELETE, CREATE, DROP, etc.): routed to the
  leader.
- `begin_work`, `commit` and `rollback` act on the leader.

The target is decided at execute time: a statement prepared outside a
transaction and executed inside one runs on the leader, and goes back to the
replica afterwards.

## Failover Handling

When a connection error occurs (connection lost or refused, server shutting
down or in recovery, write rejected because the node became a replica...):

1. DBD::Patroni queries the Patroni API to discover the current leader
2. Reconnects to the new leader/replica
3. Retries the failed operation once, **only if no transaction is open**

If the retry or the rediscovery fails, the error is reported through DBI
(`RaiseError`, `PrintError` and `HandleError` apply; without `RaiseError` the
method returns undef) with the original SQLSTATE when it is specific (e.g.
`25006`, `57P01`), else `08006`. Connection errors are recognized by SQLSTATE,
so translated messages are handled; the English message is only used when
there is no specific SQLSTATE (a `RAISE EXCEPTION 'server closed the
connection'`, SQLSTATE `P0001`, is not a connection loss).

Error messages are those of the DBD::Patroni handles (`DBD::Patroni::db do
failed: ...`). Statement handles returned by `table_info`, `column_info`, ...
are DBD::Pg handles that get the error attributes of the DBD::Patroni handle.

### Session state and `connected` callback

A reconnection (failover, or leaving degraded mode) opens new PostgreSQL
sessions: `SET` settings, temporary tables, advisory locks, `LISTEN` and
server-side prepared statements of the old sessions are lost. Statement
handles are prepared again transparently, keeping their `bind_param` values
and `bind_col`/`bind_columns` bindings. A statement being fetched keeps its
buffered rows (a loop reading the replica and writing to the leader goes on
after a leader failover).

A `connected` callback runs for every PostgreSQL connection opened by the
driver (leader, replica, fallback host, reconnections) and is the place to
configure sessions; other callbacks apply to the DBD::Patroni handle:

```perl
my $dbh = DBI->connect($dsn, $user, $pass, {
    Callbacks => {
        connected => sub { $_[0]->do("SET statement_timeout = '5s'"); return },
    },
});
```

### Transactions and failover

A connection loss kills the transaction open on that connection: the server
rolls it back. Replaying only the failing statement on a new connection would
commit half of the transaction and report it as a success, so DBD::Patroni
never does that. A transaction is open after `begin_work`, with `AutoCommit`
off from the first statement until `commit`/`rollback`, and after a `BEGIN` or
`START TRANSACTION` sent as SQL until a `COMMIT`/`END`/`ROLLBACK`/`ABORT` sent
as SQL (comments, string literals and `DO $$ ... $$` bodies are ignored, a
`BEGIN` in a multi-statement text counts, `... AND CHAIN` keeps the transaction
open; a text that cannot be analyzed, e.g. with an unterminated literal, and
contains `BEGIN` is conservatively assumed to open one, until `COMMIT`/`ROLLBACK`
sent as SQL, `rollback` after an abort, or `disconnect`).

After a `BEGIN` sent as SQL with `AutoCommit` on, the `commit()`/`rollback()`
methods are no-ops ("commit ineffective with AutoCommit enabled", as with
DBD::Pg): the transaction stays open and protected. End it with `COMMIT` or
`ROLLBACK` sent as SQL.

When a connection error happens inside a transaction:

- new connections are opened, so the next transaction works;
- the failing statement is **not** replayed and fails (SQLSTATE `08006`);
- every following statement fails (SQLSTATE `25P02`, "transaction aborted by a
  connection loss, rollback required");
- `commit` fails: nothing is committed;
- `rollback` clears that state (so does `ROLLBACK` sent as SQL; `COMMIT` sent
  as SQL fails like `commit` and clears it too).

A rollback that itself hits the connection loss succeeds (the server rolled
back anyway), and the cluster is rediscovered at once (also after a `commit`
that failed that way) so that the next transaction starts on a live
connection. A `COMMIT AND CHAIN` sent as SQL that hits the connection loss
fails (outcome unknown) and the chained transaction is aborted. A failed
multi-statement text containing transaction control is assumed to leave a
transaction open (unless it is a single `COMMIT`/`ROLLBACK`). These rules are
deliberately conservative:

- the first statement after `begin_work` is not retried either;
- the replica is not used inside a transaction; a replica connection loss
  detected while one is open would abort it too;
- with `AutoCommit` off, a read-only application that never commits stays in
  the aborted state after a failover until it calls `rollback`;
- setting `AutoCommit` to 1 while aborted does not clear the aborted state.

```perl
my $dbh = DBI->connect($dsn, $user, $pass, { AutoCommit => 0, RaiseError => 1 });
eval {
    $dbh->do("UPDATE accounts SET balance = balance - 100 WHERE id = ?", undef, 1);
    $dbh->do("UPDATE accounts SET balance = balance + 100 WHERE id = ?", undef, 2);
    $dbh->commit;
    1;
} or do {
    $dbh->rollback;    # required after a connection loss; then retry the
                       # whole transaction if appropriate
};
```

With `AutoCommit` on and no `begin_work`, each statement is its own
transaction and is still retried once after a reconnection.

## Fallback Host (Degraded Mode)

If the DSN contains `host=` (or `hostaddr=` when `host=` is absent) and
optionally `port=`, it is used as a fallback when the Patroni API cannot be
reached:

- the driver connects directly to that host and detects its role with
  `pg_is_in_recovery()`; a warning is emitted;
- that single connection serves reads and writes (no load balancing);
- if the host is a replica, writes fail immediately with a "degraded mode, no
  leader available" error (SQLSTATE `25006`);
- outside transactions, when no statement is still being fetched (a statement
  handle left active, e.g. by `prepare_cached`, delays it until `finish`), and at most
  every `$DBD::Patroni::DEGRADED_RETRY_INTERVAL`
  seconds (default `30`; `0` = before every statement, negative = never), a
  statement first tries a new discovery: if Patroni answers and the
  connections succeed, normal routing is restored (with a warning); otherwise
  the fallback connection keeps being used, without error. Leaving degraded
  mode replaces the fallback session (see "Session state" above). The variable
  can be set before or after DBI loads the driver;
- a connection error also triggers a rediscovery.

```perl
my $dbh = DBI->connect(
    "dbi:Patroni:dbname=mydb;host=10.0.0.5;port=5432;patroni_url=http://patroni1:8008/cluster",
    $user, $password
);
```

## Running Tests

### Unit Tests

No database is needed (t/06 and t/07 use a simulated cluster):

```bash
prove -l t/
```

### Live PostgreSQL Test

`t/08-txn-failover-live.t` checks transaction safety against a real PostgreSQL
(a single node described by a `file://` Patroni URL, connections cut with
`pg_terminate_backend()`):

```bash
DBD_PATRONI_TEST_PG_URL=postgres://postgres:secret@localhost:5432/postgres \
DBD_PATRONI_TEST_ROUNDS=100 prove -lv t/08-txn-failover-live.t
```

### Integration Tests (requires Docker)

```bash
cd docker
docker compose up -d
export PATRONI_URLS="http://localhost:8008/cluster"
export PGUSER=testuser PGPASSWORD=testpass PGDATABASE=testdb
prove -v -Ilib t/02-integration.t
docker compose down -v
```

### Failover Tests

```bash
cd docker
docker compose up -d
export TEST_FAILOVER=1
export PATRONI_URLS="http://localhost:8008/cluster"
export PGUSER=testuser PGPASSWORD=testpass PGDATABASE=testdb
prove -v -Ilib t/03-failover.t
docker compose down -v
```

## Requirements

- Perl 5.10.1+
- DBI 1.614+
- DBD::Pg 3.0+
- LWP::UserAgent
- JSON

## License

Same as Perl itself (Artistic License / GPL).

## Author

Xavier Guimard
