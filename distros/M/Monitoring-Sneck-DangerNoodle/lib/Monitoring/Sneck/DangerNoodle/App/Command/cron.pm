package Monitoring::Sneck::DangerNoodle::App::Command::cron;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;
use JSON;
use POSIX qw(strftime);
use Crypt::JSON::Sign;
use Monitoring::Sneck::DangerNoodle::Signing;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::cron - manage crons

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle cron list
    dangernoodle cron show <name>
    dangernoodle cron create <name> -c <schedule> [-z <timezone>] -t <type>|-T <template>
        [-s <slug>] [-g <group>] [-i <instance>] [-O <os>] [-R <os release>] [-K <kernel>] [--var <name=pattern>] [--iwhere <type=filter>] [-P] [--needs-reboot]
        [-d <description>] [--note <note>] [--ticket <ticket id>]
        [--pickup-timeout <secs>] [--run-timeout <secs>]
        [--no-catch-up] [--overlap] [--disabled] [--stream] [--skip-offline]
        [--canary <pattern>|--canary-count <count>] [--batch <count>] [--spread-by <hypervisor|chassis|switch|var:NAME>] [--max-failures <count>]
        [--sneckary <pattern>] [--sneckary-timeout <age>] [--verify-gate] [--soak <age>] [--soak-fail <halt|hold>]
        [-r <command>] [--yaml <file>] [--script <file>] [-f <file>] [-e <var=value>] [--secret-env <var=secret>] [--secret-file <file=secret>]
        [--cmdb-file <format[=file]>] [--cmdb-env] [--cmdb-env-prefix <prefix>] [--allow-missing-cmdb]
        [--allow-default-cmdb <slug:group:instance>] [-v] [--min-interval <age>] [--sign-until <time>]
        [--link <template[,option...]>]... [--no-links]
    dangernoodle cron edit <name> [-n <new name>] [--no-template] [--reset <field>] [any create option]
    dangernoodle cron enable <name>
    dangernoodle cron disable <name>
    dangernoodle cron sign <name> [--key <fingerprint|comment>|--key-path <file>] [-y]
    dangernoodle cron delete <name>
    dangernoodle cron history <name>
    dangernoodle cron next <name> [--count <count>]
    dangernoodle cron next -c <schedule> [-z <timezone>] [--count <count>]

=head1 DESCRIPTION

A cron creates a job each time its schedule comes due. The job options
are the same as for C<job create>, minus --start and --expire. See
L<Monitoring::Sneck::DangerNoodle::App::Command::job>.

-c is a five field cron schedule, such as C<'0 3 * * *'>, or a macro
such as C<@daily>. See L<Monitoring::Sneck::DangerNoodle::Cron/SCHEDULES>.
-z is the timezone it is evaluated in, default UTC.

By default, if runs were missed while the daemon was down, it fires once
when the daemon is back. --no-catch-up skips them instead. A cron also
skips a run if the job from the last run, or any job of its chain, is
still pending or in progress, unless --overlap is given.

=head1 SIGNING

sign signs a cron with a key in ssh-agent, the same as C<job sign>, so the jobs
it makes run without each being signed. When jobs of its type need
signatures, runs of a cron that is not signed, or no longer matches
what was signed, are skipped. See
L<Monitoring::Sneck::DangerNoodle::Cron/SIGNING>.

What is signed is the job type, details, target patterns, the secrets
used, as hashes of their values, --min-interval, and --sign-until. Any
change to those, including to the template or a secret it uses, means
signing it again, and edit says so. The schedule, timezone, and name
are not signed.

Agents check the targets themselves, so signed crons cannot use --var,
--iwhere, or --needs-reboot, nor --cmdb-file, --cmdb-env, the CMDB
config job types, or ensure, and group patterns must be primary only via
-P. Nor can they be keyring_update, as its keys are only filled in when
it fires.

--min-interval is the shortest time agents allow between its runs, an
age such as C<30m>, default 1h. When signing is in use, a schedule firing
more often is refused. --sign-until is when its signature runs out,
anything PostgreSQL takes as a time, C<''> for never, the default.

On a terminal, sign shows what is signed and asks first. -y skips that.

    dangernoodle cron create nightly-backup -c '0 2 * * *' -T backup -g db -P --sign-until 2027-01-01
    dangernoodle cron sign nightly-backup

=head1 STAGES

--canary, --canary-count, --batch, --spread-by, --max-failures, --sneckary,
--sneckary-timeout, --verify-gate, --soak, and --soak-fail roll each job
out in stages, the same as for C<job create>. Canaries picked at random
are picked fresh each run. See
L<Monitoring::Sneck::DangerNoodle::App::Command::job/STAGES>.

=head1 TEMPLATES

-T uses a template, with the options given overriding it, same as for
C<job create -T>. The template is used live, so changes to it apply to
the next run. Only the overrides are saved with the cron.

On edit, --reset takes a field back to the template's value. It takes
any job field of the template but job_type, more than once or comma
separated: description, note, ticket_id, job_details, slug_targets,
group_targets, instance_targets, os_targets, os_release_targets,
kernel_targets, var_targets, inventory_targets,
group_targets_primary_only, needs_reboot, pickup_timeout, run_timeout,
stream, skip_offline, canary, canary_count, batch, spread_by,
max_failures, sneckary, sneckary_timeout, soak, soak_fail, cmdb_files,
cmdb_env, cmdb_env_prefix, allow_missing_cmdb, default_cmdb, or links.

--no-template stops using the template, copying its values in so the
cron keeps doing the same thing.

=head1 EDIT

Only the options given are changed. Giving -s, -g, -i, -O, -R, or -K
replaces that list of patterns, and C<-s ''> clears it. Giving any job
detail option, such as -r or --yaml, replaces the job details as a
whole. Use --catch-up, --no-catch-up, --overlap, --no-overlap, -P,
--no-primary-only, --needs-reboot, --no-needs-reboot, --stream,
--no-stream, --skip-offline, and --no-skip-offline to change those
flags.

=cut

sub abstract { return 'manage crons' }

sub usage_desc { return '%c cron <list|show|create|edit|enable|disable|delete|history|next|sign> [name] %o' }

sub opt_spec {
	my ($class) = @_;

	return (
		[ 'schedule|c=s', 'cron schedule' ],
		[ 'timezone|z=s', 'timezone, default UTC' ],
		[ 'type|t=s',     'job type' ],
		[ 'template|T=s', 'template to use' ],
		[ 'no-template',  'stop using a template, for edit' ],
		[ 'reset=s@',     'job field to take from the template again, for edit' ],
		$class->target_opt_spec,
		[ 'primary-only|P!',    'group patterns only match the primary group' ],
		[ 'needs-reboot!',      'only target instances that need a reboot' ],
		[ 'stream!',            'stream the output while tasks run' ],
		[ 'skip-offline!',      'leave out offline instances' ],
		$class->staging_opt_spec,
		[ 'new-name|n=s',       'new name, for edit' ],
		[ 'description|d=s',    'description' ],
		[ 'note=s',             'note' ],
		[ 'ticket=s',           'ticket ID' ],
		[ 'pickup-timeout=i',   'seconds a task may wait for pickup' ],
		[ 'run-timeout=i',      'seconds a task may run' ],
		[ 'catch-up!',          'fire once after missed runs, default on' ],
		[ 'overlap!',           'fire even if the last job or its chain is still running, default off' ],
		[ 'disabled',           'create it disabled' ],
		$class->job_opt_spec,
		[ 'count=i',        'how many runs to show, for next, default 5' ],
		[ 'min-interval=s', 'shortest time agents allow between runs when signed, default 1h' ],
		[ 'sign-until=s',   'when its signature runs out, "" for never' ],
		[ 'key=s',          'fingerprint or comment of the key in ssh-agent to sign with, for sign' ],
		[ 'key-path=s',     'key file to sign with instead of ssh-agent, for sign' ],
		[ 'yes|y',          'sign without showing what is signed and asking first, for sign' ],
	);
} ## end sub opt_spec

sub actions {
	return {
		list    => 'action_list',
		show    => 'action_show',
		create  => 'action_create',
		edit    => 'action_edit',
		enable  => 'action_enable',
		disable => 'action_disable',
		delete  => 'action_delete',
		history => 'action_history',
		next    => 'action_next',
		sign    => 'action_sign',
	};
} ## end sub actions

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	my ($self) = @_;

	my %option_actions = (
		disabled      => ['create'],
		'new-name'    => ['edit'],
		'no-template' => ['edit'],
		reset         => ['edit'],
		count         => ['next'],
		key           => ['sign'],
		'key-path'    => ['sign'],
		yes           => ['sign'],
	);
	foreach my $option ( $self->job_options, qw(template catch-up overlap min-interval sign-until) ) {
		$option_actions{$option} = [ 'create', 'edit' ];
	}
	foreach my $option (qw(schedule timezone)) {
		$option_actions{$option} = [ 'create', 'edit', 'next' ];
	}

	return \%option_actions;
} ## end sub option_actions

# See option_values in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_values {
	my ($self) = @_;

	require DateTime::TimeZone;
	require Monitoring::Sneck::DangerNoodle::Templates;

	return {
		%{ $self->job_option_values },
		timezone => [ DateTime::TimeZone->all_names ],
		reset    => [ grep { $_ ne 'job_type' } @Monitoring::Sneck::DangerNoodle::Templates::JOB_FIELDS ],
	};
} ## end sub option_values

# See option_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_names {
	my ($self) = @_;

	return { %{ $self->SUPER::option_names }, canary => 'full-name', template => 'template', link => 'template' };
}

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return {
		show    => 'cron',
		edit    => 'cron',
		enable  => 'cron',
		disable => 'cron',
		delete  => 'cron',
		history => 'cron',
		next    => 'cron',
		sign    => 'cron',
	};
} ## end sub arg_names

sub action_list {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'cron.list', {} );
	$self->print_table(
		columns => [
			'id',       'name',    'schedule', 'timezone',       'enabled',  'job_type',
			'template', 'targets', 'signed',   'next_run_local', 'last_run', 'last_status',
		],
		rows => $result->{rows},
	);

	return;
} ## end sub action_list

sub action_show {
	my ( $self, $opt, $name ) = @_;

	my $result = $self->call( 'cron.show', { name => $self->need_arg( $name, 'cron name' ) } );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	my %shown             = ( %{ $result->{row} }, %{ $result->{effective} } );
	my $signature_problem = '';
	if ( defined( $result->{signature}{problem} ) ) {
		$signature_problem = ', ' . $result->{signature}{problem};
	}
	$self->print_row(
		row => {
			%shown,
			links     => $self->link_specs( $shown{links} ),
			targets   => $result->{targets},
			upcoming  => $result->{upcoming},
			signature => $result->{signature}{state} . ' ('
				. $result->{signature}{signers} . ' of '
				. $result->{signature}{required}
				. $signature_problem . ')',
		},
		order => [
			'id',                 'name',
			'description',        'note',
			'template',           'ticket_id',
			'schedule',           'timezone',
			'enabled',            'catch_up',
			'allow_overlap',      'job_type',
			'slug_targets',       'group_targets',
			'instance_targets',   'os_targets',
			'os_release_targets', 'kernel_targets',
			'inventory_targets',  'group_targets_primary_only',
			'needs_reboot',       'links',
			'targets',            'pickup_timeout',
			'run_timeout',        'next_run_local',
			'upcoming',           'next_run',
			'last_run',           'last_status',
			'last_job_id',        'created_by',
			'ctime',              'mtime',
			'min_interval',       'sign_until',
			'signature',          'job_details',
		],
	);
	if ( defined( $result->{jobs}[0] ) ) {
		print "\n";
		$self->print_table(
			columns => [ 'id', 'state', 'cancel', 'ok_tasks', 'failed_tasks', 'errored_tasks', 'ctime' ],
			rows    => $result->{jobs},
		);
	}

	return;
} ## end sub action_show

# _args
#
# Builds the cron.create or cron.edit args from the options. Only options
# that were given are included, so it works for both.
#
# Args...
#   - opt :: The Getopt::Long::Descriptive options object.
#
# Returns a hash ref of command args.
#
# Example...
#   $self->_args($opt);
#   # { schedule => '0 3 * * *', job_type => 'sneck_fetch', group_targets => ['web'] }
#   # { schedule => '@hourly', template => 'web-uptime', reset => ['run_timeout'] }
sub _args {
	my ( $self, $opt ) = @_;

	my $args = $self->job_args($opt);
	foreach my $key (qw(schedule timezone)) {
		$args->{$key} = $opt->{$key} if defined( $opt->{$key} );
	}
	foreach my $pair ( [ 'catch_up', 'catch_up' ], [ 'overlap', 'allow_overlap' ] ) {
		my ( $option_name, $arg_name ) = @{$pair};
		if ( defined( $opt->{$option_name} ) ) {
			if ( $opt->{$option_name} ) {
				$args->{$arg_name} = JSON::true();
			} else {
				$args->{$arg_name} = JSON::false();
			}
		}
	} ## end foreach my $pair ( [ 'catch_up', 'catch_up' ], ...)
	if ( defined( $opt->{template} ) && $opt->{no_template} ) {
		die( '-T and --no-template can not both be given' . "\n" );
	}
	$args->{template}     = $opt->{template}                         if defined( $opt->{template} );
	$args->{template}     = undef                                    if $opt->{no_template};
	$args->{reset}        = $self->split_list( $opt->{reset} )       if defined( $opt->{reset} );
	$args->{min_interval} = $self->parse_age( $opt->{min_interval} ) if defined( $opt->{min_interval} );
	$args->{sign_until}   = $opt->{sign_until}                       if defined( $opt->{sign_until} );

	return $args;
} ## end sub _args

sub action_create {
	my ( $self, $opt, $name ) = @_;

	my $args = $self->_args($opt);
	$args->{name}    = $self->need_arg( $name, 'cron name' );
	$args->{enabled} = JSON::false() if $opt->{disabled};

	$self->_print_saved( 'created', $self->call( 'cron.create', $args ) );

	return;
} ## end sub action_create

sub action_edit {
	my ( $self, $opt, $name ) = @_;

	my $args = $self->_args($opt);
	$args->{name}     = $self->need_arg( $name, 'cron name' );
	$args->{new_name} = $opt->{new_name} if defined( $opt->{new_name} );

	$self->_print_saved( 'updated', $self->call( 'cron.edit', $args ) );

	return;
} ## end sub action_edit

sub action_enable {
	my ( $self, $opt, $name ) = @_;

	$self->_print_saved( 'enabled',
		$self->call( 'cron.edit', { name => $self->need_arg( $name, 'cron name' ), enabled => JSON::true() } ) );

	return;
}

sub action_disable {
	my ( $self, $opt, $name ) = @_;

	$self->_print_saved( 'disabled',
		$self->call( 'cron.edit', { name => $self->need_arg( $name, 'cron name' ), enabled => JSON::false() } ) );

	return;
}

# _print_saved
#
# Prints the result of creating or editing a cron.
#
# Args...
#   - what :: What was done, such as 'created'.
#   - result :: The cron.create or cron.edit result.
#
# Returns nothing.
#
# Example...
#   $self->_print_saved( 'created', $result );
#   # cron nightly-fetch created, next run 2026-10-23 03:00:00 CDT
sub _print_saved {
	my ( $self, $what, $result ) = @_;

	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	my $row      = $result->{row};
	my $next_run = '';
	if ( defined( $row->{next_run_local} ) ) {
		$next_run = ', next run ' . $row->{next_run_local};
	} elsif ( $what ne 'disabled' ) {
		$next_run = ', it is disabled';
	}
	print 'cron ' . $row->{name} . ' ' . $what . $next_run . "\n";
	if ( $result->{signature_changed} ) {
		print 'its signature no longer matches, so it needs signing again, see cron sign' . "\n";
	}

	return;
} ## end sub _print_saved

sub action_sign {
	my ( $self, $opt, $name ) = @_;

	$name = $self->need_arg( $name, 'cron name' );
	my $signing_key = $self->signing_key($opt);
	my $result      = $self->call( 'cron.payload', { name => $name } );
	if ( -t STDIN && !$opt->{yes} ) {
		$self->_print_review( $name, $result );
		print STDERR 'sign cron ' . $name . '? [y/N] ';
		my $answer = <STDIN> // '';
		if ( $answer !~ /\A\s*y(?:es)?\s*\z/i ) {
			die( 'cron ' . $name . " not signed\n" );
		}
	}

	my $signature = Crypt::JSON::Sign->new(
		payload_json => $result->{payload},
		namespace    => $Monitoring::Sneck::DangerNoodle::Signing::NAMESPACE
	)->sign($signing_key);
	my $signed = $self->call( 'cron.sign', { name => $name, payload => $result->{payload}, signature => $signature } );
	$self->print_json_or( $signed,
		'cron ' . $name . ' signed, ' . $signed->{signers} . ' of ' . $signed->{required} . " signer(s)\n" );

	return;
} ## end sub action_sign

# _print_review
#
# Prints what signing a cron vouches for to stderr: what it runs, the
# targets it may run on and matches now, the secrets it uses, its
# minimum interval, and when the signature runs out.
#
# Args...
#   - name :: The cron name.
#   - result :: The cron.payload result.
#
# Returns nothing.
#
# Example...
#   $self->_print_review( 'nightly-backup', $self->call( 'cron.payload', { name => 'nightly-backup' } ) );
#   # cron nightly-backup, script, 0 2 * * * UTC, at most every 3600 seconds, never runs out
sub _print_review {
	my ( $self, $name, $result ) = @_;

	my $payload = JSON->new->decode( $result->{payload} );

	my $runs_out = 'never runs out';
	if ( defined( $payload->{not_after} ) ) {
		$runs_out = 'runs out ' . strftime( '%Y-%m-%d %H:%M:%S UTC', gmtime( $payload->{not_after} ) );
	}
	print STDERR 'cron '
		. $name . ', '
		. $payload->{job_type} . ', '
		. $result->{schedule} . ' '
		. $result->{timezone}
		. ', at most every '
		. $payload->{min_interval}
		. ' seconds, '
		. $runs_out . "\n";
	print STDERR "\ntarget patterns, groups being primary only...\n";
	foreach my $kind ( sort( keys( %{ $payload->{targets} } ) ) ) {
		next if !defined( $payload->{targets}{$kind}[0] );
		print STDERR '  ' . $kind . ': ' . join( ', ', @{ $payload->{targets}{$kind} } ) . "\n";
	}
	print STDERR "\n" . scalar( @{ $result->{targets} } ) . " target(s) now...\n";
	foreach my $target ( @{ $result->{targets} } ) {
		print STDERR '  ' . $target . "\n";
	}
	$self->_print_review_details( job_details => $payload->{job_details}, pinned => 'as they are now' );
	print STDERR "\n";

	return;
} ## end sub _print_review

sub action_delete {
	my ( $self, $opt, $name ) = @_;

	my $result = $self->call( 'cron.delete', { name => $self->need_arg( $name, 'cron name' ) } );
	$self->print_json_or( $result, 'cron ' . $result->{deleted} . " deleted\n" );

	return;
} ## end sub action_delete

sub action_history {
	my ( $self, $opt, $name ) = @_;

	$self->print_history( $self->call( 'cron.history', { name => $self->need_arg( $name, 'cron name' ) } ) );

	return;
}

sub action_next {
	my ( $self, $opt, $name ) = @_;

	my %args;
	$args{count} = $opt->{count} if defined( $opt->{count} );
	if ( defined($name) ) {
		$args{name} = $name;
	} else {
		$args{schedule} = $self->need_arg( $opt->{schedule}, 'cron name or schedule, -c' );
		$args{timezone} = $opt->{timezone} if defined( $opt->{timezone} );
	}

	my $result = $self->call( 'cron.next', \%args );
	$self->print_json_or( $result, join( "\n", @{ $result->{times} } ) . "\n" );

	return;
} ## end sub action_next

1;
