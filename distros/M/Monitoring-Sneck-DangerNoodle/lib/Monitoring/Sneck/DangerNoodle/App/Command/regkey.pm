package Monitoring::Sneck::DangerNoodle::App::Command::regkey;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;
use JSON;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::regkey - manage registration keys

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle regkey list
    dangernoodle regkey show <id>
    dangernoodle regkey create [-s <slug>] [-g <group>] [-i <instance>] [-r]
        [--remaining <count>] [--expire <time>] [-d <description>]
    dangernoodle regkey edit <id> [-s <slug>] [-g <group>] [-i <instance>] [-r|-R]
        [--remaining <count>|--unlimited] [--expire <time>|--no-expire] [-d <description>]
        [--clear-slugs] [--clear-groups] [--clear-instances]
    dangernoodle regkey delete <id>
    dangernoodle regkey history <id>

=head1 DESCRIPTION

A registration key lets agents register as new instances. See
L<Monitoring::Sneck::DangerNoodle::Agent>.

-s, -g, and -i are patterns limiting the slugs, groups, and instance
names the key may register. Each may be given more than once or comma
separated. An empty list allows anything. The slug and group must
already exist for registration to work.

-r allows reregistering an instance that already exists, which replaces
its API key. -R disallows it, for edit.

--remaining is how many more times the key may be used, unlimited if
not given. --expire is when the key stops working, anything PostgreSQL
takes as a time, never if not given.

For edit, each list given replaces the existing one, --clear-* empties
one, and --unlimited and --no-expire clear the limit and expiry.

The key is printed once on creation and cannot be shown again.

=cut

sub abstract { return 'manage registration keys' }

sub usage_desc { return '%c regkey <list|show|create|edit|delete|history> [id] %o' }

sub opt_spec {
	return (
		[ 'slug|s=s@',       'slug patterns' ],
		[ 'group|g=s@',      'group patterns' ],
		[ 'instance|i=s@',   'instance patterns' ],
		[ 'reregister|r',    'allow reregistering' ],
		[ 'no-reregister|R', 'disallow reregistering, for edit' ],
		[ 'remaining=i',     'uses remaining' ],
		[ 'unlimited',       'unlimited uses, for edit' ],
		[ 'expire=s',        'expire time' ],
		[ 'no-expire',       'never expire, for edit' ],
		[ 'description|d=s', 'description' ],
		[ 'clear-slugs',     'empty the slug patterns, for edit' ],
		[ 'clear-groups',    'empty the group patterns, for edit' ],
		[ 'clear-instances', 'empty the instance patterns, for edit' ],
	);
} ## end sub opt_spec

sub actions {
	return {
		list    => 'action_list',
		show    => 'action_show',
		create  => 'action_create',
		edit    => 'action_edit',
		delete  => 'action_delete',
		history => 'action_history',
	};
} ## end sub actions

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	my %option_actions;
	foreach my $option (qw(slug group instance reregister remaining expire description)) {
		$option_actions{$option} = [ 'create', 'edit' ];
	}
	foreach my $option (qw(no-reregister unlimited no-expire clear-slugs clear-groups clear-instances)) {
		$option_actions{$option} = ['edit'];
	}

	return \%option_actions;
} ## end sub option_actions

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return {
		show    => 'regkey',
		edit    => 'regkey',
		delete  => 'regkey',
		history => 'regkey',
	};
}

my @COLUMNS = ( 'id', 'description', 'slugs', 'groups', 'instances', 'reregister', 'remaining', 'expire' );

# _values
#
# Builds the args for regkey.create or regkey.edit from the options.
#
# Args...
#   - opt :: The Getopt::Long::Descriptive options object.
#   - edit :: If true, only given options are included and the clearing
#     options are honored.
#
# Returns a hash ref of args.
#
# Example...
#   $self->_values( $opt, 0 );    # { groups => ['web'], reregister => false, remaining => undef, ... }
sub _values {
	my ( $self, $opt, $edit ) = @_;

	my %values;
	foreach my $pair (
		[ 'slug',     'slugs',     'clear_slugs' ],
		[ 'group',    'groups',    'clear_groups' ],
		[ 'instance', 'instances', 'clear_instances' ]
		)
	{
		my ( $option, $key, $clear ) = @{$pair};
		if ( $edit && $opt->{$clear} ) {
			$values{$key} = [];
		} elsif ( defined( $opt->{$option} ) ) {
			$values{$key} = $self->split_list( $opt->{$option} );
		} elsif ( !$edit ) {
			$values{$key} = [];
		}
	} ## end foreach my $pair ( [ 'slug', 'slugs', 'clear_slugs'...])

	if ( $opt->{reregister} ) {
		$values{reregister} = JSON::true();
	} elsif ( $opt->{no_reregister} || !$edit ) {
		$values{reregister} = JSON::false();
	}

	if ( defined( $opt->{remaining} ) ) {
		$values{remaining} = $opt->{remaining};
	} elsif ( $opt->{unlimited} || !$edit ) {
		$values{remaining} = undef;
	}

	if ( defined( $opt->{expire} ) ) {
		$values{expire} = $opt->{expire};
	} elsif ( $opt->{no_expire} || !$edit ) {
		$values{expire} = undef;
	}

	if ( defined( $opt->{description} ) ) {
		$values{description} = $opt->{description};
	}

	return \%values;
} ## end sub _values

sub action_list {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'regkey.list', {} );
	$self->print_table( columns => \@COLUMNS, rows => $result->{rows} );

	return;
}

sub action_show {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'regkey.show', { id => $self->need_arg( $id, 'registration key ID' ) } );
	$self->print_row( row => $result->{row}, order => [ @COLUMNS, 'ctime', 'mtime' ] );

	return;
}

sub action_create {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'regkey.create', $self->_values( $opt, 0 ) );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	$self->print_row( row => $result->{row}, order => [ @COLUMNS, 'ctime', 'mtime' ] );
	print "\nkey: " . $result->{key} . "\n\nThis is the only time the key will be shown.\n";

	return;
} ## end sub action_create

sub action_edit {
	my ( $self, $opt, $id ) = @_;

	my $values = $self->_values( $opt, 1 );
	$values->{id} = $self->need_arg( $id, 'registration key ID' );

	my $result = $self->call( 'regkey.edit', $values );
	$self->print_row( row => $result->{row}, order => [ @COLUMNS, 'ctime', 'mtime' ] );

	return;
} ## end sub action_edit

sub action_delete {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'regkey.delete', { id => $self->need_arg( $id, 'registration key ID' ) } );
	$self->print_json_or( $result, 'deleted registration key ' . $result->{deleted} . "\n" );

	return;
}

sub action_history {
	my ( $self, $opt, $id ) = @_;

	$self->print_history( $self->call( 'regkey.history', { id => $self->need_arg( $id, 'registration key ID' ) } ) );

	return;
}

1;
