# Service Files

```
rc/
├── systemd/   # unit file
├── freebsd/   # rc.d script
├── openrc/    # OpenRC script
└── openwrt/   # procd script
```

Runs `agent_dangernoodle daemon` as root, since most jobs
need it, and inventory needs it for DMI serials, DIMM
info, and USB descriptors. There is no sandboxing, as it would apply to
every job. `make install` does not install these.

After editing a file here, run `perl tools/build_rc_files` to rebuild
`Monitoring::Sneck::DangerNoodle::Agent::RcFiles`, which embeds them for
the agent. `t/rc_files.t` fails until it is.

`agent_dangernoodle deploy` installs, enables, and starts the right one,
with the paths put in. Below is doing it by hand.

Register the agent before starting it.

```
DANGERNOODLE_REGISTRATION_KEY=... agent_dangernoodle register \
    -e https://dn.example.org:5443 -s www -g web -i web-01
```

On stop, a running task is killed and reported as errored, then
uploaded on the next start if the upload did not finish.

## systemd

```
install -m 0644 systemd/agent_dangernoodle.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now agent_dangernoodle.service
journalctl -u agent_dangernoodle -f
```

The base dir is set via `DANGERNOODLE_AGENT_BASE_DIR` in the unit. If
`ExecStart=` does not match where `make install` put the script, such
as `/usr/bin`, edit it.

## FreeBSD

```
install -m 0555 freebsd/agent_dangernoodle /usr/local/etc/rc.d/
sysrc agent_dangernoodle_enable=YES
service agent_dangernoodle start
```

It refuses to start until `agent.json` exists in the base dir.

- `agent_dangernoodle_base_dir` :: The base dir. Default is
  `/var/db/dangernoodle_agent`.
- `agent_dangernoodle_path` :: PATH for jobs. Includes `/usr/local/bin`
  and `/usr/local/sbin` by default, so tools installed
  from ports are found.
- `agent_dangernoodle_output` :: Write output to this file instead of
  syslog.

daemon(8) restarts it if it exits.

## OpenRC

```
install -m 0755 openrc/agent_dangernoodle /etc/init.d/
rc-update add agent_dangernoodle default
rc-service agent_dangernoodle start
```

It refuses to start until `agent.json` exists in the base dir.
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

## OpenWrt

```
cp openwrt/agent_dangernoodle /etc/init.d/
chmod 0755 /etc/init.d/agent_dangernoodle
/etc/init.d/agent_dangernoodle enable
/etc/init.d/agent_dangernoodle start
logread -e agent_dangernoodle -f
```

It refuses to start until `agent.json` exists in `PERSIST_DIR`. procd
restarts it if it exits. On start, it makes the base dir and links each
of `PERSIST` into it from `PERSIST_DIR`, unless already there. Its
settings are at the top of the script.

- `BASE_DIR` :: The base dir. Default is `/var/db/dangernoodle_agent`,
  on tmpfs, as `/var` is a link into `/tmp` on OpenWrt.
- `PERSIST_DIR` :: Where what must survive a reboot is kept, and where
  to register. Default is `/etc/dangernoodle_agent`.
  `agent_dangernoodle deploy` adds it to `/etc/sysupgrade.conf`.
- `PERSIST` :: What is linked into the base dir from `PERSIST_DIR`.
  Default is `agent.json keyring.json`. `signed_jobs.json`,
  `cron_runs.json`, and `template_runs.json` may be added.
- `PROG` :: The agent. Default is `/usr/bin/agent_dangernoodle`.
- `JOB_PATH` :: PATH for jobs.
