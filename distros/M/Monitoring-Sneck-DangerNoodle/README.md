# Monitoring::Sneck::DangerNoodle

A central job runner, inventory, and collector of sneck and compliance
results for a fleet of Linux and FreeBSD machines.

Agents poll the server over HTTPS for work, so nothing listens on them,
and with signing on, they only run jobs signed by people they trust.
Machines can be set up from a CMDB, and the server shows where they
drifted from it. Everything lives in PostgreSQL with a history of every
change, and access is decided by an ACL keyed on Unix users and groups.

The agent is the separate
[Monitoring::Sneck::DangerNoodle::Agent](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent)
dist. See [docs/](docs/README.md) for the full documentation.

## Features

- Jobs :: Work run on a set of instances, split into one task per
  instance, which agents pick up on their next poll. [More](docs/jobs.md)
  - Job types :: Shell commands, scripts, Ansible playbooks, package,
    service, and repo actions, reboots, inventory and sneck fetches, and
    the CMDB driven types below.
  - Targeting :: By slug, group, instance, OS, OS release, kernel, and
    CMDB vars, with globs or regexes, plus only those needing a reboot.
  - Multi jobs :: Several steps in one task, each its own job type, with
    conditions and a choice of stopping, continuing, or ignoring a
    failure. [More](docs/jobs/multi.md)
  - Chains :: Jobs followed by more jobs per instance, such as upgrade,
    reboot, then verify, and rerunnable as a whole.
    [More](docs/jobs/chains.md)
  - Dry runs, reruns, and canceling :: Most types can be simulated
    first, a job's failed tasks or all of them rerun, and a job
    canceled.
  - Output :: Kept per task, and streamed live if wanted.
    [More](docs/jobs/output.md)
- Rollouts :: A change released in stages, so a bad one stops at a few
  machines. [More](docs/rollouts.md)
  - Canaries and batches :: Counts or percentages, each stage waiting on
    the one before.
  - Sneckaries :: Canaries also have to pass chosen sneck checks and
    compliance tests after the change.
  - Soaks :: Canaries have to hold their change, with sneck passing, for
    a set time before the next stage goes.
  - Halting :: Too many failures in a stage halt the job until it is
    released by hand.
  - Failure correlation :: What sets the failed targets' inventory apart
    from the ones that succeeded.
- Crons and templates :: Scheduled jobs, resolving their targets each
  time they fire, and saved job defaults to start from. Both can be kept
  in git under the files dir. [Crons](docs/crons.md),
  [templates](docs/templates.md)
- Inventory :: Agents report what each machine is and has, every few
  hours or when asked, with a history of each change.
  [More](docs/inventory.md), [types](docs/inventory-types.md)
  - Hardware :: CPUs, their microcode and mitigations, memory, PCI and
    USB devices, disks, partitions, and whether they are encrypted,
    storage controllers, pools, NICs, bonds, bridges, and VLANs and
    their addresses, the BMC, and the firmware of NICs, GPUs, storage
    controllers, disks, the BIOS, and the BMC.
  - Software :: Packages and where they came from, services and their
    vars, listening sockets, users and groups, repos and holds, sysctls,
    kernel modules, and the SELinux or AppArmor mode.
  - System :: The OS, release, kernel, virtualization, jails and
    containers, VMs, fstab, ZFS datasets, timezone and NTP, how it boots
    and its boot loader settings, NFS exports and Samba shares, and
    whether it needs a reboot.
  - Inside jails and containers :: Packages, services, users, and the
    like, kept apart from the host's.
  - Searching :: `inventory find` looks for a serial, MAC, IP, WWN,
    firmware version, share path, and the like across every type.
    `inventory list --where` filters a type on any of its fields, with
    `=`, `!=`, `!!=`, `>`, `>=`, `<`, and `<=`, and globs or regexes,
    such as listening ports below 1024 not held by sshd.
  - Targeting by it :: `--iwhere TYPE=FILTER` on jobs, crons, templates,
    and every command taking the instance filter, such as
    `--iwhere 'block_devices=size>=1000000000000'`, or `!` for none.
  - Clones :: `inventory clones` lists machine IDs, system UUIDs, SSH host
    keys, MACs, and IPs that unrelated instances share, what cloned VMs
    look like.
- Vulnerabilities :: Installed packages and known vulnerabilities, from
  each OS's own tools, plus Trivy for language packages and where there
  is no other way. Instances that cannot be checked count as unchecked,
  never clean. [More](docs/vulnerabilities.md)
  - SLAs and fix times :: How long findings have been open, by severity.
  - Exceptions :: Findings marked as dealt with on a set of instances,
    with a reason and an end date.
  - Fixing them :: `vuln fix` builds an upgrade job for only the instances
    with matching findings, rollouts included, the most exposed
    first.
  - Exposure :: Whether something listening or running uses the
    vulnerable package, so the reachable ones come first.
  - SBOMs :: CycloneDX or SPDX, with known vulnerabilities, for tools
    such as Dependency-Track or Grype.
- Sneck and compliance :: Monitoring::Sneck check and compliance results
  and scores across the fleet, with central waivers.
  [More](docs/sneck-and-compliance.md)
- Packages, services, and repos :: Installed, removed, held, started,
  stopped, enabled, or added by hand, each action its own permission, on
  the host or in FreeBSD jails. [Packages](docs/jobs/packages.md),
  [services](docs/jobs/services.md), [repos](docs/jobs/repos.md)
- CMDB :: Per instance configs from
  [Shell::Var::Reader::CMDB](https://metacpan.org/pod/Shell::Var::Reader::CMDB),
  machines set up from them, and drift shown without running anything.
  [More](docs/cmdb.md)
  - Written as :: A dir per slug in git, a shell file per instance and
    a YAML CMDB of roles, slug wide defaults, and per host overrides.
    [Setting one up](docs/cmdb/getting-started.md)
  - Configs :: Files and env handed to jobs, pinned when signed.
  - Set up from it :: Each var has its own job type.
    - Services and packages :: Service vars and state, packages present,
      latest, or absent. [Services](docs/cmdb/services.md),
      [packages](docs/cmdb/packages.md)
    - Repos :: Package repos and their keys. [More](docs/cmdb/repos.md)
    - Users :: Local users, groups, SSH keys, and password hashes from
      secrets. [More](docs/cmdb/users.md)
    - Kernel :: Sysctls and kernel modules, now and at boot, blacklisting
      included. [More](docs/cmdb/kernel.md)
    - Storage :: Mounts, swap, and ZFS datasets and their properties.
      [Mounts](docs/cmdb/mounts.md), [ZFS](docs/cmdb/zfs.md)
    - Time :: The timezone, hardware clock, NTP daemon, and its servers.
      [More](docs/cmdb/time.md)
    - Boot :: Kernel params and settings for GRUB, systemd-boot, and
      FreeBSD's loader. [More](docs/cmdb/boot.md)
    - Shares :: NFS exports and Samba shares, checked and put back if
      the check fails. [More](docs/cmdb/shares.md)
    - BMC :: Users, the anonymous user, cipher suites, and LAN settings,
      in band via ipmitool, passwords from secrets.
      [More](docs/cmdb/bmc.md)
    - Network :: Interfaces, addresses, routes, link settings, and LLDP,
      always with confirm or roll back. [Network](docs/cmdb/network.md),
      [LLDP and cabling](docs/cmdb/lldp.md)
    - Logging :: Remote syslog, journald, and log rotation.
      [More](docs/cmdb/logging.md)
    - Locale :: The default locale and which locales there are.
      [More](docs/cmdb/locale.md)
    - Files :: Static files and templates written out per instance.
      [More](docs/files.md)
  - Ensure :: All of the above in one job, in a sensible order.
    [More](docs/cmdb/ensure.md)
  - Drift, coverage, and capture :: Where each host differs from its
    system, how much of it the CMDB speaks for, and a host's vars written
    from how it is. [More](docs/cmdb/drift.md)
  - Risky changes :: Removing things, changing boot critical params,
    BMC network settings, and the like need their own flag and
    permission.
- Confirm or roll back :: Firewall, sshd, and network changes that cut a
  host off from the server are rolled back on their own: the files
  backed up first are restored and services restarted.
  [More](docs/jobs.md#confirm-or-roll-back)
- Signed jobs :: Jobs, crons, templates, and chains signed with SSH keys,
  hardware keys included, and checked by the agents themselves against
  their own trusted keys, so a compromised server cannot run its own.
  [More](docs/signing.md)
  - Required signatures :: Two or more people signing off, set on each
    agent, with the server holding jobs until they are signed.
  - Keyrings :: Signing keys handed to agents in signed jobs, and
    revoked the same way. [More](docs/signing-keys.md)
- Secrets :: Passwords and keys used by name, as env or files, filled in
  only when an agent picks up the task, encrypted at rest and scoped by
  the ACL. [More](docs/secrets.md)
- ACL and audit :: [ACL](docs/acl.md),
  [audit](docs/audit-and-history.md)
  - ACL :: Default deny, keyed on Unix users and groups, each permission
    scoped to slugs, groups, or instances.
  - Audit log :: Who did or tried what, hash chained and sent to syslog.
  - History :: What every row looked like before and after each change.
  - Access log :: Every request to the endpoint.
  - Evidence :: Inventory, drift, vulnerabilities, compliance, waivers,
    trusted keys, and who ran what, as one JSON, Markdown, or text
    document, kept, hashed in the audit log, and optionally signed.
    [More](docs/evidence.md)
- LibreNMS :: Fleet counts, such as offline instances, failed tasks,
  overdue vulnerabilities, halted jobs, and failing crons, plus
  DangerNoodle's own health, to graph and alert on. DangerNoodle does no
  alerting itself. [More](docs/librenms.md)
- Export and import :: The setup as JSON, to keep in git, review, or
  bring back after losing the database. [More](docs/export-import.md)

## Pieces

- `dangernoodle daemon` :: The management daemon. Owns the database,
  migrates it on start, times out tasks, fires crons, prunes old data,
  and serves the CLI on a Unix socket.
- `mojo_dangernoodle` :: The HTTP(S) endpoint agents poll for tasks and
  upload results to.
- `dangernoodle` :: The CLI, which talks to the management daemon.

## Install

Needs Perl 5.20 or newer and PostgreSQL 12 or newer. See
[docs/install.md](docs/install.md) for the details.

### FreeBSD

```
pkg install p5-App-Cmd p5-CryptX p5-DBD-Pg p5-DBIx-Class p5-File-Slurp p5-JSON p5-JSON-XS \
    p5-Mojo-Pg p5-Mojolicious p5-POE p5-Text-ANSITable p5-DateTime p5-DateTime-Event-Cron \
    p5-DateTime-TimeZone p5-IO-Socket-SSL p5-Template-Toolkit p5-YAML-LibYAML p5-App-cpanminus postgresql17-server
cpanm DateTime::TimeZone::Tzfile POE::Component::Server::JSONUnix Crypt::JSON::Sign Monitoring::Sneck::DangerNoodle
```

### Debian

```
apt-get install libapp-cmd-perl libcryptx-perl libdbd-pg-perl libdbix-class-perl libfile-slurp-perl libjson-perl \
    libjson-xs-perl libmojo-pg-perl libmojolicious-perl libpoe-perl libdatetime-perl \
    libdatetime-event-cron-perl libdatetime-timezone-perl libdatetime-timezone-tzfile-perl libio-socket-ssl-perl libtemplate-perl libyaml-libyaml-perl \
    cpanminus postgresql
cpanm Text::ANSITable POE::Component::Server::JSONUnix Crypt::JSON::Sign Monitoring::Sneck::DangerNoodle
```

### From Source

```
perl Makefile.PL
make
make test
make install
```

## Quick Setup

```
# the service user
# Linux
useradd --system --home-dir /var/db/dangernoodle --shell /usr/sbin/nologin dangernoodle
# FreeBSD
pw useradd dangernoodle -d /var/db/dangernoodle -s /usr/sbin/nologin -c DangerNoodle

# its PostgreSQL role and database, pgsql instead of postgres with
# PostgreSQL older than 16 from FreeBSD ports
su postgres -c "createuser dangernoodle"
su postgres -c "createdb -O dangernoodle dangernoodle"

# the config, empty works, see docs/configuration.md
touch /usr/local/etc/dangernoodle.yaml
chown root:dangernoodle /usr/local/etc/dangernoodle.yaml
chmod 0640 /usr/local/etc/dangernoodle.yaml

# the endpoint's TLS cert, chain then key, see rc/README.md
mkdir -p /usr/local/etc/dangernoodle/tls
(umask 077; cat server.crt server.key > /usr/local/etc/dangernoodle/tls/server.pem)
chown root:dangernoodle /usr/local/etc/dangernoodle/tls/server.pem
chmod 0640 /usr/local/etc/dangernoodle/tls/server.pem

# start the management daemon, which migrates the database, then the
# endpoint, via the service files in rc/
# Linux
systemctl enable --now dangernoodle mojo_dangernoodle
# FreeBSD
sysrc dangernoodle_enable=YES mojo_dangernoodle_enable=YES
service dangernoodle start
service mojo_dangernoodle start

# as root, a slug, group, and registration key for agents
dangernoodle slug create www
dangernoodle group create web
dangernoodle regkey create -s www -g web --remaining 10

# on each agent, then start it via its service file
DANGERNOODLE_REGISTRATION_KEY=... agent_dangernoodle register \
    -e https://dn.example.org:5443 -s www -g web -i web-01

# run something
dangernoodle instance list
dangernoodle job create -t shell -g web -r uptime
dangernoodle job show 1
dangernoodle task list --job 1
dangernoodle task output 1
```

Then give users what they need via the [ACL](docs/acl.md), and set up
[shell completion](docs/install.md#shell-completion).

## License

AGPL 3.0
