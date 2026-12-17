package Monitoring::Sneck::DangerNoodle::Agent::App::Command::once;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::Agent::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::App::Command::once - polls once and runs any ready tasks

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    agent_dangernoodle [-b <base dir>] once

=head1 DESCRIPTION

Uploads waiting results, polls once, runs any ready tasks, and exits.
Useful for testing. Do not run it while the daemon is running.

=cut

sub abstract { return 'poll once and run any ready tasks' }

sub usage_desc { return '%c once' }

sub validate_args {
	my ( $self, $opt, $args ) = @_;

	$self->usage_error('takes no args') if defined( $args->[0] );

	return;
}

sub execute {
	my ( $self, $opt, $args ) = @_;

	my $agent = $self->agent;
	my $ran   = eval { $agent->once };
	if ($EVAL_ERROR) {
		print STDERR $EVAL_ERROR;
		exit 1;
	}
	print 'ran ' . $ran . " task(s)\n";

	return;
} ## end sub execute

1;
