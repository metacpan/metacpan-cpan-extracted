# Commands

```
agent_dangernoodle [-b <base dir>] <command> [options]
```

`-b` sets the base dir, overriding `DANGERNOODLE_AGENT_BASE_DIR` and the
default, `/var/db/dangernoodle_agent`. See
[Configuration](configuration.md).

## register

```
agent_dangernoodle register -e <endpoint> -k <registration key> \
    -s <slug> -g <group> -i <instance> [-a <api key>] [-r] \
    [--i-know-http-is-insecure] [--i-know-unverified-tls-is-insecure] \
    [--hostname <hostname>] [--ca-file <file>] \
    [--sneck-cache <file>] [-t <job type>] [--base-dir-mode <mode>] \
    [--base-dir-group <group>]
```

Registers with the endpoint and writes `agent.json`, mode 0600.

- `-e`, `--endpoint` :: The endpoint URL, such as
  `https://dn.example.org:5443`. Required.
- `-k`, `--key` :: The registration key. Required, unless
  `DANGERNOODLE_REGISTRATION_KEY` is set.
- `-s`, `--slug` :: The slug, which must exist on the server. Required.
- `-g`, `--group` :: The primary group, which must exist on the server.
  Required.
- `-i`, `--instance` :: The instance name. Required.
- `-a`, `--api-key` :: The API key to use. Generated if not given, or
  taken from `DANGERNOODLE_API_KEY`.
- `-r`, `--reregister` :: Replace the existing state file, and the
  instance on the server if the registration key allows it.
- `--i-know-http-is-insecure` :: Allow an http endpoint, which sends the
  API key in the clear.
- `--i-know-unverified-tls-is-insecure` :: Do not verify the endpoint's
  TLS cert, such as for a self-signed one. Saved as `tls_insecure`.
- `--hostname` :: The hostname to report, instead of the system's.
- `--ca-file` :: A CA file for verifying the endpoint, instead of the
  system's CAs.
- `--sneck-cache` :: The sneck cache for `sneck_fetch` and sneckaries.
- `-t`, `--job-types` :: The only job types to run, more than once or
  comma separated. Saved as `job_types`. See
  [Tasks](tasks.md#limiting-job-types).
- `--base-dir-mode` :: The base dir's mode, such as `0750`. Saved as
  `base_dir_mode`. Default is `0700`.
- `--base-dir-group` :: The base dir's group, a name or GID. Saved as
  `base_dir_group`.

The env vars keep the keys out of the process list.

## deploy

```
agent_dangernoodle [-b <base dir>] deploy [-n] [-f] [--rc <rc>] [--bin <path>] \
    [--no-enable] [--no-start] [--keep-signed-jobs] [--keep-cron-runs] \
    [--keep-template-runs]
```

Installs the service file for the init system, with the agent's path
and base dir in it, then enables and starts it. If it is already
running and its file or vars changed, it is restarted. Register first,
as it refuses to without `agent.json` in the base dir. Needs root,
unless a dry run. See [Service Files](install.md#service-files).

- freebsd :: `/usr/local/etc/rc.d/agent_dangernoodle`, the paths set
  in rc.conf as `agent_dangernoodle_bin` and
  `agent_dangernoodle_base_dir`.
- openrc :: `/etc/init.d/agent_dangernoodle`, the paths set the same
  way in `/etc/conf.d/agent_dangernoodle`.
- openwrt :: `/etc/init.d/agent_dangernoodle`, with `PROG`, `BASE_DIR`,
  and `PERSIST` in it, enabled and started via the script. It must be
  registered in `/etc/dangernoodle_agent`, which the script links
  `agent.json` and `keyring.json` from into the base dir. That dir, the
  agent, the script, and its `/etc/rc.d` links are listed in
  `/etc/sysupgrade.conf`, so a firmware upgrade keeps them, in a block
  marked `# BEGIN agent_dangernoodle` and `# END agent_dangernoodle`. The
  block is added if missing and replaced if it differs. The rest of the
  file is left alone.
- systemd :: `/etc/systemd/system/agent_dangernoodle.service`, with
  `ExecStart=` and `DANGERNOODLE_AGENT_BASE_DIR` in it, followed by
  `systemctl daemon-reload`.

A masked systemd unit is refused, even with `-f`, as writing the unit
over its link to `/dev/null` would undo the mask. Unmask it first.

It exits 1 if a step failed, or something it needed was skipped, such as
the service not being startable or its vars not readable. A dry run
exits 1 if the deploy would for a skip, so it can be used as a check.

Options...

- `-n`, `--dry-run` :: Only say what would be done.
- `-f`, `--force` :: Replace a service file there that differs. Without
  it, the differences are shown and nothing is done.
- `--rc` :: The service file, `freebsd`, `openrc`, `openwrt`, or
  `systemd`. Default is from the OS and init system.
- `--bin` :: The agent the service runs. Default is this one.
- `--no-enable` :: Do not enable it.
- `--no-start` :: Do not start or restart it.
- `--keep-signed-jobs`, `--keep-cron-runs`, `--keep-template-runs` ::
  OpenWrt only. Also link `signed_jobs.json`, `cron_runs.json`, or
  `template_runs.json`, so a reboot does not lose them. Off unless given.

## daemon

```
agent_dangernoodle daemon
```

Runs in the foreground, polling, running tasks, and sending inventory
and sneck results, until sent TERM or INT. A task running then is killed
and reported as errored. Logs go to stderr. The service files in `rc/`
run this.

## once

```
agent_dangernoodle once
```

Uploads what is in the outbox, sends inventory and sneck results if
they changed, polls once, runs any ready tasks, and exits. Useful for
testing. Do not run it while the daemon is running, as both would pick
up and upload tasks.

## status

```
agent_dangernoodle status [-p]
```

Prints the state, minus the API keys, and any results waiting to be
uploaded. `-p`, `--poll` also polls the endpoint, to check it can be
reached and the API key works.

## selftest

```
agent_dangernoodle selftest
```

Pings the endpoint and collects a basic inventory, the system, CPUs,
memory, and network interfaces, addresses, and routes, sending and
saving nothing. Prints what it checked and exits 0, or prints why to
stderr and exits 1. An `agent_update` task runs it on the new agent
before putting it in place. See [Updating Itself](tasks.md#updating-itself).

## inventory

```
agent_dangernoodle inventory [-p]
```

Prints the inventory as JSON, so what would be sent can be checked. It
uses the inventory settings in `agent.json` and fails as a push would if
one is not valid. Before the agent is registered, it uses the defaults.
`-p`, `--push` sends it to the endpoint now instead, even if unchanged.
See [Inventory](inventory.md).

## sneck

```
agent_dangernoodle sneck [-p]
```

Shows the sneck cache's age and when it was last sent. `-p`, `--push`
sends it to the endpoint now, even if unchanged or stale. See
[Sneck](sneck.md).

## fatpack

```
agent_dangernoodle fatpack [-o <output>] [-I <dir>]... [--min-perl <version>]
```

Builds a single file agent from the agent and System::InvAndConf found
in `@INC`, with every pure Perl module they need that is not core packed
in. Needs App::FatPacker. Can not be run from a fatpacked agent. See
[Fatpacked](install.md#fatpacked).

- `-o`, `--output` :: Where to write it. Default is
  `agent_dangernoodle.fat`.
- `-I`, `--include` :: Look here for modules before `@INC`, such as
  `lib` of a checkout. Repeatable.
- `--min-perl` :: The oldest Perl it should run on, dotted, such as
  `5.22.0`, or decimal, such as `5.022`. `5.22` is refused, as Perl
  reads it as 5.220. Modules packed as core that are not core there are
  listed. Default is 5.022.
