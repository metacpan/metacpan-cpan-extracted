package Monitoring::Sneck::DangerNoodle::App::Command::instance;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;
use JSON ();

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::instance - manage instances

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle instance list [-s <slug>] [-g <group>] [-i <instance>] [-O <os>] [-R <os release>] [-K <kernel>] [--var <name=pattern>] [--iwhere <type=filter>]
        [-A <agent version>] [-V <virtualization>] [-H <host>] [--offline|--online] [--not-seen <age>] [--paused|--not-paused] [--needs-reboot|--no-needs-reboot] [--cmdb|--no-cmdb]
    dangernoodle instance show <slug:group:instance>
    dangernoodle instance dependents <slug:group:instance>
    dangernoodle instance edit <slug:group:instance>|<filters> (-G <group> ... | --no-groups | --add-group <group> |
        --remove-group <group>) [--dry-run] [--yes]
    dangernoodle instance move <slug:group:instance> <new slug:group:instance>
    dangernoodle instance pause <slug:group:instance>|<filters> [-m <reason>] [--until <time|age>] [--dry-run] [--yes]
    dangernoodle instance resume <slug:group:instance>|<filters> [--dry-run] [--yes]
    dangernoodle instance delete <slug:group:instance>|<filters> [--dry-run] [--yes]
    dangernoodle instance history <slug:group:instance|id>

=head1 DESCRIPTION

Instances are created by agents registering. See
L<Monitoring::Sneck::DangerNoodle::Agent>.

For list, -s, -g, and -i take slug, group, and instance patterns, and
-O, -R, and -K take OS, OS release, and kernel patterns, the same as
for C<job create>. -A takes agent version patterns, matched against
the version the agent last sent. -V takes virtualization patterns,
matched against the type, C<vm>, C<container>, or C<none>, and what it
runs under, such as C<kvm> or C<jail>, a match on either being enough.
-H takes patterns matched against the full name of the instance each
runs on, so C<-H www:kvm:kvm-01> lists that host's VMs and jails.
--var takes CMDB var patterns as
C<NAME=pattern>, and --iwhere inventory filters as C<TYPE=FILTER>, the
same as for C<job create>. Each may be given more than once, and all
but --iwhere comma separated.

--offline lists only instances that are offline or have never polled,
and --online only those that are not. An instance is offline once it has
not polled in C<offline_after> seconds, see
L<Monitoring::Sneck::DangerNoodle/CONFIG>. --not-seen lists only those
not seen in at least the age given, such as C<90>, C<45m>, C<2h>,
C<7d>, or C<1d12h>, a plain number being seconds. Those that have never
polled always match it.

--paused lists only paused instances, and --not-paused only those that
are not.

--needs-reboot lists only instances whose inventory says they need a
reboot to finish updates, and --no-needs-reboot those that do not or
have not said. See C<dangernoodle inventory>.

--cmdb lists only instances bound to a CMDB system, and --no-cmdb those
that are not, which a job can only give config through
C<--allow-default-cmdb>. C<cmdb list --unmatched> lists the other side,
systems bound to no instance. See C<dangernoodle cmdb>.

show includes job_types when the agent's C<agent.json> limits which job
types it runs.

runs_on is the instance it runs on, when a host's inventory lists it
as a VM or jail, with host_kind and host_guest_name saying what it is
there, and show has guests, what runs on it. See
L<Monitoring::Sneck::DangerNoodle::Inventory/WHERE THINGS RUN>.

show also lists its neighbors, what is on the other end of each
interface by LLDP or CDP, with the instance it is, if any, and the
interfaces nothing is heard on as their firmware LLDP agent is on, as
on Intel i40e and ice NICs. See C<firmware_agent> under
L<Monitoring::Sneck::DangerNoodle::CMDB/NETWORK>.

dependents lists what depends on an instance, its guests, the
instances mounting its NFS and SMB shares, by their mounts, fstab, or
CMDB mounts var, the clients of its exports, the iSCSI initiators of
its targets, the instances cabled to it, by LLDP or CDP, and those using
it as a nameserver, time server, or gateway, with what it listens on, as
that is what the rest may be using. See
L<Monitoring::Sneck::DangerNoodle::Inventory/BLAST RADIUS>.

The status column is online, offline, or never, the last for instances
that registered but have never polled. last_seen is how long ago it
last polled. os, distro, and distro_version are from the inventory, and
signing is whether the agent enforces signing, as it says on each poll,
yes with how many signatures it needs, no, or unknown for agents that
have not said.

For edit, -G sets the secondary groups, replacing any existing ones.
--add-group and --remove-group add and remove ones, keeping the rest.
--no-groups removes them all.

pause leaves an instance out of new jobs and cron runs, and stops its
agent being handed tasks, so ones it already has wait. -m says why.
--until resumes it automatically at that time, or after an age such as
C<4h>. resume undoes it. Agents keep polling while paused.

move changes the slug, primary group, or name of an instance. The new
slug and group must exist. Results, inventory, and job history stay
with it. The agent is told its new name on its next poll, and its old
name keeps working until it switches, showing as previous_name until
then. Agents from before moves were supported never switch, so
reregister those instead.

=head1 MANY AT ONCE

edit, pause, resume, and delete take the list filters in place of a
name, acting on every instance matching them. They list the instances
and stop unless --yes is given. --dry-run only lists them. Every one
must be allowed by the ACL, or nothing changes.

    dangernoodle instance delete --not-seen 90d
    dangernoodle instance delete --not-seen 90d --yes
    dangernoodle instance pause -g db -m 'storage move' --until 6h --yes

=cut

sub abstract { return 'manage instances' }

sub usage_desc { return '%c instance <list|show|edit|move|pause|resume|delete|history> [name] %o' }

sub opt_spec {
	my ($class) = @_;

	return (
		$class->filter_opt_spec,
		[ 'host|H=s@',       'patterns of the instances they run on' ],
		[ 'not-ensured=s',   'only instances with no ensure ended ok in this long, such as 7d, for list' ],
		[ 'groups|G=s@',     'secondary groups, for edit' ],
		[ 'no-groups',       'remove all secondary groups, for edit' ],
		[ 'add-group=s@',    'secondary groups to add, for edit' ],
		[ 'remove-group=s@', 'secondary groups to remove, for edit' ],
		[ 'reason|m=s',      'why, for pause' ],
		[ 'until=s',         'time or age to resume at, for pause' ],
		[ 'dry-run',         'only list what would change, for edit, pause, resume, and delete' ],
		[ 'yes',             'go ahead when acting on every instance matching filters' ],
	);
} ## end sub opt_spec

sub actions {
	return {
		list       => 'action_list',
		show       => 'action_show',
		dependents => 'action_dependents',
		edit       => 'action_edit',
		move       => 'action_move',
		pause      => 'action_pause',
		resume     => 'action_resume',
		delete     => 'action_delete',
		history    => 'action_history',
	};
} ## end sub actions

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	my ($self) = @_;

	my %option_actions = ( reason => ['pause'], until => ['pause'] );
	foreach my $option ( $self->filter_options ) {
		$option_actions{$option} = [ 'list', 'edit', 'pause', 'resume', 'delete' ];
	}
	foreach my $option (qw(groups no-groups add-group remove-group)) {
		$option_actions{$option} = ['edit'];
	}
	$option_actions{'not-ensured'} = ['list'];
	foreach my $option (qw(dry-run yes)) {
		$option_actions{$option} = [ 'edit', 'pause', 'resume', 'delete' ];
	}

	return \%option_actions;
} ## end sub option_actions

# See option_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_names {
	my ($self) = @_;

	return { %{ $self->SUPER::option_names }, 'add-group' => 'group', groups => 'group', 'remove-group' => 'group' };
}

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return {
		show       => 'full-name',
		dependents => 'full-name',
		edit       => 'full-name',
		pause      => 'full-name',
		resume     => 'full-name',
		delete     => 'full-name',
		history    => 'full-name',
		move       => [ 'full-name', 'slug-group' ],
	};
} ## end sub arg_names

sub action_list {
	my ( $self, $opt ) = @_;

	my $args   = $self->instance_filter($opt);
	my $result = $self->call( 'instance.list', $args );
	my @rows;
	foreach my $instance ( @{ $result->{rows} } ) {
		my %row = %{$instance};
		$row{last_seen} = $self->format_age( $instance->{seen_ago} );
		$row{ensured}   = defined( $instance->{ensured_ago} ) ? $self->format_age( $instance->{ensured_ago} ) : 'never';
		$row{signing}   = _signing_summary($instance);
		push( @rows, \%row );
	}
	$self->print_table(
		columns => [
			'id',        'full_name', 'group_names',     'hostname',
			'runs_on',   'os',        'distro',          'distro_version',
			'status',    'paused',    'reboot_required', 'signing',
			'last_seen', 'ensured',   'agent_version',   'keyring_job_id',
			'api_key_mtime'
		],
		rows => \@rows,
		raw  => $result->{rows},
	);

	return;
} ## end sub action_list

sub action_show {
	my ( $self, $opt, $name ) = @_;

	my $result = $self->call( 'instance.show', { name => $self->need_arg( $name, 'full name' ) } );
	$self->print_row(
		row   => $result->{row},
		order => [
			'id',                'full_name',        'slug',             'group',
			'group_names',       'hostname',         'os',               'os_release',
			'distro',            'distro_version',   'kernel',           'runs_on',
			'host_kind',         'host_guest_name',  'guests',           'status',
			'seen_ago',          'lastseen',         'last_ensure_ok',   'boot_time',
			'ctime',             'agent_version',    'previous_name',    'paused',
			'pause_reason',      'paused_until',     'job_types',        'keyring_job_id',
			'keyring_not_after', 'signing_enforced', 'signing_required', 'api_key_mtime',
			'api_key_pending',   'task_states'
		],
	);
	if ( defined( $result->{neighbors}[0] ) ) {
		print "\nneighbors...\n";
		$self->print_table(
			columns => [qw(interface protocol system_name port_id port_description vlan_id linked)],
			rows    => $result->{neighbors}
		);
	}
	if ( defined( $result->{firmware_lldp}[0] ) ) {
		print "\nnothing heard, the firmware LLDP agent is on: " . join( ', ', @{ $result->{firmware_lldp} } ) . "\n";
	}

	return;
} ## end sub action_show

sub action_dependents {
	my ( $self, $opt, $name ) = @_;

	my $result = $self->call( 'instance.dependents', { name => $self->need_arg( $name, 'full name' ) } );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}
	if ( defined( $result->{dependents}[0] ) ) {
		print "depending on " . $result->{full_name} . "...\n";
		$self->print_table( columns => [ 'full_name', 'via' ], rows => $result->{dependents} );
	} else {
		print "nothing known to depend on " . $result->{full_name} . "\n";
	}
	foreach my $other ( @{ $result->{others} } ) {
		print $other . "\n";
	}
	if ( defined( $result->{offers}[0] ) ) {
		print "\nlistening on...\n";
		$self->print_table( columns => [ 'protocol', 'address', 'port', 'commands' ], rows => $result->{offers} );
	}

	return;
} ## end sub action_dependents

# _signing_summary
#
# Sums up whether an instance's agent enforces signing, for the signing
# column of list.
#
# Args...
#   - instance :: A row hash from instance.list, with signing_enforced,
#     1, 0, or undef, and signing_required, a count or undef.
#
# Returns "yes (N)", N being how many signatures it needs, "no", or
# "unknown" when the agent has not said.
#
# Example...
#   _signing_summary( { signing_enforced => 1, signing_required => 2 } );    # yes (2)
sub _signing_summary {
	my ($instance) = @_;

	my $enforced = $instance->{signing_enforced};
	return 'unknown' if !defined($enforced);
	return 'no'      if !$enforced;

	return 'yes (' . ( $instance->{signing_required} // 1 ) . ')';
}

sub action_edit {
	my ( $self, $opt, $name ) = @_;

	my %args;
	if ( $opt->{no_groups} ) {
		$args{groups} = [];
	} elsif ( defined( $opt->{groups} ) ) {
		$args{groups} = $self->split_list( $opt->{groups} );
	}
	$args{add_groups}    = $self->split_list( $opt->{add_group} )    if defined( $opt->{add_group} );
	$args{remove_groups} = $self->split_list( $opt->{remove_group} ) if defined( $opt->{remove_group} );
	if ( !%args ) {
		die( 'nothing to change, use -G, --no-groups, --add-group, or --remove-group' . "\n" );
	}

	my $result = $self->_bulk_call( $opt, 'instance.edit', $name, \%args );
	if ( defined( $result->{row} ) ) {
		$self->print_row( row => $result->{row}, order => [ 'id', 'full_name', 'group_names' ] );
	} else {
		$self->_print_changed( $result, 'edited' );
	}

	return;
} ## end sub action_edit

sub action_pause {
	my ( $self, $opt, $name ) = @_;

	my %args;
	$args{reason} = $opt->{reason}                           if defined( $opt->{reason} );
	$args{until}  = $self->time_from_age( $opt->{until}, 1 ) if defined( $opt->{until} );

	$self->_print_changed( $self->_bulk_call( $opt, 'instance.pause', $name, \%args ), 'paused' );

	return;
} ## end sub action_pause

sub action_resume {
	my ( $self, $opt, $name ) = @_;

	$self->_print_changed( $self->_bulk_call( $opt, 'instance.resume', $name, {} ), 'resumed' );

	return;
}

# _bulk_call
#
# Runs a command that acts on one instance by name or on every instance
# matching the filters. With a name, it just runs. With filters, it is
# first run as a dry run, and only for real if --yes was given, so the
# instances are always listed first. --dry-run never runs it for real.
#
# Args...
#   - opt :: The options, for the filters, dry_run, and yes.
#   - command :: The daemon command, such as instance.delete.
#   - name :: The full name of one instance, or undef to use the filters.
#   - args :: Hash ref of args for the command, besides the name or filters.
#
# Returns the result hash ref, that of the dry run if it stopped there.
#
# Example...
#   my $result = $self->_bulk_call( $opt, 'instance.delete', $name, {} );
sub _bulk_call {
	my ( $self, $opt, $command, $name, $args ) = @_;

	if ( defined($name) ) {
		my %call_args = ( %{$args}, name => $name );
		if ( $opt->{dry_run} ) {
			$call_args{dry_run} = JSON::true();
		}
		return $self->call( $command, \%call_args );
	}

	my %filtered = ( %{ $self->instance_filter($opt) }, %{$args} );
	if ( $opt->{dry_run} || !$opt->{yes} ) {
		my $preview = $self->call( $command, { %filtered, dry_run => JSON::true() } );
		return $preview if $self->json_mode;
		print 'would change ' . scalar( @{ $preview->{instances} } ) . " instance(s)...\n";
		$self->print_table( columns => ['full_name'], rows => $self->_name_rows( $preview->{instances} ) );
		print "add --yes to go ahead\n" if !$opt->{dry_run};
		return $preview;
	}

	return $self->call( $command, \%filtered );
} ## end sub _bulk_call

# _print_changed
#
# Prints the result of a command acting on one or many instances, unless
# it was a dry run, which _bulk_call already printed.
#
# Args...
#   - result :: Hash ref with instances, the full names, and dry_run if
#     nothing changed.
#   - done :: What happened to them, such as 'paused'.
#
# Returns nothing.
#
# Example...
#   $self->_print_changed( { instances => ['www:web:web-01'] }, 'paused' );
#   # paused www:web:web-01
sub _print_changed {
	my ( $self, $result, $done ) = @_;

	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}
	if ( $result->{dry_run} ) {
		if ( scalar( @{ $result->{instances} } ) == 1 ) {
			print 'would have ' . $done . ' ' . $result->{instances}[0] . "\n";
		}
		return;
	}
	foreach my $instance_name ( @{ $result->{instances} } ) {
		print $done . ' ' . $instance_name . "\n";
	}

	return;
} ## end sub _print_changed

sub action_move {
	my ( $self, $opt, $name, $new_name ) = @_;

	$self->need_arg( $name, 'full name' );
	my @new_parts = split( /:/, $self->need_arg( $new_name, 'new full name' ), -1 );
	if ( scalar(@new_parts) != 3 ) {
		die( 'the new full name must be slug:group:instance' . "\n" );
	}

	my $result = $self->call(
		'instance.move',
		{
			name     => $name,
			slug     => $new_parts[0],
			group    => $new_parts[1],
			instance => $new_parts[2],
		}
	);
	$self->print_row( row => $result->{row}, order => [ 'id', 'full_name', 'previous_name', 'group_names' ] );

	return;
} ## end sub action_move

sub action_delete {
	my ( $self, $opt, $name ) = @_;

	$self->_print_changed( $self->_bulk_call( $opt, 'instance.delete', $name, {} ), 'deleted' );

	return;
}

sub action_history {
	my ( $self, $opt, $name ) = @_;

	$self->need_arg( $name, 'full name or ID' );
	my %args = ( name => $name );
	if ( $name =~ /\A[0-9]+\z/ ) {
		%args = ( id => $name );
	}

	$self->print_history( $self->call( 'instance.history', \%args ) );

	return;
} ## end sub action_history

1;
