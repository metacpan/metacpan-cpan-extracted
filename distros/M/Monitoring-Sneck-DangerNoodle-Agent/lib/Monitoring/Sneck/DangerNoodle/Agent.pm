package Monitoring::Sneck::DangerNoodle::Agent;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);

# See System::Tasks for why.
BEGIN { $ENV{MOJO_REACTOR} = 'Mojo::Reactor::Poll' }
use File::Path     qw(make_path remove_tree);
use File::Basename qw(dirname basename);
use Cwd            qw(abs_path);
use POSIX          qw(:sys_wait_h);
use Time::HiRes    ();
use Digest::SHA    qw(sha256_hex);
use POSIX          qw(strftime);
use List::Util     qw(uniq);
use File::Slurp    qw(read_file write_file);
use File::Spec;
use MIME::Base64 qw(decode_base64);
use JSON;
use Mojo::UserAgent;
use Sys::Hostname qw(hostname);
use System::Tasks;
use Monitoring::Sneck::DangerNoodle::Agent::Stream;
use Crypt::JSON::Sign;
use Monitoring::Sneck::DangerNoodle::Agent::Signing;
use Monitoring::Sneck::DangerNoodle::Agent::Inventory ();
use Monitoring::Sneck::DangerNoodle::Agent::Text      ();
use System::Tasks::Type::files_deploy                 ();
use System::Tasks::Type::package_config               ();
use System::Tasks::Type::service_config               ();
use System::Tasks::Type::service                      ();
use System::Tasks::UnitConfig                         ();
use System::Tasks::Type::api_key_update               ();
use System::Tasks::Type::inventory                    ();
use System::Tasks::Type::multi                        ();

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent - agent for Monitoring::Sneck::DangerNoodle

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The job types there are other than those of the config units, see
# System::Tasks::UnitConfig, for checking
# job_types.
our @JOB_TYPES
	= qw(sneck_fetch api_key_update inventory shell ansible script keyring_update package_upgrade package service
	repo package_config files_deploy repo_config multi ensure reboot cmdb_push agent_update);

# Those other job types that change what the inventory shows, so it is
# pushed after one, as it is after a config unit's.
our @CHANGES_INVENTORY = qw(package service repo package_config files_deploy repo_config);

# Seconds past a reboot task's delay that the agent keeps holding off
# other tasks, in case the reboot was called off.
our $REBOOT_GRACE = 600;

# Seconds between tries at sending a inventory that could not be sent,
# see push_inventory.
our $INVENTORY_RETRY = 300;

# Job types a multi step may not be, the same as the server refuses:
# multi and ensure, which System::Tasks refuses too, as they nest, and
# those the agent only handles as a task of their own, such as a reboot
# holding off other tasks, a api_key_update's new key being kept, or
# inventory and sneck_fetch output being the report the server takes.
our @NOT_MULTI_STEPS = (
	@System::Tasks::Type::multi::NOT_STEPS,
	qw(keyring_update api_key_update inventory sneck_fetch reboot cmdb_push agent_update)
);

# The job types set up from a config, the server handing it out as
# config.json, that are not a config unit's, see task_details.
our %CONFIG_TYPES = map { $_ => 1 } qw(package_config repo_config files_deploy gen_config);

# Tasks never stop, restart, or change the agent's own service, nor remove
# its package without force.
push( @System::Tasks::Type::service::REFUSE,                  'agent_dangernoodle' );
push( @System::Tasks::Type::service_config::REFUSE,           'agent_dangernoodle' );
push( @System::Tasks::Type::files_deploy::REFUSE,             'agent_dangernoodle' );
push( @System::Tasks::Type::package_config::PROTECT_PATTERNS, qr/dangernoodle/i );

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Agent;

    Monitoring::Sneck::DangerNoodle::Agent->register(
        base_dir         => '/var/db/dangernoodle_agent',
        endpoint         => 'https://dn.example.org:5443',
        registration_key => $registration_key,
        slug             => 'www',
        group            => 'web',
        instance         => 'web-01',
    );

    my $agent = Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => '/var/db/dangernoodle_agent' );
    $agent->run;

=head1 DESCRIPTION

Polls the DangerNoodle endpoint for tasks, runs them one at a time via
L<System::Tasks>, and uploads the output. The job types of its own,
sneck_fetch, api_key_update, and cmdb_push, are
L<System::Tasks::Type::sneck_fetch> and the like. An inventory task's
output is the report from L</collect_inventory>, as the endpoint takes
it. keyring_update and
agent_update are run by the agent itself, see L</install_keyring> and
L</update_agent>.

While a task runs, the endpoint is still polled every poll interval to
check if the job was canceled.

Results are kept in C<$base_dir/outbox/$task_id/> until they are
uploaded, so they survive the endpoint being unreachable or the agent
restarting.

If the job asks for it, the output is also streamed to the endpoint
over a WebSocket while the task runs, via
L<Monitoring::Sneck::DangerNoodle::Agent::Stream>. That is best effort,
and the upload when the task finishes is what counts.

Mojo is made to use its own poll based reactor, as EV reaps every child
process itself, which breaks L<System::Tasks>.

=head1 FILES

- $base_dir/agent.json :: The state, written by register. Holds the API
key, so it is mode 0600.

- $base_dir/tmp/ :: Temp dirs for running tasks.

- $base_dir/outbox/ :: Results waiting to be uploaded.

- $base_dir/inventory.json :: The last inventory collected, as the
canonical JSON sent, whether or not it was sent. Mode 0600.

- $base_dir/inventory.status.json :: The hash and time of the last
inventory sent. The hash is from L</inventory_hash>, which leaves out
the dynamic ARP, NDP, and bridge forwarding entries, so it is the
SHA-256 of C<inventory.json> as it was then, less those.

- $base_dir/sneck.json :: The hash and time of the last sneck results
sent.

- $base_dir/signed_jobs.json :: The IDs of signed jobs already run, kept
until their window ends, so they can not be replayed.

- $base_dir/keyring.json :: The keys from the last keyring_update job. See
L</KEYRINGS>.

- $base_dir/cron_runs.json :: When each signed cron last ran here, and
the job it ran. See L</SIGNED CRONS>.

- $base_dir/template_runs.json :: When each signed template last ran
here, and the jobs it ran. See L</SIGNED TEMPLATES>.

- $base_dir/cmdb/ :: The instance's CMDB config, from cmdb_push tasks,
unless C<cmdb_dir> says otherwise. See
L<Monitoring::Sneck::DangerNoodle::Agent::CMDB>.

The default base dir is C</var/db/dangernoodle_agent>.

=head1 STATE

C<agent.json> has the keys below. All but the keys may be edited by
hand while the agent is stopped.

- endpoint :: The endpoint URL, such as C<https://dn.example.org:5443>.

- slug, group, instance :: The names of this instance.

- api_key :: The API key.

- api_key_new :: A new key from a api_key_update task that the endpoint
has not yet confirmed.

- allow_http :: If true, a http endpoint is allowed.

- ca_file :: Optional CA file for verifying the endpoint.

- tls_insecure :: If true, the endpoint's TLS cert is not verified.

- hostname :: Hostname to report. Defaults to the system hostname.

- base_dir_mode :: The base dir's mode, as a octal string, set each time
the agent starts. The owner must have rwx, and the group and others may
not write. Only the dir changes. What is in it keeps its own mode, so
this mostly matters for reaching C<cmdb/>. Default :: 0700

- base_dir_group :: The base dir's group, a name or GID, set each time
the agent starts. Default :: the group the agent runs as

- sneck_cache :: The sneck cache for sneck_fetch. Default ::
/var/cache/sneck.cache

- ansible_playbook :: The ansible-playbook command. Default ::
ansible-playbook

- inventory :: If false, inventory is not pushed. It can still be
collected via a inventory job. Default :: true

- inventory_interval :: Seconds between collecting inventory.
Default :: 21600

- inventory_resend :: Seconds after which inventory is sent even if it
has not changed. Default :: 86400

- stream :: If false, output is never streamed, even for jobs asking for
it. Default :: true

- job_types :: Array of the only job types to run, from sneck_fetch,
api_key_update, inventory, shell, ansible, script, keyring_update,
package_upgrade, package, service, repo, package_config, files_deploy,
repo_config, multi, ensure, reboot, cmdb_push, agent_update, and each config unit's,
such as kernel_config, see
L<System::Tasks::UnitConfig/units>. A multi or
ensure task also needs the types of each of its steps. Tasks of other
types are reported as errored without running. Unset runs every type.
Default :: undef

- inventory_skip :: Array of the paths of System::InvAndConf not to
report, for the host or its OSLVMs, a area, such as C<packages>, or a
part of one, such as C<host.fru> or C<network.arp>, see
L<System::InvAndConf/collect>. Each area's docs list its parts.
Default :: none

- inventory_oslvms :: Array of the paths also reported from inside
jails and containers, such as C<users>, C<services>, or
C<network.listening>, see L<System::InvAndConf/OSLVMs>, or empty for
none. Each is a command run in every jail or container for every part.
Default :: C<["packages", "storage.mounts", "locale"]>

- inventory_options :: Hash of areas to hashes of their options, those
of a part under its key, given to L<System::InvAndConf/collect>, for
the host and inside OSLVMs alike. Each area's docs say what it takes.
Default :: none

    "inventory_options": {
      "storage":  { "zfs": { "ignore": ["zroot/iocage/**"] } },
      "kernel":   { "sysctls": { "globs": ["net.inet.tcp.*", "vm.**"] } },
      "services": { "vars_hide": ["*pass*", "*secret*"] }
    }

The settings these replaced, such as C<inventory_fru> and
C<inventory_zfs_ignore>, are no longer taken. With one set, inventory is
not collected, and why is logged, saying what to set instead, see
C<%REMOVED_INVENTORY_SETTINGS>.

- inventory_areas :: If false, the areas of other distros installed,
such as a System-InvAndConf-Poudriere, are not reported, see
L<Monitoring::Sneck::DangerNoodle::Agent::Inventory/add_areas>.
Default :: true

- inventory_unit_drift :: If false, the drift of the config units of
areas from other distros is not worked out, see
L<Monitoring::Sneck::DangerNoodle::Agent::Inventory/add_unit_drift>.
Default :: true

- inventory_ssh_host_keys :: If false, the SSH host key fingerprints are
not reported. Default :: true

- inventory_trust :: If false, the keys trusted for signed jobs, from
C<allowed_signers> and the keyring, and the agent's own settings are not
reported. Default :: true

- file_paths :: Array of globs, the only paths files_deploy tasks may
write or delete, such as C<["/usr/local/etc/nginx/**", "/etc/motd"]>.
C<*> matches within a part of a path, C<?> one character, and C<**> any
number of parts. The files under them are also reported as
C<managed_files>. Unset or empty refuses every file. See
L<System::Tasks::Type::files_deploy>. Default :: none

- cmdb_dir :: Where cmdb_push tasks keep the instance's CMDB config,
C<cmdb.json>, C<cmdb.yaml>, C<cmdb.toml>, and C<cmdb.sh>, for checks and
scripts on the host, and for the inventory to see what C<services> sets.
See L<Monitoring::Sneck::DangerNoodle::Agent::CMDB>. Default ::
C<$base_dir/cmdb>

- cmdb_group :: The group its files are owned by, a name or GID, so a
check running as it can read them. Default :: the group the agent runs
as

- cmdb_mode :: The mode of its files, as a octal string, the dir getting
search where they are readable. The group and others may not write.
The dir's mode and group are only set on C<$base_dir/cmdb>, or a
C<cmdb_dir> the agent makes, never on one that was there. Default ::
0640

- cmdb_pull :: If true, the CMDB config is pulled via polls, fetched on
the first poll after the server has a new one, instead of waiting for
cmdb_push tasks. Off as well when C<job_types> or, with signing enforced,
C<unsigned_job_types> leave out cmdb_push. See L</cmdb_pull>.
Default :: true

- file_checks :: If true, files_deploy tasks may run the C<check>
command of a file, such as C<nginx -t -c %s>, before putting it in
place. Otherwise a file with one is refused. Default :: false

- vuln_unfixed :: If true, Debian and Arch vulnerabilities without a fix
out are reported too. Default :: false

- trivy :: C<auto> to scan with Trivy if installed, or false. See
L<System::InvAndConf::Packages::Inventory::Security::scanners::Trivy>.
Default :: auto

- trivy_os :: If true, Trivy checks OS packages too, merged with the
native tool by CVE. Default :: false

- trivy_interval :: Seconds between Trivy scans. Default :: 86400

- trivy_timeout :: Seconds a Trivy scan may take. Default :: 1800

- trivy_skip_dirs :: Array of dirs Trivy does not scan. Default ::
[ "/proc", "/sys", "/dev", "/run", "/tmp", "/var/tmp" ]

- trivy_server :: URL of a C<trivy server> to use. Default :: undef

- trivy_db_repository :: Where Trivy gets its database from.
Default :: undef

- sneck :: If false, sneck results are not pushed. They can still be
fetched via a sneck_fetch job. Default :: true

- sneck_interval :: Seconds between looking at the sneck cache for
changes. Default :: 300

- sneck_resend :: Seconds after which sneck results are sent even if
they have not changed. Default :: 86400

- sneck_stale :: Seconds since the sneck cache was last modified after
which it is not sent, as sneck has likely stopped. Default :: 3600

- allowed_signers :: A OpenSSH allowed signers file. If set, jobs must be
signed by keys in it. See L</SIGNED JOBS>. Default :: undef

- required_signatures :: How many different principals in
C<allowed_signers> must have signed a job. Default :: 1

- unsigned_job_types :: Job types run without a signature.
Default :: [ "inventory", "sneck_fetch", "cmdb_push" ]

- signing_name :: The full name signed jobs must target, set the first
time the server moves the instance while C<allowed_signers> is set. See
L</SIGNED JOBS>.

=head1 API KEY CHANGES

For a api_key_update task, the new key is saved as C<api_key_new>
before the result is uploaded. Requests try C<api_key_new> first and
fall back to C<api_key> on a 401, and so does streaming task output.
The new key replaces the old one only once a 2xx reply comes back with
C<X-DangerNoodle-Name> naming the agent, which DangerNoodle sends once a
request passes auth. So a lost reply, or an error from a proxy in front
of the endpoint, such as a 502 while it is down, can't lock the agent
out.

=head1 SIGNED JOBS

With C<allowed_signers> set, a task of a job type not in
C<unsigned_job_types> only runs if its job was signed by at least
C<required_signatures> different principals in that file. The job must
also target this instance, be within its time window, and not have run
here before. Anything else is reported as errored, saying why. See
L<Monitoring::Sneck::DangerNoodle::Agent::Signing>. This needs
C<ssh-keygen> from OpenSSH 8.2 or newer.

The file is the usual OpenSSH allowed signers format, read by
C<ssh-keygen -Y verify>. Limiting keys to the C<dangernoodle-job>
namespace keeps them from vouching for anything else...

    jdoe namespaces="dangernoodle-job" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI... jdoe@laptop

Trust only ever comes from this file, never from the server, so adding
or revoking a key means editing it. C<valid-before> on a entry makes a
key stop counting at that time.

What runs is what was signed. Secret values and CMDB configs are filled
in by the server, so the payload pins them as salted hashes made when
the job was created. Each value the server sends must match its hash,
and anything not pinned is ignored, so a secret or config changed since
is refused.

The server can move a instance, which renames the agent. As that would
let it rename the agent to whatever a signed job targets, the first move
while C<allowed_signers> is set keeps the old name as C<signing_name>,
and signed jobs must keep targeting that. After a move made on purpose,
set C<signing_name> to the new name, or remove it, while the agent is
stopped.

The default unsigned job types are inventory and sneck_fetch, which only
send data to the server, and cmdb_push, which only keeps the CMDB config
for reading, see L<Monitoring::Sneck::DangerNoodle::Agent::CMDB>. Take
cmdb_push out to have its files only come from signed jobs, though the
server does not sign them, so none would run.

=head1 SIGNED CRONS

A job a signed cron made comes with the cron's payload and signatures,
and runs if they pass, without the job itself being signed. The cron's
signatures are counted the same way, and then the agent checks...

- It matches the cron's target patterns itself: its slug, primary
group, and instance from its name, or C<signing_name>, and its OS, OS
release, and kernel, found the same way as for the inventory.

- The cron's signature has not run out, if it was given one.

- The job is newer than the last one the cron ran here, and that was at
least the cron's C<min_interval> ago, less the smaller of five minutes
and a tenth of it, so the server can not run it more often than it was
signed for.

- The secrets it fills in match what the cron pinned.

It runs the job type and details the cron was signed with. A job from a
cron that fails these may still run if the job was signed by hand.
keyring_update jobs never come from a cron's signature.

=head1 SIGNED TEMPLATES

A job made from a signed template comes with the template's
payload and signatures, and runs if they pass, without the job itself
being signed. The checks are those for crons above, with the template's
C<min_interval> only checked if it is not 0, and its signature always
having a C<not_after>. Instead of being newer than the last run here, the job
must not be one of the last 1000 of the template run here, nor older
than all of them, as chain links may run out of order. See
L<Monitoring::Sneck::DangerNoodle::Agent::Signing/record_template_run>.

It runs the job type and details the template was signed with, adding
C<dry_run> if the job asks for one and it is a package, service, repo,
or multi job, as that does less, and with the smaller of the job's run
timeout and the template's, if it signed one. A job that fails these may
still run if it was signed by hand. keyring_update, package_config,
files_deploy, repo_config, and ensure jobs, each config unit's, such as
kernel_config, see L<System::Tasks::UnitConfig/units>,
and multi jobs with a step of those, never come from a template's
signature, as what they get is filled in at pickup.

=head1 KEYRINGS

A keyring_update job hands the agent the signing keys from the server's
key table. Its job is signed and checked like any other, so the people
who may sign jobs decide which keys get added. Once installed, the keys
count when checking signatures alongside those in C<allowed_signers>,
each under its user name, with its C<valid_before> if it has one.

The job ID is the keyring's serial. A keyring is only taken if it is
newer than the one installed, so the server can not hand out a old one
again. If the job gave a C<not_after>, the keyring's keys stop counting
then. Keyrings are only taken with C<allowed_signers> set, as that is
where trust starts, and keyring_update may not be in
C<unsigned_job_types>.

The keyring is kept in C<$base_dir/keyring.json>, and the agent sends
which job it came from and when it runs out with each poll, so the
server can show agents that are behind.

=head1 METHODS

=head2 new

Loads the state. Dies if it can not be read or is incomplete, or its
signing settings are bad.

- base_dir :: The base dir. Default :: /var/db/dangernoodle_agent

=cut

# The inventory settings that are gone, each to what to set instead, so
# one still set is refused by push_inventory rather than quietly doing
# nothing, as something turned off would then be reported again.
our %REMOVED_INVENTORY_SETTINGS = (
	inventory_areas_skip         => 'add the keys of the areas to inventory_skip',
	inventory_arp                => 'add "network.arp" to inventory_skip',
	inventory_audit              => 'add "audit" to inventory_skip',
	inventory_bmc                => 'add "bmc" to inventory_skip',
	inventory_boot               => 'add "boot" to inventory_skip',
	inventory_bridge_fdb         => 'add "network.bridge_fdb" to inventory_skip',
	inventory_bridge_fdb_skip    => 'set skip of bridge_fdb of network in inventory_options',
	inventory_certificate_paths  => 'set paths of certificates of tls in inventory_options',
	inventory_certificates       => 'add "tls.certificates" to inventory_skip',
	inventory_dhcp_server        => 'add "network.dhcp_server" to inventory_skip',
	inventory_exposure           => 'add "packages.running" to inventory_skip',
	inventory_exposure_libraries => 'set libraries of running of packages in inventory_options',
	inventory_exposure_oslvms    =>
		'list what is collected inside OSLVMs in inventory_oslvms, without "packages.running"',
	inventory_firmware          => 'add "firmware" to inventory_skip',
	inventory_fru               => 'add "host.fru" to inventory_skip',
	inventory_kernel            => 'add "kernel" to inventory_skip',
	inventory_language_modules  => 'add "packages.language_modules" to inventory_skip',
	inventory_listening         => 'add "network.listening" to inventory_skip',
	inventory_locale            => 'add "locale" to inventory_skip',
	inventory_locales           => 'add "locale.available" to inventory_skip',
	inventory_logging           => 'add "logging" to inventory_skip',
	inventory_mounts            => 'add "storage.mounts" to inventory_skip',
	inventory_oslvm_listening   => 'add "network.listening" to inventory_oslvms',
	inventory_oslvm_services    => 'add "services" to inventory_oslvms',
	inventory_oslvm_users       => 'add "users" to inventory_oslvms',
	inventory_packages          => 'add "packages" to inventory_skip',
	inventory_resolver          => 'add "network.resolver" to inventory_skip',
	inventory_resource_limits   => 'add "services.resource_limits" to inventory_skip',
	inventory_service_vars      => 'set vars of services in inventory_options',
	inventory_service_vars_hide => 'set vars_hide of services in inventory_options',
	inventory_services          => 'add "services" to inventory_skip',
	inventory_shares            => 'add "shares" to inventory_skip',
	inventory_stale             => 'add "services.stale_processes" to inventory_skip',
	inventory_stale_ignore      => 'set ignore of stale_processes of services in inventory_options',
	inventory_sysctl            => 'set globs of sysctls of kernel in inventory_options',
	inventory_time              => 'add "time" to inventory_skip',
	inventory_ups               => 'add "power" to inventory_skip',
	inventory_users             => 'add "users" to inventory_skip',
	inventory_wireless          => 'add "network.wireless" to inventory_skip',
	inventory_wireless_seen     => 'set seen of wireless of network in inventory_options',
	inventory_zfs               => 'add "storage.zfs" to inventory_skip',
	inventory_zfs_ignore        => 'set ignore of zfs of storage in inventory_options',
);

our $DEFAULT_BASE_DIR = '/var/db/dangernoodle_agent';

sub new {
	my ( $class, %opts ) = @_;

	my $self = {
		base_dir      => $opts{base_dir} // $DEFAULT_BASE_DIR,
		poll_interval => 60,
		stop          => 0,
	};
	bless $self;

	$self->{state_file} = File::Spec->catfile( $self->{base_dir}, 'agent.json' );
	$self->{state}      = load_state( $self->{state_file} );

	foreach my $required (qw(endpoint slug group instance api_key)) {
		if ( !defined( $self->{state}{$required} ) || $self->{state}{$required} eq '' ) {
			die( '"' . $required . '" missing from ' . $self->{state_file} );
		}
	}
	check_endpoint( $self->{state}{endpoint}, $self->{state}{allow_http} );
	check_job_types( $self->{state}{job_types} );
	check_signing( $self->{state} );
	_base_dir_perms( $self->{base_dir}, $self->{state}{base_dir_mode}, $self->{state}{base_dir_group} );
	System::Tasks::Type::files_deploy::check_file_paths( $self->{state}{file_paths} );

	$self->{ua} = _user_agent( $self->{state}{ca_file}, $self->{state}{tls_insecure} );

	# Where it was run from, before anything changes the cwd, for
	# agent_update tasks.
	$self->{program} = abs_path($PROGRAM_NAME);
	if ( fatpacked() && defined( $self->{program} ) && -f $self->{program} ) {
		$self->{build_sha256} = Digest::SHA->new(256)->addfile( $self->{program} )->hexdigest;
	}

	# Without cmdb_dir set, the CMDB dir is the agent's own, under base_dir,
	# so its mode and group are kept in step with cmdb_mode and cmdb_group.
	$self->{cmdb_own_dir} = 0;
	if ( !defined( $self->{state}{cmdb_dir} ) ) {
		$self->{cmdb_own_dir} = 1;
	}

	$self->{tasks} = System::Tasks->new(
		tmp_dir          => File::Spec->catdir( $self->{base_dir}, 'tmp' ),
		sneck_cache      => $self->{state}{sneck_cache},
		ansible_playbook => $self->{state}{ansible_playbook},
		file_paths       => $self->{state}{file_paths},
		file_checks      => $self->{state}{file_checks},
		rollback_dir     => File::Spec->catdir( $self->{base_dir}, 'rollback' ),
		cmdb_dir         => $self->cmdb_dir,
		cmdb_group       => $self->{state}{cmdb_group},
		cmdb_mode        => $self->{state}{cmdb_mode},
		cmdb_own_dir     => $self->{cmdb_own_dir},
	);

	return $self;
} ## end sub new

=head2 register

Class method. Registers with the endpoint and writes the state file.
Dies on failure. Returns the state hash ref.

- base_dir :: The base dir. Default :: /var/db/dangernoodle_agent

- endpoint :: Required. The endpoint URL.

- registration_key :: Required. The registration key.

- slug, group, instance :: Required. The names to register as.

- api_key :: The API key to use. Generated if not given. Must be at
least 32 characters.

- allow_http :: Must be true for a http endpoint.

- reregister :: Replace a existing instance and state file.

- hostname :: Hostname to report.

- ca_file :: CA file for verifying the endpoint.

- tls_insecure :: If true, the endpoint's TLS cert is not verified.

- sneck_cache :: The sneck cache for sneck_fetch.

- job_types :: Optional array ref of the only job types to run. See
L</check_job_types>.

- base_dir_mode, base_dir_group :: The base dir's mode and group. See
L</STATE>.

=cut

sub register {
	my ( $class, %opts ) = @_;

	foreach my $required (qw(endpoint registration_key slug group instance)) {
		if ( !defined( $opts{$required} ) || $opts{$required} eq '' ) {
			die( '"' . $required . '" not specified' . "\n" );
		}
	}
	foreach my $name (qw(slug group instance)) {
		if ( !valid_name( $opts{$name} ) ) {
			die( '"' . $opts{$name} . '" is not a valid ' . $name . ' name' . "\n" );
		}
	}
	check_endpoint( $opts{endpoint}, $opts{allow_http} );
	check_job_types( $opts{job_types} );

	my $api_key = $opts{api_key} // System::Tasks::Type::api_key_update::generate_key();
	if ( length($api_key) < 32 ) {
		die( 'the API key must be at least 32 characters' . "\n" );
	}

	my $base_dir   = $opts{base_dir} // $DEFAULT_BASE_DIR;
	my $state_file = File::Spec->catfile( $base_dir, 'agent.json' );
	if ( -e $state_file && !$opts{reregister} ) {
		die( $state_file . ' already exists, use reregister to replace it' . "\n" );
	}
	_base_dir_perms( $base_dir, $opts{base_dir_mode}, $opts{base_dir_group} );

	my $endpoint = $opts{endpoint};
	$endpoint =~ s/\/+\z//;
	my $hostname   = $opts{hostname} // hostname();
	my $reregister = JSON::false();
	if ( $opts{reregister} ) {
		$reregister = JSON::true();
	}

	my $user_agent   = _user_agent( $opts{ca_file}, $opts{tls_insecure} );
	my $register_url = $endpoint . '/api/v1/register';
	my $transaction  = $user_agent->post(
		$register_url,
		json => {
			registration_key => $opts{registration_key},
			slug             => $opts{slug},
			group            => $opts{group},
			instance         => $opts{instance},
			api_key          => $api_key,
			hostname         => $hostname,
			reregister       => $reregister,
		}
	);
	my $response = $transaction->result;
	if ( !$response->is_success ) {
		my $error = eval { $response->json->{error} } // $response->message;
		die( 'registration failed: ' . $response->code . ' ' . $error . "\n" );
	}

	my %state = (
		endpoint   => $endpoint,
		slug       => $opts{slug},
		group      => $opts{group},
		instance   => $opts{instance},
		api_key    => $api_key,
		allow_http => JSON::false(),
	);
	if ( $opts{allow_http} ) {
		$state{allow_http} = JSON::true();
	}
	if ( $opts{tls_insecure} ) {
		$state{tls_insecure} = JSON::true();
	}
	foreach my $optional (qw(ca_file sneck_cache hostname job_types base_dir_mode base_dir_group)) {
		$state{$optional} = $opts{$optional} if defined( $opts{$optional} );
	}

	save_state( $state_file, \%state );

	return \%state;
} ## end sub register

=head2 full_name

Returns C<$slug:$group:$instance>.

=cut

sub full_name {
	my ($self) = @_;

	my $state = $self->{state};

	return join( ':', $state->{slug}, $state->{group}, $state->{instance} );
}

=head2 agent_state

Returns the state hash ref.

=cut

sub agent_state {
	my ($self) = @_;

	return $self->{state};
}

=head2 cmdb_dir

Returns where the instance's CMDB config is kept, C<cmdb_dir> from the
state, else C<$base_dir/cmdb>.

    my $dir = $agent->cmdb_dir;    # '/var/db/dangernoodle_agent/cmdb'

=cut

sub cmdb_dir {
	my ($self) = @_;

	return $self->{state}{cmdb_dir} // File::Spec->catdir( $self->{base_dir}, 'cmdb' );
}

=head2 outbox

Returns a array ref of task IDs with results waiting to be uploaded.

=cut

sub outbox {
	my ($self) = @_;

	my $dir = File::Spec->catdir( $self->{base_dir}, 'outbox' );
	my $outbox_handle;
	if ( !opendir( $outbox_handle, $dir ) ) {
		return [];
	}
	my @numeric_entries;
	foreach my $entry ( readdir($outbox_handle) ) {
		if ( $entry =~ /\A[0-9]+\z/ ) {
			push( @numeric_entries, $entry );
		}
	}
	closedir($outbox_handle);
	my @task_ids = sort { $a <=> $b } @numeric_entries;

	return \@task_ids;
} ## end sub outbox

=head2 run

Runs until sent TERM or INT. On TERM or INT while a task is running, the
task is killed and reported as errored.

=cut

sub run {
	my ($self) = @_;

	local $SIG{TERM} = sub { $self->{stop} = 1 };
	local $SIG{INT}  = sub { $self->{stop} = 1 };

	_log( 'starting as ' . $self->full_name . ' against ' . $self->{state}{endpoint} );

	while ( !$self->{stop} ) {
		eval { $self->once; };
		if ($EVAL_ERROR) {
			_log( 'error: ' . $EVAL_ERROR );
		}

		my $wake = time + $self->{poll_interval};
		while ( !$self->{stop} && time < $wake ) {
			sleep(1);
		}
	} ## end while ( !$self->{stop} )

	_log('stopping');

	return;
} ## end sub run

=head2 once

Rolls back tasks left unconfirmed, see L</recover_rollbacks>, uploads
waiting results, pushes inventory and sneck results if due, polls,
pulls the CMDB config if the poll says it changed, see L</pull_cmdb>,
and runs any tasks that are ready.
After a reboot task, no more are run until the host has rebooted, or
for C<$REBOOT_GRACE> seconds, 600, past its delay if it never does.
Returns the number of tasks run.

=cut

sub once {
	my ($self) = @_;

	$self->recover_rollbacks;
	# A agent_update rolled back, so exit for init to start the old one.
	return 0 if $self->{stop};
	$self->flush_outbox;

	eval { $self->push_inventory; };
	if ($EVAL_ERROR) {
		_log( 'inventory push failed: ' . $EVAL_ERROR );
	}

	eval { $self->push_sneck; };
	if ($EVAL_ERROR) {
		_log( 'sneck push failed: ' . $EVAL_ERROR );
	}

	my $poll = $self->poll;

	eval { $self->pull_cmdb( $poll->{cmdb} ); };
	if ($EVAL_ERROR) {
		_log( 'CMDB pull failed: ' . $EVAL_ERROR );
	}

	my $ran = 0;
	foreach my $task ( @{ $poll->{tasks} // [] } ) {
		last if $self->{stop};
		last if $self->reboot_pending;
		$ran += $self->run_task( $task->{id} );
		$self->flush_outbox;
	}

	return $ran;
} ## end sub once

=head2 recover_rollbacks

Deals with the rollback records of tasks with C<confirm> that the agent
did not see through, as it died, was stopped, or the host rebooted, see
L<System::Tasks/CONFIRM>. One whose
window is still open is confirmed if the endpoint can be reached before
it ends. Any other is rolled back, without its rollback steps, as the
task is gone. What was done is logged. A agent_update task's rollback puts
the old agent back, so the agent stops, for init to start it. Returns the number rolled back.

    $agent->recover_rollbacks;

=cut

sub recover_rollbacks {
	my ($self) = @_;

	require System::Tasks::Confirm;
	my $rollback_dir = File::Spec->catdir( $self->{base_dir}, 'rollback' );
	my $rolled_back  = 0;
	foreach my $record ( System::Tasks::Confirm->records($rollback_dir) ) {
		my $store = eval { System::Tasks::Confirm->load($record) };
		if ( !defined($store) ) {
			_log( 'can not roll back, ' . $EVAL_ERROR . ', moved to ' . $record . '.broken' );
			rename( $record, $record . '.broken' );
			next;
		}
		my $task_id  = $store->task_id;
		my $deadline = $store->deadline;
		if ( defined($deadline) && $deadline > time ) {
			my $confirmed = 0;
			while ( time < $deadline && !$self->{stop} ) {
				if ( $self->reach_endpoint ) {
					$confirmed = 1;
					last;
				}
				my $next_try = time + 5;
				while ( time < $next_try && time < $deadline && !$self->{stop} ) {
					sleep(1);
				}
			} ## end while ( time < $deadline && !$self->{stop} )
			# Stopping again leaves it for next time.
			last if $self->{stop};
			if ($confirmed) {
				$store->discard;
				_log( 'task ' . $task_id . ' confirmed after the agent started again' );
				next;
			}
		} ## end if ( defined($deadline) && $deadline > time)

		_log( 'rolling back task ' . $task_id . ', left unconfirmed' );
		my $output_dir = File::Spec->catdir( $self->{base_dir}, 'tmp', 'rollback-' . $task_id );
		my $rolled     = eval {
			$self->{tasks}->rollback(
				store      => $store,
				output_dir => $output_dir,
				env        => task_env( { id => $task_id } )
			);
		};
		my $error = $EVAL_ERROR;
		foreach my $stream (qw(stdout stderr)) {
			my $output = read_file( File::Spec->catfile( $output_dir, $stream ), err_mode => 'quiet' ) // '';
			foreach my $line ( split( /\n/, $output ) ) {
				next if $line eq '';
				_log( 'task ' . $task_id . ' rollback: ' . $line );
			}
		}
		remove_tree($output_dir);
		if ( !defined($rolled) ) {
			_log( 'rollback of task ' . $task_id . ' failed: ' . $error );
			next;
		}
		$rolled_back++;
		if ( $store->restart ) {
			_log( 'task ' . $task_id . ' put the old agent back, exiting so init starts it' );
			$self->{stop} = 1;
			last;
		}
	} ## end foreach my $record ( System::Tasks::Confirm->records...)

	return $rolled_back;
} ## end sub recover_rollbacks

=head2 reach_endpoint

Polls the endpoint on a new connection, rather than one kept alive, as a
stateful firewall lets existing connections through after its rules
change. Used to confirm tasks with C<confirm>. Returns 1 if the poll
worked, else 0.

    my $reached = $agent->reach_endpoint;

=cut

sub reach_endpoint {
	my ($self) = @_;

	my $kept_alive = $self->{ua};
	$self->{ua} = _user_agent( $self->{state}{ca_file}, $self->{state}{tls_insecure} );
	$self->{ua}->connect_timeout(10);
	$self->{ua}->request_timeout(20);
	my $poll = eval { $self->poll };
	$self->{ua} = $kept_alive;

	if ( defined($poll) ) {
		return 1;
	}

	return 0;
} ## end sub reach_endpoint

=head2 collect_inventory

Returns the inventory report, from
L<Monitoring::Sneck::DangerNoodle::Agent::Inventory/collect> with the
inventory settings of C<agent.json> and the agent's own state, as sent
to the endpoint. Dies if a removed inventory setting is still set, or
if collecting does.

    my $report = $agent->collect_inventory;

=cut

sub collect_inventory {
	my ($self) = @_;

	my $state = $self->{state};

	my %trivy_opts;
	foreach my $trivy_key (
		qw(vuln_unfixed trivy trivy_os trivy_interval trivy_timeout trivy_skip_dirs trivy_server trivy_db_repository))
	{
		$trivy_opts{$trivy_key} = $state->{$trivy_key};
	}

	my @removed = grep { exists( $state->{$_} ) } sort( keys(%REMOVED_INVENTORY_SETTINGS) );
	if (@removed) {
		die( join( '', map { $_ . ' is no longer a setting, ' . $REMOVED_INVENTORY_SETTINGS{$_} . "\n" } @removed ) );
	}
	my %inventory_opts = (
		skip => $state->{inventory_skip} // [],
		# said even if not set, as the server says why a section is skipped by it
		oslvms        => $state->{inventory_oslvms}     // [@Monitoring::Sneck::DangerNoodle::Agent::Inventory::OSLVMS],
		options       => $state->{inventory_options}    // {},
		areas         => $state->{inventory_areas}      // 1,
		unit_drift    => $state->{inventory_unit_drift} // 1,
		ssh_host_keys => $state->{inventory_ssh_host_keys} // 1,
		trust         => $state->{inventory_trust}         // 1,
		%trivy_opts,
	);

	return Monitoring::Sneck::DangerNoodle::Agent::Inventory::collect(
		%inventory_opts,
		file_paths      => $state->{file_paths} // [],
		base_dir        => $self->{base_dir},
		cmdb_dir        => $self->cmdb_dir,
		allowed_signers => $state->{allowed_signers},
		keyring         => scalar( eval { $self->keyring } ),
		trust_settings  => {
			required_signatures => $state->{required_signatures},
			unsigned_job_types  => $state->{unsigned_job_types},
			job_types           => $state->{job_types},
			file_paths          => $state->{file_paths},
			file_checks         => $state->{file_checks},
			signing_name        => $state->{signing_name},
			inventory           => \%inventory_opts,
		},
	);
} ## end sub collect_inventory

=head2 push_inventory

Collects the inventory and sends it to the endpoint. Does nothing unless
C<inventory_interval> seconds have passed since it last collected, and
only sends if the inventory changed or C<inventory_resend> seconds have
passed since it last sent. Whether it changed goes by L</inventory_hash>,
so dynamic ARP, NDP, and bridge forwarding entries coming and going do
not count, but are
sent whenever the rest is. Returns 1 if sent, otherwise 0. Dies if it
can not be sent.

One that could not be sent is kept and sent again every
C<$INVENTORY_RETRY> seconds, 300 by default, without collecting it
again, until it goes or the next is collected.

Each inventory collected is written to C<$base_dir/inventory.json>,
sent or not, so it is there for whatever else on the host wants it. The
hash and time of the last one sent are kept in
C<$base_dir/inventory.status.json>.

- force :: Collect and send now, ignoring the intervals.

    $agent->push_inventory( force => 1 );

=cut

sub push_inventory {
	my ( $self, %opts ) = @_;

	my $state = $self->{state};
	if ( !$opts{force} ) {
		my $inventory_disabled = defined( $state->{inventory} ) && !$state->{inventory};
		if ($inventory_disabled) {
			return 0;
		}
	}

	my $interval = $state->{inventory_interval} // 21600;
	my $resend   = $state->{inventory_resend}   // 86400;
	my $now      = time;
	my $collect  = 1;
	if ( !$opts{force} && defined( $self->{inventory_collected} ) ) {
		my $since_collected = $now - $self->{inventory_collected};
		if ( $since_collected < $interval ) {
			$collect = 0;
		}
	}

	my $report;
	my $hash;
	if ($collect) {
		$self->{inventory_collected} = $now;
		# A new one replaces any still waiting to be sent.
		delete( $self->{inventory_unsent} );

		$report = $self->collect_inventory;
		$hash   = inventory_hash($report);
		my $report_json    = JSON->new->utf8->canonical(1)->encode($report);
		my $inventory_file = File::Spec->catfile( $self->{base_dir}, 'inventory.json' );
		my $inventory_written
			= write_file( $inventory_file,
				{ binmode => ':raw', atomic => 1, perms => oct('0600'), err_mode => 'quiet' }, $report_json );
		if ( !$inventory_written ) {
			die( 'failed to write ' . $inventory_file . ': ' . $OS_ERROR . "\n" );
		}
	} else {
		# Not time to collect, but one that failed to send may be due a retry.
		my $unsent = $self->{inventory_unsent};
		return 0 if !defined($unsent) || $now < $unsent->{retry_at};
		$report = $unsent->{report};
		$hash   = $unsent->{hash};
	}

	my $sent_file = File::Spec->catfile( $self->{base_dir}, 'inventory.status.json' );
	my $sent      = eval { load_state($sent_file) } // {};
	if ( !$opts{force} && _recently_sent( $sent, $hash, $now, $resend ) ) {
		delete( $self->{inventory_unsent} );
		return 0;
	}

	my $response = eval { $self->_request( '/api/v1/inventory', json => $report ) };
	my $failed;
	if ( !defined($response) ) {
		$failed = $EVAL_ERROR;
		$failed =~ s/\n+\z//;
	} elsif ( !$response->is_success ) {
		$failed = _res_error($response);
	}
	if ( defined($failed) ) {
		$self->{inventory_unsent} = { report => $report, hash => $hash, retry_at => $now + $INVENTORY_RETRY };
		die( 'inventory push failed: ' . $failed . "\n" );
	}
	delete( $self->{inventory_unsent} );
	save_state( $sent_file, { hash => $hash, sent => $now } );

	my $changes = eval { $response->json->{changes} } // {};
	my @summary;
	foreach my $type ( sort( keys( %{$changes} ) ) ) {
		foreach my $what (qw(added changed removed)) {
			push( @summary, $type . ' ' . $what . '=' . $changes->{$type}{$what} ) if $changes->{$type}{$what};
		}
	}
	if ( defined( $summary[0] ) ) {
		_log( 'inventory sent, ' . join( ', ', @summary ) );
	} else {
		_log('inventory sent, no changes');
	}

	return 1;
} ## end sub push_inventory

=head2 push_sneck

Sends the sneck cache to the endpoint, so the check and compliance
results are stored centrally. Does nothing unless C<sneck_interval>
seconds have passed since it last looked, and only sends if the results
changed or C<sneck_resend> seconds have passed since it last sent.

Fields that change on every sneck run without meaning anything, such as
run times and when it ran, are left out when checking for changes.

If the cache has not been modified for C<sneck_stale> seconds, sneck has
likely stopped running, so it is not sent and this is logged. The
endpoint then flags the instance as stale once nothing has arrived for a
while. A missing cache is skipped quietly, as not every agent runs
sneck.

What was last sent is kept in C<$base_dir/sneck.json>. Returns 1 if
sent, otherwise 0. Dies if it can not be read or sent.

- force :: Send now, ignoring the intervals and staleness.

    $agent->push_sneck( force => 1 );

=cut

sub push_sneck {
	my ( $self, %opts ) = @_;

	my $state = $self->{state};
	if ( !$opts{force} ) {
		my $sneck_disabled = defined( $state->{sneck} ) && !$state->{sneck};
		if ($sneck_disabled) {
			return 0;
		}
	}

	my $interval = $state->{sneck_interval} // 300;
	my $resend   = $state->{sneck_resend}   // 86400;
	my $stale    = $state->{sneck_stale}    // 3600;
	my $now      = time;
	if ( !$opts{force} && defined( $self->{sneck_checked} ) ) {
		my $since_checked = $now - $self->{sneck_checked};
		if ( $since_checked < $interval ) {
			return 0;
		}
	}
	$self->{sneck_checked} = $now;

	my $cache_file = $state->{sneck_cache} // '/var/cache/sneck.cache';
	my @cache_stat = stat($cache_file);
	my $mtime      = $cache_stat[9];
	if ( !defined($mtime) ) {
		die( 'no sneck cache at ' . $cache_file . "\n" ) if $opts{force};
		return 0;
	}
	if ( !$opts{force} && $now - $mtime > $stale ) {
		if ( ( $self->{sneck_stale_logged} // 0 ) != $mtime ) {
			_log(     'sneck cache '
					. $cache_file
					. ' last updated '
					. ( $now - $mtime )
					. ' seconds ago, not sending it until sneck updates it again' );
			$self->{sneck_stale_logged} = $mtime;
		}
		return 0;
	} ## end if ( !$opts{force} && $now - $mtime > $stale)

	my $cache = load_state($cache_file);
	my $hash  = sneck_hash($cache);

	my $sent_file = File::Spec->catfile( $self->{base_dir}, 'sneck.json' );
	my $sent      = eval { load_state($sent_file) } // {};
	if ( !$opts{force} && _recently_sent( $sent, $hash, $now, $resend ) ) {
		return 0;
	}

	my $response = $self->_request( '/api/v1/sneck', json => $cache );
	if ( !$response->is_success ) {
		die( 'sneck push failed: ' . _res_error($response) . "\n" );
	}
	save_state( $sent_file, { hash => $hash, sent => $now } );

	my $changes = eval { $response->json->{changes} } // {};
	my @summary;
	foreach my $type ( sort( keys( %{$changes} ) ) ) {
		foreach my $what (qw(added changed removed)) {
			push( @summary, $type . ' ' . $what . '=' . $changes->{$type}{$what} ) if $changes->{$type}{$what};
		}
	}
	if ( defined( $summary[0] ) ) {
		_log( 'sneck results sent, ' . join( ', ', @summary ) );
	} else {
		_log('sneck results sent, no changes');
	}

	return 1;
} ## end sub push_sneck

=head2 poll

Polls the endpoint, sending the hostname and agent version, when it last
booted, the job types it allows if limited, its keyring, whether it
enforces signing and how many signatures it needs, and if it pulls its
CMDB config, see L</cmdb_pull>, C<cmdb>, a hash of the C<revision> it
has, or null for none. Returns the decoded response. Dies on failure.
Updates the poll interval from the response.

If the instance was moved on the server, the response has C<name>, a
hash of the new C<slug>, C<group>, and C<instance>, which replace the
ones in the state file.

=cut

sub poll {
	my ($self) = @_;

	my %sent = (
		hostname     => $self->{state}{hostname} // hostname(),
		version      => $VERSION,
		job_types    => $self->{state}{job_types},
		keyring      => $self->keyring_status,
		boot_time    => $self->boot_time,
		fatpacked    => fatpacked() ? JSON::true() : JSON::false(),
		build_sha256 => $self->build_sha256,
		signing      => {
			enforced => $self->signing_enforced,
			required => $self->{state}{required_signatures} // 1,
		},
	);
	if ( $self->cmdb_pull ) {
		require Monitoring::Sneck::DangerNoodle::Agent::CMDB;
		my $meta = Monitoring::Sneck::DangerNoodle::Agent::CMDB::meta( $self->cmdb_dir ) // {};
		$sent{cmdb} = { revision => $meta->{revision} };
	}
	my $response = $self->_request( '/api/v1/poll', json => \%sent );
	if ( !$response->is_success ) {
		die( 'poll failed: ' . _res_error($response) . "\n" );
	}

	my $poll = $response->json;
	if ( defined( $poll->{poll_interval} ) && $poll->{poll_interval} =~ /\A[1-9][0-9]*\z/ ) {
		$self->{poll_interval} = $poll->{poll_interval};
	}
	if ( ref( $poll->{name} ) eq 'HASH' ) {
		$self->_rename( $poll->{name} );
	}

	return $poll;
} ## end sub poll

=head2 cmdb_pull

Returns 1 if the agent pulls its CMDB config via polls, else 0. It does
unless C<cmdb_pull> is false in the state, C<job_types> leaves out
cmdb_push, or signing is enforced and C<unsigned_job_types> leaves it
out, as pulling hands out the same as a cmdb_push task. When it does not,
the server makes it cmdb_push jobs instead.

    $agent->cmdb_pull;    # 1

=cut

sub cmdb_pull {
	my ($self) = @_;

	return 0 if defined( $self->{state}{cmdb_pull} ) && !$self->{state}{cmdb_pull};
	return 0 if !$self->job_type_allowed('cmdb_push');
	return 0 if $self->needs_signature('cmdb_push');

	return 1;
}

=head2 pull_cmdb

Brings the CMDB config in C<cmdb_dir> to what a poll said it should be.
Takes the poll response's C<cmdb>, a hash of C<revision>, that of the
instance's system's config, or undef for none. Does nothing if it is
not a hash or the stored revision is the same. With a revision, the
config is fetched from C</api/v1/cmdb> and stored, see
L<Monitoring::Sneck::DangerNoodle::Agent::CMDB/store>. Without one, the
stored copy is removed. Returns 1 if it changed, else 0. Dies if the
fetch or store fails.

    $agent->pull_cmdb( $poll->{cmdb} );

=cut

sub pull_cmdb {
	my ( $self, $cmdb ) = @_;

	return 0 if ref($cmdb) ne 'HASH';
	require Monitoring::Sneck::DangerNoodle::Agent::CMDB;
	my $dir    = $self->cmdb_dir;
	my $meta   = Monitoring::Sneck::DangerNoodle::Agent::CMDB::meta($dir) // {};
	my $wanted = $cmdb->{revision};
	return 0 if ( $wanted // '' ) eq ( $meta->{revision} // '' );

	my $details = { remove => 1 };
	if ( defined($wanted) ) {
		my $response = $self->_request( '/api/v1/cmdb', json => {} );
		if ( !$response->is_success ) {
			die( 'fetch failed: ' . _res_error($response) . "\n" );
		}
		$details = $response->json;
	}
	Monitoring::Sneck::DangerNoodle::Agent::CMDB::store(
		dir     => $dir,
		details => $details,
		group   => $self->{state}{cmdb_group},
		mode    => $self->{state}{cmdb_mode},
		own_dir => $self->{cmdb_own_dir},
	);
	if ( $details->{remove} ) {
		_log( 'CMDB config removed from ' . $dir );
	} else {
		_log( 'CMDB config ' . ( $details->{revision} // '' ) . ' stored in ' . $dir );
	}

	return 1;
} ## end sub pull_cmdb

=head2 boot_time

Returns when the host last booted, as seconds since the epoch, or undef
if it can not tell. Read from C<btime> in C</proc/stat> on Linux, else
the C<kern.boottime> sysctl, and kept for the life of the agent, as it
only changes with a reboot.

    my $booted = $agent->boot_time;

=cut

sub boot_time {
	my ($self) = @_;

	return $self->{boot_time} if defined( $self->{boot_time} );

	my $proc_stat = read_file( '/proc/stat', err_mode => 'quiet' );
	my $kern_boottime;
	if ( !defined($proc_stat) ) {
		require System::InvAndConf::Sysctl;
		$kern_boottime = System::InvAndConf::Sysctl::sysctl('kern.boottime');
	}
	$self->{boot_time} = parse_boot_time( proc_stat => $proc_stat, kern_boottime => $kern_boottime );

	return $self->{boot_time};
} ## end sub boot_time

=head2 parse_boot_time

Gets the boot time, seconds since the epoch, from either of...

- proc_stat :: The contents of C</proc/stat>, its C<btime> line.

- kern_boottime :: The C<kern.boottime> sysctl, such as
C<{ sec = 1800000000, usec = 0 } Fri Jan 15 08:00:00 2027>.

Returns undef if neither has it.

    parse_boot_time( proc_stat => "cpu  1 2 3\nbtime 1800000000\n" );    # 1800000000

=cut

sub parse_boot_time {
	my (%opts) = @_;

	if ( defined( $opts{proc_stat} ) && $opts{proc_stat} =~ /^btime\s+([1-9][0-9]*)\s*$/m ) {
		return $1 + 0;
	}
	if ( defined( $opts{kern_boottime} ) && $opts{kern_boottime} =~ /\bsec\s*=\s*([1-9][0-9]*)/ ) {
		return $1 + 0;
	}

	return undef;
} ## end sub parse_boot_time

=head2 reboot_pending

Returns true if a reboot task was run and the host should be going down,
so no other task should be started. That lasts until the reboot task's
delay plus C<$REBOOT_GRACE> seconds has passed, in case the reboot was
called off, such as by C<shutdown -c>.

    next if $agent->reboot_pending;

=cut

sub reboot_pending {
	my ($self) = @_;

	return 0 if !defined( $self->{reboot_until} );
	return 1 if time < $self->{reboot_until};
	delete( $self->{reboot_until} );
	_log('the reboot did not happen, running tasks again');

	return 0;
} ## end sub reboot_pending

=head2 fatpacked

Returns 1 if the agent is running as a fatpacked file, built by
L<Monitoring::Sneck::DangerNoodle::Agent::FatPack>, else 0. Its modules
are then loaded via a C<@INC> hook, not from files.

    my $fatpacked = Monitoring::Sneck::DangerNoodle::Agent::fatpacked();

=cut

sub fatpacked {
	return ref( $INC{'Monitoring/Sneck/DangerNoodle/Agent.pm'} ) ? 1 : 0;
}

=head2 build_sha256

Returns the SHA-256 of the fatpacked file the agent is running as,
worked out when it started, or undef if it is not fatpacked. Sent with
each poll, so the server knows which agent build it runs.

=cut

sub build_sha256 {
	my ($self) = @_;

	return $self->{build_sha256};
}

=head2 selftest

Checks the agent works, for a agent_update task to run on a new agent
before putting it in place. Pings the endpoint on a new connection with
the usual timeouts, 10 seconds to connect and 20 for the request, and
collects a basic inventory, the system, CPUs, memory, and network
interfaces, addresses, and routes, which is thrown away. Nothing is sent
or saved. The API key from before any pending change is used, so the
state is never changed.

Returns a array ref of lines saying what was checked. Dies saying what
failed.

    my $lines = $agent->selftest;
    # [ 'ping ok, as www:web:web-01', 'basic inventory ok, 2 interfaces, 3 addresses' ]

=cut

# What the self test collects, see selftest.
our @SELFTEST_INVENTORY = qw(host.system cpu memory network.interfaces network.addresses network.routes);

sub selftest {
	my ($self) = @_;

	my @lines;

	my $kept_alive = $self->{ua};
	$self->{ua} = _user_agent( $self->{state}{ca_file}, $self->{state}{tls_insecure} );
	$self->{ua}->connect_timeout(10);
	$self->{ua}->request_timeout(20);
	my $response = eval { $self->_request_with_keys( path => '/api/v1/ping', body => [], old_key_only => 1 ) };
	my $error    = $EVAL_ERROR;
	$self->{ua} = $kept_alive;
	if ( !defined($response) ) {
		die( 'ping failed: ' . $error );
	}
	if ( !$response->is_success ) {
		die( 'ping failed: ' . _res_error($response) . "\n" );
	}
	push( @lines, 'ping ok, as ' . ( eval { $response->json->{full_name} } // $self->full_name ) );

	require System::InvAndConf;
	my $inventory = System::InvAndConf->collect( want => [@SELFTEST_INVENTORY] );
	my $report    = Monitoring::Sneck::DangerNoodle::Agent::Inventory::report( $inventory, [@SELFTEST_INVENTORY] );
	my $errors    = $report->{system}{raw}{errors} // {};
	if ( %{$errors} ) {
		die(      'basic inventory failed: '
				. join( '; ', map { $_ . ', ' . $errors->{$_} } sort( keys( %{$errors} ) ) )
				. "\n" );
	}
	push( @lines,
			  'basic inventory ok, '
			. scalar( @{ $report->{network_interfaces} // [] } )
			. ' interfaces, '
			. scalar( @{ $report->{ip_addresses} // [] } )
			. ' addresses' );

	return \@lines;
} ## end sub selftest

=head2 update_agent

Runs a agent_update task, replacing the agent with a agent build from the
server. Its details are C<sha256> and C<bytes> of the build,
C<include_unpacked>, and C<confirm>, seconds.

1. Refused unless running as a fatpacked file, or C<include_unpacked> is
set, and the file it runs as can be found. Already running the build is
ok, changing nothing.

2. The build is fetched from C</api/v1/agent_build/$sha256> to a temp file
beside the agent's own, given its mode, and its size and hash checked.

3. It is run as C<FILE -b BASE_DIR selftest>, see L</selftest>, which
must exit 0 with nothing on stderr within C<confirm> seconds, or it is
killed. Its output is the task's.

4. The agent's file is backed up for a confirm window of C<confirm>
seconds, see L<System::Tasks::Confirm>, and the
new one renamed into place. The window starts then.

The caller then reports the task and exits, for init to start the new
agent, which confirms the window, or puts the old one back and exits if
it can not reach the server in time, see L</recover_rollbacks>.

- task :: The task, as from pickup.

- output_dir :: Where to write C<stdout>, C<stderr>, and C<combined>.

Returns a hash ref of C<result>, the task's result, with C<state>,
C<exit>, C<start_time>, and C<end_time>, and C<replaced>, 1 if the new
agent was put in place.

    my $updated = $agent->update_agent( task => $task, output_dir => $partial );
    # { result => { state => 'ok', exit => 0, start_time => 1800000000, end_time => 1800000004 }, replaced => 1 }

=cut

sub update_agent {
	my ( $self, %opts ) = @_;

	my $task     = $opts{task};
	my $details  = ref( $task->{job_details} ) eq 'HASH' ? $task->{job_details} : {};
	my $program  = $self->{program};
	my %result   = ( state => 'errored', start_time => time );
	my $stdout   = '';
	my $stderr   = '';
	my $replaced = 0;
	my $temp;

	my $done = eval {
		if ( !defined($program) || !-f $program ) {
			die( 'can not tell which file the agent runs as' . "\n" );
		}
		if ( !fatpacked() && !$details->{include_unpacked} ) {
			die( 'not running as a fatpacked file, and the job does not include unpacked agents' . "\n" );
		}
		my $sha256 = $details->{sha256}  // '';
		my $bytes  = $details->{bytes}   // '';
		my $window = $details->{confirm} // '';
		if ( $sha256 !~ /\A[0-9a-f]{64}\z/ || $bytes !~ /\A[1-9][0-9]*\z/ ) {
			die( 'the job does not give the sha256 and bytes of the build' . "\n" );
		}
		if ( $window !~ /\A[1-9][0-9]{0,3}\z/ ) {
			die( 'the job does not give a confirm window' . "\n" );
		}
		if ( ( $self->build_sha256 // '' ) eq $sha256 ) {
			$stdout .= 'already running build ' . $sha256 . "\n";
			%result = ( %result, state => 'ok', exit => 0 );
			return 1;
		}

		$temp = File::Spec->catfile( dirname($program), '.' . basename($program) . '.new-' . $task->{id} );
		unlink($temp);
		my $response
			= $self->_request_with_keys( method => 'get', path => '/api/v1/agent_build/' . $sha256, body => [] );
		if ( !$response->is_success ) {
			die( 'fetching the build failed: ' . _res_error($response) . "\n" );
		}
		$response->save_to($temp);
		my $fetched_bytes = -s $temp // 0;
		if ( $fetched_bytes != $bytes ) {
			die( 'the build fetched is ' . $fetched_bytes . ' bytes, not ' . $bytes . "\n" );
		}
		my $fetched_sha256 = Digest::SHA->new(256)->addfile($temp)->hexdigest;
		if ( $fetched_sha256 ne $sha256 ) {
			die( 'the build fetched has the SHA-256 ' . $fetched_sha256 . ', not ' . $sha256 . "\n" );
		}
		# Executable by its owner at least, as init runs it directly.
		my $mode = ( ( stat($program) )[2] & oct('07777') ) | oct('0700');
		chmod( $mode, $temp ) or die( 'failed to chmod ' . $temp . ': ' . $OS_ERROR . "\n" );

		# The self test, its output going to files that become the task's.
		my $test_stdout = File::Spec->catfile( $opts{output_dir}, 'selftest.stdout' );
		my $test_stderr = File::Spec->catfile( $opts{output_dir}, 'selftest.stderr' );
		my $pid         = fork();
		die( 'failed to fork: ' . $OS_ERROR . "\n" ) if !defined($pid);
		if ( $pid == 0 ) {
			open( STDIN,  '<', '/dev/null' )  or POSIX::_exit(127);
			open( STDOUT, '>', $test_stdout ) or POSIX::_exit(127);
			open( STDERR, '>', $test_stderr ) or POSIX::_exit(127);
			exec {$temp} $temp, '-b', $self->{base_dir}, 'selftest'
				or print STDERR 'exec of ' . $temp . ' failed: ' . $OS_ERROR . "\n";
			POSIX::_exit(127);
		}
		my $deadline  = time + $window;
		my $timed_out = 0;
		while ( waitpid( $pid, WNOHANG ) == 0 ) {
			if ( time >= $deadline ) {
				kill( 'KILL', $pid );
				waitpid( $pid, 0 );
				$timed_out = 1;
				last;
			}
			Time::HiRes::sleep(0.2);
		}
		my $status = $CHILD_ERROR;
		$stdout .= read_file( $test_stdout, binmode => ':raw', err_mode => 'quiet' ) // '';
		$stderr .= read_file( $test_stderr, binmode => ':raw', err_mode => 'quiet' ) // '';
		unlink( $test_stdout, $test_stderr );
		my $why;
		if ($timed_out) {
			$why = 'did not exit within ' . $window . ' seconds';
		} elsif ( $status & 127 ) {
			$why = 'was killed by signal ' . ( $status & 127 );
		} elsif ( $status != 0 ) {
			$result{exit} = $status >> 8;
			$why = 'exited ' . $result{exit};
		} elsif ( $stderr ne '' ) {
			$why = 'printed to stderr';
		}
		if ( defined($why) ) {
			$stderr .= 'self test of the new agent failed, it ' . $why . "\n";
			%result = ( %result, state => 'failed', exit => $result{exit} // 1 );
			return 1;
		}

		require System::Tasks::Confirm;
		my $store = System::Tasks::Confirm->new(
			dir     => File::Spec->catdir( $self->{base_dir}, 'rollback' ),
			task_id => $task->{id},
			window  => $window,
			restart => 1,
		);
		$store->backup($program);
		if ( !rename( $temp, $program ) ) {
			my $rename_error = $OS_ERROR;
			$store->discard;
			die( 'failed to put the new agent in place: ' . $rename_error . "\n" );
		}
		$store->start_window;
		$replaced = 1;
		$stdout
			.= 'replaced ' . $program . ' with build ' . $sha256 . ', which has ' . $window . " seconds to confirm\n";
		%result = ( %result, state => 'ok', exit => 0 );

		return 1;
	};
	if ( !$done ) {
		$stderr .= $EVAL_ERROR;
	}
	if ( defined($temp) && !$replaced ) {
		unlink($temp);
	}

	$result{end_time} = time;
	write_file( File::Spec->catfile( $opts{output_dir}, 'stdout' ),   { binmode => ':raw' }, $stdout );
	write_file( File::Spec->catfile( $opts{output_dir}, 'stderr' ),   { binmode => ':raw' }, $stderr );
	write_file( File::Spec->catfile( $opts{output_dir}, 'combined' ), { binmode => ':raw' }, $stdout . $stderr );

	return { result => \%result, replaced => $replaced };
} ## end sub update_agent

=head2 sneckary

Waits for sneck to run again, then checks the sneck checks and
compliance tests matching the patterns in its cache. Used after a canary
task. Returns a hash ref with C<result>, one of C<passed>, C<failed>, or
C<timed_out>, and C<detail>, saying why.

It passes if each pattern matches at least one check or compliance test
and all of them are ok, a compliance test waived by the sneck config
counting as ok. Patterns are whole names, globs with C<*>, or regexes
wrapped in C</>, matched against check names, and compliance test names
and controls. A C<check:> or C<compliance:> prefix limits one to that
kind. The run must be newer than C<since>, going by the time in the
cache, or its mtime without one.

- patterns :: Array ref of patterns.

- timeout :: Seconds to wait. Default :: 420

- since :: Seconds since the epoch the run must be newer than.
Default :: now

- task_id :: Optional task ID. While waiting, the endpoint is polled
and the wait stops if the task is canceled.

    my $checked = $agent->sneckary( patterns => [ 'http', 'compliance:CIS-5.*' ], since => time );

=cut

sub sneckary {
	my ( $self, %opts ) = @_;

	my $timeout = $opts{timeout}              // 420;
	my $since   = $opts{since}                // time;
	my $file    = $self->{state}{sneck_cache} // '/var/cache/sneck.cache';
	my $polled  = time;

	my $deadline = time + $timeout;
	while (1) {
		my $cache = eval { load_state($file) };
		if ( ref($cache) eq 'HASH' && ref( $cache->{data} ) eq 'HASH' ) {
			my $last_run_time = $cache->{data}{time};
			my $time_is_number
				= defined($last_run_time) && !ref($last_run_time) && $last_run_time =~ /\A[0-9]+(?:\.[0-9]+)?\z/;
			if ( !$time_is_number ) {
				my @cache_stat = stat($file);
				$last_run_time = $cache_stat[9];
			}
			return sneckary_check( $cache, $opts{patterns} ) if $last_run_time > $since;
		} ## end if ( ref($cache) eq 'HASH' && ref( $cache->...))

		last if time >= $deadline;
		if ( $self->{stop} ) {
			return { result => 'failed', detail => 'the agent stopped while waiting for sneck' };
		}
		if ( defined( $opts{task_id} ) && time - $polled >= $self->{poll_interval} ) {
			$polled = time;
			my $poll = eval { $self->poll };
			if ( _task_canceled( $poll, $opts{task_id} ) ) {
				return { result => 'failed', detail => 'the task was canceled while waiting for sneck' };
			}
		}
		my $left      = $deadline - time;
		my $sleep_for = 5;
		if ( $left < 5 ) {
			if ( $left > 0 ) {
				$sleep_for = $left;
			} else {
				$sleep_for = 1;
			}
		}
		sleep($sleep_for);
	} ## end while (1)

	return { result => 'timed_out', detail => 'sneck did not run again within ' . $timeout . ' seconds' };
} ## end sub sneckary

=head2 job_type_allowed

Returns true if C<job_types> in the state allows a job type, which it
does for every type if not set.

    next if !$agent->job_type_allowed('shell');

=cut

sub job_type_allowed {
	my ( $self, $job_type ) = @_;

	my $allowed = $self->{state}{job_types};
	return 1 if !defined($allowed);

	my $wanted_type = $job_type // '';
	foreach my $allowed_type ( @{$allowed} ) {
		return 1 if $allowed_type eq $wanted_type;
	}
	return 0;
} ## end sub job_type_allowed

=head2 signing_enforced

Returns 1 if C<allowed_signers> is set, so jobs must be signed, otherwise
0. See L</SIGNED JOBS>.

=cut

sub signing_enforced {
	my ($self) = @_;

	my $allowed_signers = $self->{state}{allowed_signers};
	if ( defined($allowed_signers) && $allowed_signers ne '' ) {
		return 1;
	}
	return 0;
}

=head2 needs_signature

Returns 1 if signing is enforced and the job type is not in
C<unsigned_job_types>, or for a multi task given its details, any of its
steps' types are not, otherwise 0.

    next if $agent->needs_signature('shell') && !$signed;
    next if $agent->needs_signature( 'multi', $task->{job_details} ) && !$signed;

=cut

sub needs_signature {
	my ( $self, $job_type, $details ) = @_;

	return 0 if !$self->signing_enforced;
	my $unsigned_types = $self->{state}{unsigned_job_types}
		// [@Monitoring::Sneck::DangerNoodle::Agent::Signing::DEFAULT_UNSIGNED_JOB_TYPES];
	my %unsigned;
	foreach my $unsigned_type ( @{$unsigned_types} ) {
		$unsigned{$unsigned_type} = 1;
	}

	my $has_signed_step = 0;
	foreach my $step_type ( step_types( $job_type, $details ) ) {
		if ( !$unsigned{$step_type} ) {
			$has_signed_step = 1;
			last;
		}
	}
	return 0 if !$has_signed_step;
	return 1;
} ## end sub needs_signature

=head2 keyring

Returns the installed keyring, as saved by L</install_keyring>, a hash
ref of C<job_id>, C<not_after>, seconds since the epoch or undef for
never, C<keys>, and C<installed>, or undef if there is none.

=cut

sub keyring {
	my ($self) = @_;

	my $file = File::Spec->catfile( $self->{base_dir}, 'keyring.json' );
	return undef if !-e $file;

	return load_state($file);
}

=head2 keyring_status

Returns what L</poll> sends about the keyring, a hash ref of C<job_id>
and C<not_after>, or undef if none is installed.

=cut

sub keyring_status {
	my ($self) = @_;

	my $keyring = eval { $self->keyring };
	return undef if ref($keyring) ne 'HASH';

	return { job_id => $keyring->{job_id}, not_after => $keyring->{not_after} };
}

=head2 install_keyring

Installs the keys from a keyring_update task that passed its signature
check, so they count when checking signatures. See L</KEYRINGS>. Returns
a line saying what changed. Dies if signing is not enforced, the keys
are not valid, the keyring is not newer than the one installed, or it
has run out.

    my $summary = $agent->install_keyring($task);
    # keyring from job 812 installed, 3 key(s), 1 added, 0 removed

=cut

sub install_keyring {
	my ( $self, $task ) = @_;

	if ( !$self->signing_enforced ) {
		die("keyrings are only taken with allowed_signers set\n");
	}
	my $details = {};
	if ( ref( $task->{job_details} ) eq 'HASH' ) {
		$details = $task->{job_details};
	}
	my $keys = $details->{keys};
	if ( ref($keys) ne 'ARRAY' || !defined( $keys->[0] ) ) {
		die("it has no keys\n");
	}
	foreach my $key ( @{$keys} ) {
		if ( !_valid_keyring_key($key) ) {
			die("it has a key that is not valid\n");
		}
	}
	my $not_after = $details->{not_after};
	if ( defined($not_after) && ( ref($not_after) || $not_after !~ /\A[0-9]+\z/ ) ) {
		die("its not_after is not valid\n");
	}
	if ( defined($not_after) && $not_after < time ) {
		die("it has already run out\n");
	}

	my $old = eval { $self->keyring } // {};
	if ( defined( $old->{job_id} ) && $task->{job_id} <= $old->{job_id} ) {
		die( 'job ' . $task->{job_id} . ' is not newer than the installed keyring, from job ' . $old->{job_id} . "\n" );
	}

	my %old_keys;
	foreach my $old_key ( @{ $old->{keys} // [] } ) {
		$old_keys{ $old_key->{user} . ' ' . $old_key->{public_key} } = 1;
	}
	my %new_keys;
	foreach my $new_key ( @{$keys} ) {
		$new_keys{ $new_key->{user} . ' ' . $new_key->{public_key} } = 1;
	}
	my $added_count = 0;
	foreach my $key_line ( keys(%new_keys) ) {
		if ( !$old_keys{$key_line} ) {
			$added_count++;
		}
	}
	my $removed_count = 0;
	foreach my $key_line ( keys(%old_keys) ) {
		if ( !$new_keys{$key_line} ) {
			$removed_count++;
		}
	}
	my %keyring = (
		job_id    => $task->{job_id} + 0,
		not_after => undef,
		keys      => $keys,
		installed => time,
	);
	if ( defined($not_after) ) {
		$keyring{not_after} = $not_after + 0;
	}
	save_state( File::Spec->catfile( $self->{base_dir}, 'keyring.json' ), \%keyring );

	return
		  'keyring from job '
		. $task->{job_id}
		. ' installed, '
		. scalar( @{$keys} )
		. ' key(s), '
		. $added_count
		. ' added, '
		. $removed_count
		. ' removed';
} ## end sub install_keyring

# _valid_keyring_key
#
# Checks one key from a keyring_update task is well formed.
#
# Args...
#   - key :: Hash ref of user, a principal such as 'alice', public_key,
#     such as 'ssh-ed25519 AAAA...', and optionally valid_before, an
#     ISO 8601 UTC time such as '2026-12-31T00:00:00Z'.
#
# Returns...
#   1 if it is valid, otherwise 0.
#
# Example...
#   die("it has a key that is not valid\n") if !_valid_keyring_key($key);
sub _valid_keyring_key {
	my ($key) = @_;

	return 0 if ref($key) ne 'HASH';

	my $user = $key->{user};
	return 0 if !defined($user);
	return 0 if ref($user);
	return 0 if $user !~ /\A[A-Za-z0-9_][A-Za-z0-9_.\@\-]*\z/;

	my $public_key = $key->{public_key};
	return 0 if !defined($public_key);
	return 0 if ref($public_key);
	return 0 if $public_key !~ /\A[a-z0-9][a-z0-9\@.\-]* [A-Za-z0-9+\/]+={0,2}\z/;

	my $valid_before = $key->{valid_before};
	if ( defined($valid_before) ) {
		return 0 if $valid_before !~ /\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\z/;
	}

	return 1;
} ## end sub _valid_keyring_key

# _signers_lines
#
# Gets the allowed signers lines to check job signatures against: the
# local allowed_signers file, then the keys of the installed keyring,
# unless it has run out.
#
# Args...
#   none
#
# Returns an array ref of allowed signers lines. Dies if allowed_signers
# can not be read.
#
# Example...
#   my $signers = $self->_signers_lines;
#   # [ 'jdoe ssh-ed25519 AAAAC3...', 'asmith valid-before="20270101000000Z" ssh-ed25519 AAAAC3...' ]
sub _signers_lines {
	my ($self) = @_;

	my $text = read_file( $self->{state}{allowed_signers}, err_mode => 'quiet' );
	if ( !defined($text) ) {
		die( 'failed to read ' . $self->{state}{allowed_signers} . ': ' . $OS_ERROR . "\n" );
	}
	my @lines = split( /\n/, $text );

	my $keyring        = eval { $self->keyring };
	my $keyring_usable = 0;
	if ( ref($keyring) eq 'HASH' ) {
		if ( !defined( $keyring->{not_after} ) ) {
			$keyring_usable = 1;
		} elsif ( $keyring->{not_after} >= time ) {
			$keyring_usable = 1;
		}
	}
	if ($keyring_usable) {
		my $signer = Crypt::JSON::Sign->new;
		foreach my $key ( @{ $keyring->{keys} // [] } ) {
			push(
				@lines,
				$signer->signers_line(
					principal    => $key->{user},
					public_key   => $key->{public_key},
					valid_before => $key->{valid_before}
				)
			);
		} ## end foreach my $key ( @{ $keyring->{keys} // [] } )
	} ## end if ($keyring_usable)

	return \@lines;
} ## end sub _signers_lines

# _check_signed
#
# Checks a picked up task is signed well enough to run, and if so,
# remembers its job as run in $base_dir/signed_jobs.json, dropping jobs
# whose window has ended. A task from a signed cron or template is
# checked by its signature first, falling back to the job's own, and the
# run is remembered in $base_dir/cron_runs.json or
# $base_dir/template_runs.json. See SIGNED JOBS.
#
# Args...
#   - task :: The task hash ref from the pickup route.
#
# Returns the task to run, with the job type and details it was signed
# with. Dies saying why if it may not run.
#
# Example...
#   my $checked = $self->_check_signed($task);
#   # { id => 4, job_id => 42, job_type => 'shell', job_details => { run => 'uptime' }, ... }
sub _check_signed {
	my ( $self, $task ) = @_;

	my $seen_file = File::Spec->catfile( $self->{base_dir}, 'signed_jobs.json' );
	my $seen      = {};
	if ( -e $seen_file ) {
		$seen = load_state($seen_file);
	}
	my $jobs = $seen->{jobs};
	$jobs = {} if ref($jobs) ne 'HASH';
	my $name = $self->{state}{signing_name} // $self->full_name;

	my $signers   = $self->_signers_lines;
	my $required  = $self->{state}{required_signatures} // 1;
	my $runs_file = File::Spec->catfile( $self->{base_dir}, 'cron_runs.json' );
	my $runs      = {};
	if ( -e $runs_file ) {
		$runs = load_state($runs_file);
	}

	my $template_runs_file = File::Spec->catfile( $self->{base_dir}, 'template_runs.json' );
	my $template_runs      = {};
	if ( -e $template_runs_file ) {
		$template_runs = load_state($template_runs_file);
	}

	my $checked;
	if ( defined( $task->{template_signed} ) ) {
		if ( exists( $jobs->{ $task->{job_id} // '' } ) ) {
			die( 'job ' . $task->{job_id} . " was already run, so this is a replay\n" );
		}
		$checked = eval {
			Monitoring::Sneck::DangerNoodle::Agent::Signing::check_template_task(
				task            => $task,
				allowed_signers => $signers,
				required        => $required,
				name            => $name,
				identity        => Monitoring::Sneck::DangerNoodle::Agent::Inventory::identity(),
				runs            => $template_runs,
			);
		};
		my $template_error = $EVAL_ERROR;
		if ( !defined($checked) ) {
			# A job from a template may still have been signed by hand.
			$checked = eval {
				Monitoring::Sneck::DangerNoodle::Agent::Signing::check_task(
					task            => $task,
					allowed_signers => $signers,
					required        => $required,
					name            => $name,
					seen            => $jobs,
				);
			};
			die($template_error) if !defined($checked);
		} ## end if ( !defined($checked) )
	} elsif ( defined( $task->{cron_signed} ) ) {
		if ( exists( $jobs->{ $task->{job_id} // '' } ) ) {
			die( 'job ' . $task->{job_id} . " was already run, so this is a replay\n" );
		}
		$checked = eval {
			Monitoring::Sneck::DangerNoodle::Agent::Signing::check_cron_task(
				task            => $task,
				allowed_signers => $signers,
				required        => $required,
				name            => $name,
				identity        => Monitoring::Sneck::DangerNoodle::Agent::Inventory::identity(),
				runs            => $runs,
			);
		};
		my $cron_error = $EVAL_ERROR;
		if ( !defined($checked) ) {
			# A job from a cron may still have been signed by hand.
			$checked = eval {
				Monitoring::Sneck::DangerNoodle::Agent::Signing::check_task(
					task            => $task,
					allowed_signers => $signers,
					required        => $required,
					name            => $name,
					seen            => $jobs,
				);
			};
			die($cron_error) if !defined($checked);
		} ## end if ( !defined($checked) )
	} else {
		$checked = Monitoring::Sneck::DangerNoodle::Agent::Signing::check_task(
			task            => $task,
			allowed_signers => $signers,
			required        => $required,
			name            => $name,
			seen            => $jobs,
		);
	}

	my $now = time;
	foreach my $job_id ( keys( %{$jobs} ) ) {
		my $expires = $jobs->{$job_id} + $Monitoring::Sneck::DangerNoodle::Agent::Signing::CLOCK_SKEW;
		if ( $expires < $now ) {
			delete( $jobs->{$job_id} );
		}
	}
	$jobs->{ $checked->{job_id} } = $checked->{not_after};
	save_state( $seen_file, { jobs => $jobs } );
	if ( defined( $checked->{cron_id} ) ) {
		$runs->{ $checked->{cron_id} } = { time => $now, job_id => $checked->{job_id} };
		save_state( $runs_file, $runs );
	}
	if ( defined( $checked->{template} ) ) {
		$template_runs->{ $checked->{template} }
			= Monitoring::Sneck::DangerNoodle::Agent::Signing::record_template_run(
				$template_runs->{ $checked->{template} },
				$checked->{job_id}, $now );
		save_state( $template_runs_file, $template_runs );
	}

	return $checked->{task};
} ## end sub _check_signed

# _refuse
#
# Saves a task that will not be run to the outbox as errored, with the
# reason in stderr and combined.
#
# Args...
#   - task_id :: The task ID.
#   - partial :: The task's partial outbox dir, already made.
#   - dir :: The task's outbox dir, which the partial one is renamed to.
#   - reason :: Why, such as 'job type shell is not allowed by job_types
#     in agent.json'.
#
# Returns nothing. Dies if the outbox can not be written.
#
# Example...
#   $self->_refuse( 4, "$outbox/4.partial", "$outbox/4", 'signature check failed, the job is not signed' );
sub _refuse {
	my ( $self, $task_id, $partial, $dir, $reason ) = @_;

	foreach my $stream (qw(stdout stderr combined)) {
		my $content = '';
		if ( $stream ne 'stdout' ) {
			$content = 'dangernoodle agent: ' . $reason . "\n";
		}
		write_file( File::Spec->catfile( $partial, $stream ), { binmode => ':raw' }, $content );
	}
	save_state( File::Spec->catfile( $partial, 'meta.json' ),
		{ state => 'errored', start_time => time, end_time => time } );
	rename( $partial, $dir ) or die( 'failed to rename ' . $partial . ' to ' . $dir . ': ' . $OS_ERROR );
	_log( 'task ' . $task_id . ' not run, ' . $reason );

	return;
} ## end sub _refuse

=head2 run_task

Picks up a task, runs it, and saves the result to the outbox. Returns 1
if it ran, 0 if it could not be picked up.

A task of a job type not in C<job_types> is not run, and is reported as
errored, saying why. The same goes for a multi task with a step of a
type in C<@NOT_MULTI_STEPS>, multi, ensure, keyring_update,
api_key_update, inventory, sneck_fetch, reboot, cmdb_push, or
agent_update, as the server refuses them too.
The configs in its job details are turned into what L<System::Tasks>
takes first, see L</task_details>, and if they can not be, it is not
run, but reported as errored saying why.
The same goes for a task that needs a signature and is not signed well
enough, see L</SIGNED JOBS>. A signed one runs the job type and details
it was signed with.

For a canary told to check a sneckary, it then waits for sneck to run
again and checks it, see L</sneckary>, and the result goes with the
task's.

A reboot task that went ok means no more tasks are run until the host
has rebooted, see L</reboot_pending>.

After a package_upgrade, package, service, repo, package_config,
files_deploy, repo_config, ensure, or config unit task, other than a dry
run, the inventory is pushed straight away, so the server sees what
changed. See L<System::Tasks/TASK TYPES>.

    $agent->run_task(4);

=cut

sub run_task {
	my ( $self, $task_id ) = @_;

	my $response = $self->_request( '/api/v1/task/' . $task_id . '/pickup' );
	if ( !$response->is_success ) {
		_log( 'pickup of task ' . $task_id . ' failed: ' . _res_error($response) );
		return 0;
	}
	my $task = $response->json;

	_log( 'running task ' . $task_id . ', job ' . $task->{job_id} . ', ' . $task->{job_type} );

	my $dir     = File::Spec->catdir( $self->{base_dir}, 'outbox', $task_id );
	my $partial = $dir . '.partial';
	remove_tree($partial);
	make_path( $partial, { mode => oct('0700') } );

	if ( $self->needs_signature( $task->{job_type}, $task->{job_details} ) ) {
		my $checked = eval { $self->_check_signed($task) };
		if ( !defined($checked) ) {
			my $why = $EVAL_ERROR;
			$why =~ s/\n+\z//;
			$self->_refuse( $task_id, $partial, $dir, 'signature check failed, ' . $why );
			return 1;
		}
		$task = $checked;
		_log( 'task ' . $task_id . ' is signed, running job type ' . $task->{job_type} );
	} ## end if ( $self->needs_signature( $task->{job_type...}))

	# A multi with a step of a type in @NOT_MULTI_STEPS is refused before
	# anything runs. A multi or ensure step would also hide its own steps
	# from job_types, as step_types only looks one level down.
	my $refused_step;
	if (   $task->{job_type} eq 'multi'
		&& ref( $task->{job_details} ) eq 'HASH'
		&& ref( $task->{job_details}{steps} ) eq 'ARRAY' )
	{
		my %not_step = map { $_ => 1 } @NOT_MULTI_STEPS;
		foreach my $step ( @{ $task->{job_details}{steps} } ) {
			next if ref($step) ne 'HASH';
			my $step_type = $step->{job_type} // '';
			next if ref($step_type) || !$not_step{$step_type};
			$refused_step
				= 'multi step ' . ( $step->{name} // '' ) . ' is a ' . $step_type . ', which can not be a step';
			last;
		}
	} ## end if ( $task->{job_type} eq 'multi' && ref( ...))
	if ( defined($refused_step) ) {
		$self->_refuse( $task_id, $partial, $dir, $refused_step );
		return 1;
	}

	my $not_allowed;
	foreach my $step_type ( step_types( $task->{job_type}, $task->{job_details} ) ) {
		if ( !$self->job_type_allowed($step_type) ) {
			$not_allowed = $step_type;
			last;
		}
	}
	if ( defined($not_allowed) ) {
		$self->_refuse( $task_id, $partial, $dir,
			'job type ' . $not_allowed . ' is not allowed by job_types in agent.json' );
		return 1;
	}

	if ( $task->{job_type} eq 'keyring_update' ) {
		my $installed = eval { $self->install_keyring($task) };
		if ( !defined($installed) ) {
			my $why = $EVAL_ERROR;
			$why =~ s/\n+\z//;
			$self->_refuse( $task_id, $partial, $dir, 'keyring not installed, ' . $why );
			return 1;
		}
		foreach my $stream (qw(stdout stderr combined)) {
			my $content = '';
			if ( $stream ne 'stderr' ) {
				$content = $installed . "\n";
			}
			write_file( File::Spec->catfile( $partial, $stream ), { binmode => ':raw' }, $content );
		}
		save_state( File::Spec->catfile( $partial, 'meta.json' ),
			{ state => 'ok', exit => 0, start_time => time, end_time => time } );
		rename( $partial, $dir ) or die( 'failed to rename ' . $partial . ' to ' . $dir . ': ' . $OS_ERROR );
		_log( 'task ' . $task_id . ' ok, ' . $installed );
		return 1;
	} ## end if ( $task->{job_type} eq 'keyring_update')

	# Reported before exiting, so the server sees it went ok before the
	# new agent starts and confirms.
	if ( $task->{job_type} eq 'agent_update' ) {
		my $updated = $self->update_agent( task => $task, output_dir => $partial );
		save_state( File::Spec->catfile( $partial, 'meta.json' ), $updated->{result} );
		rename( $partial, $dir ) or die( 'failed to rename ' . $partial . ' to ' . $dir . ': ' . $OS_ERROR );
		_log( 'task ' . $task_id . ' ' . $updated->{result}{state} );
		if ( $updated->{replaced} ) {
			$self->flush_outbox;
			$self->{stop} = 1;
			_log('agent replaced, exiting so init starts the new one');
		}
		return 1;
	} ## end if ( $task->{job_type} eq 'agent_update' )

	# The server hands configs out as files, System::Tasks takes them as hashes.
	my $details;
	if ( !eval { $details = task_details( $task->{job_type}, $task->{job_details} ); 1 } ) {
		my $why = $EVAL_ERROR;
		$why =~ s/\n+\z//;
		$self->_refuse( $task_id, $partial, $dir, 'job details not valid, ' . $why );
		return 1;
	}
	# System::Tasks and System::InvAndConf work in bytes, the details are text.
	$task = { %{$task}, job_details => Monitoring::Sneck::DangerNoodle::Agent::Text::to_bytes($details) };

	my $stream = $self->_stream( $task, $partial );

	# The server takes a inventory task's output as its report.
	local $System::Tasks::Type::inventory::REPORT = sub { return $self->collect_inventory };
	my $result = $self->{tasks}->run(
		task       => $task,
		output_dir => $partial,
		env        => task_env($task),
		on_start   => sub {
			my ($start_time) = @_;
			my $start_res = eval {
				$self->_request( '/api/v1/task/' . $task_id . '/start',
					json => { start_time => int($start_time) } );
			};
			if ( !$start_res || !$start_res->is_success ) {
				_log( 'failed to report start of task ' . $task_id );
			}
		},
		check => sub {
			my $poll = eval { $self->poll };
			return 0 if !$poll;
			return 1 if _task_canceled( $poll, $task_id );
			return 0;
		},
		check_interval => $self->{poll_interval},
		stop           => \$self->{stop},
		confirm        => sub { return $self->reach_endpoint },
	);

	if ( defined($stream) ) {
		my $streamed         = $stream->stop;
		my $streamed_message = 'streamed ' . $streamed->{sent} . ' bytes of task ' . $task_id;
		if ( defined( $streamed->{gave_up} ) ) {
			$streamed_message .= ', gave up, ' . $streamed->{gave_up};
		}
		_log($streamed_message);
	}

	if ( ref( $task->{sneckary} ) eq 'ARRAY' && defined( $task->{sneckary}[0] ) ) {
		my $checked = $self->sneckary(
			patterns => $task->{sneckary},
			timeout  => $task->{sneckary_timeout},
			since    => $result->{end_time} // time,
			task_id  => $task_id,
		);
		$result->{sneckary}        = $checked->{result};
		$result->{sneckary_detail} = $checked->{detail};
		_log( 'sneckary of task ' . $task_id . ' ' . $checked->{result} . ', ' . $checked->{detail} );
	} ## end if ( ref( $task->{sneckary} ) eq 'ARRAY' &&...)

	# Save the new key before the endpoint can learn of it, so a crash
	# can't leave the endpoint with a key the agent never kept.
	if ( defined( $result->{new_api_key} ) ) {
		$self->{state}{api_key_new} = $result->{new_api_key};
		save_state( $self->{state_file}, $self->{state} );
	}

	# What System::Tasks and the sneckary give is bytes, the server takes text.
	$result = Monitoring::Sneck::DangerNoodle::Agent::Text::to_text($result);
	save_state( File::Spec->catfile( $partial, 'meta.json' ), $result );
	rename( $partial, $dir ) or die( 'failed to rename ' . $partial . ' to ' . $dir . ': ' . $OS_ERROR );

	my $task_message = 'task ' . $task_id . ' ' . $result->{state};
	if ( defined( $result->{exit} ) ) {
		$task_message .= ', exit ' . $result->{exit};
	}
	_log($task_message);

	# Hold off other tasks so the reboot does not cut them off.
	if ( $task->{job_type} eq 'reboot' && $result->{state} eq 'ok' ) {
		my $delay = $task->{job_details}{delay} // 1;
		$self->{reboot_until} = time + ( $delay * 60 ) + $REBOOT_GRACE;
		_log( 'rebooting in ' . $delay . ' minutes, running no more tasks until then' );
	}

	# So the server sees what changed without waiting for the next one.
	my $dry_run = 0;
	if ( ref( $task->{job_details} ) eq 'HASH' && $task->{job_details}{dry_run} ) {
		$dry_run = 1;
	}
	my %changes_inventory
		= map { $_ => 1 } ( @CHANGES_INVENTORY, map { $_->{job_type} } @{ System::Tasks::UnitConfig::units() } );
	my $push_inventory = 0;
	foreach my $step_type ( step_types( $task->{job_type}, $task->{job_details} ) ) {
		# package_upgrade pushes even on a dry run.
		if ( $step_type eq 'package_upgrade' ) {
			$push_inventory = 1;
		} elsif ( $changes_inventory{$step_type} && !$dry_run ) {
			$push_inventory = 1;
		}
	}
	if ($push_inventory) {
		eval { $self->push_inventory( force => 1 ); };
		_log( 'inventory push after task ' . $task_id . ' failed: ' . $EVAL_ERROR ) if $EVAL_ERROR;
	}

	return 1;
} ## end sub run_task

=head2 flush_outbox

Uploads waiting results. Results are removed once uploaded or refused
with 409, meaning the endpoint no longer expects them. Returns the
number removed.

=cut

sub flush_outbox {
	my ($self) = @_;

	my $removed = 0;
	foreach my $task_id ( @{ $self->outbox } ) {
		my $dir  = File::Spec->catdir( $self->{base_dir}, 'outbox', $task_id );
		my $meta = eval { load_state( File::Spec->catfile( $dir, 'meta.json' ) ) };
		if ( !defined($meta) ) {
			_log( 'removing broken outbox entry ' . $dir . ': ' . $EVAL_ERROR );
			remove_tree($dir);
			next;
		}

		my %form;
		foreach my $key (qw(state exit changed new_api_key sneckary sneckary_detail rolled_back rollback_detail)) {
			$form{$key} = $meta->{$key} if defined( $meta->{$key} );
		}
		if ( ref( $meta->{step_results} ) eq 'ARRAY' ) {
			$form{step_results} = JSON->new->canonical(1)->encode( $meta->{step_results} );
		}
		foreach my $key (qw(start_time end_time)) {
			$form{$key} = sprintf( '%.6f', $meta->{$key} ) if defined( $meta->{$key} );
		}
		foreach my $stream (qw(stdout stderr combined)) {
			my $path = File::Spec->catfile( $dir, $stream );
			$form{$stream} = { file => $path, filename => $stream } if -f $path;
		}

		# The upload carrying a new key is what tells the endpoint about it, so
		# only the old key can work for it.
		my $old_key_only = 0;
		if ( defined( $meta->{new_api_key} ) ) {
			$old_key_only = 1;
		}
		my $response = eval {
			$self->_request_with_keys(
				path         => '/api/v1/task/' . $task_id . '/finish',
				body         => [ form => \%form ],
				old_key_only => $old_key_only,
			);
		};
		if ( !defined($response) ) {
			_log( 'upload of task ' . $task_id . ' failed: ' . $EVAL_ERROR );
			last;
		}
		if ( $response->is_success || $response->code == 409 ) {
			if ( $response->code == 409 ) {
				_log( 'upload of task ' . $task_id . ' refused: ' . _res_error($response) );
				if (   defined( $meta->{new_api_key} )
					&& defined( $self->{state}{api_key_new} )
					&& $self->{state}{api_key_new} eq $meta->{new_api_key} )
				{
					delete( $self->{state}{api_key_new} );
					save_state( $self->{state_file}, $self->{state} );
				}
			} else {
				_log( 'uploaded task ' . $task_id );
			}
			remove_tree($dir);
			$removed++;
		} else {
			_log( 'upload of task ' . $task_id . ' failed: ' . _res_error($response) );
			last;
		}
	} ## end foreach my $task_id ( @{ $self->outbox } )

	return $removed;
} ## end sub flush_outbox

# _request
#
# POSTs to the endpoint with the auth headers, handling API key changes.
# Tries api_key_new first if there is one, then api_key on a 401. If a
# 2xx reply to api_key_new names the agent in X-DangerNoodle-Name, it
# replaces api_key in the state.
#
# Args...
#   - path :: The path, such as '/api/v1/poll'.
#   - type :: Optional body type, 'json' or 'form'.
#   - body :: The body for the type.
#
# Returns the Mojo::Message::Response. Dies on connection errors.
#
# Example...
#   my $response = $self->_request( '/api/v1/poll', json => { hostname => 'web-01' } );
sub _request {
	my ( $self, $path, @body ) = @_;

	return $self->_request_with_keys(
		path         => $path,
		body         => \@body,
		old_key_only => 0,
	);
}

# _request_with_keys
#
# Does the work of _request, with the option of only using the old key.
#
# Args...
#   - path :: The path, such as '/api/v1/task/4/finish'.
#   - body :: Array ref of the body type and body, such as
#     [ form => \%form ], or [] for none.
#   - old_key_only :: If true, api_key_new is skipped and only api_key is
#     tried. Used when uploading the result that carries the new key.
#   - method :: Optional HTTP method, get or post. Default :: post
#
# Returns...
#   The Mojo::Message::Response. Dies on connection errors.
#
# Example...
#   my $response = $self->_request_with_keys(
#       path         => '/api/v1/task/4/finish',
#       body         => [ form => \%form ],
#       old_key_only => 1,
#   );
sub _request_with_keys {
	my ( $self, %opts ) = @_;

	my $state = $self->{state};
	my @keys  = ( $state->{api_key} );
	if ( defined( $state->{api_key_new} ) && !$opts{old_key_only} ) {
		unshift( @keys, $state->{api_key_new} );
	}

	my $url  = $state->{endpoint} . $opts{path};
	my $name = $self->full_name;
	my $response;
	foreach my $key (@keys) {
		my $headers = {
			'X-DangerNoodle-Name'    => $name,
			'X-DangerNoodle-API-Key' => $key,
		};
		my $method      = $opts{method} // 'post';
		my $transaction = $self->{ua}->$method( $url, $headers, @{ $opts{body} } );
		my $error       = $transaction->error;
		if ( $error && !defined( $error->{code} ) ) {
			die( 'request to ' . $opts{path} . ' failed: ' . $error->{message} . "\n" );
		}
		$response = $transaction->res;
		next if $response->code == 401;

		# Only switched to once a 2xx reply names who DangerNoodle authed,
		# so it took the key. Any other reply, such as a 502 from a proxy
		# while the endpoint is down, would drop the old key before the
		# endpoint has the new one, locking the agent out.
		my $new_key_taken = 0;
		if ( defined( $state->{api_key_new} ) && $key eq $state->{api_key_new} && $response->is_success ) {
			my $authed_as = $response->headers->header('X-DangerNoodle-Name');
			if ( defined($authed_as) && $authed_as eq $name ) {
				$new_key_taken = 1;
			}
		}
		if ($new_key_taken) {
			$state->{api_key} = $state->{api_key_new};
			delete( $state->{api_key_new} );
			save_state( $self->{state_file}, $state );
			_log('API key updated');
		}
		last;
	} ## end foreach my $key (@keys)

	return $response;
} ## end sub _request_with_keys

# _rename
#
# Switches to the new name of a instance moved on the server, saving it to
# the state file. The server keeps taking the old name until a request
# comes in under the new one.
# While allowed_signers is set, the old name is first kept as signing_name.
#
# Args...
#   - name :: Hash ref of the new slug, group, and instance, as from the
#     name key of a poll response.
#
# Returns nothing. Logs and leaves the name alone if any part is missing
# or invalid.
#
# Example...
#   $self->_rename( { slug => 'www', group => 'db', instance => 'db-01' } );
sub _rename {
	my ( $self, $name ) = @_;

	foreach my $part (qw(slug group instance)) {
		if ( !valid_name( $name->{$part} ) ) {
			_log( 'ignoring a move with a invalid ' . $part );
			return;
		}
	}

	my $old_name = $self->full_name;
	# See SIGNED JOBS for why.
	if ( $self->signing_enforced && !defined( $self->{state}{signing_name} ) ) {
		$self->{state}{signing_name} = $old_name;
		_log(     'signed jobs must still target '
				. $old_name
				. ', change signing_name in agent.json if this move was meant' );
	}
	foreach my $part (qw(slug group instance)) {
		$self->{state}{$part} = $name->{$part};
	}
	save_state( $self->{state_file}, $self->{state} );
	_log( 'moved from ' . $old_name . ' to ' . $self->full_name );

	return;
} ## end sub _rename

# _stream
#
# Starts streaming the output of a task to the endpoint, if the job asked
# for it and streaming is not turned off in the state.
#
# Args...
#   - task :: The task hash ref from the pickup route. Its stream key says
#     if the job wants streaming.
#   - output_dir :: The dir the task's output is written to.
#
# Returns a started Monitoring::Sneck::DangerNoodle::Agent::Stream, or
# undef if not streaming.
#
# Example...
#   my $stream = $self->_stream( $task, '/var/db/dangernoodle_agent/outbox/4.partial' );
sub _stream {
	my ( $self, $task, $output_dir ) = @_;

	return undef if !$task->{stream};
	my $stream_setting = $self->{state}{stream};
	if ( defined($stream_setting) && !$stream_setting ) {
		return undef;
	}
	return undef if $task->{job_type} =~ /\A(?:sneck_fetch|api_key_update|inventory|keyring_update|cmdb_push)\z/;

	# As for requests, the new key first if there is one, then the old.
	my @keys = ( $self->{state}{api_key} );
	if ( defined( $self->{state}{api_key_new} ) ) {
		unshift( @keys, $self->{state}{api_key_new} );
	}
	my $url = $self->{state}{endpoint};
	$url =~ s/\Ahttp/ws/;

	my $stream = Monitoring::Sneck::DangerNoodle::Agent::Stream->new(
		ua         => $self->{ua},
		url        => $url . '/api/v1/task/' . $task->{id} . '/stream',
		headers    => { 'X-DangerNoodle-Name' => $self->full_name },
		api_keys   => \@keys,
		output_dir => $output_dir,
	);
	$stream->start;

	return $stream;
} ## end sub _stream

# _res_error

#
# Gets a error message from a response.
#
# Args...
#   - response :: A Mojo::Message::Response.
#
# Returns a string with the status code and the error from the JSON body,
# or the status message.
#
# Example...
#   _res_error($response);    # '409 task 4 is not pending'
sub _res_error {
	my ($response) = @_;

	my $json = eval { $response->json };
	my $error;
	if ( ref($json) eq 'HASH' && defined( $json->{error} ) ) {
		$error = $json->{error};
	} else {
		$error = $response->message;
	}

	return ( $response->code // 'no code' ) . ' ' . ( $error // '' );
} ## end sub _res_error

# _base_dir_perms
#
# Makes the base dir if it is not there and sets its mode and group, as
# base_dir_mode and base_dir_group say. Only the dir itself is changed.
# What is in it keeps its own modes, mostly 0600 and 0700.
#
# Args...
#   - base_dir :: The base dir.
#   - mode :: The mode as a octal string, such as '0750' or '750', or
#     undef for 0700. The owner must have rwx, and the group and others
#     may not write.
#   - group :: A group name or GID, or undef or '' for the group the
#     agent runs as.
#
# Returns nothing. Dies saying why if the mode or group is not valid, or
# the dir can not be made, chmoded, or chowned.
#
# Example...
#   _base_dir_perms( '/var/db/dangernoodle_agent', '0750', 'nagios' );
sub _base_dir_perms {
	my ( $base_dir, $mode, $group ) = @_;

	$mode //= '0700';
	if ( ref($mode) || $mode !~ /\A0?[0-7]{3}\z/ ) {
		die( 'base_dir_mode "' . $mode . "\" is not a octal mode such as 0750\n" );
	}
	my $mode_number = oct($mode);
	if ( ( $mode_number & oct('0700') ) != oct('0700') ) {
		die( 'base_dir_mode "' . $mode . "\" must give the owner rwx\n" );
	}
	if ( $mode_number & oct('0022') ) {
		die( 'base_dir_mode "' . $mode . "\" may not let the group or others write\n" );
	}

	my $gid;
	if ( !defined($group) || $group eq '' ) {
		$gid = ( split( ' ', $EGID ) )[0];
	} elsif ( $group =~ /\A[0-9]+\z/ ) {
		$gid = $group;
	} else {
		$gid = getgrnam($group);
		if ( !defined($gid) ) {
			die( 'base_dir_group "' . $group . "\" is not a group\n" );
		}
	}

	make_path( $base_dir, { mode => oct('0700') } );
	chown( -1, $gid, $base_dir )     or die( 'could not chown ' . $base_dir . ': ' . $OS_ERROR . "\n" );
	chmod( $mode_number, $base_dir ) or die( 'could not chmod ' . $base_dir . ': ' . $OS_ERROR . "\n" );

	return;
} ## end sub _base_dir_perms

# _user_agent
#
# Creates the Mojo::UserAgent used for the endpoint. TLS certificates are
# verified unless tls_insecure is true.
#
# Args...
#   - ca_file :: Optional CA file.
#   - tls_insecure :: If true, TLS certificates are not verified.
#
# Returns a Mojo::UserAgent.
#
# Example...
#   my $user_agent = _user_agent('/usr/local/etc/dangernoodle_ca.pem');
#   my $unverified = _user_agent( undef, 1 );
sub _user_agent {
	my ( $ca_file, $tls_insecure ) = @_;

	my $user_agent = Mojo::UserAgent->new;
	$user_agent->insecure(0);
	if ($tls_insecure) {
		$user_agent->insecure(1);
	}
	$user_agent->connect_timeout(30);
	$user_agent->inactivity_timeout(300);
	$user_agent->request_timeout(0);
	$user_agent->max_redirects(0);
	$user_agent->ca($ca_file) if defined($ca_file);

	return $user_agent;
} ## end sub _user_agent

# _log
#
# Prints a timestamped line to STDERR.
#
# Args...
#   - message :: The text to log.
#
# Returns nothing.
#
# Example...
#   _log('uploaded task 4');
sub _log {
	my ($message) = @_;

	$message =~ s/\n+\z//;
	my $timestamp = strftime( '%Y-%m-%dT%H:%M:%S', localtime );
	print STDERR $timestamp . ' ' . $message . "\n";

	return;
}

# _recently_sent
#
# Checks if what was last sent, as saved in inventory.status.json or sneck.json,
# matches what would be sent now and was sent recently enough that it
# need not be sent again.
#
# Args...
#   - sent :: Hash ref of what was last sent, hash, the SHA-256 hex hash,
#     and sent, seconds since the epoch. Either may be missing.
#   - hash :: The SHA-256 hex hash of what would be sent now.
#   - now :: The current time, seconds since the epoch.
#   - resend :: Seconds after which it is sent again even if unchanged.
#
# Returns...
#   1 if it is unchanged and was sent less than resend seconds ago,
#   otherwise 0.
#
# Example...
#   return 0 if _recently_sent( { hash => $hash, sent => time - 60 }, $hash, time, 86400 );
sub _recently_sent {
	my ( $sent, $hash, $now, $resend ) = @_;

	return 0 if !defined( $sent->{hash} );
	return 0 if $sent->{hash} ne $hash;

	my $sent_time = $sent->{sent} // 0;
	if ( $now - $sent_time < $resend ) {
		return 1;
	}
	return 0;
} ## end sub _recently_sent

# _task_canceled
#
# Checks if a poll response lists a task as canceled.
#
# Args...
#   - poll :: The decoded poll response hash ref, or undef if the poll
#     failed. Its cancel key is a array ref of task IDs.
#   - task_id :: The task ID to look for.
#
# Returns...
#   1 if the task is in the cancel list, otherwise 0.
#
# Example...
#   return 1 if _task_canceled( { cancel => [ 4, 7 ] }, 7 );
sub _task_canceled {
	my ( $poll, $task_id ) = @_;

	return 0 if !$poll;
	foreach my $canceled_id ( @{ $poll->{cancel} // [] } ) {
		if ( $canceled_id == $task_id ) {
			return 1;
		}
	}
	return 0;
} ## end sub _task_canceled

=head1 FUNCTIONS

=head2 sneckary_check

Checks a sneck cache against sneckary patterns, as described for
L</sneckary>. Returns a hash ref with C<result>, C<passed> or
C<failed>, and C<detail>.

    my $checked = Monitoring::Sneck::DangerNoodle::Agent::sneckary_check( $cache, ['http'] );

=cut

sub sneckary_check {
	my ( $cache, $patterns ) = @_;

	my @problems;
	my $matched_count = 0;
	foreach my $pattern ( @{$patterns} ) {
		my $kind         = undef;
		my $pattern_body = $pattern;
		if ( $pattern =~ /\A(check|compliance):(.*)\z/s ) {
			$kind         = $1;
			$pattern_body = $2;
		}
		my $regex = _sneckary_regex($pattern_body);
		if ( !defined($regex) ) {
			push( @problems, 'bad pattern "' . $pattern . '"' );
			next;
		}

		my @hits;
		if ( !defined($kind) || $kind eq 'check' ) {
			my $checks = {};
			if ( ref( $cache->{data}{checks} ) eq 'HASH' ) {
				$checks = $cache->{data}{checks};
			}
			foreach my $name ( sort( keys( %{$checks} ) ) ) {
				if ( $name =~ $regex ) {
					push( @hits, { kind => 'check', name => $name, item => $checks->{$name} } );
				}
			}
		} ## end if ( !defined($kind) || $kind eq 'check' )
		if ( !defined($kind) || $kind eq 'compliance' ) {
			my $tests = {};
			if ( ref( $cache->{data}{compliance} ) eq 'HASH' ) {
				$tests = $cache->{data}{compliance};
			}
			foreach my $name ( sort( keys( %{$tests} ) ) ) {
				my $control;
				if ( ref( $tests->{$name} ) eq 'HASH' ) {
					$control = $tests->{$name}{control};
				}
				if ( $name =~ $regex || ( defined($control) && !ref($control) && $control =~ $regex ) ) {
					push( @hits, { kind => 'compliance', name => $name, item => $tests->{$name} } );
				}
			}
		} ## end if ( !defined($kind) || $kind eq 'compliance')
		if ( !defined( $hits[0] ) ) {
			push( @problems, '"' . $pattern . '" matched nothing' );
			next;
		}

		foreach my $hit (@hits) {
			my $hit_kind = $hit->{kind};
			my $name     = $hit->{name};
			my $item     = $hit->{item};
			$matched_count++;
			my $exit;
			if ( ref($item) eq 'HASH' ) {
				$exit = $item->{exit};
			}
			if ( defined($exit) ) {
				if ( ref($exit) || $exit !~ /\A-?[0-9]+\z/ ) {
					$exit = undef;
				}
			}
			if ( defined($exit) && $exit == 0 ) {
				next;
			}
			# A waived compliance test exiting 1 to 3, warning to unknown, counts as ok.
			my $waived_failure = 0;
			if ( $hit_kind eq 'compliance' && $item->{waived} && defined($exit) ) {
				if ( $exit >= 1 && $exit <= 3 ) {
					$waived_failure = 1;
				}
			}
			next if $waived_failure;
			push( @problems, $hit_kind . ' ' . $name . ' exited ' . ( $exit // 'with no exit code' ) );
		} ## end foreach my $hit (@hits)
	} ## end foreach my $pattern ( @{$patterns} )

	if ( defined( $problems[0] ) ) {
		return { result => 'failed', detail => join( '; ', @problems ) };
	}

	return { result => 'passed', detail => $matched_count . ' ok' };
} ## end sub sneckary_check

# _sneckary_regex
#
# Turns a sneckary pattern into a regex: a whole name, a glob with *, or
# a regex wrapped in /.
#
# Args...
#   - pattern :: The pattern, without any check: or compliance: prefix.
#
# Returns a compiled regex, or undef if the pattern is empty or a bad
# regex.
#
# Example...
#   'CIS-5.2' =~ _sneckary_regex('CIS-5.*');    # true
sub _sneckary_regex {
	my ($pattern) = @_;

	return undef if !defined($pattern);
	return undef if $pattern eq '';
	if ( $pattern =~ /\A\/(.+)\/\z/s ) {
		my $inner_pattern = $1;
		my $regex         = eval { qr/$inner_pattern/ };
		return $regex;
	}
	my @glob_pieces = split( /\*/, $pattern, -1 );
	my @quoted_pieces;
	foreach my $glob_piece (@glob_pieces) {
		push( @quoted_pieces, quotemeta($glob_piece) );
	}
	my $glob = join( '.*', @quoted_pieces );

	return qr/\A$glob\z/;
} ## end sub _sneckary_regex

=head2 step_types

Returns the job types a task runs, its own, plus for a multi task those
of its steps, or for a ensure task those of its order. Unique.

    step_types( 'multi', { steps => [ { name => 'a', job_type => 'shell' } ] } );    # ( 'multi', 'shell' )

=cut

sub step_types {
	my ( $job_type, $details ) = @_;

	my @types = ( $job_type // '' );
	if ( $types[0] eq 'multi' && ref($details) eq 'HASH' && ref( $details->{steps} ) eq 'ARRAY' ) {
		foreach my $step ( @{ $details->{steps} } ) {
			next if ref($step) ne 'HASH';
			push( @types, $step->{job_type} // '' );
		}
	}
	if ( $types[0] eq 'ensure' ) {
		require System::Tasks::Type::ensure;
		push( @types, System::Tasks::Type::ensure::types($details) );
	}

	return uniq(@types);
} ## end sub step_types

=head2 check_job_types

Checks a C<job_types> value, a array ref of job types, one of
sneck_fetch, api_key_update, inventory, shell, ansible, script,
keyring_update, package_upgrade, package, service, repo, package_config,
files_deploy, repo_config, multi, ensure, reboot, or cmdb_push, or
each config unit's, such as kernel_config, see
L<System::Tasks::UnitConfig/units>. Undef is
fine, meaning every type. Dies if it is not valid.

Leaving out api_key_update means the API key can only be changed by
registering again.

    check_job_types( [ 'inventory', 'sneck_fetch', 'api_key_update' ] );

=cut

sub check_job_types {
	my ($job_types) = @_;

	return 1 if !defined($job_types);
	if ( ref($job_types) ne 'ARRAY' ) {
		die( '"job_types" must be a array of job types' . "\n" );
	}
	my @known_types
		= ( @JOB_TYPES, map { $_->{job_type} } @{ System::Tasks::UnitConfig::units() } );
	my %known = map { $_ => 1 } @known_types;
	foreach my $job_type ( @{$job_types} ) {
		if ( !defined($job_type) || ref($job_type) || !$known{$job_type} ) {
			die(      'unknown job type "'
					. ( $job_type // '' )
					. '" in "job_types", must be one of: '
					. join( ', ', @known_types )
					. "\n" );
		}
	}

	return 1;
} ## end sub check_job_types

=head2 check_signing

Checks the signing settings in a state hash ref, as listed under
L</STATE>. Fine if C<allowed_signers> is not set. Dies if it is set and
can not be read, or another setting is bad.

    check_signing( { allowed_signers => '/usr/local/etc/dangernoodle_allowed_signers', required_signatures => 2 } );

=cut

sub check_signing {
	my ($state) = @_;

	my $allowed_signers = $state->{allowed_signers};
	if ( defined($allowed_signers) ) {
		my $signers_bad = 0;
		if ( ref($allowed_signers) ) {
			$signers_bad = 1;
		} elsif ( $allowed_signers ne '' && !-r $allowed_signers ) {
			$signers_bad = 1;
		}
		if ($signers_bad) {
			die( '"allowed_signers" must be a readable file, "' . $allowed_signers . '" is not' . "\n" );
		}
	} ## end if ( defined($allowed_signers) )
	if ( defined( $state->{required_signatures} ) && $state->{required_signatures} !~ /\A[1-9][0-9]*\z/ ) {
		die( '"required_signatures" must be a positive integer' . "\n" );
	}
	my $unsigned = $state->{unsigned_job_types};
	if ( defined($unsigned) ) {
		my $unsigned_error
			= '"unsigned_job_types" must be a array of job types, of: ' . join( ', ', @JOB_TYPES ) . "\n";
		if ( ref($unsigned) ne 'ARRAY' ) {
			die($unsigned_error);
		}
		my %known;
		foreach my $known_type (@JOB_TYPES) {
			$known{$known_type} = 1;
		}
		foreach my $unsigned_type ( @{$unsigned} ) {
			if ( !defined($unsigned_type) || ref($unsigned_type) || !$known{$unsigned_type} ) {
				die($unsigned_error);
			}
		}
		foreach my $unsigned_type ( @{$unsigned} ) {
			if ( $unsigned_type eq 'keyring_update' ) {
				die(      '"unsigned_job_types" may not have keyring_update, as that would let anyone hand out keys'
						. "\n" );
			}
		}
	} ## end if ( defined($unsigned) )

	return 1;
} ## end sub check_signing

=head2 valid_name

Returns 1 if the slug, group, or instance name is valid, otherwise 0.
Only A-Z, a-z, 0-9, _, ., and - are allowed, no more than one - or . in
a row, and it may not start or end with _, ., or -.

=cut

sub valid_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 0 if $name !~ /\A[A-Za-z0-9](?:[A-Za-z0-9_.\-]*[A-Za-z0-9])?\z/;
	return 0 if $name =~ /[.\-]{2}/;
	return 1;
}

=head2 check_endpoint

Dies unless the endpoint is a https URL, or a http one with
C<allow_http> true.

    check_endpoint( 'https://dn.example.org:5443', 0 );

=cut

sub check_endpoint {
	my ( $endpoint, $allow_http ) = @_;

	if ( !defined($endpoint) || $endpoint !~ /\Ahttps?:\/\/[^\/]+/ ) {
		die( 'the endpoint must be a http or https URL' . "\n" );
	}
	if ( $endpoint =~ /\Ahttp:/ && !$allow_http ) {
		die( 'the endpoint is http, which sends the API key in the clear, this must be explicitly allowed' . "\n" );
	}

	return 1;
} ## end sub check_endpoint

=head2 inventory_hash

Returns a SHA-256 hex hash of a inventory report, as canonical JSON,
leaving out the entries of the sections in C<@VOLATILE_SECTIONS> that
are not permanent, and the fields in C<%VOLATILE_FIELDS>. Those change
on their own, as neighbors are talked to, Wi-Fi clients come and go,
and signals drift, so counting them would send the inventory on nearly
every collection. Permanent entries are kept, so adding or removing a
static ARP or bridge entry still counts as a change. Without those, it
is the SHA-256 of the report's canonical JSON.

    my $hash = inventory_hash($report);

=cut

# Report sections whose entries come and go on their own, of which only
# the permanent ones count for inventory_hash. Wi-Fi clients and the
# networks seen have none.
our @VOLATILE_SECTIONS = qw(arp bridge_fdb wireless_stations wireless_seen);

# Report sections to fields of their entries that change on their own,
# left out for inventory_hash.
our %VOLATILE_FIELDS = ( wireless_interfaces => [qw(signal tx_bitrate)] );

sub inventory_hash {
	my ($report) = @_;

	my %copy = %{$report};
	foreach my $section (@VOLATILE_SECTIONS) {
		next if ref( $copy{$section} ) ne 'ARRAY';
		$copy{$section} = [ grep { ref($_) eq 'HASH' && $_->{permanent} } @{ $copy{$section} } ];
	}
	foreach my $section ( keys(%VOLATILE_FIELDS) ) {
		next if ref( $copy{$section} ) ne 'ARRAY';
		my @entries;
		foreach my $entry ( @{ $copy{$section} } ) {
			if ( ref($entry) ne 'HASH' ) {
				push( @entries, $entry );
				next;
			}
			my %entry_copy = %{$entry};
			delete( @entry_copy{ @{ $VOLATILE_FIELDS{$section} } } );
			push( @entries, \%entry_copy );
		}
		$copy{$section} = \@entries;
	} ## end foreach my $section ( keys(%VOLATILE_FIELDS) )

	return sha256_hex( JSON->new->utf8->canonical(1)->encode( \%copy ) );
} ## end sub inventory_hash

=head2 sneck_hash

Returns a SHA-256 hex hash of a decoded sneck cache, leaving out what
changes on every run without meaning anything, which is the time, run
times, when compliance checks last ran, if they were cached, and debug
checks.

    my $hash = sneck_hash($cache);

=cut

sub sneck_hash {
	my ($cache) = @_;

	my $data = {};
	if ( ref( $cache->{data} ) eq 'HASH' ) {
		$data = $cache->{data};
	}
	my %copy = %{$data};
	foreach my $volatile_key (qw(time run_time debugs)) {
		delete( $copy{$volatile_key} );
	}
	foreach my $type (qw(checks compliance)) {
		next if ref( $copy{$type} ) ne 'HASH';
		my %items;
		foreach my $name ( keys( %{ $copy{$type} } ) ) {
			my %item;
			if ( ref( $copy{$type}{$name} ) eq 'HASH' ) {
				%item = %{ $copy{$type}{$name} };
			}
			foreach my $volatile_key (qw(run_time last_ran cached)) {
				delete( $item{$volatile_key} );
			}
			$items{$name} = \%item;
		} ## end foreach my $name ( keys( %{ $copy{$type} } ) )
		$copy{$type} = \%items;
	} ## end foreach my $type (qw(checks compliance))

	my $copy_json = JSON->new->utf8->canonical(1)->encode( { version => $cache->{version}, data => \%copy } );

	return sha256_hex($copy_json);
} ## end sub sneck_hash

=head2 load_state

Reads a JSON file and returns the decoded hash ref. Dies on failure.

=cut

sub load_state {
	my ($file) = @_;

	my $raw = read_file( $file, binmode => ':raw', err_mode => 'quiet' );
	if ( !defined($raw) ) {
		die( 'failed to open ' . $file . ': ' . $OS_ERROR . "\n" );
	}

	my $state = eval { JSON->new->utf8->decode($raw) };
	if ( ref($state) ne 'HASH' ) {
		my $error = 'failed to parse ' . $file;
		if ($EVAL_ERROR) {
			$error .= ': ' . $EVAL_ERROR;
		}
		die( $error . "\n" );
	}

	return $state;
} ## end sub load_state

=head2 task_details

Turns a task's job details as the server hands them out into what
L<System::Tasks> takes. The server sends the config of a type set up
from one as base64 JSON in C<files>, as C<config.json>, already as
System::Tasks takes it, its flags included, see
L<System::Tasks/TASK TYPES>. Only the passwords are handed out apart, so
they are filled in here.

For the C<*_config> types, files_deploy, and gen_config, C<files> is
replaced by C<config>, decoded from C<config.json>. Then...

- user_config :: The hash each C<password_hash_secret> names, in
C<user_passwords.json>, a hash of C<users>, names to hashes, and
C<jails>, jail names to the same, becomes its C<password_hash>.

- bmc_config :: The password each C<password_secret> names, in
C<bmc_passwords.json>, a hash of C<users>, names to passwords, becomes
its C<password>.

A ensure task's C<files> become C<configs>, decoded from
C<configs.json>, a hash of config vars to their configs, those of the
users and bmc vars getting their passwords as above. A multi task has
the details of each step turned the same way. Any other is left as it
is, so the C<files> of a shell or script task are left for the command.

Returns the new job details, the ones given being left unchanged. Dies if
a file is not valid JSON or not a hash, or a password named is not
there.

    task_details( 'service_config', { files => { 'config.json' => $base64 }, dry_run => 1 } );
    # { config => { state => { nginx => 'enabled_started' }, on_change => 'reload' }, dry_run => 1 }

=cut

sub task_details {
	my ( $job_type, $details ) = @_;

	return $details if ref($details) ne 'HASH';
	my %converted = %{$details};

	if ( $job_type eq 'multi' ) {
		return \%converted if ref( $details->{steps} ) ne 'ARRAY';
		my @steps;
		foreach my $step ( @{ $details->{steps} } ) {
			if ( ref($step) ne 'HASH' || !defined( $step->{job_type} ) || ref( $step->{job_type} ) ) {
				push( @steps, $step );
				next;
			}
			push( @steps, { %{$step}, details => task_details( $step->{job_type}, $step->{details} ) } );
		}
		$converted{steps} = \@steps;
		return \%converted;
	} ## end if ( $job_type eq 'multi' )

	my $files = $details->{files};
	return \%converted if ref($files) ne 'HASH';

	if ( $job_type eq 'ensure' ) {
		delete( $converted{files} );
		return \%converted if !defined( $files->{'configs.json'} );
		my $configs = _decode_file( $files, 'configs.json' );
		require System::Tasks::Type::ensure;
		my $var_types = System::Tasks::Type::ensure::var_types();
		foreach my $name ( sort( keys( %{$configs} ) ) ) {
			die( 'the ' . $name . " config in configs.json is not a hash\n" ) if ref( $configs->{$name} ) ne 'HASH';
			_fill_passwords( $var_types->{$name} // '', $configs->{$name}, $files );
		}
		$converted{configs} = $configs;
		return \%converted;
	} ## end if ( $job_type eq 'ensure' )

	# not set up from a config, such as shell, so its files are for the command
	if ( !$CONFIG_TYPES{$job_type} && !defined( System::Tasks::UnitConfig::unit_of($job_type) ) ) {
		return \%converted;
	}
	delete( $converted{files} );
	if ( defined( $files->{'config.json'} ) ) {
		my $config = _decode_file( $files, 'config.json' );
		_fill_passwords( $job_type, $config, $files );
		$converted{config} = $config;
	}

	return \%converted;
} ## end sub task_details

# _fill_passwords
#
# Puts the passwords the server hands out apart from a config into it,
# see task_details: for user_config, each password_hash_secret of the
# host's users and each jail's becomes the password_hash given for it in
# user_passwords.json, and for bmc_config, each password_secret of its
# users the password given in bmc_passwords.json. Other types are left
# as they are.
#
# Args...
#   - job_type :: The job type the config is for, such as 'user_config'.
#   - config :: The decoded config hash ref, changed in place.
#   - files :: Hash ref of file names to their base64, as in the job
#     details, for the passwords file.
#
# Returns nothing. Dies if a password named is not there, or the
# passwords file is not valid JSON or not a hash.
#
# Example...
#   _fill_passwords( 'user_config', $config, { 'user_passwords.json' => $base64 } );
#   # $config: { users => { deploy => { uid => 2001, password_hash => '$6$...' } } }
sub _fill_passwords {
	my ( $job_type, $config, $files ) = @_;

	if ( $job_type eq 'bmc_config' && ref( $config->{users} ) eq 'HASH' ) {
		my $passwords = {};
		if ( defined( $files->{'bmc_passwords.json'} ) ) {
			$passwords = _decode_file( $files, 'bmc_passwords.json' )->{users};
		}
		foreach my $name ( sort( keys( %{ $config->{users} } ) ) ) {
			my $user = $config->{users}{$name};
			next if ref($user) ne 'HASH' || !exists( $user->{password_secret} );
			my $password;
			if ( ref($passwords) eq 'HASH' ) {
				$password = $passwords->{$name};
			}
			die( 'no password was handed out for BMC user ' . $name . "\n" ) if !defined($password);
			delete( $user->{password_secret} );
			$user->{password} = $password;
		} ## end foreach my $name ( sort( keys( %{ $config->{users...}})))
	} ## end if ( $job_type eq 'bmc_config' && ref( $config...))

	if ( $job_type eq 'user_config' ) {
		my $passwords = {};
		if ( defined( $files->{'user_passwords.json'} ) ) {
			$passwords = _decode_file( $files, 'user_passwords.json' );
		}
		# the host's users and each jail's, with the hashes handed out for them
		my @targets = ( { entries => $config, hashes => $passwords->{users}, where => '' } );
		if ( ref( $config->{jails} ) eq 'HASH' ) {
			foreach my $jail ( sort( keys( %{ $config->{jails} } ) ) ) {
				my $jail_hashes;
				if ( ref( $passwords->{jails} ) eq 'HASH' ) {
					$jail_hashes = $passwords->{jails}{$jail};
				}
				push( @targets,
					{ entries => $config->{jails}{$jail}, hashes => $jail_hashes, where => ' in jail ' . $jail } );
			}
		} ## end if ( ref( $config->{jails} ) eq 'HASH' )
		foreach my $target (@targets) {
			my $entries = $target->{entries};
			next if ref($entries) ne 'HASH' || ref( $entries->{users} ) ne 'HASH';
			foreach my $name ( sort( keys( %{ $entries->{users} } ) ) ) {
				my $entry = $entries->{users}{$name};
				next if ref($entry) ne 'HASH' || !defined( $entry->{password_hash_secret} );
				my $hash;
				if ( ref( $target->{hashes} ) eq 'HASH' ) {
					$hash = $target->{hashes}{$name};
				}
				die( 'no password hash was handed out for user ' . $name . $target->{where} . "\n" )
					if !defined($hash);
				delete( $entry->{password_hash_secret} );
				$entry->{password_hash} = $hash;
			} ## end foreach my $name ( sort( keys( %{ $entries->{users...}})))
		} ## end foreach my $target (@targets)
	} ## end if ( $job_type eq 'user_config' )

	return;
} ## end sub _fill_passwords

# _decode_file
#
# Decodes a JSON file the server handed out in the job details.
#
# Args...
#   - files :: Hash ref of file names to their base64.
#   - file :: The file's name, such as 'services.json'.
#
# Returns its hash ref. Dies if it is not valid JSON or not a hash.
#
# Example...
#   _decode_file( { 'config.json' => encode_base64('{"state":{}}') }, 'config.json' );    # { state => {} }
sub _decode_file {
	my ( $files, $file ) = @_;

	my $decoded = eval { decode_json( decode_base64( $files->{$file} ) ) };
	die( $file . " is not valid JSON\n" ) if !defined($decoded);
	die( $file . " is not a hash\n" )     if ref($decoded) ne 'HASH';

	return $decoded;
}

=head2 task_env

Returns a hash ref of the env vars every command of a task gets, for
L<System::Tasks/run>...

- DANGERNOODLE_TASK_ID :: The task's ID.

- DANGERNOODLE_JOB_ID :: The job's ID, or empty if it has none.

- DANGERNOODLE_FOR_FULL_NAME, DANGERNOODLE_FOR_SLUG,
DANGERNOODLE_FOR_GROUP, DANGERNOODLE_FOR_INSTANCE,
DANGERNOODLE_FOR_HOSTNAME :: For a delegated chain link, from the C<for>
its pickup gave, which instance it runs for. Each is left out if missing
or not made of only letters, digits, and C<_ . : ->, starting with a
letter or digit, so it can not be taken as a option, as another agent
may have said what it is and the server does not sign them.

    task_env( { id => 4, job_id => 2, for => { full_name => 'www:web:web-01', slug => 'www', hostname => 'web-01' } } );
    # { DANGERNOODLE_TASK_ID => 4, DANGERNOODLE_JOB_ID => 2, DANGERNOODLE_FOR_FULL_NAME => 'www:web:web-01', ... }

=cut

sub task_env {
	my ($task) = @_;

	my %env = (
		DANGERNOODLE_TASK_ID => $task->{id},
		DANGERNOODLE_JOB_ID  => $task->{job_id} // '',
	);
	my $for = $task->{for};
	return \%env if ref($for) ne 'HASH';
	foreach my $key (qw(full_name slug group instance hostname)) {
		my $value = $for->{$key};
		next if !defined($value) || ref($value) || $value !~ /\A[A-Za-z0-9][A-Za-z0-9_.:\-]{0,252}\z/;
		$env{ 'DANGERNOODLE_FOR_' . uc($key) } = $value;
	}

	return \%env;
} ## end sub task_env

=head2 save_state

Writes a hash ref to a JSON file atomically with mode 0600. A symlink is
written through, so its target changes and the link stays. Dies on
failure.

=cut

sub save_state {
	my ( $file, $state ) = @_;

	# The rename below would replace a link with a file, such as the links
	# OpenWrt's init script makes in the base dir to files kept on flash.
	if ( -l $file ) {
		$file = File::Spec->rel2abs( readlink($file), dirname($file) );
	}

	# Written to a temp file, then renamed into place.
	my $written = write_file(
		$file,
		{ binmode => ':raw', atomic => 1, perms => oct('0600'), err_mode => 'quiet' },
		JSON->new->utf8->canonical(1)->pretty->encode($state)
	);
	if ( !$written ) {
		die( 'failed to write ' . $file . ': ' . $OS_ERROR . "\n" );
	}

	return 1;
} ## end sub save_state

=head1 AUTHOR

Zane C. Bowers-Hadley, C<< <vvelox at vvelox.net> >>

=head1 BUGS

Please report any bugs or feature requests to
L<https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/issues>.

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by Zane C. Bowers-Hadley.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut

1;
