# Agent Updates

The server can build a single file agent and hand it out, so agents
update themselves. Building happens on the server, and an
`agent_update` job pushes a build to the agents you target.

## Building

The server needs the agent's dist, System::InvAndConf, and
App::FatPacker installed, or checkouts of the first two named in
`agent_build_lib`. None of them are needed by the server otherwise.

```
dangernoodle agent build -w
dangernoodle agent list
dangernoodle agent show 3
dangernoodle agent remove 2
```

A build runs in the background, and `-w` waits for it. Each one is
`building` until done, then `ok` or `failed`, with the error kept. A good
build is kept as `$base_dir/agent_builds/$sha256.fat`. A build identical
to one already kept fails and names that build, so each file is kept
once.

- `--min-perl` :: The oldest Perl it should run on, default 5.022. Only
  used to list the modules a host with that Perl needs, under
  `not_core_at_min`.
- `--note` :: A note kept with it.

`host_needs` lists the XS modules hosts must have installed, such as
IO::Socket::SSL. A build can not be removed while it is building or a
unfinished `agent_update` job hands it out.

## Updating

```
dangernoodle job create -t agent_update --build latest -s '*' --dry-run
dangernoodle job create -t agent_update --build latest -s '*' --canary-count 2 --batch 20%
```

`--build` is the build's ID, or `latest` for the newest good one. Either
way it is pinned when the job, template, or cron is made, its SHA-256
and size going in the job details, so a signature covers the exact
file. A cron made with `latest` keeps handing out that build.

Left out of the targets, and listed by a dry run:

- Agents already running the build.
- Agents not running as a fatpacked file, such as those installed via
  cpanm or a package, unless `--include-unpacked` is given. Their
  installed script is then overwritten, so the next package upgrade
  puts the old one back.

Agents say whether they are fatpacked, and the SHA-256 of their file,
with each poll.

## What the Agent Does

1. Fetches the build from `/api/v1/agent_build/$sha256`, which only
   hands it to a agent with a picked up task for it, and checks its size
   and hash.
2. Runs `NEW -b BASE_DIR selftest`. That pings the server and collects a
   basic inventory, sending and saving nothing. It must exit 0 with
   nothing on stderr within the confirm window, or the task fails with
   its output and nothing changes.
3. Backs up its own file, puts the new one in place, reports the task,
   and exits. Init starts the new one.
4. The new agent has the confirm window to reach the server. If it can
   not, it puts the old file back and exits, so init starts the old one.

The confirm window defaults to `agent_update_confirm` from the config,
70 seconds, and `--confirm` overrides it. It is always on, and covers
the self test, init's restart delay, and the first poll.

The agent's service must be restarted by init when it exits. The
systemd unit uses `Restart=always` for this, and the FreeBSD rc script
runs it under `daemon -R`. An agent run from cron via `once` picks up
the new file on its next run.

## Permissions

- `agent_build.create`, `agent_build.list`, `agent_build.remove` ::
  Building, listing, and removing builds. Scope: none.
- `job.create.agent_update` :: Creating `agent_update` jobs. Scope:
  instance.

Signing works as for any other job. See [Signing](signing.md).
