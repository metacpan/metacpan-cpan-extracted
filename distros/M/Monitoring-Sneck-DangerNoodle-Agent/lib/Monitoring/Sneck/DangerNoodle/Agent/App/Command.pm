package Monitoring::Sneck::DangerNoodle::Agent::App::Command;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use App::Cmd::Setup -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::App::Command - base class for agent_dangernoodle commands

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 METHODS

=head2 agent

Returns a L<Monitoring::Sneck::DangerNoodle::Agent> for the base dir.
Prints the error and exits 1 if it can not be loaded.

=cut

sub agent {
	my ($self) = @_;

	require Monitoring::Sneck::DangerNoodle::Agent;
	my $agent
		= eval { Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $self->app->global_options->{base_dir} ) };
	if ( !defined($agent) ) {
		my $error = $EVAL_ERROR;
		$error =~ s/\n+\z//;
		print STDERR $error . "\n";
		exit 1;
	}

	return $agent;
} ## end sub agent

1;
