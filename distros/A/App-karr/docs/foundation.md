# karr-foundation

`karr-foundation` is the second program in this distribution. Each call is one
complete tick: it looks at the configured repositories, decides per board
whether there is work, and runs your agent command there until the board stops
moving. Start it from cron or a systemd timer:

```bash
*/5 * * * * karr-foundation
```

Agent execution is opt-in per board. `karr-foundation --status` is a read-only
overview and never refreshes boards or starts agents. A plain tick with no board
set to run falls back to an overview.

To try everything on one machine, without a server or credentials, use the
[sandbox](../ex/README.md):

```bash
./ex/setup.sh --reset
perl -Ilib bin/karr-foundation --config ex/config.yml --status
```

- [One repository](#one-repository), [how a run is judged](#how-a-run-is-judged)
- [A fleet](#a-fleet), [when a board is drained](#when-a-board-is-drained)
- [Named agents and routing](#named-agents-and-routing)
- [Chain and plan](#chain-and-plan), [questions](#questions)
- [Keeping a board out](#keeping-a-board-out), [reference](#reference)

On Windows it runs no agents (that needs `fork`, process groups and `/bin/sh`);
`--status`, `ask`, `answer`, `chain` and `plan` work.

## Files

| File or ref | Scope | Written by |
|---|---|---|
| `~/.config/karr-foundation/config.yml` (`--config` moves it) | this machine | you |
| `agents.state`, `assignment.yml` beside it | this machine | foundation; you or the coordination agent |
| `<repo>/.karr` | this repository, this machine | you |
| `<repo>/.karr.state`, `.karr.lock`, `.karr.log` | this repository, this machine | foundation |
| `foundation.enabled` in `refs/karr/config` | the board, synced | `karr disable` / `enable` |
| `refs/karr-foundation/*` in the hub | the fleet, synced | `plan`, `chain`, `ask`, `answer` |

Put `.karr`, `.karr.state`, `.karr.lock` and `.karr.log` in `.gitignore`;
`karr init` does not.

## One repository

```yaml
# ~/.config/karr-foundation/config.yml
dirs:
  - /srv/webapp
```

```yaml
# /srv/webapp/.karr
mode: ticket
command: my-agent --task "$KARR_TASK" --prompt "$PROMPT"
max_runtime: 1800
max_attempts: 2
```

`command:` is a shell template. `claude: true` writes the Claude Code command
for you instead. `karr-foundation --dry-run --verbose` shows what the next tick
would do, without doing or writing anything.

`mode:` says what one pass over a repository is:

- `drain` (default): run again until the board stops moving.
- `single`: one run, the agent picks its own work.
- `ticket`: one run about one card that foundation names, chosen by the rules of
  `karr pick`. The id is added to `$PROMPT` and exported as `$KARR_TASK`. The
  agent claims the card itself, under the `KARR_CLAIM` foundation exports.

The agent's output goes to `.karr.log`, and to the terminal when there is one.

## How a run is judged

| Outcome | What it means | What follows |
|---|---|---|
| progress | the board moved (in ticket mode: that card) | keep draining |
| stall | a card the agent worked on did not move | count an attempt; at `max_attempts` block the card |
| common-error | non-zero exit, timeout, the run's own error report, or an error pattern in a run that moved nothing | no card is blamed, the repository cools down |
| idle | the agent did nothing | stop |

A card held by somebody else is never blocked, and nothing is blocked without
evidence that the agent worked on it. A cooldown starts at `cooldown_base`
minutes, doubles up to `cooldown_max` and ends with the next clean run.

## A fleet

```yaml
# ~/.config/karr-foundation/config.yml
scan:
  - /srv                    # every direct subdirectory that is a board
concurrent: 3               # repositories with an agent at once (default 1)
hub: /srv/fleet-hub         # the repository carrying refs/karr-foundation/*
```

`scan:` takes direct children that have a `.karr` file or are karr boards;
`dirs:` names repositories. A repository found both ways runs once. There is
never more than one agent per repository. Concurrency across repositories is
bounded by the tightest of `concurrent:` here, `concurrent:` on an agent
definition and `limits:` of the current chain. The hub is needed for chains and
questions only.

## When a board is drained

A board is drained when nothing is left to do: every card is finished, held in
`backlog` or blocked. Then one command of yours can run:

```yaml
# /srv/gate/.karr
command: my-agent --prompt "$PROMPT"
on_drained: ./release-gate.sh
on_drained_max_runtime: 1800
on_drained_max_rounds: 3
```

karr does not interpret what it does or how it exits; the exit code only goes to
`.karr.log` and `.karr.state`. It gets `KARR_REPO` and `KARR_ROLE=hook`. It may
file new cards, which the next tick works. To keep that from looping, the same
board state is not asked twice, and consecutive rounds in which the hook made
work are capped by `on_drained_max_rounds` (`0` disables). `--force` overrides
both.

## Named agents and routing

```yaml
# ~/.config/karr-foundation/config.yml
agents:
  main:
    command: claude
    kind: claude-code       # karr appends -p "$PROMPT", output format, limits
    permission_mode: bypassPermissions
    max_turns: 30
    concurrent: 2
    probe_every: 15m
  cheap:
    command: my-small-agent --quiet
  planner:
    command: claude
    kind: claude-code
    role: coordinator       # at most one
default_agent: cheap
routing: >-                 # prose for the coordinator, never parsed
  cheap does routine work. main is for releases.
```

A repository picks one with `agent: cheap` in its `.karr`. `kind: shell`, the
default, appends nothing to the command.

When a run ends in a common error its agent is marked failing, and every board
using it is skipped until the next attempt after `probe_every`. `--force` does
not shorten a cooldown or this wait. `--status` shows both.

The **coordination agent** (`role: coordinator`) is called at most once at the
end of a tick, and only when a plan is missing or broken: a `kind: plan` step, a
stale step, an overdue `escalate_to_ai` question, or a repository that cannot be
routed. It writes chains, questions and `assignment.yml`:

```yaml
# ~/.config/karr-foundation/assignment.yml
repos:
  /srv/webapp:
    - main
    - WAIT                  # rather wait than use anything else
```

You can write that file by hand. The first working agent in the list is used.

The command for a board comes from the first of these: `--command`,
`default_command`, the `.karr` `command`, the `.karr` `agent`, the assignment,
`default_agent`, `claude: true`. For a locally disabled board, local opt-in
includes any of those command or agent settings, effective `claude: true`, or a
matching nonempty assignment chain, including `WAIT`. `--force` alone is not
an opt-in.

## Chain and plan

A chain is a plan for the whole fleet: a graph of steps kept in the hub.
`plan` replaces it with a YAML or JSON document, `chain` executes what is ready.

```bash
karr-foundation plan <<'CHAIN'
steps:
  - id: docs
    kind: shell
    repo: /srv/docs-site
    command: ./build-docs.sh
    precheck: board_actionable == yes
  - id: registry
    kind: question
    needs: [ docs ]
  - id: publish
    kind: shell
    repo: /srv/webapp
    needs: [ registry ]
    command: ./publish.sh
limits:
  concurrent: 4
note: release
CHAIN

karr-foundation chain --dry-run
karr-foundation chain
```

`plan --dry-run` only checks, `--input PATH` reads a file, and a chain with a
running step is replaced only with `--force`. A step never names an agent. The
kinds are `ticket` (one card, in ticket mode), `shell` (a command under the
repository's lock), `question` (waits for an answer) and `plan`, which is not
executed but handed to the planner.

A step whose `precheck` no longer holds is marked stale and not run; a failed
step stops its own branch only. The executor refreshes the fleet before reading
and the target board before measuring facts. If the board pull returns false or
throws, that step stays pending. With a remote, the executor starts work when
its claim actually updated the step ref and still belongs to this run. If the
guarded push omitted the step ref, another process in the same clone may have
published that claim. A fresh pull must confirm the same step OID, mirror
agreement, chain and run ownership, even if another ref, such as the log, was
rejected. A denied push does not permit this confirmation. A sent ref reported
as already up to date is not this omitted-ref case. A stale push is reconciled,
not treated as a claim; if refresh fails and stops the tick, the executor first
rolls back its own still-unpublished claim if the step was not updated. With no
remote, the local claim suffices. The facts a precheck can use are in
`perldoc App::karr::Foundation::Executor`. Each run writes a log ref in the hub,
read with `karr get-refs refs/karr-foundation/log/<run>`.

## Questions

A question is asked once and answered by anyone, without knowing the chain:

```bash
karr-foundation ask "Which registry?" --options cpan,darkpan \
    --default cpan --policy use_default --wait 3600 --step registry
karr-foundation answer 1 darkpan --note "private release"
```

`--step` binds it to the chain step with that id, which stays pending until it
is answered. `--status` lists open questions. When `--wait` has passed,
`--policy` decides: `block` (default) keeps waiting, `use_default` takes
`--default`, `escalate_to_ai` asks the coordination agent. `answer --force`
replaces an answer. Ids of steps are what bind questions, so clear stale
questions before reusing an id.

## Keeping a board out

```bash
karr disable --reason "docs freeze"
karr enable
```

This is board state, so every machine honours it. A disabled board runs nothing,
whatever any configuration or `--force` says. On each regular tick, a locally
disabled board with local opt-in is refreshed once before the overview decision,
so a remote enable can take effect in that tick. A failed pull or reconciliation
exception skips the board. `--status`, `--dry-run`, unconfigured boards and
[read-only clones](storage.md#read-only-clones) do not refresh it. A board
still disabled after refresh stays skipped.

## Reference

| Option | Effect |
|---|---|
| `--config PATH` | config file; also moves `agents.state` and `assignment.yml` |
| `--status` | overview of every board, then exit |
| `--dry-run` | execute nothing (with `--verbose` to see the decisions) |
| `--verbose` | log lines and agent output; agent descriptions in `--status` |
| `--force` | run whatever the board state; replace an answer or a running chain |
| `--command CMD` | one command for every board |

Exit codes: `0` the tick finished, also when a chain step failed; `1` runtime
failure; `2` usage error.

| `config.yml` key | Meaning |
|---|---|
| `dirs:`, `scan:`, `concurrent:`, `hub:` | see [a fleet](#a-fleet) |
| `agents:`, `default_agent:`, `probe_every:`, `routing:` | see [named agents](#named-agents-and-routing) |
| `default_command:`, `default_prompt:` | fleet-wide command and prompt |
| `mode:`, `claude:`, `claude_bin:`, `claude_max_turns:`, `claude_permission_mode:`, `on_drained:`, `on_drained_max_runtime:`, `on_drained_max_rounds:` | defaults for the `.karr` keys |

| `.karr` key | Meaning (default) |
|---|---|
| `command:`, `agent:`, `claude:` | what runs |
| `claude_bin:`, `claude_max_turns:`, `claude_permission_mode:` | for `claude: true` (`claude`, 30, `bypassPermissions`) |
| `prompt:` | handed over as `$PROMPT` |
| `mode:` | `drain`, `single` or `ticket` (`drain`); `drain: true\|false` also works |
| `on_idle:` | `skip` or `always-run` (`skip`) |
| `max_runtime:` | seconds per run, `0` for no limit (1800) |
| `max_attempts:`, `max_iterations:` | stalls before blocking (2), drain cap (50) |
| `cooldown_base:`, `cooldown_max:` | minutes (1, 64) |
| `error_patterns:` | extra strings that count as a common error |
| `on_drained:`, `on_drained_max_runtime:`, `on_drained_max_rounds:` | see [drained](#when-a-board-is-drained) (none, 1800, 3) |

Full detail: `perldoc App::karr::Foundation` and its modules
`Foundation::Executor`, `Foundation::ChainStore`, `Foundation::Questions`,
`Foundation::Agents` and `Foundation::Coordinator`.
