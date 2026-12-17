package Monitoring::Sneck::DangerNoodle::App::Command::sneck;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::sneck - show sneck check results

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle sneck list [<instance filter>]
    dangernoodle sneck show <full name> [-r]
    dangernoodle sneck failing [<instance filter>]
    dangernoodle sneck history <full name> [-c <check>]

=head1 DESCRIPTION

Shows the results of the sneck checks on each instance, as sent by the
agent or fetched via a sneck_fetch job. For compliance checks, see
C<dangernoodle compliance>.

list shows each instance's counts and when results last arrived, show
every check on one instance, failing every check that is not ok, and
history changes to one instance's results, -c limiting it to one
check. -r on show includes checks no longer reported.

The instance filter is the same as for C<instance list>.

An instance is stale if nothing has been received from it for longer
than C<sneck_stale> in the config.

=cut

sub abstract { return 'show sneck check results' }

sub usage_desc { return '%c sneck <list|show|failing|history> [full name] %o' }

sub opt_spec {
	my ($class) = @_;

	return (
		$class->filter_opt_spec,
		[ 'removed|r', 'include checks no longer reported, for show' ],
		[ 'check|c=s', 'limit to one check, for history' ],
	);
}

sub actions {
	return {
		list    => 'action_list',
		show    => 'action_show',
		failing => 'action_failing',
		history => 'action_history',
	};
}

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	my ($self) = @_;

	my %option_actions = ( removed => ['show'], check => ['history'] );
	foreach my $option ( $self->filter_options ) {
		$option_actions{$option} = [ 'list', 'failing' ];
	}

	return \%option_actions;
} ## end sub option_actions

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return {
		show    => 'full-name',
		history => 'full-name',
	};
}

sub action_list {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'sneck.list', $self->instance_filter($opt) );
	$self->print_table(
		columns =>
			[ 'full_name', 'ok', 'warning', 'critical', 'unknown', 'errored', 'alert', 'received_at', 'stale' ],
		rows => $result->{rows},
	);

	return;
} ## end sub action_list

sub action_show {
	my ( $self, $opt, $name ) = @_;

	my %show_args = ( name => $self->need_arg( $name, 'full name' ), removed => 0 );
	if ( $opt->{removed} ) {
		$show_args{removed} = 1;
	}
	my $result = $self->call( 'sneck.show', \%show_args );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	if ( !defined( $result->{status} ) ) {
		print 'no sneck results for ' . $result->{full_name} . "\n";
		return;
	}
	my $stale = '';
	if ( $result->{status}{stale} ) {
		$stale = ', stale';
	}
	print $result->{full_name} . ', received ' . $self->format_value( $result->{status}{received_at} ) . $stale . "\n";
	$self->print_table(
		columns => [ 'name', 'state', 'exit', 'output', 'present', 'last_seen' ],
		rows    => $result->{checks},
	);

	return;
} ## end sub action_show

sub action_failing {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'sneck.failing', $self->instance_filter($opt) );
	$self->print_table(
		columns => [ 'full_name', 'name', 'state', 'exit', 'output', 'last_seen' ],
		rows    => $result->{rows},
		raw     => $result->{rows},
	);

	return;
} ## end sub action_failing

sub action_history {
	my ( $self, $opt, $name ) = @_;

	my %args = ( name => $self->need_arg( $name, 'full name' ) );
	$args{check} = $opt->{check} if defined( $opt->{check} );
	$self->print_history( $self->call( 'sneck.history', \%args ), extra => ['check'] );

	return;
}

1;
