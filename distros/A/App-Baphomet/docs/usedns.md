# Hostname offenders... usedns

Some daemons log a hostname where an offense wants an address... PAM's
rhost above all, whatever the client claimed, and mysqld when it resolves
clients itself. Ereshkigal banishes addresses, not names, so what becomes
of a hostname offender... a `ban_var` value that is not an IP... is the
`usedns` setting.

## The knobs

- `usedns` :: How a hostname offender is handled: `no`, `resolve_seen`, or
  `resolve_ban`. Layered watcher over kur over global, like the other
  counting settings.
  - default :: `no`
- `enable_dns` :: The consent for DNS resolution. With out it, any `usedns`
  is treated as `no`, loudly. Resolution rides the optional `Net::DNS` and
  `POE::Component::Client::DNS` modules... set but either unloadable, and
  `usedns` behaves as `no`, also loudly. Global only... consent is not
  delegated downward.
  - default :: `false`
- `usedns_timeout` :: Seconds a DNS query may take before being given up
  on. Queries go through a background engine under a running galla, so a
  hostile name never stalls the event loop... this bounds how long each
  answer may be waited on.
  - default :: `2`
- `usedns_max_addrs` :: The most addresses a hostname may resolve to and
  still be acted on... more and the whole resolution is refused rather
  than trimmed, failing closed.
  - default :: `4`

## The modes

- **`no`** (the default) :: the hostname is dropped. The match still
  writes to EVE, so the sighting is not lost, but it counts and banishes
  nothing. The `hostname_dropped` stat counts what this discards.
- **`resolve_seen`** :: the hostname is resolved when seen and the
  offense buckets under its addresses, beside any direct hits from the
  same client... one attacker, one count, however the daemon spelled
  them. Resolution happens at match volume, so the cache and
  `usedns_timeout` are what stand between a hostile log and your
  resolver. Nothing waits on an answer, so a name not in the cache is asked
  about and counts nobody for that line, the answer being there for the next.
  It is kept for 60 seconds, so a name seen less often than that never counts.
- **`resolve_ban`** :: the offense counts under the name itself, and
  resolution happens once, at the moment the threshold trips. The
  cheapest and quietest mode... one lookup per would-be ban, and the
  attacker's nameserver hears nothing until you have already decided to
  act.

## Why the default is no

**Read this part before turning a resolve mode on.** A logged hostname is
hostile input... PAM's rhost is whatever the attacker typed, and whoever
controls a name controls what it resolves to. Under a resolve mode an
attacker who can put a name into your log gets a say in what your
firewall bans... point a name at a victim's address, fail auth until the
threshold, and Baphomet would aim Kur at whomever they chose.

The fences:

- Resolved addresses that are in `ignore_ips` or `internal` are dropped
  absolutely, whatever the rule says... a name can never aim Kur at your
  own hosts, so keep `internal` honest.
- A name resolving to more than `usedns_max_addrs` addresses is refused
  whole rather than trimmed... a wide answer is a CDN or a deliberate
  spray, and the failure mode is always no ban, never a wrong one.
- Unresolvable names, timeouts, and refusals likewise banish nobody, each
  ticking `dns_failures`, and a name dropped under `no` `hostname_dropped`. A
  refusal is logged, as is any failure under `resolve_ban`. Under
  `resolve_seen` a name that does not resolve is only ticked.
- A value with a blank or a control character in it is no hostname, and is
  dropped whatever the mode, counted in `hostname_dropped`.
- A hostname is never queued for a ban retry... what a name means changes
  with whoever controls it.

## On the record

A banish that came through a name writes the var that captured it as that
name beside the addresses it answered with, so the chain of custody is on the
record:

```json
{ "banishing": ["192.0.2.72", "192.0.2.73"],
  "subject_vars": { "SRC": { "hostname": "bad.example.com",
                             "ip": ["192.0.2.72", "192.0.2.73"] } },
  "subjects_crossed": { "SRC": 5 } }
```

Note the name is not under `hostname` at the top level, which every EVE record
already spends on the machine Baphomet is running on. One crossing is one
banish however many addresses the name named, though the ledger and the
recidive gate still count each address in its own right. See [eve](eve.md).

fail2ban's `raw` mode... hand the name over verbatim... does not exist here,
because the other side does not take names.

## The other direction... reverse_dns

The [`reverse_dns` rule gate](rule-gates/reverse_dns.md) is the other direction... PTR lookups
refining a match rather than resolving an offender... and rides its own
consent, `enable_rdns` (with its own `rdns_timeout`), on by default since
that gate can only veto a count, never aim one. The two are deliberately
separate switches. See [configuration](configuration.md) for those two
settings.
