package Monitoring::Sneck::DangerNoodle::App::Command::template;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;
use File::Slurp qw(write_file);
use File::Spec;
use JSON  ();
use POSIX qw(strftime);

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::template - manage job templates

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle template list
    dangernoodle template show <name>
    dangernoodle template create <name> -t <type> [-s <slug>] [-g <group>] [-i <instance>] [-P] [--needs-reboot] [--stream]
        [--skip-offline] [-O <os>] [-R <os release>] [-K <kernel>] [--var <name=pattern>] [--iwhere <type=filter>] [-d <description>]
        [--note <note>] [--ticket <ticket id>] [--pickup-timeout <secs>] [--run-timeout <secs>]
        [--canary <pattern>|--canary-count <count>] [--batch <count>] [--spread-by <hypervisor|chassis|switch|var:NAME>] [--max-failures <count>]
        [--sneckary <pattern>] [--sneckary-timeout <age>] [--verify-gate] [--soak <age>] [--soak-fail <halt|hold>]
        [-r <command>] [--yaml <file>] [--script <file>] [-f <file>] [-e <var=value>] [--secret-env <var=secret>] [--secret-file <file=secret>]
        [--cmdb-file <format[=file]>] [--cmdb-env] [--cmdb-env-prefix <prefix>] [--allow-missing-cmdb]
        [--allow-default-cmdb <slug:group:instance>] [-v] [--link <template[,option...]>]... [--no-links]
    dangernoodle template edit <name> [-n <new name>] [any create option but -t]
    dangernoodle template delete <name>
    dangernoodle template history <name>
    dangernoodle template sign <name> [--key <fingerprint|comment>|--key-path <file>] [-y]
    dangernoodle template sign --dir <files_dir/jobs/name> [--user <user>] [--key <fingerprint|comment>|--key-path <file>] [-y]

=head1 DESCRIPTION

A template holds job defaults for C<job create -T> and C<cron create
-T>. The options are the same as for C<job create>, minus --start and
--expire, and targets are optional. The job type cannot be changed
later. See L<Monitoring::Sneck::DangerNoodle::Templates> for how the
options of a job or cron override it.

On edit, only the options given are changed. Giving -s, -g, -i, -O,
-R, or -K replaces that list of patterns, and C<-s ''> clears it. Giving
any job detail option, such as -r or --yaml, replaces the job details as
a whole. Crons use templates live, so an edit that would break a cron
using it is refused.

A template cannot be deleted while crons use it.

--canary, --canary-count, --batch, --spread-by, --max-failures, --sneckary,
--sneckary-timeout, --verify-gate, --soak, and --soak-fail roll jobs from
it out in stages, the same as for C<job create>.

Templates synced from C<files_dir> show as C<repo> in the source column.
The next sync undoes edits to them, or they are refused outright when
C<files_dir_lock> is set. See L<Monitoring::Sneck::DangerNoodle::RepoJobs>.

=head1 SIGNING

A job made with C<job create -T> from a signed template needs no
signatures of its own if it changes nothing the signature covers.
Narrowing targets, naming it, staging it, and adding --simulate to a
package, service, repo, or multi job are fine. See
L<Monitoring::Sneck::DangerNoodle::Templates/SIGNING>. Signing needs
--sign-until, a date such as C<2027-06-30> or a time such as
C<2027-06-30T12:00:00Z>, when the signature runs out. --min-interval is
the fewest seconds agents allow between its runs, as a plain number,
default 0 for no limit. The cron option of the same name takes an age
such as C<30m> instead.

sign shows what is being signed, what it targets, and when it runs out,
then asks. -y skips asking. It signs with the key in ssh-agent, --key
picking one by fingerprint or comment when more than one is loaded, or
with a key file via --key-path, the same as C<job sign>. It needs C<template.sign> covering every instance the
template targets.

With --dir, it signs a template's dir in a checkout of C<files_dir>,
such as C<jobs/restart-web>, without the server, so the signature can be
committed with the change, and writes it to C<job.yaml.USER.sig> there,
USER being --user or the user running it. The server checks it when the
dir is synced. Templates using secrets cannot be signed this way, as
only the server knows their hashes.

    dangernoodle template create restart-web -t shell -r 'service nginx restart' -g web -P --sign-until 2027-06-30
    dangernoodle template sign restart-web
    dangernoodle template sign --dir jobs/restart-web

=cut

sub abstract { return 'manage job templates' }

sub usage_desc { return '%c template <list|show|create|edit|delete|history|sign> [name] %o' }

sub opt_spec {
	my ($class) = @_;

	return (
		[ 'type|t=s', 'job type' ],
		$class->target_opt_spec,
		[ 'primary-only|P!',    'group patterns only match the primary group' ],
		[ 'needs-reboot!',      'only target instances that need a reboot' ],
		[ 'stream!',            'stream the output while tasks run' ],
		[ 'skip-offline!',      'leave out offline instances' ],
		$class->staging_opt_spec,
		[ 'new-name|n=s',       'new name, for edit' ],
		[ 'sign-until=s',       'when its signature runs out, such as 2027-06-30, "" for not set' ],
		[ 'min-interval=i',     'fewest seconds agents allow between its signed runs, 0 for no limit' ],
		[ 'dir=s',              'sign a template dir in a files_dir checkout, without the server, for sign' ],
		[ 'user=s',             'user the signature from --dir is saved as, default you, for sign' ],
		[ 'key=s',              'fingerprint or comment of the key in ssh-agent to sign with, for sign' ],
		[ 'key-path=s',         'key file to sign with instead of ssh-agent, for sign' ],
		[ 'yes|y',              'sign without asking, for sign' ],
		[ 'description|d=s',    'description' ],
		[ 'note=s',             'note' ],
		[ 'ticket=s',           'ticket ID' ],
		[ 'pickup-timeout=i',   'seconds a task may wait for pickup' ],
		[ 'run-timeout=i',      'seconds a task may run' ],
		$class->job_opt_spec,
	);
} ## end sub opt_spec

sub actions {
	return {
		list    => 'action_list',
		show    => 'action_show',
		create  => 'action_create',
		edit    => 'action_edit',
		delete  => 'action_delete',
		history => 'action_history',
		sign    => 'action_sign',
	};
} ## end sub actions

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	my ($self) = @_;

	my %option_actions = ( 'new-name' => ['edit'] );
	foreach my $option ( $self->job_options, 'sign-until', 'min-interval' ) {
		$option_actions{$option} = [ 'create', 'edit' ];
	}
	foreach my $option ( qw(dir user key yes), 'key-path' ) {
		$option_actions{$option} = ['sign'];
	}

	return \%option_actions;
} ## end sub option_actions

# See option_values in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_values {
	my ($self) = @_;

	return $self->job_option_values;
}

# See option_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_names {
	my ($self) = @_;

	return { %{ $self->SUPER::option_names }, canary => 'full-name', link => 'template' };
}

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return {
		show    => 'template',
		edit    => 'template',
		delete  => 'template',
		history => 'template',
		sign    => 'template',
	};
}

sub action_list {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'template.list', {} );
	$self->print_table(
		columns => [
			'id',            'name',             'job_type', 'slug_targets',
			'group_targets', 'instance_targets', 'source',   'signed',
			'description',   'mtime',
		],
		rows => $result->{rows},
	);

	return;
} ## end sub action_list

sub action_show {
	my ( $self, $opt, $name ) = @_;

	my $result = $self->call( 'template.show', { name => $self->need_arg( $name, 'template name' ) } );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	my %signature = %{ $result->{signature} // {} };
	my $state     = $signature{state};
	if ( !defined($state) ) {
		$state = 'unsigned';
	}
	my $signers = $signature{signers};
	if ( !defined($signers) ) {
		$signers = 0;
	}
	my $required = $signature{required};
	if ( !defined($required) ) {
		$required = 1;
	}
	my $signed = $state . ', ' . $signers . ' of ' . $required;
	if ( defined( $signature{problem} ) ) {
		$signed .= ', ' . $signature{problem};
	}
	$self->print_row(
		row => {
			%{ $result->{row} },
			crons  => $result->{crons},
			signed => $signed,
			links  => $self->link_specs( $result->{row}{links} )
		},
		order => [
			'id',                 'name',
			'description',        'note',
			'ticket_id',          'job_type',
			'slug_targets',       'group_targets',
			'instance_targets',   'os_targets',
			'os_release_targets', 'kernel_targets',
			'inventory_targets',  'group_targets_primary_only',
			'needs_reboot',       'pickup_timeout',
			'run_timeout',        'links',
			'crons',              'source',
			'sign_until',         'min_interval',
			'signed',             'created_by',
			'ctime',              'mtime',
			'job_details',
		],
	);

	return;
} ## end sub action_show

sub action_create {
	my ( $self, $opt, $name ) = @_;

	my $args = $self->job_args($opt);
	$args->{name} = $self->need_arg( $name, 'template name' );
	$self->need_arg( $opt->{type}, 'job type, -t' );
	$args->{sign_until}   = $opt->{sign_until}   if defined( $opt->{sign_until} );
	$args->{min_interval} = $opt->{min_interval} if defined( $opt->{min_interval} );

	my $result = $self->call( 'template.create', $args );
	$self->print_json_or( $result, 'template ' . $result->{row}{name} . " created\n" );

	return;
} ## end sub action_create

sub action_edit {
	my ( $self, $opt, $name ) = @_;

	my $args = $self->job_args($opt);
	$args->{name}         = $self->need_arg( $name, 'template name' );
	$args->{new_name}     = $opt->{new_name}     if defined( $opt->{new_name} );
	$args->{sign_until}   = $opt->{sign_until}   if defined( $opt->{sign_until} );
	$args->{min_interval} = $opt->{min_interval} if defined( $opt->{min_interval} );

	my $result = $self->call( 'template.edit', $args );
	if ( $self->json_mode ) {
		$self->print_json($result);
	} else {
		print 'template ' . $result->{row}{name} . " updated\n";
		if ( defined( $result->{signed_crons}[0] ) ) {
			my $cron_names = join( ', ', @{ $result->{signed_crons} } );
			print 'these signed crons use it and need signing again: ' . $cron_names . "\n";
		}
	}

	return;
} ## end sub action_edit

sub action_delete {
	my ( $self, $opt, $name ) = @_;

	my $result = $self->call( 'template.delete', { name => $self->need_arg( $name, 'template name' ) } );
	$self->print_json_or( $result, 'template ' . $result->{deleted} . " deleted\n" );

	return;
} ## end sub action_delete

sub action_sign {
	my ( $self, $opt, $name ) = @_;

	require Crypt::JSON::Sign;
	require Monitoring::Sneck::DangerNoodle::Signing;
	my $signing_key = $self->signing_key($opt);
	if ( defined( $opt->{dir} ) ) {
		require Monitoring::Sneck::DangerNoodle::RepoJobs;
		my $payload = Monitoring::Sneck::DangerNoodle::RepoJobs::dir_payload( $opt->{dir} );
		my $user    = $opt->{user} // scalar( getpwuid($UID) );
		if ( !defined($user) || $user !~ /\A[A-Za-z0-9_][A-Za-z0-9_.\-]*\z/ ) {
			die("the user to save the signature as is not a plain name, give one via --user\n");
		}
		$self->_confirm( $payload, undef, $opt );
		my $signature = Crypt::JSON::Sign->new(
			payload_json => $payload,
			namespace    => $Monitoring::Sneck::DangerNoodle::Signing::NAMESPACE
		)->sign($signing_key);
		my $sig_file  = File::Spec->catfile( $opt->{dir},
			$Monitoring::Sneck::DangerNoodle::RepoJobs::JOB_FILE . '.' . $user . '.sig' );
		write_file( $sig_file, { atomic => 1, binmode => ':raw' }, $signature )
			or die( 'could not write ' . $sig_file . ': ' . $OS_ERROR . "\n" );
		print 'wrote ' . $sig_file . ", commit it with the template\n";
		return;
	} ## end if ( defined( $opt->{dir} ) )

	$name = $self->need_arg( $name, 'template name' );
	my $result = $self->call( 'template.payload', { name => $name } );
	$self->_confirm( $result->{payload}, $result->{targets}, $opt );
	my $signature = Crypt::JSON::Sign->new(
		payload_json => $result->{payload},
		namespace    => $Monitoring::Sneck::DangerNoodle::Signing::NAMESPACE
	)->sign($signing_key);
	my $signed
		= $self->call( 'template.sign', { name => $name, payload => $result->{payload}, signature => $signature } );
	$self->print_json_or( $signed,
		'template ' . $name . ' signed, ' . $signed->{signers} . ' of ' . $signed->{required} . " signer(s)\n" );

	return;
} ## end sub action_sign

# _confirm
#
# Shows what signing a template vouches for on stderr and asks before
# going on, unless stdin is not a terminal or -y was given.
#
# Args...
#   - payload :: The payload about to be signed.
#   - targets :: Array ref of the full names it targets now, or undef if
#     not known, as when signing a dir.
#   - opt :: The options, for yes.
#
# Returns nothing. Dies if the answer is not yes.
#
# Example...
#   $self->_confirm( $payload, [ 'www:web:web-01' ], $opt );
#   # template restart-web, shell, runs out 2027-06-30 00:00:00 UTC, no limit between runs
sub _confirm {
	my ( $self, $payload, $targets, $opt ) = @_;

	if ( !-t STDIN || $opt->{yes} ) {
		return;
	}

	my $decoded = JSON->new->decode($payload);
	my $limit   = 'no limit between runs';
	if ( $decoded->{min_interval} ) {
		$limit = 'at most every ' . $decoded->{min_interval} . ' seconds';
	}
	my $timeout = '';
	if ( defined( $decoded->{run_timeout} ) ) {
		$timeout = ', runs at most ' . $decoded->{run_timeout} . ' seconds';
	}
	print STDERR 'template '
		. $decoded->{name} . ', '
		. $decoded->{job_type}
		. ', runs out '
		. strftime( '%Y-%m-%d %H:%M:%S UTC', gmtime( $decoded->{not_after} ) ) . ', '
		. $limit
		. $timeout . "\n";
	print STDERR "\ntarget patterns, groups being primary only...\n";
	foreach my $kind ( sort( keys( %{ $decoded->{targets} } ) ) ) {
		next if !defined( $decoded->{targets}{$kind}[0] );
		print STDERR '  ' . $kind . ': ' . join( ', ', @{ $decoded->{targets}{$kind} } ) . "\n";
	}
	if ( defined($targets) ) {
		print STDERR "\n" . scalar( @{$targets} ) . " target(s) now...\n";
		foreach my $target ( @{$targets} ) {
			print STDERR '  ' . $target . "\n";
		}
	}
	$self->_print_review_details( job_details => $decoded->{job_details}, pinned => 'as they are now' );
	print STDERR "\nsign template " . $decoded->{name} . '? [y/N] ';
	my $answer = <STDIN> // '';
	if ( $answer !~ /\A\s*y(?:es)?\s*\z/i ) {
		die( 'template ' . $decoded->{name} . " not signed\n" );
	}

	return;
} ## end sub _confirm

sub action_history {
	my ( $self, $opt, $name ) = @_;

	$self->print_history( $self->call( 'template.history', { name => $self->need_arg( $name, 'template name' ) } ) );

	return;
}

1;
