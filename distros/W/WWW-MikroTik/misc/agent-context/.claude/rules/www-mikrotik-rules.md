# WWW::MikroTik House Rules

The shared house rules come from skilletor — bundle `getty-cpan-dist@getty`: engineering
discipline, the delegation lock, the publish gate, karr coordination, CPAN release. They load
as `.claude/rules/.local.*.md`; if they are missing, run `skilletor sync` and publish nothing
until they load. This file adds what is true only here, and wins where it differs.

## What this repo is

Simple Perl client for the MikroTik RouterOS REST API — *deliberately* one class: no entity
classes, no IO role, no CLI unless the maintainer asks. Read first: `lib/WWW/MikroTik.pm` is
the whole client; read `request` before adding a verb. `TODO.md` is the design until the code
exists, then the code wins.

## Agent team

| Task | Agent |
|---|---|
| Implement / refactor / debug anything under `lib/` | `www-mikrotik-worker` (default) |
| Write or extend tests in `t/` | `www-mikrotik-test-writer` |
| POD in the house format | `www-mikrotik-doc-writer` |
| Commits, `Changes`, card → done, pre-release audit | `www-mikrotik-release-manager` |
| Read-only research, audit, gap analysis | `www-mikrotik-worker` ("read-only, change nothing") |

Behavior-relevant = everything under `lib/` and `t/`, request building, auth, JSON handling,
error handling. Prose in `README.md`, `TODO.md` and `Changes` bullets is not — the main agent
may edit those.

## Hazards — the short form (mechanism and background: skill `www-mikrotik-core`)

- **Tests assert the wire**: method, URL, headers, body bytes — not only the decoded return.
- **Tests never talk to a real router.** Everything goes through the injected `ua` mock in
  `t/lib/`. The live test is gated on `MIKROTIK_TEST_HOST`, is read-only, and you never set
  that variable or widen a test to depend on it. A router is production gear: a stray
  `remove` or `set` is an outage.
- **`prove -l t/` is not recursive** and silently skips subdirectory tests, exiting 0. Use
  `dzil test` or `prove -lr t/`.
- **An untracked file does not exist as far as dzil is concerned.** `git add` new files as
  soon as they exist; `git status` is the last check before any release.
- **RouterOS values are strings, both directions.** No boolean/number coercion "for
  convenience" — it breaks round-trips and every consumer's `eq` comparisons. Send
  `JSON->true` and the router rejects it.
- **`PUT` is `add`, `POST` is a command.** A `POST` with a record body to a menu path is a 406
  from the router. Verb mapping: skill `www-mikrotik-core`.
- **`.id` values (`*1A`) go into the path unencoded.** URL-escaping the `*` yields a 404 that
  looks like "record not found".
- **Only `www-mikrotik-core` is owned here.** The shared skills under `.claude/skills/` are
  skilletor install artifacts; an edit there is overwritten by the next sync — change them in
  their source.

## Perl conventions — reference, don't restate

Module loading, Moo patterns, typing, cpanfile pinning, POD directives and the release flow
live in skills `getty-perl-core`, `getty-perl-moo`, `getty-perl-typing`,
`getty-perl-release-author-getty` and `perl-release-dist-ini` — force-loaded per lane via
`skills:`.
