package Monitoring::Sneck::DangerNoodle::Templates;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                    qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::Jobs      ();
use Monitoring::Sneck::DangerNoodle::Inventory ();
use Monitoring::Sneck::DangerNoodle::CMDB      ();
use Monitoring::Sneck::DangerNoodle::Names     qw(valid_name strip_error);
use Monitoring::Sneck::DangerNoodle::Target    qw(pattern_errors);
use Monitoring::Sneck::DangerNoodle::Units     ();
use JSON                                       ();
use POSIX                                      qw(strftime);
use Time::Local                                qw(timegm);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Templates - job templates

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Templates;

    my $templates = Monitoring::Sneck::DangerNoodle::Templates->new(
        schema => $schema,
        config => $dn->config,
        jobs   => $jobs,
    );

    my $values = $templates->clean_values(
        {
            name          => 'web-uptime',
            job_type      => 'shell',
            job_details   => { run => 'uptime' },
            group_targets => ['web'],
        }
    );
    my $row = $templates->save( $values, undef, 'nss:jdoe' );

    # a job from it, limited to one instance
    my $opts = Monitoring::Sneck::DangerNoodle::Templates::merge_values(
        Monitoring::Sneck::DangerNoodle::Templates::template_values($row),
        { instance_targets => ['web-01'] },
    );

=head1 DESCRIPTION

A template is a named set of job defaults. Jobs and crons may use one,
with what they set themselves overriding it as below.

- description, note, ticket_id, pickup_timeout, run_timeout,
group_targets_primary_only, needs_reboot, stream, skip_offline, canary_count, batch,
spread_by, max_failures, sneckary_timeout, soak, soak_fail, cmdb_files, cmdb_env,
cmdb_env_prefix, allow_missing_cmdb, default_cmdb :: Replaced if set.

- slug_targets, group_targets, instance_targets, os_targets,
os_release_targets, kernel_targets, canary, sneckary, var_targets,
inventory_targets, links ::
Each is replaced if set, even if set to an empty array, which clears it.

- job_type :: Comes from the template. Setting a different one is an
error.

- job_details :: C<env>, C<files>, C<secret_env>, and C<secret_files>
are merged by name, the job's
entries winning. Anything else, such as C<run>, C<yaml>, C<script>, or
C<verbose>, is replaced.

Crons use their template live, so changes to a template apply to the
next run of every cron using it.

C<links> makes jobs from it the first of a chain, see L</LINKS>.

=head1 LINKS

A template's C<links> is an array of up to 8 hashes, each a link of the
chain its jobs start, see L<Monitoring::Sneck::DangerNoodle::Jobs/CHAINS>:

- template :: Required. The name of the template the link's job is made
from. Only its job type, details, name, description, note, ticket ID,
timeouts, stream setting, and CMDB settings are used, not its own
C<links>. A barrier also uses its targets and stages, see
L<Monitoring::Sneck::DangerNoodle::Jobs/BARRIERS>, and a delegated link
its targets, see L<Monitoring::Sneck::DangerNoodle::Jobs/DELEGATES>.

- when, after_reboot, reboot_timeout, delay, barrier, require,
only_succeeded, delegate :: How the link follows the one before, see
L<Monitoring::Sneck::DangerNoodle::Jobs/validate_link>.

Linked templates need not exist when a template is saved, so templates
can be synced or imported in any order, but every link must resolve
once the batch is done. A sync skips a template or cron whose link
names a template that will not exist; an import fails on one. See
L<Monitoring::Sneck::DangerNoodle::RepoJobs> and
L<Monitoring::Sneck::DangerNoodle::Export>. A template a link names
cannot be renamed or deleted.

=head1 SIGNING

A template can be signed. A job made from a signed template that
changes nothing it signed carries its signatures, so is not held for
signatures. Its payload is an exact JSON string with the keys below,
built the same way here and by C<dangernoodle template sign --dir> from
a dir in C<files_dir>, see L<Monitoring::Sneck::DangerNoodle::RepoJobs>.

- kind :: C<template>.

- version :: 1.

- name :: The template's name.

- job_type, job_details :: What it runs.

- targets :: Hash of C<slugs>, C<groups>, C<instances>, C<os>,
C<os_releases>, and C<kernels>, its target patterns. Group patterns
only match primary groups.

- run_timeout :: Its run timeout in seconds, or null. Agents use the
smaller of it and the job's.

- min_interval :: The fewest seconds agents allow between its runs, 0
for no limit.

- not_after :: Seconds since the epoch from C<sign_until>, which is
required.

- salt, secrets :: C<""> and empty for a template using no secrets.
Otherwise its own salt, and C<env> and C<files>, hashes of the names to
the salted hashes of the secret values, made the same way as for jobs.

- links :: Only if it has chain links, see L</LINKS>, each with every
key filled in, see L</pinned_links>, so changing them means signing it
again. Agents do not use them. Each link's job is covered by the
signature of the template it names, if any, not this one.

Agents check everything there themselves, so it may only have what they
can check, the same as a signed cron: no CMDB var targets, needs_reboot,
CMDB configs, or secondary groups, and no keyring_update,
service_config, package_config, files_deploy, user_config,
kernel_config, repo_config, mount_config, zfs_config, time_config,
network_config,
boot_config, share_config, bmc_config, logging_config, dhcp_server_config,
locale_config, or ensure, nor a multi job with a step of those types.

A job made from a signed template is covered by its signatures, see
L</signature_covers>, if all of these hold:

- Its job type and details are those signed, or for package, service,
repo, and multi jobs, those with C<dry_run> added.

- Its run timeout is no longer.

- It uses no CMDB configs.

- Its chain links are those pinned, none if it pinned none.

- Every instance it targets matches the signed target patterns.

Its name, description, notes, stages, and anything else only the server
uses may differ. Any change to what is signed, such as by a sync, means
signing it again.

=head1 METHODS

=head2 new

Returns a new object. Dies if C<schema>, C<config>, or C<jobs> is
missing.

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- config :: The config hash ref from L<Monitoring::Sneck::DangerNoodle>.

- jobs :: A L<Monitoring::Sneck::DangerNoodle::Jobs> object.

    my $templates = Monitoring::Sneck::DangerNoodle::Templates->new(
        schema => $schema,
        config => $dn->config,
        jobs   => $jobs,
    );

=cut

# The job columns a template holds, and that jobs and crons may override.
our @JOB_FIELDS = (
	qw(description note ticket_id job_type job_details),
	@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS,
	'var_targets', 'inventory_targets',
	qw(group_targets_primary_only needs_reboot pickup_timeout run_timeout stream skip_offline canary canary_count batch
		spread_by max_failures sneckary sneckary_timeout verify_gate soak soak_fail cmdb_files cmdb_env cmdb_env_prefix
		allow_missing_cmdb default_cmdb links)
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

# The values of a template that are only for signing it, not copied to jobs.
our @SIGN_FIELDS = qw(sign_until min_interval);

# Job types whose jobs hand out each instance's own config, to what they
# hand out. A template or cron signature is the same for every instance,
# so can not cover them. See own_config_problem.
my %OWN_CONFIG_TYPES = (
	service_config     => 'CMDB services config',
	package_config     => 'CMDB packages config',
	files_deploy       => 'files',
	user_config        => 'CMDB users config',
	kernel_config      => 'CMDB kernel config',
	repo_config        => 'CMDB repos config',
	ensure             => 'CMDB configs',
	mount_config       => 'CMDB mounts config',
	zfs_config         => 'CMDB ZFS config',
	time_config        => 'CMDB time config',
	network_config     => 'CMDB network config',
	boot_config        => 'CMDB boot config',
	share_config       => 'CMDB shares config',
	logging_config     => 'CMDB logging config',
	dhcp_server_config => 'CMDB DHCP server config',
	locale_config      => 'CMDB locale config',
	bmc_config         => 'CMDB BMC config',
);
# Job types whose dry runs a template signature still covers, as they do
# less than the job signed.
our %DRY_RUN_TYPES = map { $_ => 1 } qw(package service repo multi);

=head2 find

Returns the Template row with the name given. Dies if there is none, or
the name is not a string.

    my $row = $templates->find('web-uptime');

=cut

sub find {
	my ( $self, $name ) = @_;

	if ( ref($name) ) {
		die('the template name must be a string');
	}
	my $row = $self->{schema}->resultset('Template')->find( { name => $name // '' } );
	if ( !defined($row) ) {
		die( 'no template named "' . ( $name // '' ) . '"' );
	}

	return $row;
} ## end sub find

=head2 clean_values

Validates the args for creating or editing a template and returns a hash
ref of column values. Dies listing every problem.

The first arg is a hash ref with C<name> and any of the job columns in
C<@JOB_FIELDS>: C<description>, C<note>, C<ticket_id>, C<job_type>,
C<job_details>, C<slug_targets>, C<group_targets>, C<instance_targets>,
C<os_targets>, C<os_release_targets>, C<kernel_targets>,
C<var_targets>, C<inventory_targets>, C<group_targets_primary_only>,
C<needs_reboot>, C<pickup_timeout>, C<run_timeout>, C<stream>,
C<skip_offline>, C<canary>, C<canary_count>, C<batch>, C<spread_by>,
C<max_failures>, C<sneckary>, C<sneckary_timeout>, C<verify_gate>, C<soak>,
C<soak_fail>, C<cmdb_files>, C<cmdb_env>, C<cmdb_env_prefix>,
C<allow_missing_cmdb>, C<default_cmdb>,
and C<links>. Only C<name> and C<job_type> are required. Targets are
optional.

Two more are only for signing it, see L</SIGNING>, and are not copied to
jobs:

- sign_until :: When its signature runs out, as for
L</parse_sign_until>, or C<""> or undef for not set. A signature needs
it set.

- min_interval :: The fewest seconds agents allow between its runs. 0,
the default, for no limit.

The second is the existing Template row when editing, in which case
keys not given keep their current value. The job type may not be
changed.

    my $values = $templates->clean_values( { run_timeout => 60 }, $row );

=cut

sub clean_values {
	my ( $self, $args, $row ) = @_;

	if ( ref($args) ne 'HASH' ) {
		die('args must be a hash');
	}

	my %values = (
		var_targets                => {},
		inventory_targets          => [],
		group_targets_primary_only => 0,
		needs_reboot               => 0,
		job_details                => {},
		stream                     => 0,
		skip_offline               => 0,
		canary                     => [],
		sneckary                   => [],
		verify_gate                => 0,
		cmdb_files                 => {},
		cmdb_env                   => 0,
		allow_missing_cmdb         => 0,
		sign_until                 => undef,
		links                      => [],
		min_interval               => 0,
	);
	foreach my $field (@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS) {
		$values{$field} = [];
	}
	if ( defined($row) ) {
		%values = ( name => $row->name, %{ stored_values($row) } );
	}

	my @errors;
	if ( defined($row) && defined( $args->{job_type} ) && $args->{job_type} ne $row->job_type ) {
		push( @errors, 'the job type of a template can not be changed, make a new template instead' );
	}

	foreach my $key ( 'name', @JOB_FIELDS, @SIGN_FIELDS ) {
		$values{$key} = $args->{$key} if exists( $args->{$key} );
	}
	if ( defined( $values{sign_until} ) && $values{sign_until} ne '' ) {
		my $epoch = eval { parse_sign_until( $values{sign_until} ) };
		if ( defined($epoch) ) {
			$values{sign_until} = strftime( '%Y-%m-%d %H:%M:%S+00', gmtime($epoch) );
		} else {
			push( @errors, strip_error($EVAL_ERROR) );
		}
	} else {
		$values{sign_until} = undef;
	}
	$values{min_interval} //= 0;
	if ( ref( $values{min_interval} ) || $values{min_interval} !~ /\A[0-9]{1,9}\z/ ) {
		push( @errors, '"min_interval" must be a number of seconds, 0 for no limit' );
	}
	# Keep checking against the current type if a change was refused.
	$values{job_type} = $row->job_type if defined($row);

	if ( !valid_name( $values{name} ) ) {
		push( @errors, 'template name "' . ( $values{name} // '' ) . '" is not valid' );
	} else {
		my $existing = $self->{schema}->resultset('Template')->find( { name => $values{name} } );
		if ( defined($existing) && ( !defined($row) || $existing->id != $row->id ) ) {
			push( @errors, 'a template named "' . $values{name} . '" already exists' );
		}
	}
	if ( defined($row) && defined( $values{name} ) && $values{name} ne $row->name ) {
		my $linked = $self->linked_from( $row->name );
		if ( defined( $linked->[0] ) ) {
			push( @errors,
					  'template "'
					. $row->name
					. '" can not be renamed, as links name it in: '
					. join( ', ', @{$linked} ) );
		}
	} ## end if ( defined($row) && defined( $values{name...}))
	my ( $links, @link_errors ) = clean_links( $values{links} );
	$values{links} = $links;
	push( @errors, @link_errors );

	$values{var_targets} //= {};
	eval { Monitoring::Sneck::DangerNoodle::Target::validate_vars( $values{var_targets} ); };
	push( @errors, strip_error($EVAL_ERROR) ) if $EVAL_ERROR;
	$values{inventory_targets} //= [];
	eval { Monitoring::Sneck::DangerNoodle::Inventory::validate_iwheres( $values{inventory_targets} ); };
	push( @errors, strip_error($EVAL_ERROR) ) if $EVAL_ERROR;
	push( @errors, pattern_errors( \%values, \@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS ) );
	foreach my $flag ( 'group_targets_primary_only', 'needs_reboot', 'stream', 'skip_offline', 'verify_gate' ) {
		if ( $values{$flag} ) {
			$values{$flag} = 1;
		} else {
			$values{$flag} = 0;
		}
	}

	push( @errors, $self->_check_scalars( \%values ) );

	eval { $values{job_details} = $self->{jobs}->validate_details( $values{job_type}, $values{job_details} ); };
	push( @errors, strip_error($EVAL_ERROR) ) if $EVAL_ERROR;

	if ( defined( $errors[0] ) ) {
		die( join( "\n", @errors ) );
	}

	return \%values;
} ## end sub clean_values

=head2 check_job_values

Checks a complete set of job values, such as after merging a template
with a cron's overrides. Returns the details cleaned up and an array ref
of the instances matched. Dies listing every problem.

The optional second arg is an array ref from
L<Monitoring::Sneck::DangerNoodle::Jobs/instances> to reuse.

    my ( $details, $matched ) = $templates->check_job_values($values);

=cut

sub check_job_values {
	my ( $self, $values, $instances ) = @_;

	my @errors = $self->_check_scalars($values);
	my ( $links, @link_errors ) = clean_links( $values->{links} );
	push( @errors, @link_errors );

	my $details;
	eval { $details = $self->{jobs}->validate_details( $values->{job_type}, $values->{job_details} ); };
	push( @errors, strip_error($EVAL_ERROR) ) if $EVAL_ERROR;

	my %resolve_args = (
		var_targets                => $values->{var_targets},
		inventory_targets          => $values->{inventory_targets},
		group_targets_primary_only => $values->{group_targets_primary_only},
		needs_reboot               => $values->{needs_reboot},
		instances                  => $instances,
	);
	foreach my $field (@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS) {
		$resolve_args{$field} = $values->{$field};
	}
	my $matched;
	eval { $matched = $self->{jobs}->resolve_targets(%resolve_args); };
	push( @errors, strip_error($EVAL_ERROR) ) if $EVAL_ERROR;

	if ( defined( $errors[0] ) ) {
		die( join( "\n", @errors ) );
	}

	return ( $details, $matched );
} ## end sub check_job_values

=head2 dependent_crons

Checks every cron using a template against new template values. Dies
listing every cron the new values would break.

- values :: The new template values, as from L</clean_values>.

- row :: The Template row being changed.

Returns an array ref of hash refs, one per cron, with the keys below.

- row :: The Cron row.

- values :: The job values it would now have.

- matched :: Array ref of the instances it would now target.

    my $crons = $templates->dependent_crons( $values, $row );

=cut

sub dependent_crons {
	my ( $self, $values, $row ) = @_;

	my $instances = $self->{jobs}->instances;
	my @crons;
	my @errors;
	foreach my $cron ( $row->crons->search( {}, { order_by => 'name' } )->all ) {
		my %cron_columns = $cron->get_inflated_columns;
		my %overrides;
		foreach my $field (@JOB_FIELDS) {
			$overrides{$field} = $cron_columns{$field};
		}
		my $merged;
		my $matched;
		eval {
			$merged = merge_values( $values, \%overrides );
			my @checked = $self->check_job_values( $merged, $instances );
			$matched = $checked[1];
		};
		if ($EVAL_ERROR) {
			push( @errors, 'cron "' . $cron->name . '": ' . strip_error($EVAL_ERROR) );
			next;
		}
		push( @crons, { row => $cron, values => $merged, matched => $matched } );
	} ## end foreach my $cron ( $row->crons->search( {}, { order_by...}))

	if ( defined( $errors[0] ) ) {
		die( join( "\n", 'this would break crons using the template...', @errors ) );
	}

	return \@crons;
} ## end sub dependent_crons

=head2 save

Creates or updates a template from L</clean_values>. Returns the row.

- values :: Hash ref from L</clean_values>.

- row :: The existing Template row to update, or undef to create one.

- who :: Who made the change, for C<created_by> and history.

    my $row = $templates->save( $values, undef, 'nss:jdoe' );

=cut

sub save {
	my ( $self, $values, $row, $who ) = @_;

	return $self->{schema}->save_row( 'Template', $values, $row, $who );
} ## end sub save

=head2 remove

Deletes a template. Dies if any cron uses it, or the links of any
template or cron name it. Jobs made from it are kept, with
C<template_id> cleared.

- row :: The Template row.

- who :: Who removed it, recorded as who changed it. Optional.

    $templates->remove( $row, 'nss:jdoe' );

=cut

sub remove {
	my ( $self, $row, $who ) = @_;

	my @cron_names = $row->crons->search( {}, { order_by => 'name' } )->get_column('name')->all;
	if ( defined( $cron_names[0] ) ) {
		die( 'template "' . $row->name . '" is still used by the crons: ' . join( ', ', @cron_names ) );
	}
	my $linked = $self->linked_from( $row->name );
	if ( defined( $linked->[0] ) ) {
		die( 'template "' . $row->name . '" is still named by links in: ' . join( ', ', @{$linked} ) );
	}

	$self->{schema}->remove_row( $row, $who );

	return;
} ## end sub remove

=head2 linked_from

Returns an array ref of what has links naming a template, as
C<template NAME> and C<cron NAME>, sorted.

    my $linked = $templates->linked_from('reboot');    # [ 'cron nightly', 'template upgrade' ]

=cut

sub linked_from {
	my ( $self, $name ) = @_;

	my $naming = JSON->new->encode( [ { template => $name } ] );
	my @linked;
	foreach my $pair ( [ 'Template', 'template' ], [ 'Cron', 'cron' ] ) {
		my ( $class, $label ) = @{$pair};
		my @names
			= $self->{schema}->resultset($class)
			->search( { links => { '@>' => \[ '?::jsonb', $naming ] } } )
			->get_column('name')
			->all;
		push( @linked, map { $label . ' ' . $_ } @names );
	}

	return [ sort(@linked) ];
} ## end sub linked_from

=head2 resolve_links

Turns links, as kept on a template or cron, see L</LINKS>, into what
L<Monitoring::Sneck::DangerNoodle::Jobs/create> takes, a list of hash
refs of C<values>, the job values of the template each names, with its
name as C<name> if it has none and its ID as C<template_id>, plus
C<when>, C<after_reboot>, C<reboot_timeout>, C<delay>, C<barrier>,
C<require>, C<only_succeeded>, and C<delegate>. Dies if the
links are not valid or a template does not exist.

    my @links = $templates->resolve_links( [ { template => 'reboot' }, { template => 'verify', after_reboot => 1 } ] );

=cut

sub resolve_links {
	my ( $self, $links ) = @_;

	my ( $clean, @errors ) = clean_links($links);
	die( join( "\n", @errors ) ) if defined( $errors[0] );

	my @resolved;
	foreach my $link ( @{$clean} ) {
		my $template = $self->find( $link->{template} );
		my $values   = template_values($template);
		$values->{name} //= $template->name;
		$values->{template_id} = $template->id;
		my %resolved = ( values => $values );
		foreach my $key (qw(when after_reboot reboot_timeout delay barrier require only_succeeded delegate)) {
			$resolved{$key} = $link->{$key};
		}
		push( @resolved, \%resolved );
	} ## end foreach my $link ( @{$clean} )

	return @resolved;
} ## end sub resolve_links

=head2 signature_for

Works out if a job made from a template is covered by the template's
signature, see L</SIGNING>, as the first job or a chain link.

- opts :: Hash ref of the job values, with C<template_id>, as
L<Monitoring::Sneck::DangerNoodle::Jobs/plan> takes them.

- check :: Optional check for
L<Monitoring::Sneck::DangerNoodle::Jobs/plan>.

- links :: The chain links the job is made with, as a template keeps
them, which must be those the signature pinned. Left out or undef for a
chain link's job, as its template's own links are not used.

Returns a hash ref of C<signed>, a hash ref of C<payload> and
C<signing> for the C<template_signed> of
L<Monitoring::Sneck::DangerNoodle::Jobs/create>, or undef if not
covered, and C<signature>, a hash ref of C<used> (1 or 0) and C<why>.
Both are undef if there is no template or its job type needs no
signatures.

    my $covered = $templates->signature_for( opts => \%opts, check => $check );
    # { signed => { payload => '{...}', signing => [...] }, signature => { used => 1, why => undef } }

=cut

sub signature_for {
	my ( $self, %args ) = @_;

	my $opts   = $args{opts};
	my %result = (
		signed    => undef,
		signature => undef,
	);

	return \%result if !defined( $opts->{template_id} );
	return \%result if !$self->{jobs}->signatures_required( $opts->{job_type}, $opts->{job_details} );
	my $template = $self->{schema}->resultset('Template')->find( $opts->{template_id} );
	return \%result if !defined($template);

	my $status = $self->signature_status($template);
	if ( $status->{state} eq 'unsigned' ) {
		$result{signature} = {
			used => 0,
			why  => 'template ' . $template->name . ' is not signed',
		};
		return \%result;
	}
	if ( $status->{state} ne 'valid' ) {
		$result{signature} = {
			used => 0,
			why  => 'the signature of template ' . $template->name . ', ' . $status->{problem},
		};
		return \%result;
	}

	# The job uses the CMDB if it hands out any CMDB files, or CMDB env.
	my $uses_cmdb = $opts->{cmdb_env};
	if ( defined( $opts->{cmdb_files} ) && %{ $opts->{cmdb_files} } ) {
		$uses_cmdb = 1;
	}
	my $plan = $self->{jobs}->plan( %{$opts}, check => $args{check} );
	my $why  = signature_covers(
		payload     => JSON->new->decode( $status->{payload} ),
		job_type    => $opts->{job_type},
		details     => $plan->{details},
		run_timeout => $opts->{run_timeout},
		cmdb        => $uses_cmdb,
		matched     => $plan->{matched},
		( defined( $args{links} ) ? ( links => $args{links} ) : () ),
	);
	if ( defined($why) ) {
		$result{signature} = {
			used => 0,
			why  => 'not covered by the signature of template ' . $template->name . ', ' . $why,
		};
		return \%result;
	}

	$result{signed} = {
		payload => $status->{payload},
		signing => $template->signing,
	};
	$result{signature} = {
		used => 1,
		why  => undef,
	};

	return \%result;
} ## end sub signature_for

# _check_scalars
#
# Checks the string, timeout, and staging job values, tidying the staging
# ones as Monitoring::Sneck::DangerNoodle::Jobs::validate_stages does.
#
# Args...
#   - values :: Hash ref of job values.
#
# Returns a list of error strings, empty if all is well.
#
# Example...
#   my @errors = $self->_check_scalars( { run_timeout => 'soon' } );
#   # ( '"run_timeout" must be a positive integer' )
sub _check_scalars {
	my ( $self, $values ) = @_;

	my @errors;
	foreach my $string (qw(description note ticket_id)) {
		if ( defined( $values->{$string} ) && ref( $values->{$string} ) ) {
			push( @errors, '"' . $string . '" must be a string' );
		}
	}
	foreach my $timeout (qw(pickup_timeout run_timeout)) {
		if ( defined( $values->{$timeout} )
			&& ( ref( $values->{$timeout} ) || $values->{$timeout} !~ /\A[1-9][0-9]*\z/ ) )
		{
			push( @errors, '"' . $timeout . '" must be a positive integer' );
		}
	}
	push( @errors, Monitoring::Sneck::DangerNoodle::Jobs::validate_stages($values) );
	push( @errors, Monitoring::Sneck::DangerNoodle::CMDB::validate_job_values($values) );

	return @errors;
} ## end sub _check_scalars

=head2 payload

Builds the signing payload of a template as it is now, see L</SIGNING>.
A template using secrets gets a salt of its own the first time, kept so
its payload stays the same. Dies saying why if it cannot be signed.

    my $payload = $templates->payload($row);

=cut

sub payload {
	my ( $self, $row ) = @_;

	require Monitoring::Sneck::DangerNoodle::Secrets;
	require Monitoring::Sneck::DangerNoodle::Signing;
	my $values       = template_values($row);
	my $salt         = '';
	my $secrets      = { env => {}, files => {} };
	my @secret_names = Monitoring::Sneck::DangerNoodle::Secrets::secret_names( $values->{job_details} // {} );
	if ( defined( $secret_names[0] ) ) {
		$salt = $row->signing_salt;
		if ( !defined($salt) ) {
			$salt = Monitoring::Sneck::DangerNoodle::Signing::new_salt();
			$row->update( { signing_salt => $salt } );
		}
		my $secret_values = $self->_secrets->values_for( $values->{job_details} );
		$secrets = Monitoring::Sneck::DangerNoodle::Signing::server_data_hashes( $salt, {}, $secret_values );
	} ## end if ( defined( $secret_names[0] ) )
	my $not_after;
	my $sign_until = $row->get_column('sign_until');
	$not_after = $self->{schema}->epoch_of($sign_until) if defined($sign_until);

	return signing_payload(
		name         => $row->name,
		values       => $values,
		not_after    => $not_after,
		min_interval => $row->min_interval,
		salt         => $salt,
		secrets      => $secrets,
	);
} ## end sub payload

=head2 signature_status

Returns how a template's signature stands, as a hash ref with the keys
below.

- state :: C<unsigned>, C<valid>, C<short> (signed by too few),
C<changed> (what is signed has changed since), or C<expired>.

- problem :: Why it is not C<valid>, or undef.

- signers, required :: How many it counts as and how many jobs of its
type need, at least 1.

- payload :: The signed payload, or undef.

    my $status = $templates->signature_status($row);

=cut

sub signature_status {
	my ( $self, $row ) = @_;

	require Monitoring::Sneck::DangerNoodle::Signing;
	my $required = $self->{jobs}->signatures_required( $row->job_type, $row->job_details );
	$required = 1 if $required < 1;
	my %status = (
		state    => 'unsigned',
		problem  => 'it has not been signed',
		signers  => Monitoring::Sneck::DangerNoodle::Signing::count( $row->signing ),
		required => $required,
		payload  => undef,
	);
	if ( !defined( $row->signed_payload ) || !defined( $row->signing->[0] ) ) {
		return \%status;
	}

	$status{payload} = $self->_secrets->unseal( 'template ' . $row->id, $row->signed_payload );
	my $current = eval { $self->payload($row) };
	if ( !defined($current) ) {
		$status{state}   = 'changed';
		$status{problem} = strip_error($EVAL_ERROR);
		return \%status;
	}
	if ( $current ne $status{payload} ) {
		$status{state}   = 'changed';
		$status{problem} = 'what is signed has changed since it was signed';
		return \%status;
	}

	my $decoded_current = JSON->new->decode($current);
	if ( $decoded_current->{not_after} < time ) {
		$status{state}   = 'expired';
		$status{problem} = 'its signature ran out at sign_until';
	} elsif ( $status{signers} < $required ) {
		$status{state}   = 'short';
		$status{problem} = 'signed by ' . $status{signers} . ' of the ' . $required . ' needed';
	} else {
		$status{state}   = 'valid';
		$status{problem} = undef;
	}

	return \%status;
} ## end sub signature_status

=head2 sign

Adds a signature to a template. The payload must be what L</payload>
builds for it now. If it is not the payload already signed, the old
signatures are dropped, as they are for something else. Returns a hash
ref of C<signers>, C<required>, and C<state>. Dies if the payload is not
current or the signature is bad, see
L<Monitoring::Sneck::DangerNoodle::Jobs/signature_entry>.

- row :: The Template row.

- payload :: The payload signed.

- signature :: The signature.

- who, user :: Who is signing, and their user name.

    my $signed = $templates->sign( $row, $payload, $signature, 'nss:jdoe', 'jdoe' );

=cut

sub sign {
	my ( $self, $row, $payload, $signature, $who, $user ) = @_;

	if ( $self->payload($row) ne ( $payload // '' ) ) {
		die( 'template ' . $row->name . " has changed since that payload was made, sign it again\n" );
	}

	my $secrets = $self->_secrets;
	my $stored;
	if ( defined( $row->signed_payload ) ) {
		$stored = $secrets->unseal( 'template ' . $row->id, $row->signed_payload );
	}
	my @signing;
	if ( defined($stored) && $stored eq $payload ) {
		@signing = @{ $row->signing };
	}
	my $entry
		= $self->{jobs}->signature_entry( $payload, $signature, $who, $user, \@signing, 'template ' . $row->name );
	push( @signing, $entry );

	my $schema = $self->{schema};
	$schema->txn_by(
		$who,
		sub {
			$row->update(
				{ signed_payload => $secrets->seal( 'template ' . $row->id, $payload ), signing => \@signing } );
		}
	);

	my $status = $self->signature_status($row);

	return { signers => $status->{signers}, required => $status->{required}, state => $status->{state} };
} ## end sub sign

# _secrets
#
# Makes the Secrets object for sealing and unsealing signed payloads, and
# for the secret values a payload hashes.
#
# Args...
#   None.
#
# Returns a Monitoring::Sneck::DangerNoodle::Secrets.
#
# Example...
#   my $sealed = $self->_secrets->seal( 'template 4', $payload );
sub _secrets {
	my ($self) = @_;

	require Monitoring::Sneck::DangerNoodle::Secrets;

	return Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $self->{schema}, config => $self->{config} );
}

=head1 FUNCTIONS

=head2 parse_sign_until

Turns a C<sign_until> into seconds since the epoch. It takes one of:

- A date, C<YYYY-MM-DD>, as midnight UTC.

- A date and time, C<YYYY-MM-DDTHH:MM> or C<YYYY-MM-DDTHH:MM:SS>, with
a space allowed instead of the C<T>. UTC unless followed by C<Z> or an
offset, for example C<+02:00> or C<+00>.

- Seconds since the epoch.

Dies if it is none of those. The server and the CLI both use this, so a
signature made from a dir matches what the server builds.

    parse_sign_until('2027-01-01');                   # 1798761600
    parse_sign_until('2027-01-01T12:00:00+02:00');    # 1798797600

=cut

sub parse_sign_until {
	my ($value) = @_;

	if ( !defined($value) || ref($value) ) {
		die("\"sign_until\" must be a date or time\n");
	}
	return $value + 0 if $value =~ /\A[0-9]{1,12}\z/;

	# A date, then an optional time with optional seconds, fraction, and zone.
	my $date_time_regex = qr/
		\A
		(?<year>[0-9]{4}) - (?<month>[0-9]{2}) - (?<day>[0-9]{2})
		(?:
			[T\ ] (?<hour>[0-9]{2}) : (?<minute>[0-9]{2})
			(?: : (?<second>[0-9]{2}) (?:\.[0-9]+)? )?
			\s*
			(?<zone> Z | [+-][0-9]{2} (?: :?[0-9]{2} )? )?
		)?
		\z
	/x;
	if ( $value !~ $date_time_regex ) {
		die( '"sign_until" of "' . $value . '" is not a date, YYYY-MM-DD, or a time, YYYY-MM-DDTHH:MM:SS' . "\n" );
	}
	my $year   = $LAST_PAREN_MATCH{year};
	my $month  = $LAST_PAREN_MATCH{month};
	my $day    = $LAST_PAREN_MATCH{day};
	my $hour   = $LAST_PAREN_MATCH{hour}   // 0;
	my $minute = $LAST_PAREN_MATCH{minute} // 0;
	my $second = $LAST_PAREN_MATCH{second} // 0;
	my $zone   = $LAST_PAREN_MATCH{zone}   // 'Z';

	my $epoch = eval { timegm( $second, $minute, $hour, $day, $month - 1, $year ) };
	die( '"sign_until" of "' . $value . '" is not a real date' . "\n" ) if !defined($epoch);
	if ( $zone =~ /\A([+-])([0-9]{2}):?([0-9]{2})?\z/ ) {
		my $sign           = $1;
		my $offset_hours   = $2;
		my $offset_minutes = $3 // 0;
		my $offset         = $offset_hours * 3600 + $offset_minutes * 60;
		if ( $sign eq '+' ) {
			$epoch -= $offset;
		} else {
			$epoch += $offset;
		}
	} ## end if ( $zone =~ /\A([+-])([0-9]{2}):?([0-9]{2})?\z/)

	return $epoch;
} ## end sub parse_sign_until

=head2 own_config_problem

Returns why a job type can not be signed for by a template or cron, as
its jobs hand out each instance's own config, or undef if that is not
so. Covers outside unit types too. The second arg names what is being
signed, C<templates> or C<crons>.

    own_config_problem( 'repo_config', 'templates' );
    # "repo_config templates hand out each instance's CMDB repos config, so can not be signed"
    own_config_problem( 'shell', 'crons' );    # undef

=cut

sub own_config_problem {
	my ( $job_type, $signer ) = @_;

	my $handed_out = $OWN_CONFIG_TYPES{$job_type};
	if ( !defined($handed_out) ) {
		my $unit = Monitoring::Sneck::DangerNoodle::Units::unit_of($job_type);
		$handed_out = 'CMDB ' . $unit . ' config' if defined($unit);
	}
	return undef if !defined($handed_out);

	return $job_type . ' ' . $signer . ' hand out each instance\'s ' . $handed_out . ', so can not be signed';
} ## end sub own_config_problem

=head2 signing_payload

Builds a template's signing payload, see L</SIGNING>, from its values.
Dies listing why it cannot be signed.

- name :: The template's name.

- values :: Its job values, as from L</template_values>.

- not_after :: Seconds since the epoch from its C<sign_until>, or undef
if it has none.

- min_interval :: Seconds, 0 for no limit.

- salt, secrets :: C<""> and undef if it uses no secrets, see
L</payload>.

    my $payload = signing_payload( name => 'restart-web', values => $values, not_after => 1798761600,
        min_interval => 0, salt => '' );

=cut

sub signing_payload {
	my (%opts) = @_;

	my $values   = $opts{values}       // {};
	my $job_type = $values->{job_type} // '';
	my @problems;
	if ( $job_type eq 'keyring_update' ) {
		push( @problems,
			'keyring_update templates can not be signed, as their keys are only filled in when a job is made' );
	}
	my $own_config = own_config_problem( $job_type, 'templates' );
	push( @problems, $own_config ) if defined($own_config);
	if ( $job_type eq 'multi' ) {
		my $job_details = $values->{job_details} // {};
		my $steps       = $job_details->{steps}  // [];
		foreach my $step ( @{$steps} ) {
			my $step_problem = own_config_problem( $step->{job_type} // '', 'templates' );
			push( @problems, 'step ' . ( $step->{name} // '' ) . ': ' . $step_problem ) if defined($step_problem);
		}
	}
	my $var_targets = $values->{var_targets} // {};
	if ( %{$var_targets} ) {
		push( @problems, 'CMDB var targets can not be checked by agents' );
	}
	push( @problems, 'inventory targets can not be checked by agents' )
		if defined( ( $values->{inventory_targets} // [] )->[0] );
	push( @problems, 'needs_reboot can not be checked by agents' ) if $values->{needs_reboot};
	my $cmdb_files = $values->{cmdb_files} // {};
	if ( %{$cmdb_files} || $values->{cmdb_env} ) {
		push( @problems, 'CMDB configs differ per instance, so can not be signed' );
	}
	my $group_targets = $values->{group_targets} // [];
	if ( defined( $group_targets->[0] ) && !$values->{group_targets_primary_only} ) {
		push( @problems, 'group targets must be primary only, as agents do not know their secondary groups' );
	}
	push( @problems, 'it needs a sign_until, so its signature runs out' ) if !defined( $opts{not_after} );

	if ( defined( $problems[0] ) ) {
		die( 'template ' . ( $opts{name} // '' ) . ' can not be signed: ' . join( ', ', @problems ) . "\n" );
	}

	my $run_timeout;
	if ( defined( $values->{run_timeout} ) ) {
		$run_timeout = $values->{run_timeout} + 0;
	}

	my %targets;
	foreach my $field (@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS) {
		my $target_key = $Monitoring::Sneck::DangerNoodle::Target::TARGET_KEYS{$field};
		$targets{$target_key} = $values->{$field} // [];
	}

	my %payload = (
		kind         => 'template',
		version      => 1,
		name         => '' . $opts{name},
		job_type     => '' . $job_type,
		job_details  => $values->{job_details} // {},
		targets      => \%targets,
		run_timeout  => $run_timeout,
		min_interval => ( $opts{min_interval} // 0 ) + 0,
		not_after    => $opts{not_after} + 0,
		salt         => '' . ( $opts{salt} // '' ),
		secrets      => $opts{secrets} // { env => {}, files => {} },
	);
	# Only there with links, so signatures from before links still match.
	my $links = pinned_links( $values->{links} );
	$payload{links} = $links if defined( $links->[0] );

	return JSON->new->ascii->canonical(1)->encode( \%payload );
} ## end sub signing_payload

=head2 pinned_links

Returns links, see L</LINKS>, as a signing payload pins them, cleaned up
with every key filled in, numbers as numbers and the flags
(C<after_reboot>, C<barrier>, C<only_succeeded>, and C<delegate>) as
JSON booleans, so the same links always give the same JSON. Dies if
they are not valid.

    my $pinned = pinned_links( [ { template => 'reboot' } ] );
    # [ { template => 'reboot', when => 'succeeded', after_reboot => JSON::false, reboot_timeout => undef, delay => 0,
    #     barrier => JSON::false, require => undef, only_succeeded => JSON::false, delegate => JSON::false } ]

=cut

sub pinned_links {
	my ($links) = @_;

	my ( $clean, @errors ) = clean_links($links);
	die( join( "\n", @errors ) . "\n" ) if defined( $errors[0] );
	my @pinned;
	foreach my $link ( @{$clean} ) {
		my %pinned = (
			template       => '' . $link->{template},
			when           => '' . $link->{when},
			after_reboot   => $link->{after_reboot} ? JSON::true() : JSON::false(),
			reboot_timeout => undef,
			delay          => $link->{delay} + 0,
			barrier        => $link->{barrier} ? JSON::true() : JSON::false(),
			require        => undef,
			only_succeeded => $link->{only_succeeded} ? JSON::true() : JSON::false(),
			delegate       => $link->{delegate}       ? JSON::true() : JSON::false(),
		);
		if ( defined( $link->{reboot_timeout} ) ) {
			$pinned{reboot_timeout} = $link->{reboot_timeout} + 0;
		}
		if ( defined( $link->{require} ) ) {
			$pinned{require} = '' . $link->{require};
		}
		push( @pinned, \%pinned );
	} ## end foreach my $link ( @{$clean} )

	return \@pinned;
} ## end sub pinned_links

=head2 signature_covers

Says if a job is covered by a template's signature, see L</SIGNING>.
Returns undef if it is, or why not.

- payload :: The template's payload, decoded.

- job_type, details :: The job's type and its details, cleaned up.

- run_timeout :: The job's run timeout, or undef.

- cmdb :: True if the job uses CMDB configs or env.

- matched :: Array ref of the instance hash refs it targets.

- links :: Optional chain links the job is made with, as a template keeps
them. If given, they must be those pinned, none if it pinned none.

    my $why = signature_covers( payload => $decoded, job_type => 'shell', details => $details,
        run_timeout => 60, cmdb => 0, matched => $matched );

=cut

sub signature_covers {
	my (%opts) = @_;

	my $payload = $opts{payload};
	return 'its job type is not the one signed' if ( $opts{job_type} // '' ) ne $payload->{job_type};
	my $json    = JSON->new->canonical(1);
	my $details = $opts{details} // {};
	if ( $json->encode($details) ne $json->encode( $payload->{job_details} // {} ) ) {
		my %without = %{$details};
		my $dry_run = delete( $without{dry_run} );
		if (   !$dry_run
			|| !$DRY_RUN_TYPES{ $payload->{job_type} }
			|| $json->encode( \%without ) ne $json->encode( $payload->{job_details} // {} ) )
		{
			return 'its details are not those signed';
		}
	} ## end if ( $json->encode($details) ne $json->encode...)
	if ( defined( $payload->{run_timeout} )
		&& ( !defined( $opts{run_timeout} ) || $opts{run_timeout} > $payload->{run_timeout} ) )
	{
		return 'its run timeout is longer than the ' . $payload->{run_timeout} . ' seconds signed';
	}
	return 'CMDB configs are not signed' if $opts{cmdb};
	if ( exists( $opts{links} ) ) {
		my $pinned = eval { pinned_links( $opts{links} ) };
		if ( !defined($pinned) || $json->encode($pinned) ne $json->encode( $payload->{links} // [] ) ) {
			return 'its chain links are not those signed';
		}
	}

	my %targets;
	foreach my $field (@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS) {
		my $target_key = $Monitoring::Sneck::DangerNoodle::Target::TARGET_KEYS{$field};
		$targets{$field} = $payload->{targets}{$target_key} // [];
	}
	$targets{group_targets_primary_only} = 1;
	$targets{needs_reboot}               = 0;
	my $compiled = Monitoring::Sneck::DangerNoodle::Target::compile_targets( \%targets );
	foreach my $instance ( @{ $opts{matched} // [] } ) {
		if ( !Monitoring::Sneck::DangerNoodle::Target::instance_matches( $compiled, $instance ) ) {
			return $instance->{full_name} . ' is not in the targets signed';
		}
	}

	return undef;
} ## end sub signature_covers

=head2 clean_links

Checks links as kept on a template or cron, see L</LINKS>, without
looking up the templates they name. Undef counts as none. Returns a
cleaned up array ref, each link with C<template> and every key of
L<Monitoring::Sneck::DangerNoodle::Jobs/validate_link> filled in,
followed by any problems.

    my ( $links, @errors ) = clean_links( [ { template => 'reboot' } ] );
    # ( [ { template => 'reboot', when => 'succeeded', after_reboot => JSON::false, reboot_timeout => undef, delay => 0,
    #       barrier => JSON::false, require => undef, only_succeeded => JSON::false, delegate => JSON::false } ] )

=cut

sub clean_links {
	my ($links) = @_;

	return ( [] ) if !defined($links);
	if ( ref($links) ne 'ARRAY' ) {
		return ( [], '"links" must be a array of chain links' );
	}
	my @errors;
	if ( scalar( @{$links} ) > $Monitoring::Sneck::DangerNoodle::Jobs::MAX_CHAIN_LINKS ) {
		push( @errors,
			'a chain may have at most ' . $Monitoring::Sneck::DangerNoodle::Jobs::MAX_CHAIN_LINKS . ' links' );
	}
	my %known
		= map { $_ => 1 } qw(template when after_reboot reboot_timeout delay barrier require only_succeeded delegate);
	my @clean;
	foreach my $index ( 0 .. $#{$links} ) {
		my $given  = $links->[$index];
		my $prefix = 'link ' . ( $index + 1 ) . ': ';
		if ( ref($given) ne 'HASH' ) {
			push( @errors, $prefix . 'must be a hash' );
			next;
		}
		foreach my $key ( sort( keys( %{$given} ) ) ) {
			push( @errors, $prefix . '"' . $key . '" is not a link key' ) if !$known{$key};
		}
		if ( !valid_name( $given->{template} ) ) {
			push( @errors, $prefix . '"template" must name a template' );
		}
		my ( $link, @link_errors ) = Monitoring::Sneck::DangerNoodle::Jobs::validate_link($given);
		push( @errors, map { $prefix . $_ } @link_errors );
		push( @clean,  { template => $given->{template}, %{$link} } );
	} ## end foreach my $index ( 0 .. $#{$links} )

	return ( \@clean, @errors );
} ## end sub clean_links

=head2 template_values

Returns a hash ref of the job columns of a Template row, as listed in
C<@JOB_FIELDS>.

    my $values = template_values($row);

=cut

sub template_values {
	my ($row) = @_;

	my %columns = $row->get_inflated_columns;

	my %values;
	foreach my $field (@JOB_FIELDS) {
		$values{$field} = $columns{$field};
	}

	return \%values;
} ## end sub template_values

=head2 stored_values

Returns the values of a template as stored, as L</clean_values> gives
them. That is L</template_values> plus C<min_interval> and
C<sign_until>, as C<YYYY-MM-DD HH:MM:SS+00> or undef.

    my $values = stored_values($row);

=cut

sub stored_values {
	my ($row) = @_;

	my $values = template_values($row);
	$values->{min_interval} = $row->min_interval;
	$values->{sign_until}   = $row->get_column('sign_until');
	if ( defined( $values->{sign_until} ) ) {
		$values->{sign_until} = strftime( '%Y-%m-%d %H:%M:%S+00', gmtime( parse_sign_until( $values->{sign_until} ) ) );
	}

	return $values;
} ## end sub stored_values

=head2 merge_values

Merges job values over template values, as described in
L</DESCRIPTION>, and returns a new hash ref. Undef or missing overrides
leave the template value alone. Dies if the job types differ. Keys not
in C<@JOB_FIELDS> are copied from the overrides as is.

    my $merged = merge_values(
        { job_type => 'shell', job_details => { run => 'uptime', env => { A => 1 } }, group_targets => ['web'] },
        { job_details => { env => { B => 2 } }, instance_targets => ['web-01'] },
    );
    # { job_type => 'shell', job_details => { run => 'uptime', env => { A => 1, B => 2 } },
    #   group_targets => ['web'], instance_targets => ['web-01'] }

=cut

sub merge_values {
	my ( $base, $overrides ) = @_;

	my %merged = %{ _clone($base) };

	foreach my $key ( keys( %{$overrides} ) ) {
		my $value = $overrides->{$key};
		next if !defined($value);

		if ( $key eq 'job_type' ) {
			if ( defined( $merged{job_type} ) && $merged{job_type} ne $value ) {
				die( 'job type "' . $value . '" does not match the template, which is ' . $merged{job_type} );
			}
			$merged{job_type} = $value;
		} elsif ( $key eq 'job_details' ) {
			if ( ref($value) ne 'HASH' ) {
				die('job details must be a hash');
			}
			my %details = %{ $merged{job_details} // {} };
			foreach my $detail ( keys( %{$value} ) ) {
				if (   $detail =~ /\A(?:env|files|secret_env|secret_files)\z/
					&& ref( $details{$detail} ) eq 'HASH'
					&& ref( $value->{$detail} ) eq 'HASH' )
				{
					my %merged_detail = %{ $details{$detail} };
					my $override_copy = _clone( $value->{$detail} );
					foreach my $name ( keys( %{$override_copy} ) ) {
						$merged_detail{$name} = $override_copy->{$name};
					}
					$details{$detail} = \%merged_detail;
				} else {
					$details{$detail} = _clone( $value->{$detail} );
				}
			} ## end foreach my $detail ( keys( %{$value} ) )
			$merged{job_details} = \%details;
		} else {
			$merged{$key} = _clone($value);
		}
	} ## end foreach my $key ( keys( %{$overrides} ) )

	return \%merged;
} ## end sub merge_values

# _clone
#
# Deep copies hashes and arrays, so merged values do not share refs with
# the template or overrides they came from.
#
# Args...
#   - value :: Anything. Hash and array refs are copied, other values,
#     such as JSON booleans, are returned as is.
#
# Returns the copy.
#
# Example...
#   my $copy = _clone( { env => { A => 1 }, list => [ 1, 2 ] } );
sub _clone {
	my ($value) = @_;

	if ( ref($value) eq 'ARRAY' ) {
		my @copy;
		foreach my $item ( @{$value} ) {
			push( @copy, _clone($item) );
		}
		return \@copy;
	}
	if ( ref($value) eq 'HASH' ) {
		my %copy;
		foreach my $key ( keys( %{$value} ) ) {
			$copy{$key} = _clone( $value->{$key} );
		}
		return \%copy;
	}
	return $value;
} ## end sub _clone

1;
