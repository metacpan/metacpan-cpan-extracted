package Monitoring::Sneck::DangerNoodle::App::Command::waiver;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::waiver - manage central compliance waivers

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle waiver list [-e]
    dangernoodle waiver show <id>
    dangernoodle waiver create -d <reason> -u <until> [-c <check>] [-C <control>] [-f <framework>]
        [-s <slug>] [-g <group>] [-i <instance>] [-O <os>] [-R <os release>] [-K <kernel>] [--var <name=pattern>]
        [--ticket <ticket id>]
    dangernoodle waiver edit <id> [any create option] [--no-framework]
    dangernoodle waiver delete <id>
    dangernoodle waiver history <id>

=head1 DESCRIPTION

A central waiver waives compliance checks across many instances without
editing each one's sneck config. Results are updated as soon as a waiver
is created, edited, or deleted, and again when it expires.

-c and -C take check name and control patterns. At least one is needed,
and if both are given, both must match. -f limits it to checks with that
framework, and --no-framework, for edit, drops the framework limit. -s,
-g, -i, -O, -R, and -K limit which instances it applies to by slug,
group, instance, OS, OS release, and kernel, and --var by CMDB vars as
C<NAME=pattern>, the same as job targets, and leaving them out covers
every instance. Each may be given more than once or comma separated,
and on edit replaces the list, with C<-s ''> clearing it.

As -O, -R, and -K match the inventory, a waiver using them does not
apply to instances that have not sent one. When an inventory changes
any of them, such as after an upgrade, the results of that instance are
updated.

-d, the reason, and -u, when it runs out, are required. -u takes
anything PostgreSQL takes as a time, such as C<2026-12-31> or
C<'2026-12-31 17:00'>, and must be in the future. A bare date means
through the end of that day. --ticket records a ticket ID.

Like sneck's own waivers, only warning, critical, and unknown are
waived, never errored, and a check waived by its sneck config stays
waived by that.

list leaves out expired waivers unless -e is given.

=cut

sub abstract { return 'manage central compliance waivers' }

sub usage_desc { return '%c waiver <list|show|create|edit|delete|history> [id] %o' }

sub opt_spec {
	return (
		[ 'description|d=s', 'why it is waived' ],
		[ 'until|u=s',       'when it runs out' ],
		[ 'check|c=s@',      'check name patterns' ],
		[ 'control|C=s@',    'control patterns' ],
		[ 'framework|f=s',   'only checks with this framework' ],
		[ 'no-framework',    'match any framework, for edit' ],
		[ 'slug|s=s@',       'slug patterns' ],
		[ 'group|g=s@',      'group patterns' ],
		[ 'instance|i=s@',   'instance patterns' ],
		[ 'os|O=s@',         'OS patterns' ],
		[ 'os-release|R=s@', 'OS release patterns' ],
		[ 'kernel|K=s@',     'kernel patterns' ],
		[ 'var=s@',          'CMDB var patterns, as NAME=pattern' ],
		[ 'ticket=s',        'ticket ID' ],
		[ 'expired|e',       'include expired waivers, for list' ],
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
	my %option_actions = ( expired => ['list'], 'no-framework' => ['edit'] );
	foreach
		my $option (qw(description until check control framework slug group instance os os-release kernel var ticket))
	{
		$option_actions{$option} = [ 'create', 'edit' ];
	}

	return \%option_actions;
} ## end sub option_actions

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return {
		show    => 'waiver',
		edit    => 'waiver',
		delete  => 'waiver',
		history => 'waiver',
	};
}

# _args
#
# Builds the waiver.create or waiver.edit args from the options given.
#
# Args...
#   - opt :: The options.
#
# Returns a hash ref of only the waiver args given.
#
# Example...
#   $self->_args($opt);    # { description => 'ticket 99', controls => ['CIS-2.2.18'], until => '2026-12-31' }
sub _args {
	my ( $self, $opt ) = @_;

	my %args;
	foreach my $pair (
		[ 'description', 'description' ],
		[ 'until',       'until' ],
		[ 'framework',   'framework' ],
		[ 'ticket',      'ticket_id' ]
		)
	{
		my ( $option_name, $arg_name ) = @{$pair};
		$args{$arg_name} = $opt->{$option_name} if defined( $opt->{$option_name} );
	} ## end foreach my $pair ( [ 'description', 'description'...])
	$args{framework} = undef if $opt->{no_framework};
	foreach my $pair (
		[ 'check',      'checks' ],
		[ 'control',    'controls' ],
		[ 'slug',       'slugs' ],
		[ 'group',      'groups' ],
		[ 'instance',   'instances' ],
		[ 'os',         'os' ],
		[ 'os_release', 'os_releases' ],
		[ 'kernel',     'kernels' ],
		)
	{
		my ( $option_name, $arg_name ) = @{$pair};
		$args{$arg_name} = $self->split_list( $opt->{$option_name} ) if defined( $opt->{$option_name} );
	} ## end foreach my $pair ( [ 'check', 'checks' ], [ 'control'...])
	$args{vars} = $self->var_args( $opt->{var} ) if defined( $opt->{var} );

	return \%args;
} ## end sub _args

sub action_list {
	my ( $self, $opt ) = @_;

	my %list_args = ( expired => 0 );
	if ( $opt->{expired} ) {
		$list_args{expired} = 1;
	}
	my $result = $self->call( 'waiver.list', \%list_args );
	$self->print_table(
		columns => [
			'id',        'checks', 'controls', 'framework', 'slugs', 'groups',
			'instances', 'until',  'expired',  'waiving',   'description',
		],
		rows => $result->{rows},
	);

	return;
} ## end sub action_list

sub action_show {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'waiver.show', { id => $self->need_arg( $id, 'waiver ID' ) } );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	$self->print_row(
		row   => $result->{row},
		order => [
			'id',    'description', 'ticket_id', 'checks',     'controls',    'framework',
			'slugs', 'groups',      'instances', 'os',         'os_releases', 'kernels',
			'until', 'expired',     'waiving',   'created_by', 'ctime',       'mtime',
		],
	);
	if ( defined( $result->{waiving}[0] ) ) {
		print "\n";
		$self->print_table( columns => [ 'full_name', 'name', 'control', 'state' ], rows => $result->{waiving} );
	}

	return;
} ## end sub action_show

# _print_saved
#
# Prints the result of creating or editing a waiver.
#
# Args...
#   - what :: 'created' or 'updated'.
#   - result :: The waiver.create or waiver.edit result.
#
# Returns nothing.
#
# Example...
#   $self->_print_saved( 'created', $result );
#   # waiver 3 created, waiving 12 result(s), 12 changed
sub _print_saved {
	my ( $self, $what, $result ) = @_;

	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}
	print 'waiver '
		. $result->{row}{id} . ' '
		. $what
		. ', waiving '
		. $result->{row}{waiving}
		. ' result(s), '
		. $result->{changed}
		. " changed\n";

	return;
} ## end sub _print_saved

sub action_create {
	my ( $self, $opt ) = @_;

	$self->need_arg( $opt->{description}, 'reason, -d' );
	$self->need_arg( $opt->{until},       'until, -u' );
	$self->_print_saved( 'created', $self->call( 'waiver.create', $self->_args($opt) ) );

	return;
}

sub action_edit {
	my ( $self, $opt, $id ) = @_;

	my $args = $self->_args($opt);
	$args->{id} = $self->need_arg( $id, 'waiver ID' );
	$self->_print_saved( 'updated', $self->call( 'waiver.edit', $args ) );

	return;
}

sub action_delete {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'waiver.delete', { id => $self->need_arg( $id, 'waiver ID' ) } );
	$self->print_json_or( $result,
		'waiver ' . $result->{deleted} . ' deleted, ' . $result->{changed} . " result(s) changed\n" );

	return;
}

sub action_history {
	my ( $self, $opt, $id ) = @_;

	$self->print_history( $self->call( 'waiver.history', { id => $self->need_arg( $id, 'waiver ID' ) } ) );

	return;
}

1;
