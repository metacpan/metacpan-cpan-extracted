package Monitoring::Sneck::DangerNoodle::ACL;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                 qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::Target qw(compile_patterns patterns_match);

=head1 NAME

Monitoring::Sneck::DangerNoodle::ACL - checks CLI actions against the ACL table

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::ACL;

    my $acl = Monitoring::Sneck::DangerNoodle::ACL->new(
        schema       => $schema,
        user         => 'jdoe',
        uid          => 1001,
        groups       => [ 'jdoe', 'ops' ],
        admin_users  => ['root'],
        admin_groups => [],
    );

    $acl->allowed( 'job.create.shell', { slug => 'www', group => 'web', groups => [], instance => 'web-01' } )
        or die 'denied';

=head1 DESCRIPTION

Default is deny. An ACL entry allows an action if all of the below are
true.

- Its permission matches the one being checked.

- The user is in C<nss_users> or one of the user's groups is in
C<nss_groups>. Group membership is the user's primary and secondary
groups from NSS. Numeric entries match the UID.

- Each of C<slugs>, C<groups>, and C<instances> that is not empty
matches what is being acted on. An empty one covers everything. Group
patterns match the primary or any secondary group. If an entry limits
something the action has no value for, such as a group limit on an ACL
change, the entry does not apply.

Patterns are whole names, globs, or regexes, as described in
L<Monitoring::Sneck::DangerNoodle::Target>.

Users in C<admin_users> or members of C<admin_groups> from the config
bypass the ACL.

=head1 PERMISSIONS

Scope says which of C<slugs>, C<groups>, and C<instances> an entry is
checked against. The sign permissions only say who may add a signature;
trust comes from the agents' own check.

- slug.list :: List and show slugs and their history. Scope: slug.

- slug.create :: Create slugs. Scope: slug.

- slug.edit :: Edit slugs. Scope: slug.

- slug.delete :: Delete slugs. Scope: slug.

- group.list :: List and show groups and their history. Scope: group.

- group.create :: Create groups. Scope: group.

- group.edit :: Edit groups. Scope: group.

- group.delete :: Delete groups. Scope: group.

- instance.list :: List and show instances, their history, and what
depends on them. Scope:
instance.

- instance.edit :: Edit instances, such as their secondary groups.
Scope: instance.

- instance.move :: Move instances to a different slug, primary group,
or name. Checked against the instance before and after the move.
Scope: instance.

- instance.pause :: Pause and resume instances. Scope: instance.

- instance.delete :: Delete instances. Scope: instance.

Commands acting on many instances at once need the permission to cover
every one, or nothing changes.

- job.list :: List and show jobs, their tasks, and history. Every
instance in the job must be covered. Listing and showing a task only
needs its own instance covered. Scope: instance.

- job.results :: Read task output. Scope: instance.

- job.cancel :: Cancel jobs. Every instance in the job must be covered.
Scope: instance.

- job.sign :: Sign jobs. Every instance in the job must be covered.
Scope: instance.

Rerunning a job needs job.list for the job being rerun, and the
job.create permission for its job type covering every instance it will
run on.

Releasing the next stage of a staged job, or picking a halted one back
up, needs the job.create permission for its job type covering every
instance in the job.

- job.create.sneck_fetch :: Create sneck_fetch jobs. Scope: instance.

- job.create.api_key_update :: Create api_key_update jobs. Scope:
instance.

- job.create.shell :: Create shell jobs. Scope: instance.

- job.create.ansible :: Create ansible jobs. Scope: instance.

- job.create.script :: Create script jobs. Scope: instance.

- job.create.inventory :: Create inventory jobs. Scope: instance.

- job.create.cmdb_push :: Create cmdb_push jobs, handing each instance its
CMDB config to keep for reading. CMDB syncs make them on their own. Scope:
instance.

- job.create.keyring_update :: Create keyring_update jobs, which hand
agents the signing keys in the key table. They still need signing like
any other job. Scope: instance.

- job.create.reboot :: Create reboot jobs. Scope: instance.

- job.create.agent_update :: Create agent_update jobs, which have agents
replace themselves with a agent build. They still need signing like any
other job. Scope: instance.

- job.create.package_upgrade :: Create package_upgrade jobs, including
via vuln fix. Scope: instance.

- job.create.package.install, job.create.package.remove,
job.create.package.upgrade, job.create.package.refresh,
job.create.package.hold, job.create.package.unhold :: Create package
jobs of that action, dry runs included. Installing and removing carry
more risk than refreshing, so each has its own permission. Scope:
instance.

- job.create.service.start, job.create.service.stop,
job.create.service.restart, job.create.service.reload,
job.create.service.enable, job.create.service.disable,
job.create.service.mask, job.create.service.unmask :: Create service
jobs of that action, dry runs included. Stopping or masking carries more
risk than starting, so each has its own permission. Scope: instance.

- job.create.service.set, job.create.service.unset :: Create service
jobs that set or unset a service's vars, such as its rc.conf vars on
FreeBSD. On FreeBSD only vars starting with the service's name may be
set. Scope: instance.

- job.create.service.set_any :: Create service jobs that set or unset
any rc.conf var on FreeBSD, with any_var, such as C<hostname> or
C<ifconfig_em0>, which belong to the whole system rather than one
service. Scope: instance.

- job.create.service_config :: Create service_config jobs, setting
services up as each instance's CMDB system says. On FreeBSD, only each
service's own vars, unless the CMDB gives it C<any_var>, see
L<Monitoring::Sneck::DangerNoodle::CMDB/SERVICES>. Scope: instance.

- job.create.package_config :: Create package_config jobs, installing,
upgrading, and holding packages as each instance's CMDB system says.
Scope: instance.

- job.create.package_config.remove :: Create package_config jobs with
allow_remove, also removing the packages the CMDB says should be absent.
Scope: instance.

- job.create.user_config :: Create user_config jobs, adding, changing,
and locking local users and groups, and writing their SSH keys, as each
instance's CMDB system says. A system naming a C<password_hash_secret>
also needs secret.use for that instance. Scope: instance.

- job.create.user_config.remove :: Create user_config jobs with
allow_remove, also removing the users and groups the CMDB says should
be absent. Scope: instance.

- job.create.kernel_config :: Create kernel_config jobs, setting sysctls
and loading and blacklisting kernel modules as each instance's CMDB
system says. Scope: instance.

- job.create.kernel_config.remove :: Create kernel_config jobs with
allow_remove, also unloading the modules the CMDB says should be absent
or blacklisted. Scope: instance.

- job.create.time_config :: Create time_config jobs, setting the
timezone, hardware clock, and NTP servers up as each instance's CMDB
system says. Scope: instance.

- job.create.time_config.daemon :: Create time_config jobs with
allow_daemon_change, also changing which NTP daemon runs. Scope:
instance.

- job.create.network_config :: Create network_config jobs, setting the
interfaces, addresses, and routes up as each instance's CMDB system
says. Scope: instance.

- job.create.boot_config :: Create boot_config jobs, setting GRUB's
kernel params and settings, or FreeBSD's loader.conf, up as each
instance's CMDB system says. Scope: instance.

- job.create.boot_config.params :: Create boot_config jobs with
allow_boot_params, also changing params that can keep a host from
booting, such as root or init. Scope: instance.

- job.create.share_config :: Create share_config jobs, setting NFS
exports and Samba shares up as each instance's CMDB system says. Scope:
instance.

- job.create.logging_config :: Create logging_config jobs, setting remote
syslog targets, journald settings, and log rotation up as each
instance's CMDB system says. Scope: instance.

- job.create.dhcp_server_config :: Create dhcp_server_config jobs,
setting the scopes and reservations of Kea or dnsmasq up as each
instance's CMDB system says. Scope: instance.

- job.create.locale_config :: Create locale_config jobs, setting the
default locale and which locales there are up as each instance's CMDB
system says. Scope: instance.

- job.create.unit_config :: Create jobs of the config units of
System::InvAndConf areas from other distros that agents reported, such
as poudriere_config, setting them up as each instance's CMDB system
says. See L<Monitoring::Sneck::DangerNoodle::Units>. Scope: instance.

- job.create.unit_config.force :: Create those jobs with C<force> or a
C<allow_*> flag. Scope: instance.

- job.create.bmc_config :: Create bmc_config jobs, setting BMC users,
the anonymous user, and cipher suites up as each instance's CMDB system
says. A system naming a C<password_secret> also needs secret.use for
that instance. Scope: instance.

- job.create.bmc_config.network :: Create bmc_config jobs with
allow_bmc_network, also changing BMC LAN settings, which can cut off
remote access to the BMC. Scope: instance.

- job.create.repo_config :: Create repo_config jobs, adding, enabling,
and disabling package repos as each instance's CMDB system says. Scope:
instance.

- job.create.repo_config.remove :: Create repo_config jobs with
allow_remove, also removing the repos the CMDB says should be absent.
Scope: instance.

- job.create.repo.add, job.create.repo.remove, job.create.repo.enable,
job.create.repo.disable :: Create repo jobs of that action, dry runs
included. Agents only remove repos they added themselves. Scope:
instance.

- job.create.repo.add_unsigned :: Create repo jobs adding repos with
signature checks off, which job.create.repo.add does not allow. Scope:
instance.

- job.create.mount_config :: Create mount_config jobs, setting the
mounts and swap up as each instance's CMDB system says. Scope:
instance.

- job.create.mount_config.remove :: Create mount_config jobs with
allow_remove, also unmounting and removing the mounts the CMDB says
should be absent. Scope: instance.

- job.create.zfs_config :: Create zfs_config jobs, making and setting up
the ZFS datasets each instance's CMDB system names. Scope: instance.

- job.create.zfs_config.remove :: Create zfs_config jobs with
allow_remove, also destroying datasets wanted absent. Scope: instance.

- job.create.multi :: Create multi jobs, running several steps in one
task. Each step also needs what a job of its type would. Scope:
instance.

- job.create.ensure :: Create ensure jobs, setting each instance up as
its CMDB system says. Each type in its order also needs what a job of
that type would. Scope: instance.

- job.create.files_deploy :: Create files_deploy jobs, writing and
deleting files on instances as their CMDB systems' files var says.
Agents only touch paths their own file_paths allows. Scope: instance.

- inventory.list :: Show, list, search, and see the history of inventory.
Scope: instance.

- cron.list :: List and show crons, their history, and upcoming runs.
Every instance the cron currently targets must be covered. Scope:
instance.

- cron.create :: Create crons. Every instance it currently targets must
be covered, by this and the job.create permission for its job type.
Scope: instance.

- cron.edit :: Edit, enable, and disable crons. Checked against what it
targets before and after the change, along with the job.create
permission for its job type. Scope: instance.

- cron.sign :: Sign crons, so the jobs they make run without each being
signed. Every instance it currently targets must be covered. Scope:
instance.

- cron.delete :: Delete crons. Scope: instance.

A cron targeting nothing at the moment is only covered by an entry with
no scope. As targets are resolved each time a cron fires, a cron may
later create jobs for instances added after it was saved. Keep that in
mind before giving cron.create to users with a scoped job.create entry.

- template.list :: List and show templates and their history. Scope:
none.

- template.create :: Create templates. Scope: none.

- template.edit :: Edit templates. For crons using it, the job.create
permission for its job type must also cover every instance those crons
would target. Scope: none.

- template.delete :: Delete templates. Scope: none.

- template.sign :: Sign templates, with the CLI or a C<.sig> file in
C<files_dir>, so jobs made from them need no more signatures. Every
instance it currently targets must be covered. Scope: instance.

Using a template for a job or cron needs nothing beyond what the job or
cron would need without it.

- sneck.list :: Show, list, and see the history of sneck check results.
Scope: instance.

- compliance.list :: Show, list, search, and see the history and scores
of compliance results. Scope: instance.

- waiver.list :: List and show central compliance waivers and their
history. Every instance the waiver currently matches must be covered.
Scope: instance.

- waiver.create :: Create central compliance waivers. Scope: instance.

- waiver.edit :: Edit central compliance waivers. Checked against what
it matches before and after the change. Scope: instance.

- waiver.delete :: Delete central compliance waivers. Scope: instance.

- vuln_exception.list :: List and show vulnerability exceptions and
their history. Every instance the exception currently applies to must be
covered. Scope: instance.

- vuln_exception.create :: Create vulnerability exceptions. Scope:
instance.

- vuln_exception.edit :: Edit vulnerability exceptions. Checked against
what it applies to before and after the change. Scope: instance.

- vuln_exception.delete :: Delete vulnerability exceptions. Scope:
instance.

A waiver or vulnerability exception matching no instances at the moment
is only covered by an entry with no scope, as it could match any added
later.

- secret.list :: List and show secrets and their history. Values are
never shown. Scope: none.

- secret.create :: Create secrets. Scope: none.

- secret.edit :: Edit secrets and replace their values. Scope: none.

- secret.delete :: Delete secrets. Scope: none.

- secret.use :: Create jobs and crons whose details name secrets. Also
needs the job.create permission for the job type. Every targeted
instance must be covered. Scope: instance.

- cmdb.list :: List and show CMDB systems and their vars. Systems not
matched to an instance are only covered by an entry with no scope. Scope:
instance.

- cmdb.sync :: Sync the CMDB. Scope: none.

- files.list :: List, show, and render the static files and templates
synced from files_dir. Rendering for an instance also needs cmdb.list
covering it. Scope: none.

- files.sync :: Sync the static files and templates from files_dir.
Scope: none.

- acl.list :: List and show ACL entries and their history. Scope: none.

- acl.create :: Create ACL entries. Scope: none.

- acl.edit :: Edit ACL entries. Scope: none.

- acl.delete :: Delete ACL entries. Scope: none.

- key.list :: List every user's signing keys and their history, and
export them as an allowed signers file. Everyone may list their own.
Scope: none.

- key.admin :: Remove anyone's signing key without proving they hold
it, for lost or stolen keys. Everyone may add and remove their own
with proof. Scope: none.

- regkey.list :: List and show registration keys and their history.
Scope: none.

- regkey.create :: Create registration keys. Scope: none.

- regkey.edit :: Edit registration keys. Scope: none.

- regkey.delete :: Delete registration keys. Scope: none.

- agent_build.list :: List and show the agent builds. Scope: none.

- agent_build.create :: Build a fatpacked agent on the server. Scope:
none.

- agent_build.remove :: Remove agent builds. Scope: none.

- extend :: Get the fleet wide counts for C<dangernoodle extend>, the
LibreNMS extend. Instances, sneck results, and tasks are counted for
the instances covered. Crons and waivers are counted only if every
instance they match is covered. Scope: instance.

- evidence :: Create evidence documents, and list, show, download, sign,
and verify them. Creating one reads, for each instance covered, what
C<instance.list>, C<inventory.list>, C<cmdb.list>, C<compliance.list>,
C<sneck.list>, C<job.list>, C<waiver.list>, and C<vuln_exception.list>
would show, as this permission alone, so it grants seeing all of that
through the document. Task output, secrets, and job details are never in
it. A stored document is only covered when every instance in it is.
Scope: instance.

Entries scoped to slugs, groups, or instances never apply to
permissions with no scope.

=cut

our %PERMISSIONS = (
	'slug.list'                 => 'list and show slugs and their history',
	'slug.create'               => 'create slugs',
	'slug.edit'                 => 'edit slugs',
	'slug.delete'               => 'delete slugs',
	'group.list'                => 'list and show groups and their history',
	'group.create'              => 'create groups',
	'group.edit'                => 'edit groups',
	'group.delete'              => 'delete groups',
	'instance.list'             => 'list and show instances, their history, and what depends on them',
	'instance.edit'             => 'edit instances, such as their secondary groups',
	'instance.move'             => 'move instances to a different slug, primary group, or name',
	'instance.pause'            => 'pause and resume instances',
	'instance.delete'           => 'delete instances',
	'job.list'                  => 'list and show jobs, their tasks, and history',
	'job.results'               => 'read task output',
	'job.cancel'                => 'cancel jobs',
	'job.sign'                  => 'sign jobs',
	'job.create.sneck_fetch'    => 'create sneck_fetch jobs',
	'job.create.api_key_update' => 'create api_key_update jobs',
	'job.create.shell'          => 'create shell jobs',
	'job.create.ansible'        => 'create ansible jobs',
	'job.create.script'         => 'create script jobs',
	'job.create.inventory'      => 'create inventory jobs',
	'job.create.cmdb_push'      => 'create cmdb_push jobs, handing instances their CMDB config',
	'job.create.keyring_update' => 'create keyring_update jobs',
	'job.create.reboot'         => 'create reboot jobs',
	'job.create.agent_update'   =>
		'create agent_update jobs, handing agents a agent build to replace themselves with',
	'job.create.package_upgrade'       => 'create package_upgrade jobs',
	'job.create.package.install'       => 'create package jobs that install packages',
	'job.create.package.remove'        => 'create package jobs that remove packages',
	'job.create.package.upgrade'       => 'create package jobs that upgrade packages',
	'job.create.package.refresh'       => 'create package jobs that refresh the package database',
	'job.create.package.hold'          => 'create package jobs that hold packages',
	'job.create.package.unhold'        => 'create package jobs that unhold packages',
	'job.create.service.start'         => 'create service jobs that start services',
	'job.create.service.stop'          => 'create service jobs that stop services',
	'job.create.service.restart'       => 'create service jobs that restart services',
	'job.create.service.reload'        => 'create service jobs that reload services',
	'job.create.service.enable'        => 'create service jobs that enable services at boot',
	'job.create.service.disable'       => 'create service jobs that disable services at boot',
	'job.create.service.mask'          => 'create service jobs that mask systemd units',
	'job.create.service.unmask'        => 'create service jobs that unmask systemd units',
	'job.create.service.set'           => 'create service jobs that set vars of a service',
	'job.create.service.unset'         => 'create service jobs that unset vars of a service',
	'job.create.service.set_any'       => 'create service jobs that set or unset any rc.conf var',
	'job.create.service_config'        => 'create service_config jobs, setting services up from the CMDB',
	'job.create.package_config'        => 'create package_config jobs, setting packages up from the CMDB',
	'job.create.package_config.remove' => 'create package_config jobs that may remove packages',
	'job.create.files_deploy'          => 'create files_deploy jobs, writing files from the CMDB',
	'job.create.user_config'           => 'create user_config jobs, setting users up from the CMDB',
	'job.create.user_config.remove'    => 'create user_config jobs that may remove users and groups',
	'job.create.kernel_config'         => 'create kernel_config jobs, setting sysctls and modules up from the CMDB',
	'job.create.kernel_config.remove'  => 'create kernel_config jobs that may unload modules',
	'job.create.time_config'           => 'create time_config jobs, setting the timezone and NTP up from the CMDB',
	'job.create.time_config.daemon'    => 'create time_config jobs that may change which NTP daemon runs',
	'job.create.network_config'        =>
		'create network_config jobs, setting interfaces, addresses, and routes up from the CMDB',
	'job.create.boot_config'        => 'create boot_config jobs, setting boot loader settings up from the CMDB',
	'job.create.boot_config.params' => 'create boot_config jobs that may change boot critical kernel params',
	'job.create.share_config'   => 'create share_config jobs, setting NFS exports and Samba shares up from the CMDB',
	'job.create.logging_config' =>
		'create logging_config jobs, setting remote syslog, journald, and log rotation up from the CMDB',
	'job.create.dhcp_server_config' =>
		'create dhcp_server_config jobs, setting the scopes and reservations of Kea or dnsmasq up from the CMDB',
	'job.create.locale_config' =>
		'create locale_config jobs, setting the default locale and locales up from the CMDB',
	'job.create.unit_config' =>
		'create jobs of config units of System::InvAndConf areas from other distros, setting them up from the CMDB',
	'job.create.unit_config.force' =>
		'create jobs of config units of areas from other distros with force or a allow_ flag',
	'job.create.bmc_config'          => 'create bmc_config jobs, setting BMC users and cipher suites up from the CMDB',
	'job.create.bmc_config.network'  => 'create bmc_config jobs that may change BMC LAN settings',
	'job.create.repo_config'         => 'create repo_config jobs, setting repos up from the CMDB',
	'job.create.repo_config.remove'  => 'create repo_config jobs that may remove repos',
	'job.create.mount_config'        => 'create mount_config jobs, setting mounts up from the CMDB',
	'job.create.mount_config.remove' => 'create mount_config jobs that may unmount and remove mounts',
	'job.create.zfs_config'          => 'create zfs_config jobs, setting ZFS datasets up from the CMDB',
	'job.create.zfs_config.remove'   => 'create zfs_config jobs that may destroy datasets',
	'job.create.multi'               => 'create multi jobs, each step also needing its own permission',
	'job.create.ensure'              => 'create ensure jobs, each type in its order also needing its own permission',
	'files.list'                     => 'list, show, and render the synced files and templates',
	'files.sync'                     => 'sync the files and templates from files_dir',
	'job.create.repo.add'            => 'create repo jobs that add or update repos',
	'job.create.repo.add_unsigned'   => 'create repo jobs that add repos with signature checks off',
	'job.create.repo.remove'         => 'create repo jobs that remove repos they added',
	'job.create.repo.enable'         => 'create repo jobs that enable repos',
	'job.create.repo.disable'        => 'create repo jobs that disable repos',
	'inventory.list'                 => 'show, list, search, and see the history of inventory',
	'cron.list'                      => 'list and show crons, their history, and upcoming runs',
	'cron.create'                    => 'create crons',
	'cron.edit'                      => 'edit, enable, and disable crons',
	'cron.sign'                      => 'sign crons',
	'cron.delete'                    => 'delete crons',
	'template.list'                  => 'list and show templates and their history',
	'template.create'                => 'create templates',
	'template.edit'                  => 'edit templates',
	'template.delete'                => 'delete templates',
	'template.sign'                  => 'sign templates',
	'sneck.list'                     => 'show, list, and see the history of sneck check results',
	'compliance.list'                => 'show, list, search, and see the history and scores of compliance results',
	'waiver.list'                    => 'list and show central compliance waivers and their history',
	'waiver.create'                  => 'create central compliance waivers',
	'waiver.edit'                    => 'edit central compliance waivers',
	'waiver.delete'                  => 'delete central compliance waivers',
	'vuln_exception.list'            => 'list and show vulnerability exceptions and their history',
	'vuln_exception.create'          => 'create vulnerability exceptions',
	'vuln_exception.edit'            => 'edit vulnerability exceptions',
	'vuln_exception.delete'          => 'delete vulnerability exceptions',
	'secret.list'                    => 'list and show secrets and their history, never their values',
	'secret.create'                  => 'create secrets',
	'secret.edit'                    => 'edit secrets and replace their values',
	'secret.delete'                  => 'delete secrets',
	'secret.use'                     => 'create jobs and crons that use secrets',
	'cmdb.list'                      => 'list and show CMDB systems and their vars',
	'cmdb.sync'                      => 'sync the CMDB',
	'acl.list'                       => 'list and show ACL entries and their history',
	'acl.create'                     => 'create ACL entries',
	'acl.edit'                       => 'edit ACL entries',
	'acl.delete'                     => 'delete ACL entries',
	'key.list'                       => 'list the signing keys of every user and their history, and export them',
	'key.admin'                      => 'remove the signing keys of any user without proof',
	'regkey.list'                    => 'list and show registration keys and their history',
	'regkey.create'                  => 'create registration keys',
	'regkey.edit'                    => 'edit registration keys',
	'regkey.delete'                  => 'delete registration keys',
	'extend'                         => 'get the fleet wide counts for the LibreNMS extend',
	'evidence'                       => 'create, list, show, download, sign, and verify evidence documents',
	'agent_build.list'               => 'list and show agent builds',
	'agent_build.create'             => 'build fatpacked agents on the server',
	'agent_build.remove'             => 'remove agent builds',
);

=head1 METHODS

=head2 new

Creates the object for a single user. Returns it. Dies if C<schema> or
C<user> is missing.

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- user :: The username.

- uid :: The numeric UID.

- groups :: Array ref of the user's group names.

- admin_users :: Array ref of users that bypass the ACL.

- admin_groups :: Array ref of groups that bypass the ACL.

    my $acl = Monitoring::Sneck::DangerNoodle::ACL->new(
        schema       => $schema,
        user         => 'jdoe',
        uid          => 1001,
        groups       => [ 'jdoe', 'ops' ],
        admin_users  => ['root'],
        admin_groups => ['wheel'],
    );

=cut

sub new {
	my ( $blank, %opts ) = @_;

	foreach my $required (qw(schema user)) {
		if ( !defined( $opts{$required} ) ) {
			die( '"' . $required . '" not specified' );
		}
	}

	my $self = {
		schema       => $opts{schema},
		user         => $opts{user},
		uid          => $opts{uid},
		groups       => $opts{groups}       // [],
		admin_users  => $opts{admin_users}  // [],
		admin_groups => $opts{admin_groups} // [],
		rules        => {},
	};
	bless $self;

	my %user_groups;
	foreach my $group_name ( @{ $self->{groups} } ) {
		$user_groups{$group_name} = 1;
	}
	$self->{user_groups} = \%user_groups;

	$self->{admin} = 0;
	foreach my $admin_user ( @{ $self->{admin_users} } ) {
		$self->{admin} = 1 if $self->_user_matches($admin_user);
	}
	foreach my $admin_group ( @{ $self->{admin_groups} } ) {
		$self->{admin} = 1 if $user_groups{$admin_group};
	}

	return $self;
} ## end sub new

=head2 is_admin

Returns 1 if the user bypasses the ACL, otherwise 0.

=cut

sub is_admin {
	my ($self) = @_;

	return $self->{admin};
}

=head2 allowed

Returns 1 if the user may do the action, otherwise 0. Dies on an unknown
permission.

The first arg is the permission. The second is a hash ref describing
what is acted on, with any of the keys below, or undef if nothing.

- slug :: Slug name.

- group :: Primary group name.

- groups :: Array ref of secondary group names.

- instance :: Instance name.

    $acl->allowed( 'slug.edit', { slug => 'www' } );
    $acl->allowed('acl.list');

=cut

sub allowed {
	my ( $self, $permission, $target ) = @_;

	if ( !defined($permission) || !exists( $PERMISSIONS{$permission} ) ) {
		die( 'unknown permission "' . ( $permission // 'undef' ) . '"' );
	}

	return 1 if $self->{admin};

	$target //= {};
	foreach my $rule ( @{ $self->_rules($permission) } ) {
		next if !$self->_rule_user_matches($rule);

		if ( defined( $rule->{slugs} ) ) {
			next if !defined( $target->{slug} );
			next if !patterns_match( $rule->{slugs}, $target->{slug} );
		}

		if ( defined( $rule->{groups} ) ) {
			next if !defined( $target->{group} );
			my @group_names = ( $target->{group}, @{ $target->{groups} // [] } );
			next if !patterns_match( $rule->{groups}, \@group_names );
		}

		if ( defined( $rule->{instances} ) ) {
			next if !defined( $target->{instance} );
			next if !patterns_match( $rule->{instances}, $target->{instance} );
		}

		return 1;
	} ## end foreach my $rule ( @{ $self->_rules($permission...)})

	return 0;
} ## end sub allowed

=head2 has_permission

Returns 1 if any ACL entry for the permission applies to the user,
ignoring scope, otherwise 0. Used to decide if a list should be
filtered or refused outright.

    $acl->has_permission('instance.list') or die 'denied';

=cut

sub has_permission {
	my ( $self, $permission ) = @_;

	if ( !defined($permission) || !exists( $PERMISSIONS{$permission} ) ) {
		die( 'unknown permission "' . ( $permission // 'undef' ) . '"' );
	}

	return 1 if $self->{admin};

	foreach my $rule ( @{ $self->_rules($permission) } ) {
		return 1 if $self->_rule_user_matches($rule);
	}

	return 0;
} ## end sub has_permission

=head2 checked_as

Returns a copy of the object that checks each of the permissions given
as if it were the first, leaving the rest as they were, so code that
checks the usual permissions can run under one that grants them, as
C<evidence> does. Dies on an unknown permission.

    my $evidence_acl = $acl->checked_as( 'evidence', 'inventory.list', 'compliance.list' );
    $evidence_acl->allowed( 'inventory.list', $target );    # as evidence

=cut

sub checked_as {
	my ( $self, $permission, @permissions ) = @_;

	foreach my $name ( $permission, @permissions ) {
		if ( !defined($name) || !exists( $PERMISSIONS{$name} ) ) {
			die( 'unknown permission "' . ( $name // 'undef' ) . '"' );
		}
	}
	my %checked_as = %{ $self->{checked_as} // {} };
	foreach my $name (@permissions) {
		$checked_as{$name} = $permission;
	}
	# The rules cache is keyed by the permission checked, so is shared.
	my $copy = { %{$self}, checked_as => \%checked_as };
	bless $copy;

	return $copy;
} ## end sub checked_as

# _rules
#
# Loads and caches the ACL entries for a permission, with the scope
# patterns compiled. A permission checked_as another gives that
# one's entries.
#
# Args...
#   - permission :: The permission name, such as 'job.create.shell'.
#
# Returns a array ref of hash refs, one per ACL entry, with the keys...
#   - id :: The ACL entry ID.
#   - slugs :: Array ref of compiled regexes, or undef for everything.
#   - groups :: Array ref of compiled regexes, or undef for everything.
#   - instances :: Array ref of compiled regexes, or undef for everything.
#   - nss_users :: Array ref of user names or UIDs.
#   - nss_groups :: Array ref of group names.
#
# Entries with a pattern that fails to compile are skipped, as a broken
# entry should not grant anything.
#
# Example...
#   my $rules = $self->_rules('slug.edit');
#   # [ { id => 4, slugs => [qr/\Awww\z/], groups => undef, instances => undef,
#   #     nss_users => [], nss_groups => ['ops'] } ]
sub _rules {
	my ( $self, $permission ) = @_;

	$permission = $self->{checked_as}{$permission} // $permission;
	return $self->{rules}{$permission} if defined( $self->{rules}{$permission} );

	my @rules;
	my $acl_rows = $self->{schema}->resultset('ACL')->search( { permission => $permission } );
	while ( my $row = $acl_rows->next ) {
		my %rule = (
			id         => $row->id,
			nss_users  => $row->nss_users  // [],
			nss_groups => $row->nss_groups // [],
		);
		eval {
			foreach my $column (qw(slugs groups instances)) {
				$rule{$column} = compile_patterns( $row->get_column($column) );
			}
		};
		next if $EVAL_ERROR;
		push( @rules, \%rule );
	} ## end while ( my $row = $acl_rows->next )

	$self->{rules}{$permission} = \@rules;

	return \@rules;
} ## end sub _rules

# _rule_user_matches
#
# Checks if the user is covered by the nss_users or nss_groups of a rule.
#
# Args...
#   - rule :: A rule hash ref as returned by _rules.
#
# Returns 1 if the user or one of their groups is listed, otherwise 0.
#
# Example...
#   $self->_rule_user_matches( { nss_users => ['jdoe'], nss_groups => [] } );    # 1 for jdoe
sub _rule_user_matches {
	my ( $self, $rule ) = @_;

	foreach my $user ( @{ $rule->{nss_users} } ) {
		return 1 if $self->_user_matches($user);
	}
	foreach my $group ( @{ $rule->{nss_groups} } ) {
		return 1 if $self->{user_groups}{$group};
	}

	return 0;
} ## end sub _rule_user_matches

# _user_matches
#
# Checks a single user entry against the user, by name, or by UID if the
# entry is all digits.
#
# Args...
#   - entry :: A user name such as 'jdoe' or a UID such as '1001'.
#
# Returns 1 on a match, otherwise 0.
#
# Example...
#   $self->_user_matches('0');       # 1 if the user is root
#   $self->_user_matches('jdoe');    # 1 if the user is jdoe
sub _user_matches {
	my ( $self, $entry ) = @_;

	return 0 if !defined($entry);
	if ( $entry =~ /\A[0-9]+\z/ ) {
		if ( !defined( $self->{uid} ) ) {
			return 0;
		}
		return 1 if $self->{uid} == $entry;
		return 0;
	}

	return 1 if $entry eq $self->{user};
	return 0;
} ## end sub _user_matches

1;
