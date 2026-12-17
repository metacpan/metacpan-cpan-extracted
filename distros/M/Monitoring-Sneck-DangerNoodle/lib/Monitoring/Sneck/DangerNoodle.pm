package Monitoring::Sneck::DangerNoodle;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use Digest::SHA qw(sha256_hex);
use File::Slurp qw(read_file);
use File::Spec;
use Monitoring::Sneck::DangerNoodle::Audit     ();
use Monitoring::Sneck::DangerNoodle::CMDB      ();
use Monitoring::Sneck::DangerNoodle::Inventory ();
use Monitoring::Sneck::DangerNoodle::YAML      qw(load_yaml);

=head1 NAME

Monitoring::Sneck::DangerNoodle - central job runner and collector of inventory, sneck, and compliance results for Monitoring::Sneck agents

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle;

    my $dn = Monitoring::Sneck::DangerNoodle->new( config_file => '/usr/local/etc/dangernoodle.yaml' );

    $dn->migrate;

    my $schema = $dn->schema;

=head1 DESCRIPTION

DangerNoodle runs jobs on a fleet of agents and collects the output.
It is made up of the pieces below.

- dangernoodle daemon :: The management daemon. Owns the database, runs
the timeout sweeper and crons, and serves the CLI over a Unix socket via
L<POE::Component::Server::JSONUnix>. See
L<Monitoring::Sneck::DangerNoodle::Daemon>.

- dangernoodle :: The CLI client. Anything other than C<daemon> and
C<migrate> talks to the management daemon. See
L<Monitoring::Sneck::DangerNoodle::App>.

- mojo_dangernoodle :: The HTTP(S) endpoint agents talk to. See
L<Monitoring::Sneck::DangerNoodle::Web>.

- agent_dangernoodle :: The agent, in the separate
L<Monitoring::Sneck::DangerNoodle::Agent> dist.

=head1 ORGANIZATION

Each agent instance is identified by a slug, a primary group, and a
instance name. The full name is C<$slug:$group:$instance>. Names may be
reused, but the combination must be unique. See
L<Monitoring::Sneck::DangerNoodle::Names> for the name rules.

An instance may also have any number of secondary groups.

=head1 JOBS

A job is split into tasks, one per matching instance. Targets are
resolved when the job is created, so instances added later are not
included.

Targets are arrays of slug, group, instance, OS, OS release, and kernel
patterns. Every one given must match, with any pattern in each array
being enough. An empty array matches everything, but at least one array
must be non-empty. Use C<*> to target everything. Group patterns match
secondary groups as well unless C<group_targets_primary_only> is set.

The OS, OS release, and kernel come from the inventory, so instances
that have not sent one never match them. Whole patterns for them are
matched as text, so may hold spaces and the like, such as
C<Debian GNU/Linux 13 (trixie)>. See
L<Monitoring::Sneck::DangerNoodle::Target> and
L<Monitoring::Sneck::DangerNoodle::Jobs/resolve_targets>.

=head2 JOB TYPES

Internal types are run by the agent itself rather than as a spawned
program.

- sneck_fetch :: Internal. Returns the agent's sneck cache as stdout,
which is also stored as its sneck results. See L</SNECK AND COMPLIANCE>.

- api_key_update :: Internal. The agent makes a new API key. The old one
keeps working until the agent first uses the new one.

- inventory :: Internal. The agent collects its hardware inventory and
returns it as stdout, which is stored. See L</INVENTORY>.

- keyring_update :: Internal. Hands agents the keys in the key table,
which they then count when checking signatures. Takes C<users>. Needs
signing like any other. See L</SIGNED JOBS>.

- package_upgrade :: Internal. Upgrades packages with the OS's own
package manager, never installing anything new. Takes C<packages>, the
names, C<full>, to upgrade everything instead, C<allow_full>, letting
families that can only do full upgrades, such as Arch, do one,
C<update_db>, to refresh the package database first, C<include_phased>,
to also take updates being phased in, as Ubuntu has, and C<jails>, a
hash of jail names to the packages to upgrade inside each, via C<pkg
-j>, on FreeBSD. The agent pushes its inventory after. See C<dangernoodle
vuln fix> for building one from known vulnerabilities.

- package :: Internal. Installs, removes, upgrades, or refreshes packages
with the OS's own package manager. Takes C<action>, one of install,
remove, upgrade, or refresh; C<packages>; C<full> and C<allow_full>,
for upgrade; C<update_db>; C<include_phased>; C<dry_run>, to only show
what the package manager would do; and C<jails>, as for
package_upgrade, or for refresh, jail names to empty arrays. Each
action needs its own
permission, C<job.create.package.$action>. The agent pushes its
inventory after, other than for dry runs.

- service :: Internal. Starts, stops, restarts, reloads, enables,
disables, masks, or unmasks services with the system's own service
manager. Takes C<action>; C<services>, the names on the host; C<jails>,
a hash of jail names to the services to act on inside each, via
C<service -j>, on FreeBSD; C<machines>, the same for systemd machines,
via C<systemctl -M>; C<dry_run>, to only list the commands; and
C<force>, to allow stopping, restarting, disabling, or masking ssh or
sshd. The agent never does those to its own service. The C<set> and
C<unset> actions instead change the vars of one service per target,
such as its rc.conf vars on FreeBSD. Both take C<vars>, a hash of names
to values, or for unset, an array of names. Set also takes C<append>
and C<remove>, hashes of names to words to add to or take out of a var;
C<then>, C<restart> or C<reload> after; and C<any_var>, to allow any
rc.conf var. Each action needs its own permission,
C<job.create.service.$action>, and C<any_var> needs
C<job.create.service.set_any>.

- service_config :: Internal. Sets each instance's services up as its
CMDB system's C<services> var says, their vars, then their state, see
L<Monitoring::Sneck::DangerNoodle::CMDB/SERVICES>. Takes C<dry_run>,
C<force>, to allow stopping, disabling, or changing the vars of ssh or
sshd, and C<on_change>, C<restart>, the default, C<reload>, or C<none>,
what is done to a service left running whose vars changed. Which
services may set any rc.conf var is the CMDB's C<any_var>. Needs
C<job.create.service_config>.

- package_config :: Internal. Sets each instance's packages up as its
CMDB system's C<packages> var says, on the host and in its FreeBSD
jails, see L<Monitoring::Sneck::DangerNoodle::CMDB/PACKAGES>. Takes
C<dry_run>, C<force>, to allow touching the packages the agent needs,
C<update_db>, to refresh the package database first, C<allow_full>, for
Arch, where upgrading means upgrading everything, C<include_phased>, and
C<allow_remove>, without which packages wanted absent are left
installed. Needs C<job.create.package_config>, or with C<allow_remove>,
C<job.create.package_config.remove>.

- files_deploy :: Internal. Writes and deletes files as its CMDB
system's C<files> var says, static ones and templates rendered on the
server, then restarts or reloads services if asked, see
L<Monitoring::Sneck::DangerNoodle::ManagedFiles>. Takes C<dry_run>, and
C<force>, to allow restarting or reloading ssh or sshd. Needs
C<job.create.files_deploy>.

- user_config :: Internal. Sets each instance's local users and groups up
as its CMDB system's C<users> var says, on the host and in its FreeBSD
jails, see L<Monitoring::Sneck::DangerNoodle::CMDB/USERS>. Takes
C<dry_run>, C<force>, to allow removing or locking root, the agent's
user, or system accounts, changing a UID or GID, and the like,
C<allow_remove>, without which users and groups wanted absent are left,
C<remove_home>, to remove their homes too, and C<allow_move_home>, to
move the homes of users with C<move_home> whose home changed. Needs
C<job.create.user_config>, or with C<allow_remove>,
C<job.create.user_config.remove>.

- kernel_config :: Internal. Sets the host's sysctls and kernel modules
up as its CMDB system's C<kernel> var says, see
L<Monitoring::Sneck::DangerNoodle::CMDB/KERNEL>. Takes C<dry_run>,
C<force>, to allow changing sysctls that go one way or can cut a host
off and unloading or blacklisting modules in use, and C<allow_remove>,
without which modules wanted absent or blacklisted are left loaded.
Needs C<job.create.kernel_config>, or with C<allow_remove>,
C<job.create.kernel_config.remove>.

- time_config :: Internal. Sets the timezone, hardware clock, NTP
daemon, and its servers up as its CMDB system's C<time> var says, see
L<Monitoring::Sneck::DangerNoodle::CMDB/TIME>. Takes C<dry_run>, and
C<allow_daemon_change>, without which changing which NTP daemon runs is
refused. Needs C<job.create.time_config>, or with
C<allow_daemon_change>, C<job.create.time_config.daemon>.

- boot_config :: Internal. Sets GRUB's kernel params and settings, or
FreeBSD's loader.conf, up as its CMDB system's C<boot> var says, see
L<Monitoring::Sneck::DangerNoodle::CMDB/BOOT>. Takes C<dry_run>, and
C<allow_boot_params>, without which params that can keep the host from
booting are refused. Takes effect at the next boot. Needs
C<job.create.boot_config>, or with C<allow_boot_params>,
C<job.create.boot_config.params>.

- share_config :: Internal. Sets NFS exports and Samba shares up as its
CMDB system's C<shares> var says, see
L<Monitoring::Sneck::DangerNoodle::CMDB/SHARES>. Takes C<dry_run>.
Needs C<job.create.share_config>.

- logging_config :: Internal. Sets remote syslog targets, journald
settings, and log rotation up as its CMDB system's C<logging> var says,
see L<Monitoring::Sneck::DangerNoodle::CMDB/LOGGING>. Takes C<dry_run>.
Needs C<job.create.logging_config>.

- dhcp_server_config :: Internal. Sets the scopes and reservations of Kea
or dnsmasq up as its CMDB system's C<dhcp_server> var says, see
L<Monitoring::Sneck::DangerNoodle::CMDB/DHCP SERVER>. Takes C<dry_run>.
Needs C<job.create.dhcp_server_config>.

- locale_config :: Internal. Sets the default locale and which locales
there are up as its CMDB system's C<locale> var says, the host's and on
FreeBSD its jails', see L<Monitoring::Sneck::DangerNoodle::CMDB/LOCALE>.
Takes C<dry_run>. Needs C<job.create.locale_config>.

- bmc_config :: Internal. Sets the BMC users, anonymous user, cipher
suites, and LAN settings up as its CMDB system's C<bmc> var says, in
band via ipmitool, see L<Monitoring::Sneck::DangerNoodle::CMDB/BMC>.
Takes C<dry_run>, C<force>, to allow leaving no enabled administrator,
and C<allow_bmc_network>, without which LAN changes are refused. Needs
C<job.create.bmc_config>, or with C<allow_bmc_network>,
C<job.create.bmc_config.network>.

- repo_config :: Internal. Sets package repos up as its CMDB system's
C<repos> var says, see L<Monitoring::Sneck::DangerNoodle::CMDB/REPOS>.
Takes C<dry_run>, C<update_db>, to refresh the package database after
where anything changed, and C<allow_remove>, without which repos wanted
absent are left. Needs C<job.create.repo_config>, or with
C<allow_remove>, C<job.create.repo_config.remove>.

- mount_config :: Internal. Sets up the mounts and swap its CMDB system's
C<mounts> var names, see L<Monitoring::Sneck::DangerNoodle::CMDB/MOUNTS>.
Takes C<dry_run>, C<force>, and C<allow_remove>. Needs
C<job.create.mount_config>, or with C<allow_remove>,
C<job.create.mount_config.remove>.

- network_config :: Internal. Sets up the interfaces, addresses, and
routes its CMDB system's C<network> var names, see
L<Monitoring::Sneck::DangerNoodle::CMDB/NETWORK>. Takes C<dry_run>, and
must have a C<confirm> window. Needs C<job.create.network_config>.

- zfs_config :: Internal. Sets up the ZFS datasets its CMDB system's
C<zfs> var names, see L<Monitoring::Sneck::DangerNoodle::CMDB/ZFS>. Takes
C<dry_run>, C<force>, and C<allow_remove>. Needs C<job.create.zfs_config>,
or with C<allow_remove>, C<job.create.zfs_config.remove>.

- reboot :: Internal. The agent runs C<shutdown -r +DELAY>, reports the
task done, and runs nothing else until it has rebooted, see
L<Monitoring::Sneck::DangerNoodle::Jobs/REBOOT>. Takes C<delay>, minutes
from 1 to 1440, default 1. Needs C<job.create.reboot>.

- agent_update :: Internal. The agent fetches a agent build, runs its
self test, puts it in place of itself, and exits for init to start the
new one, see L<Monitoring::Sneck::DangerNoodle::Jobs/AGENT UPDATES>.
Takes C<build>, C<include_unpacked>, and C<confirm>. Needs
C<job.create.agent_update>.

- multi :: Runs several steps in one task, each what a job of its type
would do, see L<Monitoring::Sneck::DangerNoodle::Jobs/MULTI>. Takes
C<steps>, C<on_failure>, and C<dry_run>. Needs C<job.create.multi> plus
what each step needs.

- ensure :: Sets each instance up as its CMDB system says, running the
types that set up each of its vars, in order, as steps of one task, see
L<Monitoring::Sneck::DangerNoodle::Jobs/ENSURE>. Takes C<order>,
C<on_failure>, and the flags of those types. Needs C<job.create.ensure>
plus what each type in its order needs.

- repo :: Internal. Adds, removes, enables, or disables package repos.
Takes C<action>, one of add, remove, enable, or disable; C<name>, the
repo; for add, C<url>, C<url_type>, C<key>, the key as text,
C<key_name>, C<allow_unsigned>, C<suites>, C<components>, and
C<priority>; C<jails>, FreeBSD jails to act inside instead of the host;
C<host>, to act on the host too; C<update_db>, to refresh the package
database after; and C<dry_run>.
Repos are only added in files of their own, and only those are
removed. Each action needs its own permission,
C<job.create.repo.$action>, and adding with C<allow_unsigned> needs
C<job.create.repo.add_unsigned>. The agent pushes its inventory after,
other than for dry runs.

- shell :: Runs C<run> via C</bin/sh -c>. Takes C<run> and C<env>.

- ansible :: Writes C<yaml> to C<ansible.yaml> in a temp dir along with
C<files> and runs C<ansible-playbook -i localhost, -c local ansible.yaml>.
Takes C<yaml>, C<files>, C<verbose>, and C<env>.

- script :: Writes C<script> to C<script> in a temp dir along with
C<files>, makes it executable, and runs it. Takes C<script>, C<files>,
and C<env>.

For internal jobs, dying or a non-zero pseudo exit code is a failure.

None of the C<*_config> types, nor files_deploy or ensure, may be used
by a signed cron, as what they hand out differs per instance. See
L<Monitoring::Sneck::DangerNoodle::Cron/SIGNING>.

C<env> is a hash of environment variables to set. C<files> is a hash of
file names to base64 encoded contents. File names may only contain A-Z,
a-z, 0-9, _, ., and -, may not start with ., and may not be
C<ansible.yaml> or C<script>.

=head2 TASK STATES

- pending :: Waiting to be picked up.

- picked_up :: Picked up by the agent and running.

- ok :: Exited 0.

- failed :: Exited non-zero.

- errored :: Could not be run, such as when the temp dir could not be made
or ansible-playbook is missing.

- pickup_timed_out :: Not picked up before the pickup timeout or the
expire time of the job.

- run_timed_out :: Killed by the agent after hitting the run timeout.

- lost :: Picked up, but the agent did not report back within the run
timeout plus C<lost_grace>.

- canceled :: Canceled.

- no_reboot :: A chain link waiting for its instance to reboot that did
not within its C<reboot_timeout>. Counted as failed. See
L<Monitoring::Sneck::DangerNoodle::Jobs/CHAINS>.

=head2 JOB STATES

- pending :: No task has been picked up yet.

- in_progress :: Some tasks are picked up or done, but not all are done.

- done :: Every task is in a final state.

- no_targets :: The targets matched nothing.

The per state task counts and the job state are kept up to date by a
trigger on the tasks table.

=head2 RESULTS

Results are saved to C<$base_dir/results/$job_id-$task_id/> as
C<stdout>, C<stderr>, and C<combined>, the last being stdout and stderr
interwoven in the order they were written.

Jobs created with C<stream> set have their output streamed by the agent
over a WebSocket while the task runs, appended to the same files, so it
can be followed via C<dangernoodle job output -F>. The upload when the
task finishes replaces it. Streaming is best effort, and an agent may
turn it off. See L<Monitoring::Sneck::DangerNoodle::Web>.

=head1 INVENTORY

Agents report hardware inventory, both on their own every so often and
when a C<inventory> job is run. It is stored in the tables below, one
per type, each with a history table.

- invarea_system :: One row per instance. OS, kernel, hostname, DMI
system, board, chassis, and BIOS info, memory and swap totals, CPU
counts, virtualization, boot time, machine ID, whether swap is
encrypted, the MAC framework and its mode, the FQDN, the CPU power
settings, and whether it can host VMs.

- invarea_cpus :: One row per CPU package, with its microcode revision
and feature flags.

- invarea_cpu_vulnerabilities :: One row per CPU vulnerability the
kernel knows of, with whether it is mitigated.

- invarea_memory_arrays :: One row per memory array of the board, with
its ECC, most memory, and slots used. Needs dmidecode on the agent.

- invarea_memory_modules :: One row per DIMM. Needs dmidecode on the
agent.

- invarea_numa_nodes, invarea_hugepages :: One row per NUMA node,
and one per hugepage size.

- invarea_fru :: One row per power supply, board, or other replaceable
part, from IPMI or SMBIOS.

- invarea_system_slots :: One row per slot the board lists in SMBIOS,
of any kind.

- invarea_pci_devices :: One row per PCI device.

- invarea_pci_slots :: One row per PCI slot the kernel knows of, Linux
only.

- invarea_usb_devices :: One row per USB device, minus root hubs.

- invarea_block_devices :: One row per whole disk, with the storage
controller it is on, if it takes TRIM, and its SMART health and wear.

- invarea_network_interfaces :: One row per network interface,
physical or virtual, with its kind, parent, and members.

- invarea_ip_addresses :: One row per IP address.

- invarea_vpn_tunnels :: One row per configured WireGuard peer, IPsec
connection, or OpenVPN tunnel.

- invarea_dhcp_scopes :: One row per subnet or range a DHCP server on
the instance hands out from.

- invarea_dhcp_reservations :: One row per static host of those
servers.

- invarea_dhcp_leases :: One row per active lease of those servers.

- invarea_arp :: One row per ARP or NDP entry, a neighbor on a
interface.

- invarea_bridge_fdb :: One row per MAC behind a port of a bridge.

- invarea_wireless_radios :: One row per Wi-Fi radio.

- invarea_wireless_interfaces :: One row per interface on those
radios.

- invarea_wireless_stations :: One row per client of a access point
on the instance.

- invarea_wireless_seen :: One row per access point the instance
sees.

- invarea_multipath :: One row per multipath device.

- invarea_partitions :: One row per partition.

- invarea_filesystems :: One row per mounted filesystem.

- invarea_storage_volumes :: One row per LVM logical volume, ZFS
zvol, or graid volume.

- invarea_storage_pools :: One row per ZFS pool, mdraid array, LVM
volume group, gmirror, gconcat, gstripe, or graid array.

- invarea_storage_controllers :: One row per HBA, RAID controller, or
SATA controller.

- invarea_oslvms :: One row per OSLVM, a jail or container.

- invarea_virtual_machines :: One row per hosted VM.

- invarea_vm_disks :: One row per disk of a hosted VM.

- invarea_holds :: One row per held package, on the host, or with
C<oslvm> set, inside an OSLVM.

- invarea_repos :: One row per package repo, enabled or not, on the
host, or with C<oslvm> set, inside an OSLVM.

- invarea_services :: One row per service that is enabled, running,
or enabled by default, on the host, or with C<oslvm> set, inside an
OSLVM.

- invarea_stale_processes :: One row per process running a binary or
library an upgrade replaced, on the host, or with C<oslvm> set, in a
jail.

- invarea_interpreters :: One row per perl, python3, python, and php,
what each points to and its version, on the host, or with C<oslvm> set,
in a jail.

- invarea_language_modules :: One row per perl, python, or php module
no package installed, on the host, or with C<oslvm> set, in a jail.

- invarea_locale :: One row with the default locale, its
C<LANG> and every variable it sets, on the host, or with C<oslvm> set, in
a jail.

- invarea_locales :: One row per locale there, on the host, or with
C<oslvm> set, in a jail.

- invarea_listening :: One row per listening socket, by protocol,
address, and port, on the host, or with C<oslvm> set, inside an OSLVM.

- invarea_users, invarea_groups :: One row per local user or group,
on the host, or with C<oslvm> set, inside a jail. Password hashes are
never stored, only whether one is set and whether it is locked.

- invarea_sysctls, invarea_kernel_modules :: One row per sysctl the
agent reports, which is those set for the next boot plus those matching
its globs, and one row per kernel module that is loaded, built in, or
named in a file kernel_config jobs manage.

- invarea_fstab, invarea_zfs_datasets :: One row per fstab entry, on
the host, or with C<oslvm> set, in a jail's fstab, and one per ZFS
dataset, with its properties set or inherited in C<raw>.

- invarea_bmc, invarea_bmc_lan, invarea_bmc_users :: The BMC, one
row at most, one row per BMC LAN channel, and one per BMC user on each
LAN channel. Passwords are never stored.

- invarea_time, invarea_time_servers :: How the instance keeps time,
one row at most, and one row per server of its NTP daemon.

- invarea_boot, invarea_boot_settings, invarea_boot_environments ::
How the instance boots, one row at most, one row per boot loader
setting, and one per FreeBSD boot environment.

- invarea_firmware :: One row per NIC, GPU, storage controller, BIOS,
BMC, TPM, and Intel ME, with its driver and firmware versions.

- invarea_ups :: One row per UPS NUT or apcupsd watches.

- invarea_certificates :: One row per TLS certificate file ACME clients
keep or services use.

- invarea_audit :: How the audit daemon is set up, one row at most.

- invarea_package_proxies :: One row per proxy a package tool is set
to use.

- invarea_shares, invarea_share_clients, invarea_share_settings ::
One row per NFS export or Samba share, one per client of each, and one
per Samba global setting.

Devices no longer reported have C<present> set to false and
C<removed_at> set, and are set present again if they come back. Each
row also has C<raw>, a hash of OS specific extras, C<first_seen>, and
C<last_seen>.

See L<Monitoring::Sneck::DangerNoodle::Inventory> for the report format
and how devices are matched between reports.

=head1 CRONS

A cron is a job template plus a cron schedule, such as C<0 3 * * *> or
C<@daily>, evaluated in the timezone of the cron. Each time it comes
due, the management daemon creates a normal job from it, with C<cron_id>
set and C<created_by> set to C<cron:$name>. Targets are resolved each
time it fires, so instances added later are picked up.

If runs were missed while the daemon was down, it fires once when the
daemon is back, unless C<catch_up> is off. A run is skipped if the job
from the last run is still pending or in progress, unless
C<allow_overlap> is set. What happened is saved to C<last_status>.

See L<Monitoring::Sneck::DangerNoodle::Cron> for the schedule format.

=head1 TEMPLATES

A template is a named set of job defaults, holding anything a job can
except start and expire times. A job or cron made from one starts from its
values, with anything it sets itself winning. Target lists are replaced
whole, C<env> and C<files> in the details are merged by name, and the
job type always comes from the template.

Jobs record the template they came from in C<template_id>. Crons use
their template live, so a change to it applies to their next run. A
template edit that would break a cron using it is refused, as is
deleting a template crons still use.

See L<Monitoring::Sneck::DangerNoodle::Templates>.

=head1 SNECK AND COMPLIANCE

Agents send their L<Monitoring::Sneck> cache when its results change and
once a day otherwise, and a sneck_fetch job sends it right away. The
results of the checks and compliance checks in it are stored per
instance, along with counts, if any are alerting, and a compliance score.
Debug checks are not stored.

History for check and compliance results only records changes that
matter, such as the exit status, not output or run times changing on
their own.

A compliance score snapshot is kept each time an instance's score or
counts change, overall and per framework, so it can be followed over
time.

Central waivers waive compliance checks across many instances, matched
by check name, control, framework, and the same instance, OS, OS
release, and kernel patterns as jobs, with a reason and an expiry. They
are applied as results arrive, whenever a waiver changes or expires,
and when an inventory changes the OS, OS release, or kernel of a
instance. Waivers in the sneck config of an instance are kept as is.

An instance is stale if nothing has been received from it for longer
than C<sneck_stale>. The agent stops sending a cache sneck has not
updated for a while, so a stopped sneck shows up as stale.

See L<Monitoring::Sneck::DangerNoodle::Sneck> and
L<Monitoring::Sneck::DangerNoodle::Waivers>.

=head1 HISTORY

Every insert, update, and delete on slugs, groups, instances, jobs,
tasks, acl, registration_keys, crons, templates, compliance_waivers,
sneck_checks, compliance_results, and the inventory tables is logged to
the matching C<_history> table as JSON of the old and new row, along
with who made the change. Changes to only C<mtime>, C<lastseen>,
C<last_seen>, C<collected_at>, the task counts of a job, or the run
tracking columns of a cron are not logged.

=head1 USERS

The management daemon and endpoint should run as a dedicated user, such
as C<dangernoodle>, owning C<base_dir>. With the default C<pg> setting,
it connects over the local socket with peer auth, so it also needs a
PostgreSQL role of the same name owning the database.

    # Linux
    useradd --system --home-dir /var/db/dangernoodle --shell /usr/sbin/nologin dangernoodle

    # FreeBSD
    pw useradd dangernoodle -d /var/db/dangernoodle -s /usr/sbin/nologin -c DangerNoodle

    # both
    su postgres -c "createuser dangernoodle"
    su postgres -c "createdb -O dangernoodle dangernoodle"

CLI users need nothing special. Anyone may connect to the socket and the
ACL decides what they may do.

=head1 CONFIG

The config file is YAML, a single mapping of settings. The default is
C</usr/local/etc/dangernoodle.yaml>, which may be changed via the
C<DANGERNOODLE_CONFIG> environment variable. A setting left out gets
its default. One given with no value, such as C<cmdb_dir:> with nothing
after it, is an error, so use C<""> for empty. See
L<Monitoring::Sneck::DangerNoodle::YAML> for what else is refused.

    base_dir:       "/var/db/dangernoodle"
    pg:             "postgresql://dangernoodle@/dangernoodle"
    socket:         "/var/run/dangernoodle/dangernoodle.sock"
    socket_mode:    "0666"
    admin_users:    [ "root" ]
    admin_groups:   [ ]
    pickup_timeout: 86400
    run_timeout:    3600
    lost_grace:     900
    sweep_interval: 30
    chain_max_age:  86400
    poll_interval:  60
    offline_after:  600
    max_upload:     268435456
    sneck_stale:    90000
    clone_ignore:   [ ]
    access_log_dir: "/var/log/dangernoodle"
    secret_key_file: "/var/db/dangernoodle/secrets.key"
    cmdb_dir:        ""
    cmdb_path:       "$slug/$conf_type/$instance.$conf_ext"
    cmdb_full_name_var: "DN_FULL_NAME"
    cmdb_slug_var:      "SLUG"
    cmdb_group_var:     "GROUP"
    cmdb_instance_var:  "INSTANCE"
    cmdb_sync_interval: 0
    cmdb_preview_root:  ""
    cmdb_push:          true
    files_dir:       ""
    files_dir_lock:  false
    ensure_order:    [ "repos", "kernel", "zfs", "mounts", "packages", "locale", "users", "files", "services", "logging", "shares", "time", "boot", "bmc" ]
    syslog_audit:    true
    syslog_audit_ident: "dangernoodle_audit"
    syslog_logs:     true
    syslog_facility: "daemon"
    syslog_ident:    "dangernoodle"
    audit_chain:     true
    required_signatures: 0
    unsigned_job_types:  [ "inventory", "sneck_fetch" ]
    allowed_signers:     ""
    signed_job_window:   86400
    signing_keys:        "any"
    keyring_lifetime:    0
    agent_build_lib:      []
    agent_build_timeout:  900
    agent_update_confirm: 70
    prune_jobs:       365
    prune_history:    365
    prune_inventory:  365
    prune_sneck:      365
    prune_scores:     365
    prune_waivers:    365
    prune_regkeys:    365
    prune_access_log: 365
    vuln_sla_critical: 7
    vuln_sla_high:     30
    vuln_sla_medium:   90
    vuln_sla_low:      180
    vuln_sla_unknown:  0

- base_dir :: Where results are stored. Default :: /var/db/dangernoodle

- pg :: L<Mojo::Pg> connection string. Cannot be used with the
C<pg_*> settings below. Default :: postgresql://dangernoodle@/dangernoodle

- pg_host :: PostgreSQL host, IP, or socket dir. When any C<pg_*>
setting is given, they are used instead of C<pg>. Ones left out fall
back to the defaults shown here, or where none is shown, to libpq's
own, such as C<PGHOST> or the local socket. Default :: undef

- pg_port :: PostgreSQL port. Default :: undef

- pg_user :: PostgreSQL user. Default :: dangernoodle

- pg_pass :: PostgreSQL password. libpq's F<~/.pgpass> or C<PGPASSFILE>
may be used instead. Default :: undef

- pg_database :: PostgreSQL database. Default :: dangernoodle

- socket :: The management daemon socket. Default ::
/var/run/dangernoodle/dangernoodle.sock

- socket_mode :: Socket permissions. Access is controlled by the ACL,
so anyone may connect by default. Default :: 0666

- admin_users :: Users that bypass the ACL. Default :: [ "root" ]

- admin_groups :: Groups that bypass the ACL. Default :: [ ]

- pickup_timeout :: Default seconds a task may wait for pickup, counted
from creation or the job start time, whichever is later.
Default :: 86400

- run_timeout :: Default seconds a task may run. Default :: 3600

- lost_grace :: Seconds past the run timeout before a picked up task is
marked lost. Default :: 900

- sweep_interval :: Seconds between timeout sweeps by the management
daemon. Default :: 30

- chain_max_age :: Seconds after which a job chain still going is
counted as stale by C<dangernoodle extend>, so LibreNMS can alert on
chains stuck waiting, such as on a reboot or a halted job. 0 for never.
See L<Monitoring::Sneck::DangerNoodle::Jobs/CHAINS>. Default :: 86400

- poll_interval :: Seconds agents are told to wait between polls.
Default :: 60

- offline_after :: Seconds since an instance last polled before it is
considered offline. Agents poll while running tasks, so long tasks do
not count. Must be at least three times C<poll_interval>. Default :: 600

- max_upload :: Max bytes for a result upload, and for each stream of
streamed output. Default :: 268435456

- sneck_stale :: Seconds since sneck results were last received before
an instance is flagged as stale. Agents resend daily even if nothing
changed and stop sending if sneck stops updating its cache, so this
should be a bit over a day. Default :: 90000

- clone_ignore :: Identifiers instances may share without being listed
as clones, as C<kind:pattern>, such as C<ip:192.0.2.10> for a keepalived
address, C<ip:198.51.100.0/24>, or C<mac:52:54:00:12:*>. See
L<Monitoring::Sneck::DangerNoodle::Inventory/CLONES>. Default :: [ ]

- inventory_history :: A mapping of inventory types or area sections to
strings of history tokens, C<full>, C<presence>, or C<none>,
C<ignore:FIELD,...> or C<track:FIELD,...>, and C<keep:DAYS>, such as
C<arp: "keep:30">. See
L<Monitoring::Sneck::DangerNoodle::Inventory/parse_history_config>.
Default :: { }

- area_extra :: What becomes of the fields of a row of a area section
with a table of its own that its area does not know, C<drop> or C<keep>,
in its C<extra> column. Only C<keep> lets a field added by
C<inventory tables --update> be filled in straight away. See
L<Monitoring::Sneck::DangerNoodle::Sections>. Default :: drop

- area_extra_sections :: A mapping of area sections to C<drop> or C<keep>,
in place of C<area_extra> for them. Default :: { }

- access_log_dir :: Where the endpoint writes its HTTP access log, in
the combined format, as C<access.log-YYYY-MM-DD>, starting a new file
each day. It must exist and be writable by the endpoint. C<""> turns it
off. See L<Monitoring::Sneck::DangerNoodle::Web::AccessLog>.
Default :: /var/log/dangernoodle

- secret_key_file :: The key secrets are encrypted with. The management
daemon creates it the first time a secret is saved, mode 0640. The
endpoint must be able to read it, and nothing else should. The service
files run both as the same user, so the default works as is. See
L<Monitoring::Sneck::DangerNoodle::Secrets>.
Default :: /var/db/dangernoodle/secrets.key

- cmdb_dir :: A L<Shell::Var::Reader::CMDB> CMDB, or a dir of them, to
read per instance configs from, C<""> for none. See L<Monitoring::Sneck::DangerNoodle::CMDB>.
Default :: ""

- cmdb_path :: Where in C<cmdb_dir> the generated configs are, with
placeholders for the slug, primary group, instance, format dir, and
extension. See L<Monitoring::Sneck::DangerNoodle::CMDB>.
Default :: $slug/$conf_type/$instance.$conf_ext

- cmdb_full_name_var :: The var holding a system's full name,
C<$slug:$group:$instance>, which it is named and matched by.
Default :: DN_FULL_NAME

- cmdb_slug_var :: The var holding the slug, for the full name when
C<cmdb_full_name_var> is not set. Default :: SLUG

- cmdb_group_var :: The same for the group. Default :: GROUP

- cmdb_instance_var :: The same for the instance. Default :: INSTANCE

- cmdb_sync_interval :: Seconds between syncs of the CMDB by the
management daemon, 0 to only sync by hand. C<files_dir> is synced along
with it. Default :: 0

- cmdb_preview_root :: A dir under which a dry run sync may read another
CMDB than C<cmdb_dir>, such as a pull request's checkout, to preview what
it would change, C<""> for none. See L<Monitoring::Sneck::DangerNoodle::CMDB/sync>.
Default :: ""

- cmdb_push :: If true, each sync makes a cmdb_push job for the instances
whose CMDB config changed, so each keeps its own copy for checks and
scripts on it. Agents that pull it are told of a change on their
next poll instead. False hands out neither. See L<Monitoring::Sneck::DangerNoodle::CMDB/CMDB PUSH>.
Default :: true

- files_dir :: A dir of sources, C<""> for none. It holds static files
under C<files> and templates under C<templates>, which files_deploy
jobs hand out as each instance's CMDB system's C<files> var says, plus
job templates under C<jobs> and crons under C<crons>. See
L<Monitoring::Sneck::DangerNoodle::ManagedFiles> and
L<Monitoring::Sneck::DangerNoodle::RepoJobs>. Default :: ""

- files_dir_lock :: If true, templates and crons synced from
C<files_dir> cannot be changed or deleted with the CLI, only there. If
false, they can be, but the next sync puts them back, saying so.
Default :: false

- ensure_order :: The CMDB vars ensure jobs set up, in order, for those
not giving their own. See L<Monitoring::Sneck::DangerNoodle::Jobs/ENSURE>.
Default :: [ "repos", "kernel", "zfs", "mounts", "packages", "locale", "users", "files", "services", "logging", "shares", "time", "boot", "bmc" ]

- syslog_audit :: Send an audit log of what is done to syslog, one JSON
object per entry. See L<Monitoring::Sneck::DangerNoodle::Audit>.
Default :: true

- syslog_audit_ident :: The syslog ident for it. Kept apart from
C<syslog_ident> so syslog can send it to its own file. Default ::
dangernoodle_audit

- syslog_logs :: Send the other logs, such as startup, sweeps, and
failures, to syslog as well. Otherwise they only go to STDERR. With it
on, they also go to STDERR only when STDERR is a terminal.
Default :: true

- syslog_facility :: The syslog facility for both. Default :: daemon

- syslog_ident :: The syslog ident for the other logs.
Default :: dangernoodle

- audit_chain :: Hash chain the audit log entries, so lost or changed
ones show. Default :: true

- required_signatures :: How many people must sign a job before its
tasks are handed out, 0 to hand them out unsigned. Jobs of the types in
C<unsigned_job_types> are never held. See L</SIGNED JOBS>. Default :: 0

- unsigned_job_types :: Job types that are not held for signatures.
Default :: [ "inventory", "sneck_fetch" ]

- allowed_signers :: An OpenSSH allowed signers file to check signatures
against when they are added, C<""> to only check they are good. Only
the agents' own check counts, so this is for catching mistakes early.
Default :: ""

- signed_job_window :: Seconds after the job start, or after it was
created without one, that a job without an expire time may be signed and
run. Default :: 86400

- signing_keys :: C<table> to only count a job signature if the key that
made it is in the key table under the user adding it, or C<any> to take
any good one. See L<Monitoring::Sneck::DangerNoodle::Keys>.
Default :: any

- keyring_lifetime :: Seconds a keyring handed out by a keyring_update job
is good for, after which agents stop counting its keys, or 0 for never.
See L<Monitoring::Sneck::DangerNoodle::Jobs/KEYRINGS>. Default :: 0

- agent_build_lib :: Dirs to load the agent and System::InvAndConf from
when building a fatpacked agent, before C<@INC>, such as the C<lib> dirs
of checkouts. See L<Monitoring::Sneck::DangerNoodle::AgentBuilds>.
Default :: []

- agent_build_timeout :: Seconds a agent build may take before it is
killed. Default :: 900

- agent_update_confirm :: Seconds a agent updated by a agent_update job
has to reach the server, or it puts the old one back, unless the job
gives its own C<confirm>. Also how long the old agent waits on the new
one's self test. See L<Monitoring::Sneck::DangerNoodle::Jobs/AGENT UPDATES>.
Default :: 70

=head2 PRUNING

The management daemon prunes old data a minute after it starts and then
once a day. Each setting is the number of days to keep that type for,
with 0 keeping it forever. Deleted rows are not added to the history
tables. See L<Monitoring::Sneck::DangerNoodle::Prune>.

- prune_jobs :: Jobs that are done or matched nothing, along with their
tasks and saved output, counted from when they last changed. A job
chain is only pruned as a whole, once every job of it is.
Default :: 365

- prune_history :: Rows in every history table. Default :: 365

- prune_inventory :: Inventory items no longer present, counted from
when they were removed. Default :: 365

- prune_sneck :: Sneck checks and compliance results no longer
reported, counted from when they were removed. Default :: 365

- prune_scores :: Compliance score snapshots. The newest of each
instance, overall and per framework, is always kept. Default :: 365

- prune_waivers :: Central waivers, counted from when they expired.
Default :: 365

- prune_regkeys :: Registration keys, counted from when they expired,
or when used up, from when they last changed. Default :: 365

- prune_access_log :: Access log files. Done by the endpoint, as it may
run elsewhere, when it starts and each time it starts a new file.
Default :: 365

=head2 VULNERABILITY SLAS

How many days a known vulnerability of each severity may stay open,
counted from when it was first reported, before it is overdue, with 0
meaning never. Findings a vulnerability exception covers are never
overdue. See C<dangernoodle vuln>.

- vuln_sla_critical :: Default :: 7

- vuln_sla_high :: Default :: 30

- vuln_sla_medium :: Default :: 90

- vuln_sla_low :: Default :: 180

- vuln_sla_unknown :: For findings without a severity. Default :: 0

=head1 SIGNED JOBS

Jobs can be signed with SSH keys, so an agent only runs what people it
trusts signed off on, even if the server is broken into. Each job gets a
payload when it is created, holding its ID, type, details, the full names
of every instance it has a task for, and the time window it may run in.
See L<Monitoring::Sneck::DangerNoodle::Signing>.

C<dangernoodle job sign> signs a job via C<ssh-keygen -Y sign> with a
key in ssh-agent, so the private key need not be on the machine the CLI
runs on, and C<job create --sign> creates and signs it at once. With C<required_signatures> set, its tasks are held
until that many people have signed it, which at 2 or more is a two person
rule. Signing needs the C<job.sign> permission covering every instance
in the job.

Agents with C<allowed_signers> set refuse jobs not signed by enough of
the keys in it. See L<Monitoring::Sneck::DangerNoodle::Agent>. The server
never hands out trust, so revoking a key means removing it from the
agents' files.

Staging, timeouts, streaming, and sneckaries are not signed. Secret
values and CMDB configs are filled in by the server at pickup, so the
payload pins what each instance gets as salted hashes, made when the job
is created. The endpoint errors the task of a signed job if any changed
since, and agents refuse anything that does not match. Before signing,
the CLI shows each instance's CMDB config and checks it against the
hashes.

The payload is kept encrypted with the secret key, and only shown to
users with C<job.sign> or C<secret.use> covering every instance in the
job, as the hashes could be used to guess weak secrets.

Reruns are new jobs, so need signing again. Tasks of a job still
waiting for signatures when its window ends time out.

A cron can be signed too, via C<dangernoodle cron sign>, so the jobs it
makes run on its signature. Agents check its targets themselves, and
that it does not run more often than its C<min_interval>. When jobs of
its type need signatures, runs of a cron that is not signed, or no
longer matches what was signed, are skipped. See
L<Monitoring::Sneck::DangerNoodle::Cron/SIGNING>.

Users keep the keys they sign with in the key table, adding and
removing their own after proving they hold them. With C<signing_keys> at
C<table>, only signatures made with the signer's own keys there count.
C<dangernoodle key export> renders the table as an allowed signers file
for agents. See L<Monitoring::Sneck::DangerNoodle::Keys>.

A keyring_update job hands agents the keys in the table, signed like any
other job, after which they count them too. See
L<Monitoring::Sneck::DangerNoodle::Jobs/KEYRINGS>.

=head1 ACL

See L<Monitoring::Sneck::DangerNoodle::ACL>.

=head1 METHODS

=head2 new

Reads the config and returns the object. Dies if the config cannot be
read or is invalid.

- config_file :: The config file. If it does not exist and was not
given, here or via C<DANGERNOODLE_CONFIG>, the defaults are used.
Default :: C<DANGERNOODLE_CONFIG>, or /usr/local/etc/dangernoodle.yaml

    my $dn = Monitoring::Sneck::DangerNoodle->new;

=cut

# Days to keep each type of data for, see PRUNING.
our @PRUNE_SETTINGS = qw(prune_jobs prune_history prune_inventory prune_sneck prune_scores prune_waivers
	prune_regkeys prune_access_log);

# Days a vulnerability of each severity may stay open, see VULNERABILITY
# SLAS, with their defaults.
our %SLA_SETTINGS = (
	vuln_sla_critical => 7,
	vuln_sla_high     => 30,
	vuln_sla_medium   => 90,
	vuln_sla_low      => 180,
	vuln_sla_unknown  => 0,
);

# Settings that build the connection instead of the pg URL, see CONFIG.
our @PG_SETTINGS = qw(pg_host pg_port pg_user pg_pass pg_database);

sub new {
	my ( $blank, %opts ) = @_;

	# Every prune setting defaults to 365 days, and the pg_* settings to
	# unset.
	my %prune_defaults;
	foreach my $prune_setting (@PRUNE_SETTINGS) {
		$prune_defaults{$prune_setting} = 365;
	}
	my %pg_defaults;
	foreach my $pg_setting (@PG_SETTINGS) {
		$pg_defaults{$pg_setting} = undef;
	}

	# The ensure order default and the job types are the ones Jobs.pm
	# knows, so a new type only has to be added there.
	require Monitoring::Sneck::DangerNoodle::Jobs;

	my $self = {
		config => {
			base_dir            => '/var/db/dangernoodle',
			pg                  => 'postgresql://dangernoodle@/dangernoodle',
			socket              => '/var/run/dangernoodle/dangernoodle.sock',
			socket_mode         => '0666',
			admin_users         => ['root'],
			admin_groups        => [],
			pickup_timeout      => 86400,
			run_timeout         => 3600,
			lost_grace          => 900,
			sweep_interval      => 30,
			chain_max_age       => 86400,
			poll_interval       => 60,
			offline_after       => 600,
			max_upload          => 268435456,
			sneck_stale         => 90000,
			clone_ignore        => [],
			inventory_history   => {},
			area_extra          => 'drop',
			area_extra_sections => {},
			access_log_dir      => '/var/log/dangernoodle',
			secret_key_file     => '/var/db/dangernoodle/secrets.key',
			cmdb_dir            => '',
			cmdb_path           => $Monitoring::Sneck::DangerNoodle::CMDB::DEFAULT_PATH,
			(%Monitoring::Sneck::DangerNoodle::CMDB::NAME_VARS),
			cmdb_sync_interval   => 0,
			cmdb_preview_root    => '',
			cmdb_push            => 1,
			files_dir            => '',
			files_dir_lock       => 0,
			ensure_order         => [@Monitoring::Sneck::DangerNoodle::Jobs::ENSURE_ORDER],
			syslog_audit         => 1,
			syslog_facility      => 'daemon',
			syslog_ident         => 'dangernoodle',
			syslog_audit_ident   => 'dangernoodle_audit',
			syslog_logs          => 1,
			audit_chain          => 1,
			required_signatures  => 0,
			unsigned_job_types   => [ 'inventory', 'sneck_fetch' ],
			allowed_signers      => '',
			signed_job_window    => 86400,
			signing_keys         => 'any',
			keyring_lifetime     => 0,
			agent_build_lib      => [],
			agent_build_timeout  => 900,
			agent_update_confirm => 70,
			%prune_defaults,
			%SLA_SETTINGS,
			%pg_defaults,
		},
	};
	bless $self;

	my $config_file = $opts{config_file};
	my $given       = defined($config_file);
	if ( !$given ) {
		$config_file = $ENV{DANGERNOODLE_CONFIG} // '/usr/local/etc/dangernoodle.yaml';
		$given       = defined( $ENV{DANGERNOODLE_CONFIG} );
	}
	$self->{config_file} = $config_file;

	if ( -e $config_file || $given ) {
		my $raw = read_file( $config_file, err_mode => 'quiet' );
		if ( !defined($raw) ) {
			die( 'failed to read the config file "' . $config_file . '"' );
		}
		my ( $parsed, $error ) = load_yaml($raw);
		if ( !defined($parsed) ) {
			die( 'failed to parse the config file "' . $config_file . '": ' . $error );
		}
		foreach my $key ( keys( %{$parsed} ) ) {
			if ( !exists( $self->{config}{$key} ) ) {
				die( 'unknown key "' . $key . '" in the config file "' . $config_file . '"' );
			}
			$self->{config}{$key} = $parsed->{$key};
		}
		my $has_pg_settings = 0;
		foreach my $pg_setting (@PG_SETTINGS) {
			if ( exists( $parsed->{$pg_setting} ) ) {
				$has_pg_settings = 1;
			}
		}
		if ( exists( $parsed->{pg} ) && $has_pg_settings ) {
			die( '"pg" and the "pg_*" settings can not both be used in the config file "' . $config_file . '"' );
		}
	} ## end if ( -e $config_file || $given )

	if ( !defined( $self->{config}{pg} ) || ref( $self->{config}{pg} ) || $self->{config}{pg} eq '' ) {
		die('"pg" in the config must be a connection string');
	}
	# host and database go into the DSN, which libpq splits on spaces and DBD::Pg on semicolons
	foreach my $key (qw(pg_host pg_database)) {
		if ( defined( $self->{config}{$key} )
			&& ( ref( $self->{config}{$key} ) || $self->{config}{$key} !~ /\A[A-Za-z0-9_.:\/%-]+\z/ ) )
		{
			die( '"' . $key . '" in the config must be a name without spaces, quotes, or semicolons' );
		}
	}
	if (
		defined( $self->{config}{pg_port} )
		&& (   ref( $self->{config}{pg_port} )
			|| $self->{config}{pg_port} !~ /\A[1-9][0-9]{0,4}\z/
			|| $self->{config}{pg_port} > 65535 )
		)
	{
		die('"pg_port" in the config must be a port number');
	}
	if ( defined( $self->{config}{pg_user} )
		&& ( ref( $self->{config}{pg_user} ) || $self->{config}{pg_user} eq '' ) )
	{
		die('"pg_user" in the config must be a user name');
	}
	if ( defined( $self->{config}{pg_pass} ) && ref( $self->{config}{pg_pass} ) ) {
		die('"pg_pass" in the config must be a string');
	}
	foreach my $key (
		qw(pickup_timeout run_timeout lost_grace sweep_interval poll_interval offline_after max_upload
		sneck_stale)
		)
	{
		if ( ref( $self->{config}{$key} ) || $self->{config}{$key} !~ /\A[1-9][0-9]*\z/ ) {
			die( '"' . $key . '" in the config must be a positive integer' );
		}
	}
	if ( ref( $self->{config}{chain_max_age} ) || $self->{config}{chain_max_age} !~ /\A[0-9]+\z/ ) {
		die('"chain_max_age" in the config must be a number of seconds, 0 for never');
	}
	if ( $self->{config}{offline_after} < $self->{config}{poll_interval} * 3 ) {
		die('"offline_after" in the config must be at least three times "poll_interval"');
	}
	foreach my $key (@PRUNE_SETTINGS) {
		if ( ref( $self->{config}{$key} ) || $self->{config}{$key} !~ /\A[0-9]+\z/ ) {
			die( '"' . $key . '" in the config must be a number of days, 0 to never prune' );
		}
	}
	foreach my $key ( sort( keys(%SLA_SETTINGS) ) ) {
		if ( ref( $self->{config}{$key} ) || $self->{config}{$key} !~ /\A[0-9]+\z/ ) {
			die( '"' . $key . '" in the config must be a number of days, 0 for no SLA' );
		}
	}
	foreach my $key (qw(admin_users admin_groups)) {
		if ( ref( $self->{config}{$key} ) ne 'ARRAY' ) {
			die( '"' . $key . '" in the config must be a list' );
		}
	}
	if (
		!eval {
			Monitoring::Sneck::DangerNoodle::Inventory::validate_clone_ignore( $self->{config}{clone_ignore} );
			1;
		}
		)
	{
		my $error = $EVAL_ERROR;
		chomp($error);
		die( $error . ' in the config' );
	} ## end if ( !eval { Monitoring::Sneck::DangerNoodle::Inventory::validate_clone_ignore...})
	if ( ( $self->{config}{area_extra} // '' ) !~ /\A(?:drop|keep)\z/ ) {
		die('"area_extra" in the config must be drop or keep');
	}
	if ( ref( $self->{config}{area_extra_sections} ) ne 'HASH'
		|| grep { !defined($_) || ref($_) || !/\A(?:drop|keep)\z/ }
		values( %{ $self->{config}{area_extra_sections} } ) )
	{
		die('"area_extra_sections" in the config must be a mapping of area sections to drop or keep');
	}
	# Parsed in place, so readers take the settings, not the strings.
	my $history_config = eval {
		Monitoring::Sneck::DangerNoodle::Inventory::parse_history_config( $self->{config}{inventory_history} );
	};
	if ( !defined($history_config) ) {
		my $error = $EVAL_ERROR;
		chomp($error);
		die($error);
	}
	$self->{config}{inventory_history} = $history_config->{settings};
	$self->{config_warnings} = $history_config->{warnings};
	if ( $self->{config}{socket_mode} !~ /\A0?[0-7]{3}\z/ ) {
		die('"socket_mode" in the config must be a octal mode such as 0666');
	}
	if ( !$Monitoring::Sneck::DangerNoodle::Audit::FACILITIES{ $self->{config}{syslog_facility} // '' } ) {
		die( '"syslog_facility" in the config must be one of: '
				. join( ', ', sort( keys(%Monitoring::Sneck::DangerNoodle::Audit::FACILITIES) ) ) );
	}
	# YAML booleans come as JSON::PP::Boolean objects, made 1 or 0 here, with the
	# strings true and false also taken.
	foreach my $key (qw(syslog_audit syslog_logs audit_chain files_dir_lock cmdb_push)) {
		my $value = $self->{config}{$key} // '';
		if ( $value =~ /\A(?:true|1)\z/ ) {
			$self->{config}{$key} = 1;
		} elsif ( $value =~ /\A(?:false|0)\z/ ) {
			$self->{config}{$key} = 0;
		} else {
			die( '"' . $key . '" in the config must be true or false' );
		}
	} ## end foreach my $key (qw(syslog_audit syslog_logs audit_chain files_dir_lock cmdb_push))
	foreach my $key (qw(syslog_ident syslog_audit_ident)) {
		if (  !defined( $self->{config}{$key} )
			|| ref( $self->{config}{$key} )
			|| $self->{config}{$key} !~ /\A[A-Za-z0-9_.-]+\z/ )
		{
			die( '"' . $key . '" in the config must be a word' );
		}
	}
	if ( !defined( $self->{config}{cmdb_dir} ) || ref( $self->{config}{cmdb_dir} ) ) {
		die('"cmdb_dir" in the config must be a path, "" for none');
	}
	if ( !defined( $self->{config}{cmdb_preview_root} ) || ref( $self->{config}{cmdb_preview_root} ) ) {
		die('"cmdb_preview_root" in the config must be a path, "" for none');
	}
	my @cmdb_path_errors = Monitoring::Sneck::DangerNoodle::CMDB::validate_path( $self->{config}{cmdb_path} );
	if (@cmdb_path_errors) {
		die( '"cmdb_path" in the config ' . join( ', ', @cmdb_path_errors ) );
	}
	foreach my $name_var ( sort( keys(%Monitoring::Sneck::DangerNoodle::CMDB::NAME_VARS) ) ) {
		my $var = $self->{config}{$name_var};
		if ( !defined($var) || ref($var) || $var eq '' ) {
			die( '"' . $name_var . '" in the config must be a var name' );
		}
	}
	if ( !defined( $self->{config}{files_dir} ) || ref( $self->{config}{files_dir} ) ) {
		die('"files_dir" in the config must be a path, "" for none');
	}
	my @ensure_errors = Monitoring::Sneck::DangerNoodle::Jobs::ensure_order_errors( $self->{config}{ensure_order} );
	if ( defined( $ensure_errors[0] ) ) {
		my $errors = join( ', ', @ensure_errors );
		$errors =~ s/"order"/"ensure_order" in the config/g;
		die($errors);
	}
	if ( ref( $self->{config}{cmdb_sync_interval} ) || $self->{config}{cmdb_sync_interval} !~ /\A[0-9]+\z/ ) {
		die('"cmdb_sync_interval" in the config must be 0 or a positive integer');
	}
	foreach my $key (qw(base_dir socket)) {
		if ( !defined( $self->{config}{$key} ) || ref( $self->{config}{$key} ) || $self->{config}{$key} eq '' ) {
			die( '"' . $key . '" in the config must be a path' );
		}
	}
	if (  !defined( $self->{config}{secret_key_file} )
		|| ref( $self->{config}{secret_key_file} )
		|| $self->{config}{secret_key_file} eq '' )
	{
		die('"secret_key_file" in the config must be a path');
	}
	if ( !defined( $self->{config}{access_log_dir} ) || ref( $self->{config}{access_log_dir} ) ) {
		die('"access_log_dir" in the config must be a string, "" to turn it off');
	}
	if ( ref( $self->{config}{required_signatures} ) || $self->{config}{required_signatures} !~ /\A[0-9]+\z/ ) {
		die('"required_signatures" in the config must be 0 or a positive integer');
	}
	if ( ref( $self->{config}{signed_job_window} ) || $self->{config}{signed_job_window} !~ /\A[1-9][0-9]*\z/ ) {
		die('"signed_job_window" in the config must be a positive integer');
	}
	my $unsigned_job_types = $self->{config}{unsigned_job_types};
	if ( ref($unsigned_job_types) ne 'ARRAY'
		|| grep { !defined($_) || ref($_) || !$Monitoring::Sneck::DangerNoodle::Jobs::JOB_TYPES{$_} }
		@{$unsigned_job_types} )
	{
		die('"unsigned_job_types" in the config must be a list of job types');
	}
	if ( !defined( $self->{config}{allowed_signers} ) || ref( $self->{config}{allowed_signers} ) ) {
		die('"allowed_signers" in the config must be a path, "" for none');
	}
	if ( ( $self->{config}{signing_keys} // '' ) !~ /\A(?:any|table)\z/ ) {
		die('"signing_keys" in the config must be any or table');
	}
	if ( ref( $self->{config}{keyring_lifetime} ) || $self->{config}{keyring_lifetime} !~ /\A[0-9]+\z/ ) {
		die('"keyring_lifetime" in the config must be 0 or a positive integer of seconds');
	}
	if ( ref( $self->{config}{agent_build_lib} ) ne 'ARRAY'
		|| grep { !defined($_) || ref($_) || $_ eq '' } @{ $self->{config}{agent_build_lib} } )
	{
		die('"agent_build_lib" in the config must be a list of dirs');
	}
	if ( ref( $self->{config}{agent_build_timeout} ) || $self->{config}{agent_build_timeout} !~ /\A[1-9][0-9]*\z/ ) {
		die('"agent_build_timeout" in the config must be a positive integer of seconds');
	}
	if (   ref( $self->{config}{agent_update_confirm} )
		|| $self->{config}{agent_update_confirm} !~ /\A[1-9][0-9]*\z/
		|| $self->{config}{agent_update_confirm} > $Monitoring::Sneck::DangerNoodle::Jobs::MAX_CONFIRM )
	{
		die( '"agent_update_confirm" in the config must be seconds, 1 to '
				. $Monitoring::Sneck::DangerNoodle::Jobs::MAX_CONFIRM );
	}

	return $self;
} ## end sub new

=head2 config

Returns the config hash ref.

    my $base_dir = $dn->config->{base_dir};

=cut

sub config {
	my ($self) = @_;

	return $self->{config};
}

=head2 config_warnings

Returns a array ref of things in the config worth logging that did not
stop it loading, such as C<inventory_history> for a area section without
a typed table.

    _log( $_, 'warning' ) foreach @{ $dn->config_warnings };

=cut

sub config_warnings {
	my ($self) = @_;

	return $self->{config_warnings} // [];
}

=head2 pg

Returns a L<Mojo::Pg> object for the configured database, built from
the C<pg_*> settings if any are set, otherwise from C<pg>.

    my $pg = $dn->pg;

=cut

sub pg {
	my ($self) = @_;

	if ( !defined( $self->{pg} ) ) {
		require Mojo::Pg;
		my $config = $self->{config};
		if ( grep { defined( $config->{$_} ) } @PG_SETTINGS ) {
			my @dsn_parts = ( 'dbname=' . ( $config->{pg_database} // 'dangernoodle' ) );
			if ( defined( $config->{pg_host} ) ) {
				push( @dsn_parts, 'host=' . $config->{pg_host} );
			}
			if ( defined( $config->{pg_port} ) ) {
				push( @dsn_parts, 'port=' . $config->{pg_port} );
			}
			$self->{pg} = Mojo::Pg->new;
			$self->{pg}->dsn( 'dbi:Pg:' . join( ';', @dsn_parts ) );
			$self->{pg}->username( $config->{pg_user} // 'dangernoodle' );
			if ( defined( $config->{pg_pass} ) ) {
				$self->{pg}->password( $config->{pg_pass} );
			}
		} else {
			$self->{pg} = Mojo::Pg->new( $config->{pg} );
		}
	} ## end if ( !defined( $self->{pg} ) )

	return $self->{pg};
} ## end sub pg

=head2 schema

Returns a connected L<Monitoring::Sneck::DangerNoodle::Schema>.

    my $schema = $dn->schema;

=cut

sub schema {
	my ($self) = @_;

	if ( !defined( $self->{schema} ) ) {
		require Monitoring::Sneck::DangerNoodle::Schema;
		my $pg = $self->pg;
		$self->{schema} = Monitoring::Sneck::DangerNoodle::Schema->connect_pg( $pg->dsn, $pg->username, $pg->password );
	}

	return $self->{schema};
} ## end sub schema

=head2 migrate

Migrates the database to the latest version and returns the active
version. The table of each inventory section installed is then made or kept in
line, see L<Monitoring::Sneck::DangerNoodle::Sections/sync>, and the history trigger of each inventory type is then brought in
line with C<inventory_history> in the config, see
L<Monitoring::Sneck::DangerNoodle::InventoryTables/sync_history_sql>.

    my $version = $dn->migrate;

=cut

sub migrate {
	my ($self) = @_;

	require Monitoring::Sneck::DangerNoodle::Migrations;
	my $version = Monitoring::Sneck::DangerNoodle::Migrations->migrate( $self->pg );

	# the tables of the sections installed, see Monitoring::Sneck::DangerNoodle::Sections
	require Monitoring::Sneck::DangerNoodle::Sections;
	Monitoring::Sneck::DangerNoodle::Sections::sync( $self->schema, $self->{config} );

	my $db = $self->pg->db;
	my $sql
		= Monitoring::Sneck::DangerNoodle::InventoryTables::sync_history_sql( $db, $self->{config}{inventory_history} );
	if ( $sql ne '' ) {
		my $tx = $db->begin;
		# history tables already there are skipped, which is not news
		$db->dbh->do(q{SET LOCAL client_min_messages = warning});
		$db->dbh->do($sql);
		$tx->commit;
	}

	return $version;
} ## end sub migrate

=head2 results_dir

Returns the results directory for a task.

    my $dir = $dn->results_dir( $job_id, $task_id );

=cut

sub results_dir {
	my ( $self, $job_id, $task_id ) = @_;

	return File::Spec->catdir( $self->{config}{base_dir}, 'results', $job_id . '-' . $task_id );
}

=head1 FUNCTIONS

=head2 hash_key

Returns the SHA-256 hex digest of an API or registration key.

    my $hash = Monitoring::Sneck::DangerNoodle::hash_key($key);

=cut

sub hash_key {
	my ($key) = @_;

	return sha256_hex($key);
}

=head2 key_matches

Compares a key against a stored hash without exiting early, so the time
taken does not leak how much of it matched. Returns 1 or 0.

    Monitoring::Sneck::DangerNoodle::key_matches( $key, $hash ) or die 'bad key';

=cut

sub key_matches {
	my ( $key, $hash ) = @_;

	return 0 if !defined($key);
	return 0 if !defined($hash);

	my $computed = sha256_hex($key);
	return 0 if length($computed) != length($hash);

	my $diff = 0;
	for ( my $position = 0; $position < length($computed); $position++ ) {
		my $computed_char = ord( substr( $computed, $position, 1 ) );
		my $hash_char     = ord( substr( $hash,     $position, 1 ) );
		$diff |= $computed_char ^ $hash_char;
	}

	return 1 if $diff == 0;
	return 0;
} ## end sub key_matches

=head2 generate_key

Returns a new random key, 64 hex characters read from C</dev/urandom>.

    my $key = Monitoring::Sneck::DangerNoodle::generate_key();

=cut

sub generate_key {
	open( my $fh, '<:raw', '/dev/urandom' ) or die( 'failed to open /dev/urandom: ' . $OS_ERROR );
	my $bytes = '';
	while ( length($bytes) < 32 ) {
		my $read = read( $fh, $bytes, 32 - length($bytes), length($bytes) );
		if ( !$read ) {
			die( 'failed to read /dev/urandom: ' . ( $OS_ERROR || 'EOF' ) );
		}
	}
	close($fh);

	return unpack( 'H*', $bytes );
} ## end sub generate_key

=head1 AUTHOR

Zane C. Bowers-Hadley, C<< <vvelox at vvelox.net> >>

=head1 BUGS

Please report any bugs or feature requests to
L<https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/issues>.

=head1 SUPPORT

You can find documentation for this module with the perldoc command.

    perldoc Monitoring::Sneck::DangerNoodle

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by Zane C. Bowers-Hadley.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut

1;
