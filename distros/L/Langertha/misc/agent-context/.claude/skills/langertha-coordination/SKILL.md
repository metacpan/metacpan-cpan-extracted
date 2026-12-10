---
name: langertha-coordination
description: "Use when work in one Langertha family repo touches another — core and holmgang, knarr, raider, skeid: ownership, cross-board cards, pins, release order."
---

# Langertha family — working across the repos

The family is five CPAN distributions, each its own Git repository, checked out side by side.
Paths here are relative to a repo's **main checkout**: from there core is `../langertha` and a
sibling is `../langertha-<name>`. From a worktree (`.claude/worktrees/<name>/`) `../langertha`
points nowhere — go from the main checkout, or use the full path. There is no shared workspace
and no shared board; karr cards are the channel between the repos.

## Who owns what

| Repo | Distribution | Owns |
|---|---|---|
| `langertha` (core) | `Langertha` | engines, roles, value objects, the canonical API (`chat_f`, `supports()`, `Response`), plugins and tracing, the provider manifest; the family skills and shared agents (skilletor source `langertha`) |
| `langertha-holmgang` | `Langertha-Holmgang` | deterministic tool-use benchmarks: cases in simulated worlds, graded on the end state, the `holmgang` command |
| `langertha-knarr` | `Langertha-Knarr` | the LLM hub: any engine, a Raider or a remote agent served over the OpenAI / Anthropic / Ollama / A2A / ACP / AG-UI wire protocols, Langfuse tracing, the `knarr` command |
| `langertha-raider` | `Langertha-Raider` | the autonomous agent `Langertha::Raider`, the `Langertha::Raid` orchestration layer, the `raider` command |
| `langertha-skeid` | `Langertha-Skeid` | the routing service: one Mojolicious process in front of many LLM nodes — routing, admission, metering, the `skeid` command |

Where a need belongs:

- a wire format, an engine, a capability flag, a value object, a hook a sibling calls → core
- benchmark cases, simulators, grading → holmgang
- serving a protocol to clients, the hub's handlers → knarr
- the agent loop, missions, the Raid nodes → raider
- routing, nodes, keys, usage events → skeid
- a change in core *and* a sibling → one card on each board, linked (below)

## The dependency points one way

Every sibling `requires 'Langertha'`; **core never requires a sibling**, and no sibling
requires another (knarr can front a Raider without requiring it). Core does not reach into a
sibling's code; a sibling uses core's public surface. The hooks core promises its siblings are
ADR 0028 in the core tree (`../langertha/docs/adr/`); ADR 0026 records why Raider left core.
A sibling that needs a private of core asks core to make it public — a card, not a
workaround.

## Handing a need to another board

Each repo has its own board in its own `refs/karr/*`. A card on another board is filed by
running `karr create` inside a checkout of that repo — the sibling directory already is one:

```bash
# from a sibling: the core need, recording where it came from
karr --dir ../langertha create --title "Expose X as a public hook" --priority high \
  --tags family --escalated-from langertha-knarr#12 \
  --body 'Needed by langertha-knarr k12: …'

# back in the sibling: what its card waits on, then block it and let go
karr edit 12 --add-needs langertha#57 --block "needs langertha#57: hook first" --release

# what this board waits on, and whether it is done yet; then drop settled links
karr needs --board langertha=../langertha
karr needs --board langertha=../langertha --resolve
```

- A cross-board reference is `BOARD#ID` with the repo's directory name as `BOARD`
  (`langertha#57`, `langertha-raider#8`), never a path. `create` also takes `--needs BOARD#ID`
  when the new card itself waits on another board.
- `karr needs` finds a board only through `--board NAME=PATH` (repeatable) or the fleet config
  (`~/.config/karr-foundation/config.yml`): `dirs:` lists repo roots, `scan:` parent
  directories whose children are matched by directory name. There is no sibling fallback —
  without either, `langertha#57` is reported as an unknown board.
- Look first (`karr --dir ../langertha list --compact`); a card that already covers the need
  gets a note (`karr --dir ../langertha edit ID -a "…"`), not a twin.
- Filing is the coordinating main agent's job. A worker writes on its own card what is needed
  and for which board; the agent that dispatched it files the card.
- Never edit another repo's files from here. Work there is done by an agent started inside
  that repo, with that repo's rules, agents and skills — or it waits as a card.

## Pins: the version in the core tree

A sibling pins `Langertha` in its `cpanfile`. When the sibling's change needs a core change
that is not released yet, pin the `$VERSION` of the core working tree — core's next release:

```bash
grep -m1 'our $VERSION' ../langertha/lib/Langertha.pm
```

- That pin is the whole statement of the dependency. A CPAN version behind the core tree is
  never a blocker and never a card; waiting for a release is not a block.
- Without such a need the pin stays — it names what the code needs, not the newest number in
  sight.
- A pin on an unreleased core version means core is released first (order below).

## Testing a sibling against core

Before a core merge, run the sibling's suite against the core tree that carries the change —
often a core worktree, not core's main checkout. `prove -I` skips a directory that does not
exist without a word and then tests the installed `Langertha`, a false green; check first:

```bash
core=../langertha/.claude/worktrees/<name>   # the core tree with the change, or ../langertha
( cd ../langertha-knarr && test -d "$core/lib" || exit 1; prove -I"$core/lib" -lr t/ )
```

(`$core` is relative to the sibling's main checkout, like every path here.)

After the merge on core's `main`, install core so every sibling tests against it without
`-I`:

```bash
( cd ../langertha && [ "$(env | grep -c TEST_LANGERTHA)" = 0 ] \
  && DZIL_DOCKER_API_SKIP=1 dzil install )
```

`dzil install` runs core's test suite; the environment check keeps core's live tests (`t/8x`,
real provider spend) disarmed, and `DZIL_DOCKER_API_SKIP=1` keeps the build away from the
container engine. Never source a `.env` or set a `TEST_LANGERTHA_*` variable in a command that
runs a suite, and never print the environment — count, never list.

## A core change is done when its siblings are checked

A change to core's public surface is not done until every sibling that uses it has been
checked against it:

```bash
grep -rn 'the_changed_method' ../langertha-{holmgang,knarr,raider,skeid}/lib
```

Each hit is a sibling whose suite runs against the changed core (above). A sibling that breaks
gets a card on its own board, linked to the core card (`--needs` / `--escalated-from`); the
core card notes which siblings were checked and how. Renaming or reshaping anything a sibling
calls — privates included — needs that card before the change lands.

## Release order

`langertha` → `langertha-holmgang` → `langertha-knarr` → `langertha-raider` →
`langertha-skeid`. A sibling that pins an unreleased core goes out after that core release;
coupled distributions are released together, and every release waits for the maintainer's
explicit word. Each repo's release-manager owns its own `Changes`, pins and release audit.

## Shared skills and agents come from core

Core's `.claude/skills/<name>/` and `.claude/agents/<name>.md` are offered to the siblings
through the skilletor source `langertha` (`https://github.com/Getty/langertha.git`). A sibling
installs:

- skills `perl-ai-langertha@langertha` (calling Langertha) and
  `langertha-coordination@langertha` (this skill);
- agent `langertha-llm-advisor@langertha` (provider-reality advisor, read-only).

Installed copies in a sibling (a skill directory carrying its own `.gitignore`, an agent
`.claude/agents/.local.<name>.md`) are build artifacts: change them in core, then run
`skilletor sync` in the sibling. From a sibling, that change is a card on core's board.

The other core skills (`langertha-core`, `langertha-internals`, `langertha-testing`,
`langertha-adr`) are installed only in core. From a sibling, read them in the core tree at
`../langertha/.claude/skills/<name>/SKILL.md` when a question needs core internals.
