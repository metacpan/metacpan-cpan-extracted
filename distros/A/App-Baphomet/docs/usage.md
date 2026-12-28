# Usage

The `baphomet` CLI is a App::Cmd app... `baphomet help` lists the commands
and `baphomet help <command>` details one. The commands that talk to the
running manager do so over its unix socket, by default
`/var/run/baphomet/socket`, overridable via `-s`/`--socket`. `stop` and
`status` also take the `--config` the manager was started with, and find its
socket by the `run_base_dir` there. A `--config` they can not read is an error,
so a `stop` never reaches a Baphomet it was not told to.

## Loosing and quieting the galla

```shell
# read the config, daemonize, and loose a galla per kur
baphomet start

# with a different config
baphomet start --config /some/other/config.toml

# stay in the foreground, printing what is logged to STDERR as well... handy
# under a supervisor or when debugging
baphomet start --foreground

# stop the gallas and the manager, waiting for the process to actually exit
baphomet stop

# do not wait for the exit, or cap the wait
baphomet stop --no-wait
baphomet stop --timeout 10

# stop the one started with a different config
baphomet stop --config /some/other/config.toml
```

`start` fails fast... every kur def is checked and every referenced rule is
loaded and has its embedded tests run before anything is spawned, so a typo
in the config or a broken rule is a start error rather than a runtime
mystery.

`stop` is asynchronous on the manager side... it acknowledges, then shuts
the gallas down, and then exits. So the command waits for the
manager process to actually die before returning, up to the config
`timeout` (30s when not specified). `--no-wait` skips the wait, `--timeout`
overrides the configured `timeout` value.

## Watching the watchers

```shell
# manager status and the up/down state of each galla
baphomet status

# the above plus each galla's full status block
baphomet status --all

# one galla in full
baphomet status sshd
```

A galla's status block includes its watchers with their effective settings,
its stats (lines seen, lines that did not parse, matches, bans, ban
errors... galla-wide totals plus `per_watcher` and `per_rule` breakdowns),
how many IPs it is currently counting, and any bans pending retry because
Ereshkigal could not be reached or refused them. The stats survive a restart via the stats
tablet, so the totals mean since first loosing.

Everything also logs to syslog under the daemon facility... the manager as
`baphomet`, each worker as `galla-<kur>`.

## The accused, the banished, the marked, and the ledger

```shell
# the IPs being counted but not yet banished... per IP the live hit
# count and the first and last hit epochs
baphomet accused

# just one galla's, or one IP wherever it is being counted
baphomet accused sshd
baphomet accused --ip 1.2.3.4

# the marks the gallas hold... per mark name the branded keys with their
# expiries and any stored value. just one galla's, or one mark name
baphomet marked
baphomet marked sshd
baphomet marked --name sshd-account-src

# the tracked records the gallas hold... per track name the keys with
# their expiries and the fields gathered so far. just one galla's, or
# one track name
baphomet tracked
baphomet tracked sshd
baphomet tracked --name mail-queue

# per galla and watcher, the log specs and globs each is set to watch
# and the files they resolve to now, or the journal matches
baphomet watching
baphomet watching sshd

# who Kur holds right now, per kur this Baphomet feeds... the manager
# asks Ereshkigal, expands fan_out gates to their members, and marks
# bans still pending delivery
baphomet banished
baphomet banished sshd

# which kurs hold a IP, on its own or by a network it is in
baphomet banished --ip 1.2.3.4

# the hash a rule's digest gate makes of a name, to find it in what
# marked and tracked show
baphomet digest neti

# the banishment history... every banishment any galla made, when,
# which kur, which IP, by which rule and watcher
baphomet ledger
baphomet ledger sshd --since 7d
baphomet ledger --ip 1.2.3.4 --tail 20
```

With `--ip` or `--name` what does not have it is left out, but a galla or kur
that could not be asked is still shown with its error, as it may well have it.

Every one of these rides the one manager socket... the CLI never reaches
around the manager to Ereshkigal, the manager does that itself. So
every command but `start`, `ledger`, `check_rules`, and `test_line` wants
the manager up; the manager in turn asks Ereshkigal for the `banished`
lists. `ledger` reads the shared ledger file straight from the tablet dir,
so it works with everything down. How far back the ledger reaches is
bounded by the `ledger_keep` setting, 30 days by default.

## Feeding LibreNMS

```shell
baphomet lnms-f2b-extend
baphomet lnms-f2b-extend --pretty

# GZip+Base64 compressed... what you want to use with snmpd
baphomet lnms-f2b-extend -b
```

`lnms-f2b-extend` speaks the exact JSON the fail2ban SNMP extend for
LibreNMS emits, each kur this Baphomet feeds standing in for a jail and its
banned tally coming from the manager's `banished` command, so a Baphomet
host drops straight into the LibreNMS fail2ban application with no fail2ban
present. Point an snmpd extend at it...

```
extend fail2ban /usr/local/bin/baphomet lnms-f2b-extend
```

With `-b` the reply is GZip compressed then Base64 encoded onto one line,
the LibreNMS extend compression convention it decodes on its own by the
GZip magic.

```
extend fail2ban /usr/local/bin/baphomet lnms-f2b-extend -b
```

It wants the manager up for the tallies, which is what reaches Ereshkigal;
with the manager unreachable it still emits valid JSON with `error` set and
`errorString` naming the fault, as the extend does. Since the snmpd user
drives it over the manager socket, the Neti gate governs it... see the
`command_perms` example in the [neti-gate](neti-gate.md) doc for
letting `snmpd` run just this one command.

## Working on rules

```shell
# run the embedded tests of every rule... the override dir and the shipped rules both
baphomet check_rules

# just one, from a rules dir being worked on in a checkout
baphomet check_rules --rules-dir ./share/rules syslog/sshd

# every rule of a group, found in the groups dir beside the rules one
baphomet check_rules --rules-dir ./share/rules %syslog/foreign-auth%

# a rule file by path, resolving nothing... repeatable
baphomet check_rules -f ./share/rules/syslog/sshd.yaml

# name the file each rule loaded from, its rank, and its tests by section
baphomet check_rules -v

# feed one line through a parser and a rule and see what comes of it
baphomet test_line --rule syslog/sshd \
    'Jul 12 08:15:50 mail01 sshd[1]: Invalid user foo from 1.2.3.4'

# a different parser, and the rule by path rather than by name
baphomet test_line --parser http_access -f ./my-rules/http/probe.yaml \
    '192.0.2.7 - - [12/Jul/2026:08:15:50 +0000] "GET /.env HTTP/1.1" 404 153'
```

`check_rules` with no rule names checks every rule available, resolved as
at run time... the `rules_dir` from the config first, then the shipped
rules. In a source checkout that shipped set is the installed copy, not the
tree, so `--rules-dir` checks one dir in isolation and `-f`/`--file` checks
a path outright. `-v`/`--verbose` shows where each rule came from.

`test_line` takes exactly one arg, the line, and one of `--rule` or
`-f`/`--file`. `--parser` picks the parser, `syslog` by default, and
`--rules-dir` looks in that one dir in place of the resolved set. The rule
loads with its embedded tests skipped, so a rule those are failing can still
be poked at.

See [rules](rules.md) for the rule format.

## Talking to the socket directly

The manager socket speaks newline delimited JSON, so with nothing but nc...

```shell
printf '%s\n' '{"command":"status"}' | nc -U /var/run/baphomet/socket
```

Or from Perl via
[`POE::Component::Server::JSONUnix::BlockingClient`](https://metacpan.org/pod/POE::Component::Server::JSONUnix::BlockingClient),
the same client the CLI drives the manager with... it handles the framing,
the timeouts, and the Neti gate challenge...

```perl
use POE::Component::Server::JSONUnix::BlockingClient;
my $client = POE::Component::Server::JSONUnix::BlockingClient->new(
    socket_path => '/var/run/baphomet/socket',
);
# the ownership challenge... answers ok whether or not the gate is up
$client->authenticate;
my $response = $client->call( command => 'status_all' );
die $response->{error} if $response->{status} ne 'ok';
my $status = $response->{result};
```

Note that with `enable_auth` on, a raw `nc` integration must complete
the auth challenge itself (see [neti-gate](neti-gate.md))... the blocking
client's `authenticate` is much less bother.
