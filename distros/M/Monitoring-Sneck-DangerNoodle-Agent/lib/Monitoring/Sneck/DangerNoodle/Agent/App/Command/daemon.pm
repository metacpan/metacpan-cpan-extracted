package Monitoring::Sneck::DangerNoodle::Agent::App::Command::daemon;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::Agent::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::App::Command::daemon - runs the agent

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    agent_dangernoodle [-b <base dir>] daemon

=head1 DESCRIPTION

Runs the agent in the foreground until sent TERM or INT. Logs go to
STDERR.

=cut

sub abstract { return 'run the agent' }

sub usage_desc { return '%c daemon' }

sub validate_args {
	my ( $self, $opt, $args ) = @_;

	$self->usage_error('takes no args') if defined( $args->[0] );

	return;
}

sub execute {
	my ( $self, $opt, $args ) = @_;

	$self->agent->run;

	return;
}

1;
