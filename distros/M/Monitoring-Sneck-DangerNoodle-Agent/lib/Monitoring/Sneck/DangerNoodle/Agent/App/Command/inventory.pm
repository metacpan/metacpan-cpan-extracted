package Monitoring::Sneck::DangerNoodle::Agent::App::Command::inventory;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::Agent::App -command;
use JSON;
use File::Spec;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::App::Command::inventory - collects or pushes the inventory

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    agent_dangernoodle [-b <base dir>] inventory [-p]

=head1 DESCRIPTION

Collects the inventory and prints it as JSON, as it would be sent, with
the inventory settings of C<agent.json>, dying as a push would if one
is not valid. Before the agent is registered, with no C<agent.json>,
it is collected with the defaults. With -p, sends it to the endpoint
now instead, which needs the agent to be registered.

Run it as root, as serials and DIMM info usually need it.

=cut

sub abstract { return 'collect or push the inventory' }

sub usage_desc { return '%c inventory %o' }

sub opt_spec {
	return ( [ 'push|p', 'send it to the endpoint now' ], );
}

sub validate_args {
	my ( $self, $opt, $args ) = @_;

	$self->usage_error('takes no args') if defined( $args->[0] );

	return;
}

sub execute {
	my ( $self, $opt, $args ) = @_;

	if ( $opt->{push} ) {
		my $agent = $self->agent;
		eval { $agent->push_inventory( force => 1 ); };
		if ($EVAL_ERROR) {
			print STDERR $EVAL_ERROR;
			exit 1;
		}
		return;
	}

	require Monitoring::Sneck::DangerNoodle::Agent;
	my $base_dir = $self->app->global_options->{base_dir} // $Monitoring::Sneck::DangerNoodle::Agent::DEFAULT_BASE_DIR;
	my $report;
	if ( -e File::Spec->catfile( $base_dir, 'agent.json' ) ) {
		my $agent = $self->agent;
		$report = eval { $agent->collect_inventory };
	} else {
		$report = eval { Monitoring::Sneck::DangerNoodle::Agent::Inventory::collect() };
	}
	if ( !defined($report) ) {
		print STDERR $EVAL_ERROR;
		exit 1;
	}
	print JSON->new->utf8->canonical(1)->pretty->encode($report);

	return;
} ## end sub execute

1;
