package Monitoring::Sneck::DangerNoodle::Agent::App::Command::status;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::Agent::App -command;
use JSON;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::App::Command::status - shows the agent state

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    agent_dangernoodle [-b <base dir>] status [-p]

=head1 DESCRIPTION

Prints the state, minus the API keys, and any results waiting to be
uploaded. Settings that are arrays or hashes, such as C<file_paths>,
are printed as JSON on one line. With -p, also polls the endpoint to
check it works.

=cut

sub abstract { return 'show the agent state' }

sub usage_desc { return '%c status %o' }

sub opt_spec {
	return ( [ 'poll|p', 'also poll the endpoint' ], );
}

sub validate_args {
	my ( $self, $opt, $args ) = @_;

	$self->usage_error('takes no args') if defined( $args->[0] );

	return;
}

sub execute {
	my ( $self, $opt, $args ) = @_;

	my $agent = $self->agent;
	my $state = $agent->agent_state;
	my $json  = JSON->new->canonical(1);

	foreach my $key ( sort( keys( %{$state} ) ) ) {
		if ( $key eq 'api_key' || $key eq 'api_key_new' ) {
			next;
		}
		my $value = $state->{$key};
		if ( JSON::is_bool($value) ) {
			if ($value) {
				$value = 'true';
			} else {
				$value = 'false';
			}
		} elsif ( ref($value) ) {
			$value = $json->encode($value);
		}
		printf( "%-16s %s\n", $key, $value // '' );
	} ## end foreach my $key ( sort( keys( %{$state} ) ) )
	printf( "%-16s %s\n", 'full_name', $agent->full_name );
	my $api_key_pending = 'no';
	if ( defined( $state->{api_key_new} ) ) {
		$api_key_pending = 'yes';
	}
	printf( "%-16s %s\n", 'api_key_pending', $api_key_pending );
	printf( "%-16s %s\n", 'outbox',          join( ',', @{ $agent->outbox } ) );
	my $keyring         = eval { $agent->keyring };
	my $keyring_summary = 'none';
	if ( ref($keyring) eq 'HASH' ) {
		$keyring_summary
			= 'job ' . $keyring->{job_id} . ', ' . scalar( @{ $keyring->{keys} // [] } ) . ' key(s)';
	}
	printf( "%-16s %s\n", 'keyring', $keyring_summary );

	if ( $opt->{poll} ) {
		my $poll = eval { $agent->poll };
		if ( !defined($poll) ) {
			print STDERR $EVAL_ERROR;
			exit 1;
		}
		printf( "%-16s %s\n", 'poll',          'ok' );
		printf( "%-16s %s\n", 'poll_interval', $poll->{poll_interval} );
		printf( "%-16s %s\n", 'ready_tasks',   join( ',', map { $_->{id} } @{ $poll->{tasks} } ) );
	} ## end if ( $opt->{poll} )

	return;
} ## end sub execute

1;
