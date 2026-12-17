package Monitoring::Sneck::DangerNoodle::Agent::App::Command::selftest;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::Agent::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::App::Command::selftest - checks the agent works

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    agent_dangernoodle [-b <base dir>] selftest

=head1 DESCRIPTION

Pings the endpoint and collects a basic inventory, sending and saving
nothing, then prints what it checked. Exits 0 if it all worked, else
prints why to stderr and exits 1. An agent_update task runs this on the
new agent before putting it in place, failing it if it exits non-zero or
prints anything to stderr. See
L<Monitoring::Sneck::DangerNoodle::Agent/selftest>.

=cut

sub abstract { return 'check the agent works' }

sub usage_desc { return '%c selftest' }

sub validate_args {
	my ( $self, $opt, $args ) = @_;

	$self->usage_error('takes no args') if defined( $args->[0] );

	return;
}

sub execute {
	my ( $self, $opt, $args ) = @_;

	my $agent = $self->agent;
	my $lines = eval { $agent->selftest };
	if ( !defined($lines) ) {
		my $error = $EVAL_ERROR;
		$error =~ s/\n+\z//;
		print STDERR $error . "\n";
		exit 1;
	}
	print join( "\n", @{$lines} ) . "\n";

	return;
} ## end sub execute

1;
