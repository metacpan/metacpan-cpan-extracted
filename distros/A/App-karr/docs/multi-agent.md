# Working with agents

karr is made for several workers on one board. The words Claim, Backlog, Lock
and Activity log mean exactly what [CONTEXT.md](../CONTEXT.md) says.

## A session

```bash
export KARR_CLAIM=$(karr agent-name)   # once per session
karr pick --status todo --move in-progress
karr edit 1 -a "Cause is in the parser" --timestamp
karr handoff 1 --note "Implementation complete" --timestamp --release
karr log --agent "$KARR_CLAIM"
karr show --me                         # the card I last acted on
```

## Claim names

A claim is a lease on a card, matched by name. `karr agent-name` is the name of
the checkout's directory, so one worktree per agent gives each agent its own
name. For several agents in one directory use `karr agent-name --unique`.

`KARR_CLAIM` is per process and stands in for `--claim`:

- `pick`, `handoff`, `delete` and `archive` use it.
- `create`, `move` and `edit` use it only when the card ends up in a column that
  requires a claim (`in-progress` and `review` on a default board), so a note or
  a promotion leaves the card free.
- `karr list` uses it as its `--claimed-by` filter: with it exported, `list`
  shows your own cards. `karr board` shows everyone's.

An explicit `--claim` wins. A live claim of somebody else is refused; once it
is older than `claim_timeout` (default `1h`, `0s` never expires) the next agent
may take the card over.

## Backlog, pick and handoff

New cards go to `backlog`, which holds them back: `pick` and karr-foundation
never take them, they carry no claim, and a board with only backlog left counts
as done. `karr move ID todo` releases a card for work;
`karr move ID in-progress --claim NAME` takes it up directly.

`pick` takes a card that is not finished, blocked or claimed, ranked by class of
service (`expedite`, `fixed-date`, `standard`, `intangible`), then priority,
then id. Concurrent picks never get the same card. A pick lock left by a dead
agent expires after `lock_timeout`; `karr unlock` shows and breaks it.

`handoff --release` leaves the card in `review` unclaimed for the reviewer.
Without `--release` you stay its holder.

## Dependencies

`--depends-on` (same board) and `--needs BOARD#ID` (another repository) are
recorded and warned about, but do not block. What keeps a card out of `pick` is
`karr edit ID --block "why"`. `karr needs` reports the cross-board links, and
`karr needs --resolve` drops those whose far card is finished and lifts the
block when the last one settles. See `perldoc App::karr::Cmd::Needs`.

## Briefing an agent

`karr context` prints a short board summary with what others did recently, and
`karr context --write-to AGENTS.md` keeps it current inside a file.

## Skills

Two skills ship with karr:

- `kanban-issues-karr-coordination`: reading a board, picking, claiming and
  creating cards, handing them to subagents, configuring and syncing.
- `kanban-issues-karr-ticket`: working the one card an agent was handed.

```bash
karr skill install                              # detected agents, this directory
karr skill install --agent codex --global       # claude-code, codex or cursor
karr skill check --global
karr skill update
karr skill show kanban-issues-karr-ticket
karr init --name "My Project" --claude-skill    # during board setup
```

Where the files go and what `check` reports:
`perldoc App::karr::Cmd::Skill`.
