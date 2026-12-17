package Monitoring::Sneck::DangerNoodle::CMDB;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Cwd     ();
use JSON;
use Socket     qw();
use File::Find ();
use File::Spec;
use File::Basename                         qw(basename);
use List::Util                             qw(first);
use File::Slurp                            qw(read_file);
use Digest::SHA                            qw(sha256);
use MIME::Base64                           qw(encode_base64 decode_base64);
use Monitoring::Sneck::DangerNoodle::Names qw(valid_name parse_full_name strip_error);
use Monitoring::Sneck::DangerNoodle::Units ();
use System::InvAndConf::Util               ();
# Jobs uses this module, so required rather than used. Neither touches the
# other until a sub is called, so either can be loaded first.
require Monitoring::Sneck::DangerNoodle::Jobs;

=head1 NAME

Monitoring::Sneck::DangerNoodle::CMDB - per instance config from a Shell::Var::Reader CMDB

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::CMDB;

    my $cmdb = Monitoring::Sneck::DangerNoodle::CMDB->new( schema => $schema, config => $dn->config, jobs => $jobs );

    my $report = $cmdb->sync( who => 'nss:jdoe' );

=head1 DESCRIPTION

Reads the configs a L<Shell::Var::Reader::CMDB> CMDB generates, so jobs
can hand each instance its own. The CMDB itself is not updated. Run
C<cmdb_shell_var_reader> or L<Shell::Var::Reader::CMDB> first.

Syncing reads every JSON config under C<cmdb_dir> matching the
C<cmdb_path> config setting, along with the YAML, TOML, and shell
configs of the same system if there, and stores them all, with the JSON
parsed as the system's vars. Systems no longer there are removed.

C<cmdb_path>, default C<$slug/$conf_type/$instance.$conf_ext>, is
where under C<cmdb_dir> the generated configs are, not the sources they
are generated from, with these placeholders, as C<$name> or C<${name}>:

- slug :: The slug.

- group :: The primary group.

- instance :: The instance's name.

- system :: A system name, for a path not named after instances.

- conf_type :: The dir of each format, C<json_confs>, C<yaml_confs>,
C<toml_confs>, or C<shell_confs>.

- conf_ext :: The extension of each format, C<json>, C<yaml>, C<toml>,
or C<sh>.

So for the slug C<foo> and the instance C<web0>, the JSON config is
C<foo/json_confs/web0.json>. C<$conf_type/$system.$conf_ext> reads a
single CMDB in C<cmdb_dir> itself.

The placeholders only find a system's configs. Each system is named by
its full name, C<$slug:$group:$instance>, from its vars, see
L</system_full_name>:

- cmdb_full_name_var :: The var holding the full name, which wins if
set. Default :: DN_FULL_NAME

- cmdb_slug_var, cmdb_group_var, cmdb_instance_var :: The vars the full
name is otherwise joined from. Default :: SLUG, GROUP, INSTANCE

A system is bound to the instance with its full name. One no instance
has is kept unmatched, with why in C<match_note>, as a job may use one
as the default.

=head1 JOBS

Jobs take the job fields below. See L<Monitoring::Sneck::DangerNoodle::Jobs>.

- cmdb_files :: Hash ref of formats, json, yaml, toml, or shell, to the
file name that config gets in the job's temp dir. Only for ansible and
script jobs.

- cmdb_env :: If true, the top level vars that are not hashes or arrays
are set as environment variables, prefixed by C<cmdb_env_prefix>.
Variables the job sets itself win.

- cmdb_env_prefix :: The prefix for the C<cmdb_env> variables.
Default :: CMDB_

- allow_missing_cmdb :: If true, instances without a system still get
the task, without any CMDB configs.

- default_cmdb :: Full name of a system instances without one use
instead.
If it does not exist, those instances are left out, unless
C<allow_missing_cmdb> is true too, in which case they get the task
without any CMDB configs.

Without either, a job is refused if any instance it targets has no
system. The configs are filled in when the agent picks up the task, so a
instance whose system went away by then gets its task left pending.

=head1 CMDB PUSH

Each instance keeps its own copy of its CMDB config, so checks and
scripts on it have it, such as a Nagios check in shell sourcing
C<cmdb.sh>, and its agent's inventory can see what C<services> sets
through C<any_var>. cmdb_push jobs hand it out, made by L</sync> for the
instances whose config changed since it was last pushed, unless
C<cmdb_push> is false in the config. The agent keeps it in its
C<cmdb_dir>, see L<Monitoring::Sneck::DangerNoodle::Agent::CMDB>.

The config is filled in when the agent picks up the task, as for any
CMDB job, as the formats the generator made, C<cmdb.json>, C<cmdb.yaml>,
C<cmdb.toml>, and C<cmdb.sh>, with C<full_name> and C<revision>, the
SHA256 of the JSON, the system's C<revision>. A instance with no system any
more is handed C<remove>, so its copy goes. What was last pushed to each
instance is noted in its C<cmdb_pushed>.

Agents that pull their config say so on each poll, sending the
C<revision> they have, which is noted as the instance's C<cmdb_pushed>,
and C<cmdb_pull> set. The poll's reply says when the instance's system
has another revision, or none, and the agent fetches it from
C<POST /api/v1/cmdb>, the same as a cmdb_push task would hand out, see
L<Monitoring::Sneck::DangerNoodle::Web>. Sync makes no cmdb_push job for
these, so an agent's copy follows the system on its next poll after a
sync, and a copy that was lost or never stored is fetched again. A
paused instance is told nothing until unpaused. With C<cmdb_push> false
in the config, polls say nothing and the endpoint hands out nothing.
Agents that do not pull, older ones included, get cmdb_push jobs as
before.

The copy is the vars jobs get, as the generator made them. It is only
for reading, so cmdb_push jobs are never signed and need no confirm window.
Jobs that change something use the configs handed out with them.
C<job.create.cmdb_push> allows making them by hand.

=head1 SERVICES

C<service_config> jobs set each instance's services up as its system's
C<services> var says, a hash of:

- vars :: A hash of service names to hashes of their vars, such as
rc.conf vars on FreeBSD, to values, strings or numbers. A var set to
null is unset. A var not given is left alone.

- state :: A hash of service names to what they should be,
C<enabled>, C<enabled_started>, C<started>, C<stopped>, C<disabled>, or
C<disabled_stopped>. Null leaves it alone.

- resources :: A hash of service names to hashes of C<memory>, C<cpu>,
and C<tasks>, systemd's C<MemoryMax>, C<CPUQuota>, and C<TasksMax>, to
amounts, bytes or a size such as C<2g>, a percent of one CPU, and a
count, see L</parse_amount>. Null lifts a limit. Needs systemd.

- jails :: FreeBSD only. A hash of jail names to hashes with
C<resources>, rctl resources such as C<memoryuse>, C<maxproc>, or
C<pcpu> to amounts, each a deny rule, see C<%JAIL_RESOURCE_UNITS>. The
agent removes rules of a named jail the var does not have.

- any_var :: FreeBSD only. A hash of service names to true to let their
C<vars> set any rc.conf var, not only the service's own, such as C<foo>
for C<mongod>. Without it, a var that is not the service's own fails
the job, see L<System::InvAndConf::Services/Vars>. Null or false is the
same as not given. Being in the CMDB, anyone who can write it can set
this, as they can every other var. Vars outside a service's own are not
yet read back for drift or capture.

    { "services": {
        "vars":  { "nginx": { "nginx_flags": "-c /usr/local/etc/nginx/alt.conf", "nginx_profiles": null } },
        "state": { "nginx": "enabled_started", "telnetd": "disabled_stopped" },
        "resources": { "nginx": { "memory": "2g", "cpu": "50%" } },
        "jails": { "www": { "resources": { "memoryuse": "4g", "maxproc": 200 } } },
        "any_var": { "mongod": true } } }

These jobs always use the CMDB, the same as one with C<cmdb_files>, so
C<allow_missing_cmdb> and C<default_cmdb> work as above. The services
config is handed out as the file C<config.json>, with the job's flags, so it is pinned when
the job is signed, as other CMDB configs are. A system whose C<services>
is not valid, see L</validate_services>, is listed in the sync report
under C<invalid_services>, and its tasks stay pending, not handed out,
until a sync with it fixed.

=head1 PACKAGES

C<package_config> jobs set each instance's packages up as its system's
C<packages> var says, a hash of:

- state :: A hash of package names to the state each should be in,
below.

- versions :: Optional. C<python> and C<php> to the version, or a list
of them, their modules are installed for, see L</LANGUAGE MODULES>.

- mapping :: Optional. Names to hashes of OS or distro names to the
package there, see L</LANGUAGE MODULES>.

- manual :: Optional. What drift makes of modules cpan, pip, or pecl put
in, C<ignore>, the default, C<unexpected>, a drift row for each the
C<state> does not name, or C<all>, those it does name too, as
package_config would install a package over them.

- jails :: FreeBSD only. A hash of jail names to hashes with a C<state>
of their own, and optionally C<versions>, C<mapping>, and C<manual>, done
inside each running jail via C<pkg -j>. A jail's mapping is on top of
the host's, its versions and manual its own.

A package's state is one of:

- present :: Installed if not. Upgrades and holds are left alone.

- latest :: Installed if not, and upgraded if an update is out.

- held :: Installed if not, then held, so upgrades leave it alone.

- absent :: Removed if installed, if the job allows removing.

    { "packages": {
        "state": { "sudo": "present", "curl": "latest", "telnetd": "absent" },
        "jails": {
          "www": { "state": { "nginx": "latest", "php83": "present" } },
          "db":  { "state": { "postgresql17-server": "held" } } } } }

Packages not given are left alone. Names are as the package manager
knows them, a name in the C<mapping>, or a language module, see
L</LANGUAGE MODULES>, so one CMDB can work across OSes. Versions are
not taken, as each package manager writes them its own way, so pin one
with C<held>.

These jobs always use the CMDB, as service_config ones do. The config
is handed out as the file C<config.json>, with the job's flags, so it is pinned when the job
is signed. A system whose C<packages> is not valid, see
L</validate_packages>, is listed in the sync report under
C<invalid_packages>, and its tasks stay pending, not handed out, until
a sync with it fixed.

=head1 LANGUAGE MODULES

A package name may be a perl, python, or php module, as
C<LANGUAGE:MODULE>, optionally with C<@VERSION> for python and php, such
as C<perl:JSON::XS>, C<python:requests@3.12>, or C<php:intl>. Agents turn
each into their own package, C<p5-JSON-XS> on FreeBSD,
C<libjson-xs-perl> on Debian, and so on, via
L<System::InvAndConf::Packages::Names>, so the server never needs to know
how each OS names them. C<config.json> is handed out as the CMDB has
it.

The version of python and php is the name's, then C<versions>, then
what C<python3> or C<php> points to on the instance, or in the jail.
With a list of versions, the module is installed for each. Some OSes
only package one version, such as python on Debian, so asking for
another fails the task. A core perl module is left alone, as perl has
it, except on RHEL and its kin, which package core modules apart.

Any name may be in C<mapping>, a hash of names to hashes of os-release
C<ID>s, optionally with the major version, such as C<rocky/9>, and
C<freebsd>, to the package there, C<~> meaning it is not packaged there
and is left out. The most specific is used, then each of the distro's
C<ID_LIKE>, so C<debian> covers Ubuntu. A mapping wins over the language
rules, for modules that do not fit them.

    { "packages": {
        "state": { "python:requests": "latest", "perl:JSON::XS": "present", "apache": "latest" },
        "versions": { "python": [ "3.11", "3.12" ] },
        "mapping": { "apache": { "freebsd": "apache24", "debian": "apache2", "rhel": "httpd" } },
        "manual": "unexpected" } }

Drift goes by what the agent reports, the packages of language modules,
the modules no package installed, and the interpreters, so a module
counts as there whether a package, cpan, pip, or pecl put it in, or it
is core. See L<Monitoring::Sneck::DangerNoodle::Inventory/LANGUAGE MODULES>.

=head1 USERS

C<user_config> jobs set each instance's local users and groups up as its
system's C<users> var says, a hash of:

- groups :: Group names to group hashes.

- users :: User names to user hashes.

- jails :: FreeBSD only. Jail names to hashes of their own C<groups>
and C<users>, done inside each running jail.

Each group hash has:

- state :: C<present> or C<absent>. Default :: present

- gid :: The GID.

Each user hash has:

- state :: C<present>, C<locked>, or C<absent>. Default :: present

- uid :: The UID.

- group :: The primary group's name.

- groups :: Array of supplementary group names.

- groups_exclusive :: If true, the user is also taken out of groups not
listed, else only added to those listed.

- home :: The home dir. An existing user's is only changed in the
passwd file, unless C<move_home> is set.

- move_home :: If true, what is in an existing user's home is moved when
its home changes, if the job has C<allow_move_home>. Without that, the
home is skipped with a note, its passwd entry left as it is too, and
the task does not fail.

- create_home :: For a new user. Default :: true

- shell, comment :: The login shell and comment.

- expire :: C<YYYY-MM-DD> the account expires on, or C<never>.

- login_class :: FreeBSD only.

- password_hash :: A crypt hash, such as C<$6$...> or C<$y$...>, or
C<*> for no password. Plain passwords are not taken.

- password_hash_secret :: The name of a secret holding the crypt hash,
handed out when the task is picked up, so the hash is not in the CMDB.
Only one of C<password_hash> and C<password_hash_secret> may be given.
The secret's scope must cover the instance, and creating the job needs
secret.use for it.

- password_update :: C<always>, the default, or C<on_create>, so a
password the user changed is left alone.

- ssh_keys :: Array of C<authorized_keys> lines.

- ssh_keys_exclusive :: If true, keys not listed are removed.

    { "users": {
        "groups": { "ops": { "gid": 2000 } },
        "users": {
          "jdoe": { "uid": 2001, "groups": [ "ops", "wheel" ], "shell": "/bin/sh",
                    "password_hash_secret": "jdoe_password",
                    "ssh_keys": [ "ssh-ed25519 AAAAC3... jdoe@laptop" ] },
          "olduser": { "state": "absent" } },
        "jails": { "www": { "users": { "deploy": { "uid": 3001 } } } } } }

Users and groups not given are left alone, as are keys left out of an
entry. Agents refuse removing or locking root, toor, their own user, and
system accounts, changing a UID or GID, creating names NSS already has,
and removing every key of a user, unless the job has C<force>.

These jobs always use the CMDB, as service_config ones do. The config
is handed out as the file C<config.json>, with the job's flags, and the hashes its
C<password_hash_secret> names as C<user_passwords.json>, both pinned
when the job is signed. The hashes are only ever in the pickup
response, so the review before signing cannot check them, the same as
for other secrets. A system whose C<users> is not valid, see
L</validate_users>, is listed in the sync report under
C<invalid_users>, and its tasks stay pending, not handed out, until
a sync with it fixed.

=head1 KERNEL

C<kernel_config> jobs set each instance's sysctls and kernel modules up
as its system's C<kernel> var says, a hash of:

- sysctl :: A hash of C<set>, names to values, applied now and kept for
the next boot, and C<absent>, names dropped from the boot config, their
current values left alone.

- modules :: Module names to C<present> (loaded now and at boot),
C<absent> (no longer loaded at boot, and unloaded if the job has
C<allow_remove>), or on Linux C<blacklisted> (absent and blacklisted
too).

    { "kernel": {
        "sysctl":  { "set": { "kern.ipc.somaxconn": "4096" }, "absent": [ "vm.swappiness" ] },
        "modules": { "if_wg": "present", "usb_storage": "blacklisted" } } }

Only the host is set up, as most sysctls are the same for its jails, and
modules are the host's. Sysctls and modules not given are left alone,
and a var without C<sysctl> or C<modules> leaves their files alone.
Agents refuse changing sysctls that go one way or can cut a host off,
such as C<kern.securelevel> or IP forwarding, and unloading or
blacklisting modules in use, unless the job has C<force>.

These jobs always use the CMDB, as service_config ones do. The config
is handed out as the file C<config.json>, with the job's flags, so it is pinned when the job
is signed. A system whose C<kernel> is not valid, see
L</validate_kernel>, is listed in the sync report under
C<invalid_kernel>, and its tasks stay pending, not handed out, until
a sync with it fixed.

=head1 CABLING

A system's C<cabling> var says what each interface should be plugged
into, for C<cmdb drift> only, as nothing sets it up. It is a hash of
interface names to hashes of any of C<switch>, the neighbor's system
name, with or without its domain, or chassis ID, C<port>, its port ID
or description, and C<pvid>, the VLAN the switch port gives untagged
frames, checked against the C<network_neighbors> the inventory has, see
L</cabling_drift>. See L</validate_cabling> for what is checked.

    { "cabling": {
        "eth0": { "switch": "core-sw1", "port": "Ethernet12", "pvid": 20 },
        "eth1": { "switch": "core-sw2", "port": "Ethernet12" } } }

The tagged VLANs of the C<network> var are checked against the
neighbors too, with no cabling var needed, see L</vlan_drift>.

=head1 CONDITIONAL CONFIGS

Vars that only some instances of a group should get, such as C<zfs>
for those with a ZFS pool, are worked out where the CMDB is generated,
its munger asking DangerNoodle for each instance's inventory, such as
via C<dangernoodle inventory show>, and leaving out what does not
apply. Every job, drift, ensure, and each instance's own copy, see
L</CMDB PUSH>, then get the same vars. Which instances a job runs on
is its targeting's, C<--iwhere> on the inventory and C<--var> on the
CMDB vars.

A C<DN_WHEN> var once did this here. It no longer does anything, and
L</sync> lists the systems still having one in C<ignored_when>.

=head1 NETWORK

C<network_config> jobs set each instance's interfaces, addresses, and
routes up as its system's C<network> var says, through rc.conf on
FreeBSD and netplan, NetworkManager, or ifupdown on Linux, see
L<System::InvAndConf::Network::Config>. The var
is a hash of C<interfaces>, names to hashes of C<kind>, C<physical>,
C<bond>, C<vlan>, or C<bridge>, C<state>, C<addresses>, C<dhcp>,
C<gateway>, C<gateway6>, C<mtu>, C<members>, C<mode>, C<parent>,
C<vlan_id>, C<stp>, C<description>, C<arp>, and C<link>, the ethtool
settings, C<speed>, C<duplex>, C<autoneg>, C<wol>, C<offloads>,
C<rings>, C<channels>, C<coalesce>, C<pause>, and C<priv_flags>, the
driver's private flags, C<routes>, an array of C<destination>,
C<gateway>, C<interface>, and C<metric>, and C<lldp>, a hash of
C<enabled>, C<interfaces>, patterns of those to run on,
C<system_name>, C<cdp>, C<vlans>, the VLANs advertised, and
C<firmware_agent>, false to turn off the LLDP agent in the firmware of
Intel i40e and ice NICs, set up through lldpd, or systemd-networkd or
NetworkManager without it. That agent takes the LLDP frames before the
host sees them, but also does DCBX, so turning it off breaks DCB.
Interfaces not named are left alone. See L</validate_network> for what
is checked and L<System::InvAndConf::Network::Config/Config> for each key.

    { "network": {
        "interfaces": {
          "bond0":     { "kind": "bond", "members": [ "eth0", "eth1" ], "mode": "802.3ad", "mtu": 9000,
                         "addresses": [ "192.0.2.10/24" ], "gateway": "192.0.2.1" },
          "eth0":      { "description": "uplink to core", "arp": false,
                         "link": { "speed": 1000, "duplex": "full", "offloads": { "tso": "off" } } },
          "bond0.100": { "kind": "vlan", "parent": "bond0", "vlan_id": 100, "addresses": [ "198.51.100.10/24" ] } },
        "routes": [ { "destination": "203.0.113.0/24", "gateway": "192.0.2.254" } ],
        "lldp": { "interfaces": [ "eth*", "bond*", "!docker*" ], "cdp": true } } }

The config is handed out as C<config.json>, pinned when signed. A
network_config job must have a confirm window, see
L<Monitoring::Sneck::DangerNoodle::Jobs/CONFIRM>, as a bad change cuts
the host off, and the agent puts the files it changed back and
reapplies them if it can not reach the endpoint after.

=head1 TIME

C<time_config> jobs set up how each instance keeps time, as its system's
C<time> var says, a hash of:

- timezone :: The timezone, such as C<America/Chicago>.

- rtc_local :: True if the hardware clock keeps local time, false for
UTC.

- daemon :: C<chrony>, C<ntpd>, C<ntpsec>, C<openntpd>, or C<timesyncd>.
Changing which runs needs the job's C<allow_daemon_change>.

- servers, pools :: Names or addresses. Given either, the daemon's
sources are made exactly these.

    { "time": {
        "timezone": "America/Chicago",
        "daemon":   "chrony",
        "servers":  [ "ntp1.example.com" ],
        "pools":    [ "pool.ntp.org" ] } }

Anything left out is left alone. Only the host is set up.

A system whose C<time> var sets C<daemon> may not also have its
C<services> var set the state of a time daemon's service, such as
C<chronyd>, as the two jobs would undo each other. Such a system is
listed in the sync report under C<invalid_time>, jobs setting its time
up are refused when made, a dry run too, each saying which service,
and its tasks stay pending, not handed out.

These jobs always use the CMDB, as service_config ones do. The config
is handed out as the file C<config.json>, with the job's flags, so it is pinned when the job is
signed. A system whose C<time> is not valid, see L</validate_time>, is
listed under C<invalid_time> too.

=head1 LOCALE

C<locale_config> jobs set up the default locale and which locales there
are, as each instance's system's C<locale> var says, a hash of:

- default :: C<LANG>, the C<LC_*> categories but C<LC_ALL>, and
C<LANGUAGE>, to their values. Exact, so those not given are removed.

- available :: Locales to add, such as C<en_GB.UTF-8>.

- remove :: Locales to remove. Not C<C>, C<POSIX>, C<C.UTF-8>, or one
C<default> uses.

- available_exact :: True to remove every locale not in C<available>,
but those and the ones the default uses. Not with C<remove>.

- exclude_jails :: Jail names left alone, or C<*> for all.

    { "locale": {
        "default":   { "LANG": "en_US.UTF-8", "LC_TIME": "en_GB.UTF-8" },
        "available": [ "en_US.UTF-8", "en_GB.UTF-8" ],
        "exclude_jails": [ "build" ] } }

Anything left out is left alone. On FreeBSD, running jails are set up
the same way. Locales are added and removed via C</etc/locale.gen> and
C<locale-gen> where the distro has them. Elsewhere adding one is
refused, as on RHEL and kin it is a C<glibc-langpack> package for the
packages var, as is removing one where locale.gen does not decide. See
L<System::InvAndConf::Locale::Config>.

These jobs always use the CMDB, as service_config ones do. The config
is handed out as the file C<config.json>, with the job's flags, so it is pinned when the job
is signed. A system whose C<locale> is not valid, see
L</validate_locale>, is listed in the sync report under
C<invalid_locale>, and its tasks stay pending, not handed out, until
a sync with it fixed.

=head1 BOOT

C<boot_config> jobs set each instance's boot loader up as its system's
C<boot> var says, a hash of:

- kernel_params :: Linux only, a hash of C<set>, names to values,
C<flags>, params without a value, and C<absent>, names taken out.

- grub :: Linux only, GRUB settings to values, such as C<GRUB_TIMEOUT>.
The kernel command line is set via C<kernel_params>.

- systemd_boot :: Linux only, systemd-boot C<loader.conf> keys to
values, such as C<timeout>. Kernel params go in each entry's C<options>
and C</etc/kernel/cmdline>. Unified kernel images are refused for now.

- loader :: FreeBSD only, a hash of C<set>, C</boot/loader.conf> names
to values, and C<absent>, names taken out. C<*_load> names are kernel
modules, set via the C<kernel> var.

    { "boot": {
        "kernel_params": { "set": { "mitigations": "off" }, "flags": [ "quiet" ], "absent": [ "splash" ] },
        "grub": { "GRUB_TIMEOUT": "3" } } }

Params and settings not given are left alone. Nothing takes effect
until the next boot. Agents refuse:

- Params that can keep a host from booting, such as C<root> or C<init>,
and turning systemd-boot's C<editor> on, unless the job has
C<allow_boot_params>.

- Settings a file read after the edited one also sets, or an EFI
variable set by C<bootctl>, as the edit would not take.

- C<grub> on a systemd-boot host, or C<systemd_boot> on a GRUB one.

Agents fail the task, but still do the rest.

These jobs always use the CMDB, as service_config ones do. The config
is handed out as the file C<config.json>, with the job's flags, so it is pinned when the job is
signed. A system whose C<boot> is not valid, see L</validate_boot>, is
listed in the sync report under C<invalid_boot>, and its tasks stay
pending, not handed out, until a sync with it fixed.

=head1 SHARES

C<share_config> jobs set each instance's NFS exports and Samba shares up
as its system's C<shares> var says, a hash of:

- nfs :: Paths to hashes of C<clients>, clients to arrays of options
without a C<->, in the host OS's syntax. A client is a host, a Linux
C<@netgroup> or wildcard, a network as CIDR, or C<*>. On FreeBSD,
C<V4:> sets the NFSv4 root, and has C<path>, the dir that root is, as
well.

- smb :: Share names to hashes of C<path> and C<options>, Samba options
to values.

- smb_global :: Samba C<[global]> settings to values.

- absent :: A hash of C<nfs>, paths, and C<smb>, share names, taken out.

- whole_nfs, whole_smb :: True if the config is every export or share,
so what it does not list is removed. Each needs C<nfs> or C<smb>, even
if empty.

    { "shares": {
        "nfs": { "/srv/data": { "clients": { "10.0.0.0/24": [ "rw", "sync", "no_subtree_check" ] } } },
        "smb": { "data": { "path": "/srv/data", "options": { "read only": "no", "valid users": "@staff" } } },
        "absent": { "nfs": [ "/srv/old" ] } } }

Exports go in a marked block in C</etc/exports>, and shares in a file
C<smb.conf> includes. Agents refuse a path and client also exported, or
a share also defined, somewhere they do not edit, failing the task but
still doing the rest. See L<System::InvAndConf::Shares::Config>.

These jobs always use the CMDB, as service_config ones do. The config
is handed out as the file C<config.json>, with the job's flags, so it is pinned when the job
is signed. A system whose C<shares> is not valid, see
L</validate_shares>, is listed in the sync report under
C<invalid_shares>, and its tasks stay pending, not handed out, until
a sync with it fixed.

=head1 LOGGING

C<logging_config> jobs set where each instance sends its logs and how
long it keeps them, as its system's C<logging> var says, a hash of:

- remote :: Array of targets the syslog daemon forwards to, rsyslog,
syslog-ng, or FreeBSD's syslogd, whichever runs. Each a hash of C<host>,
C<port>, default 514, or 6514 for TLS, C<protocol>, C<udp>, the default,
C<tcp>, or C<tls>, C<select>, a syslog selector, default C<*.*>, and for
TLS C<ca_file>, the CA to check the target against, which C<files> can
put there. Empty sends nowhere. Up to 16.

- journald :: journald settings, such as C<SystemMaxUse> or
C<MaxRetentionSec>, to values.

- rotate :: Absolute paths, globs allowed, to hashes of C<keep>, 1 to
1000, C<period>, C<hourly>, C<daily>, C<weekly>, or C<monthly>,
C<max_size>, such as C<100M>, at least one of those two, C<compress>,
C<mode>, newsyslog only, and C<missing_ok>, default true. Via logrotate
on Linux and newsyslog on FreeBSD.

    { "logging": {
        "remote":   [ { "host": "log1.example.com", "protocol": "tls", "ca_file": "/etc/ssl/log-ca.pem" } ],
        "journald": { "SystemMaxUse": "2G", "MaxRetentionSec": "30day" },
        "rotate":   { "/var/log/nginx/*.log": { "keep": 14, "period": "daily", "compress": true } } } }

Parts left out are left alone. Each part is a drop-in of its own, checked
where the daemon has a check, then its daemon restarted, the drop-in
put back if either fails. See L<System::InvAndConf::Logging::Config>.

A system whose C<logging> var sets C<remote> or C<journald> may not also
have its C<services> var stop or disable the daemon doing it, such as
C<rsyslog> or C<systemd-journald>. Such a system is listed in the sync
report under C<invalid_logging>.

These jobs always use the CMDB, as service_config ones do. The config
is handed out as the file C<config.json>, with the job's flags, so it is pinned when the job
is signed. A system whose C<logging> is not valid, see
L</validate_logging>, is listed under C<invalid_logging> too, and its
tasks stay pending, not handed out, until a sync with it fixed.

=head1 DHCP SERVER

C<dhcp_server_config> jobs set the scopes and reservations of each
instance's Kea or dnsmasq up as its system's C<dhcp_server> var says, a
hash of:

- daemon :: C<kea> or C<dnsmasq>.

- scopes :: Subnets as CIDR, in their usual form with the host bits 0,
such as C<192.0.2.0/24> or C<2001:db8::/64>, to hashes of C<ranges>,
the dynamic ranges as C<first-last>, C<routers>, IPv4 only,
C<dns_servers>, C<domain>, for IPv6 the domain searched, C<lease_time>
and C<max_lease_time>, in seconds from 120 to a year, and C<interface>.
A scope with no ranges only hands out reservations. dnsmasq takes
neither C<max_lease_time> nor C<interface>.

- reservations :: Host names, a single label, to hashes of C<ip>, in
one of the scopes, and C<mac> or C<client_id>, the client ID or DUID as
hex bytes split by C<:>. Addresses, MACs, and client IDs may each only
be reserved once.

    { "dhcp_server": {
        "daemon": "kea",
        "scopes": { "192.0.2.0/24": { "ranges": [ "192.0.2.100-192.0.2.200" ], "routers": [ "192.0.2.1" ],
                                      "dns_servers": [ "192.0.2.53" ], "lease_time": 3600 } },
        "reservations": { "printer": { "mac": "52:54:00:12:34:56", "ip": "192.0.2.5" } } } }

They go in files of their own, which are all agents manage, so a scope
or reservation left out is removed, and the daemon's main config is
edited once to include them. Agents refuse one that clashes with what
the daemon's own config has, failing the task but still doing the rest.
See L<System::InvAndConf::Network::Config::DHCPServer>.

These jobs always use the CMDB, as service_config ones do. The config
is handed out as the file C<config.json>, with the job's flags, so it is pinned when the
job is signed. A system whose C<dhcp_server> is not valid, see
L</validate_dhcp_server>, is listed in the sync report under
C<invalid_dhcp_server>, and its tasks stay pending, not handed out,
until a sync with it fixed.

=head1 BMC

C<bmc_config> jobs set each instance's BMC up, in band via ipmitool, as
its system's C<bmc> var says, a hash of:

- users :: User names to user hashes.

- anonymous :: C<disabled>, to disable user 1 and take its access away.

- cipher_suite_privileges :: LAN channels to their C<Cipher Suite Priv
Max> string, 15 of C<X>, C<c>, C<u>, C<o>, C<a>, or C<O>, such as to
turn cipher 0 off.

- lan :: LAN channels to hashes of C<ip_source>, C<static> or C<dhcp>,
C<ip>, C<netmask>, and C<gateway> for static, and C<vlan_id>, or null
for none. Only changed with the job's C<allow_bmc_network>.

Each user hash has:

- state :: C<enabled> or C<disabled>. Default :: enabled

- privilege :: C<callback>, C<user>, C<operator>, C<administrator>, or
C<no_access>, set on each of its C<channels>.

- channels :: The LAN channels C<privilege> is set on. Default :: all
LAN channels

- password_secret :: The secret holding its password, needed for a user
not there yet. Passwords are 1 to 20 characters, without whitespace or
quotes.

    { "bmc": {
        "users": {
          "ADMIN": { "state": "disabled" },
          "ops":   { "privilege": "administrator", "password_secret": "bmc_ops", "channels": [ 1 ] } },
        "anonymous": "disabled",
        "cipher_suite_privileges": { "1": "XaaaXXaaaXXaaXX" } } }

Users and parts left out are left alone. Agents refuse leaving no
enabled administrator unless the job has C<force>, and LAN changes
unless it has C<allow_bmc_network>, failing the task but still doing
the rest.

These jobs always use the CMDB, as service_config ones do. The config
is handed out as the file C<config.json>, with the job's flags, and the passwords its
C<password_secret> names as C<bmc_passwords.json>, both pinned when the
job is signed. A system whose C<bmc> is not valid, see L</validate_bmc>,
is listed in the sync report under C<invalid_bmc>, and its tasks stay
pending, not handed out, until a sync with it fixed.

=head1 REPOS

C<repo_config> jobs set each instance's package repos up as its
system's C<repos> var says, a hash of:

- repos :: Repo names to repo hashes.

- jails :: FreeBSD only. Jail names to hashes with C<repos> of their
own, done inside each running jail.

Each repo hash has:

- state :: C<present> (added, or updated if DangerNoodle added it
before), C<absent> (removed, with the job's C<allow_remove>),
C<enabled>, or C<disabled>. Default :: present

- url, url_type, key, key_name, allow_unsigned, suites, components,
priority :: For C<present>, as for a repo job's C<add>. C<url> is
required. C<key> is the key's text, as repo jobs carry it.

    { "repos": {
        "repos": {
          "vendor": { "url": "https://vendor.example.com/apt", "suites": [ "trixie" ],
                      "components": [ "main" ], "key": "-----BEGIN PGP PUBLIC KEY BLOCK-----\n..." },
          "epel": { "state": "disabled" },
          "old":  { "state": "absent" } },
        "jails": { "www": { "repos": { "FreeBSD": { "state": "enabled" } } } } } }

Repos not given are left alone. Only repos added by DangerNoodle can be
C<present> or C<absent>, others only enabled or disabled.

These jobs always use the CMDB, as service_config ones do. The config
is handed out as the file C<config.json>, with the job's flags, so it is pinned when the job is
signed. A system whose C<repos> is not valid, see L</validate_repos>,
is listed in the sync report under C<invalid_repos>, and its tasks
stay pending, not handed out, until a sync with it fixed.

=head1 MOUNTS

C<mount_config> jobs set each instance's mounts and swap up as its
system's C<mounts> var says, a hash of:

- mounts :: Mount points to mount hashes.

- swap :: Devices to hashes of C<state>, C<present> or C<absent>,
default present, and C<options>.

- jails :: FreeBSD only. Jail names to hashes with C<mounts> of their
own, put in the fstab the jail's C<mount.fstab> names, mount points as
seen inside the jail.

Each mount hash has:

- state :: C<mounted> (in fstab and mounted), C<unmounted> (in fstab
with C<noauto>), or C<absent> (removed and unmounted, with the job's
C<allow_remove>). Default :: mounted

- device, fstype, options, dump, pass :: The fstab fields.

    { "mounts": {
        "mounts": { "/srv/nfs": { "device": "nas:/export/srv", "fstype": "nfs", "options": "ro,soft" } },
        "swap":   { "/dev/ada0p3.eli": {} },
        "jails":  { "www": { "mounts": { "/srv/data": { "device": "/data/www", "fstype": "nullfs" } } } } } }

Mounts and swap not given are left alone, as are the other lines of
fstab, so the var suits what is the same across the fleet, such as NFS
shares.

These jobs always use the CMDB, as service_config ones do. The config
is handed out as the file C<config.json>, with the job's flags, so it is pinned when the job
is signed. A system whose C<mounts> is not valid, see
L</validate_mounts>, is listed in the sync report under
C<invalid_mounts>, and its tasks stay pending, not handed out, until
a sync with it fixed.

=head1 ZFS

C<zfs_config> jobs set each instance's ZFS datasets up as its system's
C<zfs> var says, a hash of:

- datasets :: Dataset names to dataset hashes. Datasets only, never
pools.

Each dataset hash has:

- state :: C<present>, or C<absent>, destroyed with the job's
C<allow_remove>. Default :: present

- type :: C<filesystem> or C<volume>. Default :: filesystem

- properties :: Property names to values.

- inherit :: Array of property names put back to inherited.

    { "zfs": {
        "datasets": {
          "zroot/srv":      { "properties": { "compression": "zstd", "atime": "off" } },
          "zroot/vm/web01": { "type": "volume", "properties": { "volsize": "40G" } },
          "zroot/srv/old":  { "state": "absent" } } } }

Datasets and properties not given are left alone. Encrypted datasets
are not taken yet.

These jobs always use the CMDB, as service_config ones do. The config
is handed out as the file C<config.json>, with the job's flags, so it is pinned when the job is
signed. A system whose C<zfs> is not valid, see L</validate_zfs>, is
listed in the sync report under C<invalid_zfs>, and its tasks stay
pending, not handed out, until a sync with it fixed.

=head1 METHODS

=head2 new

Creates a new object. Nothing is read until a method is called. Dies
if any of these is missing:

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- config :: The config hash ref, read for C<cmdb_dir>, C<cmdb_path>,
and the vars full names are read from, see L</DESCRIPTION>.

- jobs :: A L<Monitoring::Sneck::DangerNoodle::Jobs>, for the
instances.

    my $cmdb = Monitoring::Sneck::DangerNoodle::CMDB->new( schema => $schema, config => $dn->config, jobs => $jobs );

=cut

# The config formats, with the dir and extension shell_var_reader uses.
our %FORMATS = (
	json  => [ 'json_confs',  'json' ],
	yaml  => [ 'yaml_confs',  'yaml' ],
	toml  => [ 'toml_confs',  'toml' ],
	shell => [ 'shell_confs', 'sh' ],
);

# The file each format is handed out as by cmdb_push, see CMDB PUSH.
our %PUSH_FILES = ( json => 'cmdb.json', yaml => 'cmdb.yaml', toml => 'cmdb.toml', shell => 'cmdb.sh' );

# The prefix for cmdb_env when none is given.
our $ENV_PREFIX = 'CMDB_';

# The cmdb_path when none is given.
our $DEFAULT_PATH = '$slug/$conf_type/$instance.$conf_ext';

# The file a config job, such as service_config, gets its config in, the
# system's var or the files to deploy, with the job's flags, as the
# config System::Tasks takes.
our $CONFIG_FILE = 'config.json';

# The file a ensure job gets the configs of its vars in, a hash of var
# names to configs, as System::Tasks::Type::ensure takes them.
our $CONFIGS_FILE = 'configs.json';

# What the resources of a service in the services var count in, systemd's
# MemoryMax, CPUQuota, and TasksMax.
our %SERVICE_RESOURCE_UNITS = ( memory => 'bytes', cpu => 'percent', tasks => 'count' );

# The rctl resources a jail may be limited on in the services var, and
# what each counts in.
our %JAIL_RESOURCE_UNITS = (
	cputime         => 'count',
	datasize        => 'bytes',
	stacksize       => 'bytes',
	coredumpsize    => 'bytes',
	memoryuse       => 'bytes',
	memorylocked    => 'bytes',
	maxproc         => 'count',
	openfiles       => 'count',
	vmemoryuse      => 'bytes',
	pseudoterminals => 'count',
	swapuse         => 'bytes',
	nthr            => 'count',
	msgqqueued      => 'count',
	msgqsize        => 'bytes',
	nmsgq           => 'count',
	nsem            => 'count',
	nsemop          => 'count',
	nshm            => 'count',
	shmsize         => 'bytes',
	wallclock       => 'count',
	pcpu            => 'percent',
	readbps         => 'bytes',
	writebps        => 'bytes',
	readiops        => 'count',
	writeiops       => 'count',
);

# The states .services.state may give, see validate_services.
our %SERVICE_STATES = map { $_ => 1 } qw(enabled enabled_started started stopped disabled disabled_stopped);

# The states .packages.state may give, see validate_packages.
our %PACKAGE_STATES = map { $_ => 1 } qw(present latest held absent);

# What .kernel.modules may give, see validate_kernel.
our %MODULE_STATES = map { $_ => 1 } qw(present absent blacklisted);

# What .repos may give, see validate_repos.
our %REPO_STATES = map { $_ => 1 } qw(present absent enabled disabled);
our @REPO_ADD_KEYS = qw(url url_type key key_name allow_unsigned suites components priority);

# What .mounts may give, see validate_mounts.
our %MOUNT_STATES = map { $_ => 1 } qw(mounted unmounted absent);
our %SWAP_STATES = map { $_ => 1 } qw(present absent);

# ZFS properties whose values are sizes, and those not taken yet.
our %ZFS_SIZE_PROPERTIES = map { $_ => 1 } qw(
	recordsize volsize volblocksize quota refquota reservation refreservation special_small_blocks
);
our %ZFS_LATER = map { $_ => 1 } qw(encryption keyformat keylocation pbkdf2iters);

# The file user_config jobs get the password hashes from secrets in,
# kept apart so the users config can be shown without them.
our $USER_PASSWORDS_FILE = 'user_passwords.json';

# The interface kinds a network var may set up.
our %NETWORK_KINDS = ( physical => 1, bond => 1, vlan => 1, bridge => 1 );

# The link settings a network var may name by group, each a count or a
# on/off switch, as System::InvAndConf::Network::Config has them.
our %LINK_SETTINGS = (
	rings    => { map { $_ => 'count' } qw(rx tx rx_mini rx_jumbo) },
	channels => { map { $_ => 'count' } qw(rx tx other combined) },
	pause    => { map { $_ => 'switch' } qw(rx tx autoneg) },
	coalesce => {
		( map { $_ => 'switch' } qw(adaptive-rx adaptive-tx) ),
		(
			map { $_ => 'count' }
				qw(rx-usecs rx-frames rx-usecs-irq rx-frames-irq tx-usecs tx-frames tx-usecs-irq tx-frames-irq
				stats-block-usecs sample-interval pkt-rate-low pkt-rate-high rx-usecs-low rx-frames-low tx-usecs-low
				tx-frames-low rx-usecs-high rx-frames-high tx-usecs-high tx-frames-high)
		),
	},
);

# How the groups of the link key map to the link_settings inventory.
our %LINK_GROUPS = ( rings => 'ring', channels => 'channel', coalesce => 'coalesce', pause => 'pause' );

# The private flags of firmware LLDP agents, to the value each has while
# the agent runs: i40e and ice on Linux, then ixl and ice on FreeBSD, as
# System::InvAndConf::Network::Config::priv_flags has them.
our %FIRMWARE_LLDP_FLAGS = (
	'disable-fw-lldp' => 'off',
	'fw-lldp-agent'   => 'on',
	fw_lldp           => 'on',
	fw_lldp_agent     => 'on',
);

# Bond modes as Linux names them, and lagg's names for them, so a network
# var may use either.
our %BOND_MODES  = map { $_ => 1 } qw(802.3ad active-backup balance-rr balance-xor broadcast balance-tlb balance-alb);
our %LAGG_PROTOS = (
	lacp        => '802.3ad',
	failover    => 'active-backup',
	roundrobin  => 'balance-rr',
	loadbalance => 'balance-xor',
	broadcast   => 'broadcast'
);

# The services of the time daemons, which a services var may not set the
# state of if the time var sets daemon, with or without .service.
our %TIME_SERVICES = map { $_ => 1 } qw(chrony chronyd ntp ntpd ntpsec openntpd systemd-timesyncd);

# The variables a locale var's default may set, in the order shown. LC_ALL
# is left out, as it overrides the rest.
our @LOCALE_VARS = qw(LANG LC_CTYPE LC_NUMERIC LC_TIME LC_COLLATE LC_MONETARY LC_MESSAGES LC_PAPER LC_NAME
	LC_ADDRESS LC_TELEPHONE LC_MEASUREMENT LC_IDENTIFICATION LANGUAGE);
our %LOCALE_VARS = map { $_ => 1 } @LOCALE_VARS;

# The settings a logging var's journald may give, as
# System::InvAndConf::Logging::Config takes them.
our %JOURNALD_KEYS = map { $_ => 1 } qw(Storage Compress Seal SplitMode SyncIntervalSec RateLimitIntervalSec
	RateLimitBurst SystemMaxUse SystemKeepFree SystemMaxFileSize SystemMaxFiles RuntimeMaxUse RuntimeKeepFree
	RuntimeMaxFileSize RuntimeMaxFiles MaxRetentionSec MaxFileSec ForwardToSyslog ForwardToKMsg ForwardToConsole
	ForwardToWall MaxLevelStore MaxLevelSyslog MaxLevelKMsg MaxLevelConsole MaxLevelWall);

# The syslog facilities and levels a remote target's select may name.
our %SYSLOG_FACILITIES = map { $_ => 1 } qw(auth authpriv console cron daemon ftp kern lpr mail mark news ntp
	security syslog user uucp local0 local1 local2 local3 local4 local5 local6 local7 *);
our %SYSLOG_LEVELS = map { $_ => 1 } qw(emerg alert crit err warning notice info debug none *);

# The default port of each remote protocol.
our %LOGGING_PORTS = ( udp => 514, tcp => 514, tls => 6514 );

# The daemons a dhcp_server var may set up, and how many scopes,
# reservations, and routers or DNS servers a scope it may have, as
# System::InvAndConf::Network::Config::DHCPServer takes them.
our %DHCP_DAEMONS          = map { $_ => 1 } qw(kea dnsmasq);
our $DHCP_MAX_SCOPES       = 1024;
our $DHCP_MAX_RESERVATIONS = 20000;
our $DHCP_MAX_SERVERS      = 8;

# Lease times may be from two minutes, dnsmasq's least, to a year.
our $DHCP_MIN_LEASE_TIME = 120;
our $DHCP_MAX_LEASE_TIME = 31536000;

# A host name label, letters, digits, and inner dashes, up to 63 long.
our $DHCP_LABEL = qr/[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?/;

# Samba options never taken, as they pull in files that are not managed.
our %SMB_REFUSED_OPTIONS = map { $_ => 1 } ( 'include', 'config file' );

# The file bmc_config jobs get the passwords from secrets in, kept apart
# so the bmc config can be shown without them.
our $BMC_PASSWORDS_FILE = 'bmc_passwords.json';

# The CMDB vars that are checked. Each has the function checking it, for
# time and logging one checking the other vars for a conflict too, and
# the sync report list its problems go in. Those a config job type sets
# up have the job type, and users and bmc the method getting the
# passwords from secrets and the file those go in.
our @CMDB_VARS = (
	{
		var      => 'services',
		report   => 'invalid_services',
		validate => \&validate_services,
		job_type => 'service_config',
	},
	{
		var      => 'packages',
		report   => 'invalid_packages',
		validate => \&validate_packages,
		job_type => 'package_config',
	},
	{
		var       => 'users',
		report    => 'invalid_users',
		validate  => \&validate_users,
		job_type  => 'user_config',
		passwords => [ '_password_secrets', $USER_PASSWORDS_FILE ],
	},
	{
		var      => 'kernel',
		report   => 'invalid_kernel',
		validate => \&validate_kernel,
		job_type => 'kernel_config',
	},
	{
		var      => 'repos',
		report   => 'invalid_repos',
		validate => \&validate_repos,
		job_type => 'repo_config',
	},
	{
		var      => 'mounts',
		report   => 'invalid_mounts',
		validate => \&validate_mounts,
		job_type => 'mount_config',
	},
	{
		var      => 'zfs',
		report   => 'invalid_zfs',
		validate => \&validate_zfs,
		job_type => 'zfs_config',
	},
	{
		var      => 'time',
		report   => 'invalid_time',
		validate => \&validate_time,
		conflict => \&time_conflict,
		job_type => 'time_config',
	},
	{
		var      => 'network',
		report   => 'invalid_network',
		validate => \&validate_network,
		job_type => 'network_config',
	},
	{
		var      => 'boot',
		report   => 'invalid_boot',
		validate => \&validate_boot,
		job_type => 'boot_config',
	},
	{
		var      => 'shares',
		report   => 'invalid_shares',
		validate => \&validate_shares,
		job_type => 'share_config',
	},
	{
		var      => 'logging',
		report   => 'invalid_logging',
		validate => \&validate_logging,
		conflict => \&logging_conflict,
		job_type => 'logging_config',
	},
	{
		var      => 'dhcp_server',
		report   => 'invalid_dhcp_server',
		validate => \&validate_dhcp_server,
		job_type => 'dhcp_server_config',
	},
	{
		var      => 'locale',
		report   => 'invalid_locale',
		validate => \&validate_locale,
		job_type => 'locale_config',
	},
	{
		var       => 'bmc',
		report    => 'invalid_bmc',
		validate  => \&validate_bmc,
		job_type  => 'bmc_config',
		passwords => [ '_bmc_password_secrets', $BMC_PASSWORDS_FILE ],
	},
	{ var => 'cabling', report => 'invalid_cabling', validate => \&validate_cabling },
	{
		var      => 'files',
		report   => 'invalid_files',
		validate => sub {
			require Monitoring::Sneck::DangerNoodle::ManagedFiles;
			return Monitoring::Sneck::DangerNoodle::ManagedFiles::validate_files(@_);
		},
	},
);

# The job types that take CMDB config, those delivering a var as a file,
# files_deploy, and ensure. A multi job does if a step does, see
# uses_cmdb.
our %CMDB_JOB_TYPES
	= map { $_ => 1 }
	( ( map { $_->{job_type} } grep { defined( $_->{job_type} ) } @CMDB_VARS ), 'files_deploy', 'ensure' );

# What .bmc.users.privilege may give, see validate_bmc.
our %BMC_PRIVILEGES = map { $_ => 1 } qw(callback user operator administrator no_access);

# What .users may give, see validate_users.
our %USER_STATES = map { $_ => 1 } qw(present locked absent);
our %GROUP_STATES = map { $_ => 1 } qw(present absent);
our %PASSWORD_UPDATES = map { $_ => 1 } qw(always on_create);
our %USER_KEYS = map { $_ => 1 } qw(
	state uid group groups groups_exclusive shell home create_home comment expire login_class password_hash
	password_hash_secret password_update ssh_keys ssh_keys_exclusive move_home
);
our %USER_FLAGS = map { $_ => 1 } qw(groups_exclusive create_home ssh_keys_exclusive move_home);

# The cmdb_path placeholders that differ per system, captured to find its
# other formats.
our @PATH_NAMES = qw(slug group instance system);

# The config settings naming the vars a system's full name is read from,
# and the var each defaults to.
our %NAME_VARS = (
	cmdb_full_name_var => 'DN_FULL_NAME',
	cmdb_slug_var      => 'SLUG',
	cmdb_group_var     => 'GROUP',
	cmdb_instance_var  => 'INSTANCE',
);

sub new {
	my ( $blank, %opts ) = @_;

	foreach my $required (qw(schema config jobs)) {
		if ( !defined( $opts{$required} ) ) {
			die( '"' . $required . '" not specified' );
		}
	}

	my $self = {
		schema => $opts{schema},
		config => $opts{config},
		jobs   => $opts{jobs},
	};
	bless $self;

	return $self;
} ## end sub new

=head2 preview_dir

Checks a dir a dry run sync is to read instead of C<cmdb_dir>, which
must be under C<cmdb_preview_root>, so only dirs set aside for it can be
read. Returns it, or dies saying why.

    my $dir = $cmdb->preview_dir('/var/db/dangernoodle/previews/pr-42');

=cut

sub preview_dir {
	my ( $self, $dir ) = @_;

	my $root = $self->{config}{cmdb_preview_root} // '';
	die('"dir" needs cmdb_preview_root set in the config') if $root eq '';
	die('"dir" must be a path')                            if ref($dir) || !defined($dir) || $dir eq '';
	my $real_root = Cwd::realpath($root);
	my $real_dir  = Cwd::realpath($dir);
	die( '"' . $dir . '" does not exist' ) if !defined($real_dir) || !-d $real_dir;
	if ( !defined($real_root) || ( $real_dir ne $real_root && index( $real_dir, $real_root . '/' ) != 0 ) ) {
		die( '"' . $dir . '" is not under cmdb_preview_root' );
	}

	return $real_dir;
} ## end sub preview_dir

=head2 sync

Syncs the systems from C<cmdb_dir>. Returns a hash ref with the keys
below, each an array ref. Dies if C<cmdb_dir> is not set or nothing in it
matches C<cmdb_path>, so a wrong path does not remove every system.

- matched :: Full names of the systems bound to the instance of that
name.

- unmatched :: Hash refs of C<system> and C<note>, why, for systems no
instance has the full name of.

- added, changed, removed :: Full names of systems.

- errors :: Hash refs of C<system> and C<error>. C<system> is the path
of a config that could not be read, is not a JSON object, or has no
full name, see L</system_full_name>, or the full name more than one
config has, with those configs in the error. None of them are synced,
and while any config without a full name is, no system is removed, as
which one it is can not be told.

- invalid_services, invalid_packages, invalid_users, invalid_kernel,
invalid_repos, invalid_time, invalid_boot, invalid_shares, invalid_bmc,
invalid_logging, invalid_dhcp_server, invalid_locale, invalid_mounts, invalid_zfs,
invalid_network, invalid_cabling, invalid_files :: Hash refs of C<system>
and C<error>, for systems whose var of that name is not valid, see its
C<validate_*> function here, or for C<files>
L<Monitoring::Sneck::DangerNoodle::ManagedFiles/validate_files>. They
are still synced, but tasks of that job type for them error.
C<invalid_time> also lists systems whose C<time> var sets C<daemon>
while their C<services> var sets the state of a time daemon, see
L</time_conflict>.

- ignored_when :: Full names of the systems that still have a C<DN_WHEN>
var, which no longer does anything. Conditions on the inventory belong
in the generator, see L</CONDITIONAL CONFIGS>.

- pushed :: Full names of the instances a cmdb_push job was made for, as
their CMDB config changed, see L</CMDB PUSH>. Empty for a dry run.

- vars_changes :: For a dry run only, hash refs of C<system>,
C<instance_id>, and C<old> and C<new>, its vars before and after, undef
for a system added or removed, for each matched system whose vars would
change, for working out what that would do.

Takes C<dry_run>, if true nothing is changed, C<dir>, for a dry run,
another CMDB to read instead of C<cmdb_dir>, see L</preview_dir>, and
C<who>, for history.

    my $report = $cmdb->sync( dry_run => 1, dir => '/var/db/dangernoodle/previews/pr-42' );

=cut

sub sync {
	my ( $self, %opts ) = @_;

	my $dir = $self->{config}{cmdb_dir} // '';
	if ( defined( $opts{dir} ) ) {
		$dir = $self->preview_dir( $opts{dir} );
		die('"dir" is only for a dry run') if !$opts{dry_run};
	}
	if ( $dir eq '' ) {
		die('"cmdb_dir" is not set in the config');
	}
	if ( !-d $dir ) {
		die( '"' . $dir . '" does not exist, has the CMDB been generated?' );
	}
	my $template = $self->{config}{cmdb_path} // $DEFAULT_PATH;
	my @tokens   = _parse_path($template);
	my $regex    = _path_regex( \@tokens, 'json' );

	my @found;
	File::Find::find(
		{
			no_chdir    => 1,
			follow_fast => 1,
			follow_skip => 2,
			wanted      => sub {
				my $path = $File::Find::name;
				if ( $path ne $dir ) {
					my $file_name = basename($path);
					if ( $file_name =~ /\A\./ ) {
						$File::Find::prune = 1 if -d $path;
						return;
					}
				}
				return if !-f $path;
				my $relative_native = File::Spec->abs2rel( $path, $dir );
				my @relative_parts  = File::Spec->splitdir($relative_native);
				my $relative        = join( '/', @relative_parts );
				if ( $relative =~ $regex ) {
					my %path_parts = %LAST_PAREN_MATCH;
					push( @found, [ $relative, \%path_parts ] );
				}
			},
		},
		$dir
	);
	if ( !defined( $found[0] ) ) {
		die( 'nothing in "' . $dir . '" matches the cmdb_path "' . $template . '", has the CMDB been generated?' );
	}

	my %report;
	foreach my $report_key ( qw(matched unmatched added changed removed errors ignored_when),
		map { $_->{report} } @CMDB_VARS )
	{
		$report{$report_key} = [];
	}
	$report{vars_changes} = [] if $opts{dry_run};
	# Systems by full name, and the configs each full name was found in, so
	# one claimed by more than one config can be refused.
	my %systems;
	my %paths_of;
	# Set when a config whose full name is not known failed, as then which
	# stored system it is can not be told, so none are removed.
	my $unknown_failed = 0;
	foreach my $found ( sort { $a->[0] cmp $b->[0] } @found ) {
		my ( $relative, $parts ) = @{$found};
		next if !_valid_parts($parts);
		my %system;
		my $error;
		foreach my $format ( sort( keys(%FORMATS) ) ) {
			my $path = File::Spec->catfile( $dir, _fill_path( \@tokens, $format, $parts ) );
			next if !-f $path;
			$system{$format} = read_file( $path, binmode => ':raw', err_mode => 'quiet' );
			if ( !defined( $system{$format} ) ) {
				$error = 'failed to read ' . $path;
				last;
			}
		}
		if ( !defined($error) ) {
			$system{vars} = eval { decode_json( $system{json} ) };
			if ( ref( $system{vars} ) ne 'HASH' ) {
				$error = 'is not a JSON object';
			}
		}
		my $name;
		if ( !defined($error) ) {
			$name  = eval { system_full_name( $system{vars}, $self->{config} ) };
			$error = strip_error($EVAL_ERROR) if !defined($name);
		}
		if ( defined($error) ) {
			push( @{ $report{errors} }, { system => $relative, error => $error } );
			$unknown_failed = 1;
			next;
		}
		push( @{ $paths_of{$name} }, $relative );
		$systems{$name} = \%system;
	} ## end foreach my $found ( sort { $a->[0] cmp $b->[0] ...})
	my %bad;
	foreach my $name ( sort( keys(%paths_of) ) ) {
		next if scalar( @{ $paths_of{$name} } ) < 2;
		push(
			@{ $report{errors} },
			{ system => $name, error => 'is the full name of ' . join( ', ', @{ $paths_of{$name} } ) }
		);
		delete( $systems{$name} );
		$bad{$name} = 1;
	}

	my %instance_by_full_name;
	foreach my $instance ( @{ $self->{jobs}->instances } ) {
		$instance_by_full_name{ $instance->{full_name} } = $instance;
	}
	foreach my $name ( sort( keys(%systems) ) ) {
		my $system = $systems{$name};
		if ( defined( $instance_by_full_name{$name} ) ) {
			$system->{instance_id} = $instance_by_full_name{$name}{id};
		} else {
			$system->{match_note} = 'is not a instance';
		}
		# DN_WHEN no longer does anything, so a CMDB still using it is told.
		push( @{ $report{ignored_when} }, $name ) if exists( $system->{vars}{DN_WHEN} );
		foreach my $cmdb_var (@CMDB_VARS) {
			my $var = $cmdb_var->{var};
			next if !exists( $system->{vars}{$var} );
			my @invalid = $cmdb_var->{validate}->( $system->{vars}{$var} );
			if ( defined( $cmdb_var->{conflict} ) ) {
				my $conflict = $cmdb_var->{conflict}->( $system->{vars} );
				push( @invalid, $conflict ) if defined($conflict);
			}
			if ( defined( $invalid[0] ) ) {
				push( @{ $report{ $cmdb_var->{report} } }, { system => $name, error => join( ', ', @invalid ) } );
			}
		} ## end foreach my $cmdb_var (@CMDB_VARS)
	} ## end foreach my $name ( sort( keys(%systems) ) )

	my $schema = $self->{schema};
	$schema->txn_dry_run(
		$opts{who},
		$opts{dry_run},
		sub {
			foreach my $row ( $schema->resultset('CmdbSystem')->all ) {
				last if $unknown_failed;
				next if exists( $systems{ $row->full_name } );
				next if $bad{ $row->full_name };
				push( @{ $report{removed} }, $row->full_name );
				push(
					@{ $report{vars_changes} },
					{
						system      => $row->full_name,
						instance_id => $row->instance_id,
						old         => $row->vars,
						new         => undef
					}
				) if $opts{dry_run} && defined( $row->instance_id );
				$row->delete;
			} ## end foreach my $row ( $schema->resultset('CmdbSystem'...))
			foreach my $name ( sort( keys(%systems) ) ) {
				my $system  = $systems{$name};
				my %columns = (
					full_name   => $name,
					instance_id => $system->{instance_id},
					match_note  => $system->{match_note},
					vars        => $system->{vars},
				);
				foreach my $format ( keys(%FORMATS) ) {
					$columns{$format} = $system->{$format};
				}
				# Kept so polls can say if a agent's copy is current without
				# hashing the JSON each time.
				$columns{revision} = undef;
				if ( defined( $system->{json} ) ) {
					require Digest::SHA;
					$columns{revision} = Digest::SHA::sha256_hex( $system->{json} );
				}
				my $row = $schema->resultset('CmdbSystem')
					->find( { full_name => $name }, { key => 'cmdb_systems_full_name_key' } );
				if ( $opts{dry_run} && defined( $system->{instance_id} ) ) {
					my $old       = defined($row) ? $row->vars : undef;
					my $canonical = JSON->new->canonical(1);
					if ( !defined($old) || $canonical->encode($old) ne $canonical->encode( $system->{vars} ) ) {
						push(
							@{ $report{vars_changes} },
							{
								system      => $name,
								instance_id => $system->{instance_id},
								old         => $old,
								new         => $system->{vars}
							}
						);
					} ## end if ( !defined($old) || $canonical->encode(...))
				} ## end if ( $opts{dry_run} && defined( $system->{...}))
				if ( !defined($row) ) {
					push( @{ $report{added} }, $name );
					$schema->resultset('CmdbSystem')->create( \%columns );
				} elsif ( _differs( $row, \%columns ) ) {
					push( @{ $report{changed} }, $name );
					$row->update( \%columns );
				}
				if ( defined( $system->{instance_id} ) ) {
					push( @{ $report{matched} }, $name );
				} else {
					push( @{ $report{unmatched} }, { system => $name, note => $system->{match_note} } );
				}
			} ## end foreach my $name ( sort( keys(%systems) ) )
		}
	);
	$report{pushed} = $opts{dry_run} ? [] : $self->_push_changed( who => $opts{who} );

	return \%report;
} ## end sub sync

=head2 system_full_name

Returns the full name, C<$slug:$group:$instance>, of a system from its
vars. The var C<cmdb_full_name_var> names, default C<DN_FULL_NAME>, is
used if set. Otherwise it is joined from the vars C<cmdb_slug_var>,
C<cmdb_group_var>, and C<cmdb_instance_var> name, default C<SLUG>,
C<GROUP>, and C<INSTANCE>. Dies saying why if neither gives a valid full
name.

Takes the vars hash ref and the config hash ref.

    my $full_name = Monitoring::Sneck::DangerNoodle::CMDB::system_full_name( { SLUG => 'www', GROUP => 'web', INSTANCE => 'web-01' }, $config );
    # www:web:web-01

=cut

sub system_full_name {
	my ( $vars, $config ) = @_;

	my %var_of;
	foreach my $setting ( keys(%NAME_VARS) ) {
		$var_of{$setting} = $config->{$setting} // $NAME_VARS{$setting};
	}
	my $full_name_var = $var_of{cmdb_full_name_var};
	if ( defined( $vars->{$full_name_var} ) ) {
		die( $full_name_var . ' is not a string' ) if ref( $vars->{$full_name_var} );
		parse_full_name( $vars->{$full_name_var} );
		return $vars->{$full_name_var};
	}

	my @parts;
	foreach my $setting (qw(cmdb_slug_var cmdb_group_var cmdb_instance_var)) {
		my $var = $var_of{$setting};
		die( 'has no ' . $full_name_var . ' and no ' . $var ) if !defined( $vars->{$var} );
		die( $var . ' is not a string' )                      if ref( $vars->{$var} );
		push( @parts, $vars->{$var} );
	}
	my $full_name = join( ':', @parts );
	parse_full_name($full_name);

	return $full_name;
} ## end sub system_full_name

# _push_changed
#
# Makes a cmdb_push job for the instances whose CMDB config changed since
# it was last pushed, those with a system whose revision differs from
# their cmdb_pushed, and those that had one and now have none, so their
# copy is removed, then notes each one's new revision. Instances whose
# agent pulls its config, cmdb_pull, are left out, as their polls keep it
# current. See CMDB PUSH.
#
# Args...
#   - who :: Who the job is made by. Default :: 'cmdb sync'
#
# Returns a array ref of the full names of the instances pushed to,
# sorted, empty if none or cmdb_push is off in the config.
#
# Example...
#   $self->_push_changed( who => 'nss:jdoe' );    # [ 'www:web:web-01' ]
sub _push_changed {
	my ( $self, %opts ) = @_;

	return [] if defined( $self->{config}{cmdb_push} ) && !$self->{config}{cmdb_push};
	my $schema = $self->{schema};
	my %revision_of;
	foreach my $system ( $schema->resultset('CmdbSystem')->search( { instance_id => { '!=' => undef } } )->all ) {
		$revision_of{ $system->instance_id } = $system->revision;
	}
	my %wanted;
	foreach my $instance ( $schema->resultset('Instance')->all ) {
		next if $instance->cmdb_pull;
		my $revision = $revision_of{ $instance->id };
		next if ( $revision // '' ) eq ( $instance->cmdb_pushed // '' );
		$wanted{ $instance->id } = $revision;
	}
	return [] if !%wanted;

	$self->{jobs}->create(
		job_type       => 'cmdb_push',
		job_details    => {},
		instance_ids   => [ keys(%wanted) ],
		include_paused => 1,
		name           => 'cmdb push',
		created_by     => $opts{who} // 'cmdb sync',
	);
	foreach my $instance_id ( keys(%wanted) ) {
		$schema->resultset('Instance')->find($instance_id)->update( { cmdb_pushed => $wanted{$instance_id} } );
	}
	my %name_of = map { $_->{id} => $_->{full_name} } @{ $self->{jobs}->instances };

	return [ sort( map { $name_of{$_} // $_ } keys(%wanted) ) ];
} ## end sub _push_changed

=head2 system_for

Returns the CmdbSystem row an instance uses, or undef if none. Takes the
instance ID and optionally the full name of the default system to fall
back on.

    my $row = $cmdb->system_for( $instance_id, 'www:web:default' );

=cut

sub system_for {
	my ( $self, $instance_id, $default ) = @_;

	my $system_rows = $self->{schema}->resultset('CmdbSystem');
	my $row         = $system_rows->find( { instance_id => $instance_id }, { key => 'cmdb_systems_instance_id_key' } );
	if ( !defined($row) && defined($default) ) {
		$row = $system_rows->find( { full_name => $default }, { key => 'cmdb_systems_full_name_key' } );
	}

	return $row;
} ## end sub system_for

=head2 uses_cmdb

Returns true if job values ask for CMDB configs, via C<cmdb_files> or
C<cmdb_env>, or are for a C<service_config>, C<package_config>,
C<files_deploy>, C<user_config>, C<kernel_config>, C<repo_config>,
C<mount_config>, C<zfs_config>, C<time_config>, C<network_config>,
C<boot_config>, C<share_config>, C<bmc_config>, C<logging_config>, C<dhcp_server_config>, C<locale_config>, or C<ensure> job, which
always do, the job type of a unit from another distro, see
L<Monitoring::Sneck::DangerNoodle::Units>, or a multi job with such a step.

    if ( $cmdb->uses_cmdb( \%opts ) ) { ... }

=cut

sub uses_cmdb {
	my ( $self, $values ) = @_;

	if ( ref( $values->{cmdb_files} ) eq 'HASH' ) {
		return 1 if %{ $values->{cmdb_files} };
	}
	return 1 if $values->{cmdb_env};

	my $job_type = $values->{job_type} // '';
	return 1 if $CMDB_JOB_TYPES{$job_type};
	return 1 if defined( Monitoring::Sneck::DangerNoodle::Units::unit_of($job_type) );

	if ( $job_type eq 'multi' ) {
		foreach my $step_type ( _step_types( $values->{job_details} ) ) {
			return 1 if $self->uses_cmdb( { job_type => $step_type } );
		}
	}
	return 0;
} ## end sub uses_cmdb

=head2 plan

Works out what a job asking for CMDB configs does with each instance it
targets. Returns a hash ref with C<matched>, the instances getting
tasks, and the array refs below. Dies listing the instances without a
system if the job allows neither missing nor default systems.

- default :: Instances using the default system.

- without :: Instances without a system getting the task anyway.

- skipped :: Instances left out, as the default system does not exist.

Takes the job values and an array ref of instance hash refs.

    my $plan = $cmdb->plan( \%opts, $matched );

=cut

sub plan {
	my ( $self, $values, $instances ) = @_;

	my %plan = ( matched => $instances, default => [], without => [], skipped => [] );
	return \%plan if !$self->uses_cmdb($values);

	my @instance_ids_with_systems
		= $self->{schema}->resultset('CmdbSystem')
		->search( { instance_id => { '!=' => undef } } )
		->get_column('instance_id')
		->all;
	my %has;
	foreach my $instance_id (@instance_ids_with_systems) {
		$has{$instance_id} = 1;
	}
	my @missing = grep { !$has{ $_->{id} } } @{$instances};
	return \%plan if !defined( $missing[0] );

	my $default_exists = 0;
	if ( defined( $values->{default_cmdb} ) ) {
		my $default_row = $self->{schema}->resultset('CmdbSystem')
			->find( { full_name => $values->{default_cmdb} }, { key => 'cmdb_systems_full_name_key' } );
		if ( defined($default_row) ) {
			$default_exists = 1;
		}
	}
	if ($default_exists) {
		$plan{default} = \@missing;
	} elsif ( $values->{allow_missing_cmdb} ) {
		$plan{without} = \@missing;
	} elsif ( defined( $values->{default_cmdb} ) ) {
		my %skip;
		foreach my $missing_instance (@missing) {
			$skip{ $missing_instance->{id} } = 1;
		}
		$plan{skipped} = \@missing;
		$plan{matched} = [ grep { !$skip{ $_->{id} } } @{$instances} ];
	} else {
		die(      'no CMDB system for: '
				. join( ', ', map { $_->{full_name} } @missing )
				. ', see allow_missing_cmdb and default_cmdb' );
	}

	return \%plan;
} ## end sub plan

=head2 deliver

Fills in the CMDB configs a job asks for, for the pickup response.
Returns a new hash ref of job details with the configs added to
C<files> and C<env>. For each C<*_config> job and files_deploy, that is
C<config.json>, the config as System::Tasks takes it in the job details'
C<config>, so the agent only decodes it:

- the system's var, see the section for it above, or for files_deploy,
its files, from
L<Monitoring::Sneck::DangerNoodle::ManagedFiles/build_deploy>.

- with the flags of the job details that type takes, such as C<force>
or C<allow_remove>, see L<Monitoring::Sneck::DangerNoodle::Jobs/config_flags>,
a flag the var has of its own being kept. A user_config's go in each
jail's config too. C<dry_run> and the confirm keys stay in the details.

Beyond that:

- user_config :: The hashes each C<password_hash_secret> names, as
C<user_passwords.json>, which the agent puts in the config.

- bmc_config :: The passwords each C<password_secret> names, as
C<bmc_passwords.json>, which the agent puts in the config.

- multi :: Each step's details, filled in as for a job of its type.

- ensure :: C<configs.json>, a hash of each var in its order that the
system has to its config, built as above with the flags of the job
details its type takes, as System::Tasks::Type::ensure takes them in
C<configs>, plus the users and bmc passwords as above.

Dies if the instance has no system and the job does not allow that, a
CMDB var a job needs is not valid, a user_config job's C<users> names a
secret it cannot have, or a files_deploy job's files cannot be built,
such as a template failing. The endpoint then leaves the task pending
rather than hand it out without them.

The first three args are positional, in this order, with C<secrets>
named after them:

- job :: The Job row, or a hash ref of the job values, for before it
exists.

- details :: The job details so far, such as after secrets were filled
in.

- instance_id :: The instance's ID.

- secrets :: If false, C<user_passwords.json> and C<bmc_passwords.json>
are left out, for showing what would be delivered without giving away
secrets. Default :: 1

    my $details = $cmdb->deliver( $job, $details, $instance->id );
    my $shown   = $cmdb->deliver( $job, $job->job_details, $instance->id, secrets => 0 );

=cut

sub deliver {
	my ( $self, $job, $details, $instance_id, %opts ) = @_;

	my %columns;
	if ( ref($job) eq 'HASH' ) {
		%columns = %{$job};
	} else {
		%columns = $job->get_inflated_columns;
	}
	my $job_type = $columns{job_type} // '';
	if ( $job_type eq 'multi' ) {
		return $self->_deliver_steps( \%columns, $details, $instance_id, %opts );
	}
	if ( $job_type eq 'ensure' ) {
		return $self->_deliver_ensure( \%columns, $details, $instance_id, %opts );
	}
	if ( $job_type eq 'cmdb_push' ) {
		return $self->_deliver_push( $details, $instance_id );
	}
	return $details if !$self->uses_cmdb( \%columns );

	my $system = $self->system_for( $instance_id, $columns{default_cmdb} );
	if ( !defined($system) ) {
		return $details if $columns{allow_missing_cmdb};
		die('no CMDB system for the instance');
	}
	my $vars = $system->vars;

	my %delivered  = %{ $details // {} };
	my $cmdb_files = $columns{cmdb_files} // {};
	foreach my $format ( sort( keys( %{$cmdb_files} ) ) ) {
		my $content = $system->get_column($format);
		if ( !defined($content) ) {
			die( 'the CMDB system "' . $system->full_name . '" has no ' . $format . ' config' );
		}
		_add_delivered_file( \%delivered, $cmdb_files->{$format}, $content );
	}
	if ( $columns{cmdb_env} ) {
		my $prefix = $columns{cmdb_env_prefix} // $ENV_PREFIX;
		my %env;
		foreach my $name ( keys( %{$vars} ) ) {
			if ( ref( $vars->{$name} ) ) {
				next if !JSON::is_bool( $vars->{$name} );
			}
			my $variable = $prefix . $name;
			next if $variable !~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;
			# Always text, so signed hashes of it match what agents get.
			$env{$variable} = '' . ( $vars->{$name} // '' );
			if ( JSON::is_bool( $vars->{$name} ) ) {
				$env{$variable} = '0';
				if ( $vars->{$name} ) {
					$env{$variable} = '1';
				}
			}
		} ## end foreach my $name ( keys( %{$vars} ) )
		# Env already in the details wins over the CMDB's.
		my $existing_env = $delivered{env} // {};
		foreach my $existing_name ( keys( %{$existing_env} ) ) {
			$env{$existing_name} = $existing_env->{$existing_name};
		}
		$delivered{env} = \%env;
	} ## end if ( $columns{cmdb_env} )
	my $typed = $self->_type_config( $job_type, $system, $details, $instance_id, %opts );
	if ( defined($typed) ) {
		# Canonical, so its pinned hash matches each time it is made.
		_add_delivered_file( \%delivered, $CONFIG_FILE, JSON->new->utf8->canonical(1)->encode( $typed->{config} ) );
		foreach my $file ( sort( keys( %{ $typed->{passwords} } ) ) ) {
			my $passwords_json = JSON->new->utf8->canonical(1)->encode( $typed->{passwords}{$file} );
			_add_delivered_file( \%delivered, $file, $passwords_json );
		}
	}

	return \%delivered;
} ## end sub deliver

# _type_config
#
# Builds the config a config job type is handed, as System::Tasks takes
# it in the job details' config: the system's var, checked, or for
# files_deploy its files as built, with the flags of the job details
# that type takes put in, a flag the var has of its own being kept. A
# user_config's go in each jail's config too. For deliver and
# _deliver_ensure.
#
# Args...
#   - job_type :: The job type, such as 'service_config'.
#   - system :: The instance's CmdbSystem row.
#   - details :: The job details, for the flags, see
#     Monitoring::Sneck::DangerNoodle::Jobs/config_flags.
#   - instance_id :: The instance's ID.
#   - opts :: The options of deliver, only secrets being used.
#
# Returns undef if the job type is not set up from a config, else a
# hash ref of...
#   - config :: The config hash ref.
#   - passwords :: Hash ref of file names to the hash refs to hand out
#     in them, the user_config or bmc_config passwords from secrets,
#     empty for other types or with secrets false.
# Dies if the var is not valid, conflicts with another, names a
# secret it cannot have, or the files cannot be built.
#
# Example...
#   my $typed = $self->_type_config( 'service_config', $system, { on_change => 'reload' }, 4 );
#   # { config => { state => { nginx => 'enabled_started' }, on_change => 'reload' }, passwords => {} }
sub _type_config {
	my ( $self, $job_type, $system, $details, $instance_id, %opts ) = @_;

	my $vars = $system->vars;
	my %config;
	my %passwords;
	if ( $job_type eq 'files_deploy' ) {
		require Monitoring::Sneck::DangerNoodle::ManagedFiles;
		my $files = Monitoring::Sneck::DangerNoodle::ManagedFiles->new(
			schema => $self->{schema},
			config => $self->{config}
		);
		my $deploy
			= eval { $files->build_deploy( vars => $vars, instance => $files->instance_vars($instance_id) ) };
		if ( !defined($deploy) ) {
			die( 'the files of the CMDB system "' . $system->full_name . '" could not be built, ' . $EVAL_ERROR );
		}
		%config = %{$deploy};
	} else {
		my ($cmdb_var) = grep { ( $_->{job_type} // '' ) eq $job_type } @CMDB_VARS;
		# A unit from another distro is only checked as a hash here, as its
		# agent checks it with the unit's own check_config.
		my $outside_unit = Monitoring::Sneck::DangerNoodle::Units::unit_of($job_type);
		if ( !defined($cmdb_var) && defined($outside_unit) ) {
			$cmdb_var = {
				var      => $outside_unit,
				job_type => $job_type,
				validate => sub { return ref( $_[0] ) eq 'HASH' ? () : ('it is not a hash') },
			};
		}
		return undef if !defined($cmdb_var);
		my $value   = $vars->{ $cmdb_var->{var} } // {};
		my @invalid = $cmdb_var->{validate}->($value);
		if ( defined( $invalid[0] ) ) {
			die(      'the CMDB system "'
					. $system->full_name
					. '" has a '
					. $cmdb_var->{var}
					. ' var that is not valid, '
					. join( ', ', @invalid ) );
		}
		if ( defined( $cmdb_var->{conflict} ) ) {
			my $conflict = $cmdb_var->{conflict}->($vars);
			die( 'the CMDB system "' . $system->full_name . '": ' . $conflict ) if defined($conflict);
		}
		if ( defined( $cmdb_var->{passwords} ) && ( $opts{secrets} // 1 ) ) {
			my ( $method, $file ) = @{ $cmdb_var->{passwords} };
			my $found = $self->$method( $value, $instance_id );
			$passwords{$file} = $found if defined($found);
		}
		%config = %{$value};
	} ## end else [ if ( $job_type eq 'files_deploy' ) ]

	# Copied before the flags go in, so the system's vars are left as they are.
	my @configs = ( \%config );
	if ( $job_type eq 'user_config' && ref( $config{jails} ) eq 'HASH' ) {
		my %jails = %{ $config{jails} };
		foreach my $jail ( keys(%jails) ) {
			next if ref( $jails{$jail} ) ne 'HASH';
			$jails{$jail} = { %{ $jails{$jail} } };
			push( @configs, $jails{$jail} );
		}
		$config{jails} = \%jails;
	}
	my $flags = Monitoring::Sneck::DangerNoodle::Jobs::config_flags( $job_type, $details );
	foreach my $each_config (@configs) {
		foreach my $name ( keys( %{$flags} ) ) {
			$each_config->{$name} = $flags->{$name} if !exists( $each_config->{$name} );
		}
	}

	return { config => \%config, passwords => \%passwords };
} ## end sub _type_config

# _deliver_push
#
# Delivers a cmdb_push task, the instance's CMDB config as the generator
# made it, in each format there is, see CMDB PUSH.
#
# Args...
#   - details :: The job details so far.
#   - instance_id :: The instance's ID.
#
# Returns a new hash ref of the details, with files, cmdb.json,
# cmdb.yaml, cmdb.toml, and cmdb.sh, those the system has, base64
# encoded, full_name, and revision, the system's, or remove, true,
# if the instance has no CMDB system.
#
# Example...
#   $self->_deliver_push( {}, 4 );
#   # { files => { 'cmdb.json' => 'eyJ...', 'cmdb.sh' => '...' }, full_name => 'www:web:web-01', revision => '9f86d0...' }
sub _deliver_push {
	my ( $self, $details, $instance_id ) = @_;

	my %delivered = %{ $details // {} };
	my $system    = $self->system_for($instance_id);
	if ( !defined($system) ) {
		$delivered{remove} = JSON::true();
		return \%delivered;
	}
	foreach my $format ( sort( keys(%PUSH_FILES) ) ) {
		my $content = $system->get_column($format);
		next if !defined($content);
		_add_delivered_file( \%delivered, $PUSH_FILES{$format}, $content );
	}
	$delivered{full_name} = $system->full_name;
	$delivered{revision}  = $system->revision;

	return \%delivered;
} ## end sub _deliver_push

# _add_delivered_file
#
# Adds a file to the files of job details being delivered. The files
# hash is replaced by a new one, so the hash of the details passed to
# deliver is never changed.
#
# Args...
#   - delivered :: Hash ref of the job details being filled in.
#   - name :: The file name the agent writes it as.
#   - content :: The file's bytes, base64 encoded here as they are.
#
# Returns nothing. $delivered->{files} is set to the new hash ref of file
# names to base64 content.
#
# Example...
#   _add_delivered_file( \%delivered, 'config.json', $json );
#   # $delivered{files}{'config.json'} is now encode_base64( $json, '' )
sub _add_delivered_file {
	my ( $delivered, $name, $content ) = @_;

	my %files;
	my $existing_files = $delivered->{files} // {};
	foreach my $existing_name ( keys( %{$existing_files} ) ) {
		$files{$existing_name} = $existing_files->{$existing_name};
	}
	$files{$name} = encode_base64( $content, '' );
	$delivered->{files} = \%files;

	return;
} ## end sub _add_delivered_file

# _deliver_steps
#
# Fills in the CMDB configs of each step of a multi job, as deliver does
# for a job of the step's type. The job's cmdb_files only go to ansible
# and script steps, and cmdb_env only to shell, ansible, and script ones.
#
# Args...
#   - columns :: Hash ref of the job values.
#   - details :: The job details so far, with steps.
#   - instance_id :: The instance's ID.
#   - opts :: The options of deliver, such as secrets.
#
# Returns a new hash ref of the details, each step's details filled in.
# Dies as deliver does.
#
# Example...
#   my $delivered = $self->_deliver_steps( \%columns, $details, 4 );
sub _deliver_steps {
	my ( $self, $columns, $details, $instance_id, %opts ) = @_;

	my %delivered = %{ $details // {} };
	my @steps;
	foreach my $step ( @{ $delivered{steps} // [] } ) {
		my $type         = $step->{job_type} // '';
		my %step_columns = %{$columns};
		$step_columns{job_type}   = $type;
		$step_columns{cmdb_files} = undef;
		$step_columns{cmdb_env}   = 0;
		if ( $type =~ /\A(?:ansible|script)\z/ ) {
			$step_columns{cmdb_files} = $columns->{cmdb_files};
		}
		if ( $type =~ /\A(?:shell|ansible|script)\z/ ) {
			$step_columns{cmdb_env} = $columns->{cmdb_env};
		}
		my $step_details = $self->deliver( \%step_columns, $step->{details} // {}, $instance_id, %opts );
		my %filled_step  = %{$step};
		$filled_step{details} = $step_details;
		push( @steps, \%filled_step );
	} ## end foreach my $step ( @{ $delivered{steps} // [] })
	$delivered{steps} = \@steps;

	return \%delivered;
} ## end sub _deliver_steps

# _deliver_ensure
#
# Fills in the CMDB configs of a ensure job: for each var in its order
# the instance's system has, the config of the type setting it up, with
# the flags of the details that type takes, see _type_config, all of
# them as configs.json, a hash of var names to configs, as
# System::Tasks::Type::ensure takes them in configs. The users and bmc
# passwords go in their own files, as for a job of their type.
#
# Args...
#   - columns :: Hash ref of the job values.
#   - details :: The job details so far, with order.
#   - instance_id :: The instance's ID.
#   - opts :: The options of deliver, such as secrets.
#
# Returns a new hash ref of the details. A var the system does not have
# is left out, so that step is skipped. Dies as deliver does.
#
# Example...
#   my $delivered = $self->_deliver_ensure( \%columns, { order => [ 'packages' ], allow_remove => JSON::true }, 4 );
#   # { order => [ 'packages' ], allow_remove => JSON::true, files => { 'configs.json' => 'eyJ...' } }
sub _deliver_ensure {
	my ( $self, $columns, $details, $instance_id, %opts ) = @_;

	my $system = $self->system_for( $instance_id, $columns->{default_cmdb} );
	if ( !defined($system) ) {
		return $details if $columns->{allow_missing_cmdb};
		die('no CMDB system for the instance');
	}

	my %delivered      = %{ $details // {} };
	my $vars           = $system->vars;
	my $reported_units = Monitoring::Sneck::DangerNoodle::Units::reported( $self->{schema} );
	my %configs;
	foreach my $name ( @{ $self->_ensure_order($details) } ) {
		next if !exists( $vars->{$name} );
		my $type = $Monitoring::Sneck::DangerNoodle::Jobs::ENSURE_TYPES{$name} // $reported_units->{$name};
		next if !defined($type);
		my $typed = $self->_type_config( $type, $system, $details, $instance_id, %opts );
		next if !defined($typed);
		$configs{$name} = $typed->{config};
		foreach my $file ( sort( keys( %{ $typed->{passwords} } ) ) ) {
			my $passwords_json = JSON->new->utf8->canonical(1)->encode( $typed->{passwords}{$file} );
			_add_delivered_file( \%delivered, $file, $passwords_json );
		}
	} ## end foreach my $name ( @{ $self->_ensure_order($details...)})
	# Canonical, so its pinned hash matches each time it is made.
	_add_delivered_file( \%delivered, $CONFIGS_FILE, JSON->new->utf8->canonical(1)->encode( \%configs ) );

	return \%delivered;
} ## end sub _deliver_ensure

# _ensure_order
#
# Returns the order of a ensure job's details, or if it has none, as
# before it is filled in, the ensure_order config setting's, or the
# default.
#
# Args...
#   - details :: The job details.
#
# Returns a array ref of CMDB var names.
#
# Example...
#   $self->_ensure_order( { order => [ 'packages' ] } );    # [ 'packages' ]
sub _ensure_order {
	my ( $self, $details ) = @_;

	my $order = $self->{config}{ensure_order} // \@Monitoring::Sneck::DangerNoodle::Jobs::ENSURE_ORDER;
	if ( ref($details) eq 'HASH' && ref( $details->{order} ) eq 'ARRAY' ) {
		$order = $details->{order};
	}

	return $order;
} ## end sub _ensure_order

# _step_types
#
# Returns the job types of the steps of multi job details.
#
# Args...
#   - details :: The job details, with steps.
#
# Returns the list, empty if there are none.
#
# Example...
#   _step_types( { steps => [ { name => 'a', job_type => 'shell' } ] } );    # ( 'shell' )
sub _step_types {
	my ($details) = @_;

	return () if ref($details) ne 'HASH';
	return () if ref( $details->{steps} ) ne 'ARRAY';

	my @types;
	foreach my $step ( @{ $details->{steps} } ) {
		next if ref($step) ne 'HASH';
		push( @types, $step->{job_type} // '' );
	}

	return @types;
} ## end sub _step_types

=head2 user_secrets

Returns the sorted, unique names of the secrets holding passwords that
the system an instance uses names, BMC passwords included. Which are
returned depends on the job:

- user_config :: Those its C<users> var names via
C<password_hash_secret>.

- bmc_config :: Those its C<bmc> var names via C<password_secret>.

- multi, ensure :: Those of each step, or each var the ensure job sets
up, that is one of the two above.

- anything else :: An empty list, as for an instance without a system,
or a var that is not valid.

- values :: The job values, for C<job_type>, C<job_details>, and
C<default_cmdb>.

- instance_id :: The instance's ID.

    my @names = $cmdb->user_secrets( { job_type => 'user_config' }, 4 );    # ( 'jdoe_password' )

=cut

sub user_secrets {
	my ( $self, $values, $instance_id ) = @_;

	my $job_type = $values->{job_type} // '';
	my %sets;
	if ( $job_type eq 'multi' ) {
		foreach my $step_type ( _step_types( $values->{job_details} ) ) {
			$sets{$step_type} = 1;
		}
	} elsif ( $job_type eq 'ensure' ) {
		foreach my $var_name ( @{ $self->_ensure_order( $values->{job_details} ) } ) {
			my $type = $Monitoring::Sneck::DangerNoodle::Jobs::ENSURE_TYPES{$var_name};
			$sets{$type} = 1 if defined($type);
		}
	} else {
		$sets{$job_type} = 1;
	}
	return () if !$sets{user_config} && !$sets{bmc_config};

	my $system = $self->system_for( $instance_id, $values->{default_cmdb} );
	return () if !defined($system);

	my $vars = $system->vars;
	my %names;
	if ( $sets{user_config} ) {
		$names{$_} = 1 foreach user_secret_names( $vars->{users} );
	}
	if ( $sets{bmc_config} ) {
		$names{$_} = 1 foreach bmc_secret_names( $vars->{bmc} );
	}

	return sort( keys(%names) );
} ## end sub user_secrets

# _bmc_password_secrets
#
# Looks up the password each password_secret of a bmc var names, for
# deliver to hand out as bmc_passwords.json.
#
# Args...
#   - bmc :: The bmc var, already valid.
#   - instance_id :: The instance's ID, for the secrets' scopes.
#
# Returns undef if it names none, else a hash ref of users, user names
# to passwords. Dies if a secret is missing, may not be used on the
# instance, or is not a password a BMC takes.
#
# Example...
#   my $passwords = $self->_bmc_password_secrets( { users => { ops => { password_secret => 'bmc_ops' } } }, 4 );
#   # { users => { ops => 's3cret!x' } }
sub _bmc_password_secrets {
	my ( $self, $bmc, $instance_id ) = @_;

	my @secret_names = bmc_secret_names($bmc);
	return undef if !defined( $secret_names[0] );

	require Monitoring::Sneck::DangerNoodle::Secrets;
	my $secrets = Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $self->{schema}, config => $self->{config} );
	my $instance = first { $_->{id} == $instance_id } @{ $self->{jobs}->instances };
	die('the instance could not be found for its secrets') if !defined($instance);

	my %passwords;
	my $users = $bmc->{users} // {};
	foreach my $name ( sort( keys( %{$users} ) ) ) {
		my $secret = $users->{$name}{password_secret};
		next if !defined($secret);
		my $password = $secrets->value_for( $secret, $instance );
		$password =~ s/[\r\n]+\z//;
		if ( !valid_bmc_password($password) ) {
			die(      'secret "'
					. $secret
					. '" for BMC user '
					. $name
					. ' is not 1 to 20 characters without whitespace, quotes, #, or control characters' );
		}
		$passwords{$name} = $password;
	} ## end foreach my $name ( sort( keys( %{$users} ) ) )

	return { users => \%passwords };
} ## end sub _bmc_password_secrets

# _password_secrets
#
# Looks up the hash each password_hash_secret of a users var names, for
# deliver to hand out as user_passwords.json.
#
# Args...
#   - users :: The users var, already valid.
#   - instance_id :: The instance's ID, for the secrets' scopes.
#
# Returns undef if it names none, else a hash ref of users, user names to
# hashes, and jails, jail names to the same, for those with a
# password_hash_secret. Dies if a secret is missing, may not be used on
# the instance, or is not a crypt hash.
#
# Example...
#   my $passwords = $self->_password_secrets( { users => { jdoe => { password_hash_secret => 'pw' } } }, 4 );
#   # { users => { jdoe => '$6$...' }, jails => {} }
sub _password_secrets {
	my ( $self, $users, $instance_id ) = @_;

	my @secret_names = user_secret_names($users);
	return undef if !defined( $secret_names[0] );

	require Monitoring::Sneck::DangerNoodle::Secrets;
	my $secrets = Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $self->{schema}, config => $self->{config} );
	my $instance = first { $_->{id} == $instance_id } @{ $self->{jobs}->instances };
	die('the instance could not be found for its secrets') if !defined($instance);

	my $hashes_of = sub {
		my ($entries) = @_;
		my %hashes;
		foreach my $name ( keys( %{ $entries // {} } ) ) {
			my $secret = $entries->{$name}{password_hash_secret};
			next if !defined($secret);
			my $hash = $secrets->value_for( $secret, $instance );
			$hash =~ s/\s+\z//;
			if ( !_valid_password_hash($hash) ) {
				die( 'secret "' . $secret . '" for user ' . $name . ' is not a crypt hash' );
			}
			$hashes{$name} = $hash;
		} ## end foreach my $name ( keys( %{ $entries // {} } ) )
		return \%hashes;
	}; ## end $hashes_of = sub
	my %passwords = ( users => $hashes_of->( $users->{users} ), jails => {} );
	foreach my $jail ( keys( %{ $users->{jails} // {} } ) ) {
		my $hashes = $hashes_of->( $users->{jails}{$jail}{users} );
		$passwords{jails}{$jail} = $hashes if %{$hashes};
	}

	return \%passwords;
} ## end sub _password_secrets

=head1 FUNCTIONS

=head2 validate_job_values

Checks and tidies the CMDB job values in the hash ref given, as listed
under L</JOBS>. Returns a list of errors, empty if all is well.

    my @errors = Monitoring::Sneck::DangerNoodle::CMDB::validate_job_values( { cmdb_files => { json => 'hostvars.json' } } );

=cut

sub validate_job_values {
	my ($values) = @_;

	my @errors;
	if ( defined( $values->{cmdb_files} ) ) {
		if ( ref( $values->{cmdb_files} ) ne 'HASH' ) {
			push( @errors, '"cmdb_files" must be a hash of formats to file names' );
		} else {
			foreach my $format ( sort( keys( %{ $values->{cmdb_files} } ) ) ) {
				my $file_name = $values->{cmdb_files}{$format};
				if ( !$FORMATS{$format} ) {
					push( @errors,
							  'unknown CMDB format "'
							. $format
							. '", must be one of: '
							. join( ', ', sort( keys(%FORMATS) ) ) );
				} elsif ( !Monitoring::Sneck::DangerNoodle::Jobs::valid_file_name($file_name) ) {
					push( @errors, 'CMDB file name "' . ( $file_name // '' ) . '" is not valid' );
				}
			} ## end foreach my $format ( sort( keys( %{ $values->{cmdb_files...}})))
		} ## end else [ if ( ref( $values->{cmdb_files} ) ne 'HASH')]
	} ## end if ( defined( $values->{cmdb_files} ) )
	if ( defined( $values->{cmdb_env_prefix} )
		&& ( ref( $values->{cmdb_env_prefix} ) || $values->{cmdb_env_prefix} !~ /\A(?:[A-Za-z_][A-Za-z0-9_]*)?\z/ )
		)
	{
		push( @errors, '"cmdb_env_prefix" must be empty or start a valid environment variable name' );
	}
	if ( defined( $values->{default_cmdb} ) ) {
		if ( ref( $values->{default_cmdb} ) || !eval { parse_full_name( $values->{default_cmdb} ); 1 } ) {
			push( @errors, '"default_cmdb" must be the full name of a CMDB system, $slug:$group:$instance' );
		}
	}
	foreach my $flag (qw(cmdb_env allow_missing_cmdb)) {
		next if !defined( $values->{$flag} );
		if ( $values->{$flag} ) {
			$values->{$flag} = 1;
		} else {
			$values->{$flag} = 0;
		}
	}

	return @errors;
} ## end sub validate_job_values

=head2 validate_services

Checks a system's C<services> var, as described under L</SERVICES>.
Returns a list of what is wrong, empty if it is fine. Service names are
as for service jobs. Var names must be shell var names, and var values
strings or numbers without newlines, C<">, C<\>, C<$>, or backticks, or
null.
JSON booleans are refused, as rc.conf and env files spell true
differently. Agents check it again.

    my @errors = validate_services( { state => { nginx => 'running' } } );
    # ( 'state of nginx "running" is not enabled, enabled_started, ...' )

=cut

sub validate_services {
	my ($services) = @_;

	return ('it is not a hash') if ref($services) ne 'HASH';

	my @errors;
	foreach my $key ( sort( keys( %{$services} ) ) ) {
		next if $key =~ /\A(?:vars|state|resources|jails|any_var)\z/;
		push( @errors, 'unknown key "' . $key . '", only vars, state, resources, jails, and any_var' );
	}

	my $vars = $services->{vars} // {};
	if ( ref($vars) ne 'HASH' ) {
		push( @errors, 'vars is not a hash of service names to hashes of vars' );
	} else {
		foreach my $service ( sort( keys( %{$vars} ) ) ) {
			if ( !Monitoring::Sneck::DangerNoodle::Jobs::valid_service_name($service) ) {
				push( @errors, 'service name "' . $service . '" is not valid' );
				next;
			}
			if ( ref( $vars->{$service} ) ne 'HASH' ) {
				push( @errors, 'vars of ' . $service . ' is not a hash' );
				next;
			}
			foreach my $name ( sort( keys( %{ $vars->{$service} } ) ) ) {
				my $value = $vars->{$service}{$name};
				if ( !Monitoring::Sneck::DangerNoodle::Jobs::valid_var_name($name) ) {
					push( @errors, 'var name "' . $name . '" of ' . $service . ' is not valid' );
				} elsif ( !defined($value) ) {
					next;
				} elsif ( ref($value) || JSON::is_bool($value) ) {
					push( @errors, $name . ' of ' . $service . ' must be a string, a number, or null' );
				} elsif ( length($value) > 4096 || $value =~ /[\n\r"\\\$`]/ ) {
					push( @errors, $name . ' of ' . $service . ' may not have newlines, ", \\, $, or backticks' );
				}
			} ## end foreach my $name ( sort( keys( %{ $vars->{$service...}})))
		} ## end foreach my $service ( sort( keys( %{$vars} ) ) )
	} ## end else [ if ( ref($vars) ne 'HASH' ) ]

	my $state = $services->{state} // {};
	if ( ref($state) ne 'HASH' ) {
		push( @errors, 'state is not a hash of service names to states' );
	} else {
		foreach my $service ( sort( keys( %{$state} ) ) ) {
			if ( !Monitoring::Sneck::DangerNoodle::Jobs::valid_service_name($service) ) {
				push( @errors, 'service name "' . $service . '" is not valid' );
				next;
			}
			my $wanted = $state->{$service};
			next if !defined($wanted);
			if ( ref($wanted) || !$SERVICE_STATES{$wanted} ) {
				push( @errors,
						  'state of '
						. $service . ' "'
						. $wanted
						. '" is not '
						. join( ', ', sort( keys(%SERVICE_STATES) ) ) );
			}
		} ## end foreach my $service ( sort( keys( %{$state} ) ))
	} ## end else [ if ( ref($state) ne 'HASH' ) ]

	my $resources = $services->{resources} // {};
	if ( ref($resources) ne 'HASH' ) {
		push( @errors, 'resources is not a hash of service names to hashes of resources' );
	} else {
		foreach my $service ( sort( keys( %{$resources} ) ) ) {
			if ( !Monitoring::Sneck::DangerNoodle::Jobs::valid_service_name($service) ) {
				push( @errors, 'service name "' . $service . '" is not valid' );
				next;
			}
			push( @errors, resource_errors( $resources->{$service}, \%SERVICE_RESOURCE_UNITS, $service ) );
		}
	}

	my $any_var = $services->{any_var} // {};
	if ( ref($any_var) ne 'HASH' ) {
		push( @errors, 'any_var is not a hash of service names to true or false' );
	} else {
		foreach my $service ( sort( keys( %{$any_var} ) ) ) {
			if ( !Monitoring::Sneck::DangerNoodle::Jobs::valid_service_name($service) ) {
				push( @errors, 'service name "' . $service . '" is not valid' );
				next;
			}
			my $value   = $any_var->{$service};
			my $is_bool = !defined($value) || JSON::is_bool($value) || ( !ref($value) && $value =~ /\A[01]\z/ );
			push( @errors, 'any_var of ' . $service . ' is not true or false' ) if !$is_bool;
		}
	} ## end else [ if ( ref($any_var) ne 'HASH' ) ]

	push(
		@errors,
		_jail_errors(
			$services->{jails},
			['resources'],
			'with resources',
			sub {
				my ( $entry, $jail ) = @_;
				return resource_errors( $entry->{resources} // {}, \%JAIL_RESOURCE_UNITS, 'jail ' . $jail );
			}
		)
	);

	return @errors;
} ## end sub validate_services

# _jail_errors
#
# Checks the jails key of a var whose jails take some of its own keys, as
# in services, packages, users, repos, and mounts.
#
# Args...
#   - jails :: The jails value, a hash ref of jail names to hash refs, or
#     undef for none.
#   - keys :: Array ref of the keys a jail may have, such as
#     [ 'groups', 'users' ].
#   - holds :: What a jail's hash holds, for errors, such as
#     'of groups and users' or 'with a state'.
#   - check :: Code ref called with a jail's hash ref and its name for
#     each valid jail, returning a list of errors for what it holds.
#
# Returns a list of errors, empty if all is well.
#
# Example...
#   _jail_errors( { www => { repos => {}, x => 1 } }, ['repos'], 'with repos', sub { return () } );
#   # ( 'jail www has a unknown key "x", only repos' )
sub _jail_errors {
	my ( $jails, $keys, $holds, $check ) = @_;

	$jails //= {};
	return ( 'jails is not a hash of jail names to hashes ' . $holds ) if ref($jails) ne 'HASH';

	my %allowed = map { $_ => 1 } @{$keys};
	# such as "repos", "groups and users", or "state, versions, mapping, and manual"
	my @listed = @{$keys};
	my $last   = pop(@listed);
	my $only   = $last;
	if ( @listed == 1 ) {
		$only = $listed[0] . ' and ' . $last;
	} elsif (@listed) {
		$only = join( ', ', @listed ) . ', and ' . $last;
	}

	my @errors;
	foreach my $jail ( sort( keys( %{$jails} ) ) ) {
		if ( !Monitoring::Sneck::DangerNoodle::Jobs::valid_jail_name($jail) ) {
			push( @errors, 'jail name "' . $jail . '" is not valid' );
			next;
		}
		my $entry = $jails->{$jail};
		if ( ref($entry) ne 'HASH' ) {
			push( @errors, 'jail ' . $jail . ' is not a hash ' . $holds );
			next;
		}
		foreach my $key ( sort( keys( %{$entry} ) ) ) {
			next if $allowed{$key};
			push( @errors, 'jail ' . $jail . ' has a unknown key "' . $key . '", only ' . $only );
		}
		push( @errors, $check->( $entry, $jail ) );
	} ## end foreach my $jail ( sort( keys( %{$jails} ) ) )

	return @errors;
} ## end sub _jail_errors

=head2 validate_packages

Checks a system's C<packages> var, as described under L</PACKAGES>.
Returns a list of what is wrong, empty if it is fine. Package names are
as for package jobs, and jail names as for them too. Agents check it
again.

    my @errors = validate_packages( { state => { nginx => 'installed' } } );
    # ( 'state of nginx "installed" is not absent, held, latest, or present' )

=cut

sub validate_packages {
	my ($packages) = @_;

	return ('it is not a hash') if ref($packages) ne 'HASH';

	my @errors;
	foreach my $key ( sort( keys( %{$packages} ) ) ) {
		next if $key =~ /\A(?:state|jails|versions|mapping|manual)\z/;
		push( @errors, 'unknown key "' . $key . '", only state, versions, mapping, manual, and jails' );
	}
	push( @errors, _package_state_errors( $packages->{state}, '' ) );
	push( @errors, _package_extra_errors( $packages, '' ) );

	push(
		@errors,
		_jail_errors(
			$packages->{jails},
			[qw(state versions mapping manual)],
			'with a state',
			sub {
				my ( $entry, $jail ) = @_;
				return (
					_package_state_errors( $entry->{state}, ' in jail ' . $jail ),
					_package_extra_errors( $entry, ' in jail ' . $jail )
				);
			}
		)
	);

	return @errors;
} ## end sub validate_packages

# _package_state_errors
#
# Checks a state hash of a packages var, for validate_packages.
#
# Args...
#   - state :: The state hash ref of package names to states, may be
#     undef for none.
#   - where :: What to add to errors to say where it is, such as
#     ' in jail www', or '' for the host.
#
# Returns a list of what is wrong, empty if it is fine.
#
# Example...
#   _package_state_errors( { '-x' => 'present' }, '' );    # ( 'package name "-x" is not valid' )
sub _package_state_errors {
	my ( $state, $where ) = @_;

	return ()                                                                 if !defined($state);
	return ( 'state' . $where . ' is not a hash of package names to states' ) if ref($state) ne 'HASH';

	my @errors;
	foreach my $name ( sort( keys( %{$state} ) ) ) {
		my $split = split_module_name($name);
		if ( defined($split) && defined( $split->{error} ) ) {
			push( @errors, 'package name "' . $name . '"' . $where . ' is not valid, ' . $split->{error} );
			next;
		}
		if ( !Monitoring::Sneck::DangerNoodle::Jobs::valid_package_name($name) ) {
			push( @errors, 'package name "' . $name . '"' . $where . ' is not valid' );
			next;
		}
		my $wanted = $state->{$name};
		if ( !defined($wanted) || ref($wanted) || !$PACKAGE_STATES{$wanted} ) {
			push( @errors,
					  'state of '
					. $name
					. $where . ' "'
					. ( $wanted // 'null' )
					. '" is not '
					. join( ', ', sort( keys(%PACKAGE_STATES) ) ) );
		}
	} ## end foreach my $name ( sort( keys( %{$state} ) ) )

	return @errors;
} ## end sub _package_state_errors

# _package_extra_errors
#
# Checks the versions, mapping, and manual of a packages var or one of
# its jails, for validate_packages.
#
# Args...
#   - packages :: The hash ref holding them.
#   - where :: What to add to errors to say where it is, such as
#     ' in jail www', or '' for the host.
#
# Returns a list of what is wrong, empty if it is fine.
#
# Example...
#   _package_extra_errors( { manual => 'some' }, '' );    # ( 'manual "some" is not ignore, unexpected, or all' )
sub _package_extra_errors {
	my ( $packages, $where ) = @_;

	my @errors;
	my $versions = $packages->{versions};
	if ( defined($versions) && ref($versions) ne 'HASH' ) {
		push( @errors, 'versions' . $where . ' is not a hash of python and php to versions' );
	} elsif ( defined($versions) ) {
		foreach my $language ( sort( keys( %{$versions} ) ) ) {
			if ( $language ne 'python' && $language ne 'php' ) {
				push( @errors, 'versions' . $where . ' has "' . $language . '", only python and php' );
				next;
			}
			my $given = $versions->{$language};
			my @given = ref($given) eq 'ARRAY' ? @{$given} : ($given);
			push( @errors, 'versions.' . $language . $where . ' is empty' ) if !@given;
			foreach my $version (@given) {
				next if defined($version) && !ref($version) && $version =~ /\A[0-9]+(?:\.[0-9]+)?\z/;
				push( @errors,
					'versions.' . $language . $where . ' "' . ( $version // 'null' ) . '" is not like 3.12' );
			}
		} ## end foreach my $language ( sort( keys( %{$versions}...)))
	} ## end elsif ( defined($versions) )

	my $mapping = $packages->{mapping};
	if ( defined($mapping) && ref($mapping) ne 'HASH' ) {
		push( @errors, 'mapping' . $where . ' is not a hash' );
	} elsif ( defined($mapping) ) {
		foreach my $name ( sort( keys( %{$mapping} ) ) ) {
			if ( ref( $mapping->{$name} ) ne 'HASH' ) {
				push( @errors, 'mapping of ' . $name . $where . ' is not a hash of OS names to package names' );
				next;
			}
			foreach my $os ( sort( keys( %{ $mapping->{$name} } ) ) ) {
				my $native = $mapping->{$name}{$os};
				if ( $os !~ m{\A[a-z0-9][a-z0-9._-]*(?:/[0-9]+)?\z} ) {
					push( @errors, 'mapping of ' . $name . $where . ' has "' . $os . '", not a OS or OS/MAJOR' );
					next;
				}
				next if defined($native) && !ref($native) && $native eq '~';
				next
					if Monitoring::Sneck::DangerNoodle::Jobs::valid_package_name($native)
					&& !defined( split_module_name($native) );
				push( @errors,
						  'mapping of '
						. $name . ' for '
						. $os
						. $where . ' "'
						. ( $native // 'null' )
						. '" is not valid' );
			} ## end foreach my $os ( sort( keys( %{ $mapping->{$name...}})))
		} ## end foreach my $name ( sort( keys( %{$mapping} ) ) )
	} ## end elsif ( defined($mapping) )

	my $manual = $packages->{manual};
	if ( defined($manual) && ( ref($manual) || $manual !~ /\A(?:ignore|unexpected|all)\z/ ) ) {
		push( @errors, 'manual' . $where . ' "' . ( $manual // 'null' ) . '" is not ignore, unexpected, or all' );
	}

	return @errors;
} ## end sub _package_extra_errors

=head2 validate_users

Checks a system's C<users> var, as described under L</USERS>. Returns a
list of what is wrong, empty if it is fine. Agents check it again, more
strictly for keys.

    my @errors = validate_users( { users => { jdoe => { state => 'gone' } } } );
    # ( 'state of user jdoe "gone" is not absent, locked, or present' )

=cut

sub validate_users {
	my ($users) = @_;

	return ('it is not a hash') if ref($users) ne 'HASH';

	my @errors;
	foreach my $key ( sort( keys( %{$users} ) ) ) {
		next if $key eq 'groups' || $key eq 'users' || $key eq 'jails';
		push( @errors, 'unknown key "' . $key . '", only groups, users, and jails' );
	}
	push( @errors, _users_target_errors( $users, '' ) );

	push(
		@errors,
		_jail_errors(
			$users->{jails},
			[ 'groups', 'users' ],
			'of groups and users',
			sub {
				my ( $entry, $jail ) = @_;
				return _users_target_errors( $entry, ' in jail ' . $jail );
			}
		)
	);

	return @errors;
} ## end sub validate_users

=head2 user_secret_names

Returns the sorted, unique secret names a C<users> var names via
C<password_hash_secret>, for the host and its jails. A var that is not
a hash gives none.

    my @names = user_secret_names( { users => { jdoe => { password_hash_secret => 'pw' } } } );    # ( 'pw' )

=cut

sub user_secret_names {
	my ($users) = @_;

	return () if ref($users) ne 'HASH';
	my @targets = ($users);
	if ( ref( $users->{jails} ) eq 'HASH' ) {
		foreach my $jail_target ( values( %{ $users->{jails} } ) ) {
			next if ref($jail_target) ne 'HASH';
			push( @targets, $jail_target );
		}
	}
	my %names;
	foreach my $target (@targets) {
		next if ref( $target->{users} ) ne 'HASH';
		foreach my $entry ( values( %{ $target->{users} } ) ) {
			next if ref($entry) ne 'HASH';
			my $secret_name = $entry->{password_hash_secret};
			next if !defined($secret_name);
			next if ref($secret_name);
			$names{$secret_name} = 1;
		}
	} ## end foreach my $target (@targets)
	my @sorted = sort( keys(%names) );

	return @sorted;
} ## end sub user_secret_names

=head2 key_fingerprint

Returns the fingerprint of a C<authorized_keys> line as agents report
it, C<TYPE SHA256:...>, the same as C<ssh-keygen -l> shows, or undef if
it is not a key line.

    key_fingerprint('ssh-ed25519 AAAAC3... jdoe@laptop');    # 'ssh-ed25519 SHA256:...'

=cut

sub key_fingerprint {
	my ($line) = @_;

	return undef if !defined($line);
	return undef if ref($line);
	my $match = _key_match($line);
	return undef if !defined($match);
	my $key_bytes = decode_base64( $match->{key} );
	my $hash      = encode_base64( sha256($key_bytes), '' );
	$hash =~ s/=+\z//;

	return $match->{type} . ' SHA256:' . $hash;
} ## end sub key_fingerprint

=head2 user_drift

Compares the groups and users a system's C<users> var wants, for the
host or one jail, against those in an instance's inventory. Returns a
array ref of hash refs, groups then users, each sorted by name, of
C<kind>, C<group> or C<user>, C<name>, C<wanted>, its state, C<have>,
what the inventory says, such as C<present, uid 2001> or C<missing>,
and C<status>, C<ok>, C<drift>, or C<unknown>, with C<why> for the last
two. Passwords can only be checked as being set or not, as hashes are
never reported.

- target :: The hash ref of C<groups> and C<users>, as in C<users> or
one of its C<jails>.

- users, groups :: Array refs of the inventory's users and groups, hash
refs of their fields.

- known :: If false, the inventory has no users for it, such as a jail
not running, so each is C<unknown>.

    my $drift = user_drift( target => { users => { jdoe => { shell => '/bin/sh' } } }, users => \@rows,
        groups => \@group_rows, known => 1 );
    # [ { kind => 'user', name => 'jdoe', wanted => 'present', have => 'present, uid 2001',
    #     status => 'drift', why => 'shell is /bin/bash' } ]

=cut

sub user_drift {
	my (%opts) = @_;

	my %users;
	foreach my $user_row ( @{ $opts{users} // [] } ) {
		next if !defined( $user_row->{name} );
		$users{ $user_row->{name} } = $user_row;
	}
	my %groups;
	foreach my $group_row ( @{ $opts{groups} // [] } ) {
		next if !defined( $group_row->{name} );
		$groups{ $group_row->{name} } = $group_row;
	}
	my $target = $opts{target} // {};

	my @drift;
	foreach my $name ( sort( keys( %{ $target->{groups} // {} } ) ) ) {
		my $entry  = $target->{groups}{$name};
		my $wanted = $entry->{state} // 'present';
		my $row    = $groups{$name};
		my %item
			= ( kind => 'group', name => $name, wanted => $wanted, have => 'missing', status => 'ok', why => undef );
		if ( defined($row) ) {
			$item{have} = 'present, gid ' . ( $row->{gid} // 'unknown' );
		}
		my @why;
		if ( !$opts{known} ) {
			$item{status} = 'unknown';
			$item{why}    = 'no users in the inventory';
			$item{have}   = '';
		} elsif ( $wanted eq 'absent' ) {
			push( @why, 'present' ) if defined($row);
		} elsif ( !defined($row) ) {
			push( @why, 'missing' );
		} elsif ( defined( $entry->{gid} ) && ( $row->{gid} // -1 ) != $entry->{gid} ) {
			push( @why, 'gid is ' . ( $row->{gid} // 'unknown' ) );
		}
		if ( defined( $why[0] ) ) {
			$item{status} = 'drift';
			$item{why}    = join( ', ', @why );
		}
		push( @drift, \%item );
	} ## end foreach my $name ( sort( keys( %{ $target->{groups...}})))

	foreach my $name ( sort( keys( %{ $target->{users} // {} } ) ) ) {
		my $entry  = $target->{users}{$name};
		my $wanted = $entry->{state} // 'present';
		my $row    = $users{$name};
		my %item
			= ( kind => 'user', name => $name, wanted => $wanted, have => 'missing', status => 'ok', why => undef );
		if ( !$opts{known} ) {
			$item{status} = 'unknown';
			$item{why}    = 'no users in the inventory';
			$item{have}   = '';
			push( @drift, \%item );
			next;
		}
		if ( defined($row) ) {
			$item{have} = 'present, uid ' . ( $row->{uid} // 'unknown' );
			if ( $row->{locked} ) {
				$item{have} .= ', locked';
			}
		}
		my ( $why, $unknown ) = _user_differs( $entry, $row, $wanted );
		if ( defined( $why->[0] ) ) {
			$item{status} = 'drift';
			$item{why}    = join( ', ', @{$why} );
		} elsif ( defined( $unknown->[0] ) ) {
			$item{status} = 'unknown';
			$item{why}    = join( ', ', @{$unknown} );
		}
		push( @drift, \%item );
	} ## end foreach my $name ( sort( keys( %{ $target->{users...}})))

	return \@drift;
} ## end sub user_drift

# _user_differs
#
# Works out how a user in the inventory differs from what a users var
# wants, for user_drift.
#
# Args...
#   - entry :: The user's hash ref from the users var.
#   - row :: The user's inventory hash ref, undef if not there.
#   - wanted :: Its state, present, locked, or absent.
#
# Returns a list of two array refs, how it differs, and what could not
# be told.
#
# Example...
#   my ( $why, $unknown ) = _user_differs( { shell => '/bin/sh' }, { shell => '/bin/bash' }, 'present' );
#   # ( [ 'shell is /bin/bash' ], [] )
sub _user_differs {
	my ( $entry, $row, $wanted ) = @_;

	my ( @why, @unknown );
	if ( $wanted eq 'absent' ) {
		push( @why, 'present' ) if defined($row);
		return ( \@why, \@unknown );
	}
	if ( !defined($row) ) {
		return ( ['missing'], [] );
	}

	if ( defined( $entry->{uid} ) && ( $row->{uid} // -1 ) != $entry->{uid} ) {
		push( @why, 'uid is ' . ( $row->{uid} // 'unknown' ) );
	}
	if ( defined( $entry->{group} ) && ( $row->{primary_group} // '' ) ne $entry->{group} ) {
		push( @why, 'primary group is ' . ( $row->{primary_group} // 'unknown' ) );
	}
	foreach my $field (qw(home shell comment login_class)) {
		next if !defined( $entry->{$field} );
		next if ( $row->{$field} // '' ) eq $entry->{$field};
		push( @why, $field . ' is ' . ( $row->{$field} // 'empty' ) );
	}
	if ( defined( $entry->{expire} ) ) {
		my $want = $entry->{expire};
		my $have = $row->{expire} // 'never';
		push( @why, 'expire is ' . $have ) if $want ne $have;
	}
	if ( ref( $entry->{groups} ) eq 'ARRAY' ) {
		my %have;
		foreach my $have_group ( split( /,/, $row->{groups} // '' ) ) {
			next if $have_group eq '';
			$have{$have_group} = 1;
		}
		my %want;
		foreach my $want_group ( @{ $entry->{groups} } ) {
			$want{$want_group} = 1;
		}
		my @missing = grep { !$have{$_} } sort( keys(%want) );
		push( @why, 'not in ' . join( ', ', @missing ) ) if defined( $missing[0] );
		if ( $entry->{groups_exclusive} ) {
			my @extra = grep { !$want{$_} } sort( keys(%have) );
			push( @why, 'also in ' . join( ', ', @extra ) ) if defined( $extra[0] );
		}
	} ## end if ( ref( $entry->{groups} ) eq 'ARRAY' )

	if ( !defined( $row->{locked} ) ) {
		push( @unknown, 'locked not known' );
	} elsif ( $wanted eq 'locked' && !$row->{locked} && $row->{password_set} ) {
		push( @why, 'not locked' );
	} elsif ( $wanted eq 'present' && $row->{locked} ) {
		push( @why, 'locked' );
	}
	my $hash = $entry->{password_hash};
	if ( defined( $entry->{password_hash_secret} ) || ( defined($hash) && $hash ne '*' ) ) {
		if ( !defined( $row->{password_set} ) ) {
			push( @unknown, 'password not known' );
		} elsif ( !$row->{password_set} ) {
			push( @why, 'no password set' );
		}
	}

	if ( ref( $entry->{ssh_keys} ) eq 'ARRAY' ) {
		if ( !defined( $row->{ssh_keys} ) ) {
			push( @unknown, 'keys not known' );
		} else {
			my %have;
			foreach my $have_fingerprint ( split( /,/, $row->{ssh_keys} ) ) {
				next if $have_fingerprint eq '';
				$have{$have_fingerprint} = 1;
			}
			my %want;
			foreach my $key_line ( @{ $entry->{ssh_keys} } ) {
				my $want_fingerprint = key_fingerprint($key_line);
				next if !defined($want_fingerprint);
				$want{$want_fingerprint} = 1;
			}
			my @missing_keys = grep { !$have{$_} } keys(%want);
			my $missing      = scalar(@missing_keys);
			push( @why, $missing . ' keys missing' ) if $missing;
			if ( $entry->{ssh_keys_exclusive} ) {
				my @extra_keys = grep { !$want{$_} } keys(%have);
				my $extra      = scalar(@extra_keys);
				push( @why, $extra . ' keys not wanted' ) if $extra;
			}
		} ## end else [ if ( !defined( $row->{ssh_keys} ) ) ]
	} ## end if ( ref( $entry->{ssh_keys} ) eq 'ARRAY' )

	return ( \@why, \@unknown );
} ## end sub _user_differs

# _users_target_errors
#
# Checks the groups and users of the host or one jail, for
# validate_users.
#
# Args...
#   - target :: Hash ref of groups and users.
#   - where :: What to add to errors to say where, such as ' in jail
#     www', or ''.
#
# Returns a list of what is wrong, empty if it is fine.
#
# Example...
#   _users_target_errors( { groups => { ops => { gid => 'x' } } }, '' );    # ( 'gid of group ops "x" is not a number' )
sub _users_target_errors {
	my ( $target, $where ) = @_;

	my @errors;
	my $groups = $target->{groups} // {};
	if ( ref($groups) ne 'HASH' ) {
		push( @errors, 'groups' . $where . ' is not a hash of group names to hashes' );
		$groups = {};
	}
	my %absent;
	foreach my $name ( sort( keys( %{$groups} ) ) ) {
		my $what = 'group ' . $name . $where;
		if ( !_valid_account_name($name) ) {
			push( @errors, 'group name "' . $name . '"' . $where . ' is not valid' );
			next;
		}
		my $entry = $groups->{$name};
		if ( ref($entry) ne 'HASH' ) {
			push( @errors, $what . ' is not a hash' );
			next;
		}
		foreach my $key ( sort( keys( %{$entry} ) ) ) {
			next if $key eq 'state';
			next if $key eq 'gid';
			push( @errors, $what . ' has a unknown key "' . $key . '"' );
		}
		my $state = $entry->{state} // 'present';
		if ( ref($state) || !$GROUP_STATES{$state} ) {
			push( @errors, 'state of ' . $what . ' is not absent or present' );
		} elsif ( $state eq 'absent' ) {
			$absent{$name} = 1;
		}
		if ( defined( $entry->{gid} ) && !_valid_id( $entry->{gid} ) ) {
			push( @errors, 'gid of ' . $what . ' is not a number' );
		}
	} ## end foreach my $name ( sort( keys( %{$groups} ) ) )

	my $users = $target->{users} // {};
	if ( ref($users) ne 'HASH' ) {
		push( @errors, 'users' . $where . ' is not a hash of user names to hashes' );
		return @errors;
	}
	foreach my $name ( sort( keys( %{$users} ) ) ) {
		my $what = 'user ' . $name . $where;
		if ( !_valid_account_name($name) ) {
			push( @errors, 'user name "' . $name . '"' . $where . ' is not valid' );
			next;
		}
		my $entry = $users->{$name};
		if ( ref($entry) ne 'HASH' ) {
			push( @errors, $what . ' is not a hash' );
			next;
		}
		foreach my $key ( sort( keys( %{$entry} ) ) ) {
			push( @errors, $what . ' has a unknown key "' . $key . '"' ) if !$USER_KEYS{$key};
		}
		my $state = $entry->{state} // 'present';
		if ( ref($state) || !$USER_STATES{$state} ) {
			push( @errors, 'state of ' . $what . ' "' . $state . '" is not absent, locked, or present' );
		}
		if ( defined( $entry->{uid} ) && !_valid_id( $entry->{uid} ) ) {
			push( @errors, 'uid of ' . $what . ' is not a number' );
		}
		if ( defined( $entry->{group} ) ) {
			if ( !_valid_account_name( $entry->{group} ) ) {
				push( @errors, 'group of ' . $what . ' is not a valid group name' );
			} elsif ( $absent{ $entry->{group} } ) {
				push( @errors, 'group of ' . $what . ', ' . $entry->{group} . ', is wanted absent' );
			}
		}
		if ( defined( $entry->{groups} ) ) {
			if ( ref( $entry->{groups} ) ne 'ARRAY' ) {
				push( @errors, 'groups of ' . $what . ' is not a array of group names' );
			} else {
				foreach my $group ( @{ $entry->{groups} } ) {
					if ( !_valid_account_name($group) ) {
						push( @errors, 'groups of ' . $what . ' has a group name that is not valid' );
					} elsif ( $absent{$group} ) {
						push( @errors, 'groups of ' . $what . ' has ' . $group . ', which is wanted absent' );
					}
				}
			}
		} ## end if ( defined( $entry->{groups} ) )
		foreach my $flag ( sort( keys(%USER_FLAGS) ) ) {
			my $flag_value = $entry->{$flag};
			next if !defined($flag_value);
			next if JSON::is_bool($flag_value);
			if ( !ref($flag_value) ) {
				next if $flag_value =~ /\A[01]\z/;
			}
			push( @errors, $flag . ' of ' . $what . ' is not true or false' );
		}
		foreach my $key (qw(shell home)) {
			my $path = $entry->{$key};
			next if !defined($path);
			if ( !ref($path) && length($path) <= 1024 ) {
				next if $path =~ m{\A/[A-Za-z0-9._+\@/\-]*\z};
			}
			push( @errors, $key . ' of ' . $what . ' is not a absolute path of letters, digits, and _ . + @ / -' );
		}
		if (
			defined( $entry->{comment} )
			&& (   ref( $entry->{comment} )
				|| $entry->{comment} =~ /[:\x00-\x1f\x7f]/
				|| length( $entry->{comment} ) > 1024 )
			)
		{
			push( @errors, 'comment of ' . $what . ' may not have : or control characters' );
		}
		if ( defined( $entry->{expire} ) && !_valid_expire( $entry->{expire} ) ) {
			push( @errors, 'expire of ' . $what . ' is not YYYY-MM-DD or never' );
		}
		if ( defined( $entry->{login_class} )
			&& ( ref( $entry->{login_class} ) || $entry->{login_class} !~ /\A[A-Za-z0-9_.\-]{0,32}\z/ ) )
		{
			push( @errors, 'login_class of ' . $what . ' is not valid' );
		}
		if ( defined( $entry->{password_hash} ) && defined( $entry->{password_hash_secret} ) ) {
			push( @errors, $what . ' has both password_hash and password_hash_secret' );
		}
		if ( defined( $entry->{password_hash} ) && !_valid_password_hash( $entry->{password_hash} ) ) {
			push( @errors, 'password_hash of ' . $what . ' is not a crypt hash or *' );
		}
		if ( defined( $entry->{password_hash_secret} ) && !valid_name( $entry->{password_hash_secret} ) ) {
			push( @errors, 'password_hash_secret of ' . $what . ' is not a valid secret name' );
		}
		if ( defined( $entry->{password_update} )
			&& ( ref( $entry->{password_update} ) || !$PASSWORD_UPDATES{ $entry->{password_update} } ) )
		{
			push( @errors, 'password_update of ' . $what . ' is not always or on_create' );
		}
		if ( defined( $entry->{ssh_keys} ) ) {
			if ( ref( $entry->{ssh_keys} ) ne 'ARRAY' ) {
				push( @errors, 'ssh_keys of ' . $what . ' is not a array of authorized_keys lines' );
			} else {
				my $number = 0;
				foreach my $line ( @{ $entry->{ssh_keys} } ) {
					$number++;
					next if defined( _key_match($line) );
					push( @errors, 'ssh_keys of ' . $what . ' line ' . $number . ' is not a key' );
				}
			}
		} ## end if ( defined( $entry->{ssh_keys} ) )
	} ## end foreach my $name ( sort( keys( %{$users} ) ) )

	return @errors;
} ## end sub _users_target_errors

# _key_match
#
# Finds the type and base64 blob of a authorized_keys line.
#
# Args...
#   - line :: The line.
#
# Returns a hash ref with type, the key type, and key, the base64 blob,
# or undef if it is not a key line, such as one with a newline, a unknown
# type, or no blob.
#
# Example...
#   _key_match('from="192.0.2.1" ssh-ed25519 AAAAC3... jdoe');
#   # { type => 'ssh-ed25519', key => 'AAAAC3...' }
sub _key_match {
	my ($line) = @_;

	return undef if !defined($line);
	return undef if ref($line);
	return undef if length($line) > 16384;
	return undef if $line =~ /[\r\n\0]/;

	my $key_line_regex = qr/
		(?:\A|\s)
		(?<type>
			(?:
				ssh-(?:rsa|dss|ed25519)
				|ecdsa-sha2-nistp(?:256|384|521)
				|sk-(?:ssh-ed25519|ecdsa-sha2-nistp256)\@openssh\.com
			)
			(?:-cert-v01\@openssh\.com)?
		)
		\s+
		(?<key>[A-Za-z0-9+\/]+={0,2})
		(?:\s|\z)
	/x;
	if ( $line =~ $key_line_regex ) {
		my $key_type = $LAST_PAREN_MATCH{type};
		my $key_blob = $LAST_PAREN_MATCH{key};
		return { type => $key_type, key => $key_blob };
	}

	return undef;
} ## end sub _key_match

# _valid_account_name
#
# Tells if a user or group name is one agents take.
#
# Args...
#   - name :: The name.
#
# Returns 1 if letters, digits, and _ . -, starting with a letter or _,
# at most 32 long, else 0.
#
# Example...
#   _valid_account_name('jdoe');    # 1
sub _valid_account_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 1 if $name =~ /\A[A-Za-z_][A-Za-z0-9_.\-]{0,31}\z/;
	return 0;
}

# _valid_id
#
# Tells if a UID or GID is a whole number that fits.
#
# Args...
#   - id :: The value.
#
# Returns 1 if it is, else 0.
#
# Example...
#   _valid_id(2001);    # 1
sub _valid_id {
	my ($id) = @_;

	return 0 if !defined($id);
	return 0 if ref($id);
	return 0 if $id !~ /\A[0-9]{1,10}\z/;
	return 0 if $id > 4294967294;
	return 1;
}

# _valid_expire
#
# Tells if a expire value is 'never' or a real YYYY-MM-DD date.
#
# Args...
#   - expire :: The value.
#
# Returns 1 if it is, else 0.
#
# Example...
#   _valid_expire('2027-02-30');    # 0
sub _valid_expire {
	my ($expire) = @_;

	return 0 if !defined($expire);
	return 0 if ref($expire);
	return 1 if $expire eq 'never';
	return 0 if $expire !~ /\A([0-9]{4})-([0-9]{2})-([0-9]{2})\z/;
	my $year  = $1;
	my $month = $2;
	my $day   = $3;
	require Time::Local;
	my $real_date = eval {
		Time::Local::timegm( 0, 0, 0, $day, $month - 1, $year );
		1;
	};
	return 0 if !$real_date;
	return 1;
} ## end sub _valid_expire

# _valid_password_hash
#
# Tells if a password hash is one agents take.
#
# Args...
#   - hash :: The hash.
#
# Returns 1 for a crypt hash such as $6$salt$hash, a traditional DES
# one, or * for none, else 0.
#
# Example...
#   _valid_password_hash('hunter2');    # 0
sub _valid_password_hash {
	my ($hash) = @_;

	return 0 if !defined($hash);
	return 0 if ref($hash);
	return 0 if length($hash) > 1024;
	return 1 if $hash eq '*';
	return 1 if $hash =~ /\A\$[A-Za-z0-9]+\$[^\s:\$][^\s:]*\z/;
	return 1 if $hash =~ /\A[.\/0-9A-Za-z]{13}\z/;
	return 0;
} ## end sub _valid_password_hash

=head2 validate_kernel

Checks a system's C<kernel> var, as described under L</KERNEL>.
Returns a list of what is wrong, empty if it is fine. Agents check it
again.

    my @errors = validate_kernel( { modules => { if_wg => 'loaded' } } );
    # ( 'state of module if_wg "loaded" is not absent, blacklisted, or present' )

=cut

sub validate_kernel {
	my ($kernel) = @_;

	return ('it is not a hash') if ref($kernel) ne 'HASH';

	my @errors;
	foreach my $key ( sort( keys( %{$kernel} ) ) ) {
		next if $key eq 'sysctl' || $key eq 'modules';
		push( @errors, 'unknown key "' . $key . '", only sysctl and modules' );
	}

	my $sysctl = $kernel->{sysctl} // {};
	if ( ref($sysctl) ne 'HASH' ) {
		push( @errors, 'sysctl is not a hash of set and absent' );
		$sysctl = {};
	}
	foreach my $key ( sort( keys( %{$sysctl} ) ) ) {
		next if $key eq 'set' || $key eq 'absent';
		push( @errors, 'sysctl has a unknown key "' . $key . '", only set and absent' );
	}
	my $set = $sysctl->{set} // {};
	if ( ref($set) ne 'HASH' ) {
		push( @errors, 'sysctl set is not a hash of names to values' );
		$set = {};
	}
	foreach my $name ( sort( keys( %{$set} ) ) ) {
		my $value = $set->{$name};
		if ( !_valid_sysctl_name($name) ) {
			push( @errors, 'sysctl name "' . $name . '" is not valid' );
		} elsif ( !defined($value)
			|| ref($value)
			|| length($value) > 4096
			|| $value =~ /[#;\x00-\x08\x0a-\x1f\x7f]/ )
		{
			push( @errors, 'value of sysctl ' . $name . ' must be a string or number without newlines, #, or ;' );
		}
	} ## end foreach my $name ( sort( keys( %{$set} ) ) )
	my $absent = $sysctl->{absent} // [];
	if ( ref($absent) ne 'ARRAY' ) {
		push( @errors, 'sysctl absent is not a array of names' );
		$absent = [];
	}
	foreach my $name ( @{$absent} ) {
		if ( !_valid_sysctl_name($name) ) {
			push( @errors, 'sysctl name "' . ( $name // '' ) . '" is not valid' );
		} elsif ( exists( $set->{$name} ) ) {
			push( @errors, 'sysctl ' . $name . ' is both set and absent' );
		}
	}

	my $modules = $kernel->{modules} // {};
	if ( ref($modules) ne 'HASH' ) {
		push( @errors, 'modules is not a hash of names to states' );
		return @errors;
	}
	foreach my $name ( sort( keys( %{$modules} ) ) ) {
		if ( $name !~ /\A[A-Za-z0-9_][A-Za-z0-9_\-]{0,63}\z/ ) {
			push( @errors, 'module name "' . $name . '" is not valid' );
			next;
		}
		my $wanted = $modules->{$name};
		if ( !defined($wanted) || ref($wanted) || !$MODULE_STATES{$wanted} ) {
			push( @errors,
					  'state of module '
					. $name . ' "'
					. ( $wanted // 'null' )
					. '" is not absent, blacklisted, or present' );
		}
	} ## end foreach my $name ( sort( keys( %{$modules} ) ) )

	return @errors;
} ## end sub validate_kernel

=head2 kernel_drift

Compares the sysctls and modules a system's C<kernel> var wants against
those in an instance's inventory. Returns an array ref of hash refs,
sysctls then modules, each sorted by name, of C<kind>, C<sysctl> or
C<module>, C<name>, C<wanted>, the value or state, C<have>, what the
inventory says, and C<status>, C<ok>, C<drift>, or C<unknown>, with
C<why> for the last two.

A sysctl to set that the inventory does not have is C<unknown>, as the
agent only reports those kept for the next boot and those its
C<globs> of C<kernel.sysctls> in its C<inventory_options> match. Module names are compared with C<->
and C<_> the same.

- kernel :: The C<kernel> var.

- sysctls :: Array ref of the inventory's sysctls, hash refs of
C<name>, C<value>, and C<persisted>.

- modules :: Array ref of the inventory's modules, hash refs of
C<name>, C<loaded>, C<builtin>, C<persisted>, and C<blacklisted>.

- known :: If false, the inventory has no kernel info, such as from a
agent too old to report it, so each is C<unknown>.

    my $drift = kernel_drift( kernel => { sysctl => { set => { 'vm.swappiness' => 10 } } }, sysctls => \@rows,
        modules => \@module_rows, known => 1 );
    # [ { kind => 'sysctl', name => 'vm.swappiness', wanted => '10', have => '60', status => 'drift',
    #     why => 'is 60' } ]

=cut

sub kernel_drift {
	my (%opts) = @_;

	my $normalize = sub {
		my ($value) = @_;
		return undef if !defined($value);
		$value = '' . $value;
		$value =~ s/\A\s+//;
		$value =~ s/\s+\z//;
		$value =~ s/\s+/ /g;
		return $value;
	};
	my %sysctls;
	foreach my $sysctl_row ( @{ $opts{sysctls} // [] } ) {
		next if !defined( $sysctl_row->{name} );
		$sysctls{ $sysctl_row->{name} } = $sysctl_row;
	}
	# Module names are keyed with - as _, as the kernel treats them the same.
	my %modules;
	foreach my $module_row ( @{ $opts{modules} // [] } ) {
		next if !defined( $module_row->{name} );
		my $module_key = $module_row->{name};
		$module_key =~ tr/-/_/;
		$modules{$module_key} = $module_row;
	}
	my $kernel     = $opts{kernel}     // {};
	my $sysctl     = $kernel->{sysctl} // {};
	my $sysctl_set = $sysctl->{set}    // {};

	my @drift;
	my %wanted;
	foreach my $absent_name ( @{ $sysctl->{absent} // [] } ) {
		$wanted{$absent_name} = 'absent';
	}
	foreach my $set_name ( keys( %{$sysctl_set} ) ) {
		$wanted{$set_name} = $normalize->( $sysctl_set->{$set_name} );
	}
	foreach my $name ( sort( keys(%wanted) ) ) {
		my $absent = !exists( $sysctl_set->{$name} );
		my $row    = $sysctls{$name};
		my %item
			= ( kind => 'sysctl', name => $name, wanted => $wanted{$name}, have => '', status => 'ok', why => undef );
		if ( defined($row) ) {
			$item{have} = $row->{value} // '';
		}
		my @why;
		if ( !$opts{known} ) {
			$item{status} = 'unknown';
			$item{why}    = 'no kernel info in the inventory';
		} elsif ($absent) {
			if ( defined($row) && defined( $row->{persisted} ) ) {
				push( @why, 'still kept for the next boot' );
			}
		} elsif ( !defined($row) ) {
			$item{status} = 'unknown';
			$item{why}
				= 'not in the inventory, set it or add it to globs of kernel.sysctls in the agent\'s inventory_options';
		} else {
			if ( ( $normalize->( $row->{value} ) // '' ) ne $wanted{$name} ) {
				push( @why, 'is ' . ( $row->{value} // 'unknown' ) );
			}
			if ( !defined( $row->{persisted} ) ) {
				push( @why, 'not kept for the next boot' );
			} elsif ( $normalize->( $row->{persisted} ) ne $wanted{$name} ) {
				push( @why, 'kept for the next boot as ' . $row->{persisted} );
			}
		} ## end else [ if ( !$opts{known} ) ]
		if ( defined( $why[0] ) ) {
			$item{status} = 'drift';
			$item{why}    = join( ', ', @why );
		}
		push( @drift, \%item );
	} ## end foreach my $name ( sort( keys(%wanted) ) )

	my $wanted_modules = $kernel->{modules} // {};
	foreach my $name ( sort( keys( %{$wanted_modules} ) ) ) {
		my $wanted     = $wanted_modules->{$name};
		my $module_key = $name;
		$module_key =~ tr/-/_/;
		my $row  = $modules{$module_key};
		my %item = (
			kind   => 'module',
			name   => $name,
			wanted => $wanted,
			have   => 'not loaded',
			status => 'ok',
			why    => undef
		);
		my @have;
		if ( defined($row) ) {
			foreach my $flag (qw(loaded builtin persisted blacklisted)) {
				push( @have, $flag ) if $row->{$flag};
			}
			if ( defined( $have[0] ) ) {
				$item{have} = join( ', ', @have );
			}
		}
		my %module_flags;
		foreach my $have_flag (@have) {
			$module_flags{$have_flag} = 1;
		}
		my @why;
		if ( !$opts{known} ) {
			$item{status} = 'unknown';
			$item{why}    = 'no kernel info in the inventory';
			$item{have}   = '';
		} elsif ( $wanted eq 'present' ) {
			push( @why, 'not loaded' ) if !$module_flags{loaded};
			if ( !$module_flags{builtin} && !$module_flags{persisted} ) {
				push( @why, 'not loaded at boot' );
			}
			push( @why, 'blacklisted' ) if $module_flags{blacklisted};
		} else {
			push( @why, 'built into the kernel' ) if $module_flags{builtin};
			if ( $module_flags{loaded} && !$module_flags{builtin} ) {
				push( @why, 'loaded' );
			}
			push( @why, 'loaded at boot' ) if $module_flags{persisted};
			if ( $wanted eq 'blacklisted' && !$module_flags{blacklisted} ) {
				push( @why, 'not blacklisted' );
			}
			if ( $wanted eq 'absent' && $module_flags{blacklisted} ) {
				push( @why, 'blacklisted' );
			}
		} ## end else [ if ( !$opts{known} ) ]
		if ( defined( $why[0] ) ) {
			$item{status} = 'drift';
			$item{why}    = join( ', ', @why );
		}
		push( @drift, \%item );
	} ## end foreach my $name ( sort( keys( %{$wanted_modules...})))

	return \@drift;
} ## end sub kernel_drift

=head2 validate_time

Checks a system's C<time> var, as described under L</TIME>. Returns a
list of what is wrong, empty if it is fine. Agents check it again.

    my @errors = validate_time( { daemon => 'ntpdate' } );
    # ( 'daemon "ntpdate" is not chrony, ntpd, ntpsec, openntpd, or timesyncd' )

=cut

sub validate_time {
	my ($time) = @_;

	return ('it is not a hash') if ref($time) ne 'HASH';

	my @errors;
	foreach my $key ( sort( keys( %{$time} ) ) ) {
		next if $key =~ /\A(?:timezone|rtc_local|daemon|servers|pools)\z/;
		push( @errors, 'unknown key "' . $key . '", only timezone, rtc_local, daemon, servers, and pools' );
	}
	my $zone = $time->{timezone};
	if ( defined($zone)
		&& ( ref($zone) || $zone =~ /\.\./ || $zone !~ m{\A[A-Za-z0-9_+\-]+(?:/[A-Za-z0-9_+\-]+){0,3}\z} ) )
	{
		push( @errors, 'timezone "' . $zone . '" is not a zone name, such as America/Chicago' );
	}
	if ( !System::InvAndConf::Util::is_flag( $time->{rtc_local} ) ) {
		push( @errors, 'rtc_local is not true or false' );
	}
	my $daemon = $time->{daemon};
	if ( defined($daemon) && ( ref($daemon) || $daemon !~ /\A(?:chrony|ntpd|ntpsec|openntpd|timesyncd)\z/ ) ) {
		push( @errors, 'daemon "' . $daemon . '" is not chrony, ntpd, ntpsec, openntpd, or timesyncd' );
	}
	my $host
		= qr/\A[A-Za-z0-9](?:[A-Za-z0-9\-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9\-]{0,61}[A-Za-z0-9])?)*\.?\z/;
	my ( $given, $sources ) = ( 0, 0 );
	foreach my $list (qw(servers pools)) {
		next if !exists( $time->{$list} );
		$given = 1;
		if ( ref( $time->{$list} ) ne 'ARRAY' ) {
			push( @errors, $list . ' is not a array of names' );
			next;
		}
		foreach my $name ( @{ $time->{$list} } ) {
			$sources++;
			next
				if defined($name)
				&& !ref($name)
				&& length($name) <= 253
				&& ( $name =~ $host || $name =~ /\A[0-9A-Fa-f:]+:[0-9A-Fa-f:.]*\z/ );
			push( @errors,
					  ( $list eq 'servers' ? 'server' : 'pool' ) . ' "'
					. ( $name // '' )
					. '" is not a host name or address' );
		} ## end foreach my $name ( @{ $time->{$list} } )
	} ## end foreach my $list (qw(servers pools))
	push( @errors, 'servers and pools are empty, leaving nothing to sync from' ) if $given && !$sources;

	return @errors;
} ## end sub validate_time

=head2 time_conflict

Takes a system's vars. Returns why its C<time> and C<services> vars
conflict, or undef if they do not. They conflict when C<time> sets
C<daemon> while C<services> sets the state of a time daemon's service,
such as C<chronyd>, as each would undo the other. L</time_conflicts>
finds the system a job's instance uses and calls this on its vars.

    time_conflict( { time => { daemon => 'chrony' }, services => { state => { chronyd => 'enabled' } } } );
    # 'time daemon is chrony, but services also sets chronyd, set it in one of them'

=cut

sub time_conflict {
	my ($vars) = @_;

	my $time     = ref( $vars->{time} ) eq 'HASH'     ? $vars->{time}     : {};
	my $services = ref( $vars->{services} ) eq 'HASH' ? $vars->{services} : {};
	return undef if !defined( $time->{daemon} ) || ref( $services->{state} ) ne 'HASH';

	my @set;
	foreach my $service ( sort( keys( %{ $services->{state} } ) ) ) {
		next if !defined( $services->{state}{$service} );
		my $bare = $service;
		$bare =~ s/\.service\z//;
		push( @set, $service ) if $TIME_SERVICES{$bare};
	}
	return undef if !@set;

	return
		  'time daemon is '
		. $time->{daemon}
		. ', but services also sets '
		. join( ', ', @set )
		. ', set it in one of them';
} ## end sub time_conflict

=head2 time_conflicts

Returns why the system an instance uses has conflicting C<time> and
C<services> vars, as L</time_conflict> gives it, for a time_config job,
or a multi job with such a step, or an ensure job setting time up, else
undef. It only finds the system; L</time_conflict> does the comparing.

- values :: The job values, for C<job_type>, C<job_details>, and
C<default_cmdb>.

- instance_id :: The instance's ID.

    my $why = $cmdb->time_conflicts( { job_type => 'time_config' }, 4 );

=cut

sub time_conflicts {
	my ( $self, $values, $instance_id ) = @_;

	my $job_type = $values->{job_type} // '';
	my $sets     = $job_type eq 'time_config';
	if ( $job_type eq 'multi' ) {
		$sets = grep { $_ eq 'time_config' } _step_types( $values->{job_details} );
	} elsif ( $job_type eq 'ensure' ) {
		$sets = grep { $_ eq 'time' } @{ $self->_ensure_order( $values->{job_details} ) };
	}
	return undef if !$sets;

	my $system = $self->system_for( $instance_id, $values->{default_cmdb} );
	return undef if !defined($system);

	return time_conflict( $system->vars );
} ## end sub time_conflicts

=head2 outside_file_paths

Returns the paths of the files the system an instance uses declares
that its agent would refuse, as its C<file_paths> do not cover them,
going by what it last reported in C<agent_settings>, for a files_deploy
job, or a multi job with such a step, or an ensure job deploying files.
Returns a empty list otherwise, or when not known, such as for a agent
that has not reported its settings or files that do not build.

- values :: The job values, for C<job_type>, C<job_details>, and
C<default_cmdb>.

- instance_id :: The instance's ID.

    my @paths = $cmdb->outside_file_paths( { job_type => 'files_deploy' }, 4 );    # ( '/etc/ssh/sshd_config' )

=cut

sub outside_file_paths {
	my ( $self, $values, $instance_id ) = @_;

	my $job_type = $values->{job_type} // '';
	my $deploys  = $job_type eq 'files_deploy';
	if ( $job_type eq 'multi' ) {
		$deploys = grep { $_ eq 'files_deploy' } _step_types( $values->{job_details} );
	} elsif ( $job_type eq 'ensure' ) {
		$deploys = grep { $_ eq 'files' } @{ $self->_ensure_order( $values->{job_details} ) };
	}
	return () if !$deploys;

	my $settings
		= $self->{schema}->resultset('InvAreaAgentSettings')
		->search( { instance_id => $instance_id, present => 1 }, { columns => [ 'id', 'file_paths' ] } )
		->first;
	return () if !defined($settings) || ref( $settings->file_paths ) ne 'ARRAY';
	my $system = $self->system_for( $instance_id, $values->{default_cmdb} );
	return () if !defined($system);
	my $vars = $system->vars;
	return () if ref($vars) ne 'HASH' || ref( $vars->{files} ) ne 'HASH' || !%{ $vars->{files} };

	require Monitoring::Sneck::DangerNoodle::ManagedFiles;
	my $files = Monitoring::Sneck::DangerNoodle::ManagedFiles->new(
		schema => $self->{schema},
		config => $self->{config}
	);
	my $deploy = eval { $files->build_deploy( vars => $vars, instance => $files->instance_vars($instance_id) ) };
	return () if !defined($deploy);

	return Monitoring::Sneck::DangerNoodle::ManagedFiles::outside_file_paths( $deploy->{files}, $settings->file_paths );
} ## end sub outside_file_paths

=head2 time_drift

Compares what a system's C<time> var wants against an instance's time
inventory. Returns an array ref of hash refs, of C<kind>, C<time_zone>,
C<time_rtc>, C<time_daemon>, or C<time_server>, C<name>, C<wanted>,
C<have>, and C<status>, C<ok>, C<drift>, or C<unknown>, with C<why> for
the last two. Whether it is in sync is left to monitoring.

Given servers or pools, those configured but not wanted are drift too,
as the daemon's sources are made exactly those.

- time :: The C<time> var.

- have :: Hash ref of the inventory's time row, C<timezone>,
C<rtc_local>, C<daemon>, and C<others>, or undef.

- servers :: Array ref of the inventory's time servers, hash refs of
C<name>, C<kind>, and C<configured>.

    my $drift = time_drift( time => { timezone => 'UTC' }, have => { timezone => 'America/Chicago' }, servers => [] );
    # [ { kind => 'time_zone', name => 'timezone', wanted => 'UTC', have => 'America/Chicago', status => 'drift',
    #     why => 'is America/Chicago' } ]

=cut

sub time_drift {
	my (%opts) = @_;

	my $time  = $opts{time} // {};
	my $known = defined( $opts{have} ) ? 1 : 0;
	my $have  = $opts{have} // {};
	my @drift;
	my $add = sub {
		my ( $kind, $name, $wanted, $had, $why ) = @_;
		my $status = defined($why) ? 'drift' : 'ok';
		( $status, $had, $why ) = ( 'unknown', '', 'no time info in the inventory' ) if !$known;
		push( @drift,
			{ kind => $kind, name => $name, wanted => $wanted, have => $had, status => $status, why => $why } );
	};

	if ( defined( $time->{timezone} ) ) {
		my $zone = $have->{timezone} // 'unknown';
		$add->( 'time_zone', 'timezone', $time->{timezone}, $zone, $zone eq $time->{timezone} ? undef : 'is ' . $zone );
	}
	if ( defined( $time->{rtc_local} ) ) {
		my $wanted = $time->{rtc_local} ? 'local' : 'UTC';
		my $had    = !defined( $have->{rtc_local} ) ? 'unknown' : $have->{rtc_local} ? 'local' : 'UTC';
		$add->( 'time_rtc', 'rtc_local', $wanted, $had, $had eq $wanted ? undef : 'is ' . $had );
	}
	if ( defined( $time->{daemon} ) ) {
		my $daemon = $have->{daemon} // 'none';
		my @why;
		push( @why, 'is ' . $daemon )                          if $daemon ne $time->{daemon};
		push( @why, 'others running too, ' . $have->{others} ) if defined( $have->{others} ) && $have->{others} ne '';
		$add->( 'time_daemon', 'daemon', $time->{daemon}, $daemon, @why ? join( ', ', @why ) : undef );
	}

	if ( exists( $time->{servers} ) || exists( $time->{pools} ) ) {
		# timesyncd does not tell pools from servers.
		my $kinds_count = ( $have->{daemon} // '' ) ne 'timesyncd';
		my %wanted;
		$wanted{$_} = 'server' foreach @{ $time->{servers} // [] };
		$wanted{$_} = 'pool'   foreach @{ $time->{pools}   // [] };
		my %configured;
		foreach my $row ( @{ $opts{servers} // [] } ) {
			next if !$row->{configured} || !defined( $row->{name} );
			next if ( $row->{kind} // '' ) =~ /\A(?:fallback|dhcp|refclock)\z/;
			$configured{ $row->{name} } = $row->{kind} // 'server';
		}
		foreach my $name ( sort( keys(%wanted), grep { !exists( $wanted{$_} ) } keys(%configured) ) ) {
			my $want = $wanted{$name};
			my $had  = $configured{$name};
			my $why;
			if ( !defined($want) ) {
				$why = 'configured, but not wanted';
			} elsif ( !defined($had) ) {
				$why = 'not configured';
			} elsif ( $kinds_count && $had ne $want ) {
				$why = 'configured as a ' . $had;
			}
			$add->( 'time_server', $name, $want // 'absent', $had // 'not configured', $why );
		} ## end foreach my $name ( sort( keys(%wanted), grep { ...}))
	} ## end if ( exists( $time->{servers} ) || exists(...))

	return \@drift;
} ## end sub time_drift

=head2 validate_locale

Checks a system's C<locale> var, as described under L</LOCALE>. Returns
a list of what is wrong, empty if it is fine. Agents check it again.

    my @errors = validate_locale( { default => { LC_ALL => 'C' } } );
    # ( 'default can not set LC_ALL, as it overrides the rest' )

=cut

sub validate_locale {
	my ($locale) = @_;

	return ('it is not a hash') if ref($locale) ne 'HASH';

	my @errors;
	foreach my $key ( sort( keys( %{$locale} ) ) ) {
		next if $key =~ /\A(?:default|available|remove|available_exact|exclude_jails)\z/;
		push( @errors,
			'unknown key "' . $key . '", only default, available, remove, available_exact, and exclude_jails' );
	}

	my $default = $locale->{default};
	my %default_uses;
	if ( defined($default) && ref($default) ne 'HASH' ) {
		push( @errors, 'default is not a hash of LANG, LC_*, and LANGUAGE to locales' );
	} elsif ( defined($default) ) {
		foreach my $name ( sort( keys( %{$default} ) ) ) {
			my $value = $default->{$name};
			if ( $name eq 'LC_ALL' ) {
				push( @errors, 'default can not set LC_ALL, as it overrides the rest' );
			} elsif ( !$LOCALE_VARS{$name} ) {
				push( @errors, 'default "' . $name . '" is not LANG, LANGUAGE, or a LC_ category' );
			} elsif ( $name eq 'LANGUAGE' ) {
				if (  !defined($value)
					|| ref($value)
					|| length($value) > 200
					|| $value !~ /\A[A-Za-z0-9_.@\-]+(?::[A-Za-z0-9_.@\-]+)*\z/ )
				{
					push( @errors,
							  'default LANGUAGE "'
							. ( $value // '' )
							. '" is not a list of languages, such as en_US:en' );
				} ## end if ( !defined($value) || ref($value) || length...)
			} elsif ( !valid_locale_name($value) ) {
				push( @errors,
					'default ' . $name . ' "' . ( $value // '' ) . '" is not a locale name, such as en_US.UTF-8' );
			} else {
				$default_uses{ locale_key($value) } = 1;
			}
		} ## end foreach my $name ( sort( keys( %{$default} ) ) )
	} ## end elsif ( defined($default) )

	my %listed;
	foreach my $list (qw(available remove)) {
		next if !exists( $locale->{$list} );
		if ( ref( $locale->{$list} ) ne 'ARRAY' ) {
			push( @errors, $list . ' is not a array of locale names' );
			next;
		}
		my %seen;
		foreach my $name ( @{ $locale->{$list} } ) {
			if ( !valid_locale_name($name) ) {
				push( @errors, $list . ' "' . ( $name // '' ) . '" is not a locale name, such as en_US.UTF-8' );
				next;
			}
			my $key = locale_key($name);
			if ( $seen{$key}++ ) {
				push( @errors, $list . ' lists ' . $name . ' twice' );
				next;
			}
			if ( $list eq 'remove' ) {
				if ( locale_builtin($name) ) {
					push( @errors, 'remove can not remove ' . $name . ', as libc always has it' );
				} elsif ( $default_uses{$key} ) {
					push( @errors, 'remove lists ' . $name . ', which default uses' );
				} elsif ( $listed{$key} ) {
					push( @errors, $name . ' is in both available and remove' );
				}
			}
			$listed{$key} = 1;
		} ## end foreach my $name ( @{ $locale->{$list} } )
	} ## end foreach my $list (qw(available remove))

	if ( !System::InvAndConf::Util::is_flag( $locale->{available_exact} ) ) {
		push( @errors, 'available_exact is not true or false' );
	} elsif ( $locale->{available_exact} && ref( $locale->{remove} ) eq 'ARRAY' && @{ $locale->{remove} } ) {
		push( @errors, 'remove can not be used with available_exact, which removes all not in available' );
	}

	if ( exists( $locale->{exclude_jails} ) ) {
		my $exclude = $locale->{exclude_jails};
		if ( ref($exclude) ne 'ARRAY' ) {
			push( @errors, 'exclude_jails is not a array of jail names, or "*" for all' );
		} else {
			foreach my $jail ( @{$exclude} ) {
				next if defined($jail) && !ref($jail) && $jail eq '*';
				push( @errors, 'exclude_jails "' . ( $jail // '' ) . '" is not a jail name' )
					if !Monitoring::Sneck::DangerNoodle::Jobs::valid_jail_name($jail);
			}
		}
	} ## end if ( exists( $locale->{exclude_jails} ) )

	return @errors;
} ## end sub validate_locale

=head2 valid_locale_name

Returns 1 if a value is a locale name,
C<language[_Script][_TERRITORY][.codeset][@modifier]>, such as
C<en_US.UTF-8> or C<sr_RS@latin>, or C<C> or C<POSIX>, else 0.

    valid_locale_name('ca_ES.UTF-8@valencia');    # 1

=cut

sub valid_locale_name {
	my ($name) = @_;

	return 0 if !defined($name) || ref($name) || length($name) > 100;
	return 1 if $name =~ /\A(?:C|POSIX)(?:\.[A-Za-z0-9][A-Za-z0-9\-]*)?\z/;

	return $name
		=~ /\A[a-z]{2,3}(?:_[A-Z][a-z]{3})?(?:_[A-Z]{2}|_[0-9]{3})?(?:\.[A-Za-z0-9][A-Za-z0-9\-]*)?(?:@[A-Za-z0-9]+)?\z/
		? 1
		: 0;
} ## end sub valid_locale_name

=head2 locale_key

Returns what locale names are compared by, the codeset lower cased with
only letters and digits kept, as glibc's C<locale -a> lists them.

    locale_key('en_US.UTF-8');    # 'en_US.utf8'

=cut

sub locale_key {
	my ($name) = @_;

	return ''    if !defined($name);
	return $name if $name !~ /\A([^.@]+)\.([^@]+)(@.+)?\z/;
	my ( $base, $codeset, $modifier ) = ( $1, $2, $3 // '' );
	$codeset = lc($codeset);
	$codeset =~ s/[^a-z0-9]//g;

	return $base . '.' . $codeset . $modifier;
} ## end sub locale_key

=head2 locale_builtin

Returns 1 if a locale is one libc always has, C<C>, C<POSIX>, or
C<C.UTF-8>, else 0.

    locale_builtin('C.utf8');    # 1

=cut

sub locale_builtin {
	my ($name) = @_;

	my $key = locale_key($name);

	return ( $key eq 'C' || $key eq 'POSIX' || $key eq 'C.utf8' ) ? 1 : 0;
}

=head2 locale_drift

Compares what a system's C<locale> var wants against the locale
inventory of an instance and its jails. Returns an array ref of hash
refs, of C<kind>, C<locale_default> or C<locale_available>, C<name>,
C<wanted>, C<have>, and C<status>, C<ok>, C<drift>, or C<unknown>, with
C<why> for the last two. A jail's names start with C<jail/NAME|>.

- default :: Each variable given or set, as the default is exact. One
not wanted has a C<wanted> of C<absent>.

- available :: Each locale given, C<C>, C<POSIX>, and C<C.UTF-8> always
being there, and with C<any_name>, every one, as musl takes any name.

- remove :: Each locale given, C<wanted> being C<absent>.

- available_exact :: One row, C<others>, of those there but not in
C<available> or used by the default, the first few named.

Takes...

- locale :: The C<locale> var.

- targets :: Array ref of hash refs of C<label>, C<''> for the host or
C<jail/NAME>, C<have>, the inventory's locale row, a hash ref of
C<vars>, or undef if there is none, and C<locales>, a array ref of the
names there, or undef if not known.

- any_name :: True if any name is a locale there, as on Alpine.

    my $drift = locale_drift(
        locale  => { default => { LANG => 'en_US.UTF-8' } },
        targets => [ { label => '', have => { vars => { LANG => 'C.UTF-8' } }, locales => [ 'C', 'en_US.UTF-8' ] } ],
    );
    # [ { kind => 'locale_default', name => 'LANG', wanted => 'en_US.UTF-8', have => 'C.UTF-8', status => 'drift',
    #     why => 'is C.UTF-8' } ]

=cut

sub locale_drift {
	my (%opts) = @_;

	my $locale = $opts{locale} // {};
	my @drift;
	foreach my $target ( @{ $opts{targets} // [] } ) {
		my $prefix = ( $target->{label} // '' ) eq '' ? '' : $target->{label} . '|';
		my $add    = sub {
			my ( $kind, $name, $wanted, $had, $why, $status ) = @_;
			$status //= defined($why) ? 'drift' : 'ok';
			push(
				@drift,
				{
					kind   => $kind,
					name   => $prefix . $name,
					wanted => $wanted,
					have   => $had,
					status => $status,
					why    => $why
				}
			);
		}; ## end $add = sub

		if ( ref( $locale->{default} ) eq 'HASH' ) {
			my $wanted = $locale->{default};
			if ( !defined( $target->{have} ) ) {
				$add->( 'locale_default', $_, $wanted->{$_}, '', 'no locale info in the inventory', 'unknown' )
					foreach grep { exists( $wanted->{$_} ) } @LOCALE_VARS;
			} else {
				my $vars = $target->{have}{vars} // {};
				foreach my $name ( grep { exists( $wanted->{$_} ) || exists( $vars->{$_} ) } @LOCALE_VARS ) {
					my $want = $wanted->{$name};
					my $had  = $vars->{$name};
					my $why;
					if ( !defined($want) ) {
						$why = 'set, but not wanted';
					} elsif ( !defined($had) ) {
						$why = 'not set';
					} elsif ( $name eq 'LANGUAGE' ? $had ne $want : locale_key($had) ne locale_key($want) ) {
						$why = 'is ' . $had;
					}
					$add->( 'locale_default', $name, $want // 'absent', $had // 'not set', $why );
				} ## end foreach my $name ( grep { exists( $wanted->{$_}...)})
			} ## end else [ if ( !defined( $target->{have} ) ) ]
		} ## end if ( ref( $locale->{default} ) eq 'HASH' )

		my $sets_locales = exists( $locale->{available} ) || exists( $locale->{remove} ) || $locale->{available_exact};
		next if !$sets_locales;
		if ( !defined( $target->{locales} ) ) {
			$add->(
				'locale_available', $_, 'present', '', 'which locales are there is not in the inventory', 'unknown'
			) foreach @{ $locale->{available} // [] };
			$add->( 'locale_available', $_, 'absent', '', 'which locales are there is not in the inventory', 'unknown' )
				foreach @{ $locale->{remove} // [] };
			next;
		}
		my %there = map { locale_key($_) => $_ } @{ $target->{locales} };
		foreach my $name ( @{ $locale->{available} // [] } ) {
			my $present = $opts{any_name} || locale_builtin($name) || $there{ locale_key($name) };
			$add->(
				'locale_available', $name, 'present',
				$present ? 'present' : 'absent',
				$present ? undef     : 'not there'
			);
		}
		foreach my $name ( @{ $locale->{remove} // [] } ) {
			my $present = $there{ locale_key($name) };
			$add->( 'locale_available', $name, 'absent', $present ? 'present' : 'absent', $present ? 'there' : undef );
		}
		next if !$locale->{available_exact};

		my %keep         = map { locale_key($_) => 1 } @{ $locale->{available} // [] };
		my $default_vars = ref( $locale->{default} ) eq 'HASH' ? $locale->{default} : $target->{have}{vars} // {};
		$keep{ locale_key( $default_vars->{$_} ) } = 1 foreach grep { $_ ne 'LANGUAGE' } keys( %{$default_vars} );
		my @others = sort( grep { !$keep{ locale_key($_) } && !locale_builtin($_) } values(%there) );
		my $have   = @others ? _first_names(@others) : 'none';
		$add->( 'locale_available', 'others', 'none', $have, @others ? 'not in available' : undef );
	} ## end foreach my $target ( @{ $opts{targets} // [] } )

	return \@drift;
} ## end sub locale_drift

# _first_names
#
# Lists names for a drift row, the first five then how many more.
#
# Args...
#   - names :: The names.
#
# Returns them comma separated, after five saying how many more.
#
# Example...
#   _first_names(qw(a b c d e f g));    # 'a, b, c, d, e, and 2 more'
sub _first_names {
	my (@names) = @_;

	return join( ', ', @names ) if @names <= 5;

	return join( ', ', @names[ 0 .. 4 ] ) . ', and ' . ( @names - 5 ) . ' more';
}

=head2 validate_shares

Checks a system's C<shares> var, as described under L</SHARES>. Returns
a list of what is wrong, empty if it is fine. Agents check it again,
along with what depends on the OS.

    my @errors = validate_shares( { nfs => { srv => { clients => { '*' => ['ro'] } } } } );
    # ( 'nfs path "srv" is not a absolute path without whitespace, quotes, \, or #' )

=cut

sub validate_shares {
	my ($shares) = @_;

	return ('it is not a hash') if ref($shares) ne 'HASH';

	my $path_ok = sub {
		my ($path) = @_;
		return 0 if !defined($path) || ref($path);
		return 0 if $path !~ m{\A/[^\s"'\\#\x00-\x1f\x7f]{0,1023}\z};
		return $path =~ m{(?:\A|/)\.\.(?:/|\z)} ? 0 : 1;
	};
	my $share_name_ok = sub {
		my ($name) = @_;
		return 0 if !defined($name) || ref($name);
		return 0 if $name !~ m{\A[^\[\]\\/:*?"<>|=+;,\x00-\x1f\x7f]{1,80}\z};
		return ( $name =~ /\A\s|\s\z/ || lc($name) eq 'global' ) ? 0 : 1;
	};
	my $smb_option = sub {
		my ( $where, $name, $value ) = @_;
		my $normal = lc($name);
		$normal =~ s/\s+/ /g;
		return ( $where . ' option "' . $name . '" is not lower case letters, digits, spaces, :, _, or -' )
			if $normal ne $name || $name !~ /\A[a-z0-9][a-z0-9 :_\-]{0,127}\z/;
		return ( $where . ' ' . $name . ' is not taken, as it pulls in files that are not managed' )
			if $SMB_REFUSED_OPTIONS{$name};
		return ( $where . ' ' . $name . ' is not a string, number, or true or false' )
			if !defined($value) || ( ref($value) && !JSON::is_bool($value) );
		return ( $where . ' ' . $name . ' may not have control characters, such as newlines' )
			if !ref($value) && ( "$value" =~ /[\x00-\x1f\x7f]/ || length("$value") > 4096 );
		return ();
	}; ## end $smb_option = sub

	my @errors;
	foreach my $key ( sort( keys( %{$shares} ) ) ) {
		next if $key =~ /\A(?:nfs|smb|smb_global|absent|whole_nfs|whole_smb)\z/;
		push( @errors, 'unknown key "' . $key . '", only nfs, smb, smb_global, absent, whole_nfs, and whole_smb' );
	}
	foreach my $whole (qw(nfs smb)) {
		my $value = $shares->{ 'whole_' . $whole };
		next if !defined($value);
		if ( !System::InvAndConf::Util::is_flag($value) ) {
			push( @errors, 'whole_' . $whole . ' is not true or false' );
		} elsif ( $value && !exists( $shares->{$whole} ) ) {
			push( @errors,
				'whole_' . $whole . ' needs ' . $whole . ', even if empty, as it removes what is not listed' );
		}
	} ## end foreach my $whole (qw(nfs smb))

	my $absent = $shares->{absent} // {};
	if ( ref($absent) ne 'HASH' ) {
		push( @errors, 'absent is not a hash of nfs and smb' );
		$absent = {};
	}
	foreach my $key ( sort( keys( %{$absent} ) ) ) {
		next if $key eq 'nfs' || $key eq 'smb';
		push( @errors, 'absent has a unknown key "' . $key . '", only nfs and smb' );
	}
	my %absent_lists;
	foreach my $key (qw(nfs smb)) {
		next if !defined( $absent->{$key} );
		if ( ref( $absent->{$key} ) ne 'ARRAY' ) {
			push( @errors, 'absent ' . $key . ' is not a array' );
			next;
		}
		$absent_lists{$key} = $absent->{$key};
	}

	my $nfs = $shares->{nfs};
	if ( defined($nfs) && ref($nfs) ne 'HASH' ) {
		push( @errors, 'nfs is not a hash of paths' );
		$nfs = undef;
	}
	foreach my $name ( sort( keys( %{ $nfs // {} } ) ) ) {
		my $export = $nfs->{$name};
		if ( $name ne 'V4:' && !$path_ok->($name) ) {
			push( @errors, 'nfs path "' . $name . '" is not a absolute path without whitespace, quotes, \, or #' );
		}
		if ( ref($export) ne 'HASH' ) {
			push( @errors, 'nfs ' . $name . ' is not a hash of clients' );
			next;
		}
		foreach my $key ( sort( keys( %{$export} ) ) ) {
			next if $key eq 'clients' || ( $key eq 'path' && $name eq 'V4:' );
			push( @errors,
					  'nfs '
					. $name
					. ' has a unknown key "'
					. $key
					. '", only clients'
					. ( $name eq 'V4:' ? ' and path' : '' ) );
		} ## end foreach my $key ( sort( keys( %{$export} ) ) )
		push( @errors, 'nfs V4: needs a path, the NFSv4 root' ) if $name eq 'V4:' && !$path_ok->( $export->{path} );
		my $clients = $export->{clients};
		if ( ref($clients) ne 'HASH' || !%{$clients} ) {
			push( @errors, 'nfs ' . $name . ' clients is not a hash of clients to options, with at least one' );
			next;
		}
		foreach my $client ( sort( keys( %{$clients} ) ) ) {
			# no leading -, as the agent refuses it, so it can not be taken for an option
			if ( $client !~ m{\A(?:\*|@?[A-Za-z0-9_.*?:][A-Za-z0-9_.*?:\-]{0,252}(?:/[0-9]{1,3})?)\z} ) {
				push( @errors,
					'nfs ' . $name . ' client "' . $client . '" is not a host, netgroup, network as CIDR, or *' );
				next;
			}
			if ( ref( $clients->{$client} ) ne 'ARRAY' ) {
				push( @errors, 'nfs ' . $name . ' ' . $client . ' options is not a array' );
				next;
			}
			foreach my $option ( @{ $clients->{$client} } ) {
				next
					if defined($option)
					&& !ref($option)
					&& $option =~ m{\A[A-Za-z0-9_.:=/@+][A-Za-z0-9_.:=/@+\-]{0,255}\z};
				push( @errors, 'nfs ' . $name . ' ' . $client . ' option "' . ( $option // '' ) . '" is not valid' );
			}
		} ## end foreach my $client ( sort( keys( %{$clients} ) ...))
	} ## end foreach my $name ( sort( keys( %{ $nfs // {} } ...)))
	foreach my $name ( @{ $absent_lists{nfs} // [] } ) {
		if ( !$path_ok->($name) ) {
			push( @errors, 'absent nfs path "' . ( $name // '' ) . '" is not valid' );
		} elsif ( defined($nfs) && exists( $nfs->{$name} ) ) {
			push( @errors, 'nfs ' . $name . ' is both listed and absent' );
		}
	}

	my $smb = $shares->{smb};
	if ( defined($smb) && ref($smb) ne 'HASH' ) {
		push( @errors, 'smb is not a hash of share names' );
		$smb = undef;
	}
	foreach my $name ( sort( keys( %{ $smb // {} } ) ) ) {
		my $share = $smb->{$name};
		push( @errors, 'smb share name "' . $name . '" is not valid' ) if !$share_name_ok->($name);
		if ( ref($share) ne 'HASH' ) {
			push( @errors, 'smb ' . $name . ' is not a hash of path and options' );
			next;
		}
		foreach my $key ( sort( keys( %{$share} ) ) ) {
			next if $key eq 'path' || $key eq 'options';
			push( @errors, 'smb ' . $name . ' has a unknown key "' . $key . '", only path and options' );
		}
		if ( defined( $share->{path} ) ) {
			push( @errors, 'smb ' . $name . ' path is not a absolute path without whitespace, quotes, \, or #' )
				if !$path_ok->( $share->{path} );
		} elsif ( lc($name) ne 'homes' && lc($name) ne 'printers' ) {
			push( @errors, 'smb ' . $name . ' needs a path' );
		}
		my $options = $share->{options} // {};
		if ( ref($options) ne 'HASH' ) {
			push( @errors, 'smb ' . $name . ' options is not a hash' );
			next;
		}
		foreach my $option ( sort( keys( %{$options} ) ) ) {
			if ( lc($option) eq 'path' ) {
				push( @errors, 'smb ' . $name . ' option path is set via path' );
				next;
			}
			push( @errors, $smb_option->( 'smb ' . $name, $option, $options->{$option} ) );
		}
	} ## end foreach my $name ( sort( keys( %{ $smb // {} } ...)))
	my %listed = map { lc($_) => 1 } keys( %{ $smb // {} } );
	foreach my $name ( @{ $absent_lists{smb} // [] } ) {
		if ( !$share_name_ok->($name) ) {
			push( @errors, 'absent smb share "' . ( $name // '' ) . '" is not valid' );
		} elsif ( $listed{ lc($name) } ) {
			push( @errors, 'smb ' . $name . ' is both listed and absent' );
		}
	}

	if ( defined( $shares->{smb_global} ) ) {
		if ( ref( $shares->{smb_global} ) ne 'HASH' ) {
			push( @errors, 'smb_global is not a hash of settings to values' );
		} else {
			foreach my $name ( sort( keys( %{ $shares->{smb_global} } ) ) ) {
				push( @errors, $smb_option->( 'smb_global', $name, $shares->{smb_global}{$name} ) );
			}
		}
	}

	return @errors;
} ## end sub validate_shares

=head2 shares_drift

Compares what a system's C<shares> var wants against an instance's share
inventory. Returns an array ref of hash refs, NFS clients, then NFS paths
taken out, then Samba shares and their options, then C<[global]>
settings, of C<kind>, C<share_client>, C<share_nfs>, C<share_smb>, or
C<share_smb_global>, C<name>, C<wanted>, C<have>, and C<status>, C<ok>,
C<drift>, or C<unknown>, with C<why> for all but C<ok>.

For NFS, each client of each path is compared with its options. A
client in C</etc/exports> of a path the var lists, or of any path with
C<whole_nfs>, but not wanted, is drift. Those from other files, ZFS, or
C<exportfs> are left out, as share_config does not change them.

For Samba, each share's path and options, and each C<[global]> setting,
are compared with what C<testparm -s> gave. It leaves out options at
their default, so one wanted but not there is C<unknown>. True and false
values match however they are spelled. With C<whole_smb>, a share from
C<testparm> not wanted is drift.

Takes:

- shares :: The C<shares> var.

- items :: Array ref of the inventory's shares, hash refs of
C<protocol>, C<name>, C<path>, C<source>, and C<raw>.

- clients :: Array ref of the inventory's share clients, hash refs of
C<protocol>, C<name>, C<client>, C<options>, and C<source>.

- settings :: Array ref of the inventory's share settings, hash refs of
C<protocol>, C<name>, and C<value>.

- known :: If false, the instance has no inventory, so each is
C<unknown>.

    my $drift = shares_drift( shares => { nfs => { '/srv' => { clients => { '*' => ['ro'] } } } },
        items => [], clients => [], settings => [], known => 1 );
    # [ { kind => 'share_client', name => '/srv *', wanted => 'ro', have => 'not exported', status => 'drift',
    #     why => 'not exported' } ]

=cut

sub shares_drift {
	my (%opts) = @_;

	my $shares = $opts{shares} // {};
	my @drift;
	my $add = sub {
		my ( $kind, $name, $wanted, $have, $status, $why ) = @_;
		( $status, $have, $why ) = ( 'unknown', '', 'no inventory' ) if !$opts{known};
		push( @drift,
			{ kind => $kind, name => $name, wanted => $wanted, have => $have, status => $status, why => $why } );
	};
	my $bool = sub {
		my ($value) = @_;
		return undef                                  if !defined($value);
		return $1 =~ /\A(?:yes|true|1|on)\z/i ? 1 : 0 if "$value" =~ /\A\s*(yes|no|true|false|1|0|on|off)\s*\z/i;
		return undef;
	};
	my $same = sub {
		my ( $want, $have ) = @_;
		return 0 if !defined($have);
		my ( $want_bool, $have_bool ) = ( $bool->($want), $bool->($have) );
		return $want_bool == $have_bool if defined($want_bool) && defined($have_bool);
		return $want eq $have;
	};
	my $smb_value = sub {
		my ($value) = @_;
		return ( $value ? 'yes' : 'no' ) if JSON::is_bool($value);
		return '' . $value;
	};

	# NFS, clients by path, then client.
	my %clients;
	foreach my $row ( @{ $opts{clients} // [] } ) {
		next if ( $row->{protocol} // '' ) ne 'nfs';
		$clients{ $row->{name} // '' }{ $row->{client} // '' } = $row;
	}
	my $nfs = $shares->{nfs} // {};
	my %wanted_paths;
	foreach my $name ( sort( keys( %{$nfs} ) ) ) {
		$wanted_paths{$name} = 1;
		my $wanted = $nfs->{$name}{clients} // {};
		foreach my $client ( sort( keys( %{$wanted} ) ) ) {
			my $want = join( ',', @{ $wanted->{$client} // [] } );
			my $row  = $clients{$name}{$client};
			if ( !defined($row) ) {
				$add->( 'share_client', $name . ' ' . $client, $want, 'not exported', 'drift', 'not exported' );
			} elsif ( ( $row->{options} // '' ) ne $want ) {
				$add->(
					'share_client', $name . ' ' . $client,
					$want,          $row->{options} // '',
					'drift', 'exported with ' . ( ( $row->{options} // '' ) eq '' ? 'no options' : $row->{options} )
				);
			} else {
				$add->( 'share_client', $name . ' ' . $client, $want, $row->{options} // '', 'ok', undef );
			}
		} ## end foreach my $client ( sort( keys( %{$wanted} ) ))
	} ## end foreach my $name ( sort( keys( %{$nfs} ) ) )
	foreach my $name ( sort( keys(%clients) ) ) {
		next if !$wanted_paths{$name} && !$shares->{whole_nfs};
		foreach my $client ( sort( keys( %{ $clients{$name} } ) ) ) {
			my $row = $clients{$name}{$client};
			next if ( $row->{source} // '' ) !~ m{\A/etc/exports:};
			next if exists( ( $nfs->{$name}{clients} // {} )->{$client} );
			$add->(
				'share_client', $name . ' ' . $client,
				'absent',       $row->{options} // '',
				'drift',        'exported, but not wanted'
			);
		} ## end foreach my $client ( sort( keys( %{ $clients{$name...}})))
	} ## end foreach my $name ( sort( keys(%clients) ) )
	foreach my $name ( sort( @{ ( $shares->{absent} // {} )->{nfs} // [] } ) ) {
		my @rows = values( %{ $clients{$name} // {} } );
		$add->(
			'share_nfs', $name, 'absent',
			@rows ? 'exported to ' . join( ', ', sort( map { $_->{client} } @rows ) ) : 'not exported',
			@rows ? ( 'drift', 'still exported' )                                     : ( 'ok', undef )
		);
	}

	# Samba, shares by lower cased name.
	my %smb_items;
	foreach my $item ( @{ $opts{items} // [] } ) {
		next if ( $item->{protocol} // '' ) ne 'smb';
		$smb_items{ lc( $item->{name} // '' ) } = $item;
	}
	my $smb = $shares->{smb} // {};
	foreach my $name ( sort( keys( %{$smb} ) ) ) {
		my $item  = $smb_items{ lc($name) };
		my $share = $smb->{$name};
		if ( !defined($item) ) {
			$add->( 'share_smb', $name, $share->{path} // 'shared', 'not shared', 'drift', 'not shared' );
			next;
		}
		if ( defined( $share->{path} ) ) {
			my $have = $item->{path} // '';
			$add->(
				'share_smb', $name, $share->{path}, $have,
				$have eq $share->{path}
				? ( 'ok', undef )
				: ( 'drift', 'shares ' . ( $have eq '' ? 'no path' : $have ) )
			);
		}
		my $have_options = ref( $item->{raw} ) eq 'HASH' ? $item->{raw}{options} // {} : {};
		foreach my $option ( sort( keys( %{ $share->{options} // {} } ) ) ) {
			my $want = $smb_value->( $share->{options}{$option} );
			my $have = $have_options->{$option};
			if ( !defined($have) ) {
				$add->(
					'share_smb', $name . ' ' . $option,
					$want, 'not set', 'unknown', 'not in testparm, which leaves out defaults'
				);
			} elsif ( $same->( $want, $have ) ) {
				$add->( 'share_smb', $name . ' ' . $option, $want, $have, 'ok', undef );
			} else {
				$add->( 'share_smb', $name . ' ' . $option, $want, $have, 'drift', 'is ' . $have );
			}
		} ## end foreach my $option ( sort( keys( %{ $share->{options...}})))
	} ## end foreach my $name ( sort( keys( %{$smb} ) ) )
	my %smb_wanted = map { lc($_) => 1 } keys( %{$smb} );
	if ( $shares->{whole_smb} ) {
		foreach my $name ( sort( keys(%smb_items) ) ) {
			my $item = $smb_items{$name};
			next if $smb_wanted{$name} || ( $item->{source} // '' ) ne 'testparm';
			$add->( 'share_smb', $item->{name}, 'absent', $item->{path} // 'shared', 'drift',
				'shared, but not wanted' );
		}
	}
	foreach my $name ( sort( @{ ( $shares->{absent} // {} )->{smb} // [] } ) ) {
		my $item = $smb_items{ lc($name) };
		$add->(
			'share_smb', $name, 'absent',
			defined($item) ? $item->{path} // 'shared'   : 'not shared',
			defined($item) ? ( 'drift', 'still shared' ) : ( 'ok', undef )
		);
	}

	my %settings = map { ( $_->{name} // '' ) => $_->{value} }
		grep { ( $_->{protocol} // '' ) eq 'smb' } @{ $opts{settings} // [] };
	foreach my $name ( sort( keys( %{ $shares->{smb_global} // {} } ) ) ) {
		my $want = $smb_value->( $shares->{smb_global}{$name} );
		my $have = $settings{$name};
		if ( !defined($have) ) {
			$add->(
				'share_smb_global', $name, $want, 'not set', 'unknown', 'not in testparm, which leaves out defaults'
			);
		} elsif ( $same->( $want, $have ) ) {
			$add->( 'share_smb_global', $name, $want, $have, 'ok', undef );
		} else {
			$add->( 'share_smb_global', $name, $want, $have, 'drift', 'is ' . $have );
		}
	} ## end foreach my $name ( sort( keys( %{ $shares->{smb_global...}})))

	return \@drift;
} ## end sub shares_drift

=head2 validate_boot

Checks a system's C<boot> var, as described under L</BOOT>. Returns a
list of what is wrong, empty if it is fine. Agents check it again.

    my @errors = validate_boot( { grub => { GRUB_CMDLINE_LINUX => 'quiet' } } );
    # ( 'grub GRUB_CMDLINE_LINUX is set via kernel_params' )

=cut

sub validate_boot {
	my ($boot) = @_;

	return ('it is not a hash') if ref($boot) ne 'HASH';

	my @errors;
	foreach my $key ( sort( keys( %{$boot} ) ) ) {
		next if $key =~ /\A(?:kernel_params|grub|systemd_boot|loader)\z/;
		push( @errors, 'unknown key "' . $key . '", only kernel_params, grub, systemd_boot, and loader' );
	}
	my $param_name = qr/\A[A-Za-z0-9][A-Za-z0-9._\-]{0,127}\z/;
	# A value written double quoted as is.
	my $setting_ok = sub {
		my ($value) = @_;
		return defined($value) && !ref($value) && "$value" !~ /["'\$`\\\x00-\x1f\x7f]/ && length("$value") <= 4096;
	};

	if ( defined( $boot->{kernel_params} ) ) {
		my $params = $boot->{kernel_params};
		if ( ref($params) ne 'HASH' ) {
			push( @errors, 'kernel_params is not a hash of set, flags, and absent' );
		} else {
			foreach my $key ( sort( keys( %{$params} ) ) ) {
				next if $key =~ /\A(?:set|flags|absent)\z/;
				push( @errors, 'kernel_params has a unknown key "' . $key . '", only set, flags, and absent' );
			}
			my $set = $params->{set} // {};
			if ( ref($set) ne 'HASH' ) {
				push( @errors, 'kernel_params set is not a hash of names to values' );
				$set = {};
			}
			my %named;
			foreach my $name ( sort( keys( %{$set} ) ) ) {
				if ( $name !~ $param_name ) {
					push( @errors, 'kernel param name "' . $name . '" is not valid' );
				} elsif ( !defined( $set->{$name} )
					|| ref( $set->{$name} )
					|| "$set->{$name}" !~ /\A[!#-&(-~]{1,1024}\z/ )
				{
					push( @errors,
							  'value of kernel param '
							. $name
							. ' may not have whitespace, quotes, or control characters' );
				}
				$named{$name}++;
			} ## end foreach my $name ( sort( keys( %{$set} ) ) )
			foreach my $list (qw(flags absent)) {
				my $names = $params->{$list} // [];
				if ( ref($names) ne 'ARRAY' ) {
					push( @errors, 'kernel_params ' . $list . ' is not a array of names' );
					next;
				}
				foreach my $name ( @{$names} ) {
					if ( !defined($name) || ref($name) || $name !~ $param_name ) {
						push( @errors, 'kernel param name "' . ( $name // '' ) . '" is not valid' );
						next;
					}
					push( @errors, 'kernel param ' . $name . ' is given more than once' ) if $named{$name}++;
				}
			} ## end foreach my $list (qw(flags absent))
		} ## end else [ if ( ref($params) ne 'HASH' ) ]
	} ## end if ( defined( $boot->{kernel_params} ) )

	if ( defined( $boot->{grub} ) ) {
		if ( ref( $boot->{grub} ) ne 'HASH' ) {
			push( @errors, 'grub is not a hash of settings to values' );
		} else {
			foreach my $name ( sort( keys( %{ $boot->{grub} } ) ) ) {
				if ( $name !~ /\AGRUB_[A-Z0-9_]+\z/ ) {
					push( @errors, 'grub setting "' . $name . '" is not GRUB_ followed by capitals, digits, or _' );
				} elsif ( $name =~ /\AGRUB_CMDLINE_LINUX(?:_DEFAULT)?\z/ ) {
					push( @errors, 'grub ' . $name . ' is set via kernel_params' );
				} elsif ( !$setting_ok->( $boot->{grub}{$name} ) ) {
					push( @errors, 'value of grub ' . $name . ' may not have newlines, quotes, $, `, or \\' );
				}
			}
		} ## end else [ if ( ref( $boot->{grub} ) ne 'HASH' ) ]
	} ## end if ( defined( $boot->{grub} ) )

	if ( defined( $boot->{systemd_boot} ) ) {
		if ( ref( $boot->{systemd_boot} ) ne 'HASH' ) {
			push( @errors, 'systemd_boot is not a hash of loader.conf keys to values' );
		} else {
			foreach my $name ( sort( keys( %{ $boot->{systemd_boot} } ) ) ) {
				if ( $name !~ /\A[a-z][a-z0-9\-]{0,63}\z/ ) {
					push( @errors, 'systemd_boot key "' . $name . '" is not lower case letters, digits, or -' );
				} elsif ( !$setting_ok->( $boot->{systemd_boot}{$name} ) || $boot->{systemd_boot}{$name} !~ /\S/ ) {
					push( @errors,
							  'value of systemd_boot '
							. $name
							. ' may not be empty or have newlines, quotes, $, `, or \\' );
				}
			} ## end foreach my $name ( sort( keys( %{ $boot->{systemd_boot...}})))
		} ## end else [ if ( ref( $boot->{systemd_boot} ) ne 'HASH')]
	} ## end if ( defined( $boot->{systemd_boot} ) )

	if ( defined( $boot->{loader} ) ) {
		my $loader = $boot->{loader};
		if ( ref($loader) ne 'HASH' ) {
			push( @errors, 'loader is not a hash of set and absent' );
		} else {
			foreach my $key ( sort( keys( %{$loader} ) ) ) {
				next if $key eq 'set' || $key eq 'absent';
				push( @errors, 'loader has a unknown key "' . $key . '", only set and absent' );
			}
			my $set = $loader->{set} // {};
			if ( ref($set) ne 'HASH' ) {
				push( @errors, 'loader set is not a hash of names to values' );
				$set = {};
			}
			my $absent = $loader->{absent} // [];
			if ( ref($absent) ne 'ARRAY' ) {
				push( @errors, 'loader absent is not a array of names' );
				$absent = [];
			}
			foreach my $name ( sort( keys( %{$set} ) ), @{$absent} ) {
				if ( !defined($name) || ref($name) || $name !~ /\A[A-Za-z_][A-Za-z0-9_.\-]{0,127}\z/ ) {
					push( @errors, 'loader name "' . ( $name // '' ) . '" is not valid' );
				} elsif ( $name =~ /_load\z/ ) {
					push( @errors, 'loader ' . $name . ' loads a kernel module, which the kernel var sets up' );
				}
			}
			foreach my $name ( sort( keys( %{$set} ) ) ) {
				if ( !$setting_ok->( $set->{$name} ) ) {
					push( @errors, 'value of loader ' . $name . ' may not have newlines, quotes, $, `, or \\' );
				}
				if ( grep { defined($_) && $_ eq $name } @{$absent} ) {
					push( @errors, 'loader ' . $name . ' is both set and absent' );
				}
			}
		} ## end else [ if ( ref($loader) ne 'HASH' ) ]
	} ## end if ( defined( $boot->{loader} ) )

	return @errors;
} ## end sub validate_boot

=head2 boot_drift

Compares what a system's C<boot> var wants against an instance's boot
inventory. Returns an array ref of hash refs, kernel params, then GRUB
settings, then systemd-boot keys, then loader names, each sorted by
name, of C<kind>, C<boot_param>, C<boot_grub>, C<boot_systemd_boot>, or
C<boot_loader>, C<name>, C<wanted>,
C<have>, and C<status>, C<ok>, C<drift>, C<pending>, or C<unknown>, with
C<why> for all but C<ok>.

A kernel param is C<pending> when the GRUB settings, or the args
C<grubby> gives, are as wanted but the kernel was booted otherwise, so a
reboot is needed. For systemd-boot, the C<options> of every entry and
C</etc/kernel/cmdline>, if there, must be as wanted. A systemd-boot
C<timeout> or C<default> set by C<bootctl> is taken over the one in
C<loader.conf>, as it wins.

- boot :: The C<boot> var.

- settings :: Array ref of the inventory's boot settings, hash refs of
C<source>, C<name>, and C<value>.

- kernel_params :: The kernel params the host booted with, from the
inventory, or undef.

- known :: If false, the inventory has no boot info, so each is
C<unknown>.

    my $drift = boot_drift( boot => { kernel_params => { flags => ['quiet'] } }, settings => \@rows,
        kernel_params => 'root=UUID=x ro', known => 1 );
    # [ { kind => 'boot_param', name => 'quiet', wanted => 'quiet', have => 'set, not booted', status => 'pending',
    #     why => 'set, but not booted with yet, a reboot is needed' } ]

=cut

sub boot_drift {
	my (%opts) = @_;

	my $boot = $opts{boot} // {};
	my %by_source;
	foreach my $row ( @{ $opts{settings} // [] } ) {
		next if !defined( $row->{source} ) || !defined( $row->{name} );
		$by_source{ $row->{source} }{ $row->{name} } = $row->{value} // '';
	}
	my $grub       = $by_source{'/etc/default/grub'} // {};
	my @configured = boot_cmdlines( $opts{settings} );
	my %booted     = _params_hash( $opts{kernel_params} );

	my @drift;
	my $add = sub {
		my ( $kind, $name, $wanted, $have, $status, $why ) = @_;
		( $status, $have, $why ) = ( 'unknown', '', 'no boot info in the inventory' ) if !$opts{known};
		push( @drift,
			{ kind => $kind, name => $name, wanted => $wanted, have => $have, status => $status, why => $why } );
	};

	my $params = $boot->{kernel_params} // {};
	my %wanted;
	$wanted{$_} = $_ . '=' . $params->{set}{$_} foreach keys( %{ $params->{set} // {} } );
	$wanted{$_} = $_    foreach @{ $params->{flags}  // [] };
	$wanted{$_} = undef foreach @{ $params->{absent} // [] };
	foreach my $name ( sort( keys(%wanted) ) ) {
		my $want      = $wanted{$name};
		my $as_wanted = sub {
			my ($params) = @_;
			defined($want) ? ( ( $params->{$name} // '' ) eq $want ) : !exists( $params->{$name} );
		};
		# The first not as wanted, if any, else the first.
		my ($shown)   = ( ( grep { !$as_wanted->( $_->{params} ) } @configured ), $configured[0] );
		my $in_config = !grep { !$as_wanted->( $_->{params} ) } @configured;
		my $in_booted = $as_wanted->( \%booted );
		my $where     = ( !$in_config && defined( $shown->{source} ) ) ? ' in ' . $shown->{source} : '';
		my $have      = join( ', ',
			exists( $shown->{params}{$name} ) ? 'set as ' . $shown->{params}{$name} . $where : 'not set' . $where,
			exists( $booted{$name} )          ? 'booted with ' . $booted{$name}              : 'not booted with' );
		if ( !$in_config ) {
			$add->(
				'boot_param', $name,   $want // 'absent',
				$have,        'drift', defined($want) ? 'not set as wanted' : 'still set'
			);
		} elsif ( !$in_booted ) {
			$add->(
				'boot_param', $name,     $want // 'absent',
				$have,        'pending', 'set, but not booted with yet, a reboot is needed'
			);
		} else {
			$add->( 'boot_param', $name, $want // 'absent', $have, 'ok', undef );
		}
	} ## end foreach my $name ( sort( keys(%wanted) ) )

	foreach my $name ( sort( keys( %{ $boot->{grub} // {} } ) ) ) {
		my $want = '' . $boot->{grub}{$name};
		my $have = $grub->{$name};
		$add->(
			'boot_grub', $name, $want,
			$have // 'not set',
			( defined($have) && $have eq $want ) ? ( 'ok', undef ) : ( 'drift', 'is ' . ( $have // 'not set' ) )
		);
	}

	# systemd-boot's loader.conf, with the EFI variables bootctl sets winning.
	my %systemd_boot;
	foreach my $source ( grep { m{/loader/loader\.conf\z} } sort( keys(%by_source) ) ) {
		%systemd_boot = ( %systemd_boot, %{ $by_source{$source} } );
	}
	%systemd_boot = ( %systemd_boot, %{ $by_source{efivars} // {} } );
	foreach my $name ( sort( keys( %{ $boot->{systemd_boot} // {} } ) ) ) {
		my $want = '' . $boot->{systemd_boot}{$name};
		my $have = $systemd_boot{$name};
		my $from = exists( $by_source{efivars}{$name} ) ? ', set by bootctl' : '';
		$add->(
			'boot_systemd_boot', $name, $want, defined($have) ? $have . $from : 'not set',
			( defined($have) && $have eq $want )
			? ( 'ok', undef )
			: ( 'drift', 'is ' . ( $have // 'not set' ) . $from )
		);
	} ## end foreach my $name ( sort( keys( %{ $boot->{systemd_boot...}})))

	# loader.conf, then its drop-ins, then loader.conf.local, the last read winning.
	my %loader = %{ $by_source{'/boot/loader.conf'} // {} };
	foreach my $source ( sort( grep { m{\A/boot/loader\.conf\.d/} } keys(%by_source) ), '/boot/loader.conf.local' ) {
		%loader = ( %loader, %{ $by_source{$source} // {} } );
	}
	my $loader_set = $boot->{loader}{set} // {};
	foreach my $name ( sort( keys( %{$loader_set} ) ) ) {
		my $want = '' . $loader_set->{$name};
		my $have = $loader{$name};
		$add->(
			'boot_loader', $name, $want,
			$have // 'not set',
			( defined($have) && $have eq $want ) ? ( 'ok', undef ) : ( 'drift', 'is ' . ( $have // 'not set' ) )
		);
	}
	foreach my $name ( sort( @{ $boot->{loader}{absent} // [] } ) ) {
		my $have = $loader{$name};
		$add->(
			'boot_loader', $name, 'absent',
			$have // 'not set',
			defined($have) ? ( 'drift', 'still set as ' . $have ) : ( 'ok', undef )
		);
	}

	return \@drift;
} ## end sub boot_drift

=head2 boot_cmdlines

Works out the kernel command lines a host's boot settings give, so each
needs a param for it to be set. Returns a list of hash refs of
C<source>, the file, or undef for GRUB's, and C<params>, a hash ref of
param names to the params, as C<quiet> or C<mitigations=off>.

For systemd-boot, it is the C<options> of each entry and
C</etc/kernel/cmdline>, the one used for kernels installed later.
Otherwise it is the one command line of C<GRUB_CMDLINE_LINUX> and
C<GRUB_CMDLINE_LINUX_DEFAULT>, or the args of C<grubby> where it is
used, which is empty on FreeBSD.

- settings :: Array ref of the inventory's boot settings, hash refs of
C<source>, C<name>, and C<value>.

    my @cmdlines = boot_cmdlines( [ { source => '/etc/default/grub', name => 'GRUB_CMDLINE_LINUX', value => 'quiet' } ] );
    # ( { source => undef, params => { quiet => 'quiet' } } )

=cut

sub boot_cmdlines {
	my ($settings) = @_;

	my %by_source;
	foreach my $row ( @{ $settings // [] } ) {
		next if !defined( $row->{source} ) || !defined( $row->{name} );
		$by_source{ $row->{source} }{ $row->{name} } = $row->{value} // '';
	}
	my $grub = $by_source{'/etc/default/grub'} // {};
	# What the GRUB settings, or grubby where it is used, give the kernel.
	my $configured = join( ' ', grep { defined } $grub->{GRUB_CMDLINE_LINUX}, $grub->{GRUB_CMDLINE_LINUX_DEFAULT} );
	$configured = $by_source{grubby}{args} if defined( $by_source{grubby}{args} );

	# systemd-boot, each entry's options and the command line of kernels
	# installed later, all needing to be as wanted.
	my @systemd_boot_cmdlines;
	foreach my $source ( sort( keys(%by_source) ) ) {
		if ( $source =~ m{/loader/entries/[^/]+\.conf\z} && exists( $by_source{$source}{options} ) ) {
			push( @systemd_boot_cmdlines,
				{ source => $source, params => { _params_hash( $by_source{$source}{options} ) } } );
		} elsif ( $source eq '/etc/kernel/cmdline' && exists( $by_source{$source}{cmdline} ) ) {
			push( @systemd_boot_cmdlines,
				{ source => $source, params => { _params_hash( $by_source{$source}{cmdline} ) } } );
		}
	}
	return @systemd_boot_cmdlines if @systemd_boot_cmdlines;

	return ( { source => undef, params => { _params_hash($configured) } } );
} ## end sub boot_cmdlines

# _params_hash
#
# Turns a kernel command line into a hash of param names to the params,
# the last of a name winning, as the kernel takes it.
#
# Args...
#   - cmdline :: The command line, or undef.
#
# Returns a hash, empty for undef.
#
# Example...
#   _params_hash('ro quiet mitigations=off');    # ( ro => 'ro', quiet => 'quiet', mitigations => 'mitigations=off' )
sub _params_hash {
	my ($cmdline) = @_;

	my %params;
	foreach my $param ( grep { $_ ne '' } split( /\s+/, $cmdline // '' ) ) {
		$params{ ( split( /=/, $param, 2 ) )[0] } = $param;
	}

	return %params;
} ## end sub _params_hash

=head2 validate_bmc

Checks a system's C<bmc> var, as described under L</BMC>. Returns a
list of what is wrong, empty if it is fine. Agents check it again.

    my @errors = validate_bmc( { anonymous => 'enabled' } );
    # ( 'anonymous "enabled" is not disabled' )

=cut

sub validate_bmc {
	my ($bmc) = @_;

	return ('it is not a hash') if ref($bmc) ne 'HASH';

	my @errors;
	foreach my $key ( sort( keys( %{$bmc} ) ) ) {
		next if $key =~ /\A(?:users|anonymous|cipher_suite_privileges|lan)\z/;
		push( @errors, 'unknown key "' . $key . '", only users, anonymous, cipher_suite_privileges, and lan' );
	}

	my $users = $bmc->{users} // {};
	if ( ref($users) ne 'HASH' ) {
		push( @errors, 'users is not a hash of names to users' );
		$users = {};
	}
	foreach my $name ( sort( keys( %{$users} ) ) ) {
		if ( $name !~ /\A[A-Za-z0-9._\-@]{1,16}\z/ ) {
			push( @errors, 'BMC user name "' . $name . '" is not 1 to 16 letters, digits, ., _, -, or @' );
			next;
		}
		my $user = $users->{$name};
		if ( ref($user) ne 'HASH' ) {
			push( @errors, 'BMC user ' . $name . ' is not a hash' );
			next;
		}
		foreach my $key ( sort( keys( %{$user} ) ) ) {
			next if $key =~ /\A(?:state|privilege|password_secret|channels)\z/;
			push( @errors, 'BMC user ' . $name . ' has a unknown key "' . $key . '"' );
		}
		if ( defined( $user->{state} ) && ( ref( $user->{state} ) || $user->{state} !~ /\A(?:enabled|disabled)\z/ ) ) {
			push( @errors, 'state of BMC user ' . $name . ' is not enabled or disabled' );
		}
		if ( defined( $user->{privilege} )
			&& ( ref( $user->{privilege} ) || !$BMC_PRIVILEGES{ $user->{privilege} } ) )
		{
			push( @errors,
				'privilege of BMC user ' . $name . ' is not ' . join( ', ', sort( keys(%BMC_PRIVILEGES) ) ) );
		}
		if ( defined( $user->{password_secret} ) && !valid_name( $user->{password_secret} ) ) {
			push( @errors, 'password_secret of BMC user ' . $name . ' is not a valid secret name' );
		}
		if ( defined( $user->{channels} )
			&& ( ref( $user->{channels} ) ne 'ARRAY' || grep { !_valid_bmc_channel($_) } @{ $user->{channels} } ) )
		{
			push( @errors, 'channels of BMC user ' . $name . ' is not a array of channels, 1 to 15' );
		}
	} ## end foreach my $name ( sort( keys( %{$users} ) ) )

	if ( defined( $bmc->{anonymous} ) && ( ref( $bmc->{anonymous} ) || $bmc->{anonymous} ne 'disabled' ) ) {
		push( @errors, 'anonymous "' . $bmc->{anonymous} . '" is not disabled' );
	}

	my $ciphers = $bmc->{cipher_suite_privileges} // {};
	if ( ref($ciphers) ne 'HASH' ) {
		push( @errors, 'cipher_suite_privileges is not a hash of channels to strings' );
		$ciphers = {};
	}
	foreach my $channel ( sort( keys( %{$ciphers} ) ) ) {
		if ( !_valid_bmc_channel($channel) ) {
			push( @errors, 'cipher_suite_privileges channel "' . $channel . '" is not 1 to 15' );
		} elsif ( !defined( $ciphers->{$channel} )
			|| ref( $ciphers->{$channel} )
			|| $ciphers->{$channel} !~ /\A[XcuoaO]{15}\z/ )
		{
			push( @errors, 'cipher_suite_privileges of channel ' . $channel . ' is not 15 of X, c, u, o, a, or O' );
		}
	} ## end foreach my $channel ( sort( keys( %{$ciphers} )...))

	my $lan = $bmc->{lan} // {};
	if ( ref($lan) ne 'HASH' ) {
		push( @errors, 'lan is not a hash of channels to settings' );
		$lan = {};
	}
	foreach my $channel ( sort( keys( %{$lan} ) ) ) {
		if ( !_valid_bmc_channel($channel) ) {
			push( @errors, 'lan channel "' . $channel . '" is not 1 to 15' );
			next;
		}
		my $settings = $lan->{$channel};
		if ( ref($settings) ne 'HASH' ) {
			push( @errors, 'lan channel ' . $channel . ' is not a hash' );
			next;
		}
		foreach my $key ( sort( keys( %{$settings} ) ) ) {
			next if $key =~ /\A(?:ip_source|ip|netmask|gateway|vlan_id)\z/;
			push( @errors, 'lan channel ' . $channel . ' has a unknown key "' . $key . '"' );
		}
		my $source = $settings->{ip_source};
		if ( defined($source) && ( ref($source) || $source !~ /\A(?:static|dhcp)\z/ ) ) {
			push( @errors, 'ip_source of lan channel ' . $channel . ' is not static or dhcp' );
		}
		foreach my $field (qw(ip netmask gateway)) {
			next if !defined( $settings->{$field} );
			if ( ref( $settings->{$field} ) || !_valid_ipv4( $settings->{$field} ) ) {
				push( @errors, $field . ' of lan channel ' . $channel . ' is not a IPv4 address' );
			} elsif ( ( $source // '' ) ne 'static' ) {
				push( @errors, $field . ' of lan channel ' . $channel . ' needs ip_source static' );
			}
		}
		if ( ( $source // '' ) eq 'static' && ( !defined( $settings->{ip} ) || !defined( $settings->{netmask} ) ) ) {
			push( @errors, 'lan channel ' . $channel . ' is static, so needs ip and netmask' );
		}
		my $vlan_id = $settings->{vlan_id};
		if ( defined($vlan_id) && ( ref($vlan_id) || $vlan_id !~ /\A[0-9]+\z/ || $vlan_id < 1 || $vlan_id > 4094 ) ) {
			push( @errors, 'vlan_id of lan channel ' . $channel . ' is not 1 to 4094 or null' );
		}
	} ## end foreach my $channel ( sort( keys( %{$lan} ) ) )

	return @errors;
} ## end sub validate_bmc

=head2 bmc_secret_names

Returns the sorted, unique secret names a C<bmc> var names via
C<password_secret>. A var that is not a hash gives none.

    my @names = bmc_secret_names( { users => { ops => { password_secret => 'bmc_ops' } } } );    # ( 'bmc_ops' )

=cut

sub bmc_secret_names {
	my ($bmc) = @_;

	return () if ref($bmc) ne 'HASH' || ref( $bmc->{users} ) ne 'HASH';
	my %names;
	foreach my $user ( values( %{ $bmc->{users} } ) ) {
		next if ref($user) ne 'HASH';
		my $secret_name = $user->{password_secret};
		next if !defined($secret_name) || ref($secret_name);
		$names{$secret_name} = 1;
	}

	return sort( keys(%names) );
} ## end sub bmc_secret_names

=head2 valid_bmc_password

Returns 1 if a password is one a BMC takes via ipmitool, 1 to 20
printable characters without whitespace, quotes, or C<#>, as the agent
refuses those, C<ipmitool exec> taking C<#> as starting a comment, else 0.

    valid_bmc_password('s3cret!x');    # 1

=cut

sub valid_bmc_password {
	my ($password) = @_;

	return ( defined($password) && !ref($password) && $password =~ /\A[!\$-&(-~]{1,20}\z/ ) ? 1 : 0;
}

=head2 bmc_drift

Compares what a system's C<bmc> var wants against an instance's BMC
inventory. Returns an array ref of hash refs, users sorted by name, then
the anonymous user, cipher suites, and LAN channels, of C<kind>,
C<bmc_user>, C<bmc_anonymous>, C<bmc_cipher_suites>, or C<bmc_lan>,
C<name>, the user or channel, C<wanted>, C<have>, and C<status>, C<ok>,
C<drift>, or C<unknown>, with C<why> for the last two.

Passwords cannot be read, so are not compared.

- bmc :: The C<bmc> var.

- lan :: Array ref of the inventory's BMC LAN channels, hash refs of
C<channel>, C<ip_source>, C<ip>, C<netmask>, C<gateway>, C<vlan_id>,
and C<raw>.

- users :: Array ref of the inventory's BMC users, hash refs of
C<channel>, C<user_id>, C<name>, C<enabled>, C<privilege>, and
C<ipmi_messaging>.

- known :: If false, the inventory has no BMC, so each is C<unknown>.

    my $drift = bmc_drift( bmc => { anonymous => 'disabled' }, lan => \@lan_rows, users => \@user_rows, known => 1 );
    # [ { kind => 'bmc_anonymous', name => 'anonymous', wanted => 'disabled', have => 'enabled',
    #     status => 'drift', why => 'enabled' } ]

=cut

sub bmc_drift {
	my (%opts) = @_;

	my $bmc          = $opts{bmc} // {};
	my %lan          = map  { $_->{channel} => $_ } grep { defined( $_->{channel} ) } @{ $opts{lan} // [] };
	my @lan_channels = sort { $a <=> $b } keys(%lan);
	# User names, and user 1, to channels to their rows.
	my %users;
	foreach my $row ( @{ $opts{users} // [] } ) {
		next if !defined( $row->{channel} );
		my $key = ( $row->{user_id} // 0 ) == 1 ? '#1' : $row->{name};
		next if !defined($key);
		$users{$key}{ $row->{channel} } = $row;
	}

	my @drift;
	my $add = sub {
		my ( $kind, $name, $wanted, $have, $why ) = @_;
		my $status = 'ok';
		if ( !$opts{known} ) {
			( $status, $have, $why ) = ( 'unknown', '', 'no BMC in the inventory' );
		} elsif ( ref($why) eq 'ARRAY' ) {
			$why    = defined( $why->[0] ) ? join( ', ', @{$why} ) : undef;
			$status = 'drift' if defined($why);
		} elsif ( defined($why) ) {
			$status = 'unknown';
		}
		push( @drift,
			{ kind => $kind, name => $name, wanted => $wanted, have => $have, status => $status, why => $why } );
	}; ## end $add = sub

	my $wanted_users = $bmc->{users} // {};
	foreach my $name ( sort( keys( %{$wanted_users} ) ) ) {
		my $user     = $wanted_users->{$name};
		my $state    = $user->{state} // 'enabled';
		my @channels = @{ $user->{channels} // \@lan_channels };
		my $wanted   = join( ', ', $state, ( defined( $user->{privilege} ) ? $user->{privilege} : () ) );
		my $rows     = $users{$name};
		if ( !defined($rows) ) {
			$add->( 'bmc_user', $name, $wanted, 'not there', $state eq 'enabled' ? ['not there'] : [] );
			next;
		}
		my ($any) = values( %{$rows} );
		my @have = ( !defined( $any->{enabled} ) ? 'enabled unknown' : $any->{enabled} ? 'enabled' : 'disabled' );
		my @why;
		if ( defined( $any->{enabled} ) && ( $any->{enabled} ? 'enabled' : 'disabled' ) ne $state ) {
			push( @why, $any->{enabled} ? 'enabled' : 'disabled' );
		}
		foreach my $channel (@channels) {
			my $row       = $rows->{$channel};
			my $privilege = defined($row) ? $row->{privilege} // 'no_access' : 'no_access';
			push( @have, $privilege . ' on ' . $channel );
			next if !defined( $user->{privilege} );
			if ( $privilege ne $user->{privilege} ) {
				push( @why, $privilege . ' on channel ' . $channel );
			} elsif ( $privilege ne 'no_access' && !$row->{ipmi_messaging} ) {
				push( @why, 'no IPMI messaging on channel ' . $channel );
			}
		} ## end foreach my $channel (@channels)
		$add->( 'bmc_user', $name, $wanted, join( ', ', @have ), \@why );
	} ## end foreach my $name ( sort( keys( %{$wanted_users}...)))

	if ( ( $bmc->{anonymous} // '' ) eq 'disabled' ) {
		my $rows = $users{'#1'} // {};
		my @why;
		foreach my $channel ( sort { $a <=> $b } keys( %{$rows} ) ) {
			my $row = $rows->{$channel};
			push( @why, 'enabled' ) if ( $row->{enabled} // 0 ) && !grep { $_ eq 'enabled' } @why;
			if ( ( $row->{privilege} // 'no_access' ) ne 'no_access' && $row->{ipmi_messaging} ) {
				push( @why, $row->{privilege} . ' on channel ' . $channel );
			}
		}
		$add->( 'bmc_anonymous', 'anonymous', 'disabled', defined( $why[0] ) ? join( ', ', @why ) : 'disabled', \@why );
	} ## end if ( ( $bmc->{anonymous} // '' ) eq 'disabled')

	my $ciphers = $bmc->{cipher_suite_privileges} // {};
	foreach my $channel ( sort { $a <=> $b } keys( %{$ciphers} ) ) {
		my $row = $lan{$channel};
		if ( !defined($row) ) {
			$add->( 'bmc_cipher_suites', $channel, $ciphers->{$channel}, '', 'not a LAN channel in the inventory' );
			next;
		}
		my $have = ref( $row->{raw} ) eq 'HASH' ? $row->{raw}{cipher_suite_privileges} // '' : '';
		$add->(
			'bmc_cipher_suites', $channel, $ciphers->{$channel}, $have,
			$have eq $ciphers->{$channel} ? [] : [ 'is ' . ( $have eq '' ? 'unknown' : $have ) ]
		);
	} ## end foreach my $channel ( sort { $a <=> $b } keys( ...))

	my $wanted_lan = $bmc->{lan} // {};
	foreach my $channel ( sort { $a <=> $b } keys( %{$wanted_lan} ) ) {
		my $wanted = $wanted_lan->{$channel};
		my $row    = $lan{$channel};
		my @wanted_text;
		foreach my $field (qw(ip_source ip netmask gateway vlan_id)) {
			next if !exists( $wanted->{$field} );
			push( @wanted_text, $field . '=' . ( $wanted->{$field} // 'none' ) );
		}
		if ( !defined($row) ) {
			$add->( 'bmc_lan', $channel, join( ', ', @wanted_text ), '', 'not a LAN channel in the inventory' );
			next;
		}
		my ( @have, @why );
		foreach my $field (qw(ip_source ip netmask gateway vlan_id)) {
			next if !exists( $wanted->{$field} );
			my $have_value   = $row->{$field}    // 'none';
			my $wanted_value = $wanted->{$field} // 'none';
			push( @have, $field . '=' . $have_value );
			push( @why,  $field . ' is ' . $have_value ) if "$have_value" ne "$wanted_value";
		}
		$add->( 'bmc_lan', $channel, join( ', ', @wanted_text ), join( ', ', @have ), \@why );
	} ## end foreach my $channel ( sort { $a <=> $b } keys( ...))

	return \@drift;
} ## end sub bmc_drift

# _valid_bmc_channel
#
# Says if a BMC channel is a number from 1 to 15.
#
# Args...
#   - channel :: The channel.
#
# Returns 1 or 0.
#
# Example...
#   _valid_bmc_channel(1);    # 1
sub _valid_bmc_channel {
	my ($channel) = @_;

	return ( defined($channel) && !ref($channel) && $channel =~ /\A[0-9]{1,2}\z/ && $channel >= 1 && $channel <= 15 )
		? 1
		: 0;
}

# _valid_ipv4
#
# Says if a string is a dotted quad IPv4 address.
#
# Args...
#   - address :: The address.
#
# Returns 1 or 0.
#
# Example...
#   _valid_ipv4('192.0.2.10');    # 1
sub _valid_ipv4 {
	my ($address) = @_;

	return 0 if !defined($address) || $address !~ /\A([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\z/;
	foreach my $octet ( $1, $2, $3, $4 ) {
		return 0 if $octet > 255;
	}

	return 1;
} ## end sub _valid_ipv4

# _valid_sysctl_name
#
# Tells if a sysctl name is one agents take.
#
# Args...
#   - name :: The name.
#
# Returns 1 if letters, digits, and _ . % / -, with no empty parts, at
# most 256 long, else 0.
#
# Example...
#   _valid_sysctl_name('kern.ipc.somaxconn');    # 1
sub _valid_sysctl_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 0 if length($name) > 256;
	return 0 if $name !~ /\A[A-Za-z0-9_%][A-Za-z0-9_.%\/\-]*\z/;
	return 0 if $name =~ /\.\.|\.\z|\/\/|\.\/|\/\./;
	return 1;
} ## end sub _valid_sysctl_name

=head2 validate_repos

Checks a system's C<repos> var, as described under L</REPOS>. Returns a
list of what is wrong, empty if it is fine. Each C<present> repo is
checked as a repo job's add is. Agents check it again, along with what
each family takes.

    my @errors = validate_repos( { repos => { epel => { state => 'off' } } } );
    # ( 'state of epel "off" is not absent, disabled, enabled, present' )

=cut

sub validate_repos {
	my ($repos) = @_;

	return ('it is not a hash') if ref($repos) ne 'HASH';

	my @errors;
	foreach my $key ( sort( keys( %{$repos} ) ) ) {
		next if $key eq 'repos' || $key eq 'jails';
		push( @errors, 'unknown key "' . $key . '", only repos and jails' );
	}
	push( @errors, _repo_errors( $repos->{repos}, '' ) );

	push(
		@errors,
		_jail_errors(
			$repos->{jails},
			['repos'],
			'with repos',
			sub {
				my ( $entry, $jail ) = @_;
				return _repo_errors( $entry->{repos}, ' in jail ' . $jail );
			}
		)
	);

	return @errors;
} ## end sub validate_repos

# _repo_errors
#
# Checks a repos hash of a repos var, for validate_repos.
#
# Args...
#   - repos :: Hash ref of repo names to hashes, may be undef for none.
#   - where :: What to add to errors to say where it is, such as
#     ' in jail www', or '' for the host.
#
# Returns a list of what is wrong, empty if it is fine.
#
# Example...
#   _repo_errors( { vendor => {} }, '' );
#   # ( 'repo vendor: "url" must be a http, https, ftp, or file URL, or pkg+http or pkg+https' )
sub _repo_errors {
	my ( $repos, $where ) = @_;

	return ()                                                              if !defined($repos);
	return ( 'repos' . $where . ' is not a hash of repo names to hashes' ) if ref($repos) ne 'HASH';

	my %known = ( state => 1 );
	foreach my $add_key (@REPO_ADD_KEYS) {
		$known{$add_key} = 1;
	}
	my @errors;
	foreach my $name ( sort( keys( %{$repos} ) ) ) {
		my $repo = $repos->{$name};
		if ( !Monitoring::Sneck::DangerNoodle::Jobs::valid_repo_name($name) ) {
			push( @errors, 'repo name "' . $name . '"' . $where . ' is not valid' );
			next;
		}
		if ( ref($repo) ne 'HASH' ) {
			push( @errors, 'repo ' . $name . $where . ' is not a hash' );
			next;
		}
		foreach my $key ( sort( keys( %{$repo} ) ) ) {
			push( @errors, 'repo ' . $name . $where . ' has a unknown key "' . $key . '"' ) if !$known{$key};
		}
		my $state = $repo->{state} // 'present';
		if ( ref($state) || !$REPO_STATES{$state} ) {
			push( @errors,
					  'state of '
					. $name
					. $where . ' "'
					. $state
					. '" is not '
					. join( ', ', sort( keys(%REPO_STATES) ) ) );
			next;
		} ## end if ( ref($state) || !$REPO_STATES{$state} )
		if ( $state ne 'present' ) {
			foreach my $add_key (@REPO_ADD_KEYS) {
				next if !defined( $repo->{$add_key} );
				push( @errors, $add_key . ' of ' . $name . $where . ' is only for present' );
			}
			next;
		}
		my %details = ( action => 'add', name => $name );
		foreach my $add_key (@REPO_ADD_KEYS) {
			next if !defined( $repo->{$add_key} );
			$details{$add_key} = $repo->{$add_key};
		}
		my @repo_errors = Monitoring::Sneck::DangerNoodle::Jobs::_check_repo( \%details, {} );
		foreach my $repo_error (@repo_errors) {
			push( @errors, 'repo ' . $name . $where . ': ' . $repo_error );
		}
	} ## end foreach my $name ( sort( keys( %{$repos} ) ) )

	return @errors;
} ## end sub _repo_errors

=head2 repo_drift

Compares the repos a system's C<repos> var wants against the repos in a
instance's inventory, for the host or one jail. Returns an array ref of
hash refs, sorted by repo name, of C<repo>, C<wanted>, the state,
C<have>, what the inventory says, such as C<enabled
https://vendor.example.com/apt>, and C<status>, C<ok>, C<drift>, or
C<unknown>, with C<why> for the last two.

A C<present> repo drifts if it is missing, not added by DangerNoodle,
disabled, or its URL differs, trailing slashes aside. A C<disabled> one
missing is fine.

- repos :: Hash ref of repo names to their hashes, as in C<repos>.

- have :: Array ref of the inventory's repos, hash refs of C<name>,
C<url>, C<enabled>, and C<managed>.

- known :: If false, the inventory has no repos for it, such as a jail
not running, so each is C<unknown>.

    my $drift = repo_drift( repos => { epel => { state => 'disabled' } }, have => \@rows, known => 1 );
    # [ { repo => 'epel', wanted => 'disabled', have => 'enabled https://...', status => 'drift', why => 'enabled' } ]

=cut

sub repo_drift {
	my (%opts) = @_;

	my %have;
	foreach my $row ( @{ $opts{have} // [] } ) {
		next if !defined( $row->{name} );
		$have{ $row->{name} } = $row;
	}

	my @drift;
	my $repos = $opts{repos} // {};
	foreach my $name ( sort( keys( %{$repos} ) ) ) {
		my $wanted = $repos->{$name}{state} // 'present';
		my %item   = ( repo => $name, wanted => $wanted, have => '', status => 'ok', why => undef );
		if ( !$opts{known} ) {
			$item{status} = 'unknown';
			$item{why}    = 'no repos in the inventory';
			push( @drift, \%item );
			next;
		}
		my $row = $have{$name};
		if ( !defined($row) ) {
			$item{have} = 'not present';
			if ( $wanted eq 'present' || $wanted eq 'enabled' ) {
				$item{status} = 'drift';
				$item{why}    = 'not present';
			}
			push( @drift, \%item );
			next;
		}
		my $enabled = 'disabled';
		if ( $row->{enabled} ) {
			$enabled = 'enabled';
		}
		$item{have} = $enabled . ' ' . ( $row->{url} // '' );
		$item{have} =~ s/\s+\z//;
		if ( $wanted eq 'absent' ) {
			$item{status} = 'drift';
			$item{why}    = 'present';
		} elsif ( $wanted eq 'enabled' || $wanted eq 'disabled' ) {
			if ( $enabled ne $wanted ) {
				$item{status} = 'drift';
				$item{why}    = $enabled;
			}
		} elsif ( !$row->{managed} ) {
			$item{status} = 'drift';
			$item{why}    = 'not added by DangerNoodle';
		} elsif ( !$row->{enabled} ) {
			$item{status} = 'drift';
			$item{why}    = 'disabled';
		} elsif ( defined( $row->{url} ) ) {
			my $want_url = $repos->{$name}{url} // '';
			my $have_url = $row->{url};
			# Trailing slashes do not matter.
			$want_url =~ s/\/+\z//;
			$have_url =~ s/\/+\z//;
			if ( $want_url ne $have_url ) {
				$item{status} = 'drift';
				$item{why}    = 'url differs';
			}
		} ## end elsif ( defined( $row->{url} ) )
		push( @drift, \%item );
	} ## end foreach my $name ( sort( keys( %{$repos} ) ) )

	return \@drift;
} ## end sub repo_drift

=head2 validate_mounts

Checks a system's C<mounts> var, as described under L</MOUNTS>.
Returns a list of what is wrong, empty if it is fine. Agents check it
again.

    my @errors = validate_mounts( { mounts => { '/srv' => { state => 'up' } } } );
    # ( 'state of mount /srv "up" is not absent, mounted, or unmounted' )

=cut

sub validate_mounts {
	my ($mounts) = @_;

	return ('it is not a hash') if ref($mounts) ne 'HASH';

	my @errors;
	foreach my $key ( sort( keys( %{$mounts} ) ) ) {
		next if $key =~ /\A(?:mounts|swap|jails)\z/;
		push( @errors, 'unknown key "' . $key . '", only mounts, swap, and jails' );
	}
	push( @errors, _mount_entry_errors( $mounts->{mounts}, '' ) );

	my $swap = $mounts->{swap} // {};
	if ( ref($swap) ne 'HASH' ) {
		push( @errors, 'swap is not a hash of devices to hashes' );
	} else {
		foreach my $device ( sort( keys( %{$swap} ) ) ) {
			my $entry = $swap->{$device};
			if ( !_valid_fstab_field($device) || $device !~ m{\A(?:/|[A-Z]+=)} ) {
				push( @errors, 'swap device "' . $device . '" is not valid' );
				next;
			}
			if ( ref($entry) ne 'HASH' ) {
				push( @errors, 'swap ' . $device . ' is not a hash' );
				next;
			}
			foreach my $key ( sort( keys( %{$entry} ) ) ) {
				next if $key eq 'state';
				next if $key eq 'options';
				push( @errors, 'swap ' . $device . ' has a unknown key "' . $key . '"' );
			}
			my $state = $entry->{state} // 'present';
			if ( ref($state) || !$SWAP_STATES{$state} ) {
				push( @errors, 'state of swap ' . $device . ' "' . $state . '" is not absent or present' );
			}
			if ( defined( $entry->{options} ) && !_valid_mount_options( $entry->{options} ) ) {
				push( @errors, 'options of swap ' . $device . ' are not valid' );
			}
		} ## end foreach my $device ( sort( keys( %{$swap} ) ) )
	} ## end else [ if ( ref($swap) ne 'HASH' ) ]

	push(
		@errors,
		_jail_errors(
			$mounts->{jails},
			['mounts'],
			'with mounts',
			sub {
				my ( $entry, $jail ) = @_;
				return _mount_entry_errors( $entry->{mounts}, ' in jail ' . $jail );
			}
		)
	);

	return @errors;
} ## end sub validate_mounts

# _mount_entry_errors
#
# Checks a mounts hash of a mounts var, for validate_mounts.
#
# Args...
#   - mounts :: Hash ref of mount points to hashes, may be undef for none.
#   - where :: What to add to errors to say where it is, such as
#     ' in jail www', or '' for the host.
#
# Returns a list of what is wrong, empty if it is fine.
#
# Example...
#   _mount_entry_errors( { '/srv' => {} }, '' );    # ( 'mount /srv needs a device', 'mount /srv needs a fstype' )
sub _mount_entry_errors {
	my ( $mounts, $where ) = @_;

	return ()                                                                 if !defined($mounts);
	return ( 'mounts' . $where . ' is not a hash of mount points to hashes' ) if ref($mounts) ne 'HASH';

	my %keys = map { $_ => 1 } qw(state device fstype options dump pass);
	my @errors;
	foreach my $path ( sort( keys( %{$mounts} ) ) ) {
		my $entry = $mounts->{$path};
		my $name  = 'mount ' . $path . $where;
		if (   $path !~ m{\A/(?:[^\s#\x00-\x1f\x7f/]+(?:/[^\s#\x00-\x1f\x7f/]+)*)?\z}
			|| $path =~ m{(?:\A|/)\.\.?(?:/|\z)}
			|| length($path) > 1024 )
		{
			push( @errors, 'mount point "' . $path . '"' . $where . ' is not valid' );
			next;
		}
		if ( ref($entry) ne 'HASH' ) {
			push( @errors, $name . ' is not a hash' );
			next;
		}
		foreach my $key ( sort( keys( %{$entry} ) ) ) {
			push( @errors, $name . ' has a unknown key "' . $key . '"' ) if !$keys{$key};
		}
		my $state = $entry->{state} // 'mounted';
		if ( ref($state) || !$MOUNT_STATES{$state} ) {
			push( @errors, 'state of ' . $name . ' "' . $state . '" is not absent, mounted, or unmounted' );
			next;
		}
		next                                       if $state eq 'absent';
		push( @errors, $name . ' needs a device' ) if !_valid_fstab_field( $entry->{device} );
		if (  !defined( $entry->{fstype} )
			|| ref( $entry->{fstype} )
			|| $entry->{fstype} !~ /\A[a-z0-9][a-z0-9._+\-]{0,63}\z/ )
		{
			push( @errors, $name . ' needs a fstype' );
		} elsif ( $entry->{fstype} eq 'swap' ) {
			push( @errors, $name . ' is swap, which goes under swap' );
		}
		if ( defined( $entry->{options} ) && !_valid_mount_options( $entry->{options} ) ) {
			push( @errors, 'options of ' . $name . ' are not valid' );
		}
		foreach my $field (qw(dump pass)) {
			next if !defined( $entry->{$field} );
			if ( ref( $entry->{$field} ) || $entry->{$field} !~ /\A[0-9]\z/ ) {
				push( @errors, $field . ' of ' . $name . ' must be 0 to 9' );
			}
		}
	} ## end foreach my $path ( sort( keys( %{$mounts} ) ) )

	return @errors;
} ## end sub _mount_entry_errors

# _valid_fstab_field
#
# Checks a device, as the first field of a fstab line.
#
# Args...
#   - field :: The device.
#
# Returns 1 if it is something mount or swapon takes, without
# whitespace, #, or control characters, and not starting with -, else 0.
#
# Example...
#   _valid_fstab_field('nas:/export/srv');    # 1
sub _valid_fstab_field {
	my ($field) = @_;

	return 0 if !defined($field);
	return 0 if ref($field);
	return 0 if $field eq '';
	return 0 if length($field) > 1024;
	return 0 if $field =~ /[\s#\x00-\x1f\x7f]/;
	return 0 if $field =~ /\A-/;
	return 1;
} ## end sub _valid_fstab_field

# _valid_mount_options
#
# Checks a comma separated options string.
#
# Args...
#   - options :: The options.
#
# Returns 1 if fine, else 0.
#
# Example...
#   _valid_mount_options('ro,soft');    # 1
sub _valid_mount_options {
	my ($options) = @_;

	return 0 if !_valid_fstab_field($options);
	return 0 if $options =~ /\A,|,,|,\z/;
	return 1;
}

=head2 mount_drift

Compares the mounts and swap a system's C<mounts> var wants against the
fstab entries in an instance's inventory, for the host or one jail.
Returns an array ref of hash refs, sorted by name, of C<kind>, C<mount>
or C<swap>, C<name>, the mount point or device, C<wanted>, C<have>,
what the inventory says, such as C<in fstab, mounted from nas:/srv>,
and C<status>, C<ok>, C<drift>, or C<unknown>, with C<why> for the last
two.

Options are only compared where given, as each OS has its own defaults;
C<noauto> is the exception, as C<unmounted> adds it. What is mounted
from is only compared for devices given as is, not as C<UUID=> and the
like.

- mounts :: Hash ref of mount points to their hashes.

- swap :: Hash ref of swap devices to their hashes.

- have :: Array ref of the inventory's fstab entries, hash refs of
C<kind>, C<mountpoint>, C<device>, C<fstype>, C<options>, C<mounted>,
and C<mounted_from>.

- known :: If false, the inventory has no fstab for it, such as an agent
too old, so each is C<unknown>.

    my $drift = mount_drift( mounts => { '/srv/nfs' => { device => 'nas:/srv', fstype => 'nfs' } },
        swap => {}, have => \@rows, known => 1 );
    # [ { kind => 'mount', name => '/srv/nfs', wanted => 'mounted', have => 'in fstab, not mounted',
    #     status => 'drift', why => 'not mounted' } ]

=cut

sub mount_drift {
	my (%opts) = @_;

	# Keyed as the inventory keys them.
	my %have;
	foreach my $row ( @{ $opts{have} // [] } ) {
		next if !defined( $row->{kind} );
		if ( $row->{kind} eq 'swap' ) {
			$have{ 'swap:' . ( $row->{device} // '' ) } = $row;
		} else {
			$have{ 'mount:' . ( $row->{mountpoint} // '' ) } = $row;
		}
	}
	my @drift;
	foreach my $path ( sort( keys( %{ $opts{mounts} // {} } ) ) ) {
		my $entry  = $opts{mounts}{$path};
		my $wanted = $entry->{state} // 'mounted';
		my $row    = $have{ 'mount:' . $path };
		my %item   = (
			kind   => 'mount',
			name   => $path,
			wanted => $wanted,
			have   => 'not in fstab',
			status => 'ok',
			why    => undef
		);
		my @why;
		if ( !$opts{known} ) {
			$item{status} = 'unknown';
			$item{why}    = 'no fstab in the inventory';
			$item{have}   = '';
			push( @drift, \%item );
			next;
		}
		if ( defined($row) ) {
			$item{have} = 'in fstab, ' . _mounted_text($row);
		}
		if ( $wanted eq 'absent' ) {
			push( @why, 'in fstab' ) if defined($row);
		} elsif ( !defined($row) ) {
			push( @why, 'not in fstab' );
		} else {
			my $have_device = $row->{device} // '';
			if ( $have_device ne $entry->{device} ) {
				push( @why, 'device is ' . ( $row->{device} // 'unknown' ) );
			}
			my $have_fstype = $row->{fstype} // '';
			if ( $have_fstype ne $entry->{fstype} ) {
				push( @why, 'fstype is ' . ( $row->{fstype} // 'unknown' ) );
			}
			# noauto is left out, as unmounted adds it.
			my @have_options = split( /,/, $row->{options} // '' );
			my %options;
			my $noauto = 0;
			foreach my $have_option (@have_options) {
				if ( $have_option eq 'noauto' ) {
					$noauto++;
					next;
				}
				$options{$have_option} = 1;
			}
			if ( defined( $entry->{options} ) ) {
				my %want;
				foreach my $want_option ( split( /,/, $entry->{options} ) ) {
					next if $want_option eq 'noauto';
					$want{$want_option} = 1;
				}
				my $have_options_text = join( ',', sort( keys(%options) ) );
				my $want_options_text = join( ',', sort( keys(%want) ) );
				if ( $have_options_text ne $want_options_text ) {
					push( @why, 'options are ' . ( $row->{options} // '' ) );
				}
			} ## end if ( defined( $entry->{options} ) )
			if ( $wanted eq 'unmounted' ) {
				push( @why, 'not noauto' ) if !$noauto;
				push( @why, 'mounted' )    if $row->{mounted};
			} else {
				push( @why, 'not mounted' ) if !$row->{mounted};
				if ( $row->{mounted} && defined( $row->{mounted_from} ) ) {
					# A device given as UUID= and the like can not be compared.
					my $device_given_as_is = $entry->{device} !~ /=/;
					if ( $device_given_as_is && $row->{mounted_from} ne $entry->{device} ) {
						push( @why, 'mounted from ' . $row->{mounted_from} );
					}
				}
			} ## end else [ if ( $wanted eq 'unmounted' ) ]
		} ## end else [ if ( $wanted eq 'absent' ) ]
		if ( defined( $why[0] ) ) {
			$item{status} = 'drift';
			$item{why}    = join( ', ', @why );
		}
		push( @drift, \%item );
	} ## end foreach my $path ( sort( keys( %{ $opts{mounts}...})))
	foreach my $device ( sort( keys( %{ $opts{swap} // {} } ) ) ) {
		my $wanted = $opts{swap}{$device}{state} // 'present';
		my $row    = $have{ 'swap:' . $device };
		my %item   = (
			kind   => 'swap',
			name   => $device,
			wanted => $wanted,
			have   => 'not in fstab',
			status => 'ok',
			why    => undef
		);
		if ( !$opts{known} ) {
			$item{status} = 'unknown';
			$item{why}    = 'no fstab in the inventory';
			$item{have}   = '';
			push( @drift, \%item );
			next;
		}
		if ( defined($row) ) {
			$item{have} = 'in fstab, off';
			$item{have} = 'in fstab, on' if $row->{mounted};
		}
		if ( $wanted eq 'absent' && defined($row) ) {
			$item{status} = 'drift';
			$item{why}    = 'in fstab';
		} elsif ( $wanted eq 'present' && !defined($row) ) {
			$item{status} = 'drift';
			$item{why}    = 'not in fstab';
		} elsif ( $wanted eq 'present' && !$row->{mounted} ) {
			$item{status} = 'drift';
			$item{why}    = 'not on';
		}
		push( @drift, \%item );
	} ## end foreach my $device ( sort( keys( %{ $opts{swap}...})))

	return \@drift;
} ## end sub mount_drift

# _mounted_text
#
# Says if a fstab entry is mounted, for mount_drift's have.
#
# Args...
#   - row :: The fstab entry.
#
# Returns the text.
#
# Example...
#   _mounted_text( { mounted => 1, mounted_from => 'nas:/srv' } );    # 'mounted from nas:/srv'
sub _mounted_text {
	my ($row) = @_;

	return 'not mounted' if !$row->{mounted};
	return 'mounted'     if !defined( $row->{mounted_from} );
	return 'mounted from ' . $row->{mounted_from};
}

=head2 validate_zfs

Checks a system's C<zfs> var, as described under L</ZFS>. Returns a
list of what is wrong, empty if it is fine. Agents check it again.

    my @errors = validate_zfs( { datasets => { 'zroot/srv' => { type => 'snapshot' } } } );
    # ( 'type of dataset zroot/srv must be filesystem or volume' )

=cut

sub validate_zfs {
	my ($zfs) = @_;

	return ('it is not a hash') if ref($zfs) ne 'HASH';

	my @errors;
	foreach my $key ( sort( keys( %{$zfs} ) ) ) {
		push( @errors, 'unknown key "' . $key . '", only datasets' ) if $key ne 'datasets';
	}
	my $datasets = $zfs->{datasets} // {};
	if ( ref($datasets) ne 'HASH' ) {
		push( @errors, 'datasets is not a hash of names to hashes' );
		return @errors;
	}
	my %keys = map { $_ => 1 } qw(state type properties inherit);
	foreach my $name ( sort( keys( %{$datasets} ) ) ) {
		my $entry = $datasets->{$name};
		if (   length($name) > 255
			|| $name !~ m{\A[A-Za-z][A-Za-z0-9_.:\-]*(?:/[A-Za-z0-9_][A-Za-z0-9_.:\-]*)*\z}
			|| $name =~ m{(?:\A|/)\.\.?(?:/|\z)} )
		{
			push( @errors, 'dataset name "' . $name . '" is not valid' );
			next;
		}
		if ( ref($entry) ne 'HASH' ) {
			push( @errors, 'dataset ' . $name . ' is not a hash' );
			next;
		}
		foreach my $key ( sort( keys( %{$entry} ) ) ) {
			push( @errors, 'dataset ' . $name . ' has a unknown key "' . $key . '"' ) if !$keys{$key};
		}
		my $state = $entry->{state} // 'present';
		if ( ref($state) || ( $state ne 'present' && $state ne 'absent' ) ) {
			push( @errors, 'state of dataset ' . $name . ' "' . $state . '" is not absent or present' );
			next;
		}
		if ( $state eq 'absent' ) {
			foreach my $present_key (qw(type properties inherit)) {
				next if !defined( $entry->{$present_key} );
				push( @errors, $present_key . ' of dataset ' . $name . ' is only for present' );
			}
			next;
		}
		my $type = $entry->{type} // 'filesystem';
		if ( ref($type) || ( $type ne 'filesystem' && $type ne 'volume' ) ) {
			push( @errors, 'type of dataset ' . $name . ' must be filesystem or volume' );
		}
		my $properties = $entry->{properties} // {};
		if ( ref($properties) ne 'HASH' ) {
			push( @errors, 'properties of dataset ' . $name . ' is not a hash' );
			$properties = {};
		}
		foreach my $property ( sort( keys( %{$properties} ) ) ) {
			my $value = $properties->{$property};
			if ( !_valid_zfs_property($property) ) {
				push( @errors, 'property name "' . $property . '" of dataset ' . $name . ' is not valid' );
			} elsif ( $ZFS_LATER{$property} ) {
				push( @errors,
					$property . ' of dataset ' . $name . ' is not taken, as encrypted datasets are not yet' );
			} elsif ( !defined($value)
				|| ref($value)
				|| $value eq ''
				|| length($value) > 8192
				|| $value =~ /[\x00-\x1f\x7f]/
				|| $value =~ /\A-/ )
			{
				push( @errors, 'value of ' . $property . ' of dataset ' . $name . ' is not valid' );
			} elsif ( $ZFS_SIZE_PROPERTIES{$property} && !defined( _zfs_size_bytes($value) ) ) {
				push( @errors, $property . ' of dataset ' . $name . ' is not a size' );
			}
		} ## end foreach my $property ( sort( keys( %{$properties...})))
		if ( defined( $properties->{volsize} ) && $type ne 'volume' ) {
			push( @errors, 'volsize of dataset ' . $name . ' is only for volumes' );
		}
		my $inherit = $entry->{inherit} // [];
		if ( ref($inherit) ne 'ARRAY' ) {
			push( @errors, 'inherit of dataset ' . $name . ' is not a array of property names' );
			next;
		}
		foreach my $property ( @{$inherit} ) {
			if ( !_valid_zfs_property($property) ) {
				push( @errors, 'inherit of dataset ' . $name . ' has a property name that is not valid' );
			} elsif ( exists( $properties->{$property} ) ) {
				push( @errors, $property . ' of dataset ' . $name . ' is both set and inherited' );
			}
		}
	} ## end foreach my $name ( sort( keys( %{$datasets} ) ))

	return @errors;
} ## end sub validate_zfs

=head2 zfs_drift

Compares the datasets a system's C<zfs> var wants against those in a
instance's inventory. Returns an array ref of hash refs, sorted by name,
of C<name>, the dataset, or for a property C<DATASET PROPERTY>,
C<wanted>, C<have>, and C<status>, C<ok>, C<drift>, or C<unknown>, with
C<why> for the last two.

A property not in the inventory has its default, which is not reported,
so is C<unknown>.

- datasets :: Hash ref of dataset names to their hashes.

- have :: Array ref of the inventory's datasets, hash refs of C<name>,
C<type>, and C<raw>, with C<properties> and C<sources>.

- known :: If false, the inventory has no datasets, such as ZFS not
loaded or an agent too old, so each is C<unknown>.

    my $drift = zfs_drift( datasets => { 'zroot/srv' => { properties => { compression => 'zstd' } } },
        have => \@rows, known => 1 );
    # [ { name => 'zroot/srv compression', wanted => 'zstd', have => 'lz4', status => 'drift', why => 'is lz4' } ]

=cut

sub zfs_drift {
	my (%opts) = @_;

	my %have;
	foreach my $dataset_row ( @{ $opts{have} // [] } ) {
		next if !defined( $dataset_row->{name} );
		$have{ $dataset_row->{name} } = $dataset_row;
	}
	my @drift;
	foreach my $name ( sort( keys( %{ $opts{datasets} // {} } ) ) ) {
		my $entry  = $opts{datasets}{$name};
		my $wanted = $entry->{state} // 'present';
		my $row    = $have{$name};
		my %item   = ( name => $name, wanted => $wanted, have => 'missing', status => 'ok', why => undef );
		if ( !$opts{known} ) {
			$item{status} = 'unknown';
			$item{why}    = 'no datasets in the inventory';
			$item{have}   = '';
			push( @drift, \%item );
			next;
		}
		if ( defined($row) ) {
			$item{have} = $row->{type} // 'present';
		}
		if ( $wanted eq 'absent' ) {
			if ( defined($row) ) {
				$item{status} = 'drift';
				$item{why}    = 'present';
			}
			push( @drift, \%item );
			next;
		}
		if ( !defined($row) ) {
			$item{status} = 'drift';
			$item{why}    = 'missing';
			push( @drift, \%item );
			next;
		}
		my $type = $entry->{type} // 'filesystem';
		if ( ( $row->{type} // '' ) ne $type ) {
			$item{status} = 'drift';
			$item{why}    = 'is a ' . ( $row->{type} // 'unknown' );
		}
		push( @drift, \%item );

		my $raw        = $row->{raw}        // {};
		my $properties = $raw->{properties} // {};
		my $sources    = $raw->{sources}    // {};
		foreach my $property ( sort( keys( %{ $entry->{properties} // {} } ) ) ) {
			my $want = $entry->{properties}{$property};
			my $have = $properties->{$property};
			my %prop = (
				name   => $name . ' ' . $property,
				wanted => $want,
				have   => $have // '',
				status => 'ok',
				why    => undef
			);
			if ( !defined($have) ) {
				$prop{status} = 'unknown';
				$prop{why}    = 'not set, so its default, which is not reported';
			} elsif ( !_zfs_same_value( $property, $have, $want ) ) {
				$prop{status} = 'drift';
				$prop{why}    = 'is ' . $have;
			}
			push( @drift, \%prop );
		} ## end foreach my $property ( sort( keys( %{ $entry->{...}})))
		foreach my $property ( @{ $entry->{inherit} // [] } ) {
			my $source = $sources->{$property} // '';
			my %prop   = (
				name   => $name . ' ' . $property,
				wanted => 'inherited',
				have   => $source,
				status => 'ok',
				why    => undef
			);
			if ( $source eq 'local' || $source eq 'received' ) {
				$prop{status} = 'drift';
				$prop{why}    = 'set on it, ' . ( $properties->{$property} // '' );
			}
			push( @drift, \%prop );
		} ## end foreach my $property ( @{ $entry->{inherit} // ...})
	} ## end foreach my $name ( sort( keys( %{ $opts{datasets...}})))

	return \@drift;
} ## end sub zfs_drift

# _valid_zfs_property
#
# Checks a ZFS property name, a native one or a user one with a :.
#
# Args...
#   - property :: The name.
#
# Returns 1 if fine, else 0.
#
# Example...
#   _valid_zfs_property('com.example:backup');    # 1
sub _valid_zfs_property {
	my ($property) = @_;

	return 0 if !defined($property);
	return 0 if ref($property);
	return 0 if length($property) > 256;
	return 1 if $property =~ /\A[a-z][a-z0-9_]*\z/;
	return 1 if $property =~ /\A[a-z0-9][a-z0-9_.\-]*:[a-z0-9_.:\-]+\z/;
	return 0;
} ## end sub _valid_zfs_property

# _zfs_size_bytes
#
# Turns a ZFS size into bytes.
#
# Args...
#   - size :: The size, such as 16K, 1.5G, 40GiB, 16384, or none.
#
# Returns the bytes, or undef if it is not a size.
#
# Example...
#   _zfs_size_bytes('16K');    # 16384
sub _zfs_size_bytes {
	my ($size) = @_;

	return undef if !defined($size);
	return undef if ref($size);
	return 0     if lc($size) eq 'none';
	return undef if $size !~ /\A([0-9]+(?:\.[0-9]+)?)\s*([BKMGTPE]?)(?:i?B)?\z/i;
	my $number = $1;
	my $unit   = uc($2);
	my %powers = ( '' => 0, B => 0, K => 1, M => 2, G => 3, T => 4, P => 5, E => 6 );

	return int( $number * ( 1024**$powers{$unit} ) );
} ## end sub _zfs_size_bytes

# _zfs_same_value
#
# Checks if a property's value is the one wanted, sizes as bytes, on and
# off without case, the rest exactly.
#
# Args...
#   - property :: The property.
#   - have :: The value in the inventory.
#   - want :: The value wanted.
#
# Returns 1 if the same, else 0.
#
# Example...
#   _zfs_same_value( 'recordsize', '16384', '16K' );    # 1
sub _zfs_same_value {
	my ( $property, $have, $want ) = @_;

	if ( $ZFS_SIZE_PROPERTIES{$property} ) {
		my $have_bytes = _zfs_size_bytes($have);
		my $want_bytes = _zfs_size_bytes($want);
		return 0 if !defined($have_bytes);
		return 0 if !defined($want_bytes);
		return 1 if $have_bytes == $want_bytes;
		return 0;
	}
	if ( $want =~ /\A(?:on|off)\z/i ) {
		return 1 if lc($have) eq lc($want);
	}
	return 1 if $have eq $want;
	return 0;
} ## end sub _zfs_same_value

=head2 package_drift

Compares the state a system's C<packages> var wants against the
packages and holds in an instance's inventory, for the host or one jail.
Returns an array ref of hash refs, sorted by package name, of C<package>,
C<wanted>, C<have>, what the inventory says, such as C<installed 1.2.3,
held>, and C<status>, C<ok>, C<drift>, or C<unknown>, with C<why> for
the last two.

C<latest> is C<unknown> when the inventory does not say if an update is
pending, as for an agent too old to report it.

A name in the mapping is checked as what it maps to for the instance,
shown as C<apache (apache24)>, and one mapped to C<~> is C<ok>, as it is
not packaged there. A language module, see L</LANGUAGE MODULES>, is
there if a package of it is, if the agent found it installed by cpan,
pip, or pecl, or for perl, if it is core in the instance's perl, except
on RHEL and its kin, which package core modules apart. Python and php
modules are checked for each version, shown as
C<python:requests@3.12> when there is more than one.

- state :: Hash ref of package names to states, as in C<packages>.

- packages :: Array ref of the inventory's packages, hash refs of
C<name>, C<version>, C<update_version>, and for language modules,
C<language>, C<language_version>, and C<module>.

- holds :: Array ref of the names held.

- known :: If false, the inventory has no packages for it, such as a
jail not running, so each is C<unknown>.

- versions, mapping, manual :: As in C<packages>, or the jail's.

- keys :: Array ref of the mapping keys of the instance, most specific
first, as from L</mapping_keys>.

- interpreters :: Array ref of its interpreters, hash refs of C<name>,
C<language>, C<language_version>, and C<version>. Empty, as from a agent
too old to report them, makes language modules not found C<unknown>.

- modules :: Array ref of its language modules no package installed,
hash refs of C<language>, C<language_version>, C<module>, C<version>,
and C<source>.

- modules_skipped :: If true, the last inventory skipped the language
modules, so those not packaged are C<unknown>.

    my $drift = package_drift( state => { curl => 'latest' }, packages => \@rows, holds => [], known => 1 );
    # [ { package => 'curl', wanted => 'latest', have => 'installed 8.9.0', status => 'drift',
    #     why => 'update to 8.9.1 pending' } ]

=cut

sub package_drift {
	my (%opts) = @_;

	my %installed;
	my %installed_lc;
	my %packaged;
	foreach my $row ( @{ $opts{packages} // [] } ) {
		next if !defined( $row->{name} );
		$installed{ $row->{name} } = $row;
		$installed_lc{ lc( $row->{name} ) } = $row;
		if ( defined( $row->{language} ) && defined( $row->{module} ) ) {
			push( @{ $packaged{ $row->{language} . '|' . module_key( $row->{language}, $row->{module} ) } }, $row );
		}
	}
	my %held;
	foreach my $held_name ( @{ $opts{holds} // [] } ) {
		$held{$held_name} = 1;
	}
	my %manual;
	foreach my $module ( @{ $opts{modules} // [] } ) {
		next if !defined( $module->{language} ) || !defined( $module->{module} );
		push(
			@{ $manual{ $module->{language} . '|' . module_key( $module->{language}, $module->{module} ) } },
			$module
		);
	}
	my %context = (
		installed    => \%installed,
		installed_lc => \%installed_lc,
		held         => \%held,
		packaged     => \%packaged,
		manual       => \%manual,
		defaults     => _interpreter_versions( $opts{interpreters} ),
		reported     => defined( ( $opts{interpreters} // [] )->[0] ) ? 1 : 0,
		skipped      => $opts{modules_skipped}                        ? 1 : 0,
		versions     => $opts{versions},
		manual_mode  => $opts{manual} // 'ignore',
		# RHEL and its kin package perl's core modules on their own.
		core_apart =>
			( grep { /\A(?:rhel|fedora|centos|rocky|almalinux|ol|amzn)\z/ } @{ $opts{keys} // [] } ) ? 1 : 0,
	);

	my @drift;
	my %wanted_modules;
	my $state = $opts{state} // {};
	foreach my $name ( sort( keys( %{$state} ) ) ) {
		my $wanted = $state->{$name};
		my $split  = split_module_name($name);
		if ( defined($split) && !defined( $split->{error} ) ) {
			$wanted_modules{ $split->{language} . '|' . module_key( $split->{language}, $split->{module} ) } = 1;
		}
		if ( !$opts{known} ) {
			push(
				@drift,
				{
					package => $name,
					wanted  => $wanted,
					have    => '',
					status  => 'unknown',
					why     => 'no packages in the inventory'
				}
			);
			next;
		} ## end if ( !$opts{known} )
		my $mapped = mapped_name( $opts{mapping}, $name, $opts{keys} );
		if ( defined($mapped) ) {
			if ( !defined( $mapped->[0] ) ) {
				push(
					@drift,
					{
						package => $name,
						wanted  => $wanted,
						have    => 'not packaged here',
						status  => 'ok',
						why     => undef
					}
				);
				next;
			} ## end if ( !defined( $mapped->[0] ) )
			push( @drift, _native_drift( $name . ' (' . $mapped->[0] . ')', $mapped->[0], $wanted, \%context ) );
			next;
		} ## end if ( defined($mapped) )
		if ( defined($split) ) {
			push( @drift, _module_drift( $name, $split, $wanted, \%context ) );
			next;
		}
		push( @drift, _native_drift( $name, $name, $wanted, \%context ) );
	} ## end foreach my $name ( sort( keys( %{$state} ) ) )

	# Modules cpan, pip, or pecl put in that the CMDB does not name.
	if ( $opts{known} && ( $context{manual_mode} eq 'unexpected' || $context{manual_mode} eq 'all' ) ) {
		foreach my $key ( sort( keys(%manual) ) ) {
			next if $wanted_modules{$key};
			foreach my $module ( @{ $manual{$key} } ) {
				next if ( $module->{source} // '' ) ne 'manual';
				push(
					@drift,
					{
						package => $module->{language} . ':' . $module->{module},
						wanted  => '',
						have    => _manual_have($module),
						status  => 'drift',
						why     => 'installed manually, not in the CMDB'
					}
				);
			} ## end foreach my $module ( @{ $manual{$key} } )
		} ## end foreach my $key ( sort( keys(%manual) ) )
	} ## end if ( $opts{known} && ( $context{manual_mode...}))

	return \@drift;
} ## end sub package_drift

# _native_drift
#
# Works out the drift item of one name the package manager knows, for
# package_drift.
#
# Args...
#   - shown :: What to show as the package, such as 'apache (apache24)'.
#   - name :: The package name to look for.
#   - wanted :: present, latest, held, or absent.
#   - context :: The hash ref package_drift builds, with installed,
#     installed_lc, and held.
#
# Returns the item hash ref, see package_drift. A name not installed as
# is matches one ignoring case, as pkg and pacman do.
#
# Example...
#   _native_drift( 'curl', 'curl', 'latest', $context );
#   # { package => 'curl', wanted => 'latest', have => 'installed 8.9.0', status => 'drift', why => 'update to 8.9.1 pending' }
sub _native_drift {
	my ( $shown, $name, $wanted, $context ) = @_;

	my %item = ( package => $shown, wanted => $wanted, have => '', status => 'ok', why => undef );
	my $row  = $context->{installed}{$name} // $context->{installed_lc}{ lc($name) };
	my $held = 0;
	if ( defined($row) && $context->{held}{ $row->{name} } ) {
		$held = 1;
	}
	if ( !defined($row) ) {
		$item{have} = 'not installed';
	} else {
		$item{have} = 'installed ' . ( $row->{version} // 'unknown' );
		if ($held) {
			$item{have} .= ', held';
		}
	}
	if ( $wanted eq 'absent' ) {
		if ( defined($row) ) {
			$item{status} = 'drift';
			$item{why}    = 'installed';
		}
	} elsif ( !defined($row) ) {
		$item{status} = 'drift';
		$item{why}    = 'not installed';
	} elsif ( $wanted eq 'held' && !$held ) {
		$item{status} = 'drift';
		$item{why}    = 'not held';
	} elsif ( $wanted eq 'latest' ) {
		my $update = $row->{update_version};
		if ( !defined($update) ) {
			$item{status} = 'unknown';
			$item{why}    = 'pending updates not known';
		} elsif ( $update ne '' ) {
			$item{status} = 'drift';
			$item{why}    = 'update to ' . $update . ' pending';
		}
	} ## end elsif ( $wanted eq 'latest' )

	return \%item;
} ## end sub _native_drift

# _module_drift
#
# Works out the drift items of one LANGUAGE:MODULE name, one per version
# for python and php, for package_drift.
#
# Args...
#   - name :: The name as in the state.
#   - split :: The hash ref from split_module_name.
#   - wanted :: present, latest, held, or absent.
#   - context :: The hash ref package_drift builds.
#
# Returns a list of item hash refs, see package_drift.
#
# Example...
#   _module_drift( 'python:requests', split_module_name('python:requests'), 'present', $context );
#   # ( { package => 'python:requests', wanted => 'present', have => 'installed py311-requests 2.32.3',
#   #     status => 'ok', why => undef } )
sub _module_drift {
	my ( $name, $split, $wanted, $context ) = @_;

	my %base = ( package => $name, wanted => $wanted, have => '', status => 'unknown', why => undef );
	if ( defined( $split->{error} ) ) {
		return { %base, why => $split->{error} };
	}
	my $language = $split->{language};
	my $key      = $language . '|' . module_key( $language, $split->{module} );

	my @versions = (undef);
	if ( $language ne 'perl' ) {
		@versions = ();
		if ( defined( $split->{version} ) ) {
			@versions = ( $split->{version} );
		} elsif ( ref( $context->{versions} ) eq 'HASH' && defined( $context->{versions}{$language} ) ) {
			my $given = $context->{versions}{$language};
			@versions = ref($given) eq 'ARRAY' ? @{$given} : ($given);
		} elsif ( defined( $context->{defaults}{$language} ) ) {
			@versions = ( $context->{defaults}{$language} );
		}
		if ( !defined( $versions[0] ) ) {
			my $why = 'no version of ' . $language . ' to check it for, set versions.' . $language;
			if ( !$context->{reported} ) {
				$why .= ', or upgrade the agent, which does not report interpreters';
			}
			return { %base, why => $why };
		}
	} ## end if ( $language ne 'perl' )

	my @items;
	foreach my $version (@versions) {
		my %item = %base;
		if ( defined($version) && defined( $versions[1] ) ) {
			$item{package} = $language . ':' . $split->{module} . '@' . $version;
		}
		my ($row)
			= grep { _module_version_matches( $_->{language_version}, $version, $context->{defaults}{$language} ) }
			@{ $context->{packaged}{$key} // [] };
		my ($module)
			= grep { _module_version_matches( $_->{language_version}, $version, undef ) }
			@{ $context->{manual}{$key} // [] };
		my $core;
		if ( !defined($row) && !defined($module) && $language eq 'perl' && !$context->{core_apart} ) {
			$core = is_core_module( $split->{module}, $context->{defaults}{perl_full} );
		}

		if ( defined($row) ) {
			my $native = _native_drift( $row->{name}, $row->{name}, $wanted, $context );
			$item{have} = 'installed ' . $row->{name} . ' ' . ( $row->{version} // 'unknown' );
			$item{have} .= ', held' if $context->{held}{ $row->{name} };
			$item{status} = $native->{status};
			$item{why}    = $native->{why};
		} elsif ( defined($module) && ( $module->{source} // '' ) eq 'core' ) {
			$item{have}   = 'core in ' . $language;
			$item{status} = $wanted eq 'absent' ? 'drift'                       : 'ok';
			$item{why}    = $wanted eq 'absent' ? 'core, so can not be removed' : undef;
		} elsif ( defined($module) ) {
			$item{have} = _manual_have($module);
			if ( $wanted eq 'absent' ) {
				$item{status} = 'drift';
				$item{why}    = 'installed manually, which package_config can not remove';
			} elsif ( $wanted eq 'held' ) {
				$item{status} = 'drift';
				$item{why}    = 'installed manually, so can not be held';
			} elsif ( $context->{manual_mode} eq 'all' ) {
				$item{status} = 'drift';
				$item{why}    = 'installed manually, not by the package manager';
			} elsif ( $wanted eq 'latest' ) {
				$item{status} = 'unknown';
				$item{why}    = 'installed manually, so updates are not known';
			} else {
				$item{status} = 'ok';
			}
		} elsif ($core) {
			$item{have}   = 'core in perl ' . $context->{defaults}{perl_full};
			$item{status} = $wanted eq 'absent' ? 'drift'                       : 'ok';
			$item{why}    = $wanted eq 'absent' ? 'core, so can not be removed' : undef;
		} else {
			$item{have} = 'not installed';
			$item{have} .= ' for ' . $language . ' ' . $version if defined($version);
			if ( $wanted eq 'absent' ) {
				$item{status} = 'ok';
			} elsif ( !$context->{reported} ) {
				$item{why} = 'not installed by a package, and the agent does not report language modules';
			} elsif ( $context->{skipped} ) {
				$item{why} = 'not installed by a package, and the last inventory skipped language modules';
			} elsif ( $language eq 'perl' && !defined( $context->{defaults}{perl_full} ) ) {
				$item{why} = 'not installed, or core in a perl whose version is not known';
			} else {
				$item{status} = 'drift';
				$item{why}    = 'not installed';
			}
		} ## end else [ if ( defined($row) ) ]
		push( @items, \%item );
	} ## end foreach my $version (@versions)

	return @items;
} ## end sub _module_drift

# _module_version_matches
#
# Says if a package or module of a language version counts for the
# version wanted, for _module_drift.
#
# Args...
#   - have :: The language_version of the row, undef where the name has
#     none, as Debian's python3-NAME.
#   - want :: The version wanted, undef for perl, which takes any.
#   - default :: The version the instance's interpreter is, for a row
#     without one, undef if not known.
#
# Returns 1 if it counts, else 0. A row of only the major version, as
# SUSE's php8-NAME, counts for any of that major.
#
# Example...
#   _module_version_matches( '8', '8.3', undef );    # 1
sub _module_version_matches {
	my ( $have, $want, $default ) = @_;

	return 1 if !defined($want);
	if ( !defined($have) ) {
		return 1 if !defined($default) || $default eq $want;
		return 0;
	}
	return 1 if $have eq $want;
	return 1 if $have =~ /\A[0-9]+\z/ && $want =~ /\A\Q$have\E\./;

	return 0;
} ## end sub _module_version_matches

# _manual_have
#
# Says what is installed of a module no package installed, for the have
# of a drift item.
#
# Args...
#   - module :: The language module hash ref.
#
# Returns a string, such as 'installed manually 1.7047'.
#
# Example...
#   _manual_have( { module => 'App::cpanminus', version => '1.7047', source => 'manual' } );    # 'installed manually 1.7047'
sub _manual_have {
	my ($module) = @_;

	my $have = 'installed manually';
	if ( ( $module->{source} // '' ) eq 'unknown' ) {
		$have = 'installed, by what not known';
	}

	return $have . ' ' . ( $module->{version} // 'unknown' );
} ## end sub _manual_have

# _interpreter_versions
#
# Picks the version of each language an instance has from its
# interpreters, python3 over python, for package_drift.
#
# Args...
#   - interpreters :: Array ref of hash refs of name, language,
#     language_version, and version, may be undef.
#
# Returns a hash ref of languages to their X.Y, and perl_full, perl's
# whole version.
#
# Example...
#   _interpreter_versions( [ { name => 'python3', language => 'python', language_version => '3.11' } ] );    # { python => '3.11' }
sub _interpreter_versions {
	my ($interpreters) = @_;

	my %versions;
	my %rank;
	foreach my $interpreter ( sort { ( $a->{name} // '' ) cmp( $b->{name} // '' ) } @{ $interpreters // [] } ) {
		my $language = $interpreter->{language};
		next if !defined($language) || !defined( $interpreter->{language_version} );
		my $rank = ( $interpreter->{name} // '' ) eq 'python' ? 1 : 0;
		next if defined( $rank{$language} ) && $rank{$language} <= $rank;
		$rank{$language}     = $rank;
		$versions{$language} = $interpreter->{language_version};
		$versions{perl_full} = $interpreter->{version} if $language eq 'perl';
	}

	return \%versions;
} ## end sub _interpreter_versions

=head2 split_module_name

Splits a C<LANGUAGE:MODULE[@VERSION]> name, see L</LANGUAGE MODULES>.
Returns undef if the name is not one, else a hash ref of C<language>,
C<module>, with perl's C<-> as C<::>, C<version>, undef if not given, and
C<error>, if it is not valid.

    split_module_name('python:requests@3.12');    # { language => 'python', module => 'requests', version => '3.12' }
    split_module_name('libssl3:amd64');           # undef

=cut

sub split_module_name {
	my ($name) = @_;

	return undef if !defined($name) || ref($name);
	return undef if $name !~ /\A(perl|python|php):(.*)\z/;
	my ( $language, $rest ) = ( $1, $2 );

	my %split = ( language => $language, module => $rest, version => undef );
	if ( $rest =~ /\A(.*)\@([^\@]*)\z/ ) {
		$split{module}  = $1;
		$split{version} = $2;
	}
	if ( defined( $split{version} ) ) {
		if ( $language eq 'perl' ) {
			$split{error} = 'perl modules are not versioned by perl';
		} elsif ( $split{version} !~ /\A[0-9]+(?:\.[0-9]+)?\z/ ) {
			$split{error} = 'version "' . $split{version} . '" is not like 3.12';
		}
	}
	my $module = $split{module};
	if ( $language eq 'perl' ) {
		if ( $module !~ /\A[A-Za-z_][A-Za-z0-9_]*(?:(?:::|-)[A-Za-z0-9_]+)*\z/ ) {
			$split{error} //= 'not a perl module name';
		}
		$module =~ s/-/::/g;
		$split{module} = $module;
	} elsif ( $language eq 'python' ) {
		if ( $module !~ /\A[A-Za-z0-9](?:[A-Za-z0-9._-]*[A-Za-z0-9])?\z/ ) {
			$split{error} //= 'not a python distribution name';
		}
	} elsif ( $module !~ /\A[A-Za-z0-9_]+(?:-[A-Za-z0-9_]+)*\z/ ) {
		$split{error} //= 'not a php extension name';
	}

	return \%split;
} ## end sub split_module_name

=head2 module_key

Normalizes a module name of a language so two spellings compare equal,
lower cased, perl with C<::>, and python with runs of C<-_.> as C<->, as
agents report them.

    module_key( 'perl', 'JSON-XS' );    # 'json::xs'

=cut

sub module_key {
	my ( $language, $module ) = @_;

	return undef if !defined($module);
	my $key = lc($module);
	if ( ( $language // '' ) eq 'perl' ) {
		$key =~ s/-/::/g;
	} elsif ( ( $language // '' ) eq 'python' ) {
		$key =~ s/[-_.]+/-/g;
	}

	return $key;
} ## end sub module_key

=head2 mapping_keys

Gives the keys a C<packages> mapping is looked up by for an instance,
most specific first, from its inventory's C<distro>, C<distro_version>,
and C<distro_like>, the same as agents do. See L</LANGUAGE MODULES>.

    mapping_keys( 'rocky', '9.4', 'rhel centos fedora' );    # ( 'rocky/9', 'rocky', 'rhel', 'centos', 'fedora' )
    mapping_keys( 'freebsd', '14.3-RELEASE-p4', undef );    # ( 'freebsd/14', 'freebsd' )

=cut

sub mapping_keys {
	my ( $distro, $distro_version, $distro_like ) = @_;

	my @keys;
	my $id = lc( $distro // '' );
	if ( $id ne '' ) {
		if ( ( $distro_version // '' ) =~ /\A([0-9]+)/ ) {
			push( @keys, $id . '/' . $1 );
		}
		push( @keys, $id );
	}
	foreach my $like ( split( /\s+/, lc( $distro_like // '' ) ) ) {
		next if $like eq '' || grep { $_ eq $like } @keys;
		push( @keys, $like );
	}

	return @keys;
} ## end sub mapping_keys

=head2 mapped_name

Looks a name up in a C<packages> mapping by the instance's keys, from
L</mapping_keys>. Returns undef if it has none for them, else a array
ref of the name it maps to, empty for C<~>.

    mapped_name( { apache => { debian => 'apache2' } }, 'apache', [ 'ubuntu', 'debian' ] );    # [ 'apache2' ]

=cut

sub mapped_name {
	my ( $mapping, $name, $keys ) = @_;

	return undef if ref($mapping) ne 'HASH' || ref( $mapping->{$name} ) ne 'HASH';
	foreach my $key ( @{ $keys // [] } ) {
		next if !exists( $mapping->{$name}{$key} );
		my $native = $mapping->{$name}{$key};
		return [] if !defined($native) || $native eq '~' || $native eq '';
		return [$native];
	}

	return undef;
} ## end sub mapped_name

=head2 is_core_module

Returns 1 if a perl module is core in a perl version, such as
C<5.40.1>, as from L<Module::CoreList>, else 0. A perl newer than it
knows is taken as the newest it does.

    is_core_module( 'Data::Dumper', '5.40.1' );    # 1

=cut

sub is_core_module {
	my ( $module, $perl_version ) = @_;

	return 0 if !defined($perl_version) || $perl_version !~ /\A([0-9]+)\.([0-9]+)(?:\.([0-9]+))?\z/;
	my $numeric = sprintf( '%d.%03d%03d', $1, $2, $3 // 0 );
	require Module::CoreList;

	my $known;
	foreach my $release ( keys(%Module::CoreList::version) ) {
		next              if $release !~ /\A[0-9.]+\z/ || $release > $numeric;
		$known = $release if !defined($known)          || $release > $known;
	}
	return 0 if !defined($known);
	return 1 if exists( $Module::CoreList::version{$known}{$module} );

	return 0;
} ## end sub is_core_module

=head2 parse_amount

Turns a resource amount from the services var into the number its
resource counts in, the same as the agent does. Bytes take a number or
one with a C<k>, C<m>, C<g>, or C<t> suffix, binary, such as C<2g>. A
percent is a number with or without C<%>, of one CPU. A count is a plain
number. Dies saying why if it is not one.

    parse_amount( '2g', 'bytes' );      # 2147483648
    parse_amount( '50%', 'percent' );   # 50

=cut

sub parse_amount {
	my ( $value, $unit ) = @_;

	die("no amount\n") if !defined($value) || ref($value) || JSON::is_bool($value);
	my $text = "$value";
	$text =~ s/\A\s+|\s+\z//g;
	if ( $unit eq 'bytes' ) {
		if ( $text =~ /\A([0-9]+)\s*([kmgt])?b?\z/i ) {
			my %scale = ( k => 1024, m => 1024**2, g => 1024**3, t => 1024**4 );
			return $1 * ( defined($2) ? $scale{ lc($2) } : 1 );
		}
		die( '"' . $value . "\" is not a size, a number of bytes or one with k, m, g, or t\n" );
	}
	if ( $unit eq 'percent' ) {
		return $1 + 0 if $text =~ /\A([0-9]+)\s*%?\z/;
		die( '"' . $value . "\" is not a percent\n" );
	}
	return $text + 0 if $text =~ /\A[0-9]+\z/;
	die( '"' . $value . "\" is not a count\n" );
} ## end sub parse_amount

=head2 resource_errors

Checks the C<resources> of a service or jail in the services var, a
hash ref of resource names to amounts or null. Takes it, the hash ref of
allowed resources to their units, C<%SERVICE_RESOURCE_UNITS> or
C<%JAIL_RESOURCE_UNITS>, and what it is for. Returns a list of what is
wrong, empty if nothing.

    my @errors = resource_errors( { memory => '2g', disk => 1 }, \%SERVICE_RESOURCE_UNITS, 'nginx' );
    # ( 'resource "disk" of nginx is not one of cpu, memory, tasks' )

=cut

sub resource_errors {
	my ( $resources, $units, $what ) = @_;

	return ( 'resources of ' . $what . ' is not a hash' ) if ref($resources) ne 'HASH';
	my @errors;
	foreach my $resource ( sort( keys( %{$resources} ) ) ) {
		if ( !defined( $units->{$resource} ) ) {
			push( @errors,
					  'resource "'
					. $resource . '" of '
					. $what
					. ' is not one of '
					. join( ', ', sort( keys( %{$units} ) ) ) );
			next;
		}
		next if !defined( $resources->{$resource} );
		my $amount = eval { parse_amount( $resources->{$resource}, $units->{$resource} ) };
		if ( !defined($amount) ) {
			my $error = $EVAL_ERROR;
			$error =~ s/\s+\z//;
			push( @errors, $resource . ' of ' . $what . ': ' . $error );
		}
	} ## end foreach my $resource ( sort( keys( %{$resources...})))

	return @errors;
} ## end sub resource_errors

=head2 resource_drift

Compares the C<resources> and C<jails> of a services var with the
resource limits in the inventory. Returns an array ref of hash refs,
one per resource named, sorted, of C<kind>, C<service_resource> or
C<jail_resource>, C<subject>, the service or jail, C<resource>,
C<wanted>, the amount as a number or undef for lifted, C<have>, the
amount in the inventory or undef, and C<status>, C<ok>, C<drift>, or
C<unknown>, with C<why> for the last two. A systemd unit is matched with
or without C<.service>.

- services :: The services var, its C<resources> and C<jails> used.

- limits :: Array ref of the instance's inventory resource limits, hash
refs of C<subject_kind>, C<subject>, C<resource>, C<action>, C<amount>,
and C<per>.

- known :: If false, the inventory has no resource limits section for
it, such as with C<services.resource_limits> in its C<inventory_skip>, so each is
C<unknown>.

    my $drift = resource_drift( services => { resources => { nginx => { memory => '2g' } } }, limits => \@rows, known => 1 );
    # [ { kind => 'service_resource', subject => 'nginx', resource => 'memory', wanted => 2147483648, have => undef,
    #     status => 'drift', why => 'not limited' } ]

=cut

sub resource_drift {
	my (%opts) = @_;

	my %have;
	foreach my $row ( @{ $opts{limits} // [] } ) {
		next if defined( $row->{per} ) && $row->{per} ne '';
		my $kind = $row->{subject_kind} // '';
		my $name = $row->{subject}      // '';
		next if $kind eq 'service' && ( $row->{action} // '' ) ne 'limit';
		next if $kind eq 'jail'    && ( $row->{action} // '' ) ne 'deny';
		$have{$kind}{$name}{ $row->{resource} // '' } = $row->{amount};
		if ( $kind eq 'service' ) {
			( my $bare = $name ) =~ s/\.service\z//;
			$have{$kind}{$bare}{ $row->{resource} // '' } //= $row->{amount};
		}
	} ## end foreach my $row ( @{ $opts{limits} // [] } )

	my @drift;
	my $services = $opts{services} // {};
	my @wanted;
	if ( ref( $services->{resources} ) eq 'HASH' ) {
		foreach my $service ( sort( keys( %{ $services->{resources} } ) ) ) {
			push(
				@wanted,
				[
					'service_resource', 'service',
					$service,           $services->{resources}{$service},
					\%SERVICE_RESOURCE_UNITS
				]
			);
		} ## end foreach my $service ( sort( keys( %{ $services->...})))
	} ## end if ( ref( $services->{resources} ) eq 'HASH')
	if ( ref( $services->{jails} ) eq 'HASH' ) {
		foreach my $jail ( sort( keys( %{ $services->{jails} } ) ) ) {
			my $entry = $services->{jails}{$jail};
			next if ref($entry) ne 'HASH';
			push( @wanted, [ 'jail_resource', 'jail', $jail, $entry->{resources} // {}, \%JAIL_RESOURCE_UNITS ] );
		}
	}
	foreach my $want (@wanted) {
		my ( $kind, $subject_kind, $subject, $resources, $units ) = @{$want};
		next if ref($resources) ne 'HASH';
		foreach my $resource ( sort( keys( %{$resources} ) ) ) {
			next if !defined( $units->{$resource} );
			my $amount;
			if ( defined( $resources->{$resource} ) ) {
				$amount = eval { parse_amount( $resources->{$resource}, $units->{$resource} ) };
				next if !defined($amount);
			}
			my %item = (
				kind     => $kind,
				subject  => $subject,
				resource => $resource,
				wanted   => $amount,
				have     => $have{$subject_kind}{$subject}{$resource},
				status   => 'ok',
				why      => undef,
			);
			if ( !$opts{known} ) {
				$item{have}   = undef;
				$item{status} = 'unknown';
				$item{why}    = 'no resource limits in the inventory';
			} elsif ( ( defined($amount) ? $amount : '' ) ne ( defined( $item{have} ) ? $item{have} : '' ) ) {
				$item{status} = 'drift';
				if ( !defined( $item{have} ) ) {
					$item{why} = 'not limited';
				} elsif ( !defined($amount) ) {
					$item{why} = 'limited to ' . $item{have};
				} else {
					$item{why} = 'limited to ' . $item{have} . ' not ' . $amount;
				}
			} ## end elsif ( ( defined($amount) ? $amount : '' ) ne...)
			push( @drift, \%item );
		} ## end foreach my $resource ( sort( keys( %{$resources...})))
	} ## end foreach my $want (@wanted)

	return \@drift;
} ## end sub resource_drift

=head2 validate_network

Checks a C<network> var, see L</NETWORK>, the same checks as
L<System::InvAndConf::Network::Config/check_config> makes on the agent. Returns a
list of what is wrong, empty if it is fine.

    my @errors = validate_network( { interfaces => { bond0 => { kind => 'bond', mode => 'fast' } } } );

=cut

sub validate_network {
	my ($config) = @_;

	return ('it is not a hash') if ref($config) ne 'HASH';
	my @errors;
	foreach my $key ( sort( keys( %{$config} ) ) ) {
		push( @errors, 'unknown key "' . $key . '", only interfaces, routes, and lldp' )
			if $key !~ /\A(?:interfaces|routes|lldp)\z/;
	}
	push( @errors, _lldp_errors( $config->{lldp} ) ) if exists( $config->{lldp} );
	my $interfaces = $config->{interfaces} // {};
	if ( ref($interfaces) ne 'HASH' ) {
		push( @errors, 'interfaces is not a hash of interface names to hashes' );
		$interfaces = {};
	}
	foreach my $name ( sort( keys( %{$interfaces} ) ) ) {
		if ( !_valid_interface_name($name) ) {
			push( @errors, 'interface name "' . $name . '" is not valid' );
			next;
		}
		my $entry = $interfaces->{$name};
		if ( ref($entry) ne 'HASH' ) {
			push( @errors, $name . ' is not a hash' );
			next;
		}
		my $kind = $entry->{kind} // 'physical';
		if ( ref($kind) || !$NETWORK_KINDS{$kind} ) {
			push( @errors, 'kind of ' . $name . ' is not ' . join( ', ', sort( keys(%NETWORK_KINDS) ) ) );
			next;
		}
		foreach my $key ( sort( keys( %{$entry} ) ) ) {
			next
				if $key
				=~ /\A(?:kind|state|addresses|dhcp|gateway|gateway6|mtu|members|mode|parent|vlan_id|stp|description|arp|link)\z/;
			push( @errors, 'unknown key "' . $key . '" of ' . $name );
		}
		my $state = $entry->{state} // 'present';
		if ( ref($state) || $state !~ /\A(?:present|absent)\z/ ) {
			push( @errors, 'state of ' . $name . ' is not present or absent' );
		}
		# read as the agent reads them, so "no" is off
		foreach my $switch_key (qw(dhcp stp)) {
			next if !defined( $entry->{$switch_key} );
			push( @errors, $switch_key . ' of ' . $name . ' must be true or false' )
				if !defined( _switch( $entry->{$switch_key} ) );
		}
		my $dhcp_on = ( _switch( $entry->{dhcp} ) // 'off' ) eq 'on';
		if ( defined( $entry->{addresses} ) ) {
			if ( ref( $entry->{addresses} ) ne 'ARRAY' ) {
				push( @errors, 'addresses of ' . $name . ' is not a array' );
			} else {
				foreach my $address ( @{ $entry->{addresses} } ) {
					my $family = _cidr_family($address);
					if ( !defined($family) ) {
						push( @errors,
								  'address "'
								. ( $address // '' ) . '" of '
								. $name
								. ' is not an address with a prefix length' );
					} elsif ( $dhcp_on && $family eq 'inet' ) {
						push( @errors, $name . ' has dhcp and an IPv4 address' );
					}
				} ## end foreach my $address ( @{ $entry->{addresses} } )
			} ## end else [ if ( ref( $entry->{addresses} ) ne 'ARRAY')]
		} ## end if ( defined( $entry->{addresses} ) )
		foreach my $pair ( [ gateway => 'inet' ], [ gateway6 => 'inet6' ] ) {
			my ( $key, $family ) = @{$pair};
			next if !defined( $entry->{$key} );
			if ( ( _address_family( $entry->{$key} ) // '' ) ne $family ) {
				push( @errors,
						  $key . ' "'
						. ( ref( $entry->{$key} ) ? '' : $entry->{$key} ) . '" of '
						. $name
						. ' is not a '
						. ( $family eq 'inet' ? 'IPv4' : 'IPv6' )
						. ' address' );
			}
		} ## end foreach my $pair ( [ gateway => 'inet' ], [ gateway6...])
		if (
			defined( $entry->{mtu} )
			&& (   ref( $entry->{mtu} )
				|| $entry->{mtu} !~ /\A[0-9]+\z/
				|| $entry->{mtu} < 68
				|| $entry->{mtu} > 65535 )
			)
		{
			push( @errors, 'mtu of ' . $name . ' is not 68 to 65535' );
		} ## end if ( defined( $entry->{mtu} ) && ( ref( $entry...)))
		if ( $kind eq 'bond' || $kind eq 'bridge' ) {
			if ( defined( $entry->{members} ) && ref( $entry->{members} ) ne 'ARRAY' ) {
				push( @errors, 'members of ' . $name . ' is not a array of interfaces' );
			} elsif ( $state eq 'present' && !@{ $entry->{members} // [] } ) {
				push( @errors, $name . ' needs members, a array of interfaces' );
			} else {
				foreach my $member ( @{ $entry->{members} // [] } ) {
					if ( !_valid_interface_name($member) ) {
						push( @errors,
								  'member "'
								. ( ref($member) ? '' : $member // '' ) . '" of '
								. $name
								. ' is not a interface name' );
					} elsif ( $member eq $name ) {
						push( @errors, $name . ' can not be its own member' );
					}
				} ## end foreach my $member ( @{ $entry->{members} // []...})
			} ## end else [ if ( defined( $entry->{members} ) && ref( ...))]
		} elsif ( defined( $entry->{members} ) ) {
			push( @errors, 'members of ' . $name . ' is only for a bond or bridge' );
		}
		if ( defined( $entry->{mode} ) ) {
			if ( $kind ne 'bond' ) {
				push( @errors, 'mode of ' . $name . ' is only for a bond' );
			} elsif ( ref( $entry->{mode} ) || !defined( _bond_mode( $entry->{mode} ) ) ) {
				push( @errors,
						  'mode "'
						. ( ref( $entry->{mode} ) ? '' : $entry->{mode} ) . '" of '
						. $name
						. ' is not '
						. join( ', ', sort( keys(%BOND_MODES) ), sort( keys(%LAGG_PROTOS) ) ) );
			}
		} ## end if ( defined( $entry->{mode} ) )
		if ( $kind eq 'vlan' ) {
			if ( $state eq 'present' && !_valid_interface_name( $entry->{parent} ) ) {
				push( @errors, $name . ' needs a parent interface' );
			}
			if (
				$state eq 'present'
				&& (  !defined( $entry->{vlan_id} )
					|| ref( $entry->{vlan_id} )
					|| $entry->{vlan_id} !~ /\A[0-9]+\z/
					|| $entry->{vlan_id} < 1
					|| $entry->{vlan_id} > 4094 )
				)
			{
				push( @errors, $name . ' needs a vlan_id of 1 to 4094' );
			} ## end if ( $state eq 'present' && ( !defined( $entry...)))
		} else {
			push( @errors, 'parent of ' . $name . ' is only for a vlan' )  if defined( $entry->{parent} );
			push( @errors, 'vlan_id of ' . $name . ' is only for a vlan' ) if defined( $entry->{vlan_id} );
		}
		if ( defined( $entry->{stp} ) && $kind ne 'bridge' ) {
			push( @errors, 'stp of ' . $name . ' is only for a bridge' );
		}
		# What the agent takes, as it lands in files a shell reads.
		if (
			defined( $entry->{description} )
			&& (   ref( $entry->{description} )
				|| length( $entry->{description} ) > 64
				|| $entry->{description} !~ /\A[A-Za-z0-9 _.,:\/+@-]*\z/ )
			)
		{
			push( @errors,
					  'description of '
					. $name
					. ' must be up to 64 characters of letters, digits, spaces, and _.,:/+@-' );
		} ## end if ( defined( $entry->{description} ) && (...))
		if ( defined( $entry->{arp} ) && !defined( _switch( $entry->{arp} ) ) ) {
			push( @errors, 'arp of ' . $name . ' must be true or false' );
		}
		if ( defined( $entry->{link} ) ) {
			push( @errors, map { $_ . ' of ' . $name } _link_errors( $entry->{link} ) );
		}
	} ## end foreach my $name ( sort( keys( %{$interfaces} )...))

	my $routes = $config->{routes} // [];
	if ( ref($routes) ne 'ARRAY' ) {
		push( @errors, 'routes is not a array' );
		$routes = [];
	}
	my $number = 0;
	foreach my $route ( @{$routes} ) {
		$number++;
		if ( ref($route) ne 'HASH' ) {
			push( @errors, 'route ' . $number . ' is not a hash' );
			next;
		}
		foreach my $key ( sort( keys( %{$route} ) ) ) {
			push( @errors, 'unknown key "' . $key . '" of route ' . $number )
				if $key !~ /\A(?:destination|gateway|interface|metric)\z/;
		}
		my $family = _cidr_family( $route->{destination} );
		if ( !defined($family) ) {
			push( @errors, 'route ' . $number . ' needs a destination as CIDR' );
		} elsif ( ( _address_family( $route->{gateway} ) // '' ) ne $family ) {
			push( @errors, 'route ' . $number . ' needs a gateway of the same family as its destination' );
		}
		if ( defined( $route->{interface} ) && !_valid_interface_name( $route->{interface} ) ) {
			push( @errors, 'interface of route ' . $number . ' is not a interface name' );
		}
		if ( defined( $route->{metric} ) && ( ref( $route->{metric} ) || $route->{metric} !~ /\A[0-9]+\z/ ) ) {
			push( @errors, 'metric of route ' . $number . ' is not a number' );
		}
	} ## end foreach my $route ( @{$routes} )

	return @errors;
} ## end sub validate_network

=head2 network_drift

Compares a C<network> var with the interfaces, addresses, and routes in
the inventory. Returns an array ref of hash refs of C<kind>,
C<network_interface>, C<network_route>, or C<network_lldp>, C<name>,
the interface, or the destination and gateway, C<wanted>, C<have>,
C<status>, C<ok>, C<drift>, or C<unknown>, and C<why>. An interface is
C<drift> when its kind, MTU, members, mode, parent, VLAN ID,
description, ARP, addresses, gateways, or link settings are not as
wanted, C<why> saying which, or it is there when wanted absent. A link
setting the inventory does not have is not held against it, as not
every driver reports every one.
A DHCP interface's IPv4 addresses are not checked. A route is C<drift>
when the inventory has no such route.

With C<firmware_agent> in C<lldp>, each physical interface its
C<interfaces> patterns match that has a firmware LLDP agent, by the
private flags in the inventory, is a C<network_lldp> row, C<drift> if
the agent is not as wanted. One whose C<link> sets that flag itself is
left to its C<network_interface> row.

- network :: The var, valid.

- interfaces :: Array ref of the instance's inventory interfaces, hash
refs of C<name>, C<kind>, C<mtu>, C<members>, C<mode>, C<parent>,
C<vlan_id>, C<stp>, C<description>, and C<arp>.

- addresses :: Array ref of hash refs of C<interface>, C<address>, and
C<prefix_length>.

- routes :: Array ref of hash refs of C<destination>, C<gateway>,
C<interface>, C<family>, and C<kind>.

- link_settings :: Array ref of hash refs of C<interface>, C<group>,
C<name>, and C<value>, the link_settings inventory.

- known :: If false, the inventory has no interfaces for it, so each
is C<unknown>.

    my $drift = network_drift( network => $vars->{network}, interfaces => \@interfaces, addresses => \@addresses, routes => \@routes, known => 1 );

=cut

sub network_drift {
	my (%opts) = @_;

	my $network = $opts{network} // {};
	my %have    = map { $_->{name} => $_ } @{ $opts{interfaces} // [] };
	my %addresses_of;
	foreach my $address ( @{ $opts{addresses} // [] } ) {
		next if !defined( $address->{interface} ) || !defined( $address->{address} );
		$addresses_of{ $address->{interface} }{ lc( $address->{address} ) . '/' . ( $address->{prefix_length} // '' ) }
			= 1;
	}
	my @routes = @{ $opts{routes} // [] };
	my %settings_of;
	foreach my $setting ( @{ $opts{link_settings} // [] } ) {
		next if !defined( $setting->{interface} ) || !defined( $setting->{group} ) || !defined( $setting->{name} );
		$settings_of{ $setting->{interface} }{ $setting->{group} }{ $setting->{name} } = $setting->{value};
	}

	my @drift;
	my $interfaces = $network->{interfaces} // {};
	foreach my $name ( sort( keys( %{$interfaces} ) ) ) {
		my $entry = $interfaces->{$name};
		next if ref($entry) ne 'HASH';
		my $kind  = $entry->{kind}  // 'physical';
		my $state = $entry->{state} // 'present';
		my %item  = (
			kind   => 'network_interface',
			name   => $name,
			wanted => $state eq 'absent' ? 'absent' : $kind,
			have   => undef,
			status => 'ok',
			why    => undef
		);
		if ( !$opts{known} ) {
			$item{status} = 'unknown';
			$item{why}    = 'no interfaces in the inventory';
			push( @drift, \%item );
			next;
		}
		my $row = $have{$name};
		$item{have} = defined($row) ? ( $row->{kind} // 'present' ) : 'absent';
		if ( $state eq 'absent' ) {
			if ( defined($row) ) {
				$item{status} = 'drift';
				$item{why}    = 'still there';
			}
			push( @drift, \%item );
			next;
		}
		if ( !defined($row) ) {
			$item{status} = 'drift';
			$item{why}    = 'not there';
			push( @drift, \%item );
			next;
		}
		my @why;
		if ( ( $row->{kind} // '' ) ne $kind && !( $kind eq 'bond' && ( $row->{kind} // '' ) eq 'lagg' ) ) {
			push( @why, 'is a ' . ( $row->{kind} // 'unknown kind' ) . ' not a ' . $kind );
		}
		if ( defined( $entry->{mtu} ) && ( $row->{mtu} // '' ) ne $entry->{mtu} ) {
			push( @why, 'mtu ' . ( $row->{mtu} // 'unknown' ) . ' not ' . $entry->{mtu} );
		}
		if ( ref( $entry->{members} ) eq 'ARRAY' ) {
			my $wanted_members = join( ',', sort( @{ $entry->{members} } ) );
			if ( ( $row->{members} // '' ) ne $wanted_members ) {
				push( @why, 'members ' . ( $row->{members} // 'none' ) . ' not ' . $wanted_members );
			}
		}
		if ( $kind eq 'bond' ) {
			my $wanted_mode = _bond_mode( $entry->{mode} // '802.3ad' );
			my $have_mode   = _bond_mode( $row->{mode} );
			if ( defined($wanted_mode) && ( $have_mode // '' ) ne $wanted_mode ) {
				push( @why, 'mode ' . ( $row->{mode} // 'unknown' ) . ' not ' . $wanted_mode );
			}
		}
		if ( $kind eq 'vlan' ) {
			if ( ( $row->{parent} // '' ) ne ( $entry->{parent} // '' ) ) {
				push( @why, 'on ' . ( $row->{parent} // 'nothing' ) . ' not ' . $entry->{parent} );
			}
			if ( ( $row->{vlan_id} // '' ) ne ( $entry->{vlan_id} // '' ) ) {
				push( @why, 'vlan ' . ( $row->{vlan_id} // 'unknown' ) . ' not ' . $entry->{vlan_id} );
			}
		}
		# read as the agent reads it, so "no" is off
		my $wanted_stp = _switch( $entry->{stp} );
		if (   $kind eq 'bridge'
			&& defined($wanted_stp)
			&& defined( $row->{stp} )
			&& ( $row->{stp} ? 'on' : 'off' ) ne $wanted_stp )
		{
			push( @why, 'stp ' . ( $row->{stp} ? 'on' : 'off' ) );
		}
		if ( defined( $entry->{description} ) && ( $row->{description} // '' ) ne $entry->{description} ) {
			push( @why, 'description "' . ( $row->{description} // '' ) . '" not "' . $entry->{description} . '"' );
		}
		if ( defined( $entry->{arp} ) && defined( $row->{arp} ) ) {
			my $wanted_arp = _switch( $entry->{arp} ) // 'on';
			push( @why, 'arp ' . ( $row->{arp} ? 'on' : 'off' ) . ' not ' . $wanted_arp )
				if ( $row->{arp} ? 'on' : 'off' ) ne $wanted_arp;
		}
		push( @why, _link_drift( $entry->{link}, $settings_of{$name} // {} ) ) if ref( $entry->{link} ) eq 'HASH';
		my %have_addresses = %{ $addresses_of{$name} // {} };
		foreach my $address ( @{ $entry->{addresses} // [] } ) {
			next if ref($address);
			if ( !$have_addresses{ lc($address) } ) {
				push( @why, 'missing ' . $address );
			}
		}
		foreach my $address ( sort( keys(%have_addresses) ) ) {
			next if grep { lc($_) eq $address } @{ $entry->{addresses} // [] };
			next if ( _switch( $entry->{dhcp} ) // 'off' ) eq 'on' && $address !~ /:/;
			push( @why, 'extra ' . $address );
		}
		foreach my $pair ( [ gateway => 'inet' ], [ gateway6 => 'inet6' ] ) {
			my ( $key, $family ) = @{$pair};
			next if !defined( $entry->{$key} );
			my ($default) = grep { ( $_->{kind} // '' ) eq 'default' && ( $_->{family} // '' ) eq $family } @routes;
			if ( !defined($default) ) {
				push( @why, 'no ' . $family . ' default route' );
			} elsif ( lc( $default->{gateway} // '' ) ne lc( $entry->{$key} ) ) {
				push( @why,
					$family . ' default via ' . ( $default->{gateway} // 'unknown' ) . ' not ' . $entry->{$key} );
			}
		} ## end foreach my $pair ( [ gateway => 'inet' ], [ gateway6...])
		if ( defined( $why[0] ) ) {
			$item{status} = 'drift';
			$item{why}    = join( ', ', @why );
		}
		push( @drift, \%item );
	} ## end foreach my $name ( sort( keys( %{$interfaces} )...))

	my $lldp = ref( $network->{lldp} ) eq 'HASH' ? $network->{lldp} : {};
	if ( defined( $lldp->{firmware_agent} ) && $opts{known} ) {
		my $wanted_running = _switch( $lldp->{firmware_agent} ) eq 'on' ? 1 : 0;
		foreach my $name ( sort( keys(%settings_of) ) ) {
			next if ( ( $have{$name} // {} )->{kind} // '' ) ne 'physical';
			next if !_lldp_matches( $name, $lldp->{interfaces} );
			my $flags = $settings_of{$name}{priv_flag} // {};
			my ($flag) = grep { defined( $flags->{$_} ) } sort( keys(%FIRMWARE_LLDP_FLAGS) );
			next if !defined($flag);
			my $link = ref( $interfaces->{$name} ) eq 'HASH' ? $interfaces->{$name}{link} : undef;
			next
				if ref($link) eq 'HASH'
				&& ref( $link->{priv_flags} ) eq 'HASH'
				&& defined( $link->{priv_flags}{$flag} );
			my $running = lc( $flags->{$flag} ) eq $FIRMWARE_LLDP_FLAGS{$flag} ? 1 : 0;
			my %item    = (
				kind   => 'network_lldp',
				name   => $name,
				wanted => 'firmware agent ' . ( $wanted_running ? 'on' : 'off' ),
				have   => 'firmware agent ' . ( $running        ? 'on' : 'off' ),
				status => 'ok',
				why    => undef
			);
			@item{qw(status why)} = ( 'drift', $flag . ' is ' . $flags->{$flag} ) if $running != $wanted_running;
			push( @drift, \%item );
		} ## end foreach my $name ( sort( keys(%settings_of) ) )
	} ## end if ( defined( $lldp->{firmware_agent} ) &&...)

	foreach my $route ( @{ $network->{routes} // [] } ) {
		next if ref($route) ne 'HASH' || !defined( $route->{destination} ) || !defined( $route->{gateway} );
		my $name = $route->{destination} . ' via ' . $route->{gateway};
		my %item = (
			kind   => 'network_route',
			name   => $name,
			wanted => 'present',
			have   => 'absent',
			status => 'ok',
			why    => undef
		);
		if ( !$opts{known} ) {
			$item{have}   = undef;
			$item{status} = 'unknown';
			$item{why}    = 'no interfaces in the inventory';
			push( @drift, \%item );
			next;
		}
		my ($found) = grep {
				   lc( $_->{destination} // '' ) eq lc( $route->{destination} )
				&& lc( $_->{gateway} // '' ) eq lc( $route->{gateway} )
		} @routes;
		if ( defined($found) ) {
			$item{have} = 'present';
		} else {
			$item{status} = 'drift';
			$item{why}    = 'no such route';
		}
		push( @drift, \%item );
	} ## end foreach my $route ( @{ $network->{routes} // []...})

	return \@drift;
} ## end sub network_drift

=head2 firmware_lldp_agents

Finds the interfaces whose firmware LLDP agent runs, as on Intel i40e
and ice NICs, which take the LLDP frames before the host sees them, so
nothing is heard there. Takes a array ref of link_settings inventory
rows, hash refs of C<interface>, C<group>, C<name>, and C<value>.
Returns a hash ref of those interfaces to the private flag saying so.

    my $agents = firmware_lldp_agents( [ { interface => 'eth0', group => 'priv_flag', name => 'disable-fw-lldp', value => 'off' } ] );
    # { eth0 => 'disable-fw-lldp' }

=cut

sub firmware_lldp_agents {
	my ($settings) = @_;

	my %agents;
	foreach my $setting ( @{ $settings // [] } ) {
		next if ( $setting->{group} // '' ) ne 'priv_flag' || !defined( $setting->{interface} );
		my $running = $FIRMWARE_LLDP_FLAGS{ $setting->{name} // '' };
		next if !defined($running) || lc( $setting->{value} // '' ) ne $running;
		$agents{ $setting->{interface} } = $setting->{name};
	}

	return \%agents;
} ## end sub firmware_lldp_agents

=head2 validate_cabling

Checks a C<cabling> var, see L</CABLING>. Returns a list of what is
wrong, empty if it is fine.

    my @errors = validate_cabling( { eth0 => { switch => 'core-sw1', port => 'Ethernet12', pvid => 5000 } } );
    # ( 'pvid of eth0 is not a VLAN ID, 1 to 4094' )

=cut

sub validate_cabling {
	my ($cabling) = @_;

	return ('it is not a hash of interface names to hashes') if ref($cabling) ne 'HASH';
	my @errors;
	foreach my $name ( sort( keys( %{$cabling} ) ) ) {
		if ( !_valid_interface_name($name) ) {
			push( @errors, 'interface name "' . $name . '" is not valid' );
			next;
		}
		my $entry = $cabling->{$name};
		if ( ref($entry) ne 'HASH' ) {
			push( @errors, $name . ' is not a hash' );
			next;
		}
		foreach my $key ( sort( keys( %{$entry} ) ) ) {
			push( @errors, 'unknown key "' . $key . '" of ' . $name . ', only switch, port, and pvid' )
				if $key !~ /\A(?:switch|port|pvid)\z/;
		}
		if ( !grep { defined( $entry->{$_} ) } qw(switch port pvid) ) {
			push( @errors, $name . ' needs at least one of switch, port, and pvid' );
		}
		foreach my $key (qw(switch port)) {
			next if !defined( $entry->{$key} );
			if (   ref( $entry->{$key} )
				or $entry->{$key} eq ''
				or length( $entry->{$key} ) > 128
				or $entry->{$key} =~ /[\x00-\x1f\x7f]/ )
			{
				push( @errors, $key . ' of ' . $name . ' is not a name' );
			}
		} ## end foreach my $key (qw(switch port))
		if (
			defined( $entry->{pvid} )
			&& (   ref( $entry->{pvid} )
				|| $entry->{pvid} !~ /\A[0-9]+\z/
				|| $entry->{pvid} < 1
				|| $entry->{pvid} > 4094 )
			)
		{
			push( @errors, 'pvid of ' . $name . ' is not a VLAN ID, 1 to 4094' );
		} ## end if ( defined( $entry->{pvid} ) && ( ref( $entry...)))
	} ## end foreach my $name ( sort( keys( %{$cabling} ) ) )

	return @errors;
} ## end sub validate_cabling

=head2 cabling_drift

Compares a C<cabling> var with the neighbors the inventory has, see
L</CABLING>. Returns an array ref of hash refs of C<kind>,
C<network_cabling>, C<name>, the interface, C<wanted>, C<have>,
C<status>, C<ok>, C<drift>, or C<unknown>, and C<why>.

An interface is C<drift> if no neighbor heard on it is the C<switch>,
by its system name, with or without its domain, or its chassis ID, or
on the C<port>, by its port ID or description, or the port's PVID is
not C<pvid>, C<why> saying which. It is C<unknown> if nothing differs
but something can not be told, such as no neighbor being heard on it, or
the neighbor not saying its port's PVID. Case is ignored. With more
than one neighbor on it, as with a phone in front of a PC, it is
C<ok> if any matches, else as the one that differs least.

- cabling :: The var, valid.

- neighbors :: Array ref of the instance's present neighbors, hash refs
of C<interface>, C<system_name>, C<chassis_id>, C<port_id>,
C<port_description>, and C<vlan_id>.

- firmware_agents :: Optional hash ref of the interfaces whose firmware
LLDP agent runs, as from L</firmware_lldp_agents>, given as why for
those no neighbor is heard on.

    my $drift = cabling_drift( cabling => $vars->{cabling}, neighbors => \@neighbors );

=cut

sub cabling_drift {
	my (%opts) = @_;

	my $cabling = $opts{cabling} // {};
	my %heard;
	push( @{ $heard{ $_->{interface} // '' } }, $_ ) foreach @{ $opts{neighbors} // [] };
	my @drift;
	foreach my $name ( sort( keys( %{$cabling} ) ) ) {
		my $entry  = $cabling->{$name};
		my @wanted = map { $_ . ' ' . $entry->{$_} } grep { defined( $entry->{$_} ) } qw(switch port pvid);
		my %item   = (
			kind   => 'network_cabling',
			name   => $name,
			wanted => join( ', ', @wanted ),
			have   => undef,
			status => 'ok',
			why    => undef
		);
		my @neighbors = @{ $heard{$name} // [] };
		if ( !@neighbors ) {
			@item{qw(status why)} = ( 'unknown', _not_heard( $name, $opts{firmware_agents} ) );
			push( @drift, \%item );
			next;
		}
		my $best;
		foreach my $neighbor (@neighbors) {
			my $checked = _cabling_check( $entry, $neighbor );
			$best = $checked
				if !defined($best)
				|| $checked->{rank} < $best->{rank}
				|| ( $checked->{rank} == $best->{rank} && $checked->{differs} < $best->{differs} );
		}
		$item{have} = $best->{have};
		if ( $best->{rank} > 0 ) {
			$item{status} = $best->{rank} == 2 ? 'drift' : 'unknown';
			$item{why}    = join( ', ', @{ $best->{why} } );
		}
		push( @drift, \%item );
	} ## end foreach my $name ( sort( keys( %{$cabling} ) ) )

	return \@drift;
} ## end sub cabling_drift

=head2 vlan_drift

Checks that each switch port under a C<vlan> interface of a C<network>
var carries its VLAN, by the VLANs the neighbor on that port says it
has. Returns an array ref of hash refs of C<kind>, C<network_vlan>,
C<name>, the vlan interface and the port, such as C<bond0.100 on eth0>,
C<wanted>, such as C<VLAN 100>, C<have>, the VLANs the port carries,
C<status>, and C<why>. The ports are the vlan interface's parent, or for
a bond or bridge its members, as the var or the inventory has them, in
turn. A port no neighbor is heard on, or whose neighbor does not say its
VLANs, as many switches do not unless told to, is C<unknown>. Returns no
rows if the instance has no neighbors at all, as then it is not
listening for them.

- network :: The var, valid.

- interfaces :: Array ref of the instance's inventory interfaces, hash
refs of C<name> and C<members>, comma separated.

- neighbors :: Array ref of the instance's present neighbors, hash refs
of C<interface>, C<system_name>, C<port_id>, C<vlan_id>, the PVID, and
C<vlans>, a array ref of all the VLAN IDs the port has.

- firmware_agents :: Optional, as for L</cabling_drift>.

    my $drift = vlan_drift( network => $vars->{network}, interfaces => \@interfaces, neighbors => \@neighbors );

=cut

sub vlan_drift {
	my (%opts) = @_;

	my @neighbors = @{ $opts{neighbors} // [] };
	return [] if !@neighbors;
	my $interfaces = ( $opts{network} // {} )->{interfaces} // {};
	my %inventory  = map { $_->{name} => $_ } @{ $opts{interfaces} // [] };
	my %heard;
	push( @{ $heard{ $_->{interface} // '' } }, $_ ) foreach @neighbors;

	# The physical ports under a interface, through bonds and bridges.
	my $ports;
	$ports = sub {
		my ( $name, $depth ) = @_;
		return () if $depth > 4;
		my @members = @{ ( $interfaces->{$name} // {} )->{members} // [] };
		@members = split( /,/, $inventory{$name}{members} // '' ) if !@members && defined( $inventory{$name} );
		return ($name) if !@members;
		return map { $ports->( $_, $depth + 1 ) } @members;
	};

	my @drift;
	foreach my $name ( sort( keys( %{$interfaces} ) ) ) {
		my $entry = $interfaces->{$name};
		next
			if ref($entry) ne 'HASH'
			|| ( $entry->{kind}  // '' ) ne 'vlan'
			|| ( $entry->{state} // 'present' ) ne 'present';
		next if !defined( $entry->{parent} ) || !defined( $entry->{vlan_id} );
		my $vlan = $entry->{vlan_id} + 0;
		foreach my $port ( $ports->( $entry->{parent}, 0 ) ) {
			my %item = (
				kind   => 'network_vlan',
				name   => $name . ' on ' . $port,
				wanted => 'VLAN ' . $vlan,
				have   => undef,
				status => 'ok',
				why    => undef
			);
			my @on_port = @{ $heard{$port} // [] };
			my @told    = grep { @{ $_->{vlans} // [] } } @on_port;
			if ( !@on_port ) {
				@item{qw(status why)} = ( 'unknown', _not_heard( $port, $opts{firmware_agents} ) );
			} elsif ( !@told ) {
				@item{qw(status why)}
					= ( 'unknown', _neighbor_name( $on_port[0] ) . ' does not say which VLANs it carries' );
			} else {
				my ($carrying) = grep {
					my $neighbor = $_;
					grep { $_ == $vlan } @{ $neighbor->{vlans} }
				} @told;
				my $shown = $carrying // $told[0];
				$item{have} = 'VLANs ' . join( ',', @{ $shown->{vlans} } );
				if ( !defined($carrying) ) {
					@item{qw(status why)} = ( 'drift', _neighbor_name($shown) . ' does not carry VLAN ' . $vlan );
				}
			} ## end else [ if ( !@on_port ) ]
			push( @drift, \%item );
		} ## end foreach my $port ( $ports->( $entry->{parent}, ...))
	} ## end foreach my $name ( sort( keys( %{$interfaces} )...))

	return \@drift;
} ## end sub vlan_drift

# _link_errors
#
# Checks the link key of a interface in a network var, the same checks
# as System::InvAndConf::Network::Config::link_errors makes on the agent.
#
# Args...
#   - link :: The link hash, of speed, duplex, autoneg, wol, offloads,
#     rings, channels, coalesce, pause, and priv_flags.
#
# Returns a list of what is wrong, empty if it is fine.
#
# Example...
#   my @errors = _link_errors( { speed => 1000, duplex => 'full', offloads => { tso => 'off' } } );
sub _link_errors {
	my ($link) = @_;

	return ('link is not a hash') if ref($link) ne 'HASH';
	my @errors;
	foreach my $key ( sort( keys( %{$link} ) ) ) {
		push( @errors, 'unknown link key "' . $key . '"' )
			if $key !~ /\A(?:speed|duplex|autoneg|wol|offloads|rings|channels|coalesce|pause|priv_flags)\z/;
	}
	if ( defined( $link->{speed} ) && ( ref( $link->{speed} ) || $link->{speed} !~ /\A[1-9][0-9]*\z/ ) ) {
		push( @errors, 'link speed must be a number of Mbps' );
	}
	if ( defined( $link->{duplex} ) && ( ref( $link->{duplex} ) || $link->{duplex} !~ /\A(?:half|full)\z/ ) ) {
		push( @errors, 'link duplex must be half or full' );
	}
	if ( defined( $link->{priv_flags} ) ) {
		if ( ref( $link->{priv_flags} ) ne 'HASH' ) {
			push( @errors, 'link priv_flags must be a hash of private flag names to on or off' );
		} else {
			foreach my $flag ( sort( keys( %{ $link->{priv_flags} } ) ) ) {
				push( @errors, 'link private flag "' . $flag . '" is not a flag name' )
					if $flag !~ /\A[A-Za-z0-9][A-Za-z0-9_.\-]{0,63}\z/;
				push( @errors, 'link private flag ' . $flag . ' must be on or off' )
					if !defined( _switch( $link->{priv_flags}{$flag} ) );
			}
		}
	} ## end if ( defined( $link->{priv_flags} ) )
	if ( defined( $link->{autoneg} ) && !defined( _switch( $link->{autoneg} ) ) ) {
		push( @errors, 'link autoneg must be on or off' );
	}
	if ( defined( $link->{wol} ) && ( ref( $link->{wol} ) || $link->{wol} !~ /\A[pumbagsfd]+\z/ ) ) {
		push( @errors, 'link wol must be wake-on letters, such as g, or d for off' );
	}
	if ( defined( $link->{offloads} ) ) {
		if ( ref( $link->{offloads} ) ne 'HASH' ) {
			push( @errors, 'link offloads must be a hash of feature names to on or off' );
		} else {
			foreach my $feature ( sort( keys( %{ $link->{offloads} } ) ) ) {
				push( @errors, 'link offload "' . $feature . '" is not a feature name' )
					if $feature !~ /\A[a-z0-9][a-z0-9_\-]*\z/i;
				push( @errors, 'link offload ' . $feature . ' must be on or off' )
					if !defined( _switch( $link->{offloads}{$feature} ) );
			}
		}
	} ## end if ( defined( $link->{offloads} ) )
	foreach my $group ( sort( keys(%LINK_SETTINGS) ) ) {
		next if !defined( $link->{$group} );
		if ( ref( $link->{$group} ) ne 'HASH' ) {
			push( @errors, 'link ' . $group . ' must be a hash' );
			next;
		}
		foreach my $setting ( sort( keys( %{ $link->{$group} } ) ) ) {
			my $check = $LINK_SETTINGS{$group}{$setting};
			if ( !defined($check) ) {
				push( @errors, 'unknown link ' . $group . ' setting "' . $setting . '"' );
			} elsif ( $check eq 'count'
				&& ( ref( $link->{$group}{$setting} ) || $link->{$group}{$setting} !~ /\A[0-9]+\z/ ) )
			{
				push( @errors, 'link ' . $group . ' ' . $setting . ' must be a number' );
			} elsif ( $check eq 'switch' && !defined( _switch( $link->{$group}{$setting} ) ) ) {
				push( @errors, 'link ' . $group . ' ' . $setting . ' must be on or off' );
			}
		} ## end foreach my $setting ( sort( keys( %{ $link->{$group...}})))
	} ## end foreach my $group ( sort( keys(%LINK_SETTINGS) ...))

	return @errors;
} ## end sub _link_errors

# _link_drift
#
# Compares the link key of a interface with its link_settings in the
# inventory. A setting the inventory does not have is not held against
# it, as not every driver reports every one.
#
# Args...
#   - link :: The link hash of the var, valid.
#   - have :: Hash ref of group, link, feature, ring, channel, coalesce,
#     pause, or priv_flag, to hash refs of setting name to value, from
#     the inventory.
#
# Returns a list of what differs, such as 'speed 100 not 1000', empty if
# nothing does.
#
# Example...
#   my @why = _link_drift( { speed => 1000, offloads => { tso => 'off' } }, { link => { speed => '100' }, feature => { tso => 'on' } } );
sub _link_drift {
	my ( $link, $have ) = @_;

	my @why;
	foreach my $setting (qw(speed duplex autoneg wol)) {
		next if !defined( $link->{$setting} ) || !defined( $have->{link}{$setting} );
		my $wanted = $setting eq 'autoneg' ? _switch( $link->{$setting} ) : lc( $link->{$setting} );
		my $got    = lc( $have->{link}{$setting} );
		push( @why, $setting . ' ' . $got . ' not ' . $wanted ) if $got ne $wanted;
	}
	foreach my $feature ( sort( keys( %{ $link->{offloads} // {} } ) ) ) {
		my $got = $have->{feature}{ lc($feature) };
		next if !defined($got);
		my $wanted = _switch( $link->{offloads}{$feature} );
		push( @why, 'offload ' . lc($feature) . ' ' . $got . ' not ' . $wanted ) if lc($got) ne $wanted;
	}
	# case kept, as drivers mind it
	foreach my $flag ( sort( keys( %{ $link->{priv_flags} // {} } ) ) ) {
		my $got = $have->{priv_flag}{$flag};
		next if !defined($got);
		my $wanted = _switch( $link->{priv_flags}{$flag} );
		push( @why, 'private flag ' . $flag . ' ' . $got . ' not ' . $wanted ) if lc($got) ne $wanted;
	}
	foreach my $group ( sort( keys(%LINK_GROUPS) ) ) {
		foreach my $setting ( sort( keys( %{ $link->{$group} // {} } ) ) ) {
			my $got = $have->{ $LINK_GROUPS{$group} }{$setting};
			next if !defined($got);
			my $wanted
				= $LINK_SETTINGS{$group}{$setting} eq 'count'
				? $link->{$group}{$setting} + 0
				: _switch( $link->{$group}{$setting} );
			push( @why, $LINK_GROUPS{$group} . ' ' . $setting . ' ' . $got . ' not ' . $wanted ) if lc($got) ne $wanted;
		}
	} ## end foreach my $group ( sort( keys(%LINK_GROUPS) ) )

	return @why;
} ## end sub _link_drift

# _switch
#
# Reads a on or off value as a network var may give it, true, false, 1,
# 0, on, off, yes, or no, in any case.
#
# Args...
#   - value :: The value.
#
# Returns 'on' or 'off', or undef if it is neither.
#
# Example...
#   _switch('yes');    # 'on'
sub _switch {
	my ($value) = @_;

	return undef                     if !defined($value);
	return ( $value ? 'on' : 'off' ) if JSON::is_bool($value);
	return undef                     if ref($value);
	return 'on'                      if $value =~ /\A(?:1|on|yes|true)\z/i;
	return 'off'                     if $value =~ /\A(?:0|off|no|false)\z/i;
	return undef;
} ## end sub _switch

# _not_heard
#
# Says no neighbor is heard on a interface, and why if its firmware LLDP
# agent runs.
#
# Args...
#   - name :: The interface.
#   - agents :: Hash ref of interfaces whose firmware LLDP agent runs to
#     the flag saying so, as from firmware_lldp_agents, or undef.
#
# Returns the text.
#
# Example...
#   _not_heard( 'eth0', { eth0 => 'disable-fw-lldp' } );    # 'no neighbor heard on eth0, its firmware LLDP agent is on'
sub _not_heard {
	my ( $name, $agents ) = @_;

	return 'no neighbor heard on ' . $name . ', its firmware LLDP agent is on' if ( $agents // {} )->{$name};
	return 'no neighbor heard on ' . $name;
}

# _lldp_matches
#
# Whether a interface is one the interfaces patterns of a lldp key
# match, as System::InvAndConf::Network::Config::lldp::matches has it:
# globs of * and ?, a leading ! leaving one out, the last that matches
# winning, and none meaning all.
#
# Args...
#   - name :: The interface.
#   - patterns :: Array ref of patterns, or undef.
#
# Returns 1 or 0.
#
# Example...
#   _lldp_matches( 'docker0', [ '*', '!docker*' ] );    # 0
sub _lldp_matches {
	my ( $name, $patterns ) = @_;

	return 1 if ref($patterns) ne 'ARRAY' || !@{$patterns};
	my $match = 0;
	foreach my $pattern ( @{$patterns} ) {
		my $glob   = $pattern;
		my $negate = $glob =~ s/\A!// ? 1 : 0;
		( my $regex = quotemeta($glob) ) =~ s/\\\*/.*/g;
		$regex =~ s/\\\?/./g;
		$match = $negate ? 0 : 1 if $name =~ /\A$regex\z/;
	}

	return $match;
} ## end sub _lldp_matches

# _lldp_errors
#
# Checks the lldp key of a network var, the same checks as
# System::InvAndConf::Network::Config::lldp_errors makes on the agent.
#
# Args...
#   - lldp :: The value of the key.
#
# Returns a list of what is wrong, empty if it is fine.
#
# Example...
#   _lldp_errors( { cdp => 'maybe' } );    # ( 'cdp of lldp is not true or false' )
sub _lldp_errors {
	my ($lldp) = @_;

	return ('lldp is not a hash') if ref($lldp) ne 'HASH';
	# worded as the agent words it
	my @errors = System::InvAndConf::Util::unknown_keys( $lldp, 'lldp',
		qw(enabled interfaces system_name cdp vlans firmware_agent) );
	foreach my $key (qw(enabled cdp firmware_agent)) {
		next                                                    if !defined( $lldp->{$key} );
		push( @errors, $key . ' of lldp is not true or false' ) if !defined( _switch( $lldp->{$key} ) );
	}
	foreach my $key (qw(interfaces vlans)) {
		next if !defined( $lldp->{$key} );
		if ( ref( $lldp->{$key} ) ne 'ARRAY'
			|| grep { ref($_) || !defined($_) || $_ !~ /\A!?[A-Za-z0-9_.:*?\-]{1,32}\z/ } @{ $lldp->{$key} } )
		{
			push( @errors, $key . ' of lldp is not a array of interface names or globs' );
		}
	}
	if ( defined( $lldp->{system_name} )
		&& ( ref( $lldp->{system_name} ) || $lldp->{system_name} !~ /\A[A-Za-z0-9][A-Za-z0-9.\-]{0,252}\z/ ) )
	{
		push( @errors, 'system_name of lldp is not a host name' );
	}

	return @errors;
} ## end sub _lldp_errors

# _cabling_check
#
# Checks one neighbor against a cabling entry.
#
# Args...
#   - entry :: The cabling entry, a hash ref of switch, port, and pvid.
#   - neighbor :: The neighbor, as for cabling_drift.
#
# Returns a hash ref of rank, 0 if all is as wanted, 1 if something can
# not be told, 2 if something differs, differs, how many things do, have,
# what the neighbor is, and why, a array ref of what differs or can not
# be told.
#
# Example...
#   _cabling_check( { switch => 'core-sw1', pvid => 20 }, { system_name => 'core-sw1.example.com', vlan_id => 30, ... } );
#   # { rank => 2, have => 'core-sw1.example.com Ethernet12, PVID 30', why => [ 'PVID 30 not 20' ] }
sub _cabling_check {
	my ( $entry, $neighbor ) = @_;

	my ( $rank, $differs, @why ) = ( 0, 0 );
	my $note = sub {
		my ( $level, $text ) = @_;
		$rank = $level if $level > $rank;
		$differs++ if $level == 2;
		push( @why, $text );
	};
	if ( defined( $entry->{switch} ) ) {
		my $wanted = lc( $entry->{switch} );
		my @names  = map { lc($_) } grep { defined($_) } @{$neighbor}{qw(system_name chassis_id)};
		my @short  = map { ( my $short = $_ ) =~ s/\..*\z//; $short } @names;
		if ( !@names ) {
			$note->( 1, 'the neighbor gives no name or chassis ID' );
		} elsif ( !grep { $_ eq $wanted } @names, @short ) {
			$note->( 2, 'switch ' . _neighbor_name($neighbor) . ' not ' . $entry->{switch} );
		}
	} ## end if ( defined( $entry->{switch} ) )
	if ( defined( $entry->{port} ) ) {
		my $wanted = lc( $entry->{port} );
		my @ports  = map { lc($_) } grep { defined($_) } @{$neighbor}{qw(port_id port_description)};
		if ( !@ports ) {
			$note->( 1, 'the neighbor gives no port' );
		} elsif ( !grep { $_ eq $wanted } @ports ) {
			$note->( 2,
				'port ' . ( $neighbor->{port_id} // $neighbor->{port_description} ) . ' not ' . $entry->{port} );
		}
	} ## end if ( defined( $entry->{port} ) )
	if ( defined( $entry->{pvid} ) ) {
		if ( !defined( $neighbor->{vlan_id} ) ) {
			$note->( 1, _neighbor_name($neighbor) . ' does not say the port\'s PVID' );
		} elsif ( $neighbor->{vlan_id} != $entry->{pvid} ) {
			$note->( 2, 'PVID ' . $neighbor->{vlan_id} . ' not ' . $entry->{pvid} );
		}
	}
	my $have = join( ' ', grep { defined($_) } _neighbor_name($neighbor), $neighbor->{port_id} );
	$have .= ', PVID ' . $neighbor->{vlan_id} if defined( $neighbor->{vlan_id} );

	return { rank => $rank, differs => $differs, have => $have, why => \@why };
} ## end sub _cabling_check

# _neighbor_name
#
# Names a neighbor for messages, by its system name, else chassis ID.
#
# Args...
#   - neighbor :: Hash ref of system_name and chassis_id.
#
# Returns the name, or 'the neighbor'.
#
# Example...
#   _neighbor_name( { system_name => 'core-sw1' } );    # 'core-sw1'
sub _neighbor_name {
	my ($neighbor) = @_;

	return $neighbor->{system_name} // $neighbor->{chassis_id} // 'the neighbor';
}

# _valid_interface_name
#
# Says whether something is a interface name, letters, digits, and
# . _ - :, up to 15 characters.
#
# Args...
#   - name :: The name.
#
# Returns 1 or 0.
#
# Example...
#   _valid_interface_name('bond0.100');    # 1
sub _valid_interface_name {
	my ($name) = @_;

	return 0 if !defined($name) || ref($name);
	return $name =~ /\A[A-Za-z0-9][A-Za-z0-9._:\-]{0,14}\z/ ? 1 : 0;
}

# _address_family
#
# Says which family an address is.
#
# Args...
#   - address :: The address.
#
# Returns 'inet', 'inet6', or undef if it is neither.
#
# Example...
#   _address_family('2001:db8::1');    # 'inet6'
sub _address_family {
	my ($address) = @_;

	return undef   if !defined($address) || ref($address);
	return 'inet'  if defined( Socket::inet_pton( Socket::AF_INET(),  $address ) );
	return 'inet6' if defined( Socket::inet_pton( Socket::AF_INET6(), $address ) );
	return undef;
}

# _cidr_family
#
# Says which family an address with a prefix length is.
#
# Args...
#   - cidr :: Such as '192.0.2.0/24'.
#
# Returns 'inet', 'inet6', or undef if it is not one or the length is
# out of range.
#
# Example...
#   _cidr_family('192.0.2.0/24');    # 'inet'
sub _cidr_family {
	my ($cidr) = @_;

	return undef if !defined($cidr) || ref($cidr) || $cidr !~ m{\A([^/]+)/([0-9]+)\z};
	my ( $address, $length ) = ( $1, $2 );
	my $family = _address_family($address);
	return undef if !defined($family);
	return undef if $length > ( $family eq 'inet' ? 32 : 128 );
	return $family;
} ## end sub _cidr_family

# _bond_mode
#
# A bond mode as Linux names it, from either its naming or lagg's.
#
# Args...
#   - mode :: Such as 'lacp' or '802.3ad'.
#
# Returns the Linux name, or undef if it is neither.
#
# Example...
#   _bond_mode('lacp');    # '802.3ad'
sub _bond_mode {
	my ($mode) = @_;

	return undef if !defined($mode) || ref($mode);
	return $mode if exists( $BOND_MODES{$mode} );
	return $LAGG_PROTOS{$mode};
}

=head2 service_drift

Compares the state a system's C<services> var wants against the
services in an instance's inventory. Returns an array ref of hash refs,
one per service with a state, sorted, of C<service>, C<wanted>,
C<enabled> and C<running>, as the inventory has them, and C<status>,
C<ok>, C<drift>, or C<unknown>, with C<why> saying how for the last two.

The inventory only lists services that are enabled, running, or enabled
by default, so one not in it is taken as disabled and stopped, as is one
disabled whose running is not known, as FreeBSD only asks enabled ones.
A systemd unit is matched by name with or without C<.service>. Running
not being known otherwise is C<unknown>.

- state :: Hash ref of service names to states, as in C<services>.
States that are null are left out.

- services :: Array ref of the instance's inventory services, hash refs
of C<name>, C<enabled>, and C<running>.

- known :: If false, the inventory has no services for it, such as with
C<services> in its C<inventory_skip>, so each is C<unknown>.

    my $drift = service_drift( state => { nginx => 'enabled_started' }, services => \@rows, known => 1 );
    # [ { service => 'nginx', wanted => 'enabled_started', enabled => 1, running => 0,
    #     status => 'drift', why => 'not running' } ]

=cut

sub service_drift {
	my (%opts) = @_;

	my %by_name;
	foreach my $row ( @{ $opts{services} // [] } ) {
		$by_name{ $row->{name} } = $row;
	}
	# What each state needs, as field and value.
	my %needs = (
		enabled          => [ [ 'enabled', 1 ] ],
		enabled_started  => [ [ 'enabled', 1 ], [ 'running', 1 ] ],
		started          => [ [ 'running', 1 ] ],
		stopped          => [ [ 'running', 0 ] ],
		disabled         => [ [ 'enabled', 0 ] ],
		disabled_stopped => [ [ 'enabled', 0 ], [ 'running', 0 ] ],
	);

	my @drift;
	my $state = $opts{state} // {};
	foreach my $service ( sort( keys( %{$state} ) ) ) {
		my $wanted = $state->{$service};
		next if !defined($wanted);
		next if !defined( $needs{$wanted} );
		my %item = ( service => $service, wanted => $wanted, enabled => 0, running => 0, status => 'ok', why => undef );
		if ( !$opts{known} ) {
			$item{enabled} = undef;
			$item{running} = undef;
			$item{status}  = 'unknown';
			$item{why}     = 'no services in the inventory';
			push( @drift, \%item );
			next;
		}
		my $row = $by_name{$service} // $by_name{ $service . '.service' };
		if ( defined($row) ) {
			$item{enabled} = $row->{enabled};
			$item{running} = $row->{running};
			if ( defined( $row->{enabled} ) && !$row->{enabled} && !defined( $row->{running} ) ) {
				$item{running} = 0;
			}
		}
		my ( @drifted, @unknown );
		foreach my $need ( @{ $needs{$wanted} } ) {
			my ( $field, $value ) = @{$need};
			if ( !defined( $item{$field} ) ) {
				push( @unknown, $field . ' not known' );
				next;
			}
			my $have = 0;
			if ( $item{$field} ) {
				$have = 1;
			}
			if ( $have != $value ) {
				# Say what it is, such as "not running" or "enabled".
				if ($have) {
					push( @drifted, $field );
				} else {
					push( @drifted, 'not ' . $field );
				}
			}
		} ## end foreach my $need ( @{ $needs{$wanted} } )
		if ( defined( $drifted[0] ) ) {
			$item{status} = 'drift';
			$item{why}    = join( ', ', @drifted );
		} elsif ( defined( $unknown[0] ) ) {
			$item{status} = 'unknown';
			$item{why}    = join( ', ', @unknown );
		}
		push( @drift, \%item );
	} ## end foreach my $service ( sort( keys( %{$state} ) ))

	return \@drift;
} ## end sub service_drift

=head2 service_var_drift

Compares the vars a system's C<services> var wants against the vars of
the services in an instance's inventory. Returns an array ref of hash
refs, one per var, sorted by service then var, of C<service>, C<var>,
C<wanted>, the value, or undef for one wanted unset, C<have>, the value
in the inventory, or undef, and C<status>, C<ok>, C<drift>, or
C<unknown>, with C<why> saying how for the last two.

A var is C<unknown> when the service is not in the inventory, as only
enabled, running, or enabled by default services are, when the inventory has no vars for it,
such as with C<vars> of C<services> false in the agent's C<inventory_options>, or when the
agent hid it as looking like a secret.

- vars :: Hash ref of service names to hash refs of var names to the
values wanted, null for unset, as in C<services>.

- services :: Array ref of the instance's inventory services, hash refs
of C<name>, C<vars>, a hash ref or undef, and C<hidden_vars>, comma
separated or undef.

- known :: If false, the inventory has no services for it, so each is
C<unknown>.

    my $drift = service_var_drift(
        vars     => { nginx => { nginx_flags => '-q', nginx_profiles => undef } },
        services => [ { name => 'nginx', vars => { nginx_flags => '-c /x' }, hidden_vars => undef } ],
        known    => 1,
    );
    # [ { service => 'nginx', var => 'nginx_flags', wanted => '-q', have => '-c /x', status => 'drift', why => 'is -c /x' },
    #   { service => 'nginx', var => 'nginx_profiles', wanted => undef, have => undef, status => 'ok', why => undef } ]

=cut

sub service_var_drift {
	my (%opts) = @_;

	my %by_name;
	foreach my $row ( @{ $opts{services} // [] } ) {
		$by_name{ $row->{name} } = $row;
	}

	my @drift;
	my $wanted_vars = $opts{vars} // {};
	foreach my $service ( sort( keys( %{$wanted_vars} ) ) ) {
		my $wanted = $wanted_vars->{$service};
		next if ref($wanted) ne 'HASH';
		my $row = $by_name{$service} // $by_name{ $service . '.service' };
		my %hidden;
		if ( defined($row) && defined( $row->{hidden_vars} ) ) {
			%hidden = map { $_ => 1 } split( /,/, $row->{hidden_vars} );
		}
		foreach my $var ( sort( keys( %{$wanted} ) ) ) {
			my $want = $wanted->{$var};
			$want = "$want" if defined($want);
			my %item
				= ( service => $service, var => $var, wanted => $want, have => undef, status => 'ok', why => undef );
			my $unknown;
			if ( !$opts{known} ) {
				$unknown = 'no services in the inventory';
			} elsif ( !defined($row) ) {
				$unknown = 'service not in the inventory';
			} elsif ( ref( $row->{vars} ) ne 'HASH' ) {
				$unknown = 'no vars in the inventory';
			} elsif ( $hidden{$var} ) {
				$unknown = 'hidden by the agent';
			}
			if ( defined($unknown) ) {
				$item{status} = 'unknown';
				$item{why}    = $unknown;
				push( @drift, \%item );
				next;
			}
			$item{have} = $row->{vars}{$var};
			if ( defined($want) ) {
				if ( !defined( $item{have} ) ) {
					$item{status} = 'drift';
					$item{why}    = 'not set';
				} elsif ( $item{have} ne $want ) {
					$item{status} = 'drift';
					$item{why}    = 'is ' . $item{have};
				}
			} elsif ( defined( $item{have} ) ) {
				$item{status} = 'drift';
				$item{why}    = 'is ' . $item{have};
			}
			push( @drift, \%item );
		} ## end foreach my $var ( sort( keys( %{$wanted} ) ) )
	} ## end foreach my $service ( sort( keys( %{$wanted_vars...})))

	return \@drift;
} ## end sub service_var_drift

=head2 validate_logging

Checks a system's C<logging> var, as described under L</LOGGING>.
Returns a list of what is wrong, empty if it is fine. Agents check it
again.

    my @errors = validate_logging( { remote => [ { host => 'log1', protocol => 'tls' } ] } );
    # ( 'remote log1 uses TLS, so needs a ca_file' )

=cut

sub validate_logging {
	my ($logging) = @_;

	return ('it is not a hash') if ref($logging) ne 'HASH';
	my @errors;
	foreach my $key ( sort( keys( %{$logging} ) ) ) {
		next if $key =~ /\A(?:remote|journald|rotate)\z/;
		push( @errors, 'unknown key "' . $key . '", only remote, journald, and rotate' );
	}

	if ( exists( $logging->{remote} ) ) {
		my $remote = $logging->{remote};
		if ( ref($remote) ne 'ARRAY' ) {
			push( @errors, 'remote is not a array of targets' );
		} else {
			push( @errors, 'remote has more than 16 targets' ) if @{$remote} > 16;
			my %seen;
			push( @errors, _logging_target_errors( $_, \%seen ) ) foreach @{$remote};
		}
	} ## end if ( exists( $logging->{remote} ) )

	if ( exists( $logging->{journald} ) ) {
		my $journald = $logging->{journald};
		if ( ref($journald) ne 'HASH' ) {
			push( @errors, 'journald is not a hash of settings to values' );
		} else {
			foreach my $name ( sort( keys( %{$journald} ) ) ) {
				my $value = $journald->{$name};
				if ( !$JOURNALD_KEYS{$name} ) {
					push( @errors, 'journald setting "' . $name . '" is not one taken' );
				} elsif ( !defined($value)
					|| ( ref($value)  && !JSON::is_bool($value) )
					|| ( !ref($value) && "$value" !~ /\A[A-Za-z0-9.%+\-]{1,64}\z/ ) )
				{
					push( @errors, 'journald ' . $name . ' is not a value of letters, digits, ., %, +, or -' );
				}
			} ## end foreach my $name ( sort( keys( %{$journald} ) ))
		} ## end else [ if ( ref($journald) ne 'HASH' ) ]
	} ## end if ( exists( $logging->{journald} ) )

	if ( exists( $logging->{rotate} ) ) {
		my $rotate = $logging->{rotate};
		if ( ref($rotate) ne 'HASH' ) {
			push( @errors, 'rotate is not a hash of paths to settings' );
		} else {
			push( @errors, _logging_rotate_errors( $_, $rotate->{$_} ) ) foreach sort( keys( %{$rotate} ) );
		}
	}

	return @errors;
} ## end sub validate_logging

=head2 normalize_logging

Gives a valid C<logging> var with the defaults filled in, as agents write
it in their drop-ins and the inventory reports it back. Booleans become
1 or 0, and journald's become C<yes> or C<no>.

    normalize_logging( { remote => [ { host => 'log1' } ] } );
    # { remote => [ { host => 'log1', port => 514, protocol => 'udp', select => '*.*' } ] }

=cut

sub normalize_logging {
	my ($logging) = @_;

	my %normal;
	if ( exists( $logging->{remote} ) ) {
		$normal{remote} = [];
		foreach my $target ( @{ $logging->{remote} } ) {
			my $protocol = $target->{protocol} // 'udp';
			my %entry    = (
				host     => $target->{host},
				port     => ( $target->{port} // $LOGGING_PORTS{$protocol} ) + 0,
				protocol => $protocol,
				select   => $target->{select} // '*.*',
			);
			$entry{ca_file} = $target->{ca_file} if defined( $target->{ca_file} );
			push( @{ $normal{remote} }, \%entry );
		} ## end foreach my $target ( @{ $logging->{remote} } )
	} ## end if ( exists( $logging->{remote} ) )
	if ( exists( $logging->{journald} ) ) {
		$normal{journald} = {};
		foreach my $name ( keys( %{ $logging->{journald} } ) ) {
			my $value = $logging->{journald}{$name};
			$normal{journald}{$name} = JSON::is_bool($value) ? ( $value ? 'yes' : 'no' ) : "$value";
		}
	}
	if ( exists( $logging->{rotate} ) ) {
		$normal{rotate} = {};
		foreach my $path ( keys( %{ $logging->{rotate} } ) ) {
			my $entry  = $logging->{rotate}{$path};
			my %rotate = ( keep => $entry->{keep} + 0, compress => $entry->{compress} ? 1 : 0 );
			$rotate{missing_ok} = ( $entry->{missing_ok} // 1 ) ? 1 : 0;
			foreach my $key (qw(period max_size mode)) {
				$rotate{$key} = "$entry->{$key}" if defined( $entry->{$key} );
			}
			$normal{rotate}{$path} = \%rotate;
		}
	} ## end if ( exists( $logging->{rotate} ) )

	return \%normal;
} ## end sub normalize_logging

=head2 logging_conflict

Says why a system's C<logging> and C<services> vars can not both be set
up, the services var stopping or disabling the syslog daemon or journald
while the logging var sets them up. Returns undef if they can.

    logging_conflict( { logging => { remote => [] }, services => { state => { rsyslog => 'disabled_stopped' } } } );
    # 'logging sets remote, but services stops or disables rsyslog, set one of them'

=cut

sub logging_conflict {
	my ($vars) = @_;

	my $logging  = ref( $vars->{logging} ) eq 'HASH'  ? $vars->{logging}  : {};
	my $services = ref( $vars->{services} ) eq 'HASH' ? $vars->{services} : {};
	return undef if ref( $services->{state} ) ne 'HASH';

	my @parts = grep { exists( $logging->{$_} ) } qw(remote journald);
	return undef if !@parts;
	my %needed;
	%needed = ( %needed, map { $_ => 1 } qw(rsyslog rsyslogd syslog-ng syslogd) ) if exists( $logging->{remote} );
	$needed{'systemd-journald'} = 1                                               if exists( $logging->{journald} );
	my @set;
	foreach my $service ( sort( keys( %{ $services->{state} } ) ) ) {
		my $state = $services->{state}{$service} // '';
		( my $bare = $service ) =~ s/\.service\z//;
		push( @set, $service ) if $needed{$bare} && $state =~ /\A(?:stopped|disabled|disabled_stopped)\z/;
	}
	return undef if !@set;

	return
		  'logging sets '
		. join( ' and ', @parts )
		. ', but services stops or disables '
		. join( ', ', @set )
		. ', set one of them';
} ## end sub logging_conflict

=head2 logging_drift

Compares what a system's C<logging> var wants against an instance's
logging inventory. Returns an array ref of hash refs, remote targets,
then journald settings, then rotated logs, of C<kind>,
C<logging_remote>, C<logging_journald>, or C<logging_rotate>, C<name>,
C<wanted>, C<have>, and C<status>, C<ok>, C<drift>, or C<unknown>, with
C<why> for the last two.

A remote target is named C<protocol://host:port>, and what it forwards
compared. A target or rotated log the drop-in has but the var does not is
drift, as is a drop-in changed by hand since it was written, as one row
named C<drop-in>. A journald setting is compared with what journald
reads from all its files, true and false however they are spelled.

- logging :: The C<logging> var, valid.

- have :: Hash ref of the inventory's logging row, C<syslog_daemon>,
C<rotator>, C<managed>, and C<journald>, or undef.

    my $drift = logging_drift( logging => { journald => { SystemMaxUse => '2G' } },
        have => { journald => { SystemMaxUse => '1G' }, managed => {} } );
    # [ { kind => 'logging_journald', name => 'SystemMaxUse', wanted => '2G', have => '1G', status => 'drift',
    #     why => 'is 1G' } ]

=cut

sub logging_drift {
	my (%opts) = @_;

	my $wanted  = normalize_logging( $opts{logging} // {} );
	my $have    = $opts{have};
	my $managed = ref( ( $have // {} )->{managed} ) eq 'HASH' ? $have->{managed} : {};
	my @drift;
	my $add = sub {
		my ( $kind, $name, $want, $had, $why ) = @_;
		push(
			@drift,
			{
				kind   => $kind,
				name   => $name,
				wanted => $want,
				have   => $had,
				status => defined($why) ? 'drift' : 'ok',
				why    => $why
			}
		);
	}; ## end $add = sub
	my $unknown = sub {
		my ( $kind, $why ) = @_;
		push( @drift, { kind => $kind, name => '', wanted => '', have => '', status => 'unknown', why => $why } );
	};
	my $json      = JSON->new->canonical(1);
	my $intact_of = sub {
		my ( $kind, $part ) = @_;
		return if !exists( $managed->{$part} ) || $managed->{ $part . '_intact' };
		$add->( $kind, 'drop-in', 'as written', 'changed by hand', 'changed by hand since it was written' );
	};

	if ( exists( $wanted->{remote} ) ) {
		if ( !defined($have) ) {
			$unknown->( 'logging_remote', 'no logging in the inventory' );
		} elsif ( !defined( $have->{syslog_daemon} ) ) {
			$add->(
				'logging_remote', '', 'forwarded',
				'no syslog daemon',
				'no syslog daemon running that can be set up'
			);
		} else {
			my %has = map { $_->{protocol} . '://' . $_->{host} . ':' . $_->{port} => $_ }
				@{ ref( $managed->{remote} ) eq 'ARRAY' ? $managed->{remote} : [] };
			my %named;
			foreach my $target ( @{ $wanted->{remote} } ) {
				my $name = $target->{protocol} . '://' . $target->{host} . ':' . $target->{port};
				$named{$name} = 1;
				my $had = $has{$name};
				if ( !defined($had) ) {
					$add->( 'logging_remote', $name, $target->{select}, 'not forwarded', 'not forwarded' );
				} elsif ( _logging_canon($had) ne _logging_canon($target) ) {
					$add->(
						'logging_remote', $name, $target->{select}, $had->{select},
						'set up as ' . $json->encode($had)
					);
				} else {
					$add->( 'logging_remote', $name, $target->{select}, $had->{select}, undef );
				}
			} ## end foreach my $target ( @{ $wanted->{remote} } )
			foreach my $name ( sort( grep { !$named{$_} } keys(%has) ) ) {
				$add->( 'logging_remote', $name, 'absent', $has{$name}{select}, 'forwarded, but not wanted' );
			}
			if ( !@{ $wanted->{remote} } && !%has ) {
				$add->( 'logging_remote', '', 'none', 'none', undef );
			}
			$intact_of->( 'logging_remote', 'remote' );
		} ## end else [ if ( !defined($have) ) ]
	} ## end if ( exists( $wanted->{remote} ) )

	if ( exists( $wanted->{journald} ) ) {
		my $journald = ref( ( $have // {} )->{journald} ) eq 'HASH' ? $have->{journald} : undef;
		if ( !defined($journald) ) {
			$unknown->( 'logging_journald', 'journald is not running or the inventory does not say' );
		} else {
			my $bool = sub {
				my ($value) = @_;
				return
					  lc($value) =~ /\A(?:yes|true|on|1)\z/  ? 'yes'
					: lc($value) =~ /\A(?:no|false|off|0)\z/ ? 'no'
					:                                          undef;
			};
			foreach my $name ( sort( keys( %{ $wanted->{journald} } ) ) ) {
				my $want = $wanted->{journald}{$name};
				my $had  = $journald->{$name};
				my $same = defined($had)
					&& ( lc($had) eq lc($want)
						|| ( defined( $bool->($want) ) && ( $bool->($had) // '' ) eq $bool->($want) ) );
				$add->(
					'logging_journald', $name, $want,
					$had // 'not set',
					$same ? undef : 'is ' . ( $had // 'not set' )
				);
			} ## end foreach my $name ( sort( keys( %{ $wanted->{journald...}})))
			$intact_of->( 'logging_journald', 'journald' );
		} ## end else [ if ( !defined($journald) ) ]
	} ## end if ( exists( $wanted->{journald} ) )

	if ( exists( $wanted->{rotate} ) ) {
		if ( !defined($have) ) {
			$unknown->( 'logging_rotate', 'no logging in the inventory' );
		} elsif ( !defined( $have->{rotator} ) ) {
			$add->( 'logging_rotate', '', 'rotated', 'no rotator', 'neither logrotate nor newsyslog is there' );
		} else {
			my $has = ref( $managed->{rotate} ) eq 'HASH' ? $managed->{rotate} : {};
			foreach my $path ( sort( keys( %{ $wanted->{rotate} } ) ) ) {
				my $want = $wanted->{rotate}{$path};
				my $had  = $has->{$path};
				my $text = 'keep ' . $want->{keep};
				if ( !defined($had) ) {
					$add->( 'logging_rotate', $path, $text, 'not rotated', 'not rotated' );
				} elsif ( _logging_canon($had) ne _logging_canon($want) ) {
					$add->(
						'logging_rotate', $path, $text,
						'keep ' . ( $had->{keep} // '?' ),
						'set up as ' . $json->encode($had)
					);
				} else {
					$add->( 'logging_rotate', $path, $text, $text, undef );
				}
			} ## end foreach my $path ( sort( keys( %{ $wanted->{rotate...}})))
			foreach my $path ( sort( grep { !exists( $wanted->{rotate}{$_} ) } keys( %{$has} ) ) ) {
				$add->(
					'logging_rotate', $path, 'absent',
					'keep ' . ( $has->{$path}{keep} // '?' ),
					'rotated, but not wanted'
				);
			}
			$intact_of->( 'logging_rotate', 'rotate' );
		} ## end else [ if ( !defined($have) ) ]
	} ## end if ( exists( $wanted->{rotate} ) )

	return \@drift;
} ## end sub logging_drift

# _logging_canon
#
# Gives the canonical JSON of a remote target or rotate entry, digits
# as numbers, so one read from JSON and one made here compare the same
# however Perl last used their values.
#
# Args...
#   - entry :: The hash ref.
#
# Returns the JSON text.
#
# Example...
#   _logging_canon( { keep => '7', period => 'daily' } );    # '{"keep":7,"period":"daily"}'
sub _logging_canon {
	my ($entry) = @_;

	my %copy;
	foreach my $key ( keys( %{$entry} ) ) {
		my $value = $entry->{$key};
		$copy{$key} = ( defined($value) && !ref($value) && $value =~ /\A[0-9]+\z/ ) ? 0 + $value : $value;
	}

	return JSON->new->canonical(1)->encode( \%copy );
} ## end sub _logging_canon

# _logging_target_errors
#
# Checks one target of a logging var's remote, for validate_logging.
#
# Args...
#   - target :: The target hash ref.
#   - seen :: Hash ref of the protocol://host:port already given, to 1.
#
# Returns a list of what is wrong.
#
# Example...
#   _logging_target_errors( { host => 'log1', protocol => 'tls' }, {} );    # ( 'remote log1 uses TLS, so needs a ca_file' )
sub _logging_target_errors {
	my ( $target, $seen ) = @_;

	return ('a remote target is not a hash') if ref($target) ne 'HASH';
	my @errors;
	foreach my $key ( sort( keys( %{$target} ) ) ) {
		next if $key =~ /\A(?:host|port|protocol|select|ca_file)\z/;
		push( @errors, 'remote target has a unknown key "' . $key . '"' );
	}
	my $host = $target->{host};
	if ( !defined($host) || ref($host) || $host !~ /\A(?:[A-Za-z0-9][A-Za-z0-9.\-]{0,252}|[0-9A-Fa-f:.]{2,45})\z/ ) {
		return ( @errors, 'remote host "' . ( $host // '' ) . '" is not a host name or IP' );
	}
	my $protocol = $target->{protocol} // 'udp';
	if ( ref($protocol) || !$LOGGING_PORTS{$protocol} ) {
		push( @errors, 'protocol of remote ' . $host . ' is not udp, tcp, or tls' );
		$protocol = 'udp';
	}
	my $port = $target->{port} // $LOGGING_PORTS{$protocol};
	if ( ref($port) || $port !~ /\A[0-9]{1,5}\z/ || $port < 1 || $port > 65535 ) {
		push( @errors, 'port of remote ' . $host . ' is not 1 to 65535' );
	} elsif ( $seen->{ $protocol . '://' . $host . ':' . $port }++ ) {
		push( @errors, 'remote ' . $protocol . '://' . $host . ':' . $port . ' is given more than once' );
	}
	push( @errors, _logging_select_errors( $host, $target->{select} // '*.*' ) );
	if ( defined( $target->{ca_file} ) ) {
		if ( ref( $target->{ca_file} ) || $target->{ca_file} !~ m{\A/[^\s"'\\]{1,1023}\z} ) {
			push( @errors, 'ca_file of remote ' . $host . ' is not a absolute path without whitespace or quotes' );
		} elsif ( $protocol ne 'tls' ) {
			push( @errors, 'ca_file of remote ' . $host . ' is only for TLS' );
		}
	} elsif ( $protocol eq 'tls' ) {
		push( @errors, 'remote ' . $host . ' uses TLS, so needs a ca_file' );
	}

	return @errors;
} ## end sub _logging_target_errors

# _logging_select_errors
#
# Checks a syslog selector of a remote target, parts of facilities and a
# level joined by ;, a level being one of %SYSLOG_LEVELS, = before it for
# only that level.
#
# Args...
#   - host :: The target's host, for the error.
#   - select :: The selector.
#
# Returns a list of what is wrong, empty if fine.
#
# Example...
#   _logging_select_errors( 'log1', 'auth.nope' );    # ( 'select of remote log1, "auth.nope", has a unknown level nope' )
sub _logging_select_errors {
	my ( $host, $select ) = @_;

	my $where = 'select of remote ' . $host;
	return ( $where . ' is not a string' ) if ref($select) || $select eq '' || length($select) > 512;
	my $wanted = 0;
	foreach my $part ( split( /;/, $select, -1 ) ) {
		my ( $facilities, $level ) = split( /\./, $part, 2 );
		return ( $where . ', "' . $select . '", is not FACILITY.LEVEL parts joined by ;' )
			if !defined($level) || $facilities eq '';
		foreach my $facility ( split( /,/, $facilities, -1 ) ) {
			return ( $where . ', "' . $select . '", has a unknown facility ' . $facility )
				if !$SYSLOG_FACILITIES{$facility};
		}
		( my $bare = $level ) =~ s/\A=//;
		return ( $where . ', "' . $select . '", has a unknown level ' . $level )
			if !$SYSLOG_LEVELS{$bare} || ( $level =~ /\A=/ && $bare =~ /\A(?:none|\*)\z/ );
		$wanted++ if $level ne 'none';
	} ## end foreach my $part ( split( /;/, $select, -1 ) )
	return ( $where . ', "' . $select . '", selects nothing' ) if !$wanted;

	return ();
} ## end sub _logging_select_errors

# _logging_rotate_errors
#
# Checks one path of a logging var's rotate, for validate_logging.
#
# Args...
#   - path :: The path or glob.
#   - entry :: Its settings hash ref.
#
# Returns a list of what is wrong.
#
# Example...
#   _logging_rotate_errors( '/var/log/app.log', { keep => 7 } );    # ( 'rotate /var/log/app.log needs a period or max_size' )
sub _logging_rotate_errors {
	my ( $path, $entry ) = @_;

	return ( 'rotate path "' . $path . '" is not a absolute path without whitespace, quotes, #, {, or }' )
		if $path !~ m{\A/[^\s"'\\#{}]{1,1023}\z} || $path =~ m{(?:\A|/)\.\.(?:/|\z)};
	return ( 'rotate ' . $path . ' is not a hash' ) if ref($entry) ne 'HASH';
	my @errors;
	foreach my $key ( sort( keys( %{$entry} ) ) ) {
		next if $key =~ /\A(?:keep|period|max_size|compress|mode|missing_ok)\z/;
		push( @errors, 'rotate ' . $path . ' has a unknown key "' . $key . '"' );
	}
	my $keep = $entry->{keep};
	if ( !defined($keep) || ref($keep) || $keep !~ /\A[0-9]{1,4}\z/ || $keep < 1 || $keep > 1000 ) {
		push( @errors, 'keep of rotate ' . $path . ' is not 1 to 1000' );
	}
	if ( defined( $entry->{period} )
		&& ( ref( $entry->{period} ) || $entry->{period} !~ /\A(?:hourly|daily|weekly|monthly)\z/ ) )
	{
		push( @errors, 'period of rotate ' . $path . ' is not hourly, daily, weekly, or monthly' );
	}
	if ( defined( $entry->{max_size} )
		&& ( ref( $entry->{max_size} ) || $entry->{max_size} !~ /\A[0-9]{1,12}[kKmMgG]?\z/ ) )
	{
		push( @errors, 'max_size of rotate ' . $path . ' is not a size such as 100M' );
	}
	if ( !defined( $entry->{period} ) && !defined( $entry->{max_size} ) ) {
		push( @errors, 'rotate ' . $path . ' needs a period or max_size' );
	}
	if ( defined( $entry->{mode} ) && ( ref( $entry->{mode} ) || $entry->{mode} !~ /\A0?[0-7]{3}\z/ ) ) {
		push( @errors, 'mode of rotate ' . $path . ' is not a octal mode such as 640' );
	}
	foreach my $flag (qw(compress missing_ok)) {
		next if System::InvAndConf::Util::is_flag( $entry->{$flag} );
		push( @errors, $flag . ' of rotate ' . $path . ' is not true or false' );
	}

	return @errors;
} ## end sub _logging_rotate_errors

=head2 validate_dhcp_server

Checks a system's C<dhcp_server> var, as described under
L</DHCP SERVER>. Returns a list of what is wrong, empty if it is fine.
Agents check it again, along with what the daemon's own config has.

    my @errors = validate_dhcp_server( { daemon => 'kea', scopes => { '192.0.2.1/24' => {} } } );
    # ( 'scope "192.0.2.1/24" is not a subnet as CIDR in its usual form with the host bits 0, such as 192.0.2.0/24, 192.0.2.0/24 perhaps' )

=cut

sub validate_dhcp_server {
	my ($dhcp_server) = @_;

	return ('it is not a hash') if ref($dhcp_server) ne 'HASH';

	my @errors;
	foreach my $key ( sort( keys( %{$dhcp_server} ) ) ) {
		next if $key =~ /\A(?:daemon|scopes|reservations)\z/;
		push( @errors, 'unknown key "' . $key . '", only daemon, scopes, and reservations' );
	}
	my $daemon = $dhcp_server->{daemon};
	if ( !defined($daemon) || ref($daemon) || !$DHCP_DAEMONS{$daemon} ) {
		push( @errors, 'daemon is not ' . join( ' or ', sort( keys(%DHCP_DAEMONS) ) ) );
	}

	my $scopes = $dhcp_server->{scopes} // {};
	if ( ref($scopes) ne 'HASH' ) {
		push( @errors, 'scopes is not a hash of subnets' );
		$scopes = {};
	} elsif ( keys( %{$scopes} ) > $DHCP_MAX_SCOPES ) {
		push( @errors, 'scopes has more than ' . $DHCP_MAX_SCOPES );
		$scopes = {};
	}
	my @subnets;
	foreach my $subnet ( sort( keys( %{$scopes} ) ) ) {
		my @scope_errors = _dhcp_scope_errors( $subnet, $scopes->{$subnet} );
		push( @errors,  @scope_errors );
		push( @subnets, $subnet ) if !@scope_errors;
	}
	# Sorted by family and network, a subnet overlapping any other overlaps
	# the one after it, so only neighbours are compared.
	my @sorted = map { $_->[3] } sort { $a->[0] cmp $b->[0] || $a->[1] cmp $b->[1] || $a->[2] <=> $b->[2] } map {
		my ( $network, $prefix_length ) = split( m{/}, $_ );
		[ _address_family($network), _dhcp_packed($network), $prefix_length, $_ ]
	} @subnets;
	foreach my $index ( 1 .. $#sorted ) {
		my ( $subnet, $next_subnet ) = @sorted[ $index - 1, $index ];
		my ($network)      = split( m{/}, $subnet );
		my ($next_network) = split( m{/}, $next_subnet );
		# They overlap if either is in the other.
		next if !_dhcp_in_subnet( $network, $next_subnet ) && !_dhcp_in_subnet( $next_network, $subnet );
		push( @errors, 'scopes ' . $subnet . ' and ' . $next_subnet . ' overlap' );
	}

	my $reservations = $dhcp_server->{reservations} // {};
	if ( ref($reservations) ne 'HASH' ) {
		push( @errors, 'reservations is not a hash of host names' );
		$reservations = {};
	} elsif ( keys( %{$reservations} ) > $DHCP_MAX_RESERVATIONS ) {
		push( @errors, 'reservations has more than ' . $DHCP_MAX_RESERVATIONS );
		$reservations = {};
	}
	# what each address, MAC, and client ID is reserved by, to find those twice
	my %reserved_by;
	foreach my $name ( sort( keys( %{$reservations} ) ) ) {
		my @host_errors = _dhcp_reservation_errors( $name, $reservations->{$name} );
		push( @errors, @host_errors );
		next if @host_errors;

		my $host = $reservations->{$name};
		my $ip   = _dhcp_canonical_ip( $host->{ip} );
		if ( !grep { _dhcp_in_subnet( $ip, $_ ) } @subnets ) {
			push( @errors, 'reservation ' . $name . ', ' . $ip . ', is in none of the scopes' );
		}
		my $family = _address_family($ip);
		foreach my $what ( [ 'address', $ip ], [ 'MAC', $host->{mac} ], [ 'client ID', $host->{client_id} ] ) {
			my ( $label, $value ) = @{$what};
			next if !defined($value);
			my $seen = \$reserved_by{$family}{$label}{ lc($value) };
			if ( defined( ${$seen} ) ) {
				push( @errors, 'reservations ' . ${$seen} . ' and ' . $name . ' have the same ' . $label );
			} else {
				${$seen} = $name;
			}
		} ## end foreach my $what ( [ 'address', $ip ], [ 'MAC',...])
	} ## end foreach my $name ( sort( keys( %{$reservations}...)))

	return @errors;
} ## end sub validate_dhcp_server

=head2 dhcp_server_drift

Compares what a system's C<dhcp_server> var wants against an instance's
DHCP server inventory. Returns an array ref of hash refs, scopes, then
reservations, of C<kind>, C<dhcp_scope> or C<dhcp_reservation>, C<name>,
the subnet or host name, C<wanted>, C<have>, and C<status>, C<ok>,
C<drift>, or C<unknown>, with C<why> for all but C<ok>.

Only what the var lists is compared, and of a scope only the settings it
gives, as the daemon's defaults fill in the rest. A scope's ranges are
those of every inventory scope of its daemon and subnet, as dnsmasq has
one per range. A reservation is found by its daemon and host name.

Takes:

- dhcp_server :: The C<dhcp_server> var, valid.

- scopes :: Array ref of the inventory's DHCP scopes, hash refs of
C<daemon>, C<subnet>, C<interface>, C<ranges>, C<routers>,
C<dns_servers>, C<domain>, C<lease_time>, and C<max_lease_time>.

- reservations :: Array ref of the inventory's DHCP reservations, hash
refs of C<daemon>, C<name>, C<mac>, C<client_id>, and C<ip>.

- known :: If false, the instance has no inventory, so each is
C<unknown>.

    my $drift = dhcp_server_drift( dhcp_server => { daemon => 'kea', scopes => { '192.0.2.0/24' => {} } },
        scopes => [], reservations => [], known => 1 );
    # [ { kind => 'dhcp_scope', name => '192.0.2.0/24', wanted => 'served', have => 'not served',
    #     status => 'drift', why => 'kea does not serve it' } ]

=cut

sub dhcp_server_drift {
	my (%opts) = @_;

	my $wanted = $opts{dhcp_server} // {};
	my $daemon = $wanted->{daemon}  // '';
	my @drift;
	my $add = sub {
		my ( $kind, $name, $want, $had, $why ) = @_;
		push(
			@drift,
			{
				kind   => $kind,
				name   => $name,
				wanted => $want,
				have   => $had,
				status => defined($why) ? 'drift' : 'ok',
				why    => $why
			}
		);
	}; ## end $add = sub

	# the inventory scopes of the daemon, merged per subnet, ranges joined
	my %have_scope;
	foreach my $scope ( grep { ( $_->{daemon} // '' ) eq $daemon } @{ $opts{scopes} // [] } ) {
		my $subnet = lc( $scope->{subnet} // '' );
		my $merged = $have_scope{$subnet} //= { %{$scope}, ranges => undef };
		$merged->{ranges} = join( ',', grep { defined } $merged->{ranges}, $scope->{ranges} ) || undef;
	}
	foreach my $subnet ( sort( keys( %{ $wanted->{scopes} // {} } ) ) ) {
		my $scope = $wanted->{scopes}{$subnet};
		my $want  = _dhcp_scope_text( $scope, $scope );
		if ( !$opts{known} ) {
			push(
				@drift,
				{
					kind   => 'dhcp_scope',
					name   => $subnet,
					wanted => $want,
					have   => '',
					status => 'unknown',
					why    => 'no inventory yet'
				}
			);
			next;
		} ## end if ( !$opts{known} )
		my $have = $have_scope{$subnet};
		if ( !defined($have) ) {
			$add->( 'dhcp_scope', $subnet, $want, 'not served', $daemon . ' does not serve it' );
			next;
		}
		my $had = _dhcp_scope_text( $scope, $have );
		$add->( 'dhcp_scope', $subnet, $want, $had, $had eq $want ? undef : 'its settings differ' );
	} ## end foreach my $subnet ( sort( keys( %{ $wanted->{scopes...}})))

	my %have_host = map { lc( $_->{name} // '' ) => $_ }
		grep { ( $_->{daemon} // '' ) eq $daemon && defined( $_->{name} ) } @{ $opts{reservations} // [] };
	foreach my $name ( sort( keys( %{ $wanted->{reservations} // {} } ) ) ) {
		my $want = _dhcp_host_text( $wanted->{reservations}{$name} );
		if ( !$opts{known} ) {
			push(
				@drift,
				{
					kind   => 'dhcp_reservation',
					name   => $name,
					wanted => $want,
					have   => '',
					status => 'unknown',
					why    => 'no inventory yet'
				}
			);
			next;
		} ## end if ( !$opts{known} )
		my $have = $have_host{ lc($name) };
		if ( !defined($have) ) {
			$add->( 'dhcp_reservation', $name, $want, 'not reserved', $daemon . ' does not reserve it' );
			next;
		}
		my $had = _dhcp_host_text($have);
		$add->( 'dhcp_reservation', $name, $want, $had, $had eq $want ? undef : 'it is reserved differently' );
	} ## end foreach my $name ( sort( keys( %{ $wanted->{reservations...}})))

	return \@drift;
} ## end sub dhcp_server_drift

# _dhcp_scope_errors
#
# Checks one entry of a dhcp_server var's scopes, for validate_dhcp_server.
#
# Args...
#   - subnet :: The subnet as CIDR.
#   - scope :: Its hash.
#
# Returns a list of what is wrong.
#
# Example...
#   _dhcp_scope_errors( '192.0.2.0/24', { ranges => ['192.0.2.10-192.0.2.20'] } );    # ()
sub _dhcp_scope_errors {
	my ( $subnet, $scope ) = @_;

	my ( $network, $prefix_length ) = split( m{/}, $subnet, 2 );
	my $usual  = _dhcp_network( $network, $prefix_length );
	my $family = _address_family($network) // '';
	if ( !defined($usual) || $usual ne $subnet || ( $family eq 'inet' && $prefix_length > 30 ) ) {
		return (  'scope "'
				. $subnet
				. '" is not a subnet as CIDR in its usual form with the host bits 0, such as 192.0.2.0/24'
				. ( defined($usual) && $usual ne $subnet ? ', ' . $usual . ' perhaps' : '' ) );
	}
	return ( 'scope ' . $subnet . ' is not a hash' ) if ref($scope) ne 'HASH';

	my @errors;
	foreach my $key ( sort( keys( %{$scope} ) ) ) {
		next if $key =~ /\A(?:ranges|routers|dns_servers|domain|lease_time|max_lease_time|interface)\z/;
		push( @errors,
				  'scope '
				. $subnet
				. ' has a unknown key "'
				. $key
				. '", only ranges, routers, dns_servers, domain, lease_time, max_lease_time, and interface' );
	}

	my $ranges = $scope->{ranges} // [];
	if ( ref($ranges) ne 'ARRAY' ) {
		push( @errors, 'scope ' . $subnet . ' ranges is not a array' );
		$ranges = [];
	}
	# each range's first and last address, packed, to find overlaps
	my @packed_ranges;
	foreach my $range ( @{$ranges} ) {
		my ( $first, $last ) = split( /-/, ( defined($range) && !ref($range) ) ? $range : '', 2 );
		if ( grep { !_dhcp_in_subnet( $_, $subnet ) } $first, $last ) {
			push( @errors,
				'scope ' . $subnet . ' range "' . ( $range // '' ) . '" is not first-last, both in the subnet' );
			next;
		}
		my @ends = ( _dhcp_packed($first), _dhcp_packed($last) );
		if ( $ends[0] gt $ends[1] ) {
			push( @errors, 'scope ' . $subnet . ' range ' . $range . ' ends before it starts' );
			next;
		}
		push( @packed_ranges, [ @ends, $range ] );
	} ## end foreach my $range ( @{$ranges} )
	@packed_ranges = sort { $a->[0] cmp $b->[0] } @packed_ranges;
	foreach my $index ( 1 .. $#packed_ranges ) {
		next if $packed_ranges[$index][0] gt $packed_ranges[ $index - 1 ][1];
		push( @errors,
				  'scope '
				. $subnet
				. ' ranges '
				. $packed_ranges[ $index - 1 ][2] . ' and '
				. $packed_ranges[$index][2]
				. ' overlap' );
	} ## end foreach my $index ( 1 .. $#packed_ranges )

	if ( defined( $scope->{routers} ) && $family eq 'inet6' ) {
		push( @errors, 'scope ' . $subnet . ' is IPv6, where routers send RAs, so routers can not be handed out' );
	}
	foreach my $list (qw(routers dns_servers)) {
		my $servers = $scope->{$list} // [];
		if ( ref($servers) ne 'ARRAY' || @{$servers} > $DHCP_MAX_SERVERS ) {
			push( @errors, 'scope ' . $subnet . ' ' . $list . ' is not a array of up to ' . $DHCP_MAX_SERVERS );
			next;
		}
		foreach my $server ( @{$servers} ) {
			next if ( _address_family($server) // '' ) eq $family;
			push( @errors,
				'scope ' . $subnet . ' ' . $list . ' "' . ( $server // '' ) . '" is not a address of its family' );
		}
	} ## end foreach my $list (qw(routers dns_servers))

	my $domain = $scope->{domain};
	if ( defined($domain)
		&& ( ref($domain) || length($domain) > 253 || $domain !~ /\A$DHCP_LABEL(?:\.$DHCP_LABEL)*\z/ ) )
	{
		push( @errors, 'scope ' . $subnet . ' domain "' . $domain . '" is not a domain name' );
	}
	foreach my $time (qw(lease_time max_lease_time)) {
		my $value = $scope->{$time};
		next if !defined($value);
		next
			if !ref($value)
			&& $value =~ /\A[0-9]{1,9}\z/
			&& $value >= $DHCP_MIN_LEASE_TIME
			&& $value <= $DHCP_MAX_LEASE_TIME;
		push( @errors,
				  'scope '
				. $subnet . ' '
				. $time
				. ' is not seconds from '
				. $DHCP_MIN_LEASE_TIME . ' to '
				. $DHCP_MAX_LEASE_TIME );
	} ## end foreach my $time (qw(lease_time max_lease_time))
	my ( $lease_time, $max_lease_time ) = @{$scope}{qw(lease_time max_lease_time)};
	if (   defined($lease_time)
		&& defined($max_lease_time)
		&& "$lease_time"     =~ /\A[0-9]+\z/
		&& "$max_lease_time" =~ /\A[0-9]+\z/
		&& $max_lease_time < $lease_time )
	{
		push( @errors, 'scope ' . $subnet . ' max_lease_time is less than its lease_time' );
	}
	if ( defined( $scope->{interface} )
		&& ( ref( $scope->{interface} ) || $scope->{interface} !~ /\A[A-Za-z0-9][A-Za-z0-9_.\-]{0,14}\z/ ) )
	{
		push( @errors, 'scope ' . $subnet . ' interface is not a interface name' );
	}

	return @errors;
} ## end sub _dhcp_scope_errors

# _dhcp_reservation_errors
#
# Checks one entry of a dhcp_server var's reservations, for
# validate_dhcp_server. That its address is in a scope, and is not
# reserved twice, is checked there.
#
# Args...
#   - name :: The host name.
#   - host :: Its hash, of ip and mac or client_id.
#
# Returns a list of what is wrong.
#
# Example...
#   _dhcp_reservation_errors( 'printer', { mac => '52:54:00:12:34:56', ip => '192.0.2.5' } );    # ()
sub _dhcp_reservation_errors {
	my ( $name, $host ) = @_;

	return ( 'reservation "' . $name . '" is not a host name, a single label' )     if $name !~ /\A$DHCP_LABEL\z/;
	return ( 'reservation ' . $name . ' is not a hash of ip and mac or client_id' ) if ref($host) ne 'HASH';

	my @errors;
	foreach my $key ( sort( keys( %{$host} ) ) ) {
		next if $key =~ /\A(?:ip|mac|client_id)\z/;
		push( @errors, 'reservation ' . $name . ' has a unknown key "' . $key . '", only ip, mac, and client_id' );
	}
	if ( !defined( _dhcp_canonical_ip( $host->{ip} ) ) ) {
		push( @errors, 'reservation ' . $name . ' needs a ip, a IPv4 or IPv6 address' );
	}
	if ( defined( $host->{mac} ) == defined( $host->{client_id} ) ) {
		push( @errors, 'reservation ' . $name . ' needs one of mac or client_id' );
	}
	if ( defined( $host->{mac} ) && ( ref( $host->{mac} ) || $host->{mac} !~ /\A[0-9a-f]{2}(?::[0-9a-f]{2}){5}\z/i ) ) {
		push( @errors, 'reservation ' . $name . ' mac is not a MAC, such as 52:54:00:12:34:56' );
	}
	if ( defined( $host->{client_id} )
		&& ( ref( $host->{client_id} ) || $host->{client_id} !~ /\A[0-9a-f]{2}(?::[0-9a-f]{2}){1,127}\z/i ) )
	{
		push( @errors,
			'reservation ' . $name . ' client_id is not hex bytes split by :, such as 01:52:54:00:12:34:56' );
	}

	return @errors;
} ## end sub _dhcp_reservation_errors

# _dhcp_scope_text
#
# Says what a scope sets, for dhcp_server_drift, only the settings the
# wanted scope gives, so the daemon's defaults for the rest do not count.
# Addresses are in their usual form, ranges sorted, and domains lower
# cased, so the var and the inventory can be compared as text.
#
# Args...
#   - wanted :: The scope's hash from the var, for which settings to say.
#   - scope :: The scope to say them of, the var's, with lists as arrays,
#     or the inventory's, with lists as comma separated text.
#
# Returns the text, settings as name=value split by spaces, or 'served'
# if the wanted scope gives none.
#
# Example...
#   _dhcp_scope_text( { routers => ['192.0.2.1'] }, { routers => '192.0.2.1', lease_time => 3600 } );    # 'routers=192.0.2.1'
sub _dhcp_scope_text {
	my ( $wanted, $scope ) = @_;

	my @settings;
	foreach my $setting (qw(ranges routers dns_servers domain lease_time max_lease_time interface)) {
		next if !defined( $wanted->{$setting} );
		next if ref( $wanted->{$setting} ) eq 'ARRAY' && !@{ $wanted->{$setting} };
		my $value  = $scope->{$setting};
		my @values = ref($value) eq 'ARRAY' ? @{$value} : split( /\s*,\s*/, $value // '' );
		if ( $setting eq 'ranges' ) {
			# each as its first and last address, in their usual form, sorted by the first
			my @pairs = sort { ( _dhcp_packed( $a->[0] ) // '' ) cmp( _dhcp_packed( $b->[0] ) // '' ) }
				map {
					[ map { _dhcp_canonical_ip($_) // $_ } split( /-/, $_ ) ]
				} @values;
			@values = map { join( '-', @{$_} ) } @pairs;
		} elsif ( $setting eq 'routers' || $setting eq 'dns_servers' ) {
			@values = map { _dhcp_canonical_ip($_) // $_ } @values;
		}
		push( @settings, $setting . '=' . ( @values ? lc( join( ',', @values ) ) : 'none' ) );
	} ## end foreach my $setting (qw(ranges routers dns_servers domain lease_time max_lease_time interface))

	return @settings ? join( ' ', @settings ) : 'served';
} ## end sub _dhcp_scope_text

# _dhcp_host_text
#
# Says what a reservation is, for dhcp_server_drift, its address and MAC
# or client ID, in their usual form.
#
# Args...
#   - host :: The reservation's hash, from the var or the inventory.
#
# Returns the text.
#
# Example...
#   _dhcp_host_text( { mac => '52:54:00:AB:CD:EF', ip => '192.0.2.5' } );    # 'ip=192.0.2.5 mac=52:54:00:ab:cd:ef'
sub _dhcp_host_text {
	my ($host) = @_;

	my $text = 'ip=' . ( _dhcp_canonical_ip( $host->{ip} ) // 'none' );
	return $text . ' mac=' . lc( $host->{mac} ) if defined( $host->{mac} );
	return $text . ' client_id=' . lc( $host->{client_id} // 'none' );
}

# _dhcp_packed
#
# Packs a address, for comparing two of a family in order.
#
# Args...
#   - address :: A IPv4 or IPv6 address.
#
# Returns the packed address, or undef if it is not valid.
#
# Example...
#   _dhcp_packed('192.0.2.1') lt _dhcp_packed('192.0.2.10');    # 1
sub _dhcp_packed {
	my ($address) = @_;

	my $family = _address_family($address);
	return undef if !defined($family);
	return Socket::inet_pton( ( $family eq 'inet' ? Socket::AF_INET() : Socket::AF_INET6() ), $address );
}

# _dhcp_canonical_ip
#
# Gives a address in its usual form, IPv6 lower cased and shortened.
#
# Args...
#   - address :: A IPv4 or IPv6 address.
#
# Returns the address, or undef if it is not valid.
#
# Example...
#   _dhcp_canonical_ip('2001:DB8:0::5');    # '2001:db8::5'
sub _dhcp_canonical_ip {
	my ($address) = @_;

	my $packed = _dhcp_packed($address);
	return undef if !defined($packed);
	return Socket::inet_ntop( ( length($packed) == 4 ? Socket::AF_INET() : Socket::AF_INET6() ), $packed );
}

# _dhcp_network
#
# Gives the subnet a address is in as CIDR, in its usual form.
#
# Args...
#   - address :: A IPv4 or IPv6 address.
#   - prefix_length :: The prefix length.
#
# Returns the subnet, or undef if either is not valid.
#
# Example...
#   _dhcp_network( '192.0.2.50', 24 );    # '192.0.2.0/24'
sub _dhcp_network {
	my ( $address, $prefix_length ) = @_;

	my $packed = _dhcp_packed($address);
	return undef if !defined($packed) || !defined($prefix_length) || $prefix_length !~ /\A[0-9]{1,3}\z/;
	my $bits = length($packed) * 8;
	return undef if $prefix_length > $bits;
	my $mask = pack( 'B*', ( '1' x $prefix_length ) . ( '0' x ( $bits - $prefix_length ) ) );

	return Socket::inet_ntop( ( $bits == 32 ? Socket::AF_INET() : Socket::AF_INET6() ), $packed & $mask ) . '/'
		. $prefix_length;
} ## end sub _dhcp_network

# _dhcp_in_subnet
#
# Says if a address is in a subnet as CIDR, of the same family.
#
# Args...
#   - address :: The address.
#   - subnet :: The subnet, such as '192.0.2.0/24'.
#
# Returns 1 or 0, 0 if either is not valid.
#
# Example...
#   _dhcp_in_subnet( '192.0.2.5', '192.0.2.0/24' );    # 1
sub _dhcp_in_subnet {
	my ( $address, $subnet ) = @_;

	my ( $network, $prefix_length ) = split( m{/}, $subnet // '', 2 );
	my $family = _address_family($address);
	return 0 if !defined($family) || ( _address_family($network) // '' ) ne $family;
	my $address_network = _dhcp_network( $address, $prefix_length );

	return ( defined($address_network) && $address_network eq _dhcp_network( $network, $prefix_length ) ) ? 1 : 0;
} ## end sub _dhcp_in_subnet

=head2 validate_path

Checks a C<cmdb_path>, as described under L</DESCRIPTION>. Returns a
list of errors, empty if all is well.

    my @errors = Monitoring::Sneck::DangerNoodle::CMDB::validate_path('$slug/$conf_type/$instance.$conf_ext');

=cut

sub validate_path {
	my ($template) = @_;

	if ( !defined($template) || ref($template) || $template eq '' ) {
		return ('must be a path');
	}
	my @tokens = eval { _parse_path($template) };
	if ( !@tokens ) {
		return ( strip_error($EVAL_ERROR) );
	}

	my @errors;
	if ( $template =~ m{\A/} ) {
		push( @errors, 'must be relative to cmdb_dir' );
	}
	my %used;
	foreach my $token (@tokens) {
		next if $token->{kind} ne 'var';
		$used{ $token->{value} } = 1;
	}
	if ( !$used{conf_type} && !$used{conf_ext} ) {
		push( @errors, 'must have $conf_type or $conf_ext, or every format is the same file' );
	}
	if ( !$used{instance} && !$used{system} ) {
		push( @errors, 'must have $instance or $system' );
	}
	# Two captures in a row could split a path more than one way.
	my %captures;
	foreach my $path_name (@PATH_NAMES) {
		$captures{$path_name} = 1;
	}
	foreach my $index ( 1 .. $#tokens ) {
		my $before = $tokens[ $index - 1 ];
		my $after  = $tokens[$index];
		next if $before->{kind} ne 'var';
		next if $after->{kind} ne 'var';
		next if !$captures{ $before->{value} };
		next if !$captures{ $after->{value} };
		push( @errors, '$' . $before->{value} . ' and $' . $after->{value} . ' need something between them' );
	}
	my %dummy;
	foreach my $path_name (@PATH_NAMES) {
		$dummy{$path_name} = 'x';
	}
	my $dummy_path = _fill_path( \@tokens, 'json', \%dummy );
	my $bad_part   = 0;
	foreach my $path_part ( split( m{/}, $dummy_path, -1 ) ) {
		if ( $path_part eq '' || $path_part eq '.' || $path_part eq '..' ) {
			$bad_part = 1;
		}
	}
	if ($bad_part) {
		push( @errors, 'may not have empty, ".", or ".." path parts' );
	}

	return @errors;
} ## end sub validate_path

# _parse_path
#
# Splits a cmdb_path into text and placeholders. Dies on a unknown
# placeholder or a lone $.
#
# Args...
#   - template :: The cmdb_path, such as '$slug/$conf_type/$instance.$conf_ext'.
#
# Returns a list of hash refs, each { kind => 'text', value => $text } or
# { kind => 'var', value => $name }, in order.
#
# Example...
#   my @tokens = _parse_path('$slug/$conf_type/$instance.$conf_ext');
#   # { kind => 'var', value => 'slug' }, { kind => 'text', value => '/' },
#   # { kind => 'var', value => 'conf_type' }, { kind => 'text', value => '/' },
#   # { kind => 'var', value => 'instance' }, { kind => 'text', value => '.' },
#   # { kind => 'var', value => 'conf_ext' }
sub _parse_path {
	my ($template) = @_;

	my %known = ( conf_type => 1, conf_ext => 1 );
	foreach my $path_name (@PATH_NAMES) {
		$known{$path_name} = 1;
	}
	# Each match is one of a ${name}, a $name, plain text, or a stray $.
	my $token_regex = qr/
		\G
		(?:
			\$\{(?<braced>[A-Za-z_]+)\}
			|\$(?<bare>[A-Za-z_]+)
			|(?<text>[^\$]+)
			|(?<stray>\$)
		)
	/x;
	my @tokens;
	while ( $template =~ /$token_regex/gc ) {
		my %token_parts = %LAST_PAREN_MATCH;
		if ( defined( $token_parts{text} ) ) {
			push( @tokens, { kind => 'text', value => $token_parts{text} } );
			next;
		}
		die('has a $ not starting a placeholder') if defined( $token_parts{stray} );
		my $name = $token_parts{braced};
		if ( !defined($name) ) {
			$name = $token_parts{bare};
		}
		if ( !$known{$name} ) {
			my @placeholders;
			foreach my $known_name ( sort( keys(%known) ) ) {
				push( @placeholders, '$' . $known_name );
			}
			die( 'has the unknown placeholder $' . $name . ', must be one of: ' . join( ', ', @placeholders ) );
		}
		push( @tokens, { kind => 'var', value => $name } );
	} ## end while ( $template =~ /$token_regex/gc )

	return @tokens;
} ## end sub _parse_path

# _path_regex
#
# Makes a regex matching paths, relative to cmdb_dir and with / between
# dirs, for one format of a cmdb_path. Each slug, group, instance, or
# system placeholder becomes a named capture of the same name, repeats
# of it having to match the same.
#
# Args...
#   - tokens :: Array ref of tokens from _parse_path.
#   - format :: A key of %FORMATS, such as json.
#
# Returns a compiled regex, anchored at both ends.
#
# Example...
#   my $regex = _path_regex( [ _parse_path('$slug/$conf_type/$instance.$conf_ext') ], 'json' );
#   if ( 'foo/json_confs/web0.json' =~ $regex ) { print $+{slug}, ' ', $+{instance}, "\n" }    # foo web0
sub _path_regex {
	my ( $tokens, $format ) = @_;

	my %seen;
	my $regex = '';
	foreach my $token ( @{$tokens} ) {
		my $kind  = $token->{kind};
		my $value = $token->{value};
		if ( $kind eq 'text' ) {
			$regex .= quotemeta($value);
		} elsif ( $value eq 'conf_type' ) {
			$regex .= quotemeta( $FORMATS{$format}[0] );
		} elsif ( $value eq 'conf_ext' ) {
			$regex .= quotemeta( $FORMATS{$format}[1] );
		} else {
			# A name used again must match what it did the first time.
			if ( $seen{$value} ) {
				$regex .= '\k<' . $value . '>';
			} else {
				$regex .= '(?<' . $value . '>[^/]+)';
			}
			$seen{$value} = 1;
		}
	} ## end foreach my $token ( @{$tokens} )

	return qr/\A$regex\z/;
} ## end sub _path_regex

# _fill_path
#
# Fills in a cmdb_path for one format of a system.
#
# Args...
#   - tokens :: Array ref of tokens from _parse_path.
#   - format :: A key of %FORMATS, such as yaml.
#   - parts :: Hash ref of the slug, group, instance, or system values the
#     path has, as captured by _path_regex.
#
# Returns the path relative to cmdb_dir, with / between dirs.
#
# Example...
#   my $path = _fill_path( [ _parse_path('$slug/$conf_type/$instance.$conf_ext') ], 'yaml', { slug => 'foo', instance => 'web0' } );
#   # foo/yaml_confs/web0.yaml
sub _fill_path {
	my ( $tokens, $format, $parts ) = @_;

	my $path = '';
	foreach my $token ( @{$tokens} ) {
		my $kind  = $token->{kind};
		my $value = $token->{value};
		if ( $kind eq 'text' ) {
			$path .= $value;
		} elsif ( $value eq 'conf_type' ) {
			$path .= $FORMATS{$format}[0];
		} elsif ( $value eq 'conf_ext' ) {
			$path .= $FORMATS{$format}[1];
		} else {
			$path .= $parts->{$value};
		}
	} ## end foreach my $token ( @{$tokens} )

	return $path;
} ## end sub _fill_path

# _valid_parts
#
# Checks the values captured from a path are names. Slugs, groups, and
# instances must pass valid_name. A system must be letters, numbers,
# ., _, or - and not start with a ., as before cmdb_path existed.
#
# Args...
#   - parts :: Hash ref of the slug, group, instance, or system values
#     captured by _path_regex.
#
# Returns 1 if all are valid, otherwise 0.
#
# Example...
#   next if !_valid_parts( { slug => 'foo', instance => 'web0' } );
sub _valid_parts {
	my ($parts) = @_;

	foreach my $name ( keys( %{$parts} ) ) {
		if ( $name eq 'system' ) {
			return 0 if $parts->{system} !~ /\A[A-Za-z0-9_-][A-Za-z0-9._-]*\z/;
		} elsif ( !valid_name( $parts->{$name} ) ) {
			return 0;
		}
	}

	return 1;
} ## end sub _valid_parts

# _differs
#
# Checks if a stored system differs from what syncing would set.
#
# Args...
#   - row :: The CmdbSystem row.
#   - columns :: Hash ref of the columns sync would set.
#
# Returns 1 if anything differs, otherwise 0.
#
# Example...
#   $row->update( \%columns ) if _differs( $row, \%columns );
sub _differs {
	my ( $row, $columns ) = @_;

	my $json = JSON->new->canonical(1);
	foreach my $column ( keys( %{$columns} ) ) {
		my $old;
		my $new;
		if ( $column eq 'vars' ) {
			$old = $json->encode( $row->vars );
			$new = $json->encode( $columns->{vars} );
		} else {
			$old = $row->get_column($column);
			$new = $columns->{$column};
		}
		if ( !defined($old) && !defined($new) ) {
			next;
		}
		return 1 if !defined($old);
		return 1 if !defined($new);
		return 1 if $old ne $new;
	} ## end foreach my $column ( keys( %{$columns} ) )

	return 0;
} ## end sub _differs

1;
