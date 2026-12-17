package Monitoring::Sneck::DangerNoodle::App::Command::agent;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use Time::HiRes qw(sleep);
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::agent - build fatpacked agents for agent_update jobs

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle agent build [--min-perl <version>] [--note <note>] [-w]
    dangernoodle agent list
    dangernoodle agent show <id>
    dangernoodle agent remove <id>

=head1 DESCRIPTION

Builds single file agents on the server, handed out by agent_update
jobs, see C<docs/agent-updates.md>. The agent's dist, System::InvAndConf,
and App::FatPacker must be installed on the server, or found in
C<agent_build_lib> from the config.

- build :: Starts a build. It runs in the background, so -w waits for it
and shows how it went. --min-perl is the oldest Perl it should run on,
default 5.022, used to list the modules a host with that Perl needs.
Needs C<agent_build.create>.

- list :: Every build, newest first. Needs C<agent_build.list>.

- show :: One build, and the unfinished agent_update jobs handing it
out. Needs C<agent_build.list>.

- remove :: Removes a build and its file. Refused while it is building
or unfinished jobs hand it out. Needs C<agent_build.remove>.

=head1 EXAMPLES

    dangernoodle agent build -w
    dangernoodle job create -t agent_update --build latest -s '*' --canary-count 2

=cut

sub abstract { return 'build fatpacked agents for agent_update jobs' }

sub usage_desc { return '%c agent <build|list|show|remove> [id] %o' }

sub opt_spec {
	return (
		[ 'min-perl=s', 'oldest Perl it should run on, such as 5.026, for build' ],
		[ 'note=s',     'note kept with it, for build' ],
		[ 'wait|w',     'wait for it to finish, for build' ],
	);
}

sub actions {
	return {
		build  => 'action_build',
		list   => 'action_list',
		show   => 'action_show',
		remove => 'action_remove',
	};
}

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	return {
		'min-perl' => ['build'],
		note       => ['build'],
		wait       => ['build'],
	};
}

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return {
		show   => 'agent-build',
		remove => 'agent-build',
	};
}

my @LIST_COLUMNS = qw(id state agent_version invandconf_version perl_version bytes sha256 created_by ctime);

my @SHOW_ORDER = qw(id state sha256 bytes agent_version invandconf_version perl_version min_perl packed host_needs
	not_core_at_min error note created_by ctime done_at path jobs);

# Seconds between checks while waiting on a build.
my $WAIT_INTERVAL = 2;

sub action_build {
	my ( $self, $opt ) = @_;

	my %args;
	$args{min_perl} = $opt->{min_perl} if defined( $opt->{min_perl} );
	$args{note}     = $opt->{note}     if defined( $opt->{note} );
	my $row = $self->call( 'agent_build.create', \%args )->{row};

	while ( $opt->{wait} && $row->{state} eq 'building' ) {
		sleep($WAIT_INTERVAL);
		$row = $self->call( 'agent_build.show', { id => $row->{id} } )->{row};
	}

	if ( $self->json_mode ) {
		$self->print_json( { row => $row } );
	} else {
		$self->print_row( row => $row, order => \@SHOW_ORDER );
	}
	if ( $row->{state} eq 'failed' ) {
		exit 1;
	}

	return;
} ## end sub action_build

sub action_list {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'agent_build.list', {} );
	$self->print_table( columns => \@LIST_COLUMNS, rows => $result->{rows} );

	return;
}

sub action_show {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'agent_build.show', { id => $self->need_arg( $id, 'agent build ID' ) } );
	$self->print_row( row => $result->{row}, order => \@SHOW_ORDER );

	return;
}

sub action_remove {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'agent_build.remove', { id => $self->need_arg( $id, 'agent build ID' ) } );
	$self->print_json_or( $result, 'removed agent build ' . $result->{removed} . "\n" );

	return;
}

1;
