package Monitoring::Sneck::DangerNoodle::Jobs;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use Monitoring::Sneck::DangerNoodle::Names qw(full_name valid_name strip_error);
use Monitoring::Sneck::DangerNoodle::Secrets;
use Monitoring::Sneck::DangerNoodle::CMDB;
use Crypt::JSON::Sign;
use Monitoring::Sneck::DangerNoodle::Signing;
use Monitoring::Sneck::DangerNoodle::Keys;
use Monitoring::Sneck::DangerNoodle::AgentBuilds;
use Monitoring::Sneck::DangerNoodle::Inventory ();
use Monitoring::Sneck::DangerNoodle::Units     ();
use List::Util                                 qw(first shuffle uniq);
use Monitoring::Sneck::DangerNoodle::Target
	qw(compile_targets instance_matches compile_patterns patterns_match validate_patterns);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Jobs - job creation, cancelation, and timeout handling

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Jobs;

    my $jobs = Monitoring::Sneck::DangerNoodle::Jobs->new( schema => $schema, config => $dn->config );

    my $job = $jobs->create(
        job_type    => 'shell',
        job_details => { run => 'uptime' },
        group_targets => ['web'],
        created_by    => 'jdoe',
    );

    $jobs->cancel( $job->id );

    my $swept = $jobs->sweep;

=head1 STAGES

A job can run in stages, each released only once the one before it has
finished.

Canaries go first, as stage 0. They are the targets matching a
C<canary> pattern, matched against full names, or C<canary_count>
targets picked at random. C<canary_count> is a number or a percent of
the targets and must come to less than all of them. Any failure among
the canaries halts the job.

The rest are split into stages of C<batch> targets (a number or a
percent of them), or all go in one stage without it. With C<spread_by>,
no stage holds two targets on the same hypervisor, in the same chassis,
behind the same switch, or with the same value of a CMDB var, see
L</spread_key>, so both halves of a pair never go down together, which can mean more stages
than C<batch> alone would. The job halts if
more tasks of a batch fail than C<max_failures> (a number or a percent
of the batch, default 0). Failed, errored, timed out, lost, and
no_reboot all count as failures. The value forms are in
L</validate_stages>.

Halting cancels the held tasks. The sweeper releases finished stages,
so they move on within C<sweep_interval> seconds. L</release> is the
manual path, and the only way out of a halt. The pickup timeout of a
held task starts when its stage is released.

=head1 SNECKARY

A sneckary makes the canaries also prove themselves through sneck. The
job's C<sneckary> patterns are sent to the agent with each canary task.
Once the task's command finishes, the agent waits up to
C<sneckary_timeout> seconds, default 420, for sneck to run again and
update its cache, then checks every sneck check and compliance test
matching the patterns in it.

Patterns are whole names, globs, or regexes, the same as targets,
matched against check names, and compliance test names and controls. A
C<check:> or C<compliance:> prefix limits one to that kind. It passes if
every pattern matches something and everything matched is ok, a
compliance test waived by the sneck config counting as ok.

The agent reports C<passed>, C<failed>, or C<timed_out>, stored on the
task as C<sneckary> along with C<sneckary_detail>. A canary whose
sneckary did not pass is a failure, halting the job, even if its command
succeeded. An agent too old to know of sneckaries reports nothing, which
is a failure too.

=head1 SOAK

A soak holds the stage after the canaries until their change has lasted
C<soak> seconds in service, rather than only passing right after it.
It needs canaries. Once the canaries have ended and passed their other
gates, the sweeper, through L</soak_canaries>, takes each in turn.

- Start :: The soak starts with the first inventory from the canary
collected after its task was picked up, as for L</VERIFYING>. What the
inventory history shows changed in between is what must hold, each row
and the fields whose values changed, saved as C<soak_rows>. Types and
fields that change on their own, C<soak_skip> types, C<%SOAK_SKIP_FIELDS>,
and each type's volatile fields, such as vulnerabilities,
C<update_version>, and a Wi-Fi signal, are left out, as are types with
no history and, for a history mode of C<track> or C<presence>, fields
whose changes are not logged.

- Holding :: Each of those fields still has the value it was changed to,
sneck results are not older than C<sneck_stale>, and no sneck check has
been anything but ok since the clock started. With a C<sneckary>, only
the checks its patterns match count, each pattern having to match one,
and C<compliance:> ones are left out. Without, every check counts.

- Passing :: C<soak> seconds have gone by since the clock started, and
an inventory collected since then has come, so the change was seen to
last. Agents resend their inventory at least daily, so this can take up
to a day more, which an inventory job cuts short.

What a canary failing its soak does is C<soak_fail>.

- halt :: The default. The task's C<soak> becomes C<failed>, with why
in C<soak_detail>, and the job halts, as when a canary fails.

- hold :: The stage stays held, with why in C<soak_detail>, and the
clock starts again, so it passes once the canary has held for C<soak>
seconds after the last problem. A rolled back change holds it until
put back.

C<job release> goes on regardless, marking those still soaking
C<skipped>.

=head1 VERIFYING

A config task that ends ok is checked against the inventory its agent
sends after it, which agents do after any config task. The task's
C<verify> starts as C<pending>, and the sweeper, once the instance has
inventory newer than the task's pickup, works out the drift of the CMDB
vars it set up, those of C<%VERIFY_VARS>, or for a unit from another
distro its own var, see L<Monitoring::Sneck::DangerNoodle::Units>, the
steps' for a multi or ensure job, see
L<Monitoring::Sneck::DangerNoodle::CMDB/Drift>. It is
C<verified> if none drifted, C<drifted> if any did, with the rows not
ok in C<verify_detail>, or C<unknown> if any could not be told, the
instance has no CMDB system, or no inventory came within
C<$VERIFY_WAIT> seconds, default 3600. A kernel param waiting on a
reboot counts as done. Dry runs and steps are not checked.

The vars are checked as they are when verified, so a CMDB change in
between is checked rather than the one delivered.

With C<verify_gate>, a stage is not over while any of its tasks is
pending, and a drifted task is a failure, the same as a failed one, so
a drifted canary halts the job. An unknown one is not.

=head1 FAILURE CORRELATION

When some tasks of a job fail, the inventory of the failed targets is
compared with that of the ones that succeeded, turning a halted rollout
into a lead. See L</task_outcomes> for what counts as which, and
L</correlate> for the scoring. Each instance is boiled down to
features, C<type.field=value> strings, by C<%CORRELATE_FEATURES>.

- system :: C<os_release>, C<distro_version>, C<kernel>, C<arch>,
C<system_vendor>, C<system_product>, C<board_name>, C<bios_version>,
C<virtualization>, C<mac_mode>, and C<kernel_lockdown>.

- cpus :: C<model> and C<microcode>.

- packages :: The host's own, as C<packages.NAME=VERSION>.

- kernel_modules :: Those loaded, as C<kernel_modules.name=NAME>.

- firmware :: C<firmware.driver=DRIVER VERSION> and
C<firmware.firmware=MODEL VERSION>, with the vendor, else the kind, in
place of a missing model, as the BMC often has none. BIOS rows give
none, as C<bios_version> of C<system> already covers it.

- network_interfaces :: C<driver>.

- repos :: Those enabled, as C<repos.url=URL>.

Identifiers, such as serials, addresses, and names, are left out, as
they set every host apart. The inventory is taken as it was when the job
was made, see L<Monitoring::Sneck::DangerNoodle::Inventory/AS OF>, so
what a failed task changed does not count, or as it is now when the
history does not go back that far. With few targets, many features set
them apart by chance, so these are leads, not causes.

=head1 TARGETING BY DRIFT

With C<drifted>, a config job only goes to the instances its targets
match whose drift for the vars it sets up, as for L</VERIFYING>, is not
all ok, so a job fixing drift leaves alone the hosts that need nothing.
Unknown counts, as it can not be told they need nothing. The drift is
worked out by the daemon at create, so the job keeps the instances it
had, and a rerun runs on them again. The job records C<drifted>.

=head1 PAUSING

A paused instance is left out of new jobs and cron runs unless
C<include_paused> is given, and its agent is handed no tasks, so ones it
already had wait until it is resumed or time out. A pause may have an end
time, after which the sweeper resumes it.

=head1 SIGNING

Every job gets a signing payload when it is created, see
L<Monitoring::Sneck::DangerNoodle::Signing>. Its window starts at the
job's start time if it has one, otherwise when it was created, and ends
at its expire time, otherwise C<signed_job_window> seconds after the
start.

The payload pins the secret values and CMDB configs each instance gets,
as hashes, so creation fails if any cannot be fetched. It is
kept encrypted with the secret key, see
L<Monitoring::Sneck::DangerNoodle::Secrets/seal>. The endpoint checks
what it fills in at pickup against it for signed jobs, erroring the task
if anything changed since the job was created.

If C<required_signatures> is set and the job type is not in
C<unsigned_job_types>, the job is created with C<awaiting_signatures>
true and its first stage held, so agents are handed nothing. Once
L</sign> has added enough signatures, the stage is released, starting
the pickup timeout. Tasks still held when the window ends time out.

=head1 MULTI

A multi job runs several steps on each instance, one after another, in a
single task, each step being what a job of its type would do. Its
details are:

- steps :: Array of 1 to 50 step hashes, as below.

- on_failure :: The default for the steps. Default :: stop

- dry_run :: Every step is a dry run. Shell, script, and ansible steps
are not run.

- confirm, confirm_paths, confirm_notify :: See L</CONFIRM>. These are
for the job only, never a step's own details.

Each step is a hash of:

- name :: Letters, digits, and C<_ . ->, starting with a letter or
digit, unique within the job. Required.

- job_type :: Any type but keyring_update, api_key_update, inventory,
sneck_fetch, multi, ensure, reboot, cmdb_push, and agent_update. Required.

- details :: Its job details, checked as for a job of that type.

- on_failure :: C<stop> (the rest are not run), C<continue> (the rest
run but the task fails), or C<ignore> (treated as fine). Default :: the
job's C<on_failure>

- when :: Only run it by how an earlier step went: C<changed:NAME>,
C<unchanged:NAME>, or C<failed:NAME>, by how the named step went. A step
not run, as its condition was not met or an earlier one stopped the
rest, meets none of these. C<rollback> makes it a rollback step, only
run if the job's C<confirm> window ends in a rollback, see L</CONFIRM>.
It needs C<confirm>, may not have its own C<on_failure>, and no other
step's C<when> may name it.

- timeout :: Seconds it may take, at most what is left of the run
timeout.

- changed_exit :: For shell, script, and ansible, an exit, 1 to 255,
that means it changed something and is fine. Exit 0 then means it
changed nothing. Without it, any success counts as changed.

A step changed something if it installed, upgraded, removed, wrote,
set, loaded, or the like. Refreshing a package database alone is not a
change. Agents report how each step went, which is kept with the task
as C<step_results>.

Creating one needs C<job.create.multi> plus what a job of each step's
type and details needs. It needs signing if any of its steps' types do.
Secrets and CMDB configs are handed out per step, and pinned as
C<STEP/NAME> when signed. A template or cron may only be signed if every
step's type can be.

=head1 ENSURE

An ensure job makes sure each instance is as its CMDB system says. It
runs the job type that sets up each CMDB var its system has, in order,
as steps of one task, the same as a multi job's. This maps each var to
the job type that sets it up:

- repos :: repo_config

- kernel :: kernel_config

- zfs :: zfs_config

- mounts :: mount_config

- packages :: package_config

- locale :: locale_config

- users :: user_config

- files :: files_deploy

- services :: service_config

- logging :: logging_config

- shares :: share_config

- dhcp_server :: dhcp_server_config

- time :: time_config

- boot :: boot_config

- bmc :: bmc_config

Its details are:

- order :: Array of the vars above, in the order to set them up, those
left out not being set up. Filled in from the C<ensure_order> config
setting if not given. The default puts shares and time after the
services and packages they need, and boot and bmc last, as neither
keeps the rest from being set up. Default :: repos, kernel, zfs,
mounts, packages, locale, users, files, services, logging, shares,
dhcp_server, time, boot, bmc

- on_failure :: What a step failing does, as for a multi job. Default ::
stop

- dry_run, force, allow_remove, update_db, allow_full, include_phased,
remove_home, allow_move_home, allow_daemon_change, allow_boot_params,
allow_bmc_network, on_change :: Handed to the steps whose types take
them.

- confirm, confirm_paths, confirm_notify :: For the task as a whole, see
L</CONFIRM>. Not handed to the steps.

Creating one needs C<job.create.ensure> plus what a job of each type in
its order needs with those details, such as
C<job.create.package_config.remove> with C<allow_remove>. As what it
hands out differs per instance, a template or cron of one cannot be
signed.

=head1 CONFIRM

A job can have its agents confirm they can still reach the server once
its task has made its changes, putting things back if not. This guards
against a bad firewall, sshd, or network change cutting a host off. Its
details may have these, for every type but sneck_fetch, api_key_update,
inventory, keyring_update, reboot, and cmdb_push:

- confirm :: Seconds, 1 to 3600. After the last step finishes, the agent
has this long to reach the server on a new connection. If it cannot, it
rolls back. Must be less than the run timeout, as the wait counts
against it.

- confirm_paths :: Array of 1 to 100 absolute paths or globs, each at
most 1024 characters, without C<..> parts or newlines. The agent copies
these before the first step and puts them back on a rollback. Files a
files_deploy step writes or deletes are always backed up, so this is
only needed for files changed some other way, such as by a script.
Needs C<confirm>.

- confirm_notify :: Hash of service names to C<restart> or C<reload>,
done after a rollback. Needs C<confirm>.

A rollback puts the backed up files back, runs any multi steps with
C<when> set to C<rollback>, then restarts or reloads services. The task
then fails with exit 1, unless it already failed some other way, and
the agent reports C<rolled_back> and C<rollback_detail>, kept with the
task. Each is undef for a task without a confirm window.

Files in the CMDB C<files> var may have a C<confirm> of their own, see
L<Monitoring::Sneck::DangerNoodle::ManagedFiles>, giving a task that
changes them a confirm window even without one here. The longest wins.

Confirming only shows the agent can reach the server. It says nothing
of whether inbound SSH still works.

    my $job = $jobs->create(
        job_type    => 'shell',
        job_details => {
            run            => 'cp /var/tmp/pf.conf.new /etc/pf.conf && pfctl -f /etc/pf.conf',
            confirm        => 60,
            confirm_paths  => ['/etc/pf.conf'],
            confirm_notify => { pf => 'reload' },
        },
        group_targets => ['fw'],
    );

=head1 KEYRINGS

A keyring_update job hands agents the keys in the key table, see
L<Monitoring::Sneck::DangerNoodle::Keys>, so their signature checks also
count them. Its details may give C<users>, limiting it to their keys.
When the job is created, these are filled in:

- keys :: Array of hashes of C<user>, C<public_key>, and
C<valid_before> (UTC as C<YYYY-MM-DDTHH:MM:SSZ>, or null).

- not_after :: Epoch seconds the keyring runs out at, from
C<keyring_lifetime>, or null for never.

Those are signed with the rest of the job, which needs signing the same
as any other. A rerun fills the keys in again from the table.

The job ID is the keyring's serial. Agents only install a keyring newer
than the one they have, and say which they have when they poll.

=head1 REBOOT

A reboot job has its agents reboot. The agent runs C<shutdown -r +DELAY>,
reports the task done once that is scheduled, and runs no other tasks
until it has rebooted, so they are not cut off partway. Its details
are:

- delay :: Whole minutes from 1 to 1440 before rebooting. Default :: 1

It may not have a confirm window, nor be a step of a multi job, as the
agent goes away with the reboot. Agents send when they last booted with
each poll, kept as the instance's C<boot_time>.

    my $job = $jobs->create( job_type => 'reboot', job_details => { delay => 5 }, group_targets => ['web'] );

=head1 AGENT UPDATES

A agent_update job has its agents replace themselves with a agent build,
a fatpacked agent built on the server, see
L<Monitoring::Sneck::DangerNoodle::AgentBuilds>. Its details are:

- build :: The build's ID, or C<latest> for the newest good one at the
time the job, template, or cron is made. Required.

- include_unpacked :: Also update agents not running as a fatpacked
file, such as those installed via cpanm or a package. The installed
script is overwritten, so the next package upgrade puts it back.

- confirm :: Seconds the new agent has to reach the server once started,
or it puts the old one back. Default :: C<agent_update_confirm> from the
config. It always has one, and confirm_paths and confirm_notify may not
be given.

C<sha256> and C<bytes> of the build are filled in, so a signature covers
the exact file. Given, as when a job is made from stored details, they
must match.

The agent fetches the build from C</api/v1/agent_build/:sha256>, checks
its size and hash, and runs it with C<selftest>, which must exit 0 with
nothing on stderr within the confirm window. Only then is it put in
place, and the agent reports the task and exits for init to start the
new one.

Targets whose agents already run the build are left out, as are those
not running as a fatpacked file unless C<include_unpacked> is set. Agents
send both with each poll, see L</instances>.

It may not be a step of a multi job.

    my $job = $jobs->create( job_type => 'agent_update', job_details => { build => 'latest' }, slug_targets => ['*'] );

=head1 CHAINS

A job may have follow-up jobs made along with it, its chain, for what
one multi task cannot do. For example, upgrade, reboot, then verify
once the agent is back. Each link after the first job is a job of its
own, its values from a template. It runs on the instances the link
before it got a task in, less those its own job type or CMDB settings
leave out, so an instance's chain ends where its agent will not run the
next type.

A link's tasks are made held, each pointing at the task before it on
the same instance via C<parent_task_id>, and are moved on one by one,
per instance, by L</advance_chains>. How each follows is kept in the
link job's C<chain_link>:

- when :: Which ending of the task before sends the instance on:
C<succeeded> (ok, with any sneckary passed), C<failed> (any other end
but canceled), or C<always>. Default :: succeeded

- after_reboot :: If true, wait until the instance's C<boot_time> is
after the task before was picked up, as its agent sends with each poll.
Agents too old to send one never count as rebooted.

- reboot_timeout :: Seconds from 60 to 86400 to wait for that reboot
before the task becomes C<no_reboot>, a failure. Only with
C<after_reboot>. Default :: 3600

- delay :: Seconds from 0 to 86400 to wait after the task before ended.
Default :: 0

- barrier :: If true, the link runs on its own targets, as one job, once
everything before it is done, see L</BARRIERS>. C<when> is then for the
job before as a whole, and C<delay> from when it ended. Not with
C<after_reboot>.

- require :: For a barrier, how many tasks of the job before must be ok
for it to have succeeded: C<all>, a count, or a percent from 1% to
100%. Default :: all

- only_succeeded :: For a barrier, cancel the tasks of instances that
were not ok in the job before.

- delegate :: If true, the link runs on the one instance its template
targets, once per instance coming through, see L</DELEGATES>.

A task before that was canceled cancels the rest of that instance's
chain whatever C<when> says, so canceling or halting the first job stops
it. Canceling any job of a chain cancels every link after it, on
whatever instances, as they cannot go on without it. Releasing a halted
job brings back the chain tasks canceled with it.

Every job of a chain has C<chain_head_id>, the ID of the first, and
C<chain_position>, 0 for the first. C<dangernoodle extend> counts chains
still going, and those going longer than C<chain_max_age> as stale, and
a chain is only pruned as a whole, see
L<Monitoring::Sneck::DangerNoodle::Prune>.

A link may not have its own start or expire. Only a barrier has its own
targets and stages, see L</BARRIERS>, and only a delegated link its own
targets, see L</DELEGATES>. A link needs signing like any other job. One
whose C<template_signature> says its template's signature covers it is
not held, see L<Monitoring::Sneck::DangerNoodle::Templates/signature_for>.
The signing window of a held link starts when the chain is made, so
with signing enforced a link reached after C<signed_job_window> is
refused by agents.

A chain may be rerun from any job of it, once it is done, as a new
chain. To rerun, give L</create> the values of the job to start from,
with links built from the old jobs after it, each carrying C<rerun_of>.
A rerun that starts from a delegated link is made with C<delegate_for>,
the instances it ran for. A barrier whose job before is a rerun counts
a C<require> count higher than that job's tasks as all of them, as a
rerun chain may be smaller.

    my $job = $jobs->create(
        job_type      => 'package_upgrade',
        job_details   => { full => 1 },
        group_targets => ['web'],
        links         => [
            { values => { job_type => 'reboot' } },
            { values => { job_type => 'inventory' }, after_reboot => 1, reboot_timeout => 900 },
        ],
    );

=head1 BARRIERS

A link with C<barrier> runs on its own targets, in its own stages, from
its template's, as one job, rather than following each instance. For
example, upgrading the db hosts, then once they are done, the web hosts. Its
targets are resolved and its tasks made when the chain is, and it has
C<chain_held> set, its tasks held as a whole.

Once every job before it in the chain is done, none halted, and its
C<delay> has passed since the last task ended, the job just before it
is looked at as a whole. It succeeded if at least C<require> of its
tasks are C<ok> with any sneckary passed, a percent being rounded up,
see L</CHAINS>. A job with no tasks counts as succeeded. If its C<when>
takes that, C<chain_held> is cleared and its first stage released, the
rest following as for any staged job. If not, its tasks are canceled,
and with them what follows them. With C<only_succeeded>, the tasks of
its instances not C<ok> in the job before are canceled before the
release.

A barrier that opens while still waiting for signatures is released by
L</sign>. L</release> refuses a barrier still held by its chain. Links
after a barrier follow its tasks the same as any other.

    links => [
        { values => { job_type => 'shell', job_details => { run => 'upgrade' }, group_targets => ['web'], batch => '25%' },
          barrier => 1, require => '90%' },
    ],

=head1 DELEGATES

A link with C<delegate> runs on the one instance its template's targets
match, once per instance coming through, rather than on each. For example,
draining each web host on the load balancer before it is upgraded, then
putting it back after. Its targets must match exactly one instance when
the chain is made, so a pair of load balancers takes two links.

Its tasks are all on that one instance, each with C<for_instance_id>,
the instance it runs for, and following the task before on that one,
the same as any per instance link. The links after it follow each task
by the instance it ran for. So a job may have more than one task per
instance, each for a different one.

Agents give the task the instance it runs for in its environment, as
C<DANGERNOODLE_FOR_FULL_NAME>, C<DANGERNOODLE_FOR_SLUG>,
C<DANGERNOODLE_FOR_GROUP>, C<DANGERNOODLE_FOR_INSTANCE>, and
C<DANGERNOODLE_FOR_HOSTNAME>, the last only when the hostname its agent
reported looks like one. None of these are signed, so treat them as
input.

A held task is canceled if the instance it runs for is deleted, rather
than run for nobody. A delegated link may not have C<after_reboot> or
C<barrier>.

    links => [
        { values => { job_type => 'shell', job_details => { run => 'drain $DANGERNOODLE_FOR_HOSTNAME' },
          instance_targets => ['lb-01'] }, delegate => 1 },
        { values => { job_type => 'package_upgrade', job_details => { full => 1 } } },
    ],

=head1 METHODS

=head2 new

Returns a new object. Dies if C<schema> or C<config> is missing.

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- config :: The config hash ref from L<Monitoring::Sneck::DangerNoodle>.

    my $jobs = Monitoring::Sneck::DangerNoodle::Jobs->new( schema => $schema, config => $dn->config );

=cut

# Job types that take a host down or restart it, so its guests go too,
# see hosting under plan.
our %DISRUPTS_GUESTS = map { $_ => 1 } qw(reboot package_upgrade kernel_config boot_config);

# Job types that take a host down or change what it serves, so what
# depends on it is hit too, see dependents_for.
our %DISRUPTS_DEPENDENTS
	= map { $_ => 1 }
	qw(reboot package_upgrade kernel_config boot_config service service_config package share_config zfs_config mount_config
	network_config time_config logging_config dhcp_server_config);

our %JOB_TYPES = map { $_ => 1 } qw(
	sneck_fetch api_key_update inventory shell ansible script keyring_update package_upgrade package service repo
	service_config package_config files_deploy user_config kernel_config repo_config mount_config zfs_config
	time_config network_config boot_config share_config bmc_config logging_config dhcp_server_config locale_config
	multi ensure reboot cmdb_push agent_update
);

# The job types a multi job's steps may be.
our %MULTI_STEP_TYPES = map { $_ => 1 } qw(
	shell ansible script package_upgrade package service repo service_config package_config files_deploy user_config
	kernel_config repo_config mount_config zfs_config time_config network_config boot_config share_config bmc_config
	logging_config dhcp_server_config locale_config
);

# What a multi job, or one of its steps, does when a step fails.
our %ON_FAILURE = map { $_ => 1 } qw(stop continue ignore);

# The most steps a multi job may have.
our $MAX_STEPS = 50;

# The CMDB vars a ensure job sets up, to the job type doing it.
our %ENSURE_TYPES = (
	repos       => 'repo_config',
	kernel      => 'kernel_config',
	zfs         => 'zfs_config',
	mounts      => 'mount_config',
	packages    => 'package_config',
	users       => 'user_config',
	files       => 'files_deploy',
	services    => 'service_config',
	logging     => 'logging_config',
	locale      => 'locale_config',
	shares      => 'share_config',
	dhcp_server => 'dhcp_server_config',
	time        => 'time_config',
	boot        => 'boot_config',
	bmc         => 'bmc_config',
);

# The CMDB var each config job type sets up, whose drift verifies its
# tasks, see VERIFYING.
our %VERIFY_VARS = ( reverse(%ENSURE_TYPES), network_config => 'network' );

# Seconds a ended config task waits for inventory newer than it before
# it is verified as unknown.
our $VERIFY_WAIT = 3600;

# The order a ensure job sets them up in, if neither it nor ensure_order
# in the config says.
our @ENSURE_ORDER
	= qw(repos kernel zfs mounts packages locale users files services logging shares dhcp_server time boot bmc);

# The details each type a ensure job runs takes from it.
our %ENSURE_STEP_KEYS = (
	repo_config        => [qw(dry_run allow_remove update_db)],
	kernel_config      => [qw(dry_run force allow_remove)],
	zfs_config         => [qw(dry_run force allow_remove)],
	mount_config       => [qw(dry_run force allow_remove)],
	package_config     => [qw(dry_run force update_db allow_full include_phased allow_remove)],
	user_config        => [qw(dry_run force allow_remove remove_home allow_move_home)],
	files_deploy       => [qw(dry_run force)],
	service_config     => [qw(dry_run force on_change)],
	share_config       => [qw(dry_run)],
	time_config        => [qw(dry_run allow_daemon_change)],
	logging_config     => [qw(dry_run)],
	dhcp_server_config => [qw(dry_run)],
	locale_config      => [qw(dry_run)],
	boot_config        => [qw(dry_run allow_boot_params)],
	bmc_config         => [qw(dry_run force allow_bmc_network)],
);

# The job details that are flags, kept as JSON booleans.
our %BOOL_KEYS = map { $_ => 1 } qw(
	dry_run force full allow_full update_db include_phased allow_remove remove_home allow_move_home allow_daemon_change
	allow_boot_params allow_bmc_network allow_unsigned host any_var only_stale verbose include_unpacked
);

# What a package job can do, each its own permission.
our %PACKAGE_ACTIONS = map { $_ => 1 } qw(install remove upgrade refresh hold unhold);

# What a service job can do, each its own permission.
our %SERVICE_ACTIONS = map { $_ => 1 } qw(start stop restart reload enable disable mask unmask set unset);

# What a repo job can do, each its own permission, with adding unsigned
# repos its own too.
our %REPO_ACTIONS = map { $_ => 1 } qw(add remove enable disable);

# Job types needing a permission of their own when a detail is true, to
# that detail and what it adds, so allow_remove on a package_config job
# needs job.create.package_config.remove.
my %FLAG_PERMISSIONS = (
	package_config => [ 'allow_remove',        'remove' ],
	kernel_config  => [ 'allow_remove',        'remove' ],
	mount_config   => [ 'allow_remove',        'remove' ],
	zfs_config     => [ 'allow_remove',        'remove' ],
	repo_config    => [ 'allow_remove',        'remove' ],
	user_config    => [ 'allow_remove',        'remove' ],
	time_config    => [ 'allow_daemon_change', 'daemon' ],
	boot_config    => [ 'allow_boot_params',   'params' ],
	bmc_config     => [ 'allow_bmc_network',   'network' ],
);

# The URL types a repo may be added with, rpm taking all three.
our %REPO_URL_TYPES = map { $_ => 1 } qw(baseurl mirrorlist metalink);

# Turns inventory rows into features for correlate, per type, see
# FAILURE CORRELATION. Each takes a row hash and returns its features.
our %CORRELATE_FEATURES = (
	system => sub {
		my ($row) = @_;
		return map { 'system.' . $_ . '=' . $row->{$_} }
			grep { defined( $row->{$_} ) && $row->{$_} ne '' }
			qw(os_release distro_version kernel arch system_vendor system_product board_name bios_version
			virtualization mac_mode kernel_lockdown);
	},
	cpus => sub {
		my ($row) = @_;
		return map { 'cpus.' . $_ . '=' . $row->{$_} } grep { defined( $row->{$_} ) } qw(model microcode);
	},
	packages => sub {
		my ($row) = @_;
		return () if defined( $row->{oslvm} ) || !defined( $row->{name} );
		return 'packages.' . $row->{name} . '=' . ( $row->{version} // '' );
	},
	kernel_modules => sub {
		my ($row) = @_;
		return () if !$row->{loaded} || !defined( $row->{name} );
		return 'kernel_modules.name=' . $row->{name};
	},
	firmware => sub {
		my ($row) = @_;
		# the BIOS version is a system feature already
		return () if ( $row->{kind} // '' ) eq 'bios';
		my @features;
		if ( defined( $row->{driver} ) ) {
			push( @features,
				'firmware.driver=' . join( ' ', grep { defined } $row->{driver}, $row->{driver_version} ) );
		}
		if ( defined( $row->{firmware} ) ) {
			push( @features,
				'firmware.firmware='
					. join( ' ', grep { defined } $row->{model} // $row->{vendor} // $row->{kind}, $row->{firmware} ) );
		}
		return @features;
	},
	network_interfaces => sub {
		my ($row) = @_;
		return () if !defined( $row->{driver} );
		return 'network_interfaces.driver=' . $row->{driver};
	},
	repos => sub {
		my ($row) = @_;
		return () if !$row->{enabled} || defined( $row->{oslvm} ) || !defined( $row->{url} );
		return 'repos.url=' . $row->{url};
	},
);

# Inventory fields that change on their own, so are not held through a
# soak, see SOAK. Types are skipped by soak_skip in their %TYPES entry.
our %SOAK_SKIP_FIELDS = map { $_ => 1 } qw(
	id instance_id key raw first_seen last_seen ctime mtime removed_at collected_at skipped
	boot_time pending_updates update_version vuln_db_time trivy_db_time trivy_scan_time
);

# Task states that count as failed: for halting a staged job, and for the
# failed filter and failed reruns in Daemon.
our %FAILED_STATES = map { $_ => 1 } qw(failed errored pickup_timed_out run_timed_out lost no_reboot);

# What ending of the task before it sends a instance on to a chain link,
# see CHAINS.
our %CHAIN_WHEN = map { $_ => 1 } qw(succeeded failed always);

# The most links a chain may have after its first job, the most seconds
# a link may wait after the task before it or for a reboot, and how long
# it waits for one if not told.
our $MAX_CHAIN_LINKS        = 8;
our $MAX_CHAIN_WAIT         = 86400;
our $DEFAULT_REBOOT_TIMEOUT = 3600;

# The job values a chain link takes from its template. Targets, stages,
# and times come from the chain itself.
our @LINK_JOB_FIELDS = qw(job_type job_details name description note ticket_id pickup_timeout run_timeout stream
	cmdb_files cmdb_env cmdb_env_prefix allow_missing_cmdb default_cmdb template_id);

# What a barrier link takes from its template too, as it runs on its own
# targets, in its own stages.
our @BARRIER_JOB_FIELDS = (
	@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS,
	qw(var_targets inventory_targets group_targets_primary_only needs_reboot skip_offline include_paused canary canary_count batch
		spread_by max_failures sneckary sneckary_timeout verify_gate soak soak_fail)
);

# What a delegated link takes from its template too, its targets naming
# the one instance it runs on.
our @DELEGATE_JOB_FIELDS = (
	@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS,
	qw(var_targets inventory_targets group_targets_primary_only)
);

# Default seconds an agent waits for sneck to run again for a sneckary.
our $SNECKARY_TIMEOUT = 420;

# The details keys of a confirm window, see CONFIRM. Job level only.
our @CONFIRM_KEYS = qw(confirm confirm_paths confirm_notify);

# The job types that may not have a confirm window.
our %NO_CONFIRM_TYPES = map { $_ => 1 } qw(sneck_fetch api_key_update inventory keyring_update reboot cmdb_push);

# The most seconds a confirm window may be.
our $MAX_CONFIRM = 3600;

# The most paths confirm_paths may have, and the longest each may be.
our $MAX_CONFIRM_PATHS       = 100;
our $MAX_CONFIRM_PATH_LENGTH = 1024;

# Seconds a agent_update job has to confirm in, if neither it nor
# agent_update_confirm in the config says, see AGENT UPDATES.
our $AGENT_UPDATE_CONFIRM = 70;

# The most minutes a reboot job may wait before rebooting, and what it
# waits if not given.
our $MAX_REBOOT_DELAY     = 1440;
our $DEFAULT_REBOOT_DELAY = 1;

sub new {
	my ( $blank, %opts ) = @_;

	foreach my $required (qw(schema config)) {
		if ( !defined( $opts{$required} ) ) {
			die( '"' . $required . '" not specified' );
		}
	}

	my $self = {
		schema => $opts{schema},
		config => $opts{config},
	};
	bless $self;

	return $self;
} ## end sub new

=head2 validate_details

Checks the details for a job type and returns a cleaned up copy. Dies
listing every problem.

C<secret_env> and C<secret_files> name secrets for env variables and
files. See L<Monitoring::Sneck::DangerNoodle::Secrets>.

C<confirm>, C<confirm_paths>, and C<confirm_notify> give a confirm
window, see L</CONFIRM>.

    my $details = $jobs->validate_details( 'shell', { run => 'uptime', env => { FOO => 'bar' } } );

=cut

sub validate_details {
	my ( $self, $job_type, $details ) = @_;

	# a unit from another distro, as some agent reported it, see
	# Monitoring::Sneck::DangerNoodle::Units
	my $outside_unit;
	if ( defined($job_type) && !$JOB_TYPES{$job_type} ) {
		$outside_unit = Monitoring::Sneck::DangerNoodle::Units::unit_of($job_type);
		if ( defined($outside_unit)
			&& !defined( Monitoring::Sneck::DangerNoodle::Units::reported( $self->{schema} )->{$outside_unit} ) )
		{
			$outside_unit = undef;
		}
	}
	if ( !defined($job_type) || ( !$JOB_TYPES{$job_type} && !defined($outside_unit) ) ) {
		die( 'unknown job type "' . ( $job_type // 'undef' ) . '"' );
	}

	$details //= {};
	if ( ref($details) ne 'HASH' ) {
		die('job details must be a hash');
	}
	return $self->_validate_multi($details)  if $job_type eq 'multi';
	return $self->_validate_ensure($details) if $job_type eq 'ensure';

	# A agent update always has a confirm window, see AGENT UPDATES.
	if ( $job_type eq 'agent_update' && !defined( $details->{confirm} ) ) {
		$details = { %{$details}, confirm => $self->{config}{agent_update_confirm} // $AGENT_UPDATE_CONFIRM };
	}

	my %allowed = (
		# The config types take what a ensure job hands them, copied, as
		# the confirm keys are added below.
		( map { $_ => [ @{ $ENSURE_STEP_KEYS{$_} } ] } keys(%ENSURE_STEP_KEYS) ),
		sneck_fetch     => [],
		api_key_update  => [],
		inventory       => [],
		cmdb_push       => [],
		keyring_update  => [qw(users)],
		package_upgrade => [qw(packages full allow_full update_db include_phased jails)],
		package         => [qw(action packages full allow_full update_db include_phased dry_run jails)],
		service => [qw(action services jails machines dry_run force vars any_var then append remove only_stale)],
		repo    => [
			qw(action name url url_type key key_name allow_unsigned suites components priority jails host update_db dry_run)
		],
		network_config => [qw(dry_run)],
		reboot         => [qw(delay)],
		agent_update   => [qw(build sha256 bytes include_unpacked)],
		shell          => [qw(run env secret_env)],
		ansible        => [qw(yaml files verbose env secret_env secret_files)],
		script         => [qw(script files env secret_env secret_files)],
	);
	my %required = (
		shell   => 'run',
		ansible => 'yaml',
		script  => 'script',
	);
	# A unit from another distro takes dry_run, force, and its allow_ flags,
	# all flags, as the agent hands them to its plan.
	my %outside_flags;
	if ( defined($outside_unit) ) {
		%outside_flags
			= map { $_ => 1 } ( 'dry_run', 'force', grep { /\Aallow_[a-z0-9_]{1,40}\z/ } keys( %{$details} ) );
		$allowed{$job_type} = [ sort( keys(%outside_flags) ) ];
	}
	if ( !$NO_CONFIRM_TYPES{$job_type} ) {
		push( @{ $allowed{$job_type} }, ( $job_type eq 'agent_update' ? ('confirm') : @CONFIRM_KEYS ) );
	}

	my @errors;
	my %allowed_keys;
	foreach my $allowed_key ( @{ $allowed{$job_type} } ) {
		$allowed_keys{$allowed_key} = 1;
	}
	foreach my $key ( sort( keys( %{$details} ) ) ) {
		if ( !$allowed_keys{$key} ) {
			push( @errors, '"' . $key . '" is not valid for ' . $job_type . ' jobs' );
		}
	}

	my %clean;
	foreach my $flag ( grep { $BOOL_KEYS{$_} || $outside_flags{$_} } @{ $allowed{$job_type} } ) {
		next if !defined( $details->{$flag} );
		$clean{$flag} = $details->{$flag} ? JSON::true() : JSON::false();
	}
	if ( defined( $required{$job_type} ) ) {
		my $key = $required{$job_type};
		if ( !defined( $details->{$key} ) || ref( $details->{$key} ) || $details->{$key} eq '' ) {
			push( @errors, '"' . $key . '" is required for ' . $job_type . ' jobs and must be a non-empty string' );
		} else {
			$clean{$key} = $details->{$key};
		}
	}

	if ( $allowed_keys{env} && defined( $details->{env} ) ) {
		if ( ref( $details->{env} ) ne 'HASH' ) {
			push( @errors, '"env" must be a hash' );
		} else {
			foreach my $name ( sort( keys( %{ $details->{env} } ) ) ) {
				if ( $name !~ /\A[A-Za-z_][A-Za-z0-9_]*\z/ ) {
					push( @errors, 'env variable name "' . $name . '" is not valid' );
				} elsif ( !defined( $details->{env}{$name} ) || ref( $details->{env}{$name} ) ) {
					push( @errors, 'env variable "' . $name . '" must be a string' );
				}
			}
			$clean{env} = { %{ $details->{env} } };
		} ## end else [ if ( ref( $details->{env} ) ne 'HASH' ) ]
	} ## end if ( $allowed_keys{env} && defined( $details...))

	if ( $allowed_keys{files} && defined( $details->{files} ) ) {
		if ( ref( $details->{files} ) ne 'HASH' ) {
			push( @errors, '"files" must be a hash of names to base64 contents' );
		} else {
			foreach my $name ( sort( keys( %{ $details->{files} } ) ) ) {
				if ( !valid_file_name($name) ) {
					push( @errors, 'file name "' . $name . '" is not valid' );
				} elsif ( !defined( $details->{files}{$name} )
					|| ref( $details->{files}{$name} )
					|| $details->{files}{$name} !~ /\A[A-Za-z0-9+\/=\s]*\z/ )
				{
					push( @errors, 'file "' . $name . '" must be base64' );
				}
			} ## end foreach my $name ( sort( keys( %{ $details->{files...}})))
			$clean{files} = { %{ $details->{files} } };
		} ## end else [ if ( ref( $details->{files} ) ne 'HASH' ) ]
	} ## end if ( $allowed_keys{files} && defined( $details...))

	foreach my $pair ( [ 'secret_env', 'env' ], [ 'secret_files', 'files' ] ) {
		my ( $key, $plain ) = @{$pair};
		next if !$allowed_keys{$key};
		next if !defined( $details->{$key} );
		if ( ref( $details->{$key} ) ne 'HASH' ) {
			my $name_kind = 'file';
			if ( $plain eq 'env' ) {
				$name_kind = 'variable';
			}
			push( @errors, '"' . $key . '" must be a hash of ' . $name_kind . ' names to secret names' );
			next;
		}
		foreach my $name ( sort( keys( %{ $details->{$key} } ) ) ) {
			my $secret = $details->{$key}{$name};
			if ( $plain eq 'env' && $name !~ /\A[A-Za-z_][A-Za-z0-9_]*\z/ ) {
				push( @errors, 'env variable name "' . $name . '" is not valid' );
			} elsif ( $plain eq 'files' && !valid_file_name($name) ) {
				push( @errors, 'file name "' . $name . '" is not valid' );
			} elsif ( !valid_name($secret) ) {
				push( @errors, $key . ' "' . $name . '" must name a secret' );
			} elsif ( ref( $details->{$plain} ) eq 'HASH' && exists( $details->{$plain}{$name} ) ) {
				push( @errors, '"' . $name . '" is in both ' . $plain . ' and ' . $key );
			}
		} ## end foreach my $name ( sort( keys( %{ $details->{$key...}})))
		$clean{$key} = { %{ $details->{$key} } };
	} ## end foreach my $pair ( [ 'secret_env', 'env' ], [ 'secret_files'...])

	if ( $allowed_keys{users} && defined( $details->{users} ) ) {
		my $users_valid = 0;
		if ( ref( $details->{users} ) eq 'ARRAY' ) {
			$users_valid = 1;
			foreach my $user ( @{ $details->{users} } ) {
				if ( !defined($user) || ref($user) || $user eq '' ) {
					$users_valid = 0;
				}
			}
		}
		if ( !$users_valid ) {
			push( @errors, '"users" must be a array of user names' );
		} else {
			$clean{users} = [ @{ $details->{users} } ];
		}
	} ## end if ( $allowed_keys{users} && defined( $details...))

	if ( $job_type eq 'package_upgrade' ) {
		my $packages = $details->{packages} // [];
		if ( ref($packages) ne 'ARRAY' ) {
			push( @errors, '"packages" must be a array of package names' );
		} else {
			foreach my $name ( @{$packages} ) {
				push( @errors, 'package name "' . ( $name // '' ) . '" is not valid' ) if !valid_package_name($name);
			}
			$clean{packages} = [ @{$packages} ];
		}
		my $jails = $details->{jails} // {};
		if ( ref($jails) ne 'HASH' ) {
			push( @errors, '"jails" must be a hash of jail names to arrays of package names' );
		} else {
			foreach my $jail ( sort( keys( %{$jails} ) ) ) {
				push( @errors, 'jail name "' . $jail . '" is not valid' ) if !valid_jail_name($jail);
				if ( ref( $jails->{$jail} ) ne 'ARRAY' || !defined( $jails->{$jail}[0] ) ) {
					push( @errors, 'jail "' . $jail . '" needs a array of package names' );
					next;
				}
				foreach my $name ( @{ $jails->{$jail} } ) {
					push( @errors, 'package name "' . ( $name // '' ) . '" is not valid' )
						if !valid_package_name($name);
				}
			} ## end foreach my $jail ( sort( keys( %{$jails} ) ) )
			if ( %{$jails} ) {
				$clean{jails} = _copy_name_lists($jails);
			}
		} ## end else [ if ( ref($jails) ne 'HASH' ) ]
		my $has_jails = 0;
		if ( ref($jails) eq 'HASH' && %{$jails} ) {
			$has_jails = 1;
		}
		my $no_packages = 0;
		if ( ref($packages) eq 'ARRAY' && !defined( $packages->[0] ) ) {
			$no_packages = 1;
		}
		if ( !$details->{full} && $no_packages && !$has_jails ) {
			push( @errors, 'package_upgrade jobs need "packages", "jails", or "full" to upgrade everything' );
		}
	} ## end if ( $job_type eq 'package_upgrade' )

	if ( $job_type eq 'package' ) {
		my $action = $details->{action} // '';
		if ( !$PACKAGE_ACTIONS{$action} ) {
			push( @errors, '"action" must be install, remove, upgrade, refresh, hold, or unhold' );
		} else {
			$clean{action} = $action;
		}
		my $packages = $details->{packages} // [];
		if ( ref($packages) ne 'ARRAY' ) {
			push( @errors, '"packages" must be a array of package names' );
		} else {
			foreach my $name ( @{$packages} ) {
				push( @errors, 'package name "' . ( $name // '' ) . '" is not valid' ) if !valid_package_name($name);
			}
			$clean{packages} = [ @{$packages} ] if defined( $packages->[0] );
		}
		if ( $details->{full} && $action ne 'upgrade' ) {
			push( @errors, '"full" is only for upgrade' );
		}
		if ( $action eq 'hold' || $action eq 'unhold' ) {
			foreach my $flag (qw(allow_full update_db include_phased)) {
				push( @errors, '"' . $flag . '" is not for hold or unhold' ) if $details->{$flag};
			}
		}
		my $jails = $details->{jails} // {};
		if ( ref($jails) ne 'HASH' ) {
			push( @errors, '"jails" must be a hash of jail names to arrays of package names' );
		} else {
			foreach my $jail ( sort( keys( %{$jails} ) ) ) {
				push( @errors, 'jail name "' . $jail . '" is not valid' ) if !valid_jail_name($jail);
				if ( ref( $jails->{$jail} ) ne 'ARRAY' ) {
					push( @errors, 'jail "' . $jail . '" needs a array of package names' );
					next;
				}
				if ( $action ne 'refresh' && !defined( $jails->{$jail}[0] ) ) {
					push( @errors, 'jail "' . $jail . '" needs package names to ' . $action );
				}
				foreach my $name ( @{ $jails->{$jail} } ) {
					push( @errors, 'package name "' . ( $name // '' ) . '" is not valid' )
						if !valid_package_name($name);
				}
			} ## end foreach my $jail ( sort( keys( %{$jails} ) ) )
			if ( %{$jails} ) {
				$clean{jails} = _copy_name_lists($jails);
			}
		} ## end else [ if ( ref($jails) ne 'HASH' ) ]
		my $needs_names = 0;
		if ( $PACKAGE_ACTIONS{$action} && $action ne 'refresh' ) {
			$needs_names = 1;
		}
		if ( $action eq 'upgrade' && $details->{full} ) {
			$needs_names = 0;
		}
		my $no_packages = 0;
		if ( ref($packages) eq 'ARRAY' && !defined( $packages->[0] ) ) {
			$no_packages = 1;
		}
		my $has_jails = 0;
		if ( ref($jails) eq 'HASH' && %{$jails} ) {
			$has_jails = 1;
		}
		if ( $needs_names && $no_packages && !$has_jails ) {
			push( @errors, 'package jobs need "packages" or "jails" to ' . $action . ', or for upgrade, "full"' );
		}
	} ## end if ( $job_type eq 'package' )

	if ( $job_type eq 'service' ) {
		my $action = $details->{action} // '';
		if ( !$SERVICE_ACTIONS{$action} ) {
			push( @errors, '"action" must be ' . join( ', ', sort( keys(%SERVICE_ACTIONS) ) ) );
		} else {
			$clean{action} = $action;
		}
		my $given    = 0;
		my $services = $details->{services} // [];
		if ( ref($services) ne 'ARRAY' ) {
			push( @errors, '"services" must be a array of service names' );
		} else {
			foreach my $name ( @{$services} ) {
				push( @errors, 'service name "' . ( $name // '' ) . '" is not valid' ) if !valid_service_name($name);
			}
			if ( defined( $services->[0] ) ) {
				$clean{services} = [ @{$services} ];
				$given = 1;
			}
		}
		my $only_stale = $details->{only_stale} ? 1 : 0;
		foreach my $kind (qw(jail machine)) {
			my $named = $details->{ $kind . 's' } // {};
			if ( ref($named) ne 'HASH' ) {
				push( @errors, '"' . $kind . 's" must be a hash of ' . $kind . ' names to arrays of service names' );
				next;
			}
			foreach my $name ( sort( keys( %{$named} ) ) ) {
				push( @errors, $kind . ' name "' . $name . '" is not valid' ) if !valid_jail_name($name);
				if ( ref( $named->{$name} ) ne 'ARRAY' || ( !defined( $named->{$name}[0] ) && !$only_stale ) ) {
					push( @errors, $kind . ' "' . $name . '" needs a array of service names' );
					next;
				}
				foreach my $service ( @{ $named->{$name} } ) {
					push( @errors, 'service name "' . ( $service // '' ) . '" is not valid' )
						if !valid_service_name($service);
				}
			} ## end foreach my $name ( sort( keys( %{$named} ) ) )
			if ( %{$named} ) {
				$clean{ $kind . 's' } = _copy_name_lists($named);
				$given = 1;
			}
		} ## end foreach my $kind (qw(jail machine))
		if ($only_stale) {
			push( @errors, '"only_stale" is only for restart and reload' ) if $action !~ /\A(?:restart|reload)\z/;
			push( @errors, '"only_stale" does not work for machines' )     if %{ $clean{machines} // {} };
			# With nothing named, every stale service on the host.
			$given = 1;
		}
		push( @errors, 'service jobs need "services", "jails", or "machines"' ) if !$given;
		push( @errors, _check_service_vars( $details, \%clean ) );
	} ## end if ( $job_type eq 'service' )

	push( @errors, _check_repo( $details, \%clean ) ) if $job_type eq 'repo';

	# A network change that cuts the host off must be put back, so the
	# window is not optional.
	if (   $job_type eq 'network_config'
		&& $allowed_keys{confirm}
		&& !$details->{dry_run}
		&& !defined( $details->{confirm} ) )
	{
		push( @errors, '"confirm" is needed for network_config, so a change that cuts the host off is put back' );
	}

	if ( $job_type eq 'service_config' && defined( $details->{on_change} ) ) {
		if ( ref( $details->{on_change} ) || $details->{on_change} !~ /\A(?:restart|reload|none)\z/ ) {
			push( @errors, '"on_change" must be restart, reload, or none' );
		} else {
			$clean{on_change} = $details->{on_change};
		}
	}

	if ( $job_type eq 'reboot' ) {
		my $delay = $details->{delay} // $DEFAULT_REBOOT_DELAY;
		if ( ref($delay) || $delay !~ /\A[0-9]{1,4}\z/ || $delay < 1 || $delay > $MAX_REBOOT_DELAY ) {
			push( @errors, '"delay" must be a whole number of minutes, 1 to ' . $MAX_REBOOT_DELAY );
		} else {
			$clean{delay} = $delay + 0;
		}
	}

	if ( $job_type eq 'agent_update' ) {
		push( @errors, $self->_check_agent_build( $details, \%clean ) );
	}

	if ( $allowed_keys{confirm} ) {
		push( @errors, _check_confirm( $details, \%clean ) );
	}

	if ( defined( $errors[0] ) ) {
		die( join( "\n", @errors ) );
	}

	return \%clean;
} ## end sub validate_details

# _validate_multi
#
# Checks the details of a multi job, see MULTI, each step's details as
# validate_details does for its type.
#
# Args...
#   - details :: The job details hash ref.
#
# Returns a cleaned up copy. Dies listing every problem, those of a step
# starting with "step NAME: ".
#
# Example...
#   my $clean = $self->_validate_multi(
#       { steps => [ { name => 'nginx', job_type => 'package', details => { action => 'install', packages => ['nginx'] } } ] } );
sub _validate_multi {
	my ( $self, $details ) = @_;

	my $reported_units = Monitoring::Sneck::DangerNoodle::Units::reported( $self->{schema} );
	my @errors;
	my %clean;
	foreach my $key ( sort( keys( %{$details} ) ) ) {
		next if $key =~ /\A(?:steps|on_failure|dry_run|confirm|confirm_paths|confirm_notify)\z/;
		push( @errors, '"' . $key . '" is not valid for multi jobs' );
	}
	push( @errors, _check_confirm( $details, \%clean ) );
	if ( defined( $details->{on_failure} ) ) {
		if ( ref( $details->{on_failure} ) || !$ON_FAILURE{ $details->{on_failure} } ) {
			push( @errors, '"on_failure" must be stop, continue, or ignore' );
		} else {
			$clean{on_failure} = $details->{on_failure};
		}
	}
	if ( defined( $details->{dry_run} ) ) {
		$clean{dry_run} = $details->{dry_run} ? JSON::true() : JSON::false();
	}

	my $steps = $details->{steps};
	if ( ref($steps) ne 'ARRAY' || !defined( $steps->[0] ) ) {
		push( @errors, '"steps" must be a array of 1 to ' . $MAX_STEPS . ' steps' );
		die( join( "\n", @errors ) );
	}
	push( @errors, '"steps" may have at most ' . $MAX_STEPS . ' steps' ) if scalar( @{$steps} ) > $MAX_STEPS;

	my %seen;
	my %rollback_steps;
	my @clean_steps;
	my $number = 0;
	foreach my $step ( @{$steps} ) {
		$number++;
		if ( ref($step) ne 'HASH' ) {
			push( @errors, 'step ' . $number . ' is not a hash' );
			next;
		}
		my $name = $step->{name};
		if ( !defined($name) || ref($name) || $name !~ /\A[A-Za-z0-9][A-Za-z0-9_.\-]{0,63}\z/ ) {
			push( @errors, 'step ' . $number . ' needs a name of letters, digits, and _ . -' );
			next;
		}
		if ( $seen{$name} ) {
			push( @errors, 'step name "' . $name . '" is used more than once' );
			next;
		}
		my $prefix = 'step ' . $name . ': ';
		foreach my $key ( sort( keys( %{$step} ) ) ) {
			next if $key =~ /\A(?:name|job_type|details|on_failure|when|timeout|changed_exit)\z/;
			push( @errors, $prefix . '"' . $key . '" is not valid for a step' );
		}
		my %clean_step = ( name => $name );
		my $job_type   = $step->{job_type} // '';
		# a unit from another distro, as some agent reported it
		my $outside_unit = ref($job_type) ? undef : Monitoring::Sneck::DangerNoodle::Units::unit_of($job_type);
		if ( ref($job_type)
			|| ( !$MULTI_STEP_TYPES{$job_type} && !defined( $reported_units->{ $outside_unit // '' } ) ) )
		{
			push( @errors,
					  $prefix
					. '"job_type" must be one of: '
					. join( ', ', sort( keys(%MULTI_STEP_TYPES) ) )
					. ', or the job type of a unit a agent reported' );
		} else {
			$clean_step{job_type} = $job_type;
			# The confirm keys are for the job only, so are refused here and
			# left out of what the step's type checks.
			my $given_details = $step->{details} // {};
			if ( ref($given_details) eq 'HASH' ) {
				my %without_confirm = %{$given_details};
				foreach my $confirm_key (@CONFIRM_KEYS) {
					next if !exists( $without_confirm{$confirm_key} );
					push( @errors, $prefix . '"' . $confirm_key . '" is only valid for the job, not a step' );
					delete( $without_confirm{$confirm_key} );
				}
				$given_details = \%without_confirm;
			}
			my $step_details = eval { $self->validate_details( $job_type, $given_details ) };
			if ( !defined($step_details) ) {
				my $error = strip_error($EVAL_ERROR);
				foreach my $error_line ( split( /\n/, $error ) ) {
					push( @errors, $prefix . $error_line );
				}
			} else {
				$clean_step{details} = $step_details;
			}
		} ## end else [ if ( ref($job_type) || ( !$MULTI_STEP_TYPES...))]
		if ( defined( $step->{on_failure} ) ) {
			if ( ref( $step->{on_failure} ) || !$ON_FAILURE{ $step->{on_failure} } ) {
				push( @errors, $prefix . '"on_failure" must be stop, continue, or ignore' );
			} else {
				$clean_step{on_failure} = $step->{on_failure};
			}
		}
		my $is_rollback = 0;
		if ( defined( $step->{when} ) && !ref( $step->{when} ) && $step->{when} eq 'rollback' ) {
			$is_rollback = 1;
		}
		if ($is_rollback) {
			# Only run during a rollback, see CONFIRM.
			if ( !defined( $details->{confirm} ) ) {
				push( @errors, $prefix . '"when" may only be rollback for jobs with "confirm"' );
			} else {
				$clean_step{when} = 'rollback';
			}
			if ( defined( $step->{on_failure} ) ) {
				push( @errors, $prefix . '"on_failure" is not valid for a rollback step' );
			}
			$rollback_steps{$name} = 1;
		} elsif ( defined( $step->{when} ) ) {
			my $when_step;
			if ( !ref( $step->{when} ) && $step->{when} =~ /\A(?:changed|unchanged|failed):(.+)\z/ ) {
				$when_step = $1;
			}
			if ( !defined($when_step) ) {
				push( @errors, $prefix . '"when" must be changed:STEP, unchanged:STEP, failed:STEP, or rollback' );
			} elsif ( $rollback_steps{$when_step} ) {
				push( @errors, $prefix . '"when" cannot name the rollback step "' . $when_step . '"' );
			} elsif ( !$seen{$when_step} ) {
				push( @errors, $prefix . '"when" must name a earlier step, not "' . $when_step . '"' );
			} else {
				$clean_step{when} = $step->{when};
			}
		} ## end elsif ( defined( $step->{when} ) )
		if ( defined( $step->{timeout} ) ) {
			if ( ref( $step->{timeout} ) || $step->{timeout} !~ /\A[0-9]{1,6}\z/ || $step->{timeout} < 1 ) {
				push( @errors, $prefix . '"timeout" must be a whole number of seconds, at least 1' );
			} else {
				$clean_step{timeout} = $step->{timeout} + 0;
			}
		}
		if ( defined( $step->{changed_exit} ) ) {
			if ( $job_type !~ /\A(?:shell|script|ansible)\z/ ) {
				push( @errors, $prefix . '"changed_exit" is only for shell, script, and ansible steps' );
			} elsif ( ref( $step->{changed_exit} )
				|| $step->{changed_exit} !~ /\A[0-9]{1,3}\z/
				|| $step->{changed_exit} < 1
				|| $step->{changed_exit} > 255 )
			{
				push( @errors, $prefix . '"changed_exit" must be a exit from 1 to 255' );
			} else {
				$clean_step{changed_exit} = $step->{changed_exit} + 0;
			}
		} ## end if ( defined( $step->{changed_exit} ) )
		$seen{$name} = 1;
		push( @clean_steps, \%clean_step );
	} ## end foreach my $step ( @{$steps} )
	$clean{steps} = \@clean_steps;

	if ( defined( $errors[0] ) ) {
		die( join( "\n", @errors ) );
	}

	return \%clean;
} ## end sub _validate_multi

# _validate_ensure
#
# Checks the details of a ensure job, see ENSURE, filling in order from
# the ensure_order config setting if not given, and checking what each
# type in it is handed as validate_details would.
#
# Args...
#   - details :: The job details hash ref.
#
# Returns a cleaned up copy, with order. Dies listing every problem.
#
# Example...
#   my $clean = $self->_validate_ensure( { allow_remove => 1 } );
#   # { order => [qw(repos kernel zfs mounts packages users files services shares time boot bmc)],
#   #   allow_remove => JSON::true }
sub _validate_ensure {
	my ( $self, $details ) = @_;

	# The flags of the types it runs, see %ENSURE_STEP_KEYS, and with units
	# from other distros reported, the allow_ flags given, which go to them.
	my $reported_units = Monitoring::Sneck::DangerNoodle::Units::reported( $self->{schema} );
	my %flags          = map { $_ => 1 } grep { $BOOL_KEYS{$_} } map { @{$_} } values(%ENSURE_STEP_KEYS);
	if ( %{$reported_units} ) {
		$flags{$_} = 1 foreach grep { /\Aallow_[a-z0-9_]{1,40}\z/ } keys( %{$details} );
	}
	my @errors;
	my %clean;
	foreach my $key ( sort( keys( %{$details} ) ) ) {
		next if $flags{$key};
		next if $key =~ /\A(?:order|on_failure|on_change|confirm|confirm_paths|confirm_notify)\z/;
		push( @errors, '"' . $key . '" is not valid for ensure jobs' );
	}
	# For the task as a whole, so ensure_steps does not hand them out.
	push( @errors, _check_confirm( $details, \%clean ) );
	foreach my $flag ( sort( keys(%flags) ) ) {
		next if !defined( $details->{$flag} );
		$clean{$flag} = $details->{$flag} ? JSON::true() : JSON::false();
	}
	if ( defined( $details->{on_failure} ) ) {
		if ( ref( $details->{on_failure} ) || !$ON_FAILURE{ $details->{on_failure} } ) {
			push( @errors, '"on_failure" must be stop, continue, or ignore' );
		} else {
			$clean{on_failure} = $details->{on_failure};
		}
	}
	$clean{on_change} = $details->{on_change} if defined( $details->{on_change} );

	# The job's own order wins, then the config's, then the built in one.
	my $order = $details->{order};
	if ( !defined($order) ) {
		$order = $self->{config}{ensure_order};
	}
	if ( !defined($order) ) {
		$order = \@ENSURE_ORDER;
	}
	my @order_errors = ensure_order_errors( $order, $reported_units );
	if ( defined( $order_errors[0] ) ) {
		push( @errors, @order_errors );
	} else {
		$clean{order} = [ @{$order} ];
		foreach my $step ( ensure_steps( \%clean, $reported_units ) ) {
			my ( $name, $type, $step_details ) = @{$step};
			my $valid = eval { $self->validate_details( $type, $step_details ); 1 };
			next if $valid;
			my $error = strip_error($EVAL_ERROR);
			foreach my $error_line ( split( /\n/, $error ) ) {
				push( @errors, $name . ': ' . $error_line );
			}
		}
	} ## end else [ if ( defined( $order_errors[0] ) ) ]

	if ( defined( $errors[0] ) ) {
		die( join( "\n", @errors ) );
	}

	return \%clean;
} ## end sub _validate_ensure

# _check_confirm
#
# Checks the confirm window keys of a job's details, see CONFIRM, adding
# the clean values. Agents check them again.
#
# Args...
#   - details :: The job details hash ref, with any of confirm,
#     confirm_paths, and confirm_notify.
#   - clean :: Hash ref the clean values are added to. confirm becomes a
#     number, confirm_paths a copied array ref, and confirm_notify a
#     copied hash ref.
#
# Returns a list of errors, empty if fine or none of them are given.
#
# Example...
#   my @errors = _check_confirm( { confirm => '60', confirm_paths => ['/etc/pf.conf'] }, \%clean );
#   # (), with $clean{confirm} = 60 and $clean{confirm_paths} = ['/etc/pf.conf']
sub _check_confirm {
	my ( $details, $clean ) = @_;

	my @errors;
	my $confirm = $details->{confirm};
	if ( defined($confirm) ) {
		if ( ref($confirm) || $confirm !~ /\A[0-9]{1,4}\z/ || $confirm < 1 || $confirm > $MAX_CONFIRM ) {
			push( @errors, '"confirm" must be a whole number of seconds, 1 to ' . $MAX_CONFIRM );
		} else {
			$clean->{confirm} = $confirm + 0;
		}
	}

	my $paths = $details->{confirm_paths};
	if ( defined($paths) ) {
		if ( !defined($confirm) ) {
			push( @errors, '"confirm_paths" needs "confirm"' );
		}
		if (   ref($paths) ne 'ARRAY'
			|| !defined( $paths->[0] )
			|| scalar( @{$paths} ) > $MAX_CONFIRM_PATHS )
		{
			push( @errors, '"confirm_paths" must be an array of 1 to ' . $MAX_CONFIRM_PATHS . ' paths' );
		} else {
			my $paths_valid = 1;
			foreach my $path ( @{$paths} ) {
				my $path_valid = 1;
				my $shown_path = $path;
				if ( !defined($path) || ref($path) ) {
					$path_valid = 0;
					$shown_path = '';
				} elsif ( length($path) > $MAX_CONFIRM_PATH_LENGTH || $path !~ m{\A/} || $path =~ /[\n\r\0]/ ) {
					$path_valid = 0;
				} else {
					my $dot_dot_part = first { $_ eq '..' } split( m{/}, $path );
					if ( defined($dot_dot_part) ) {
						$path_valid = 0;
					}
				}
				if ( !$path_valid ) {
					push( @errors,
							  'confirm_paths "'
							. $shown_path
							. '" must be absolute, at most '
							. $MAX_CONFIRM_PATH_LENGTH
							. ' characters, without .. parts or newlines' );
					$paths_valid = 0;
				}
			} ## end foreach my $path ( @{$paths} )
			if ($paths_valid) {
				$clean->{confirm_paths} = [ @{$paths} ];
			}
		} ## end else [ if ( ref($paths) ne 'ARRAY' || !defined( $paths...))]
	} ## end if ( defined($paths) )

	my $notify = $details->{confirm_notify};
	if ( defined($notify) ) {
		if ( !defined($confirm) ) {
			push( @errors, '"confirm_notify" needs "confirm"' );
		}
		if ( ref($notify) ne 'HASH' ) {
			push( @errors, '"confirm_notify" must be a hash of service names to restart or reload' );
		} else {
			my $notify_valid = 1;
			foreach my $service ( sort( keys( %{$notify} ) ) ) {
				my $notify_action = $notify->{$service};
				if ( !valid_service_name($service) ) {
					push( @errors, 'confirm_notify service name "' . $service . '" is not valid' );
					$notify_valid = 0;
				} elsif ( !defined($notify_action)
					|| ref($notify_action)
					|| $notify_action !~ /\A(?:restart|reload)\z/ )
				{
					push( @errors, 'confirm_notify of ' . $service . ' must be restart or reload' );
					$notify_valid = 0;
				}
			} ## end foreach my $service ( sort( keys( %{$notify} ) ...))
			if ($notify_valid) {
				$clean->{confirm_notify} = { %{$notify} };
			}
		} ## end else [ if ( ref($notify) ne 'HASH' ) ]
	} ## end if ( defined($notify) )

	return @errors;
} ## end sub _check_confirm

# _check_agent_build
#
# Checks the build of a agent_update job, see AGENT UPDATES, and fills in
# what agents need to fetch and check it. build may be latest, the
# newest good one at the time, so a template or cron made from it keeps
# handing out that one. Given sha256 or bytes, as a job made from stored
# details has, they must match the build.
#
# Args...
#   - details :: The job details hash ref, with build, a agent build ID
#     or latest, and optional sha256, bytes, and include_unpacked.
#   - clean :: Hash ref the clean values are added to. build becomes the
#     ID as a number, and sha256 and bytes are those of the build.
#
# Returns a list of errors, empty if fine.
#
# Example...
#   my @errors = $self->_check_agent_build( { build => 'latest' }, \%clean );
#   # (), with $clean{build} = 12, $clean{sha256} = '9f86d0...', and $clean{bytes} = 4380859
sub _check_agent_build {
	my ( $self, $details, $clean ) = @_;

	my $builds
		= Monitoring::Sneck::DangerNoodle::AgentBuilds->new( schema => $self->{schema}, config => $self->{config} );
	my $build = eval { $builds->resolve( $details->{build} ) };
	if ( !defined($build) ) {
		return strip_error($EVAL_ERROR);
	}

	my @errors;
	if ( defined( $details->{sha256} ) && $details->{sha256} ne $build->sha256 ) {
		push( @errors, '"sha256" is not that of build ' . $build->id );
	}
	if ( defined( $details->{bytes} ) && $details->{bytes} ne $build->bytes ) {
		push( @errors, '"bytes" is not that of build ' . $build->id );
	}
	$clean->{build}  = $build->id + 0;
	$clean->{sha256} = $build->sha256;
	$clean->{bytes}  = $build->bytes + 0;

	return @errors;
} ## end sub _check_agent_build

=head2 instances

Returns an array ref of every instance as hash refs with the keys below.

- id :: Instance ID.

- slug :: Slug name.

- group :: Primary group name.

- groups :: Array ref of secondary group names.

- instance :: Instance name.

- full_name :: C<$slug:$group:$instance>.

- os, os_release, distro, distro_version, kernel :: From its inventory,
or undef if it has not sent one.

- chassis :: Its chassis serial from its inventory, or undef, for
C<spread_by>.

- reboot_required :: From its inventory, 1 if it needs a reboot, 0 if
not, or undef if unknown.

- virtualization_type, virtualization :: From its inventory, or undef.
See L<Monitoring::Sneck::DangerNoodle::Inventory/SYSTEM>.

- cmdb_vars :: The vars of its CMDB system, or undef if it has none. See
L<Monitoring::Sneck::DangerNoodle::CMDB>.

- runs_on :: The full name of the instance it runs on, when a host's
inventory lists it as a VM or OSLVM, or undef. C<host_instance_id> is
its ID, C<host_kind> the kind of VM or OSLVM it is there, such as
C<libvirt> or C<jail>, or C<ambiguous> when more than one host lists
it, and C<host_guest_name> its name on the host. See WHERE THINGS RUN in
L<Monitoring::Sneck::DangerNoodle::Inventory>.

- guests :: Sorted array ref of the full names of the instances that run
on it, empty for none.

- seen_ago :: Whole seconds since it last polled, or undef if it never
has.

- status :: C<online>, C<offline>, or C<never>. See L</seen_status>.

- agent_version :: The version the agent sent on its last poll, or undef.

- agent_fatpacked, agent_build_sha256 :: 1 if the agent said on its last
poll that it runs as a fatpacked file, 0 if not or it never said, and
that file's SHA-256, or undef. See L</AGENT UPDATES>.

- job_types :: Array ref of the only job types its agent runs, or undef
for all of them.

- keyring_job_id, keyring_expired :: The keyring_update job its agent
last installed, or undef, and 1 if that keyring has run out. See
L</KEYRINGS>.

- paused, pause_reason, paused_until :: If it is paused, why, and until
when. See L</PAUSING>.

    my $instances = $jobs->instances;

=cut

sub instances {
	my ($self) = @_;

	my %group_names;
	my $group_rows = $self->{schema}->resultset('Group');
	while ( my $group = $group_rows->next ) {
		$group_names{ $group->id } = $group->name;
	}

	my %systems;
	my $systems_rs = $self->{schema}->resultset('InvAreaSystem')->search(
		{},
		{
			columns => [
				qw(instance_id os os_release distro distro_version kernel chassis_serial reboot_required virtualization_type virtualization)
			]
		}
	);
	while ( my $system = $systems_rs->next ) {
		$systems{ $system->instance_id } = $system;
	}

	my %cmdb_vars;
	my $cmdb_rs = $self->{schema}->resultset('CmdbSystem')
		->search( { instance_id => { '!=' => undef } }, { columns => [qw(instance_id vars)] } );
	while ( my $system = $cmdb_rs->next ) {
		$cmdb_vars{ $system->instance_id } = $system->vars;
	}

	my @instances;
	my $instance_rows = $self->{schema}->resultset('Instance')->search(
		{},
		{
			prefetch  => [ 'slug', 'group' ],
			order_by  => 'me.id',
			'+select' => [
				\'floor( extract( epoch FROM now() - me.lastseen ) )::bigint',
				\'coalesce( me.keyring_not_after <= now(), false )',
				\'floor( extract( epoch FROM now() - me.last_ensure_ok ) )::bigint',
			],
			'+as' => [ 'seen_ago', 'keyring_expired', 'ensured_ago' ],
		}
	);
	while ( my $row = $instance_rows->next ) {
		my @secondary;
		foreach my $group_id ( @{ $row->groups // [] } ) {
			if ( defined( $group_names{$group_id} ) ) {
				push( @secondary, $group_names{$group_id} );
			}
		}
		my $system   = $systems{ $row->id };
		my $seen_ago = $row->get_column('seen_ago');
		# A poll that landed after this transaction started is a hair negative.
		if ( defined($seen_ago) && $seen_ago < 0 ) {
			$seen_ago = 0;
		}
		my %instance = (
			id                  => $row->id,
			slug                => $row->slug->name,
			group               => $row->group->name,
			groups              => \@secondary,
			instance            => $row->name,
			full_name           => full_name( $row->slug->name, $row->group->name, $row->name ),
			os                  => undef,
			os_release          => undef,
			distro              => undef,
			distro_version      => undef,
			kernel              => undef,
			chassis             => undef,
			reboot_required     => undef,
			virtualization_type => undef,
			virtualization      => undef,
			seen_ago            => undef,
			ensured_ago         => $row->get_column('ensured_ago'),
			status              => $self->seen_status($seen_ago),
			agent_version       => $row->agent_version,
			agent_fatpacked     => $row->agent_fatpacked ? 1 : 0,
			agent_build_sha256  => $row->agent_build_sha256,
			keyring_job_id      => $row->keyring_job_id,
			keyring_expired     => 0,
			cmdb_vars           => $cmdb_vars{ $row->id },
			job_types           => $row->job_types,
			paused              => 0,
			pause_reason        => $row->pause_reason,
			paused_until        => $row->paused_until,
			host_instance_id    => $row->host_instance_id,
			host_kind           => $row->host_kind,
			host_guest_name     => $row->host_guest_name,
			runs_on             => undef,
			guests              => [],
		);
		if ( defined($system) ) {
			$instance{os}                  = $system->os;
			$instance{os_release}          = $system->os_release;
			$instance{distro}              = $system->distro;
			$instance{distro_version}      = $system->distro_version;
			$instance{kernel}              = $system->kernel;
			$instance{chassis}             = $system->chassis_serial;
			$instance{reboot_required}     = $system->reboot_required;
			$instance{virtualization_type} = $system->virtualization_type;
			$instance{virtualization}      = $system->virtualization;
		} ## end if ( defined($system) )
		if ( defined($seen_ago) ) {
			$instance{seen_ago} = $seen_ago + 0;
		}
		if ( $row->get_column('keyring_expired') ) {
			$instance{keyring_expired} = 1;
		}
		if ( $row->paused ) {
			$instance{paused} = 1;
		}
		push( @instances, \%instance );
	} ## end while ( my $row = $instance_rows->next )

	# Who runs on what, by full name, see WHERE THINGS RUN in
	# Monitoring::Sneck::DangerNoodle::Inventory.
	my %by_id = map { $_->{id} => $_ } @instances;
	foreach my $instance (@instances) {
		next if !defined( $instance->{host_instance_id} );
		my $host = $by_id{ $instance->{host_instance_id} };
		next if !defined($host);
		$instance->{runs_on} = $host->{full_name};
		push( @{ $host->{guests} }, $instance->{full_name} );
	}
	foreach my $instance (@instances) {
		@{ $instance->{guests} } = sort( @{ $instance->{guests} } );
	}

	return \@instances;
} ## end sub instances

=head2 dependents_for

Finds what depends on each of some instances, for job types that take
them down or change what they serve, so a job says what else it hits.
Takes an array ref of instance hash refs, as from L</instances>, and an
array ref of the job's types, as from L</step_types>. Returns an array
ref of hash refs of C<full_name> and C<dependents>, as
L<Monitoring::Sneck::DangerNoodle::Inventory/dependents> gives them, for
each instance that has any, in the order given. Empty unless a type is
in C<%DISRUPTS_DEPENDENTS>.

    my $hit = $jobs->dependents_for( $matched, [ 'reboot' ] );
    # [ { full_name => 'www:nas:nas-01', dependents => [ { full_name => 'www:web:web-01', via => 'mounts nfs nas-01:/export at /srv' } ] } ]

=cut

sub dependents_for {
	my ( $self, $instances, $types ) = @_;

	return [] if !grep { $DISRUPTS_DEPENDENTS{$_} } @{ $types // [] };
	require Monitoring::Sneck::DangerNoodle::Inventory;
	my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $self->{schema} );
	my %cache;
	my @hit;
	foreach my $instance ( @{$instances} ) {
		my $found = $inventory->dependents( $instance->{id}, \%cache );
		next if !defined( $found->{dependents}[0] );
		push( @hit, { full_name => $instance->{full_name}, dependents => $found->{dependents} } );
	}

	return \@hit;
} ## end sub dependents_for

=head2 outside_file_paths_for

Finds, for a job deploying files, the instances whose agents would
refuse some of the files, as their C<file_paths> do not cover them. Takes
an array ref of instance hash refs, as from L</instances>, and the job
values, for C<job_type>, C<job_details>, and C<default_cmdb>. Returns an
array ref of hash refs of C<full_name> and C<paths>, in the order given.
See L<Monitoring::Sneck::DangerNoodle::CMDB/outside_file_paths>.

    my $outside = $jobs->outside_file_paths_for( $matched, { job_type => 'files_deploy' } );
    # [ { full_name => 'www:web:web-01', paths => ['/etc/ssh/sshd_config'] } ]

=cut

sub outside_file_paths_for {
	my ( $self, $instances, $values ) = @_;

	my $job_type = $values->{job_type} // '';
	return [] if $job_type !~ /\A(?:files_deploy|multi|ensure)\z/;
	require Monitoring::Sneck::DangerNoodle::CMDB;
	my $cmdb = Monitoring::Sneck::DangerNoodle::CMDB->new(
		schema => $self->{schema},
		config => $self->{config},
		jobs   => $self
	);
	my @outside;
	foreach my $instance ( @{$instances} ) {
		my @paths = $cmdb->outside_file_paths( $values, $instance->{id} );
		push( @outside, { full_name => $instance->{full_name}, paths => \@paths } ) if @paths;
	}

	return \@outside;
} ## end sub outside_file_paths_for

=head2 seen_status

Takes the seconds since an instance last polled, or undef if it never
has, and returns C<never>, C<offline> if it is more than the
C<offline_after> config setting, or otherwise C<online>.

    my $status = $jobs->seen_status(900);
    # offline, with the default offline_after of 600

=cut

sub seen_status {
	my ( $self, $seen_ago ) = @_;

	return 'never'   if !defined($seen_ago);
	return 'offline' if $seen_ago > $self->{config}{offline_after};
	return 'online';
}

=head2 resolve_targets

Returns an array ref of the instances, as from L</instances>, matching
the targets. Dies if a pattern is bad or no targets are given.

- slug_targets :: Array ref of slug patterns.

- group_targets :: Array ref of group patterns.

- instance_targets :: Array ref of instance patterns.

- os_targets :: Array ref of OS patterns, such as C<freebsd>.

- os_release_targets :: Array ref of OS release patterns, such as
C<FreeBSD 14.*> or C<Debian GNU/Linux 13*>.

- kernel_targets :: Array ref of kernel version patterns, as from
C<uname -r>.

- var_targets :: Hash ref of CMDB var names to array refs of patterns,
every name having to match, such as C<< { ROLE => ['db'] } >>. Dots reach
into nested vars. Instances without a CMDB system never match. See
L<Monitoring::Sneck::DangerNoodle::Target/validate_vars>.

- inventory_targets :: Array ref of C<--iwhere> filters, such as
C<< block_devices=size>=1000000000000 >>, every one having to match. See
L<Monitoring::Sneck::DangerNoodle::Inventory/iwhere_ids>.

- group_targets_primary_only :: If true, only primary groups match.

- needs_reboot :: If true, only instances whose inventory says they need
a reboot match. Not a target by itself.

- instances :: Optional array ref from L</instances> to use instead of
fetching them, for when resolving many at once.

Every list given must match. The OS, OS release, and kernel come from
the inventory, so an instance that has not sent one never matches them.
Their whole names are matched as text. See
L<Monitoring::Sneck::DangerNoodle::Target>.

    my $matched = $jobs->resolve_targets( group_targets => ['web'], os_targets => ['freebsd'] );

=cut

sub resolve_targets {
	my ( $self, %opts ) = @_;

	my $compiled = compile_targets( \%opts );
	my @given_fields;
	foreach my $field (@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS) {
		if ( defined( $opts{$field} ) && defined( $opts{$field}[0] ) ) {
			push( @given_fields, $field );
		}
	}
	if ( ref( $opts{var_targets} ) eq 'HASH' && %{ $opts{var_targets} } ) {
		push( @given_fields, 'var_targets' );
	}
	if ( ref( $opts{inventory_targets} ) eq 'ARRAY' && defined( $opts{inventory_targets}[0] ) ) {
		push( @given_fields, 'inventory_targets' );
	}
	if ( !defined( $given_fields[0] ) ) {
		die( 'at least one slug, group, instance, OS, OS release, kernel, CMDB var, or inventory target is required, '
				. 'use * to target everything' );
	}

	my $instances = $opts{instances};
	if ( !defined($instances) ) {
		$instances = $self->instances;
	}
	require Monitoring::Sneck::DangerNoodle::Inventory;
	$compiled->{inventory}
		= Monitoring::Sneck::DangerNoodle::Inventory::iwhere_ids( $self->{schema}, $opts{inventory_targets} );
	my @matched;
	foreach my $instance ( @{$instances} ) {
		if ( instance_matches( $compiled, $instance ) ) {
			push( @matched, $instance );
		}
	}

	return \@matched;
} ## end sub resolve_targets

=head2 validate_stages

Checks and tidies the staging keys below in the hash ref given, for a
job, template, or cron. Blank strings become undef. Returns a list of
errors, empty if all is well. See L</STAGES>.

- canary :: Optional array ref of patterns matched as text against the
full names of the targets.

- canary_count :: Optional number of targets to pick at random as
canaries, or a percent of them such as C<10%>, under 100%.

- batch :: Optional number of targets per stage after the canaries, or
a percent of them, up to 100%.

- spread_by :: Optional. C<hypervisor>, C<chassis>, C<switch>, or
C<var:NAME>, what no stage may hold two targets sharing, see
L</spread_key>.

- max_failures :: Optional number of failed tasks a batch may have
before the job halts, or a percent of the batch. Defaults to 0.

- sneckary :: Optional array ref of sneck check or compliance test
patterns the canaries must pass after their task. A C<check:> or
C<compliance:> prefix limits a pattern to that kind. See L</SNECKARY>.

- sneckary_timeout :: Optional seconds the agent waits for sneck to run
again. Defaults to 420.

- soak :: Optional seconds the canaries must hold their change before
the next stage is released. See L</SOAK>.

- soak_fail :: Optional, C<halt>, the default, or C<hold>, what a canary
failing its soak does. See L</SOAK>.

    my @errors = Monitoring::Sneck::DangerNoodle::Jobs::validate_stages( { batch => '10%' } );

=cut

sub validate_stages {
	my ($values) = @_;

	my @errors;
	if ( defined( $values->{canary} ) ) {
		if ( ref( $values->{canary} ) ne 'ARRAY' ) {
			push( @errors, '"canary" must be a array' );
		} else {
			eval { validate_patterns( $values->{canary}, 1 ); };
			if ($EVAL_ERROR) {
				push( @errors, strip_error($EVAL_ERROR) );
			}
		}
	} ## end if ( defined( $values->{canary} ) )

	if ( defined( $values->{sneckary} ) ) {
		if ( ref( $values->{sneckary} ) ne 'ARRAY' ) {
			push( @errors, '"sneckary" must be a array' );
		} else {
			foreach my $pattern ( @{ $values->{sneckary} } ) {
				if ( !defined($pattern) || ref($pattern) || $pattern eq '' ) {
					push( @errors, '"sneckary" must be a array of patterns' );
					last;
				}
				my $bare = $pattern;
				$bare =~ s/\A(?:check|compliance)://;
				eval { validate_patterns( [$bare], 1 ); };
				if ($EVAL_ERROR) {
					push( @errors, strip_error($EVAL_ERROR) );
				}
			} ## end foreach my $pattern ( @{ $values->{sneckary} } )
		} ## end else [ if ( ref( $values->{sneckary} ) ne 'ARRAY')]
	} ## end if ( defined( $values->{sneckary} ) )
	if ( defined( $values->{sneckary_timeout} ) ) {
		if ( $values->{sneckary_timeout} eq '' ) {
			$values->{sneckary_timeout} = undef;
		} elsif ( ref( $values->{sneckary_timeout} ) || $values->{sneckary_timeout} !~ /\A[1-9][0-9]*\z/ ) {
			push( @errors, '"sneckary_timeout" must be a positive integer of seconds' );
		}
	}

	if ( defined( $values->{soak} ) ) {
		if ( $values->{soak} eq '' ) {
			$values->{soak} = undef;
		} elsif ( ref( $values->{soak} ) || $values->{soak} !~ /\A[1-9][0-9]{0,8}\z/ ) {
			push( @errors, '"soak" must be a positive integer of seconds' );
		}
	}
	if ( defined( $values->{soak_fail} ) ) {
		if ( $values->{soak_fail} eq '' ) {
			$values->{soak_fail} = undef;
		} elsif ( ref( $values->{soak_fail} ) || $values->{soak_fail} !~ /\A(?:halt|hold)\z/ ) {
			push( @errors, '"soak_fail" must be halt or hold' );
		}
	}

	if ( defined( $values->{spread_by} ) ) {
		if ( ref( $values->{spread_by} ) ) {
			push( @errors, '"spread_by" must be hypervisor, chassis, switch, or var:NAME' );
		} else {
			$values->{spread_by} =~ s/\A\s+|\s+\z//g;
			if ( $values->{spread_by} eq '' ) {
				$values->{spread_by} = undef;
			} elsif ( $values->{spread_by} !~ /\A(?:hypervisor|chassis|switch|var:[A-Za-z0-9_][A-Za-z0-9_.\-]*)\z/ ) {
				push( @errors, '"spread_by" must be hypervisor, chassis, switch, or var:NAME' );
			}
		}
	} ## end if ( defined( $values->{spread_by} ) )

	my %limits = (
		canary_count => [ 1, 99,  'a positive number or a percent under 100%' ],
		batch        => [ 1, 100, 'a positive number or a percent up to 100%' ],
		max_failures => [ 0, 100, '0 or more, or a percent up to 100%' ],
	);
	foreach my $key ( sort( keys(%limits) ) ) {
		next if !defined( $values->{$key} );
		my ( $minimum, $max_percent, $wanted ) = @{ $limits{$key} };
		if ( ref( $values->{$key} ) ) {
			push( @errors, '"' . $key . '" must be ' . $wanted );
			next;
		}
		my $value = $values->{$key};
		$value =~ s/\A\s+|\s+\z//g;
		if ( $value eq '' ) {
			$values->{$key} = undef;
			next;
		}
		my $number;
		my $percent;
		if ( $value =~ /\A([0-9]+)(%?)\z/ ) {
			$number  = $1;
			$percent = $2;
		}
		if ( !defined($number) || $number < $minimum || ( $percent && $number > $max_percent ) ) {
			push( @errors, '"' . $key . '" must be ' . $wanted );
			next;
		}
		# Drop leading zeros, so "007" is stored as "7".
		$number =~ s/\A0+(?=[0-9])//;
		$values->{$key} = $number . $percent;
	} ## end foreach my $key ( sort( keys(%limits) ) )

	if ( ref( $values->{canary} ) eq 'ARRAY' && defined( $values->{canary}[0] ) && defined( $values->{canary_count} ) )
	{
		push( @errors, '"canary" and "canary_count" can not both be given' );
	}

	return @errors;
} ## end sub validate_stages

=head2 has_canary

Returns 1 if a Job row or job values hash ref uses canaries, otherwise
0. When it does, stage 0 is the canaries.

    my $canaries = $jobs->has_canary($job);

=cut

sub has_canary {
	my ( $self, $job ) = @_;

	my %values;
	if ( ref($job) eq 'HASH' ) {
		%values = %{$job};
	} else {
		%values = $job->get_inflated_columns;
	}

	return 1 if defined( $values{canary}[0] );
	return 1 if defined( $values{canary_count} );
	return 0;
} ## end sub has_canary

=head2 verify_vars

Returns the CMDB vars a job of the type and details given sets up, whose
drift verifies its tasks, see L</VERIFYING>, or a empty list if it sets
none up or is a dry run. Steps that are dry runs, or only run on a
rollback, are left out, unless C<dry_runs> is given true, as for
L</TARGETING BY DRIFT>.

    my @vars = verify_vars( 'ensure', { order => [ 'packages', 'services' ] } );    # ( 'packages', 'services' )
    my @all  = verify_vars( 'package_config', { dry_run => 1 }, dry_runs => 1 );    # ( 'packages' )

=cut

sub verify_vars {
	my ( $job_type, $details, %opts ) = @_;

	$details = {} if ref($details) ne 'HASH';
	return ()     if $details->{dry_run} && !$opts{dry_runs};
	my @types;
	if ( ( $job_type // '' ) eq 'multi' ) {
		foreach my $step ( @{ ref( $details->{steps} ) eq 'ARRAY' ? $details->{steps} : [] } ) {
			next if ref($step) ne 'HASH';
			next if ( $step->{when} // '' ) eq 'rollback';
			next if ref( $step->{details} ) eq 'HASH' && $step->{details}{dry_run} && !$opts{dry_runs};
			push( @types, $step->{job_type} // '' );
		}
	} elsif ( ( $job_type // '' ) eq 'ensure' ) {
		# a name in the order that is not a var of the server's own may be a
		# unit from another distro, whose job type is KEY_config
		my %outside_units = map { $_ => $_ . '_config' }
			grep { defined( Monitoring::Sneck::DangerNoodle::Units::unit_of( $_ . '_config' ) ) }
			grep { defined($_) && !ref($_) } @{ ref( $details->{order} ) eq 'ARRAY' ? $details->{order} : [] };
		@types = map { $_->[1] } ensure_steps( $details, \%outside_units );
	} else {
		@types = ( $job_type // '' );
	}

	# a unit from another distro sets up its own var, KEY of KEY_config
	return uniq( grep { defined($_) }
		map { $VERIFY_VARS{$_} // Monitoring::Sneck::DangerNoodle::Units::unit_of($_) } @types );
} ## end sub verify_vars

=head2 expects_sneckary

Returns 1 if tasks of a stage of a Job row are canaries that must pass a
sneckary, otherwise 0.

    my $check = $jobs->expects_sneckary( $job, $task->stage );

=cut

sub expects_sneckary {
	my ( $self, $job, $stage ) = @_;

	return 0 if $stage != 0;
	return 0 if !$self->has_canary($job);
	return 0 if !defined( $job->sneckary->[0] );
	return 1;
}

=head2 task_outcomes

Sorts the tasks of a Job row by how they went, for
L</FAILURE CORRELATION>. Tasks on a deleted instance are left out.

- failed :: Ended failed, errored, timed out, lost, or C<no_reboot>, or
ended ok but did not pass a sneckary it had to, or drifted, as for the
stage gates.

- succeeded :: Ended ok and passed what it had to.

- remaining :: Held in a stage not released yet, or canceled by a halt
before release, so never ran.

Tasks still waiting in a released stage or running are in none of
them. Returns a hash ref of those three keys to hash refs of instance IDs
to task IDs.

    my $outcomes = $jobs->task_outcomes($job);
    # { failed => { 4 => 101 }, succeeded => { 5 => 102, 6 => 103 }, remaining => { 7 => 104 } }

=cut

sub task_outcomes {
	my ( $self, $job ) = @_;

	my %outcomes = ( failed => {}, succeeded => {}, remaining => {} );
	my $tasks = $self->{schema}->resultset('Task')->search( { job_id => $job->id, instance_id => { '!=' => undef } } );
	while ( my $task = $tasks->next ) {
		my $outcome;
		if ( $FAILED_STATES{ $task->state } ) {
			$outcome = 'failed';
		} elsif ( $task->state eq 'ok' ) {
			$outcome = 'succeeded';
			if ( $self->expects_sneckary( $job, $task->stage ) && ( $task->sneckary // '' ) ne 'passed' ) {
				$outcome = 'failed';
			}
			if ( ( $task->verify // '' ) eq 'drifted' ) {
				$outcome = 'failed';
			}
		} elsif ( !defined( $task->released_at ) && $task->state =~ /\A(?:pending|canceled)\z/ ) {
			$outcome = 'remaining';
		}
		next if !defined($outcome);
		$outcomes{$outcome}{ $task->instance_id } = $task->id;
	} ## end while ( my $task = $tasks->next )

	return \%outcomes;
} ## end sub task_outcomes

=head2 correlate

Finds the inventory features that set failed targets apart from those
that succeeded, see L</FAILURE CORRELATION>. Takes a hash with the keys
below, each a hash ref of instance IDs to hash refs of the features it
has, such as C<packages.openssl=3.0.13> or C<system.bios_version=2.1>,
as keys with true values.

- failed :: The instances whose tasks failed. At least one is needed.

- succeeded :: The instances whose tasks succeeded. At least one is
needed.

- remaining :: The instances whose tasks have not run, for how many of
them share each feature. Optional.

- min_score :: The least score listed, default 0.5. See below.

- limit :: The most listed, default 20.

A feature's score is the share of failed instances with it, less the
share of succeeded ones with it, so 1 means all the failed ones have it
and none of the succeeded ones do. Features the succeeded ones have and
the failed ones lack are scored the same way round, with C<present> 0.

Returns an array ref of hash refs, highest score first, then most failed
instances, then by feature, each with the keys below.

- feature :: Such as C<packages.openssl=3.0.13>.

- present :: 1 if the failed instances have it, 0 if they lack it.

- score :: Rounded to two places.

- failed, succeeded :: How many of each have it.

- remaining :: How many of the remaining have it, or with C<present> 0,
lack it.

    my $found = correlate(
        failed    => { 4 => { 'system.bios_version=2.1' => 1 } },
        succeeded => { 5 => { 'system.bios_version=2.4' => 1 } },
        remaining => { 6 => { 'system.bios_version=2.1' => 1 } },
    );
    # [ { feature => 'system.bios_version=2.1', present => 1, score => 1, failed => 1, succeeded => 0, remaining => 1 },
    #   { feature => 'system.bios_version=2.4', present => 0, score => 1, failed => 0, succeeded => 1, remaining => 1 } ]

=cut

sub correlate {
	my (%opts) = @_;

	my $failed          = $opts{failed}    // {};
	my $succeeded       = $opts{succeeded} // {};
	my $remaining       = $opts{remaining} // {};
	my $min_score       = $opts{min_score} // 0.5;
	my $limit           = $opts{limit}     // 20;
	my $failed_total    = scalar( keys( %{$failed} ) );
	my $succeeded_total = scalar( keys( %{$succeeded} ) );
	return [] if !$failed_total || !$succeeded_total;

	my $count = sub {
		my ($group) = @_;
		my %counts;
		foreach my $features ( values( %{$group} ) ) {
			$counts{$_}++ foreach ( keys( %{$features} ) );
		}
		return \%counts;
	};
	my $failed_counts    = $count->($failed);
	my $succeeded_counts = $count->($succeeded);
	my $remaining_counts = $count->($remaining);
	my $remaining_total  = scalar( keys( %{$remaining} ) );

	my @found;
	my %features = ( %{$failed_counts}, %{$succeeded_counts} );
	foreach my $feature ( keys(%features) ) {
		my $failed_share    = ( $failed_counts->{$feature}    // 0 ) / $failed_total;
		my $succeeded_share = ( $succeeded_counts->{$feature} // 0 ) / $succeeded_total;
		my $present         = $failed_share >= $succeeded_share ? 1 : 0;
		my $score           = abs( $failed_share - $succeeded_share );
		next if $score < $min_score;
		my $remaining_with = $remaining_counts->{$feature} // 0;
		push(
			@found,
			{
				feature   => $feature,
				present   => $present,
				score     => sprintf( '%.2f', $score ) + 0,
				failed    => $failed_counts->{$feature}    // 0,
				succeeded => $succeeded_counts->{$feature} // 0,
				remaining => $present ? $remaining_with : $remaining_total - $remaining_with,
			}
		);
	} ## end foreach my $feature ( keys(%features) )
	@found = sort {
			   $b->{score}   <=> $a->{score}
			|| $b->{present} <=> $a->{present}
			|| $b->{failed}  <=> $a->{failed}
			|| $a->{feature} cmp $b->{feature}
	} @found;
	splice( @found, $limit ) if @found > $limit;

	return \@found;
} ## end sub correlate

=head2 plan

Checks the args for L</create> and works out what it would do, without
creating anything. Takes the same args. Dies on bad input, the same as
L</create> would, including C<start> and C<expire> not being valid
times.

Returns a hash ref with the keys below.

- details :: The cleaned up job details.

- matched :: Array ref of the instances matched, as from L</instances>.
With C<skip_offline>, offline instances are left out.

- offline :: Array ref of the instances matched that are offline or have
never polled, see L</seen_status>. With C<skip_offline>, these are the
ones left out of C<matched>.

- refusing :: Array ref of the instances matched whose agents do not run
the job type, from C<job_types> in their C<agent.json>, left out of
C<matched>.

- paused :: Array ref of the instances matched that are paused, left
out of C<matched> unless C<include_paused> is true.

- agent_current, agent_unpacked :: For a agent_update job, array refs of
the instances matched left out of C<matched> as their agents already run
its build, or do not run as a fatpacked file and C<include_unpacked> is
not set. Empty otherwise. See L</AGENT UPDATES>.

- cmdb_default, cmdb_without, cmdb_skipped :: Array refs of the instances
without a CMDB system using the default one, getting the task anyway,
or left out. See L<Monitoring::Sneck::DangerNoodle::CMDB/plan>.

- refused :: Array ref of the matched instances C<check> refused. Empty
if none were or no C<check> was given.

- hosting :: For job types that take a host down or restart it, reboot,
package_upgrade, kernel_config, and boot_config, including as steps,
array ref of hashes of C<full_name> and C<guests> for each matched
instance that other instances run on, so their guests go with it. See
WHERE THINGS RUN in L<Monitoring::Sneck::DangerNoodle::Inventory>. Empty
otherwise.

- dependents :: What else the job hits, from L</dependents_for>, for
those types plus service, service_config, package, share_config,
zfs_config, mount_config, network_config, time_config, logging_config,
and dhcp_server_config. Empty otherwise.

- outside_file_paths :: For a job deploying files, the matched instances
whose agents would refuse some of them, from L</outside_file_paths_for>.
Empty otherwise.

- stages :: Array ref of stages, each an array ref of instances, canaries
first. See L</STAGES>. Canaries picked at random by C<canary_count> are
picked again by L</create>, so may differ.

- signatures_required :: How many signers it would need before its
tasks are handed out, 0 for none. See L</SIGNING>.

    my $plan = $jobs->plan( job_type => 'shell', job_details => { run => 'uptime' }, os_targets => ['freebsd'] );
    print scalar( @{ $plan->{matched} } ) . " instances\n";

=cut

sub plan {
	my ( $self, %opts ) = @_;

	my $details = $self->validate_details( $opts{job_type}, $opts{job_details} );
	$details = $self->_keyring_details($details) if $opts{job_type} eq 'keyring_update';

	foreach my $timeout (qw(pickup_timeout run_timeout)) {
		if ( defined( $opts{$timeout} ) && ( ref( $opts{$timeout} ) || $opts{$timeout} !~ /\A[1-9][0-9]*\z/ ) ) {
			die( '"' . $timeout . '" must be a positive integer' );
		}
	}
	# The confirm window counts against the run timeout.
	if ( defined( $details->{confirm} ) ) {
		my $run_timeout = $opts{run_timeout};
		if ( !defined($run_timeout) ) {
			$run_timeout = $self->{config}{run_timeout};
		}
		if ( defined($run_timeout) && $details->{confirm} >= $run_timeout ) {
			die( '"confirm" must be less than the run timeout, ' . $run_timeout );
		}
	}
	foreach my $string (qw(name description note ticket_id start expire)) {
		if ( defined( $opts{$string} ) && ref( $opts{$string} ) ) {
			die( '"' . $string . '" must be a string' );
		}
	}
	foreach my $time (qw(start expire)) {
		next if !defined( $opts{$time} );
		if ( !$self->{schema}->valid_time( $opts{$time} ) ) {
			die( '"' . $time . '" is not a valid time' );
		}
	} ## end foreach my $time (qw(start expire))

	my @stage_errors = validate_stages( \%opts );
	if ( defined( $stage_errors[0] ) ) {
		die( join( "\n", @stage_errors ) );
	}
	if ( defined( $opts{sneckary} ) && defined( $opts{sneckary}[0] ) && !$self->has_canary( \%opts ) ) {
		die('"sneckary" needs canaries, from "canary" or "canary_count"');
	}
	if ( defined( $opts{soak} ) && !$self->has_canary( \%opts ) ) {
		die('"soak" needs canaries, from "canary" or "canary_count"');
	}
	if ( defined( $opts{soak_fail} ) && !defined( $opts{soak} ) ) {
		die('"soak_fail" needs "soak"');
	}
	if ( $opts{verify_gate} && !verify_vars( $opts{job_type}, $details ) ) {
		die('"verify_gate" needs a config job type, not a dry run, see VERIFYING');
	}
	_check_cmdb( $opts{job_type}, \%opts, $details );

	my %targets;
	foreach my $field (@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS) {
		$targets{$field} = $opts{$field} // [];
	}
	$targets{var_targets}       = $opts{var_targets}       // {};
	$targets{inventory_targets} = $opts{inventory_targets} // [];
	my $matched;
	if ( defined( $opts{instance_ids} ) ) {
		if ( ref( $opts{instance_ids} ) ne 'ARRAY' ) {
			die('"instance_ids" must be a array');
		}
		my %wanted;
		foreach my $instance_id ( @{ $opts{instance_ids} } ) {
			$wanted{$instance_id} = 1;
		}
		$matched = [ grep { $wanted{ $_->{id} } } @{ $self->instances } ];
	} else {
		$matched = $self->resolve_targets(
			%targets,
			group_targets_primary_only => $opts{group_targets_primary_only},
			needs_reboot               => $opts{needs_reboot},
		);
		if ( $opts{drifted} ) {
			my @vars = verify_vars( $opts{job_type}, $details, dry_runs => 1 );
			die('"drifted" needs a config job type, see TARGETING BY DRIFT') if !@vars;
			die('"drifted" needs a drift check, as the daemon gives')        if ref( $opts{drift_check} ) ne 'CODE';
			$matched = [ grep { $opts{drift_check}->( $_->{id}, \@vars ) } @{$matched} ];
		}
	} ## end else [ if ( defined( $opts{instance_ids} ) ) ]

	# The agent would refuse these anyway, as would one not running every
	# type a multi job's steps are.
	my @types = step_types( $opts{job_type}, $details );
	if ( grep { $_ eq 'network_config' } @types[ 1 .. $#types ] ) {
		if ( !$details->{dry_run} && !defined( $details->{confirm} ) ) {
			die(
				'"confirm" is needed for a job with a network_config step, so a change that cuts the host off is put back'
			);
		}
	}
	my @refusing;
	my @accepting;
	foreach my $instance ( @{$matched} ) {
		# An agent without job_types runs every type.
		if ( !defined( $instance->{job_types} ) ) {
			push( @accepting, $instance );
			next;
		}
		my %runs;
		foreach my $agent_type ( @{ $instance->{job_types} } ) {
			$runs{$agent_type} = 1;
		}
		my $refuses = 0;
		foreach my $type (@types) {
			if ( !$runs{$type} ) {
				$refuses = 1;
			}
		}
		if ($refuses) {
			push( @refusing, $instance );
		} else {
			push( @accepting, $instance );
		}
	} ## end foreach my $instance ( @{$matched} )
	if ( defined( $refusing[0] ) ) {
		$matched = \@accepting;
	}

	# A agent_update job leaves out the agents already running its build,
	# and those not running as a fatpacked file unless include_unpacked.
	my @agent_current;
	my @agent_unpacked;
	if ( $opts{job_type} eq 'agent_update' ) {
		my %left_out;
		foreach my $instance ( @{$matched} ) {
			if ( ( $instance->{agent_build_sha256} // '' ) eq $details->{sha256} ) {
				push( @agent_current, $instance );
				$left_out{ $instance->{id} } = 1;
			} elsif ( !$instance->{agent_fatpacked} && !$details->{include_unpacked} ) {
				push( @agent_unpacked, $instance );
				$left_out{ $instance->{id} } = 1;
			}
		}
		$matched = [ grep { !$left_out{ $_->{id} } } @{$matched} ];
	} ## end if ( $opts{job_type} eq 'agent_update' )

	my @paused = grep { $_->{paused} } @{$matched};
	if ( !$opts{include_paused} ) {
		$matched = [ grep { !$_->{paused} } @{$matched} ];
	}

	my @offline = grep { $_->{status} ne 'online' } @{$matched};
	if ( $opts{skip_offline} ) {
		$matched = [ grep { $_->{status} eq 'online' } @{$matched} ];
	}

	# Targets that host other instances, for job types that take the host
	# down or restart it, so their guests go too.
	my @hosting;
	if ( grep { $DISRUPTS_GUESTS{$_} } @types ) {
		foreach my $instance ( @{$matched} ) {
			next if !defined( $instance->{guests}[0] );
			push( @hosting, { full_name => $instance->{full_name}, guests => $instance->{guests} } );
		}
	}
	my $dependents = $self->dependents_for( $matched, \@types );

	my $cmdb = Monitoring::Sneck::DangerNoodle::CMDB->new(
		schema => $self->{schema},
		config => $self->{config},
		jobs   => $self
	);
	my $cmdb_plan = $cmdb->plan( \%opts, $matched );
	$matched = $cmdb_plan->{matched};

	my $secrets = Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $self->{schema}, config => $self->{config} );
	$secrets->check_use( $details, $matched );

	# A user_config or bmc_config job hands out the password secrets each
	# instance's CMDB system names, so each must be usable there, and check
	# is given them as cmdb_secrets, to ask for secret.use where any are named.
	if ( grep { $_ eq 'user_config' || $_ eq 'bmc_config' } @types ) {
		my @checked;
		my @errors;
		foreach my $instance ( @{$matched} ) {
			my @names = $cmdb->user_secrets( \%opts, $instance->{id} );
			if ( defined( $names[0] ) ) {
				my $usable = eval { $secrets->check_names( \@names, [$instance] ); 1 };
				if ( !$usable ) {
					push( @errors, $EVAL_ERROR );
				}
			}
			push( @checked, { %{$instance}, cmdb_secrets => \@names } );
		} ## end foreach my $instance ( @{$matched} )
		die( join( "\n", @errors ) ) if defined( $errors[0] );
		$matched = \@checked;
	} ## end if ( grep { $_ eq 'user_config' || $_ eq 'bmc_config'...})

	# A time_config job is refused for a system whose services var sets the
	# state of a time daemon, saying which, so even a dry run shows it.
	if ( grep { $_ eq 'time_config' } @types ) {
		my @conflicts;
		foreach my $instance ( @{$matched} ) {
			my $why = $cmdb->time_conflicts( \%opts, $instance->{id} );
			push( @conflicts, $instance->{full_name} . ': ' . $why ) if defined($why);
		}
		die( join( "\n", @conflicts ) ) if defined( $conflicts[0] );
	}

	my $outside_file_paths = $self->outside_file_paths_for( $matched, \%opts );

	my @refused;
	if ( defined( $opts{check} ) ) {
		@refused = grep { !$opts{check}->($_) } @{$matched};
	}

	# Those given first go first, in that order, the rest after as they were.
	if ( ref( $opts{priority_ids} ) eq 'ARRAY' ) {
		my %rank;
		foreach my $index ( 0 .. $#{ $opts{priority_ids} } ) {
			$rank{ $opts{priority_ids}[$index] } //= $index;
		}
		my $last = scalar( @{ $opts{priority_ids} } );
		$matched = [ sort { ( $rank{ $a->{id} } // $last ) <=> ( $rank{ $b->{id} } // $last ) } @{$matched} ];
	}

	my $stages = $self->_stages( $matched, \%opts );

	my $signatures_required = 0;
	if ( defined( $matched->[0] ) ) {
		$signatures_required = $self->signatures_required( $opts{job_type}, $details );
	}

	return {
		details             => $details,
		matched             => $matched,
		offline             => \@offline,
		paused              => \@paused,
		refused             => \@refused,
		stages              => $stages,
		refusing            => \@refusing,
		agent_current       => \@agent_current,
		agent_unpacked      => \@agent_unpacked,
		signatures_required => $signatures_required,
		cmdb_default        => $cmdb_plan->{default},
		cmdb_without        => $cmdb_plan->{without},
		cmdb_skipped        => $cmdb_plan->{skipped},
		hosting             => \@hosting,
		dependents          => $dependents,
		outside_file_paths  => $outside_file_paths,
	};
} ## end sub plan

# _check_cmdb
#
# Checks the CMDB job values against the job type and details.
#
# Args...
#   - job_type :: The job type.
#   - opts :: Hash ref of the job values, tidied in place by
#     Monitoring::Sneck::DangerNoodle::CMDB::validate_job_values.
#   - details :: The cleaned up job details. For a multi job, the CMDB
#     files and env go to the steps that can take them.
#
# Returns nothing. Dies listing every problem.
#
# Example...
#   _check_cmdb( 'ansible', \%opts, $details );
sub _check_cmdb {
	my ( $job_type, $opts, $details ) = @_;

	my @errors = Monitoring::Sneck::DangerNoodle::CMDB::validate_job_values($opts);
	my %files;
	if ( ref( $opts->{cmdb_files} ) eq 'HASH' ) {
		%files = %{ $opts->{cmdb_files} };
	}
	# Each type and details the CMDB files and env may go to.
	my @runs = ( { job_type => $job_type, details => $details } );
	if ( $job_type eq 'multi' ) {
		@runs = ();
		foreach my $step ( @{ $details->{steps} // [] } ) {
			push( @runs, { job_type => $step->{job_type}, details => $step->{details} // {} } );
		}
	}
	my @file_runs;
	my $env_run_found = 0;
	foreach my $run (@runs) {
		if ( $run->{job_type} =~ /\A(?:ansible|script)\z/ ) {
			push( @file_runs, $run );
		}
		if ( $run->{job_type} =~ /\A(?:shell|ansible|script)\z/ ) {
			$env_run_found = 1;
		}
	}
	if ( %files && !defined( $file_runs[0] ) ) {
		push( @errors, '"cmdb_files" is only for ansible and script jobs, or multi jobs with such steps' );
	}
	if ( $opts->{cmdb_env} && !$env_run_found ) {
		push( @errors, '"cmdb_env" is only for shell, ansible, and script jobs, or multi jobs with such steps' );
	}
	my %seen;
	foreach my $file_name ( values(%files) ) {
		next if !defined($file_name);
		if ( $seen{$file_name} ) {
			push( @errors, 'CMDB file "' . $file_name . '" is given more than once' );
		}
		$seen{$file_name} = 1;
		foreach my $run (@file_runs) {
			my %taken;
			foreach my $taken_name ( keys( %{ $run->{details}{files} // {} } ) ) {
				$taken{$taken_name} = 1;
			}
			foreach my $taken_name ( keys( %{ $run->{details}{secret_files} // {} } ) ) {
				$taken{$taken_name} = 1;
			}
			if ( $taken{$file_name} ) {
				push( @errors, 'CMDB file "' . $file_name . '" clashes with a file the job already has' );
				last;
			}
		} ## end foreach my $run (@file_runs)
	} ## end foreach my $file_name ( values(%files) )

	if ( defined( $errors[0] ) ) {
		die( join( "\n", @errors ) );
	}

	return;
} ## end sub _check_cmdb

=head2 create

Creates a job and its tasks in one transaction. Returns the job row.
Dies on bad input or if C<check> refuses an instance.
Its signing payload is built and, if it needs signatures, its first stage
held. See L</SIGNING>.

- job_type :: Required. The job type.

- job_details :: Hash ref of details for the job type.

- slug_targets, group_targets, instance_targets, os_targets,
os_release_targets, kernel_targets, group_targets_primary_only,
needs_reboot :: See L</resolve_targets>.

- name, description, note, ticket_id :: Optional strings.

- start, expire :: Optional times, anything PostgreSQL takes for a
timestamptz.

- pickup_timeout, run_timeout :: Optional seconds. Defaults come from
the config when the timeouts are checked. A C<confirm> in the details
must be less than the run timeout, see L</CONFIRM>.

- created_by :: Who created it.

- cron_id :: Optional ID of the cron that created it.

- template_id :: Optional ID of the template it was made from.

- instance_ids :: Optional array ref of instance IDs to run on instead of
resolving the targets, which are then only stored as a record. IDs of
instances that no longer exist are ignored. Used for reruns.

- priority_ids :: Optional array ref of instance IDs that go first, in
that order, the rest after them, so they fill the first stages after any
canaries. Used by vuln.fix to fix exposed instances first.

- rerun_of :: Optional ID of the job this reruns.

- stream :: If true, the agent streams the output as it runs. See
L<Monitoring::Sneck::DangerNoodle::Web>.

- skip_offline :: If true, instances that are offline or have never
polled get no task. See L</seen_status>.

- canary, canary_count, batch, spread_by, max_failures, sneckary,
sneckary_timeout, soak, soak_fail :: Run it in stages. See L</STAGES>,
L</SNECKARY>, L</SOAK>, and L</validate_stages>.

- verify_gate :: If true, drifted tasks are failures. See L</VERIFYING>.

- drifted, drift_check :: If drifted is true, only instances drift_check
says have drift for the job's vars, a code ref taking a instance ID and
a array ref of var names, returning true or false. See
L</TARGETING BY DRIFT>.

- include_paused :: If true, paused instances get tasks too. See
L</PAUSING>.

- cmdb_files, cmdb_env, cmdb_env_prefix, allow_missing_cmdb,
default_cmdb :: Hand each instance its own config from the CMDB. See
L<Monitoring::Sneck::DangerNoodle::CMDB/JOBS>.

- check :: Optional code ref called with each matched instance hash ref.
If it returns false, nothing is created and it dies listing the
refused instances. For a user_config job, each instance given to it
has C<cmdb_secrets>, an array ref of the password secrets its CMDB
system names, and each must be usable on it, see
L<Monitoring::Sneck::DangerNoodle::CMDB/USERS>.

- cron_signed :: Optional hash ref of C<payload> and C<signing> of the
signed cron making it, for jobs from crons whose signature is good. The
job is then not held, and they are handed to agents with it. See
L<Monitoring::Sneck::DangerNoodle::Cron/SIGNING>.

- template_signed :: Optional hash ref of C<payload> and C<signing> of
the signed template it is made from, for jobs its signature covers. The
job is then not held either. See
L<Monitoring::Sneck::DangerNoodle::Templates/SIGNING>.

- links :: Optional array ref of up to 8 chain links, each a hash ref
as listed below, made along with the job in the same transaction. See
L</CHAINS>.

- delegate_for :: Optional array ref of instance IDs, making the job a
delegated one, see L</DELEGATES>, its targets matching the one instance
that gets a task for each of these. It is then the first job of a chain,
even without links. Used for rerunning a chain from a delegated link.

Each link in C<links> is a hash ref of:

- values :: The job values of the link, as from its template. Only the
keys in C<@LINK_JOB_FIELDS> are taken.

- check :: As above, for its job type.

- when, after_reboot, reboot_timeout, delay, barrier, require,
only_succeeded, delegate :: How it follows the link before, see
L</validate_link>.

- template_signature :: Optional code ref called with the hash ref of
the job values the link's job is made with and its position, returning
a hash ref whose C<signed> is passed as its C<template_signed>, see
L<Monitoring::Sneck::DangerNoodle::Templates/signature_for>.

- rerun_of :: Optional ID of the job its job reruns.

=cut

sub create {
	my ( $self, %opts ) = @_;

	my $given_links = $opts{links} // [];
	delete( $opts{links} );
	if ( ref($given_links) ne 'ARRAY' ) {
		die('"links" must be a array of chain links');
	}
	my $delegate_for = $opts{delegate_for};
	if ( defined($delegate_for) && ref($delegate_for) ne 'ARRAY' ) {
		die('"delegate_for" must be a array of instance IDs');
	}
	return $self->_create_job(%opts) if !defined( $given_links->[0] ) && !defined($delegate_for);

	my @links  = $self->_chain_links($given_links);
	my $schema = $self->{schema};
	my $head;
	$schema->txn_do(
		sub {
			$head = $self->_create_job(%opts);
			my %head_values = ( chain_head_id => $head->id, chain_position => 0 );
			# Marked delegated, so its tasks are canceled if the instance one
			# runs for is deleted, see advance_chains.
			if ( defined($delegate_for) ) {
				( $head_values{chain_link} ) = validate_link( { delegate => 1 } );
			}
			$head->update( \%head_values );
			my $previous = $head;
			foreach my $position ( 1 .. scalar(@links) ) {
				my $link = $links[ $position - 1 ];
				# Only instances that got a task in the link before go on, a
				# delegated one's by the instance each was for.
				my %parents;
				foreach my $task ( $previous->tasks->all ) {
					my $chain_instance = $task->for_instance_id // $task->instance_id;
					next if !defined($chain_instance);
					$parents{$chain_instance} = $task->id;
				}
				my %link_opts = (
					%{ $link->{values} },
					ticket_id => $link->{values}{ticket_id} // $opts{ticket_id},
					check     => $link->{check},
				);
				# A barrier runs on its own targets, made now, held as a whole
				# until the rest before it is done, see advance_chains.
				# A delegated one runs on its own target once per instance
				# coming through.
				if ( $link->{link}{barrier} ) {
					%parents = ();
				} elsif ( !$link->{link}{delegate} ) {
					$link_opts{instance_ids}   = [ keys(%parents) ];
					$link_opts{include_paused} = 1;
				}
				# Covered by its template's signature, it is not held for more.
				my $template_signed;
				if ( defined( $link->{template_signature} ) ) {
					$template_signed = $link->{template_signature}->( \%link_opts, $position )->{signed};
				}
				$previous = $self->_create_job(
					%link_opts,
					created_by      => $opts{created_by},
					cron_id         => $opts{cron_id},
					template_signed => $template_signed,
					rerun_of        => $link->{rerun_of},
					chain           => {
						head_id  => $head->id,
						position => $position,
						link     => $link->{link},
						parents  => \%parents,
						barrier  => $link->{link}{barrier}  ? 1 : 0,
						delegate => $link->{link}{delegate} ? 1 : 0,
					},
				);
			} ## end foreach my $position ( 1 .. scalar(@links) )
		}
	);
	$head->discard_changes;

	return $head;
} ## end sub create

=head2 plan_chain

Works out what each link of a chain would run on, without making
anything, for dry runs. Each link runs on the instances the one before
it would, less those its own job type or CMDB settings leave out, or
for a barrier, on its own targets, before any C<only_succeeded> narrows
them.

- matched :: Array ref of instance hash refs the first job runs on, as
from L</plan>.

- links :: Array ref of chain links, as for L</create>.

Returns an array ref with a hash ref per link of C<position>, C<link>,
its cleaned up link keys as L</validate_link> returns them, C<values>,
its job values, C<plan>, from L</plan>, and C<signature>, what its
C<template_signature> returned, or undef. A
delegated link also has C<for>, the instances it would run for. Dies
as L</create> would.

    my $links = $jobs->plan_chain( matched => $plan->{matched}, links => [ { values => { job_type => 'reboot' } } ] );

=cut

sub plan_chain {
	my ( $self, %opts ) = @_;

	my $given_links = $opts{links} // [];
	if ( ref($given_links) ne 'ARRAY' ) {
		die('"links" must be a array of chain links');
	}
	my @links   = $self->_chain_links($given_links);
	my $matched = $opts{matched} // [];
	my @planned;
	foreach my $position ( 1 .. scalar(@links) ) {
		my $link      = $links[ $position - 1 ];
		my %link_opts = ( %{ $link->{values} }, check => $link->{check}, );
		if ( !$link->{link}{barrier} && !$link->{link}{delegate} ) {
			$link_opts{instance_ids}   = [ map { $_->{id} } @{$matched} ];
			$link_opts{include_paused} = 1;
		}
		my $plan = $self->plan(%link_opts);
		delegate_check( $plan, $link->{values}{name}, $link->{values}{job_type} ) if $link->{link}{delegate};
		my $signature;
		if ( defined( $link->{template_signature} ) ) {
			$signature = $link->{template_signature}->( \%link_opts, $position );
		}
		push(
			@planned,
			{
				position  => $position,
				link      => $link->{link},
				values    => $link->{values},
				plan      => $plan,
				signature => $signature,
				for       => $link->{link}{delegate} ? $matched : undef,
			}
		);
		# A delegated link passes on the instances it ran for.
		$matched = $plan->{matched} if !$link->{link}{delegate};
	} ## end foreach my $position ( 1 .. scalar(@links) )

	return \@planned;
} ## end sub plan_chain

# _chain_links
#
# Checks the chain links given to create or plan_chain, see CHAINS.
#
# Args...
#   - given_links :: Array ref of link hash refs, each with values, the job
#     values, check and template_signature, optional code refs, the link
#     keys validate_link takes (when, after_reboot, reboot_timeout, delay,
#     barrier, require, only_succeeded, and delegate), and optionally
#     rerun_of, the ID of the job it reruns.
#
# Returns a list of hash refs, one per link, of values, only the keys in
# @LINK_JOB_FIELDS, plus @BARRIER_JOB_FIELDS for a barrier or
# @DELEGATE_JOB_FIELDS for a delegated link, check, template_signature,
# rerun_of, and link, the cleaned up hash ref of all eight link keys as
# validate_link returns them, as kept in jobs.chain_link.
# Dies listing every problem, each starting with "link N: ".
#
# Example...
#   my @links = $self->_chain_links( [ { values => { job_type => 'reboot' }, when => 'succeeded' } ] );
#   # ( { values => { job_type => 'reboot' }, check => undef, template_signature => undef, rerun_of => undef,
#   #     link => { when => 'succeeded', after_reboot => JSON::false, reboot_timeout => undef, delay => 0,
#   #               barrier => JSON::false, require => undef, only_succeeded => JSON::false, delegate => JSON::false } } )
sub _chain_links {
	my ( $self, $given_links ) = @_;

	if ( scalar( @{$given_links} ) > $MAX_CHAIN_LINKS ) {
		die( 'a chain may have at most ' . $MAX_CHAIN_LINKS . ' links after its first job' );
	}
	my @links;
	my @errors;
	foreach my $index ( 0 .. $#{$given_links} ) {
		my $given  = $given_links->[$index];
		my $prefix = 'link ' . ( $index + 1 ) . ': ';
		if ( ref($given) ne 'HASH' ) {
			push( @errors, $prefix . 'must be a hash' );
			next;
		}
		if ( ref( $given->{values} ) ne 'HASH' || !defined( $given->{values}{job_type} ) ) {
			push( @errors, $prefix . '"values" must be a hash with a job_type' );
			next;
		}
		foreach my $code_key (qw(check template_signature)) {
			if ( defined( $given->{$code_key} ) && ref( $given->{$code_key} ) ne 'CODE' ) {
				push( @errors, $prefix . '"' . $code_key . '" must be a code ref' );
			}
		}
		my ( $link, @link_errors ) = validate_link($given);
		push( @errors, map { $prefix . $_ } @link_errors );
		my %values;
		my @fields = @LINK_JOB_FIELDS;
		push( @fields, @BARRIER_JOB_FIELDS )  if $link->{barrier};
		push( @fields, @DELEGATE_JOB_FIELDS ) if $link->{delegate};
		foreach my $field (@fields) {
			$values{$field} = $given->{values}{$field} if defined( $given->{values}{$field} );
		}
		push(
			@links,
			{
				values             => \%values,
				check              => $given->{check},
				template_signature => $given->{template_signature},
				link               => $link,
				rerun_of           => $given->{rerun_of},
			}
		);
	} ## end foreach my $index ( 0 .. $#{$given_links} )
	if ( defined( $errors[0] ) ) {
		die( join( "\n", @errors ) );
	}

	return @links;
} ## end sub _chain_links

# _create_job
#
# Creates one job and its tasks in one transaction, as create describes,
# without chain links.
#
# Args...
#   - opts :: The same as create, but links, plus chain for a chain link,
#     a hash ref of head_id, the first job's ID, position, its place,
#     link, the cleaned up hash ref for jobs.chain_link, and parents, a
#     hash ref of instance IDs to the ID of the task before on each., and
#     barrier, true for a barrier link. Its tasks are then all held, to be
#     released by advance_chains, each getting parent_task_id, or for a
#     barrier, the job chain_held. With delegate true, for a delegated link,
#     its one instance gets a task per instance in parents, each with
#     for_instance_id. Or without chain, delegate_for, a array ref of
#     instance IDs, does the same, its tasks released as for any job.
#
# Returns the job row. Dies as create does.
#
# Example...
#   my $job = $self->_create_job( job_type => 'shell', job_details => { run => 'uptime' }, group_targets => ['web'] );
sub _create_job {
	my ( $self, %opts ) = @_;

	my $plan = $self->plan(%opts);
	if ( defined( $plan->{refused}[0] ) ) {
		die( 'permission denied for: ' . join( ', ', map { $_->{full_name} } @{ $plan->{refused} } ) );
	}
	if ( ( defined( $opts{chain} ) && $opts{chain}{delegate} ) || defined( $opts{delegate_for} ) ) {
		delegate_check( $plan, $opts{name}, $opts{job_type} );
	}
	my $details = $plan->{details};
	my $matched = $plan->{matched};
	my $stages  = $plan->{stages};
	my %targets;
	foreach my $field (@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS) {
		$targets{$field} = $opts{$field} // [];
	}
	$targets{var_targets}       = $opts{var_targets}       // {};
	$targets{inventory_targets} = $opts{inventory_targets} // [];

	my $schema   = $self->{schema};
	my $required = 0;
	if ( defined( $matched->[0] ) ) {
		$required = $self->signatures_required( $opts{job_type}, $details );
	}
	# A job from a signed cron or template is signed by it, so is not held.
	my $held = 0;
	if ( $required && !defined( $opts{cron_signed} ) && !defined( $opts{template_signed} ) ) {
		$held = 1;
	}
	my @signing_window = $self->_signing_window( $opts{start}, $opts{expire} );
	my $not_before     = $signing_window[0];
	my $not_after      = $signing_window[1];
	my $secrets        = Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $schema, config => $self->{config} );
	my $salt           = Monitoring::Sneck::DangerNoodle::Signing::new_salt();
	my $server_data    = $self->_server_data( $salt, $details, \%opts, $matched, $secrets );
	my $job;
	$schema->txn_by(
		$opts{created_by},
		sub {

			# The payload needs the ID, so it is taken before the insert.
			my $job_id = $schema->storage->dbh_do(
				sub {
					my ( $storage, $dbh ) = @_;
					return $dbh->selectrow_array(q{SELECT nextval( pg_get_serial_sequence( 'jobs', 'id' ) )});
				}
			);
			my $payload = Monitoring::Sneck::DangerNoodle::Signing::payload(
				job_id      => $job_id,
				job_type    => $opts{job_type},
				job_details => $details,
				targets     => [ map { $_->{full_name} } @{$matched} ],
				not_before  => $not_before,
				not_after   => $not_after,
				salt        => $salt,
				server_data => $server_data,
			);

			my $cron_signed  = $opts{cron_signed};
			my $cron_payload = undef;
			if ( defined($cron_signed) ) {
				$cron_payload = $secrets->seal( 'cron payload ' . $job_id, $cron_signed->{payload} );
			}
			my $template_signed  = $opts{template_signed};
			my $template_payload = undef;
			if ( defined($template_signed) ) {
				$template_payload = $secrets->seal( 'template payload ' . $job_id, $template_signed->{payload} );
			}
			# A job without stages still has the one.
			my $stage_count = scalar( @{$stages} );
			if ( $stage_count < 1 ) {
				$stage_count = 1;
			}

			my %job_values = (
				id                         => $job_id,
				signed_payload             => $secrets->seal( 'payload ' . $job_id, $payload ),
				signed_until               => \[ 'to_timestamp(?)', $not_after ],
				signatures_required        => $required,
				awaiting_signatures        => $held,
				cron_payload               => $cron_payload,
				cron_signing               => $cron_signed->{signing} // [],
				template_payload           => $template_payload,
				template_signing           => $template_signed->{signing} // [],
				name                       => $opts{name},
				description                => $opts{description},
				note                       => $opts{note},
				ticket_id                  => $opts{ticket_id},
				job_type                   => $opts{job_type},
				job_details                => $details,
				start                      => $opts{start},
				expire                     => $opts{expire},
				group_targets_primary_only => 0,
				needs_reboot               => 0,
				pickup_timeout             => $opts{pickup_timeout},
				run_timeout                => $opts{run_timeout},
				created_by                 => $opts{created_by},
				cron_id                    => $opts{cron_id},
				template_id                => $opts{template_id},
				stream                     => 0,
				skip_offline               => 0,
				rerun_of                   => $opts{rerun_of},
				canary                     => $opts{canary} // [],
				canary_count               => $opts{canary_count},
				batch                      => $opts{batch},
				spread_by                  => $opts{spread_by},
				max_failures               => $opts{max_failures},
				sneckary                   => $opts{sneckary} // [],
				sneckary_timeout           => $opts{sneckary_timeout},
				soak                       => $opts{soak},
				soak_fail                  => $opts{soak_fail},
				include_paused             => 0,
				var_targets                => $opts{var_targets}       // {},
				inventory_targets          => $opts{inventory_targets} // [],
				cmdb_files                 => $opts{cmdb_files}        // {},
				cmdb_env                   => 0,
				cmdb_env_prefix            => $opts{cmdb_env_prefix},
				allow_missing_cmdb         => 0,
				default_cmdb               => $opts{default_cmdb},
				stage                      => 0,
				stages                     => $stage_count,
				state                      => 'no_targets',
			);

			foreach my $flag (
				qw(group_targets_primary_only needs_reboot stream skip_offline include_paused cmdb_env allow_missing_cmdb
				verify_gate drifted)
				)
			{
				if ( $opts{$flag} ) {
					$job_values{$flag} = 1;
				}
			}
			my $chain = $opts{chain};
			if ( defined( $matched->[0] ) ) {
				$job_values{state} = 'pending';
			}
			# A delegated job's one instance gets a task per instance it runs
			# for, those coming through for a link, each following the task
			# before on that instance, so with none it has nothing to do.
			my $delegate_parents;
			if ( defined($chain) && $chain->{delegate} ) {
				$delegate_parents = $chain->{parents};
			} elsif ( defined( $opts{delegate_for} ) ) {
				$delegate_parents = { map { $_ => undef } @{ $opts{delegate_for} } };
			}
			if ( defined($delegate_parents) && !%{$delegate_parents} ) {
				$job_values{state} = 'no_targets';
			}
			foreach my $target_field ( keys(%targets) ) {
				$job_values{$target_field} = $targets{$target_field};
			}
			if ( defined($chain) ) {
				$job_values{chain_head_id}  = $chain->{head_id};
				$job_values{chain_position} = $chain->{position};
				$job_values{chain_link}     = $chain->{link};
				$job_values{chain_held}     = $chain->{barrier} ? 1 : 0;
			}
			$job = $schema->resultset('Job')->create( \%job_values );

			if ( defined($delegate_parents) ) {
				foreach my $for_instance_id ( sort { $a <=> $b } keys( %{$delegate_parents} ) ) {
					my $released_at;
					if ( !$held && !defined($chain) ) {
						$released_at = \'now()';
					}
					$schema->resultset('Task')->create(
						{
							job_id          => $job->id,
							instance_id     => $matched->[0]{id},
							for_instance_id => $for_instance_id,
							stage           => 0,
							released_at     => $released_at,
							parent_task_id  => $delegate_parents->{$for_instance_id},
						}
					);
				} ## end foreach my $for_instance_id ( sort { $a <=> $b ...})
				$stages = [];
			} ## end if ( defined($delegate_parents) )
			foreach my $stage ( 0 .. $#{$stages} ) {
				foreach my $instance ( @{ $stages->[$stage] } ) {
					# A chain link's tasks wait for the task before them, see
					# advance_chains.
					my $released_at;
					if ( $stage == 0 && !$held && !defined($chain) ) {
						$released_at = \'now()';
					}
					my $parent_task_id;
					if ( defined($chain) ) {
						$parent_task_id = $chain->{parents}{ $instance->{id} };
					}
					$schema->resultset('Task')->create(
						{
							job_id         => $job->id,
							instance_id    => $instance->{id},
							stage          => $stage,
							released_at    => $released_at,
							parent_task_id => $parent_task_id,
						}
					);
				} ## end foreach my $instance ( @{ $stages->[$stage] } )
			} ## end foreach my $stage ( 0 .. $#{$stages} )
		}
	);

	$job->discard_changes;

	return $job;
} ## end sub _create_job

# _keyring_details
#
# Fills in the keys and expiry of a keyring_update job from the key
# table. See KEYRINGS.
#
# Args...
#   - details :: The cleaned up job details, with optional users.
#
# Returns a new hash ref of the details with keys and not_after added.
# Dies if there are no keys to hand out.
#
# Example...
#   my $details = $self->_keyring_details( { users => ['jdoe'] } );
#   # { users => ['jdoe'], keys => [ { user => 'jdoe', public_key => 'ssh-ed25519 AAAA...', valid_before => undef } ], not_after => undef }
sub _keyring_details {
	my ( $self, $details ) = @_;

	my $key_store = Monitoring::Sneck::DangerNoodle::Keys->new( schema => $self->{schema}, config => $self->{config} );
	my $keys      = $key_store->current( users => $details->{users} );
	if ( !defined( $keys->[0] ) ) {
		die('there are no keys in the key table to hand out, see dangernoodle key add');
	}
	my $lifetime = $self->{config}{keyring_lifetime} // 0;

	my $not_after;
	if ($lifetime) {
		$not_after = time + $lifetime;
	}

	return { %{$details}, keys => $keys, not_after => $not_after };
} ## end sub _keyring_details

# _server_data
#
# Hashes what the endpoint will fill in for each instance a new job runs
# on, its secret values and CMDB configs, for the signing payload. This
# fills them in the same way pickup does.
#
# Args...
#   - salt :: The payload's salt.
#   - details :: The cleaned up job details.
#   - opts :: Hash ref of the job values, for the CMDB ones.
#   - matched :: Array ref of the instances, as from instances.
#   - secrets :: A Monitoring::Sneck::DangerNoodle::Secrets.
#
# Returns a hash ref of full names to the hashes from
# Monitoring::Sneck::DangerNoodle::Signing::server_data_hashes. Dies if a
# secret or CMDB config can not be had.
#
# Example...
#   my $server_data = $self->_server_data( $salt, $details, \%opts, $matched, $secrets );
#   # { 'www:db:db-01' => { env => { DB_PASS => '9f86d0...' }, files => {} } }
sub _server_data {
	my ( $self, $salt, $details, $opts, $matched, $secrets ) = @_;

	my $cmdb = Monitoring::Sneck::DangerNoodle::CMDB->new(
		schema => $self->{schema},
		config => $self->{config},
		jobs   => $self
	);
	my %values;
	foreach my $key (qw(job_type cmdb_files cmdb_env cmdb_env_prefix allow_missing_cmdb default_cmdb)) {
		$values{$key} = $opts->{$key};
	}

	my %server_data;
	foreach my $instance ( @{$matched} ) {
		my $delivered = $cmdb->deliver( \%values, $secrets->resolve( $details, $instance ), $instance->{id} );
		$server_data{ $instance->{full_name} }
			= Monitoring::Sneck::DangerNoodle::Signing::server_data_hashes( $salt, $details, $delivered );
	}

	return \%server_data;
} ## end sub _server_data

=head2 payload

Returns the signing payload of a Job row, decrypted, or undef for jobs
from before signing. Dies if it cannot be decrypted.

    my $payload = $jobs->payload($job);

=cut

sub payload {
	my ( $self, $job ) = @_;

	return undef if !defined( $job->signed_payload );

	my $secrets = Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $self->{schema}, config => $self->{config} );

	return $secrets->unseal( 'payload ' . $job->id, $job->signed_payload );
}

=head2 cron_payload

Returns the payload of the signed cron a Job row was made under,
decrypted, or undef if it was not. See
L<Monitoring::Sneck::DangerNoodle::Cron/SIGNING>.

    my $payload = $jobs->cron_payload($job);

=cut

sub cron_payload {
	my ( $self, $job ) = @_;

	return undef if !defined( $job->cron_payload );

	my $secrets = Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $self->{schema}, config => $self->{config} );

	return $secrets->unseal( 'cron payload ' . $job->id, $job->cron_payload );
}

=head2 template_payload

Returns the payload of the signed template a Job row was made from and
is covered by, decrypted, or undef if it was not. See
L<Monitoring::Sneck::DangerNoodle::Templates/SIGNING>.

    my $payload = $jobs->template_payload($job);

=cut

sub template_payload {
	my ( $self, $job ) = @_;

	return undef if !defined( $job->template_payload );

	my $secrets = Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $self->{schema}, config => $self->{config} );

	return $secrets->unseal( 'template payload ' . $job->id, $job->template_payload );
}

=head2 server_data_changes

Checks what is being filled in for an instance of a job, its secret
values and CMDB configs, against what was pinned in the signing payload
when the job was created. Returns a list of what differs, empty if
nothing does or the job is from before signing.

- job :: The Job row.

- full_name :: The instance's full name.

- delivered :: The job details being handed out.

    my @changed = $jobs->server_data_changes( $job, 'www:db:db-01', $delivered );
    # ( 'env DB_PASS changed' )

=cut

sub server_data_changes {
	my ( $self, $job, $full_name, $delivered ) = @_;

	my $payload = $self->payload($job);
	return () if !defined($payload);
	my $decoded = JSON->new->decode($payload);

	my $hashes = Monitoring::Sneck::DangerNoodle::Signing::server_data_hashes( $decoded->{salt}, $job->job_details,
		$delivered );

	return Monitoring::Sneck::DangerNoodle::Signing::server_data_changes( $decoded->{server_data}{$full_name} // {},
		$hashes );
} ## end sub server_data_changes

=head2 signatures_required

Returns how many signers a new job of a job type needs before its tasks
are handed out, from C<required_signatures>, or 0 if the type is in
C<unsigned_job_types> or is cmdb_push, which changes nothing. A multi job, given its details, needs them if it
or any of its steps' types do. See L</SIGNING>.

    my $required = $jobs->signatures_required('shell');
    my $required = $jobs->signatures_required( 'multi', $details );

=cut

sub signatures_required {
	my ( $self, $job_type, $details ) = @_;

	# cmdb_push only hands out the CMDB config to be read, see
	# Monitoring::Sneck::DangerNoodle::CMDB/CMDB PUSH.
	return 0 if ( $job_type // '' ) eq 'cmdb_push';

	my %unsigned;
	foreach my $unsigned_type ( @{ $self->{config}{unsigned_job_types} // [] } ) {
		$unsigned{$unsigned_type} = 1;
	}
	my $needs_signing = 0;
	foreach my $type ( step_types( $job_type, $details ) ) {
		if ( !$unsigned{$type} ) {
			$needs_signing = 1;
		}
	}
	return 0 if !$needs_signing;

	return ( $self->{config}{required_signatures} // 0 ) + 0;
} ## end sub signatures_required

# _signing_window
#
# Works out when the signing payload of a new job may run from and until.
#
# Args...
#   - start :: Optional start time, anything PostgreSQL takes.
#   - expire :: Optional expire time, anything PostgreSQL takes.
#
# Returns a list of not before and not after, in seconds since the epoch.
# Not before is the start, or now. Not after is the expire time, or
# signed_job_window seconds after not before.
#
# Example...
#   my ( $not_before, $not_after ) = $self->_signing_window( undef, '2026-10-25 12:00' );
#   # ( 1792900000, 1792929600 )
sub _signing_window {
	my ( $self, $start, $expire ) = @_;

	my $not_before = time;
	if ( defined($start) ) {
		$not_before = $self->{schema}->epoch_of($start);
	}
	my $not_after;
	if ( defined($expire) ) {
		$not_after = $self->{schema}->epoch_of($expire);
	} else {
		$not_after = $not_before + $self->{config}{signed_job_window};
	}

	return ( $not_before + 0, $not_after + 0 );
} ## end sub _signing_window

=head2 sign

Adds a signature to a job. Once it has as many signers as it needs, its
first stage is released. Dies if the signature is bad, the job was
canceled, its window has ended, or the same user or key already signed
it.

The signature is checked against the payload, and against the
C<allowed_signers> config setting if set. Each signature is stored with
C<signature>, C<signed_by>, C<fingerprint>, C<principals>, the
principals it was verified as or undef without C<allowed_signers>, and
C<time>.

With the C<signing_keys> config setting at C<table>, the key that made
the signature must be in the key table under C<user>, and not past its
C<valid_before>. Without C<allowed_signers>, the user name is then its
principal, so signers are counted by user. See
L<Monitoring::Sneck::DangerNoodle::Keys>.

Returns a hash ref with C<signers>, how many it counts as, see
L<Monitoring::Sneck::DangerNoodle::Signing/count>, C<required>, and
C<released>, 1 if this released it.

- job_id :: The job ID.

- signature :: The signature from C<ssh-keygen -Y sign>.

- who :: Who is signing.

- user :: The user name of who is signing, for C<signing_keys>.

    my $signed = $jobs->sign( 42, $signature, 'nss:jdoe', 'jdoe' );

=cut

sub sign {
	my ( $self, $job_id, $signature, $who, $user ) = @_;

	my $schema = $self->{schema};
	my %signed;
	$schema->txn_by(
		$who,
		sub {
			my $job = $schema->resultset('Job')->find(
				$job_id,
				{
					for       => 'update',
					'+select' => [ \'coalesce( me.signed_until < now(), false )' ],
					'+as'     => ['window_ended'],
				}
			);
			if ( !defined($job) ) {
				die( 'no job with the ID ' . $job_id . "\n" );
			}
			if ( !defined( $job->signed_payload ) ) {
				die( 'job ' . $job_id . " is from before signing, so can not be signed\n" );
			}
			if ( $job->cancel ) {
				die( 'job ' . $job_id . " was canceled\n" );
			}
			if ( $job->get_column('window_ended') ) {
				die( 'the window to sign and run job ' . $job_id . " has ended\n" );
			}

			my @signing = @{ $job->signing };
			my $entry
				= $self->signature_entry( $self->payload($job), $signature, $who, $user, \@signing, 'job ' . $job_id );
			push( @signing, $entry );

			my $signers = Monitoring::Sneck::DangerNoodle::Signing::count( \@signing );
			my $release = 0;
			if ( $job->awaiting_signatures && $signers >= $job->signatures_required ) {
				$release = 1;
			}
			my %job_update = ( signing => \@signing );
			if ($release) {
				$job_update{awaiting_signatures} = 0;
			}
			$job->update( \%job_update );
			# A barrier still waiting on its chain is released by advance_chains.
			if ( $release && $job->chain_held ) {
				$release = 0;
			}
			$self->_release_stage( $job, 0 ) if $release;

			%signed = ( signers => $signers, required => $job->signatures_required + 0, released => $release );
		}
	);

	return \%signed;
} ## end sub sign

=head2 signature_entry

Checks a signature over a payload for adding to a job or cron, and
returns the entry to store for it, a hash ref of C<signature>,
C<signed_by>, C<fingerprint>, C<principals>, and C<time>. Dies if the
signature is bad, the same user or key already signed, or with
C<signing_keys> at C<table>, the key is not one of the user's. See
L</sign>.

- payload :: The exact payload string.

- signature :: The signature.

- who :: Who is signing, such as C<nss:jdoe>.

- user :: Their user name.

- signing :: Array ref of the entries already there.

- what :: What is being signed, for errors, such as C<job 42>.

    push( @signing, $jobs->signature_entry( $payload, $signature, 'nss:jdoe', 'jdoe', \@signing, 'job 42' ) );

=cut

sub signature_entry {
	my ( $self, $payload, $signature, $who, $user, $signing, $what ) = @_;

	my $signer  = Crypt::JSON::Sign->new( namespace => $Monitoring::Sneck::DangerNoodle::Signing::NAMESPACE );
	my $checked = $signer->check( $payload, $signature, $self->{config}{allowed_signers} );
	if ( ( $self->{config}{signing_keys} // 'any' ) eq 'table' ) {
		my $key_store
			= Monitoring::Sneck::DangerNoodle::Keys->new( schema => $self->{schema}, config => $self->{config} );
		my $key = $key_store->owner( $checked->{fingerprint} );
		if ( !defined($key) || !defined($user) || $key->user_name ne $user ) {
			die(      'the key '
					. ( $checked->{fingerprint} // 'unknown' )
					. ' is not one of your keys in the key table, see dangernoodle key add'
					. "\n" );
		}
		$checked->{principals} //= [$user];
	} ## end if ( ( $self->{config}{signing_keys} // 'any'...))
	foreach my $entry ( @{$signing} ) {
		if ( defined($who) && defined( $entry->{signed_by} ) && $entry->{signed_by} eq $who ) {
			die( $what . ' was already signed by ' . $who . "\n" );
		}
		if (   defined( $checked->{fingerprint} )
			&& defined( $entry->{fingerprint} )
			&& $entry->{fingerprint} eq $checked->{fingerprint} )
		{
			die( $what . ' was already signed with the key ' . $checked->{fingerprint} . "\n" );
		}
	} ## end foreach my $entry ( @{$signing} )

	my $signed_time = $self->{schema}->storage->dbh_do(
		sub {
			my ( $storage, $dbh ) = @_;
			return $dbh->selectrow_array('SELECT now()::text');
		}
	);

	return {
		signature   => $signer->tidy_signature($signature),
		signed_by   => $who,
		fingerprint => $checked->{fingerprint},
		principals  => $checked->{principals},
		time        => $signed_time,
	};
} ## end sub signature_entry

=head2 cancel

Flags a job canceled and cancels its pending tasks and, in a chain, the
links after it, see L</CHAINS>. Picked up tasks are told to stop on the
next poll. Returns the number of pending tasks canceled.

- job_id :: The ID of the job.

- who :: Who canceled it, recorded as who changed it. Optional.

    $jobs->cancel( $job_id, 'jdoe' );

=cut

sub cancel {
	my ( $self, $job_id, $who ) = @_;

	my $schema   = $self->{schema};
	my $canceled = 0;
	$schema->txn_by(
		$who,
		sub {
			my $job = $schema->resultset('Job')->find($job_id);
			if ( !defined($job) ) {
				die( 'no job with the ID ' . $job_id );
			}
			# The links after it in a chain go with it.
			my @job_ids = ($job_id);
			if ( defined( $job->chain_head_id ) ) {
				push(
					@job_ids,
					$schema->resultset('Job')->search(
						{
							chain_head_id  => $job->chain_head_id,
							chain_position => { '>' => $job->chain_position },
						}
					)->get_column('id')->all
				);
			} ## end if ( defined( $job->chain_head_id ) )
			$schema->resultset('Job')->search( { id => { -in => \@job_ids } } )->update( { cancel => 1 } );
			$canceled
				= $schema->resultset('Task')
				->search( { job_id => { -in => \@job_ids }, state => 'pending' } )
				->update( { state  => 'canceled' } );
		}
	);

	return $canceled + 0;
} ## end sub cancel

=head2 sweep

Applies timeouts and cancelations. Returns a hash ref of how many tasks
were changed, with the keys below.

- canceled :: Pending tasks of canceled jobs.

- pickup_timed_out :: Pending tasks past the expire time of the job or
the pickup timeout, counted from when their stage was released.

- unsigned_timed_out :: Pending tasks of jobs still waiting for
signatures whose window ended. See L</SIGNING>.

- lost :: Picked up tasks past the run timeout plus C<lost_grace>, plus
the sneckary timeout for canaries waiting on one.

- unpaused :: Instances whose pause ran out.

- released, halted :: Staged jobs that had their next stage released or
were halted. See L</advance_stages>.

- chain_released, chain_canceled, no_reboot :: Held tasks of chain links
released, canceled, or failed for want of a reboot. See
L</advance_chains>.

- barrier_opened, barrier_canceled :: Barrier links opened or canceled.
See L</BARRIERS>.

    my $swept = $jobs->sweep;

=cut

sub sweep {
	my ($self) = @_;

	my $config = $self->{config};
	my %swept;

	$self->{schema}->txn_by(
		'sweeper',
		sub {
			$self->{schema}->storage->dbh_do(
				sub {
					my ( $storage, $dbh ) = @_;

					$swept{canceled} = $dbh->do(
						q{UPDATE tasks t SET state = 'canceled'
						FROM jobs j
						WHERE t.job_id = j.id AND t.state = 'pending' AND j.cancel}
					);

					$swept{pickup_timed_out} = $dbh->do(
						q{UPDATE tasks t SET state = 'pickup_timed_out'
						FROM jobs j
						WHERE t.job_id = j.id AND t.state = 'pending' AND (
							( j.expire IS NOT NULL AND j.expire < now() )
							OR ( t.released_at IS NOT NULL AND greatest( t.released_at, coalesce( j.start, t.released_at ) )
								+ make_interval( secs => coalesce( j.pickup_timeout, ? ) ) < now() )
						)},
						undef, $config->{pickup_timeout}
					);

					$swept{unsigned_timed_out} = $dbh->do(
						q{UPDATE tasks t SET state = 'pickup_timed_out'
						FROM jobs j
						WHERE t.job_id = j.id AND t.state = 'pending' AND j.awaiting_signatures
							AND j.signed_until < now()}
					);

					$swept{unpaused} = $dbh->do(
						q{UPDATE instances SET paused = false, pause_reason = NULL, paused_until = NULL
						WHERE paused AND paused_until IS NOT NULL AND paused_until < now()}
					);

					$swept{lost} = $dbh->do(
						q{UPDATE tasks t SET state = 'lost'
						FROM jobs j
						WHERE t.job_id = j.id AND t.state = 'picked_up'
							AND t.pickup_time + make_interval( secs => coalesce( j.run_timeout, ? ) + ?
							+ CASE WHEN t.stage = 0 AND cardinality(j.sneckary) > 0 THEN coalesce( j.sneckary_timeout, ? ) ELSE 0 END ) < now()},
						undef, $config->{run_timeout}, $config->{lost_grace}, $SNECKARY_TIMEOUT
					);
				}
			);
		}
	);

	my $advanced = $self->advance_stages;
	foreach my $key ( keys( %{$advanced} ) ) {
		$swept{$key} = $advanced->{$key};
	}
	my $chained = $self->advance_chains;
	foreach my $key ( keys( %{$chained} ) ) {
		$swept{$key} = $chained->{$key};
	}

	foreach my $key ( keys(%swept) ) {
		$swept{$key} += 0;
	}

	return \%swept;
} ## end sub sweep

=head2 advance_stages

Releases the next stage of each staged job whose current stage is
finished, or halts it if that stage had too many failures, canceling
the held tasks. Called by L</sweep>. Returns a hash ref with
C<released> and C<halted>, how many jobs each happened to.

    my $advanced = $jobs->advance_stages;

=cut

sub advance_stages {
	my ($self) = @_;

	my $schema   = $self->{schema};
	my %advanced = ( released => 0, halted => 0 );

	my @jobs = $schema->resultset('Job')->search(
		{
			cancel => 0,
			halted => 0,
			state  => { -in => [ 'pending', 'in_progress' ] },
			stage  => { '<' => \'stages - 1' },
		}
	)->all;
	foreach my $job (@jobs) {
		$schema->txn_by(
			'sweeper',
			sub {
				my %states;
				my $state_counts = $schema->resultset('Task')->search(
					{ job_id => $job->id, stage => $job->stage },
					{
						select   => [ 'state', { count => 'id' } ],
						as       => [ 'state', 'count' ],
						group_by => ['state'],
					}
				);
				foreach my $row ( $state_counts->all ) {
					$states{ $row->get_column('state') } = $row->get_column('count');
				}
				# The stage is not finished while any of it is waiting or running.
				return if $states{pending};
				return if $states{picked_up};

				my $total    = 0;
				my $failures = 0;
				foreach my $state ( keys(%states) ) {
					$total    += $states{$state};
					$failures += $states{$state} if $FAILED_STATES{$state};
				}
				# Tasks that ended ok but fail a gate, counted once.
				my @gate_failures;
				if ( $self->expects_sneckary( $job, $job->stage ) ) {
					push( @gate_failures,
						{ -or => [ { sneckary => undef }, { sneckary => { '!=' => 'passed' } } ] } );
				}
				if ( $job->verify_gate ) {
					# Not over while any wait to be verified.
					return
						if $schema->resultset('Task')
						->search( { job_id => $job->id, stage => $job->stage, verify => 'pending' } )
						->count;
					push( @gate_failures, { verify => 'drifted' } );
				}
				if (@gate_failures) {
					$failures += $schema->resultset('Task')->search(
						{
							job_id => $job->id,
							stage  => $job->stage,
							state  => { -not_in => [ keys(%FAILED_STATES) ] },
							-or    => \@gate_failures,
						}
					)->count;
				} ## end if (@gate_failures)
				# Canaries may never fail, so max_failures is not for them.
				my $is_canary_stage = 0;
				if ( $job->stage == 0 && $self->has_canary($job) ) {
					$is_canary_stage = 1;
				}
				my $allowed = 0;
				if ( !$is_canary_stage && defined( $job->max_failures ) ) {
					$allowed = _resolve_count( $job->max_failures, $total, 0 );
				}

				if ( $failures > $allowed ) {
					$self->_halt($job);
					$advanced{halted}++;
				} elsif ( $is_canary_stage && defined( $job->soak ) ) {
					my $soak = $self->soak_canaries($job);
					if ( $soak eq 'failed' ) {
						$self->_halt($job);
						$advanced{halted}++;
					} elsif ( $soak eq 'passed' ) {
						$self->_release_stage( $job, $job->stage + 1 );
						$advanced{released}++;
					}
				} else {
					$self->_release_stage( $job, $job->stage + 1 );
					$advanced{released}++;
				}
			}
		);
	} ## end foreach my $job (@jobs)

	return \%advanced;
} ## end sub advance_stages

=head2 soak_canaries

Moves on the soak of each canary of a Job row with a C<soak>, see
L</SOAK>, saving each task's C<soak>, C<soak_started>, C<soak_since>,
C<soak_detail>, and C<soak_rows>. Called by L</advance_stages> once the
canaries have ended and passed their gates, so in its transaction.

Returns C<passed> once every canary has, C<failed> if one failed and
C<soak_fail> is C<halt>, or else C<soaking>.

    my $soak = $jobs->soak_canaries($job);    # 'soaking'

=cut

sub soak_canaries {
	my ( $self, $job ) = @_;

	my $schema   = $self->{schema};
	my $hold     = ( $job->soak_fail // 'halt' ) eq 'hold';
	my $patterns = [];
	foreach my $pattern ( grep { !/\Acompliance:/ } @{ $job->sneckary // [] } ) {
		( my $bare = $pattern ) =~ s/\Acheck://;
		push( @{$patterns}, $bare );
	}
	my %states;
	my $canaries = $schema->resultset('Task')
		->search( { job_id => $job->id, stage => 0, state => 'ok', instance_id => { '!=' => undef } } );
	while ( my $task = $canaries->next ) {
		my $soak = $task->soak // '';
		if ( $soak eq '' ) {
			# The clock starts with the first inventory from its instance
			# collected after the task was picked up, as for VERIFYING. The
			# server time it was seen, or undef if none has come yet.
			my $started = $schema->storage->dbh_do(
				sub {
					my ( $storage, $dbh ) = @_;
					return $dbh->selectrow_array(
						q{SELECT now() FROM invarea_system s, tasks t
						WHERE t.id = ? AND s.instance_id = t.instance_id
							AND s.collected_at >= coalesce( t.pickup_time, t.released_at, t.ctime )},
						undef, $task->id
					);
				}
			);
			if ( !defined($started) ) {
				$states{soaking}++;
				next;
			}
			$task->update(
				{
					soak         => 'soaking',
					soak_started => $started,
					soak_since   => $started,
					soak_rows    => $self->_soak_rows( $task, $started ),
					soak_detail  => undef,
				}
			);
			$task->discard_changes;
			$soak = 'soaking';
		} ## end if ( $soak eq '' )
		if ( $soak ne 'soaking' ) {
			$states{$soak}++;
			next;
		}

		my $problem = $self->_soak_problem( $task, $patterns );
		if ( defined($problem) ) {
			if ($hold) {
				# Held, the clock starting again once it is fixed.
				$task->update( { soak_since => \'now()', soak_detail => $problem } );
				$states{soaking}++;
			} else {
				$task->update( { soak => 'failed', soak_detail => $problem } );
				$states{failed}++;
			}
			next;
		} ## end if ( defined($problem) )

		my $done = $schema->storage->dbh_do(
			sub {
				my ( $storage, $dbh ) = @_;
				return $dbh->selectrow_array(
					q{SELECT t.soak_since + make_interval( secs => ? ) <= now()
						AND coalesce( s.collected_at >= t.soak_since + make_interval( secs => ? ), false )
					FROM tasks t LEFT JOIN invarea_system s ON s.instance_id = t.instance_id
					WHERE t.id = ?},
					undef, $job->soak, $job->soak, $task->id
				);
			}
		);
		if ($done) {
			$task->update( { soak => 'passed', soak_detail => undef } );
			$states{passed}++;
		} else {
			$task->update( { soak_detail => undef } ) if defined( $task->soak_detail );
			$states{soaking}++;
		}
	} ## end while ( my $task = $canaries->next )

	return 'failed'  if $states{failed} && !$hold;
	return 'soaking' if $states{soaking} || $states{failed};
	return 'passed';
} ## end sub soak_canaries

# _soak_rows
#
# Works out what a canary's task changed that must hold through its soak,
# from the inventory history between its pickup and the soak starting.
# For each row changed, the fields whose value at the end differs from
# that at the start, less those in %SOAK_SKIP_FIELDS and the type's volatile
# ones, and the types with soak_skip in %TYPES, as they change on their own.
# Types with no history are left out, and with track or presence, the
# fields whose changes are not logged.
#
# Args...
#   - task :: The Task row.
#   - started :: When the soak started, as found in soak_canaries.
#
# Returns a hash ref of inventory types to hash refs of row IDs to hash
# refs of fields to the values they must keep, empty if nothing changed.
#
# Example...
#   my $rows = $self->_soak_rows( $task, $started );
#   # { packages => { 812 => { version => '3.0.13' } } }
sub _soak_rows {
	my ( $self, $task, $started ) = @_;

	my $schema = $self->{schema};
	# so area sections with a table of their own are held too
	require Monitoring::Sneck::DangerNoodle::Sections;
	Monitoring::Sneck::DangerNoodle::Sections::refresh($schema);
	my %rows;
	foreach my $type ( sort( keys(%Monitoring::Sneck::DangerNoodle::Inventory::TYPES) ) ) {
		my $definition = $Monitoring::Sneck::DangerNoodle::Inventory::TYPES{$type};
		next if $definition->{soak_skip};
		my $settings = Monitoring::Sneck::DangerNoodle::Inventory::history_settings( $type, $self->{config}{inventory_history} );
		my $mode = $settings->{mode} // 'full';
		next if $mode eq 'none';
		# Fields that change on their own, and with track or presence those
		# whose changes are not logged, are not held either.
		my %skip_fields = ( %SOAK_SKIP_FIELDS, map { $_ => 1 } @{ $definition->{volatile} // [] } );
		if ( $mode eq 'presence' || $settings->{track} ) {
			my %logged = map { $_ => 1 } @{ $mode eq 'presence' ? [] : $settings->{track} };
			$skip_fields{$_} = 1 foreach grep { !$logged{$_} } keys( %{ $definition->{fields} } );
		}
		my $source        = Monitoring::Sneck::DangerNoodle::Inventory::source_of($type);
		my $history       = $schema->source( $source . 'History' );
		my ($row_id)      = grep { /_id\z/ } $history->columns;
		my $table         = $schema->source($source)->name;
		my $history_table = $history->name;
		my $changes       = $schema->storage->dbh_do(
			sub {
				my ( $storage, $dbh ) = @_;
				return $dbh->selectall_arrayref(
					qq{SELECT h.$row_id, h."old", h."new" FROM $history_table h JOIN $table t ON t.id = h.$row_id
					WHERE t.instance_id = ? AND h."time" > ?::timestamptz AND h."time" <= ?::timestamptz
					ORDER BY h.$row_id, h."time", h.id},
					undef, $task->instance_id, $task->get_column('pickup_time') // $task->get_column('ctime'),
					$started
				);
			}
		);
		my ( %first, %last );
		foreach my $change ( @{$changes} ) {
			my ( $id, $old, $new ) = @{$change};
			$first{$id} //= defined($old) ? decode_json($old) : {};
			$last{$id} = defined($new) ? decode_json($new) : undef;
		}
		foreach my $id ( keys(%last) ) {
			next if !defined( $last{$id} );
			my %keep;
			foreach my $field ( keys( %{ $last{$id} } ) ) {
				next if $skip_fields{$field};
				my $before = _soak_value( $first{$id}{$field} );
				my $after  = _soak_value( $last{$id}{$field} );
				next if ( $before // "\0" ) eq ( $after // "\0" );
				$keep{$field} = $last{$id}{$field};
			}
			$rows{$type}{$id} = \%keep if %keep;
		} ## end foreach my $id ( keys(%last) )
	} ## end foreach my $type ( 'system', sort( keys(%Monitoring::Sneck::DangerNoodle::Inventory::TYPES...)))

	return \%rows;
} ## end sub _soak_rows

# _soak_value
#
# Turns a value from a history row into a string for comparing, JSON for
# nested ones.
#
# Args...
#   - value :: Any value from a decoded row.
#
# Returns a string, or undef for undef.
#
# Example...
#   _soak_value( JSON::true() );    # '1'
sub _soak_value {
	my ($value) = @_;

	return undef                                   if !defined($value);
	return JSON->new->canonical(1)->encode($value) if ref($value) && !JSON::is_bool($value);
	return $value ? '1' : '0'                      if JSON::is_bool($value);

	return "$value";
}

# _soak_problem
#
# Checks a soaking canary, see SOAK.
#
# Args...
#   - task :: The Task row, soaking.
#   - patterns :: Array ref of sneck check patterns, from the job's
#     sneckary, empty for every check.
#
# Returns why it fails, such as 'sneck check http went critical' or
# 'packages openssl version is no longer 3.0.13', or undef if nothing is
# wrong.
#
# Example...
#   my $problem = $self->_soak_problem( $task, ['http'] );
sub _soak_problem {
	my ( $self, $task, $patterns ) = @_;

	my $schema = $self->{schema};
	my $rows   = $task->soak_rows // {};
	foreach my $type ( sort( keys( %{$rows} ) ) ) {
		my $source = Monitoring::Sneck::DangerNoodle::Inventory::source_of($type);
		next if !defined($source);
		my @ids   = sort { $a <=> $b } keys( %{ $rows->{$type} } );
		my $table = $schema->source($source)->name;
		# As JSON, the same as the history, so values compare alike.
		my $current = $schema->storage->dbh_do(
			sub {
				my ( $storage, $dbh ) = @_;
				return $dbh->selectall_arrayref( qq{SELECT t.id, to_jsonb(t) FROM $table t WHERE t.id = ANY ( ? )},
					undef, \@ids );
			}
		);
		my %now = map { $_->[0] => decode_json( $_->[1] ) } @{$current};
		foreach my $id (@ids) {
			# Pruned, which only happens long after.
			next if !defined( $now{$id} );
			foreach my $field ( sort( keys( %{ $rows->{$type}{$id} } ) ) ) {
				my $wanted = _soak_value( $rows->{$type}{$id}{$field} );
				my $have   = _soak_value( $now{$id}{$field} );
				next if ( $wanted // "\0" ) eq ( $have // "\0" );
				my $name = $now{$id}{key} // $now{$id}{name} // $type;
				return
					  $type . ' '
					. $name . ' '
					. $field
					. ' is no longer '
					. ( $rows->{$type}{$id}{$field} // 'unset' );
			} ## end foreach my $field ( sort( keys( %{ $rows->{$type...}})))
		} ## end foreach my $id (@ids)
	} ## end foreach my $type ( sort( keys( %{$rows} ) ) )

	my $sneck_stale = $self->{config}{sneck_stale} // 90000;
	my $sneck       = $schema->storage->dbh_do(
		sub {
			my ( $storage, $dbh ) = @_;
			return $dbh->selectrow_hashref(
				q{SELECT received_at >= now() - make_interval( secs => ? ) AS fresh FROM sneck_status WHERE instance_id = ?},
				undef, $sneck_stale, $task->instance_id
			);
		}
	);
	return 'no sneck results'        if !defined($sneck);
	return 'sneck results are stale' if !$sneck->{fresh};

	my $matches = sub {
		return 1 if !defined( $patterns->[0] );
		return Monitoring::Sneck::DangerNoodle::Target::patterns_match( $patterns, $_[0], 1 );
	};
	my $checks = $schema->storage->dbh_do(
		sub {
			my ( $storage, $dbh ) = @_;
			return $dbh->selectall_arrayref(
				q{SELECT c.name, c.state::text FROM sneck_checks c WHERE c.instance_id = ? AND c.present AND c.state <> 'ok'
				UNION ALL
				SELECT c.name, h."new"->>'state' FROM sneck_checks_history h JOIN sneck_checks c ON c.id = h.sneck_check_id
				WHERE c.instance_id = ? AND h."time" > ? AND h."new"->>'state' <> 'ok'
				ORDER BY 1},
				undef, $task->instance_id, $task->instance_id, $task->get_column('soak_since')
			);
		}
	);
	foreach my $check ( @{$checks} ) {
		my ( $name, $state ) = @{$check};
		next if !$matches->($name);
		return 'sneck check ' . $name . ' went ' . $state;
	}
	if ( defined( $patterns->[0] ) ) {
		my @names
			= $schema->resultset('SneckCheck')
			->search( { instance_id => $task->instance_id, present => 1 } )
			->get_column('name')
			->all;
		foreach my $pattern ( @{$patterns} ) {
			return 'no sneck check matches ' . $pattern
				if !Monitoring::Sneck::DangerNoodle::Target::patterns_match( [$pattern], \@names, 1 );
		}
	} ## end if ( defined( $patterns->[0] ) )

	return undef;
} ## end sub _soak_problem

=head2 advance_chains

Moves on the held chain tasks whose task before has ended, see
L</CHAINS>. Called by L</sweep>. In order:

1. Those whose instance was deleted, or for a delegated link, whose
instance it runs for was, are canceled, as they could never run, or
would run for nobody. Then those whose task before was canceled, or
ended in a way their link's C<when> does not take, saying why in
C<chain_reason>.

2. Barriers whose chain before them is done are opened or canceled, see
L</BARRIERS>, then step 1 is done again, so what follows a canceled one
goes with it.

3. Those whose link waits for a reboot that has not come within its
C<reboot_timeout> become C<no_reboot>.

4. The rest are released once the link's C<delay> has passed since the
task before ended, and for C<after_reboot>, the instance's C<boot_time>
is after that task was picked up. Not while the link's job is waiting
for signatures.

A task before counts as succeeded if it is C<ok> and passed any
sneckary it had. It counts as ended when the server heard so.

Returns a hash ref of C<chain_canceled>, C<no_reboot>, and
C<chain_released>, how many tasks each happened to, and
C<barrier_opened> and C<barrier_canceled>, how many barriers.

    my $chained = $jobs->advance_chains;

=cut

sub advance_chains {
	my ($self) = @_;

	my %chained = ( chain_canceled => 0 );
	my $schema  = $self->{schema};

	my $succeeded = q{( p.state = 'ok' AND coalesce( p.sneckary, 'passed' ) = 'passed' )};
	my $ended     = q{p.state NOT IN ( 'pending', 'picked_up' )};
	my $held      = q{c.state = 'pending' AND c.released_at IS NULL};
	my $ended_at  = q{coalesce( p.notify_time, p.mtime )};
	my $rebooted  = q{coalesce( i.boot_time > coalesce( p.pickup_time, p.released_at, p.ctime ), false )};
	# Checked again on release, as the first statement can not see tasks
	# it canceled itself.
	my $takes = qq{( p.state <> 'canceled' AND (
		cj.chain_link->>'when' = 'always'
		OR ( cj.chain_link->>'when' = 'succeeded' AND $succeeded )
		OR ( cj.chain_link->>'when' = 'failed' AND NOT $succeeded )
	) )};

	# Once per link at most, so canceling goes down a whole chain at once.
	my $cascade = sub {
		my $total = 0;
		$schema->storage->dbh_do(
			sub {
				my ( $storage, $dbh ) = @_;
				# Held tasks whose instance was deleted could never be released,
				# and a delegated one, held or not, whose instance it runs for was
				# deleted would run for nobody, so they end here, and with them
				# what follows.
				$total += $dbh->do(
					q{UPDATE tasks c SET state = 'canceled', chain_reason = CASE
						WHEN c.instance_id IS NULL THEN 'its instance was deleted'
						ELSE 'the instance it runs for was deleted'
					END
					FROM jobs cj
					WHERE c.job_id = cj.id AND c.state = 'pending'
						AND (
							( c.released_at IS NULL AND c.parent_task_id IS NOT NULL AND c.instance_id IS NULL )
							OR ( coalesce( ( cj.chain_link->>'delegate' )::boolean, false ) AND c.for_instance_id IS NULL )
						)}
				);
				foreach my $pass ( 0 .. $MAX_CHAIN_LINKS ) {
					my $canceled = $dbh->do(
						qq{UPDATE tasks c SET state = 'canceled', chain_reason = CASE
							WHEN p.state = 'ok' AND coalesce( p.sneckary, 'passed' ) <> 'passed'
								THEN 'task ' || p.id || ' sneckary ' || p.sneckary
							ELSE 'task ' || p.id || ' ended ' || p.state
						END
						FROM tasks p, jobs cj
						WHERE c.parent_task_id = p.id AND c.job_id = cj.id AND $held AND $ended
							AND (
								p.state = 'canceled'
								OR ( cj.chain_link->>'when' = 'succeeded' AND NOT $succeeded )
								OR ( cj.chain_link->>'when' = 'failed' AND $succeeded )
							)}
					) + 0;
					last if !$canceled;
					$total += $canceled;
				} ## end foreach my $pass ( 0 .. $MAX_CHAIN_LINKS )
			}
		);
		return $total;
	}; ## end $cascade = sub

	$schema->txn_by(
		'sweeper',
		sub {
			$chained{chain_canceled} += $cascade->();
			my $barriers = $self->_open_barriers;
			$chained{barrier_opened}   = $barriers->{opened};
			$chained{barrier_canceled} = $barriers->{canceled};
			$chained{chain_canceled} += $cascade->();

			$schema->storage->dbh_do(
				sub {
					my ( $storage, $dbh ) = @_;

					$chained{no_reboot} = $dbh->do(
						qq{UPDATE tasks c SET state = 'no_reboot', chain_reason = 'no reboot within '
							|| ( cj.chain_link->>'reboot_timeout' ) || ' seconds of task ' || p.id
						FROM tasks p, jobs cj, instances i
						WHERE c.parent_task_id = p.id AND c.job_id = cj.id AND c.instance_id = i.id AND $held AND $ended
							AND NOT cj.cancel AND $takes
							AND ( cj.chain_link->>'after_reboot' )::boolean
							AND NOT $rebooted
							AND $ended_at + make_interval( secs => ( cj.chain_link->>'reboot_timeout' )::integer ) < now()}
					);

					$chained{chain_released} = $dbh->do(
						qq{UPDATE tasks c SET released_at = now()
						FROM tasks p, jobs cj, instances i
						WHERE c.parent_task_id = p.id AND c.job_id = cj.id AND c.instance_id = i.id AND $held AND $ended
							AND NOT cj.cancel AND NOT cj.awaiting_signatures AND $takes
							AND $ended_at + make_interval( secs => coalesce( ( cj.chain_link->>'delay' )::integer, 0 ) ) <= now()
							AND ( NOT coalesce( ( cj.chain_link->>'after_reboot' )::boolean, false ) OR $rebooted )}
					);
				}
			);
		}
	);
	foreach my $key ( keys(%chained) ) {
		$chained{$key} += 0;
	}

	return \%chained;
} ## end sub advance_chains

# _open_barriers
#
# Opens or cancels each barrier whose chain before it is done, see
# BARRIERS. A barrier waits while any job before it in its chain has
# tasks waiting or running, or is halted and not canceled, and for its
# link's delay after the last of them ended. Then the job just before it
# is looked at as a whole. If the link's when takes how it went, the
# barrier is opened, the instances not ok in that job canceled with
# only_succeeded, and its first stage released, unless it is waiting for
# signatures, which signing then releases. Otherwise its tasks are
# canceled, saying why in chain_reason. Must be called in a transaction.
#
# Returns a hash ref of opened and canceled, how many barriers each
# happened to.
#
# Example...
#   my $barriers = $self->_open_barriers;    # { opened => 1, canceled => 0 }
sub _open_barriers {
	my ($self) = @_;

	my $schema = $self->{schema};
	my %done   = ( opened => 0, canceled => 0 );
	my $tasks  = $schema->resultset('Task');
	my @barriers
		= $schema->resultset('Job')->search( { chain_held => 1, cancel => 0 }, { order_by => 'chain_position' } )->all;
	foreach my $barrier (@barriers) {
		my $before = $schema->resultset('Job')->search(
			{
				chain_head_id  => $barrier->chain_head_id,
				chain_position => { '<' => $barrier->chain_position },
			}
		);
		next if $before->search( { state  => { -in => [ 'pending', 'in_progress' ] } } )->count;
		next if $before->search( { halted => 1, cancel => 0 } )->count;

		my $link         = $barrier->chain_link // {};
		my $delay_passed = $schema->storage->dbh_do(
			sub {
				my ( $storage, $dbh ) = @_;
				return $dbh->selectrow_array(
					q{SELECT coalesce( max( coalesce( t.notify_time, t.mtime ) ) + make_interval( secs => ? ) <= now(), true )
					FROM tasks t JOIN jobs j ON j.id = t.job_id
					WHERE j.chain_head_id = ? AND j.chain_position < ?},
					undef, $link->{delay} // 0, $barrier->chain_head_id, $barrier->chain_position
				);
			}
		);
		next if !$delay_passed;

		my $previous       = $before->search( {}, { order_by => { -desc => 'chain_position' }, rows => 1 } )->single;
		my $previous_tasks = $tasks->search( { job_id => $previous->id } );
		my $total          = $previous_tasks->count;
		# Those of a delegated link count for the instance each ran for.
		my @succeeded_ids = $previous_tasks->search(
			{
				state => 'ok',
				-or   => [ { sneckary => undef }, { sneckary => 'passed' } ],
			},
			{ columns => [ { chain_instance => \'coalesce( for_instance_id, instance_id )' } ] }
		)->get_column('chain_instance')->all;
		my $succeeded = scalar(@succeeded_ids);
		my $require   = $link->{require} // 'all';
		my $needed    = $total;
		# Nothing before is nothing to fail.
		if ( $total == 0 ) {
			$needed = 0;
		} elsif ( $require =~ /%\z/ ) {
			$needed = _resolve_count( $require, $total, 1 );
		} elsif ( $require =~ /\A[0-9]+\z/ ) {
			$needed = $require + 0;
			# A rerun chain may be smaller than the one the count was for.
			$needed = $total if defined( $barrier->rerun_of ) && $needed > $total;
		}
		my $met  = $succeeded >= $needed ? 1 : 0;
		my $when = $link->{when} // 'succeeded';
		my $goes = 1;
		if ( ( $when eq 'succeeded' && !$met ) || ( $when eq 'failed' && $met ) ) {
			$goes = 0;
		}
		my $how = $succeeded . ' of ' . $total . ' ok in job ' . $previous->id . ', ' . $needed . ' needed';

		$barrier->update( { chain_held => 0 } );
		my $held_tasks = $tasks->search( { job_id => $barrier->id, state => 'pending', released_at => undef } );
		if ( !$goes ) {
			$held_tasks->update( { state => 'canceled', chain_reason => $how } );
			$done{canceled}++;
			next;
		}
		if ( $link->{only_succeeded} ) {
			$held_tasks->search( { instance_id => { -not_in => \@succeeded_ids } } )
				->update( { state => 'canceled', chain_reason => 'not ok in job ' . $previous->id } );
		}
		$self->_release_stage( $barrier, 0 ) if !$barrier->awaiting_signatures;
		$done{opened}++;
	} ## end foreach my $barrier (@barriers)

	return \%done;
} ## end sub _open_barriers

=head2 release

Releases the next stage of a job now, even if the current one is not
finished or had too many failures. A halted job is un-halted, with its
held tasks made pending again and the chain tasks that were canceled
with them brought back. Returns the stage released. Dies if the job
does not exist, was canceled, is waiting for signatures, is a barrier
waiting on its chain, see L</CHAINS>, or has nothing held.

    my $stage = $jobs->release( 42, 'nss:jdoe' );

=cut

sub release {
	my ( $self, $job_id, $who ) = @_;

	my $schema = $self->{schema};
	my $released;
	$schema->txn_by(
		$who,
		sub {
			my $job = $schema->resultset('Job')->find( $job_id, { for => 'update' } );
			if ( !defined($job) ) {
				die( 'no job with the ID ' . $job_id );
			}
			if ( $job->cancel ) {
				die( 'job ' . $job_id . ' was canceled' );
			}
			if ( $job->awaiting_signatures ) {
				die( 'job ' . $job_id . ' is waiting for signatures' );
			}
			if ( $job->chain_held ) {
				die( 'job ' . $job_id . ' is a barrier waiting on what is before it in its chain' );
			}
			if ( $job->stage >= $job->stages - 1 ) {
				die( 'job ' . $job_id . ' has no held stages to release' );
			}
			if ( $job->halted ) {
				$job->update( { halted => 0 } );
				my $restore = $schema->resultset('Task')
					->search( { job_id => $job_id, released_at => undef, state => 'canceled' } );
				my @restored = $restore->get_column('id')->all;
				$restore->update( { state => 'pending' } );
				# Chain tasks after them, canceled as they were, wait again.
				while ( defined( $restored[0] ) ) {
					my $children = $schema->resultset('Task')->search(
						{
							'me.parent_task_id' => { -in => \@restored },
							'me.released_at'    => undef,
							'me.state'          => 'canceled',
							'job.cancel'        => 0,
						},
						{ join => 'job' }
					);
					@restored = $children->get_column('me.id')->all;
					$schema->resultset('Task')
						->search( { id    => { -in => \@restored } } )
						->update( { state => 'pending', chain_reason => undef } );
				} ## end while ( defined( $restored[0] ) )
			} ## end if ( $job->halted )
			# Gone on without them, so their soak is over.
			$schema->resultset('Task')
				->search( { job_id => $job_id, soak => 'soaking' } )
				->update( { soak   => 'skipped' } );
			$released = $job->stage + 1;
			$self->_release_stage( $job, $released );
		}
	);

	return $released;
} ## end sub release

# _halt
#
# Halts a staged job, canceling its held tasks. Must be called in a
# transaction.
#
# Args...
#   - job :: The Job row.
#
# Returns nothing.
#
# Example...
#   $self->_halt($job);
sub _halt {
	my ( $self, $job ) = @_;

	$job->update( { halted => 1 } );
	$self->{schema}->resultset('Task')
		->search( { job_id => $job->id, released_at => undef, state => 'pending' } )
		->update( { state  => 'canceled' } );

	return;
} ## end sub _halt

# _release_stage
#
# Releases a stage of a job, so agents are handed its tasks and their
# pickup timeouts start. Must be called in a transaction.
#
# Args...
#   - job :: The Job row.
#   - stage :: The stage number to release.
#
# Returns nothing.
#
# Example...
#   $self->_release_stage( $job, 1 );
sub _release_stage {
	my ( $self, $job, $stage ) = @_;

	$job->update( { stage => $stage } );
	# A chain link's tasks are only released by advance_chains.
	$self->{schema}->resultset('Task')
		->search( { job_id      => $job->id, stage => $stage, released_at => undef, parent_task_id => undef } )
		->update( { released_at => \'now()' } );

	return;
} ## end sub _release_stage

# _stages
#
# Splits the instances a job will run on into stages, canaries first.
#
# Args...
#   - matched :: Array ref of instance hash refs, as from instances.
#   - opts :: Hash ref with canary, canary_count, batch, and spread_by,
#     already checked by validate_stages.
#
# Returns a array ref of stages, each a array ref of instance hash refs,
# empty if nothing matched. Canaries from canary_count are picked at
# random. Dies if a canary pattern matches none of the instances or
# canary_count is not less than how many there are.
#
# Example...
#   $self->_stages( $matched, { canary_count => '1', batch => '50%' } );
#   # [ [ $web03 ], [ $web01, $web02 ], [ $web04 ] ]
sub _stages {
	my ( $self, $matched, $opts ) = @_;

	return [] if !defined( $matched->[0] );

	my @remaining = @{$matched};
	my %canary_ids;
	if ( defined( $opts->{canary} ) && defined( $opts->{canary}[0] ) ) {
		foreach my $pattern ( @{ $opts->{canary} } ) {
			my $compiled = compile_patterns( [$pattern], 1 );
			my @hits     = grep { patterns_match( $compiled, $_->{full_name}, 1 ) } @remaining;
			if ( !defined( $hits[0] ) ) {
				die( 'canary "' . $pattern . '" matches none of the targets' );
			}
			foreach my $hit (@hits) {
				$canary_ids{ $hit->{id} } = 1;
			}
		} ## end foreach my $pattern ( @{ $opts->{canary} } )
	} elsif ( defined( $opts->{canary_count} ) ) {
		my $count = _resolve_count( $opts->{canary_count}, scalar(@remaining), 1 );
		if ( $count >= scalar(@remaining) ) {
			die(      '"canary_count" of '
					. $opts->{canary_count} . ' is '
					. $count
					. ', which must be less than the '
					. scalar(@remaining)
					. ' targets' );
		}
		my @shuffled = shuffle(@remaining);
		foreach my $index ( 0 .. $count - 1 ) {
			$canary_ids{ $shuffled[$index]{id} } = 1;
		}
	} ## end elsif ( defined( $opts->{canary_count} ) )

	my @stages;
	if (%canary_ids) {
		push( @stages, [ grep { $canary_ids{ $_->{id} } } @remaining ] );
		@remaining = grep { !$canary_ids{ $_->{id} } } @remaining;
	}
	if ( defined( $remaining[0] ) ) {
		my $size = scalar(@remaining);
		if ( defined( $opts->{batch} ) ) {
			$size = _resolve_count( $opts->{batch}, scalar(@remaining), 1 );
		}
		if ( ( $opts->{spread_by} // '' ) eq 'switch' ) {
			$self->_attach_switches( \@remaining );
			push( @stages, @{ _spread_sets( \@remaining, $size ) } );
		} elsif ( defined( $opts->{spread_by} ) ) {
			push( @stages, @{ _spread( \@remaining, $size, $opts->{spread_by} ) } );
		} else {
			while ( defined( $remaining[0] ) ) {
				push( @stages, [ splice( @remaining, 0, $size ) ] );
			}
		}
	} ## end if ( defined( $remaining[0] ) )

	return \@stages;
} ## end sub _stages

# _spread
#
# Splits instances into stages so no stage holds two sharing a spread_by
# key, see spread_key. Those without a key go anywhere.
#
# Args...
#   - instances :: Array ref of instance hash refs, as from instances.
#   - size :: The most a stage may hold.
#   - spread_by :: The spread_by value, as checked by validate_stages.
#
# Returns a array ref of stages, each a array ref of instance hash refs.
# Each stage takes one from each group, largest groups first, until it
# is full, so the groups drain evenly and the stages are as few as the
# size allows, never fewer than the largest group.
#
# Example...
#   _spread( [ $vm1_on_a, $vm2_on_a, $vm3_on_b ], 2, 'hypervisor' );
#   # [ [ $vm1_on_a, $vm3_on_b ], [ $vm2_on_a ] ]
sub _spread {
	my ( $instances, $size, $spread_by ) = @_;

	my %groups;
	my @order;
	foreach my $instance ( @{$instances} ) {
		my $key = spread_key( $instance, $spread_by );
		# No key, so nothing to keep apart from, in a group of its own.
		$key = "\0" . $instance->{id} if !defined($key);
		if ( !exists( $groups{$key} ) ) {
			$groups{$key} = [];
			push( @order, $key );
		}
		push( @{ $groups{$key} }, $instance );
	} ## end foreach my $instance ( @{$instances} )
	my %position;
	foreach my $index ( 0 .. $#order ) {
		$position{ $order[$index] } = $index;
	}

	my @stages;
	while (1) {
		my @keys = sort { scalar( @{ $groups{$b} } ) <=> scalar( @{ $groups{$a} } ) || $position{$a} <=> $position{$b} }
			grep { defined( $groups{$_}[0] ) } @order;
		last if !defined( $keys[0] );
		my @stage;
		foreach my $key (@keys) {
			push( @stage, shift( @{ $groups{$key} } ) );
			last if scalar(@stage) >= $size;
		}
		push( @stages, \@stage );
	} ## end while (1)

	return \@stages;
} ## end sub _spread

=head2 spread_key

Returns what an instance is kept apart by for a C<spread_by> value, or
undef if it has none, so it may go in any stage. C<hypervisor> is the
full name of the instance it runs on, see
L<Monitoring::Sneck::DangerNoodle::Inventory/WHERE THINGS RUN>,
C<chassis> its chassis serial from the inventory, C<switch> the
switches behind its uplink, comma separated, see L</SWITCHES>, and
C<var:NAME> the first value of that CMDB var, a dot reaching into nested
vars.

    spread_key( $instance, 'hypervisor' );    # 'www:kvm:kvm-01'
    spread_key( $instance, 'var:ha_pair' );   # 'db-pair-1'

=cut

sub spread_key {
	my ( $instance, $spread_by ) = @_;

	return undef if !defined($spread_by);
	my $key;
	if ( $spread_by eq 'hypervisor' ) {
		$key = $instance->{runs_on};
	} elsif ( $spread_by eq 'chassis' ) {
		$key = $instance->{chassis};
	} elsif ( $spread_by eq 'switch' ) {
		$key = join( ',', @{ $instance->{switches} // [] } );
	} elsif ( $spread_by =~ /\Avar:(.+)\z/ ) {
		($key) = Monitoring::Sneck::DangerNoodle::Target::var_values( $instance->{cmdb_vars}, $1 );
	}
	return undef if !defined($key) || ref($key) || $key eq '';

	return $key;
} ## end sub spread_key

=head2 SWITCHES

For C<spread_by> C<switch>, a target's switches are those behind its
uplink, the interface its default route goes out, a vlan's parent and a
bond's or bridge's members followed down to the physical ports, so a
out of band management switch every host is on does not count. Each is
a neighbor heard on one of those ports, by LLDP or CDP, by its system
name without its domain, or its chassis ID if it gives no name, leaving
out those whose capabilities say they are neither a bridge nor a router,
or are a phone, which say bridge too, for the PC port on their back. With none heard, the C<switch> of those ports in its
CMDB C<cabling> var is used. A bond split over a MLAG pair is behind
both, and two targets sharing any switch are kept apart. Without a
default route, or with nothing found, it may go in any stage.

=cut

# _attach_switches
#
# Sets switches on each instance, see SWITCHES, the instances' default
# routes, interfaces, and neighbors loaded in one go.
#
# Args...
#   - instances :: Array ref of instance hash refs, as from instances.
#
# Returns nothing. Each instance gets switches, a sorted array ref,
# empty if none are found.
#
# Example...
#   $self->_attach_switches( \@targets );
#   # $targets[0]{switches} is [ 'core-sw1', 'core-sw2' ]
sub _attach_switches {
	my ( $self, $instances ) = @_;

	my $schema = $self->{schema};
	my @ids    = map { $_->{id} } @{$instances};
	my $where  = { instance_id => { -in => \@ids }, present => 1 };
	my ( %uplinks, %interfaces, %neighbors );
	foreach my $route ( $schema->resultset('InvAreaRoutes')
		->search( { %{$where}, kind => 'default' }, { columns => [qw(instance_id interface)] } )
		->all )
	{
		next if !defined( $route->interface );
		$uplinks{ $route->instance_id }{ $route->interface } = 1;
	}
	foreach my $interface ( $schema->resultset('InvAreaNetworkInterfaces')
		->search( $where, { columns => [qw(instance_id name kind members parent)] } )
		->all )
	{
		$interfaces{ $interface->instance_id }{ $interface->name } = $interface;
	}
	foreach my $neighbor ( $schema->resultset('InvAreaNetworkNeighbors')
		->search( $where, { columns => [qw(instance_id interface system_name chassis_id capabilities)] } )
		->all )
	{
		push( @{ $neighbors{ $neighbor->instance_id }{ $neighbor->interface // '' } }, $neighbor );
	}

	foreach my $instance ( @{$instances} ) {
		my $id    = $instance->{id};
		my $known = $interfaces{$id} // {};
		my %ports;
		my $walk;
		$walk = sub {
			my ( $name, $depth ) = @_;
			return if $depth > 4;
			my $interface = $known->{$name};
			my @members   = defined($interface) ? grep { $_ ne '' } split( /,/, $interface->members // '' ) : ();
			if ( defined($interface) && ( $interface->kind // '' ) eq 'vlan' && defined( $interface->parent ) ) {
				$walk->( $interface->parent, $depth + 1 );
			} elsif (@members) {
				$walk->( $_, $depth + 1 ) foreach @members;
			} else {
				$ports{$name} = 1;
			}
		}; ## end $walk = sub
		$walk->( $_, 0 ) foreach sort( keys( %{ $uplinks{$id} // {} } ) );

		my %switches;
		foreach my $port ( keys(%ports) ) {
			foreach my $neighbor ( @{ $neighbors{$id}{$port} // [] } ) {
				my $capabilities = $neighbor->capabilities;
				if ( defined($capabilities) && $capabilities ne '' ) {
					# Phones say bridge too, for the PC port on their back.
					next if $capabilities !~ /\b(?:bridge|router)\b/ || $capabilities =~ /\btel\b/;
				}
				my $name = _switch_name( $neighbor->system_name // $neighbor->chassis_id );
				$switches{$name} = 1 if defined($name);
			}
		} ## end foreach my $port ( keys(%ports) )
		if ( !%switches ) {
			my $cabling = ref( $instance->{cmdb_vars} ) eq 'HASH' ? $instance->{cmdb_vars}{cabling} : undef;
			foreach my $port ( keys(%ports) ) {
				my $entry = ref($cabling) eq 'HASH' ? $cabling->{$port}                : undef;
				my $name  = ref($entry) eq 'HASH'   ? _switch_name( $entry->{switch} ) : undef;
				$switches{$name} = 1 if defined($name);
			}
		}
		$instance->{switches} = [ sort( keys(%switches) ) ];
	} ## end foreach my $instance ( @{$instances} )

	return;
} ## end sub _attach_switches

# _switch_name
#
# Turns a neighbor's system name or chassis ID, or a cabling switch, into
# the name switches are compared by, lower cased, without its domain
# unless it is a address.
#
# Args...
#   - name :: Such as 'Core-SW1.example.com' or '00:1C:73:AA:BB:01'.
#
# Returns the name, or undef for nothing.
#
# Example...
#   _switch_name('Core-SW1.example.com');    # 'core-sw1'
sub _switch_name {
	my ($name) = @_;

	return undef if !defined($name) || ref($name) || $name !~ /\S/;
	$name = lc($name);
	$name =~ s/\A\s+|\s+\z//g;
	$name =~ s/\..*\z// if $name =~ /[a-z]/ && $name !~ /:/ && $name !~ /\A[0-9.]+\z/;

	return $name;
} ## end sub _switch_name

# _spread_sets
#
# Splits instances into stages so no stage holds two sharing a switch,
# each having a array ref of them in switches, see SWITCHES.
#
# Args...
#   - instances :: Array ref of instance hash refs, with switches.
#   - size :: The most a stage may hold.
#
# Returns a array ref of stages, each a array ref of instance hash refs.
# Each stage is filled in turn, those sharing switches with the most
# others first, taking each that shares no switch with one already in
# it, so the stages are few. Those without switches go anywhere.
#
# Example...
#   _spread_sets( [ $on_sw1, $on_sw1_and_sw2, $on_sw2 ], 3 );
#   # [ [ $on_sw1_and_sw2 ], [ $on_sw1, $on_sw2 ] ]
sub _spread_sets {
	my ( $instances, $size ) = @_;

	my %sharing;
	foreach my $instance ( @{$instances} ) {
		$sharing{$_}++ foreach @{ $instance->{switches} // [] };
	}
	my %position = map { $instances->[$_]{id} => $_ } 0 .. $#{$instances};
	my $weight   = sub {
		my ($instance) = @_;
		my $total = 0;
		$total += $sharing{$_} foreach @{ $instance->{switches} // [] };
		return $total;
	};
	my @waiting
		= sort { $weight->($b) <=> $weight->($a) || $position{ $a->{id} } <=> $position{ $b->{id} } } @{$instances};

	my @stages;
	while (@waiting) {
		my ( @stage, @left, %used );
		foreach my $instance (@waiting) {
			my @switches = @{ $instance->{switches} // [] };
			if ( scalar(@stage) >= $size || grep { $used{$_} } @switches ) {
				push( @left, $instance );
				next;
			}
			push( @stage, $instance );
			$used{$_} = 1 foreach @switches;
		}
		push( @stages, \@stage );
		@waiting = @left;
	} ## end while (@waiting)

	return \@stages;
} ## end sub _spread_sets

# _check_service_vars
#
# Checks the vars, append, remove, any_var, and then of a service job,
# which are only for set and unset, append and remove only for set,
# adding the clean values. Agents check them again,
# along with what each system takes.
#
# Args...
#   - details :: The job details hash ref.
#   - clean :: Hash ref the clean values are added to.
#
# Returns a list of errors, empty if fine.
#
# Example...
#   my @errors = _check_service_vars( { action => 'set', services => ['nginx'], vars => { nginx_flags => '-q' } }, \%clean );
sub _check_service_vars {
	my ( $details, $clean ) = @_;

	my $action = $details->{action} // '';
	my @errors;
	if ( $action ne 'set' && $action ne 'unset' ) {
		foreach my $key (qw(vars any_var then append remove)) {
			push( @errors, '"' . $key . '" is only for set and unset' ) if defined( $details->{$key} );
		}
		return @errors;
	}
	if ( $action eq 'unset' ) {
		foreach my $key (qw(append remove)) {
			push( @errors, '"' . $key . '" is only for set' ) if defined( $details->{$key} );
		}
	}

	# Each target gets the same vars, so only one service each.
	my @lists = ( $details->{services} // [] );
	foreach my $kind (qw(jails machines)) {
		next if ref( $details->{$kind} ) ne 'HASH';
		push( @lists, values( %{ $details->{$kind} } ) );
	}
	foreach my $list (@lists) {
		if ( ref($list) eq 'ARRAY' && defined( $list->[1] ) ) {
			push( @errors, $action . ' takes one service on the host and in each jail or machine' );
			last;
		}
	}

	my $vars = $details->{vars};
	if ( $action eq 'set' ) {
		# A var may be set, appended to, or removed from, but only one.
		my %seen;
		foreach my $kind (qw(append remove)) {
			next if !defined( $details->{$kind} );
			my $words = $details->{$kind};
			if ( ref($words) ne 'HASH' ) {
				push( @errors, '"' . $kind . '" must be a hash of var names to words' );
				next;
			}
			foreach my $name ( sort( keys( %{$words} ) ) ) {
				push( @errors, 'var name "' . $name . '" is not valid' ) if !valid_var_name($name);
				if ( $seen{$name} ) {
					push( @errors, $name . ' can only be set, appended to, or removed from once' );
				}
				$seen{$name} = 1;
				my $value = $words->{$name};
				if (  !defined($value)
					|| ref($value)
					|| length($value) > 4096
					|| $value =~ /[\n\r"\\\$`]/
					|| $value !~ /\S/ )
				{
					push( @errors,
							  'the words to '
							. $kind . ' for '
							. $name
							. ' must be some, without newlines, ", \\, $, or backticks' );
				} ## end if ( !defined($value) || ref($value) || length...)
			} ## end foreach my $name ( sort( keys( %{$words} ) ) )
			$clean->{$kind} = { %{$words} };
		} ## end foreach my $kind (qw(append remove))
		$vars //= {};
		if ( ref($vars) ne 'HASH' || ( !%{$vars} && !%seen ) ) {
			push( @errors, '"vars" must be a hash of var names to values for set, unless appending or removing' );
		} elsif ( %{$vars} ) {
			foreach my $name ( sort( keys( %{$vars} ) ) ) {
				push( @errors, $name . ' can only be set, appended to, or removed from once' ) if $seen{$name};
				push( @errors, 'var name "' . $name . '" is not valid' ) if !valid_var_name($name);
				my $value = $vars->{$name};
				if ( !defined($value) || ref($value) || length($value) > 4096 || $value =~ /[\n\r"\\\$`]/ ) {
					push( @errors, 'the value of ' . $name . ' may not have newlines, ", \\, $, or backticks' );
				}
			}
			$clean->{vars} = { %{$vars} };
		} ## end elsif ( %{$vars} )
	} else {
		if ( ref($vars) ne 'ARRAY' || !defined( $vars->[0] ) ) {
			push( @errors, '"vars" must be a array of var names for unset' );
		} else {
			foreach my $name ( @{$vars} ) {
				push( @errors, 'var name "' . ( $name // '' ) . '" is not valid' ) if !valid_var_name($name);
			}
			$clean->{vars} = [ @{$vars} ];
		}
	} ## end else [ if ( $action eq 'set' ) ]

	if ( defined( $details->{then} ) ) {
		if ( ref( $details->{then} ) || $details->{then} !~ /\A(?:restart|reload)\z/ ) {
			push( @errors, '"then" must be restart or reload' );
		} else {
			$clean->{then} = $details->{then};
		}
	}

	return @errors;
} ## end sub _check_service_vars

# _check_repo
#
# Checks the details of a repo job, adding the clean values. Agents check
# them again, along with what each family takes.
#
# Args...
#   - details :: The job details hash ref.
#   - clean :: Hash ref the clean values are added to.
#
# Returns a list of errors, empty if fine.
#
# Example...
#   my @errors = _check_repo( { action => 'disable', name => 'epel' }, \%clean );    # ()
sub _check_repo {
	my ( $details, $clean ) = @_;

	my @errors;
	my $action = $details->{action} // '';
	if ( !$REPO_ACTIONS{$action} ) {
		push( @errors, '"action" must be add, remove, enable, or disable' );
	} else {
		$clean->{action} = $action;
	}

	my $name = $details->{name};
	if ( !valid_repo_name($name) ) {
		push( @errors, '"name" must be a repo name, letters, digits, and _ . - /' );
	} elsif ( $action eq 'add' && $name =~ /\// ) {
		push( @errors, 'repo name "' . $name . '" can not be added, only letters, digits, and _ . -' );
	} else {
		$clean->{name} = $name;
	}

	my @add_only
		= grep { defined( $details->{$_} ) } qw(url url_type key key_name allow_unsigned suites components priority);
	if ( $action ne 'add' ) {
		foreach my $add_only_key (@add_only) {
			push( @errors, '"' . $add_only_key . '" is only for add' );
		}
	} else {
		my $url = $details->{url};
		if (  !defined($url)
			|| ref($url)
			|| length($url) > 2000
			|| $url !~ m{\A(?:pkg\+)?(?:https?|ftp|file)://[^\s"'\\<>|`\[\]#;]+\z} )
		{
			push( @errors, '"url" must be a http, https, ftp, or file URL, or pkg+http or pkg+https' );
		} else {
			$clean->{url} = $url;
		}
		if ( defined( $details->{url_type} ) ) {
			if ( ref( $details->{url_type} ) || !$REPO_URL_TYPES{ $details->{url_type} } ) {
				push( @errors, '"url_type" must be baseurl, mirrorlist, or metalink' );
			} else {
				$clean->{url_type} = $details->{url_type};
			}
		}
		if ( defined( $details->{key} ) ) {
			require Monitoring::Sneck::DangerNoodle::RepoKeys;
			if ( !defined( Monitoring::Sneck::DangerNoodle::RepoKeys::key_kind( $details->{key} ) ) ) {
				push( @errors, '"key" must be a ASCII armored OpenPGP public key or a PEM public key' );
			} else {
				$clean->{key} = $details->{key};
			}
			push( @errors, '"key" can not be given with "allow_unsigned"' ) if $details->{allow_unsigned};
		}
		if ( defined( $details->{key_name} ) ) {
			if (   ref( $details->{key_name} )
				|| length( $details->{key_name} ) > 200
				|| $details->{key_name} !~ /\A[A-Za-z0-9][A-Za-z0-9_.\-]*\.pub\z/ )
			{
				push( @errors, '"key_name" must be a file name ending in .pub' );
			} else {
				$clean->{key_name} = $details->{key_name};
			}
		} ## end if ( defined( $details->{key_name} ) )
		my %singular = ( suites => 'suite', components => 'component' );
		foreach my $list (qw(suites components)) {
			next if !defined( $details->{$list} );
			if ( ref( $details->{$list} ) ne 'ARRAY' ) {
				push( @errors, '"' . $list . '" must be a array' );
				next;
			}
			foreach my $value ( @{ $details->{$list} } ) {
				if (  !defined($value)
					|| ref($value)
					|| length($value) > 100
					|| $value !~ m{\A(?:[A-Za-z0-9][A-Za-z0-9._/+~\-]*|\.?/)\z}
					|| $value =~ /\.\./ )
				{
					push( @errors, $singular{$list} . ' "' . ( $value // '' ) . '" is not valid' );
				}
			} ## end foreach my $value ( @{ $details->{$list} } )
			$clean->{$list} = [ @{ $details->{$list} } ];
		} ## end foreach my $list (qw(suites components))
		if ( defined( $details->{priority} ) ) {
			if ( ref( $details->{priority} ) || $details->{priority} !~ /\A-?[0-9]{1,6}\z/ ) {
				push( @errors, '"priority" must be a integer' );
			} else {
				$clean->{priority} = $details->{priority} + 0;
			}
		}
	} ## end else [ if ( $action ne 'add' ) ]

	my $jails = $details->{jails} // [];
	if ( ref($jails) ne 'ARRAY' ) {
		push( @errors, '"jails" must be a array of jail names' );
	} else {
		foreach my $jail ( @{$jails} ) {
			if ( !valid_jail_name($jail) ) {
				push( @errors, 'jail name "' . ( $jail // '' ) . '" is not valid' );
			}
		}
		$clean->{jails} = [ @{$jails} ] if defined( $jails->[0] );
	}

	return @errors;
} ## end sub _check_repo

# _resolve_count
#
# Turns a count or percent, as checked by validate_stages, into a number
# for a total.
#
# Args...
#   - spec :: A number such as '3' or a percent such as '10%'.
#   - total :: What a percent is of.
#   - round_up :: If true, percents round up to at least 1, for canary
#     and batch sizes. Otherwise they round down, for max_failures.
#
# Returns the number.
#
# Example...
#   _resolve_count( '10%', 25, 1 );    # 3
#   _resolve_count( '10%', 25, 0 );    # 2
sub _resolve_count {
	my ( $spec, $total, $round_up ) = @_;

	my $number;
	my $percent;
	if ( $spec =~ /\A([0-9]+)(%?)\z/ ) {
		$number  = $1;
		$percent = $2;
	}
	return $number + 0 if !$percent;

	my $count = $number * $total / 100;
	if ($round_up) {
		$count = int($count) + 1 if $count != int($count);
		$count = 1               if $count < 1;
		return $count;
	}

	return int($count);
} ## end sub _resolve_count

# _copy_name_lists
#
# Copies a hash of jail or machine names to arrays of package or service
# names, for the clean details, so the caller's arrays are not shared.
#
# Args...
#   - named :: Hash ref of names to array refs of names. A undef value is
#     copied as a empty array.
#
# Returns...
#   A new hash ref with the same keys, each a new array ref holding the
#   same names.
#
# Example...
#   my $copy = _copy_name_lists( { www => ['nginx'] } );    # { www => ['nginx'] }
sub _copy_name_lists {
	my ($named) = @_;

	my %copy;
	foreach my $name ( keys( %{$named} ) ) {
		my $list = $named->{$name} // [];
		$copy{$name} = [ @{$list} ];
	}

	return \%copy;
} ## end sub _copy_name_lists

=head1 FUNCTIONS

=head2 job_permission

Returns the permission needed to create a job of a type with the given
details. For most types, share_config, logging_config, dhcp_server_config,
locale_config, and files_deploy among them, it is C<job.create.$type>. The rest vary by their details, as installing
or stopping carry more risk than refreshing or starting:

- package :: C<job.create.package.$action>.

- service :: C<job.create.service.$action>, or
C<job.create.service.set_any> for C<set> or C<unset> with C<any_var>.

- repo :: C<job.create.repo.$action>, or C<job.create.repo.add_unsigned>
for C<add> with C<allow_unsigned>.

- service_config :: C<job.create.service_config>. Which services may set
any rc.conf var is the CMDB's to say, see
L<Monitoring::Sneck::DangerNoodle::CMDB/SERVICES>.

- package_config, user_config, kernel_config, repo_config, mount_config,
zfs_config :: C<job.create.$type>, or with C<allow_remove>,
C<job.create.$type.remove>.

- time_config :: C<job.create.time_config>, or with
C<allow_daemon_change>, C<job.create.time_config.daemon>.

- network_config :: C<job.create.network_config>.

- boot_config :: C<job.create.boot_config>, or with
C<allow_boot_params>, C<job.create.boot_config.params>.

- bmc_config :: C<job.create.bmc_config>, or with C<allow_bmc_network>,
C<job.create.bmc_config.network>.

A job with no known action needs C<job.create.package.upgrade>,
C<job.create.service.start>, or C<job.create.repo.enable>, and is then
refused by L</validate_details>.

    job_permission( 'shell', { run => 'uptime' } );                       # 'job.create.shell'
    job_permission( 'package', { action => 'install', packages => ['tmux'] } );    # 'job.create.package.install'

=cut

sub job_permission {
	my ( $job_type, $details ) = @_;

	$job_type //= '';
	my $given  = ref($details) eq 'HASH' ? $details : {};
	my $action = $given->{action} // '';

	if ( $job_type eq 'service' ) {
		return 'job.create.service.set_any' if $action =~ /\A(?:set|unset)\z/ && $given->{any_var};
		return 'job.create.service.' . ( $SERVICE_ACTIONS{$action} ? $action : 'start' );
	}
	my $flag = $FLAG_PERMISSIONS{$job_type};
	if ( defined($flag) ) {
		my ( $flag_key, $suffix ) = @{$flag};
		return 'job.create.' . $job_type . '.' . $suffix if $given->{$flag_key};
		return 'job.create.' . $job_type;
	}
	# a unit from another distro says what it needs
	if ( defined( Monitoring::Sneck::DangerNoodle::Units::unit_of($job_type) ) ) {
		return Monitoring::Sneck::DangerNoodle::Units::permission($details);
	}
	if ( $job_type eq 'repo' ) {
		return 'job.create.repo.add_unsigned' if $action eq 'add' && $given->{allow_unsigned};
		return 'job.create.repo.' . ( $REPO_ACTIONS{$action} ? $action : 'enable' );
	}
	if ( $job_type eq 'package' ) {
		return 'job.create.package.' . ( $PACKAGE_ACTIONS{$action} ? $action : 'upgrade' );
	}

	return 'job.create.' . $job_type;
} ## end sub job_permission

=head2 validate_link

Checks how a chain link follows the one before it, a hash ref of
C<when>, C<after_reboot>, C<reboot_timeout>, C<delay>, C<barrier>,
C<require>, C<only_succeeded>, and C<delegate>, see L</CHAINS>. Other
keys are ignored. Returns a cleaned up hash ref of all eight, filled in with
their defaults, followed by any problems.

    my ( $link, @errors ) = validate_link( { when => 'always', after_reboot => 1 } );
    # ( { when => 'always', after_reboot => JSON::true, reboot_timeout => 3600, delay => 0,
    #     barrier => JSON::false, require => undef, only_succeeded => JSON::false, delegate => JSON::false } )

=cut

sub validate_link {
	my ($given) = @_;

	my @errors;
	my %link = (
		when           => 'succeeded',
		after_reboot   => JSON::false(),
		reboot_timeout => undef,
		delay          => 0,
		barrier        => JSON::false(),
		require        => undef,
		only_succeeded => JSON::false(),
		delegate       => JSON::false(),
	);
	if ( defined( $given->{when} ) ) {
		if ( ref( $given->{when} ) || !$CHAIN_WHEN{ $given->{when} } ) {
			push( @errors, '"when" must be succeeded, failed, or always' );
		} else {
			$link{when} = $given->{when};
		}
	}
	if ( $given->{after_reboot} ) {
		$link{after_reboot}   = JSON::true();
		$link{reboot_timeout} = $DEFAULT_REBOOT_TIMEOUT;
	}
	foreach my $key (qw(reboot_timeout delay)) {
		next if !defined( $given->{$key} );
		my $least = 0;
		if ( $key eq 'reboot_timeout' ) {
			$least = 60;
		}
		my $seconds = $given->{$key};
		if ( ref($seconds) || $seconds !~ /\A[0-9]{1,5}\z/ || $seconds < $least || $seconds > $MAX_CHAIN_WAIT ) {
			push( @errors, '"' . $key . '" must be a whole number of seconds, ' . $least . ' to ' . $MAX_CHAIN_WAIT );
		} else {
			$link{$key} = $seconds + 0;
		}
	} ## end foreach my $key (qw(reboot_timeout delay))
	if ( defined( $given->{reboot_timeout} ) && !$given->{after_reboot} ) {
		push( @errors, '"reboot_timeout" needs "after_reboot"' );
	}
	if ( $given->{barrier} ) {
		$link{barrier} = JSON::true();
		$link{require} = 'all';
		push( @errors, '"after_reboot" is not for barrier links' ) if $given->{after_reboot};
	}
	if ( defined( $given->{require} ) ) {
		my $require = $given->{require};
		if ( !$given->{barrier} ) {
			push( @errors, '"require" needs "barrier"' );
		} elsif ( ref($require) || $require !~ /\A(?:all|[0-9]{1,9}|(?:100|[1-9][0-9]?)%)\z/ ) {
			push( @errors, '"require" must be all, a count, or a percent from 1% to 100%' );
		} else {
			$link{require} = '' . $require;
		}
	} ## end if ( defined( $given->{require} ) )
	if ( $given->{only_succeeded} ) {
		if ( !$given->{barrier} ) {
			push( @errors, '"only_succeeded" needs "barrier"' );
		} else {
			$link{only_succeeded} = JSON::true();
		}
	}
	if ( $given->{delegate} ) {
		$link{delegate} = JSON::true();
		push( @errors, '"delegate" and "barrier" can not both be given' ) if $given->{barrier};
		push( @errors, '"after_reboot" is not for delegated links' )      if $given->{after_reboot};
	}

	return ( \%link, @errors );
} ## end sub validate_link

=head2 delegate_check

Dies unless a delegated chain link's targets matched exactly one
instance it can run on, see L</DELEGATES>, saying why not. If an
instance matched but was left out (paused, its agent does not run the
job type, or its default CMDB system does not exist), the error names
it and why.

- plan :: Hash ref of its plan, from L</plan>.

- name :: Its name, for the error.

- job_type :: Its job type, for the error.

    delegate_check( $plan, 'lb-drain', 'shell' );

=cut

sub delegate_check {
	my ( $plan, $name, $job_type ) = @_;

	my $count = scalar( @{ $plan->{matched} // [] } );
	return 1 if $count == 1;

	my $start = 'delegated link ' . ( $name // '' ) . ' must run on exactly one instance, ';
	if ( $count > 1 ) {
		die( $start . 'its targets match ' . $count . ', use a link for each' );
	}
	my @why;
	foreach my $instance ( @{ $plan->{paused} // [] } ) {
		push( @why, $instance->{full_name} . ' is paused' );
	}
	foreach my $instance ( @{ $plan->{refusing} // [] } ) {
		push( @why, $instance->{full_name} . '\'s agent does not run ' . ( $job_type // 'its job type' ) );
	}
	foreach my $instance ( @{ $plan->{cmdb_skipped} // [] } ) {
		push( @why, $instance->{full_name} . ' has no CMDB system, nor does the default it would use exist' );
	}
	if ( !defined( $why[0] ) ) {
		die( $start . 'its targets match none' );
	}

	die( $start . 'but ' . join( ', ', @why ) );
} ## end sub delegate_check

=head2 clean_step_results

Checks the step results an agent reports for a multi or ensure task,
given as JSON, and returns a cleaned up array ref of hash refs of:

- name :: The step's name.

- job_type :: Its job type.

- state :: C<ok>, C<failed>, C<errored>, C<run_timed_out>, C<canceled>,
C<skipped> (its C<when> was not met), or C<not_run> (an earlier step
stopped the rest).

- exit :: Its exit, or null.

- changed :: True if it changed something.

- why :: Why it was skipped or not run, or null.

- start_time, end_time :: Seconds since the epoch, or null.

Dies saying what is wrong.

    my $results = clean_step_results('[{"name":"nginx","job_type":"package","state":"ok","exit":0,"changed":true}]');

=cut

sub clean_step_results {
	my ($text) = @_;

	my $results = eval { JSON->new->decode( $text // '' ) };
	die("step_results is not valid JSON\n") if !defined($results);
	if ( ref($results) ne 'ARRAY' || scalar( @{$results} ) > $MAX_STEPS ) {
		die( 'step_results must be a array of at most ' . $MAX_STEPS . " hashes\n" );
	}

	my %states = map { $_ => 1 } qw(ok failed errored run_timed_out canceled skipped not_run);
	my @clean;
	foreach my $result ( @{$results} ) {
		die("each step result must be a hash\n") if ref($result) ne 'HASH';
		my %step = (
			name       => $result->{name},
			job_type   => $result->{job_type},
			state      => $result->{state},
			exit       => undef,
			changed    => JSON::false(),
			why        => undef,
			start_time => undef,
			end_time   => undef,
		);
		if (  !defined( $step{name} )
			|| ref( $step{name} )
			|| $step{name} !~ /\A[A-Za-z0-9][A-Za-z0-9_.\-]{0,63}\z/ )
		{
			die("a step result needs a name\n");
		}
		if ( !defined( $step{job_type} ) || ref( $step{job_type} ) || $step{job_type} !~ /\A[a-z_]{1,32}\z/ ) {
			die( 'step ' . $step{name} . " has no valid job_type\n" );
		}
		if ( !defined( $step{state} ) || ref( $step{state} ) || !$states{ $step{state} } ) {
			die( 'step ' . $step{name} . ' state must be one of: ' . join( ', ', sort( keys(%states) ) ) . "\n" );
		}
		if ( defined( $result->{exit} ) ) {
			if ( ref( $result->{exit} ) || $result->{exit} !~ /\A-?[0-9]{1,10}\z/ ) {
				die( 'step ' . $step{name} . " exit must be a integer\n" );
			}
			$step{exit} = $result->{exit} + 0;
		}
		if ( $result->{changed} ) {
			$step{changed} = JSON::true();
		}
		if ( defined( $result->{why} ) && !ref( $result->{why} ) ) {
			$step{why} = substr( $result->{why}, 0, 1000 );
		}
		foreach my $time (qw(start_time end_time)) {
			next if !defined( $result->{$time} );
			if ( ref( $result->{$time} ) || $result->{$time} !~ /\A[0-9]+(?:\.[0-9]+)?\z/ ) {
				die( 'step ' . $step{name} . ' ' . $time . " must be seconds since the epoch\n" );
			}
			$step{$time} = $result->{$time} + 0;
		}
		push( @clean, \%step );
	} ## end foreach my $result ( @{$results} )

	return \@clean;
} ## end sub clean_step_results

=head2 ensure_order_errors

Checks an ensure order, an array of unique CMDB var names from
L</ENSURE>, as given to an ensure job's C<order> or the C<ensure_order>
config setting. Returns a list of what is wrong, empty if it is fine.

- order :: The order.

- outside_units :: Hash ref of the units from other distros it may also
name, to their job types, as from L<Monitoring::Sneck::DangerNoodle::Units/reported>.
Default :: none

    my @errors = ensure_order_errors( [ 'packages', 'services' ] );    # ()

=cut

sub ensure_order_errors {
	my ( $order, $outside_units ) = @_;

	my %types = ( %ENSURE_TYPES, %{ $outside_units // {} } );
	my $names = join( ', ', @ENSURE_ORDER, sort( keys( %{ $outside_units // {} } ) ) );
	if ( ref($order) ne 'ARRAY' || !defined( $order->[0] ) ) {
		return ( '"order" must be a array of one or more of: ' . $names );
	}
	my @errors;
	my %seen;
	foreach my $name ( @{$order} ) {
		if ( !defined($name) || ref($name) || !$types{$name} ) {
			push( @errors, '"' . ( $name // '' ) . '" in "order" is not one of: ' . $names );
			next;
		}
		if ( $seen{$name} ) {
			push( @errors, '"' . $name . '" is in "order" more than once' );
		}
		$seen{$name} = 1;
	} ## end foreach my $name ( @{$order} )

	return @errors;
} ## end sub ensure_order_errors

=head2 config_flags

Returns the flags a config job type takes that the job details have, as
a hash ref of names to values, for putting in the config handed out,
where System::Tasks reads them, see
L<Monitoring::Sneck::DangerNoodle::CMDB/deliver>. Those it takes are
those of C<%ENSURE_STEP_KEYS> but C<dry_run>, which stays in the
details. A type not there, such as that of a unit from another distro,
takes C<force> and the C<allow_*> flags.

- job_type :: The job type, such as C<service_config>.

- details :: The job details, or those of an ensure job, whose flags go
to each type it runs.

    config_flags( 'service_config', { on_change => 'reload', update_db => JSON::true, dry_run => JSON::true } );
    # { on_change => 'reload' }

=cut

sub config_flags {
	my ( $job_type, $details ) = @_;

	return {} if ref($details) ne 'HASH';
	my @names;
	if ( defined( $ENSURE_STEP_KEYS{$job_type} ) ) {
		@names = grep { $_ ne 'dry_run' } @{ $ENSURE_STEP_KEYS{$job_type} };
	} else {
		@names = ( 'force', grep { /\Aallow_[a-z0-9_]{1,40}\z/ } keys( %{$details} ) );
	}
	my %flags;
	foreach my $name (@names) {
		$flags{$name} = $details->{$name} if defined( $details->{$name} );
	}

	return \%flags;
} ## end sub config_flags

=head2 ensure_steps

Returns the steps an ensure job's details make, in order, each an array
ref of the CMDB var name, the job type, and the details that type is
handed, without the CMDB config itself.

- details :: The job details, with C<order>.

- outside_units :: As for L</ensure_order_errors>, a unit from another
distro being handed C<dry_run>, C<force>, and the C<allow_*> flags.
Default :: none

    ensure_steps( { order => [ 'packages' ], allow_remove => JSON::true } );
    # ( [ 'packages', 'package_config', { allow_remove => JSON::true } ] )

=cut

sub ensure_steps {
	my ( $details, $outside_units ) = @_;

	return () if ref($details) ne 'HASH';
	return () if ref( $details->{order} ) ne 'ARRAY';

	my %types = ( %ENSURE_TYPES, %{ $outside_units // {} } );
	# a unit from another distro takes dry_run, force, and the allow_ flags
	my @outside_keys = ( 'dry_run', 'force', grep { /\Aallow_[a-z0-9_]{1,40}\z/ } sort( keys( %{$details} ) ) );
	my @steps;
	foreach my $name ( @{ $details->{order} } ) {
		my $type = $types{ $name // '' };
		next if !defined($type);
		my %step_details;
		foreach my $key ( @{ $ENSURE_STEP_KEYS{$type} // \@outside_keys } ) {
			$step_details{$key} = $details->{$key} if defined( $details->{$key} );
		}
		push( @steps, [ $name, $type, \%step_details ] );
	}

	return @steps;
} ## end sub ensure_steps

=head2 job_permissions

Returns every permission creating a job needs, as L</job_permission>
returns for most types. A multi job needs C<job.create.multi> plus those
of each step, see L</MULTI>. An ensure job needs C<job.create.ensure>
plus those of each type in its order, see L</ENSURE>. The list is
unique, in the order first needed.

    job_permissions( 'multi', { steps => [ { name => 'up', job_type => 'package_upgrade', details => {} } ] } );
    # ( 'job.create.multi', 'job.create.package_upgrade' )

=cut

sub job_permissions {
	my ( $job_type, $details ) = @_;

	my @needed = ( job_permission( $job_type, $details ) );
	if ( ( $job_type // '' ) eq 'ensure' ) {
		foreach my $step ( ensure_steps($details) ) {
			my ( $name, $type, $step_details ) = @{$step};
			push( @needed, job_permission( $type, $step_details ) );
		}
	}
	if ( ( $job_type // '' ) eq 'multi' && ref($details) eq 'HASH' && ref( $details->{steps} ) eq 'ARRAY' ) {
		foreach my $step ( @{ $details->{steps} } ) {
			next if ref($step) ne 'HASH';
			push( @needed, job_permission( $step->{job_type}, $step->{details} ) );
		}
	}

	return uniq(@needed);
} ## end sub job_permissions

=head2 step_types

Returns the job types a job runs, its own, plus for a multi job those of
its steps, or for an ensure job those of its order. Unique.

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
		foreach my $step ( ensure_steps($details) ) {
			my ( $name, $type, $step_details ) = @{$step};
			push( @types, $type );
		}
	}

	return uniq(@types);
} ## end sub step_types

=head2 valid_package_name

Returns 1 if a name is allowed in the C<packages> of a package_upgrade
job, otherwise 0. Letters, digits, and C<+ _ . @ : / -> are allowed, not
starting with C<->, so it can never be read as an option. Agents check
it again, only allowing C</> for Gentoo atoms.

    valid_package_name('libssl3:amd64');    # 1

=cut

sub valid_package_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 0 if length($name) > 200;
	return 1 if $name =~ /\A[A-Za-z0-9+_.\@:][A-Za-z0-9+_.\@:\/\-]*\z/;
	return 0;
}

=head2 valid_service_name

Returns 1 if a name is allowed as a service in a service job, otherwise
0. Letters, digits, and C<_ . @ : + -> are allowed, starting with a
letter, digit, or C<_>, so it can never be read as an option. That
covers systemd units such as C<getty@tty1.service>. Agents check it
again.

    valid_service_name('nginx.service');    # 1

=cut

sub valid_service_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 0 if length($name) > 200;
	return 1 if $name =~ /\A[A-Za-z0-9_][A-Za-z0-9_.\@:+\-]*\z/;
	return 0;
}

=head2 valid_repo_name

Returns 1 if a name is allowed as the repo of a repo job, otherwise 0.
Letters, digits, and C<_ . - /> are allowed, starting with a letter or
digit, and never C<..>, as Alpine repos are named by their path. Agents
check it again.

    valid_repo_name('epel');          # 1
    valid_repo_name('v3.20/main');    # 1

=cut

sub valid_repo_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 0 if length($name) > 100;
	return 0 if $name =~ /\.\./;

	return 1 if $name =~ /\A[A-Za-z0-9][A-Za-z0-9_.\/\-]*\z/;
	return 0;
} ## end sub valid_repo_name

=head2 valid_var_name

Returns 1 if a name is a valid shell variable name, letters, digits,
and C<_> not starting with a digit, as a service job's vars take,
otherwise 0. Agents check it again.

    valid_var_name('nginx_flags');    # 1

=cut

sub valid_var_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 0 if length($name) > 200;
	return 1 if $name =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;

	return 0;
} ## end sub valid_var_name

=head2 valid_jail_name

Returns 1 if a name is allowed as a jail in the C<jails> of a
package_upgrade, package, service, or repo job, or a machine in the
C<machines> of a service job, otherwise 0. Letters, digits, and C<_ . -> are
allowed, starting with a letter, digit, or C<_>, the same as jail(8)
takes without quoting.

    valid_jail_name('www');    # 1

=cut

sub valid_jail_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 0 if length($name) > 200;
	return 1 if $name =~ /\A[A-Za-z0-9_][A-Za-z0-9_.\-]*\z/;
	return 0;
}

=head2 valid_file_name

Returns 1 if the name is allowed for a file in C<files>, otherwise 0.
Letters, digits, and C<_ . -> are allowed, it may not start with C<.>,
and C<ansible.yaml> and C<script> are reserved.

    valid_file_name('nginx.conf');    # 1

=cut

sub valid_file_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if $name !~ /\A[A-Za-z0-9_\-][A-Za-z0-9_.\-]*\z/;
	return 0 if $name eq 'ansible.yaml';
	return 0 if $name eq 'script';
	return 1;
}

1;
