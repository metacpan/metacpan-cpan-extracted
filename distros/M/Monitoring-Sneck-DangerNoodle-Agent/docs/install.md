# Install

Runs on Linux and FreeBSD. Needs Perl, and for signed jobs,
`ssh-keygen` from OpenSSH 8.2+. On OpenWrt only inventory works so
far, see [OpenWrt](#openwrt).

## Packages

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

### Fatpacked

A single file agent, with everything but Perl and a few XS modules
packed in. Build it on a machine with the agent installed, as above, and
[App::FatPacker](https://metacpan.org/pod/App::FatPacker).

```
agent_dangernoodle fatpack
```

Or from a checkout, each `-I` only needed if System::InvAndConf,
System::Tasks, or Crypt::JSON::Sign is not installed.

```
perl Makefile.PL
make fatpack FATPACK_ARGS='-I ../System-InvAndConf/lib -I ../System-Tasks/lib -I ../Crypt-Json-Sign/lib'
```

Either writes `agent_dangernoodle.fat`, checks it loads and runs with
only core modules and those below, and says what the host needs. Hosts
need Perl 5.22 or newer, IO::Socket::SSL, and on FreeBSD for SAN
inventory, XML::LibXML. JSON::XS is used if installed. See
[fatpack](commands.md#fatpack).

FreeBSD...

```
pkg install perl5 p5-IO-Socket-SSL p5-XML-LibXML dmidecode
install -m 0555 agent_dangernoodle.fat /usr/local/bin/agent_dangernoodle
```

Debian...

```
apt-get install perl libio-socket-ssl-perl dmidecode pci.ids
install -m 0555 agent_dangernoodle.fat /usr/local/bin/agent_dangernoodle
```

Once installed this way, the server can build new ones and push them
out with `agent_update` jobs, see [Updating Itself](tasks.md#updating-itself).

### OpenWrt

OpenWrt 25.12 or later, which use apk, via the fatpacked agent, as most
of the CPAN modules it needs are not packaged there. OpenWrt splits
Perl's core modules into `perlbase-*` packages, and these are the ones
it needs. The rest install the full versions of tools busybox only has
cut down ones of, as inventory reads their JSON.

```
apk update
apk add perl perl-io-socket-ssl perl-net-ssleay ca-bundle \
    perlbase-b perlbase-compress perlbase-config perlbase-cwd perlbase-data \
    perlbase-digest perlbase-encode perlbase-english perlbase-errno \
    perlbase-experimental perlbase-fcntl perlbase-file perlbase-findbin \
    perlbase-getopt perlbase-if perlbase-io perlbase-ipc perlbase-json-pp \
    perlbase-list perlbase-math perlbase-mime perlbase-mro perlbase-pod \
    perlbase-posix perlbase-scalar perlbase-socket perlbase-storable \
    perlbase-symbol perlbase-sys perlbase-text perlbase-time perlbase-unicode \
    ip-full ip-bridge ss lsblk lscpu pciutils usbutils ethtool iw
cp agent_dangernoodle.fat /usr/bin/agent_dangernoodle
chmod 0755 /usr/bin/agent_dangernoodle
```

That is about 50 MB, so it needs a device with room for it, such as
x86, a ARM board, or a router using extroot. Add `dmidecode` on x86.
Routers have no SMBIOS, so the board is read from the device tree.

The base dir is the usual `/var/db/dangernoodle_agent`, which is on
tmpfs, as `/var` is a link into `/tmp`. That keeps what is written
often off flash. What must survive a reboot is kept in
`/etc/dangernoodle_agent`, and the init script links it into the base
dir on start: `agent.json` and `keyring.json`, plus `signed_jobs.json`,
`cron_runs.json`, and `template_runs.json` if asked for. Register there.

```
DANGERNOODLE_REGISTRATION_KEY=... agent_dangernoodle -b /etc/dangernoodle_agent register \
    -e https://dn.example.org:5443 -s edge -g routers -i gw-01 \
    -t inventory,sneck_fetch,api_key_update
agent_dangernoodle deploy
```

`deploy` installs and starts the init script, and lists
`/etc/dangernoodle_agent`, the agent, and the init script in
`/etc/sysupgrade.conf`, so a firmware upgrade keeps them. The packages
above are not kept, so the new image needs them too, such as by
building it with owut or the Attended Sysupgrade server.

The record of signed jobs run, and when each signed cron and template
last ran, is lost on reboot unless kept. That lets a compromised server
replay a signed job, or run a cron or template before its
`min_interval`, after one. `--keep-signed-jobs`, `--keep-cron-runs`, and
`--keep-template-runs` on `deploy` keep them, which only writes to
flash when a signed job runs.

Nothing can be changed on OpenWrt yet, so limiting the job types as
above is suggested. Jobs that change the system fail, as does `reboot`,
as OpenWrt has no `shutdown`.

OpenWrt keeps the package indexes in `/tmp`, so pending updates are not
reported after a reboot until `apk update` is run.

## Optional Tools

None of these are needed, but each adds a feature.

- dmidecode :: DIMMs, and on FreeBSD, CPU details. Without it, DIMMs
  are not reported.
- efibootmgr :: Which boot loader the current EFI boot entry is, and the
  boot order, on Linux UEFI hosts. Without it, the loader is found by its
  files.
- ethtool :: NIC firmware and driver versions on Linux. Without it, only
  NICs whose drivers answer devlink, such as mlx5 and ice, have them.
- ipmitool :: The BMC's firmware, network settings, and users. Without
  it, a host with a BMC reports it as skipped.
- iw :: Wi-Fi radios, interfaces, clients, and the networks seen, on
  Linux. Without it, a host with radios reports them as skipped.
- hostapd_cli, wpa_cli :: How Wi-Fi access points and stations are
  secured, on Linux other than OpenWrt, which has it from ubus.
- nvidia-smi :: NVIDIA GPU video BIOS and driver versions on FreeBSD,
  and on Linux when `/proc/driver/nvidia` lacks them.
- lsblk :: Full disk model and serial strings on Linux.
- lscpu :: CPU vendor and model names on ARM Linux.
- pci.ids :: Names for PCI devices on Linux.
- debsecan :: Vulnerabilities on Debian and Ubuntu.
- arch-audit, pacman-contrib :: Vulnerabilities and pending updates on
  Arch.
- gentoolkit :: Vulnerabilities on Gentoo, via `glsa-check`.
- needs-restarting, from dnf-utils or yum-utils :: If a reboot is needed
  on RHEL and derivatives.
- [Trivy](https://trivy.dev/) :: Vulnerabilities of language packages,
  and of OS packages where there is no native way. See
  [Packages and Vulnerabilities](inventory/packages.md#trivy).
- ansible :: For `ansible` jobs.
- [Monitoring::Sneck](https://github.com/VVelox/Monitoring-Sneck) :: For
  sneck results. See [Sneck](sneck.md).

## Registering

The slug and group must already exist on the server, along with a
registration key allowing them. Registering writes `agent.json` to the
base dir.

```
DANGERNOODLE_REGISTRATION_KEY=... agent_dangernoodle register \
    -e https://dn.example.org:5443 -s www -g web -i web-01
```

Giving the registration key via the env var instead of `-k` keeps it out
of the process list. If no API key is given, one is generated, which is
the usual way. See [Commands](commands.md#register) for every option,
such as `--ca-file` for a private CA and `-t` for limiting job types.

The endpoint must be HTTPS, as the API key is sent with every request.
An http endpoint needs `--i-know-http-is-insecure`.
Skipping TLS cert verification, such as for a self-signed cert, needs
`--i-know-unverified-tls-is-insecure`. `--ca-file` is the better choice
when the endpoint's CA is available.

## Service Files

systemd units, FreeBSD rc.d scripts, OpenRC scripts, and OpenWrt procd
scripts are in `rc/`. `make install` does not install them. Each runs
`agent_dangernoodle daemon` as root, since most jobs need it, and
inventory needs it for DMI serials, DIMM info, and USB descriptors.
There is no sandboxing, as it would apply to every job.

`agent_dangernoodle deploy` installs the right one, with the agent's path
and base dir in it, then enables and starts it. Use `-n` to see what it
would do first. See [Commands](commands.md#deploy). The steps for each
below are for doing it by hand.

Register before starting it. On stop, a running task is killed and
reported as errored, and uploaded on the next start if the upload did
not finish.

### systemd

```
install -m 0644 rc/systemd/agent_dangernoodle.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now agent_dangernoodle.service
journalctl -u agent_dangernoodle -f
```

The base dir is set via `DANGERNOODLE_AGENT_BASE_DIR` in the unit. If
`ExecStart=` does not match where `make install` put the script, such as
`/usr/bin`, edit it.

### FreeBSD

```
install -m 0555 rc/freebsd/agent_dangernoodle /usr/local/etc/rc.d/
sysrc agent_dangernoodle_enable=YES
service agent_dangernoodle start
```

It refuses to start until `agent.json` exists in the base dir, and
daemon(8) restarts it if it exits.

- `agent_dangernoodle_base_dir` :: The base dir. Default is
  `/var/db/dangernoodle_agent`.
- `agent_dangernoodle_path` :: PATH for jobs. Includes `/usr/local/bin`
  and `/usr/local/sbin` by default, so tools installed from ports
  are found.
- `agent_dangernoodle_output` :: Write output to this file instead of
  syslog.

### OpenRC

```
install -m 0755 rc/openrc/agent_dangernoodle /etc/init.d/
rc-update add agent_dangernoodle default
rc-service agent_dangernoodle start
```

It refuses to start until `agent.json` exists in the base dir, and
supervise-daemon restarts it if it exits. Settings go in
`/etc/conf.d/agent_dangernoodle`.

- `agent_dangernoodle_base_dir` :: The base dir. Default is
  `/var/db/dangernoodle_agent`.
- `agent_dangernoodle_bin` :: The agent. Default is
  `/usr/local/bin/agent_dangernoodle`.
- `agent_dangernoodle_path` :: PATH for jobs. Includes `/usr/local/bin`
  and `/usr/local/sbin` by default.
- `agent_dangernoodle_output` :: Where its output goes. Default is
  `/var/log/agent_dangernoodle.log`.

### OpenWrt

```
cp rc/openwrt/agent_dangernoodle /etc/init.d/
chmod 0755 /etc/init.d/agent_dangernoodle
/etc/init.d/agent_dangernoodle enable
/etc/init.d/agent_dangernoodle start
logread -e agent_dangernoodle -f
```

It refuses to start until `agent.json` exists in `PERSIST_DIR`, and
procd restarts it if it exits. On start, it makes the base dir and links
each of `PERSIST` into it from `PERSIST_DIR`, unless already there. Its
output goes to the system log. The settings are at the top of the
script.

- `BASE_DIR` :: The base dir. Default is `/var/db/dangernoodle_agent`,
  on tmpfs.
- `PERSIST_DIR` :: Where what must survive a reboot is kept. Default is
  `/etc/dangernoodle_agent`.
- `PERSIST` :: What is linked into the base dir from `PERSIST_DIR`.
  Default is `agent.json keyring.json`. `signed_jobs.json`,
  `cron_runs.json`, and `template_runs.json` may be added.
- `PROG` :: The agent. Default is `/usr/bin/agent_dangernoodle`.
- `JOB_PATH` :: PATH for jobs.

## Checking It Works

```
agent_dangernoodle status -p
```

This shows the state, minus API keys, and any pending results, then
polls the endpoint. On the server, the instance shows up in
`dangernoodle instance list` once it has polled.

## Upgrading

Stop the agent, upgrade it the same way it was installed, and start it
again. Results waiting in the outbox are uploaded once it is back. The
agent sends its version with each poll, so the server can show which
agents are behind.

## Re-registering

`register -r` replaces the existing state file, and the instance on the
server if the registration key allows replacing. Use it to move a
machine to a fresh API key by hand, or after losing `agent.json`.
