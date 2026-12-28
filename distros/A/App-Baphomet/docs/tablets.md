# State tablets

Each galla keeps its memory in state tablets... the counters, pending
bans, log positions, journal cursors, running stats, correlation context,
and the marks that survive a restart. What the tablets are and when they
are written is covered in [architecture](architecture.md); this page is about
choosing where they live, which is pluggable, chosen by the global
`[ClayTablet]` table in the config. Left out, a galla writes them to files
under `tablet_base_dir`.

```toml
# the default, and what you get with no [ClayTablet] table at all
[ClayTablet]
backend = "file"
[ClayTablet.options]
base_dir = "/var/db/baphomet"   # optional, else tablet_base_dir
```

```toml
# or share marks across a fleet over redis, keeping local state on disk
[ClayTablet]
backend = "redis"
[ClayTablet.options]
server = "127.0.0.1:6379"
scope  = "sshd"                 # mark sharing unit, default the kur name
# sock = "/var/run/redis/redis.sock"   # a unix socket instead of server
[ClayTablet.options.local]
base_dir = "/var/db/baphomet"   # host-local tablets on disk; redis is bus-only
```

- `file` :: The default, the current on-disk system. Each tablet is a file
  `galla.<name>.<kind>.<csv|jsonl>` under the base dir, swapped in whole via
  a temp file and rename. Options: `base_dir` (else `tablet_base_dir`).
- `redis` :: Shares marks across a fleet, a sync bus rather than a store. A
  galla keeps and gates its marks in memory as always, but publishes each
  brand and lift to a per-scope Redis Stream and drains the fleet's on its
  sweep, so machines running the same kur converge. The reads never touch
  Redis, so an outage is invisible to the gates... the galla degrades to
  standalone marks and buffers un-published brands until the bus returns.
  Built on the optional `Redis::Fast`, with out which the manager refuses to
  start.

## The redis backend options

- `server` / `sock` :: The Redis, by host:port or a unix socket.
  - default :: `127.0.0.1:6379`
- `password` :: The AUTH password, when the Redis wants one.
  - default :: unset
- `prefix` :: The key namespace.
  - default :: `baphomet`
- `db` :: The numbered database to `SELECT` into.
  - default :: unset
- `scope` :: The mark sharing unit. Machines sharing a scope share marks, so
  same-named kurs across the fleet share while different kurs stay apart.
  - default :: the kur name
- `mark_max_ttl` :: The stream trim horizon and the cold-replay bound, in
  seconds. Must exceed the longest mark `ttl`, a galla keeping when it
  banished an address for 90 days with no rule asking it to. A cold or
  long-down galla reconstructs its marks, its own among them, by replaying the
  retained stream. Every host trims the one stream, so set it the same on all
  of them. A ban with no end is branded for ten years, so a host starting cold
  more than this after one does not know of it.
  - default :: `7862400`, 91 days
- `host` :: This machine's identity, stamped on published deltas so a galla
  can tell its own on drain. Pin it to keep identity stable across a hostname
  change. Gallas on the one host sharing a `scope` hear each other, and count
  as the one host to a [`marked`](rule-gates/marked.md) gate asking how many.
  - default :: the hostname
- `local` :: Enables local disk persistence of the host-local tablets (a
  table with an optional `base_dir`, or a plain `true`). With it, Redis
  carries only the mark stream and a galla that loses the bus and is
  restarted while it is still gone resumes its whole state from disk.
  Without it, the host-local tablets live in Redis too, under keys of the
  `prefix` and the kur name and with no host in them. So machines with a kur
  of the same name need this set, or each writes over the counters, log
  positions, and pending bans of the rest.
  - default :: unset
- `cnx_timeout` :: Seconds a connect attempt waits, so a dead or firewalled
  server fails fast rather than hanging the galla.
  - default :: `1`
- `reconnect` :: Seconds between reconnect attempts while the bus is down.
  The link is opened fast-fail, so this throttles retries, it does not
  block.
  - default :: `5`
- `outbox_max` :: Un-published deltas buffered while the bus is down before
  the oldest are dropped.
  - default :: `10000`

A third party backend is a module under `App::Baphomet::ClayTablet::`,
selected by its `backend` name... a name with no capitals is ucfirst'd, so
`foo` loads `App::Baphomet::ClayTablet::Foo`, while one with capitals is
used as written. One built on a module that may not be installed should have a
`load_needs` class method that loads it or dies, which the manager calls before
any galla is started.

The shared banishment ledger is not a per-galla tablet and is unaffected...
it stays a flock'd file under `tablet_base_dir` whatever the backend.

The fleet-wide marks the redis backend exists for are covered from the
rules side in [rules](rules.md)... a mark branded on one machine gating a
count on another.
