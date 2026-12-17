package Monitoring::Sneck::DangerNoodle::Cron;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use DateTime;
use DateTime::TimeZone;
use DateTime::TimeZone::Tzfile;
use DateTime::Event::Cron;
use JSON;
use Monitoring::Sneck::DangerNoodle::Names     qw(valid_name strip_error);
use Monitoring::Sneck::DangerNoodle::Target    ();
use Monitoring::Sneck::DangerNoodle::Inventory ();
use Monitoring::Sneck::DangerNoodle::Templates;
use Monitoring::Sneck::DangerNoodle::CMDB ();
use Monitoring::Sneck::DangerNoodle::Secrets;
use Monitoring::Sneck::DangerNoodle::Signing;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Cron - scheduled job creation

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Cron;

    my $cron = Monitoring::Sneck::DangerNoodle::Cron->new(
        schema => $schema,
        config => $dn->config,
        jobs   => $jobs,
    );

    my $values = $cron->clean_values(
        {
            name          => 'nightly-fetch',
            schedule      => '0 3 * * *',
            timezone      => 'America/Chicago',
            job_type      => 'sneck_fetch',
            group_targets => ['web'],
        }
    );
    my $row = $cron->save( $values, undef, 'nss:jdoe' );

    # called once a minute by the daemon
    my $fired = $cron->fire_due;

=head1 DESCRIPTION

A cron is a set of job values plus a schedule. When the schedule comes
due, the daemon creates a normal job from them, with C<cron_id> set
and C<created_by> set to C<cron:$name>. Targets are resolved when it
fires, so instances added later are picked up.

A cron may use a template, with its own values overriding it. Templates
are used live, so a change to one applies to the next run of every cron
using it. See L<Monitoring::Sneck::DangerNoodle::Templates>.

=head1 SCHEDULES

Schedules use the five standard cron fields, minute, hour, day of month,
month, and day of week. Each field takes C<*>, numbers, ranges such as
C<1-5>, steps such as C<*/15> or C<0-30/10>, and comma separated lists
of those. Month and day of week also take three letter names, such as
C<jan> or C<mon>. Day of week 0 and 7 are both Sunday. If both day of
month and day of week are limited, either matching is enough, same as
cron(8).

The macros below are also taken.

- @yearly, @annually :: C<0 0 1 1 *>

- @monthly :: C<0 0 1 * *>

- @weekly :: C<0 0 * * 0>

- @daily, @midnight :: C<0 0 * * *>

- @hourly :: C<0 * * * *>

Schedules are evaluated in the timezone of the cron, any name
L<DateTime::TimeZone> knows, such as C<UTC>, C<America/Chicago>, or
C<local> for the timezone of the daemon, read from F</etc/localtime>.
Times that do not exist due to a DST change are skipped. Times that
happen twice as DST ends run twice, other than for a schedule with a
fixed minute and hour, such as C<30 1 * * *>, which runs once, as
cron(8) does.

=head1 FIRING

Each due cron is handled as below, in order of when it was due.

- Missed :: If the daemon was down and one or more runs were missed, it
fires once if C<catch_up> is set, otherwise the missed runs are skipped.

- Overlap :: Unless C<allow_overlap> is set, it is skipped if the job
from the last run, or any job of its chain, is still pending or in
progress.

- Signed :: If jobs of its type need signatures, it is skipped unless the
cron is signed, see L</SIGNING>, with a status starting with
C<skipped, not signed>.

- Fire :: A job is created. If no instances match, the job is created
with the state no_targets.

In every case, C<last_run>, C<last_status>, and C<next_run> are updated.
C<next_run> is always the next match after now, never a past one.

=head1 SIGNING

A cron can be signed, so the jobs it makes run without each needing to
be signed. Its payload is built the same way as a job's, see
L<Monitoring::Sneck::DangerNoodle::Signing>, as an exact JSON string with
the keys below.

- kind :: C<cron>.

- version :: 1.

- cron_id :: The cron ID.

- job_type, job_details :: What it runs, with the template merged in.

- targets :: Hash of C<slugs>, C<groups>, C<instances>, C<os>,
C<os_releases>, and C<kernels>, its target patterns. Group patterns only
match primary groups.

- min_interval :: The fewest seconds agents allow between its runs.

- not_after :: Seconds since the epoch from C<sign_until>, or null for
no expiry.

- salt, secrets :: The salt, and C<env> and C<files>, hashes of the names
to the salted hashes of the secret values it uses, made the same way as
for jobs.

- links :: Only if it has chain links, as for a template, see
L<Monitoring::Sneck::DangerNoodle::Templates/pinned_links>. It can only
be signed if the template of each link whose type needs signing is
validly signed, as each link's job is covered by its own template's
signature, nobody being there to sign it when the cron fires.

Agents check everything there themselves, so a cron may only have what
they can check:

- No secondary group targets, CMDB var targets, or needs_reboot.

- No CMDB configs, as they differ per instance. So none of
service_config, package_config, files_deploy, user_config,
kernel_config, repo_config, mount_config, zfs_config, time_config,
network_config,
boot_config, share_config, bmc_config, logging_config, dhcp_server_config, locale_config, or ensure, which hand out each
instance's own config, nor a multi job with a step of those types.

- No keyring_update, as its keys are only filled in when it fires.

Its schedule may not fire more often than C<min_interval>, default
3600, and when signing is in use, see C<required_signatures>, that is
checked on every save.

When it fires, the payload is built again. If it is the same as the one
signed, has enough signers, and has not passed C<sign_until>, the job is
made with the cron's payload and signatures, so is not held. Otherwise,
if jobs of its type need signatures, the run is skipped. Any change to
what is signed, including to its template or the secrets it uses, means
signing it again, while changes to its schedule, timezone, name, and the
like do not.

=head1 METHODS

=head2 new

Returns a new object. Dies if C<schema>, C<config>, or C<jobs> is
missing.

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- config :: The config hash ref from L<Monitoring::Sneck::DangerNoodle>.

- jobs :: A L<Monitoring::Sneck::DangerNoodle::Jobs> object.

- templates :: Optional L<Monitoring::Sneck::DangerNoodle::Templates>
object. One is made if not given.

    my $cron = Monitoring::Sneck::DangerNoodle::Cron->new(
        schema => $schema,
        config => $dn->config,
        jobs   => $jobs,
    );

=cut

our %MACROS = (
	'@yearly'   => '0 0 1 1 *',
	'@annually' => '0 0 1 1 *',
	'@monthly'  => '0 0 1 * *',
	'@weekly'   => '0 0 * * 0',
	'@daily'    => '0 0 * * *',
	'@midnight' => '0 0 * * *',
	'@hourly'   => '0 * * * *',
);

# Each field as [ name, min, max, names ], names being a hash ref of
# lower case names to numbers.
my @FIELDS = (
	[ 'minute',       0, 59 ],
	[ 'hour',         0, 23 ],
	[ 'day of month', 1, 31 ],
	[
		'month', 1, 12,
		{
			jan => 1,
			feb => 2,
			mar => 3,
			apr => 4,
			may => 5,
			jun => 6,
			jul => 7,
			aug => 8,
			sep => 9,
			oct => 10,
			nov => 11,
			dec => 12
		}
	],
	[ 'day of week', 0, 7, { sun => 0, mon => 1, tue => 2, wed => 3, thu => 4, fri => 5, sat => 6 } ],
);

# How far behind a run may be before it counts as missed, as the timer
# fires once a minute.
my $MISSED_GRACE = 60;

# The file the local timezone is read from. Changeable for tests.
our $LOCALTIME_FILE = '/etc/localtime';

# The last local timezone read, as { stamp => "$dev:$ino:$mtime:$size", zone => $object },
# so the file is only parsed again when it changes.
my %local_timezone_cache;

# The columns of a cron that are not job values.
our @CRON_FIELDS = qw(schedule timezone enabled catch_up allow_overlap min_interval sign_until);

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

	$self->{templates} = $opts{templates} // Monitoring::Sneck::DangerNoodle::Templates->new(
		schema => $opts{schema},
		config => $opts{config},
		jobs   => $opts{jobs},
	);

	return $self;
} ## end sub new

=head2 clean_values

Validates the args for creating or editing a cron and returns a hash
ref of column values. Dies listing every problem.

The first arg is a hash ref of the keys below. The second is the
existing Cron row when editing, in which case keys not given keep their
current value.

- name :: Required. Same rules as slug names.

- schedule :: Required. See L</SCHEDULES>.

- timezone :: Defaults to UTC.

- template :: Name of a template to use, or undef to stop using one.
When it stops using one, the template's values are copied in, so it
keeps doing the same thing.

- job_type, job_details :: The job type, and its details. See
L<Monitoring::Sneck::DangerNoodle::Jobs/validate_details>. The type is
required unless a template is used.

- slug_targets, group_targets, instance_targets, os_targets,
os_release_targets, kernel_targets, group_targets_primary_only,
needs_reboot, var_targets, inventory_targets :: Target patterns and flags, as for L<Monitoring::Sneck::DangerNoodle::Jobs/resolve_targets>.
Between these and the template, at least one is required.

- reset :: Array ref of job columns to clear, so the template's value is
used again. Only for crons using a template.

- enabled :: Defaults to true.

- min_interval :: Seconds agents allow between runs of it when it is
signed. Defaults to 3600. See L</SIGNING>.

- sign_until :: Optional time its signature runs out, anything
PostgreSQL takes, or C<""> for never. It is signed, so changing it means
signing again.

- catch_up :: Fire once after missed runs. Defaults to true.

- allow_overlap :: Fire even if the last job, or any job of its chain,
is still running. Defaults to false.

- description, note, ticket_id :: Optional strings, copied to each job.

- pickup_timeout, run_timeout :: Optional seconds, copied to each job.

- stream :: If true, jobs it creates stream their output. Defaults to
false.

- skip_offline :: If true, jobs it creates leave out offline instances.
Defaults to false.

- canary, canary_count, batch, spread_by, max_failures, sneckary,
sneckary_timeout, verify_gate, soak, soak_fail :: Run the jobs it creates
in stages. See L<Monitoring::Sneck::DangerNoodle::Jobs/STAGES> and
L<Monitoring::Sneck::DangerNoodle::Jobs/SOAK>.

- cmdb_files, cmdb_env, cmdb_env_prefix, allow_missing_cmdb,
default_cmdb :: Hand each instance its own config from the CMDB. See
L<Monitoring::Sneck::DangerNoodle::CMDB/JOBS>.

- links :: Chain links each job it makes is followed by, see
L<Monitoring::Sneck::DangerNoodle::Templates/LINKS>. Undef with a
template takes the template's, and an empty array none.

When a template is used, the job columns hold only what the cron
overrides and are undef otherwise. See
L<Monitoring::Sneck::DangerNoodle::Templates> for how they are merged.

    my $values = $cron->clean_values( { schedule => '*/5 * * * *' }, $row );

=cut

sub clean_values {
	my ( $self, $args, $row ) = @_;

	if ( ref($args) ne 'HASH' ) {
		die('args must be a hash');
	}

	my @job_fields = @Monitoring::Sneck::DangerNoodle::Templates::JOB_FIELDS;

	my %values;
	if ( defined($row) ) {
		my %current = $row->get_inflated_columns;
		foreach my $column ( 'name', @CRON_FIELDS, @job_fields, 'template_id' ) {
			$values{$column} = $current{$column};
		}
	} else {
		%values = (
			timezone      => 'UTC',
			enabled       => 1,
			catch_up      => 1,
			allow_overlap => 0,
		);
	}

	my @errors;

	if ( exists( $args->{template} ) ) {
		if ( defined( $args->{template} ) ) {
			my $template = eval { $self->{templates}->find( $args->{template} ) };
			if ($EVAL_ERROR) {
				push( @errors, strip_error($EVAL_ERROR) );
			} else {
				$values{template_id} = $template->id;
			}
		} elsif ( defined( $values{template_id} ) ) {
			# Copy in what the template provided, so it keeps doing the same thing.
			my $effective = $self->effective( \%values );
			foreach my $column (@job_fields) {
				$values{$column} = $effective->{$column};
			}
			$values{template_id} = undef;
		}
	} ## end if ( exists( $args->{template} ) )

	foreach my $key ( 'name', @CRON_FIELDS, @job_fields ) {
		$values{$key} = $args->{$key} if exists( $args->{$key} );
	}

	if ( defined( $args->{reset} ) ) {
		my %resettable;
		foreach my $field (@job_fields) {
			next if $field eq 'job_type';
			$resettable{$field} = 1;
		}
		if ( ref( $args->{reset} ) ne 'ARRAY' ) {
			push( @errors, '"reset" must be a array' );
		} elsif ( !defined( $values{template_id} ) ) {
			push( @errors, '"reset" is only for crons using a template' );
		} else {
			foreach my $column ( @{ $args->{reset} } ) {
				if ( !defined($column) || !$resettable{$column} ) {
					push( @errors,
							  'can not reset "'
							. ( $column // '' )
							. '", must be one of: '
							. join( ', ', sort( keys(%resettable) ) ) );
					next;
				}
				$values{$column} = undef;
			} ## end foreach my $column ( @{ $args->{reset} } )
		} ## end else [ if ( ref( $args->{reset} ) ne 'ARRAY' ) ]
	} ## end if ( defined( $args->{reset} ) )

	if ( !valid_name( $values{name} ) ) {
		push( @errors, 'cron name "' . ( $values{name} // '' ) . '" is not valid' );
	} else {
		my $existing = $self->{schema}->resultset('Cron')->find( { name => $values{name} } );
		if ( defined($existing) && ( !defined($row) || $existing->id != $row->id ) ) {
			push( @errors, 'a cron named "' . $values{name} . '" already exists' );
		}
	}

	foreach my $flag (qw(enabled catch_up allow_overlap)) {
		if ( $values{$flag} ) {
			$values{$flag} = 1;
		} else {
			$values{$flag} = 0;
		}
	}

	eval { $values{schedule} = normalize_schedule( $values{schedule} ); };
	push( @errors, strip_error($EVAL_ERROR) ) if $EVAL_ERROR;

	eval { $values{timezone} = validate_timezone( $values{timezone} ); };
	push( @errors, strip_error($EVAL_ERROR) ) if $EVAL_ERROR;

	$values{min_interval} //= 3600;
	if ( ref( $values{min_interval} ) || $values{min_interval} !~ /\A[1-9][0-9]*\z/ ) {
		push( @errors, '"min_interval" must be a positive integer of seconds' );
	} elsif ( !defined( $errors[0] )
		&& ( $self->{config}{required_signatures} || ( defined($row) && defined( $row->signing->[0] ) ) ) )
	{
		my $problem = schedule_too_often( $values{schedule}, $values{timezone}, $values{min_interval} );
		push( @errors, $problem ) if defined($problem);
	}
	if ( defined( $values{sign_until} ) && !ref( $values{sign_until} ) && $values{sign_until} eq '' ) {
		$values{sign_until} = undef;
	} elsif ( defined( $values{sign_until} ) && !$self->{schema}->valid_time( $values{sign_until} ) ) {
		push( @errors, '"sign_until" is not a valid time' );
	}

	if ( !defined( $values{template_id} ) ) {
		$values{job_details} //= {};
		foreach my $key (@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS) {
			$values{$key} //= [];
		}
		$values{group_targets_primary_only} //= 0;
		$values{needs_reboot}               //= 0;
		$values{var_targets}                //= {};
		$values{inventory_targets}          //= [];
		$values{stream}                     //= 0;
		$values{skip_offline}               //= 0;
		$values{canary}                     //= [];
		$values{sneckary}                   //= [];
		$values{verify_gate}                //= 0;
		$values{cmdb_files}                 //= {};
		$values{cmdb_env}                   //= 0;
		$values{allow_missing_cmdb}         //= 0;
	} ## end if ( !defined( $values{template_id} ) )
	if ( defined( $values{links} ) ) {
		my ( $links, @link_errors ) = Monitoring::Sneck::DangerNoodle::Templates::clean_links( $values{links} );
		$values{links} = $links;
		push( @errors, @link_errors );
	}
	push( @errors, Monitoring::Sneck::DangerNoodle::Jobs::validate_stages( \%values ) );
	push( @errors, Monitoring::Sneck::DangerNoodle::CMDB::validate_job_values( \%values ) );
	foreach my $flag (qw(group_targets_primary_only needs_reboot stream skip_offline verify_gate)) {
		next if !defined( $values{$flag} );
		if ( $values{$flag} ) {
			$values{$flag} = 1;
		} else {
			$values{$flag} = 0;
		}
	}
	eval { Monitoring::Sneck::DangerNoodle::Target::validate_vars( $values{var_targets} ); };
	push( @errors, strip_error($EVAL_ERROR) ) if $EVAL_ERROR;
	eval { Monitoring::Sneck::DangerNoodle::Inventory::validate_iwheres( $values{inventory_targets} ); };
	push( @errors, strip_error($EVAL_ERROR) ) if $EVAL_ERROR;
	foreach my $key (@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS) {
		if ( defined( $values{$key} ) && ref( $values{$key} ) ne 'ARRAY' ) {
			push( @errors, '"' . $key . '" must be a array' );
		}
	}

	if ( !defined( $errors[0] ) ) {
		eval {
			my $effective = $self->effective( \%values );
			my @checked   = $self->{templates}->check_job_values($effective);
			my $details   = $checked[0];
			if ( defined( $values{template_id} ) ) {
				# The job type always comes from the template.
				$values{job_type} = undef;
			} else {
				$values{job_details} = $details;
			}
		};
		push( @errors, strip_error($EVAL_ERROR) ) if $EVAL_ERROR;
	} ## end if ( !defined( $errors[0] ) )

	if ( defined( $errors[0] ) ) {
		die( join( "\n", @errors ) );
	}

	return \%values;
} ## end sub clean_values

=head2 effective

Returns a hash ref of the job values a cron uses, the template merged
with the cron's overrides if it uses one, otherwise just its own. Takes
a Cron row or a hash ref from L</clean_values>. Dies if its template no
longer exists or the job types differ.

    my $values = $cron->effective($row);
    # { job_type => 'shell', job_details => { run => 'uptime' }, group_targets => ['web'], ... }

=cut

sub effective {
	my ( $self, $values ) = @_;

	if ( ref($values) ne 'HASH' ) {
		my %columns = $values->get_inflated_columns;
		$values = \%columns;
	}

	my %own;
	foreach my $field (@Monitoring::Sneck::DangerNoodle::Templates::JOB_FIELDS) {
		$own{$field} = $values->{$field};
	}
	if ( !defined( $values->{template_id} ) ) {
		foreach my $key (@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS) {
			$own{$key} //= [];
		}
		$own{var_targets}       //= {};
		$own{inventory_targets} //= [];
		$own{links}             //= [];
		return \%own;
	}

	my $template = $self->{schema}->resultset('Template')->find( $values->{template_id} );
	if ( !defined($template) ) {
		die( 'template ID ' . $values->{template_id} . ' no longer exists' );
	}

	my $template_values = Monitoring::Sneck::DangerNoodle::Templates::template_values($template);

	return Monitoring::Sneck::DangerNoodle::Templates::merge_values( $template_values, \%own );
} ## end sub effective

=head2 matched_instances

Returns an array ref of the instances matching the targets of a cron, as
from L<Monitoring::Sneck::DangerNoodle::Jobs/resolve_targets>. Takes a
Cron row or a hash ref from L</clean_values>, and uses L</effective>.

The optional second arg is an array ref from
L<Monitoring::Sneck::DangerNoodle::Jobs/instances> to reuse.

    my $matched = $cron->matched_instances($row);

=cut

sub matched_instances {
	my ( $self, $values, $instances ) = @_;

	my $effective = $self->effective($values);

	my %resolve_args = (
		var_targets                => $effective->{var_targets},
		inventory_targets          => $effective->{inventory_targets},
		group_targets_primary_only => $effective->{group_targets_primary_only},
		needs_reboot               => $effective->{needs_reboot},
		instances                  => $instances,
	);
	foreach my $field (@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS) {
		$resolve_args{$field} = $effective->{$field};
	}

	return $self->{jobs}->resolve_targets(%resolve_args);
} ## end sub matched_instances

=head2 payload

Builds the signing payload of a cron as it is now, see L</SIGNING>.
Takes a Cron row and the salt, a new one being made if not given. Dies
saying why if it cannot be signed.

    my $payload = $cron->payload($row);

=cut

sub payload {
	my ( $self, $row, $salt ) = @_;

	my $effective = $self->effective($row);
	my $job_type  = $effective->{job_type} // '';
	my @problems;
	# keyring_update is listed first, before the target checks.
	if ( $job_type eq 'keyring_update' ) {
		push( @problems, 'keyring_update crons can not be signed, as their keys are only filled in when they fire' );
	}
	my $var_targets = $effective->{var_targets} // {};
	if ( %{$var_targets} ) {
		push( @problems, 'CMDB var targets can not be checked by agents' );
	}
	push( @problems, 'inventory targets can not be checked by agents' )
		if defined( ( $effective->{inventory_targets} // [] )->[0] );
	push( @problems, 'needs_reboot can not be checked by agents' ) if $effective->{needs_reboot};
	my $cmdb_files = $effective->{cmdb_files} // {};
	if ( %{$cmdb_files} || $effective->{cmdb_env} ) {
		push( @problems, 'CMDB configs differ per instance, so can not be signed' );
	}
	my $own_config = Monitoring::Sneck::DangerNoodle::Templates::own_config_problem( $job_type, 'crons' );
	push( @problems, $own_config ) if defined($own_config);

	if ( $job_type eq 'multi' ) {
		my $job_details = $effective->{job_details} // {};
		my $steps       = $job_details->{steps}     // [];
		foreach my $step ( @{$steps} ) {
			my $step_type = $step->{job_type} // '';
			next if !defined( Monitoring::Sneck::DangerNoodle::Templates::own_config_problem( $step_type, 'crons' ) );
			push( @problems,
					  'step '
					. $step->{name} . ' is '
					. $step->{job_type}
					. ', which hands out each instance\'s own config, so can not be signed' );
		} ## end foreach my $step ( @{$steps} )
	} ## end if ( $job_type eq 'multi' )
	my $group_targets = $effective->{group_targets} // [];
	if ( defined( $group_targets->[0] ) && !$effective->{group_targets_primary_only} ) {
		push( @problems, 'group targets must be primary only, as agents do not know their secondary groups' );
	}
	my $too_often = schedule_too_often( $row->schedule, $row->timezone, $row->min_interval );
	push( @problems, $too_often ) if defined($too_often);
	# Its links' jobs need their templates' signatures, as nobody is there to
	# sign them when it fires.
	my $links = eval { Monitoring::Sneck::DangerNoodle::Templates::pinned_links( $effective->{links} ) };
	if ( !defined($links) ) {
		push( @problems, strip_error($EVAL_ERROR) );
		$links = [];
	}
	foreach my $link ( @{$links} ) {
		my $linked = $self->{schema}->resultset('Template')->find( { name => $link->{template} } );
		if ( !defined($linked) ) {
			push( @problems, 'its link to template ' . $link->{template} . ' names one that does not exist' );
			next;
		}
		next if !$self->{jobs}->signatures_required( $linked->job_type, $linked->job_details );
		my $state = $self->{templates}->signature_status($linked)->{state};
		if ( $state ne 'valid' ) {
			push( @problems,
				'its link to template ' . $link->{template} . ' is not validly signed, so its jobs would be held' );
		}
	} ## end foreach my $link ( @{$links} )

	if ( defined( $problems[0] ) ) {
		die( 'cron ' . $row->name . ' can not be signed: ' . join( ', ', @problems ) . "\n" );
	}

	$salt //= Monitoring::Sneck::DangerNoodle::Signing::new_salt();
	my $secrets = Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $self->{schema}, config => $self->{config} );
	my $values  = $secrets->values_for( $effective->{job_details} );
	my $not_after;
	my $sign_until = $row->sign_until;
	$not_after = $self->{schema}->epoch_of($sign_until) + 0 if defined($sign_until);

	my %targets;
	foreach my $field (@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS) {
		my $target_key = $Monitoring::Sneck::DangerNoodle::Target::TARGET_KEYS{$field};
		$targets{$target_key} = $effective->{$field} // [];
	}

	my %payload = (
		kind         => 'cron',
		version      => 1,
		cron_id      => $row->id + 0,
		job_type     => '' . $effective->{job_type},
		job_details  => $effective->{job_details} // {},
		targets      => \%targets,
		min_interval => $row->min_interval + 0,
		not_after    => $not_after,
		salt         => $salt,
		secrets      => Monitoring::Sneck::DangerNoodle::Signing::server_data_hashes( $salt, {}, $values ),
	);
	# Only there with links, so signatures from before links still match.
	$payload{links} = $links if defined( $links->[0] );

	return JSON->new->ascii->canonical(1)->encode( \%payload );
} ## end sub payload

=head2 signature_status

Returns how a cron's signature stands as a hash ref with the keys below.

- state :: C<unsigned>, C<valid>, C<short> (signed by too few),
C<changed> (what is signed has changed since), or C<expired>.

- problem :: Why it is not C<valid>, or undef.

- signers, required :: How many it counts as and how many jobs of its
type need, at least 1.

- payload :: The signed payload, decrypted, or undef.

    my $status = $cron->signature_status($row);
    print $status->{state} . "\n";

=cut

sub signature_status {
	my ( $self, $row ) = @_;

	my $effective = eval { $self->effective($row) };
	if ( !defined($effective) ) {
		$effective = {};
	}
	my $required = $self->{jobs}->signatures_required( $effective->{job_type}, $effective->{job_details} );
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

	my $secrets = Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $self->{schema}, config => $self->{config} );
	$status{payload} = $secrets->unseal( 'cron ' . $row->id, $row->signed_payload );
	my $current = eval {
		my $signed_payload = JSON->new->decode( $status{payload} );
		$self->payload( $row, $signed_payload->{salt} );
	};
	if ( !defined($current) ) {
		# Only the newlines are trimmed, the location is kept.
		my $error = $EVAL_ERROR;
		$error =~ s/\n+\z//;
		$status{state}   = 'changed';
		$status{problem} = $error;
		return \%status;
	}
	if ( $current ne $status{payload} ) {
		$status{state}   = 'changed';
		$status{problem} = 'what is signed has changed since it was signed';
		return \%status;
	}

	my $decoded_current = JSON->new->decode($current);
	my $not_after       = $decoded_current->{not_after};
	if ( defined($not_after) && $not_after < time ) {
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

Adds a signature to a cron. The payload must be what L</payload> builds
for it now, with its salt. If it is not the payload already signed, the
old signatures are dropped, as they are for something else. Returns a
hash ref of C<signers>, C<required>, and C<state>, as
L</signature_status> gives them. Dies if the payload is not current or
the signature is bad, see
L<Monitoring::Sneck::DangerNoodle::Jobs/signature_entry>.

- row :: The Cron row.

- payload :: The payload signed.

- signature :: The signature.

- who, user :: Who is signing, and their user name.

    my $signed = $cron->sign( $row, $payload, $signature, 'nss:jdoe', 'jdoe' );

=cut

sub sign {
	my ( $self, $row, $payload, $signature, $who, $user ) = @_;

	my $decoded = eval { JSON->new->decode( $payload // '' ) };
	if ( ref($decoded) ne 'HASH' || !defined( $decoded->{salt} ) ) {
		die("the payload is not a cron signing payload\n");
	}
	if ( $self->payload( $row, $decoded->{salt} ) ne $payload ) {
		die( 'cron ' . $row->name . " has changed since that payload was made, sign it again\n" );
	}

	my $secrets = Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $self->{schema}, config => $self->{config} );
	my $stored;
	if ( defined( $row->signed_payload ) ) {
		$stored = $secrets->unseal( 'cron ' . $row->id, $row->signed_payload );
	}
	my @signing;
	if ( defined($stored) && $stored eq $payload ) {
		@signing = @{ $row->signing };
	}
	my $entry = $self->{jobs}->signature_entry( $payload, $signature, $who, $user, \@signing, 'cron ' . $row->name );
	push( @signing, $entry );

	my $schema = $self->{schema};
	$schema->txn_by(
		$who,
		sub {
			$row->update(
				{ signed_payload => $secrets->seal( 'cron ' . $row->id, $payload ), signing => \@signing } );
		}
	);

	my $status = $self->signature_status($row);

	return { signers => $status->{signers}, required => $status->{required}, state => $status->{state} };
} ## end sub sign

=head2 save

Creates or updates a cron from L</clean_values>. Returns the row.

C<next_run> is set from now when creating, when the schedule, timezone,
or enabled flag changes, and cleared when disabled.

- values :: Hash ref from L</clean_values>.

- row :: The existing Cron row to update, or undef to create one.

- who :: Who made the change, for C<created_by> and history.

    my $row = $cron->save( $values, undef, 'nss:jdoe' );

=cut

sub save {
	my ( $self, $values, $row, $who ) = @_;

	my %columns = %{$values};

	my $reschedule = 1;
	if ( defined($row) ) {
		$reschedule = 0;
		foreach my $column (qw(schedule timezone)) {
			$reschedule = 1 if $row->get_column($column) ne $columns{$column};
		}
		# The stored value may be in the DB form, such as true/false.
		my $stored_enabled = 0;
		if ( $row->enabled ) {
			$stored_enabled = 1;
		}
		$reschedule = 1 if $stored_enabled != $columns{enabled};
	} ## end if ( defined($row) )

	if ($reschedule) {
		if ( $columns{enabled} ) {
			$columns{next_run} = \[ 'to_timestamp(?)', next_run_time( $columns{schedule}, $columns{timezone}, time ) ];
		} else {
			$columns{next_run} = undef;
		}
	}

	return $self->{schema}->save_row( 'Cron', \%columns, $row, $who );
} ## end sub save

=head2 remove

Deletes a cron. Jobs it created are kept, with C<cron_id> cleared.

- row :: The Cron row.

- who :: Who removed it, recorded as who changed it. Optional.

    $cron->remove( $row, 'nss:jdoe' );

=cut

sub remove {
	my ( $self, $row, $who ) = @_;

	$self->{schema}->remove_row( $row, $who );

	return;
} ## end sub remove

=head2 fire_due

Fires every enabled cron whose C<next_run> has passed, as described in
L</FIRING>. Takes an optional epoch time to use as now, for testing.
Returns an array ref of hash refs with the keys below, one per cron
handled.

- id :: The cron ID.

- name :: The cron name.

- job_id :: The ID of the job created, or undef if none was.

- status :: What happened, as also saved to C<last_status>.

    foreach my $fired ( @{ $cron->fire_due } ) {
        print $fired->{name} . ': ' . $fired->{status} . "\n";
    }

=cut

sub fire_due {
	my ( $self, $now ) = @_;

	$now //= time;

	my $schema = $self->{schema};

	# Should only happen if next_run was cleared by hand.
	my $unscheduled = $schema->resultset('Cron')->search( { enabled => 1, next_run => undef } );
	while ( my $row = $unscheduled->next ) {
		my $next = eval { next_run_time( $row->schedule, $row->timezone, $now ) };
		$row->update( { next_run => \[ 'to_timestamp(?)', $next ] } ) if defined($next);
	}

	my @fired;
	my $due = $schema->resultset('Cron')->search(
		{ enabled => 1, next_run => { '<=' => \[ 'to_timestamp(?)', $now ] } },
		{
			'+select' => [ \'extract(epoch FROM next_run)' ],
			'+as'     => ['next_run_epoch'],
			order_by  => [ 'next_run', 'id' ],
		}
	);
	foreach my $row ( $due->all ) {
		push( @fired, $self->_fire( $row, $now ) );
	}

	return \@fired;
} ## end sub fire_due

# _fire
#
# Handles a single due cron, as described under FIRING in the POD. Creates
# the job unless the run is a missed one with catch_up off or would
# overlap the last job, then updates last_run, last_status, last_job_id,
# and next_run.
#
# Args...
#   - row :: The Cron row, fetched with next_run_epoch, the epoch time
#     of next_run, as a extra column.
#   - now :: The epoch time to treat as now.
#
# Returns a hash ref with id, name, job_id, and status, as documented for
# fire_due. job_id is undef if no job was created.
#
# Example...
#   $self->_fire( $row, time );
#   # { id => 3, name => 'nightly-fetch', job_id => 41, status => 'created job 41' }
sub _fire {
	my ( $self, $row, $now ) = @_;

	my $schema = $self->{schema};
	my %result = ( id => $row->id, name => $row->name, job_id => undef );

	my $missed = 0;
	my $after_due
		= eval { next_run_time( $row->schedule, $row->timezone, int( $row->get_column('next_run_epoch') ) ) };
	if ( defined($after_due) && $after_due + $MISSED_GRACE <= $now ) {
		$missed = 1;
	}

	my $running;
	if ( !$row->allow_overlap && defined( $row->last_job_id ) ) {
		# Or any job of its chain, which may run on long after the first.
		$running = $schema->resultset('Job')->search(
			{
				-or   => [ { id => $row->last_job_id }, { chain_head_id => $row->last_job_id } ],
				state => [ 'pending',                   'in_progress' ],
			},
			{ order_by => [ { -asc => 'chain_position' }, { -asc => 'id' } ], rows => 1 }
		)->single;
	} ## end if ( !$row->allow_overlap && defined( $row...))

	if ( $missed && !$row->catch_up ) {
		$result{status} = 'skipped missed runs, catch_up is off';
	} elsif ( defined($running) ) {
		$result{status} = 'skipped, job ' . $running->id . ' is still ' . $running->state;
	} else {
		my $signed = eval { $self->signature_status($row) };
		if ( !defined($signed) ) {
			$signed = { state => 'unsigned', problem => strip_error($EVAL_ERROR) };
		}
		my $effective = eval { $self->effective($row) };
		if ( !defined($effective) ) {
			$effective = {};
		}
		my $needed = $self->{jobs}->signatures_required( $effective->{job_type}, $effective->{job_details} );
		my $cron_signed;
		if ( $signed->{state} eq 'valid' ) {
			$cron_signed = { payload => $signed->{payload}, signing => $row->signing };
		}
		my $job;
		if ( $needed && !defined($cron_signed) ) {
			$result{status} = 'skipped, not signed: ' . $signed->{problem};
		} else {
			$job = eval {
				my $fresh_effective = $self->effective($row);
				my %create_args     = (
					name        => $row->name,
					created_by  => 'cron:' . $row->name,
					cron_id     => $row->id,
					template_id => $row->template_id,
				);
				foreach my $field (@Monitoring::Sneck::DangerNoodle::Templates::JOB_FIELDS) {
					$create_args{$field} = $fresh_effective->{$field};
				}
				$create_args{links} = [ $self->{templates}->resolve_links( $fresh_effective->{links} ) ];
				# Links are covered by their own templates' signatures, if any.
				foreach my $link ( @{ $create_args{links} } ) {
					$link->{template_signature} = sub {
						my ($link_opts) = @_;
						return $self->{templates}->signature_for( opts => $link_opts );
					};
				}
				if ( defined($cron_signed) ) {
					$create_args{cron_signed} = $cron_signed;
				}
				$self->{jobs}->create(%create_args);
			};
			if ( !defined($job) ) {
				$result{status} = 'failed: ' . strip_error($EVAL_ERROR);
			}
		} ## end else [ if ( $needed && !defined($cron_signed) ) ]
		if ( defined($job) ) {
			$result{job_id} = $job->id;
			$result{status} = 'created job ' . $job->id;
			$result{status} .= ', caught up after missed runs' if $missed;
			$result{status} .= ', no targets matched'          if $job->state eq 'no_targets';
			my $held_links
				= $schema->resultset('Job')
				->search( { chain_head_id => $job->id, chain_position => { '>' => 0 }, awaiting_signatures => 1 } )
				->count;
			$result{status} .= ', ' . $held_links . ' chain link(s) held for signatures' if $held_links;
		} ## end if ( defined($job) )
	} ## end else [ if ( $missed && !$row->catch_up ) ]

	my $next = eval { next_run_time( $row->schedule, $row->timezone, $now ) };
	if ( !defined($next) ) {
		$result{status} .= '; failed to find the next run: ' . strip_error($EVAL_ERROR);
	}

	my %update = (
		last_run    => \[ 'to_timestamp(?)', $now ],
		last_status => $result{status},
		next_run    => undef,
	);
	if ( defined($next) ) {
		$update{next_run} = \[ 'to_timestamp(?)', $next ];
	}
	$update{last_job_id} = $result{job_id} if defined( $result{job_id} );

	$schema->txn_by(
		'cron:' . $row->name,
		sub {
			$schema->resultset('Cron')->search( { id => $row->id } )->update( \%update );
		}
	);

	return \%result;
} ## end sub _fire

=head1 FUNCTIONS

=head2 normalize_schedule

Checks a schedule and returns it with extra whitespace removed and
macros lower cased. Dies if it is not valid. See L</SCHEDULES>.

    my $schedule = normalize_schedule('*/15  *  * * mon-fri');    # '*/15 * * * mon-fri'

=cut

sub normalize_schedule {
	my ($schedule) = @_;

	if ( !defined($schedule) || ref($schedule) ) {
		die('"schedule" is required and must be a string');
	}

	$schedule =~ s/\A\s+//;
	$schedule =~ s/\s+\z//;
	$schedule =~ s/\s+/ /g;

	if ( $schedule =~ /\A@/ ) {
		my $macro = lc($schedule);
		if ( !defined( $MACROS{$macro} ) ) {
			die( 'unknown schedule macro "' . $schedule . '"' );
		}
		return $macro;
	}

	# Dies on problems the field checks miss, such as Feb 31.
	_event( _numeric_schedule($schedule) );

	return $schedule;
} ## end sub normalize_schedule

=head2 validate_timezone

Returns the timezone name if it can be used, otherwise dies saying why.
Names are checked against L<DateTime::TimeZone>, except C<local>, which
is read from F</etc/localtime>, the file libc uses.

    validate_timezone('America/Chicago');

=cut

sub validate_timezone {
	my ($timezone) = @_;

	_timezone_object($timezone);

	return $timezone;
}

# _timezone_object
#
# Turns a timezone name into the object DateTime wants. Named zones come
# from DateTime::TimeZone. C<local> is read from /etc/localtime, or
# $LOCALTIME_FILE, via DateTime::TimeZone::Tzfile, instead of
# DateTime::TimeZone's guessing, which fails if /etc/localtime is a copy
# that no longer matches anything in /usr/share/zoneinfo. The parsed
# file is cached until its inode, mtime, or size changes.
#
# Args...
#   - timezone :: A timezone name, such as 'UTC', 'America/Chicago', or
#     'local'.
#
# Returns a DateTime::TimeZone or DateTime::TimeZone::Tzfile object.
# Dies if the name is missing or unknown, or if 'local' can not be
# read, with the error saying why and, for a missing file, how to set it.
#
# Example...
#   my $zone = _timezone_object('local');
#   my $time = DateTime->from_epoch( epoch => time, time_zone => $zone );
sub _timezone_object {
	my ($timezone) = @_;

	if ( !defined($timezone) || ref($timezone) || $timezone eq '' ) {
		die('"timezone" must be a timezone name');
	}

	if ( $timezone ne 'local' ) {
		my $zone = eval { DateTime::TimeZone->new( name => $timezone ) };
		if ( !$zone ) {
			die( 'unknown timezone "' . $timezone . '"' );
		}
		return $zone;
	}

	my @stat = stat($LOCALTIME_FILE);
	if ( !@stat ) {
		if ( !$OS_ERROR{ENOENT} ) {
			die( 'can not use the local timezone, ' . $LOCALTIME_FILE . ' can not be read: ' . $OS_ERROR );
		}
		my $error = 'can not use the local timezone, ' . $LOCALTIME_FILE . ' does not exist';
		if ( $OSNAME eq 'freebsd' ) {
			$error .= ', run tzsetup to set it';
		} else {
			$error .= ', set it with timedatectl set-timezone or link it to a zone in /usr/share/zoneinfo';
		}
		die($error);
	} ## end if ( !@stat )

	# Fields of stat: 0 device, 1 inode, 7 size, 9 mtime.
	my $device = $stat[0];
	my $inode  = $stat[1];
	my $mtime  = $stat[9];
	my $size   = $stat[7];
	my $stamp  = join( ':', $device, $inode, $mtime, $size );
	if ( defined( $local_timezone_cache{stamp} ) && $local_timezone_cache{stamp} eq $stamp ) {
		return $local_timezone_cache{zone};
	}

	my $zone = eval { DateTime::TimeZone::Tzfile->new( name => 'local', filename => $LOCALTIME_FILE ) };
	if ( !$zone ) {
		my $reason = $EVAL_ERROR;
		$reason =~ s/\s+at\s+\S+\s+line\s+\d+\.?\s*\z//;
		die( 'can not use the local timezone, ' . $LOCALTIME_FILE . ' is not a valid timezone file: ' . $reason );
	}
	%local_timezone_cache = ( stamp => $stamp, zone => $zone );

	return $zone;
} ## end sub _timezone_object

=head2 next_run_time

Returns the epoch time of the next match of a schedule after the epoch
time given, which defaults to now. Dies if the schedule or timezone is
not valid.

    my $next = next_run_time( '0 3 * * *', 'America/Chicago', time );

=cut

sub next_run_time {
	my ( $schedule, $timezone, $after ) = @_;

	my @times = upcoming( $schedule, $timezone, 1, $after );

	return $times[0];
}

=head2 schedule_too_often

Returns why a schedule fires more often than a minimum interval, or
undef if it does not. Looks at its next 200 runs, stopping after a
year.

    my $problem = schedule_too_often( '*/15 * * * *', 'UTC', 3600 );
    # 'the schedule runs as often as every 900 seconds, more often than min_interval, 3600'

=cut

sub schedule_too_often {
	my ( $schedule, $timezone, $min_interval ) = @_;

	my @times    = upcoming( $schedule, $timezone, 200 );
	my $shortest = undef;
	foreach my $index ( 1 .. $#times ) {
		last if $times[$index] - $times[0] > 366 * 86400;
		my $gap = $times[$index] - $times[ $index - 1 ];
		if ( !defined($shortest) || $gap < $shortest ) {
			$shortest = $gap;
		}
	}
	if ( !defined($shortest) || $shortest >= $min_interval ) {
		return undef;
	}

	return
		  'the schedule runs as often as every '
		. $shortest
		. ' seconds, more often than min_interval, '
		. $min_interval
		. ', set a longer schedule or a shorter min_interval';
} ## end sub schedule_too_often

=head2 upcoming

Returns a list of the epoch times of the next matches of a schedule.

- schedule :: The schedule.

- timezone :: The timezone name.

- count :: How many to return.

- after :: Epoch time to start after. Defaults to now.

    my @times = upcoming( '@daily', 'UTC', 5 );

=cut

sub upcoming {
	my ( $schedule, $timezone, $count, $after ) = @_;

	my $numeric = _numeric_schedule( normalize_schedule($schedule) );
	my $event   = _event($numeric);
	my $zone    = _timezone_object($timezone);
	# As cron(8), one with a fixed minute and hour runs once in a hour
	# DST ending repeats, the rest run in both.
	my ( $minute, $hour ) = split( / /, $numeric );
	my $fixed_time = ( $minute !~ /\A\*/ && $hour !~ /\A\*/ ) ? 1 : 0;

	my @times;
	my $time = $after // time;
	foreach ( 1 .. $count ) {
		$time = _next_epoch( $event, $zone, $time, $fixed_time );
		push( @times, $time );
	}

	return @times;
} ## end sub upcoming

# _next_epoch
#
# Finds the next match of a schedule after a epoch time. The schedule is
# matched against the wall clock, then each wall time matched is turned
# into the epoch times it happens at in the timezone, none for one DST
# starting skips, two for one DST ending repeats. Matching the wall
# clock in the timezone itself would take only one of a repeated hour.
#
# Args...
#   - event :: The DateTime::Event::Cron object, from _event.
#   - zone :: The DateTime::TimeZone object.
#   - after :: The epoch time to find the next match after.
#   - fixed_time :: If true, only the first of a repeated wall time
#     counts, for schedules with a fixed minute and hour.
#
# Returns the epoch time of the next match.
#
# Example...
#   # 2026-11-01 00:50 CDT, before the 01:00 to 01:59 that repeats
#   _next_epoch( _event('0 * * * *'), $chicago, 1793512200, 0 );    # 01:00 CDT, 1793512800
#   _next_epoch( _event('0 * * * *'), $chicago, 1793512800, 0 );    # 01:00 CST, 1793516400
sub _next_epoch {
	my ( $event, $zone, $after, $fixed_time ) = @_;

	my $offset_at = sub {
		my ($epoch) = @_;
		return DateTime->from_epoch( epoch => $epoch, time_zone => $zone )->offset;
	};

	# In the first copy of a repeated hour, the wall times just gone come
	# again, so start back by how much the clock is about to go back.
	my $going_back = $offset_at->($after) - $offset_at->( $after + 10800 );
	$going_back = 0 if $going_back < 0;
	my $wall = DateTime->from_epoch( epoch => $after - $going_back, time_zone => $zone )->set_time_zone('floating');

	my $best;
	while (1) {
		$wall = $event->next($wall);
		# The wall time read as UTC, less the offset in force, is the epoch
		# time. The offsets a day either side are the ones it can be.
		my $as_utc  = $wall->epoch;
		my %offsets = map  { $offset_at->($_) => 1 } ( $as_utc - 86400, $as_utc + 86400 );
		my @offsets = sort { $a <=> $b } keys(%offsets);
		# No later wall time can happen before the best found.
		last if defined($best) && $as_utc - $offsets[-1] > $best;

		my @epochs = sort { $a <=> $b } grep { $offset_at->($_) == $as_utc - $_ } map { $as_utc - $_ } @offsets;
		@epochs = ( $epochs[0] ) if $fixed_time && defined( $epochs[0] );
		foreach my $epoch ( grep { $_ > $after } @epochs ) {
			$best = $epoch if !defined($best) || $epoch < $best;
		}
	} ## end while (1)

	return $best;
} ## end sub _next_epoch

=head2 format_time

Returns an epoch time formatted as C<YYYY-MM-DD HH:MM:SS TZ> in the
timezone given.

    format_time( 1793502000, 'America/Chicago' );    # '2026-10-23 03:00:00 CDT'

=cut

sub format_time {
	my ( $epoch, $timezone ) = @_;

	return DateTime->from_epoch( epoch => $epoch, time_zone => _timezone_object($timezone) )->strftime('%F %T %Z');
}

# _numeric_schedule
#
# Checks each field of a normalized schedule and turns it into the all
# numeric five field form DateTime::Event::Cron wants, expanding macros
# and names.
#
# Args...
#   - schedule :: A schedule as returned by normalize_schedule.
#
# Returns the five field string. Dies naming the first bad field.
#
# Example...
#   _numeric_schedule('*/15 * * * mon-fri');    # '*/15 * * * 1-5'
#   _numeric_schedule('@hourly');               # '0 * * * *'
sub _numeric_schedule {
	my ($schedule) = @_;

	return $MACROS{$schedule} if defined( $MACROS{$schedule} );

	my @parts = split( / /, $schedule );
	if ( scalar(@parts) != 5 ) {
		die( 'schedule "' . $schedule . '" must have five fields, minute hour day-of-month month day-of-week' );
	}

	my @numeric;
	foreach my $index ( 0 .. 4 ) {
		my ( $field_name, $min, $max, $names ) = @{ $FIELDS[$index] };
		my $part = lc( $parts[$index] );
		# Month or day names become their numbers. Other words are left for
		# the check below to report.
		if ( defined($names) ) {
			$part =~ s/([a-z]+)/$names->{$1} \/\/ $1/ge;
		}

		# *, or a number or range, then an optional step.
		my $item_regex = qr{
			\A
			(?: \* | (?<start>[0-9]+) (?: - (?<end>[0-9]+) )? )
			(?: / (?<step>[0-9]+) )?
			\z
		}x;
		foreach my $item ( split( /,/, $part, -1 ) ) {
			if ( $item !~ $item_regex ) {
				die( 'the ' . $field_name . ' field "' . $parts[$index] . '" is not valid' );
			}
			my $start = $LAST_PAREN_MATCH{start};
			my $end   = $LAST_PAREN_MATCH{end};
			my $step  = $LAST_PAREN_MATCH{step};
			foreach my $value ( $start, $end ) {
				next if !defined($value);
				if ( $value < $min || $value > $max ) {
					die(      'the '
							. $field_name
							. ' field "'
							. $parts[$index]
							. '" is out of range, '
							. $min . '-'
							. $max );
				}
			} ## end foreach my $value ( $start, $end )
			if ( defined($end) && $end < $start ) {
				die( 'the ' . $field_name . ' field "' . $parts[$index] . '" has a backwards range' );
			}
			if ( defined($step) && defined($start) && !defined($end) ) {
				die( 'the ' . $field_name . ' field "' . $parts[$index] . '" has a step without a range or *' );
			}
			if ( defined($step) && $step < 1 ) {
				die( 'the ' . $field_name . ' field "' . $parts[$index] . '" has a step of 0' );
			}
		} ## end foreach my $item ( split( /,/, $part, -1 ) )

		push( @numeric, $part );
	} ## end foreach my $index ( 0 .. 4 )

	return join( ' ', @numeric );
} ## end sub _numeric_schedule

# _event
#
# Creates the DateTime::Event::Cron object for a numeric schedule.
#
# Args...
#   - numeric :: A five field schedule from _numeric_schedule.
#
# Returns the DateTime::Event::Cron object. Dies with a cleaned up message
# if it refuses the schedule, such as for Feb 31.
#
# Example...
#   my $event = _event('0 3 * * *');
#   my $next  = $event->next( DateTime->now );
sub _event {
	my ($numeric) = @_;

	my $event = eval { DateTime::Event::Cron->new($numeric) };
	if ( !defined($event) ) {
		die( 'schedule "' . $numeric . '" is not valid: ' . strip_error($EVAL_ERROR) );
	}

	return $event;
} ## end sub _event

1;
