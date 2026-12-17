package Monitoring::Sneck::DangerNoodle::Agent::App::Command::register;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::Agent::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::App::Command::register - registers the agent

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    agent_dangernoodle [-b <base dir>] register -e <endpoint> -k <registration key>
        -s <slug> -g <group> -i <instance> [-a <api key>] [-r]
        [--i-know-http-is-insecure] [--i-know-unverified-tls-is-insecure]
        [--hostname <hostname>] [--ca-file <file>]
        [--sneck-cache <file>] [-t <job type>] [--base-dir-mode <mode>]
        [--base-dir-group <group>]

=head1 DESCRIPTION

-t limits the job types the agent will run, more than once or comma
separated: sneck_fetch, api_key_update, inventory, shell, ansible,
script, keyring_update, package_upgrade, package, service, repo,
service_config, package_config, or files_deploy. Tasks of other types
are reported as errored without running.
It is saved as C<job_types> in C<agent.json>. Leaving out api_key_update
means the API key can only be changed by registering again.

Registers with the endpoint and writes C<$base_dir/agent.json>.

The registration key may also be given via the
C<DANGERNOODLE_REGISTRATION_KEY> environment variable, which keeps it
out of the process list. Likewise for the API key via
C<DANGERNOODLE_API_KEY>. If no API key is given, one is generated.

A http endpoint sends the API key in the clear, so it requires
--i-know-http-is-insecure.

The endpoint's TLS cert is always verified, against the system's CAs
or --ca-file. Skipping that, such as for a self-signed cert, requires
--i-know-unverified-tls-is-insecure.

-r replaces a existing instance on the endpoint, if the registration
key allows it, and a existing state file.

=cut

sub abstract { return 'register with the endpoint' }

sub usage_desc { return '%c register %o' }

sub opt_spec {
	return (
		[ 'endpoint|e=s',            'endpoint URL, such as https://dn.example.org:5443' ],
		[ 'key|k=s',                 'registration key' ],
		[ 'slug|s=s',                'slug' ],
		[ 'group|g=s',               'primary group' ],
		[ 'instance|i=s',            'instance name' ],
		[ 'api-key|a=s',             'API key, generated if not given' ],
		[ 'reregister|r',            'replace a existing instance and state file' ],
		[ 'i-know-http-is-insecure', 'allow a http endpoint' ],
		[ 'i-know-unverified-tls-is-insecure', 'do not verify the endpoint TLS cert' ],
		[ 'hostname=s',              'hostname to report' ],
		[ 'ca-file=s',               'CA file for verifying the endpoint' ],
		[ 'sneck-cache=s',           'sneck cache file for sneck_fetch' ],
		[ 'job-types|t=s@',          'the only job types to run, comma separated' ],
		[ 'base-dir-mode=s',         'base dir mode, such as 0750, default 0700' ],
		[ 'base-dir-group=s',        'base dir group, a name or GID' ],
	);
} ## end sub opt_spec

sub validate_args {
	my ( $self, $opt, $args ) = @_;

	$self->usage_error('takes no args') if defined( $args->[0] );
	foreach my $required (qw(endpoint slug group instance)) {
		$self->usage_error( '--' . $required . ' is required' ) if !defined( $opt->{$required} );
	}
	if ( !defined( $opt->{key} ) && !defined( $ENV{DANGERNOODLE_REGISTRATION_KEY} ) ) {
		$self->usage_error('--key or DANGERNOODLE_REGISTRATION_KEY is required');
	}

	return;
} ## end sub validate_args

sub execute {
	my ( $self, $opt, $args ) = @_;

	require Monitoring::Sneck::DangerNoodle::Agent;

	my $job_types;
	if ( defined( $opt->{job_types} ) ) {
		my @split_job_types;
		foreach my $job_type_arg ( @{ $opt->{job_types} } ) {
			push( @split_job_types, split( /,/, $job_type_arg ) );
		}
		$job_types = \@split_job_types;
	}

	my $state = eval {
		Monitoring::Sneck::DangerNoodle::Agent->register(
			base_dir         => $self->app->global_options->{base_dir},
			endpoint         => $opt->{endpoint},
			registration_key => $opt->{key} // $ENV{DANGERNOODLE_REGISTRATION_KEY},
			slug             => $opt->{slug},
			group            => $opt->{group},
			instance         => $opt->{instance},
			api_key          => $opt->{api_key} // $ENV{DANGERNOODLE_API_KEY},
			reregister       => $opt->{reregister},
			allow_http       => $opt->{i_know_http_is_insecure},
			tls_insecure     => $opt->{i_know_unverified_tls_is_insecure},
			hostname         => $opt->{hostname},
			ca_file          => $opt->{ca_file},
			sneck_cache      => $opt->{sneck_cache},
			job_types        => $job_types,
			base_dir_mode    => $opt->{base_dir_mode},
			base_dir_group   => $opt->{base_dir_group},
		);
	};
	if ( !defined($state) ) {
		my $error = $EVAL_ERROR;
		$error =~ s/\n+\z//;
		print STDERR $error . "\n";
		exit 1;
	}

	print 'registered as '
		. join( ':', $state->{slug}, $state->{group}, $state->{instance} )
		. ' with '
		. $state->{endpoint} . "\n";

	return;
} ## end sub execute

1;
