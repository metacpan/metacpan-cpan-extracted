package Monitoring::Sneck::DangerNoodle::App::Command::acl;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::acl - manage the ACL

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle acl list [-p <permission>]
    dangernoodle acl show <id>
    dangernoodle acl create -p <permission> [-u <user>] [-G <nss group>]
        [-s <slug>] [-g <group>] [-i <instance>] [-d <description>]
    dangernoodle acl edit <id> [-p <permission>] [-u <user>] [-G <nss group>]
        [-s <slug>] [-g <group>] [-i <instance>] [-d <description>]
        [--clear-users] [--clear-nss-groups] [--clear-slugs] [--clear-groups] [--clear-instances]
    dangernoodle acl delete <id>
    dangernoodle acl history <id>
    dangernoodle acl permissions

=head1 DESCRIPTION

An ACL entry grants one permission to users or NSS groups, optionally
limited to slug, group, and instance patterns. permissions lists the
permissions and what each allows.

-p is the permission. -u and -G are the users and NSS groups the entry
applies to. -s, -g, and -i are slug, group, and instance patterns
limiting what it covers. Each may be given more than once or comma
separated. -p on list shows only entries for that permission.

For edit, each list given replaces the existing one. Use the --clear-*
options to empty one.

See L<Monitoring::Sneck::DangerNoodle::ACL> for how entries are
checked.

=cut

sub abstract { return 'manage the ACL' }

sub usage_desc { return '%c acl <list|show|create|edit|delete|history|permissions> [id] %o' }

sub opt_spec {
	return (
		[ 'permission|p=s',   'permission' ],
		[ 'user|u=s@',        'users' ],
		[ 'nss-group|G=s@',   'NSS groups' ],
		[ 'slug|s=s@',        'slug patterns' ],
		[ 'group|g=s@',       'group patterns' ],
		[ 'instance|i=s@',    'instance patterns' ],
		[ 'description|d=s',  'description' ],
		[ 'clear-users',      'empty the users, for edit' ],
		[ 'clear-nss-groups', 'empty the NSS groups, for edit' ],
		[ 'clear-slugs',      'empty the slug patterns, for edit' ],
		[ 'clear-groups',     'empty the group patterns, for edit' ],
		[ 'clear-instances',  'empty the instance patterns, for edit' ],
	);
} ## end sub opt_spec

sub actions {
	return {
		list        => 'action_list',
		show        => 'action_show',
		create      => 'action_create',
		edit        => 'action_edit',
		delete      => 'action_delete',
		history     => 'action_history',
		permissions => 'action_permissions',
	};
} ## end sub actions

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	my %option_actions = ( permission => [ 'list', 'create', 'edit' ] );
	foreach my $option (qw(user nss-group slug group instance description)) {
		$option_actions{$option} = [ 'create', 'edit' ];
	}
	foreach my $option (qw(clear-users clear-nss-groups clear-slugs clear-groups clear-instances)) {
		$option_actions{$option} = ['edit'];
	}

	return \%option_actions;
} ## end sub option_actions

# See option_values in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_values {
	require Monitoring::Sneck::DangerNoodle::ACL;

	return { permission => [ sort( keys(%Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS) ) ] };
}

# See option_names in Monitoring::Sneck::DangerNoodle::App::Command. Users
# and NSS groups come from NSS, which the daemon shares as the CLI runs on
# the same system.
sub option_names {
	my ($self) = @_;

	return { %{ $self->SUPER::option_names }, user => 'local-user', 'nss-group' => 'local-group' };
}

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return {
		show    => 'acl',
		edit    => 'acl',
		delete  => 'acl',
		history => 'acl',
	};
}

my @COLUMNS = ( 'id', 'permission', 'nss_users', 'nss_groups', 'slugs', 'groups', 'instances', 'description' );

# _values
#
# Builds the args for acl.create or acl.edit from the options.
#
# Args...
#   - opt :: The Getopt::Long::Descriptive options object.
#   - edit :: If true, only given options are included and --clear-*
#     options are honored.
#
# Returns a hash ref of args.
#
# Example...
#   $self->_values( $opt, 0 );    # { permission => 'slug.list', nss_groups => ['ops'], ... }
sub _values {
	my ( $self, $opt, $edit ) = @_;

	my %values;
	$values{permission}  = $opt->{permission}  if defined( $opt->{permission} );
	$values{description} = $opt->{description} if defined( $opt->{description} );

	foreach my $pair (
		[ 'user',      'nss_users',  'clear_users' ],
		[ 'nss_group', 'nss_groups', 'clear_nss_groups' ],
		[ 'slug',      'slugs',      'clear_slugs' ],
		[ 'group',     'groups',     'clear_groups' ],
		[ 'instance',  'instances',  'clear_instances' ],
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
	} ## end foreach my $pair ( [ 'user', 'nss_users', 'clear_users'...])

	return \%values;
} ## end sub _values

sub action_list {
	my ( $self, $opt ) = @_;

	my %args;
	$args{permission} = $opt->{permission} if defined( $opt->{permission} );

	my $result = $self->call( 'acl.list', \%args );
	$self->print_table( columns => \@COLUMNS, rows => $result->{rows} );

	return;
} ## end sub action_list

sub action_show {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'acl.show', { id => $self->need_arg( $id, 'ACL entry ID' ) } );
	$self->print_row( row => $result->{row}, order => [ @COLUMNS, 'ctime', 'mtime' ] );

	return;
}

sub action_create {
	my ( $self, $opt ) = @_;

	$self->need_arg( $opt->{permission}, 'permission, -p' );

	my $result = $self->call( 'acl.create', $self->_values( $opt, 0 ) );
	$self->print_row( row => $result->{row}, order => [ @COLUMNS, 'ctime', 'mtime' ] );

	return;
} ## end sub action_create

sub action_edit {
	my ( $self, $opt, $id ) = @_;

	my $values = $self->_values( $opt, 1 );
	$values->{id} = $self->need_arg( $id, 'ACL entry ID' );

	my $result = $self->call( 'acl.edit', $values );
	$self->print_row( row => $result->{row}, order => [ @COLUMNS, 'ctime', 'mtime' ] );

	return;
} ## end sub action_edit

sub action_delete {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'acl.delete', { id => $self->need_arg( $id, 'ACL entry ID' ) } );
	$self->print_json_or( $result, 'deleted ACL entry ' . $result->{deleted} . "\n" );

	return;
}

sub action_history {
	my ( $self, $opt, $id ) = @_;

	$self->print_history( $self->call( 'acl.history', { id => $self->need_arg( $id, 'ACL entry ID' ) } ) );

	return;
}

sub action_permissions {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'permissions', {} );
	my @rows;
	foreach my $permission ( sort( keys( %{ $result->{permissions} } ) ) ) {
		push( @rows, { permission => $permission, description => $result->{permissions}{$permission} } );
	}
	$self->print_table( columns => [ 'permission', 'description' ], rows => \@rows, raw => $result );

	return;
} ## end sub action_permissions

1;
