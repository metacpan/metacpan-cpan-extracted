# Commands

`karr --help` lists the commands and `karr <cmd> --help` their options. The
full description of each is its manual page, such as
`perldoc App::karr::Cmd::List`; `perldoc karr` is the map.

| Commands | Notes |
|---|---|
| `init`, `config`, `disable`, `enable` | board setup and settings |
| `create`, `show`, `list`, `edit`, `move`, `archive`, `delete` | `list` hides finished cards unless asked with `--status` or `--archived`; `delete` asks, or needs `--yes` |
| `pick`, `handoff`, `unlock`, `needs`, `agent-name` | [working with agents](multi-agent.md) |
| `board`, `dashboard`, `log`, `metrics`, `context` | `board` hides the final column unless `--done`; `dashboard` takes a directory and needs no configuration |
| `sync`, `readonly`, `backup`, `restore`, `destroy`, `set-refs`, `get-refs`, `materialize`, `import`, `repair` | [storage and sync](storage.md) |
| `skill`, `completion` | agent skills, shell completion |

## Card ids and repository

A card id is a number, and `kNN` names the same card: `karr show k30` is
`karr show 30`, also in lists such as `k30,31`. In prose write `k30`, never
`#30`, which a forge resolves against its own issues.

karr finds the repository from the current directory upward. `--dir PATH` starts
somewhere else and works before or after the command; `skill` and `dashboard`
refuse it.

## Output

`--json` gives machine-readable output on the commands that report on the board
(not `backup`, `restore`, `destroy`, `set-refs`, `get-refs`, `sync`,
`completion`). `list --json` returns whole cards, and `create --json` the new
one.

`--compact` is terse text, on `board`, `config`, `context`, `dashboard`,
`list`, `log`, `metrics`, `pick` and `show`.

## Exit codes

| Code | Meaning |
|---|---|
| `0` | success, including no-ops such as archiving an archived card |
| `1` | runtime failure: unknown card, no board, git or sync failed, write refused in a read-only clone, missing `--yes`, or a batch with a failed item |
| `2` | usage error: unknown command or option, bad value, wrong number of arguments |

The contract is [ADR 0002](adr/0002-exit-code-contract.md).

## Shell completion

The script is static: it holds the command and option names and never calls
`karr` while completing.

```bash
source <(karr completion bash)               # bash, this session
karr completion zsh > "${fpath[1]}/_karr"    # zsh, once
karr completion fish | source                # fish, this session
```
