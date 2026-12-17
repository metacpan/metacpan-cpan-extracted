# Monitoring::Sneck::DangerNoodle::Agent

The agent for
[Monitoring::Sneck::DangerNoodle](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle),
for Linux and FreeBSD.

It polls the server over HTTPS for tasks, runs them, uploads the
results, and reports the machine's inventory and sneck results. As it
only makes outbound requests, nothing needs to listen on the machine,
and with signing on, it only runs jobs signed by people it trusts.

See [docs/](docs/README.md) for the full documentation.

## Features

- Jobs :: Shell commands, scripts, Ansible playbooks, and several steps
  in one task, with timeouts, cancelation, and streamed output.
  [More](docs/tasks.md), [multi](docs/multi.md)
- Inventory :: Hardware, packages, vulnerabilities, services, listening
  sockets, users, sysctls, kernel modules, fstab, ZFS datasets, and more,
  sent only when something changed. [More](docs/inventory.md)
- Packages, services, and repos :: Managed with the OS's own tools, on
  the host or in FreeBSD jails, with dry runs.
  [Packages](docs/packages.md), [services](docs/services.md),
  [repos](docs/repos.md)
- From the CMDB :: Sets up services, packages, repos, files, users, the
  kernel, mounts, and ZFS datasets as the CMDB says, one at a time or
  all in order, and, without force, refuses what could lock the machine
  out.
  [Files](docs/files.md), [users](docs/users.md),
  [kernel](docs/kernel.md), [storage](docs/storage.md),
  [ensure](docs/multi.md#ensure-tasks)
- Confirm or roll back :: Puts back what a task changed if it cannot
  reach the server afterwards, for firewall and network changes.
  [More](docs/confirm.md)
- Sneck :: Sends sneck check and compliance results, and checks them
  after a task for canaries. [More](docs/sneck.md)
- Job type allowlist :: Only runs the job types it is told to.
  [More](docs/tasks.md#limiting-job-types)
- Signed jobs :: Only runs jobs, crons, and templates signed by enough of
  the SSH keys it trusts. [More](docs/signing.md)
- Outbox :: Results survive the server being down and the agent
  restarting. [More](docs/tasks.md#the-outbox)

## Install

See [docs/install.md](docs/install.md) for optional tools and
more.

### FreeBSD

```
pkg install p5-App-Cmd p5-JSON p5-JSON-XS p5-Mojolicious p5-IO-Socket-SSL p5-File-Slurp p5-Config-Tiny p5-XML-LibXML p5-Algorithm-Diff p5-App-cpanminus dmidecode
cpanm Monitoring::Sneck::DangerNoodle::Agent
```

### Debian

```
apt-get install libapp-cmd-perl libjson-perl libjson-xs-perl libmojolicious-perl libio-socket-ssl-perl libfile-slurp-perl libconfig-tiny-perl libxml-libxml-perl libalgorithm-diff-perl cpanminus dmidecode pci.ids
cpanm Monitoring::Sneck::DangerNoodle::Agent
```

### OpenWrt

OpenWrt 25.12 or later, inventory only so far, via the fatpacked agent.
See [docs/install.md](docs/install.md#openwrt) for the packages it needs
and where to put the base dir, and `rc/openwrt` for the procd script.

### From Source

Install [System::InvAndConf](https://github.com/VVelox/System-InvAndConf),
[System::Tasks](https://github.com/VVelox/System-Tasks), and
[Crypt::JSON::Sign](https://github.com/VVelox/Crypt-Json-Sign) first, the same
way, then:

```
perl Makefile.PL
make
make test
make install
```

## Quick Setup

The slug and group must already exist on the server, along with a
registration key for them.

```
# register, which writes /var/db/dangernoodle_agent/agent.json
DANGERNOODLE_REGISTRATION_KEY=... agent_dangernoodle register \
    -e https://dn.example.org:5443 -s www -g web -i web-01

# check it can reach the endpoint
agent_dangernoodle status -p

# install, enable, and start the service
agent_dangernoodle deploy
```

Then consider limiting [job types](docs/tasks.md#limiting-job-types)
and turning on [signing](docs/signing.md). Every setting is in
[docs/configuration.md](docs/configuration.md).

## License

AGPL 3.0
