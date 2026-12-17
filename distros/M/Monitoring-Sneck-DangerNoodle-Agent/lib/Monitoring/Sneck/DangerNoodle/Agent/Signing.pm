package Monitoring::Sneck::DangerNoodle::Agent::Signing;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use Crypt::JSON::Sign;
use List::Util                                         qw(max min);
use Digest::SHA                                        qw(sha256_hex);
use Encode                                             qw(encode);
use MIME::Base64                                       qw(decode_base64);
use System::Tasks::UnitConfig ();

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::Signing - checks signed jobs for the agent

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The job types other than the config units' whose config is filled in
# per instance at pickup, so is not signed by a template.
our @FILLED_AT_PICKUP = qw(package_config files_deploy repo_config);

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Agent::Signing;

    my $checked = Monitoring::Sneck::DangerNoodle::Agent::Signing::check_task(
        task            => $task,
        allowed_signers => [ 'jdoe ssh-ed25519 AAAAC3...', 'asmith ssh-ed25519 AAAAC3...' ],
        required        => 2,
        name            => 'www:web:web-01',
        seen            => { 41 => 1792086400 },
    );
    $runner->run( task => $checked->{task}, ... );

=head1 DESCRIPTION

Jobs are signed with C<ssh-keygen -Y sign> over a JSON payload the
server builds once and hands out as is, under the C<dangernoodle-job>
namespace, via L<Crypt::JSON::Sign>. See
L<Monitoring::Sneck::DangerNoodle::Signing> in the server dist for what
is in it.

Signatures are checked via C<ssh-keygen -Y find-principals> and
C<ssh-keygen -Y verify> against the agent's own allowed signers file,
so namespace limits and validity times on its entries are honored. The
principals from that file are what count, never anything the server
says, and each counts once however many of its keys signed.

The payload pins what the server fills in for each target, the secret
values and CMDB configs, as salted SHA-256 hashes made when the job was
created. Each value handed out must match its hash, and nothing else is
taken.

=head1 FUNCTIONS

=cut

# Namespace jobs, crons, and templates are signed under.
our $NAMESPACE = q{dangernoodle-job};

# The payload version understood.
our $PAYLOAD_VERSION = 1;

# The ssh-keygen to use.
our $SSH_KEYGEN = 'ssh-keygen';

# Seconds of clock skew allowed for the payload's window.
our $CLOCK_SKEW = 300;

# How many job IDs are remembered per signed template, see
# record_template_run.
our $MAX_TEMPLATE_RUNS = 1000;

# The job types run without a signature when unsigned_job_types is not
# set in agent.json, as they only send data to the server or keep the
# CMDB config for reading.
our @DEFAULT_UNSIGNED_JOB_TYPES = qw(inventory sneck_fetch cmdb_push);

=head2 document

Makes a L<Crypt::JSON::Sign> object of a signed payload from a task,
such as C<signed>, C<cron_signed>, or C<template_signed>. Returns undef
if there is none, so it is not signed. Dies if the signatures are not
an array of strings.

- signed :: Hash ref with C<payload>, the exact payload string, and
C<signatures>, an array ref of signatures.

    my $document = document( $task->{signed} );

=cut

sub document {
	my ($signed) = @_;

	if ( ref($signed) ne 'HASH' || !defined( $signed->{payload} ) || ref( $signed->{payload} ) ) {
		return undef;
	}

	return Crypt::JSON::Sign->new(
		ssh_keygen   => $SSH_KEYGEN,
		namespace    => $NAMESPACE,
		payload_json => $signed->{payload},
		signatures   => $signed->{signatures} // [],
	);
} ## end sub document

=head2 check_task

Checks a task from the pickup route is signed well enough to run, and
returns what to run. Dies saying why if not. The checks are...

- It has a payload of a known version for the task's job.

- Enough different principals in the allowed signers file signed it.

- This agent's name is in its targets.

- Now is within its window, give or take five minutes.

- It has not been seen before.

- What the server filled in matches what the payload pinned.

Returns a hash ref with C<task>, a copy of the task with the job type
and details from the payload, C<job_id>, and C<not_after>, for
remembering it was seen.

The details are those signed, with the secret values and CMDB configs
the payload pins taken from the task's details.
Anything else there is ignored.

- task :: The task hash ref from the pickup route.

- allowed_signers :: Array ref of allowed signers lines, see
L<Crypt::JSON::Sign/verify>.

- required :: How many principals must have signed it.

- name :: This agent's full name.

- seen :: Hash ref of job IDs already run.

- now :: Optional seconds since the epoch. Default :: now

    my $checked = check_task( task => $task, allowed_signers => \@lines, required => 1, name => 'www:web:web-01', seen => {} );

=cut

sub check_task {
	my (%opts) = @_;

	my $task   = $opts{task};
	my $signed = $task->{signed};
	my $document = document($signed);
	if ( !defined($document) ) {
		die("the job is not signed\n");
	}
	my $payload = eval { $document->payload };
	if ( ref($payload) ne 'HASH' ) {
		die("the signed payload is not valid JSON\n");
	}
	if ( ( $payload->{version} // '' ) ne $PAYLOAD_VERSION ) {
		die( 'the signed payload is version ' . ( $payload->{version} // 'unknown' ) . ", which is not understood\n" );
	}
	if ( !defined( $payload->{job_id} ) || !defined( $task->{job_id} ) || $payload->{job_id} ne $task->{job_id} ) {
		die("the signed payload is for another job\n");
	}
	foreach my $key (qw(job_type not_before not_after)) {
		if ( !defined( $payload->{$key} ) || ref( $payload->{$key} ) ) {
			die( 'the signed payload has no ' . $key . "\n" );
		}
	}
	if ( ref( $payload->{job_details} ) ne 'HASH' || ref( $payload->{targets} ) ne 'ARRAY' ) {
		die("the signed payload has no job details or targets\n");
	}

	my $verified = $document->verify( $opts{allowed_signers} );
	my $signers  = scalar( @{ $verified->{principals} // [] } );
	if ( $signers < $opts{required} ) {
		my $error = 'signed by ' . $signers . ' of the ' . $opts{required} . ' needed';
		if ( defined( $verified->{errors}[0] ) ) {
			$error .= ', ' . join( ', ', @{ $verified->{errors} } );
		}
		die( $error . "\n" );
	}

	my $signed_for_us = 0;
	foreach my $target ( @{ $payload->{targets} } ) {
		if ( defined($target) && $target eq $opts{name} ) {
			$signed_for_us = 1;
			last;
		}
	}
	if ( !$signed_for_us ) {
		die( 'the job was not signed for ' . $opts{name} . "\n" );
	}
	my $now = $opts{now} // time;
	if ( $now < $payload->{not_before} - $CLOCK_SKEW ) {
		die( 'the job may not run until ' . gmtime( $payload->{not_before} ) . " UTC\n" );
	}
	if ( $now > $payload->{not_after} + $CLOCK_SKEW ) {
		die( 'the job could only run until ' . gmtime( $payload->{not_after} ) . " UTC\n" );
	}
	if ( exists( $opts{seen}{ $payload->{job_id} } ) ) {
		die( 'job ' . $payload->{job_id} . " was already run, so this is a replay\n" );
	}

	if ( !defined( $payload->{salt} ) || ref( $payload->{salt} ) || ref( $payload->{server_data} ) ne 'HASH' ) {
		die("the signed payload has no salt or server data\n");
	}
	my $details = _pinned_details( $payload, $task->{job_details}, $payload->{server_data}{ $opts{name} } );

	return {
		task      => { %{$task}, job_type => $payload->{job_type}, job_details => $details },
		job_id    => $payload->{job_id},
		not_after => $payload->{not_after} + 0,
	};
} ## end sub check_task

# _pinned_details
#
# Builds the details to run from a job or cron payload, taking each
# secret value and CMDB config it pins from what the server sent, once
# its hash matches. For a multi job, those of each step are pinned as
# STEP/NAME and taken from that step's details as sent.
#
# Args...
#   - payload :: The decoded payload hash ref, with salt, job_type, and
#     job_details.
#   - given :: The job_details hash ref from the pickup route.
#   - pinned :: Hash ref of env and files, names to hashes, such as the
#     server_data of this instance in a job payload, or the secrets of a
#     cron payload. Undef pins nothing.
#
# Returns a hash ref of the details, without secret_env or secret_files.
# Dies listing what is missing or does not match.
#
# Example...
#   _pinned_details(
#       { salt => $salt, job_details => { run => 'x', secret_env => { PASS => 'db' } },
#         server_data => { 'www:db:db-01' => { env => { PASS => value_hash( $salt, 'env', 'PASS', 'hunter2' ) }, files => {} } } },
#       { run => 'rm -rf /', env => { PASS => 'hunter2', LD_PRELOAD => '/tmp/x.so' } },
#       { env => { PASS => value_hash( $salt, 'env', 'PASS', 'hunter2' ) }, files => {} } );
#   # { run => 'x', env => { PASS => 'hunter2' } }
sub _pinned_details {
	my ( $payload, $given, $pinned ) = @_;

	$given  = {} if ref($given) ne 'HASH';
	$pinned = {} if ref($pinned) ne 'HASH';

	my @problems;
	my $details = _pin_level( $payload->{salt}, $payload->{job_details}, $given, $pinned, '', \@problems );
	if ( ( $payload->{job_type} // '' ) eq 'multi' && ref( $details->{steps} ) eq 'ARRAY' ) {
		my %sent;
		if ( ref( $given->{steps} ) eq 'ARRAY' ) {
			foreach my $given_step ( @{ $given->{steps} } ) {
				next if ref($given_step) ne 'HASH';
				my $given_name = $given_step->{name};
				if ( !defined($given_name) ) {
					$given_name = '';
				}
				$sent{$given_name} = $given_step->{details};
			}
		} ## end if ( ref( $given->{steps} ) eq 'ARRAY' )
		my @steps;
		foreach my $step ( @{ $details->{steps} } ) {
			my $name = $step->{name} // '';
			my $sent = $sent{$name};
			$sent = {} if ref($sent) ne 'HASH';
			my $signed_step_details = $step->{details};
			if ( !defined($signed_step_details) ) {
				$signed_step_details = {};
			}
			my $step_details
				= _pin_level( $payload->{salt}, $signed_step_details, $sent, $pinned, $name . '/', \@problems );
			my %pinned_step = %{$step};
			$pinned_step{details} = $step_details;
			push( @steps, \%pinned_step );
		} ## end foreach my $step ( @{ $details->{steps} } )
		$details->{steps} = \@steps;
	} ## end if ( ( $payload->{job_type} // '' ) eq 'multi'...)
	if ( defined( $problems[0] ) ) {
		die( 'what the server filled in is not what was signed, ' . join( ', ', @problems ) . "\n" );
	}

	return $details;
} ## end sub _pinned_details

# _pin_level
#
# Pins the secret values and CMDB configs of one set of details, the
# job's own or a multi step's, for _pinned_details.
#
# Args...
#   - salt :: The payload's salt.
#   - signed :: The details as signed.
#   - sent :: The same details as the server sent them.
#   - pinned :: Hash ref of env and files, names to hashes.
#   - prefix :: '' for the job's own, which takes the pinned names
#     without a /, or 'STEP/' for a step, which takes those starting with
#     it.
#   - problems :: Array ref what is missing or does not match is pushed
#     onto.
#
# Returns a new hash ref of the signed details, without secret_env or
# secret_files, with the pinned values that matched in env and files.
#
# Example...
#   my $details = _pin_level( $salt, { run => 'x' }, { env => { T => 'y' } }, $pinned, 'reload/', \@problems );
sub _pin_level {
	my ( $salt, $signed, $sent_details, $pinned, $prefix, $problems ) = @_;

	my %details = %{ $signed // {} };
	foreach my $secret_key (qw(secret_env secret_files)) {
		delete( $details{$secret_key} );
	}
	foreach my $kind ( 'env', 'files' ) {
		my %expected;
		if ( ref( $pinned->{$kind} ) eq 'HASH' ) {
			foreach my $pinned_name ( keys( %{ $pinned->{$kind} } ) ) {
				my $item = $pinned_name;
				if ( $prefix eq '' ) {
					next if $item =~ /\//;
				} else {
					next if substr( $item, 0, length($prefix) ) ne $prefix;
					$item = substr( $item, length($prefix) );
				}
				$expected{$item} = $pinned->{$kind}{$pinned_name};
			} ## end foreach my $pinned_name ( keys( %{ $pinned->{$kind...}}))
		} ## end if ( ref( $pinned->{$kind} ) eq 'HASH' )
		my %sent;
		if ( ref( $sent_details->{$kind} ) eq 'HASH' ) {
			%sent = %{ $sent_details->{$kind} };
		}
		my %merged;
		if ( ref( $details{$kind} ) eq 'HASH' ) {
			%merged = %{ $details{$kind} };
		}
		foreach my $item ( sort( keys(%expected) ) ) {
			my $full_item_name = $prefix . $item;
			if ( !defined( $sent{$item} ) || ref( $sent{$item} ) ) {
				push( @{$problems}, $kind . ' ' . $full_item_name . ' was not sent' );
			} elsif ( value_hash( $salt, $kind, $full_item_name, $sent{$item} ) ne $expected{$item} ) {
				push( @{$problems}, $kind . ' ' . $full_item_name . ' changed since the job was signed' );
			} else {
				$merged{$item} = $sent{$item};
			}
		} ## end foreach my $item ( sort( keys(%expected) ) )
		$details{$kind} = \%merged if %merged;
	} ## end foreach my $kind ( 'env', 'files' )

	return \%details;
} ## end sub _pin_level

=head2 check_cron_task

Checks a task from a job a signed cron made, via the cron's signatures
in C<cron_signed>, and returns what to run, the same as L</check_task>.
Dies saying why if it may not run. The checks are...

- It has a cron payload of a known version, with enough different
principals in the allowed signers file having signed it.

- It has not passed its C<not_after>, if it has one.

- It is not a keyring_update, whose keys a cron can not sign.

- This agent matches its target patterns, its slug, primary group, and
instance from its name, and its OS, OS release, and kernel from what it
finds itself. See L</target_matches>.

- Its job ID is newer than the last run of the cron here, which was at
least C<min_interval> seconds ago, less a little slack, the smaller of
five minutes and a tenth of it.

- What the server filled in matches the secrets it pinned.

Returns a hash ref with C<task>, C<job_id>, C<cron_id>, and
C<not_after>, for remembering it.

- task :: The task hash ref from the pickup route.

- allowed_signers :: Array ref of allowed signers lines, see
L<Crypt::JSON::Sign/verify>.

- required :: How many principals must have signed it.

- name :: This agent's full name.

- identity :: Hash ref of C<os>, C<os_release>, and C<kernel>, as from
L<Monitoring::Sneck::DangerNoodle::Agent::Inventory/identity>.

- runs :: Hash ref of cron IDs to hash refs of C<time> and C<job_id> of
their last run here.

- now :: Optional seconds since the epoch. Default :: now

    my $checked = check_cron_task( task => $task, allowed_signers => \@lines, required => 1, name => 'www:db:db-01',
        identity => $identity, runs => {} );

=cut

sub check_cron_task {
	my (%opts) = @_;

	my $task   = $opts{task};
	my $signed = $task->{cron_signed};
	my $document = document($signed);
	if ( !defined($document) ) {
		die("the job is not from a signed cron\n");
	}
	my $payload = eval { $document->payload };
	if ( ref($payload) ne 'HASH' || ( $payload->{kind} // '' ) ne 'cron' ) {
		die("the cron payload is not valid\n");
	}
	if ( ( $payload->{version} // '' ) ne '1' ) {
		die( 'the cron payload is version ' . ( $payload->{version} // 'unknown' ) . ", which is not understood\n" );
	}
	foreach my $key (qw(cron_id min_interval)) {
		if ( !defined( $payload->{$key} ) || ref( $payload->{$key} ) || $payload->{$key} !~ /\A[1-9][0-9]*\z/ ) {
			die( 'the cron payload has no ' . $key . "\n" );
		}
	}
	if (   ref( $payload->{job_details} ) ne 'HASH'
		|| ref( $payload->{targets} ) ne 'HASH'
		|| !defined( $payload->{job_type} )
		|| !defined( $payload->{salt} ) )
	{
		die("the cron payload has no job type, details, targets, or salt\n");
	}
	if ( $payload->{job_type} eq 'keyring_update' ) {
		die("keyrings can not come from a signed cron, as their keys are not signed\n");
	}

	my $verified = $document->verify( $opts{allowed_signers} );
	my $signers  = scalar( @{ $verified->{principals} // [] } );
	if ( $signers < $opts{required} ) {
		my $error = 'the cron is signed by ' . $signers . ' of the ' . $opts{required} . ' needed';
		if ( defined( $verified->{errors}[0] ) ) {
			$error .= ', ' . join( ', ', @{ $verified->{errors} } );
		}
		die( $error . "\n" );
	}

	my $now = $opts{now} // time;
	if ( defined( $payload->{not_after} ) && $now > $payload->{not_after} + $CLOCK_SKEW ) {
		die( 'the cron\'s signature ran out ' . gmtime( $payload->{not_after} ) . " UTC\n" );
	}

	my @name_parts = split( /:/, $opts{name}, 3 );
	my %self;
	if ( ref( $opts{identity} ) eq 'HASH' ) {
		%self = %{ $opts{identity} };
	}
	$self{slug}     = $name_parts[0];
	$self{group}    = $name_parts[1];
	$self{instance} = $name_parts[2];
	if ( !target_matches( $payload->{targets}, \%self ) ) {
		die( 'this instance, ' . $opts{name} . ", does not match the targets the cron was signed for\n" );
	}

	if ( !defined( $task->{job_id} ) || $task->{job_id} !~ /\A[1-9][0-9]*\z/ ) {
		die("the job has no ID\n");
	}
	my $last = $opts{runs}{ $payload->{cron_id} };
	if ( ref($last) eq 'HASH' ) {
		if ( $task->{job_id} <= ( $last->{job_id} // 0 ) ) {
			die(      'job '
					. $task->{job_id}
					. ' is not newer than the last run of cron '
					. $payload->{cron_id}
					. " here\n" );
		}
		my $slack = $payload->{min_interval} / 10;
		$slack = $CLOCK_SKEW if $slack > $CLOCK_SKEW;
		if ( $now - ( $last->{time} // 0 ) < $payload->{min_interval} - $slack ) {
			die(      'cron '
					. $payload->{cron_id}
					. ' last ran here '
					. ( $now - $last->{time} )
					. ' seconds ago, and was signed to run at most every '
					. $payload->{min_interval}
					. "\n" );
		}
	} ## end if ( ref($last) eq 'HASH' )

	my $details = _pinned_details( $payload, $task->{job_details}, $payload->{secrets} );

	return {
		task      => { %{$task}, job_type => $payload->{job_type}, job_details => $details },
		job_id    => $task->{job_id} + 0,
		cron_id   => $payload->{cron_id} + 0,
		not_after => $now + $payload->{min_interval},
	};
} ## end sub check_cron_task

=head2 check_template_task

Checks a task from a job made from a signed template, via the template's signatures in C<template_signed>, and returns what to
run, the same as L</check_task>. Dies saying why if it may not run. The
checks are...

- It has a template payload of a known version, with enough different
principals in the allowed signers file having signed it.

- It has not passed its C<not_after>.

- It is not a job type whose config is filled in per instance at pickup,
which a template can not sign, keyring_update, package_config,
files_deploy, repo_config, ensure, or a config unit's, see
L<System::Tasks::UnitConfig/units>, nor a multi
job with a step of one of those, keyring_update and ensure aside.

- This agent matches its target patterns, see L</target_matches>.

- Its job has not run here before, and its ID is not older than every
job of the template remembered here once that many are, see
L</record_template_run>. Not newer than the last, as chain links are
made before they are released, so may run out of order. If it has a
C<min_interval>, the last run was at least that long ago, less a little
slack, the smaller of five minutes and a tenth of it.

- What the server filled in matches the secrets it pinned.

What runs is the signed job type and details, with C<dry_run> added if
the job asks for it and it is a package, service, repo, or multi job,
as that does less than what was signed. For multi, every step is then a
dry run. The run timeout is the smaller of the job's and the signed
one, if it has one.

Returns a hash ref with C<task>, C<job_id>, C<template>, the template's
name, and C<not_after>, for remembering it.

Takes the same as L</check_cron_task>, C<runs> being template names to
hash refs of C<time> and C<job_id> of their last run here, and C<ran>,
the job IDs remembered, as L</record_template_run> keeps. Without
C<ran>, as kept by agents before it, the job ID must be newer than
C<job_id>.

    my $checked = check_template_task( task => $task, allowed_signers => \@lines, required => 1,
        name => 'www:web:web-01', identity => $identity, runs => {} );

=cut

sub check_template_task {
	my (%opts) = @_;

	my $task   = $opts{task};
	my $signed = $task->{template_signed};
	my $document = document($signed);
	if ( !defined($document) ) {
		die("the job is not from a signed template\n");
	}
	my $payload = eval { $document->payload };
	if ( ref($payload) ne 'HASH' || ( $payload->{kind} // '' ) ne 'template' ) {
		die("the template payload is not valid\n");
	}
	if ( ( $payload->{version} // '' ) ne '1' ) {
		die(      'the template payload is version '
				. ( $payload->{version} // 'unknown' )
				. ", which is not understood\n" );
	}
	if (  !defined( $payload->{name} )
		|| ref( $payload->{name} )
		|| $payload->{name} !~ /\A[A-Za-z0-9_][A-Za-z0-9_.\-]*\z/ )
	{
		die("the template payload has no name\n");
	}
	foreach my $key (qw(min_interval not_after)) {
		if ( !defined( $payload->{$key} ) || ref( $payload->{$key} ) || $payload->{$key} !~ /\A[0-9]+\z/ ) {
			die( 'the template payload has no ' . $key . "\n" );
		}
	}
	if (   ref( $payload->{job_details} ) ne 'HASH'
		|| ref( $payload->{targets} ) ne 'HASH'
		|| !defined( $payload->{job_type} )
		|| !defined( $payload->{salt} ) )
	{
		die("the template payload has no job type, details, targets, or salt\n");
	}
	# job types whose config is filled in at pickup, so is not signed
	my %unsigned_config = map { $_ => 1 }
		( @FILLED_AT_PICKUP, map { $_->{job_type} } @{ System::Tasks::UnitConfig::units() } );
	if ( $unsigned_config{ $payload->{job_type} } || $payload->{job_type} =~ /\A(?:keyring_update|ensure)\z/ ) {
		die( $payload->{job_type} . " jobs can not come from a signed template, as what they get is not signed\n" );
	}
	if ( $payload->{job_type} eq 'multi' && ref( $payload->{job_details}{steps} ) eq 'ARRAY' ) {
		foreach my $step ( @{ $payload->{job_details}{steps} } ) {
			next if ref($step) ne 'HASH';
			my $step_job_type = $step->{job_type};
			next if !defined($step_job_type);
			next if !$unsigned_config{$step_job_type};
			die(      'multi jobs with a '
					. $step->{job_type}
					. " step can not come from a signed template, as what they get is not signed\n" );
		}
	} ## end if ( $payload->{job_type} eq 'multi' && ref...)

	my $verified = $document->verify( $opts{allowed_signers} );
	my $signers  = scalar( @{ $verified->{principals} // [] } );
	if ( $signers < $opts{required} ) {
		my $error = 'the template is signed by ' . $signers . ' of the ' . $opts{required} . ' needed';
		if ( defined( $verified->{errors}[0] ) ) {
			$error .= ', ' . join( ', ', @{ $verified->{errors} } );
		}
		die( $error . "\n" );
	}

	my $now = $opts{now} // time;
	if ( $now > $payload->{not_after} + $CLOCK_SKEW ) {
		die( 'the template\'s signature ran out ' . gmtime( $payload->{not_after} ) . " UTC\n" );
	}

	my @name_parts = split( /:/, $opts{name}, 3 );
	my %self;
	if ( ref( $opts{identity} ) eq 'HASH' ) {
		%self = %{ $opts{identity} };
	}
	$self{slug}     = $name_parts[0];
	$self{group}    = $name_parts[1];
	$self{instance} = $name_parts[2];
	if ( !target_matches( $payload->{targets}, \%self ) ) {
		die( 'this instance, ' . $opts{name} . ", does not match the targets the template was signed for\n" );
	}

	if ( !defined( $task->{job_id} ) || $task->{job_id} !~ /\A[1-9][0-9]*\z/ ) {
		die("the job has no ID\n");
	}
	my $last = $opts{runs}{ $payload->{name} };
	if ( ref($last) eq 'HASH' ) {
		if ( ref( $last->{ran} ) eq 'ARRAY' ) {
			my %ran;
			foreach my $ran_id ( @{ $last->{ran} } ) {
				$ran{$ran_id} = 1;
			}
			if ( $ran{ $task->{job_id} } ) {
				die( 'job ' . $task->{job_id} . ' already ran here from template ' . $payload->{name} . "\n" );
			}
			my $oldest = min( @{ $last->{ran} } );
			if (   scalar( @{ $last->{ran} } ) >= $MAX_TEMPLATE_RUNS
				&& defined($oldest)
				&& $task->{job_id} < $oldest )
			{
				die(      'job '
						. $task->{job_id}
						. ' is older than every run of template '
						. $payload->{name}
						. " remembered here\n" );
			} ## end if ( scalar( @{ $last->{ran} } ) >= $MAX_TEMPLATE_RUNS...)
		} elsif ( $task->{job_id} <= ( $last->{job_id} // 0 ) ) {
			die(      'job '
					. $task->{job_id}
					. ' is not newer than the last run of template '
					. $payload->{name}
					. " here\n" );
		}
		if ( $payload->{min_interval} > 0 ) {
			my $slack = $payload->{min_interval} / 10;
			$slack = $CLOCK_SKEW if $slack > $CLOCK_SKEW;
			if ( $now - ( $last->{time} // 0 ) < $payload->{min_interval} - $slack ) {
				die(      'template '
						. $payload->{name}
						. ' last ran here '
						. ( $now - $last->{time} )
						. ' seconds ago, and was signed to run at most every '
						. $payload->{min_interval}
						. "\n" );
			}
		} ## end if ( $payload->{min_interval} > 0 )
	} ## end if ( ref($last) eq 'HASH' )

	my $details = _pinned_details( $payload, $task->{job_details}, $payload->{secrets} );
	if (   ref( $task->{job_details} ) eq 'HASH'
		&& $task->{job_details}{dry_run}
		&& $payload->{job_type} =~ /\A(?:package|service|repo|multi)\z/ )
	{
		$details->{dry_run} = JSON::true();
	}
	my %run = ( %{$task}, job_type => $payload->{job_type}, job_details => $details );
	if ( defined( $payload->{run_timeout} ) ) {
		my $signed_timeout_is_shorter = 0;
		if ( !defined( $task->{run_timeout} ) ) {
			$signed_timeout_is_shorter = 1;
		} elsif ( $task->{run_timeout} > $payload->{run_timeout} ) {
			$signed_timeout_is_shorter = 1;
		}
		if ($signed_timeout_is_shorter) {
			$run{run_timeout} = $payload->{run_timeout} + 0;
		}
	} ## end if ( defined( $payload->{run_timeout} ) )

	return {
		task      => \%run,
		job_id    => $task->{job_id} + 0,
		template  => $payload->{name},
		not_after => $now + 86400,
	};
} ## end sub check_template_task

=head2 record_template_run

Remembers a job of a signed template as run here, for
L</check_template_task>. Returns a new hash ref of C<time>, now,
C<job_id>, the newest job ID run, and C<ran>, the job IDs run, oldest
first, at most C<$MAX_TEMPLATE_RUNS>, 1000, the oldest dropped past
that. A job older than all of them is then refused, as it may have been
one dropped.

- last :: The template's entry in the runs, or undef. One from before
C<ran> was kept starts it with its C<job_id>.

- job_id :: The job just run.

- now :: Seconds since the epoch.

    $runs->{reboot} = record_template_run( $runs->{reboot}, 42, time );
    # { time => 1800000000, job_id => 42, ran => [ 40, 42 ] }

=cut

sub record_template_run {
	my ( $last, $job_id, $now ) = @_;

	my @ran;
	if ( ref($last) eq 'HASH' ) {
		if ( ref( $last->{ran} ) eq 'ARRAY' ) {
			@ran = @{ $last->{ran} };
		} elsif ( defined( $last->{job_id} ) ) {
			@ran = ( $last->{job_id} );
		}
	}
	push( @ran, $job_id );
	my %unique = map { $_ + 0 => 1 } @ran;
	@ran = sort { $a <=> $b } keys(%unique);
	if ( scalar(@ran) > $MAX_TEMPLATE_RUNS ) {
		@ran = @ran[ -$MAX_TEMPLATE_RUNS .. -1 ];
	}

	return { time => $now, job_id => max(@ran), ran => \@ran };
} ## end sub record_template_run

=head2 target_matches

Returns 1 if a instance matches a signed cron's or template's target patterns,
otherwise 0. Patterns are the same as the server's: whole names, globs
with C<*>, or regexes wrapped in C</>. A empty list matches everything,
and any pattern in a list matching is enough. Group patterns only match
the primary group.

- targets :: Hash ref of C<slugs>, C<groups>, C<instances>, C<os>,
C<os_releases>, and C<kernels>, each a array ref of patterns.

- instance :: Hash ref of C<slug>, C<group>, C<instance>, C<os>,
C<os_release>, and C<kernel>.

    target_matches( { groups => ['db'], os => ['freebsd'] }, { slug => 'www', group => 'db', instance => 'db-01', os => 'freebsd' } );    # 1

=cut

sub target_matches {
	my ( $targets, $instance ) = @_;

	my %fields = (
		slugs       => 'slug',
		groups      => 'group',
		instances   => 'instance',
		os          => 'os',
		os_releases => 'os_release',
		kernels     => 'kernel',
	);
	foreach my $kind ( sort( keys(%fields) ) ) {
		my $patterns = $targets->{$kind};
		next if ref($patterns) ne 'ARRAY';
		next if !defined( $patterns->[0] );
		my $value = $instance->{ $fields{$kind} };
		return 0 if !defined($value);
		my $matched = 0;
		foreach my $pattern ( @{$patterns} ) {
			next if !defined($pattern);
			next if ref($pattern);
			if ( _pattern_matches( $pattern, $value ) ) {
				$matched = 1;
				last;
			}
		}
		return 0 if !$matched;
	} ## end foreach my $kind ( sort( keys(%fields) ) )

	return 1;
} ## end sub target_matches

# _pattern_matches
#
# Matches one target pattern against a value, the same as the server's
# Monitoring::Sneck::DangerNoodle::Target: a regex wrapped in /, a glob
# with *, or else the whole value.
#
# Args...
#   - pattern :: The pattern, such as 'web-*' or '/^db-\d+$/'.
#   - value :: What to match it against.
#
# Returns 1 if it matches, otherwise 0. A regex that does not compile
# never matches.
#
# Example...
#   _pattern_matches( 'web-*', 'web-01' );    # 1
sub _pattern_matches {
	my ( $pattern, $value ) = @_;

	if ( length($pattern) >= 2 && $pattern =~ /\A\/(.+)\/\z/s ) {
		my $inner_pattern = $1;
		my $regex         = eval { qr/$inner_pattern/ };
		return 0 if !defined($regex);
		return 1 if $value =~ $regex;
		return 0;
	}
	if ( $pattern =~ /\*/ ) {
		my @glob_pieces = split( /\*/, $pattern, -1 );
		my @quoted_pieces;
		foreach my $glob_piece (@glob_pieces) {
			push( @quoted_pieces, quotemeta($glob_piece) );
		}
		my $glob = join( '.*', @quoted_pieces );
		return 1 if $value =~ /\A$glob\z/;
		return 0;
	} ## end if ( $pattern =~ /\*/ )

	return 1 if $value eq $pattern;
	return 0;
} ## end sub _pattern_matches

=head2 value_hash

Returns the SHA-256 hex hash of a value the server fills in, the same as
the server makes for the payload. It is of the salt, the kind, the name,
and the value as bytes, joined by NUL characters. Env values are taken
as text and hashed as UTF-8. File values are hashed as the decoded
bytes, not the base64.

    my $hash = value_hash( $salt, 'env', 'DB_PASS', 'hunter2' );

=cut

sub value_hash {
	my ( $salt, $kind, $name, $value ) = @_;

	my $bytes;
	if ( $kind eq 'files' ) {
		$bytes = decode_base64( $value // '' );
	} else {
		my $text = $value;
		if ( !defined($text) ) {
			$text = '';
		}
		# Stringified so a number is hashed as its text, as the server does.
		$bytes = encode( 'UTF-8', "$text" );
	}

	return sha256_hex( join( "\0", $salt, $kind, $name, $bytes ) );
} ## end sub value_hash

1;
