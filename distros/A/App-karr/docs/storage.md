# Storage and sync

The board lives in Git refs, never in your work tree
([ADR 0001](adr/0001-refs-first-with-materialized-file-view.md)).

| Ref | Holds |
|---|---|
| `refs/karr/config` | the settings that differ from the defaults |
| `refs/karr/tasks/<id>/data` | one card |
| `refs/karr/log/<role>/<email>` | activity log, one per identity; role `user` or `agent` keeps a person and an AI with one git config apart |
| `refs/karr/meta/*` | next id, board identity, encoding marker |

## Sync

A command that writes the board fetches it, writes, and pushes. Commands that
only read (`board`, `list`, `show`, `log`, `context`, `metrics`) read this
clone as it is; `karr sync` fetches what others changed. `--local-only` skips
fetch and push.

`git clone` does not fetch `refs/karr/*`: run `karr sync` once in a new clone.
When the remote cannot be reached, the change stays in the clone, marked
`(saved in this clone, not on the remote)`, until `karr sync` lands it. The
refusals that protect a board against a swapped or emptied remote are described
in `perldoc App::karr::Cmd::Sync`. Fleet refs under `refs/karr-foundation/*`
have a separate remote mirror and a guarded push; a stale fleet push requires
reconciliation before retrying. The native route and the CLI route to a server
without atomic-push support can publish only part of a multi-ref push. On board
pull, proven activity-log appends are joined, remote content first and local
new lines after it. A missing base, rewrite, invalid record or ambiguous equal
first new lines falls back to reporting the conflict and parking any local
version.

## Read-only clones

A push the remote denies write access to (a public repository cloned over
`https://` without credentials, a read-only deploy key) is not retried. The
change is taken back and the clone becomes read-only for the board: later
writing commands are refused, reading and fetching keep working, and every
command warns on STDERR. The state is kept in the clone's git config.

```bash
karr readonly                # show: off, denied or on
git remote set-url --push origin git@github.com:owner/repo.git   # fetch stays https
karr sync                    # a push that lands lifts the state
karr readonly off            # or clear it by hand
karr readonly on             # a clone that is only for reading
```

A remote that is unreachable or rate-limited, or that rejects a ref for its own
reason (a hook, a protected ref), does not make a clone read-only. See
`perldoc App::karr::Cmd::Readonly` and
[ADR 0009](adr/0009-a-clone-that-cannot-write-the-board-is-read-only.md).

## Backup, restore, destroy

```bash
karr backup > karr-backup.yml      # or --output FILE
karr restore --yes < karr-backup.yml
karr destroy --yes
```

`restore` replaces the board with the snapshot: cards that are not in it are
deleted. A snapshot that cannot be applied leaves the board as it was.
`destroy` removes the whole board. Both carry their deletions to the remote.

## A card

```markdown
---
claimed_at: 2026-03-12T10:05:00Z
claimed_by: agent-fox
class: standard
created: 2026-03-12T10:00:00Z
id: 1
priority: high
started: 2026-03-12T10:05:00Z
status: in-progress
title: Fix login bug
updated: 2026-03-12T10:05:00Z
---

Task description here.
```

The format is kanban-md's. `karr materialize ../board` writes the board there as
`config.yml` and `tasks/*.md` to grep or to hand to kanban-md, and
`karr import ../board --yes` reads it back, deleting cards that have no file.
The directory is required; `materialize` refuses one that already holds a
`config.yml` or cards unless `--force` is given, and leaves other files alone.
Before writing refs, import rejects malformed cards, invalid IDs (anything
other than a canonical positive decimal integer) and duplicate IDs, naming the
offending files. The view is never the source of truth. kanban-md's `parent` field survives the
round trip, but karr does not use it: relate cards with `depends_on` and
`needs`.

## Helper refs

Plans, specs or scratch state can travel through git without becoming cards:

```bash
karr set-refs superpowers/spec/1234.md draft ready    # arguments joined by a space
karr set-refs superpowers/spec/1234.md < design.md    # a document, stored verbatim
karr get-refs superpowers/spec/1234.md
```

Branches, tags, remotes, stash, `refs/karr/*` and `refs/karr-local/*` are
refused. The `refs/karr-foundation/` chain, log and question refs can be read,
not set.

## From Perl

The modules behind the CLI can be used directly; see
`perldoc App::karr` under PROGRAMMATIC USAGE.
