package Monitoring::Sneck::DangerNoodle::Daemon;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use POE;
use JSON ();
use POE::Component::Server::JSONUnix;
use POE::Wheel::Run;
use MIME::Base64   qw(encode_base64);
use File::Basename qw(dirname);
use File::Path     qw(make_path);
use File::Spec;
use Digest::SHA;
use Encode     qw(decode);
use POSIX      qw(strftime);
use List::Util qw(first uniq);
use Monitoring::Sneck::DangerNoodle;
use Monitoring::Sneck::DangerNoodle::AgentBuilds;
use Monitoring::Sneck::DangerNoodle::ACL;
use Monitoring::Sneck::DangerNoodle::Audit;
use Monitoring::Sneck::DangerNoodle::CMDB;
use Monitoring::Sneck::DangerNoodle::CMDB::Capture;
use Monitoring::Sneck::DangerNoodle::ManagedFiles;
use Monitoring::Sneck::DangerNoodle::RepoJobs;
use Monitoring::Sneck::DangerNoodle::Evidence;
use Monitoring::Sneck::DangerNoodle::Cron;
use Monitoring::Sneck::DangerNoodle::Export;
use Monitoring::Sneck::DangerNoodle::Sections;
use Monitoring::Sneck::DangerNoodle::Inventory;
use System::InvAndConf::Area ();
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Prune;
use Monitoring::Sneck::DangerNoodle::Secrets;
use Monitoring::Sneck::DangerNoodle::Templates;
use Monitoring::Sneck::DangerNoodle::Waivers;
use Monitoring::Sneck::DangerNoodle::VulnExceptions;
use Crypt::JSON::Sign;
use Monitoring::Sneck::DangerNoodle::Signing;
use Monitoring::Sneck::DangerNoodle::Keys;
use Monitoring::Sneck::DangerNoodle::Sneck;
use Monitoring::Sneck::DangerNoodle::Syslog;
use Monitoring::Sneck::DangerNoodle::Units   ();
use Monitoring::Sneck::DangerNoodle::Names   qw(valid_name parse_full_name full_name strip_error);
use Monitoring::Sneck::DangerNoodle::Target  qw(validate_patterns patterns_match);
use Monitoring::Sneck::DangerNoodle::Version qw(version_filter version_matches version_compare);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Daemon - the DangerNoodle management daemon

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where _log sends to syslog, set by run from the config. Empty until then,
# so only STDERR is used.
my %LOG_SYSLOG;

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle;
    use Monitoring::Sneck::DangerNoodle::Daemon;

    my $dn     = Monitoring::Sneck::DangerNoodle->new;
    my $daemon = Monitoring::Sneck::DangerNoodle::Daemon->new( dn => $dn );
    $daemon->run;

=head1 DESCRIPTION

Migrates the database, then listens on the configured Unix socket via
L<POE::Component::Server::JSONUnix>. It runs the timeout sweeper every
C<sweep_interval> seconds, which also clears expired compliance
waivers. It fires due crons at the start of each minute. It prunes
daily.

The dir holding the socket is created with mode 0755 if it does not
exist, so the user running it must be able to create it.

Clients must authenticate via kernel peer credentials before running any
command. Every command is checked against the ACL. See
L<Monitoring::Sneck::DangerNoodle::ACL>.

Runs in the foreground. Logs go to syslog when C<syslog_logs> is set,
and to STDERR when it is off or STDERR is a terminal.

=head1 COMMANDS

Each command takes a hash of args and returns a hash. Errors are
returned as JSONUnix error responses.

- whoami :: Returns C<user>, C<uid>, C<groups>, and C<admin>.

- permissions :: Returns C<permissions>, a hash of permission names to
descriptions.

- slug.list, group.list :: Returns C<rows>.

- slug.show, group.show :: Takes C<name>. Returns C<row>.

- slug.create, group.create :: Takes C<name> and C<description>.

- slug.edit, group.edit :: Takes C<name>, and C<new_name> and/or
C<description>.

- slug.delete, group.delete :: Takes C<name>.

- slug.history, group.history :: Takes C<name> or C<id>. Returns
C<rows>.

- instance.list :: Takes optional pattern arrays limiting which
instances are listed. C<slugs>, C<groups>, and C<instances> match the
names, as job targets do. C<os>, C<os_releases>, and C<kernels> match
the inventory, also as job targets do. C<agent_versions> matches the
version the agent last sent. C<virtualizations> matches the
virtualization type from the inventory, C<vm>, C<container>, or
C<none>, or what it runs under, such as C<kvm> or C<jail>. C<hosts>
matches the full name of the instance it runs on, see WHERE THINGS RUN
in L<Monitoring::Sneck::DangerNoodle::Inventory>. C<vars> is a
hash of CMDB var names to pattern arrays, matched as for C<var_targets>
on jobs, every name having to match. C<iwhere> is an array of inventory
filters, as for C<inventory_targets> on jobs, see
L<Monitoring::Sneck::DangerNoodle::Inventory/iwhere_ids>. Every command
taking the instance filter takes C<vars> and C<iwhere>. C<offline>, if
true, lists only instances that are offline or have never polled, and
if false, only online ones. C<not_seen> lists only those not seen in at
least that many seconds, and C<not_ensured> those with no ensure task
ended ok in that many, never ensured ones included. C<paused>, if true,
lists only paused instances, and if false, only those that are not.
C<needs_reboot>, if true, lists only instances whose inventory says
they need a reboot, and if false, only those that do not or have not
said. C<cmdb>, if true, lists only instances bound to a CMDB
system, and if false, only those that are not. Returns C<rows>,
each with C<seen_ago>, the seconds since it last polled, C<ensured_ago>,
the seconds since an ensure task last ended ok on it, C<status>, one
of online, offline, or never, C<paused>, C<pause_reason>,
C<paused_until>, C<reboot_required>, 1, 0, or null if unknown, C<os>,
C<os_release>, C<distro>, C<distro_version>, and C<kernel> from its
inventory, C<signing_enforced> and C<signing_required>, whether its
agent enforces signing and how many signatures it needs, null until it
has said, and C<runs_on>, C<host_kind>, C<host_guest_name>, and
C<guests>, where it runs and what runs on it, as from
L<Monitoring::Sneck::DangerNoodle::Jobs/instances>. See
C<offline_after> in L<Monitoring::Sneck::DangerNoodle/CONFIG>.

- instance.dependents :: Takes C<name>, the full name. Returns what
depends on it, C<dependents>, C<others>, and C<offers> as from
L<Monitoring::Sneck::DangerNoodle::Inventory/dependents>, the dependents
limited to instances the caller may list, plus C<full_name>. Needs
instance.list covering it.

- instance.show :: Takes C<name>, the full name. Returns C<row>, with
C<seen_ago>, C<status>, and C<reboot_required> as for instance.list,
and C<task_states>, a hash of task states to how many of its tasks are
in each.

instance.edit, instance.pause, instance.resume, and instance.delete
take C<name>, the full name, or instead the filters of instance.list,
picking every instance matching them, at least one of which must be
given. With C<dry_run>, nothing changes. Every instance must be
allowed, or nothing changes. They return C<instances>, the full names,
and C<dry_run> if set.

- instance.edit :: Takes the bulk args above, and C<groups>, an array
of secondary group names replacing the current ones, and/or
C<add_groups> and C<remove_groups>. Also returns C<row> when C<name> is
given and it is not a dry run.

- instance.move :: Takes C<name>, the full name, and any of C<slug>,
C<group>, and C<instance>, the new names. The slug and group must exist.
The new primary group is dropped from the secondary groups. The agent
is told its new name on its next poll, and the old name works until it
switches, so nothing else can register or move to it meanwhile. Returns
C<row>.

- instance.pause :: Takes the bulk args above, and optional C<reason>
and C<until>, a future time it is resumed at by the sweeper. Paused
instances are left out of new jobs and handed no tasks. See
L<Monitoring::Sneck::DangerNoodle::Jobs/PAUSING>.

- instance.resume :: Takes the bulk args above.

- instance.delete :: Takes the bulk args above. Also returns C<deleted>
when C<name> is given.

- instance.history :: Takes C<name> or C<id>. Returns C<rows>.

- job.list :: Returns C<rows>, newest first, without the job details or
signatures, with C<signers> added. Takes any of the optional filters
below, all of which must match.

Filters:

- state, job_type, ticket_id :: Exact values.

- names, created_by :: Pattern arrays, matched as text against the job
name and who created it, such as C<nss:jdoe> or C<cron:*>.

- cron, template :: The name of the cron that made it or the template it
was made from.

- rerun_of :: The ID of the job it reruns.

- chain :: The ID of any job of a chain, for every job of that chain, see
L<Monitoring::Sneck::DangerNoodle::Jobs/CHAINS>.

- awaiting_signatures :: If true, only jobs still waiting for signatures,
if false, only those that are not.

- since, until :: Times, anything PostgreSQL takes, that it was created
at or after, or at or before.

- failed :: If true, only jobs with tasks that failed, errored, timed
out, or were lost.

- slugs, groups, instances, os, os_releases, kernels, agent_versions,
virtualizations, offline, not_seen, paused, needs_reboot, cmdb :: As for
instance.list, limiting it to jobs with a task on a matching instance.

- limit, offset :: How many to return, default 50, after skipping
C<offset>, default 0. Both count only jobs the user may see.

- job.show :: Takes C<id>. Returns C<row>, with C<signers> added, and
C<tasks>. For a job in a chain, C<chain> has a row per job of it,
without the job details or signatures, in order, even those job.list
does not cover, which cannot be shown by themselves. C<signed_payload> is the decrypted payload, or null unless
the user has job.sign or secret.use covering every instance in the job.
The history leaves it out.

- job.correlate :: Takes C<id> and optional C<limit>, default 20. Compares
the inventory of the instances whose tasks failed with those that
succeeded, see FAILURE CORRELATION in
L<Monitoring::Sneck::DangerNoodle::Jobs>. Needs job.list and
inventory.list covering every instance in the job. Returns C<id>,
C<as_of>, the time the inventory was taken as of, the job's creation, or
null if the history does not go back that far and it is as of now,
C<failed>, C<succeeded>, and C<remaining>, how many instances are in
each, and C<rows>, as from
L<Monitoring::Sneck::DangerNoodle::Jobs/correlate>, empty unless there
is at least one failed and one succeeded.

- job.create :: Takes the args for
L<Monitoring::Sneck::DangerNoodle::Jobs/create>, minus C<check> and
C<created_by>, and optionally
C<template>, the name of a template whose values the args override. See
L<Monitoring::Sneck::DangerNoodle::Templates>. C<links> gives chain links, as
for a template, see L<Monitoring::Sneck::DangerNoodle::Templates/LINKS>,
replacing the template's, an empty array for none. Each needs the
job.create permission for the type of the template it names. Returns
C<row> and C<tasks>, plus C<chain>, the rows of the links, if any, each
with C<template_signature>, as for the job, saying if its template's
signature covers it. For a job from a template whose job type needs signatures, it
also returns C<template_signature>, a hash of C<used>, 1 if the
template's signature covers it, so it is not held, and C<why> if not.
See L<Monitoring::Sneck::DangerNoodle::Templates/SIGNING>. A dry run
returns it too.

With C<dry_run> true, nothing is created. The args are checked the same,
so bad args still fail. Needs the same job.create permission. Returns
C<dry_run> and:

- values :: The job values after merging any template.

- targets :: The full names of the instances matched.

- offline :: The full names of those matched that are offline or have
never polled, left out of C<targets> with C<skip_offline>.

- refused :: The full names of those the ACL would refuse, which would
make the real create fail.

- refusing :: The full names of those left out as their agents do not
run the job type.

- paused :: The full names of those left out as paused.

- stages :: An array of full names per stage, canaries first. Canaries
picked at random are picked again by the real create.

- signatures_required :: How many signers it would need before its
tasks are handed out.

- outside_file_paths :: For a job deploying files, the instances whose
agents would refuse some, as their reported C<file_paths> do not cover
them, each with C<full_name> and C<paths>. A created job returns it too.

- chain :: With links, a hash per link, each link running on what the
one before would, with C<position>, C<name>, C<job_type>,
C<template_id>, how it follows, C<targets>, C<refusing>, C<refused>,
C<cmdb_without>, C<signatures_required>, and C<template_signature>.

- job.cancel :: Takes C<id>. Returns C<canceled>. Needs job.cancel
covering the job's instances. A job in a chain breaks it, so the links
after it are canceled too, whatever instances they are on. See
L<Monitoring::Sneck::DangerNoodle::Jobs/CHAINS>.

- job.history :: Takes C<id>. Returns C<rows>.

- job.rerun :: Returns the same as job.create, including for
C<dry_run>, and like it C<template_signature> for a job from a
template, as the template's signature may cover it again. Takes C<id>,
and optionally C<failed>, C<skip_offline>, C<with_links>, and
C<dry_run>, plus C<canary>, C<canary_count>, C<batch>, C<spread_by>,
C<max_failures>, C<sneckary>, C<sneckary_timeout>, C<soak>, and C<soak_fail> to stage it, which are not copied
from the original.

It creates a new job with the values of that one, with C<rerun_of>
set, running on the instances it had tasks for, or with C<failed>, only
those whose tasks failed, errored, timed out, or were lost. Targets are
not resolved again, and deleted instances are left out. C<skip_offline>
overrides the setting of the original. A keyring_update job gets its
keys from the key table again.

A chain link, any job of a chain but the first, cannot be rerun alone,
as it would lose what it followed. Rerunning the first without
C<with_links> makes a job of its own. With C<with_links>, any job of a
chain is rerun with the links after it, as a new chain, returning
C<chain> as job.create does, once no job of the old chain, nor of
chains rerun from it or it was rerun from, is waiting, running, or
halted and not canceled. A link reruns on the instances its chain
reached, and a delegated one for those it ran for, needing the
permission on them too, and refusing staging. A delegated first job
reruns delegated either way. Each link after it is made from its old
job, which its C<rerun_of> is set to, and needs the same permissions as
for job.create. See L<Monitoring::Sneck::DangerNoodle::Jobs/CHAINS>.

- job.release :: Takes C<id>. Releases the next stage of a staged job
now, even if the current one is unfinished or had too many failures, and
picks a halted job back up. Needs the job.create permission for its job
type covering every instance in it. Returns C<released>, the stage, and
C<row>. See L<Monitoring::Sneck::DangerNoodle::Jobs/STAGES>.

- job.sign :: Takes C<id> and C<signature>, from C<ssh-keygen -Y sign>
over the job's C<signed_payload> under the C<dangernoodle-job>
namespace. Needs job.sign covering every instance in the job. Returns
C<signers>, C<required>, C<released>, true if this released its tasks,
and C<row>. See L<Monitoring::Sneck::DangerNoodle::Jobs/SIGNING>.

- job.cmdb :: Takes C<id>. Returns C<uses_cmdb>, and C<rows>, one per
instance in the job, with C<full_name>, C<system>, the CMDB system it
uses, C<files>, file names to the base64 configs, C<env>, the variables,
and C<error>, set if its config cannot be had. These are what it would
get now, for checking against the hashes in the signing payload before
signing. Needs job.sign and cmdb.list covering every instance in the
job.

- job.keyring_diff :: Takes C<id> of a keyring_update job. Returns
C<previous>, the ID of the newest keyring_update job before it that an
agent installed, or null, and C<added>, C<removed>, and C<changed>,
arrays of the keys that differ from it, the last being those whose
C<valid_before> changed. For reviewing it before signing. Needs job.sign
covering every instance in the job.

- job.results :: Takes C<id>, and optionally C<which>, stdout, stderr, or
combined, the default, C<lines>, default 5, and C<tail>, true for the
last lines rather than the first. Groups the tasks by state, exit code,
sneckary, whether it rolled back, and output. Returns C<job>, C<which>,
C<tail>, and C<groups>, biggest first, each with C<count>, C<instances>,
C<task_ids>, the task ID of each of those in the same order, C<state>,
C<exit>, C<sneckary>, C<sneckary_details>, C<rolled_back>, C<digest>, an
SHA-256 of the output, C<size>, and C<output>, its first or last C<lines>
lines. Needs job.list and job.results covering every instance in the job.

- task.list :: Returns C<rows>, newest first, each a task with
C<full_name>, C<waited>, and C<ran>, as for task.show, and C<job>, the
same job summary as task.show. Only tasks on instances the user has
job.list for are returned. Takes any of the optional filters below, all
of which must match.

Filters:

- states :: Array of task states.

- failed :: If true, only tasks that failed, errored, timed out, or were
lost.

- job_id, job_type :: The ID or type of its job.

- since, until :: Times, anything PostgreSQL takes, that it was created
at or after, or at or before.

- slugs, groups, instances, os, os_releases, kernels, agent_versions,
virtualizations, vars, offline, not_seen, paused, needs_reboot, cmdb :: As
for instance.list, limiting it to tasks on a matching instance.

- limit, offset :: How many to return, default 50, after skipping
C<offset>, default 0.

- task.show :: Takes C<id>. Returns C<row>, the task with C<full_name>,
and C<waited> and C<ran>, the seconds from release to pickup and from
start to end, or undef if not yet known, and C<job>, with the C<id>,
C<name>, C<job_type>, C<state>, C<halted>, C<stage>, C<stages>,
C<canary>, and C<canary_count> of its job. Needs job.list for its
instance.

- task.history :: Takes C<id>. Returns C<rows>.

- task.output :: Takes C<id>, C<stream>, one of stdout, stderr, or
combined, and optionally C<offset> and C<length> in bytes to read part
of it. Returns C<data>, base64 encoded, C<size>, the current size of
the stream, C<state>, and C<done>, true once the task is no longer
pending or picked up. While a task runs, streamed output so far is
returned, or nothing if none.

- acl.list :: Takes optional C<permission>. Returns C<rows>.

- acl.show :: Takes C<id>. Returns C<row>.

- acl.create :: Takes C<permission>, C<description>, C<nss_users>,
C<nss_groups>, C<slugs>, C<groups>, and C<instances>. Returns C<row>.

- acl.edit :: Takes C<id> and any of the args for acl.create.

- acl.delete :: Takes C<id>.

- acl.history :: Takes C<id>. Returns C<rows>.

- regkey.list :: Returns C<rows>, without the key hashes.

- regkey.show :: Takes C<id>. Returns C<row>.

- regkey.create :: Takes C<description>, C<slugs>, C<groups>,
C<instances>, C<reregister>, C<remaining>, and C<expire>. Returns C<row>
and C<key>. The key is only ever returned here.

- regkey.edit :: Takes C<id> and any of the args for regkey.create.

- regkey.delete :: Takes C<id>.

- regkey.history :: Takes C<id>. Returns C<rows>.

- inventory.show :: Takes C<name>, the full name, optional C<type>, and
C<removed> to include devices no longer present. Returns C<full_name>
and a key per type, C<system> being a hash and the rest arrays.

- inventory.list :: Takes C<type>, optional C<slugs>, C<groups>,
C<instances>, C<os>, C<os_releases>, C<kernels>, C<agent_versions>,
and C<virtualizations> patterns, C<offline> and C<not_seen> as for
instance.list, C<removed>, and for repos and oslvm_repos C<unsigned>,
only those without signature checks, and C<where>, an array of filters
on the type's fields, all of which must match, such as
C<shell!=/bin/sh>, see
L<Monitoring::Sneck::DangerNoodle::Inventory/where_condition>. Returns
C<rows>, each with C<full_name> added.

- inventory.find :: Takes C<value>, a serial, UUID, asset tag, MAC,
WWN, SAS address, IP address, machine ID, image digest, or repo URL,
matched case insensitively, and also checked against the IPs of OSLVMs and
the MACs of VMs. WWNs and SAS addresses may have colons, dashes, or a
leading 0x, and MACs dashes, Cisco's dots, or nothing between. ARP
entries a host has for its own addresses, as FreeBSD lists them, are
left out. Area sections are searched by the C<find> fields their
agents gave, see AREAS in L<Monitoring::Sneck::DangerNoodle::Inventory>,
C<type> being the section. Returns C<rows>, each with C<type>,
C<full_name>, C<matched>, the fields that matched, and C<row>.

- inventory.locate :: Takes C<value>, a IP or MAC, and optional
C<removed>, to count rows no longer present. Works out who it is and
who sees it, the instance it is on, the VM or OSLVM it is, its DHCP
lease or reservation, the instances whose ARP or NDP tables have it,
the bridge ports it is behind, and the switch ports LLDP hears on those
interfaces, see L<Monitoring::Sneck::DangerNoodle::Inventory/locate>.
Only instances the caller may list are looked in. Returns what that
does, each row with C<full_name> in place of C<instance_id>, sorted by
name within each role.

- inventory.unmanaged :: Takes the instance filter of instance.list,
the instances whose ARP, NDP, and bridge forwarding tables to look in,
of those the caller may list. Returns C<rows>, the MACs they have that
no instance, VM, or OSLVM is, see
L<Monitoring::Sneck::DangerNoodle::Inventory/unmanaged>, each C<seen>
having C<full_name> in place of C<instance_id>. Whether something is
managed is checked against every instance, so it says nothing of
instances the caller can not list beyond leaving out what they own.

- inventory.dhcp_check :: Takes the instance filter of instance.list,
the instances to look in as DHCP servers and as seers, of those the
caller may list. Returns C<rows>, the reservations seen or leased with
another MAC and the addresses seen inside a pool with no lease or
reservation, see L<Monitoring::Sneck::DangerNoodle::Inventory/dhcp_check>,
each with C<full_name>, the DHCP server, and each C<seen> with
C<full_name>, in place of C<instance_id>.

- inventory.history :: Takes C<name> and optional C<type>. Returns
C<rows>, the history rows with C<type> and C<key> added.

- inventory.clones :: Takes the instance filter of instance.list, and
optional C<kinds>, an array of the kinds to check, see CLONES in
L<Monitoring::Sneck::DangerNoodle::Inventory>. Only instances the
caller may list are compared. Returns C<rows>, each with C<kind>,
C<value>, and C<instances>, the sorted full names sharing it, sorted by
kind then value. C<clone_ignore> in the config is applied.

- inventory.names :: Needs C<inventory.list> for any instance. Returns
C<sections>, the area sections any instance has sent, and
C<unit_job_types>, the job types of the config units from other distros
agents report, see L<Monitoring::Sneck::DangerNoodle::Units/reported>,
both sorted. Shell completion adds these to the types it knows.

- cron.list :: Returns C<rows>, each with C<targets>, the count of
instances it currently targets, C<next_run_local>, the next run in the
timezone of the cron, C<template>, the template name if any, and
C<signed>, the state of its signature, see
L<Monitoring::Sneck::DangerNoodle::Cron/signature_status>.
C<job_type> is the one it runs, which may come from the template.

- cron.show :: Takes C<name>. Returns C<row>, C<effective>, the job
values it runs with after merging the template, C<targets>, the full
names of the instances it currently targets, C<upcoming>, the next 5 runs, and
C<jobs>, the last 10 jobs it created. C<signature> is how its signature stands, with
C<state>, C<problem>, C<signers>, and C<required>.

- cron.create :: Takes the args for
L<Monitoring::Sneck::DangerNoodle::Cron/clean_values>. Returns C<row>.

- cron.edit :: Takes C<name>, optional C<new_name>, and any of the args
for cron.create. C<template> may be undef to stop using a
template, and C<reset> an array of job columns to clear so the
template's value is used.
Returns C<row>, and C<signature_changed>, true if it was signed and the
change means it needs signing again.

- cron.payload :: Takes C<name>. Returns C<payload>, the payload to
sign, or the one already signed if it still matches, C<targets>, the full
names it would target now, C<state>, C<signers>, C<required>,
C<schedule>, and C<timezone>. Needs cron.sign covering what it targets.
See L<Monitoring::Sneck::DangerNoodle::Cron/SIGNING>.

- cron.sign :: Takes C<name>, C<payload>, as from cron.payload, and
C<signature>. Returns C<signers>, C<required>, and C<state>.

- cron.delete :: Takes C<name>.

- cron.history :: Takes C<name> or C<id>. Returns C<rows>.

- cron.next :: Takes C<name>, or C<schedule> and optional C<timezone>,
and optional C<count>, default 5. Returns C<schedule>, C<timezone>, and
C<times>. Testing a schedule needs no permission.

- template.list :: Returns C<rows>, each with C<signed>, the state of its
signature, see L<Monitoring::Sneck::DangerNoodle::Templates/signature_status>,
and C<source>, C<cli> or C<repo>, for those synced from C<files_dir>.

- template.show :: Takes C<name>. Returns C<row>, C<crons>, the names
of the crons using it, and C<signature>, how its signature stands.

- template.create :: Takes the args for
L<Monitoring::Sneck::DangerNoodle::Templates/clean_values>. Returns
C<row>.

- template.edit :: Takes C<name>, optional C<new_name>, and any of the
args for template.create but C<job_type>. Refused if it would break a
cron using it. Returns C<row>, and C<signed_crons>, the names of signed crons
using it that the change means need signing again.

- template.delete :: Takes C<name>. Refused while crons use it.

- template.payload :: Takes C<name>. Returns C<payload>, what to sign,
C<targets>, the full names it targets now, and C<state>, C<signers>, and
C<required>. Needs template.sign covering every instance it targets.

- template.sign :: Takes C<name>, C<payload>, and C<signature>. Adds the
signature. Returns C<signers>, C<required>, and C<state>. Needs the
same. See L<Monitoring::Sneck::DangerNoodle::Templates/SIGNING>.

- template.history :: Takes C<name> or C<id>. Returns C<rows>.

Editing or deleting a template or cron synced from C<files_dir> is
refused when C<files_dir_lock> is set. Otherwise the next sync puts it
back. See L<Monitoring::Sneck::DangerNoodle::RepoJobs>.

For the sneck and compliance commands below, C<slugs>, C<groups>,
C<instances>, C<os>, C<os_releases>, C<kernels>, C<agent_versions>, and
C<virtualizations> are optional pattern arrays limiting which instances
are looked at, as
for instance.list. C<offline> and C<not_seen> limit them by when they
last polled, also as for instance.list. See
L<Monitoring::Sneck::DangerNoodle::Sneck>.

- sneck.list :: Returns C<rows>, the sneck status of each instance with
C<full_name> and C<stale> added.

- sneck.show :: Takes C<name>, the full name, and C<removed> to include
checks no longer reported. Returns C<full_name>, C<status>, and
C<checks>.

- sneck.failing :: Returns C<rows>, every check that is not ok, with
C<full_name> added.

- sneck.history :: Takes C<name> and optional C<check>. Returns C<rows>,
the history rows with C<check> added.

- compliance.summary :: Takes optional C<framework>. Returns C<overall>
and C<frameworks>, counts and scores, C<instances>, how many instances
have results, and C<stale>, how many of those are stale.

- compliance.list :: Takes optional C<framework>. Returns C<rows>, the
counts and score of each instance with C<full_name>, C<received_at>, and
C<stale>.

- compliance.show :: Takes C<name> and C<removed>. Returns C<full_name>,
C<status>, and C<results>.

- compliance.failing :: Takes optional C<framework> and C<severity>.
Returns C<rows>, every result that is not ok and not waived.

- compliance.control :: Takes C<control>, and optional C<framework>.
Returns C<counts> and C<rows>, the result of that control on each
instance.

- compliance.waived :: Takes optional C<expiring>, a number of days, to
only return waivers running out by then. Returns C<rows>, every waived
result, with C<until> and C<reason> added from whichever waived it.

- compliance.history :: Takes C<name> and optional C<check>. Returns
C<rows>, the history rows with C<check> added.

- compliance.scores :: Takes C<name>, optional C<framework>, and
C<limit>, default 100. Returns C<rows>, the score snapshots, oldest
first. Without C<framework>, it is the overall score.

- waiver.list :: Takes C<expired> to include expired waivers. Returns
C<rows>, each with C<expired> and C<waiving>, the count of results it
waives, added.

- waiver.show :: Takes C<id>. Returns C<row> and C<waiving>, the results
it waives.

- waiver.create :: Takes the args for
L<Monitoring::Sneck::DangerNoodle::Waivers/clean_values>. Returns
C<row> and C<changed>, the number of results whose waiver changed.

- waiver.edit :: Takes C<id> and any of the args for waiver.create.
Returns C<row> and C<changed>.

- waiver.delete :: Takes C<id>. Returns C<changed>.

- waiver.history :: Takes C<id>. Returns C<rows>.

- extend :: Takes optional C<hours>, default 24, and C<expiring>, default
7. Returns the counts for C<dangernoodle extend>, plus C<hours> and
C<expiring_days>:

- instances :: By status, paused, needing a reboot, and not known
either way, plus C<guests>, those known to run on another instance,
C<hosts>, those with guests, and C<host_ambiguous>, those more than
one host claims.

- agent_versions :: How many instances run each.

- keyring :: How many instances have the newest keyring, are behind, or
have one that ran out.

- sneck :: Reporting, missing, stale, and alerting.

- packages :: Instances with known vulnerabilities, how many
vulnerabilities, how many of each severity and fixable, instances not
checked, pending updates and instances with them, and the age of the
oldest vulnerability database and Trivy database, all for the host's
own packages. Its C<oslvm_vulnerabilities> and C<oslvms_vulnerable>
are the same for those inside OSLVMs.

- tasks :: Pending and picked up now, plus those that finished in the
last C<hours>.

- jobs :: Halted in the last C<hours> and staged ones still going, plus
C<chains>, job chains still going, and C<stale_chains>, those going
longer than C<chain_max_age>.

- crons :: Enabled, disabled, and failing.

- waivers :: Active and expiring within C<expiring> days.

- health :: How the management side is doing: C<uptime>, when the
sweep, cron, and prune loops last ran and if they worked, overdue
crons, when any agent last polled, and the size of the database and
saved output.

- config.export :: Takes optional C<types>. Returns the setup. Admins
only. See L<Monitoring::Sneck::DangerNoodle::Export>.

- config.import :: Takes C<data>, as from config.export, and optional
C<types>, C<replace>, and C<dry_run>. Returns what was or would be
created, updated, deleted, and skipped per type. Admins only.

=head2 PACKAGES

These take the instance filters of instance.list, C<removed> to include
packages no longer installed or vulnerabilities no longer reported, and
need inventory.list. See L<Monitoring::Sneck::DangerNoodle::Inventory/PACKAGES>.

Rows inside an OSLVM, such as a jail, have C<oslvm>, its C<kind/name>,
and the host's own have it null. Both are included unless C<host> is
given, true for only the host's own and false for only those inside
OSLVMs, or C<oslvms>, an array of patterns for the OSLVM, which the host's
own never match. Rows inside a Docker or Podman container have
C<image>, the image it was made from, and C<images>, an array of
patterns, limits them to those from matching images. package.export is
always only the host's own.

- package.list :: Takes optional C<names>, package name patterns, and
C<version>, a pattern or a comparison such as C<< <3.0.14 >>. See
L<Monitoring::Sneck::DangerNoodle::Version>. C<updates>, if true, only
gives packages with an update pending. Returns C<rows>, each with
C<full_name>, and C<update_version>, the version a pending update would
bring, C<''> if none, or undef if not known.

- package.summary :: Takes the same. Returns C<rows> of C<name> and
C<version>, each with C<instances>, how many have it, on the host or in
an OSLVM, and C<oslvms>, how many OSLVMs have it.

- package.export :: Takes the instance filter args, as for
instance.list. Returns C<instances>, for each matching instance with
packages, its C<full_name>, C<hostname>, C<os>, C<os_release>,
C<kernel>, C<arch>, and C<collected_at> from its inventory, and
C<packages> and C<vulnerabilities>, the rows still present. Covered
vulnerabilities have the exception fields, as for vuln.list. For
L<Monitoring::Sneck::DangerNoodle::SBOM>. Needs inventory.list.

- vuln.list :: Takes optional C<ids>, C<cves>, and C<packages> pattern
arrays, C<severities>, any of critical, high, medium, low, and unknown,
unknown matching those without one too, C<fixable>, for only those
with a fixed version, and C<accepted>, if true only those a
vulnerability exception covers and if false only those none does.
Returns C<rows>, each with C<full_name>, and C<exception_id> and
C<exception_state>, accepted or not_affected, set for those covered,
which also have C<exception_justification>, C<exception_description>,
C<exception_ticket_id>, and C<exception_until>.
Each also has C<exposure>, C<listening>, C<local>, C<running>,
C<installed>, or null, and C<exposed_on>, the sockets for the first two,
see L<Monitoring::Sneck::DangerNoodle::Inventory/EXPOSURE>, the most exposed
coming first. C<exposure> as a arg, any of those or C<unknown> for null,
lists only those.
Each also has C<group>, its primary group, C<age>, the seconds since it
was first reported, or until it was removed, C<sla>, the days allowed
for its severity, 0 for none, and C<overdue>, 1 if it is open past that
and no exception covers it. C<overdue> as an arg, if true, lists only
those, and if false, only those that are not.

- vuln.summary :: Takes the same. Returns C<rows> of each vulnerability,
by severity then count, each with C<instances>, how many have it, on
the host or in an OSLVM, and C<oslvms>, how many OSLVMs have it, and
C<exposed>, how many have it listening, plus
C<vulnerable>, how many instances have any, and C<checked> and
C<unchecked>, how many have and have not had their packages checked.
Findings a vulnerability exception covers are left out, counted in
C<accepted> and C<not_affected>. Rows also have C<overdue>, how many
instances have it open past its SLA, and C<overdue> at the top is how
many findings are overdue.

- vuln.mttr :: Takes the same, plus optional C<since>, seconds, default 90
days. Returns C<rows> of how long findings removed within C<since> were
open, from first reported to removed, per severity, worst first, then
per primary group, plus a row with C<group> undef covering all of them,
each with C<fixed>, how many, and C<mean>, C<median>, and C<longest>,
in seconds.
Findings a vulnerability exception covers are left out, as they were not
fixed. A finding that comes back keeps when it was first reported.

- vuln.fix :: Takes the same filters as vuln.list, plus optional
C<include_unfixed>, C<allow_full>, C<update_db>, C<include_phased>, C<name>,
C<description>, C<ticket_id>, C<pickup_timeout>, C<run_timeout>,
C<stream>, C<canary>, C<canary_count>, C<batch>, C<spread_by>,
C<max_failures>, C<sneckary>, C<sneckary_timeout>, and C<dry_run>. Creates a
package_upgrade job against just the instances with matching findings
that are present, not covered by a vulnerability exception, and have a
fixed version, unless C<include_unfixed>. Each finding is mapped to the
installed packages on its instance named the same or built from it, the
source package or port origin, so the job upgrades the binary packages.
Findings in jails are fixed in the jail, via the job's C<jails>.
Findings in other OSLVMs are left out; for container images C<why> says
to rebuild the image. Findings in language packages, those with a
C<target>, are left out, as are those with no installed package to
upgrade. Returns what
job.create does, plus C<packages>, a hash of full names to the
packages upgraded there, C<jails>, a hash of full names to hashes of
jail names to the packages upgraded in them, C<skipped>, the findings
left out, each with C<full_name>, C<oslvm>, C<vuln_id>, C<package>, and
C<why>, and
C<needs_allow_full>, the full names of Arch instances, which can only do
full upgrades, when C<allow_full> is not given. Needs inventory.list and
job.create.package_upgrade covering the instances.
Instances are fixed most exposed first, their stages filling in that
order, and C<exposure> is a hash of full names to the most exposed finding
fixed there.

- vuln_exception.list :: Takes C<expired> to include expired exceptions.
Returns C<rows>, each with C<expired> and C<covering>, the count of
findings it covers, added.

- vuln_exception.show :: Takes C<id>. Returns C<row> and C<covering>,
the findings it covers.

- vuln_exception.create :: Takes the args for
L<Monitoring::Sneck::DangerNoodle::VulnExceptions/clean_values>. Returns
C<row>.

- vuln_exception.edit :: Takes C<id> and any of the args for
vuln_exception.create. Returns C<row>.

- vuln_exception.delete :: Takes C<id>. Returns C<deleted>.

- vuln_exception.history :: Takes C<id>. Returns C<rows>.

=head2 KEYS

SSH keys users sign jobs with. See
L<Monitoring::Sneck::DangerNoodle::Keys>. Anyone may add and remove their
own, after proving they hold the key.

- key.list :: Returns C<rows>, the caller's own keys. With C<all>,
everyone's; with C<users>, an array of user names, theirs. Both need
key.list. Each has C<expired> added.

- key.challenge :: Takes C<action>, C<add> with C<public_key>, or
C<remove> with C<key>, a fingerprint or ID of one of the caller's keys.
Returns C<id> and C<challenge>, to sign with the key under the
C<dangernoodle-key> namespace.

- key.add :: Takes C<challenge_id>, C<signature>, and optionally
C<comment> and C<valid_before>. Returns C<row>.

- key.remove :: Takes C<challenge_id> and C<signature>, or C<key> and
C<force>, which needs key.admin. Returns C<removed>, the fingerprint.

- key.history :: Takes C<key>, a fingerprint or ID. Returns C<rows>. Needs
key.list unless it is the caller's.

- key.export :: Takes optional C<users>. Returns C<allowed_signers>, the
keys as an OpenSSH allowed signers file. Needs key.list.

- trust.list :: Takes the instance filter args, as for instance.list, and
optional C<keys>, patterns for the fingerprint or the user it is of,
C<statuses>, any of C<current>, C<removed>, C<expired>, and C<unknown>,
and C<sources>, C<allowed_signers> or C<keyring>. Returns C<rows>, each
key a agent says it trusts, see
L<Monitoring::Sneck::DangerNoodle::Inventory/TRUST>, with C<full_name>,
C<source>, C<fingerprint>, C<algorithm>, C<principals>, C<namespaces>,
C<valid_before>, C<active>, C<user>, the key table user it is or was of,
only with key.list, and C<status>, C<current> if in the key table,
C<removed> if it was but no longer is, C<expired> if it or the keyring
it came in ran out, or C<unknown> if the key table never had it. Needs
inventory.list covering the instances.

- trust.summary :: Takes the same. Returns C<rows>, per key and status,
with C<fingerprint>, C<user>, C<status>, C<instances>, how many trust it,
and C<allowed_signers> and C<keyring>, how many through each, removed
keys first, plus C<newest_keyring>, the newest keyring_update job a agent
took, C<keyring_behind>, those enforcing signing with a older one, each
with C<full_name> and C<keyring_job_id>, C<not_enforced>, the full names
of those not enforcing signing, and C<unreported>, those whose agents
have not said.

=head2 Evidence

See L<Monitoring::Sneck::DangerNoodle::Evidence> for what a document
holds. Each needs the evidence permission. A kept document is only
covered when every instance in it is.

- evidence.create :: Takes the instance filter args, as for
instance.list, and optional C<format>, C<json>, C<markdown>, or
C<text>, default C<json>, C<sections>, any of C<@SECTIONS> of
L<Monitoring::Sneck::DangerNoodle::Evidence>, all if not given,
C<types>, the inventory types, all if not given, C<since>, the start of
the period of jobs, default 30 days ago, and C<split>, C<instance> or
C<group>, for one document per instance or primary group. Reads what
C<@EVIDENCE_READS> would show as evidence alone. Keeps each document
made and returns C<documents>, each with C<id>, C<label>, C<format>,
C<file_name>, C<sha256>, C<size>, C<instances>, the full names, and
C<content>, the document base64 encoded, and C<evidence>, the ID, hash,
and label of each, which goes in the audit log.

- evidence.list :: Takes optional C<since>, a time, and C<created_by>,
patterns. Returns C<rows>, newest first, each with C<id>, C<ctime>,
C<created_by>, C<format>, C<label>, C<file_name>, C<sha256>, C<size>,
C<since>, C<filter>, C<sections>, C<instances>, how many, and
C<signatures>, how many.

- evidence.show :: Takes C<id>. Returns C<row>, as for evidence.list
but with C<instances> the full names, plus C<signing>, each signature's
C<signed_by>, C<fingerprint>, C<time>, C<user>, the key table user its
key is or was of, and C<key_status>, as for trust.list.

- evidence.get :: Takes C<id>. Returns C<row>, as for evidence.show,
C<content>, the kept copy base64 encoded, and C<signatures>, their
text. Logged as a sensitive read.

- evidence.sign :: Takes C<id> and C<signature>, made by
C<ssh-keygen -Y sign> under the C<dangernoodle-evidence> namespace over
the document's bytes. Checks it and adds it, refusing a second one by
the same key. Returns C<row>, as for evidence.show.

- evidence.verify :: Takes C<sha256>, of a file, and optional
C<signatures>, array of their text. Returns C<sha256>, C<matches>, the
documents kept with that hash the caller may see, as for evidence.show,
and C<signatures>, if any matched, for each given, C<valid>, 1 or 0,
C<error>, why not, C<fingerprint>, C<user>, and C<key_status>.

=head2 AGENT BUILDS

See L<Monitoring::Sneck::DangerNoodle::AgentBuilds>.

- agent_build.create :: Takes optional C<min_perl> and C<note>. Starts
building a fatpacked agent in a child, refusing if one is already
building. Returns C<row>, as for agent_build.show, in the C<building>
state.

- agent_build.list :: Returns C<rows>, every build, newest first.

- agent_build.show :: Takes C<id>. Returns C<row>, its columns plus
C<path>, where a good one is kept, and C<jobs>, the IDs of the unfinished
agent_update jobs handing it out.

- agent_build.remove :: Takes C<id>. Removes a build and its file,
refusing while it is building or unfinished jobs hand it out. Returns
C<removed>, its ID.

=head2 CMDB

- cmdb.sync :: Takes optional C<dry_run>. Syncs the systems from
C<cmdb_dir>. Returns C<matched>, C<unmatched>, C<added>, C<changed>,
C<removed>, and C<errors>. See L<Monitoring::Sneck::DangerNoodle::CMDB/sync>.

- cmdb.list :: Takes optional C<unmatched>, to list only systems not
matched to an instance. Returns C<rows>, without the vars or configs,
each with C<full_name> and C<formats>.

- cmdb.show :: Takes C<name>, a system's full name, and optionally C<format>, json, yaml, toml, or shell, to also return
that config as C<config>. Returns C<row>, with C<vars>.

- cmdb.drift :: Takes the instance filters of instance.list and
optionally C<drift_only>. Compares the state the C<services>,
C<packages>, C<users>, C<kernel>, C<repos>, C<mounts>, C<zfs>, C<time>,
C<boot>, C<shares>, and C<bmc> vars of each instance's system want, and
the files its C<files> var declares, against its inventory. Returns
C<rows>, each with C<full_name>, C<system>, C<kind>, C<name>, for a
package, group, user, repo, or mount in a jail C<jail/NAME|name>, and
for a service var C<service|var>,
C<wanted>, C<have>, C<status>, C<ok>, C<drift>, C<pending>, a boot
change waiting on a reboot, or C<unknown>, and C<why>. Needs cmdb.list
and inventory.list.

C<kind> is one of: C<service>, C<service_var>, C<package>, C<file>,
C<group>, C<user>, C<sysctl>, C<module>, C<repo>, C<mount>, C<swap>, C<zfs>, C<time_zone>,
C<time_rtc>, C<time_daemon>, C<time_server>, C<boot_param>,
C<boot_grub>, C<boot_systemd_boot>, C<boot_loader>, C<share_client>,
C<share_nfs>, C<share_smb>, C<share_smb_global>, C<bmc_user>,
C<bmc_anonymous>, C<bmc_cipher_suites>, C<bmc_lan>, C<logging_remote>,
C<logging_journald>, C<logging_rotate>, C<dhcp_scope>,
C<dhcp_reservation>, C<locale_default>, or C<locale_available>.

A var whose inventory the last report skipped gives one C<unknown> row,
its C<why> saying which were skipped and why, such as the agent's error,
or that its setting for it is off, as its C<agent_settings> say, see
L<Monitoring::Sneck::DangerNoodle::Inventory/TRUST>. A file the agent's
C<file_paths> do not cover is C<unknown> too, as it neither reports nor
deploys it.

See the C<*_drift> functions of L<Monitoring::Sneck::DangerNoodle::CMDB>,
service_drift, service_var_drift, package_drift, user_drift,
kernel_drift, repo_drift,
mount_drift, zfs_drift, time_drift, boot_drift, shares_drift, bmc_drift,
logging_drift, dhcp_server_drift, and locale_drift, and
L<Monitoring::Sneck::DangerNoodle::ManagedFiles/file_drift>.

Jobs take C<cmdb_files>, C<cmdb_env>, C<cmdb_env_prefix>,
C<allow_missing_cmdb>, and C<default_cmdb>. See
L<Monitoring::Sneck::DangerNoodle::CMDB/JOBS>. Their dry runs return
C<cmdb_default>, C<cmdb_without>, and C<cmdb_skipped>, the instances
without a system using the default one, getting the task anyway, or
left out.

=head2 FILES

- files.sync :: Takes optional C<dry_run>. Syncs the static files and
templates from C<files_dir>, then its job templates and crons. Returns
C<added>, C<changed>, C<removed>, and C<errors>, see
L<Monitoring::Sneck::DangerNoodle::ManagedFiles/sync>, and C<templates>
and C<crons>, see L<Monitoring::Sneck::DangerNoodle::RepoJobs/sync>.

- files.list :: Returns C<rows>, the synced sources, without their
content. See L<Monitoring::Sneck::DangerNoodle::ManagedFiles/list>.

- files.show :: Takes C<name>, such as C<templates/nginx/nginx.conf.tt>.
Returns C<row>, with C<content>, base64.

- files.render :: Takes C<template>, a name under C<templates>, and
C<name>, an instance's full name. Returns C<content>, the template
rendered for it, as text. Needs files.list, and cmdb.list covering the
instance.

=head2 SECRETS

- secret.list :: Returns C<rows>, without values, each with C<has_value>.

- secret.show :: Takes C<name>. Returns C<row>.

- secret.create :: Takes C<name>, C<value_base64>, the value base64
encoded, and optional C<description> and C<slugs>, C<groups>, and
C<instances> patterns limiting where it may be used. Returns C<row>.

- secret.edit :: Takes C<name>, and any of C<new_name>, C<description>,
the patterns, and C<value_base64>, replacing the value. Returns C<row>, and
C<signed_crons>, the names of signed crons using it that need signing
again, as the value they pinned changed.

- secret.delete :: Takes C<name>.

- secret.history :: Takes C<name> or C<id>. Returns C<rows>. Values are
never in the history.

Jobs naming secrets in C<secret_env> or C<secret_files> also need the
secret.use permission covering every instance. See
L<Monitoring::Sneck::DangerNoodle::Secrets>.

=head1 METHODS

=head2 new

- dn :: A L<Monitoring::Sneck::DangerNoodle> object.

=cut

sub new {
	my ( $class, %opts ) = @_;

	if ( !defined( $opts{dn} ) ) {
		die('"dn" not specified');
	}

	my $self = { dn => $opts{dn} };
	bless $self;

	return $self;
} ## end sub new

=head2 run

Migrates the database, starts the server, sweeper, cron timer, and
daily pruning, and runs until sent TERM or INT. See
L<Monitoring::Sneck::DangerNoodle::Prune>.

=cut

sub run {
	my ($self) = @_;

	my $config = $self->{dn}->config;
	if ( $config->{syslog_logs} ) {
		$LOG_SYSLOG{ident}    = $config->{syslog_ident};
		$LOG_SYSLOG{facility} = $config->{syslog_facility};
	}

	my $version = $self->{dn}->migrate;
	_log( 'database at migration version ' . $version, 'notice' );
	_log( $_, 'warning' ) foreach @{ $self->{dn}->config_warnings };

	$self->{schema}    = $self->{dn}->schema;
	$self->{audit}     = Monitoring::Sneck::DangerNoodle::Audit->new( config => $config, process => 'daemon' );
	$self->{jobs}      = Monitoring::Sneck::DangerNoodle::Jobs->new( schema => $self->{schema}, config => $config );
	$self->{templates} = Monitoring::Sneck::DangerNoodle::Templates->new(
		schema => $self->{schema},
		config => $config,
		jobs   => $self->{jobs},
	);
	$self->{secrets} = Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $self->{schema}, config => $config );
	$self->{keys}    = Monitoring::Sneck::DangerNoodle::Keys->new( schema => $self->{schema}, config => $config );
	$self->{cron}    = Monitoring::Sneck::DangerNoodle::Cron->new(
		schema    => $self->{schema},
		config    => $config,
		jobs      => $self->{jobs},
		templates => $self->{templates},
	);
	$self->{waivers}
		= Monitoring::Sneck::DangerNoodle::Waivers->new( schema => $self->{schema}, jobs => $self->{jobs} );
	$self->{vuln_exceptions}
		= Monitoring::Sneck::DangerNoodle::VulnExceptions->new( schema => $self->{schema}, jobs => $self->{jobs} );
	$self->{sneck} = Monitoring::Sneck::DangerNoodle::Sneck->new( schema => $self->{schema}, jobs => $self->{jobs} );
	$self->{prune} = Monitoring::Sneck::DangerNoodle::Prune->new( dn     => $self->{dn} );
	$self->{agent_builds}
		= Monitoring::Sneck::DangerNoodle::AgentBuilds->new( schema => $self->{schema}, config => $config );
	$self->{cmdb} = Monitoring::Sneck::DangerNoodle::CMDB->new(
		schema => $self->{schema},
		config => $config,
		jobs   => $self->{jobs}
	);
	$self->{files} = Monitoring::Sneck::DangerNoodle::ManagedFiles->new( schema => $self->{schema}, config => $config );
	$self->{repo_jobs} = Monitoring::Sneck::DangerNoodle::RepoJobs->new(
		schema    => $self->{schema},
		jobs      => $self->{jobs},
		templates => $self->{templates},
		cron      => $self->{cron},
		config    => $config,
	);
	$self->{export} = Monitoring::Sneck::DangerNoodle::Export->new(
		schema          => $self->{schema},
		templates       => $self->{templates},
		cron            => $self->{cron},
		waivers         => $self->{waivers},
		vuln_exceptions => $self->{vuln_exceptions},
		secrets         => $self->{secrets},
	);

	my %commands;
	foreach my $command ( sort( keys( %{ $self->commands } ) ) ) {
		my $handler = $self->commands->{$command};
		$commands{$command} = sub {
			my ( $server, $request, $ctx ) = @_;
			return $self->_dispatch( $handler, $request, $ctx );
		};
	}

	# The socket dir needs to be reachable by CLI users, hence 0755.
	my $socket_dir = dirname( $config->{socket} );
	if ( !-d $socket_dir ) {
		eval { make_path( $socket_dir, { mode => oct('0755') } ); };
		if ( !-d $socket_dir ) {
			die( 'failed to create the socket dir "' . $socket_dir . '": ' . ( $EVAL_ERROR || $OS_ERROR ) );
		}
	}

	$self->{server} = POE::Component::Server::JSONUnix->spawn(
		socket_path   => $config->{socket},
		socket_mode   => oct( $config->{socket_mode} ),
		auth_required => 1,
		auth_method   => 'peercred',
		commands      => \%commands,
		on_error      => sub {
			my ( $operation, $errnum, $errstr ) = @_;
			_log( 'socket ' . $operation . ' error: ' . $errstr, 'err' );
		},
	);
	_log( 'listening on ' . $config->{socket}, 'notice' );

	POE::Session->create(
		inline_states => {
			_start => sub {
				$self->{health}{started} = time;
				$_[KERNEL]->alias_set('dangernoodle_sweeper');
				$_[KERNEL]->sig( TERM => 'shutdown' );
				$_[KERNEL]->sig( INT  => 'shutdown' );
				$_[KERNEL]->delay( sweep => 1 );
				$_[KERNEL]->delay( cron  => 1 );
				$_[KERNEL]->delay( prune => 60 );
				my $abandoned = eval { $self->{agent_builds}->abandon };
				_log( 'failed ' . $abandoned . ' agent build(s) left building when the daemon stopped', 'notice' )
					if $abandoned;
				my $has_sync_dir = 0;

				if ( $config->{cmdb_dir} ne '' || $config->{files_dir} ne '' ) {
					$has_sync_dir = 1;
				}
				if ( $config->{cmdb_sync_interval} && $has_sync_dir ) {
					$_[KERNEL]->delay( cmdb => 30 );
				}
			},
			prune => sub {
				my $pruned       = $self->{prune}->run;
				my $prune_errors = $pruned->{errors} // {};
				foreach my $type ( sort( keys( %{$prune_errors} ) ) ) {
					_log( 'prune of ' . $type . ' failed: ' . $prune_errors->{$type}, 'err' );
				}
				my @removed;
				foreach my $type ( sort( keys( %{$pruned} ) ) ) {
					next if $type eq 'errors';
					next if !$pruned->{$type};
					push( @removed, $type . '=' . $pruned->{$type} );
				}
				_log( 'pruned: ' . join( ' ', @removed ) ) if defined( $removed[0] );
				my $prune_ok = %{$prune_errors} ? 0 : 1;
				$self->_ran( 'prune', $prune_ok );
				$_[KERNEL]->delay( prune => 86400 );
			},
			cmdb => sub {
				my $ok = 1;
				if ( $config->{cmdb_dir} ne '' ) {
					my $report = eval { $self->{cmdb}->sync( who => 'cmdb-sync' ) };
					$self->_cmdb_synced($report) if defined($report);
					if ($EVAL_ERROR) {
						_log( 'CMDB sync failed: ' . $EVAL_ERROR, 'err' );
						$ok = 0;
					} else {
						my @changed;
						foreach my $change_type (qw(added changed removed errors)) {
							my $change_count = scalar( @{ $report->{$change_type} } );
							next if !$change_count;
							push( @changed, $change_type . '=' . $change_count );
						}
						_log( 'CMDB sync: ' . join( ' ', @changed ) ) if defined( $changed[0] );
						foreach my $sync_error ( @{ $report->{errors} } ) {
							_log( 'CMDB sync error for ' . $sync_error->{system} . ': ' . $sync_error->{error},
								'err' );
						}
						$ok = 0 if @{ $report->{errors} };
					} ## end else [ if ($EVAL_ERROR) ]
				} ## end if ( $config->{cmdb_dir} ne '' )
				# files_dir is synced along with the CMDB.
				if ( $config->{files_dir} ne '' ) {
					my $report = eval { $self->_sync_files( who => 'files-sync' ) };
					if ($EVAL_ERROR) {
						_log( 'files sync failed: ' . $EVAL_ERROR, 'err' );
						$ok = 0;
					} else {
						foreach my $part (
							[ 'files',     $report ],
							[ 'templates', $report->{templates} ],
							[ 'crons',     $report->{crons} ]
							)
						{
							my ( $what, $part_report ) = @{$part};
							my @changed;
							foreach
								my $change_type (qw(added changed overwritten removed errors signed signature_errors))
							{
								next if !defined( $part_report->{$change_type} );
								my $change_count = scalar( @{ $part_report->{$change_type} } );
								next if !$change_count;
								push( @changed, $change_type . '=' . $change_count );
							}
							_log( $what . ' sync: ' . join( ' ', @changed ) ) if defined( $changed[0] );
							my @sync_errors = @{ $part_report->{errors} };
							if ( defined( $part_report->{signature_errors} ) ) {
								push( @sync_errors, @{ $part_report->{signature_errors} } );
							}
							foreach my $sync_error (@sync_errors) {
								_log(
									$what . ' sync error for ' . $sync_error->{name} . ': ' . $sync_error->{error},
									'err'
								);
							}
							$ok = 0 if @{ $part_report->{errors} };
						} ## end foreach my $part ( [ 'files', $report ], [ 'templates'...])
					} ## end else [ if ($EVAL_ERROR) ]
				} ## end if ( $config->{files_dir} ne '' )
				$self->_ran( 'cmdb', $ok );
				$_[KERNEL]->delay( cmdb => $config->{cmdb_sync_interval} );
			},
			agent_build_start   => sub { $self->_agent_build_spawn( $_[KERNEL], $_[ARG0] ); },
			agent_build_stdout  => sub { $self->{agent_build}{stdout} .= $_[ARG0] . "\n"; },
			agent_build_stderr  => sub { $self->{agent_build}{stderr} .= $_[ARG0] . "\n"; },
			agent_build_close   => sub { $self->{agent_build}{closed} = 1; $self->_agent_build_done( $_[KERNEL] ); },
			agent_build_exit    => sub { $self->_agent_build_exited( $_[KERNEL], $_[ARG2] ); },
			agent_build_timeout => sub {
				my $build = $self->{agent_build};
				return if !defined($build);
				$build->{error} = 'timed out after ' . $config->{agent_build_timeout} . ' seconds';
				$build->{wheel}->kill('KILL');
			},
			sweep => sub {
				# Before the sweep, so stages held for verifying see it.
				my $verified     = eval { $self->verify_tasks };
				my $verify_error = $EVAL_ERROR;
				if ($verify_error) {
					_log( 'verifying tasks failed: ' . $verify_error, 'err' );
				} elsif ($verified) {
					_log( 'verified ' . $verified . ' task(s)' );
				}
				my $swept        = eval { $self->{jobs}->sweep };
				my $sweep_error  = $EVAL_ERROR;
				my $expired      = eval { $self->{sneck}->expire_waivers };
				my $waiver_error = $EVAL_ERROR;
				if ($waiver_error) {
					_log( 'waiver expiry failed: ' . $waiver_error, 'err' );
				} elsif ($expired) {
					_log( 'waivers expired for ' . $expired . ' compliance result(s)' );
				}
				if ($sweep_error) {
					_log( 'sweep failed: ' . $sweep_error, 'err' );
				} else {
					my @changed;
					foreach my $sweep_type ( sort( keys( %{$swept} ) ) ) {
						next if !$swept->{$sweep_type};
						push( @changed, $sweep_type . '=' . $swept->{$sweep_type} );
					}
					_log( 'sweep: ' . join( ' ', @changed ) ) if defined( $changed[0] );
				}
				$self->_ran( 'sweep', !$sweep_error && !$waiver_error && !$verify_error );
				$_[KERNEL]->delay( sweep => $config->{sweep_interval} );
			},
			cron => sub {
				my $fired = eval { $self->{cron}->fire_due };
				$self->_ran( 'cron', !$EVAL_ERROR );
				if ($EVAL_ERROR) {
					_log( 'cron failed: ' . $EVAL_ERROR, 'err' );
				} else {
					foreach my $result ( @{$fired} ) {
						_log( 'cron ' . $result->{name} . ': ' . $result->{status} );
					}
				}
				# Fire a second after the start of each minute.
				my $seconds_to_next_minute = 60 - ( time % 60 );
				$_[KERNEL]->delay( cron => $seconds_to_next_minute + 1 );
			},
			shutdown => sub {
				_log( 'shutting down', 'notice' );
				$_[KERNEL]->delay('sweep');
				$_[KERNEL]->delay('cron');
				$_[KERNEL]->delay('prune');
				$_[KERNEL]->delay('cmdb');
				$_[KERNEL]->alias_remove('dangernoodle_sweeper');
				$self->{server}->shutdown;
				$_[KERNEL]->sig_handled;
			},
		},
	);

	POE::Kernel->run;

	return;
} ## end sub run

=head2 verify_tasks

Verifies the config tasks waiting to be, those whose C<verify> is
C<pending>, see VERIFYING in L<Monitoring::Sneck::DangerNoodle::Jobs>.
A task whose instance has sent no inventory since its pickup is left
pending, until C<$VERIFY_WAIT> seconds after it ended, when it is
unknown. Called by the sweeper. Returns how many were verified.

    my $count = $dn_daemon->verify_tasks;

=cut

sub verify_tasks {
	my ($self) = @_;

	my $schema  = $self->{schema};
	my $pending = $schema->storage->dbh_do(
		sub {
			my ( $storage, $dbh ) = @_;
			return $dbh->selectall_arrayref(
				q{SELECT t.id, t.instance_id,
					coalesce( s.collected_at >= t.pickup_time, false ) AS fresh,
					coalesce( t.notify_time, t.end_time, t.mtime ) < now() - make_interval( secs => ? ) AS expired
				FROM tasks t LEFT JOIN invarea_system s ON s.instance_id = t.instance_id
				WHERE t.verify = 'pending' ORDER BY t.id LIMIT 500},
				{ Slice => {} }, $Monitoring::Sneck::DangerNoodle::Jobs::VERIFY_WAIT
			);
		}
	);

	my $count = 0;
	foreach my $found ( @{$pending} ) {
		next if !$found->{fresh} && !$found->{expired} && defined( $found->{instance_id} );
		my $task = $schema->resultset('Task')->find( { id => $found->{id} }, { prefetch => 'job' } );
		next if !defined($task);
		my ( $verify, $detail ) = $self->_verify_task( $task, $found->{fresh} );
		$schema->txn_by(
			'sweeper',
			sub {
				# A resultset update does not deflate, so the JSON is made here.
				$schema->resultset('Task')->search( { id => $task->id, verify => 'pending' } )->update(
					{
						verify        => $verify,
						verify_detail => JSON->new->canonical(1)->encode($detail),
						verify_time   => \'now()'
					}
				);
			}
		);
		$count++;
	} ## end foreach my $found ( @{$pending} )

	return $count;
} ## end sub verify_tasks

# _has_drift
#
# Tells if a instance's drift for the vars given is not all ok, for jobs
# targeting by drift, see TARGETING BY DRIFT in
# Monitoring::Sneck::DangerNoodle::Jobs. Unknown counts, as does a instance
# with no CMDB system, left to the job's CMDB checks.
#
# Args...
#   - id :: The instance ID.
#   - vars :: Array ref of var names, such as [ 'packages' ].
#
# Returns 1 or 0.
#
# Example...
#   my $needs_it = $self->_has_drift( 4, ['packages'] );
sub _has_drift {
	my ( $self, $id, $vars ) = @_;

	my $system = $self->{schema}->resultset('CmdbSystem')->search( { instance_id => $id } )->first;
	return 1 if !defined($system);
	my @rows = $self->_instance_drift_rows( $id, $system->vars, only => $vars );

	return ( grep { $_->{status} ne 'ok' && $_->{status} ne 'pending' } @rows ) ? 1 : 0;
}

# Drift row kinds a run of a config job does not act on, as they are
# the far side of a link, so a preview leaves them out.
my %PREVIEW_SKIPS = ( network_cabling => 1, network_vlan => 1 );

# Drift row kinds whose change can cut a host off or keep it from
# booting, flagged risky in a preview.
my $RISKY_KINDS = qr/\A(?:network_|boot_|bmc_|sysctl\z|module\z|mount\z|swap\z|zfs\z)/;

# _sync_preview
#
# Works out what a dry run sync's changes would do, from the drift of
# each changed system's instance with its old vars and its new: the
# rows a run would now act on, those drifted under the new vars but not
# so under the old, and the managed files that would render differently.
#
# Args...
#   - acl :: The caller's ACL, instances it may not cmdb.list being
#     counted, not shown.
#   - changes :: Array ref of vars_changes from
#     Monitoring::Sneck::DangerNoodle::CMDB::sync.
#
# Returns a hash ref of hosts, a array ref of hash refs of full_name,
# system, would, a array ref of drift rows with risky, 1 or 0,
# unmanaged, how many rows the new vars no longer have, and rerender,
# the paths of managed files that would change, and then hidden, the
# hosts not shown, would_kinds, a hash ref of kind to count, and risky,
# a count.
#
# Example...
#   my $preview = $self->_sync_preview( $acl, $report->{vars_changes} );
#   # { hosts => [ { full_name => 'www:web:web-01', system => 'web-01', would => [ ... ], unmanaged => 0, rerender => ['/etc/motd'] } ],
#   #   hidden => 0, would_kinds => { package => 2 }, risky => 0 }
sub _sync_preview {
	my ( $self, $acl, $changes ) = @_;

	my $targets = $self->_instance_targets;
	my %preview = ( hosts => [], hidden => 0, would_kinds => {}, risky => 0 );
	foreach my $change ( @{$changes} ) {
		my $id     = $change->{instance_id};
		my $target = $targets->{$id};
		next if !defined($target);
		if ( !$acl->allowed( 'cmdb.list', $target ) ) {
			$preview{hidden}++;
			next;
		}
		my $key = sub { return $_[0]{kind} . '|' . $_[0]{name} };
		my %old = map { $key->($_) => $_ } $self->_instance_drift_rows( $id, $change->{old} // {} );
		my %new = map { $key->($_) => $_ } $self->_instance_drift_rows( $id, $change->{new} // {} );
		my @would;
		foreach my $row_key ( sort( keys(%new) ) ) {
			my $row = $new{$row_key};
			next if $row->{status} ne 'drift' || $PREVIEW_SKIPS{ $row->{kind} };
			my $before = $old{$row_key};
			next
				if defined($before)
				&& $before->{status} eq 'drift'
				&& ( $before->{wanted} // '' ) eq ( $row->{wanted} // '' );
			my $risky = $row->{kind} =~ $RISKY_KINDS ? 1 : 0;
			push( @would, { %{$row}, risky => $risky } );
			$preview{would_kinds}{ $row->{kind} }++;
			$preview{risky} += $risky;
		} ## end foreach my $row_key ( sort( keys(%new) ) )
		my $unmanaged = grep { !exists( $new{$_} ) } keys(%old);
		my @rerender  = $self->_preview_rerender( $id, $change->{old}, $change->{new} );
		next if !@would && !$unmanaged && !@rerender;
		push(
			@{ $preview{hosts} },
			{
				full_name => $target->{full_name},
				system    => $change->{system},
				would     => \@would,
				unmanaged => $unmanaged,
				rerender  => \@rerender
			}
		);
	} ## end foreach my $change ( @{$changes} )
	@{ $preview{hosts} } = sort { $a->{full_name} cmp $b->{full_name} } @{ $preview{hosts} };

	return \%preview;
} ## end sub _sync_preview

# _preview_rerender
#
# Finds the managed files of a instance that would render differently,
# or come or go, with its new vars than its old, as templates see every
# var.
#
# Args...
#   - id :: The instance ID.
#   - old, new :: Its vars before and after, either undef for none.
#
# Returns a sorted list of paths, a path not building either way being
# left out. A side that fails to build counts as no files.
#
# Example...
#   my @paths = $self->_preview_rerender( 4, $old_vars, $new_vars );    # ( '/etc/nginx/nginx.conf' )
sub _preview_rerender {
	my ( $self, $id, $old, $new ) = @_;

	my $instance = $self->{files}->instance_vars($id);
	my $digests  = sub {
		my ($vars) = @_;
		return {} if ref($vars) ne 'HASH' || ref( $vars->{files} ) ne 'HASH' || !%{ $vars->{files} };
		my $deploy = eval { $self->{files}->build_deploy( vars => $vars, instance => $instance ) };
		return {} if !defined($deploy);
		return { map { $_->{path} => ( $_->{sha256} // $_->{state} // '' ) } @{ $deploy->{files} } };
	};
	my $before = $digests->($old);
	my $after  = $digests->($new);
	my %paths  = map { $_ => 1 } keys( %{$before} ), keys( %{$after} );

	return sort grep { ( $before->{$_} // '' ) ne ( $after->{$_} // '' ) } keys(%paths);
} ## end sub _preview_rerender

# _verify_task
#
# Works out how a config task verifies, from the drift of the vars it set
# up, see VERIFYING in Monitoring::Sneck::DangerNoodle::Jobs.
#
# Args...
#   - task :: The Task row, with its job.
#   - fresh :: 1 if its instance has inventory newer than its pickup.
#
# Returns a list of the verify state, verified, drifted, or unknown, and
# a array ref of the drift rows that were not ok, hash refs of kind,
# name, status, and why, at most 50, or of one saying why it is unknown.
#
# Example...
#   my ( $verify, $detail ) = $self->_verify_task( $task, 1 );
#   # ( 'drifted', [ { kind => 'package', name => 'curl', status => 'drift', why => 'not installed' } ] )
sub _verify_task {
	my ( $self, $task, $fresh ) = @_;

	my $why = sub { return ( 'unknown', [ { kind => '', name => '', status => 'unknown', why => $_[0] } ] ) };
	return $why->('its instance is gone')       if !defined( $task->instance_id );
	return $why->('no inventory came after it') if !$fresh;
	my $system = $self->{schema}->resultset('CmdbSystem')->search( { instance_id => $task->instance_id } )->first;
	return $why->('its instance has no CMDB system') if !defined($system);

	my @vars = Monitoring::Sneck::DangerNoodle::Jobs::verify_vars( $task->job->job_type, $task->job->job_details );
	my @rows = grep { $_->{status} ne 'ok' && $_->{status} ne 'pending' }
		$self->_instance_drift_rows( $task->instance_id, $system->vars, only => \@vars );
	my @detail = map { { kind => $_->{kind}, name => $_->{name}, status => $_->{status}, why => $_->{why} } } @rows;
	splice( @detail, 50 ) if @detail > 50;
	return ( 'drifted', \@detail ) if grep { $_->{status} eq 'drift' } @rows;
	return ( 'unknown', \@detail ) if @rows;

	return ( 'verified', [] );
} ## end sub _verify_task

=head2 commands

Returns a hash ref of command names to what handles each, a method
name, or an array ref of a method name and the args it is called with
after the call hash ref.

=cut

sub commands {
	return {
		'whoami'                 => 'cmd_whoami',
		'permissions'            => 'cmd_permissions',
		'slug.list'              => [ '_named_list',    'Slug' ],
		'slug.show'              => [ '_named_show',    'Slug' ],
		'slug.create'            => [ '_named_create',  'Slug' ],
		'slug.edit'              => [ '_named_edit',    'Slug' ],
		'slug.delete'            => [ '_named_delete',  'Slug' ],
		'slug.history'           => [ '_named_history', 'Slug' ],
		'group.list'             => [ '_named_list',    'Group' ],
		'group.show'             => [ '_named_show',    'Group' ],
		'group.create'           => [ '_named_create',  'Group' ],
		'group.edit'             => [ '_named_edit',    'Group' ],
		'group.delete'           => [ '_named_delete',  'Group' ],
		'group.history'          => [ '_named_history', 'Group' ],
		'instance.list'          => 'cmd_instance_list',
		'instance.show'          => 'cmd_instance_show',
		'instance.dependents'    => 'cmd_instance_dependents',
		'instance.edit'          => 'cmd_instance_edit',
		'instance.move'          => 'cmd_instance_move',
		'instance.pause'         => 'cmd_instance_pause',
		'instance.resume'        => 'cmd_instance_resume',
		'instance.delete'        => 'cmd_instance_delete',
		'instance.history'       => 'cmd_instance_history',
		'job.list'               => 'cmd_job_list',
		'job.show'               => 'cmd_job_show',
		'job.correlate'          => 'cmd_job_correlate',
		'job.create'             => 'cmd_job_create',
		'job.cancel'             => 'cmd_job_cancel',
		'job.rerun'              => 'cmd_job_rerun',
		'job.release'            => 'cmd_job_release',
		'job.sign'               => 'cmd_job_sign',
		'job.cmdb'               => 'cmd_job_cmdb',
		'job.keyring_diff'       => 'cmd_job_keyring_diff',
		'job.results'            => 'cmd_job_results',
		'job.history'            => 'cmd_job_history',
		'task.list'              => 'cmd_task_list',
		'task.show'              => 'cmd_task_show',
		'task.history'           => 'cmd_task_history',
		'task.output'            => 'cmd_task_output',
		'acl.list'               => 'cmd_acl_list',
		'acl.show'               => 'cmd_acl_show',
		'acl.create'             => 'cmd_acl_create',
		'acl.edit'               => 'cmd_acl_edit',
		'acl.delete'             => 'cmd_acl_delete',
		'acl.history'            => 'cmd_acl_history',
		'regkey.list'            => 'cmd_regkey_list',
		'regkey.show'            => 'cmd_regkey_show',
		'regkey.create'          => 'cmd_regkey_create',
		'regkey.edit'            => 'cmd_regkey_edit',
		'regkey.delete'          => 'cmd_regkey_delete',
		'regkey.history'         => 'cmd_regkey_history',
		'inventory.show'         => 'cmd_inventory_show',
		'inventory.list'         => 'cmd_inventory_list',
		'inventory.find'         => 'cmd_inventory_find',
		'inventory.locate'       => 'cmd_inventory_locate',
		'inventory.unmanaged'    => 'cmd_inventory_unmanaged',
		'inventory.dhcp_check'   => 'cmd_inventory_dhcp_check',
		'inventory.history'      => 'cmd_inventory_history',
		'inventory.health'       => 'cmd_inventory_health',
		'inventory.clones'       => 'cmd_inventory_clones',
		'inventory.names'        => 'cmd_inventory_names',
		'inventory.tables'        => 'cmd_inventory_tables',
		'inventory.tables_create' => 'cmd_inventory_tables_create',
		'inventory.tables_update' => 'cmd_inventory_tables_update',
		'inventory.tables_drop'   => 'cmd_inventory_tables_drop',
		'cron.list'              => 'cmd_cron_list',
		'cron.show'              => 'cmd_cron_show',
		'cron.create'            => 'cmd_cron_create',
		'cron.edit'              => 'cmd_cron_edit',
		'cron.delete'            => 'cmd_cron_delete',
		'cron.history'           => 'cmd_cron_history',
		'cron.next'              => 'cmd_cron_next',
		'cron.payload'           => 'cmd_cron_payload',
		'cron.sign'              => 'cmd_cron_sign',
		'template.payload'       => 'cmd_template_payload',
		'template.sign'          => 'cmd_template_sign',
		'template.list'          => 'cmd_template_list',
		'template.show'          => 'cmd_template_show',
		'template.create'        => 'cmd_template_create',
		'template.edit'          => 'cmd_template_edit',
		'template.delete'        => 'cmd_template_delete',
		'template.history'       => 'cmd_template_history',
		'sneck.list'             => 'cmd_sneck_list',
		'sneck.show'             => 'cmd_sneck_show',
		'sneck.failing'          => 'cmd_sneck_failing',
		'sneck.history'          => 'cmd_sneck_history',
		'compliance.summary'     => 'cmd_compliance_summary',
		'compliance.list'        => 'cmd_compliance_list',
		'compliance.show'        => 'cmd_compliance_show',
		'compliance.failing'     => 'cmd_compliance_failing',
		'compliance.control'     => 'cmd_compliance_control',
		'compliance.waived'      => 'cmd_compliance_waived',
		'compliance.history'     => 'cmd_compliance_history',
		'compliance.scores'      => 'cmd_compliance_scores',
		'waiver.list'            => 'cmd_waiver_list',
		'waiver.show'            => 'cmd_waiver_show',
		'waiver.create'          => 'cmd_waiver_create',
		'waiver.edit'            => 'cmd_waiver_edit',
		'waiver.delete'          => 'cmd_waiver_delete',
		'waiver.history'         => 'cmd_waiver_history',
		'vuln_exception.list'    => 'cmd_vuln_exception_list',
		'vuln_exception.show'    => 'cmd_vuln_exception_show',
		'vuln_exception.create'  => 'cmd_vuln_exception_create',
		'vuln_exception.edit'    => 'cmd_vuln_exception_edit',
		'vuln_exception.delete'  => 'cmd_vuln_exception_delete',
		'vuln_exception.history' => 'cmd_vuln_exception_history',
		'key.list'               => 'cmd_key_list',
		'key.challenge'          => 'cmd_key_challenge',
		'key.add'                => 'cmd_key_add',
		'key.remove'             => 'cmd_key_remove',
		'key.history'            => 'cmd_key_history',
		'key.export'             => 'cmd_key_export',
		'secret.list'            => 'cmd_secret_list',
		'secret.show'            => 'cmd_secret_show',
		'secret.create'          => 'cmd_secret_create',
		'secret.edit'            => 'cmd_secret_edit',
		'secret.delete'          => 'cmd_secret_delete',
		'secret.history'         => 'cmd_secret_history',
		'secret.where'           => 'cmd_secret_where',
		'extend'                 => 'cmd_extend',
		'config.export'          => 'cmd_config_export',
		'cmdb.sync'              => 'cmd_cmdb_sync',
		'package.list'           => 'cmd_package_list',
		'package.summary'        => 'cmd_package_summary',
		'package.export'         => 'cmd_package_export',
		'vuln.list'              => 'cmd_vuln_list',
		'vuln.summary'           => 'cmd_vuln_summary',
		'vuln.mttr'              => 'cmd_vuln_mttr',
		'trust.list'             => 'cmd_trust_list',
		'trust.summary'          => 'cmd_trust_summary',
		'evidence.create'        => 'cmd_evidence_create',
		'evidence.list'          => 'cmd_evidence_list',
		'evidence.show'          => 'cmd_evidence_show',
		'evidence.get'           => 'cmd_evidence_get',
		'evidence.sign'          => 'cmd_evidence_sign',
		'evidence.verify'        => 'cmd_evidence_verify',
		'vuln.fix'               => 'cmd_vuln_fix',
		'cmdb.list'              => 'cmd_cmdb_list',
		'cmdb.show'              => 'cmd_cmdb_show',
		'cmdb.drift'             => 'cmd_cmdb_drift',
		'cmdb.coverage'          => 'cmd_cmdb_coverage',
		'cmdb.capture'           => 'cmd_cmdb_capture',
		'files.sync'             => 'cmd_files_sync',
		'files.list'             => 'cmd_files_list',
		'files.show'             => 'cmd_files_show',
		'files.render'           => 'cmd_files_render',
		'config.import'          => 'cmd_config_import',
		'agent_build.create'     => 'cmd_agent_build_create',
		'agent_build.list'       => 'cmd_agent_build_list',
		'agent_build.show'       => 'cmd_agent_build_show',
		'agent_build.remove'     => 'cmd_agent_build_remove',
	};
} ## end sub commands

# _dispatch
#
# Runs a command method for a authenticated client. Builds the ACL object
# for the user, calls the method, and turns errors into clean messages.
#
# Args...
#   - handler :: The method name, such as 'cmd_whoami', or an array ref
#     of the method name and the args it takes after the call hash ref,
#     as in commands.
#   - request :: The decoded JSONUnix request hash ref. args are in
#     $request->{args}.
#   - ctx :: The JSONUnix context object for the client.
#
# Returns whatever the method returns, a hash ref. Dies with a message
# stripped of file and line info on error, which JSONUnix sends as a
# error response.
#
# Example...
#   $self->_dispatch( 'cmd_whoami', { command => 'whoami' }, $ctx );
#   # { user => 'jdoe', uid => 1001, groups => [ 'jdoe', 'ops' ], admin => 0 }
sub _dispatch {
	my ( $self, $handler, $request, $ctx ) = @_;

	my ( $method, @handler_args ) = ref($handler) eq 'ARRAY' ? @{$handler} : ($handler);
	my $args = $request->{args} // {};
	if ( ref($args) ne 'HASH' ) {
		die("args must be a hash\n");
	}

	my $config = $self->{dn}->config;
	my $acl    = Monitoring::Sneck::DangerNoodle::ACL->new(
		schema       => $self->{schema},
		user         => $ctx->username // $ctx->uid,
		uid          => $ctx->uid,
		groups       => $ctx->groups,
		admin_users  => $config->{admin_users},
		admin_groups => $config->{admin_groups},
	);

	my %call = (
		args => $args,
		acl  => $acl,
		ctx  => $ctx,
		who  => 'nss:' . ( $ctx->username // $ctx->uid ),
	);

	# Area sections given or changed a table of their own since the last
	# request, see Monitoring::Sneck::DangerNoodle::Sections.
	my $result = eval {
		Monitoring::Sneck::DangerNoodle::Sections::refresh( $self->{schema} );
		$self->$method( \%call, @handler_args );
	};
	if ($EVAL_ERROR) {
		my $error = $EVAL_ERROR;
		if ( ref($error) ) {
			$error = "$error";
		}
		$error =~ s/\A.*?DBD::Pg::st execute failed: //s;
		$error =~ s/\ at\ \S+\ line\ \d+\.?\n?\z//;
		$error =~ s/\n+\z//;
		_log( ( $ctx->username // $ctx->uid ) . ' ' . $request->{command} . ' failed: ' . $error, 'notice' );
		$self->_audit_command( $request->{command}, \%call, undef, $error );
		die( $error . "\n" );
	} ## end if ($EVAL_ERROR)
	$self->_audit_command( $request->{command}, \%call, $result, undef );

	return $result;
} ## end sub _dispatch

# Commands that only look, but at things worth knowing who looked at.
my %AUDIT_READS = (
	'task.output'   => 1,
	'job.results'   => 1,
	'cmdb.show'     => 1,
	'config.export' => 1,
	'evidence.get'  => 1,
);

# Args worth recording, never values or job details.
my @AUDIT_ARGS = (
	qw(name new_name id permission job_type template cron type which reason until failed replace types dry_run links),
	@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS, 'var_targets', 'inventory_targets'
);

# _audit_command
#
# Sends a command to the audit log, if it changed something, read
# something sensitive, or was refused. Dry runs and plain lookups are
# left out.
#
# Args...
#   - command :: The command name, such as 'job.create'.
#   - call :: The call hash ref.
#   - result :: The hash ref the command returned, or undef if it failed.
#   - error :: The error, or undef if it worked.
#
# Returns nothing.
#
# Example...
#   $self->_audit_command( 'job.cancel', $call, { canceled => 3 }, undef );
sub _audit_command {
	my ( $self, $command, $call, $result, $error ) = @_;

	return if !defined( $self->{audit} );
	my $denied = ( defined($error) && $error =~ /\Apermission denied/ ) ? 1 : 0;
	my $lookup = 0;
	if ( $command =~ /\.(?:list|show|history|summary|next)\z/ ) {
		$lookup = 1;
	} elsif ( $command =~ /\A(?:whoami|permissions|extend)\z/ ) {
		$lookup = 1;
	}
	if ( $lookup && !$denied ) {
		return if !$AUDIT_READS{$command};
	}
	if ( !defined($error) && ref($result) eq 'HASH' ) {
		return if $result->{dry_run};
	}

	my $args  = $call->{args};
	my %entry = (
		event  => $command,
		who    => $call->{who},
		uid    => $call->{ctx}->uid,
		ok     => 1,
		denied => undef,
		error  => $error,
	);
	if ($denied) {
		$entry{denied} = $denied;
	}
	if ( defined($error) ) {
		$entry{ok} = 0;
	}
	# Sensitive reads are notice, so they stand out from routine changes.
	# Denied ones are left to Audit, which makes them warning.
	if ( $AUDIT_READS{$command} && !$denied ) {
		$entry{priority} = 'notice';
	}

	foreach my $key (@AUDIT_ARGS) {
		my $value = $args->{$key};
		next if !defined($value);
		my $value_type = ref($value);
		if ( $value_type ne '' ) {
			my $is_container = ( $value_type eq 'ARRAY' || $value_type eq 'HASH' ) ? 1 : 0;
			next if !$is_container && !JSON::is_bool($value);
		}
		$entry{"arg_$key"} = $value;
	} ## end foreach my $key (@AUDIT_ARGS)
	if ( ref($result) eq 'HASH' ) {
		$entry{row_id}    = $result->{row}{id}              if ref( $result->{row} ) eq 'HASH';
		$entry{tasks}     = scalar( @{ $result->{tasks} } ) if ref( $result->{tasks} ) eq 'ARRAY';
		$entry{instances} = $result->{instances}            if ref( $result->{instances} ) eq 'ARRAY';
		if ( defined( $result->{deleted} ) && !ref( $result->{deleted} ) ) {
			$entry{deleted} = $result->{deleted};
		}
		# Each evidence document and its hash, so the audit log vouches for it.
		$entry{evidence} = $result->{evidence} if ref( $result->{evidence} ) eq 'ARRAY';
	} ## end if ( ref($result) eq 'HASH' )
	$self->{audit}->log(%entry);

	return;
} ## end sub _audit_command

# _log
#
# Logs a line, to syslog as syslog_ident if syslog_logs is on, and to
# STDERR, timestamped, if syslog_logs is off or STDERR is a terminal, so
# running it by hand still shows it without doubling what daemon(8) or
# systemd pass on.
#
# Args...
#   - message :: The text to log.
#   - priority :: Optional syslog priority, such as err or notice.
#     Default :: info
#
# Returns nothing.
#
# Example...
#   _log( 'listening on /var/run/dangernoodle/dangernoodle.sock', 'notice' );
#   # 2026-10-21T13:00:00 listening on /var/run/dangernoodle/dangernoodle.sock
sub _log {
	my ( $message, $priority ) = @_;

	if ( defined( $LOG_SYSLOG{ident} ) ) {
		Monitoring::Sneck::DangerNoodle::Syslog::send_line( $LOG_SYSLOG{ident}, $LOG_SYSLOG{facility},
			$priority // 'info', $message );
		return if !-t STDERR;    ## no critic (InputOutput::ProhibitInteractiveTest)
	}

	my $timestamp = strftime( '%Y-%m-%dT%H:%M:%S', localtime );
	print STDERR $timestamp . ' ' . $message . "\n";

	return;
} ## end sub _log

# Severities of vulnerabilities, from worst to least, for sorting and
# checking.
our @SEVERITIES = qw(critical high medium low unknown);
our %SEVERITY_RANK;
foreach my $severity_index ( 0 .. $#SEVERITIES ) {
	$SEVERITY_RANK{ $SEVERITIES[$severity_index] } = $severity_index;
}

# How exposed a vulnerability is, from most to least, unknown being for
# those the agent did not say, see EXPOSURE in
# Monitoring::Sneck::DangerNoodle::Inventory.
our @EXPOSURES = qw(listening local running installed unknown);
our %EXPOSURE_RANK;
foreach my $exposure_index ( 0 .. $#EXPOSURES ) {
	$EXPOSURE_RANK{ $EXPOSURES[$exposure_index] } = $exposure_index;
}

# _deny
#
# Dies with a permission denied message.
#
# Args...
#   - permission :: The permission that was refused.
#   - what :: Optional description of what it was refused for.
#
# Returns nothing, always dies.
#
# Example...
#   _deny( 'slug.edit', 'www' );    # dies "permission denied: slug.edit for www"
sub _deny {
	my ( $permission, $what ) = @_;

	my $message = 'permission denied: ' . $permission;
	if ( defined($what) ) {
		$message .= ' for ' . $what;
	}
	die( $message . "\n" );
}

# _row_hash
#
# Turns a DBIx::Class row into a plain hash ref, with JSON columns
# inflated. History rows have old and new returned under those names.
#
# Args...
#   - row :: A DBIx::Class row object.
#   - drop :: Optional array ref of columns to leave out, such as api_key.
#
# Returns a hash ref of column names to values.
#
# Example...
#   _row_hash( $slug_row );    # { id => 1, name => 'www', description => undef, ctime => '...', mtime => '...' }
sub _row_hash {
	my ( $row, $drop ) = @_;

	my %hash = $row->get_inflated_columns;
	foreach my $column ( @{ $drop // [] } ) {
		delete( $hash{$column} );
	}

	return \%hash;
} ## end sub _row_hash

# _columns_hash
#
# Copies some columns of a DBIx::Class row into a plain hash.
#
# Args...
#   - row :: A DBIx::Class row object.
#   - columns :: The column names to copy, as a list.
#
# Returns a hash ref of column names to their raw, not inflated, values.
#
# Example...
#   _columns_hash( $package_row, 'name', 'version' );    # { name => 'curl', version => '8.9.1' }
sub _columns_hash {
	my ( $row, @columns ) = @_;

	my %hash;
	foreach my $column (@columns) {
		$hash{$column} = $row->get_column($column);
	}

	return \%hash;
} ## end sub _columns_hash

# _string_array
#
# Checks that a arg is undef or a array ref of non-empty strings.
#
# Args...
#   - value :: The value to check.
#   - name :: The arg name, used in the error.
#
# Returns the array ref, or a empty array ref for undef. Dies if invalid.
#
# Example...
#   _string_array( [ 'ops', 'wheel' ], 'nss_groups' );    # [ 'ops', 'wheel' ]
#   _string_array( undef, 'nss_groups' );                 # []
sub _string_array {
	my ( $value, $name ) = @_;

	return [] if !defined($value);
	if ( ref($value) ne 'ARRAY' ) {
		die( '"' . $name . '" must be a array' . "\n" );
	}
	foreach my $item ( @{$value} ) {
		if ( !defined($item) || ref($item) || $item eq '' ) {
			die( '"' . $name . '" may only contain non-empty strings' . "\n" );
		}
	}

	return $value;
} ## end sub _string_array

# _history
#
# Fetches history rows for a single row of a table.
#
# Args...
#   - source :: The history result class name, such as 'SlugHistory'.
#   - column :: The ID column in the history table, such as 'slug_id'.
#   - id :: The ID of the row the history is for.
#   - hide :: Optional array ref of columns to leave out of old and new.
#
# Returns a hash ref with rows, a array ref of history row hash refs in
# the order they happened.
#
# Example...
#   $self->_history( 'SlugHistory', 'slug_id', 3 );
#   # { rows => [ { id => 9, slug_id => 3, time => '...', old => undef, new => {...}, changed_by => 'nss:jdoe' } ] }
sub _history {
	my ( $self, $source, $column, $id, $hide ) = @_;

	my @history_rows
		= $self->{schema}->resultset($source)->search( { $column => $id }, { order_by => 'id' } )->all;
	my @rows;
	foreach my $history_row (@history_rows) {
		push( @rows, _row_hash($history_row) );
	}
	my $hidden_columns = $hide // [];
	foreach my $row (@rows) {
		foreach my $side (qw(old new)) {
			next if ref( $row->{$side} ) ne 'HASH';
			foreach my $hidden_column ( @{$hidden_columns} ) {
				delete( $row->{$side}{$hidden_column} );
			}
		}
	}

	return { rows => \@rows };
} ## end sub _history

# _history_id_by_name
#
# Finds the ID of a slug or group by name, looking at the history table
# if it has since been deleted or renamed.
#
# Args...
#   - kind :: 'Slug' or 'Group'.
#   - name :: The name to look up.
#
# Returns the ID. Dies if nothing by that name has ever existed.
#
# Example...
#   $self->_history_id_by_name( 'Slug', 'www' );    # 3
sub _history_id_by_name {
	my ( $self, $kind, $name ) = @_;

	my $row = $self->{schema}->resultset($kind)->find( { name => $name } );
	return $row->id if defined($row);

	my $column = lc($kind) . '_id';
	my $history
		= $self->{schema}->resultset( $kind . 'History' )
		->search( [ \[ q{"new"->>'name' = ?}, $name ], \[ q{"old"->>'name' = ?}, $name ] ],
			{ order_by => { -desc => 'id' }, rows => 1 } )
		->single;
	if ( !defined($history) ) {
		die( 'no ' . lc($kind) . ' named "' . $name . '" has ever existed' . "\n" );
	}

	return $history->get_column($column);
} ## end sub _history_id_by_name

# _instance_by_name
#
# Finds a instance by its full name.
#
# Args...
#   - full_name :: The full name, $slug:$group:$instance.
#
# Returns the Instance row, or undef if there is none.
#
# Example...
#   my $row = $self->_instance_by_name('www:web:web-01');
sub _instance_by_name {
	my ( $self, $full_name ) = @_;

	my ( $slug, $group, $instance ) = parse_full_name($full_name);

	return $self->{schema}->resultset('Instance')->search(
		{
			'me.name'    => $instance,
			'slug.name'  => $slug,
			'group.name' => $group,
		},
		{ join => [ 'slug', 'group' ] }
	)->single;
} ## end sub _instance_by_name

# _instance_targets
#
# Returns the ACL target hashes for instances, keyed by instance ID.
#
# Args...
#   - ids :: Optional array ref of instance IDs. All instances if undef.
#
# Returns a hash ref of IDs to hash refs as returned by
# Monitoring::Sneck::DangerNoodle::Jobs->instances.
#
# Example...
#   my $targets = $self->_instance_targets( [ 1, 2 ] );
#   # { 1 => { id => 1, slug => 'www', group => 'web', groups => [], instance => 'web-01', full_name => 'www:web:web-01' }, ... }
sub _instance_targets {
	my ( $self, $ids ) = @_;

	my %wanted;
	if ( defined($ids) ) {
		foreach my $id ( @{$ids} ) {
			$wanted{$id} = 1;
		}
	}
	my %targets;
	foreach my $instance ( @{ $self->{jobs}->instances } ) {
		if ( defined($ids) ) {
			next if !$wanted{ $instance->{id} };
		}
		$targets{ $instance->{id} } = $instance;
	}

	return \%targets;
} ## end sub _instance_targets

# _instance_target
#
# Returns the ACL target hash for a single instance.
#
# Args...
#   - id :: The instance ID.
#
# Returns the target hash ref as from _instance_targets, or undef if there
# is no such instance.
#
# Example...
#   my $target = $self->_instance_target(1);
#   # { id => 1, slug => 'www', group => 'web', groups => [], instance => 'web-01', full_name => 'www:web:web-01' }
sub _instance_target {
	my ( $self, $id ) = @_;

	my $targets = $self->_instance_targets( [$id] );

	return $targets->{$id};
}

# _job_allowed
#
# Checks if a permission covers every instance a job has tasks for.
# Tasks whose instance was deleted only pass for users with a unscoped
# entry for the permission.
#
# Args...
#   - acl :: The ACL object.
#   - permission :: The permission, such as 'job.list'.
#   - job_id :: The job ID.
#   - targets :: Optional hash ref from _instance_targets to reuse.
#
# Returns 1 if allowed, otherwise 0.
#
# Example...
#   $self->_job_allowed( $acl, 'job.cancel', 12 ) or _deny( 'job.cancel', 'job 12' );
sub _job_allowed {
	my ( $self, $acl, $permission, $job_id, $targets ) = @_;

	return 1 if $acl->is_admin;
	return 0 if !$acl->has_permission($permission);

	$targets //= $self->_instance_targets;
	my @instance_ids
		= $self->{schema}->resultset('Task')->search( { job_id => $job_id } )->get_column('instance_id')->all;
	foreach my $instance_id (@instance_ids) {
		my $target;
		if ( defined($instance_id) ) {
			$target = $targets->{$instance_id};
		}
		return 0 if !$acl->allowed( $permission, $target // {} );
	}

	return 1;
} ## end sub _job_allowed

=head1 COMMAND METHODS

Each takes a hash ref with C<args>, C<acl>, C<ctx>, and C<who>, and
returns a hash ref. See L</COMMANDS>.

=cut

sub cmd_whoami {
	my ( $self, $call ) = @_;

	return {
		user   => $call->{ctx}->username,
		uid    => $call->{ctx}->uid,
		groups => $call->{ctx}->groups,
		admin  => $call->{acl}->is_admin,
	};
} ## end sub cmd_whoami

sub cmd_permissions {
	return { permissions => {%Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS} };
}

# _named_list, _named_show, _named_create, _named_edit, _named_delete,
# _named_history
#
# Shared handlers for slugs and groups, which are the same apart from the
# table. The slug.* and group.* entries in commands name them with their
# kind.
#
# Args...
#   - call :: The call hash ref passed to command methods.
#   - kind :: 'Slug' or 'Group'.
#
# Returns the same as the matching slug.* or group.* command.
#
# Example...
#   $self->_named_create( $call, 'Slug' );    # { row => { id => 1, name => 'www', ... } }
sub _named_list {
	my ( $self, $call, $kind ) = @_;

	my $key        = lc($kind);
	my $permission = $key . '.list';
	_deny($permission) if !$call->{acl}->has_permission($permission);

	my @named_rows = $self->{schema}->resultset($kind)->search( {}, { order_by => 'name' } )->all;
	my @rows;
	foreach my $named_row (@named_rows) {
		next if !$call->{acl}->allowed( $permission, { $key => $named_row->name } );
		push( @rows, _row_hash($named_row) );
	}

	return { rows => \@rows };
} ## end sub _named_list

sub _named_show {
	my ( $self, $call, $kind ) = @_;

	my $key  = lc($kind);
	my $name = $call->{args}{name};
	_deny( $key . '.list', $name ) if !$call->{acl}->allowed( $key . '.list', { $key => $name } );

	my $row = $self->_find_by_name( $kind, $name, $key );

	my $result = { row => _row_hash($row) };
	$result->{row}{instances} = $row->instances->count;

	return $result;
} ## end sub _named_show

sub _named_create {
	my ( $self, $call, $kind ) = @_;

	my $key  = lc($kind);
	my $name = $call->{args}{name};
	if ( !valid_name($name) ) {
		die( '"' . ( $name // '' ) . '" is not a valid ' . $key . ' name' . "\n" );
	}
	_deny( $key . '.create', $name ) if !$call->{acl}->allowed( $key . '.create', { $key => $name } );

	my $row;
	$self->{schema}->txn_by(
		$call->{who},
		sub {
			$row = $self->{schema}->resultset($kind)->create(
				{
					name        => $name,
					description => $call->{args}{description},
				}
			);
		}
	);
	$row->discard_changes;

	return { row => _row_hash($row) };
} ## end sub _named_create

sub _named_edit {
	my ( $self, $call, $kind ) = @_;

	my $key  = lc($kind);
	my $args = $call->{args};
	my $name = $args->{name};
	_deny( $key . '.edit', $name ) if !$call->{acl}->allowed( $key . '.edit', { $key => $name } );

	my %changes;
	if ( exists( $args->{description} ) ) {
		$changes{description} = $args->{description};
	}
	if ( defined( $args->{new_name} ) ) {
		if ( !valid_name( $args->{new_name} ) ) {
			die( '"' . $args->{new_name} . '" is not a valid ' . $key . ' name' . "\n" );
		}
		my $new_name_allowed = $call->{acl}->allowed( $key . '.edit', { $key => $args->{new_name} } );
		if ( !$new_name_allowed ) {
			_deny( $key . '.edit', $args->{new_name} );
		}
		$changes{name} = $args->{new_name};
	} ## end if ( defined( $args->{new_name} ) )
	if ( !%changes ) {
		die( 'nothing to change' . "\n" );
	}

	my $row = $self->_find_by_name( $kind, $name, $key );

	$self->{schema}->txn_by(
		$call->{who},
		sub {
			$row->update( \%changes );
		}
	);
	$row->discard_changes;

	# Central waivers match by slug and group name, so a rename can change
	# which apply to the instances in it, secondary group members included.
	if ( defined( $changes{name} ) && $changes{name} ne $name ) {
		my @instance_ids = $row->instances->get_column('id')->all;
		if ( $kind eq 'Group' ) {
			push( @instance_ids,
				$self->{schema}->resultset('Instance')
					->search( \[ q{? = ANY ("groups")}, $row->id ] )
					->get_column('id')
					->all );
		}
		$self->{sneck}->reapply_waivers( \@instance_ids, $call->{who} ) if @instance_ids;
	} ## end if ( defined( $changes{name} ) && $changes...)

	return { row => _row_hash($row) };
} ## end sub _named_edit

sub _named_delete {
	my ( $self, $call, $kind ) = @_;

	my $key  = lc($kind);
	my $name = $call->{args}{name};
	_deny( $key . '.delete', $name ) if !$call->{acl}->allowed( $key . '.delete', { $key => $name } );

	my $row = $self->_find_by_name( $kind, $name, $key );

	my $in_use = $row->instances->count;
	if ( $kind eq 'Group' ) {
		$in_use += $self->{schema}->resultset('Instance')->search( \[ q{? = ANY ("groups")}, $row->id ] )->count;
	}
	if ($in_use) {
		die( $key . ' "' . $name . '" is still used by ' . $in_use . ' instance(s)' . "\n" );
	}

	$self->{schema}->txn_by(
		$call->{who},
		sub {
			$row->delete;
		}
	);

	return { deleted => $name };
} ## end sub _named_delete

sub _named_history {
	my ( $self, $call, $kind ) = @_;

	my $key = lc($kind);
	my $id  = $call->{args}{id};
	if ( !defined($id) ) {
		$id = $self->_history_id_by_name( $kind, $call->{args}{name} // '' );
	} elsif ( $id !~ /\A[0-9]+\z/ ) {
		die( '"id" must be a ' . $key . ' ID' . "\n" );
	}

	my $current = $self->{schema}->resultset($kind)->find($id);
	my $name    = $call->{args}{name};
	if ( defined($current) ) {
		$name = $current->name;
	}
	if ( defined($name) ) {
		_deny( $key . '.list', $name ) if !$call->{acl}->allowed( $key . '.list', { $key => $name } );
	} else {
		_deny( $key . '.list' ) if !$call->{acl}->allowed( $key . '.list' );
	}

	return $self->_history( $kind . 'History', $key . '_id', $id );
} ## end sub _named_history

# _instance_hash
#
# Builds the hash returned for an instance, without the API key hashes.
#
# Args...
#   - row :: An Instance row.
#   - target :: The matching hash from _instance_targets.
#
# Returns a hash ref of the columns minus api_key and api_key_pending,
# plus full_name, slug, group, group_names (secondary group names),
# seen_ago, status, reboot_required, os, os_release, distro,
# distro_version, kernel, runs_on, host_kind, host_guest_name, and guests
# as from
# Monitoring::Sneck::DangerNoodle::Jobs->instances, and api_key_pending
# as 0/1 for if a key change is waiting.
#
# Example...
#   $self->_instance_hash( $row, $targets->{ $row->id } );
sub _instance_hash {
	my ( $self, $row, $target ) = @_;

	my $hash = _row_hash( $row, [ 'api_key', 'api_key_pending' ] );
	$hash->{api_key_pending} = defined( $row->api_key_pending ) ? 1 : 0;
	$hash->{full_name}       = $target->{full_name};
	$hash->{slug}            = $target->{slug};
	$hash->{group}           = $target->{group};
	$hash->{group_names}     = $target->{groups};
	$hash->{seen_ago}        = $target->{seen_ago};
	$hash->{ensured_ago}     = $target->{ensured_ago};
	$hash->{status}          = $target->{status};
	$hash->{reboot_required} = $target->{reboot_required};

	foreach
		my $inventory_field (qw(os os_release distro distro_version kernel runs_on host_kind host_guest_name guests))
	{
		$hash->{$inventory_field} = $target->{$inventory_field};
	}

	return $hash;
} ## end sub _instance_hash

sub cmd_instance_list {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};
	_deny('instance.list') if !$acl->has_permission('instance.list');

	my $filter = _instance_filter( $args, $self->{schema} );
	my $seen   = _seen_filter($args);

	my $targets = $self->_instance_targets;
	my @rows;
	my $rs = $self->{schema}->resultset('Instance')->search( {}, { order_by => 'id' } );
	while ( my $row = $rs->next ) {
		my $target = $targets->{ $row->id };
		next if !$acl->allowed( 'instance.list', $target );
		next if !Monitoring::Sneck::DangerNoodle::Target::instance_matches( $filter, $target );
		next if !_seen_matches( $seen, $target );
		push( @rows, $self->_instance_hash( $row, $target ) );
	}

	@rows = sort { $a->{full_name} cmp $b->{full_name} } @rows;

	return { rows => \@rows };
} ## end sub cmd_instance_list

# _seen_filter
#
# Checks the offline and not_seen args of instance.list and the commands
# using _allowed_instances.
#
# Args...
#   - args :: The command args hash ref. offline, if defined, is true for
#     only instances that are offline or have never polled and false for
#     only online ones. not_seen, if defined, is a positive integer of
#     seconds, for only instances not seen in at least that long or ever.
#     paused, if defined, is true for only paused instances and false for
#     only those that are not. needs_reboot, if defined, is true for only
#     instances whose inventory says they need a reboot and false for only
#     those that do not or have not said. cmdb, if defined, is true for only
#     instances bound to a CMDB system and false for only those that are not.
#
# Returns a hash ref with offline, paused, needs_reboot, and cmdb as undef, 1, or 0, and
# not_seen as undef or the seconds. Dies if not_seen is not a positive integer.
#
# Example...
#   _seen_filter( { offline => JSON::true(), not_seen => 7200 } );
#   # { offline => 1, not_seen => 7200 }
sub _seen_filter {
	my ($args) = @_;

	my %filter = (
		offline      => undef,
		paused       => undef,
		needs_reboot => undef,
		cmdb         => undef,
		not_seen     => $args->{not_seen},
		not_ensured  => $args->{not_ensured}
	);
	foreach my $flag (qw(offline paused needs_reboot cmdb)) {
		next if !defined( $args->{$flag} );
		$filter{$flag} = $args->{$flag} ? 1 : 0;
	}
	foreach my $age (qw(not_seen not_ensured)) {
		if ( defined( $filter{$age} ) && ( ref( $filter{$age} ) || $filter{$age} !~ /\A[1-9][0-9]*\z/ ) ) {
			die( '"' . $age . '" must be a positive integer of seconds' . "\n" );
		}
	}

	return \%filter;
} ## end sub _seen_filter

# _seen_matches
#
# Checks a instance against a filter from _seen_filter.
#
# Args...
#   - filter :: Hash ref from _seen_filter.
#   - target :: A instance hash ref from _instance_targets.
#
# Returns 1 if it matches, otherwise 0. Instances that have never polled
# count as offline and as not seen for any length of time. Those whose
# inventory has not said if they need a reboot count as not needing one.
#
# Example...
#   _seen_matches( { offline => 1, not_seen => undef }, { status => 'never', seen_ago => undef } );
#   # 1
sub _seen_matches {
	my ( $filter, $target ) = @_;

	if ( defined( $filter->{offline} ) ) {
		my $offline = $target->{status} eq 'online' ? 0 : 1;
		return 0 if $offline != $filter->{offline};
	}
	if ( defined( $filter->{paused} ) ) {
		my $paused = $target->{paused} ? 1 : 0;
		return 0 if $paused != $filter->{paused};
	}
	if ( defined( $filter->{needs_reboot} ) ) {
		my $needs_reboot = $target->{reboot_required} ? 1 : 0;
		return 0 if $needs_reboot != $filter->{needs_reboot};
	}
	if ( defined( $filter->{cmdb} ) ) {
		my $has_cmdb = defined( $target->{cmdb_vars} ) ? 1 : 0;
		return 0 if $has_cmdb != $filter->{cmdb};
	}
	if ( defined( $filter->{not_seen} ) && defined( $target->{seen_ago} ) ) {
		return 0 if $target->{seen_ago} < $filter->{not_seen};
	}
	if ( defined( $filter->{not_ensured} ) && defined( $target->{ensured_ago} ) ) {
		return 0 if $target->{ensured_ago} < $filter->{not_ensured};
	}

	return 1;
} ## end sub _seen_matches

# _find_instance
#
# Finds a instance by full name and checks a permission for it.
#
# Args...
#   - call :: The call hash ref.
#   - permission :: The permission to check, such as 'instance.edit'.
#
# Returns a list of the Instance row and its target hash. Dies if it does
# not exist or the permission is refused.
#
# Example...
#   my ( $row, $target ) = $self->_find_instance( $call, 'instance.show' );
sub _find_instance {
	my ( $self, $call, $permission ) = @_;

	my $name = $call->{args}{name};
	my $row  = $self->_instance_by_name($name);
	if ( !defined($row) ) {
		die( 'no instance named "' . $name . '"' . "\n" );
	}
	my $target = $self->_instance_target( $row->id );
	_deny( $permission, $name ) if !$call->{acl}->allowed( $permission, $target );

	return ( $row, $target );
} ## end sub _find_instance

sub cmd_instance_show {
	my ( $self, $call ) = @_;

	my ( $row, $target ) = $self->_find_instance( $call, 'instance.list' );

	my $hash = $self->_instance_hash( $row, $target );
	my %task_states;
	my $rs = $self->{schema}->resultset('Task')->search(
		{ instance_id => $row->id },
		{
			select   => [ 'state', { count => 'id' } ],
			as       => [ 'state', 'count' ],
			group_by => ['state'],
		}
	);
	while ( my $state = $rs->next ) {
		$task_states{ $state->get_column('state') } = $state->get_column('count');
	}
	$hash->{task_states} = \%task_states;

	# What is on the other end of each interface, and which instance that is.
	my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $self->{schema} );
	my $neighbors = $inventory->neighbors( $row->id );
	# Interfaces nothing is heard on as their firmware LLDP agent takes the
	# frames.
	my %heard  = map { ( $_->{interface} // '' ) => 1 } @{$neighbors};
	my $agents = $self->_firmware_lldp_agents( $row->id );

	return {
		row           => $hash,
		neighbors     => $neighbors,
		firmware_lldp => [ grep { !$heard{$_} } sort( keys( %{$agents} ) ) ]
	};
} ## end sub cmd_instance_show

sub cmd_instance_dependents {
	my ( $self, $call ) = @_;

	my ( $row, $target ) = $self->_find_instance( $call, 'instance.list' );
	my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $self->{schema} );
	my $found     = $inventory->dependents( $row->id );
	my $targets   = $self->_instance_targets;
	# Only the dependents the caller may list.
	my @allowed = grep {
		my $dependent = $targets->{ $_->{instance_id} };
		defined($dependent) && $call->{acl}->allowed( 'instance.list', $dependent )
	} @{ $found->{dependents} };
	$found->{dependents} = \@allowed;
	$found->{full_name}  = $target->{full_name};

	return $found;
} ## end sub cmd_instance_dependents

sub cmd_instance_edit {
	my ( $self, $call ) = @_;

	my $args             = $call->{args};
	my $has_group_change = 0;
	foreach my $key (qw(groups add_groups remove_groups)) {
		if ( exists( $args->{$key} ) ) {
			$has_group_change = 1;
		}
	}
	if ( !$has_group_change ) {
		die( 'nothing to change' . "\n" );
	}
	my %group_ids;
	foreach my $key (qw(groups add_groups remove_groups)) {
		next if !exists( $args->{$key} );
		foreach my $group_name ( @{ _string_array( $args->{$key}, $key ) } ) {
			push( @{ $group_ids{$key} }, $self->_find_by_name( 'Group', $group_name, 'group' )->id );
		}
		$group_ids{$key} //= [];
	} ## end foreach my $key (qw(groups add_groups remove_groups))

	my $instances = $self->_target_instances( $call, 'instance.edit' );
	my %group_names;
	foreach my $group ( $self->{schema}->resultset('Group')->all ) {
		$group_names{ $group->id } = $group->name;
	}
	my %new_ids;
	foreach my $pair ( @{$instances} ) {
		my ( $row, $target ) = @{$pair};
		my @ids;
		if ( defined( $group_ids{groups} ) ) {
			@ids = @{ $group_ids{groups} };
		} elsif ( defined( $row->groups ) ) {
			@ids = @{ $row->groups };
		}
		if ( defined( $group_ids{add_groups} ) ) {
			push( @ids, @{ $group_ids{add_groups} } );
		}
		my %removed;
		if ( defined( $group_ids{remove_groups} ) ) {
			foreach my $removed_id ( @{ $group_ids{remove_groups} } ) {
				$removed{$removed_id} = 1;
			}
		}
		# The primary group is never also a secondary one.
		$removed{ $row->group_id } = 1;
		my %seen;
		my @kept_ids;
		foreach my $group_id (@ids) {
			next if $removed{$group_id};
			next if $seen{$group_id};
			$seen{$group_id} = 1;
			push( @kept_ids, $group_id );
		}
		$new_ids{ $row->id } = \@kept_ids;

		# Adding a group can bring the instance into the scope of other ACL
		# entries, so the user must also be allowed to edit it as it will be.
		my @new_group_names;
		foreach my $group_id (@kept_ids) {
			push( @new_group_names, $group_names{$group_id} );
		}
		my %new_target = %{$target};
		$new_target{groups} = \@new_group_names;
		_deny( 'instance.edit', $target->{full_name} ) if !$call->{acl}->allowed( 'instance.edit', \%new_target );
	} ## end foreach my $pair ( @{$instances} )

	return $self->_bulk_result( $instances, 1 ) if $args->{dry_run};

	$self->{schema}->txn_by(
		$call->{who},
		sub {
			foreach my $pair ( @{$instances} ) {
				my $row = $pair->[0];
				$row->update( { groups => $new_ids{ $row->id } } );
			}
		}
	);

	# Central waivers match secondary groups too.
	$self->{sneck}->reapply_waivers( [ map { $_->[0]->id } @{$instances} ], $call->{who} );

	if ( defined( $args->{name} ) ) {
		my $row = $instances->[0][0];
		$row->discard_changes;
		my $target = $self->_instance_target( $row->id );
		return { row => $self->_instance_hash( $row, $target ) };
	}

	return $self->_bulk_result( $instances, 0 );
} ## end sub cmd_instance_edit

sub cmd_instance_pause {
	my ( $self, $call ) = @_;

	my $args   = $call->{args};
	my %update = (
		paused       => 1,
		pause_reason => $args->{reason},
		paused_until => undef,
	);
	if ( defined( $update{pause_reason} ) && ref( $update{pause_reason} ) ) {
		die( '"reason" must be a string' . "\n" );
	}
	if ( defined( $args->{until} ) ) {
		my $future = $self->{schema}->in_future( $args->{until} );
		if ( !$future ) {
			die( '"until" must be a time in the future' . "\n" );
		}
		$update{paused_until} = $args->{until};
	}

	return $self->_bulk_update( $call, 'instance.pause', \%update );
} ## end sub cmd_instance_pause

sub cmd_instance_resume {
	my ( $self, $call ) = @_;

	return $self->_bulk_update( $call, 'instance.pause',
		{ paused => 0, pause_reason => undef, paused_until => undef } );
}

# _target_instances
#
# Finds the instances a instance command acts on, either the one named or
# every one matching the filter args.
#
# Args...
#   - call :: The call hash ref. With args.name, that instance. Otherwise
#     the pattern, offline, not_seen, and paused args as for
#     instance.list, at least one of which must be given.
#   - permission :: The permission every instance must be covered by.
#
# Returns a array ref of [ row, target ] pairs, Instance rows and hash
# refs from _instance_targets, sorted by full name. Dies if none match,
# no filter was given, or the permission refuses any of them.
#
# Example...
#   my $instances = $self->_target_instances( $call, 'instance.delete' );
sub _target_instances {
	my ( $self, $call, $permission ) = @_;

	my $args = $call->{args};
	if ( defined( $args->{name} ) ) {
		my ( $row, $target ) = $self->_find_instance( $call, $permission );
		return [ [ $row, $target ] ];
	}

	my $targets = $self->_instance_targets;
	my $ids     = _filtered_instance_ids( $args, $targets, $self->{schema} );
	if ( !defined($ids) ) {
		die( 'give a instance name, or filters picking the instances' . "\n" );
	}
	if ( !defined( $ids->[0] ) ) {
		die( 'no instances match' . "\n" );
	}
	my @refused;
	foreach my $id ( @{$ids} ) {
		next if $call->{acl}->allowed( $permission, $targets->{$id} );
		push( @refused, $targets->{$id}{full_name} );
	}
	@refused = sort(@refused);
	_deny( $permission, join( ', ', @refused ) ) if defined( $refused[0] );

	my %rows;
	foreach my $row ( $self->{schema}->resultset('Instance')->search( { id => { -in => $ids } } )->all ) {
		$rows{ $row->id } = $row;
	}

	my @pairs;
	foreach my $id ( @{$ids} ) {
		push( @pairs, [ $rows{$id}, $targets->{$id} ] );
	}
	@pairs = sort { $a->[1]{full_name} cmp $b->[1]{full_name} } @pairs;

	return \@pairs;
} ## end sub _target_instances

# _bulk_update
#
# Applies the same column changes to the instances a command acts on, in
# one transaction, or with args.dry_run, only says which they would be.
#
# Args...
#   - call :: The call hash ref, as for _target_instances.
#   - permission :: The permission every instance must be covered by.
#   - update :: Hash ref of Instance columns to set.
#
# Returns the result of _bulk_result.
#
# Example...
#   return $self->_bulk_update( $call, 'instance.pause', { paused => 1 } );
sub _bulk_update {
	my ( $self, $call, $permission, $update ) = @_;

	my $instances = $self->_target_instances( $call, $permission );
	return $self->_bulk_result( $instances, 1 ) if $call->{args}{dry_run};

	$self->{schema}->txn_by(
		$call->{who},
		sub {
			foreach my $pair ( @{$instances} ) {
				my $row = $pair->[0];
				$row->update($update);
			}
		}
	);

	return $self->_bulk_result( $instances, 0 );
} ## end sub _bulk_update

# _bulk_result
#
# Builds the result of a command acting on one or many instances.
#
# Args...
#   - instances :: Array ref from _target_instances.
#   - dry_run :: If true, nothing was changed.
#
# Returns a hash ref with instances, the full names, and dry_run if set.
#
# Example...
#   $self->_bulk_result( $instances, 1 );
#   # { dry_run => 1, instances => [ 'www:web:web-01', 'www:web:web-02' ] }
sub _bulk_result {
	my ( $self, $instances, $dry_run ) = @_;

	my @full_names;
	foreach my $pair ( @{$instances} ) {
		push( @full_names, $pair->[1]{full_name} );
	}
	my %result = ( instances => \@full_names );
	$result{dry_run} = 1 if $dry_run;

	return \%result;
} ## end sub _bulk_result

sub cmd_instance_move {
	my ( $self, $call ) = @_;

	my ( $row, $target ) = $self->_find_instance( $call, 'instance.move' );
	my $args = $call->{args};

	my %new_names = (
		slug     => $args->{slug}     // $target->{slug},
		group    => $args->{group}    // $target->{group},
		instance => $args->{instance} // $target->{instance},
	);
	foreach my $part ( sort( keys(%new_names) ) ) {
		if ( ref( $new_names{$part} ) || !valid_name( $new_names{$part} ) ) {
			die( 'new ' . $part . ' name is not valid' . "\n" );
		}
	}
	my $new_full_name = full_name( $new_names{slug}, $new_names{group}, $new_names{instance} );
	if ( $new_full_name eq $target->{full_name} ) {
		die( 'nothing to change' . "\n" );
	}

	my $slug  = $self->_find_by_name( 'Slug',  $new_names{slug},  'slug' );
	my $group = $self->_find_by_name( 'Group', $new_names{group}, 'group' );
	if ( defined( $self->_instance_by_name($new_full_name) ) ) {
		die( $new_full_name . ' already exists' . "\n" );
	}
	my $holder = $self->{schema}->resultset('Instance')
		->find( { previous_name => $new_full_name }, { key => 'instances_previous_name_key' } );
	if ( defined($holder) && $holder->id != $row->id ) {
		die( $new_full_name . ' is the old name of a moved instance whose agent has not switched yet' . "\n" );
	}

	# The move can bring the instance into the scope of other ACL entries,
	# so the user must be allowed to move it as it will be too.
	my %new_target = %{$target};
	foreach my $part ( keys(%new_names) ) {
		$new_target{$part} = $new_names{$part};
	}
	_deny( 'instance.move', $new_full_name ) if !$call->{acl}->allowed( 'instance.move', \%new_target );

	# The agent keeps using the name it registered with until told, so keep
	# that one if moved again before it switched, and drop it if moved back.
	my $previous_name = $row->previous_name // $target->{full_name};
	$previous_name = undef if $previous_name eq $new_full_name;

	# The new primary group can not also be a secondary one.
	my @secondary_groups;
	if ( defined( $row->groups ) ) {
		foreach my $group_id ( @{ $row->groups } ) {
			next if $group_id == $group->id;
			push( @secondary_groups, $group_id );
		}
	}

	$self->{schema}->txn_by(
		$call->{who},
		sub {
			$row->update(
				{
					slug_id       => $slug->id,
					group_id      => $group->id,
					name          => $new_names{instance},
					groups        => \@secondary_groups,
					previous_name => $previous_name,
				}
			);
		}
	);
	$row->discard_changes;

	# Central waivers match by slug, group, and instance.
	$self->{sneck}->reapply_waivers( [ $row->id ], $call->{who} );

	my $new_target_hash = $self->_instance_target( $row->id );
	return { row => $self->_instance_hash( $row, $new_target_hash ) };
} ## end sub cmd_instance_move

sub cmd_instance_delete {
	my ( $self, $call ) = @_;

	my $instances = $self->_target_instances( $call, 'instance.delete' );
	return $self->_bulk_result( $instances, 1 ) if $call->{args}{dry_run};

	$self->{schema}->txn_by(
		$call->{who},
		sub {
			foreach my $pair ( @{$instances} ) {
				my $row = $pair->[0];
				$row->delete;
			}
		}
	);

	my $result = $self->_bulk_result( $instances, 0 );
	$result->{deleted} = $result->{instances}[0] if defined( $call->{args}{name} );

	return $result;
} ## end sub cmd_instance_delete

sub cmd_instance_history {
	my ( $self, $call ) = @_;

	my $id = $call->{args}{id};
	if ( !defined($id) ) {
		my ( $row, $target ) = $self->_find_instance( $call, 'instance.list' );
		$id = $row->id;
	} else {
		if ( $id !~ /\A[0-9]+\z/ ) {
			die( '"id" must be a instance ID' . "\n" );
		}
		my $target = $self->_instance_target($id);
		if ( defined($target) ) {
			_deny( 'instance.list', $target->{full_name} ) if !$call->{acl}->allowed( 'instance.list', $target );
		} else {
			_deny('instance.list') if !$call->{acl}->allowed('instance.list');
		}
	}

	my $history = $self->_history( 'InstanceHistory', 'instance_id', $id );
	foreach my $row ( @{ $history->{rows} } ) {
		foreach my $column (qw(old new)) {
			next if ref( $row->{$column} ) ne 'HASH';
			delete( $row->{$column}{api_key} );
			if ( defined( $row->{$column}{api_key_pending} ) ) {
				$row->{$column}{api_key_pending} = 1;
			} else {
				$row->{$column}{api_key_pending} = 0;
			}
		}
	} ## end foreach my $row ( @{ $history->{rows} } )

	return $history;
} ## end sub cmd_instance_history

# _task_hash
#
# Builds the hash returned for a task.
#
# Args...
#   - row :: A Task row.
#   - targets :: Hash ref from _instance_targets.
#
# Returns a hash ref of the task columns plus full_name, and for a delegated
# chain link's, for_full_name, of the instance it runs for, each undef if
# the instance has been deleted.
#
# Example...
#   $self->_task_hash( $task_row, $targets );
sub _task_hash {
	my ( $self, $row, $targets ) = @_;

	my $hash = _row_hash($row);
	$hash->{full_name} = undef;
	if ( defined( $row->instance_id ) && defined( $targets->{ $row->instance_id } ) ) {
		$hash->{full_name} = $targets->{ $row->instance_id }{full_name};
	}
	$hash->{for_full_name} = undef;
	if ( defined( $row->for_instance_id ) && defined( $targets->{ $row->for_instance_id } ) ) {
		$hash->{for_full_name} = $targets->{ $row->for_instance_id }{full_name};
	}

	return $hash;
} ## end sub _task_hash

sub cmd_job_list {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};
	_deny('job.list') if !$acl->has_permission('job.list');

	my $limit  = $args->{limit}  // 50;
	my $offset = $args->{offset} // 0;
	if ( ref($limit) || $limit !~ /\A[1-9][0-9]*\z/ ) {
		die( '"limit" must be a positive integer' . "\n" );
	}
	if ( ref($offset) || $offset !~ /\A[0-9]+\z/ ) {
		die( '"offset" must be 0 or a positive integer' . "\n" );
	}

	my %search;
	foreach my $key (qw(state job_type ticket_id)) {
		next                                            if !defined( $args->{$key} );
		die( '"' . $key . '" must be a string' . "\n" ) if ref( $args->{$key} );
		$search{$key} = $args->{$key};
	}
	if ( defined( $args->{rerun_of} ) ) {
		if ( ref( $args->{rerun_of} ) || $args->{rerun_of} !~ /\A[0-9]+\z/ ) {
			die( '"rerun_of" must be a job ID' . "\n" );
		}
		$search{rerun_of} = $args->{rerun_of};
	}
	if ( defined( $args->{chain} ) ) {
		if ( ref( $args->{chain} ) || $args->{chain} !~ /\A[0-9]+\z/ ) {
			die( '"chain" must be a job ID' . "\n" );
		}
		my $in_chain = $self->{schema}->resultset('Job')->find( $args->{chain} );
		# A job not in a chain matches nothing, rather than every unchained job.
		$search{chain_head_id} = -1;
		if ( defined($in_chain) && defined( $in_chain->chain_head_id ) ) {
			$search{chain_head_id} = $in_chain->chain_head_id;
		}
	} ## end if ( defined( $args->{chain} ) )
	if ( defined( $args->{awaiting_signatures} ) ) {
		$search{awaiting_signatures} = $args->{awaiting_signatures} ? 1 : 0;
	}
	if ( defined( $args->{cron} ) ) {
		$search{cron_id} = $self->_find_by_name( 'Cron', $args->{cron}, 'cron' )->id;
	}
	if ( defined( $args->{template} ) ) {
		$search{template_id} = $self->{templates}->find( $args->{template} )->id;
	}
	my @times;
	foreach my $pair ( [ since => '>=' ], [ until => '<=' ] ) {
		my ( $key, $op ) = @{$pair};
		next if !defined( $args->{$key} );
		my $valid = $self->{schema}->valid_time( $args->{$key} );
		die( '"' . $key . '" is not a valid time' . "\n" ) if !$valid;
		push( @times, { 'me.ctime' => { $op => \[ '?::timestamptz', $args->{$key} ] } } );
	}
	$search{-and} = \@times if defined( $times[0] );
	if ( $args->{failed} ) {
		my @failed_counts;
		foreach my $count_column (qw(failed_tasks errored_tasks pickup_timedout_tasks run_timedout_tasks lost_tasks)) {
			push( @failed_counts, { $count_column => { '>' => 0 } } );
		}
		$search{-or} = \@failed_counts;
	}

	my %patterns;
	foreach my $pair ( [ names => 'name' ], [ created_by => 'created_by' ] ) {
		my ( $key, $column ) = @{$pair};
		$patterns{$column}
			= Monitoring::Sneck::DangerNoodle::Target::compile_patterns( _string_array( $args->{$key}, $key ), 1 );
	}

	my $targets      = $self->_instance_targets;
	my $instance_ids = _filtered_instance_ids( $args, $targets, $self->{schema} );
	if ( defined($instance_ids) ) {
		$search{'me.id'}
			= { -in => $self->{schema}->resultset('Task')
				->search( { instance_id => { -in => $instance_ids } } )
				->get_column('job_id')
				->as_query };
	}

	my @rows;
	my $skipped = 0;
	my $rs      = $self->{schema}->resultset('Job')->search( \%search, { order_by => { -desc => 'me.id' } } );
	while ( my $row = $rs->next ) {
		next if !patterns_match( $patterns{name},       $row->name,       1 );
		next if !patterns_match( $patterns{created_by}, $row->created_by, 1 );
		next if !$self->_job_allowed( $acl, 'job.list', $row->id, $targets );
		if ( $skipped < $offset ) {
			$skipped++;
			next;
		}
		push( @rows, _job_list_row($row) );
		last if scalar(@rows) >= $limit;
	} ## end while ( my $row = $rs->next )

	return { rows => \@rows };
} ## end sub cmd_job_list

# _job_list_row
#
# Builds the hash for a job in job.list, and in the chain of job.show,
# without its details or signatures.
#
# Args...
#   - row :: The Job row.
#
# Returns a hash ref of the columns but job_details, signed_payload, and
# signing, with signers, how many have signed it, added.
#
# Example...
#   my $hash = _job_list_row($job);    # { id => 42, job_type => 'shell', ..., signers => 0 }
sub _job_list_row {
	my ($row) = @_;

	my $hash = _row_hash( $row, [ 'job_details', 'signed_payload', 'signing' ] );
	$hash->{signers} = Monitoring::Sneck::DangerNoodle::Signing::count( $row->signing );

	return $hash;
}

# _filtered_instance_ids
#
# Works out which instances the instance filter args match, for job.list
# and the commands acting on many instances at once.
#
# Args...
#   - args :: The command args hash ref, with any of the pattern arrays
#     taken by _instance_filter and the offline and not_seen args taken by
#     _seen_filter.
#   - targets :: Hash ref of instance IDs to hash refs, from
#     _instance_targets.
#   - schema :: The schema, for iwhere filters, see _instance_filter.
#
# Returns undef if none of those args were given, so jobs are not limited
# by instance, otherwise a array ref of the matching instance IDs, which
# may be empty. Dies if a filter is bad.
#
# Example...
#   _filtered_instance_ids( { os => ['freebsd'] }, $targets, $schema );
#   # [ 3, 7 ]
sub _filtered_instance_ids {
	my ( $args, $targets, $schema ) = @_;

	my $filter = _instance_filter( $args, $schema );
	my $seen   = _seen_filter($args);
	my $given  = 0;
	foreach my $filter_key ( keys( %{$filter} ) ) {
		next if $filter_key eq 'vars' || $filter_key eq 'inventory';
		if ( defined( $filter->{$filter_key}[0] ) ) {
			$given = 1;
		}
	}
	if ( defined( $filter->{vars} ) || defined( $filter->{inventory} ) ) {
		$given = 1;
	}
	foreach my $seen_key (qw(offline not_seen not_ensured paused needs_reboot cmdb)) {
		if ( defined( $seen->{$seen_key} ) ) {
			$given = 1;
		}
	}
	return undef if !$given;

	my @matched_ids;
	foreach my $id ( sort { $a <=> $b } keys( %{$targets} ) ) {
		my $target = $targets->{$id};
		next if !Monitoring::Sneck::DangerNoodle::Target::instance_matches( $filter, $target );
		next if !_seen_matches( $seen, $target );
		push( @matched_ids, $id );
	}

	return \@matched_ids;
} ## end sub _filtered_instance_ids

sub cmd_job_show {
	my ( $self, $call ) = @_;

	my $id  = $call->{args}{id} // '';
	my $job = $self->_find_by_id( 'Job', $id, 'job' );

	my $targets = $self->_instance_targets;
	_deny( 'job.list', 'job ' . $id ) if !$self->_job_allowed( $call->{acl}, 'job.list', $job->id, $targets );

	my @tasks;
	foreach my $task ( $job->tasks->search( {}, { order_by => 'id' } )->all ) {
		push( @tasks, $self->_task_hash( $task, $targets ) );
	}

	my %result = ( row => $self->_job_row( $call->{acl}, $job ), tasks => \@tasks );
	if ( defined( $job->chain_head_id ) ) {
		my @chain;
		my $chain_rows = $self->{schema}->resultset('Job')
			->search( { chain_head_id => $job->chain_head_id }, { order_by => 'chain_position' } );
		foreach my $chain_job ( $chain_rows->all ) {
			push( @chain, _job_list_row($chain_job) );
		}
		$result{chain} = \@chain;
	}

	return \%result;
} ## end sub cmd_job_show

sub cmd_job_correlate {
	my ( $self, $call ) = @_;

	my $id  = $call->{args}{id} // '';
	my $job = $self->_find_by_id( 'Job', $id, 'job' );
	my $targets = $self->_instance_targets;
	foreach my $permission ( 'job.list', 'inventory.list' ) {
		_deny( $permission, 'job ' . $id ) if !$self->_job_allowed( $call->{acl}, $permission, $job->id, $targets );
	}

	my $limit = $call->{args}{limit} // 20;
	if ( ref($limit) || $limit !~ /\A[1-9][0-9]*\z/ ) {
		die( '"limit" must be a positive integer' . "\n" );
	}

	my $outcomes = $self->{jobs}->task_outcomes($job);
	my %features;
	my @instance_ids = map { keys( %{ $outcomes->{$_} } ) } qw(failed succeeded remaining);
	# As the job found them, so what a failed task changed does not count.
	my $as_of = $job->get_column('ctime');
	if ( !eval { $self->_as_of_from( 'system', $as_of ); 1 } ) {
		$as_of = undef;
	}
	if ( defined( $instance_ids[0] ) ) {
		foreach my $type ( sort( keys(%Monitoring::Sneck::DangerNoodle::Jobs::CORRELATE_FEATURES) ) ) {
			my $to_features = $Monitoring::Sneck::DangerNoodle::Jobs::CORRELATE_FEATURES{$type};
			my %search      = ( instance_id => { -in => \@instance_ids } );
			$search{present} = 1 if $type ne 'system';
			my %attrs;
			# as now, for a type whose history does not go back that far
			$attrs{from} = eval { $self->_as_of_from( $type, $as_of ) } if defined($as_of);
			my $result_class = Monitoring::Sneck::DangerNoodle::Inventory::source_of($type);
			my $rows         = $self->{schema}->resultset($result_class)->search( \%search, \%attrs );
			while ( my $row = $rows->next ) {
				$features{ $row->instance_id }{$_} = 1 foreach ( $to_features->( { $row->get_columns } ) );
			}
		} ## end foreach my $type ( sort( keys(%Monitoring::Sneck::DangerNoodle::Jobs::CORRELATE_FEATURES...)))
	} ## end if ( defined( $instance_ids[0] ) )

	my %grouped;
	foreach my $outcome (qw(failed succeeded remaining)) {
		$grouped{$outcome} = { map { $_ => $features{$_} // {} } keys( %{ $outcomes->{$outcome} } ) };
	}

	return {
		id        => $job->id,
		as_of     => $as_of,
		failed    => scalar( keys( %{ $grouped{failed} } ) ),
		succeeded => scalar( keys( %{ $grouped{succeeded} } ) ),
		remaining => scalar( keys( %{ $grouped{remaining} } ) ),
		rows      => Monitoring::Sneck::DangerNoodle::Jobs::correlate( %grouped, limit => $limit ),
	};
} ## end sub cmd_job_correlate

# _job_row
#
# Builds the hash returned for a job by job.show, job.create, and
# job.rerun. The signing payload is decrypted and included only for
# users who may sign the job or use secrets on every instance in it, as
# its hashes of secret values could be used to guess weak ones.
#
# Args...
#   - acl :: The ACL object.
#   - job :: The Job row.
#
# Returns a hash ref of the row, with signers added and signed_payload
# undef unless allowed.
#
# Example...
#   my $row = $self->_job_row( $call->{acl}, $job );
#   # { id => 42, ..., signers => 1, signed_payload => '{"job_details":...}' }
sub _job_row {
	my ( $self, $acl, $job ) = @_;

	my $row = _row_hash( $job, ['signed_payload'] );
	$row->{signers}        = Monitoring::Sneck::DangerNoodle::Signing::count( $job->signing );
	$row->{signed_payload} = undef;
	if (
		defined( $job->signed_payload )
		&& (   $self->_job_allowed( $acl, 'job.sign', $job->id )
			|| $self->_job_allowed( $acl, 'secret.use', $job->id ) )
		)
	{
		$row->{signed_payload} = $self->{jobs}->payload($job);
	}

	return $row;
} ## end sub _job_row

sub cmd_job_create {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};

	my %opts;
	foreach my $key (
		qw(job_type job_details group_targets_primary_only needs_reboot name description note ticket_id start expire
		pickup_timeout run_timeout stream skip_offline canary canary_count batch spread_by max_failures
		sneckary sneckary_timeout verify_gate soak soak_fail include_paused cmdb_files cmdb_env cmdb_env_prefix allow_missing_cmdb default_cmdb var_targets inventory_targets links),
		@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS
		)
	{
		$opts{$key} = $args->{$key} if exists( $args->{$key} );
	}

	my $template;
	if ( defined( $args->{template} ) ) {
		$template = $self->{templates}->find( $args->{template} );
		my $merged = Monitoring::Sneck::DangerNoodle::Templates::merge_values(
			Monitoring::Sneck::DangerNoodle::Templates::template_values($template), \%opts );
		%opts = %{$merged};
		$opts{name} //= $template->name;
		$opts{template_id} = $template->id;
	}

	my $job_type = $opts{job_type} // '';
	if ( !$Monitoring::Sneck::DangerNoodle::Jobs::JOB_TYPES{$job_type} ) {
		die( 'unknown job type "' . $job_type . '"' . "\n" );
	}
	my @permissions = Monitoring::Sneck::DangerNoodle::Jobs::job_permissions( $job_type, $opts{job_details} );
	foreach my $permission (@permissions) {
		_deny($permission) if !$acl->has_permission($permission);
	}
	# Kept out of %opts, as that is also shown and signed.
	my %drift_check;
	if ( $args->{drifted} ) {
		$opts{drifted} = 1;
		%drift_check = ( drift_check => sub { return $self->_has_drift(@_) } );
	}
	# A signed template's first job is only covered with the links it pinned.
	my $job_links = $opts{links} // [];
	my %link_signatures;
	my @links = $self->_chain_links( $acl, $opts{links}, \%link_signatures );
	delete( $opts{links} );

	if ( $args->{dry_run} ) {
		my $plan = $self->{jobs}
			->plan( %opts, %drift_check, check => _job_check( $acl, \@permissions, $opts{job_details} ) );
		my %values = %opts;
		delete( $values{template_id} );
		$values{job_details} = $plan->{details};
		$values{template}    = $template->name if defined($template);
		my $result = _dry_run_result( $plan, \%values );
		if ( defined( $links[0] ) ) {
			$result->{chain}
				= _dry_run_chain( $self->{jobs}->plan_chain( matched => $plan->{matched}, links => \@links ) );
		}
		my $template_check = $self->{templates}->signature_for(
			opts  => \%opts,
			check => _job_check( $acl, \@permissions, $opts{job_details} ),
			links => $job_links
		);
		my $signature = $template_check->{signature};
		$result->{template_signature} = $signature if defined($signature);
		return $result;
	} ## end if ( $args->{dry_run} )

	my $check           = _job_check( $acl, \@permissions, $opts{job_details} );
	my $template_check  = $self->{templates}->signature_for( opts => \%opts, check => $check, links => $job_links );
	my $template_signed = $template_check->{signed};
	my $signature       = $template_check->{signature};
	my $job             = $self->{jobs}->create(
		%opts, %drift_check,
		created_by      => $call->{who},
		check           => $check,
		template_signed => $template_signed,
		links           => \@links,
	);

	my $targets = $self->_instance_targets;
	my @tasks;
	my @hosting;
	my @job_types       = Monitoring::Sneck::DangerNoodle::Jobs::step_types( $job->job_type, $job->job_details );
	my $disrupts_guests = grep { $Monitoring::Sneck::DangerNoodle::Jobs::DISRUPTS_GUESTS{$_} } @job_types;
	foreach my $task ( $job->tasks->search( {}, { order_by => 'id' } )->all ) {
		push( @tasks, $self->_task_hash( $task, $targets ) );
		my $target = $targets->{ $task->instance_id };
		if ( $disrupts_guests && defined($target) && defined( $target->{guests}[0] ) ) {
			push( @hosting, { full_name => $target->{full_name}, guests => $target->{guests} } );
		}
	}
	my %result = (
		row        => $self->_job_row( $acl, $job ),
		tasks      => \@tasks,
		hosting    => \@hosting,
		dependents =>
			$self->{jobs}->dependents_for( [ map { $targets->{ $_->instance_id } } $job->tasks->all ], \@job_types ),
		outside_file_paths => $self->{jobs}->outside_file_paths_for(
			[
				map  { $targets->{ $_->instance_id } }
				grep { defined( $targets->{ $_->instance_id } ) } $job->tasks->all
			],
			\%opts
		),
	);
	$result{chain}              = $self->_chain_rows( $acl, $job, \%link_signatures ) if defined( $links[0] );
	$result{template_signature} = $signature                                          if defined($signature);

	return \%result;
} ## end sub cmd_job_create

# _job_check
#
# Builds the check passed to Monitoring::Sneck::DangerNoodle::Jobs->plan
# and create, refusing instances the user may not create the job for,
# or may not send its secrets to. A instance with cmdb_secrets, the
# password secrets a user_config job hands it from its CMDB system, also
# needs secret.use.
#
# Args...
#   - acl :: The ACL object.
#   - permission :: The job.create permission for the job type, or a
#     array ref of them, as for a multi job.
#   - details :: The job details, to see if they name any secrets.
#
# Returns a code ref taking a instance hash ref and returning true if
# allowed.
#
# Example...
#   my $check = _job_check( $acl, 'job.create.shell', { run => 'x', secret_env => { A => 'b' } } );
sub _job_check {
	my ( $acl, $permission, $details ) = @_;

	my @needed = ($permission);
	if ( ref($permission) eq 'ARRAY' ) {
		@needed = @{$permission};
	}
	my $secret_details = $details // {};
	my @secret_names = Monitoring::Sneck::DangerNoodle::Secrets::secret_names($secret_details);
	if (@secret_names) {
		push( @needed, 'secret.use' );
	}

	return sub {
		my ($instance) = @_;
		foreach my $needed (@needed) {
			return 0 if !$acl->allowed( $needed, $instance );
		}
		my $has_cmdb_secrets = defined( ( $instance->{cmdb_secrets} // [] )->[0] ) ? 1 : 0;
		if ($has_cmdb_secrets) {
			return 0 if !$acl->allowed( 'secret.use', $instance );
		}
		return 1;
	}; ## end sub
} ## end sub _job_check

# _dry_run_result
#
# Builds the result of a job.create or job.rerun dry run.
#
# Args...
#   - plan :: Hash ref from Monitoring::Sneck::DangerNoodle::Jobs->plan.
#   - values :: Hash ref of the job values to show.
#
# Returns a hash ref with dry_run set, values, and the full names of the
# targets, those of them offline, those left out as paused, spread, the
# full names of the targets to what each is spread by, with spread_by,
# those without a CMDB system using the default, going without, or left out, those the ACL would refuse, and stages,
# a array ref per stage, canaries first.
#
# Example...
#   return _dry_run_result( $plan, \%values );
#   # { dry_run => 1, values => {...}, targets => [...], offline => [], refused => [], stages => [ [...], [...] ] }
sub _dry_run_result {
	my ( $plan, $values ) = @_;

	my $names = sub {
		my ($instances) = @_;
		return [ map { $_->{full_name} } @{$instances} ];
	};

	my @stages;
	foreach my $stage ( @{ $plan->{stages} } ) {
		push( @stages, $names->($stage) );
	}

	return {
		dry_run        => 1,
		values         => $values,
		targets        => $names->( $plan->{matched} ),
		offline        => $names->( $plan->{offline} ),
		paused         => $names->( $plan->{paused} ),
		refusing       => $names->( $plan->{refusing} ),
		agent_current  => $names->( $plan->{agent_current} ),
		agent_unpacked => $names->( $plan->{agent_unpacked} ),
		refused        => $names->( $plan->{refused} ),
		stages         => \@stages,
		spread         => (
			defined( ( $values // {} )->{spread_by} )
			? {
				map {
					$_->{full_name} => Monitoring::Sneck::DangerNoodle::Jobs::spread_key( $_, $values->{spread_by} )
				}
				map { @{$_} } @{ $plan->{stages} }
				}
			: undef
		),
		cmdb_default        => $names->( $plan->{cmdb_default} ),
		cmdb_without        => $names->( $plan->{cmdb_without} ),
		cmdb_skipped        => $names->( $plan->{cmdb_skipped} ),
		hosting             => $plan->{hosting}            // [],
		dependents          => $plan->{dependents}         // [],
		outside_file_paths  => $plan->{outside_file_paths} // [],
		signatures_required => $plan->{signatures_required},
	};
} ## end sub _dry_run_result

# _chain_links
#
# Builds the chain links of a job.create, each from the template it
# names, checking the caller may create a job of each link's type. See
# Monitoring::Sneck::DangerNoodle::Templates LINKS.
#
# Args...
#   - acl :: The ACL object.
#   - links :: Undef or a array ref of links, hash refs of template, the
#     template's name, and when, after_reboot, reboot_timeout, and delay.
#   - signatures :: Optional hash ref, filled in with link positions to the
#     signature hash ref Templates signature_for gives for each, as they are
#     made.
#
# Returns a list of links for Monitoring::Sneck::DangerNoodle::Jobs
# create and plan_chain, as from
# Monitoring::Sneck::DangerNoodle::Templates resolve_links, each with
# check, from _job_check, and template_signature, using
# Templates signature_for, added, so those covered by their template's
# signature are not held. Dies if the links are not valid, a
# template does not exist, or a permission is missing.
#
# Example...
#   my @links = $self->_chain_links( $acl, [ { template => 'reboot' }, { template => 'verify', after_reboot => 1 } ] );
sub _chain_links {
	my ( $self, $acl, $links, $signatures ) = @_;

	$signatures //= {};
	my @resolved = $self->{templates}->resolve_links($links);
	foreach my $link (@resolved) {
		my $values = $link->{values};
		my @permissions
			= Monitoring::Sneck::DangerNoodle::Jobs::job_permissions( $values->{job_type}, $values->{job_details} );
		foreach my $permission (@permissions) {
			_deny($permission) if !$acl->has_permission($permission);
		}
		$link->{check}              = _job_check( $acl, \@permissions, $values->{job_details} );
		$link->{template_signature} = $self->_link_signature( $link->{check}, $signatures );
	} ## end foreach my $link (@resolved)

	return @resolved;
} ## end sub _chain_links

# _link_signature
#
# Makes the template_signature code ref of a chain link, see
# Monitoring::Sneck::DangerNoodle::Jobs create, so one covered by its
# template's signature is not held. The template's own links are not
# compared, as a link's are not used.
#
# Args...
#   - check :: The link's check, from _job_check.
#   - signatures :: Hash ref, filled in with the link's position to the
#     signature hash ref Templates signature_for gives, as it is made.
#
# Returns a code ref taking the link's job values and position, and
# returning what Templates signature_for does.
#
# Example...
#   my $code = $self->_link_signature( $check, \%signatures );
#   my $covered = $code->( \%link_opts, 1 );    # { signed => ..., signature => { used => 1, why => undef } }
sub _link_signature {
	my ( $self, $check, $signatures ) = @_;

	return sub {
		my ( $link_opts, $position ) = @_;
		my $covered = $self->{templates}->signature_for( opts => $link_opts, check => $check );
		$signatures->{$position} = $covered->{signature};
		return $covered;
	};
} ## end sub _link_signature

# _chain_rows
#
# The rows of the links after the first job of a chain just made, for
# the result of job.create or job.rerun.
#
# Args...
#   - acl :: The ACL object.
#   - head :: The first job's row.
#   - signatures :: Hash ref of link positions to the signature hash ref
#     each got, as _link_signature fills in.
#
# Returns a array ref of job rows, as _job_row gives, in chain order, each
# with template_signature, its signature hash ref or undef.
#
# Example...
#   my $chain = $self->_chain_rows( $acl, $job, \%signatures );
#   # [ { id => 43, chain_position => 1, ..., template_signature => { used => 1, why => undef } } ]
sub _chain_rows {
	my ( $self, $acl, $head, $signatures ) = @_;

	my @chain;
	my $links = $self->{schema}->resultset('Job')
		->search( { chain_head_id => $head->id, chain_position => { '>' => 0 } }, { order_by => 'chain_position' } );
	foreach my $link ( $links->all ) {
		my $link_row = $self->_job_row( $acl, $link );
		$link_row->{template_signature} = $signatures->{ $link->chain_position };
		push( @chain, $link_row );
	}

	return \@chain;
} ## end sub _chain_rows

# _dry_run_chain
#
# Turns what plan_chain returns into what a dry run of job.create shows
# for a chain.
#
# Args...
#   - links :: The array ref from
#     Monitoring::Sneck::DangerNoodle::Jobs plan_chain.
#
# Returns a array ref with a hash ref per link of position, name,
# job_type, template_id, when, after_reboot, reboot_timeout, delay,
# barrier, require, only_succeeded, delegate, stages, full names per
# stage, for, the full names a delegated link runs for, or undef,
# targets, refusing, refused, and cmdb_without, the last four full
# names, signatures_required, and template_signature, as
# Templates signature_for gives, or undef.
#
# Example...
#   my $chain = _dry_run_chain( $self->{jobs}->plan_chain( matched => $plan->{matched}, links => \@links ) );
#   # [ { position => 1, name => 'reboot', job_type => 'reboot', when => 'succeeded', targets => ['www:web:web-01'], ... } ]
sub _dry_run_chain {
	my ($links) = @_;

	my $names = sub {
		my ($instances) = @_;
		return [ map { $_->{full_name} } @{$instances} ];
	};

	my @chain;
	foreach my $link ( @{$links} ) {
		my $plan = $link->{plan};
		push(
			@chain,
			{
				position    => $link->{position},
				name        => $link->{values}{name},
				job_type    => $link->{values}{job_type},
				template_id => $link->{values}{template_id},
				%{ $link->{link} },
				targets             => $names->( $plan->{matched} ),
				stages              => [ map { $names->($_) } @{ $plan->{stages} } ],
				for                 => $link->{for} ? $names->( $link->{for} ) : undef,
				refusing            => $names->( $plan->{refusing} ),
				refused             => $names->( $plan->{refused} ),
				cmdb_without        => $names->( $plan->{cmdb_without} ),
				signatures_required => $plan->{signatures_required},
				template_signature  => $link->{signature}{signature},
			}
		);
	} ## end foreach my $link ( @{$links} )

	return \@chain;
} ## end sub _dry_run_chain

sub cmd_job_cancel {
	my ( $self, $call ) = @_;

	my $id = $call->{args}{id} // '';
	# dies if it is not a job ID or there is no such job
	$self->_find_by_id( 'Job', $id, 'job' );
	_deny( 'job.cancel', 'job ' . $id ) if !$self->_job_allowed( $call->{acl}, 'job.cancel', $id );

	return { canceled => $self->{jobs}->cancel( $id, $call->{who} ) };
} ## end sub cmd_job_cancel

# Advisory lock key held while a chain is rerun, so two at once can not
# both find nothing going. "DNRR".
my $CHAIN_RERUN_LOCK = 0x444e5252;

# The staging options of job.rerun.
my @RERUN_STAGING
	= qw(canary canary_count batch spread_by max_failures sneckary sneckary_timeout verify_gate soak soak_fail);

sub cmd_job_rerun {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};

	my $id = $args->{id} // '';
	my $job = $self->_find_by_id( 'Job', $id, 'job' );
	my $with_links = $args->{with_links} ? 1 : 0;
	my $position   = $job->chain_position;
	if ( $with_links && !defined( $job->chain_head_id ) ) {
		die( 'job ' . $id . ' is not part of a chain' . "\n" );
	}
	# Alone, a link would lose what it followed, so would run out of turn.
	if ( !$with_links && defined($position) && $position > 0 ) {
		my $instead
			= 'rerun it with the links after it, dangernoodle job rerun '
			. $id
			. ' --with-links, or make a job from its template';
		if ( defined( $job->template_id ) && defined( $job->template ) ) {
			$instead .= ', dangernoodle job create -T ' . $job->template->name;
		}
		die(      'job '
				. $id
				. ' is link '
				. $position
				. ' of the chain of job '
				. ( $job->chain_head_id // 'unknown' )
				. ', and a chain link can not be rerun alone, '
				. $instead
				. "\n" );
	} ## end if ( !$with_links && defined($position) &&...)
	_deny( 'job.list', 'job ' . $id ) if !$self->_job_allowed( $acl, 'job.list', $id );
	my @permissions = Monitoring::Sneck::DangerNoodle::Jobs::job_permissions( $job->job_type, $job->job_details );
	foreach my $permission (@permissions) {
		_deny($permission) if !$acl->has_permission($permission);
	}

	# A delegated job, a link or the first of a chain rerun from one, reruns
	# delegated, or it would run for nobody.
	my $job_link  = $job->chain_link // {};
	my $delegated = $job_link->{delegate} ? 1 : 0;
	if ($delegated) {
		foreach my $key (@RERUN_STAGING) {
			next if !defined( $args->{$key} );
			die(      '"'
					. $key
					. '" is not for job '
					. $id
					. ', as it is delegated, running one task per instance on its one target'
					. "\n" );
		}
	} ## end if ($delegated)
	my @link_jobs;
	if ($with_links) {
		$self->_chain_rerun_check($job);
		@link_jobs
			= $self->{schema}->resultset('Job')
			->search( { chain_head_id => $job->chain_head_id, chain_position => { '>' => $position } },
				{ order_by => 'chain_position' } )
			->all;
	}

	# A delegated job's instances are those it ran for. A link's tasks its
	# chain never released never reached it.
	my $chain_instance = $delegated ? 'for_instance_id' : 'instance_id';
	my %search         = ( job_id => $id, instance_id => { '!=' => undef } );
	$search{for_instance_id} = { '!=' => undef }                 if $delegated;
	if ( $args->{failed} ) {
		$search{state} = { -in => [ sort( keys(%Monitoring::Sneck::DangerNoodle::Jobs::FAILED_STATES) ) ] };
	}
	if ( $with_links && $position > 0 ) {
		$search{-or} = [ { state => { '!=' => 'canceled' } }, { released_at => { '!=' => undef } } ];
	}
	my @instance_ids = $self->{schema}->resultset('Task')->search( \%search )->get_column($chain_instance)->all;
	if ( !defined( $instance_ids[0] ) ) {
		my $which = '';
		if ( $args->{failed} ) {
			$which = 'failed ';
		}
		die( 'job ' . $id . ' has no ' . $which . 'tasks on existing instances to rerun' . "\n" );
	}

	my %columns = $job->get_inflated_columns;
	my %opts;
	foreach my $column (
		qw(name description note ticket_id job_type job_details group_targets_primary_only needs_reboot pickup_timeout
		run_timeout stream skip_offline template_id cmdb_files cmdb_env cmdb_env_prefix allow_missing_cmdb default_cmdb var_targets inventory_targets),
		@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS
		)
	{
		$opts{$column} = $columns{$column};
	}
	if ( defined( $args->{skip_offline} ) ) {
		$opts{skip_offline} = $args->{skip_offline} ? 1 : 0;
	}
	foreach my $key ( @RERUN_STAGING, 'include_paused' ) {
		$opts{$key} = $args->{$key} if defined( $args->{$key} );
	}
	# A barrier keeps its batches, as it would later in the chain, unless
	# staged anew. Canaries are not kept, as they may not be among those
	# rerun.
	if ( $with_links && $job_link->{barrier} && !grep { defined( $args->{$_} ) } @RERUN_STAGING ) {
		foreach my $key (qw(batch spread_by max_failures)) {
			$opts{$key} = $columns{$key} if defined( $columns{$key} );
		}
	}
	# A delegated job runs on its targets again, once for each.
	if ($delegated) {
		$opts{delegate_for} = \@instance_ids;
	} else {
		$opts{instance_ids} = \@instance_ids;
	}
	$opts{rerun_of}    = $job->id;
	$opts{job_details} = _rerun_details( $opts{job_type}, $opts{job_details} );
	my $check = _job_check( $acl, \@permissions, $opts{job_details} );
	# Acting for those instances, it needs the permission on them too, as
	# its job type, not only on its one target.
	if ($delegated) {
		my %for     = map  { $_ => 1 } @instance_ids;
		my @refused = grep { $for{ $_->{id} } && !$check->($_) } @{ $self->{jobs}->instances };
		if ( defined( $refused[0] ) ) {
			die( 'permission denied for: ' . join( ', ', map { $_->{full_name} } @refused ) . "\n" );
		}
	}
	my %link_signatures;
	my @links = $self->_rerun_links( $acl, \@link_jobs, \%link_signatures );
	# A signed template's job is only covered with the links it pinned. A
	# link reruns covered as any link is, as its chain reached it, so the
	# first job ran signed or covered. The first job rerun with its links
	# is compared against those links, as they were made.
	my $job_links;
	if ( !$with_links ) {
		$job_links = [];
	} elsif ( $position == 0 ) {
		# As a template keeps them. A link whose template is gone gets a
		# template name that can never match.
		$job_links = [];
		foreach my $link_job (@link_jobs) {
			my $template = defined( $link_job->template_id ) ? $link_job->template : undef;
			push(
				@{$job_links},
				{ %{ $link_job->chain_link // {} }, template => defined($template) ? $template->name : '' }
			);
		}
	} ## end elsif ( $position == 0 )

	if ( $args->{dry_run} ) {
		my $plan   = $self->{jobs}->plan( %opts, check => $check );
		my %values = %opts;
		delete( $values{template_id} );
		delete( $values{instance_ids} );
		delete( $values{delegate_for} );
		$values{job_details} = $plan->{details};
		my $result  = _dry_run_result( $plan, \%values );
		my $matched = $plan->{matched};

		if ($delegated) {
			Monitoring::Sneck::DangerNoodle::Jobs::delegate_check( $plan, $opts{name}, $opts{job_type} );
			my %for = map { $_ => 1 } @instance_ids;
			$matched = [ grep { $for{ $_->{id} } } @{ $self->{jobs}->instances } ];
			$result->{for} = [ map { $_->{full_name} } @{$matched} ];
		}
		if ( defined( $links[0] ) ) {
			$result->{chain} = _dry_run_chain( $self->{jobs}->plan_chain( matched => $matched, links => \@links ) );
		}
		my $signature
			= $self->{templates}->signature_for( opts => \%opts, check => $check, links => $job_links )->{signature};
		$result->{template_signature} = $signature if defined($signature);
		return $result;
	} ## end if ( $args->{dry_run} )

	my $template_check  = $self->{templates}->signature_for( opts => \%opts, check => $check, links => $job_links );
	my $template_signed = $template_check->{signed};
	my $signature       = $template_check->{signature};
	my $rerun;
	$self->{schema}->txn_do(
		sub {
			# Checked again under the lock, as another may have started since.
			if ($with_links) {
				$self->{schema}->storage->dbh_do(
					sub {
						my ( $storage, $dbh ) = @_;
						$dbh->do( 'SELECT pg_advisory_xact_lock(?)', undef, $CHAIN_RERUN_LOCK );
					}
				);
				$self->_chain_rerun_check($job);
			}
			$rerun = $self->{jobs}->create(
				%opts,
				created_by      => $call->{who},
				check           => $check,
				template_signed => $template_signed,
				links           => \@links,
			);
		}
	);
	my $targets = $self->_instance_targets;
	my @tasks;
	foreach my $task ( $rerun->tasks->search( {}, { order_by => 'id' } )->all ) {
		push( @tasks, $self->_task_hash( $task, $targets ) );
	}
	my %result = (
		row   => $self->_job_row( $acl, $rerun ),
		tasks => \@tasks,
	);
	$result{chain}              = $self->_chain_rows( $acl, $rerun, \%link_signatures ) if defined( $links[0] );
	$result{template_signature} = $signature                                            if defined($signature);

	return \%result;
} ## end sub cmd_job_rerun

# _rerun_links
#
# Builds the chain links for rerunning a chain from one of its jobs, see
# cmd_job_rerun, each from the job that link made before, as job.rerun
# copies a job, rather than from its template now.
#
# Args...
#   - acl :: The ACL object.
#   - link_jobs :: Array ref of the job rows after the one rerun, in chain
#     order.
#   - signatures :: Hash ref, filled in as for _chain_links.
#
# Returns a list of links as _chain_links does, each also with rerun_of,
# the ID of the job it was made from. Dies if a permission is missing.
#
# Example...
#   my @links = $self->_rerun_links( $acl, [ $verify_job ], \%signatures );
#   # ( { values => { job_type => 'shell', ... }, when => 'succeeded', after_reboot => 1, rerun_of => 44, ... } )
sub _rerun_links {
	my ( $self, $acl, $link_jobs, $signatures ) = @_;

	my @links;
	foreach my $link_job ( @{$link_jobs} ) {
		my %columns = $link_job->get_inflated_columns;
		my %values;
		foreach my $field (
			@Monitoring::Sneck::DangerNoodle::Jobs::LINK_JOB_FIELDS,
			@Monitoring::Sneck::DangerNoodle::Jobs::BARRIER_JOB_FIELDS
			)
		{
			$values{$field} = $columns{$field};
		}
		$values{job_details} = _rerun_details( $values{job_type}, $values{job_details} );
		my @permissions
			= Monitoring::Sneck::DangerNoodle::Jobs::job_permissions( $values{job_type}, $values{job_details} );
		foreach my $permission (@permissions) {
			_deny($permission) if !$acl->has_permission($permission);
		}
		my $check = _job_check( $acl, \@permissions, $values{job_details} );
		push(
			@links,
			{
				%{ $link_job->chain_link // {} },
				values             => \%values,
				check              => $check,
				template_signature => $self->_link_signature( $check, $signatures ),
				rerun_of           => $link_job->id,
			}
		);
	} ## end foreach my $link_job ( @{$link_jobs} )

	return @links;
} ## end sub _rerun_links

# _rerun_details
#
# The job details to rerun a job with, less what the server filled in
# when it was made. A keyring_update job's keys and expiry are filled in
# again from the key table, not handed out as they were.
#
# Args...
#   - job_type :: The job's type.
#   - details :: Hash ref of its details, as stored, or undef.
#
# Returns a new hash ref of the details, or undef if given undef.
#
# Example...
#   my $details = _rerun_details( 'keyring_update', { users => ['jdoe'], keys => [...], not_after => undef } );
#   # { users => ['jdoe'] }
sub _rerun_details {
	my ( $job_type, $details ) = @_;

	return $details if !defined($details) || $job_type ne 'keyring_update';
	my %rerun_details = %{$details};
	delete( $rerun_details{keys} );
	delete( $rerun_details{not_after} );

	return \%rerun_details;
} ## end sub _rerun_details

# _chain_rerun_check
#
# Dies unless a chain may be rerun from one of its jobs, see
# cmd_job_rerun. No job of it, nor of any chain rerun from it or it was
# rerun from, however far back, may be waiting, running, or halted and not
# canceled, as a halted one may be released, so no instance is in two
# chains at once.
#
# Args...
#   - job :: The job row being rerun, part of a chain.
#
# Returns nothing.
#
# Example...
#   $self->_chain_rerun_check($job);
sub _chain_rerun_check {
	my ( $self, $job ) = @_;

	my $going = $self->{schema}->storage->dbh_do(
		sub {
			my ( $storage, $dbh ) = @_;
			return $dbh->selectrow_hashref(
				q{WITH RECURSIVE edges AS (
					SELECT a.chain_head_id AS x, b.chain_head_id AS y
					FROM jobs a JOIN jobs b ON b.rerun_of = a.id
					WHERE a.chain_head_id IS NOT NULL AND b.chain_head_id IS NOT NULL
				), family ( head ) AS (
					SELECT ?::bigint
					UNION
					SELECT CASE WHEN e.x = f.head THEN e.y ELSE e.x END
					FROM edges e JOIN family f ON f.head IN ( e.x, e.y )
				)
				SELECT j.id, j.chain_head_id, j.halted FROM jobs j JOIN family f ON j.chain_head_id = f.head
				WHERE j.state IN ( 'pending', 'in_progress' ) OR ( j.halted AND NOT j.cancel )
				ORDER BY j.id LIMIT 1},
				undef, $job->chain_head_id
			);
		}
	);
	return if !defined($going);
	my $how = $going->{halted} ? 'is halted' : 'is still going';
	die(      'job '
			. $going->{id}
			. ' of the chain of job '
			. $going->{chain_head_id} . ' '
			. $how
			. ', so job '
			. $job->id
			. ' can not be rerun with its links until that chain is done or canceled'
			. "\n" );
} ## end sub _chain_rerun_check

sub cmd_job_release {
	my ( $self, $call ) = @_;

	my $id = $call->{args}{id} // '';
	my $job = $self->_find_by_id( 'Job', $id, 'job' );
	foreach
		my $permission ( Monitoring::Sneck::DangerNoodle::Jobs::job_permissions( $job->job_type, $job->job_details ) )
	{
		_deny( $permission, 'job ' . $id ) if !$self->_job_allowed( $call->{acl}, $permission, $id );
	}

	my $stage = eval { $self->{jobs}->release( $id, $call->{who} ) };
	if ($EVAL_ERROR) {
		my $error = strip_error($EVAL_ERROR);
		$error =~ s/\A\{UNKNOWN\}:\s*//;
		die( $error . "\n" );
	}
	$job->discard_changes;

	return { released => $stage, row => _row_hash( $job, [ 'job_details', 'signed_payload' ] ) };
} ## end sub cmd_job_release

sub cmd_job_sign {
	my ( $self, $call ) = @_;

	my $id = $call->{args}{id} // '';
	# dies if it is not a job ID or there is no such job
	$self->_find_by_id( 'Job', $id, 'job' );
	_deny( 'job.sign', 'job ' . $id ) if !$self->_job_allowed( $call->{acl}, 'job.sign', $id );

	my $signed = eval { $self->{jobs}->sign( $id, $call->{args}{signature}, $call->{who}, $call->{ctx}->username ) };
	if ($EVAL_ERROR) {
		my $error = strip_error($EVAL_ERROR);
		$error =~ s/\A\{UNKNOWN\}:\s*//;
		$error =~ s/\n+\z//;
		die( $error . "\n" );
	}
	my $job = $self->{schema}->resultset('Job')->find($id);

	my %result = %{$signed};
	$result{row} = _row_hash( $job, [ 'job_details', 'signed_payload', 'signing' ] );

	return \%result;
} ## end sub cmd_job_sign

sub cmd_job_cmdb {
	my ( $self, $call ) = @_;

	my $id = $call->{args}{id} // '';
	my $job = $self->_find_by_id( 'Job', $id, 'job' );
	my $targets = $self->_instance_targets;
	foreach my $permission ( 'job.sign', 'cmdb.list' ) {
		_deny( $permission, 'job ' . $id ) if !$self->_job_allowed( $call->{acl}, $permission, $id, $targets );
	}

	my @rows;
	my %job_columns = $job->get_inflated_columns;
	my $uses_cmdb   = $self->{cmdb}->uses_cmdb( \%job_columns );
	my @tasks       = $job->tasks->search( { instance_id => { '!=' => undef } }, { order_by => 'id' } )->all;
	foreach my $task (@tasks) {
		my $target = $targets->{ $task->instance_id };
		next if !defined($target);
		my %row = (
			full_name => $target->{full_name},
			system    => undef,
			files     => {},
			env       => {},
			error     => undef,
		);
		if ($uses_cmdb) {
			my $system = $self->{cmdb}->system_for( $task->instance_id, $job->default_cmdb );
			if ( defined($system) ) {
				$row{system} = $system->full_name;
			}
			# Given the job's details, as a config job's flags go in its
			# config, and a multi job's are filled in per step.
			my $given     = $job->job_details // {};
			my $delivered = eval { $self->{cmdb}->deliver( $job, $given, $task->instance_id, secrets => 0 ) };
			if ($EVAL_ERROR) {
				$row{error} = strip_error($EVAL_ERROR);
			} else {
				if ( $job->job_type eq 'multi' ) {
					my @step_data = _step_cmdb_data( $given, $delivered );
					$row{files} = $step_data[0];
					$row{env}   = $step_data[1];
					push( @rows, \%row );
					next;
				}
				# Only what was filled in, not what the job has of its own.
				foreach my $kind ( 'files', 'env' ) {
					my $own = $given->{$kind} // {};
					foreach my $item ( keys( %{ $delivered->{$kind} // {} } ) ) {
						next if exists( $own->{$item} );
						$row{$kind}{$item} = $delivered->{$kind}{$item};
					}
				}
			} ## end else [ if ($EVAL_ERROR) ]
		} ## end if ($uses_cmdb)
		push( @rows, \%row );
	} ## end foreach my $task (@tasks)

	return { uses_cmdb => $uses_cmdb, rows => \@rows };
} ## end sub cmd_job_cmdb

# _step_cmdb_data
#
# Collects the CMDB files and env filled in for each step of a multi job,
# for job.cmdb, named STEP/NAME as they are pinned when signed.
#
# Args...
#   - details :: The job details, with steps.
#   - delivered :: The same, after the CMDB configs were filled in.
#
# Returns a list of hash refs, of files and of env, names to what was
# filled in, leaving out what the steps had of their own.
#
# Example...
#   my ( $files, $env ) = _step_cmdb_data( $job->job_details, $delivered );
#   # ( { 'pkgs/config.json' => 'eyJ...' }, {} )
sub _step_cmdb_data {
	my ( $details, $delivered ) = @_;

	my %given;
	if ( defined( $details->{steps} ) ) {
		foreach my $given_step ( @{ $details->{steps} } ) {
			my $step_name = $given_step->{name} // '';
			my $step_details = $given_step->{details} // {};
			$given{$step_name} = $step_details;
		} ## end foreach my $given_step ( @{ $details->{steps} })
	} ## end if ( defined( $details->{steps} ) )
	my %data = (
		files => {},
		env   => {},
	);
	foreach my $step ( @{ $delivered->{steps} // [] } ) {
		my $name = $step->{name} // '';
		foreach my $kind ( 'files', 'env' ) {
			my $own = $given{$name}{$kind} // {};
			foreach my $item ( keys( %{ $step->{details}{$kind} // {} } ) ) {
				next if exists( $own->{$item} );
				$data{$kind}{ $name . '/' . $item } = $step->{details}{$kind}{$item};
			}
		}
	} ## end foreach my $step ( @{ $delivered->{steps} // []...})

	return ( $data{files}, $data{env} );
} ## end sub _step_cmdb_data

sub cmd_job_results {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};

	my $id = $args->{id} // '';
	my $job = $self->_find_by_id( 'Job', $id, 'job' );
	my $which = $args->{which} // 'combined';
	if ( $which !~ /\A(?:stdout|stderr|combined)\z/ ) {
		die( '"which" must be stdout, stderr, or combined' . "\n" );
	}
	my $lines = $args->{lines} // 5;
	if ( ref($lines) || $lines !~ /\A[0-9]+\z/ ) {
		die( '"lines" must be 0 or a positive integer' . "\n" );
	}
	my $tail = $args->{tail} ? 1 : 0;

	my $targets = $self->_instance_targets;
	foreach my $permission (qw(job.list job.results)) {
		_deny( $permission, 'job ' . $id ) if !$self->_job_allowed( $acl, $permission, $id, $targets );
	}

	my %groups;
	foreach my $task ( $job->tasks->search( {}, { order_by => 'id' } )->all ) {
		my $path = File::Spec->catfile( $self->{dn}->results_dir( $job->id, $task->id ), $which );
		my ( $digest, $head, $size ) = _output_digest( $path, $lines, $tail );
		my @key_parts = ( $task->state, $task->exit, $task->sneckary, $task->rolled_back, $task->verify, $digest );
		foreach my $key_part (@key_parts) {
			if ( !defined($key_part) ) {
				$key_part = '';
			}
		}
		my $key = join( "\0", @key_parts );
		if ( !defined( $groups{$key} ) ) {
			$groups{$key} = {
				state       => $task->state,
				exit        => $task->exit,
				sneckary    => $task->sneckary,
				rolled_back => $task->rolled_back,
				verify      => $task->verify,
				digest      => $digest,
				size        => $size,
				output      => $head,
				count       => 0,
			};
		} ## end if ( !defined( $groups{$key} ) )
		my $group = $groups{$key};
		$group->{count}++;
		push( @{ $group->{task_ids} }, $task->id );
		my $instance_id = $task->instance_id;
		if ( defined($instance_id) && defined( $targets->{$instance_id} ) ) {
			push( @{ $group->{instances} }, $targets->{$instance_id}{full_name} );
		} else {
			push( @{ $group->{instances} }, 'deleted instance' );
		}
		my $sneckary_detail = $task->sneckary_detail;
		if ( defined($sneckary_detail) ) {
			if ( !defined( $group->{sneckary_details} ) ) {
				$group->{sneckary_details} = [];
			}
			my $already_listed = first { $_ eq $sneckary_detail } @{ $group->{sneckary_details} };
			if ( !defined($already_listed) ) {
				push( @{ $group->{sneckary_details} }, $sneckary_detail );
			}
		}
	} ## end foreach my $task ( $job->tasks->search( {}, { order_by...}))

	my @groups = sort { $b->{count} <=> $a->{count} || $a->{state} cmp $b->{state} } values(%groups);

	return {
		job    => _row_hash( $job, [ 'job_details', 'signed_payload' ] ),
		which  => $which,
		tail   => $tail,
		groups => \@groups
	};
} ## end sub cmd_job_results

# _output_digest
#
# Hashes a saved output file and reads the start or end of it, for
# grouping tasks by output in job.results.
#
# Args...
#   - path :: The output file.
#   - lines :: How many lines to read.
#   - tail :: If true, the lines are the last ones rather than the first.
#
# Returns a list of the SHA-256 hex digest, or undef if there is no file,
# the lines as text, with invalid UTF-8 replaced and any line over 4096
# bytes cut there with ... after it, and the size in bytes.
#
# Example...
#   my ( $digest, $head, $size ) = _output_digest( '/var/db/dangernoodle/results/4-9/combined', 5 );
#   my ( $digest, $last, $size ) = _output_digest( '/var/db/dangernoodle/results/4-9/combined', 5, 1 );
sub _output_digest {
	my ( $path, $lines, $tail ) = @_;

	return ( undef, '', 0 ) if !-f $path;

	open( my $fh, '<:raw', $path ) or return ( undef, '', 0 );
	my $digest = Digest::SHA->new(256)->addfile($fh)->hexdigest;
	my $size   = -s $fh;

	my $excerpt = '';
	if ($tail) {
		$excerpt = _last_lines( $fh, $size, $lines );
	} else {
		seek( $fh, 0, 0 );
		my $lines_read = 0;
		while ( $lines_read < $lines ) {
			$lines_read++;
			my $line = <$fh>;
			last if !defined($line);
			$excerpt .= $line;
		}
	} ## end else [ if ($tail) ]
	close($fh);

	# one huge line should not swamp the output
	$excerpt =~ s/^(.{4096}).+$/$1.../mg;

	return ( $digest, decode( 'UTF-8', $excerpt ), $size );
} ## end sub _output_digest

# _last_lines
#
# Reads the last lines of an open file by seeking back from its end in
# chunks, so a big output is not read through again from the start.
#
# Args...
#   - fh :: A handle open for reading in raw mode. Its position is moved.
#   - size :: The file size in bytes.
#   - lines :: How many lines from the end to return.
#
# Returns them as one string of the bytes as they are in the file, with
# the newline of the last line if it has one. A last line with no newline
# counts as a line. Fewer than asked for, or nothing, if the file is short.
#
# Example...
#   my $last = _last_lines( $fh, -s $fh, 5 );
sub _last_lines {
	my ( $fh, $size, $lines ) = @_;

	return '' if $lines < 1;

	# Read back until there are more newlines than lines wanted, the extra
	# being the one that ends the line before them, or the start is reached.
	my $buffer   = '';
	my $newlines = 0;
	my $position = $size;
	while ( $position > 0 && $newlines <= $lines ) {
		my $read_size = $position < 8192 ? $position : 8192;
		$position -= $read_size;
		seek( $fh, $position, 0 );
		read( $fh, my $chunk, $read_size );
		$newlines += ( $chunk =~ tr/\n// );
		$buffer = $chunk . $buffer;
	}

	# Walk back a newline per line wanted, a newline ending the file being
	# the end of the last line rather than the start of an empty one.
	my $newline_at = length($buffer);
	$newline_at-- if $newline_at && substr( $buffer, -1 ) eq "\n";
	foreach ( 1 .. $lines ) {
		last if $newline_at < 0;
		$newline_at = $newline_at > 0 ? rindex( $buffer, "\n", $newline_at - 1 ) : -1;
	}

	return substr( $buffer, $newline_at + 1 );
} ## end sub _last_lines

sub cmd_job_history {
	my ( $self, $call ) = @_;

	my $id = $call->{args}{id} // '';
	if ( $id !~ /\A[0-9]+\z/ ) {
		die( '"id" must be a job ID' . "\n" );
	}
	_deny( 'job.list', 'job ' . $id ) if !$self->_job_allowed( $call->{acl}, 'job.list', $id );

	return $self->_history( 'JobHistory', 'job_id', $id, ['signed_payload'] );
} ## end sub cmd_job_history

# _find_task
#
# Finds a task and checks a permission for its instance.
#
# Args...
#   - call :: The call hash ref. The task ID is in args.id.
#   - permission :: The permission, such as 'job.results'.
#
# Returns the Task row. Dies if it does not exist or is refused.
#
# Example...
#   my $task = $self->_find_task( $call, 'job.results' );
sub _find_task {
	my ( $self, $call, $permission ) = @_;

	my $id   = $call->{args}{id} // '';
	my $task = $self->_find_by_id( 'Task', $id, 'task' );

	my $target;
	if ( defined( $task->instance_id ) ) {
		$target = $self->_instance_target( $task->instance_id );
	}
	_deny( $permission, 'task ' . $id ) if !$call->{acl}->allowed( $permission, $target // {} );

	return $task;
} ## end sub _find_task

# _task_rs
#
# Returns a Task resultset for task.list and task.show, with its job
# prefetched and the waited and ran seconds selected as extra columns.
#
# Args...
#   - search :: Optional search hash ref.
#   - attrs :: Optional attrs hash ref, such as order_by, rows, and offset.
#
# Returns the resultset. Each row has waited, from release to pickup, and
# ran, from start to end, readable via get_column, undef until known.
#
# Example...
#   my $task = $self->_task_rs( { 'me.id' => 1337 } )->single;
#   $task->get_column('ran');    # 12.345
sub _task_rs {
	my ( $self, $search, $attrs ) = @_;

	return $self->{schema}->resultset('Task')->search(
		$search // {},
		{
			prefetch  => 'job',
			'+select' => [
				\'extract(epoch FROM me.pickup_time - me.released_at)',
				\'extract(epoch FROM me.end_time - me.start_time)',
			],
			'+as' => [ 'waited', 'ran' ],
			%{ $attrs // {} },
		}
	);
} ## end sub _task_rs

# _task_summary
#
# Builds the hash returned for each task by task.list and task.show.
#
# Args...
#   - row :: A Task row from _task_rs.
#   - targets :: Hash ref from _instance_targets.
#
# Returns a hash ref of the task columns plus full_name, as from
# _task_hash, waited and ran in whole seconds or undef, and job, a hash
# ref of the id, name, job_type, state, halted, stage, stages, canary,
# and canary_count of its job.
#
# Example...
#   $self->_task_summary( $row, $targets );
#   # { id => 1337, job_id => 42, full_name => 'www:web:host1', state => 'ok', ran => 12,
#   #   job => { id => 42, name => 'uptime', job_type => 'shell', ... }, ... }
sub _task_summary {
	my ( $self, $row, $targets ) = @_;

	my $hash = $self->_task_hash( $row, $targets );
	foreach my $key ( 'waited', 'ran' ) {
		my $seconds = $row->get_column($key);
		$hash->{$key} = undef;
		if ( defined($seconds) ) {
			$hash->{$key} = int($seconds);
		}
	}
	my $job = $row->job;
	$hash->{job} = _columns_hash( $job, qw(id name job_type state halted stage stages canary canary_count) );

	return $hash;
} ## end sub _task_summary

sub cmd_task_list {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};
	_deny('job.list') if !$acl->has_permission('job.list');

	my $limit  = $args->{limit}  // 50;
	my $offset = $args->{offset} // 0;
	if ( ref($limit) || $limit !~ /\A[1-9][0-9]*\z/ ) {
		die( '"limit" must be a positive integer' . "\n" );
	}
	if ( ref($offset) || $offset !~ /\A[0-9]+\z/ ) {
		die( '"offset" must be 0 or a positive integer' . "\n" );
	}

	my @and;
	my $states = _string_array( $args->{states}, 'states' );
	push( @and, { 'me.state' => { -in => $states } } ) if defined( $states->[0] );
	if ( $args->{failed} ) {
		my @failed_states = sort( keys(%Monitoring::Sneck::DangerNoodle::Jobs::FAILED_STATES) );
		push( @and, { 'me.state' => { -in => \@failed_states } } );
	}
	if ( defined( $args->{job_id} ) ) {
		if ( ref( $args->{job_id} ) || $args->{job_id} !~ /\A[0-9]+\z/ ) {
			die( '"job_id" must be a job ID' . "\n" );
		}
		push( @and, { 'me.job_id' => $args->{job_id} } );
	}
	if ( defined( $args->{job_type} ) ) {
		die( '"job_type" must be a string' . "\n" ) if ref( $args->{job_type} );
		push( @and, { 'job.job_type' => $args->{job_type} } );
	}
	foreach my $pair ( [ since => '>=' ], [ until => '<=' ] ) {
		my ( $key, $op ) = @{$pair};
		next if !defined( $args->{$key} );
		my $valid = $self->{schema}->valid_time( $args->{$key} );
		die( '"' . $key . '" is not a valid time' . "\n" ) if !$valid;
		push( @and, { 'me.ctime' => { $op => \[ '?::timestamptz', $args->{$key} ] } } );
	}

	my $targets      = $self->_instance_targets;
	my $instance_ids = _filtered_instance_ids( $args, $targets, $self->{schema} );
	push( @and, { 'me.instance_id' => { -in => $instance_ids } } ) if defined($instance_ids);

	# Limiting by the instances the user may see in SQL lets the database
	# do the paging. Tasks whose instance was deleted only pass for users
	# with a unscoped entry, as with _job_allowed.
	if ( !$acl->is_admin ) {
		my @allowed;
		foreach my $instance_id ( sort { $a <=> $b } keys( %{$targets} ) ) {
			next if !$acl->allowed( 'job.list', $targets->{$instance_id} );
			push( @allowed, $instance_id );
		}
		my @visible = ( { 'me.instance_id' => { -in => \@allowed } } );
		push( @visible, { 'me.instance_id' => undef } ) if $acl->allowed( 'job.list', {} );
		push( @and,     { -or              => \@visible } );
	} ## end if ( !$acl->is_admin )

	my %task_search;
	if (@and) {
		$task_search{-and} = \@and;
	}
	my %task_attrs = (
		order_by => { -desc => 'me.id' },
		rows     => $limit,
		offset   => $offset,
	);
	my @rows;
	foreach my $task ( $self->_task_rs( \%task_search, \%task_attrs )->all ) {
		push( @rows, $self->_task_summary( $task, $targets ) );
	}

	return { rows => \@rows };
} ## end sub cmd_task_list

sub cmd_task_show {
	my ( $self, $call ) = @_;

	my $task    = $self->_find_task( $call, 'job.list' );
	my $targets = {};
	if ( defined( $task->instance_id ) ) {
		$targets = $self->_instance_targets( [ $task->instance_id ] );
	}
	my $row = $self->_task_summary( $self->_task_rs( { 'me.id' => $task->id } )->single, $targets );
	my $job = delete( $row->{job} );

	return { row => $row, job => $job };
} ## end sub cmd_task_show

sub cmd_task_history {
	my ( $self, $call ) = @_;

	my $task = $self->_find_task( $call, 'job.list' );

	return $self->_history( 'TaskHistory', 'task_id', $task->id );
}

sub cmd_task_output {
	my ( $self, $call ) = @_;

	my $args   = $call->{args};
	my $stream = $args->{stream} // 'combined';
	if ( $stream !~ /\A(?:stdout|stderr|combined)\z/ ) {
		die( '"stream" must be stdout, stderr, or combined' . "\n" );
	}
	my $offset = $args->{offset} // 0;
	if ( $offset !~ /\A[0-9]+\z/ ) {
		die( '"offset" must be a non-negative integer' . "\n" );
	}
	my $length = $args->{length};
	if ( defined($length) && $length !~ /\A[1-9][0-9]*\z/ ) {
		die( '"length" must be a positive integer' . "\n" );
	}

	my $task = $self->_find_task( $call, 'job.results' );

	# Checked before reading, as once it is done the files are final.
	my $done = ( $task->state eq 'pending' || $task->state eq 'picked_up' ) ? 0 : 1;

	my $file = File::Spec->catfile( $self->{dn}->results_dir( $task->job_id, $task->id ), $stream );
	my $data = '';
	my $size = 0;
	if ( -f $file ) {
		open( my $fh, '<:raw', $file ) or die( 'failed to open ' . $file . ': ' . $OS_ERROR . "\n" );
		$size = -s $fh;
		if ( $offset < $size ) {
			seek( $fh, $offset, 0 );
			my $want = $size - $offset;
			if ( defined($length) && $length < $want ) {
				$want = $length;
			}
			read( $fh, $data, $want );
		}
		close($fh);
	} elsif ($done) {
		die( 'no ' . $stream . ' saved for task ' . $task->id . "\n" );
	}

	return {
		id     => $task->id,
		job_id => $task->job_id,
		stream => $stream,
		state  => $task->state,
		done   => $done,
		offset => $offset + 0,
		size   => $size + 0,
		data   => encode_base64( $data, '' ),
	};
} ## end sub cmd_task_output

# _acl_values
#
# Validates and collects the columns for creating or editing a ACL entry.
#
# Args...
#   - args :: The command args hash ref.
#   - edit :: If true, only keys present in args are returned.
#
# Returns a hash ref of column values. Dies if anything is invalid.
#
# Example...
#   _acl_values( { permission => 'slug.list', nss_groups => ['ops'] } );
#   # { permission => 'slug.list', nss_groups => ['ops'], nss_users => [], slugs => [], ... }
sub _acl_values {
	my ( $args, $edit ) = @_;

	my %values;
	if ( !$edit || exists( $args->{permission} ) ) {
		my $permission = $args->{permission} // '';
		if ( !exists( $Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS{$permission} ) ) {
			die( 'unknown permission "' . $permission . '"' . "\n" );
		}
		$values{permission} = $permission;
	}
	foreach my $key (qw(nss_users nss_groups slugs groups instances)) {
		if ($edit) {
			next if !exists( $args->{$key} );
		}
		$values{$key} = _string_array( $args->{$key}, $key );
		if ( $key !~ /^nss_/ ) {
			validate_patterns( $values{$key} );
		}
	}
	if ( !$edit || exists( $args->{description} ) ) {
		$values{description} = $args->{description};
	}

	return \%values;
} ## end sub _acl_values

sub cmd_acl_list {
	my ( $self, $call ) = @_;

	_deny('acl.list') if !$call->{acl}->allowed('acl.list');

	my %search;
	$search{permission} = $call->{args}{permission} if defined( $call->{args}{permission} );

	my @rows = map { _row_hash($_) }
		$self->{schema}->resultset('ACL')->search( \%search, { order_by => [ 'permission', 'id' ] } )->all;

	return { rows => \@rows };
} ## end sub cmd_acl_list

# _find_by_id
#
# Finds a row by ID.
#
# Args...
#   - source :: The result class name, such as 'ACL'.
#   - id :: The ID.
#   - what :: Name used in the error, such as 'ACL entry'.
#
# Returns the row. Dies if it does not exist.
#
# Example...
#   my $row = $self->_find_by_id( 'ACL', 4, 'ACL entry' );
sub _find_by_id {
	my ( $self, $source, $id, $what ) = @_;

	$id //= '';
	if ( $id !~ /\A[0-9]+\z/ ) {
		die( '"id" must be a ' . $what . ' ID' . "\n" );
	}
	my $row = $self->{schema}->resultset($source)->find($id);
	if ( !defined($row) ) {
		die( 'no ' . $what . ' with the ID ' . $id . "\n" );
	}

	return $row;
} ## end sub _find_by_id

# _find_by_name
#
# Finds a row by its name column.
#
# Args...
#   - source :: The result class name, such as 'Group'.
#   - name :: The name, undef taken as ''. Dies if it is a ref.
#   - what :: Name used in the error, such as 'group'.
#
# Returns the row. Dies if it does not exist.
#
# Example...
#   my $row = $self->_find_by_name( 'Group', 'web', 'group' );
sub _find_by_name {
	my ( $self, $source, $name, $what ) = @_;

	$name //= '';
	if ( ref($name) ) {
		die( 'the ' . $what . ' name must be a string' . "\n" );
	}
	my $row = $self->{schema}->resultset($source)->find( { name => $name } );
	if ( !defined($row) ) {
		die( 'no ' . $what . ' named "' . $name . '"' . "\n" );
	}

	return $row;
} ## end sub _find_by_name

sub cmd_acl_show {
	my ( $self, $call ) = @_;

	_deny('acl.list') if !$call->{acl}->allowed('acl.list');

	return { row => _row_hash( $self->_find_by_id( 'ACL', $call->{args}{id}, 'ACL entry' ) ) };
}

sub cmd_acl_create {
	my ( $self, $call ) = @_;

	_deny('acl.create') if !$call->{acl}->allowed('acl.create');

	my $values = _acl_values( $call->{args}, 0 );
	my $row;
	$self->{schema}->txn_by(
		$call->{who},
		sub {
			$row = $self->{schema}->resultset('ACL')->create($values);
		}
	);
	$row->discard_changes;

	return { row => _row_hash($row) };
} ## end sub cmd_acl_create

sub cmd_acl_edit {
	my ( $self, $call ) = @_;

	_deny('acl.edit') if !$call->{acl}->allowed('acl.edit');

	my $row    = $self->_find_by_id( 'ACL', $call->{args}{id}, 'ACL entry' );
	my $values = _acl_values( $call->{args}, 1 );
	if ( !%{$values} ) {
		die( 'nothing to change' . "\n" );
	}

	$self->{schema}->txn_by(
		$call->{who},
		sub {
			$row->update($values);
		}
	);
	$row->discard_changes;

	return { row => _row_hash($row) };
} ## end sub cmd_acl_edit

sub cmd_acl_delete {
	my ( $self, $call ) = @_;

	_deny('acl.delete') if !$call->{acl}->allowed('acl.delete');

	my $row = $self->_find_by_id( 'ACL', $call->{args}{id}, 'ACL entry' );
	$self->{schema}->txn_by(
		$call->{who},
		sub {
			$row->delete;
		}
	);

	return { deleted => $row->id };
} ## end sub cmd_acl_delete

sub cmd_acl_history {
	my ( $self, $call ) = @_;

	_deny('acl.list') if !$call->{acl}->allowed('acl.list');

	my $id = $call->{args}{id} // '';
	if ( $id !~ /\A[0-9]+\z/ ) {
		die( '"id" must be a ACL entry ID' . "\n" );
	}

	return $self->_history( 'ACLHistory', 'acl_id', $id );
} ## end sub cmd_acl_history

# _regkey_values
#
# Validates and collects the columns for creating or editing a
# registration key.
#
# Args...
#   - args :: The command args hash ref.
#   - edit :: If true, only keys present in args are returned.
#
# Returns a hash ref of column values. Dies if anything is invalid.
#
# Example...
#   _regkey_values( { groups => ['web'], remaining => 5 } );
#   # { groups => ['web'], slugs => [], instances => [], remaining => 5, reregister => 0, ... }
sub _regkey_values {
	my ( $args, $edit ) = @_;

	my %values;
	foreach my $key (qw(slugs groups instances)) {
		if ($edit) {
			next if !exists( $args->{$key} );
		}
		$values{$key} = _string_array( $args->{$key}, $key );
		validate_patterns( $values{$key} );
	}
	if ( !$edit || exists( $args->{reregister} ) ) {
		$values{reregister} = $args->{reregister} ? 1 : 0;
	}
	if ( !$edit || exists( $args->{remaining} ) ) {
		if ( defined( $args->{remaining} ) && $args->{remaining} !~ /\A[0-9]+\z/ ) {
			die( '"remaining" must be a integer of 0 or more, or null for unlimited' . "\n" );
		}
		$values{remaining} = $args->{remaining};
	}
	foreach my $key (qw(description expire)) {
		if ($edit) {
			next if !exists( $args->{$key} );
		}
		if ( defined( $args->{$key} ) && ref( $args->{$key} ) ) {
			die( '"' . $key . '" must be a string' . "\n" );
		}
		$values{$key} = $args->{$key};
	}

	return \%values;
} ## end sub _regkey_values

sub cmd_regkey_list {
	my ( $self, $call ) = @_;

	_deny('regkey.list') if !$call->{acl}->allowed('regkey.list');

	my @rows = map { _row_hash( $_, ['key'] ) }
		$self->{schema}->resultset('RegistrationKey')->search( {}, { order_by => 'id' } )->all;

	return { rows => \@rows };
} ## end sub cmd_regkey_list

sub cmd_regkey_show {
	my ( $self, $call ) = @_;

	_deny('regkey.list') if !$call->{acl}->allowed('regkey.list');

	return { row => _row_hash( $self->_find_by_id( 'RegistrationKey', $call->{args}{id}, 'registration key' ), ['key'] )
	};
}

sub cmd_regkey_create {
	my ( $self, $call ) = @_;

	_deny('regkey.create') if !$call->{acl}->allowed('regkey.create');

	my $values = _regkey_values( $call->{args}, 0 );
	my $key    = Monitoring::Sneck::DangerNoodle::generate_key();
	$values->{key} = Monitoring::Sneck::DangerNoodle::hash_key($key);

	my $row;
	$self->{schema}->txn_by(
		$call->{who},
		sub {
			$row = $self->{schema}->resultset('RegistrationKey')->create($values);
		}
	);
	$row->discard_changes;

	return { row => _row_hash( $row, ['key'] ), key => $key };
} ## end sub cmd_regkey_create

sub cmd_regkey_edit {
	my ( $self, $call ) = @_;

	_deny('regkey.edit') if !$call->{acl}->allowed('regkey.edit');

	my $row    = $self->_find_by_id( 'RegistrationKey', $call->{args}{id}, 'registration key' );
	my $values = _regkey_values( $call->{args}, 1 );
	if ( !%{$values} ) {
		die( 'nothing to change' . "\n" );
	}

	$self->{schema}->txn_by(
		$call->{who},
		sub {
			$row->update($values);
		}
	);
	$row->discard_changes;

	return { row => _row_hash( $row, ['key'] ) };
} ## end sub cmd_regkey_edit

sub cmd_regkey_delete {
	my ( $self, $call ) = @_;

	_deny('regkey.delete') if !$call->{acl}->allowed('regkey.delete');

	my $row = $self->_find_by_id( 'RegistrationKey', $call->{args}{id}, 'registration key' );
	$self->{schema}->txn_by(
		$call->{who},
		sub {
			$row->delete;
		}
	);

	return { deleted => $row->id };
} ## end sub cmd_regkey_delete

sub cmd_regkey_history {
	my ( $self, $call ) = @_;

	_deny('regkey.list') if !$call->{acl}->allowed('regkey.list');

	my $id = $call->{args}{id} // '';
	if ( $id !~ /\A[0-9]+\z/ ) {
		die( '"id" must be a registration key ID' . "\n" );
	}

	my $history = $self->_history( 'RegistrationKeyHistory', 'registration_key_id', $id );
	foreach my $row ( @{ $history->{rows} } ) {
		foreach my $column (qw(old new)) {
			delete( $row->{$column}{key} ) if ref( $row->{$column} ) eq 'HASH';
		}
	}

	return $history;
} ## end sub cmd_regkey_history

sub cmd_agent_build_create {
	my ( $self, $call ) = @_;

	_deny('agent_build.create') if !$call->{acl}->allowed('agent_build.create');

	my $row = $self->{agent_builds}->start(
		created_by => $call->{who},
		min_perl   => $call->{args}{min_perl},
		note       => $call->{args}{note},
	);
	$poe_kernel->post( 'dangernoodle_sweeper', 'agent_build_start', $row->id );

	return { row => $self->{agent_builds}->hash($row) };
} ## end sub cmd_agent_build_create

sub cmd_agent_build_list {
	my ( $self, $call ) = @_;

	_deny('agent_build.list') if !$call->{acl}->allowed('agent_build.list');

	my @rows;
	my $rs = $self->{schema}->resultset('AgentBuild')->search( {}, { order_by => { -desc => 'id' } } );
	while ( my $row = $rs->next ) {
		push( @rows, $self->{agent_builds}->hash($row) );
	}

	return { rows => \@rows };
} ## end sub cmd_agent_build_list

sub cmd_agent_build_show {
	my ( $self, $call ) = @_;

	_deny('agent_build.list') if !$call->{acl}->allowed('agent_build.list');

	my $row  = $self->_find_by_id( 'AgentBuild', $call->{args}{id}, 'agent build' );
	my $hash = $self->{agent_builds}->hash($row);
	$hash->{jobs} = [ map { $_ + 0 } $self->{agent_builds}->in_use( $row->id ) ];

	return { row => $hash };
} ## end sub cmd_agent_build_show

sub cmd_agent_build_remove {
	my ( $self, $call ) = @_;

	_deny('agent_build.remove') if !$call->{acl}->allowed('agent_build.remove');

	my $row = $self->_find_by_id( 'AgentBuild', $call->{args}{id}, 'agent build' );
	$self->{agent_builds}->remove( $row->id );

	return { removed => $row->id + 0 };
} ## end sub cmd_agent_build_remove

# _agent_build_spawn
#
# Starts the child building a agent build, for the agent_build_start
# event, which agent_build.create posts. Its output is gathered into
# $self->{agent_build} until it exits, see _agent_build_done, and it is
# killed after agent_build_timeout. A child that can not be started fails
# the build at once.
#
# Args...
#   - kernel :: The POE kernel.
#   - id :: The build's ID, a row in the building state.
#
# Returns nothing.
#
# Example...
#   $self->_agent_build_spawn( $_[KERNEL], 12 );
sub _agent_build_spawn {
	my ( $self, $kernel, $id ) = @_;

	my $row = $self->{schema}->resultset('AgentBuild')->find($id);
	return if !defined($row) || $row->state ne 'building';

	my $wheel = eval {
		my $command = $self->{agent_builds}->command($row);
		POE::Wheel::Run->new(
			Program     => $command,
			StdoutEvent => 'agent_build_stdout',
			StderrEvent => 'agent_build_stderr',
			CloseEvent  => 'agent_build_close',
		);
	};
	if ( !defined($wheel) ) {
		my $error = strip_error( $EVAL_ERROR || 'unknown error' );
		$self->{agent_builds}->finish( id => $id, error => 'failed to start the build: ' . $error );
		_log( 'agent build ' . $id . ' failed to start: ' . $error, 'err' );
		return;
	}

	$self->{agent_build} = {
		id     => $id,
		wheel  => $wheel,
		stdout => '',
		stderr => '',
		closed => 0,
		exited => 0,
	};
	$kernel->sig_child( $wheel->PID, 'agent_build_exit' );
	$kernel->delay( agent_build_timeout => $self->{dn}->config->{agent_build_timeout} );
	_log( 'agent build ' . $id . ' started' );

	return;
} ## end sub _agent_build_spawn

# _agent_build_exited
#
# Notes how the child building a agent build exited, for the
# agent_build_exit event, then finishes it if its output is all read.
#
# Args...
#   - kernel :: The POE kernel.
#   - status :: The child's wait status, as in $?.
#
# Returns nothing.
#
# Example...
#   $self->_agent_build_exited( $_[KERNEL], $_[ARG2] );
sub _agent_build_exited {
	my ( $self, $kernel, $status ) = @_;

	my $build = $self->{agent_build};
	return if !defined($build);

	$build->{exited}    = 1;
	$build->{exit_code} = undef;
	if ( !( $status & 127 ) ) {
		$build->{exit_code} = $status >> 8;
	}
	$self->_agent_build_done($kernel);

	return;
} ## end sub _agent_build_exited

# _agent_build_done
#
# Finishes a agent build once its child has both exited and closed its
# output, recording it via Monitoring::Sneck::DangerNoodle::AgentBuilds
# finish and logging how it went. Does nothing until both have happened.
#
# Args...
#   - kernel :: The POE kernel.
#
# Returns nothing.
#
# Example...
#   $self->_agent_build_done( $_[KERNEL] );
sub _agent_build_done {
	my ( $self, $kernel ) = @_;

	my $build = $self->{agent_build};
	return if !defined($build) || !$build->{closed} || !$build->{exited};

	delete( $self->{agent_build} );
	$kernel->delay('agent_build_timeout');
	my $row = eval {
		$self->{agent_builds}->finish(
			id        => $build->{id},
			exit_code => $build->{exit_code},
			stdout    => $build->{stdout},
			stderr    => $build->{stderr},
			error     => $build->{error},
		);
	};
	if ( !defined($row) ) {
		_log( 'agent build ' . $build->{id} . ' could not be recorded: ' . strip_error($EVAL_ERROR), 'err' );
	} elsif ( $row->state eq 'ok' ) {
		_log( 'agent build ' . $row->id . ' built ' . $row->sha256 );
	} else {
		_log( 'agent build ' . $row->id . ' failed: ' . $row->error, 'err' );
	}

	return;
} ## end sub _agent_build_done

# _inventory_types
#
# Works out which inventory types a command covers.
#
# Args...
#   - type :: Optional type name, 'system' or a device type such as
#     'pci_devices'.
#   - schema :: Optional schema. Given it, the area sections instances
#     have sent are types too, see AREAS in
#     Monitoring::Sneck::DangerNoodle::Inventory.
#
# Returns a list of type names, every type if none was given. Dies on a
# unknown type.
#
# Example...
#   _inventory_types('usb_devices');                          # ('usb_devices')
#   _inventory_types();                                       # ('system', 'block_devices', 'cpus', ...)
#   _inventory_types( 'poudriere_jails', $self->{schema} );    # ('poudriere_jails')
sub _inventory_types {
	my ( $type, $schema ) = @_;

	my @types = ( 'system', Monitoring::Sneck::DangerNoodle::Inventory::types($schema) );
	return @types if !defined($type);
	if ( !grep { $_ eq $type } @types ) {
		die( 'unknown inventory type "' . $type . '", must be one of: ' . join( ', ', @types ) . "\n" );
	}

	return ($type);
} ## end sub _inventory_types

# _as_of_from
#
# Builds the FROM of a inventory list as of a past time, see AS OF in
# Monitoring::Sneck::DangerNoodle::Inventory. Each row is the old side of
# its first history row after the time, or if it has none, as it is now,
# if it was first seen by then. With a history mode of track or presence,
# the fields whose changes are not logged, and raw, are blank, as their
# value then is not known. Dies if the type keeps no history, the time is
# not one, is to come, or is further back than the type's keep_days, else
# prune_history, or prune_inventory keep, or a where filter names a blank
# field.
#
# Args...
#   - type :: The inventory type, such as 'packages'.
#   - as_of :: The time, anything PostgreSQL takes, such as '2026-10-01'.
#   - wheres :: Optional array ref of the --where filters of the list, as
#     strings, to refuse those on blank fields.
#
# Returns a literal SQL array ref, the subquery aliased as me, with its
# binds, for the from attribute of a search on the type's source.
#
# Example...
#   my @rows = $schema->resultset('InvAreaPackages')->search( {}, { from => $self->_as_of_from( 'packages', '2026-10-01' ) } )->all;
sub _as_of_from {
	my ( $self, $type, $as_of, $wheres ) = @_;

	die( '"as_of" must be a time' . "\n" ) if ref($as_of) || $as_of eq '';
	my $schema   = $self->{schema};
	my $config   = $self->{dn}->config;
	my $settings = Monitoring::Sneck::DangerNoodle::Inventory::history_settings( $type, $config->{inventory_history} ) // {};
	my $mode     = $settings->{mode} // 'full';
	die( $type . ' keeps no history, so can not be listed as of a past time' . "\n" ) if $mode eq 'none';
	my $history_days = $settings->{keep_days} // $config->{prune_history} // 365;
	my $history_by   = defined( $settings->{keep_days} ) ? $type . ' keep_days' : 'prune_history';
	my @kept         = grep { $_ > 0 } ( $history_days, $config->{prune_inventory} // 365 );
	my ($days) = sort { $a <=> $b } @kept;
	my $check  = eval {
		$schema->storage->dbh_do(
			sub {
				my ( $storage, $dbh ) = @_;
				return $dbh->selectrow_hashref(
					q{SELECT ?::timestamptz <= now() AS past,
						( ?::integer IS NULL OR ?::timestamptz >= now() - make_interval( days => ?::integer ) ) AS kept},
					undef, $as_of, $days, $as_of, $days
				);
			}
		);
	};
	die( '"' . $as_of . '" is not a valid time' . "\n" ) if !defined($check);
	die( '"as_of" is still to come' . "\n" )             if !$check->{past};
	die(      '"as_of" is further back than the history is kept, '
			. $days
			. ' days by '
			. $history_by
			. ' and prune_inventory'
			. "\n" )
		if !$check->{kept};

	# Only changes to tracked fields are logged, so the rest as of then are
	# not known.
	my @blank;
	if ( $mode eq 'presence' || $settings->{track} ) {
		my %logged = map { $_ => 1 } @{ $mode eq 'presence' ? [] : $settings->{track} };
		my $fields = $Monitoring::Sneck::DangerNoodle::Inventory::TYPES{$type}{fields};
		@blank = ( ( grep { !$logged{$_} } sort( keys( %{$fields} ) ) ), 'raw' );
	}
	my %is_blank = map { $_ => 1 } @blank;
	foreach my $where ( @{ $wheres // [] } ) {
		my $field = Monitoring::Sneck::DangerNoodle::Inventory::parse_where($where)->{field};
		die(      'where "'
				. $where . '": '
				. $field
				. ' is not kept in the history of '
				. $type
				. ', so can not be filtered on as of a past time'
				. "\n" )
			if $is_blank{$field};
	} ## end foreach my $where ( @{ $wheres // [] } )

	my $source        = $schema->source( Monitoring::Sneck::DangerNoodle::Inventory::source_of($type) );
	my $history       = $schema->source( Monitoring::Sneck::DangerNoodle::Inventory::source_of($type) . 'History' );
	my ($row_id)      = grep { /_id\z/ } $history->columns;
	my $table         = $source->name;
	my $history_table = $history->name;
	my $sql           = qq{( WITH changed AS (
			SELECT DISTINCT ON ( h.$row_id ) h.$row_id AS id, h."old"
			FROM $history_table h WHERE h."time" > ?::timestamptz
			ORDER BY h.$row_id, h."time", h.id
		), states AS (
			SELECT c."old" AS state FROM changed c WHERE c."old" IS NOT NULL
			UNION ALL
			SELECT to_jsonb(t) FROM $table t
			WHERE t.first_seen <= ?::timestamptz AND NOT EXISTS ( SELECT 1 FROM changed c WHERE c.id = t.id )
		)
		SELECT ( jsonb_populate_record( NULL::$table, s.state - ?::text[] ) ).* FROM states s ) me};

	return \[ $sql, $as_of, $as_of, \@blank ];
} ## end sub _as_of_from

# _allowed_instances
#
# Finds the instances a permission covers that also match optional
# patterns and offline filters.
#
# Args...
#   - acl :: The ACL object.
#   - permission :: The permission, such as 'inventory.list'.
#   - filter :: Optional hash ref as taken by _instance_filter and
#     _seen_filter.
#
# Returns a hash ref of instance IDs to target hashes as from
# _instance_targets.
#
# Example...
#   my $allowed = $self->_allowed_instances( $acl, 'inventory.list', { groups => ['web'], os => ['freebsd'] } );
sub _allowed_instances {
	my ( $self, $acl, $permission, $filter ) = @_;

	my $instance_filter = _instance_filter( $filter, $self->{schema} );
	my $seen_filter     = _seen_filter( $filter // {} );

	my $targets = $self->_instance_targets;
	my %allowed;
	foreach my $id ( keys( %{$targets} ) ) {
		next if !$acl->allowed( $permission, $targets->{$id} );
		next if !Monitoring::Sneck::DangerNoodle::Target::instance_matches( $instance_filter, $targets->{$id} );
		next if !_seen_matches( $seen_filter, $targets->{$id} );
		$allowed{$id} = $targets->{$id};
	}

	return \%allowed;
} ## end sub _allowed_instances

# _instance_filter
#
# Checks the instance filter args of a command and returns them ready
# for instance_matches in Monitoring::Sneck::DangerNoodle::Target.
#
# Args...
#   - args :: Optional hash ref with slugs, groups, instances, os,
#     os_releases, kernels, agent_versions, and virtualizations pattern
#     array refs, any of
#     which may be left out. The last four match as text, so instances
#     without a inventory or agent version never match them. Other keys
#     are ignored.
#     vars, a hash ref of CMDB var names to pattern arrays, as for
#     var_targets, is compiled into vars, undef if not given.
#     iwhere, a array ref of inventory filters, as for
#     Monitoring::Sneck::DangerNoodle::Inventory/parse_iwhere, is
#     resolved into inventory, a hash ref of the matching instance IDs,
#     undef if not given.
#   - schema :: The schema, needed to resolve iwhere. Without it, iwhere
#     is only checked.
#
# Returns a hash ref with all seven keys, each a array ref, empty if not
# given. Dies if one is not a array of non-empty strings or a pattern is
# bad.
#
# Example...
#   _instance_filter( { groups => ['web'], os => ['freebsd'], type => 'cpus' } );
#   # { slugs => [], groups => ['web'], instances => [], os => ['freebsd'], os_releases => [], kernels => [],
#   #   agent_versions => [], virtualizations => [] }
sub _instance_filter {
	my ( $args, $schema ) = @_;

	my %filter;
	foreach my $key (qw(slugs groups instances os os_releases kernels agent_versions virtualizations hosts)) {
		$filter{$key} = _string_array( $args->{$key}, $key );
		validate_patterns( $filter{$key}, $Monitoring::Sneck::DangerNoodle::Target::TEXT_FIELDS{$key} );
	}
	$filter{vars} = Monitoring::Sneck::DangerNoodle::Target::compile_vars( $args->{vars} );
	Monitoring::Sneck::DangerNoodle::Inventory::validate_iwheres( $args->{iwhere} );
	$filter{inventory} = Monitoring::Sneck::DangerNoodle::Inventory::iwhere_ids( $schema, $args->{iwhere} )
		if defined($schema);

	return \%filter;
} ## end sub _instance_filter

sub cmd_inventory_show {
	my ( $self, $call ) = @_;

	my ( $instance, $target ) = $self->_find_instance( $call, 'inventory.list' );

	my %result = ( full_name => $target->{full_name} );
	foreach my $type ( _inventory_types( $call->{args}{type}, $self->{schema} ) ) {
		my %search = %{ Monitoring::Sneck::DangerNoodle::Inventory::scope($type) };
		$search{instance_id} = $instance->id;
		if ( $type ne 'system' && !$call->{args}{removed} ) {
			$search{present} = 1;
		}
		my $order_by = 'key';
		if ( $type eq 'system' ) {
			$order_by = 'id';
		}
		my $result_class = Monitoring::Sneck::DangerNoodle::Inventory::source_of($type);
		my $rs           = $self->{schema}->resultset($result_class)->search( \%search, { order_by => $order_by } );
		my @rows;
		foreach my $row ( $rs->all ) {
			push( @rows, _row_hash($row) );
		}
		if ( $type eq 'system' ) {
			$result{$type} = $rows[0];
		} else {
			$result{$type} = \@rows;
		}
	} ## end foreach my $type ( _inventory_types( $call->{args...}))
	# Which instance each neighbor is, if any.
	if ( ref( $result{network_neighbors} ) eq 'ARRAY' && defined( $result{network_neighbors}[0] ) ) {
		my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $self->{schema} );
		my %cache;
		foreach my $neighbor ( @{ $result{network_neighbors} } ) {
			$neighbor->{linked} = $inventory->linked_name( $neighbor, $instance->id, \%cache );
		}
	}

	return \%result;
} ## end sub cmd_inventory_show

sub cmd_inventory_clones {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};
	_deny('inventory.list') if !$acl->has_permission('inventory.list');
	if ( defined( $args->{kinds} ) ) {
		_string_array( $args->{kinds}, 'kinds' );
	}

	my $allowed = $self->_allowed_instances( $acl, 'inventory.list', $args );
	my $clones  = Monitoring::Sneck::DangerNoodle::Inventory::clones(
		$self->{schema},
		instance_ids => [ keys( %{$allowed} ) ],
		kinds        => $args->{kinds},
		ignore       => $self->{dn}->config->{clone_ignore},
	);
	my @rows;
	foreach my $clone ( @{$clones} ) {
		push(
			@rows,
			{
				kind      => $clone->{kind},
				value     => $clone->{value},
				instances => [ sort map { $allowed->{$_}{full_name} } @{ $clone->{instance_ids} } ],
			}
		);
	} ## end foreach my $clone ( @{$clones} )

	return { rows => \@rows };
} ## end sub cmd_inventory_clones

sub cmd_inventory_health {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};
	_deny('inventory.list') if !$acl->has_permission('inventory.list');

	my $allowed = $self->_allowed_instances( $acl, 'inventory.list', $args );
	return { rows => [] } if !%{$allowed};

	# section and error to the instances having it
	my %found;
	my $systems = $self->{schema}->resultset('InvAreaSystem')
		->search( { instance_id => { -in => [ keys( %{$allowed} ) ] } } );
	while ( my $system = $systems->next ) {
		my $full_name = $allowed->{ $system->instance_id }{full_name};
		my $raw       = ref( $system->raw ) eq 'HASH'   ? $system->raw        : {};
		my %errors    = ref( $raw->{errors} ) eq 'HASH' ? %{ $raw->{errors} } : ();
		my %told;
		foreach my $section ( keys(%errors) ) {
			next if !defined( $errors{$section} ) || ref( $errors{$section} );
			# such as oslvm_packages:jail/www, one row for all the jails
			( my $type = $section ) =~ s/:.*\z//;
			$told{$type} = 1;
			$found{$type}{ $errors{$section} }{$full_name} = 1;
		}
		next if !$args->{skipped};
		foreach my $type ( @{ ref( $system->skipped ) eq 'ARRAY' ? $system->skipped : [] } ) {
			next if $told{$type};
			$found{$type}{''}{$full_name} = 1;
		}
	} ## end while ( my $system = $systems->next )

	my @rows;
	foreach my $type ( keys(%found) ) {
		foreach my $error ( keys( %{ $found{$type} } ) ) {
			my @instances = sort( keys( %{ $found{$type}{$error} } ) );
			push(
				@rows,
				{
					section   => $type,
					error     => $error eq '' ? undef : $error,
					count     => scalar(@instances),
					instances => \@instances
				}
			);
		} ## end foreach my $error ( keys( %{ $found{$type} } ) )
	} ## end foreach my $type ( keys(%found) )
	@rows = sort {
			   $b->{count} <=> $a->{count}
			|| $a->{section} cmp $b->{section}
			|| ( $a->{error} // '' ) cmp( $b->{error} // '' )
	} @rows;

	return { rows => \@rows };
} ## end sub cmd_inventory_health

sub cmd_inventory_list {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};
	_deny('inventory.list') if !$acl->has_permission('inventory.list');

	if ( !defined( $args->{type} ) ) {
		die( '"type" is required' . "\n" );
	}
	my @types = _inventory_types( $args->{type}, $self->{schema} );
	my $type  = $types[0];

	my $allowed = $self->_allowed_instances( $acl, 'inventory.list', $args );
	return { rows => [] } if !%{$allowed};

	my %search = %{ Monitoring::Sneck::DangerNoodle::Inventory::scope($type) };
	$search{instance_id} = { -in => [ keys( %{$allowed} ) ] };
	if ( $type ne 'system' && !$args->{removed} ) {
		$search{present} = 1;
	}
	if ( $args->{unsigned} && $type =~ /\A(?:oslvm_)?repos\z/ ) {
		$search{signed} = 0;
	}
	my $wheres = $args->{where} // [];
	$wheres = [$wheres] if !ref($wheres);
	die( '"where" must be a array of filters' . "\n" ) if ref($wheres) ne 'ARRAY';
	my @conditions = map { Monitoring::Sneck::DangerNoodle::Inventory::where_condition( $type, $_ ) } @{$wheres};
	$search{-and} = \@conditions if @conditions;

	my %attrs;
	$attrs{from} = $self->_as_of_from( $type, $args->{as_of}, $wheres ) if defined( $args->{as_of} );
	my $result_class = Monitoring::Sneck::DangerNoodle::Inventory::source_of($type);
	my @found        = eval { $self->{schema}->resultset($result_class)->search( \%search, \%attrs )->all };
	if ( !@found && $EVAL_ERROR ) {
		my $error = "$EVAL_ERROR";
		# A regex PostgreSQL does not take is the likely cause.
		die( 'where not usable, ' . $1 . "\n" )
			if $error =~ /ERROR:\s+(invalid regular expression[^\n]*?)(?:\s+at\s|\n|\z)/;
		die($error);
	}
	my @rows;
	foreach my $row (@found) {
		my $hash = _row_hash($row);
		$hash->{full_name} = $allowed->{ $row->instance_id }{full_name};
		push( @rows, $hash );
	}
	@rows = sort { _compare_by_keys( $a, $b, 'full_name', 'key' ) } @rows;

	return { rows => \@rows };
} ## end sub cmd_inventory_list

sub cmd_inventory_find {
	my ( $self, $call ) = @_;

	my $acl   = $call->{acl};
	my $value = $call->{args}{value};
	_deny('inventory.list') if !$acl->has_permission('inventory.list');
	if ( !defined($value) || ref($value) || $value eq '' ) {
		die( '"value" is required' . "\n" );
	}

	my $allowed = $self->_allowed_instances( $acl, 'inventory.list', {} );
	return { rows => [] } if !%{$allowed};

	# WWNs and SAS addresses are stored as bare hex, but are often written
	# as 21:00:00:24:ff:12:34:56, 0x5000c500a1b2c3d4, or naa.6c81f660...
	my %values;
	$values{ lc($value) } = 1;
	my $wwn = Monitoring::Sneck::DangerNoodle::Inventory::clean_wwn($value);
	$values{$wwn} = 1 if defined($wwn);
	# MACs are stored as 00:00:5e:00:53:01, but are also written with
	# dashes, Cisco's dots, or bare.
	my $mac = Monitoring::Sneck::DangerNoodle::Inventory::clean_mac($value);
	$values{$mac} = 1 if defined($mac);
	# A switch's name is often given as its FQDN, so a short name finds it.
	my $short_name = lc($value) =~ /\A[a-z0-9][a-z0-9\-]*\z/ ? lc($value) : undef;

	my %type_definitions = %Monitoring::Sneck::DangerNoodle::Inventory::TYPES;
	# The interface MACs of each instance, for leaving out the ARP entries
	# FreeBSD has for a host's own addresses, looked up when first needed.
	my $own_macs;
	my @rows;
	foreach my $type ( sort( keys(%type_definitions) ) ) {
		my @fields      = @{ $type_definitions{$type}{find}      // [] };
		my @list_fields = @{ $type_definitions{$type}{find_list} // [] };
		next if !@fields && !@list_fields;
		my @or;
		foreach my $field (@fields) {
			my $match = Monitoring::Sneck::DangerNoodle::Inventory::match_sql( $field, $type_definitions{$type}{fields}{$field} );
			push( @or, map { \[ $match . ' = ?', $_ ] } sort( keys(%values) ) );
		}
		if ( $type eq 'network_neighbors' && defined($short_name) ) {
			push( @or, \[ q{lower(system_name) LIKE ?}, $short_name . '.%' ] );
		}
		foreach my $field (@list_fields) {
			push( @or,
				map { \[ '? = ANY ( string_to_array( lower(' . $field . q{), ',' ) )}, $_ ] }
				sort( keys(%values) ) );
		}
		my $rs = $self->{schema}->resultset( Monitoring::Sneck::DangerNoodle::Inventory::source_of($type) )
			->search( { instance_id => { -in => [ keys( %{$allowed} ) ] }, -or => \@or } );
		foreach my $row ( $rs->all ) {
			my $hash = _row_hash($row);
			if ( $type eq 'arp' && defined( $hash->{mac} ) ) {
				$own_macs //= Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $self->{schema} )
					->own_macs( [ keys( %{$allowed} ) ] );
				next if $own_macs->{ $row->instance_id . '|' . lc( $hash->{mac} ) };
			}
			my @matched;
			foreach my $field (@fields) {
				next if !defined( $hash->{$field} );
				if ( $values{ lc( $hash->{$field} ) } ) {
					push( @matched, $field );
				} elsif ( $field eq 'system_name'
					&& defined($short_name)
					&& index( lc( $hash->{$field} ), $short_name . '.' ) == 0 )
				{
					push( @matched, $field );
				}
			} ## end foreach my $field (@fields)
			foreach my $field (@list_fields) {
				next if !defined( $hash->{$field} );
				my @list_items = split( /,/, lc( $hash->{$field} ) );
				my $list_match = first { $values{$_} } @list_items;
				if ( defined($list_match) ) {
					push( @matched, $field );
				}
			}
			push(
				@rows,
				{
					type      => $type,
					full_name => $allowed->{ $row->instance_id }{full_name},
					matched   => \@matched,
					row       => $hash,
				}
			);
		} ## end foreach my $row ( $rs->all )
	} ## end foreach my $type ( sort( keys(%find_types) ) )

	# Area sections are searched by the find fields their agents gave,
	# see AREAS in Monitoring::Sneck::DangerNoodle::Inventory, via @> on
	# their lower cased JSON, the expression of the inventory_area_rows_find
	# index. A field matches as a string or number, or holding one in a
	# list, as @> only finds a scalar in a array at the top level. The
	# field names are bound, not put in the SQL.
	my $area_data     = 'lower( data::text )::jsonb @> ';
	my $area_sections = $self->{schema}->resultset('InventoryAreaSection')->search( {}, { order_by => 'section' } );
	foreach my $area_section ( $area_sections->all ) {
		my @area_fields = @{ $area_section->find // [] };
		next if !@area_fields;
		my @or;
		foreach my $field (@area_fields) {
			foreach my $value ( sort( keys(%values) ) ) {
				push( @or,
					\[ $area_data . 'jsonb_build_object( lower(?), ?::text )',                     $field, $value ],
					\[ $area_data . 'jsonb_build_object( lower(?), jsonb_build_array( ?::text ) )', $field, $value ] );
				next if $value !~ /\A-?[0-9]{1,15}(?:\.[0-9]{1,6})?\z/;
				push( @or,
					\[ $area_data . 'jsonb_build_object( lower(?), ?::numeric )',                     $field, $value ],
					\[ $area_data . 'jsonb_build_object( lower(?), jsonb_build_array( ?::numeric ) )', $field, $value ] );
			} ## end foreach my $value ( sort( keys(%values) ) )
		} ## end foreach my $field (@area_fields)
		my $rs = $self->{schema}->resultset('InventoryAreaRow')->search(
			{
				instance_id => { -in => [ keys( %{$allowed} ) ] },
				section     => $area_section->section,
				-or         => \@or
			}
		);
		foreach my $row ( $rs->all ) {
			my $hash = _row_hash($row);
			my $data = ref( $hash->{data} ) eq 'HASH' ? $hash->{data} : {};
			# The fields whose value, or a item of whose list, is one searched
			# for, ignoring case.
			my @matched = grep {
				my $field_value = $data->{$_};
				my @items       = ref($field_value) eq 'ARRAY' ? @{$field_value} : ($field_value);
				grep { defined($_) && !ref($_) && $values{ lc($_) } } @items;
			} @area_fields;
			push(
				@rows,
				{
					type      => $area_section->section,
					full_name => $allowed->{ $row->instance_id }{full_name},
					matched   => \@matched,
					row       => $hash,
				}
			);
		} ## end foreach my $row ( $rs->all )
	} ## end foreach my $area_section ( $area_sections->all )

	return { rows => \@rows };
} ## end sub cmd_inventory_find

sub cmd_inventory_locate {
	my ( $self, $call ) = @_;

	my $acl = $call->{acl};
	_deny('inventory.list') if !$acl->has_permission('inventory.list');

	my $allowed   = $self->_allowed_instances( $acl, 'inventory.list', {} );
	my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $self->{schema} );
	my $found     = $inventory->locate(
		value        => $call->{args}{value},
		instance_ids => [ keys( %{$allowed} ) ],
		removed      => $call->{args}{removed},
	);

	# Named and sorted by name within each role, as locate only has IDs.
	my %role_rank;
	my @roles = @Monitoring::Sneck::DangerNoodle::Inventory::LOCATE_ROLES;
	foreach my $role_index ( 0 .. $#roles ) {
		$role_rank{ $roles[$role_index] } = $role_index;
	}
	foreach my $row ( @{ $found->{rows} } ) {
		$row->{full_name} = $allowed->{ delete( $row->{instance_id} ) }{full_name};
	}
	$found->{rows} = [
		sort {
			$role_rank{ $a->{role} } <=> $role_rank{ $b->{role} }
				|| _compare_by_keys( $a, $b, 'full_name', 'interface', 'address' )
		} @{ $found->{rows} }
	];

	return $found;
} ## end sub cmd_inventory_locate

sub cmd_inventory_unmanaged {
	my ( $self, $call ) = @_;

	my $acl = $call->{acl};
	_deny('inventory.list') if !$acl->has_permission('inventory.list');

	my $allowed   = $self->_allowed_instances( $acl, 'inventory.list', $call->{args} );
	my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $self->{schema} );
	my $devices   = $inventory->unmanaged( instance_ids => [ keys( %{$allowed} ) ] );
	foreach my $device ( @{$devices} ) {
		foreach my $seen ( @{ $device->{seen} } ) {
			$seen->{full_name} = $allowed->{ delete( $seen->{instance_id} ) }{full_name};
		}
		$device->{seen} = [ sort { _compare_by_keys( $a, $b, 'full_name', 'interface', 'via' ) } @{ $device->{seen} } ];
	}

	return { rows => $devices };
} ## end sub cmd_inventory_unmanaged

sub cmd_inventory_dhcp_check {
	my ( $self, $call ) = @_;

	my $acl = $call->{acl};
	_deny('inventory.list') if !$acl->has_permission('inventory.list');

	my $allowed   = $self->_allowed_instances( $acl, 'inventory.list', $call->{args} );
	my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $self->{schema} );
	my $problems  = $inventory->dhcp_check( instance_ids => [ keys( %{$allowed} ) ] );
	foreach my $problem ( @{$problems} ) {
		$problem->{full_name} = $allowed->{ delete( $problem->{instance_id} ) }{full_name};
		foreach my $seen ( @{ $problem->{seen} } ) {
			$seen->{full_name} = $allowed->{ delete( $seen->{instance_id} ) }{full_name};
		}
	}

	return { rows => $problems };
} ## end sub cmd_inventory_dhcp_check

sub cmd_inventory_names {
	my ( $self, $call ) = @_;

	_deny('inventory.list') if !$call->{acl}->has_permission('inventory.list');

	require Monitoring::Sneck::DangerNoodle::Units;
	# those with a table of their own being in %TYPES now
	my @sections = grep {
		Monitoring::Sneck::DangerNoodle::Inventory::is_area_section($_)
			|| $Monitoring::Sneck::DangerNoodle::Inventory::TYPES{$_}{area}
	} Monitoring::Sneck::DangerNoodle::Inventory::types( $self->{schema} );
	my $units = Monitoring::Sneck::DangerNoodle::Units::reported( $self->{schema} );

	return { sections => \@sections, unit_job_types => [ sort( values( %{$units} ) ) ] };
} ## end sub cmd_inventory_names

sub cmd_inventory_tables {
	my ( $self, $call ) = @_;

	_deny('inventory.tables') if !$call->{acl}->is_admin;

	return {
		rows => Monitoring::Sneck::DangerNoodle::Sections::listing(
			$self->{schema}, $self->{dn}->config->{inventory_history}
		)
	};
} ## end sub cmd_inventory_tables

sub cmd_inventory_tables_create {
	my ( $self, $call ) = @_;

	_deny('inventory.tables') if !$call->{acl}->is_admin;

	my $section = $call->{args}{section};
	my $moved   = Monitoring::Sneck::DangerNoodle::Sections::create( $self->{schema}, $self->{dn}->config, $section );

	return { section => $section, moved => $moved };
}

sub cmd_inventory_tables_update {
	my ( $self, $call ) = @_;

	_deny('inventory.tables') if !$call->{acl}->is_admin;

	my $args    = $call->{args};
	my $section = $args->{section};
	if ( $args->{plan} ) {
		my ($row) = grep { $_->{section} eq ( $section // '' ) }
			@{ Monitoring::Sneck::DangerNoodle::Sections::listing( $self->{schema}, $self->{dn}->config->{inventory_history} ) };
		die( 'area section ' . ( $section // '' ) . ' has no table' . "\n" )
			if !defined($row) || $row->{state} !~ /\A(?:created|outdated)\z/;
		return { section => $section, steps => $row->{steps}, planned => 1 };
	}
	my $steps = Monitoring::Sneck::DangerNoodle::Sections::update( $self->{schema}, $self->{dn}->config, $section,
		{ rekey_fresh => $args->{rekey_fresh}, drop_history => $args->{drop_history} } );

	return { section => $section, steps => [ map { $_->{text} } @{$steps} ] };
} ## end sub cmd_inventory_tables_update

sub cmd_inventory_tables_drop {
	my ( $self, $call ) = @_;

	_deny('inventory.tables') if !$call->{acl}->is_admin;

	my $section = $call->{args}{section};
	Monitoring::Sneck::DangerNoodle::Sections::drop( $self->{schema}, $section, $call->{args}{force} );

	return { section => $section, dropped => 1 };
}

sub cmd_inventory_history {
	my ( $self, $call ) = @_;

	my ( $instance, $target ) = $self->_find_instance( $call, 'inventory.list' );

	my @rows;
	foreach my $type ( _inventory_types( $call->{args}{type}, $self->{schema} ) ) {
		my $settings = Monitoring::Sneck::DangerNoodle::Inventory::history_settings( $type,
			$self->{dn}->config->{inventory_history} ) // {};
		if ( ( $settings->{mode} // 'full' ) eq 'none' ) {
			die( $type . ' keeps no history' . "\n" ) if defined( $call->{args}{type} );
			next;
		}
		my $source = Monitoring::Sneck::DangerNoodle::Inventory::source_of($type);
		my @where
			= (
				[ \[ q{"new"->>'instance_id' = ?}, $instance->id ], \[ q{"old"->>'instance_id' = ?}, $instance->id ] ]
			);
		my $scope = Monitoring::Sneck::DangerNoodle::Inventory::scope($type);
		if ( exists( $scope->{oslvm} ) ) {
			my $null_test = 'NULL';
			if ( defined( $scope->{oslvm} ) ) {
				$null_test = 'NOT NULL';
			}
			push( @where, \( q{coalesce( "new", "old" )->>'oslvm' IS } . $null_test ) );
		}
		# Area sections share one table.
		if ( exists( $scope->{section} ) ) {
			push( @where, \[ q{coalesce( "new", "old" )->>'section' = ?}, $scope->{section} ] );
		}
		my $rs = $self->{schema}->resultset( $source . 'History' )->search( { -and => \@where } );
		foreach my $row ( $rs->all ) {
			my $hash = _row_hash($row);
			$hash->{type} = $type;
			$hash->{key}  = undef;
			my $side = $hash->{new} // $hash->{old};
			if ( defined($side) ) {
				$hash->{key} = $side->{key};
			}
			push( @rows, $hash );
		} ## end foreach my $row ( $rs->all )
	} ## end foreach my $type ( _inventory_types( $call->{args...}))
	@rows = sort { $a->{time} cmp $b->{time} || $a->{type} cmp $b->{type} || $a->{id} <=> $b->{id} } @rows;

	return { full_name => $target->{full_name}, rows => \@rows };
} ## end sub cmd_inventory_history

# _cron_allowed
#
# Checks if a permission covers every instance a cron targets. A cron
# matching nothing is only covered by a entry with no scope, as it could
# match anything later.
#
# Args...
#   - acl :: The ACL object.
#   - permission :: The permission, such as 'cron.edit'.
#   - matched :: Array ref of instance hash refs the cron targets, as from
#     Monitoring::Sneck::DangerNoodle::Cron->matched_instances.
#
# Returns 1 if allowed, otherwise 0.
#
# Example...
#   $self->_cron_allowed( $acl, 'cron.delete', $matched ) or _deny( 'cron.delete', 'nightly-fetch' );
sub _cron_allowed {
	my ( $self, $acl, $permission, $matched ) = @_;

	return 1                                if $acl->is_admin;
	return 0                                if !$acl->has_permission($permission);
	return $acl->allowed( $permission, {} ) if !defined( $matched->[0] );

	foreach my $instance ( @{$matched} ) {
		return 0 if !$acl->allowed( $permission, $instance );
	}

	return 1;
} ## end sub _cron_allowed

# _find_cron
#
# Finds a cron by name and checks a permission against what it targets.
#
# Args...
#   - call :: The call hash ref. The cron name is in args.name.
#   - permission :: The permission, such as 'cron.list'.
#
# Returns the Cron row and a array ref of the instance hash refs it
# currently targets. Dies if it does not exist or is refused.
#
# Example...
#   my ( $row, $matched ) = $self->_find_cron( $call, 'cron.edit' );
sub _find_cron {
	my ( $self, $call, $permission ) = @_;

	my $name = $call->{args}{name} // '';
	my $row  = $self->_find_by_name( 'Cron', $name, 'cron' );

	my $matched = $self->{cron}->matched_instances($row);
	_deny( $permission, $name ) if !$self->_cron_allowed( $call->{acl}, $permission, $matched );

	return ( $row, $matched );
} ## end sub _find_cron

# _cron_args
#
# Picks the args that map to cron columns out of the command args.
#
# Args...
#   - args :: The command args hash ref.
#   - edit :: If true, new_name is used for the name and name is left out,
#     as name is the cron being edited.
#
# Returns a hash ref of only the keys given, ready for
# Monitoring::Sneck::DangerNoodle::Cron->clean_values.
#
# Example...
#   _cron_args( { name => 'nightly', new_name => 'nightly-fetch', enabled => 0 }, 1 );
#   # { name => 'nightly-fetch', enabled => 0 }
sub _cron_args {
	my ( $args, $edit ) = @_;

	my %picked;
	foreach my $key (
		qw(description note ticket_id schedule timezone enabled catch_up allow_overlap job_type job_details
		group_targets_primary_only needs_reboot pickup_timeout run_timeout stream skip_offline canary canary_count batch
		spread_by max_failures sneckary sneckary_timeout verify_gate soak soak_fail cmdb_files cmdb_env cmdb_env_prefix allow_missing_cmdb default_cmdb var_targets inventory_targets
		min_interval sign_until links),
		@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS
		)
	{
		$picked{$key} = $args->{$key} if exists( $args->{$key} );
	} ## end foreach my $key ( ...)
	$picked{template} = $args->{template} if exists( $args->{template} );
	$picked{reset}    = $args->{reset}    if exists( $args->{reset} );
	if ($edit) {
		$picked{name} = $args->{new_name} if exists( $args->{new_name} );
	} else {
		$picked{name} = $args->{name};
	}

	return \%picked;
} ## end sub _cron_args

# _cron_hash
#
# Builds the hash returned for a cron, the row plus the upcoming times
# formatted in its timezone.
#
# Args...
#   - row :: A Cron row.
#   - drop :: Optional array ref of columns to leave out.
#
# Returns a hash ref of the columns, with next_run_local added, the next
# run formatted in the cron's timezone, or undef if disabled, and
# template, the name of the template it uses, if any.
#
# Example...
#   _cron_hash($row);
#   # { id => 3, name => 'nightly-fetch', ..., next_run_local => '2026-10-23 03:00:00 CDT' }
sub _cron_hash {
	my ( $row, $drop ) = @_;

	my $hash = _row_hash( $row, [ @{ $drop // [] }, 'signed_payload' ] );
	$hash->{next_run_local} = undef;
	$hash->{template}       = undef;
	if ( defined( $row->template_id ) ) {
		$hash->{template} = $row->template->name;
	}
	if ( $row->enabled ) {
		my $epoch = $row->result_source->schema->storage->dbh_do(
			sub {
				my ( $storage, $dbh ) = @_;
				return $dbh->selectrow_array( 'SELECT extract(epoch FROM next_run) FROM crons WHERE id = ?',
					undef, $row->id );
			}
		);
		if ( defined($epoch) ) {
			$hash->{next_run_local}
				= Monitoring::Sneck::DangerNoodle::Cron::format_time( int($epoch), $row->timezone );
		}
	} ## end if ( $row->enabled )

	return $hash;
} ## end sub _cron_hash

sub cmd_cron_list {
	my ( $self, $call ) = @_;

	my $acl = $call->{acl};
	_deny('cron.list') if !$acl->has_permission('cron.list');

	my $instances = $self->{jobs}->instances;
	my @rows;
	foreach my $row ( $self->{schema}->resultset('Cron')->search( {}, { order_by => 'name' } )->all ) {
		my $matched = $self->{cron}->matched_instances( $row, $instances );
		next if !$self->_cron_allowed( $acl, 'cron.list', $matched );
		my $hash = _cron_hash( $row, ['job_details'] );
		$hash->{targets}  = scalar( @{$matched} );
		$hash->{signed}   = $self->_cron_signature($row)->{state};
		$hash->{job_type} = $self->{cron}->effective($row)->{job_type};
		push( @rows, $hash );
	}

	return { rows => \@rows };
} ## end sub cmd_cron_list

sub cmd_cron_show {
	my ( $self, $call ) = @_;

	my ( $row, $matched ) = $self->_find_cron( $call, 'cron.list' );

	my @upcoming;
	if ( $row->enabled ) {
		@upcoming = map { Monitoring::Sneck::DangerNoodle::Cron::format_time( $_, $row->timezone ) }
			Monitoring::Sneck::DangerNoodle::Cron::upcoming( $row->schedule, $row->timezone, 5 );
	}

	my @jobs = map { _row_hash( $_, [ 'job_details', 'signed_payload' ] ) }
		$row->jobs->search( {}, { order_by => { -desc => 'id' }, rows => 10 } )->all;

	return {
		row       => _cron_hash($row),
		effective => $self->{cron}->effective($row),
		targets   => [ map { $_->{full_name} } @{$matched} ],
		upcoming  => \@upcoming,
		jobs      => \@jobs,
		signature => $self->_cron_signature($row),
	};
} ## end sub cmd_cron_show

# _cron_signature
#
# Gets how a cron's signature stands, for returning, without the payload.
#
# Args...
#   - row :: The Cron row.
#
# Returns a hash ref of state, problem, signers, and required, as from
# Monitoring::Sneck::DangerNoodle::Cron->signature_status. If that dies,
# such as the secret key being wrong, state is changed with the reason.
#
# Example...
#   my $signature = $self->_cron_signature($row);
#   # { state => 'valid', problem => undef, signers => 2, required => 2 }
sub _cron_signature {
	my ( $self, $row ) = @_;

	my $status = eval { $self->{cron}->signature_status($row) };
	if ( !defined($status) ) {
		my $error = strip_error($EVAL_ERROR);
		return {
			state    => 'changed',
			problem  => $error,
			signers  => 0,
			required => 1,
		};
	}

	return {
		state    => $status->{state},
		problem  => $status->{problem},
		signers  => $status->{signers},
		required => $status->{required},
	};
} ## end sub _cron_signature

# _signed_crons_changed
#
# Finds the signed crons whose signature no longer holds, for warning
# about after a change to something they use.
#
# Args...
#   - rows :: Array ref of Cron rows to look at.
#
# Returns a array ref of the names of those that have signatures but are
# not valid, sorted.
#
# Example...
#   my $changed = $self->_signed_crons_changed( [ $self->{schema}->resultset('Cron')->all ] );
#   # [ 'nightly-backup' ]
sub _signed_crons_changed {
	my ( $self, $rows ) = @_;

	my @names;
	foreach my $row ( @{$rows} ) {
		next if !defined( $row->signing->[0] );
		my $state = $self->_cron_signature($row)->{state};
		if ( $state ne 'valid' && $state ne 'short' ) {
			push( @names, $row->name );
		}
	}

	return [ sort(@names) ];
} ## end sub _signed_crons_changed

sub cmd_cron_payload {
	my ( $self, $call ) = @_;

	my ( $row, $matched ) = $self->_find_cron( $call, 'cron.sign' );
	my $status = $self->{cron}->signature_status($row);
	my $payload;
	if ( $status->{state} eq 'valid' || $status->{state} eq 'short' ) {
		$payload = $status->{payload};
	}
	$payload //= $self->{cron}->payload($row);

	return {
		payload  => $payload,
		targets  => [ map { $_->{full_name} } @{$matched} ],
		state    => $status->{state},
		signers  => $status->{signers},
		required => $status->{required},
		schedule => $row->schedule,
		timezone => $row->timezone,
	};
} ## end sub cmd_cron_payload

sub cmd_cron_sign {
	my ( $self, $call ) = @_;

	my ($row) = $self->_find_cron( $call, 'cron.sign' );

	return $self->{cron}
		->sign( $row, $call->{args}{payload}, $call->{args}{signature}, $call->{who}, $call->{ctx}->username );
}

# _cron_check_save
#
# Checks the permissions needed to save a cron. The cron permission and
# the job.create permission for its job type, and those of the types of its
# links, must cover every instance it would target, along with secret.use if it names secrets, or for a
# user_config cron, for the instances whose CMDB systems name password
# secrets.
#
# Args...
#   - acl :: The ACL object.
#   - permission :: 'cron.create' or 'cron.edit'.
#   - values :: Hash ref from Monitoring::Sneck::DangerNoodle::Cron->clean_values.
#
# Returns nothing. Dies if refused.
#
# Example...
#   $self->_cron_check_save( $acl, 'cron.create', $values );
sub _cron_check_save {
	my ( $self, $acl, $permission, $values ) = @_;

	my $matched     = $self->{cron}->matched_instances($values);
	my $effective   = $self->{cron}->effective($values);
	my $job_type    = $effective->{job_type};
	my $job_details = $effective->{job_details} // {};
	my @secret;
	my @secret_names = Monitoring::Sneck::DangerNoodle::Secrets::secret_names($job_details);
	if (@secret_names) {
		push( @secret, 'secret.use' );
	}
	foreach my $needed ( $permission,
		Monitoring::Sneck::DangerNoodle::Jobs::job_permissions( $job_type, $effective->{job_details} ), @secret )
	{
		_deny( $needed, $values->{name} ) if !$self->_cron_allowed( $acl, $needed, $matched );
	}
	# Its links run on some of the same instances, or a barrier or delegated
	# one on its own, as whoever saved it.
	foreach my $link ( $self->{templates}->resolve_links( $effective->{links} ) ) {
		my $link_matched = $matched;
		if ( $link->{barrier} || $link->{delegate} ) {
			$link_matched = $self->_barrier_targets( $link->{values} );
		}
		foreach my $needed (
			Monitoring::Sneck::DangerNoodle::Jobs::job_permissions(
				$link->{values}{job_type},
				$link->{values}{job_details}
			)
			)
		{
			_deny( $needed, $values->{name} ) if !$self->_cron_allowed( $acl, $needed, $link_matched );
		}
	} ## end foreach my $link ( $self->{templates}->resolve_links...)

	# A user_config cron hands out the password secrets the CMDB systems of
	# its instances name.
	my @with_secrets;
	foreach my $instance ( @{$matched} ) {
		my @user_secrets = $self->{cmdb}->user_secrets( $effective, $instance->{id} );
		if (@user_secrets) {
			push( @with_secrets, $instance );
		}
	}
	if ( defined( $with_secrets[0] ) ) {
		_deny( 'secret.use', $values->{name} ) if !$self->_cron_allowed( $acl, 'secret.use', \@with_secrets );
	}

	return;
} ## end sub _cron_check_save

# _barrier_targets
#
# Resolves the targets of a barrier or delegated chain link from its
# template's values, for checking who may save a cron with it.
#
# Args...
#   - values :: Hash ref of the link's job values, as from
#     Monitoring::Sneck::DangerNoodle::Templates resolve_links.
#
# Returns a array ref of the instance hash refs matched, as
# Monitoring::Sneck::DangerNoodle::Jobs resolve_targets gives.
#
# Example...
#   my $matched = $self->_barrier_targets( { group_targets => ['web'] } );
sub _barrier_targets {
	my ( $self, $values ) = @_;

	my %targets = (
		var_targets                => $values->{var_targets},
		inventory_targets          => $values->{inventory_targets},
		group_targets_primary_only => $values->{group_targets_primary_only},
		needs_reboot               => $values->{needs_reboot},
	);
	foreach my $field (@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS) {
		$targets{$field} = $values->{$field} // [];
	}

	return $self->{jobs}->resolve_targets(%targets);
} ## end sub _barrier_targets

sub cmd_cron_create {
	my ( $self, $call ) = @_;

	my $acl = $call->{acl};
	_deny('cron.create') if !$acl->has_permission('cron.create');

	my $values = $self->{cron}->clean_values( _cron_args( $call->{args}, 0 ) );
	$self->_cron_check_save( $acl, 'cron.create', $values );

	my $row = $self->{cron}->save( $values, undef, $call->{who} );

	return { row => _cron_hash($row) };
} ## end sub cmd_cron_create

sub cmd_cron_edit {
	my ( $self, $call ) = @_;

	my ($row) = $self->_find_cron( $call, 'cron.edit' );
	$self->_repo_locked( $row, 'cron' );

	my $args = _cron_args( $call->{args}, 1 );
	if ( !%{$args} ) {
		die( 'nothing to change' . "\n" );
	}
	my $values = $self->{cron}->clean_values( $args, $row );
	$self->_cron_check_save( $call->{acl}, 'cron.edit', $values );

	$row = $self->{cron}->save( $values, $row, $call->{who} );

	my $row_hash          = _cron_hash($row);
	my $signature_changed = @{ $self->_signed_crons_changed( [$row] ) } ? 1 : 0;

	return { row => $row_hash, signature_changed => $signature_changed };
} ## end sub cmd_cron_edit

sub cmd_cron_delete {
	my ( $self, $call ) = @_;

	my ($row) = $self->_find_cron( $call, 'cron.delete' );
	$self->_repo_locked( $row, 'cron' );
	$self->{cron}->remove( $row, $call->{who} );

	return { deleted => $row->name };
}

sub cmd_cron_history {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};

	my $id;
	if ( defined( $args->{id} ) ) {
		$id = $args->{id};
		if ( $id !~ /\A[0-9]+\z/ ) {
			die( '"id" must be a cron ID' . "\n" );
		}
	} else {
		$id = $self->_history_id_by_name( 'Cron', $args->{name} // '' );
	}

	my $row     = $self->{schema}->resultset('Cron')->find($id);
	my $matched = [];
	if ( defined($row) ) {
		$matched = $self->{cron}->matched_instances($row);
	}
	_deny( 'cron.list', 'cron ' . $id ) if !$self->_cron_allowed( $acl, 'cron.list', $matched );

	return $self->_history( 'CronHistory', 'cron_id', $id, ['signed_payload'] );
} ## end sub cmd_cron_history

sub cmd_cron_next {
	my ( $self, $call ) = @_;

	my $args  = $call->{args};
	my $count = $args->{count} // 5;
	if ( $count !~ /\A[1-9][0-9]*\z/ || $count > 100 ) {
		die( '"count" must be 1 to 100' . "\n" );
	}

	my ( $schedule, $timezone );
	if ( defined( $args->{name} ) ) {
		my ($row) = $self->_find_cron( $call, 'cron.list' );
		$schedule = $row->schedule;
		$timezone = $row->timezone;
	} else {
		$schedule = $args->{schedule};
		$timezone = $args->{timezone} // 'UTC';
	}

	my @times = Monitoring::Sneck::DangerNoodle::Cron::upcoming( $schedule, $timezone, $count );

	return {
		schedule => $schedule,
		timezone => $timezone,
		times    => [ map { Monitoring::Sneck::DangerNoodle::Cron::format_time( $_, $timezone ) } @times ],
	};
} ## end sub cmd_cron_next

# _template_args
#
# Picks the args that map to template columns out of the command args.
#
# Args...
#   - args :: The command args hash ref.
#   - edit :: If true, new_name is used for the name and name is left out,
#     as name is the template being edited.
#
# Returns a hash ref of only the keys given, ready for
# Monitoring::Sneck::DangerNoodle::Templates->clean_values.
#
# Example...
#   _template_args( { name => 'uptime', new_name => 'web-uptime', run_timeout => 60 }, 1 );
#   # { name => 'web-uptime', run_timeout => 60 }
sub _template_args {
	my ( $args, $edit ) = @_;

	my %picked;
	foreach my $key (
		@Monitoring::Sneck::DangerNoodle::Templates::JOB_FIELDS,
		@Monitoring::Sneck::DangerNoodle::Templates::SIGN_FIELDS
		)
	{
		$picked{$key} = $args->{$key} if exists( $args->{$key} );
	}
	if ($edit) {
		$picked{name} = $args->{new_name} if exists( $args->{new_name} );
	} else {
		$picked{name} = $args->{name};
	}

	return \%picked;
} ## end sub _template_args

sub cmd_template_list {
	my ( $self, $call ) = @_;

	_deny('template.list') if !$call->{acl}->allowed('template.list');

	my @rows;
	foreach my $row ( $self->{schema}->resultset('Template')->search( {}, { order_by => 'name' } )->all ) {
		my $hash = _template_hash( $row, ['job_details'] );
		$hash->{signed} = $self->{templates}->signature_status($row)->{state};
		push( @rows, $hash );
	}

	return { rows => \@rows };
} ## end sub cmd_template_list

# _template_hash
#
# Builds the hash returned for a template, without what is only for the
# server, its sealed signed payload and signing salt.
#
# Args...
#   - row :: The Template row.
#   - drop :: Optional array ref of more columns to leave out.
#
# Returns a hash ref of its columns.
#
# Example...
#   my $hash = _template_hash( $row, ['job_details'] );
sub _template_hash {
	my ( $row, $drop ) = @_;

	return _row_hash( $row, [ @{ $drop // [] }, 'signed_payload', 'signing_salt' ] );
}

# _repo_locked
#
# Refuses changing or deleting a template or cron synced from files_dir
# when files_dir_lock is set, as it is meant to be changed in git.
#
# Args...
#   - row :: The Template or Cron row.
#   - what :: 'template' or 'cron'.
#
# Returns nothing. Dies if it is locked.
#
# Example...
#   $self->_repo_locked( $row, 'template' );
sub _repo_locked {
	my ( $self, $row, $what ) = @_;

	return if !$self->{dn}->config->{files_dir_lock};
	return if $row->source ne 'repo';

	die(      $what . ' '
			. $row->name
			. ' comes from files_dir, and files_dir_lock is set, so change it there and sync instead'
			. "\n" );
} ## end sub _repo_locked

# _template_allowed
#
# Checks a permission for a template against every instance it targets
# now, the same as for crons.
#
# Args...
#   - acl :: The ACL object.
#   - permission :: The permission, such as 'template.sign'.
#   - row :: The Template row.
#
# Returns 1 if allowed, else 0, and the array ref of the instances it
# targets.
#
# Example...
#   my ( $allowed, $matched ) = $self->_template_allowed( $acl, 'template.sign', $row );
sub _template_allowed {
	my ( $self, $acl, $permission, $row ) = @_;

	my $template_values = Monitoring::Sneck::DangerNoodle::Templates::template_values($row);
	my @check_results   = $self->{templates}->check_job_values($template_values);
	my $matched         = $check_results[1];
	my $allowed         = $self->_cron_allowed( $acl, $permission, $matched );

	return ( $allowed, $matched );
} ## end sub _template_allowed

sub cmd_template_payload {
	my ( $self, $call ) = @_;

	my $row = $self->{templates}->find( $call->{args}{name} );
	my ( $allowed, $matched ) = $self->_template_allowed( $call->{acl}, 'template.sign', $row );
	_deny( 'template.sign', $row->name ) if !$allowed;
	my $status = $self->{templates}->signature_status($row);
	my $payload;
	if ( $status->{state} eq 'valid' || $status->{state} eq 'short' ) {
		$payload = $status->{payload};
	}
	$payload //= $self->{templates}->payload($row);

	return {
		payload  => $payload,
		targets  => [ map { $_->{full_name} } @{$matched} ],
		state    => $status->{state},
		signers  => $status->{signers},
		required => $status->{required},
	};
} ## end sub cmd_template_payload

sub cmd_template_sign {
	my ( $self, $call ) = @_;

	my $row = $self->{templates}->find( $call->{args}{name} );
	my ($allowed) = $self->_template_allowed( $call->{acl}, 'template.sign', $row );
	_deny( 'template.sign', $row->name ) if !$allowed;

	return $self->{templates}
		->sign( $row, $call->{args}{payload}, $call->{args}{signature}, $call->{who}, $call->{ctx}->username );
} ## end sub cmd_template_sign

sub cmd_template_show {
	my ( $self, $call ) = @_;

	_deny('template.list') if !$call->{acl}->allowed('template.list');

	my $row    = $self->{templates}->find( $call->{args}{name} );
	my $status = $self->{templates}->signature_status($row);
	delete( $status->{payload} );

	return {
		row       => _template_hash($row),
		crons     => [ $row->crons->search( {}, { order_by => 'name' } )->get_column('name')->all ],
		signature => $status,
	};
} ## end sub cmd_template_show

sub cmd_template_create {
	my ( $self, $call ) = @_;

	_deny('template.create') if !$call->{acl}->allowed('template.create');

	my $values = $self->{templates}->clean_values( _template_args( $call->{args}, 0 ) );
	# The templates its links name must be there now, if not when syncing.
	$self->{templates}->resolve_links( $values->{links} );
	my $row = $self->{templates}->save( $values, undef, $call->{who} );

	return { row => _template_hash($row) };
} ## end sub cmd_template_create

sub cmd_template_edit {
	my ( $self, $call ) = @_;

	my $acl = $call->{acl};
	_deny('template.edit') if !$acl->allowed('template.edit');

	my $row = $self->{templates}->find( $call->{args}{name} );
	$self->_repo_locked( $row, 'template' );
	my $args = _template_args( $call->{args}, 1 );
	if ( !%{$args} ) {
		die( 'nothing to change' . "\n" );
	}

	my $values = $self->{templates}->clean_values( $args, $row );

	# Crons using it run what it says, so the editor needs to be allowed to
	# create those jobs.
	my @permissions
		= Monitoring::Sneck::DangerNoodle::Jobs::job_permissions( $values->{job_type}, $values->{job_details} );
	# A barrier or delegated link runs on its own targets, whatever the cron
	# targets.
	my @barrier_checks;
	foreach my $link ( $self->{templates}->resolve_links( $values->{links} ) ) {
		my @link_permissions = Monitoring::Sneck::DangerNoodle::Jobs::job_permissions( $link->{values}{job_type},
			$link->{values}{job_details} );
		if ( $link->{barrier} || $link->{delegate} ) {
			push( @barrier_checks, [ \@link_permissions, $self->_barrier_targets( $link->{values} ) ] );
		} else {
			push( @permissions, @link_permissions );
		}
	}
	foreach my $cron ( @{ $self->{templates}->dependent_crons( $values, $row ) } ) {
		my @checks = ( [ \@permissions, $cron->{matched} ], @barrier_checks );
		foreach my $check (@checks) {
			my ( $needed, $matched ) = @{$check};
			foreach my $permission ( @{$needed} ) {
				if ( !$self->_cron_allowed( $acl, $permission, $matched ) ) {
					_deny( $permission, 'cron ' . $cron->{row}->name . ', which uses this template' );
				}
			}
		}
	} ## end foreach my $cron ( @{ $self->{templates}->dependent_crons...})

	$row = $self->{templates}->save( $values, $row, $call->{who} );
	my @using = $self->{schema}->resultset('Cron')->search( { template_id => $row->id } )->all;

	return { row => _template_hash($row), signed_crons => $self->_signed_crons_changed( \@using ) };
} ## end sub cmd_template_edit

sub cmd_template_delete {
	my ( $self, $call ) = @_;

	_deny('template.delete') if !$call->{acl}->allowed('template.delete');

	my $row = $self->{templates}->find( $call->{args}{name} );
	$self->_repo_locked( $row, 'template' );
	$self->{templates}->remove( $row, $call->{who} );

	return { deleted => $row->name };
} ## end sub cmd_template_delete

sub cmd_template_history {
	my ( $self, $call ) = @_;

	_deny('template.list') if !$call->{acl}->allowed('template.list');

	my $args = $call->{args};
	my $id;
	if ( defined( $args->{id} ) ) {
		$id = $args->{id};
		if ( $id !~ /\A[0-9]+\z/ ) {
			die( '"id" must be a template ID' . "\n" );
		}
	} else {
		$id = $self->_history_id_by_name( 'Template', $args->{name} // '' );
	}

	return $self->_history( 'TemplateHistory', 'template_id', $id );
} ## end sub cmd_template_history

# _sneck_rows
#
# Fetches the sneck status rows of the instances given, with stale worked
# out from the sneck_stale config.
#
# Args...
#   - allowed :: Hash ref of instance IDs to target hashes, as from
#     _allowed_instances.
#
# Returns a hash ref of instance IDs to status hash refs, each with
# full_name and stale added. Instances with no sneck results are left out.
#
# Example...
#   my $status = $self->_sneck_rows($allowed);
#   # { 4 => { instance_id => 4, ok => 3, ..., full_name => 'www:web:web-01', stale => 0 } }
sub _sneck_rows {
	my ( $self, $allowed ) = @_;

	return {} if !%{$allowed};

	my %rows;
	my $rs = $self->{schema}->resultset('SneckStatus')->search(
		{ instance_id => { -in => [ keys( %{$allowed} ) ] } },
		{
			'+select' =>
				[ \[ 'received_at < now() - make_interval( secs => ? )', $self->{dn}->config->{sneck_stale} ] ],
			'+as' => ['stale'],
		}
	);
	foreach my $row ( $rs->all ) {
		my %hash = $row->get_columns;
		if ( $hash{stale} ) {
			$hash{stale} = 1;
		} else {
			$hash{stale} = 0;
		}
		$hash{compliance_score} += 0 if defined( $hash{compliance_score} );
		$hash{full_name} = $allowed->{ $row->instance_id }{full_name};
		$rows{ $row->instance_id } = \%hash;
	} ## end foreach my $row ( $rs->all )

	return \%rows;
} ## end sub _sneck_rows

# _results_rows
#
# Fetches present check or compliance rows for the instances given, sorted
# by full name then check name, with full_name added.
#
# Args...
#   - source :: 'SneckCheck' or 'ComplianceResult'.
#   - allowed :: Hash ref of instance IDs to target hashes, as from
#     _allowed_instances.
#   - search :: Optional extra search conditions.
#
# Returns a array ref of row hash refs.
#
# Example...
#   my $rows = $self->_results_rows( 'SneckCheck', $allowed, { state => { '!=' => 'ok' } } );
sub _results_rows {
	my ( $self, $source, $allowed, $search ) = @_;

	return [] if !%{$allowed};

	my %full_search;
	if ( defined($search) ) {
		%full_search = %{$search};
	}
	$full_search{present}     = 1;
	$full_search{instance_id} = { -in => [ keys( %{$allowed} ) ] };

	my @rows;
	foreach my $row ( $self->{schema}->resultset($source)->search( \%full_search )->all ) {
		my $hash = _row_hash($row);
		$hash->{full_name} = $allowed->{ $row->instance_id }{full_name};
		push( @rows, $hash );
	}
	@rows = sort { _compare_by_keys( $a, $b, 'full_name', 'name' ) } @rows;

	return \@rows;
} ## end sub _results_rows

# _results_history
#
# Fetches the history of the checks or compliance results of a instance.
#
# Args...
#   - source :: 'SneckCheck' or 'ComplianceResult'.
#   - instance_id :: The instance ID.
#   - name :: Optional check name to limit it to.
#
# Returns a array ref of history row hash refs in the order they
# happened, each with check, the check name, added.
#
# Example...
#   my $rows = $self->_results_history( 'ComplianceResult', 4, 'ssh_no_root' );
sub _results_history {
	my ( $self, $source, $instance_id, $name ) = @_;

	my %search = ( instance_id => $instance_id );
	$search{name} = $name if defined($name);
	my %names;
	foreach my $result_row ( $self->{schema}->resultset($source)->search( \%search )->all ) {
		$names{ $result_row->id } = $result_row->name;
	}
	return [] if !%names;

	my $column = 'compliance_result_id';
	if ( $source eq 'SneckCheck' ) {
		$column = 'sneck_check_id';
	}
	my @rows;
	foreach my $row ( $self->{schema}->resultset( $source . 'History' )
		->search( { $column => { -in => [ keys(%names) ] } }, { order_by => 'id' } )
		->all )
	{
		my $hash = _row_hash($row);
		$hash->{check} = $names{ $row->get_column($column) };
		push( @rows, $hash );
	}

	return \@rows;
} ## end sub _results_history

sub cmd_sneck_list {
	my ( $self, $call ) = @_;

	_deny('sneck.list') if !$call->{acl}->has_permission('sneck.list');

	my $status = $self->_sneck_rows( $self->_allowed_instances( $call->{acl}, 'sneck.list', $call->{args} ) );

	return { rows => [ sort { $a->{full_name} cmp $b->{full_name} } values( %{$status} ) ] };
}

sub cmd_sneck_show {
	my ( $self, $call ) = @_;

	my ( $instance, $target ) = $self->_find_instance( $call, 'sneck.list' );

	my %search = ( instance_id => $instance->id );
	$search{present} = 1 if !$call->{args}{removed};

	my $sneck_rows = $self->_sneck_rows( { $instance->id => $target } );
	my @checks;
	foreach my $check ( $self->{schema}->resultset('SneckCheck')->search( \%search, { order_by => 'name' } )->all ) {
		push( @checks, _row_hash($check) );
	}

	return {
		full_name => $target->{full_name},
		status    => $sneck_rows->{ $instance->id },
		checks    => \@checks,
	};
} ## end sub cmd_sneck_show

sub cmd_sneck_failing {
	my ( $self, $call ) = @_;

	_deny('sneck.list') if !$call->{acl}->has_permission('sneck.list');

	return {
		rows => $self->_results_rows(
			'SneckCheck',
			$self->_allowed_instances( $call->{acl}, 'sneck.list', $call->{args} ),
			{ state => { '!=' => 'ok' } }
		)
	};
} ## end sub cmd_sneck_failing

sub cmd_sneck_history {
	my ( $self, $call ) = @_;

	my ( $instance, $target ) = $self->_find_instance( $call, 'sneck.list' );

	return {
		full_name => $target->{full_name},
		rows      => $self->_results_history( 'SneckCheck', $instance->id, $call->{args}{check} ),
	};
} ## end sub cmd_sneck_history

# _compliance_counts
#
# Tallies compliance rows into counts and a score.
#
# Args...
#   - rows :: Array ref of compliance result row hash refs.
#
# Returns a hash ref of counts for each state plus waived, and score.
#
# Example...
#   _compliance_counts($rows);    # { ok => 9, warning => 0, critical => 1, unknown => 0, errored => 0, waived => 1, score => 90 }
sub _compliance_counts {
	my ($rows) = @_;

	my %counts;
	foreach my $state ( @Monitoring::Sneck::DangerNoodle::Sneck::STATES, 'waived' ) {
		$counts{$state} = 0;
	}
	foreach my $row ( @{$rows} ) {
		if ( defined( $row->{waived_by} ) ) {
			$counts{waived}++;
		} else {
			$counts{ $row->{state} }++;
		}
	}
	$counts{score} = Monitoring::Sneck::DangerNoodle::Sneck::score( \%counts );

	return \%counts;
} ## end sub _compliance_counts

sub cmd_compliance_summary {
	my ( $self, $call ) = @_;

	my $args = $call->{args};
	_deny('compliance.list') if !$call->{acl}->has_permission('compliance.list');

	my $allowed = $self->_allowed_instances( $call->{acl}, 'compliance.list', $args );
	my %search;
	$search{framework} = $args->{framework} if defined( $args->{framework} );
	my $rows   = $self->_results_rows( 'ComplianceResult', $allowed, \%search );
	my $status = $self->_sneck_rows($allowed);

	my %by_framework;
	foreach my $row ( @{$rows} ) {
		push( @{ $by_framework{ $row->{framework} // '' } }, $row );
	}
	my %instances;
	foreach my $row ( @{$rows} ) {
		$instances{ $row->{instance_id} } = 1;
	}

	my %frameworks;
	foreach my $framework ( keys(%by_framework) ) {
		next if $framework eq '';
		$frameworks{$framework} = _compliance_counts( $by_framework{$framework} );
	}

	my $stale_count = 0;
	foreach my $sneck_row ( values( %{$status} ) ) {
		next if !$instances{ $sneck_row->{instance_id} };
		next if !$sneck_row->{stale};
		$stale_count++;
	}

	return {
		overall    => _compliance_counts($rows),
		frameworks => \%frameworks,
		instances  => scalar( keys(%instances) ),
		stale      => $stale_count,
	};
} ## end sub cmd_compliance_summary

sub cmd_compliance_list {
	my ( $self, $call ) = @_;

	my $args = $call->{args};
	_deny('compliance.list') if !$call->{acl}->has_permission('compliance.list');

	my $allowed = $self->_allowed_instances( $call->{acl}, 'compliance.list', $args );
	my %search;
	$search{framework} = $args->{framework} if defined( $args->{framework} );
	my $status = $self->_sneck_rows($allowed);

	my %by_instance;
	foreach my $row ( @{ $self->_results_rows( 'ComplianceResult', $allowed, \%search ) } ) {
		push( @{ $by_instance{ $row->{instance_id} } }, $row );
	}

	my @rows;
	foreach my $instance_id ( keys(%by_instance) ) {
		my $row = _compliance_counts( $by_instance{$instance_id} );
		$row->{instance_id} = $instance_id;
		$row->{full_name}   = $allowed->{$instance_id}{full_name};
		$row->{received_at} = $status->{$instance_id}{received_at};
		$row->{stale}       = 0;
		if ( defined( $status->{$instance_id}{stale} ) ) {
			$row->{stale} = $status->{$instance_id}{stale};
		}
		push( @rows, $row );
	} ## end foreach my $instance_id ( keys(%by_instance) )
	@rows = sort { $a->{full_name} cmp $b->{full_name} } @rows;

	return { rows => \@rows };
} ## end sub cmd_compliance_list

sub cmd_compliance_show {
	my ( $self, $call ) = @_;

	my ( $instance, $target ) = $self->_find_instance( $call, 'compliance.list' );

	my %search = ( instance_id => $instance->id );
	$search{present} = 1 if !$call->{args}{removed};

	my $sneck_rows = $self->_sneck_rows( { $instance->id => $target } );
	my $results_rs = $self->{schema}->resultset('ComplianceResult')->search( \%search, { order_by => 'name' } );
	my @results;
	foreach my $result_row ( $results_rs->all ) {
		push( @results, _row_hash($result_row) );
	}

	return {
		full_name => $target->{full_name},
		status    => $sneck_rows->{ $instance->id },
		results   => \@results,
	};
} ## end sub cmd_compliance_show

sub cmd_compliance_failing {
	my ( $self, $call ) = @_;

	my $args = $call->{args};
	_deny('compliance.list') if !$call->{acl}->has_permission('compliance.list');

	my %search = ( state => { '!=' => 'ok' }, waived_by => undef );
	$search{framework} = $args->{framework} if defined( $args->{framework} );
	$search{severity}  = $args->{severity}  if defined( $args->{severity} );

	return {
		rows => $self->_results_rows(
			'ComplianceResult', $self->_allowed_instances( $call->{acl}, 'compliance.list', $args ), \%search
		)
	};
} ## end sub cmd_compliance_failing

sub cmd_compliance_control {
	my ( $self, $call ) = @_;

	my $args = $call->{args};
	_deny('compliance.list') if !$call->{acl}->has_permission('compliance.list');
	if ( !defined( $args->{control} ) || ref( $args->{control} ) || $args->{control} eq '' ) {
		die( '"control" is required' . "\n" );
	}

	my %search = ( control => $args->{control} );
	$search{framework} = $args->{framework} if defined( $args->{framework} );
	my $rows = $self->_results_rows( 'ComplianceResult',
		$self->_allowed_instances( $call->{acl}, 'compliance.list', $args ), \%search );

	return { control => $args->{control}, counts => _compliance_counts($rows), rows => $rows };
} ## end sub cmd_compliance_control

sub cmd_compliance_waived {
	my ( $self, $call ) = @_;

	my $args = $call->{args};
	_deny('compliance.list') if !$call->{acl}->has_permission('compliance.list');
	if ( defined( $args->{expiring} ) && $args->{expiring} !~ /\A[0-9]+\z/ ) {
		die( '"expiring" must be a number of days' . "\n" );
	}

	my $rows = $self->_results_rows(
		'ComplianceResult',
		$self->_allowed_instances( $call->{acl}, 'compliance.list', $args ),
		{ waived_by => { '!=' => undef } }
	);

	my @waiver_ids;
	foreach my $row ( @{$rows} ) {
		next if !defined( $row->{waiver_id} );
		push( @waiver_ids, $row->{waiver_id} );
	}
	my %waivers;
	foreach
		my $waiver ( $self->{schema}->resultset('ComplianceWaiver')->search( { id => { -in => \@waiver_ids } } )->all )
	{
		$waivers{ $waiver->id } = $waiver;
	}

	my $cutoff;
	if ( defined( $args->{expiring} ) ) {
		$cutoff = $self->{schema}->storage->dbh_do(
			sub {
				my ( $storage, $dbh ) = @_;
				return $dbh->selectrow_array( q{SELECT to_char( now() + make_interval( days => ? ), 'YYYY-MM-DD' )},
					undef, $args->{expiring} );
			}
		);
	}

	my @rows;
	foreach my $row ( @{$rows} ) {
		if ( $row->{waived_by} eq 'central' && defined( $waivers{ $row->{waiver_id} // '' } ) ) {
			my $waiver = $waivers{ $row->{waiver_id} };
			$row->{until}  = $waiver->until;
			$row->{reason} = $waiver->description;
		} else {
			$row->{until}  = $row->{waived_until};
			$row->{reason} = $row->{waiver};
		}
		if ( defined($cutoff) ) {
			# Only those running out by the cutoff, which never expiring ones do not.
			next if !defined( $row->{until} );
			next if substr( $row->{until}, 0, 10 ) gt $cutoff;
		}
		push( @rows, $row );
	} ## end foreach my $row ( @{$rows} )

	return { rows => \@rows };
} ## end sub cmd_compliance_waived

sub cmd_compliance_history {
	my ( $self, $call ) = @_;

	my ( $instance, $target ) = $self->_find_instance( $call, 'compliance.list' );

	return {
		full_name => $target->{full_name},
		rows      => $self->_results_history( 'ComplianceResult', $instance->id, $call->{args}{check} ),
	};
} ## end sub cmd_compliance_history

sub cmd_compliance_scores {
	my ( $self, $call ) = @_;

	my ( $instance, $target ) = $self->_find_instance( $call, 'compliance.list' );

	my $limit = $call->{args}{limit} // 100;
	if ( $limit !~ /\A[1-9][0-9]*\z/ ) {
		die( '"limit" must be a positive integer' . "\n" );
	}

	my $scores_rs = $self->{schema}->resultset('ComplianceScore')->search(
		{
			instance_id => $instance->id,
			framework   => $call->{args}{framework},
		},
		{
			order_by => { -desc => 'id' },
			rows     => $limit,
		}
	);
	my @rows;
	foreach my $score_row ( $scores_rs->all ) {
		my $hash = _row_hash($score_row);
		$hash->{score} += 0 if defined( $hash->{score} );
		push( @rows, $hash );
	}
	# Fetched newest first for the limit, returned oldest first.
	@rows = reverse(@rows);

	return { full_name => $target->{full_name}, framework => $call->{args}{framework}, rows => \@rows };
} ## end sub cmd_compliance_scores

# _waiver_args
#
# Picks the args that map to waiver columns out of the command args.
#
# Args...
#   - args :: The command args hash ref.
#
# Returns a hash ref of only the keys given.
#
# Example...
#   _waiver_args( { id => 3, until => '2027-01-01' } );    # { until => '2027-01-01' }
sub _waiver_args {
	my ($args) = @_;

	my %picked;
	foreach my $key ( 'description', 'ticket_id', 'framework', 'until',
		@Monitoring::Sneck::DangerNoodle::Waivers::PATTERN_FIELDS, 'vars' )
	{
		$picked{$key} = $args->{$key} if exists( $args->{$key} );
	}

	return \%picked;
} ## end sub _waiver_args

# _find_waiver
#
# Finds a waiver by ID and checks a permission against the instances it
# matches.
#
# Args...
#   - call :: The call hash ref. The ID is in args.id.
#   - permission :: The permission, such as 'waiver.edit'.
#
# Returns the ComplianceWaiver row. Dies if it does not exist or is
# refused.
#
# Example...
#   my $row = $self->_find_waiver( $call, 'waiver.edit' );
sub _find_waiver {
	my ( $self, $call, $permission ) = @_;

	my $row = $self->_find_by_id( 'ComplianceWaiver', $call->{args}{id}, 'waiver' );
	if ( !$self->_cron_allowed( $call->{acl}, $permission, $self->{waivers}->matched_instances($row) ) ) {
		_deny( $permission, 'waiver ' . $row->id );
	}

	return $row;
} ## end sub _find_waiver

# _waiver_hash
#
# Builds the hash returned for a waiver.
#
# Args...
#   - row :: A ComplianceWaiver row.
#
# Returns a hash ref of the columns, with expired, 0 or 1, and waiving,
# the number of results it currently waives, added.
#
# Example...
#   $self->_waiver_hash($row);    # { id => 3, ..., expired => 0, waiving => 12 }
sub _waiver_hash {
	my ( $self, $row ) = @_;

	my $hash = _row_hash($row);
	$hash->{expired} = 0;
	if ( $self->{schema}->resultset('ComplianceWaiver')
		->search( { id => $row->id, until => { '<=' => \'now()' } } )
		->count )
	{
		$hash->{expired} = 1;
	}
	$hash->{waiving}
		= $self->{schema}->resultset('ComplianceResult')->search( { waiver_id => $row->id, present => 1 } )->count;

	return $hash;
} ## end sub _waiver_hash

sub cmd_waiver_list {
	my ( $self, $call ) = @_;

	my $acl = $call->{acl};
	_deny('waiver.list') if !$acl->has_permission('waiver.list');

	my %search;
	$search{until} = { '>' => \'now()' } if !$call->{args}{expired};

	my @rows;
	foreach my $row ( $self->{schema}->resultset('ComplianceWaiver')->search( \%search, { order_by => 'id' } )->all ) {
		my $matched = $self->{waivers}->matched_instances($row);
		next if !$self->_cron_allowed( $acl, 'waiver.list', $matched );
		push( @rows, $self->_waiver_hash($row) );
	}

	return { rows => \@rows };
} ## end sub cmd_waiver_list

sub cmd_waiver_show {
	my ( $self, $call ) = @_;

	my $row = $self->_find_waiver( $call, 'waiver.list' );

	my $waived_rs = $self->{schema}->resultset('ComplianceResult')->search(
		{
			waiver_id => $row->id,
			present   => 1,
		},
		{
			prefetch => { instance => [ 'slug', 'group' ] },
			order_by => 'me.name',
		}
	);
	my @waiving;
	foreach my $result_row ( $waived_rs->all ) {
		my $instance = $result_row->instance;
		push(
			@waiving,
			{
				full_name => full_name( $instance->slug->name, $instance->group->name, $instance->name ),
				name      => $result_row->name,
				control   => $result_row->control,
				state     => $result_row->state,
			}
		);
	} ## end foreach my $result_row ( $waived_rs->all )

	return {
		row     => $self->_waiver_hash($row),
		waiving => \@waiving,
	};
} ## end sub cmd_waiver_show

# _waiver_check_save
#
# Checks the permission needed to save a waiver covers every instance it
# would match.
#
# Args...
#   - acl :: The ACL object.
#   - permission :: 'waiver.create' or 'waiver.edit'.
#   - values :: Hash ref from Monitoring::Sneck::DangerNoodle::Waivers->clean_values.
#
# Returns nothing. Dies if refused.
#
# Example...
#   $self->_waiver_check_save( $acl, 'waiver.create', $values );
sub _waiver_check_save {
	my ( $self, $acl, $permission, $values ) = @_;

	if ( !$self->_cron_allowed( $acl, $permission, $self->{waivers}->matched_instances($values) ) ) {
		_deny($permission);
	}

	return;
}

sub cmd_waiver_create {
	my ( $self, $call ) = @_;

	_deny('waiver.create') if !$call->{acl}->has_permission('waiver.create');

	my $values = $self->{waivers}->clean_values( _waiver_args( $call->{args} ) );
	$self->_waiver_check_save( $call->{acl}, 'waiver.create', $values );
	my $row     = $self->{waivers}->save( $values, undef, $call->{who} );
	my $changed = $self->{sneck}->reapply_waivers( undef, $call->{who} );

	return { row => $self->_waiver_hash($row), changed => $changed };
} ## end sub cmd_waiver_create

sub cmd_waiver_edit {
	my ( $self, $call ) = @_;

	my $row  = $self->_find_waiver( $call, 'waiver.edit' );
	my $args = _waiver_args( $call->{args} );
	if ( !%{$args} ) {
		die( 'nothing to change' . "\n" );
	}
	my $values = $self->{waivers}->clean_values( $args, $row );
	$self->_waiver_check_save( $call->{acl}, 'waiver.edit', $values );
	$row = $self->{waivers}->save( $values, $row, $call->{who} );
	my $changed = $self->{sneck}->reapply_waivers( undef, $call->{who} );

	return { row => $self->_waiver_hash($row), changed => $changed };
} ## end sub cmd_waiver_edit

sub cmd_waiver_delete {
	my ( $self, $call ) = @_;

	my $row = $self->_find_waiver( $call, 'waiver.delete' );
	my $id  = $row->id;
	$self->{waivers}->remove( $row, $call->{who} );
	my $changed = $self->{sneck}->reapply_waivers( undef, $call->{who} );

	return { deleted => $id, changed => $changed };
} ## end sub cmd_waiver_delete

sub cmd_waiver_history {
	my ( $self, $call ) = @_;

	my $id = $call->{args}{id} // '';
	if ( $id !~ /\A[0-9]+\z/ ) {
		die( '"id" must be a waiver ID' . "\n" );
	}
	my $row     = $self->{schema}->resultset('ComplianceWaiver')->find($id);
	my $matched = [];
	if ( defined($row) ) {
		$matched = $self->{waivers}->matched_instances($row);
	}
	_deny( 'waiver.list', 'waiver ' . $id ) if !$self->_cron_allowed( $call->{acl}, 'waiver.list', $matched );

	return $self->_history( 'ComplianceWaiverHistory', 'compliance_waiver_id', $id );
} ## end sub cmd_waiver_history

# _vuln_exception_args
#
# Picks the args that map to vulnerability exception columns out of the
# command args.
#
# Args...
#   - args :: The command args hash ref.
#
# Returns a hash ref of only the keys given.
#
# Example...
#   _vuln_exception_args( { id => 3, until => '2027-01-01' } );    # { until => '2027-01-01' }
sub _vuln_exception_args {
	my ($args) = @_;

	my %picked;
	foreach my $key (@Monitoring::Sneck::DangerNoodle::VulnExceptions::FIELDS) {
		$picked{$key} = $args->{$key} if exists( $args->{$key} );
	}

	return \%picked;
} ## end sub _vuln_exception_args

# _find_vuln_exception
#
# Finds a vulnerability exception by ID and checks a permission against
# the instances it applies to.
#
# Args...
#   - call :: The call hash ref. The ID is in args.id.
#   - permission :: The permission, such as 'vuln_exception.edit'.
#
# Returns the VulnException row. Dies if it does not exist or is refused.
#
# Example...
#   my $row = $self->_find_vuln_exception( $call, 'vuln_exception.edit' );
sub _find_vuln_exception {
	my ( $self, $call, $permission ) = @_;

	my $row = $self->_find_by_id( 'VulnException', $call->{args}{id}, 'vulnerability exception' );
	if ( !$self->_cron_allowed( $call->{acl}, $permission, $self->{vuln_exceptions}->matched_instances($row) ) ) {
		_deny( $permission, 'vulnerability exception ' . $row->id );
	}

	return $row;
} ## end sub _find_vuln_exception

# _oslvm_images
#
# Finds the image of each Docker or Podman container, for showing and
# matching the findings that came from it.
#
# Args...
#   - instance_ids :: Optional array ref of instance IDs to limit it to,
#     every instance if undef.
#
# Returns a hash ref of "$instance_id|$kind/$name" to the image, such as
# redis:7, for the OSLVMs still present that have one.
#
# Example...
#   my $images = $self->_oslvm_images( [ 4, 7 ] );
#   # { '4|docker/cache' => 'redis:7' }
sub _oslvm_images {
	my ( $self, $instance_ids ) = @_;

	my %search = ( present => 1, image => { '!=' => undef } );
	$search{instance_id} = { -in => $instance_ids } if defined($instance_ids);
	my %images;
	my $rs
		= $self->{schema}->resultset('InvAreaOslvms')->search( \%search, { columns => [qw(instance_id kind name image)] } );
	while ( my $row = $rs->next ) {
		$images{ $row->instance_id . '|' . $row->kind . '/' . $row->name } = $row->image;
	}

	return \%images;
} ## end sub _oslvm_images

# _vuln_modules
#
# Finds which language module each package is, for matching
# vulnerability exceptions naming one, such as perl:JSON::XS.
#
# Args...
#   - active :: Array ref from Monitoring::Sneck::DangerNoodle::VulnExceptions->active.
#   - ids :: Optional array ref of instance IDs, all if not given.
#
# Returns a hash ref of instance_id|oslvm|package, oslvm empty for the
# host, to array refs from
# Monitoring::Sneck::DangerNoodle::VulnExceptions::module_names. Empty
# if no exception names a module, as nothing would use it.
#
# Example...
#   my $modules = $self->_vuln_modules( $active, [4] );
#   # { '4||libjson-xs-perl' => [ 'perl:json::xs' ] }
sub _vuln_modules {
	my ( $self, $active, $ids ) = @_;

	my %modules;
	return \%modules if !grep { %{ $_->{package_modules} // {} } } @{ $active // [] };
	my %where = ( present => 1, language => { '!=' => undef } );
	$where{instance_id} = { -in => $ids } if defined($ids);
	my $rs = $self->{schema}->resultset('InvAreaPackages')
		->search( \%where, { columns => [qw(instance_id oslvm name language language_version module)] } );
	while ( my $row = $rs->next ) {
		$modules{ join( '|', $row->instance_id, $row->oslvm // '', $row->name ) }
			= Monitoring::Sneck::DangerNoodle::VulnExceptions::module_names( $row->language, $row->language_version,
				$row->module );
	}

	return \%modules;
} ## end sub _vuln_modules

# _vuln_module_of
#
# Gives what _vuln_modules has for a finding.
#
# Args...
#   - modules :: The hash ref from _vuln_modules.
#   - finding :: A hash ref with instance_id, oslvm, and package.
#
# Returns the array ref of module names, or undef if its package is not
# a module.
#
# Example...
#   _vuln_module_of( $modules, { instance_id => 4, oslvm => undef, package => 'libjson-xs-perl' } );    # [ 'perl:json::xs' ]
sub _vuln_module_of {
	my ( $modules, $finding ) = @_;

	return undef if !%{$modules} || !defined( $finding->{package} );

	return $modules->{ join( '|', $finding->{instance_id} // '', $finding->{oslvm} // '', $finding->{package} ) };
}

# _vuln_exception_findings
#
# Works out which present vulnerability findings each active exception
# covers, the same way vuln.list does.
#
# Args...
#   - active :: Array ref from Monitoring::Sneck::DangerNoodle::VulnExceptions->active.
#
# Returns a hash ref of exception IDs to array refs of the findings they
# cover, each a hash ref of full_name, oslvm, image, vuln_id, package,
# version, and target, sorted by full name.
#
# Example...
#   my $findings = $self->_vuln_exception_findings( $self->{vuln_exceptions}->active );
#   # { 3 => [ { full_name => 'www:web:web-01', vuln_id => 'CVE-2024-6387', ... } ] }
sub _vuln_exception_findings {
	my ( $self, $active ) = @_;

	my %findings;
	return \%findings if !defined( $active->[0] );

	my $targets = $self->_instance_targets;
	my $images  = $self->_oslvm_images;
	my $modules = $self->_vuln_modules($active);
	my $rs      = $self->{schema}->resultset('InvAreaVulnerabilities')
		->search( { present => 1 }, { columns => [qw(instance_id vuln_id cves package version target oslvm)] } );
	while ( my $row = $rs->next ) {
		my $target = $targets->{ $row->instance_id };
		next if !defined($target);
		my %vuln = $row->get_columns;
		$vuln{image}  = $images->{ $row->instance_id . '|' . $row->oslvm } if defined( $row->oslvm );
		$vuln{module} = _vuln_module_of( $modules, \%vuln );
		my $exception = Monitoring::Sneck::DangerNoodle::VulnExceptions::match( $active, $target, \%vuln );
		next if !defined($exception);
		my %finding = ( full_name => $target->{full_name} );

		foreach my $column (qw(oslvm image vuln_id package version target)) {
			$finding{$column} = $vuln{$column};
		}
		push( @{ $findings{ $exception->{id} } }, \%finding );
	} ## end while ( my $row = $rs->next )
	foreach my $list ( values(%findings) ) {
		@{$list} = sort { _compare_by_keys( $a, $b, 'full_name', 'vuln_id' ) } @{$list};
	}

	return \%findings;
} ## end sub _vuln_exception_findings

# _vuln_exception_hash
#
# Builds the hash returned for a vulnerability exception.
#
# Args...
#   - row :: A VulnException row.
#   - findings :: Hash ref from _vuln_exception_findings.
#
# Returns a hash ref of the columns, with expired, 0 or 1, and covering,
# the number of findings it currently covers, added.
#
# Example...
#   $self->_vuln_exception_hash( $row, $findings );    # { id => 3, ..., expired => 0, covering => 4 }
sub _vuln_exception_hash {
	my ( $self, $row, $findings ) = @_;

	my $hash = _row_hash($row);
	$hash->{expired} = 0;
	if ( $self->{schema}->resultset('VulnException')
		->search( { id => $row->id, until => { '<=' => \'now()' } } )
		->count )
	{
		$hash->{expired} = 1;
	}
	$hash->{covering} = scalar( @{ $findings->{ $row->id } // [] } );

	return $hash;
} ## end sub _vuln_exception_hash

sub cmd_vuln_exception_list {
	my ( $self, $call ) = @_;

	my $acl = $call->{acl};
	_deny('vuln_exception.list') if !$acl->has_permission('vuln_exception.list');

	my %search;
	$search{until} = { '>' => \'now()' } if !$call->{args}{expired};

	my $findings = $self->_vuln_exception_findings( $self->{vuln_exceptions}->active );
	my @rows;
	foreach my $row ( $self->{schema}->resultset('VulnException')->search( \%search, { order_by => 'id' } )->all ) {
		my $matched = $self->{vuln_exceptions}->matched_instances($row);
		next if !$self->_cron_allowed( $acl, 'vuln_exception.list', $matched );
		push( @rows, $self->_vuln_exception_hash( $row, $findings ) );
	}

	return { rows => \@rows };
} ## end sub cmd_vuln_exception_list

sub cmd_vuln_exception_show {
	my ( $self, $call ) = @_;

	my $row      = $self->_find_vuln_exception( $call, 'vuln_exception.list' );
	my $findings = $self->_vuln_exception_findings( $self->{vuln_exceptions}->active );

	my $covering = $findings->{ $row->id } // [];

	return {
		row      => $self->_vuln_exception_hash( $row, $findings ),
		covering => $covering,
	};
} ## end sub cmd_vuln_exception_show

# _vuln_exception_check_save
#
# Checks the permission needed to save a vulnerability exception covers
# every instance it would apply to.
#
# Args...
#   - acl :: The ACL object.
#   - permission :: 'vuln_exception.create' or 'vuln_exception.edit'.
#   - values :: Hash ref from Monitoring::Sneck::DangerNoodle::VulnExceptions->clean_values.
#
# Returns nothing. Dies if refused.
#
# Example...
#   $self->_vuln_exception_check_save( $acl, 'vuln_exception.create', $values );
sub _vuln_exception_check_save {
	my ( $self, $acl, $permission, $values ) = @_;

	if ( !$self->_cron_allowed( $acl, $permission, $self->{vuln_exceptions}->matched_instances($values) ) ) {
		_deny($permission);
	}

	return;
}

sub cmd_vuln_exception_create {
	my ( $self, $call ) = @_;

	_deny('vuln_exception.create') if !$call->{acl}->has_permission('vuln_exception.create');

	my $values = $self->{vuln_exceptions}->clean_values( _vuln_exception_args( $call->{args} ) );
	$self->_vuln_exception_check_save( $call->{acl}, 'vuln_exception.create', $values );
	my $row = $self->{vuln_exceptions}->save( $values, undef, $call->{who} );

	my $findings = $self->_vuln_exception_findings( $self->{vuln_exceptions}->active );
	return { row => $self->_vuln_exception_hash( $row, $findings ) };
} ## end sub cmd_vuln_exception_create

sub cmd_vuln_exception_edit {
	my ( $self, $call ) = @_;

	my $row  = $self->_find_vuln_exception( $call, 'vuln_exception.edit' );
	my $args = _vuln_exception_args( $call->{args} );
	if ( !%{$args} ) {
		die( 'nothing to change' . "\n" );
	}
	my $values = $self->{vuln_exceptions}->clean_values( $args, $row );
	$self->_vuln_exception_check_save( $call->{acl}, 'vuln_exception.edit', $values );
	$row = $self->{vuln_exceptions}->save( $values, $row, $call->{who} );

	my $findings = $self->_vuln_exception_findings( $self->{vuln_exceptions}->active );
	return { row => $self->_vuln_exception_hash( $row, $findings ) };
} ## end sub cmd_vuln_exception_edit

sub cmd_vuln_exception_delete {
	my ( $self, $call ) = @_;

	my $row = $self->_find_vuln_exception( $call, 'vuln_exception.delete' );
	my $id  = $row->id;
	$self->{vuln_exceptions}->remove( $row, $call->{who} );

	return { deleted => $id };
}

sub cmd_vuln_exception_history {
	my ( $self, $call ) = @_;

	my $id = $call->{args}{id} // '';
	if ( $id !~ /\A[0-9]+\z/ ) {
		die( '"id" must be a vulnerability exception ID' . "\n" );
	}
	my $row     = $self->{schema}->resultset('VulnException')->find($id);
	my $matched = [];
	if ( defined($row) ) {
		$matched = $self->{vuln_exceptions}->matched_instances($row);
	}
	if ( !$self->_cron_allowed( $call->{acl}, 'vuln_exception.list', $matched ) ) {
		_deny( 'vuln_exception.list', 'vulnerability exception ' . $id );
	}

	return $self->_history( 'VulnExceptionHistory', 'vuln_exception_id', $id );
} ## end sub cmd_vuln_exception_history

# _secret_hash
#
# Builds the hash returned for a secret. The value never is.
#
# Args...
#   - row :: A Secret row.
#
# Returns a hash ref of the columns plus has_value, 0 or 1.
#
# Example...
#   $self->_secret_hash($row);
#   # { id => 2, name => 'db_password', ..., has_value => 1 }
sub _secret_hash {
	my ( $self, $row ) = @_;

	my $hash = _row_hash($row);
	$hash->{has_value} = defined( $row->secret_value ) ? 1 : 0;

	return $hash;
} ## end sub _secret_hash

# _secret_value
#
# Gets the value for secret.create or secret.edit, which must be sent
# base64 encoded so any bytes can be.
#
# Args...
#   - args :: The command args hash ref, with value_base64 if given.
#
# Returns the value as bytes, or undef if not given. Dies if it is not
# base64.
#
# Example...
#   my $value = _secret_value( { value_base64 => 'aHVudGVyMg==' } );    # hunter2
sub _secret_value {
	my ($args) = @_;

	return undef if !defined( $args->{value_base64} );
	if ( ref( $args->{value_base64} ) || $args->{value_base64} !~ /\A[A-Za-z0-9+\/=\s]*\z/ ) {
		die( '"value_base64" must be base64' . "\n" );
	}

	return MIME::Base64::decode_base64( $args->{value_base64} );
} ## end sub _secret_value

# _secret_args
#
# Picks the args that map to secret columns.
#
# Args...
#   - args :: The command args hash ref.
#   - edit :: If true, new_name is used for the name.
#
# Returns a hash ref for Monitoring::Sneck::DangerNoodle::Secrets->clean_values.
#
# Example...
#   _secret_args( { name => 'db_password', groups => ['db'] }, 0 );
sub _secret_args {
	my ( $args, $edit ) = @_;

	my %picked;
	foreach my $key (qw(description slugs groups instances)) {
		$picked{$key} = $args->{$key} if exists( $args->{$key} );
	}
	if ($edit) {
		$picked{name} = $args->{new_name} if exists( $args->{new_name} );
	} else {
		$picked{name} = $args->{name};
	}

	return \%picked;
} ## end sub _secret_args

# _find_secret
#
# Finds the secret named in the args and checks a permission. Secret
# permissions have no scope, so only a entry with none grants them.
#
# Args...
#   - call :: The call hash ref. The name is in args.name.
#   - permission :: The permission, such as 'secret.edit'.
#
# Returns the Secret row. Dies if refused or it does not exist.
#
# Example...
#   my $row = $self->_find_secret( $call, 'secret.list' );
sub _find_secret {
	my ( $self, $call, $permission ) = @_;

	_deny($permission) if !$call->{acl}->allowed($permission);
	my $row = eval { $self->{secrets}->find( $call->{args}{name} ) };
	if ($EVAL_ERROR) {
		my $error = strip_error($EVAL_ERROR);
		die( $error . "\n" );
	}

	return $row;
} ## end sub _find_secret

sub cmd_secret_list {
	my ( $self, $call ) = @_;

	_deny('secret.list') if !$call->{acl}->allowed('secret.list');

	return {
		rows => [
			map { $self->_secret_hash($_) }
				$self->{schema}->resultset('Secret')
				->search( {}, { order_by => 'name', prefetch => 'secret_value' } )
				->all
		]
	};
} ## end sub cmd_secret_list

sub cmd_secret_show {
	my ( $self, $call ) = @_;

	return { row => $self->_secret_hash( $self->_find_secret( $call, 'secret.list' ) ) };
}

# The job types that put a CMDB secret on a host, by the var naming it.
my %SECRET_APPLIERS = ( users => [ 'user_config', 'ensure' ], bmc => [ 'bmc_config', 'ensure' ] );

sub cmd_secret_where {
	my ( $self, $call ) = @_;

	my $acl    = $call->{acl};
	my $row    = $self->_find_secret( $call, 'secret.list' );
	my $name   = $row->name;
	my $schema = $self->{schema};
	my %result = ( row => $self->_secret_hash($row), systems => [], crons => [], templates => [], jobs => [] );

	# CMDB systems naming it, and whether their host has had it put on since
	# its value last changed.
	my $targets = $self->_instance_targets;
	my $hidden  = 0;
	foreach my $system ( $schema->resultset('CmdbSystem')->search( {}, { order_by => 'full_name' } )->all ) {
		my $vars = $system->vars // {};
		my @via;
		push( @via, 'users' )
			if grep { $_ eq $name } Monitoring::Sneck::DangerNoodle::CMDB::user_secret_names( $vars->{users} );
		push( @via, 'bmc' )
			if grep { $_ eq $name } Monitoring::Sneck::DangerNoodle::CMDB::bmc_secret_names( $vars->{bmc} );
		next if !@via;
		my $target = defined( $system->instance_id ) ? $targets->{ $system->instance_id } : undef;
		if ( !$acl->allowed( 'cmdb.list', $target // {} ) ) {
			$hidden++;
			next;
		}
		my %found = ( system => $system->full_name, full_name => $target ? $target->{full_name} : undef, via => \@via );
		if ( defined( $system->instance_id ) ) {
			my @types   = uniq( map { @{ $SECRET_APPLIERS{$_} } } @via );
			my $applied = $schema->storage->dbh_do(
				sub {
					my ( $storage, $dbh ) = @_;
					return $dbh->selectrow_hashref(
						q{SELECT max( t.notify_time ) AS applied,
							coalesce( max( t.notify_time ) >= ( SELECT value_mtime FROM secrets WHERE id = ? ), false ) AS current
						FROM tasks t JOIN jobs j ON j.id = t.job_id
						WHERE t.instance_id = ? AND t.state = 'ok' AND j.job_type = ANY( ? )
							AND NOT coalesce( ( j.job_details->>'dry_run' )::boolean, false )},
						undef, $row->id, $system->instance_id, \@types
					);
				}
			);
			$found{applied} = $applied->{applied};
			$found{stale}   = $applied->{current} ? 0 : 1;
		} ## end if ( defined( $system->instance_id ) )
		push( @{ $result{systems} }, \%found );
	} ## end foreach my $system ( $schema->resultset('CmdbSystem'...))
	$result{hidden_systems} = $hidden;
	$result{hosts}          = scalar( grep { defined( $_->{full_name} ) } @{ $result{systems} } );
	$result{stale}          = scalar( grep { $_->{stale} } @{ $result{systems} } );

	my $names_it = sub {
		my ($details) = @_;
		return grep { $_ eq $name } Monitoring::Sneck::DangerNoodle::Secrets::secret_names( $details // {} );
	};
	# Crons only those cron.list covers every target of, as for cron list.
	if ( $acl->has_permission('cron.list') ) {
		my $instances = $self->{jobs}->instances;
		foreach my $cron ( $schema->resultset('Cron')->search( {}, { order_by => 'name' } )->all ) {
			my $effective = eval { $self->{cron}->effective($cron) } // {};
			next if !$names_it->( $effective->{job_details} );
			next if !$self->_cron_allowed( $acl, 'cron.list', $self->{cron}->matched_instances( $cron, $instances ) );
			push( @{ $result{crons} }, $cron->name );
		}
	}
	if ( $acl->allowed('template.list') ) {
		foreach my $template ( $schema->resultset('Template')->search( {}, { order_by => 'name' } )->all ) {
			push( @{ $result{templates} }, $template->name ) if $names_it->( $template->job_details );
		}
	}
	my $jobs = $schema->resultset('Job')
		->search( { state => { -in => [ 'pending', 'in_progress' ] } }, { order_by => 'id' } );
	while ( my $job = $jobs->next ) {
		next if !$names_it->( $job->job_details );
		next if !$self->_job_allowed( $acl, 'job.list', $job->id, $targets );
		push( @{ $result{jobs} }, { id => $job->id, name => $job->name, state => $job->state } );
	}

	return \%result;
} ## end sub cmd_secret_where

sub cmd_secret_create {
	my ( $self, $call ) = @_;

	_deny('secret.create') if !$call->{acl}->allowed('secret.create');
	my $value = _secret_value( $call->{args} );
	if ( !defined($value) ) {
		die( 'a new secret needs "value_base64"' . "\n" );
	}
	my $values = $self->{secrets}->clean_values( _secret_args( $call->{args}, 0 ) );
	my $row    = $self->{secrets}->save( $values, undef, $call->{who}, $value );

	return { row => $self->_secret_hash($row) };
} ## end sub cmd_secret_create

sub cmd_secret_edit {
	my ( $self, $call ) = @_;

	my $row      = $self->_find_secret( $call, 'secret.edit' );
	my $value    = _secret_value( $call->{args} );
	my $values   = $self->{secrets}->clean_values( _secret_args( $call->{args}, 1 ), $row );
	my $old_name = $row->name;
	$row = $self->{secrets}->save( $values, $row, $call->{who}, $value );
	# Crons naming the secret, by either name, may have had their signature
	# changed by it.
	my @using;
	foreach my $cron ( $self->{schema}->resultset('Cron')->all ) {
		my $effective = eval { $self->{cron}->effective($cron) };
		my $details;
		if ( defined($effective) ) {
			$details = $effective->{job_details};
		}
		if ( !defined($details) ) {
			$details = {};
		}
		my @secret_names = Monitoring::Sneck::DangerNoodle::Secrets::secret_names($details);
		my $names_it     = first { $_ eq $old_name || $_ eq $row->name } @secret_names;
		if ( defined($names_it) ) {
			push( @using, $cron );
		}
	} ## end foreach my $cron ( $self->{schema}->resultset('Cron'...))

	return { row => $self->_secret_hash($row), signed_crons => $self->_signed_crons_changed( \@using ) };
} ## end sub cmd_secret_edit

sub cmd_secret_delete {
	my ( $self, $call ) = @_;

	my $row  = $self->_find_secret( $call, 'secret.delete' );
	my $name = $row->name;
	$self->{secrets}->remove( $row, $call->{who} );

	return { deleted => $name };
}

sub cmd_secret_history {
	my ( $self, $call ) = @_;

	my $id = $call->{args}{id};
	if ( !defined($id) ) {
		$id = $self->_find_secret( $call, 'secret.list' )->id;
	} else {
		if ( $id !~ /\A[0-9]+\z/ ) {
			die( '"id" must be a secret ID' . "\n" );
		}
		_deny('secret.list') if !$call->{acl}->allowed('secret.list');
	}

	return $self->_history( 'SecretHistory', 'secret_id', $id );
} ## end sub cmd_secret_history

# Task states counted by extend when they changed within the time window.
my @EXTEND_DONE_STATES = qw(ok failed errored pickup_timed_out run_timed_out lost canceled no_reboot);

sub cmd_extend {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};
	_deny('extend') if !$acl->has_permission('extend');

	my $hours    = $args->{hours}    // 24;
	my $expiring = $args->{expiring} // 7;
	foreach my $pair ( [ hours => $hours ], [ expiring => $expiring ] ) {
		my ( $arg_name, $arg_value ) = @{$pair};
		if ( ref($arg_value) || $arg_value !~ /\A[1-9][0-9]*\z/ ) {
			die( '"' . $arg_name . '" must be a positive integer' . "\n" );
		}
	}

	my $allowed = $self->_allowed_instances( $acl, 'extend', {} );
	my @ids     = keys( %{$allowed} );

	my %instances = (
		total           => scalar(@ids),
		online          => 0,
		offline         => 0,
		never           => 0,
		paused          => 0,
		needs_reboot    => 0,
		reboot_unknown  => 0,
		guests          => 0,
		hosts           => 0,
		host_ambiguous  => 0,
		no_cmdb         => 0,
		clones          => 0,
		stale_services  => 0,
		stale_processes => 0,
	);
	my %agent_versions;
	foreach my $instance ( values( %{$allowed} ) ) {
		$instances{ $instance->{status} }++;
		$instances{paused}++         if $instance->{paused};
		$instances{needs_reboot}++   if $instance->{reboot_required};
		$instances{reboot_unknown}++ if !defined( $instance->{reboot_required} );
		$instances{guests}++         if defined( $instance->{runs_on} );
		$instances{hosts}++          if defined( $instance->{guests}[0] );
		$instances{host_ambiguous}++ if ( $instance->{host_kind} // '' ) eq 'ambiguous';
		$instances{no_cmdb}++        if !defined( $instance->{cmdb_vars} );
		$agent_versions{ $instance->{agent_version} // 'unknown' }++;
	} ## end foreach my $instance ( values( %{$allowed} ) )

	# Instances sharing an identifier with one they are not related to.
	my %cloned;
	my $clones = Monitoring::Sneck::DangerNoodle::Inventory::clones(
		$self->{schema},
		instance_ids => \@ids,
		ignore       => $self->{dn}->config->{clone_ignore},
	);
	foreach my $clone ( @{$clones} ) {
		$cloned{$_} = 1 foreach ( @{ $clone->{instance_ids} } );
	}
	$instances{clones} = scalar( keys(%cloned) );

	# Instances running binaries or libraries an upgrade replaced.
	if ( defined( $ids[0] ) ) {
		my $where = { instance_id => { -in => \@ids }, present => 1 };
		$instances{stale_services}
			= $self->{schema}->resultset('InvAreaServices')
			->search( { %{$where}, stale => 1 }, { columns => ['instance_id'], distinct => 1 } )
			->count;
		$instances{stale_processes}
			= $self->{schema}->resultset('InvAreaStaleProcesses')
			->search( $where, { columns => ['instance_id'], distinct => 1 } )
			->count;
	} ## end if ( defined( $ids[0] ) )

	my $sneck_rows = $self->_sneck_rows($allowed);
	my $reporting  = scalar( keys( %{$sneck_rows} ) );
	my %sneck      = (
		reporting        => $reporting,
		no_results       => scalar(@ids) - $reporting,
		stale            => 0,
		alert            => 0,
		compliance_alert => 0,
	);
	foreach my $sneck_row ( values( %{$sneck_rows} ) ) {
		foreach my $flag (qw(stale alert compliance_alert)) {
			if ( $sneck_row->{$flag} ) {
				$sneck{$flag}++;
			}
		}
	}

	my %tasks;
	foreach my $state ( 'pending', 'picked_up', @EXTEND_DONE_STATES ) {
		$tasks{$state} = 0;
	}
	if ( defined( $ids[0] ) ) {
		my $rs = $self->{schema}->resultset('Task')->search(
			{
				instance_id => { -in => \@ids },
				-or         => [
					{ state => { -in => [ 'pending', 'picked_up' ] } },
					{
						state => { -in => \@EXTEND_DONE_STATES },
						mtime => { '>' => \[ 'now() - make_interval( hours => ? )', $hours ] }
					},
				],
			},
			{
				select   => [ 'state', { count => 'id' } ],
				as       => [ 'state', 'count' ],
				group_by => ['state'],
			}
		);
		foreach my $row ( $rs->all ) {
			$tasks{ $row->get_column('state') } = $row->get_column('count') + 0;
		}
	} ## end if ( defined( $ids[0] ) )

	my %jobs      = ( halted => 0, staged => 0 );
	my $staged_rs = $self->{schema}->resultset('Job')->search(
		{
			-or => [
				{ halted => 1, mtime => { '>' => \[ 'now() - make_interval( hours => ? )', $hours ] } },
				{
					halted => 0,
					cancel => 0,
					state  => { -in => [ 'pending', 'in_progress' ] },
					stage  => { '<' => \'stages - 1' }
				},
			],
		}
	);
	foreach my $row ( $staged_rs->all ) {
		next if !$self->_job_allowed( $acl, 'extend', $row->id );
		if ( $row->halted ) {
			$jobs{halted}++;
		} else {
			$jobs{staged}++;
		}
	}

	# Staged jobs held by canaries still soaking.
	$jobs{soaking} = 0;
	my @soaking = $self->{schema}->resultset('Task')
		->search( { soak => 'soaking' }, { columns => ['job_id'], distinct => 1 } )
		->get_column('job_id')->all;
	foreach my $job_id (@soaking) {
		$jobs{soaking}++ if $self->_job_allowed( $acl, 'extend', $job_id );
	}

	# Chains still going, by their first job, and those going longer than
	# chain_max_age.
	$jobs{chains}       = 0;
	$jobs{stale_chains} = 0;
	my $chain_max_age = $self->{dn}->config->{chain_max_age} // 0;
	my $going
		= $self->{schema}->resultset('Job')
		->search( { cancel => 0, state => { -in => [ 'pending', 'in_progress' ] }, chain_head_id => { '!=' => undef } },
			{ columns => ['chain_head_id'] } );
	my $heads = $self->{schema}->resultset('Job')->search(
		{ chain_position => 0, id => { -in => $going->as_query } },
		{
			'+select' => [ \[ 'me.ctime < now() - make_interval( secs => ? )', $chain_max_age ] ],
			'+as'     => ['stale'],
		}
	);
	foreach my $head ( $heads->all ) {
		next if !$self->_job_allowed( $acl, 'extend', $head->id );
		$jobs{chains}++;
		$jobs{stale_chains}++ if $chain_max_age && $head->get_column('stale');
	}

	my %packages = (
		vulnerable            => 0,
		fixable               => 0,
		trivy_db_oldest       => undef,
		vulnerabilities       => 0,
		unchecked             => 0,
		pending_updates       => 0,
		with_updates          => 0,
		vuln_db_oldest        => undef,
		overdue               => 0,
		accepted              => 0,
		not_affected          => 0,
		oslvm_vulnerabilities => 0,
		oslvms_vulnerable     => 0,
	);
	foreach my $severity (@SEVERITIES) {
		$packages{$severity}                = 0;
		$packages{ 'overdue_' . $severity } = 0;
		$packages{ 'mttr_' . $severity }    = undef;
	}
	if ( defined( $ids[0] ) ) {
		my ( %vulnerable, %oslvms_vulnerable );
		my $exceptions = $self->{vuln_exceptions}->active;
		my $images     = {};
		my $modules    = {};
		if ( defined( $exceptions->[0] ) ) {
			$images  = $self->_oslvm_images( \@ids );
			$modules = $self->_vuln_modules( $exceptions, \@ids );
		}
		my $vuln_rs = $self->{schema}->resultset('InvAreaVulnerabilities')->search(
			{ instance_id => { -in => \@ids }, present => 1 },
			{
				columns   => [qw(instance_id severity fixed_version vuln_id cves package target oslvm)],
				'+select' => [ \'floor( extract( epoch FROM now() - me.first_seen ) )::bigint' ],
				'+as'     => ['age'],
			}
		);
		while ( my $row = $vuln_rs->next ) {
			# Findings a exception covers are only counted as that.
			if ( defined( $exceptions->[0] ) ) {
				my %match_values = ( $row->get_columns, image => undef );
				if ( defined( $row->oslvm ) ) {
					$match_values{image} = $images->{ $row->instance_id . '|' . $row->oslvm };
				}
				$match_values{module} = _vuln_module_of( $modules, \%match_values );
				my $target = $allowed->{ $row->instance_id };
				my $exception
					= Monitoring::Sneck::DangerNoodle::VulnExceptions::match( $exceptions, $target, \%match_values );
				if ( defined($exception) ) {
					$packages{ $exception->{state} }++ if !defined( $row->oslvm );
					next;
				}
			} ## end if ( defined( $exceptions->[0] ) )
			# The rest are the host's own, so existing graphs do not jump.
			if ( defined( $row->oslvm ) ) {
				$packages{oslvm_vulnerabilities}++;
				$oslvms_vulnerable{ $row->instance_id . '|' . $row->oslvm } = 1;
				next;
			}
			$packages{vulnerabilities}++;
			my $severity = $row->severity // 'unknown';
			if ( !exists( $SEVERITY_RANK{$severity} ) ) {
				$severity = 'unknown';
			}
			$packages{$severity}++;
			$packages{fixable}++ if defined( $row->fixed_version );
			$vulnerable{ $row->instance_id } = 1;
			my %finding = ( $row->get_columns, present => 1 );
			$self->_mark_overdue( \%finding );

			if ( $finding{overdue} ) {
				$packages{overdue}++;
				$packages{ 'overdue_' . $severity }++;
			}
		} ## end while ( my $row = $vuln_rs->next )
		$packages{vulnerable}        = scalar( keys(%vulnerable) );
		$packages{oslvms_vulnerable} = scalar( keys(%oslvms_vulnerable) );

		# Mean time to remediate over the last 90 days, minus what a exception
		# covers, which was not fixed.
		my %fix_times;
		my $fixed_rs = $self->{schema}->resultset('InvAreaVulnerabilities')->search(
			{
				instance_id => { -in => \@ids },
				present     => 0,
				oslvm       => undef,
				removed_at  => { '>' => \q{now() - interval '90 days'} }
			},
			{
				columns   => [qw(instance_id severity vuln_id cves package target)],
				'+select' => [ \'floor( extract( epoch FROM me.removed_at - me.first_seen ) )::bigint' ],
				'+as'     => ['age'],
			}
		);
		while ( my $row = $fixed_rs->next ) {
			my %finding = $row->get_columns;
			if ( defined( $exceptions->[0] ) ) {
				$finding{module} = _vuln_module_of( $modules, \%finding );
				my $target = $allowed->{ $row->instance_id };
				my $exception
					= Monitoring::Sneck::DangerNoodle::VulnExceptions::match( $exceptions, $target, \%finding );
				next if defined($exception);
			}
			my $severity = lc( $finding{severity} // 'unknown' );
			if ( !exists( $SEVERITY_RANK{$severity} ) ) {
				$severity = 'unknown';
			}
			push( @{ $fix_times{$severity} }, $finding{age} );
		} ## end while ( my $row = $fixed_rs->next )
		foreach my $severity ( keys(%fix_times) ) {
			my $stats = _time_stats( $fix_times{$severity} );
			$packages{ 'mttr_' . $severity } = $stats->{mean};
		}
		my %systems;
		my $systems_rs = $self->{schema}->resultset('InvAreaSystem')->search( { instance_id => { -in => \@ids } } );
		foreach my $system ( $systems_rs->all ) {
			$systems{ $system->instance_id } = $system;
		}
		foreach my $id (@ids) {
			my $system = $systems{$id};
			if ( !defined($system) || !defined( $system->vuln_source ) ) {
				$packages{unchecked}++;
			}
			next if !defined($system);
			if ( $system->pending_updates ) {
				$packages{pending_updates} += $system->pending_updates;
				$packages{with_updates}++;
			}
			if ( defined( $system->trivy_db_time ) ) {
				my $age = time - $system->trivy_db_time;
				if ( !defined( $packages{trivy_db_oldest} ) || $age > $packages{trivy_db_oldest} ) {
					$packages{trivy_db_oldest} = $age;
				}
			}
			if ( defined( $system->vuln_db_time ) ) {
				my $age = time - $system->vuln_db_time;
				if ( !defined( $packages{vuln_db_oldest} ) || $age > $packages{vuln_db_oldest} ) {
					$packages{vuln_db_oldest} = $age;
				}
			}
		} ## end foreach my $id (@ids)
	} ## end if ( defined( $ids[0] ) )

	my $all_instances = $self->{jobs}->instances;
	my %crons         = ( enabled => 0, disabled => 0, failing => 0 );
	foreach my $row ( $self->{schema}->resultset('Cron')->all ) {
		my $matched = $self->{cron}->matched_instances( $row, $all_instances );
		next if !$self->_cron_allowed( $acl, 'extend', $matched );
		if ( $row->enabled ) {
			$crons{enabled}++;
		} else {
			$crons{disabled}++;
		}
		my $last_status = $row->last_status // '';
		if ( $row->enabled && $last_status =~ /failed|not signed/ ) {
			$crons{failing}++;
		}
	} ## end foreach my $row ( $self->{schema}->resultset('Cron'...))

	# Bound systems count with their instance, unbound ones only for those
	# whose extend is not limited to some instances.
	my %cmdb    = ( systems => 0, unmatched => 0 );
	my $cmdb_rs = $self->{schema}->resultset('CmdbSystem')->search( {}, { columns => ['instance_id'] } );
	while ( my $system = $cmdb_rs->next ) {
		if ( defined( $system->instance_id ) ) {
			$cmdb{systems}++ if defined( $allowed->{ $system->instance_id } );
		} elsif ( $acl->allowed( 'extend', {} ) ) {
			$cmdb{systems}++;
			$cmdb{unmatched}++;
		}
	}

	my %waivers   = ( active => 0, expiring => 0 );
	my $waiver_rs = $self->{schema}->resultset('ComplianceWaiver')->search(
		{ until => { '>' => \'now()' } },
		{
			'+select' => [ \[ 'until < now() + make_interval( days => ? )', $expiring ] ],
			'+as'     => ['expiring'],
		}
	);
	foreach my $row ( $waiver_rs->all ) {
		my $matched = $self->{waivers}->matched_instances($row);
		next if !$self->_cron_allowed( $acl, 'extend', $matched );
		$waivers{active}++;
		$waivers{expiring}++ if $row->get_column('expiring');
	}

	return {
		hours          => $hours + 0,
		expiring_days  => $expiring + 0,
		instances      => \%instances,
		agent_versions => \%agent_versions,
		keyring        => $self->_keyring_counts($allowed),
		sneck          => \%sneck,
		tasks          => \%tasks,
		packages       => \%packages,
		jobs           => \%jobs,
		cmdb           => \%cmdb,
		crons          => \%crons,
		waivers        => \%waivers,
		health         => $self->_health,
	};
} ## end sub cmd_extend

# _newest_keyring
#
# Finds the newest keyring_update job some agent installed, going by it
# having a task that finished ok.
#
# Args...
#   - before :: Optional job ID it must be older than.
#
# Returns the Job row, or undef if there is none.
#
# Example...
#   my $newest = $self->_newest_keyring;
#   my $last   = $self->_newest_keyring( $job->id );
sub _newest_keyring {
	my ( $self, $before ) = @_;

	my %search = ( job_type => 'keyring_update', ok_tasks => { '>' => 0 } );
	$search{id} = { '<' => $before } if defined($before);

	return $self->{schema}->resultset('Job')->search( \%search, { order_by => { -desc => 'id' }, rows => 1 } )->single;
}

# _keyring_counts
#
# Counts how up to date the keyrings of instances are, for extend.
#
# Args...
#   - instances :: Hash ref of instance IDs to hash refs, as from
#     _allowed_instances.
#
# Returns a hash ref of newest, the ID of the newest keyring_update job
# installed anywhere or undef, current, instances with it, behind, those
# with a older one or none while there is one, and expired, those whose
# keyring has run out.
#
# Example...
#   $self->_keyring_counts($allowed);
#   # { newest => 812, current => 40, behind => 2, expired => 0 }
sub _keyring_counts {
	my ( $self, $instances ) = @_;

	my $newest = $self->_newest_keyring;
	my $id;
	if ( defined($newest) ) {
		$id = $newest->id;
	}
	my %counts = ( newest => undef, current => 0, behind => 0, expired => 0 );
	if ( defined($id) ) {
		$counts{newest} = $id + 0;
	}
	foreach my $instance ( values( %{$instances} ) ) {
		$counts{expired}++ if $instance->{keyring_expired};

		next if !defined($id);
		if ( defined( $instance->{keyring_job_id} ) && $instance->{keyring_job_id} >= $id ) {
			$counts{current}++;
		} else {
			$counts{behind}++;
		}
	} ## end foreach my $instance ( values( %{$instances} ) )

	return \%counts;
} ## end sub _keyring_counts

sub cmd_job_keyring_diff {
	my ( $self, $call ) = @_;

	my $id  = $call->{args}{id} // '';
	my $job = $self->_find_by_id( 'Job', $id, 'job' );
	if ( $job->job_type ne 'keyring_update' ) {
		die( 'job ' . $id . ' is not a keyring_update job' . "\n" );
	}
	_deny( 'job.sign', 'job ' . $id ) if !$self->_job_allowed( $call->{acl}, 'job.sign', $id );

	my $previous = $self->_newest_keyring( $job->id );
	my $key_id   = sub {
		my ($key) = @_;
		return $key->{user} . ' ' . $key->{public_key};
	};
	my @old_keys;
	if ( defined($previous) && defined( $previous->job_details->{keys} ) ) {
		@old_keys = @{ $previous->job_details->{keys} };
	}
	my @new_keys;
	if ( defined( $job->job_details->{keys} ) ) {
		@new_keys = @{ $job->job_details->{keys} };
	}
	my %old;
	foreach my $key (@old_keys) {
		$old{ $key_id->($key) } = $key;
	}
	my %new;
	foreach my $key (@new_keys) {
		$new{ $key_id->($key) } = $key;
	}

	my %diff = ( previous => undef, added => [], removed => [], changed => [] );
	if ( defined($previous) ) {
		$diff{previous} = $previous->id + 0;
	}
	foreach my $key ( sort( keys(%new) ) ) {
		if ( !exists( $old{$key} ) ) {
			push( @{ $diff{added} }, $new{$key} );
		} elsif ( ( $old{$key}{valid_before} // '' ) ne ( $new{$key}{valid_before} // '' ) ) {
			push( @{ $diff{changed} }, $new{$key} );
		}
	}
	foreach my $key ( sort( keys(%old) ) ) {
		next if exists( $new{$key} );
		push( @{ $diff{removed} }, $old{$key} );
	}

	return \%diff;
} ## end sub cmd_job_keyring_diff

# _ran
#
# Notes that one of the daemon's loops ran, for the extend's health.
#
# Args...
#   - loop :: 'sweep', 'cron', or 'prune'.
#   - ok :: True if it ran without errors.
#
# Returns nothing.
#
# Example...
#   $self->_ran( 'sweep', 1 );
sub _ran {
	my ( $self, $loop, $ok ) = @_;

	my %ran = ( time => time, ok => 0 );
	if ($ok) {
		$ran{ok} = 1;
	}
	$self->{health}{$loop} = \%ran;

	return;
} ## end sub _ran

# _health
#
# Gathers how the management side itself is doing, for the extend. Not
# limited by the ACL, as it says nothing about any instance.
#
# Returns a hash ref with the keys below. Times are seconds ago, undef if
# it has not happened yet.
#   - uptime :: Seconds since the daemon started.
#   - sweep_ago, cron_ago, prune_ago :: Since each loop last ran.
#   - cmdb_ago, cmdb_ok :: The same for CMDB syncs by the daemon.
#   - sweep_ok, cron_ok, prune_ok :: 1 if it last ran without errors.
#   - crons_overdue :: Enabled crons more than two minutes past due.
#   - cron_lag :: Seconds the most overdue of those is past due.
#   - last_poll_ago :: Since any agent last polled, showing the endpoint
#     is up and reaching the database.
#   - db_bytes :: Size of the database.
#   - results_bytes, results_tasks :: Size of the saved task output and
#     how many tasks it is for, worked out at most every 5 minutes.
#
# Example...
#   my $health = $self->_health;
#   # { uptime => 3600, sweep_ago => 12, sweep_ok => 1, ... }
sub _health {
	my ($self) = @_;

	my $now    = time;
	my %health = ( uptime => undef );
	if ( defined( $self->{health}{started} ) ) {
		$health{uptime} = $now - $self->{health}{started};
	}
	foreach my $loop (qw(sweep cron prune cmdb)) {
		my $ran = $self->{health}{$loop};
		$health{ $loop . '_ago' } = undef;
		$health{ $loop . '_ok' }  = undef;
		if ( defined($ran) ) {
			$health{ $loop . '_ago' } = $now - $ran->{time};
			$health{ $loop . '_ok' }  = $ran->{ok};
		}
	}

	my $db_health = $self->{schema}->storage->dbh_do(
		sub {
			my ( $storage, $dbh ) = @_;
			my @cron_row = $dbh->selectrow_array(
				q{SELECT count(*), floor( extract( epoch FROM now() - min(next_run) ) )::bigint FROM crons
				WHERE enabled AND next_run < now() - interval '2 minutes'}
			);
			my @poll_row
				= $dbh->selectrow_array(
					q{SELECT floor( extract( epoch FROM now() - max(lastseen) ) )::bigint FROM instances});
			my @size_row = $dbh->selectrow_array(q{SELECT pg_database_size( current_database() )});
			return {
				overdue   => $cron_row[0],
				lag       => $cron_row[1],
				last_poll => $poll_row[0],
				db_bytes  => $size_row[0],
			};
		}
	);
	$health{crons_overdue} = $db_health->{overdue} + 0;
	$health{cron_lag}      = 0;
	$health{last_poll_ago} = undef;
	if ( defined( $db_health->{lag} ) ) {
		$health{cron_lag} = $db_health->{lag} + 0;
	}
	if ( defined( $db_health->{last_poll} ) ) {
		$health{last_poll_ago} = $db_health->{last_poll} + 0;
	}
	$health{db_bytes} = $db_health->{db_bytes} + 0;

	if ( !defined( $self->{health}{results} ) || $now - $self->{health}{results}{time} >= 300 ) {
		my $bytes = 0;
		my $tasks = 0;
		my $dir   = File::Spec->catdir( $self->{dn}->config->{base_dir}, 'results' );
		if ( opendir( my $results, $dir ) ) {
			foreach my $task_dir ( grep { !/\A\./ } readdir($results) ) {
				my $path = File::Spec->catdir( $dir, $task_dir );
				next if !-d $path;
				$tasks++;
				if ( opendir( my $files, $path ) ) {
					foreach my $file_name ( readdir($files) ) {
						next if $file_name eq '.' || $file_name eq '..';
						my $file_size = -s File::Spec->catfile( $path, $file_name );
						if ( defined($file_size) ) {
							$bytes += $file_size;
						}
					}
					closedir($files);
				} ## end if ( opendir( my $files, $path ) )
			} ## end foreach my $task_dir ( grep { !/\A\./ } readdir...)
			closedir($results);
		} ## end if ( opendir( my $results, $dir ) )
		$self->{health}{results} = { time => $now, bytes => $bytes, tasks => $tasks };
	} ## end if ( !defined( $self->{health}{results} ) ...)
	$health{results_bytes} = $self->{health}{results}{bytes};
	$health{results_tasks} = $self->{health}{results}{tasks};

	return \%health;
} ## end sub _health

sub cmd_config_export {
	my ( $self, $call ) = @_;

	_deny('config.export') if !$call->{acl}->is_admin;

	return $self->_export_call( sub { return $self->{export}->export_config( $call->{args}{types} ) } );
}

sub cmd_config_import {
	my ( $self, $call ) = @_;

	_deny('config.import') if !$call->{acl}->is_admin;

	my $args = $call->{args};
	my $plan = $self->_export_call(
		sub {
			return $self->{export}->import_config(
				$args->{data},
				dry_run => $args->{dry_run},
				replace => $args->{replace},
				types   => $args->{types},
				who     => $call->{who},
			);
		}
	);
	if ( $plan->{waivers_changed} && !$args->{dry_run} ) {
		$self->{sneck}->reapply_waivers( undef, $call->{who} );
	}
	$plan->{dry_run} = 1 if $args->{dry_run};

	return $plan;
} ## end sub cmd_config_import

# _export_call
#
# Runs a export or import, turning its errors into ones fit to return.
#
# Args...
#   - code :: Code ref doing it.
#
# Returns what the code returns. Dies with the error, minus file and line.
#
# Example...
#   my $data = $self->_export_call( sub { return $self->{export}->export_config } );
sub _export_call {
	my ( $self, $code ) = @_;

	my $result = eval { $code->() };
	if ($EVAL_ERROR) {
		my $error = strip_error($EVAL_ERROR) . "\n";
		die($error);
	}

	return $result;
} ## end sub _export_call

# _cmdb_synced
#
# Works out central waivers again after a CMDB sync changed any systems,
# as waivers can match by CMDB vars.
#
# Args...
#   - report :: The hash ref from Monitoring::Sneck::DangerNoodle::CMDB->sync.
#
# Returns nothing.
#
# Example...
#   $self->_cmdb_synced($report);
sub _cmdb_synced {
	my ( $self, $report ) = @_;

	my $any_changed = 0;
	foreach my $change_type (qw(added changed removed)) {
		next if !defined( $report->{$change_type} );
		if ( @{ $report->{$change_type} } ) {
			$any_changed = 1;
		}
	}
	return if !$any_changed;
	eval { $self->{sneck}->reapply_waivers( undef, 'cmdb-sync' ); };
	_log( 'reapplying waivers after the CMDB sync failed: ' . $EVAL_ERROR, 'err' ) if $EVAL_ERROR;

	return;
} ## end sub _cmdb_synced

# _package_rows
#
# Fetches inventory rows of packages or vulnerabilities for the instances
# a user may list inventory of, matching the filters.
#
# Args...
#   - call :: The call hash ref. args has the instance filters taken by
#     _allowed_instances, removed to include rows no longer present, the
#     pattern arrays given in patterns, host, if true only the host's own
#     rows and if false only those inside OSLVMs, oslvms, patterns for
#     the OSLVM's kind/name, which the host's rows never match, and
#     images, patterns for the image of the Docker or Podman container
#     a row is in.
#   - source :: 'InvAreaPackages' or 'InvAreaVulnerabilities'.
#   - patterns :: Hash ref of arg names to the column they match, such as
#     { names => 'name' }. A column of cves is matched per CVE, and
#     against vuln_id too.
#   - version :: Optional version filter, as taken by version_filter,
#     for the version column.
#
# Returns a array ref of hash refs of the row columns, minus raw, with
# full_name and image, the container's image if in one, added, sorted by
# full name, then OSLVM, the host first, then the first pattern column.
# Vulnerabilities also get group, the primary group, age, the seconds
# from first seen to now or to when it was removed, and removed_ago, the
# seconds since it was removed, undef if present.
#
# Example...
#   $self->_package_rows( $call, 'InvAreaPackages', { names => 'name' }, '<3.0.14' );
sub _package_rows {
	my ( $self, $call, $source, $patterns, $version ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};
	_deny('inventory.list') if !$acl->has_permission('inventory.list');

	my %compiled;
	foreach my $arg ( keys( %{$patterns} ) ) {
		my $list = _string_array( $args->{$arg}, $arg );
		$compiled{ $patterns->{$arg} } = Monitoring::Sneck::DangerNoodle::Target::compile_patterns( $list, 1 );
	}
	my $filter = eval { version_filter($version) };
	if ($EVAL_ERROR) {
		my $error = strip_error($EVAL_ERROR);
		die( '"version": ' . $error . "\n" );
	}

	my $allowed = $self->_allowed_instances( $acl, 'inventory.list', $args );
	return [] if !%{$allowed};

	my $oslvms = _string_array( $args->{oslvms}, 'oslvms' );
	my $oslvm_patterns;
	if ( defined( $oslvms->[0] ) ) {
		$oslvm_patterns = Monitoring::Sneck::DangerNoodle::Target::compile_patterns( $oslvms, 1 );
	}
	my $image_list = _string_array( $args->{images}, 'images' );
	my $image_patterns;
	if ( defined( $image_list->[0] ) ) {
		$image_patterns = Monitoring::Sneck::DangerNoodle::Target::compile_patterns( $image_list, 1 );
	}
	my $images = $self->_oslvm_images( [ keys( %{$allowed} ) ] );

	my %search = ( instance_id => { -in => [ keys( %{$allowed} ) ] } );
	$search{present} = 1 if !$args->{removed};
	if ( $source eq 'InvAreaPackages' && $args->{updates} ) {
		$search{update_version} = [ -and => { '!=' => undef }, { '!=' => '' } ];
	}
	if ( defined( $args->{host} ) ) {
		if ( $args->{host} ) {
			$search{oslvm} = undef;
		} else {
			$search{oslvm} = { '!=' => undef };
		}
	}
	my %attrs = ( columns => $self->_columns_without_raw($source) );
	if ( $source eq 'InvAreaVulnerabilities' ) {
		# Whole seconds open, from first seen to now or to when it was fixed.
		$attrs{'+select'} = [
			\'floor( extract( epoch FROM coalesce( me.removed_at, now() ) - me.first_seen ) )::bigint',
			\'floor( extract( epoch FROM now() - me.removed_at ) )::bigint',
		];
		$attrs{'+as'} = [ 'age', 'removed_ago' ];
	}
	my @rows;
	my $rs = $self->{schema}->resultset($source)->search( \%search, \%attrs );
	while ( my $row = $rs->next ) {
		my $patterns_matched = 1;
		foreach my $column ( keys(%compiled) ) {
			next if !defined( $compiled{$column} );
			my $value  = $row->get_column($column);
			my @values = ($value);
			# Any of a finding's CVEs or its ID, as for vuln exceptions.
			if ( $column eq 'cves' ) {
				my $cves = $value // '';
				@values = grep { $_ ne '' } ( split( /\s*,\s*/, $cves ), $row->get_column('vuln_id') // '' );
			}
			if ( !patterns_match( $compiled{$column}, \@values, 1 ) ) {
				$patterns_matched = 0;
				last;
			}
		} ## end foreach my $column ( keys(%compiled) )
		next if !$patterns_matched;
		if ( defined($filter) ) {
			next if !version_matches( $filter, $row->get_column('version') );
		}
		if ( defined($oslvm_patterns) ) {
			next if !patterns_match( $oslvm_patterns, $row->get_column('oslvm'), 1 );
		}
		my $image;
		if ( defined( $row->get_column('oslvm') ) ) {
			$image = $images->{ $row->instance_id . '|' . $row->get_column('oslvm') };
		}
		if ( defined($image_patterns) ) {
			next if !patterns_match( $image_patterns, $image, 1 );
		}
		my %hash = $row->get_columns;
		$hash{image}     = $image;
		$hash{full_name} = $allowed->{ $row->instance_id }{full_name};
		if ( $source eq 'InvAreaVulnerabilities' ) {
			$hash{group} = $allowed->{ $row->instance_id }{group};
		}
		push( @rows, \%hash );
	} ## end while ( my $row = $rs->next )

	# Packages sort by name, vulnerabilities by package, anything else by
	# the first pattern column.
	my $sort_column;
	if ( $source eq 'InvAreaVulnerabilities' ) {
		$sort_column = 'package';
	} elsif ( $source eq 'InvAreaPackages' ) {
		$sort_column = 'name';
	} else {
		my @pattern_columns = sort( values( %{$patterns} ) );
		$sort_column = $pattern_columns[0];
	}
	@rows = sort { _compare_by_keys( $a, $b, 'full_name', 'oslvm', $sort_column ) } @rows;

	return \@rows;
} ## end sub _package_rows

# _compare_by_keys
#
# Compares two hashes by several keys in turn, as strings, for sorting.
# A missing value compares as ''.
#
# Args...
#   - left :: The first hash ref, usually $a.
#   - right :: The second hash ref, usually $b.
#   - keys :: The keys to compare by, as a list, most important first.
#
# Returns -1, 0, or 1, as sort wants.
#
# Example...
#   @rows = sort { _compare_by_keys( $a, $b, 'full_name', 'oslvm', 'name' ) } @rows;
sub _compare_by_keys {
	my ( $left, $right, @keys ) = @_;

	foreach my $key (@keys) {
		my $left_value = $left->{$key} // '';
		my $right_value = $right->{$key} // '';
		my $compared = $left_value cmp $right_value;
		if ( $compared != 0 ) {
			return $compared;
		}
	} ## end foreach my $key (@keys)

	return 0;
} ## end sub _compare_by_keys

# _columns_without_raw
#
# Lists the columns of a result class other than raw, which holds the
# whole report an agent sent and is never returned.
#
# Args...
#   - source :: The result class name, such as 'InvAreaPackages'.
#
# Returns a array ref of column names.
#
# Example...
#   my $columns = $self->_columns_without_raw('InvAreaPackages');    # [ 'id', 'instance_id', 'name', ... ]
sub _columns_without_raw {
	my ( $self, $source ) = @_;

	my @columns;
	foreach my $column ( $self->{schema}->source($source)->columns ) {
		next if $column eq 'raw';
		push( @columns, $column );
	}

	return \@columns;
} ## end sub _columns_without_raw

sub cmd_package_list {
	my ( $self, $call ) = @_;

	return { rows => $self->_package_rows( $call, 'InvAreaPackages', { names => 'name' }, $call->{args}{version} ) };
}

sub cmd_package_summary {
	my ( $self, $call ) = @_;

	my %counts;
	foreach
		my $row ( @{ $self->_package_rows( $call, 'InvAreaPackages', { names => 'name' }, $call->{args}{version} ) } )
	{
		my $name = $row->{name} // '';
		my $version = $row->{version} // '';
		my $key = join( "\0", $name, $version );
		if ( !defined( $counts{$key} ) ) {
			$counts{$key} = {
				name       => $row->{name},
				version    => $row->{version},
				_instances => {},
				oslvms     => 0,
			};
		}
		$counts{$key}{_instances}{ $row->{full_name} } = 1;
		$counts{$key}{oslvms}++ if defined( $row->{oslvm} );
	} ## end foreach my $row ( @{ $self->_package_rows( $call...)})
	foreach my $count ( values(%counts) ) {
		my $instances = delete( $count->{_instances} );
		$count->{instances} = scalar( keys( %{$instances} ) );
	}

	# By name, then newest version first.
	my @rows = sort {
		my $by_name = _compare_by_keys( $a, $b, 'name' );
		if ( $by_name == 0 ) {
			$by_name = version_compare( $b->{version}, $a->{version} );
		}
		$by_name;
	} values(%counts);

	return { rows => \@rows };
} ## end sub cmd_package_summary

sub cmd_package_export {
	my ( $self, $call ) = @_;

	my $acl = $call->{acl};
	_deny('inventory.list') if !$acl->has_permission('inventory.list');

	my $allowed = $self->_allowed_instances( $acl, 'inventory.list', $call->{args} );
	return { instances => [] } if !%{$allowed};
	my @ids = keys( %{$allowed} );

	my %systems;
	my $systems_rs = $self->{schema}->resultset('InvAreaSystem')->search( { instance_id => { -in => \@ids } } );
	foreach my $system ( $systems_rs->all ) {
		$systems{ $system->instance_id } = $system;
	}
	my %rows;
	foreach my $pair ( [ 'InvAreaPackages', 'packages' ], [ 'InvAreaVulnerabilities', 'vulnerabilities' ] ) {
		my ( $source, $key ) = @{$pair};
		my $rs = $self->{schema}->resultset($source)->search(
			{
				instance_id => { -in => \@ids },
				present     => 1,
				oslvm       => undef,
			},
			{
				columns  => $self->_columns_without_raw($source),
				order_by => 'id',
			}
		);
		while ( my $row = $rs->next ) {
			my %columns = $row->get_columns;
			push( @{ $rows{ $row->instance_id }{$key} }, \%columns );
		}
	} ## end foreach my $pair ( [ 'InvAreaPackages', 'packages'...])
	my @all_vulnerabilities;
	foreach my $instance_rows ( values(%rows) ) {
		next if !defined( $instance_rows->{vulnerabilities} );
		push( @all_vulnerabilities, @{ $instance_rows->{vulnerabilities} } );
	}
	$self->_mark_exceptions( \@all_vulnerabilities, $allowed );

	my @instances;
	foreach my $id ( sort { $allowed->{$a}{full_name} cmp $allowed->{$b}{full_name} } @ids ) {
		next if !defined( $rows{$id}{packages} );
		my $system   = $systems{$id};
		my %instance = (
			full_name       => $allowed->{$id}{full_name},
			packages        => $rows{$id}{packages},
			vulnerabilities => $rows{$id}{vulnerabilities} // [],
		);
		foreach my $column (qw(hostname os os_release kernel arch collected_at)) {
			$instance{$column} = undef;
			if ( defined($system) ) {
				$instance{$column} = $system->get_column($column);
			}
		}
		push( @instances, \%instance );
	} ## end foreach my $id ( sort { $allowed->{$a}{full_name...}})

	return { instances => \@instances };
} ## end sub cmd_package_export

# _vuln_rows
#
# Fetches vulnerability rows as _package_rows does, also filtered by the
# severities and fixable args.
#
# Args...
#   - call :: The call hash ref. args may have severities, a array of
#     critical, high, medium, low, or unknown, unknown also matching
#     findings without a severity, fixable, if true only those with a
#     fixed version, accepted, if true only those a vulnerability
#     exception covers and if false only those none does, and overdue,
#     if true only those open past their SLA and if false only those not.
#
# Returns a array ref of row hash refs, each with the exception covering
# it, if any, as from _mark_exceptions, and sla and overdue, as from
# _mark_overdue. Dies on a unknown severity.
#
# Example...
#   my $rows = $self->_vuln_rows($call);
sub _vuln_rows {
	my ( $self, $call ) = @_;

	my $severities = _string_array( $call->{args}{severities}, 'severities' );
	foreach my $severity ( @{$severities} ) {
		if ( !exists( $SEVERITY_RANK{ lc($severity) } ) ) {
			die( 'unknown severity "' . $severity . '", must be one of: ' . join( ', ', @SEVERITIES ) . "\n" );
		}
	}
	my %wanted;
	foreach my $severity ( @{$severities} ) {
		$wanted{ lc($severity) } = 1;
	}

	my $exposures = _string_array( $call->{args}{exposure}, 'exposure' );
	foreach my $exposure ( @{$exposures} ) {
		if ( !exists( $EXPOSURE_RANK{ lc($exposure) } ) ) {
			die( 'unknown exposure "' . $exposure . '", must be one of: ' . join( ', ', @EXPOSURES ) . "\n" );
		}
	}
	my %wanted_exposures = map { lc($_) => 1 } @{$exposures};

	my $rows = $self->_package_rows( $call, 'InvAreaVulnerabilities',
		{ ids => 'vuln_id', cves => 'cves', packages => 'package' } );
	$self->_mark_exceptions($rows);
	$self->_mark_exposure($rows);
	foreach my $row ( @{$rows} ) {
		$self->_mark_overdue($row);
	}
	# Both are undef when not given, otherwise 1 or 0.
	my $accepted;
	if ( defined( $call->{args}{accepted} ) ) {
		$accepted = $call->{args}{accepted} ? 1 : 0;
	}
	my $overdue;
	if ( defined( $call->{args}{overdue} ) ) {
		$overdue = $call->{args}{overdue} ? 1 : 0;
	}

	my @matching;
	foreach my $row ( @{$rows} ) {
		# As _mark_overdue sees it, as some report it capitalized, such as
		# Critical, or with names of their own, such as Important.
		if (%wanted) {
			my $severity = lc( $row->{severity} // 'unknown' );
			$severity = 'unknown' if !exists( $SEVERITY_RANK{$severity} );
			next if !$wanted{$severity};
		}
		if ( $call->{args}{fixable} ) {
			next if !defined( $row->{fixed_version} );
		}
		if ( defined($accepted) ) {
			my $has_exception = defined( $row->{exception_id} ) ? 1 : 0;
			next if $has_exception != $accepted;
		}
		if ( defined($overdue) ) {
			next if $row->{overdue} != $overdue;
		}
		if (%wanted_exposures) {
			next if !$wanted_exposures{ $row->{exposure} // 'unknown' };
		}
		push( @matching, $row );
	} ## end foreach my $row ( @{$rows} )

	return \@matching;
} ## end sub _vuln_rows

# _mark_exposure
#
# Works out how exposed each vulnerability row is, from the packages the
# listening sockets and running processes of its instance, or the OSLVM
# it is in, use. A finding counts for an installed package named the
# same or built from it, as for vuln.fix. See EXPOSURE in
# Monitoring::Sneck::DangerNoodle::Inventory.
#
# Args...
#   - rows :: Array ref of vulnerability row hash refs, each with
#     instance_id, oslvm, package, and target. Changed in place.
#
# Returns nothing. Each row gets exposure, listening, local, running,
# installed, or undef if not known, as for a language package or a
# agent that did not say, and exposed_on, the sockets on non-loopback
# addresses for listening, or loopback ones for local, comma separated
# as protocol/port and the commands, else undef.
#
# Example...
#   $self->_mark_exposure($rows);    # $rows->[0]{exposure} is 'listening', exposed_on 'tcp/443 nginx'
sub _mark_exposure {
	my ( $self, $rows ) = @_;

	my %ids = map { $_->{instance_id} => 1 } @{$rows};
	return if !%ids;
	my $schema = $self->{schema};

	# Each is keyed by instance, then OSLVM, '' for the host, then package.
	my ( %sockets, %running, %reported, %built_from );
	my $listening = $schema->resultset('InvAreaListening')->search(
		{ instance_id => { -in => [ keys(%ids) ] }, present => 1, packages => { '!=' => undef } },
		{ columns     => [qw(instance_id oslvm protocol address port commands packages)] }
	);
	while ( my $socket = $listening->next ) {
		my $where = $socket->oslvm // '';
		$reported{ $socket->instance_id }{$where} = 1;
		# Without any interface, as in 127.0.0.53%lo.
		my $address = lc( $socket->address // '' );
		$address =~ s/%.*//;
		my $loopback = $address =~ /\A(?:127\.|::1\z|::ffff:127\.)/ ? 1 : 0;
		my $text     = ( $socket->protocol // '?' ) . '/' . ( $socket->port // '?' );
		$text .= ' ' . $socket->commands if defined( $socket->commands );
		foreach my $package ( split( /,/, $socket->packages ) ) {
			$sockets{ $socket->instance_id }{$where}{$package}{$loopback}{$text} = 1;
		}
	} ## end while ( my $socket = $listening->next )
	my $running_rs = $schema->resultset('InvAreaRunningPackages')->search(
		{ instance_id => { -in => [ keys(%ids) ] }, present => 1 },
		{ columns     => [qw(instance_id oslvm package)] }
	);
	while ( my $running_row = $running_rs->next ) {
		my $where = $running_row->oslvm // '';
		$reported{ $running_row->instance_id }{$where} = 1;
		$running{ $running_row->instance_id }{$where}{ $running_row->package // '' } = 1;
	}
	my $installed
		= $schema->resultset('InvAreaPackages')
		->search( { instance_id => { -in => [ keys(%ids) ] }, present => 1, origin => { '!=' => undef } },
			{ columns => [qw(instance_id oslvm name origin)] } );
	while ( my $package_row = $installed->next ) {
		next if !defined( $package_row->name );
		push(
			@{ $built_from{ $package_row->instance_id }{ $package_row->oslvm // '' }{ $package_row->origin } },
			$package_row->name
		);
	}

	foreach my $row ( @{$rows} ) {
		$row->{exposure}   = undef;
		$row->{exposed_on} = undef;
		my $id    = $row->{instance_id};
		my $where = $row->{oslvm} // '';
		next if defined( $row->{target} ) || !defined( $row->{package} ) || !$reported{$id}{$where};
		my @names = ( $row->{package}, @{ $built_from{$id}{$where}{ $row->{package} } // [] } );
		my ( %public, %local, $runs );
		foreach my $name (@names) {
			my $on = $sockets{$id}{$where}{$name} // {};
			%public = ( %public, %{ $on->{0} // {} } );
			%local  = ( %local,  %{ $on->{1} // {} } );
			$runs   = 1 if $running{$id}{$where}{$name};
		}
		if (%public) {
			$row->{exposure}   = 'listening';
			$row->{exposed_on} = join( ', ', sort( keys(%public) ) );
		} elsif (%local) {
			$row->{exposure}   = 'local';
			$row->{exposed_on} = join( ', ', sort( keys(%local) ) );
		} elsif ($runs) {
			$row->{exposure} = 'running';
		} else {
			$row->{exposure} = 'installed';
		}
	} ## end foreach my $row ( @{$rows} )

	return;
} ## end sub _mark_exposure

# _mark_exceptions
#
# Marks vulnerability rows covered by a vulnerability exception, the
# oldest matching one winning.
#
# Args...
#   - rows :: Array ref of vulnerability row hash refs, each with
#     instance_id, vuln_id, cves, package, and target. Changed in place.
#   - targets :: Optional hash ref of instance IDs to target hashes, as
#     from _instance_targets, fetched if not given.
#
# Returns nothing. Covered rows get exception_id, exception_state,
# accepted or not_affected, exception_justification,
# exception_description, exception_ticket_id, and exception_until. The
# rest get exception_id and exception_state as undef.
#
# Example...
#   $self->_mark_exceptions($rows);
sub _mark_exceptions {
	my ( $self, $rows, $targets ) = @_;

	my $active = $self->{vuln_exceptions}->active;
	if ( defined( $active->[0] ) && !defined($targets) ) {
		$targets = $self->_instance_targets;
	}
	my $modules = {};
	if ( defined( $active->[0] ) && defined( $rows->[0] ) ) {
		my %ids = map { ( $_->{instance_id} // '' ) => 1 } @{$rows};
		$modules = $self->_vuln_modules( $active, [ grep { $_ ne '' } keys(%ids) ] );
	}
	foreach my $row ( @{$rows} ) {
		my $exception;
		my $target = $targets->{ $row->{instance_id} };
		if ( defined( $active->[0] ) && defined($target) ) {
			my %finding = ( %{$row}, module => _vuln_module_of( $modules, $row ) );
			$exception = Monitoring::Sneck::DangerNoodle::VulnExceptions::match( $active, $target, \%finding );
		}
		$row->{exception_id}    = undef;
		$row->{exception_state} = undef;
		next if !defined($exception);
		$row->{exception_id}    = $exception->{id};
		$row->{exception_state} = $exception->{state};
		foreach my $field (qw(justification description ticket_id until)) {
			$row->{ 'exception_' . $field } = $exception->{$field};
		}
	} ## end foreach my $row ( @{$rows} )

	return;
} ## end sub _mark_exceptions

# _mark_overdue
#
# Works out the SLA of a vulnerability row and if it is overdue, open for
# longer than that. Findings a exception covers and removed ones never
# are.
#
# Args...
#   - row :: Vulnerability row hash ref, with severity, present, age, and
#     exception_id, as from _package_rows and _mark_exceptions. Changed in
#     place.
#
# Returns nothing. Sets sla, the days allowed from the vuln_sla_* config
# setting for its severity, 0 for none, and overdue, 1 or 0.
#
# Example...
#   $self->_mark_overdue($row);    # $row->{sla} is 7, $row->{overdue} is 1 for a critical open 8 days
sub _mark_overdue {
	my ( $self, $row ) = @_;

	my $severity = lc( $row->{severity} // 'unknown' );
	$severity       = 'unknown' if !exists( $SEVERITY_RANK{$severity} );
	$row->{sla}     = $self->{dn}->config->{ 'vuln_sla_' . $severity } // 0;
	$row->{overdue} = 0;
	if (   $row->{present}
		&& !defined( $row->{exception_id} )
		&& $row->{sla}
		&& ( $row->{age} // 0 ) > $row->{sla} * 86400 )
	{
		$row->{overdue} = 1;
	}

	return;
} ## end sub _mark_overdue

sub cmd_vuln_list {
	my ( $self, $call ) = @_;

	# The most exposed first, the rest as they were.
	my @rows = sort { _exposure_rank($a) <=> _exposure_rank($b) } @{ $self->_vuln_rows($call) };

	return { rows => \@rows };
}

# _exposure_rank
#
# Gives how exposed a vulnerability row is, as its place in @EXPOSURES.
#
# Args...
#   - row :: Hash ref with exposure, as from _mark_exposure.
#
# Returns the rank, 0 being the most exposed, undef counting as unknown.
#
# Example...
#   _exposure_rank( { exposure => 'running' } );    # 2
sub _exposure_rank {
	my ($row) = @_;

	return $EXPOSURE_RANK{ $row->{exposure} // 'unknown' } // $EXPOSURE_RANK{unknown};
}

sub cmd_vuln_fix {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};
	_deny('job.create.package_upgrade') if !$acl->has_permission('job.create.package_upgrade');

	# Only present findings no exception covers are worth fixing.
	my %open_args = %{$args};
	$open_args{removed}  = 0;
	$open_args{accepted} = JSON::false();
	my %open_call = %{$call};
	$open_call{args} = \%open_args;
	my $rows = $self->_vuln_rows( \%open_call );

	# What each instance has installed, by name and by what it was built
	# from, to find the binary packages to upgrade, kept apart per OSLVM,
	# '' being the host itself.
	my %ids;
	foreach my $row ( @{$rows} ) {
		$ids{ $row->{instance_id} } = 1;
	}
	my %installed;
	if (%ids) {
		my $rs = $self->{schema}->resultset('InvAreaPackages')->search(
			{ instance_id => { -in => [ keys(%ids) ] }, present => 1 },
			{ columns     => [qw(instance_id name origin oslvm)] }
		);
		while ( my $row = $rs->next ) {
			next if !defined( $row->name );
			my $oslvm = $row->oslvm // '';
			if ( !defined( $installed{ $row->instance_id }{$oslvm} ) ) {
				$installed{ $row->instance_id }{$oslvm} = {};
			}
			my $where = $installed{ $row->instance_id }{$oslvm};
			push( @{ $where->{ $row->name } },   $row->name );
			push( @{ $where->{ $row->origin } }, $row->name ) if defined( $row->origin );
		} ## end while ( my $row = $rs->next )
	} ## end if (%ids)

	my %packages;
	my %jails;
	my %instance_ids;
	my %vuln_ids;
	my @skipped;
	# The rank in @EXPOSURES of the most exposed finding fixed on each
	# instance, by ID, and that exposure by full name.
	my ( %most_exposed, %exposure_of );
	my $skip = sub {
		my ( $row, $why ) = @_;
		my %skipped_row = ( why => $why );
		foreach my $column (qw(full_name oslvm image vuln_id package)) {
			$skipped_row{$column} = $row->{$column};
		}
		push( @skipped, \%skipped_row );
	};
	foreach my $row ( @{$rows} ) {
		my $oslvm = $row->{oslvm} // '';
		my $jail;
		if ( $oslvm =~ /\Ajail\/(.+)\z/ ) {
			$jail = $1;
		}
		if ( $oslvm =~ /\A(?:docker|podman)\// ) {
			my $image_text = 'its image';
			if ( defined( $row->{image} ) ) {
				$image_text = 'the image ' . $row->{image};
			}
			$skip->( $row, 'in a container image, rebuild ' . $image_text . ' to fix it' );
		} elsif ( defined( $row->{target} ) ) {
			$skip->( $row, 'a language package, which package_upgrade can not upgrade' );
		} elsif ( defined( $row->{oslvm} )
			&& ( !defined($jail) || !Monitoring::Sneck::DangerNoodle::Jobs::valid_jail_name($jail) ) )
		{
			$skip->( $row, 'inside a OSLVM that is not a jail, which package_upgrade can not reach' );
		} elsif ( !defined( $row->{fixed_version} ) && !$args->{include_unfixed} ) {
			$skip->( $row, 'no fixed version known' );
		} else {
			my $package = $row->{package} // '';
			my $installed_names = $installed{ $row->{instance_id} }{$oslvm}{$package} // [];
			my @names;
			foreach my $installed_name ( @{$installed_names} ) {
				next if !Monitoring::Sneck::DangerNoodle::Jobs::valid_package_name($installed_name);
				push( @names, $installed_name );
			}
			if ( !defined( $names[0] ) ) {
				$skip->( $row, 'no installed package by that name or built from it' );
				next;
			}
			foreach my $name (@names) {
				if ( defined($jail) ) {
					$jails{ $row->{full_name} }{$jail}{$name} = 1;
				} else {
					$packages{ $row->{full_name} }{$name} = 1;
				}
			}
			$instance_ids{ $row->{instance_id} } = 1;
			my $rank = _exposure_rank($row);
			if ( !defined( $most_exposed{ $row->{instance_id} } ) || $rank < $most_exposed{ $row->{instance_id} } ) {
				$most_exposed{ $row->{instance_id} } = $rank;
				$exposure_of{ $row->{full_name} }    = $EXPOSURES[$rank];
			}
			my $vuln_id = $row->{vuln_id} // '';
			$vuln_ids{$vuln_id} = 1;
		} ## end else [ if ( $oslvm =~ /\A(?:docker|podman)\// ) ]
	} ## end foreach my $row ( @{$rows} )
	if ( !%instance_ids ) {
		die( 'nothing to fix, no instance has a matching finding to upgrade a package for' . "\n" );
	}

	# Like the host's names, each jail's are the union over every instance,
	# each agent only upgrading what that jail has.
	my %union;
	foreach my $instance_packages ( values(%packages) ) {
		foreach my $name ( keys( %{$instance_packages} ) ) {
			$union{$name} = 1;
		}
	}
	my %jail_union;
	foreach my $by_jail ( values(%jails) ) {
		foreach my $jail ( keys( %{$by_jail} ) ) {
			foreach my $name ( keys( %{ $by_jail->{$jail} } ) ) {
				$jail_union{$jail}{$name} = 1;
			}
		}
	}
	my %details = ( packages => [ sort( keys(%union) ) ] );
	if (%jail_union) {
		my %jail_packages;
		foreach my $jail ( keys(%jail_union) ) {
			$jail_packages{$jail} = [ sort( keys( %{ $jail_union{$jail} } ) ) ];
		}
		$details{jails} = \%jail_packages;
	}
	foreach my $flag (qw(allow_full update_db include_phased)) {
		$details{$flag} = JSON::true() if $args->{$flag};
	}
	my $job_name = $args->{name} // 'vuln-fix';
	my $description = $args->{description} // 'vuln fix for ' . join( ', ', sort( keys(%vuln_ids) ) );
	my %opts = (
		job_type     => 'package_upgrade',
		job_details  => \%details,
		instance_ids => [ sort { $a <=> $b } keys(%instance_ids) ],
		# The most exposed are fixed first.
		priority_ids => [ sort { $most_exposed{$a} <=> $most_exposed{$b} || $a <=> $b } keys(%most_exposed) ],
		name         => $job_name,
		description  => $description,
	);
	foreach my $key (
		qw(ticket_id pickup_timeout run_timeout stream skip_offline canary canary_count batch spread_by max_failures sneckary
		sneckary_timeout include_paused)
		)
	{
		$opts{$key} = $args->{$key} if exists( $args->{$key} );
	}

	my $targets = $self->_instance_targets( [ keys(%instance_ids) ] );
	# Arch Linux only does full upgrades, so needs allow_full.
	my @arch;
	if ( !$details{allow_full} ) {
		foreach my $target ( values( %{$targets} ) ) {
			my $os_release = $target->{os_release};
			next if !defined($os_release);
			next if $os_release !~ /\AArch Linux/;
			push( @arch, $target->{full_name} );
		}
		@arch = sort(@arch);
	}

	my %fixing_packages;
	foreach my $full_name ( keys(%packages) ) {
		$fixing_packages{$full_name} = [ sort( keys( %{ $packages{$full_name} } ) ) ];
	}
	my %fixing_jails;
	foreach my $full_name ( keys(%jails) ) {
		foreach my $jail ( keys( %{ $jails{$full_name} } ) ) {
			$fixing_jails{$full_name}{$jail} = [ sort( keys( %{ $jails{$full_name}{$jail} } ) ) ];
		}
	}
	my %fixing = (
		packages         => \%fixing_packages,
		jails            => \%fixing_jails,
		skipped          => \@skipped,
		needs_allow_full => \@arch,
		exposure         => \%exposure_of,
	);
	my $check = _job_check( $acl, 'job.create.package_upgrade', \%details );

	if ( $args->{dry_run} ) {
		my $plan   = $self->{jobs}->plan( %opts, check => $check );
		my %values = %opts;
		delete( $values{instance_ids} );
		delete( $values{priority_ids} );
		$values{job_details} = $plan->{details};
		my $result = _dry_run_result( $plan, \%values );
		foreach my $key ( keys(%fixing) ) {
			$result->{$key} = $fixing{$key};
		}
		return $result;
	} ## end if ( $args->{dry_run} )

	my $job = $self->{jobs}->create( %opts, created_by => $call->{who}, check => $check );
	my @tasks;
	foreach my $task ( $job->tasks->search( {}, { order_by => 'id' } )->all ) {
		push( @tasks, $self->_task_hash( $task, $targets ) );
	}

	my %result = %fixing;
	$result{row}   = $self->_job_row( $acl, $job );
	$result{tasks} = \@tasks;

	return \%result;
} ## end sub cmd_vuln_fix

sub cmd_vuln_summary {
	my ( $self, $call ) = @_;

	my $all_rows = $self->_vuln_rows($call);
	# Findings a exception covers are left out, only counted.
	my %excepted = (
		accepted     => 0,
		not_affected => 0,
	);
	my @rows;
	foreach my $row ( @{$all_rows} ) {
		if ( defined( $row->{exception_id} ) ) {
			$excepted{ $row->{exception_state} }++;
		} else {
			push( @rows, $row );
		}
	}

	my %vulns;
	my %vulnerable_instances;
	my $overdue_count = 0;
	foreach my $row (@rows) {
		$vulnerable_instances{ $row->{full_name} } = 1;
		if ( $row->{overdue} ) {
			$overdue_count++;
		}
		my $vuln_id = $row->{vuln_id} // '';
		my $package = $row->{package} // '';
		my $key = join( "\0", $vuln_id, $package );
		if ( !defined( $vulns{$key} ) ) {
			my %vuln = (
				_instances => {},
				_overdue   => {},
				_oslvms    => {},
				_exposed   => {},
			);
			foreach my $column (qw(vuln_id package cves summary url severity fixed_version source)) {
				$vuln{$column} = $row->{$column};
			}
			$vulns{$key} = \%vuln;
		} ## end if ( !defined( $vulns{$key} ) )
		# Counted once per instance, however many files it is found in there.
		$vulns{$key}{_instances}{ $row->{full_name} } = 1;
		if ( $row->{overdue} ) {
			$vulns{$key}{_overdue}{ $row->{full_name} } = 1;
		}
		if ( ( $row->{exposure} // '' ) eq 'listening' ) {
			$vulns{$key}{_exposed}{ $row->{full_name} } = 1;
		}
		if ( defined( $row->{oslvm} ) ) {
			$vulns{$key}{_oslvms}{ $row->{full_name} . '|' . $row->{oslvm} } = 1;
		}
	} ## end foreach my $row (@rows)
	foreach my $vuln ( values(%vulns) ) {
		my $instances = delete( $vuln->{_instances} );
		my $overdue   = delete( $vuln->{_overdue} );
		my $oslvms    = delete( $vuln->{_oslvms} );
		my $exposed   = delete( $vuln->{_exposed} );
		$vuln->{instances} = scalar( keys( %{$instances} ) );
		$vuln->{overdue}   = scalar( keys( %{$overdue} ) );
		$vuln->{oslvms}    = scalar( keys( %{$oslvms} ) );
		$vuln->{exposed}   = scalar( keys( %{$exposed} ) );
	} ## end foreach my $vuln ( values(%vulns) )

	my $allowed = $self->_allowed_instances( $call->{acl}, 'inventory.list', $call->{args} );
	my %checked;
	if ( %{$allowed} ) {
		my $systems_rs = $self->{schema}->resultset('InvAreaSystem')
			->search( { instance_id => { -in => [ keys( %{$allowed} ) ] } } );
		foreach my $system ( $systems_rs->all ) {
			$checked{ $system->instance_id } = $system->vuln_source;
		}
	}
	my $checked_count   = 0;
	my $unchecked_count = 0;
	foreach my $instance_id ( keys( %{$allowed} ) ) {
		if ( defined( $checked{$instance_id} ) ) {
			$checked_count++;
		} else {
			$unchecked_count++;
		}
	}

	my @summary_rows = sort _by_severity_instances_then_vuln_id values(%vulns);

	return {
		rows         => \@summary_rows,
		vulnerable   => scalar( keys(%vulnerable_instances) ),
		accepted     => $excepted{accepted},
		overdue      => $overdue_count,
		not_affected => $excepted{not_affected},
		checked      => $checked_count,
		unchecked    => $unchecked_count,
	};
} ## end sub cmd_vuln_summary

# _by_severity_instances_then_vuln_id
#
# Sort comparator for vuln.summary rows, worst severity first, then the
# most instances, then by vuln_id. A missing severity counts as unknown
# and a missing vuln_id as ''.
#
# Args...
#   None, it compares $a and $b, hash refs with severity, instances, and
#   vuln_id.
#
# Returns -1, 0, or 1, as sort wants.
#
# Example...
#   my @rows = sort _by_severity_instances_then_vuln_id values(%vulns);
sub _by_severity_instances_then_vuln_id {
	my $a_severity = $a->{severity} // 'unknown';
	my $b_severity = $b->{severity} // 'unknown';
	my $by_severity = $SEVERITY_RANK{$a_severity} <=> $SEVERITY_RANK{$b_severity};
	if ( $by_severity != 0 ) {
		return $by_severity;
	}
	my $by_instances = $b->{instances} <=> $a->{instances};
	if ( $by_instances != 0 ) {
		return $by_instances;
	}

	return _compare_by_keys( $a, $b, 'vuln_id' );
} ## end sub _by_severity_instances_then_vuln_id

# _time_stats
#
# Works out how long findings took to fix.
#
# Args...
#   - seconds :: Array ref of how many seconds each was open.
#
# Returns a hash ref of fixed, how many, and mean, median, and longest,
# in whole seconds, undef if there are none.
#
# Example...
#   _time_stats( [ 60, 120, 600 ] );    # { fixed => 3, mean => 260, median => 120, longest => 600 }
sub _time_stats {
	my ($seconds) = @_;

	my @sorted = sort { $a <=> $b } @{$seconds};
	return { fixed => 0, mean => undef, median => undef, longest => undef } if !@sorted;

	my $total = 0;
	$total += $_ foreach (@sorted);
	my $middle = int( @sorted / 2 );
	my $median;
	if ( @sorted % 2 ) {
		$median = $sorted[$middle];
	} else {
		$median = int( ( $sorted[ $middle - 1 ] + $sorted[$middle] ) / 2 );
	}

	return {
		fixed   => scalar(@sorted),
		mean    => int( $total / @sorted ),
		median  => $median,
		longest => $sorted[-1],
	};
} ## end sub _time_stats

sub cmd_vuln_mttr {
	my ( $self, $call ) = @_;

	my $since = $call->{args}{since} // 90 * 86400;
	if ( ref($since) || $since !~ /\A[1-9][0-9]*\z/ ) {
		die( '"since" must be a positive integer of seconds' . "\n" );
	}

	# Fixed ones are those removed in the window, minus any a exception
	# covers, which were not fixed.
	my %removed_args = %{ $call->{args} };
	$removed_args{removed}  = JSON::true();
	$removed_args{accepted} = JSON::false();
	my %removed_call = %{$call};
	$removed_call{args} = \%removed_args;
	my $rows = $self->_vuln_rows( \%removed_call );
	my %times;

	foreach my $row ( @{$rows} ) {
		next if $row->{present};
		next if !defined( $row->{removed_ago} );
		next if $row->{removed_ago} > $since;
		my $severity = lc( $row->{severity} // 'unknown' );
		$severity = 'unknown' if !exists( $SEVERITY_RANK{$severity} );
		my $group = $row->{group} // '';
		# '' holds the times for every group together.
		push( @{ $times{$severity}{''} },     $row->{age} );
		push( @{ $times{$severity}{$group} }, $row->{age} );
	} ## end foreach my $row ( @{$rows} )

	my @rows;
	foreach my $severity (@SEVERITIES) {
		next if !$times{$severity};
		foreach my $group ( sort( keys( %{ $times{$severity} } ) ) ) {
			my $group_name = $group;
			if ( $group eq '' ) {
				$group_name = undef;
			}
			my $stats_row = _time_stats( $times{$severity}{$group} );
			$stats_row->{severity} = $severity;
			$stats_row->{group}    = $group_name;
			push( @rows, $stats_row );
		} ## end foreach my $group ( sort( keys( %{ $times{$severity...}})))
	} ## end foreach my $severity (@SEVERITIES)

	return { rows => \@rows, since => $since + 0 };
} ## end sub cmd_vuln_mttr

# The statuses of a key a agent trusts, see trust.list.
our @TRUST_STATUSES = qw(current removed expired unknown);

sub cmd_trust_list {
	my ( $self, $call ) = @_;

	return { rows => $self->_trust_rows($call) };
}

sub cmd_trust_summary {
	my ( $self, $call ) = @_;

	my %keys;
	foreach my $row ( @{ $self->_trust_rows($call) } ) {
		my $key = join( "\0", $row->{fingerprint} // '', $row->{status} );
		$keys{$key} //= {
			fingerprint     => $row->{fingerprint},
			user            => $row->{user},
			status          => $row->{status},
			_instances      => {},
			allowed_signers => 0,
			keyring         => 0,
		};
		$keys{$key}{_instances}{ $row->{full_name} } = 1;
		$keys{$key}{ ( $row->{source} // '' ) eq 'keyring' ? 'keyring' : 'allowed_signers' }++;
	} ## end foreach my $row ( @{ $self->_trust_rows($call) ...})
	my %status_rank = map { $TRUST_STATUSES[$_] => $_ } 0 .. $#TRUST_STATUSES;
	my @rows;
	foreach my $key ( values(%keys) ) {
		my $instances = delete( $key->{_instances} );
		$key->{instances} = scalar( keys( %{$instances} ) );
		push( @rows, $key );
	}
	# Removed keys still trusted first, as they are what to fix.
	@rows = sort {
			   ( $a->{status} eq 'removed' ? 0 : 1 ) <=> ( $b->{status} eq 'removed' ? 0 : 1 )
			|| $status_rank{ $a->{status} }          <=> $status_rank{ $b->{status} }
			|| $b->{instances}                       <=> $a->{instances}
			|| ( $a->{fingerprint} // '' ) cmp( $b->{fingerprint} // '' )
	} @rows;

	# The newest keyring handed out that some agent took.
	my $newest_id
		= $self->{schema}->resultset('Task')
		->search( { 'job.job_type' => 'keyring_update', 'me.state' => 'ok' }, { join => 'job' } )
		->get_column('me.job_id')
		->max;

	my $allowed = $self->_allowed_instances( $call->{acl}, 'inventory.list', $call->{args} );
	my ( @behind, @not_enforced, @unreported );
	my %settings_of;
	if ( %{$allowed} ) {
		my $settings_rs = $self->{schema}->resultset('InvAreaAgentSettings')->search(
			{ instance_id => { -in => [ keys( %{$allowed} ) ] }, present => 1 },
			{ columns     => [qw(id instance_id signing_enforced keyring_job_id)] }
		);
		while ( my $settings = $settings_rs->next ) {
			$settings_of{ $settings->instance_id } = $settings;
		}
	}
	foreach my $id ( sort { $allowed->{$a}{full_name} cmp $allowed->{$b}{full_name} } keys( %{$allowed} ) ) {
		my $settings  = $settings_of{$id};
		my $full_name = $allowed->{$id}{full_name};
		if ( !defined($settings) ) {
			push( @unreported, $full_name );
		} elsif ( !$settings->signing_enforced ) {
			push( @not_enforced, $full_name );
		} elsif ( defined($newest_id) && ( $settings->keyring_job_id // 0 ) < $newest_id ) {
			push( @behind, { full_name => $full_name, keyring_job_id => $settings->keyring_job_id } );
		}
	} ## end foreach my $id ( sort { $allowed->{$a}{full_name...}})

	return {
		rows           => \@rows,
		newest_keyring => $newest_id,
		keyring_behind => \@behind,
		not_enforced   => \@not_enforced,
		unreported     => \@unreported,
	};
} ## end sub cmd_trust_summary

# _trust_rows
#
# Fetches the keys the agents of the instances the caller may list say
# they trust, each with what the key table says of it.
#
# Args...
#   - call :: The call hash ref. args may have the instance filter, keys,
#     patterns for the fingerprint or the user it belongs to, statuses,
#     any of @TRUST_STATUSES, and sources, allowed_signers or keyring.
#
# Returns a array ref of hash refs, sorted by full name, source, and
# fingerprint, of full_name, instance_id, source, fingerprint,
# algorithm, principals, namespaces, valid_before, active, user, the
# key table user it belongs or belonged to, undef without key.list, and
# status...
#   - current :: It is in the key table and has not run out.
#   - removed :: It was in the key table, but was removed, so the agent
#     still trusting it is what to fix.
#   - expired :: Its valid_before has passed, or the key table's, or it
#     is from a keyring that ran out.
#   - unknown :: The key table never had it, such as a key put in a
#     allowed_signers file by hand.
# Dies on a unknown status or source.
#
# Example...
#   my $rows = $self->_trust_rows( { acl => $acl, args => { statuses => ['removed'] } } );
#   # [ { full_name => 'www:web:web-01', fingerprint => 'SHA256:...', status => 'removed', user => 'jdoe', ... } ]
sub _trust_rows {
	my ( $self, $call ) = @_;

	my $args     = $call->{args} // {};
	my $statuses = _string_array( $args->{statuses}, 'statuses' );
	my %status_ok;
	foreach my $status ( @{$statuses} ) {
		die( 'unknown status "' . $status . '", must be one of: ' . join( ', ', @TRUST_STATUSES ) . "\n" )
			if !grep { $_ eq $status } @TRUST_STATUSES;
		$status_ok{$status} = 1;
	}
	my $sources = _string_array( $args->{sources}, 'sources' );
	foreach my $source ( @{$sources} ) {
		die( 'unknown source "' . $source . "\", must be allowed_signers or keyring\n" )
			if $source !~ /\A(?:allowed_signers|keyring)\z/;
	}
	my $key_patterns
		= Monitoring::Sneck::DangerNoodle::Target::compile_patterns( _string_array( $args->{keys}, 'keys' ), 1 );
	my $show_users = $call->{acl}->allowed('key.list');

	my $allowed = $self->_allowed_instances( $call->{acl}, 'inventory.list', $args );
	return [] if !%{$allowed};
	my $schema = $self->{schema};

	my $keys = $self->_key_table;

	my %search = ( instance_id => { -in => [ keys( %{$allowed} ) ] }, present => 1 );
	$search{source} = { -in => $sources } if @{$sources};
	my @rows;
	my $trusted = $schema->resultset('InvAreaTrustKeys')->search( \%search );
	while ( my $key = $trusted->next ) {
		my $fingerprint = $key->fingerprint // '';
		my ( $status, $user ) = _key_status( $keys, $fingerprint );
		my $until = _openssh_time( $key->valid_before );
		if ( !$key->active || ( defined($until) && $until <= time ) ) {
			$status = 'expired';
		}
		next if %status_ok && !$status_ok{$status};
		next
			if @{ _string_array( $args->{keys}, 'keys' ) }
			&& !patterns_match( $key_patterns, $fingerprint, 1 )
			&& !( $show_users && defined($user) && patterns_match( $key_patterns, $user, 1 ) );
		my %row = (
			full_name   => $allowed->{ $key->instance_id }{full_name},
			instance_id => $key->instance_id,
			status      => $status,
			user        => $show_users ? $user : undef,
		);
		foreach my $column (qw(source fingerprint algorithm principals namespaces valid_before active)) {
			$row{$column} = $key->get_column($column);
		}
		push( @rows, \%row );
	} ## end while ( my $key = $trusted->next )

	return [
		sort {
				   $a->{full_name} cmp $b->{full_name}
				|| ( $a->{source}      // '' ) cmp( $b->{source}      // '' )
				|| ( $a->{fingerprint} // '' ) cmp( $b->{fingerprint} // '' )
		} @rows
	];
} ## end sub _trust_rows

# _openssh_time
#
# Turns a time as a OpenSSH allowed signers file gives it, YYYYMMDD,
# YYYYMMDDHHMM, or YYYYMMDDHHMMSS, with a trailing Z for UTC, into
# seconds since the epoch. One without the Z is in the agent's local
# time, which is not known, so is taken as UTC.
#
# Args...
#   - time :: The time, or undef.
#
# Returns the seconds since the epoch, or undef if not given or not
# valid.
#
# Example...
#   _openssh_time('20270101Z');    # 1798761600
sub _openssh_time {
	my ($time) = @_;

	return undef if !defined($time);
	return undef if $time !~ /\A([0-9]{4})([0-9]{2})([0-9]{2})(?:([0-9]{2})([0-9]{2})([0-9]{2})?)?Z?\z/;
	my @parts = ( $1, $2, $3, $4 // 0, $5 // 0, $6 // 0 );
	require Time::Local;
	my $epoch = eval { Time::Local::timegm( $parts[5], $parts[4], $parts[3], $parts[2], $parts[1] - 1, $parts[0] ) };

	return $epoch;
} ## end sub _openssh_time

# The permissions whose reads evidence.create makes as evidence, see
# evidence in Monitoring::Sneck::DangerNoodle::ACL.
our @EVIDENCE_READS
	= qw(instance.list inventory.list cmdb.list compliance.list job.list waiver.list vuln_exception.list sneck.list);

# Args of evidence.create that are its own, not the instance filter.
my %EVIDENCE_ARGS = map { $_ => 1 } qw(format sections types since split);

# How far back the jobs of a evidence document go by default.
our $EVIDENCE_SINCE = '30 days';

sub cmd_evidence_create {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};
	_deny('evidence') if !$acl->has_permission('evidence');

	my $format = $args->{format} // 'json';
	die(      'unknown format "'
			. $format
			. '", must be one of: '
			. join( ', ', @Monitoring::Sneck::DangerNoodle::Evidence::FORMATS )
			. "\n" )
		if ref($format) || !grep { $_ eq $format } @Monitoring::Sneck::DangerNoodle::Evidence::FORMATS;
	my $sections = _string_array( $args->{sections}, 'sections' );
	foreach my $section ( @{$sections} ) {
		next if grep { $_ eq $section } @Monitoring::Sneck::DangerNoodle::Evidence::SECTIONS;
		die(      'unknown section "'
				. $section
				. '", must be one of: '
				. join( ', ', @Monitoring::Sneck::DangerNoodle::Evidence::SECTIONS )
				. "\n" );
	}
	my %wanted = map { $_ => 1 } @{$sections};
	$sections = [ grep { !%wanted || $wanted{$_} } @Monitoring::Sneck::DangerNoodle::Evidence::SECTIONS ];
	my $types = _string_array( $args->{types}, 'types' );
	_inventory_types( $_, $self->{schema} ) foreach @{$types};
	my $split = $args->{split};
	die( '"split" must be instance or group' . "\n" )
		if defined($split) && ( ref($split) || $split !~ /\A(?:instance|group)\z/ );
	if ( defined( $args->{since} ) && !$self->{schema}->valid_time( $args->{since} ) ) {
		die( '"since" is not a valid time' . "\n" );
	}
	my $since = $self->_sql_value(
		defined( $args->{since} )
		? ( 'SELECT ?::timestamptz::text', $args->{since} )
		: ( 'SELECT ( now() - ?::interval )::text', $EVIDENCE_SINCE )
	);

	# Empty filter lists are left out, so the document only says what was given.
	my %filter = map { $_ => $args->{$_} }
		grep { !$EVIDENCE_ARGS{$_} && !( ref( $args->{$_} ) eq 'ARRAY' && !@{ $args->{$_} } ) } keys( %{$args} );
	my $allowed = $self->_allowed_instances( $acl, 'evidence', \%filter );
	die( 'no instances match' . "\n" ) if !%{$allowed};

	# Read as evidence, which grants what it puts in the document.
	my %evidence_call = (
		%{$call},
		acl  => $acl->checked_as( 'evidence', @EVIDENCE_READS ),
		args => \%filter,
	);
	my $data = $self->_evidence_data( \%evidence_call, $allowed, $sections, $types, $since );

	# The documents to make, each a label and the instance IDs in it.
	my @ids = sort { $allowed->{$a}{full_name} cmp $allowed->{$b}{full_name} } keys( %{$allowed} );
	my @sets;
	if ( !defined($split) ) {
		@sets = ( [ undef, \@ids ] );
	} elsif ( $split eq 'instance' ) {
		@sets = map { [ $allowed->{$_}{full_name}, [$_] ] } @ids;
	} else {
		my %by_group;
		push( @{ $by_group{ $allowed->{$_}{group} } }, $_ ) foreach @ids;
		@sets = map { [ $_, $by_group{$_} ] } sort( keys(%by_group) );
	}

	my %shared = (
		call     => $call,
		format   => $format,
		allowed  => $allowed,
		filter   => \%filter,
		sections => $sections,
		since    => $since,
		data     => $data,
	);
	my ( @documents, @evidence );
	foreach my $set (@sets) {
		my ( $label, $set_ids ) = @{$set};
		my $document = $self->_evidence_save( %shared, label => $label, ids => $set_ids );
		push( @documents, $document );
		push( @evidence,  { id => $document->{id}, sha256 => $document->{sha256}, label => $label } );
	}

	return { documents => \@documents, evidence => \@evidence };
} ## end sub cmd_evidence_create

# _sql_value
#
# Runs a query giving one value.
#
# Args...
#   - sql :: The query.
#   - binds :: Its bind values, as a list.
#
# Returns the value.
#
# Example...
#   $self->_sql_value( 'SELECT ( now() - ?::interval )::text', '30 days' );    # '2026-10-02 12:00:00+00'
sub _sql_value {
	my ( $self, $sql, @binds ) = @_;

	return $self->{schema}->storage->dbh_do(
		sub {
			my ( $storage, $dbh ) = @_;
			return $dbh->selectrow_array( $sql, undef, @binds );
		}
	);
} ## end sub _sql_value

# _evidence_data
#
# Gathers the sections of each instance going in evidence documents,
# along with the waivers and exceptions matching them.
#
# Args...
#   - call :: The call hash ref, with the ACL checking as evidence and
#     args the instance filter.
#   - allowed :: Hash ref of instance IDs to targets, as from
#     _allowed_instances.
#   - sections :: Array ref of the sections, any of @SECTIONS in
#     Monitoring::Sneck::DangerNoodle::Evidence.
#   - types :: Array ref of the inventory types, every type if empty.
#   - since :: The start of the period of jobs, as text.
#
# Returns a hash ref of instances, a hash ref of each instance ID to the
# hash ref going in the document's instances, and with the waivers
# section, waivers and vuln_exceptions, each a array ref of hash refs
# with instance_ids, a hash ref of the IDs they match.
#
# Example...
#   my $data = $self->_evidence_data( $call, $allowed, [ 'instance', 'vulns' ], [], '2026-10-02 12:00:00+00' );
#   # { instances => { 4 => { full_name => 'www:web:web-01', instance => {...}, vulns => [...] } } }
sub _evidence_data {
	my ( $self, $call, $allowed, $sections, $types, $since ) = @_;

	my $schema = $self->{schema};
	my %has    = map { $_ => 1 } @{$sections};
	my @ids    = keys( %{$allowed} );
	my %instances;
	foreach my $id (@ids) {
		$instances{$id} = { full_name => $allowed->{$id}{full_name} };
	}
	# Columns of inventory and result rows that only matter inside the
	# database.
	my @internal = qw(id instance_id raw);

	foreach my $id (@ids) {
		my $instance = $instances{$id};
		my %named    = ( %{$call}, args => { name => $instance->{full_name} } );
		if ( $has{instance} ) {
			my $row = $schema->resultset('Instance')->find($id);
			$instance->{instance} = $self->_instance_hash( $row, $allowed->{$id} );
		}
		if ( $has{inventory} ) {
			my %inventory;
			foreach my $type ( @{$types} ? @{$types} : (undef) ) {
				my $shown = $self->cmd_inventory_show(
					{ %named, args => { name => $instance->{full_name}, type => $type } } );
				delete( $shown->{full_name} );
				foreach my $shown_type ( keys( %{$shown} ) ) {
					my $rows = $shown->{$shown_type};
					foreach my $row ( ref($rows) eq 'ARRAY' ? @{$rows} : ( $rows // () ) ) {
						delete( @{$row}{@internal} );
					}
					if ( Monitoring::Sneck::DangerNoodle::Inventory::is_area_section($shown_type) ) {
						# Only the sections it has, unless asked for by name.
						next if !@{$types} && !@{$rows};
						# A row's fields as columns, as other types have
						# them, its own key and so on winning over a row
						# field of the same name.
						my @flat_rows;
						foreach my $row ( @{$rows} ) {
							my %row_columns = %{$row};
							my $data        = delete( $row_columns{data} );
							delete( @row_columns{qw(area section)} );
							my %flat_row = ref($data) eq 'HASH' ? %{$data} : ();
							push( @flat_rows, { %flat_row, %row_columns } );
						}
						$rows = \@flat_rows;
					} ## end if ( Monitoring::Sneck::DangerNoodle::Inventory::is_area_section...)
					$inventory{$shown_type} = $rows;
				} ## end foreach my $shown_type ( keys( %{$shown} ) )
			} ## end foreach my $type ( @{$types} ? @{$types} : (undef...))
			$instance->{inventory} = \%inventory;
		} ## end if ( $has{inventory} )
		if ( $has{drift} ) {
			my $system = $schema->resultset('CmdbSystem')->search( { instance_id => $id } )->first;
			$instance->{drift} = { system => undef, rows => [] };
			if ( defined($system) ) {
				my @rows = sort { _compare_by_keys( $a, $b, 'kind', 'name' ) }
					$self->_instance_drift_rows( $id, $system->vars );
				$instance->{drift} = { system => $system->full_name, rows => \@rows };
			}
		}
		if ( $has{compliance} ) {
			my $shown = $self->cmd_compliance_show( \%named );
			delete( @{$_}{@internal} ) foreach @{ $shown->{results} };
			$instance->{compliance} = { status => $shown->{status}, results => $shown->{results} };
		}
		$instance->{vulns} = []                                if $has{vulns};
		$instance->{jobs}  = []                                if $has{jobs};
		$instance->{trust} = { keys => [], settings => undef } if $has{trust};
	} ## end foreach my $id (@ids)

	if ( $has{vulns} ) {
		my @rows = sort { _exposure_rank($a) <=> _exposure_rank($b) } @{ $self->_vuln_rows($call) };
		foreach my $row (@rows) {
			my $instance = $instances{ $row->{instance_id} };
			next if !defined($instance);
			delete( @{$row}{ @internal, 'full_name' } );
			push( @{ $instance->{vulns} }, $row );
		}
	}

	if ( $has{trust} ) {
		foreach my $row ( @{ $self->_trust_rows($call) } ) {
			my $instance = $instances{ $row->{instance_id} };
			next if !defined($instance);
			delete( @{$row}{qw(instance_id full_name)} );
			push( @{ $instance->{trust}{keys} }, $row );
		}
		my $settings_rs
			= $schema->resultset('InvAreaAgentSettings')->search( { instance_id => { -in => \@ids }, present => 1 } );
		while ( my $settings = $settings_rs->next ) {
			my $hash = _row_hash($settings);
			my $id   = delete( $hash->{instance_id} );
			delete( @{$hash}{@internal} );
			$instances{$id}{trust}{settings} = $hash;
		}
	} ## end if ( $has{trust} )

	if ( $has{jobs} ) {
		my $tasks
			= $schema->resultset('Task')
			->search( { 'me.instance_id' => { -in => \@ids }, 'me.ctime' => { '>=' => \[ '?::timestamptz', $since ] } },
				{ prefetch => 'job', order_by => 'me.id' } );
		while ( my $task = $tasks->next ) {
			push( @{ $instances{ $task->instance_id }{jobs} }, _evidence_task($task) );
		}
	}

	my %data = ( instances => \%instances );
	if ( $has{waivers} ) {
		foreach my $pair ( [ 'waivers', 'ComplianceWaiver', 'waivers' ],
			[ 'vuln_exceptions', 'VulnException', 'vuln_exceptions' ] )
		{
			my ( $key, $source, $matcher ) = @{$pair};
			my @rows;
			my $rs = $schema->resultset($source)->search( { until => { '>' => \'now()' } }, { order_by => 'id' } );
			while ( my $row = $rs->next ) {
				my %matched = map { $_->{id} => 1 }
					grep { $allowed->{ $_->{id} } } @{ $self->{$matcher}->matched_instances($row) };
				next if !%matched;
				my $hash = _row_hash($row);
				$hash->{instance_ids} = \%matched;
				push( @rows, $hash );
			}
			$data{$key} = \@rows;
		} ## end foreach my $pair ( [ 'waivers', 'ComplianceWaiver'...])
	} ## end if ( $has{waivers} )

	return \%data;
} ## end sub _evidence_data

# _evidence_task
#
# Gives what a evidence document says of a task, who made its job, who
# signed it, and how it went, without its details or output.
#
# Args...
#   - task :: A Task row, with its job prefetched.
#
# Returns a hash ref of task_id, job_id, name, job_type, ticket_id,
# created_by, cron_id, template_id, signed_by, a array ref of who signed
# the job, its cron, or its template and with what key, state, exit,
# ctime, pickup_time, start_time, end_time, verify, and rolled_back.
#
# Example...
#   _evidence_task($task);
#   # { task_id => 9, job_id => 4, job_type => 'shell', created_by => 'nss:jdoe',
#   #   signed_by => [ 'nss:jdoe SHA256:...' ], state => 'ok', exit => 0, ... }
sub _evidence_task {
	my ($task) = @_;

	my $job = $task->job;
	my @signed_by;
	foreach my $pair ( [ 'signing', '' ], [ 'cron_signing', ' (cron)' ], [ 'template_signing', ' (template)' ] ) {
		my ( $column, $suffix ) = @{$pair};
		foreach my $entry ( @{ $job->$column // [] } ) {
			push( @signed_by, join( ' ', grep { defined } $entry->{signed_by}, $entry->{fingerprint} ) . $suffix );
		}
	}
	my %row = (
		task_id   => $task->id,
		job_id    => $job->id,
		signed_by => \@signed_by,
	);
	foreach my $column (qw(name job_type ticket_id created_by cron_id template_id)) {
		$row{$column} = $job->get_column($column);
	}
	foreach my $column (qw(state exit ctime pickup_time start_time end_time verify rolled_back)) {
		$row{$column} = $task->get_column($column);
	}

	return \%row;
} ## end sub _evidence_task

# _evidence_save
#
# Makes one evidence document, keeps it, and returns it for the caller.
#
# Args, named...
#   - call :: The call hash ref.
#   - format :: json, markdown, or text.
#   - label :: The full name or group it is split by, or undef.
#   - ids :: Array ref of the instance IDs in it, sorted by full name.
#   - allowed :: Hash ref of instance IDs to targets.
#   - filter :: The instance filter as given.
#   - sections :: Array ref of its sections.
#   - since :: The start of the period of jobs, as text.
#   - data :: Hash ref from _evidence_data.
#
# Returns a hash ref of id, label, format, file_name, sha256, size,
# instances, the full names, and content, the document base64 encoded.
#
# Example...
#   my $document = $self->_evidence_save(
#       call => $call, format => 'json', label => undef, ids => [4], allowed => $allowed,
#       filter => {}, sections => ['instance'], since => $since, data => $data,
#   );
#   # { id => 12, sha256 => '9f86d0...', file_name => 'evidence-12.json', content => 'ewog...', ... }
sub _evidence_save {
	my ( $self, %args ) = @_;

	my ( $call, $format, $label, $ids, $allowed, $filter, $sections, $since, $data )
		= @args{qw(call format label ids allowed filter sections since data)};
	my @instances = map { $allowed->{$_}{full_name} } @{$ids};
	my %has       = map { $_ => 1 } @{$sections};
	my $schema    = $self->{schema};

	return $schema->txn_do(
		sub {
			my $row = $schema->resultset('Evidence')->create(
				{
					format       => $format,
					label        => $label,
					instance_ids => $ids,
					instances    => \@instances,
					filter       => $filter,
					sections     => $sections,
					since        => $since,
					created_by   => $call->{who},
				}
			);
			$row->discard_changes;

			my %document = (
				version        => $Monitoring::Sneck::DangerNoodle::Evidence::DOCUMENT_VERSION,
				id             => $row->id + 0,
				label          => $label,
				created        => $row->ctime,
				created_by     => $call->{who},
				server_version => $Monitoring::Sneck::DangerNoodle::VERSION,
				filter         => $filter,
				since          => $since,
				sections       => $sections,
				instances      => [ map { $data->{instances}{$_} } @{$ids} ],
			);
			if ( $has{waivers} ) {
				foreach my $key (qw(waivers vuln_exceptions)) {
					my @rows;
					foreach my $source ( @{ $data->{$key} // [] } ) {
						my @matched = grep { $source->{instance_ids}{$_} } @{$ids};
						next if !@matched;
						my %hash = %{$source};
						delete( $hash{instance_ids} );
						$hash{instances} = [ map { $allowed->{$_}{full_name} } @matched ];
						push( @rows, \%hash );
					}
					$document{$key} = \@rows;
				} ## end foreach my $key (qw(waivers vuln_exceptions))
			} ## end if ( $has{waivers} )

			my $bytes  = Monitoring::Sneck::DangerNoodle::Evidence::render( \%document, $format );
			my $sha256 = Monitoring::Sneck::DangerNoodle::Evidence::content_hash($bytes);
			$row->update(
				{
					sha256  => $sha256,
					size    => length($bytes),
					content => Monitoring::Sneck::DangerNoodle::Evidence::pack_content($bytes),
				}
			);

			return {
				id        => $row->id + 0,
				label     => $label,
				format    => $format,
				file_name => Monitoring::Sneck::DangerNoodle::Evidence::file_name( $row->id, $label, $format ),
				sha256    => $sha256,
				size      => length($bytes),
				instances => \@instances,
				content   => encode_base64( $bytes, '' ),
			};
		}
	);
} ## end sub _evidence_save

# _evidence_allowed
#
# Checks if the caller may see a kept evidence document, which needs
# evidence for every instance in it. Instances since deleted, or a
# document of none, are only covered by a entry with no scope.
#
# Args...
#   - acl :: The ACL object.
#   - row :: The Evidence row.
#   - targets :: Hash ref from _instance_targets.
#
# Returns 1 if allowed, otherwise 0.
#
# Example...
#   $self->_evidence_allowed( $acl, $row, $self->_instance_targets );    # 1
sub _evidence_allowed {
	my ( $self, $acl, $row, $targets ) = @_;

	return 1 if $acl->is_admin;
	my @ids = @{ $row->instance_ids // [] };
	return $acl->allowed( 'evidence', {} ) if !@ids || grep { !defined( $targets->{$_} ) } @ids;
	foreach my $id (@ids) {
		return 0 if !$acl->allowed( 'evidence', $targets->{$id} );
	}

	return 1;
} ## end sub _evidence_allowed

# _find_evidence
#
# Finds a kept evidence document by ID and checks the caller may see it.
#
# Args...
#   - call :: The call hash ref, the ID in args.id.
#
# Returns the Evidence row. Dies if the ID is bad, there is no such
# document, or it is refused.
#
# Example...
#   my $row = $self->_find_evidence($call);
sub _find_evidence {
	my ( $self, $call ) = @_;

	my $id = $call->{args}{id};
	die( '"id" must be a evidence ID' . "\n" ) if !defined($id) || ref($id) || $id !~ /\A[1-9][0-9]*\z/;
	_deny('evidence')                          if !$call->{acl}->has_permission('evidence');
	my $row = $self->{schema}->resultset('Evidence')->find($id);
	die( 'no evidence with the ID ' . $id . "\n" ) if !defined($row);
	_deny( 'evidence', 'evidence ' . $id ) if !$self->_evidence_allowed( $call->{acl}, $row, $self->_instance_targets );

	return $row;
} ## end sub _find_evidence

# _evidence_hash
#
# Builds the hash shown for a kept evidence document, without its
# content.
#
# Args...
#   - row :: The Evidence row.
#   - keys :: Hash ref from _key_table, to say what the key table says
#     of each signer's key, or undef to leave the signatures out.
#
# Returns a hash ref of id, ctime, created_by, format, label, file_name,
# sha256, size, instances, filter, sections, since, signatures, how
# many, and with keys, signing, a array ref of hash refs of signed_by,
# fingerprint, user, time, and key_status, as from _key_status.
#
# Example...
#   $self->_evidence_hash( $row, $self->_key_table );
#   # { id => 12, sha256 => '9f86d0...', signatures => 1, signing => [ { signed_by => 'nss:jdoe', key_status => 'current', ... } ], ... }
sub _evidence_hash {
	my ( $self, $row, $keys ) = @_;

	my %hash = map { $_ => $row->get_column($_) } qw(id ctime created_by format label sha256 size since);
	$hash{$_}         = $row->$_ foreach qw(instances filter sections);
	$hash{file_name}  = Monitoring::Sneck::DangerNoodle::Evidence::file_name( $row->id, $row->label, $row->format );
	$hash{signatures} = scalar( @{ $row->signing } );
	if ( defined($keys) ) {
		$hash{signing} = [];
		foreach my $entry ( @{ $row->signing } ) {
			my ( $status, $user ) = _key_status( $keys, $entry->{fingerprint} );
			push(
				@{ $hash{signing} },
				{
					signed_by   => $entry->{signed_by},
					fingerprint => $entry->{fingerprint},
					time        => $entry->{time},
					user        => $user,
					key_status  => $status,
				}
			);
		} ## end foreach my $entry ( @{ $row->signing } )
	} ## end if ( defined($keys) )

	return \%hash;
} ## end sub _evidence_hash

sub cmd_evidence_list {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};
	_deny('evidence') if !$acl->has_permission('evidence');

	my %search;
	if ( defined( $args->{since} ) ) {
		die( '"since" is not a valid time' . "\n" ) if !$self->{schema}->valid_time( $args->{since} );
		$search{ctime} = { '>=' => \[ '?::timestamptz', $args->{since} ] };
	}
	my $created_by = _string_array( $args->{created_by}, 'created_by' );
	my $patterns   = Monitoring::Sneck::DangerNoodle::Target::compile_patterns( $created_by, 1 );
	my $targets    = $self->_instance_targets;
	my @rows;
	my $rs = $self->{schema}->resultset('Evidence')->search(
		\%search,
		{
			columns =>
				[qw(id ctime created_by format label sha256 size since instance_ids instances filter sections signing)],
			order_by => { -desc => 'id' }
		}
	);
	while ( my $row = $rs->next ) {
		next if @{$created_by} && !patterns_match( $patterns, $row->created_by // '', 1 );
		next if !$self->_evidence_allowed( $acl, $row, $targets );
		my $hash = $self->_evidence_hash( $row, undef );
		$hash->{instances} = scalar( @{ $hash->{instances} } );
		push( @rows, $hash );
	}

	return { rows => \@rows };
} ## end sub cmd_evidence_list

sub cmd_evidence_show {
	my ( $self, $call ) = @_;

	my $row = $self->_find_evidence($call);

	return { row => $self->_evidence_hash( $row, $self->_key_table ) };
}

sub cmd_evidence_get {
	my ( $self, $call ) = @_;

	my $row   = $self->_find_evidence($call);
	my $bytes = Monitoring::Sneck::DangerNoodle::Evidence::unpack_content( $row->content );

	return {
		row        => $self->_evidence_hash( $row, $self->_key_table ),
		content    => encode_base64( $bytes, '' ),
		signatures => [ map { $_->{signature} } @{ $row->signing } ],
		evidence   => [ { id => $row->id + 0, sha256 => $row->sha256 } ],
	};
} ## end sub cmd_evidence_get

sub cmd_evidence_sign {
	my ( $self, $call ) = @_;

	my $row   = $self->_find_evidence($call);
	my $bytes = Monitoring::Sneck::DangerNoodle::Evidence::unpack_content( $row->content );
	my $signer = Crypt::JSON::Sign->new( namespace => $Monitoring::Sneck::DangerNoodle::Signing::EVIDENCE_NAMESPACE );
	my $signature = $signer->tidy_signature( $call->{args}{signature} );
	my $checked   = $signer->check( $bytes, $signature );
	foreach my $entry ( @{ $row->signing } ) {
		die( 'evidence ' . $row->id . ' was already signed with the key ' . $checked->{fingerprint} . "\n" )
			if ( $entry->{fingerprint} // '' ) eq ( $checked->{fingerprint} // '' );
	}

	my $keys = $self->_key_table;
	my ( $status, $user ) = _key_status( $keys, $checked->{fingerprint} );
	my $entry = {
		signature   => $signature,
		signed_by   => $call->{who},
		fingerprint => $checked->{fingerprint},
		user        => $user,
		time        => $self->_sql_value('SELECT now()::text'),
	};
	$row->update( { signing => [ @{ $row->signing }, $entry ] } );

	return {
		row      => $self->_evidence_hash( $row, $keys ),
		evidence => [ { id => $row->id + 0, sha256 => $row->sha256, fingerprint => $checked->{fingerprint} } ],
	};
} ## end sub cmd_evidence_sign

sub cmd_evidence_verify {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};
	_deny('evidence') if !$acl->has_permission('evidence');
	my $sha256 = $args->{sha256};
	die( '"sha256" must be a SHA-256 as hex' . "\n" )
		if !defined($sha256) || ref($sha256) || $sha256 !~ /\A[0-9a-fA-F]{64}\z/;
	$sha256 = lc($sha256);
	my $signatures = _string_array( $args->{signatures}, 'signatures' );

	my $keys    = $self->_key_table;
	my $targets = $self->_instance_targets;
	my $signer = Crypt::JSON::Sign->new( namespace => $Monitoring::Sneck::DangerNoodle::Signing::EVIDENCE_NAMESPACE );
	my ( @matches, @checked );
	foreach
		my $row ( $self->{schema}->resultset('Evidence')->search( { sha256 => $sha256 }, { order_by => 'id' } )->all )
	{
		next if !$self->_evidence_allowed( $acl, $row, $targets );
		my $hash = $self->_evidence_hash( $row, $keys );
		push( @matches, $hash );
		next if !@{$signatures};
		# The kept copy is the same bytes as the file, the hashes matching.
		my $bytes = Monitoring::Sneck::DangerNoodle::Evidence::unpack_content( $row->content );
		foreach my $signature ( @{$signatures} ) {
			my $check = eval { $signer->check( $bytes, $signature ) };
			my $error = $EVAL_ERROR;
			if ( !defined($check) ) {
				$error =~ s/\n+\z//;
				push( @checked,
					{ valid => 0, error => $error, fingerprint => undef, user => undef, key_status => undef } );
				next;
			}
			my ( $status, $user ) = _key_status( $keys, $check->{fingerprint} );
			push(
				@checked,
				{
					valid       => 1,
					error       => undef,
					fingerprint => $check->{fingerprint},
					user        => $user,
					key_status  => $status,
				}
			);
		} ## end foreach my $signature ( @{$signatures} )
		# Every match is the same bytes, so the first check does for all.
		@{$signatures} = ();
	} ## end foreach my $row ( $self->{schema}->resultset('Evidence'...))

	return {
		sha256     => $sha256,
		matches    => \@matches,
		signatures => \@checked,
		evidence   => [ map { { id => $_->{id} + 0, sha256 => $sha256 } } @matches ],
	};
} ## end sub cmd_evidence_verify

# _key_table
#
# Loads what the key table has now and every fingerprint it ever had,
# to say what became of a key.
#
# Returns a hash ref of table, each fingerprint in it now to a hash ref
# of user and expired, 0 or 1, and ever, each fingerprint it ever had,
# from its history, to the user it was of.
#
# Example...
#   my $keys = $self->_key_table;
#   # { table => { 'SHA256:...' => { user => 'jdoe', expired => 0 } }, ever => { 'SHA256:...' => 'jdoe' } }
sub _key_table {
	my ($self) = @_;

	my $schema = $self->{schema};
	my %table;
	my $user_keys = $schema->resultset('UserKey')->search(
		{},
		{
			columns   => [qw(id user_name fingerprint)],
			'+select' => [ \'coalesce( valid_before <= now(), false )' ],
			'+as'     => ['expired'],
		}
	);
	while ( my $user_key = $user_keys->next ) {
		$table{ $user_key->fingerprint }
			= { user => $user_key->user_name, expired => $user_key->get_column('expired') ? 1 : 0 };
	}
	my %ever;
	my $history = $schema->resultset('UserKeyHistory')->search( {}, { columns => [qw(id old new)] } );
	while ( my $change = $history->next ) {
		foreach my $side ( $change->old_row, $change->new_row ) {
			next if ref($side) ne 'HASH' || !defined( $side->{fingerprint} );
			$ever{ $side->{fingerprint} } //= $side->{user_name};
		}
	}

	return { table => \%table, ever => \%ever };
} ## end sub _key_table

# _key_status
#
# Says what the key table says of a key.
#
# Args...
#   - keys :: Hash ref from _key_table.
#   - fingerprint :: The key's SHA256 fingerprint, or undef.
#
# Returns a list of the status, current, expired, removed, or unknown,
# as for trust.list, and the user it is or was of, or undef.
#
# Example...
#   _key_status( $keys, 'SHA256:...' );    # ( 'removed', 'jdoe' )
sub _key_status {
	my ( $keys, $fingerprint ) = @_;

	$fingerprint //= '';
	my $in_table = $keys->{table}{$fingerprint};
	return ( $in_table->{expired} ? 'expired' : 'current', $in_table->{user} ) if defined($in_table);
	return ( 'removed', $keys->{ever}{$fingerprint} )                          if exists( $keys->{ever}{$fingerprint} );

	return ( 'unknown', undef );
} ## end sub _key_status

sub cmd_cmdb_sync {
	my ( $self, $call ) = @_;

	_deny('cmdb.sync') if !$call->{acl}->allowed('cmdb.sync');

	my $report = $self->_export_call(
		sub {
			return $self->{cmdb}->sync(
				dry_run => $call->{args}{dry_run},
				dir     => $call->{args}{dir},
				who     => $call->{who}
			);
		}
	);
	if ( $call->{args}{dry_run} ) {
		$report->{dry_run} = 1;
		$report->{preview} = $self->_sync_preview( $call->{acl}, delete( $report->{vars_changes} ) // [] );
	} else {
		$self->_cmdb_synced($report);
	}

	return $report;
} ## end sub cmd_cmdb_sync

# _cmdb_hash
#
# Builds the hash returned for a CMDB system, without the generated
# files.
#
# Args...
#   - row :: A CmdbSystem row.
#
# Returns a hash ref of the columns minus json, yaml, toml, and shell,
# plus formats, the formats it has.
#
# Example...
#   $self->_cmdb_hash($row);
#   # { full_name => 'www:web:web-01', instance_id => 3, match_note => undef, vars => {...}, formats => [ 'json' ], ... }
sub _cmdb_hash {
	my ( $self, $row ) = @_;

	my $hash = _row_hash( $row, [ keys(%Monitoring::Sneck::DangerNoodle::CMDB::FORMATS) ] );
	my @formats;
	foreach my $format ( sort( keys(%Monitoring::Sneck::DangerNoodle::CMDB::FORMATS) ) ) {
		next if !defined( $row->get_column($format) );
		push( @formats, $format );
	}
	$hash->{formats} = \@formats;

	return $hash;
} ## end sub _cmdb_hash

sub cmd_cmdb_list {
	my ( $self, $call ) = @_;

	my $acl = $call->{acl};
	_deny('cmdb.list') if !$acl->has_permission('cmdb.list');

	my $targets = $self->_instance_targets;
	my @rows;
	foreach my $row ( $self->{schema}->resultset('CmdbSystem')->search( {}, { order_by => 'full_name' } )->all ) {
		my $target;
		if ( defined( $row->instance_id ) ) {
			$target = $targets->{ $row->instance_id };
		}
		next if !$acl->allowed( 'cmdb.list', $target // {} );
		if ( $call->{args}{unmatched} ) {
			next if defined($target);
		}
		my $hash = $self->_cmdb_hash($row);
		delete( $hash->{vars} );
		push( @rows, $hash );
	} ## end foreach my $row ( $self->{schema}->resultset('CmdbSystem'...))

	return { rows => \@rows };
} ## end sub cmd_cmdb_list

sub cmd_cmdb_show {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $name = $call->{args}{name} // '';
	_deny('cmdb.list') if !$acl->has_permission('cmdb.list');

	my $row = $self->{schema}->resultset('CmdbSystem')
		->find( { full_name => $name }, { key => 'cmdb_systems_full_name_key' } );
	die( 'no CMDB system "' . $name . '"' . "\n" ) if !defined($row);
	my $targets = $self->_instance_targets;
	my $target;
	if ( defined( $row->instance_id ) ) {
		$target = $targets->{ $row->instance_id };
	}
	_deny( 'cmdb.list', $name ) if !$acl->allowed( 'cmdb.list', $target // {} );

	my $hash = $self->_cmdb_hash($row);
	if ( defined( $call->{args}{format} ) ) {
		if ( !$Monitoring::Sneck::DangerNoodle::CMDB::FORMATS{ $call->{args}{format} } ) {
			die(      '"format" must be one of: '
					. join( ', ', sort( keys(%Monitoring::Sneck::DangerNoodle::CMDB::FORMATS) ) )
					. "\n" );
		}
		$hash->{config} = $row->get_column( $call->{args}{format} );
	}

	return { row => $hash };
} ## end sub cmd_cmdb_show

# The CMDB vars DangerNoodle can set up, that coverage counts.
my @COVERED_VARS = ( sort( keys(%Monitoring::Sneck::DangerNoodle::Jobs::ENSURE_TYPES) ), 'network' );

sub cmd_cmdb_coverage {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};
	foreach my $permission ( 'cmdb.list', 'inventory.list' ) {
		_deny($permission) if !$acl->has_permission($permission);
	}
	my $allowed   = $self->_allowed_instances( $acl, 'cmdb.list',      $args );
	my $inventory = $self->_allowed_instances( $acl, 'inventory.list', $args );

	my @rows;
	my %fleet = ( vars => 0, rows => 0, ok => 0 );
	foreach my $system ( $self->{schema}->resultset('CmdbSystem')->search( { instance_id => { '!=' => undef } } )->all )
	{
		my $id = $system->instance_id;
		next if !$allowed->{$id} || !$inventory->{$id};
		my $vars  = $system->vars // {};
		my @set   = grep { exists( $vars->{$_} ) } @COVERED_VARS;
		my @drift = $self->_instance_drift_rows( $id, $vars );
		my $ok    = grep { $_->{status} eq 'ok' || $_->{status} eq 'pending' } @drift;
		push(
			@rows,
			{
				full_name   => $allowed->{$id}{full_name},
				vars        => \@set,
				coverage    => int( 100 * scalar(@set) / scalar(@COVERED_VARS) + 0.5 ),
				drift_rows  => scalar(@drift),
				drift_ok    => @drift ? int( 100 * $ok / scalar(@drift) + 0.5 ) : undef,
				ensured_ago => $allowed->{$id}{ensured_ago},
			}
		);
		$fleet{vars} += scalar(@set);
		$fleet{rows} += scalar(@drift);
		$fleet{ok}   += $ok;
	} ## end foreach my $system ( $self->{schema}->resultset...)
	@rows = sort { $a->{full_name} cmp $b->{full_name} } @rows;

	return {
		rows     => \@rows,
		of       => \@COVERED_VARS,
		coverage => @rows        ? int( 100 * $fleet{vars} / ( scalar(@rows) * scalar(@COVERED_VARS) ) + 0.5 ) : undef,
		drift_ok => $fleet{rows} ? int( 100 * $fleet{ok} / $fleet{rows} + 0.5 )                                : undef,
	};
} ## end sub cmd_cmdb_coverage

sub cmd_cmdb_drift {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};
	foreach my $permission ( 'cmdb.list', 'inventory.list' ) {
		_deny($permission) if !$acl->has_permission($permission);
	}

	# Only instances both permissions cover.
	my $allowed   = $self->_allowed_instances( $acl, 'cmdb.list',      $args );
	my $inventory = $self->_allowed_instances( $acl, 'inventory.list', $args );
	my $schema    = $self->{schema};
	my @rows;
	foreach my $system ( $schema->resultset('CmdbSystem')->search( { instance_id => { '!=' => undef } } )->all ) {
		my $id = $system->instance_id;
		next if !$allowed->{$id};
		next if !$inventory->{$id};
		my $vars = $system->vars;
		push( @rows,
			map { +{ full_name => $allowed->{$id}{full_name}, %{$_} } } $self->_instance_drift_rows( $id, $vars ) );
	}
	if ( $args->{drift_only} ) {
		@rows = grep { $_->{status} ne 'ok' } @rows;
	}
	@rows = sort { _compare_by_keys( $a, $b, 'full_name', 'kind', 'name' ) } @rows;

	return { rows => \@rows };
} ## end sub cmd_cmdb_drift

sub cmd_cmdb_capture {
	my ( $self, $call ) = @_;

	my $acl  = $call->{acl};
	my $args = $call->{args};
	_deny('inventory.list') if !$acl->has_permission('inventory.list');
	my $areas = _string_array( $args->{areas}, 'areas' );
	foreach my $area ( @{$areas} ) {
		next if grep { $_ eq $area } @Monitoring::Sneck::DangerNoodle::CMDB::Capture::AREAS;
		die(      'unknown area "'
				. $area
				. '", only '
				. join( ', ', @Monitoring::Sneck::DangerNoodle::CMDB::Capture::AREAS )
				. "\n" );
	}

	my $allowed = $self->_allowed_instances( $acl, 'inventory.list', $args );
	my @ids     = sort { $allowed->{$a}{full_name} cmp $allowed->{$b}{full_name} } keys( %{$allowed} );
	die( 'no instances match' . "\n" ) if !@ids;

	my ( @captures, @left_out );
	foreach my $id (@ids) {
		my $full_name = $allowed->{$id}{full_name};
		my $captured  = Monitoring::Sneck::DangerNoodle::CMDB::Capture::capture(
			inventory => $self->_capture_inventory($id),
			( @{$areas} ? ( areas => $areas ) : () ),
		);
		push( @captures, { name => $full_name, vars => $captured->{vars} } );
		push( @left_out, map { +{ full_name => $full_name, %{$_} } } @{ $captured->{left_out} } );
	}
	my $common = { vars => $captures[0]{vars}, disagree => [] };
	$common = Monitoring::Sneck::DangerNoodle::CMDB::Capture::intersect( \@captures ) if @captures > 1;

	return {
		members  => [ map { $_->{name} } @captures ],
		vars     => $common->{vars},
		left_out => \@left_out,
		disagree => $common->{disagree},
	};
} ## end sub cmd_cmdb_capture

# _capture_inventory
#
# Loads the inventory of one instance that
# Monitoring::Sneck::DangerNoodle::CMDB::Capture::capture works from.
#
# Args...
#   - id :: The instance ID.
#
# Returns the hash ref capture takes as inventory, of skipped, services,
# packages, holds, jails, sysctls, kernel_modules, fstab, zfs_datasets,
# time, time_servers, boot, boot_settings, shares, share_clients,
# share_settings, bmc, bmc_lan, bmc_users, and logging. Only present rows
# are taken, the host's with oslvm null, and jails' under jails by name.
#
# Example...
#   my $inventory = $self->_capture_inventory(4);
#   # { skipped => { bmc => 1 }, sysctls => [ { name => 'vm.swappiness', value => '10', persisted => '10' } ], ... }
sub _capture_inventory {
	my ( $self, $id ) = @_;

	my $schema = $self->{schema};
	my $where  = { instance_id => $id, present => 1 };
	# The rows of a source as hash refs of the columns given, jsonb decoded.
	my $rows_of = sub {
		my ( $source, $search, @columns ) = @_;
		my @rows;
		foreach my $row ( $schema->resultset($source)->search($search)->all ) {
			my %columns = $row->get_inflated_columns;
			push( @rows, { map { $_ => $columns{$_} } @columns } );
		}
		return \@rows;
	};
	my %inventory = ( skipped => $self->_inventory_skipped($id)->{types} );

	$inventory{services} = $rows_of->(
		'InvAreaServices',
		{ %{$where}, oslvm => undef },
		qw(name enabled default_enabled rcvar running vars hidden_vars any_vars)
	);
	my @package_columns = qw(name automatic oslvm);
	foreach my $row ( @{ $rows_of->( 'InvAreaPackages', $where, @package_columns ) } ) {
		my $oslvm = delete( $row->{oslvm} );
		if ( !defined($oslvm) ) {
			push( @{ $inventory{packages} }, $row );
		} elsif ( $oslvm =~ m{\Ajail/(.+)\z} ) {
			push( @{ $inventory{jails}{$1}{packages} }, $row );
		}
	}
	foreach my $row ( @{ $rows_of->( 'InvAreaHolds', $where, qw(name oslvm) ) } ) {
		if ( !defined( $row->{oslvm} ) ) {
			push( @{ $inventory{holds} }, $row->{name} );
		} elsif ( $row->{oslvm} =~ m{\Ajail/(.+)\z} ) {
			push( @{ $inventory{jails}{$1}{holds} }, $row->{name} );
		}
	}
	my @fstab_columns = qw(kind mountpoint device fstype options dump pass mounted mounted_from oslvm);
	foreach my $row ( @{ $rows_of->( 'InvAreaFstab', $where, @fstab_columns ) } ) {
		my $oslvm = delete( $row->{oslvm} );
		if ( !defined($oslvm) ) {
			push( @{ $inventory{fstab} }, $row );
		} elsif ( $oslvm =~ m{\Ajail/(.+)\z} ) {
			push( @{ $inventory{jails}{$1}{fstab} }, $row );
		}
	}
	$inventory{sysctls} = $rows_of->( 'InvAreaSysctls', $where, qw(name value persisted) );
	$inventory{kernel_modules}
		= $rows_of->( 'InvAreaKernelModules', $where, qw(name loaded builtin persisted blacklisted) );
	$inventory{zfs_datasets}   = $rows_of->( 'InvAreaZfsDatasets',   $where, qw(name type raw) );
	$inventory{time}           = $rows_of->( 'InvAreaTime',         $where, qw(timezone rtc_local daemon) )->[0];
	$inventory{time_servers}   = $rows_of->( 'InvAreaTimeServers',   $where, qw(name kind configured) );
	$inventory{boot}           = $rows_of->( 'InvAreaBoot',         $where, qw(kernel_params) )->[0];
	$inventory{boot_settings}  = $rows_of->( 'InvAreaBootSettings',  $where, qw(source name value) );
	$inventory{shares}         = $rows_of->( 'InvAreaShares',        $where, qw(protocol name path source raw) );
	$inventory{share_clients}  = $rows_of->( 'InvAreaShareClients',  $where, qw(protocol name client options source) );
	$inventory{share_settings} = $rows_of->( 'InvAreaShareSettings', $where, qw(protocol name value) );
	$inventory{bmc}     = $schema->resultset('InvAreaBmc')->search($where)->count;
	$inventory{bmc_lan} = $rows_of->( 'InvAreaBmcLan', $where, qw(channel ip_source ip netmask gateway vlan_id raw) );
	$inventory{bmc_users}
		= $rows_of->( 'InvAreaBmcUsers', $where, qw(channel user_id name enabled privilege ipmi_messaging) );
	$inventory{logging} = $rows_of->( 'InvAreaLogging', $where, qw(syslog_daemon rotator managed journald) )->[0];

	return \%inventory;
} ## end sub _capture_inventory

# _instance_drift_rows
#
# Works out the cmdb.drift rows of one instance against the vars of its
# CMDB system, each var with drift checks in turn. A var whose inventory
# types the last report skipped gives one unknown row saying so, with
# the agent's error if it sent one, as those rows are left from before.
#
# Args...
#   - id :: The instance ID.
#   - vars :: The vars of its CMDB system.
#   - opts :: Optional hash of only, a array ref of the var names to
#     check, such as [ 'packages' ], all if not given.
#
# Returns a list of hash refs of kind, name, wanted, have, status, and
# why, as cmdb.drift gives them without full_name and system.
#
# Example...
#   my @rows = $self->_instance_drift_rows( 4, $system->vars, only => ['packages'] );
#   # ( { kind => 'package', name => 'curl', wanted => 'latest', have => 'installed 8.9.0', status => 'drift', why => '...' } )
sub _instance_drift_rows {
	my ( $self, $id, $vars, %opts ) = @_;

	my $schema = $self->{schema};
	my %only      = map { $_ => 1 } @{ $opts{only} // [ keys( %{$vars} ) ] };
	my $collected = $self->_inventory_skipped($id);
	my @rows;

	# A services var that is not valid gives one unknown row, as the
	# others below do.
	my $services = $vars->{services};
	my @services_invalid;
	if ( $only{services} && exists( $vars->{services} ) ) {
		@services_invalid = Monitoring::Sneck::DangerNoodle::CMDB::validate_services($services);
	}
	if ( defined( $services_invalid[0] ) ) {
		push(
			@rows,
			{
				kind   => 'service',
				name   => '',
				wanted => '',
				have   => '',
				status => 'unknown',
				why    => 'the services var is not valid, ' . join( ', ', @services_invalid ),
			}
		);
	} elsif ( $only{services}
		&& ref($services) eq 'HASH'
		&& grep { ref( $services->{$_} ) eq 'HASH' } qw(state vars resources jails) )
	{
		my $services_skipped = _skipped_drift_row( $collected, 'service', 'services' );
		push( @rows, $services_skipped )
			if defined($services_skipped)
			&& ( ref( $services->{state} ) eq 'HASH' || ref( $services->{vars} ) eq 'HASH' );
		my @have;
		my $search = { instance_id => $id, oslvm => undef, present => 1 };
		foreach my $row ( $schema->resultset('InvAreaServices')->search($search)->all ) {
			push(
				@have,
				{
					name        => $row->name,
					enabled     => $row->enabled,
					running     => $row->running,
					vars        => $row->vars,
					hidden_vars => $row->hidden_vars,
				}
			);
		} ## end foreach my $row ( $schema->resultset('InvAreaServices'...))
		if ( !defined($services_skipped) && ref( $services->{state} ) eq 'HASH' ) {
			my $drift = Monitoring::Sneck::DangerNoodle::CMDB::service_drift(
				state    => $services->{state},
				services => \@have,
				known    => scalar(@have),
			);
			foreach my $item ( @{$drift} ) {
				push(
					@rows,
					{
						kind   => 'service',
						name   => $item->{service},
						wanted => $item->{wanted},
						have   => _service_have($item),
						status => $item->{status},
						why    => $item->{why},
					}
				);
			} ## end foreach my $item ( @{$drift} )
		} ## end if ( !defined($services_skipped) && ref( $services...))
		if ( !defined($services_skipped) && ref( $services->{vars} ) eq 'HASH' ) {
			my $drift = Monitoring::Sneck::DangerNoodle::CMDB::service_var_drift(
				vars     => $services->{vars},
				services => \@have,
				known    => scalar(@have),
			);
			foreach my $item ( @{$drift} ) {
				my $have = $item->{have} // 'not set';
				if ( $item->{status} eq 'unknown' ) {
					$have = 'unknown';
				}
				push(
					@rows,
					{
						kind   => 'service_var',
						name   => $item->{service} . '|' . $item->{var},
						wanted => $item->{wanted} // 'unset',
						have   => $have,
						status => $item->{status},
						why    => $item->{why},
					}
				);
			} ## end foreach my $item ( @{$drift} )
		} ## end if ( !defined($services_skipped) && ref( $services...))
		my $limits_skipped = _skipped_drift_row( $collected, 'service_resource', 'resource_limits' );
		if ( defined($limits_skipped)
			&& ( ref( $services->{resources} ) eq 'HASH' || ref( $services->{jails} ) eq 'HASH' ) )
		{
			push( @rows, $limits_skipped );
		} elsif ( ref( $services->{resources} ) eq 'HASH' || ref( $services->{jails} ) eq 'HASH' ) {
			my @limits;
			foreach my $row (
				$schema->resultset('InvAreaResourceLimits')->search( { instance_id => $id, present => 1 } )->all )
			{
				push( @limits,
					{ map { $_ => $row->get_column($_) } qw(subject_kind subject resource action amount per) } );
			}
			my $limits_known
				= $schema->resultset('InvAreaResourceLimits')->search( { instance_id => $id } )->count;
			my $drift = Monitoring::Sneck::DangerNoodle::CMDB::resource_drift(
				services => $services,
				limits   => \@limits,
				known    => $limits_known,
			);
			foreach my $item ( @{$drift} ) {
				push(
					@rows,
					{
						kind   => $item->{kind},
						name   => $item->{subject} . '|' . $item->{resource},
						wanted => $item->{wanted} // 'unlimited',
						have   => $item->{status} eq 'unknown' ? 'unknown' : ( $item->{have} // 'unlimited' ),
						status => $item->{status},
						why    => $item->{why},
					}
				);
			} ## end foreach my $item ( @{$drift} )
		} ## end elsif ( ref( $services->{resources} ) eq 'HASH'...)
	} ## end elsif ( $only{services} && ref($services) eq ...)

	# Each of these vars has a method working out its drift rows, the kind
	# of row it gives, the inventory types it is judged on, and the CMDB
	# function checking it. Neighbors are left out of network's, as a host
	# not running LLDP skips them.
	foreach my $entry (
		[ 'packages', '_package_drift_rows', 'package',    [qw(packages holds)],         'validate_packages' ],
		[ 'users',    '_user_drift_rows',    'user',       [qw(users groups)],           'validate_users' ],
		[ 'kernel',   '_kernel_drift_rows',  'sysctl',     [qw(sysctls kernel_modules)], 'validate_kernel' ],
		[ 'repos',    '_repo_drift_rows',    'repo',       ['repos'],                    'validate_repos' ],
		[ 'mounts',   '_mount_drift_rows',   'mount',      ['fstab'],                    'validate_mounts' ],
		[ 'zfs',      '_zfs_drift_rows',     'zfs',        ['zfs_datasets'],             'validate_zfs' ],
		[ 'boot',     '_boot_drift_rows',    'boot_param', [qw(boot boot_settings)],     'validate_boot' ],
		[
			'shares',       '_shares_drift_rows',
			'share_client', [qw(shares share_clients share_settings)],
			'validate_shares'
		],
		[ 'bmc',     '_bmc_drift_rows',     'bmc_user',       [qw(bmc bmc_lan bmc_users)], 'validate_bmc' ],
		[ 'logging', '_logging_drift_rows', 'logging_remote', ['logging'],                 'validate_logging' ],
		[
			'dhcp_server', '_dhcp_server_drift_rows',
			'dhcp_scope',  [qw(dhcp_scopes dhcp_reservations)],
			'validate_dhcp_server'
		],
		[ 'locale', '_locale_drift_rows', 'locale_default', ['locale'], 'validate_locale' ],
		[
			'network',           '_network_drift_rows',
			'network_interface', [qw(network_interfaces ip_addresses routes link_settings)],
			'validate_network'
		],
		[ 'cabling', '_cabling_drift_rows', 'network_cabling', ['network_neighbors'], 'validate_cabling' ],
		# its sections, so what was skipped, are only known from the var,
		# and _area_drift_rows checks it as it goes
		[ 'areas', '_area_drift_rows', 'area_field', [], undef ],
		)
	{
		my ( $var_name, $method, $kind, $types, $validator ) = @{$entry};
		next if !exists( $vars->{$var_name} ) || !$only{$var_name};
		my $skipped = _skipped_drift_row( $collected, $kind, @{$types} );
		if ( defined($skipped) ) {
			push( @rows, $skipped );
			next;
		}
		my @invalid;
		if ( defined($validator) ) {
			@invalid = Monitoring::Sneck::DangerNoodle::CMDB->can($validator)->( $vars->{$var_name} );
		}
		# The logging var is checked against the services var too, as time is.
		if ( $var_name eq 'logging' ) {
			my $conflict = Monitoring::Sneck::DangerNoodle::CMDB::logging_conflict($vars);
			push( @invalid, $conflict ) if defined($conflict);
		}
		if ( defined( $invalid[0] ) ) {
			push(
				@rows,
				{
					kind   => $kind,
					name   => '',
					wanted => '',
					have   => '',
					status => 'unknown',
					why    => 'the ' . $var_name . ' var is not valid, ' . join( ', ', @invalid ),
				}
			);
			next;
		}
		foreach my $drift_row ( $self->$method( $id, $vars->{$var_name} ) ) {
			my %row;
			foreach my $key ( keys( %{$drift_row} ) ) {
				$row{$key} = $drift_row->{$key};
			}
			push( @rows, \%row );
		}
	} ## end foreach my $entry ( [ 'packages', '_package_drift_rows'...])

	# The time var is checked against the services var too, so gets them all.
	if ( exists( $vars->{time} ) && $only{time} ) {
		my $skipped = _skipped_drift_row( $collected, 'time_zone', qw(time time_servers) );
		push( @rows, defined($skipped) ? $skipped : $self->_time_drift_rows( $id, $vars ) );
	}

	# The units of areas from other distros, whose drift only their agent
	# can work out, see add_unit_drift in
	# Monitoring::Sneck::DangerNoodle::Agent::Inventory. It only counts if it
	# was worked out from the var the system has now.
	my $reported_units = Monitoring::Sneck::DangerNoodle::Units::reported($schema);
	my $json           = JSON->new->utf8->canonical(1);
	foreach my $unit ( sort( keys( %{$reported_units} ) ) ) {
		next if !$only{$unit} || !exists( $vars->{$unit} );
		my %unknown = ( kind => 'unit:' . $unit, name => $unit, wanted => '', have => '', status => 'unknown' );
		if ( $collected->{types}{unit_drift} ) {
			push( @rows, { %unknown, why => 'the last inventory skipped unit_drift' } );
			next;
		}
		my $entry = $schema->resultset('InvAreaConfigUnits')
			->search( { instance_id => $id, unit => $unit, present => 1 } )->first;
		if ( !defined($entry) ) {
			push( @rows, { %unknown, why => 'its agent does not have the ' . $unit . ' unit' } );
			next;
		}
		if ( defined( $entry->drift_error ) ) {
			push( @rows, { %unknown, why => 'its agent could not plan it, ' . $entry->drift_error } );
			next;
		}
		if ( ( $entry->drift_sha256 // '' ) ne Digest::SHA::sha256_hex( $json->encode( $vars->{$unit} ) ) ) {
			push( @rows,
				{ %unknown, why => 'its agent has not checked the var as it is now, which a cmdb_push hands it' } );
			next;
		}
		my @drift = $schema->resultset('InvAreaUnitDrift')
			->search( { instance_id => $id, unit => $unit, present => 1 }, { order_by => 'item' } )->all;
		if ( !@drift ) {
			push( @rows, { %unknown, status => 'ok', why => undef } );
			next;
		}
		foreach my $drift_row (@drift) {
			push(
				@rows,
				{
					%unknown,
					name   => $drift_row->item // '',
					status => 'drift',
					why    => $drift_row->why // 'its agent would change it to match the var',
				}
			);
		} ## end foreach my $drift_row (@drift)
	} ## end foreach my $unit ( sort( keys( %{$reported_units...})))

	return @rows if !$only{files} || ref( $vars->{files} ) ne 'HASH' || !%{ $vars->{files} };
	my $files_skipped = _skipped_drift_row( $collected, 'file', 'managed_files' );
	if ( defined($files_skipped) ) {
		push( @rows, $files_skipped );
		return @rows;
	}
	my $deploy
		= eval { $self->{files}->build_deploy( vars => $vars, instance => $self->{files}->instance_vars($id) ); };
	if ( !defined($deploy) ) {
		my $error = "$EVAL_ERROR";
		$error =~ s/\s+\z//;
		push(
			@rows,
			{
				kind   => 'file',
				name   => '',
				wanted => '',
				have   => '',
				status => 'unknown',
				why    => 'could not be built, ' . $error
			}
		);
		return @rows;
	} ## end if ( !defined($deploy) )
	my @have;
	foreach my $row ( $schema->resultset('InvAreaManagedFiles')->search( { instance_id => $id, present => 1 } )->all )
	{
		push( @have, _columns_hash( $row, qw(path sha256 mode owner owner_group) ) );
	}
	my $drift = Monitoring::Sneck::DangerNoodle::ManagedFiles::file_drift(
		files      => $deploy->{files},
		dirs       => $deploy->{dirs},
		have       => \@have,
		known      => scalar(@have),
		file_paths => $collected->{file_paths},
	);
	my %by_path;
	foreach my $have_file (@have) {
		$by_path{ $have_file->{path} } = $have_file;
	}
	foreach my $item ( @{$drift} ) {
		my $have = 'missing';
		if ( defined( $by_path{ $item->{path} } ) ) {
			$have = 'present';
		}
		push(
			@rows,
			{
				kind   => 'file',
				name   => $item->{path},
				wanted => $item->{wanted},
				have   => $have,
				status => $item->{status},
				why    => $item->{why},
			}
		);
	} ## end foreach my $item ( @{$drift} )

	return @rows;
} ## end sub _instance_drift_rows

# _inventory_skipped
#
# Loads what a instance's last inventory report skipped, and the errors
# its agent gave for them.
#
# Args...
#   - id :: The instance ID.
#
# Returns a hash ref of types, a hash ref of the skipped inventory types
# to 1, errors, a hash ref of section to the agent's message, from
# raw.errors of the system inventory, both empty if it has none, and
# settings, the inventory hash of its agent_settings, and file_paths, its
# agent's file_paths, each undef if the agent has not said.
#
# Example...
#   my $collected = $self->_inventory_skipped(4);
#   # { types => { bmc => 1 }, errors => {}, settings => { bmc => 0, ... }, file_paths => ['/etc/motd'] }
sub _inventory_skipped {
	my ( $self, $id ) = @_;

	my $agent
		= $self->{schema}->resultset('InvAreaAgentSettings')
		->search( { instance_id => $id, present => 1 }, { columns => [qw(id inventory file_paths)] } )
		->first;
	my %agent = (
		settings   => defined($agent) && ref( $agent->inventory ) eq 'HASH'   ? $agent->inventory  : undef,
		file_paths => defined($agent) && ref( $agent->file_paths ) eq 'ARRAY' ? $agent->file_paths : undef,
	);
	my $row = $self->{schema}->resultset('InvAreaSystem')->find( { instance_id => $id } );
	return { types => {}, errors => {}, %agent } if !defined($row);
	my $raw = ref( $row->raw ) eq 'HASH' ? $row->raw : {};

	return {
		types  => { map { $_ => 1 } @{ ref( $row->skipped ) eq 'ARRAY' ? $row->skipped : [] } },
		errors => ref( $raw->{errors} ) eq 'HASH' ? $raw->{errors} : {},
		%agent,
	};
} ## end sub _inventory_skipped

# _skipped_drift_row
#
# Makes the one unknown drift row of a var whose inventory types the last
# report skipped.
#
# Args...
#   - collected :: The hash ref from _inventory_skipped.
#   - kind :: The kind of drift row, such as 'package'.
#   - types :: The inventory types the var is judged on.
#
# Returns the row, or undef if none of the types were skipped. One
# skipped without a error says so if the agent says it leaves it out:
# the path of its section, or one it is in, is in the agent's
# inventory_skip, or for a type of what is inside OSLVMs, is not in its
# inventory_oslvms. As does managed_files for a agent with no file_paths.
#
# Example...
#   _skipped_drift_row( { types => { bmc => 1 }, errors => { bmc => 'ipmitool not found' } }, 'bmc_user', qw(bmc bmc_users) );
#   # { kind => 'bmc_user', name => '', wanted => '', have => '', status => 'unknown',
#   #   why => 'the last inventory skipped bmc, ipmitool not found' }
#   _skipped_drift_row( { types => { bmc => 1 }, errors => {}, settings => { skip => ['bmc'] } }, 'bmc_user', 'bmc' );
#   # { ..., why => 'the last inventory skipped bmc, as bmc is in inventory_skip on the agent' }
sub _skipped_drift_row {
	my ( $collected, $kind, @types ) = @_;

	my @skipped = grep { $collected->{types}{$_} } @types;
	return undef if !@skipped;
	my @errors = grep { defined($_) && $_ ne '' } map { $collected->{errors}{$_} } @skipped;

	my %off;
	my $settings = $collected->{settings};
	foreach my $type (@skipped) {
		next if defined( $collected->{errors}{$type} ) && $collected->{errors}{$type} ne '';
		if ( $type eq 'managed_files' && ref( $collected->{file_paths} ) eq 'ARRAY' && !@{ $collected->{file_paths} } )
		{
			$off{'as the agent has no file_paths'} = 1;
			next;
		}
		my $definition = $Monitoring::Sneck::DangerNoodle::Inventory::TYPES{$type} // {};
		my $path       = $definition->{path};
		next if !defined($path) || ref($settings) ne 'HASH';
		my ($left_out) = grep { defined($_) && System::InvAndConf::Area::skipped( [$_], $path ) }
			@{ ref( $settings->{skip} ) eq 'ARRAY' ? $settings->{skip} : [] };
		if ( defined($left_out) ) {
			$off{ 'as ' . $left_out . ' is in inventory_skip on the agent' } = 1;
			next;
		}
		next if !$definition->{oslvm} || ref( $settings->{oslvms} ) ne 'ARRAY';
		next if System::InvAndConf::Area::wanted( $settings->{oslvms}, $path );
		$off{ 'as ' . $path . ' is not in inventory_oslvms on the agent' } = 1;
	} ## end foreach my $type (@skipped)
	push( @errors, sort( keys(%off) ) );

	return {
		kind   => $kind,
		name   => '',
		wanted => '',
		have   => '',
		status => 'unknown',
		why    => join( ', ', 'the last inventory skipped ' . join( ', ', @skipped ), @errors ),
	};
} ## end sub _skipped_drift_row

# _package_drift_rows
#
# Works out the package rows of cmdb.drift for one instance, the host's
# packages and those of each jail its packages var names, against the
# packages, holds, interpreters, and language modules in its inventory,
# with names mapped by its distro, see
# Monitoring::Sneck::DangerNoodle::CMDB::package_drift.
#
# Args...
#   - id :: The instance ID.
#   - packages :: The packages var of its CMDB system.
#
# Returns a list of hash refs of kind, package, name, the package, or for
# a jail, jail/NAME|package, wanted, have, status, and why.
# _instance_drift_rows checks the var first.
#
# Example...
#   my @rows = $self->_package_drift_rows( 4, { state => { curl => 'latest' } } );
#   # ( { kind => 'package', name => 'curl', wanted => 'latest', have => 'installed 8.9.0',
#   #     status => 'drift', why => 'update to 8.9.1 pending' } )
sub _package_drift_rows {
	my ( $self, $id, $packages ) = @_;

	# The host is '', jails jail/NAME, as their oslvm in the inventory,
	# each with its state, versions, mapping, and manual. A jail's mapping
	# is on top of the host's.
	my %configs = (
		'' => {
			state    => $packages->{state} // {},
			versions => $packages->{versions},
			mapping  => $packages->{mapping},
			manual   => $packages->{manual},
		}
	);
	foreach my $jail ( keys( %{ $packages->{jails} // {} } ) ) {
		my $entry = $packages->{jails}{$jail};
		$configs{ 'jail/' . $jail } = {
			state    => $entry->{state} // {},
			versions => $entry->{versions},
			mapping  => { %{ $packages->{mapping} // {} }, %{ $entry->{mapping} // {} } },
			manual   => $entry->{manual},
		};
	}

	my $schema = $self->{schema};
	# The mapping keys, by the host's distro, jails being FreeBSD's.
	my $system
		= $schema->resultset('InvAreaSystem')
		->search( { instance_id => $id }, { columns => [qw(distro distro_version distro_like)] } )
		->first;
	my @host_keys;
	if ( defined($system) ) {
		@host_keys
			= Monitoring::Sneck::DangerNoodle::CMDB::mapping_keys( $system->distro, $system->distro_version,
				$system->distro_like );
	}
	my $skipped = $self->_inventory_skipped($id)->{types};
	my @rows;
	foreach my $oslvm ( sort( keys(%configs) ) ) {
		my $config = $configs{$oslvm};
		next if !%{ $config->{state} } && ( $config->{manual} // 'ignore' ) eq 'ignore';
		my $where  = { instance_id => $id, present => 1, oslvm => undef };
		my $prefix = '';
		if ( $oslvm ne '' ) {
			$where->{oslvm} = $oslvm;
			$prefix = $oslvm . '|';
		}
		my @installed;
		foreach my $row ( $schema->resultset('InvAreaPackages')->search($where)->all ) {
			push( @installed, _columns_hash( $row, qw(name version update_version language language_version module) ) );
		}
		my @held = map { $_->name } $schema->resultset('InvAreaHolds')->search($where)->all;
		my @interpreters
			= map { _columns_hash( $_, qw(name language language_version version) ) }
			$schema->resultset('InvAreaInterpreters')->search($where)->all;
		my @modules
			= map { _columns_hash( $_, qw(language language_version module version source) ) }
			$schema->resultset('InvAreaLanguageModules')->search($where)->all;
		my $drift = Monitoring::Sneck::DangerNoodle::CMDB::package_drift(
			state           => $config->{state},
			versions        => $config->{versions},
			mapping         => $config->{mapping},
			manual          => $config->{manual},
			keys            => \@host_keys,
			packages        => \@installed,
			holds           => \@held,
			interpreters    => \@interpreters,
			modules         => \@modules,
			modules_skipped => $skipped->{ $oslvm eq '' ? 'language_modules' : 'oslvm_language_modules' },
			known           => scalar(@installed),
		);
		foreach my $item ( @{$drift} ) {
			push(
				@rows,
				{
					kind   => 'package',
					name   => $prefix . $item->{package},
					wanted => $item->{wanted},
					have   => $item->{have},
					status => $item->{status},
					why    => $item->{why},
				}
			);
		} ## end foreach my $item ( @{$drift} )
	} ## end foreach my $oslvm ( sort( keys(%configs) ) )

	return @rows;
} ## end sub _package_drift_rows

# _mount_drift_rows
#
# Works out the mount and swap rows of cmdb.drift for one instance, the
# host's and those of each jail its mounts var names, against the fstab
# entries in its inventory.
#
# Args...
#   - id :: The instance ID.
#   - mounts :: The mounts var of its CMDB system.
#
# Returns a list of hash refs of kind, mount or swap, name, the mount
# point or device, for a jail jail/NAME|PATH, wanted, have, status, and
# why. _instance_drift_rows checks the var first.
#
# Example...
#   my @rows = $self->_mount_drift_rows( 4, { mounts => { '/srv/nfs' => { device => 'nas:/srv', fstype => 'nfs' } } } );
sub _mount_drift_rows {
	my ( $self, $id, $mounts ) = @_;

	# The host is '', jails jail/NAME, as their oslvm in the inventory.
	my %wanted = ( '' => [ $mounts->{mounts} // {}, $mounts->{swap} // {} ] );
	foreach my $jail ( keys( %{ $mounts->{jails} // {} } ) ) {
		$wanted{ 'jail/' . $jail } = [ $mounts->{jails}{$jail}{mounts} // {}, {} ];
	}

	my @rows;
	foreach my $oslvm ( sort( keys(%wanted) ) ) {
		my ( $want_mounts, $want_swap ) = @{ $wanted{$oslvm} };
		if ( !%{$want_mounts} && !%{$want_swap} ) {
			next;
		}
		my $where  = { instance_id => $id, present => 1, oslvm => undef };
		my $prefix = '';
		if ( $oslvm ne '' ) {
			$where->{oslvm} = $oslvm;
			$prefix = $oslvm . '|';
		}
		my @have;
		foreach my $row ( $self->{schema}->resultset('InvAreaFstab')->search($where)->all ) {
			push( @have, _columns_hash( $row, qw(kind mountpoint device fstype options mounted mounted_from) ) );
		}
		my $drift = Monitoring::Sneck::DangerNoodle::CMDB::mount_drift(
			mounts => $want_mounts,
			swap   => $want_swap,
			have   => \@have,
			known  => scalar(@have),
		);
		foreach my $item ( @{$drift} ) {
			my %row = %{$item};
			$row{name} = $prefix . $item->{name};
			push( @rows, \%row );
		}
	} ## end foreach my $oslvm ( sort( keys(%wanted) ) )

	return @rows;
} ## end sub _mount_drift_rows

# _zfs_drift_rows
#
# Works out the ZFS rows of cmdb.drift for one instance, against the
# datasets in its inventory.
#
# Args...
#   - id :: The instance ID.
#   - zfs :: The zfs var of its CMDB system.
#
# Returns a list of hash refs of kind, zfs, name, the dataset, or for a
# property DATASET PROPERTY, wanted, have, status, and why.
# _instance_drift_rows checks the var first.
#
# Example...
#   my @rows = $self->_zfs_drift_rows( 4, { datasets => { 'zroot/srv' => {} } } );
sub _zfs_drift_rows {
	my ( $self, $id, $zfs ) = @_;

	return () if !%{ $zfs->{datasets} // {} };

	my @have;
	foreach my $row (
		$self->{schema}->resultset('InvAreaZfsDatasets')->search( { instance_id => $id, present => 1 } )->all )
	{
		push( @have, { name => $row->name, type => $row->type, raw => $row->raw } );
	}
	my $drift = Monitoring::Sneck::DangerNoodle::CMDB::zfs_drift(
		datasets => $zfs->{datasets},
		have     => \@have,
		known    => scalar(@have),
	);

	my @rows;
	foreach my $item ( @{$drift} ) {
		my %row = ( kind => 'zfs' );
		foreach my $key ( keys( %{$item} ) ) {
			$row{$key} = $item->{$key};
		}
		push( @rows, \%row );
	}

	return @rows;
} ## end sub _zfs_drift_rows

# _repo_drift_rows
#
# Works out the repo rows of cmdb.drift for one instance, the host's
# repos and those of each jail its repos var names, against the repos in
# its inventory.
#
# Args...
#   - id :: The instance ID.
#   - repos :: The repos var of its CMDB system.
#
# Returns a list of hash refs of kind, repo, name, the repo, or for a
# jail, jail/NAME|repo, wanted, have, status, and why.
# _instance_drift_rows checks the var first.
#
# Example...
#   my @rows = $self->_repo_drift_rows( 4, { repos => { epel => { state => 'disabled' } } } );
#   # ( { kind => 'repo', name => 'epel', wanted => 'disabled', have => 'enabled https://...',
#   #     status => 'drift', why => 'enabled' } )
sub _repo_drift_rows {
	my ( $self, $id, $repos ) = @_;

	# The host is '', jails jail/NAME, as their oslvm in the inventory.
	my %wanted = ( '' => $repos->{repos} // {} );
	foreach my $jail ( keys( %{ $repos->{jails} // {} } ) ) {
		$wanted{ 'jail/' . $jail } = $repos->{jails}{$jail}{repos} // {};
	}

	my @rows;
	foreach my $oslvm ( sort( keys(%wanted) ) ) {
		next if !%{ $wanted{$oslvm} };
		my $where  = { instance_id => $id, present => 1, oslvm => undef };
		my $prefix = '';
		if ( $oslvm ne '' ) {
			$where->{oslvm} = $oslvm;
			$prefix = $oslvm . '|';
		}
		my @have;
		foreach my $row ( $self->{schema}->resultset('InvAreaRepos')->search($where)->all ) {
			push( @have, _columns_hash( $row, qw(name url enabled managed) ) );
		}
		my $drift = Monitoring::Sneck::DangerNoodle::CMDB::repo_drift(
			repos => $wanted{$oslvm},
			have  => \@have,
			known => scalar(@have),
		);
		foreach my $item ( @{$drift} ) {
			push(
				@rows,
				{
					kind   => 'repo',
					name   => $prefix . $item->{repo},
					wanted => $item->{wanted},
					have   => $item->{have},
					status => $item->{status},
					why    => $item->{why},
				}
			);
		} ## end foreach my $item ( @{$drift} )
	} ## end foreach my $oslvm ( sort( keys(%wanted) ) )

	return @rows;
} ## end sub _repo_drift_rows

# _user_drift_rows
#
# Works out the group and user rows of cmdb.drift for one instance, the
# host's and those of each jail its users var names, against the users
# and groups in its inventory.
#
# Args...
#   - id :: The instance ID.
#   - users :: The users var of its CMDB system.
#
# Returns a list of hash refs of kind, group or user, name, for a jail
# jail/NAME|name, wanted, have, status, and why.
# _instance_drift_rows checks the var first.
#
# Example...
#   my @rows = $self->_user_drift_rows( 4, { users => { jdoe => { shell => '/bin/sh' } } } );
#   # ( { kind => 'user', name => 'jdoe', wanted => 'present', have => 'present, uid 2001',
#   #     status => 'drift', why => 'shell is /bin/bash' } )
sub _user_drift_rows {
	my ( $self, $id, $users ) = @_;

	# The host is '', jails jail/NAME, as their oslvm in the inventory.
	my %targets = ( '' => { groups => $users->{groups}, users => $users->{users} } );
	foreach my $jail ( keys( %{ $users->{jails} // {} } ) ) {
		$targets{ 'jail/' . $jail } = $users->{jails}{$jail};
	}

	my $schema = $self->{schema};
	my @rows;
	foreach my $oslvm ( sort( keys(%targets) ) ) {
		my $target       = $targets{$oslvm};
		my $wants_groups = ( defined( $target->{groups} ) && %{ $target->{groups} } ) ? 1 : 0;
		my $wants_users = ( defined( $target->{users} ) && %{ $target->{users} } ) ? 1 : 0;
		next if !$wants_groups && !$wants_users;
		my $where  = { instance_id => $id, present => 1, oslvm => undef };
		my $prefix = '';
		if ( $oslvm ne '' ) {
			$where->{oslvm} = $oslvm;
			$prefix = $oslvm . '|';
		}
		my @have_users;
		foreach my $row ( $schema->resultset('InvAreaUsers')->search($where)->all ) {
			push(
				@have_users,
				_columns_hash(
					$row,
					qw(name uid primary_group groups home shell comment login_class expire locked password_set ssh_keys)
				)
			);
		}
		my @have_groups;
		foreach my $group_row ( $schema->resultset('InvAreaGroups')->search($where)->all ) {
			push(
				@have_groups,
				{
					name => $group_row->name,
					gid  => $group_row->gid,
				}
			);
		}
		my $drift = Monitoring::Sneck::DangerNoodle::CMDB::user_drift(
			target => $target,
			users  => \@have_users,
			groups => \@have_groups,
			known  => scalar(@have_users),
		);
		foreach my $item ( @{$drift} ) {
			push(
				@rows,
				{
					kind   => $item->{kind},
					name   => $prefix . $item->{name},
					wanted => $item->{wanted},
					have   => $item->{have},
					status => $item->{status},
					why    => $item->{why},
				}
			);
		} ## end foreach my $item ( @{$drift} )
	} ## end foreach my $oslvm ( sort( keys(%targets) ) )

	return @rows;
} ## end sub _user_drift_rows

# _kernel_drift_rows
#
# Works out the sysctl and module rows of cmdb.drift for one instance,
# against the sysctls and kernel modules in its inventory.
#
# Args...
#   - id :: The instance ID.
#   - kernel :: The kernel var of its CMDB system.
#
# Returns a list of hash refs of kind, sysctl or module, name, wanted,
# have, status, and why. _instance_drift_rows checks the var first.
#
# Example...
#   my @rows = $self->_kernel_drift_rows( 4, { sysctl => { set => { 'vm.swappiness' => 10 } } } );
#   # ( { kind => 'sysctl', name => 'vm.swappiness', wanted => '10', have => '60', status => 'drift',
#   #     why => 'is 60' } )
sub _kernel_drift_rows {
	my ( $self, $id, $kernel ) = @_;

	my $schema = $self->{schema};
	my $where  = { instance_id => $id, present => 1 };
	my @sysctls;
	foreach my $sysctl_row ( $schema->resultset('InvAreaSysctls')->search($where)->all ) {
		push(
			@sysctls,
			{
				name      => $sysctl_row->name,
				value     => $sysctl_row->value,
				persisted => $sysctl_row->persisted,
			}
		);
	} ## end foreach my $sysctl_row ( $schema->resultset('InvAreaSysctls'...))
	my @modules;
	foreach my $row ( $schema->resultset('InvAreaKernelModules')->search($where)->all ) {
		push( @modules, _columns_hash( $row, qw(name loaded builtin persisted blacklisted) ) );
	}
	my $drift = Monitoring::Sneck::DangerNoodle::CMDB::kernel_drift(
		kernel  => $kernel,
		sysctls => \@sysctls,
		modules => \@modules,
		known   => scalar(@modules),
	);

	my @rows;
	foreach my $item ( @{$drift} ) {
		push(
			@rows,
			{
				kind   => $item->{kind},
				name   => $item->{name},
				wanted => $item->{wanted},
				have   => $item->{have},
				status => $item->{status},
				why    => $item->{why},
			}
		);
	} ## end foreach my $item ( @{$drift} )

	return @rows;
} ## end sub _kernel_drift_rows

# _network_drift_rows
#
# Works out the network rows of cmdb.drift for one instance, against
# the interfaces, addresses, routes, and link settings in its inventory.
#
# Args...
#   - id :: The instance ID.
#   - network :: The network var of its CMDB system.
#
# Returns a list of hash refs of kind, network_interface,
# network_route, network_lldp, or network_vlan, name, wanted, have,
# status, and why, as Monitoring::Sneck::DangerNoodle::CMDB::network_drift
# and vlan_drift give them. _instance_drift_rows checks the var first.
#
# Example...
#   my @rows = $self->_network_drift_rows( 4, { interfaces => { eth2 => { dhcp => 1 } } } );
sub _network_drift_rows {
	my ( $self, $id, $network ) = @_;

	my $schema     = $self->{schema};
	my $where      = { instance_id => $id, present => 1 };
	my @interfaces = map { _columns_hash( $_, qw(name kind mtu members mode parent vlan_id stp description arp) ) }
		$schema->resultset('InvAreaNetworkInterfaces')->search($where)->all;
	my @addresses = map { _columns_hash( $_, qw(interface address prefix_length) ) }
		$schema->resultset('InvAreaIpAddresses')->search($where)->all;
	my @routes = map { _columns_hash( $_, qw(destination gateway interface family kind) ) }
		$schema->resultset('InvAreaRoutes')->search($where)->all;
	my @link_settings = map { _columns_hash( $_, qw(interface group name value) ) }
		$schema->resultset('InvAreaLinkSettings')->search($where)->all;
	my $known = $schema->resultset('InvAreaNetworkInterfaces')->search( { instance_id => $id } )->count;

	return (
		@{
			Monitoring::Sneck::DangerNoodle::CMDB::network_drift(
				network       => $network,
				interfaces    => \@interfaces,
				addresses     => \@addresses,
				routes        => \@routes,
				link_settings => \@link_settings,
				known         => $known,
			)
		},
		@{
			Monitoring::Sneck::DangerNoodle::CMDB::vlan_drift(
				network         => $network,
				interfaces      => \@interfaces,
				neighbors       => $self->_drift_neighbors($id),
				firmware_agents => Monitoring::Sneck::DangerNoodle::CMDB::firmware_lldp_agents( \@link_settings ),
			)
		}
	);
} ## end sub _network_drift_rows

# _cabling_drift_rows
#
# Works out the drift rows of a cabling var, see
# Monitoring::Sneck::DangerNoodle::CMDB::cabling_drift.
#
# Args...
#   - id :: The instance ID.
#   - cabling :: The var.
#
# Returns a list of drift rows. _instance_drift_rows checks the var first.
#
# Example...
#   my @rows = $self->_cabling_drift_rows( 4, { eth0 => { switch => 'core-sw1' } } );
sub _cabling_drift_rows {
	my ( $self, $id, $cabling ) = @_;

	return @{
		Monitoring::Sneck::DangerNoodle::CMDB::cabling_drift(
			cabling         => $cabling,
			neighbors       => $self->_drift_neighbors($id),
			firmware_agents => $self->_firmware_lldp_agents($id),
		)
	};
} ## end sub _cabling_drift_rows

# _area_drift_rows
#
# Works out the drift rows of a areas var, the fields of rows of area
# sections from other distros a instance should have, a hash of sections
# to hash refs of row keys, the key fields' values joined by |, to hash
# refs of fields to values. Works for any section, with a table of its own
# or not. Values are compared as text, true and false as 1 and 0, and a
# list as its items sorted and joined by commas, as a list field holds it.
#
# Args...
#   - id :: The instance ID.
#   - areas :: The var.
#
# Returns a list of hash refs of kind, area_field, name, the section, row
# key, and field, wanted, have, status, ok, drift for a value that
# differs or a row not there, or unknown, and why.
#
# Example...
#   $self->_area_drift_rows( 4, { poudriere_jails => { builder => { version => '14.1-RELEASE' } } } );
#   # ( { kind => 'area_field', name => 'poudriere_jails builder version', wanted => '14.1-RELEASE',
#   #     have => '14.1-RELEASE', status => 'ok', why => '' } )
sub _area_drift_rows {
	my ( $self, $id, $areas ) = @_;

	my $unknown = sub {
		my ( $name, $why ) = @_;
		return { kind => 'area_field', name => $name, wanted => '', have => '', status => 'unknown', why => $why };
	};
	return $unknown->( '', 'the areas var is not a hash of area sections to rows' ) if ref($areas) ne 'HASH';
	my $as_text = sub {
		my ($value) = @_;
		return undef                            if !defined($value);
		return $value ? 1 : 0                   if JSON::is_bool($value);
		return join( ',', sort( @{$value} ) ) if ref($value) eq 'ARRAY';
		return "$value";
	};

	my $collected = $self->_inventory_skipped($id);
	my @rows;
	foreach my $section ( sort( keys( %{$areas} ) ) ) {
		my $wanted_rows = $areas->{$section};
		my $typed       = $Monitoring::Sneck::DangerNoodle::Inventory::TYPES{$section};
		if ( !( $typed && $typed->{area} ) && !Monitoring::Sneck::DangerNoodle::Inventory::is_area_section($section) ) {
			push( @rows, $unknown->( $section, $section . ' is not a area section' ) );
			next;
		}
		if ( ref($wanted_rows) ne 'HASH' ) {
			push( @rows, $unknown->( $section, 'not a hash of row keys to fields' ) );
			next;
		}
		my $skipped = _skipped_drift_row( $collected, 'area_field', $section );
		if ( defined($skipped) ) {
			push( @rows, { %{$skipped}, name => $section } );
			next;
		}

		# the fields of each present row by key, without the section, so
		# nginx for services|nginx and jail/www|nginx for jail/www|services|nginx
		my %have;
		if ( $typed && $typed->{area} ) {
			foreach my $row ( $self->{schema}->resultset( $typed->{source} )->search( { instance_id => $id, present => 1 } )->all ) {
				( my $row_key = $row->key ) =~ s/(\A|\|)\Q$section\E\|/$1/;
				$have{$row_key} = { $row->get_columns };
			}
		} else {
			foreach my $row ( $self->{schema}->resultset('InventoryAreaRow')
				->search( { instance_id => $id, section => $section, present => 1 } )->all )
			{
				( my $row_key = $row->key ) =~ s/(\A|\|)\Q$section\E\|/$1/;
				$have{$row_key} = $row->get_inflated_column('data');
			}
		} ## end else [ if ( $typed && $typed->{area} ) ]

		foreach my $row_key ( sort( keys( %{$wanted_rows} ) ) ) {
			my $fields = $wanted_rows->{$row_key};
			if ( ref($fields) ne 'HASH' ) {
				push( @rows, $unknown->( $section . ' ' . $row_key, 'not a hash of fields to values' ) );
				next;
			}
			my $have_row = $have{$row_key};
			foreach my $field ( sort( keys( %{$fields} ) ) ) {
				my $wanted = $as_text->( $fields->{$field} ) // '';
				my $have   = defined($have_row) ? $as_text->( $have_row->{$field} ) : undef;
				my ( $status, $why ) = ( 'ok', '' );
				if ( !defined($have_row) ) {
					( $status, $why ) = ( 'drift', 'no such row' );
				} elsif ( ( $have // '' ) ne $wanted ) {
					( $status, $why ) = ( 'drift', defined($have) ? 'differs' : 'not set' );
				}
				push(
					@rows,
					{
						kind   => 'area_field',
						name   => join( ' ', $section, $row_key, $field ),
						wanted => $wanted,
						have   => $have // '',
						status => $status,
						why    => $why,
					}
				);
			} ## end foreach my $field ( sort( keys( %{$fields} ) ) )
		} ## end foreach my $row_key ( sort( keys( %{$wanted_rows} ) ) )
	} ## end foreach my $section ( sort( keys( %{$areas} ) ) )

	return @rows;
} ## end sub _area_drift_rows

# _firmware_lldp_agents
#
# Finds a instance's interfaces whose firmware LLDP agent runs, see
# Monitoring::Sneck::DangerNoodle::CMDB::firmware_lldp_agents.
#
# Args...
#   - id :: The instance ID.
#
# Returns a hash ref of those interfaces to the private flag saying so.
#
# Example...
#   my $agents = $self->_firmware_lldp_agents(4);    # { eth0 => 'disable-fw-lldp' }
sub _firmware_lldp_agents {
	my ( $self, $id ) = @_;

	my @settings
		= map { _columns_hash( $_, qw(interface group name value) ) }
		$self->{schema}->resultset('InvAreaLinkSettings')
		->search( { instance_id => $id, present => 1, group => 'priv_flag' } )
		->all;

	return Monitoring::Sneck::DangerNoodle::CMDB::firmware_lldp_agents( \@settings );
} ## end sub _firmware_lldp_agents

# _drift_neighbors
#
# Loads a instance's present neighbors for the drift checks.
#
# Args...
#   - id :: The instance ID.
#
# Returns a array ref of hash refs of interface, system_name,
# chassis_id, port_id, port_description, vlan_id, and vlans, a array ref
# of the VLAN IDs from raw.vlans.
#
# Example...
#   my $neighbors = $self->_drift_neighbors(4);
#   # [ { interface => 'eth0', system_name => 'core-sw1', port_id => 'Ethernet12', vlan_id => 20, vlans => [ 20, 100 ] } ]
sub _drift_neighbors {
	my ( $self, $id ) = @_;

	my @neighbors;
	my $rows = $self->{schema}->resultset('InvAreaNetworkNeighbors')->search( { instance_id => $id, present => 1 } );
	while ( my $row = $rows->next ) {
		my %neighbor
			= %{ _columns_hash( $row, qw(interface system_name chassis_id port_id port_description vlan_id) ) };
		my $vlans = ( ref( $row->raw ) eq 'HASH' ? $row->raw->{vlans} : undef ) // '';
		$neighbor{vlans} = [ map { $_ + 0 } grep { /\A[0-9]+\z/ } split( /,/, $vlans ) ];
		push( @neighbors, \%neighbor );
	}

	return \@neighbors;
} ## end sub _drift_neighbors

# _time_drift_rows
#
# Works out the time rows of cmdb.drift for one instance, against the
# time and time servers in its inventory.
#
# Args...
#   - id :: The instance ID.
#   - vars :: The vars of its CMDB system, for the time var and the
#     services var it may conflict with.
#
# Returns a list of hash refs of kind, time_zone, time_rtc, time_daemon,
# or time_server, name, wanted, have, status, and why. A time var that
# is not valid, or conflicts with the services var, gives one unknown row
# saying why.
#
# Example...
#   my @rows = $self->_time_drift_rows( 4, { time => { timezone => 'UTC' } } );
#   # ( { kind => 'time_zone', name => 'timezone', wanted => 'UTC', have => 'UTC', status => 'ok', why => undef } )
sub _time_drift_rows {
	my ( $self, $id, $vars ) = @_;

	my @invalid  = Monitoring::Sneck::DangerNoodle::CMDB::validate_time( $vars->{time} );
	my $conflict = Monitoring::Sneck::DangerNoodle::CMDB::time_conflict($vars);
	push( @invalid, $conflict ) if defined($conflict);
	if ( defined( $invalid[0] ) ) {
		return {
			kind   => 'time_daemon',
			name   => '',
			wanted => '',
			have   => '',
			status => 'unknown',
			why    => 'the time var is not valid, ' . join( ', ', @invalid )
		};
	} ## end if ( defined( $invalid[0] ) )

	my $schema = $self->{schema};
	my $where  = { instance_id => $id, present => 1 };
	my $row    = $schema->resultset('InvAreaTime')->search($where)->first;
	my @servers;
	foreach my $server_row ( $schema->resultset('InvAreaTimeServers')->search($where)->all ) {
		push( @servers, _columns_hash( $server_row, qw(name kind configured) ) );
	}

	return @{
		Monitoring::Sneck::DangerNoodle::CMDB::time_drift(
			time    => $vars->{time},
			have    => ( defined($row) ? _columns_hash( $row, qw(timezone rtc_local daemon others) ) : undef ),
			servers => \@servers,
		)
	};
} ## end sub _time_drift_rows

# _shares_drift_rows
#
# Works out the shares rows of cmdb.drift for one instance, against the
# shares, share clients, and share settings in its inventory.
#
# Args...
#   - id :: The instance ID.
#   - shares :: The shares var of its CMDB system.
#
# Returns a list of hash refs of kind, share_client, share_nfs,
# share_smb, or share_smb_global, name, wanted, have, status, and why.
# Each is unknown if the instance has sent no inventory.
# _instance_drift_rows checks the var first.
#
# Example...
#   my @rows = $self->_shares_drift_rows( 4, { nfs => { '/srv' => { clients => { '*' => ['ro'] } } } } );
#   # ( { kind => 'share_client', name => '/srv *', wanted => 'ro', status => 'ok', ... } )
sub _shares_drift_rows {
	my ( $self, $id, $shares ) = @_;

	my $schema = $self->{schema};
	my $where  = { instance_id => $id, present => 1 };
	my @items;
	foreach my $row ( $schema->resultset('InvAreaShares')->search($where)->all ) {
		my $item = _columns_hash( $row, qw(protocol name path source) );
		$item->{raw} = $row->raw;
		push( @items, $item );
	}
	my @clients;
	foreach my $row ( $schema->resultset('InvAreaShareClients')->search($where)->all ) {
		push( @clients, _columns_hash( $row, qw(protocol name client options source) ) );
	}
	my @settings;
	foreach my $row ( $schema->resultset('InvAreaShareSettings')->search($where)->all ) {
		push( @settings, _columns_hash( $row, qw(protocol name value) ) );
	}
	my $known = $schema->resultset('InvAreaSystem')->search( { instance_id => $id } )->count;

	return @{
		Monitoring::Sneck::DangerNoodle::CMDB::shares_drift(
			shares   => $shares,
			items    => \@items,
			clients  => \@clients,
			settings => \@settings,
			known    => $known,
		)
	};
} ## end sub _shares_drift_rows

# _boot_drift_rows
#
# Works out the boot rows of cmdb.drift for one instance, against the
# boot settings and kernel params in its inventory.
#
# Args...
#   - id :: The instance ID.
#   - boot :: The boot var of its CMDB system.
#
# Returns a list of hash refs of kind, boot_param, boot_grub,
# boot_systemd_boot, or boot_loader, name, wanted, have, status, and why.
# _instance_drift_rows checks the var first.
#
# Example...
#   my @rows = $self->_boot_drift_rows( 4, { kernel_params => { flags => ['quiet'] } } );
#   # ( { kind => 'boot_param', name => 'quiet', wanted => 'quiet', status => 'pending', ... } )
sub _boot_drift_rows {
	my ( $self, $id, $boot ) = @_;

	my $schema = $self->{schema};
	my $where  = { instance_id => $id, present => 1 };
	my @settings;
	foreach my $row ( $schema->resultset('InvAreaBootSettings')->search($where)->all ) {
		push( @settings, _columns_hash( $row, qw(source name value) ) );
	}
	my $boot_row = $schema->resultset('InvAreaBoot')->search($where)->first;

	return @{
		Monitoring::Sneck::DangerNoodle::CMDB::boot_drift(
			boot          => $boot,
			settings      => \@settings,
			kernel_params => ( defined($boot_row) ? $boot_row->kernel_params : undef ),
			known         => ( defined($boot_row) ? 1                        : 0 ),
		)
	};
} ## end sub _boot_drift_rows

# _bmc_drift_rows
#
# Works out the BMC rows of cmdb.drift for one instance, against the BMC
# LAN channels and users in its inventory.
#
# Args...
#   - id :: The instance ID.
#   - bmc :: The bmc var of its CMDB system.
#
# Returns a list of hash refs of kind, bmc_user, bmc_anonymous,
# bmc_cipher_suites, or bmc_lan, name, wanted, have, status, and why.
# _instance_drift_rows checks the var first.
#
# Example...
#   my @rows = $self->_bmc_drift_rows( 4, { anonymous => 'disabled' } );
#   # ( { kind => 'bmc_anonymous', name => 'anonymous', wanted => 'disabled', have => 'disabled', status => 'ok',
#   #     why => undef } )
sub _bmc_drift_rows {
	my ( $self, $id, $bmc ) = @_;

	my $schema = $self->{schema};
	my $where  = { instance_id => $id, present => 1 };
	my @lan;
	foreach my $row ( $schema->resultset('InvAreaBmcLan')->search($where)->all ) {
		my $lan_row = _columns_hash( $row, qw(channel ip_source ip netmask gateway vlan_id) );
		$lan_row->{raw} = $row->raw;
		push( @lan, $lan_row );
	}
	my @users;
	foreach my $row ( $schema->resultset('InvAreaBmcUsers')->search($where)->all ) {
		push( @users, _columns_hash( $row, qw(channel user_id name enabled privilege ipmi_messaging) ) );
	}
	my $known = $schema->resultset('InvAreaBmc')->search($where)->count;

	return @{
		Monitoring::Sneck::DangerNoodle::CMDB::bmc_drift(
			bmc   => $bmc,
			lan   => \@lan,
			users => \@users,
			known => $known,
		)
	};
} ## end sub _bmc_drift_rows

# _dhcp_server_drift_rows
#
# Works out the drift rows of a dhcp_server var against an instance's DHCP
# scopes and reservations, for drift.
#
# Args...
#   - id :: The instance id.
#   - dhcp_server :: The dhcp_server var.
#
# Returns a list of drift row hash refs, as
# Monitoring::Sneck::DangerNoodle::CMDB::dhcp_server_drift gives them.
# _instance_drift_rows checks the var first.
#
# Example...
#   my @rows = $self->_dhcp_server_drift_rows( 4, { daemon => 'kea', scopes => { '192.0.2.0/24' => {} } } );
sub _dhcp_server_drift_rows {
	my ( $self, $id, $dhcp_server ) = @_;

	my $schema = $self->{schema};
	my $where  = { instance_id => $id, present => 1 };
	my @scopes;
	foreach my $row ( $schema->resultset('InvAreaDhcpScopes')->search($where)->all ) {
		push( @scopes,
			_columns_hash( $row, qw(daemon subnet interface ranges routers dns_servers domain lease_time max_lease_time) ) );
	}
	my @reservations;
	foreach my $row ( $schema->resultset('InvAreaDhcpReservations')->search($where)->all ) {
		push( @reservations, _columns_hash( $row, qw(daemon name mac client_id ip) ) );
	}
	my $known = $schema->resultset('InvAreaSystem')->search( { instance_id => $id } )->count;

	return @{
		Monitoring::Sneck::DangerNoodle::CMDB::dhcp_server_drift(
			dhcp_server  => $dhcp_server,
			scopes       => \@scopes,
			reservations => \@reservations,
			known        => $known,
		)
	};
} ## end sub _dhcp_server_drift_rows

# _logging_drift_rows
#
# Works out the logging rows of cmdb.drift for one instance, against the
# logging row of its inventory.
#
# Args...
#   - id :: The instance ID.
#   - logging :: The logging var of its CMDB system.
#
# Returns a list of hash refs of kind, logging_remote, logging_journald,
# or logging_rotate, name, wanted, have, status, and why, as
# Monitoring::Sneck::DangerNoodle::CMDB::logging_drift gives them.
# _instance_drift_rows checks the var first.
#
# Example...
#   my @rows = $self->_logging_drift_rows( 4, { journald => { SystemMaxUse => '2G' } } );
#   # ( { kind => 'logging_journald', name => 'SystemMaxUse', wanted => '2G', have => '1G', status => 'drift', ... } )
sub _logging_drift_rows {
	my ( $self, $id, $logging ) = @_;

	my $row = $self->{schema}->resultset('InvAreaLogging')->search( { instance_id => $id, present => 1 } )->first;
	my $have
		= defined($row)
		? {
			syslog_daemon => $row->syslog_daemon,
			rotator       => $row->rotator,
			managed       => $row->managed,
			journald      => $row->journald
		}
		: undef;

	return @{ Monitoring::Sneck::DangerNoodle::CMDB::logging_drift( logging => $logging, have => $have ) };
} ## end sub _logging_drift_rows

# _locale_drift_rows
#
# Works out the locale rows of cmdb.drift for one instance, the host's
# and those of each jail with a locale in its inventory but those the
# var excludes, against the locale and locales rows of its inventory.
#
# Args...
#   - id :: The instance ID.
#   - locale :: The locale var of its CMDB system.
#
# Returns a list of hash refs of kind, locale_default or
# locale_available, name, wanted, have, status, and why, as
# Monitoring::Sneck::DangerNoodle::CMDB::locale_drift gives them. With
# locales skipped by the last inventory, which locales are there is not
# known. _instance_drift_rows checks the var first.
#
# Example...
#   my @rows = $self->_locale_drift_rows( 4, { default => { LANG => 'en_US.UTF-8' } } );
#   # ( { kind => 'locale_default', name => 'LANG', wanted => 'en_US.UTF-8', have => 'C.UTF-8', status => 'drift', ... } )
sub _locale_drift_rows {
	my ( $self, $id, $locale ) = @_;

	my $schema        = $self->{schema};
	my $locales_known = !$self->_inventory_skipped($id)->{types}{locales};
	my $system        = $schema->resultset('InvAreaSystem')->find( { instance_id => $id } );
	my $distro        = defined($system) ? ( $system->distro // '' ) : '';
	my %excluded      = map { $_ => 1 } @{ $locale->{exclude_jails} // [] };
	my %default_of;
	foreach
		my $row ( $schema->resultset('InvAreaLocale')->search( { instance_id => $id, present => 1 } )->all )
	{
		$default_of{ $row->oslvm // '' } = { vars => $row->vars // {} };
	}
	my %locales_of;
	foreach my $row ( $schema->resultset('InvAreaLocales')
		->search( { instance_id => $id, present => 1 }, { columns => [qw(name oslvm)] } )
		->all )
	{
		push( @{ $locales_of{ $row->oslvm // '' } }, $row->name );
	}

	my @targets = ( { label => '', have => $default_of{''}, locales => $locales_known ? $locales_of{''} : undef } );
	if ( !$excluded{'*'} ) {
		foreach my $label ( sort( grep { m{\Ajail/} } keys(%default_of) ) ) {
			next if $excluded{ substr( $label, 5 ) };
			push(
				@targets,
				{
					label   => $label,
					have    => $default_of{$label},
					locales => $locales_known ? $locales_of{$label} : undef
				}
			);
		} ## end foreach my $label ( sort( grep { m{\Ajail/} } keys...))
	} ## end if ( !$excluded{'*'} )

	return @{
		Monitoring::Sneck::DangerNoodle::CMDB::locale_drift(
			locale   => $locale,
			targets  => \@targets,
			any_name => ( $distro eq 'alpine' ? 1 : 0 ),
		)
	};
} ## end sub _locale_drift_rows

# _service_have
#
# Says how a service is, for cmdb.drift.
#
# Args...
#   - item :: A hash ref from service_drift in
#     Monitoring::Sneck::DangerNoodle::CMDB.
#
# Returns a string such as 'enabled, running', with unknown for either
# not known.
#
# Example...
#   _service_have( { enabled => 1, running => 0 } );    # 'enabled, stopped'
sub _service_have {
	my ($item) = @_;

	my @words;
	if ( !defined( $item->{enabled} ) ) {
		push( @words, 'enabled unknown' );
	} elsif ( $item->{enabled} ) {
		push( @words, 'enabled' );
	} else {
		push( @words, 'disabled' );
	}
	if ( !defined( $item->{running} ) ) {
		push( @words, 'running unknown' );
	} elsif ( $item->{running} ) {
		push( @words, 'running' );
	} else {
		push( @words, 'stopped' );
	}

	return join( ', ', @words );
} ## end sub _service_have

sub cmd_files_sync {
	my ( $self, $call ) = @_;

	_deny('files.sync') if !$call->{acl}->allowed('files.sync');

	my $report = $self->_sync_files( dry_run => $call->{args}{dry_run}, who => $call->{who} );
	if ( $call->{args}{dry_run} ) {
		$report->{dry_run} = 1;
	}

	return $report;
} ## end sub cmd_files_sync

# _sync_files
#
# Syncs files_dir: the static files and templates, then the job templates
# and crons in it, with their signatures.
#
# Args...
#   - dry_run :: If true, nothing is changed.
#   - who :: Who is syncing, for history.
#
# Returns the report of Monitoring::Sneck::DangerNoodle::ManagedFiles
# sync, with templates and crons added, the reports of
# Monitoring::Sneck::DangerNoodle::RepoJobs sync.
#
# Example...
#   my $report = $self->_sync_files( who => 'files-sync' );
#   # { added => [...], changed => [], removed => [], errors => [], templates => { ... }, crons => { ... } }
sub _sync_files {
	my ( $self, %opts ) = @_;

	my $report = $self->{files}->sync(%opts);
	my $repo   = $self->{repo_jobs}->sync(%opts);

	my %combined = %{$report};
	foreach my $key ( keys( %{$repo} ) ) {
		$combined{$key} = $repo->{$key};
	}

	return \%combined;
} ## end sub _sync_files

sub cmd_files_list {
	my ( $self, $call ) = @_;

	_deny('files.list') if !$call->{acl}->allowed('files.list');

	return { rows => $self->{files}->list };
}

sub cmd_files_show {
	my ( $self, $call ) = @_;

	_deny('files.list') if !$call->{acl}->allowed('files.list');
	my $name = $call->{args}{name} // '';
	my $kind;
	my $path;
	if ( $name =~ m{\A(files|templates)/(.+)\z} ) {
		my $kind_dir = $1;
		$path = $2;
		$kind = $Monitoring::Sneck::DangerNoodle::ManagedFiles::KINDS{$kind_dir};
	} else {
		die( 'name "' . $name . '" must start with files/ or templates/' . "\n" );
	}
	my $row = first { $_->{name} eq $name } @{ $self->{files}->list };
	die( 'no synced source named "' . $name . '"' . "\n" ) if !defined($row);

	my $source     = $self->{files}->source( $kind, $path );
	my %result_row = %{$row};
	$result_row{content} = MIME::Base64::encode_base64( $source, '' );

	return { row => \%result_row };
} ## end sub cmd_files_show

sub cmd_files_render {
	my ( $self, $call ) = @_;

	my $acl = $call->{acl};
	_deny('files.list') if !$acl->allowed('files.list');
	my ( $instance, $target ) = $self->_find_instance( $call, 'cmdb.list' );

	my $system = $self->{cmdb}->system_for( $instance->id );
	die( 'no CMDB system for ' . $target->{full_name} . "\n" ) if !defined($system);
	my $content = $self->{files}->render(
		template => $call->{args}{template},
		vars     => $system->vars,
		dn       => $self->{files}->instance_vars( $instance->id ),
	);

	return { full_name => $target->{full_name}, content => Encode::decode( 'UTF-8', $content ) };
} ## end sub cmd_files_render

sub cmd_key_list {
	my ( $self, $call ) = @_;

	my $args   = $call->{args};
	my %search = ( user_name => $call->{ctx}->username // '' );
	if ( $args->{all} || defined( $args->{users} ) ) {
		_deny('key.list') if !$call->{acl}->allowed('key.list');
		if ( $args->{all} ) {
			%search = ();
		} else {
			%search = ( user_name => { -in => _string_array( $args->{users}, 'users' ) } );
		}
	}

	my @keys = $self->{schema}->resultset('UserKey')->search(
		\%search,
		{
			order_by  => [ 'user_name', 'id' ],
			'+select' => [ \'coalesce( valid_before <= now(), false )' ],
			'+as'     => ['expired'],
		}
	)->all;
	my @rows;
	foreach my $key (@keys) {
		my $hash = _row_hash( $key, ['expired'] );
		$hash->{expired} = $key->get_column('expired') ? 1 : 0;
		push( @rows, $hash );
	}

	return { rows => \@rows };
} ## end sub cmd_key_list

sub cmd_key_challenge {
	my ( $self, $call ) = @_;

	my $args = $call->{args};

	return $self->{keys}->challenge(
		user       => $call->{ctx}->username,
		action     => $args->{action},
		public_key => $args->{public_key},
		key        => $args->{key},
	);
} ## end sub cmd_key_challenge

sub cmd_key_add {
	my ( $self, $call ) = @_;

	my $args = $call->{args};
	my $row  = $self->{keys}->add(
		user         => $call->{ctx}->username,
		who          => $call->{who},
		challenge_id => $args->{challenge_id},
		signature    => $args->{signature},
		comment      => $args->{comment},
		valid_before => $args->{valid_before},
	);

	return { row => _row_hash($row) };
} ## end sub cmd_key_add

sub cmd_key_remove {
	my ( $self, $call ) = @_;

	my $args = $call->{args};
	if ( $args->{force} ) {
		_deny('key.admin') if !$call->{acl}->allowed('key.admin');
	}

	return {
		removed => $self->{keys}->remove(
			user         => $call->{ctx}->username,
			who          => $call->{who},
			key          => $args->{key},
			challenge_id => $args->{challenge_id},
			signature    => $args->{signature},
			force        => $args->{force},
		)
	};
} ## end sub cmd_key_remove

sub cmd_key_history {
	my ( $self, $call ) = @_;

	my $key = $call->{args}{key};
	if ( !defined($key) || ref($key) || $key eq '' ) {
		die( 'a key fingerprint or ID is needed' . "\n" );
	}
	my $rs = $self->{schema}->resultset('UserKeyHistory');
	my $id = $key;
	if ( $key !~ /\A[0-9]+\z/ ) {
		my $last = $rs->search( [ \[ q{"new"->>'fingerprint' = ?}, $key ], \[ q{"old"->>'fingerprint' = ?}, $key ] ],
			{ order_by => { -desc => 'id' }, rows => 1 } )->single;
		die( 'no key "' . $key . '"' . "\n" ) if !defined($last);
		$id = $last->user_key_id;
	}

	my $history = $self->_history( 'UserKeyHistory', 'user_key_id', $id );
	my $user    = $call->{ctx}->username // '';
	# Own keys may be looked at without key.list, if every change was to one.
	my $own = 1;
	foreach my $row ( @{ $history->{rows} } ) {
		my $side = $row->{new} // $row->{old};
		my $key_user = '';
		if ( defined($side) && defined( $side->{user_name} ) ) {
			$key_user = $side->{user_name};
		}
		if ( $key_user ne $user ) {
			$own = 0;
		}
	} ## end foreach my $row ( @{ $history->{rows} } )
	if ( !defined( $history->{rows}[0] ) ) {
		$own = 0;
	}
	if ( !$own ) {
		_deny( 'key.list', $key ) if !$call->{acl}->allowed('key.list');
	}

	return $history;
} ## end sub cmd_key_history

sub cmd_key_export {
	my ( $self, $call ) = @_;

	_deny('key.list') if !$call->{acl}->allowed('key.list');
	my $users;
	if ( defined( $call->{args}{users} ) ) {
		$users = _string_array( $call->{args}{users}, 'users' );
	}

	return { allowed_signers => $self->{keys}->allowed_signers( users => $users ) };
} ## end sub cmd_key_export

1;
