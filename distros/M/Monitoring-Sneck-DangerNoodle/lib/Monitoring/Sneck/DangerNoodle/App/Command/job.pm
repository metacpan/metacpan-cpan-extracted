package Monitoring::Sneck::DangerNoodle::App::Command::job;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;
use Encode       qw(decode);
use JSON         ();
use MIME::Base64 qw(decode_base64);
use POSIX        qw(strftime);
use Crypt::JSON::Sign;
use Monitoring::Sneck::DangerNoodle::Signing;
use Monitoring::Sneck::DangerNoodle::App::Command::task ();

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::job - manage jobs

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle job list [--state <state>] [-t <type>] [-n <name>] [--by <who>] [--cron <cron>] [-T <template>]
        [--ticket <ticket id>] [--since <time|age>] [--until <time|age>] [--failed] [--rerun-of <id>] [--chain <id>]
        [--awaiting-signatures|--no-awaiting-signatures]
        [-s <slug>] [-g <group>] [-i <instance>] [-O <os>] [-R <os release>] [-K <kernel>] [--var <name=pattern>] [--iwhere <type=filter>] [-A <agent version>] [-V <virtualization>]
        [--offline|--online] [--not-seen <age>] [--paused|--not-paused] [--needs-reboot|--no-needs-reboot] [--cmdb|--no-cmdb]
        [--limit <count>] [--offset <count>]
    dangernoodle job show <id>
    dangernoodle job chain <id>
    dangernoodle job create -t <type>|-T <template> [-s <slug>] [-g <group>] [-i <instance>] [-P] [--needs-reboot] [--stream]
        [--skip-offline] [-O <os>] [-R <os release>] [-K <kernel>] [--var <name=pattern>] [--iwhere <type=filter>] [--drifted]
        [-n <name>] [-d <description>]
        [--note <note>] [--ticket <ticket id>] [--start <time>] [--expire <time>]
        [--pickup-timeout <secs>] [--run-timeout <secs>]
        [--canary <pattern>|--canary-count <count>] [--batch <count>] [--spread-by <hypervisor|chassis|switch|var:NAME>] [--max-failures <count>]
        [--sneckary <pattern>] [--sneckary-timeout <age>] [--verify-gate] [--soak <age>] [--soak-fail <halt|hold>] [--include-paused]
        [-r <command>] [--yaml <file>] [--script <file>] [-f <file>] [-e <var=value>] [--secret-env <var=secret>] [--secret-file <file=secret>]
        [--action <action>] [--package <name>] [--jail-package <jail=name>] [--full] [--allow-full] [--update-db]
        [--include-phased] [--simulate] [--service <name>] [--jail-service <jail=name>]
        [--machine-service <machine=name>] [--force] [--service-var <name=value>] [--then <restart|reload>] [--any-var]
        [--only-stale]
        [--on-change <restart|reload|none>] [--reboot-delay <minutes>] [--build <id|latest>] [--include-unpacked] [--link <template[,option...]>]... [--no-links]
        [--repo <name>] [--url <url>] [--url-type <type>] [--key-file <file>|--key-url <url>] [--fingerprint <fingerprint>]
        [--key-name <file name>] [--suite <suite>] [--component <component>] [--priority <priority>]
        [--allow-unsigned] [--repo-jail <jail>] [--repo-host]
        [--steps <file>] [--order <var>] [--on-failure <stop|continue|ignore>] [--keyring-user <user>]
        [--allow-remove] [--remove-home] [--allow-move-home] [--allow-daemon-change] [--allow-boot-params]
        [--allow-bmc-network]
        [--confirm <secs> [--confirm-path <path>] [--confirm-notify <service=restart|reload>]]
        [--cmdb-file <format[=file]>] [--cmdb-env] [--cmdb-env-prefix <prefix>] [--allow-missing-cmdb]
        [--allow-default-cmdb <slug:group:instance>] [-v] [--dry-run] [--sign [--key <fingerprint|comment>|--key-path <file>] [-y]]
    dangernoodle job rerun <id> [--failed] [--with-links] [--skip-offline|--no-skip-offline] [--dry-run] [--sign [--key <fingerprint|comment>|--key-path <file>] [-y]]
        [--canary <pattern>|--canary-count <count>] [--batch <count>] [--spread-by <hypervisor|chassis|switch|var:NAME>] [--max-failures <count>]
        [--sneckary <pattern>] [--sneckary-timeout <age>] [--verify-gate] [--soak <age>] [--soak-fail <halt|hold>] [--include-paused]
    dangernoodle job release <id>
    dangernoodle job correlate <id> [--limit <count>]
    dangernoodle job sign <id> [--key <fingerprint|comment>|--key-path <file>] [-y]
    dangernoodle job results <id> [--which <stdout|stderr|combined>] [--lines <count>] [--tail] [-a]
    dangernoodle job cancel <id>
    dangernoodle job history <id>
    dangernoodle job task-show <task id>
    dangernoodle job task-history <task id>
    dangernoodle job output <task id> [--which <stdout|stderr|combined>] [-F]

=head1 LIST

list shows the newest jobs first, 50 by default. Every filter given must
match.

- --state, -t, --ticket :: Exact state, job type, and ticket ID.

- -n, --by :: Patterns for the job name and who created it, such as
C<nss:jdoe> or C<cron:*>. --by may be given more than once or as a
comma separated list.

- --cron, -T :: Jobs made by that cron or from that template.

- --since, --until :: Created at or after, or at or before, a time such
as C<2026-10-01> or an age such as C<7d>, a plain number being seconds.

- --failed :: Jobs with tasks that failed, errored, timed out, or were
lost.

- --rerun-of :: Reruns of that job.

- --chain :: Every job of the chain that job is in, still subject to
--limit and --offset.

- --awaiting-signatures, --no-awaiting-signatures :: Jobs still waiting
for signatures, or those that are not.

- -s, -g, -i, -O, -R, -K, --var, --iwhere, -A, -V, --offline, --online,
--not-seen, --paused, --not-paused, --needs-reboot, --no-needs-reboot,
--cmdb, --no-cmdb ::
Jobs with a task on a matching instance. The instance filter is the same
as for C<instance list>.

- --limit, --offset :: How many to show, and how many to skip first, for
paging.

    dangernoodle job list --failed --since 1d -O freebsd
    dangernoodle job list --by 'cron:*' --limit 20 --offset 20

=head1 CREATE

-t is one of sneck_fetch, api_key_update, inventory, shell, ansible,
script, keyring_update, package_upgrade, package, service, repo,
service_config, package_config, files_deploy, user_config,
kernel_config, repo_config, mount_config, zfs_config, time_config,
network_config,
boot_config, share_config, bmc_config, logging_config, dhcp_server_config,
locale_config, multi, ensure, reboot, cmdb_push, or agent_update, or the job type of a config
unit of a System::InvAndConf area from another distro that a agent
reported, such as poudriere_config, which sets it up as the unit's var
of each instance's CMDB system says, takes --simulate, --force, and
--allow, and needs C<job.create.unit_config>, or with --force or
--allow C<job.create.unit_config.force>. See
L<Monitoring::Sneck::DangerNoodle::Units>.

-s, -g, and -i take slug, group, and instance patterns. -O, -R, and -K
take OS, OS release, and kernel patterns, matched against the inventory
of each instance, such as C<-O freebsd>, C<-R 'FreeBSD 14.*'>, or
C<-R '/^Debian .* 1[23] /'>. Instances that have not sent an inventory
never match those. Each may be given more than once or as a comma
separated list, and every kind given must match. At least one is
required. -P limits group patterns to the primary group.

--needs-reboot limits the targets to instances whose inventory says they
need a reboot to finish updates, such as
C<-t reboot -s '*' --needs-reboot>. It is not a target by
itself, so one of the above is still needed.

--var takes CMDB var patterns as C<NAME=pattern>, such as C<--var ROLE=db>
or C<--var snmpd.enable=1>, a dot reaching into nested vars, matched
against the vars from C<dangernoodle cmdb sync>. It may be given more
than once, every name having to match, and C<ROLE=web,db> matches
either. Instances without a CMDB system never match it. It counts as a
target on its own.

--iwhere takes inventory filters as C<TYPE=FILTER>, the filter being as
for C<inventory list --where>, such as
C<< --iwhere 'block_devices=size>=1000000000000' >>, matching instances
with a row of that type passing it, or with a leading C<!>, none. Given
more than once on one type, a single row must pass all of them. It
counts as a target on its own, and signed crons and templates cannot
use it, as agents cannot check it.

--drifted limits a config job to the instances its targets match whose
drift for the vars it sets up, as C<cmdb drift> shows it, is not all ok,
unknown counting, so a job fixing drift leaves alone hosts needing
nothing. It is worked out at create, and a rerun keeps the instances
the job had. See L<Monitoring::Sneck::DangerNoodle::Jobs/TARGETING BY DRIFT>.

    dangernoodle job create -t package_config -g web --drifted

The OS is C<freebsd> or C<linux>. The OS release is
C<FreeBSD $version> from C<freebsd-version -u> on FreeBSD and
C<PRETTY_NAME> from C</etc/os-release> on Linux, such as
C<Debian GNU/Linux 13 (trixie)>. The kernel is from C<uname -r>.
C<dangernoodle inventory show> shows what an instance has.

Times for --start and --expire are anything PostgreSQL takes, such as
C<2026-10-22 03:00>.

The CMDB config types, those named C<*_config> below, plus files_deploy
and ensure, all take --simulate, which shows what would be done without
changing anything. Signed crons cannot use them, as the config differs
per instance.

- shell :: Needs -r, the command to run. Takes -e.

- ansible :: Needs --yaml, the playbook file. Takes -f, -e, and -v.

- script :: Needs --script, the script file. Takes -f and -e.

- package_upgrade :: Upgrades packages with each OS's own package
manager, without prompting. --package names them, more than once or
comma separated, and only those installed are upgraded, nothing new
being installed. --full upgrades everything instead, which on Debian is
a dist-upgrade, so may install or remove packages as apt decides, but
never moves to a new release. Arch can only do full upgrades, so named
upgrades there need --allow-full. --update-db refreshes the package
database first. --include-phased also takes updates being phased in,
which Ubuntu holds back until a machine's turn, leaving other OSes be. --jail-package, as C<JAIL=names>, more than once,
upgrades packages inside a jail on FreeBSD via C<pkg -j>, the names comma
separated. See C<dangernoodle vuln fix> for building one from
known vulnerabilities.

- package :: Installs, removes, upgrades, refreshes, holds, or unholds
packages with each OS's own package manager, without prompting.
--action is install, remove, upgrade, refresh, hold, or unhold.
--package names the packages, as for package_upgrade. install skips
those already installed, remove, upgrade, and hold skip those not
installed or held, and unhold skips those not held. Holding works on
FreeBSD, Debian, RHEL with versionlock, and SUSE. --full, --allow-full,
--update-db, --include-phased, and --jail-package are as for
package_upgrade, with
--jail-package JAIL alone refreshing a jail. --simulate only shows what
the package manager would do, such as C<apt-get -s> or C<pkg -n>,
changing nothing, which is not the same as --dry-run, which does not
create the job at all. Each action needs its own permission,
C<job.create.package.$action>. Package names are used as given, so
target mixed OSes with a job each.

- service :: Starts, stops, restarts, reloads, enables, disables, masks,
or unmasks services with the system's own service manager, or sets or
unsets their vars. --action picks which, mask and unmask being systemd
only. --service names the services on the host, more than once or comma
separated.
--jail-service, as C<JAIL=names>, acts inside a FreeBSD jail via
C<service -j>, and --machine-service, as C<MACHINE=names>, inside a
systemd machine via C<systemctl -M>. Services already in the state asked
for are skipped. Stopping, restarting, disabling, or masking ssh or sshd
needs --force, and the agent never does those to its own service.
--simulate only lists the commands, changing nothing. Each action needs
its own permission, C<job.create.service.$action>.

--only-stale, for restart and reload, acts only on the services running
a binary or library an upgrade replaced or removed, as the agent finds
right before, see L<System::InvAndConf::Services::Stale>. Those named
that are not are skipped. With none named, on the host or for a
--jail-service of C<JAIL=>, it is every one that is. It does not work
for --machine-service. C<dangernoodle inventory list --iwhere
services=stale=1> lists the instances with one.

- service set, unset :: Change the vars of one service, on the host and
in each jail given: rc.conf vars via C<sysrc> on FreeBSD, the unit's
C</etc/default> or C</etc/sysconfig> env file under systemd, else a
drop-in of its own, and C</etc/conf.d/NAME> under OpenRC.
--service-var gives each, as C<NAME=value>, or for unset, C<NAME>, more
than once. For set, C<NAME+=words> appends words to a var, such as
C<kld_list+=if_bridge>, and C<NAME-=words> removes them, each word only
once, leaving the var set even if empty. On FreeBSD only vars starting
with the service's name, such as C<nginx_>, are allowed, unless
--any-var is given, which needs C<job.create.service.set_any>. --then
restart or reload restarts or reloads the service after, if anything
changed. Vars already so are skipped, and --simulate shows the edits.

- service_config :: Sets each instance's services up as the C<services>
var of its CMDB system says, their vars, then their state, such as
enabled_started or disabled_stopped. See C<dangernoodle cmdb drift> to
see where state differs without running anything, and
L<Monitoring::Sneck::DangerNoodle::CMDB/SERVICES> for the config. A var
set to null is unset. --on-change says what is done to a service left
running whose vars changed, restart, the default, reload, or none.
Which services may set any rc.conf var on FreeBSD, not only their own,
is the CMDB's C<any_var>, see
L<Monitoring::Sneck::DangerNoodle::CMDB/SERVICES>. Needs
C<job.create.service_config>. --force allows stopping,
disabling, or changing the vars of ssh or sshd. --simulate shows the
edits and commands. --allow-missing-cmdb and --allow-default-cmdb work
as for --cmdb-file.

- package_config :: Sets each instance's packages up as the C<packages>
var of its CMDB system says, each present, latest, held, or absent, on
the host and in its FreeBSD jails. See
L<Monitoring::Sneck::DangerNoodle::CMDB/PACKAGES> for the config and
C<dangernoodle cmdb drift> to see where they differ without running
anything. Packages wanted absent are only removed with --allow-remove,
which needs C<job.create.package_config.remove>, otherwise
C<job.create.package_config>. --update-db refreshes the package
database first, --allow-full allows a full upgrade on Arch for latest,
--include-phased takes phased updates on Ubuntu, and --force allows
touching the packages the agent needs, such as perl and pkg.

- user_config :: Sets each instance's local users and groups up as the
C<users> var of its CMDB system says, on the host and in its FreeBSD
jails, adding, changing, locking, and writing SSH keys. See
L<Monitoring::Sneck::DangerNoodle::CMDB/USERS> for the config and
C<dangernoodle cmdb drift> to see where they differ. Users and groups
wanted absent are only removed with --allow-remove, which needs
C<job.create.user_config.remove>, otherwise C<job.create.user_config>,
and their homes only with --remove-home. --allow-move-home moves the
homes of users with C<move_home> whose home changed. --force allows
removing or locking root, the agent's user, and system accounts,
changing a UID or GID, names NSS already has, and removing every key of
a user.

- kernel_config :: Sets each instance's sysctls and kernel modules up as
the C<kernel> var of its CMDB system says, now and for the next boot.
See L<Monitoring::Sneck::DangerNoodle::CMDB/KERNEL> for the config and
C<dangernoodle cmdb drift> to see where they differ. Modules wanted
absent or blacklisted are only unloaded with --allow-remove, which needs
C<job.create.kernel_config.remove>, otherwise
C<job.create.kernel_config>. --force allows changing sysctls that go
one way or can cut a host off, such as kern.securelevel or IP
forwarding, and unloading or blacklisting modules in use.

- time_config :: Sets each instance's timezone, hardware clock, NTP
daemon, and its servers up as the C<time> var of its CMDB system says.
See L<Monitoring::Sneck::DangerNoodle::CMDB/TIME> for the config and
C<dangernoodle cmdb drift> to see where they differ. Changing which
daemon runs needs --allow-daemon-change, which needs
C<job.create.time_config.daemon>, otherwise C<job.create.time_config>.
The job is refused for a CMDB system whose C<services> var also sets a
time daemon's state; the error names it.

- network_config :: Sets each instance's interfaces, addresses, and
routes up as the C<network> var of its CMDB system says, through
rc.conf on FreeBSD and netplan, NetworkManager, or ifupdown on Linux. See
L<Monitoring::Sneck::DangerNoodle::CMDB/NETWORK> for the config and
C<dangernoodle cmdb drift> to see where they differ. It must have
--confirm, as a bad change cuts the host off, and the agent puts the
files back and reapplies them if it can not reach the server after.
Needs C<job.create.network_config>.

- boot_config :: Sets each instance's boot loader up as the C<boot> var
of its CMDB system says, GRUB's kernel params and settings on Linux,
and C</boot/loader.conf> on FreeBSD, taking effect at the next boot.
See L<Monitoring::Sneck::DangerNoodle::CMDB/BOOT> for the config and
C<dangernoodle cmdb drift> to see where they differ and which wait on a
reboot. Params that can keep a host from booting, such as root and
init, are only changed with --allow-boot-params, which needs
C<job.create.boot_config.params>, otherwise C<job.create.boot_config>.

- share_config :: Sets each instance's NFS exports and Samba shares up as
the C<shares> var of its CMDB system says. See
L<Monitoring::Sneck::DangerNoodle::CMDB/SHARES> for the config and
C<dangernoodle cmdb drift> to see where they differ. Exports and shares
defined in files agents do not manage are refused. Needs
C<job.create.share_config>.

- logging_config :: Sets each instance's remote syslog targets, journald
settings, and log rotation up as the C<logging> var of its CMDB system
says, each a drop-in of its own, checked, then its daemon restarted,
put back if either fails. See L<Monitoring::Sneck::DangerNoodle::CMDB/LOGGING>
for the config and C<dangernoodle cmdb drift> to see where it differs.
Needs C<job.create.logging_config>.

- dhcp_server_config :: Sets the scopes and reservations of each
instance's Kea or dnsmasq up as the C<dhcp_server> var of its CMDB system
says, in files of their own the daemon's main config includes, checked,
then the daemon reloaded or restarted, put back if either fails. See
L<Monitoring::Sneck::DangerNoodle::CMDB/DHCP SERVER> for the config and
C<dangernoodle cmdb drift> to see where it differs. Needs
C<job.create.dhcp_server_config>.

- locale_config :: Sets each instance's default locale and which locales
there are up as the C<locale> var of its CMDB system says, via
C<locale.gen> and C<locale-gen>, C<localectl>, or C<login.conf>, its
running jails too on FreeBSD but for those in C<exclude_jails>. See
L<Monitoring::Sneck::DangerNoodle::CMDB/LOCALE> for the config and
C<dangernoodle cmdb drift> to see where it differs. Needs
C<job.create.locale_config>.

- bmc_config :: Sets each instance's BMC up as the C<bmc> var of its
CMDB system says, in band via ipmitool: users, their passwords from
secrets, privileges, the anonymous user, and cipher suites. See
L<Monitoring::Sneck::DangerNoodle::CMDB/BMC> for the config and
C<dangernoodle cmdb drift> to see where they differ. LAN settings are
only changed with --allow-bmc-network, which needs
C<job.create.bmc_config.network>, otherwise C<job.create.bmc_config>.
--force allows leaving no enabled administrator.

- repo_config :: Sets each instance's package repos up as the C<repos>
var of its CMDB system says, adding, updating, enabling, and disabling
them. See L<Monitoring::Sneck::DangerNoodle::CMDB/REPOS> for the config
and C<dangernoodle cmdb drift> to see where they differ. Repos wanted
absent are only removed with --allow-remove, which needs
C<job.create.repo_config.remove>, otherwise C<job.create.repo_config>.
--update-db refreshes the package database after, where anything
changed.

- files_deploy :: Writes and deletes files on each instance as the
C<files> var of its CMDB system says, static ones from C<files_dir>, or
templates rendered on the server for each instance. A path ending in
C</> fills a dir, optionally purging what is not declared. See
C<dangernoodle files> and
L<Monitoring::Sneck::DangerNoodle::ManagedFiles>. Agents only touch
paths their own C<file_paths> allows. Services named by a file's
C<notify> are restarted or reloaded after, if it changed, which for ssh
or sshd needs --force. --simulate shows the diffs. Needs
C<job.create.files_deploy>. Only the rendered result is pinned when
signed, never the templates, so a template, file, or CMDB change after
the job was made fails that instance's task.

- repo :: Adds, removes, enables, or disables package repos. --action
picks which and --repo names the repo, as C<inventory list -t repos>
shows it. add takes --url, and on Debian --suite and --component, each
more than once or comma separated, and may take --priority, or on RHEL
--url-type, baseurl, mirrorlist, or metalink. Repos are added in files
of their own named starting with C<dangernoodle->, and adding again
updates one added before. remove only removes those. A repo not there
is skipped. --update-db refreshes the package database after.
--repo-jail acts inside FreeBSD jails instead of the host, and
--repo-host on the host too. --simulate shows the files that would be
written and the lines that would be edited.

Signature checks stay on. --key-file reads the key the repo is signed
with, and --key-url fetches it, checking it against --fingerprint,
which it needs. A key file may be checked too. Either way the key goes
in the job, so signing the job signs the key, and agents never fetch
it. For OpenPGP keys, the fingerprint is the key's, as C<gpg
--show-keys> prints, and binary keys are armored. For PEM keys, as pkg
and apk use, it is the SHA256 of the file. Alpine needs --key-name,
the file name the repo is signed as. Without a key, the keys the
system already trusts are used. --allow-unsigned turns the checks off,
which needs C<job.create.repo.add_unsigned>. Otherwise each action needs
C<job.create.repo.$action>. Repo definitions differ by OS, so target
mixed OSes with a job each.

- mount_config :: Sets each instance's mounts and swap up as the
C<mounts> var of its CMDB system says, in fstab and mounted now, on the
host and in FreeBSD jails, leaving the rest of fstab alone. See
L<Monitoring::Sneck::DangerNoodle::CMDB/MOUNTS>. Those wanted absent are
only unmounted and removed with --allow-remove, which needs
C<job.create.mount_config.remove>, otherwise C<job.create.mount_config>.
--force allows unmounting system paths, turning off the last swap,
mounting a device not found, and remounting a mount from another
device.

- zfs_config :: Sets each instance's ZFS datasets up as the C<zfs> var
of its CMDB system says, creating them and setting their properties, or
putting those back to inherited. See
L<Monitoring::Sneck::DangerNoodle::CMDB/ZFS>. Datasets
wanted absent are only destroyed with --allow-remove, which needs
C<job.create.zfs_config.remove>, otherwise C<job.create.zfs_config>.
--force allows destroying those with children or snapshots, and
shrinking volumes.

- multi :: Runs the steps in --steps, a YAML or JSON file, see
L<Monitoring::Sneck::DangerNoodle::RepoJobs/load_steps_file>, one after
another in one task, each as a job of its type would. See
L<Monitoring::Sneck::DangerNoodle::Jobs/MULTI>. --on-failure says what a
failed step does, C<stop>, the default, C<continue>, or C<ignore>.
--simulate makes every step a dry run, shell, script, and ansible ones
not being run. Needs C<job.create.multi> plus what each step needs.

- ensure :: Sets each instance up as its CMDB system says, running in
order the types that set up each var its system has, repo_config,
kernel_config, zfs_config, mount_config, package_config, locale_config,
user_config, files_deploy, service_config, logging_config, share_config,
dhcp_server_config, time_config, boot_config, and bmc_config, as steps of one task. --order picks the vars and their
order, such as C<--order packages,services>, defaulting to C<ensure_order>
in the config. --allow-remove, --update-db, --force, and the other
per-type flags go to the types that take them, and --on-failure is as
for multi. See L<Monitoring::Sneck::DangerNoodle::Jobs/ENSURE>. Needs
C<job.create.ensure> plus what each type needs.

- cmdb_push :: Hands each instance its CMDB config to keep for reading,
as C<cmdb sync> does on its own for those whose config changed. See
L<Monitoring::Sneck::DangerNoodle::CMDB/CMDB PUSH>. Needs
C<job.create.cmdb_push>.

- keyring_update :: Hands agents the keys in the key table, see
C<dangernoodle key>, which they then count when checking signatures,
alongside their own C<allowed_signers>. --keyring-user limits it to the
keys of those users. The keys are filled in when it is created, so
signing it approves that list, and a rerun fills them in again. Agents
only take a keyring newer than the one they have. See
L<Monitoring::Sneck::DangerNoodle::Jobs/KEYRINGS>.

- reboot :: Reboots each instance. The agent runs C<shutdown -r +MINUTES>,
reports the task done, then runs nothing else until it has rebooted.
--reboot-delay gives the minutes, 1 to 1440, default 1. It takes no
--confirm and cannot be a multi step. See
L<Monitoring::Sneck::DangerNoodle::Jobs/REBOOT>.

    dangernoodle job create -t reboot -s '*' --needs-reboot --canary-count 1 --batch 25%

- agent_update :: Has each agent replace itself with a agent build, see
C<dangernoodle agent>. --build is its ID, or latest for the newest good
one, filled in when the job is made. The agent runs the new one's self
test, puts it in place, and exits for init to start it, which then has
--confirm seconds, default C<agent_update_confirm> from the config, to
reach the server or it puts the old one back. Agents already running the
build are left out, as are those not running as a fatpacked file unless
--include-unpacked is given. See
L<Monitoring::Sneck::DangerNoodle::Jobs/AGENT UPDATES>.

    dangernoodle job create -t agent_update --build latest -s '*' --canary-count 2 --batch 20%

-f adds a file to the temp dir the job runs in, using its base name.
-e sets an environment variable as C<NAME=value>.
--cmdb-file adds the instance's own config from the CMDB as a file,
json, yaml, toml, or shell, named C<cmdb.json>, C<cmdb.yaml>,
C<cmdb.toml>, or C<cmdb.sh> unless given as C<format=file>, and may be
given more than once. --cmdb-env sets its top level vars as environment
variables, prefixed by C<CMDB_> or --cmdb-env-prefix, which may be
empty. The job's own variables win. A job asking for either is refused
if any instance it targets has no CMDB system. --allow-missing-cmdb
gives those instances the task without it. --allow-default-cmdb gives
them the system of the full name given, such as C<www:web:default>. If that system does
not exist, they are left out, unless --allow-missing-cmdb is given too.
See C<dangernoodle cmdb>.

--secret-env sets one from a secret, as C<NAME=secret>, and --secret-file
adds a file holding a secret, as C<file=secret>. Only the secret names
are stored with the job. See C<dangernoodle secret>.

-T starts from a template, with any options given overriding it. Giving
-s, -g, -i, -O, -R, or -K replaces that list of patterns from the
template, and C<-s ''> clears it. -P and --no-primary-only override its
primary only flag, and --needs-reboot and --no-needs-reboot its needs
reboot flag. -r, --yaml, --script, and -v replace what the
template sets, while -e and -f add to its environment variables and
files, replacing any of the same name. -t may be left out, and must
match if given. The job name defaults to the template name. See
L<Monitoring::Sneck::DangerNoodle::Templates>.

--dry-run checks everything and shows the instances it would run on,
without creating the job. Offline instances, and those that have never
polled, are listed, as their tasks will wait until they come back or the
pickup timeout. Instances the ACL would refuse are listed too, as they
would make the real create fail. Exits non-zero if any would be refused.

--skip-offline leaves out instances that are offline or have never
polled, so they get no task. See C<offline_after> in
L<Monitoring::Sneck::DangerNoodle/CONFIG>. --no-skip-offline overrides a
template setting it.

--stream asks the agent to stream the output to the endpoint while it
runs. See L<Monitoring::Sneck::DangerNoodle::Web>.

=head1 STAGES

A job can be rolled out in stages, each released once the one before it
has finished. See L<Monitoring::Sneck::DangerNoodle::Jobs/STAGES>.

--canary takes full name patterns for the targets to run on first, and
may be given more than once or as a comma separated list. Each must
match at least one target. --canary-count picks that many targets at
random instead, or a percent of them, such as C<10%>, which must come to
less than all of them. Only one of the two may be used. Any failure
among the canaries halts the job.

--batch splits the rest into stages of that many, or that percent of
them. --spread-by keeps targets sharing a host, with C<hypervisor>, a
chassis, with C<chassis>, or a CMDB var, with C<var:NAME>, out of the same
stage, so both halves of a pair never go down together. --max-failures is how many tasks of a batch may fail, or what
percent of it, before the job halts, default 0. Failed, errored, timed
out, and lost all count.

Halting cancels the tasks still held. C<job release> releases the next
stage now, whether or not the current one has finished, and picks a
halted job back up. C<job show> shows the stage each task is in,
counting from 1, after the canaries if any.

    dangernoodle job create -T upgrade -g web --canary-count 2 --batch 25% --max-failures 1
    dangernoodle job release 42

--sneckary has the canaries also prove themselves through sneck. After
a canary's command finishes, its agent waits for sneck to run again, up
to --sneckary-timeout, default 7m, then checks every sneck check and
compliance test matching the patterns. It passes if each pattern matches
something and all of it is ok, compliance tests waived by the sneck
config counting as ok. A C<check:> or C<compliance:> prefix limits a
pattern to that kind. Anything else, including sneck not running again
in time, fails the canary, halting the job. It needs canaries. See
L<Monitoring::Sneck::DangerNoodle::Jobs/SNECKARY>.

    dangernoodle job create -T upgrade -g web --canary-count 1 --sneckary http --sneckary 'compliance:CIS-5.*'

A config task that ends ok, as from package_config, network_config, or
ensure, is checked against the inventory its agent sends after it, its
C<verify> becoming C<verified>, C<drifted>, or C<unknown>, see
C<task show>. --verify-gate makes a drifted task a failure, so a
drifted canary halts the job, and holds each stage until its tasks are
checked. See L<Monitoring::Sneck::DangerNoodle::Jobs/VERIFYING>.

    dangernoodle job create -t package_config -g web --canary-count 1 --batch 25% --verify-gate

--soak holds the next stage until the canaries have held their change
that long, such as C<3d>, rather than only passing right after it. Each
canary's soak starts with its first inventory after the task, and what
that showed the task changed must stay as it was, sneck must keep
reporting with nothing but ok since, only the checks --sneckary matches
if given, and an inventory must come once the time is up. --soak-fail
says what a canary failing it does, C<halt>, the default, halting the
job, or C<hold>, holding the stage and starting its clock again. The
task's C<soak> and C<soak_detail> say how it is going, see C<task show>.
It needs canaries. See L<Monitoring::Sneck::DangerNoodle::Jobs/SOAK>.

    dangernoodle job create -T upgrade -g web --canary-count 2 --batch 25% --soak 3d
    dangernoodle job create -T upgrade -g db --canary db-01 --soak 1d --soak-fail hold --sneckary postgres

C<job correlate> compares the inventory of the targets whose tasks failed
with those that succeeded, as it was when the job was made, and lists
the features that set them apart, such as a BIOS or driver version, a
package version, or a OS release, with how many of the targets not run
yet share each. C<present> 0 means the failed ones lack what the
succeeded ones have. --limit is the most listed, default 20. With few
targets, chance sets many apart, so take them as leads. See
L<Monitoring::Sneck::DangerNoodle::Jobs/FAILURE CORRELATION>.

    dangernoodle job correlate 42

=head1 CHAINS

--link makes the job the first of a chain, each link a job made from the
template it names, run on an instance once the one before it ended
there. Given once per link, in order, as C<TEMPLATE[,OPTION...]>:

- when=succeeded|failed|always :: Which ending of the task before sends
the instance on. Default :: succeeded

- after-reboot :: Wait until the instance has rebooted since the task
before was picked up.

- reboot-timeout=AGE :: How long to wait for that reboot before failing
the task as C<no_reboot>. Default :: 1h

- delay=AGE :: How long to wait after the task before ended.
Default :: 0

- barrier :: Run as one job on the template's own targets once every
job before it is done, see below.

- require=all|COUNT|PERCENT% :: With barrier, how many tasks of the job
before must be ok for it to count as succeeded. Default :: all

- only-succeeded :: With barrier, leave out the instances not ok in the
job before.

- delegate :: Run on the one instance the template targets, once per
instance coming through, see below.

--no-links clears those of the template. C<job show> lists the chain of
any job in it, C<job chain ID> a summary of it, and C<job list --chain
ID> its jobs. See L<Monitoring::Sneck::DangerNoodle::Jobs/CHAINS>.

    dangernoodle job create -t package_upgrade --full -g web --canary-count 1 \
        --link reboot --link verify,after-reboot,reboot-timeout=15m --link collect-logs,when=failed

With C<barrier>, a link runs on its template's own targets, in its own
stages, as one job, once every job before it is done, rather than
following each instance. C<when> is then for the job before as a whole,
which counts as succeeded when C<require=> of its tasks were ok: C<all>,
the default, a count, or a percent. C<only-succeeded> leaves out those
of its instances not ok in the job before. See
L<Monitoring::Sneck::DangerNoodle::Jobs/BARRIERS>.

    dangernoodle job create -T upgrade-db --link upgrade-web,barrier,require=90% --link lb-reload,barrier
    dangernoodle job chain 42

With C<delegate>, a link runs on the one instance its template targets,
once per instance coming through, such as draining each on a load
balancer. The task is told which instance it is for via
C<DANGERNOODLE_FOR_*> environment variables. See
L<Monitoring::Sneck::DangerNoodle::Jobs/DELEGATES>.

    dangernoodle job create -t shell -r uptime -g web --batch 2 \
        --link lb-drain,delegate --link upgrade --link lb-undrain,delegate

=head1 CONFIRM

--confirm gives the task a confirm window, for changes that could cut a
host off, such as firewall rules or sshd_config. After the task makes
its changes, the agent has that many seconds to reach the server on a
new connection. If it cannot, it puts back what it backed up, runs any
multi steps with C<when: rollback>, restarts or reloads the
--confirm-notify services, and fails the task, which C<task show> then
shows as C<rolled_back>. The window must be shorter than the run
timeout.

Files a files_deploy step writes are always backed up. --confirm-path
adds paths or globs to back up first, for files changed some other way,
and must fall within the agent's C<file_paths>. All types but
sneck_fetch, api_key_update, inventory, keyring_update, reboot, and cmdb_push
take --confirm. See L<Monitoring::Sneck::DangerNoodle::Jobs/CONFIRM>.

    dangernoodle job create -t shell -r 'cp /var/tmp/pf.conf /etc/pf.conf && pfctl -f /etc/pf.conf' -g fw \
        --confirm 60 --confirm-path /etc/pf.conf --confirm-notify pf=reload

Confirming only shows the agent can reach the server. It does not show
that inbound SSH still works.

=head1 SIGNING

sign signs a job with a key in ssh-agent via C<ssh-keygen -Y sign>, and
--sign on create and rerun signs the new job straight away. The private
key never has to be on the machine the CLI runs on, so it can live in a
password manager or on a hardware key and be forwarded. With one key
loaded, that is the one used. With more, --key picks it by its SHA256
fingerprint or comment, as C<ssh-add -L> shows them.
C<DANGERNOODLE_SIGNING_KEY> does the same without the option.

Without an agent, --key-path, or C<DANGERNOODLE_SIGNING_KEY_PATH>, signs
with a key file instead, ssh-keygen asking for its passphrase. That
means the private key is on the machine, so it is the fallback, not the
norm.

The payload pins the secret values and CMDB configs each instance gets
as of when the job was created. Before signing, run from a terminal, it
shows what is being signed: the job type, window, targets, and details,
the secrets used, without their values, and each instance's CMDB config.
It then asks before signing. -y skips that. Either way, the CMDB configs
are checked against what was pinned, and it refuses to sign if any
changed. Seeing the payload, and so signing, needs C<job.sign> covering
every instance in the job.

If the daemon has C<required_signatures> set, the tasks of a new job are
held until that many people have signed it. show says who has, and
list --awaiting-signatures lists the jobs still waiting. A job not
signed by its expire time, or C<signed_job_window> after it starts,
times out. Reruns are new jobs, so need signing again.

Agents only check signatures if set up to. See
L<Monitoring::Sneck::DangerNoodle/SIGNED JOBS>.

    dangernoodle job create -T upgrade -g web --sign
    dangernoodle job sign 42 --key yubikey
    dangernoodle job sign 42 --key SHA256:0WLH8Or1XMQ9z9g0kO5CBAXDvsfZj3tRrvVR6rGRhSQ

=head1 RESULTS

results groups the tasks of a job by state, exit code, sneckary, and
output, biggest group first, so a fleet wide job reads as a handful of
outcomes. Each group shows how many instances, the first few of them,
and the first lines of the output. Each instance is shown with its task
ID in brackets, as C<www:web:web-01[17]>, for C<task show> and C<task
output>. --which picks stdout, stderr, or combined, the default. --lines
sets how many lines to show, default 5, and --tail takes them from the
end rather than the start. -a lists every instance.

    dangernoodle job results 42 --which stderr

=head1 PAUSED INSTANCES

Paused instances are left out of new jobs, and listed by --dry-run.
--include-paused gives them tasks anyway, which wait until they are
resumed. See C<instance pause>.

=head1 RERUN

rerun creates a new job with the same values as an old one, running on
the same instances. --failed limits it to instances whose tasks failed,
errored, timed out, or were lost. Targets are not resolved again, so
instances added since are not picked up, and deleted ones are left out.
--skip-offline and --no-skip-offline override the old job's setting.
--canary, --canary-count, --batch, --max-failures, --sneckary,
--sneckary-timeout, --soak, and --soak-fail stage the rerun, and are not
copied from the old job. --dry-run works the same as for create. The new job has
C<rerun_of> set to the old one.

A chain link, any job of a chain but the first, cannot be rerun alone,
as it would lose what it followed, such as the reboot it waited for.
--with-links reruns it with the links after it, as a new chain, once
no job of the old chain, or of any chain rerun from it, is still running
or halted.
A link reruns on the instances its chain reached, and a delegated one
for the instances it ran for, which cannot be staged. Its own C<when>,
C<delay>, and C<after-reboot> are dropped. Each link after it is made
from its old job, with C<rerun_of> set to it. Without --with-links,
rerunning the first job makes a job of its own, without the chain. See
L<Monitoring::Sneck::DangerNoodle::Jobs/CHAINS>.

    dangernoodle job rerun 42 --failed
    dangernoodle job rerun 44 --failed --with-links

=head1 TASKS

task-show, task-history, and output are the same as C<task show>,
C<task history>, and C<task output>. See
L<Monitoring::Sneck::DangerNoodle::App::Command::task>, which also lists
tasks across jobs.

=cut

sub abstract { return 'manage jobs' }

sub usage_desc {
	return
		'%c job <list|show|chain|create|rerun|release|sign|results|cancel|history|task-show|task-history|output> [id] %o';
}

sub opt_spec {
	my ($class) = @_;

	return (
		[ 'state=s',              'state, for list' ],
		[ 'limit=i',              'max jobs to list, default 50, or features for correlate, default 20' ],
		[ 'offset=i',             'jobs to skip, for list' ],
		[ 'cron=s',               'cron that made it, for list' ],
		[ 'by=s@',                'created by patterns, for list' ],
		[ 'since=s',              'created at or after this time or age, for list' ],
		[ 'until=s',              'created at or before this time or age, for list' ],
		[ 'rerun-of=i',           'reruns of this job, for list' ],
		[ 'chain=i',              'every job of the chain this job is in, for list' ],
		[ 'awaiting-signatures!', 'jobs waiting for signatures, or with --no-awaiting-signatures, not, for list' ],
		[ 'agent-version|A=s@',   'agent version patterns, for list' ],
		[ 'virtualization|V=s@',  'virtualization type or name patterns, for list' ],
		[ 'offline',              'jobs on offline instances, for list' ],
		[ 'online',               'jobs on online instances, for list' ],
		[ 'not-seen=s',           'jobs on instances not seen in this long, for list' ],
		[ 'paused',               'only paused instances, for list' ],
		[ 'not-paused',           'only instances that are not paused, for list' ],
		[
			'needs-reboot!',
			'only instances that need a reboot, or with --no-needs-reboot, that do not, for list and create'
		],
		[ 'cmdb!',    'jobs on instances with a CMDB system, or with --no-cmdb, without one, for list' ],
		[ 'type|t=s', 'job type, for list and create' ],
		$class->target_opt_spec,
		[ 'primary-only|P!',    'group patterns only match the primary group' ],
		[ 'stream!',            'stream the output while tasks run' ],
		$class->staging_opt_spec(', for create and rerun'),
		[ 'include-paused',     'give paused instances tasks too, for create and rerun' ],
		[ 'drifted',            'only instances whose drift for the job\'s vars is not ok, for create' ],
		[ 'lines=i',            'output lines to show per group, for results, default 5' ],
		[ 'tail',               'show the last lines rather than the first, for results' ],
		[ 'all|a',              'list every instance, for results' ],
		[ 'skip-offline!',      'leave out offline instances, for create and rerun' ],
		[ 'template|T=s',       'template to start from, for create, or made from, for list' ],
		[ 'dry-run',            'show what create or rerun would do without doing it' ],
		[ 'sign',               'sign the new job, for create and rerun' ],
		[ 'key=s',      'fingerprint or comment of the key in ssh-agent to sign with, for sign, create, and rerun' ],
		[ 'key-path=s', 'key file to sign with instead of ssh-agent, for sign, create, and rerun' ],
		[ 'yes|y',      'sign without showing what is signed and asking first, for sign, create, and rerun' ],
		[ 'failed',     'only jobs or instances whose tasks did not succeed, for list and rerun' ],
		[ 'with-links', 'rerun the chain links after it too, as a new chain, for rerun' ],
		[ 'name|n=s',   'job name, or a name pattern for list' ],
		[ 'description|d=s',  'job description' ],
		[ 'note=s',           'note' ],
		[ 'ticket=s',         'ticket ID, for create and list' ],
		[ 'start=s',          'earliest time it may run' ],
		[ 'expire=s',         'time it expires' ],
		[ 'pickup-timeout=i', 'seconds a task may wait for pickup' ],
		[ 'run-timeout=i',    'seconds a task may run' ],
		$class->job_opt_spec,
		[ 'which=s',  'stdout, stderr, or combined, for output and results, default combined' ],
		[ 'follow|F', 'keep printing output as it arrives until the task is done, for output' ],
	);
} ## end sub opt_spec

sub actions {
	return {
		list           => 'action_list',
		show           => 'action_show',
		create         => 'action_create',
		rerun          => 'action_rerun',
		release        => 'action_release',
		correlate      => 'action_correlate',
		sign           => 'action_sign',
		results        => 'action_results',
		cancel         => 'action_cancel',
		history        => 'action_history',
		'task-show'    => 'action_task_show',
		'task-history' => 'action_task_history',
		output         => 'action_output',
		chain          => 'action_chain',
	};
} ## end sub actions

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	my ($self) = @_;

	my %option_actions = (
		failed       => [ 'list', 'rerun' ],
		'with-links' => ['rerun'],
		lines        => ['results'],
		tail         => ['results'],
		all          => ['results'],
		which        => [ 'results', 'output' ],
		follow       => ['output'],
		key          => [ 'sign', 'create', 'rerun' ],
		'key-path'   => [ 'sign', 'create', 'rerun' ],
		yes          => [ 'sign', 'create', 'rerun' ],
	);
	foreach my $option ( $self->job_options, qw(start expire drifted) ) {
		$option_actions{$option} = ['create'];
	}
	foreach my $option ( $self->filter_options,
		qw(state limit offset cron by since until rerun-of chain awaiting-signatures) )
	{
		$option_actions{$option} = ['list'];
	}
	$option_actions{limit} = [ 'list', 'correlate' ];
	foreach my $option (qw(type slug group instance os os-release kernel var iwhere name template ticket needs-reboot))
	{
		$option_actions{$option} = [ 'list', 'create' ];
	}
	foreach my $option ( qw(dry-run include-paused skip-offline sign), $self->staging_options ) {
		$option_actions{$option} = [ 'create', 'rerun' ];
	}

	return \%option_actions;
} ## end sub option_actions

# See option_values in Monitoring::Sneck::DangerNoodle::App::Command. The
# states are those of the job_state enum.
sub option_values {
	my ($self) = @_;

	return {
		%{ $self->job_option_values },
		state => [ 'pending', 'in_progress', 'done', 'no_targets' ],
		which => [ 'stdout',  'stderr', 'combined' ],
	};
}

# See option_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_names {
	my ($self) = @_;

	return {
		%{ $self->SUPER::option_names },
		canary     => 'full-name',
		cron       => 'cron',
		template   => 'template',
		link       => 'template',
		'rerun-of' => 'job',
		chain      => 'job',
	};
} ## end sub option_names

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return {
		show           => 'job',
		chain          => 'job',
		rerun          => 'job',
		release        => 'job',
		correlate      => 'job',
		sign           => 'job',
		results        => 'job',
		cancel         => 'job',
		history        => 'job',
		'task-show'    => 'task',
		'task-history' => 'task',
		output         => 'task',
	};
} ## end sub arg_names

sub action_list {
	my ( $self, $opt ) = @_;

	my %args = %{ $self->instance_filter($opt) };
	foreach my $pair (
		[ state    => 'state' ],
		[ type     => 'job_type' ],
		[ limit    => 'limit' ],
		[ offset   => 'offset' ],
		[ ticket   => 'ticket_id' ],
		[ cron     => 'cron' ],
		[ template => 'template' ],
		[ rerun_of => 'rerun_of' ],
		[ chain    => 'chain' ],
		)
	{
		my ( $option_name, $arg_name ) = @{$pair};
		$args{$arg_name} = $opt->{$option_name} if defined( $opt->{$option_name} );
	} ## end foreach my $pair ( [ state => 'state' ], [ type...])
	$args{names}      = [ $opt->{name} ]                  if defined( $opt->{name} );
	$args{created_by} = $self->split_list( $opt->{by} )   if defined( $opt->{by} );
	$args{since}      = $self->time_from_age( $opt->{since} ) if defined( $opt->{since} );
	$args{until}      = $self->time_from_age( $opt->{until} ) if defined( $opt->{until} );
	$args{failed}     = JSON::true()                      if $opt->{failed};
	if ( defined( $opt->{awaiting_signatures} ) ) {
		if ( $opt->{awaiting_signatures} ) {
			$args{awaiting_signatures} = JSON::true();
		} else {
			$args{awaiting_signatures} = JSON::false();
		}
	}

	my $result = $self->call( 'job.list', \%args );
	my @rows;
	foreach my $row ( @{ $result->{rows} } ) {
		my $stage_text = '';
		if ( $row->{stages} > 1 ) {
			$stage_text = ( $row->{stage} + 1 ) . '/' . $row->{stages};
			if ( $row->{halted} ) {
				$stage_text .= ' halted';
			}
		}
		my $signed_text = '';
		if ( $row->{signatures_required} || $row->{signers} ) {
			$signed_text = $row->{signers} . '/' . $row->{signatures_required};
			if ( $row->{awaiting_signatures} ) {
				$signed_text .= ' waiting';
			}
		}
		# Task counts as state=count, leaving out states with none.
		my @task_counts;
		foreach my $pair (
			[ 'pending',          'pending_tasks' ],
			[ 'picked_up',        'pickedup_tasks' ],
			[ 'ok',               'ok_tasks' ],
			[ 'failed',           'failed_tasks' ],
			[ 'errored',          'errored_tasks' ],
			[ 'canceled',         'canceled_tasks' ],
			[ 'pickup_timed_out', 'pickup_timedout_tasks' ],
			[ 'run_timed_out',    'run_timedout_tasks' ],
			[ 'lost',             'lost_tasks' ],
			)
		{
			my ( $state_label, $count_column ) = @{$pair};
			next if !$row->{$count_column};
			push( @task_counts, $state_label . '=' . $row->{$count_column} );
		} ## end foreach my $pair ( [ 'pending', 'pending_tasks'...])
		my %list_row = %{$row};
		$list_row{stage}  = $stage_text;
		$list_row{signed} = $signed_text;
		$list_row{tasks}  = join( ' ', @task_counts );
		push( @rows, \%list_row );
	} ## end foreach my $row ( @{ $result->{rows} } )

	$self->print_table(
		columns =>
			[ 'id', 'name', 'job_type', 'state', 'cancel', 'stage', 'signed', 'tasks', 'created_by', 'ctime' ],
		rows => \@rows,
		raw  => $result->{rows},
	);

	return;
} ## end sub action_list

sub action_show {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'job.show', { id => $self->need_arg( $id, 'job ID' ) } );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	my $job      = $result->{row};
	my %show_row = %{$job};
	$show_row{stage} = $self->stage_label( $job, $job->{stage} );
	$self->print_row(
		row   => \%show_row,
		order => [
			'id',                  'name',
			'description',         'note',
			'ticket_id',           'job_type',
			'state',               'cancel',
			'slug_targets',        'group_targets',
			'instance_targets',    'os_targets',
			'os_release_targets',  'kernel_targets',
			'inventory_targets',   'group_targets_primary_only',
			'needs_reboot',        'start',
			'expire',              'pickup_timeout',
			'run_timeout',         'created_by',
			'cron_id',             'template_id',
			'rerun_of',            'canary',
			'canary_count',        'batch',
			'spread_by',           'max_failures',
			'sneckary',            'sneckary_timeout',
			'verify_gate',         'soak',                'soak_fail',           'drifted',
			'include_paused',      'stage',
			'stages',              'halted',
			'signatures_required', 'signers',
			'chain_head_id',       'chain_position',      'chain_link',
			'awaiting_signatures', 'signed_until',
			'ctime',               'mtime',
			'job_details',
		],
	);
	if ( defined( $job->{signing}[0] ) ) {
		print "\n";
		$self->print_table(
			columns => [ 'signed_by', 'fingerprint', 'principals', 'time' ],
			rows    => $job->{signing},
		);
	}
	if ( defined( $result->{chain} ) ) {
		print "\nchain\n";
		$self->_print_chain( $result->{chain} );
	}
	my @tasks;
	foreach my $task ( @{ $result->{tasks} } ) {
		my %task_row = %{$task};
		$task_row{stage} = $self->stage_label( $job, $task->{stage} );
		push( @tasks, \%task_row );
	}
	print "\n";
	$self->print_table(
		columns => [
			'id',             'full_name',   'for_full_name', 'stage',      'state',    'exit',
			'sneckary',       'rolled_back', 'verify',        'soak',          'pickup_time',   'start_time', 'end_time', 'notify_time',
			'parent_task_id', 'chain_reason'
		],
		rows => \@tasks,
	);

	return;
} ## end sub action_show

sub action_chain {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'job.show', { id => $self->need_arg( $id, 'job ID' ) } );
	if ( $self->json_mode ) {
		$self->print_json( { chain => $result->{chain} // [] } );
		return;
	}
	if ( !defined( $result->{chain} ) ) {
		die( 'job ' . $id . " is not in a chain\n" );
	}
	$self->_print_chain( $result->{chain} );

	return;
} ## end sub action_chain

# _print_chain
#
# Prints the jobs of a chain, one row each, with how each link follows
# the one before and how its tasks stand.
#
# Args...
#   - chain :: Array ref of job rows, as job.show returns in chain.
#
# Returns nothing.
#
# Example...
#   $self->_print_chain( $result->{chain} );
sub _print_chain {
	my ( $self, $chain ) = @_;

	my @rows;
	foreach my $job ( @{$chain} ) {
		my %row  = %{$job};
		my $link = $job->{chain_link};
		if ( !ref($link) && defined($link) ) {
			$link = JSON->new->decode($link);
		}
		$row{follows} = 'first';
		# The first job of a chain rerun from a delegated link is delegated.
		if ( !$job->{chain_position} ) {
			$row{follows} = 'first, delegated' if ref($link) eq 'HASH' && $link->{delegate};
		} elsif ( ref($link) eq 'HASH' ) {
			$row{follows} = $self->link_specs( [ { %{$link}, template => '' } ] );
			$row{follows} =~ s/\A,//;
			$row{follows} = $link->{barrier} ? 'barrier' : 'per instance' if $row{follows} eq '';
		}
		$row{held} = $job->{chain_held} ? 'yes' : '';
		push( @rows, \%row );
	} ## end foreach my $job ( @{$chain} )
	$self->print_table(
		columns => [
			'chain_position', 'id',           'name',  'job_type',
			'follows',        'held',         'state', 'pending_tasks',
			'ok_tasks',       'failed_tasks', 'canceled_tasks'
		],
		rows => \@rows,
	);

	return;
} ## end sub _print_chain

sub action_create {
	my ( $self, $opt ) = @_;

	my $args = $self->job_args($opt);
	if ( defined( $opt->{template} ) ) {
		$args->{template} = $opt->{template};
	} else {
		$self->need_arg( $opt->{type}, 'job type, -t, or template, -T' );
	}
	foreach my $key (qw(name start expire)) {
		$args->{$key} = $opt->{$key} if defined( $opt->{$key} );
	}
	$args->{include_paused} = JSON::true() if $opt->{include_paused};
	$args->{dry_run}        = JSON::true() if $opt->{dry_run};
	$args->{drifted}        = JSON::true() if $opt->{drifted};

	my $result = $self->call( 'job.create', $args );
	$self->_print_created($result);
	$self->_sign_created( $opt, $result );

	return;
} ## end sub action_create

sub action_rerun {
	my ( $self, $opt, $id ) = @_;

	my %args = ( id => $self->need_arg( $id, 'job ID' ), %{ $self->staging_args($opt) } );
	$args{failed}         = JSON::true() if $opt->{failed};
	$args{dry_run}        = JSON::true() if $opt->{dry_run};
	$args{with_links}     = JSON::true() if $opt->{with_links};
	$args{include_paused} = JSON::true() if $opt->{include_paused};
	$args{skip_offline}   = $opt->{skip_offline} ? JSON::true() : JSON::false() if defined( $opt->{skip_offline} );

	my $result = $self->call( 'job.rerun', \%args );
	$self->_print_created($result);
	$self->_sign_created( $opt, $result );

	return;
} ## end sub action_rerun

sub action_release {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'job.release', { id => $self->need_arg( $id, 'job ID' ) } );
	$self->print_json_or( $result,
		'job ' . $id . ': released stage ' . ( $result->{released} + 1 ) . ' of ' . $result->{row}{stages} . "\n" );

	return;
} ## end sub action_release

sub action_correlate {
	my ( $self, $opt, $id ) = @_;

	my %args = ( id => $self->need_arg( $id, 'job ID' ) );
	$args{limit} = $opt->{limit} if defined( $opt->{limit} );
	my $result = $self->call( 'job.correlate', \%args );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}
	if ( !$self->csv_mode ) {
		print 'job '
			. $result->{id} . ': '
			. $result->{failed}
			. ' failed, '
			. $result->{succeeded}
			. ' succeeded, '
			. $result->{remaining}
			. ' not run, inventory as of '
			. ( $result->{as_of} // 'now, the history does not go back to the job' ) . "\n";
		if ( !$result->{failed} || !$result->{succeeded} ) {
			print "nothing to compare, it needs a failed and a succeeded task\n";
			return;
		}
	} ## end if ( !$self->csv_mode )
	$self->print_table(
		columns => [qw(feature present score failed succeeded remaining)],
		rows    => $result->{rows},
	);

	return;
} ## end sub action_correlate

sub action_sign {
	my ( $self, $opt, $id ) = @_;

	my $job = $self->call( 'job.show', { id => $self->need_arg( $id, 'job ID' ) } )->{row};
	$self->_sign_job( $opt, $job );

	return;
}

# _sign_created
#
# Signs the job job.create or job.rerun made, if --sign was given. Dry
# runs and jobs with no targets are left alone.
#
# Args...
#   - opt :: The options.
#   - result :: Hash ref returned by job.create or job.rerun.
#
# Returns nothing. Dies if signing fails, after the job was created, so
# the exit code shows it.
#
# Example...
#   $self->_sign_created( $opt, $self->call( 'job.create', $args ) );
sub _sign_created {
	my ( $self, $opt, $result ) = @_;

	if ( !$opt->{sign} || $result->{dry_run} ) {
		return;
	}
	return if !defined( $result->{tasks}[0] );

	my $signed = eval { $self->_sign_job( $opt, $result->{row} ); 1 };
	if ( !$signed ) {
		die( 'job ' . $result->{row}{id} . ' was created, but signing it failed: ' . $EVAL_ERROR );
	}

	return;
} ## end sub _sign_created

# _sign_job
#
# Signs a job's payload with the key signing_key picks, see
# Monitoring::Sneck::DangerNoodle::App::Command, sends the signature via job.sign, and prints how many
# signers it has.
#
# If the job uses CMDB configs, each instance's is fetched via job.cmdb
# and checked against the hashes the payload pinned. When stdin is a
# terminal and --yes was not given, what is being signed is shown on
# stderr first, see _print_review, and it asks before signing.
#
# Args...
#   - opt :: The options.
#   - job :: The job row hash ref, as from job.show or job.create, with
#     id, signed_payload, cmdb_files, and cmdb_env.
#
# Returns the job.sign result. Dies if it can not be signed, a CMDB config
# does not match what was pinned, the user says no, or the daemon refuses
# the signature.
#
# Example...
#   $self->_sign_job( $opt, $self->call( 'job.show', { id => 42 } )->{row} );
#   # job 42 signed, 1 of 2 signers
sub _sign_job {
	my ( $self, $opt, $job ) = @_;

	if ( !defined( $job->{signed_payload} ) ) {
		die(      'job '
				. $job->{id}
				. ' has no signing payload you may see, which needs job.sign covering every instance in it,'
				. " or it is from before signing\n" );
	}
	my $signing_key = $self->signing_key($opt);

	my $payload = JSON->new->decode( $job->{signed_payload} );
	# loaded only here, as it is big and most commands do not need it
	require Monitoring::Sneck::DangerNoodle::CMDB;
	my $cmdb;
	if ( Monitoring::Sneck::DangerNoodle::CMDB->uses_cmdb($job) ) {
		$cmdb = $self->call( 'job.cmdb', { id => $job->{id} } );
	}
	my $review = -t STDIN && !$opt->{yes};
	$self->_print_review( $job->{id}, $payload, $cmdb ) if $review;
	my @mismatches;
	if ( defined($cmdb) ) {
		@mismatches = _cmdb_mismatches( $payload, $cmdb->{rows} );
	}
	if ( defined( $mismatches[0] ) ) {
		die( "the CMDB configs are not what the job pinned when it was created, so it would not run as shown...\n"
				. join( '', map { '  ' . $_ . "\n" } @mismatches ) );
	}
	if ($review) {
		print STDERR 'sign job ' . $job->{id} . '? [y/N] ';
		my $answer = <STDIN> // '';
		if ( $answer !~ /\A\s*y(?:es)?\s*\z/i ) {
			die( 'job ' . $job->{id} . " not signed\n" );
		}
	}

	my $signature = Crypt::JSON::Sign->new(
		payload_json => $job->{signed_payload},
		namespace    => $Monitoring::Sneck::DangerNoodle::Signing::NAMESPACE
	)->sign($signing_key);
	my $result    = $self->call( 'job.sign', { id => $job->{id}, signature => $signature } );
	if ( $self->json_mode ) {
		$self->print_json($result);
	} else {
		my $message = 'job ' . $job->{id} . ' signed, ' . $result->{signers};
		if ( $result->{required} ) {
			$message .= ' of ' . $result->{required};
		}
		$message .= ' signer(s)';
		if ( $result->{released} ) {
			$message .= ', its tasks are released';
		}
		print $message . "\n";
	} ## end else [ if ( $self->json_mode ) ]

	return $result;
} ## end sub _sign_job

# _print_review
#
# Prints what signing a job vouches for to stderr: its type, window,
# targets, and details, the secrets it uses, and the CMDB config each
# instance gets, if any. For a keyring_update job, the keys it hands out
# are listed by fingerprint, with what changed since the last keyring an
# agent installed, see _print_keyring_review.
#
# Args...
#   - id :: The job ID.
#   - payload :: The decoded signing payload.
#   - cmdb :: The job.cmdb result, or undef if the job uses no CMDB
#     configs.
#
# Returns nothing.
#
# Example...
#   $self->_print_review( 42, $payload, $self->call( 'job.cmdb', { id => 42 } ) );
#   # job 42, shell, may run from 2026-10-24 20:00:00 UTC until 2026-10-25 20:00:00 UTC
#   # ...
sub _print_review {
	my ( $self, $id, $payload, $cmdb ) = @_;

	my $job_details = $payload->{job_details} // {};
	my @targets     = @{ $payload->{targets} // [] };
	# A keyring_update job's keys and when the keyring runs out are shown
	# by _print_keyring_review rather than as details.
	my @hide;
	my $keys;
	my $runs_out;
	if ( $payload->{job_type} eq 'keyring_update' ) {
		@hide     = ( 'keys', 'not_after' );
		$keys     = $job_details->{keys};
		$runs_out = $job_details->{not_after};
	}

	my $time_format = '%Y-%m-%d %H:%M:%S UTC';
	my $not_before  = strftime( $time_format, gmtime( $payload->{not_before} ) );
	my $not_after   = strftime( $time_format, gmtime( $payload->{not_after} ) );
	print STDERR 'job '
		. $id . ', '
		. $payload->{job_type}
		. ', may run from '
		. $not_before
		. ' until '
		. $not_after . "\n";
	print STDERR "\n" . scalar(@targets) . " target(s)...\n";
	foreach my $target (@targets) {
		print STDERR '  ' . $target . "\n";
	}
	my $after_details;
	if ( defined($keys) ) {
		$after_details = sub {
			$self->_print_keyring_review( $id, $keys, $runs_out );
			return;
		};
	}
	my $details = $self->_print_review_details(
		job_details   => $job_details,
		pinned        => 'as they were when the job was created',
		hide          => \@hide,
		after_details => $after_details,
	);

	return if !defined($cmdb);
	my %job_env = %{ $details->{env} // {} };
	print STDERR "\nCMDB configs each instance gets...\n";
	foreach my $row ( @{ $cmdb->{rows} } ) {
		my $system_text = ', no CMDB system';
		if ( defined( $row->{system} ) ) {
			$system_text = ', from ' . $row->{system};
		}
		print STDERR "\n== " . $row->{full_name} . $system_text . "\n";
		print STDERR '  error: ' . $row->{error} . "\n" if defined( $row->{error} );
		foreach my $file_name ( sort( keys( %{ $row->{files} } ) ) ) {
			my $bytes = decode_base64( $row->{files}{$file_name} );
			if ( $file_name eq 'config.json' && $payload->{job_type} eq 'files_deploy' ) {
				print STDERR _deploy_review( eval { JSON->new->decode($bytes) } // $bytes );
				next;
			}
			# A ensure job's configs, each var's shown as if it were a file of its own.
			my $configs;
			if ( $file_name eq 'configs.json' && $payload->{job_type} eq 'ensure' ) {
				$configs = eval { JSON->new->decode($bytes) };
			}
			if ( ref($configs) eq 'HASH' ) {
				foreach my $var ( sort( keys( %{$configs} ) ) ) {
					if ( $var eq 'files' ) {
						print STDERR _deploy_review( $configs->{files} );
						next;
					}
					print STDERR '-- configs.json, ' . $var . "\n"
						. JSON->new->canonical(1)->pretty->encode( $configs->{$var} );
				}
				next;
			} ## end if ( ref($configs) eq 'HASH' )
			# The file is bytes, shown as UTF-8 text, anything else replaced.
			my $content = decode( 'UTF-8', $bytes );
			if ( $content ne '' && $content !~ /\n\z/ ) {
				$content .= "\n";
			}
			print STDERR '-- ' . $file_name . "\n" . $content;
		} ## end foreach my $file_name ( sort( keys( %{ $row->{files...}})))
		my @env = grep { !exists( $job_env{$_} ) } sort( keys( %{ $row->{env} } ) );
		if ( defined( $env[0] ) ) {
			print STDERR "-- env\n";
			foreach my $env_name (@env) {
				my $env_value = $row->{env}{$env_name} // '';
				print STDERR $env_name . '=' . $env_value . "\n";
			}
		}
	} ## end foreach my $row ( @{ $cmdb->{rows} } )
	print STDERR "\n";

	return;
} ## end sub _print_review

# _deploy_review
#
# Turns the config of a files_deploy job, or the files var of a ensure
# job, into text for the signing review, each file with what is set for
# it and its contents, rather than base64 inside JSON. Binary contents
# are shown as their size and sha256 instead.
#
# Args...
#   - deploy :: The config, decoded, as ManagedFiles build_deploy on the
#     server makes it, with force if given. If it could not be decoded,
#     the bytes as they are.
#
# Returns the text, first a "-- path/" line per dir and a line of what is
# set for it, such as "   dir, mode 0755, purging files not declared",
# then a "-- path" line per file, a line of what is set for it, such as
# "   present, from templates/motd.tt, mode 0644", and the contents, each
# ending in a newline. If it is not a hash with files, it is shown as it
# is.
#
# Example...
#   print STDERR _deploy_review( JSON->new->decode( decode_base64( $row->{files}{'config.json'} ) ) );
#   # -- /etc/motd
#   #    present, from files/motd, mode 0644
#   # welcome
sub _deploy_review {
	my ($deploy) = @_;

	if ( ref($deploy) ne 'HASH' || ref( $deploy->{files} ) ne 'ARRAY' ) {
		my $shown = ref($deploy) ? JSON->new->canonical(1)->encode($deploy) : decode( 'UTF-8', $deploy // '' );
		return '-- the files to deploy, not valid' . "\n" . $shown . "\n";
	}

	my $text = '';
	foreach my $dir ( @{ $deploy->{dirs} // [] } ) {
		my @set = ('dir');
		foreach my $key (qw(owner group mode)) {
			push( @set, $key . ' ' . $dir->{$key} ) if defined( $dir->{$key} );
		}
		if ( $dir->{purge} ) {
			push( @set, 'purging files not declared' );
		}
		if ( defined( $dir->{confirm} ) ) {
			push( @set, 'confirm within ' . $dir->{confirm} . 's' );
		}
		if ( ref( $dir->{notify} ) eq 'HASH' ) {
			foreach my $service ( sort( keys( %{ $dir->{notify} } ) ) ) {
				push( @set, 'then ' . $dir->{notify}{$service} . ' ' . $service );
			}
		}
		$text .= '-- ' . ( $dir->{path} // '' ) . "/\n" . '   ' . join( ', ', @set ) . "\n";
	} ## end foreach my $dir ( @{ $deploy->{dirs} // [] } )
	foreach my $file ( @{ $deploy->{files} } ) {
		my @set = ( $file->{state} // 'present' );
		push( @set, 'from ' . $file->{from} ) if defined( $file->{from} );
		foreach my $key (qw(owner group mode check)) {
			push( @set, $key . ' ' . $file->{$key} ) if defined( $file->{$key} );
		}
		if ( defined( $file->{confirm} ) ) {
			push( @set, 'confirm within ' . $file->{confirm} . 's' );
		}
		if ( ref( $file->{notify} ) eq 'HASH' ) {
			foreach my $service ( sort( keys( %{ $file->{notify} } ) ) ) {
				push( @set, 'then ' . $file->{notify}{$service} . ' ' . $service );
			}
		}
		$text .= '-- ' . ( $file->{path} // '' ) . "\n" . '   ' . join( ', ', @set ) . "\n";
		next if !defined( $file->{content} );
		my $content = decode_base64( $file->{content} );
		my $decoded = eval { decode( 'UTF-8', $content, Encode::FB_CROAK | Encode::LEAVE_SRC ) };
		if ( !defined($decoded) || $decoded =~ /\0/ ) {
			$text .= '   binary, ' . length($content) . ' bytes, sha256 ' . ( $file->{sha256} // 'unknown' ) . "\n";
			next;
		}
		if ( $decoded ne '' && $decoded !~ /\n\z/ ) {
			$decoded .= "\n";
		}
		$text .= $decoded;
	} ## end foreach my $file ( @{ $deploy->{files} } )
	if ( $text eq '' ) {
		$text = "-- the files to deploy, none\n";
	}
	$text = "-- with force\n" . $text if $deploy->{force};

	return $text;
} ## end sub _deploy_review

# _print_keyring_review
#
# Prints the keys a keyring_update job hands out to stderr, by user and
# fingerprint, marking those added or with a changed valid_before since
# the last keyring a agent installed, then those it removes, via
# job.keyring_diff.
#
# Args...
#   - id :: The job ID.
#   - keys :: The keys array ref from its signing payload.
#   - not_after :: When the keyring runs out, seconds since the epoch, or
#     undef for never.
#
# Returns nothing.
#
# Example...
#   $self->_print_keyring_review( 812, $keys, undef );
#   # 3 key(s), compared to keyring job 790, + added, ~ valid_before changed, - removed...
#   #   + jdoe SHA256:Di2owURZ... until 2027-01-01T00:00:00Z
sub _print_keyring_review {
	my ( $self, $id, $keys, $not_after ) = @_;

	my $signer = Crypt::JSON::Sign->new;
	my $diff = $self->call( 'job.keyring_diff', { id => $id } );
	my $line = sub {
		my ( $mark, $key ) = @_;
		# Shown by fingerprint, or as the public key if it can not be parsed.
		my $key_info = eval { $signer->key_info( $key->{public_key} ) };
		my $fingerprint;
		if ( defined($key_info) ) {
			$fingerprint = $key_info->{fingerprint};
		}
		if ( !defined($fingerprint) ) {
			$fingerprint = $key->{public_key};
		}
		my $key_line = '  ' . $mark . ' ' . $key->{user} . ' ' . $fingerprint;
		if ( defined( $key->{valid_before} ) ) {
			$key_line .= ' until ' . $key->{valid_before};
		}
		return $key_line . "\n";
	}; ## end $line = sub
	my %marks;
	foreach my $added_key ( @{ $diff->{added} } ) {
		$marks{ $added_key->{user} . ' ' . $added_key->{public_key} } = '+';
	}
	foreach my $changed_key ( @{ $diff->{changed} } ) {
		$marks{ $changed_key->{user} . ' ' . $changed_key->{public_key} } = '~';
	}

	my $compared_to = 'the first keyring';
	if ( defined( $diff->{previous} ) ) {
		$compared_to = 'compared to keyring job ' . $diff->{previous};
	}
	print STDERR "\n"
		. scalar( @{$keys} )
		. ' key(s), '
		. $compared_to
		. ", + added, ~ valid_before changed, - removed...\n";
	foreach my $key ( @{$keys} ) {
		my $mark = $marks{ $key->{user} . ' ' . $key->{public_key} } // ' ';
		print STDERR $line->( $mark, $key );
	}
	foreach my $removed_key ( @{ $diff->{removed} } ) {
		print STDERR $line->( '-', $removed_key );
	}
	my $runs_out = 'never runs out';
	if ( defined($not_after) ) {
		$runs_out = 'runs out ' . strftime( '%Y-%m-%d %H:%M:%S UTC', gmtime($not_after) );
	}
	print STDERR 'the keyring ' . $runs_out . "\n";

	return;
} ## end sub _print_keyring_review

# _cmdb_mismatches
#
# Checks the CMDB configs job.cmdb says each instance gets against the
# hashes the signing payload pinned when the job was created, so what
# is shown before signing is what runs. Secrets are pinned too, but can
# not be checked here, so names coming from them are skipped, as are a
# user_config job's user_passwords.json and a bmc_config job's
# bmc_passwords.json.
#
# Args...
#   - payload :: The decoded signing payload.
#   - rows :: The rows from job.cmdb.
#
# Returns a list of problems, empty if everything matches.
#
# Example...
#   my @mismatches = _cmdb_mismatches( $payload, $cmdb->{rows} );
#   # ( 'www:db:db-01 files cmdb.json changed since the job was created' )
sub _cmdb_mismatches {
	my ( $payload, $rows ) = @_;

	my $details = $payload->{job_details} // {};
	# Names the job sets itself, and names coming from secrets, by kind.
	my %own;
	my %secrets;
	foreach my $pair ( [ 'env', 'secret_env' ], [ 'files', 'secret_files' ] ) {
		my ( $kind, $secret_kind ) = @{$pair};
		my %own_items    = %{ $details->{$kind}        // {} };
		my %secret_items = %{ $details->{$secret_kind} // {} };
		$own{$kind}     = \%own_items;
		$secrets{$kind} = \%secret_items;
	}
	# A user_config, bmc_config, or ensure job's passwords come from secrets too.
	if ( ( $payload->{job_type} // '' ) =~ /\A(?:user_config|bmc_config|ensure)\z/ ) {
		$secrets{files}{'user_passwords.json'} = 1;
		$secrets{files}{'bmc_passwords.json'}  = 1;
	}
	# A multi job's are per step, named STEP/NAME.
	if ( ( $payload->{job_type} // '' ) eq 'multi' ) {
		foreach my $step ( @{ $details->{steps} // [] } ) {
			my $prefix       = ( $step->{name} // '' ) . '/';
			my $step_details = $step->{details} // {};
			foreach my $pair ( [ 'env', 'secret_env' ], [ 'files', 'secret_files' ] ) {
				my ( $kind, $secret_kind ) = @{$pair};
				my $step_own     = $step_details->{$kind}        // {};
				my $step_secrets = $step_details->{$secret_kind} // {};
				foreach my $item ( keys( %{$step_own} ) ) {
					$own{$kind}{ $prefix . $item } = 1;
				}
				foreach my $item ( keys( %{$step_secrets} ) ) {
					$secrets{$kind}{ $prefix . $item } = 1;
				}
			} ## end foreach my $pair ( [ 'env', 'secret_env' ], [ 'files'...])
			if ( ( $step->{job_type} // '' ) eq 'user_config' ) {
				$secrets{files}{ $prefix . 'user_passwords.json' } = 1;
			}
			if ( ( $step->{job_type} // '' ) eq 'bmc_config' ) {
				$secrets{files}{ $prefix . 'bmc_passwords.json' } = 1;
			}
		} ## end foreach my $step ( @{ $details->{steps} // [] })
	} ## end if ( ( $payload->{job_type} // '' ) eq 'multi')

	my @mismatches;
	foreach my $row ( @{$rows} ) {
		my $name = $row->{full_name};
		if ( defined( $row->{error} ) ) {
			push( @mismatches, $name . ' ' . $row->{error} );
			next;
		}
		my $pinned = $payload->{server_data}{$name} // {};
		foreach my $kind ( 'env', 'files' ) {
			my %expected = %{ $pinned->{$kind} // {} };
			# What the CMDB config gives, less what the job sets itself.
			my %shown;
			my $row_items = $row->{$kind} // {};
			foreach my $item ( keys( %{$row_items} ) ) {
				next if exists( $own{$kind}{$item} );
				$shown{$item} = $row_items->{$item};
			}
			foreach my $item ( sort( keys(%shown) ) ) {
				my $hash = Monitoring::Sneck::DangerNoodle::Signing::value_hash( $payload->{salt}, $kind, $item,
					$shown{$item} );
				if ( !exists( $expected{$item} ) ) {
					push( @mismatches, $name . ' ' . $kind . ' ' . $item . ' was not pinned' );
				} elsif ( $expected{$item} ne $hash ) {
					push( @mismatches, $name . ' ' . $kind . ' ' . $item . ' changed since the job was created' );
				}
			}
			foreach my $item ( sort( keys(%expected) ) ) {
				next if exists( $shown{$item} );
				next if exists( $secrets{$kind}{$item} );
				push( @mismatches, $name . ' ' . $kind . ' ' . $item . ' was pinned but is not in its CMDB config' );
			}
		} ## end foreach my $kind ( 'env', 'files' )
	} ## end foreach my $row ( @{$rows} )

	return @mismatches;
} ## end sub _cmdb_mismatches

sub action_results {
	my ( $self, $opt, $id ) = @_;

	my %args = ( id => $self->need_arg( $id, 'job ID' ) );
	$args{which} = $opt->{which} if defined( $opt->{which} );
	$args{lines} = $opt->{lines} if defined( $opt->{lines} );
	$args{tail}  = 1             if $opt->{tail};

	my $result = $self->call( 'job.results', \%args );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}
	if ( $self->csv_mode ) {
		$self->print_table(
			columns => [
				'count', 'state',  'exit',      'sneckary', 'rolled_back', 'verify',
				'size',  'digest', 'instances', 'task_ids', 'output'
			],
			rows => $result->{groups},
		);
		return;
	} ## end if ( $self->csv_mode )

	my @groups = @{ $result->{groups} };
	my $tasks  = 0;
	$tasks += $_->{count} foreach (@groups);
	print 'job ' . $id . ': ' . $tasks . ' task(s) in ' . scalar(@groups) . ' group(s), by ' . $result->{which};
	print ', last lines' if $result->{tail};
	print "\n";
	foreach my $group (@groups) {
		my @about = ( $group->{state} );
		push( @about, 'exit ' . $group->{exit} )         if defined( $group->{exit} );
		push( @about, 'sneckary ' . $group->{sneckary} ) if defined( $group->{sneckary} );
		push( @about, $group->{verify} )                 if defined( $group->{verify} );
		if ( defined( $group->{rolled_back} ) ) {
			if ( $group->{rolled_back} ) {
				push( @about, 'rolled back' );
			} else {
				push( @about, 'confirmed' );
			}
		}
		push( @about, $group->{size} . ' bytes' ) if defined( $group->{digest} );
		print "\n" . $group->{count} . ' instance(s): ' . join( ', ', @about ) . "\n";

		# Up to five names are shown, each with its task ID, or all of them
		# with --all.
		my @names      = @{ $group->{instances} };
		my @task_ids   = @{ $group->{task_ids} };
		my $name_count = scalar(@names);
		my $show_count = 5;
		if ( $opt->{all} || $name_count < $show_count ) {
			$show_count = $name_count;
		}
		my @shown_names;
		foreach my $index ( 0 .. $show_count - 1 ) {
			push( @shown_names, $names[$index] . '[' . $task_ids[$index] . ']' );
		}
		print '  ' . join( ', ', @shown_names );
		if ( $name_count > $show_count ) {
			print ', and ' . ( $name_count - $show_count ) . ' more';
		}
		print "\n";
		foreach my $sneckary_detail ( @{ $group->{sneckary_details} // [] } ) {
			print '  sneckary: ' . $sneckary_detail . "\n";
		}

		my $output = $group->{output} // '';
		$output =~ s/\n\z//;
		foreach my $output_line ( split( /\n/, $output, -1 ) ) {
			print '  | ' . $output_line . "\n";
		}
	} ## end foreach my $group (@groups)

	return;
} ## end sub action_results

# _print_created
#
# Prints the result of job.create or job.rerun, or of a dry run of either.
#
# Args...
#   - result :: Hash ref returned by job.create or job.rerun. Either row and
#     tasks, or with dry_run set, what _print_dry_run takes.
#
# Returns nothing. Dies after printing if a dry run found instances the
# ACL would refuse, so the exit code shows it.
#
# Example...
#   $self->_print_created( $self->call( 'job.rerun', { id => 42, failed => JSON::true() } ) );
sub _print_created {
	my ( $self, $result ) = @_;

	if ( $self->json_mode ) {
		$self->print_json($result);
	} elsif ( $result->{dry_run} ) {
		$self->_print_dry_run($result);
		if ( defined( $result->{for} ) ) {
			print "\nrunning once for each of...\n" . join( "\n", @{ $result->{for} } ) . "\n";
		}
		_print_template_signature( $result, 1 );
		if ( defined( $result->{chain} ) ) {
			my @rows;
			foreach my $link ( @{ $result->{chain} } ) {
				push( @rows, { %{$link}, instances => scalar( @{ $link->{targets} } ) } );
			}
			print "\nthen its chain, each link on what the one before ran on...\n";
			$self->print_table(
				columns => [
					'position',     'name',           'job_type',       'when',
					'after_reboot', 'reboot_timeout', 'delay',          'instances',
					'barrier',      'require',        'only_succeeded', 'delegate',
					'signatures_required'
				],
				rows => \@rows,
			);
			_print_link_signatures( $result->{chain}, 'position', 1 );
		} ## end if ( defined( $result->{chain} ) )
	} ## end elsif ( $result->{dry_run} )
	if ( $result->{dry_run} ) {
		my $refused = scalar( @{ $result->{refused} // [] } );
		foreach my $link ( @{ $result->{chain} // [] } ) {
			$refused += scalar( @{ $link->{refused} // [] } );
		}
		if ($refused) {
			die( 'the ACL would refuse ' . $refused . " instance(s)\n" );
		}
		return;
	} ## end if ( $result->{dry_run} )
	return if $self->json_mode;

	print 'created job ' . $result->{row}{id} . ' with ' . scalar( @{ $result->{tasks} } ) . " task(s)\n";
	$self->_print_hosting( $result, 'will' );
	$self->_print_dependents( $result, 'will' );
	$self->_print_outside_file_paths( $result, 'will' );
	_print_template_signature( $result, 0 );
	if ( $result->{row}{awaiting_signatures} ) {
		print 'its tasks are held until ' . $result->{row}{signatures_required} . " signer(s) sign it, see job sign\n";
	}
	if ( defined( $result->{tasks}[0] ) ) {
		$self->print_table( columns => [ 'id', 'full_name', 'state' ], rows => $result->{tasks} );
	}
	if ( defined( $result->{chain}[0] ) ) {
		print "\nfollowed by its chain, its tasks held until those before them end...\n";
		$self->print_table(
			columns => [ 'chain_position', 'id', 'name', 'job_type', 'pending_tasks', 'awaiting_signatures' ],
			rows    => $result->{chain},
		);
		_print_link_signatures( $result->{chain}, 'chain_position', 0 );
	}

	return;
} ## end sub _print_created

# _print_link_signatures
#
# Prints why chain links are not covered by their templates' signatures,
# for those whose job type needs signing, so are held for signatures.
#
# Args...
#   - chain :: Array ref of link hash refs, each with template_signature,
#     undef or a hash ref of used and why.
#   - position_key :: The key holding each link's position, position for
#     a dry run or chain_position.
#   - dry_run :: True to say it would be held.
#
# Returns nothing.
#
# Example...
#   _print_link_signatures( $result->{chain}, 'chain_position', 0 );
#   # link 2 is held for signatures, template verify is not signed
sub _print_link_signatures {
	my ( $chain, $position_key, $dry_run ) = @_;

	my $held = 'is held';
	if ($dry_run) {
		$held = 'would be held';
	}
	foreach my $link ( @{ $chain // [] } ) {
		my $signature = $link->{template_signature};
		next if ref($signature) ne 'HASH' || $signature->{used};
		print 'link ' . $link->{$position_key} . ' ' . $held . ' for signatures, ' . $signature->{why} . "\n";
	}

	return;
} ## end sub _print_link_signatures

# _print_template_signature
#
# Says if a job from a template is covered by the template's signature,
# for job create and rerun.
#
# Args...
#   - result :: The job.create or job.rerun result, with
#     template_signature if the template's job type needs signatures.
#   - dry_run :: If true, says would be.
#
# Returns nothing.
#
# Example...
#   _print_template_signature( { template_signature => { used => 1 } }, 0 );
#   # signed by its template, so not held
sub _print_template_signature {
	my ( $result, $dry_run ) = @_;

	my $signature = $result->{template_signature};
	return if ref($signature) ne 'HASH';
	if ( $signature->{used} ) {
		if ($dry_run) {
			print "it would be signed by its template, so not held\n";
		} else {
			print "signed by its template, so not held\n";
		}
		return;
	}
	print 'not signed by its template: ' . ( $signature->{why} // 'unknown' ) . "\n";

	return;
} ## end sub _print_template_signature

# _print_dry_run
#
# Prints the result of a job.create dry run: the job values, then the
# instances it would run on, any of those that are offline, and any the
# ACL would refuse. With skip_offline, the offline ones are listed as
# skipped.
#
# Args...
#   - result :: Hash ref from job.create with dry_run set, with values, a
#     hash ref of job values, and targets, offline, and refused, array
#     refs of full names.
#
# Returns nothing.
#
# Example...
#   $self->_print_dry_run(
#       {
#           dry_run => 1,
#           values  => { job_type => 'shell', job_details => { run => 'uptime' }, os_targets => ['freebsd'] },
#           targets => ['www:web:web-01'],
#           offline => [],
#           refused => [],
#       }
#   );
# _print_hosting
#
# Warns about targets that other instances run on, for job types that
# take the host down, so their guests go too.
#
# Args...
#   - result :: The job.create result, dry run or not, with hosting, a
#     array of hashes of full_name and guests.
#   - verb :: "would" for a dry run or "will" for a created job.
#
# Returns nothing. Prints nothing if hosting is empty.
#
# Example...
#   $self->_print_hosting( $result, 'will' );
#   # these host other instances, which will go down with them...
#   # full_name         guests
#   # www:kvm:kvm-01    www:db:db-01, www:web:web-02
sub _print_hosting {
	my ( $self, $result, $verb ) = @_;

	return if !defined( $result->{hosting}[0] );
	print "\nthese host other instances, which " . $verb . " go down with them...\n";
	$self->print_table(
		columns => [ 'full_name', 'guests' ],
		rows    => [ map { { full_name => $_->{full_name}, guests => join( ', ', @{ $_->{guests} } ) } } @{ $result->{hosting} } ],
	);

	return;
}

# _print_dependents
#
# Warns about targets other instances depend on, for job types that
# take them down or change what they serve.
#
# Args...
#   - result :: The job.create result, dry run or not, with dependents, a
#     array of hashes of full_name and dependents, each with full_name
#     and via.
#   - verb :: "would" for a dry run or "will" for a created job.
#
# Returns nothing. Prints nothing if dependents is empty.
#
# Example...
#   $self->_print_dependents( $result, 'would' );
#   # other instances depend on these, so would be hit too...
#   # full_name         depends_on_it
#   # www:nas:nas-01    www:web:web-01 (mounts nfs nas-01:/export at /srv)
sub _print_dependents {
	my ( $self, $result, $verb ) = @_;

	return if !defined( $result->{dependents}[0] );
	print "\nother instances depend on these, so " . $verb . " be hit too...\n";
	$self->print_table(
		columns => [ 'full_name', 'depends_on_it' ],
		rows    => [
			map {
				{
					full_name     => $_->{full_name},
					depends_on_it => join( ', ', map { $_->{full_name} . ' (' . $_->{via} . ')' } @{ $_->{dependents} } )
				}
			} @{ $result->{dependents} }
		],
	);

	return;
} ## end sub _print_dependents

# _print_outside_file_paths
#
# Warns about targets whose agents would refuse some of the files a job
# deploys, as their reported file_paths do not cover them.
#
# Args...
#   - result :: The job.create result, dry run or not, with
#     outside_file_paths, a array of hashes of full_name and paths.
#   - verb :: "would" for a dry run or "will" for a created job.
#
# Returns nothing. Prints nothing if outside_file_paths is empty.
#
# Example...
#   $self->_print_outside_file_paths( $result, 'would' );
#   # the file_paths of these agents do not cover some files, which they would refuse...
#   # full_name         paths
#   # www:web:web-01    /etc/ssh/sshd_config
sub _print_outside_file_paths {
	my ( $self, $result, $verb ) = @_;

	return if !defined( $result->{outside_file_paths}[0] );
	print "\nthe file_paths of these agents do not cover some files, which they " . $verb . " refuse...\n";
	$self->print_table(
		columns => [ 'full_name', 'paths' ],
		rows    => [
			map { { full_name => $_->{full_name}, paths => join( ', ', @{ $_->{paths} } ) } }
				@{ $result->{outside_file_paths} }
		],
	);

	return;
} ## end sub _print_outside_file_paths

sub _print_dry_run {
	my ( $self, $result ) = @_;

	$self->print_row(
		row   => $result->{values},
		order => [
			'rerun_of',                   'name',
			'template',                   'description',
			'note',                       'ticket_id',
			'job_type',                   'slug_targets',
			'group_targets',              'instance_targets',
			'os_targets',                 'os_release_targets',
			'kernel_targets',             'inventory_targets',
			'group_targets_primary_only', 'needs_reboot',
			'start',                      'expire',
			'pickup_timeout',             'run_timeout',
			'stream',                     'skip_offline',
			'canary',                     'canary_count',
			'batch',                      'spread_by',
			'max_failures',               'sneckary',
			'sneckary_timeout',           'verify_gate',                'soak',
			'soak_fail',                  'include_paused',
			'cmdb_files',                 'cmdb_env',                   'cmdb_env_prefix',
			'allow_missing_cmdb',         'default_cmdb',
			'job_details',
		],
	);
	print "\n";

	my @targets = @{ $result->{targets} };
	if ( !defined( $targets[0] ) ) {
		print "dry run, nothing created: no instances match, so the job would be created as no_targets\n";
	} else {
		my @stages  = @{ $result->{stages} // [] };
		my $message = 'dry run, nothing created: would run on ' . scalar(@targets) . ' instance(s)';
		if ( scalar(@stages) > 1 ) {
			$message .= ' in ' . scalar(@stages) . ' stages';
		}
		print $message . "\n";
		if ( scalar(@stages) > 1 ) {
			my $values = $result->{values};
			my $canary = ( defined( $values->{canary} ) && defined( $values->{canary}[0] ) )
				|| defined( $values->{canary_count} );
			my @rows;
			foreach my $stage ( 0 .. $#stages ) {
				my $label = $stage + 1;
				if ($canary) {
					$label = $stage;
					if ( $stage == 0 ) {
						$label = 'canary';
					}
				}
				foreach my $full_name ( @{ $stages[$stage] } ) {
					push( @rows,
						{ stage => $label, full_name => $full_name, spread => ( $result->{spread} // {} )->{$full_name} } );
				}
			} ## end foreach my $stage ( 0 .. $#stages )
			$self->print_table(
				columns => [ 'stage', 'full_name', ( defined( $result->{spread} ) ? ('spread') : () ) ],
				rows    => \@rows
			);
			if ( defined( $values->{canary_count} ) ) {
				print "canaries picked at random are picked again when it is created\n";
			}
		} else {
			$self->print_table( columns => ['full_name'], rows => $self->_name_rows( \@targets ) );
		}
	} ## end else [ if ( !defined( $targets[0] ) ) ]
	if ( defined( $result->{offline}[0] ) ) {
		if ( $result->{values}{skip_offline} ) {
			print "\nskipping these, as they are offline or have never polled...\n";
		} else {
			print "\nthese are offline or have never polled, so their tasks will wait for them...\n";
		}
		$self->print_table( columns => ['full_name'], rows => $self->_name_rows( $result->{offline} ) );
	}
	foreach my $pair (
		[ 'refusing',       'leaving out these, as their agents do not run this job type...' ],
		[ 'agent_current',  'leaving out these, as their agents already run this build...' ],
		[ 'agent_unpacked', 'leaving out these, as their agents are not fatpacked, see --include-unpacked...' ],
		[ 'cmdb_default',   'these have no CMDB system, so use the default one...' ],
		[ 'cmdb_without',   'these have no CMDB system, so get the task without it...' ],
		[ 'cmdb_skipped',   'leaving out these, as they have no CMDB system and the default does not exist...' ],
		)
	{
		my ( $result_key, $heading ) = @{$pair};
		next if !defined( $result->{$result_key}[0] );
		print "\n" . $heading . "\n";
		$self->print_table( columns => ['full_name'], rows => $self->_name_rows( $result->{$result_key} ) );
	} ## end foreach my $pair ( [ 'refusing', 'leaving out these, as their agents do not run this job type...'...])
	if ( defined( $result->{paused}[0] ) ) {
		print "\nleaving out these, as they are paused...\n";
		$self->print_table( columns => ['full_name'], rows => $self->_name_rows( $result->{paused} ) );
	}
	$self->_print_hosting( $result, 'would' );
	$self->_print_dependents( $result, 'would' );
	$self->_print_outside_file_paths( $result, 'would' );
	if ( $result->{signatures_required} ) {
		print "\nits tasks would be held until " . $result->{signatures_required} . " signer(s) sign it\n";
	}
	if ( defined( $result->{refused}[0] ) ) {
		print "\nthe ACL would refuse these, so the job could not be created...\n";
		$self->print_table( columns => ['full_name'], rows => $self->_name_rows( $result->{refused} ) );
	}

	return;
} ## end sub _print_dry_run

sub action_cancel {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'job.cancel', { id => $self->need_arg( $id, 'job ID' ) } );
	$self->print_json_or( $result, 'job ' . $id . ' canceled, ' . $result->{canceled} . " pending task(s) canceled\n" );

	return;
} ## end sub action_cancel

sub action_history {
	my ( $self, $opt, $id ) = @_;

	$self->print_history( $self->call( 'job.history', { id => $self->need_arg( $id, 'job ID' ) } ) );

	return;
}

# task show, task history, and task output also work under job, as the
# same methods. See Monitoring::Sneck::DangerNoodle::App::Command::task.
*action_task_show    = \&Monitoring::Sneck::DangerNoodle::App::Command::task::action_show;
*action_task_history = \&Monitoring::Sneck::DangerNoodle::App::Command::task::action_history;
*action_output       = \&Monitoring::Sneck::DangerNoodle::App::Command::task::action_output;

1;
