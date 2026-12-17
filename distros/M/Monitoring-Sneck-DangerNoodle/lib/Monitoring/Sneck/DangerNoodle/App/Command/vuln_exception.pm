package Monitoring::Sneck::DangerNoodle::App::Command::vuln_exception;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::vuln_exception - manage vulnerability exceptions

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle vuln-exception list [-e]
    dangernoodle vuln-exception show <id>
    dangernoodle vuln-exception create -d <reason> -u <until> [--id <vuln id>] [--cve <cve>] [-p <package>]
        [--target <path>] [--oslvm <kind/name>] [--image <image>] [--state <accepted|not_affected>] [--justification <justification>]
        [-s <slug>] [-g <group>] [-i <instance>] [-O <os>] [-R <os release>] [-K <kernel>] [--var <name=pattern>]
        [--ticket <ticket id>]
    dangernoodle vuln-exception edit <id> [any create option] [--no-justification]
    dangernoodle vuln-exception delete <id>
    dangernoodle vuln-exception history <id>

=head1 DESCRIPTION

A vulnerability exception marks known vulnerabilities as dealt with on a
set of instances, so they drop out of C<vuln summary> and the extend
counts. They are still listed by C<vuln list>, with the exception that
covers them, and C<vuln list --no-accepted> leaves them out. Changes take
effect at once, as exceptions are matched when vulnerabilities are read.

--id, --cve, -p, and --target take patterns for the vulnerability ID,
CVE, package, and the file a language package was found in. At least
one is needed, and every one given must match. --cve is matched against
each CVE of a finding and against its ID. -s, -g, -i, -O, -R, and -K
limit which instances
it applies to by slug, group, instance, OS, OS release, and kernel, and
--var by CMDB vars as C<NAME=pattern>, the same as job targets, and
leaving them out covers every instance. Each may be given more than once
or comma separated, and on edit replaces the list, with C<-s ''>
clearing it.

--oslvm takes patterns for the OSLVM a finding is in, its C<kind/name>,
such as C<jail/www>. With it, only findings inside matching OSLVMs are
covered, never the host's own. Without it, findings on the host and in
its OSLVMs are covered alike.

--image takes patterns for the image a Docker or Podman container was
made from, such as C<redis:7>, covering a finding in that image wherever
it runs. Findings not from an image never match it.

--state is C<accepted>, the default, for a known risk that is accepted,
or C<not_affected>, for a finding that does not apply. A not affected one
may give --justification, one of code_not_present, code_not_reachable,
requires_configuration, requires_dependency, requires_environment,
protected_by_compiler, protected_at_runtime, protected_at_perimeter, or
protected_by_mitigating_control, the same as CycloneDX. In
C<package export>, they become the CycloneDX analysis of the finding.

-d, the reason, and -u, when it runs out, are required. -u takes
anything PostgreSQL takes as a time, such as C<2026-12-31> or
C<'2026-12-31 17:00'>, and must be in the future. A bare date means
through the end of that day. --ticket records a ticket ID. When more
than one exception covers a finding, the oldest wins.

list leaves out expired exceptions unless -e is given.

    dangernoodle vuln-exception create --cve CVE-2024-6387 -g batch -u 2026-12-31 -d 'no sshd exposed, OPS-12'
    dangernoodle vuln-exception create -p 'org.apache.logging.log4j:*' --target '/opt/legacy/*' \
        --state not_affected --justification code_not_reachable -u 2027-03-31 -d 'JndiLookup removed'

=cut

sub abstract { return 'manage vulnerability exceptions' }

sub command_names { return 'vuln-exception' }

sub usage_desc { return '%c vuln-exception <list|show|create|edit|delete|history> [id] %o' }

sub opt_spec {
	return (
		[ 'description|d=s',  'why it is accepted or not affected' ],
		[ 'until|u=s',        'when it runs out' ],
		[ 'id=s@',            'vulnerability ID patterns' ],
		[ 'cve=s@',           'CVE patterns' ],
		[ 'package|p=s@',     'package patterns' ],
		[ 'target=s@',        'patterns for the file a language package was found in' ],
		[ 'oslvm=s@',         'OSLVM patterns, as kind/name, only findings inside matching OSLVMs' ],
		[ 'image=s@',         'image patterns, only findings from matching container images' ],
		[ 'state=s',          'accepted or not_affected, default accepted' ],
		[ 'justification=s',  'why it is not affected, for not_affected' ],
		[ 'no-justification', 'clear the justification, for edit' ],
		[ 'slug|s=s@',        'slug patterns' ],
		[ 'group|g=s@',       'group patterns' ],
		[ 'instance|i=s@',    'instance patterns' ],
		[ 'os|O=s@',          'OS patterns' ],
		[ 'os-release|R=s@',  'OS release patterns' ],
		[ 'kernel|K=s@',      'kernel patterns' ],
		[ 'var=s@',           'CMDB var patterns, as NAME=pattern' ],
		[ 'ticket=s',         'ticket ID' ],
		[ 'expired|e',        'include expired exceptions, for list' ],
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
	my %option_actions = ( expired => ['list'], 'no-justification' => ['edit'] );
	my @change_options = qw(
		description until id cve package target oslvm image state justification slug group instance os os-release
		kernel var ticket
	);
	foreach my $option (@change_options) {
		$option_actions{$option} = [ 'create', 'edit' ];
	}

	return \%option_actions;
} ## end sub option_actions

# See option_values in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_values {
	require Monitoring::Sneck::DangerNoodle::VulnExceptions;

	return {
		state         => [@Monitoring::Sneck::DangerNoodle::VulnExceptions::STATES],
		justification => [@Monitoring::Sneck::DangerNoodle::VulnExceptions::JUSTIFICATIONS],
	};
}

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return {
		show    => 'vuln-exception',
		edit    => 'vuln-exception',
		delete  => 'vuln-exception',
		history => 'vuln-exception',
	};
}

# _args
#
# Builds the vuln_exception.create or vuln_exception.edit args from the
# options given.
#
# Args...
#   - opt :: The options.
#
# Returns a hash ref of only the exception args given.
#
# Example...
#   $self->_args($opt);    # { description => 'OPS-12', cves => ['CVE-2024-6387'], until => '2026-12-31' }
sub _args {
	my ( $self, $opt ) = @_;

	my %args;
	foreach my $pair (
		[ 'description',   'description' ],
		[ 'until',         'until' ],
		[ 'state',         'state' ],
		[ 'justification', 'justification' ],
		[ 'ticket',        'ticket_id' ]
		)
	{
		my ( $option_name, $arg_name ) = @{$pair};
		$args{$arg_name} = $opt->{$option_name} if defined( $opt->{$option_name} );
	} ## end foreach my $pair ( [ 'description', 'description'...])
	$args{justification} = undef if $opt->{no_justification};
	foreach my $pair (
		[ 'id',         'vuln_ids' ],
		[ 'cve',        'cves' ],
		[ 'package',    'packages' ],
		[ 'target',     'targets' ],
		[ 'oslvm',      'oslvms' ],
		[ 'image',      'images' ],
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
	} ## end foreach my $pair ( [ 'id', 'vuln_ids' ], [ 'cve'...])
	$args{vars} = $self->var_args( $opt->{var} ) if defined( $opt->{var} );

	return \%args;
} ## end sub _args

sub action_list {
	my ( $self, $opt ) = @_;

	my %list_args = ( expired => 0 );
	if ( $opt->{expired} ) {
		$list_args{expired} = 1;
	}
	my $result = $self->call( 'vuln_exception.list', \%list_args );
	$self->print_table(
		columns => [
			'id',      'state',    'vuln_ids', 'cves',   'packages',  'targets',
			'oslvms',  'images',   'slugs',    'groups', 'instances', 'until',
			'expired', 'covering', 'description',
		],
		rows => $result->{rows},
	);

	return;
} ## end sub action_list

sub action_show {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'vuln_exception.show', { id => $self->need_arg( $id, 'exception ID' ) } );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	$self->print_row(
		row   => $result->{row},
		order => [
			'id',     'description', 'ticket_id', 'state',       'justification', 'vuln_ids',
			'cves',   'packages',    'targets',   'oslvms',      'images',        'slugs',
			'groups', 'instances',   'os',        'os_releases', 'kernels',       'vars',
			'until',  'expired',     'covering',  'created_by',  'ctime',         'mtime',
		],
	);
	if ( defined( $result->{covering}[0] ) ) {
		print "\n";
		$self->print_table(
			columns => [ 'full_name', 'oslvm', 'image', 'vuln_id', 'package', 'version', 'target' ],
			rows    => $result->{covering}
		);
	}

	return;
} ## end sub action_show

# _print_saved
#
# Prints the result of creating or editing a exception.
#
# Args...
#   - what :: 'created' or 'updated'.
#   - result :: The vuln_exception.create or vuln_exception.edit result.
#
# Returns nothing.
#
# Example...
#   $self->_print_saved( 'created', $result );
#   # vulnerability exception 3 created, covering 4 finding(s)
sub _print_saved {
	my ( $self, $what, $result ) = @_;

	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}
	print 'vulnerability exception '
		. $result->{row}{id} . ' '
		. $what
		. ', covering '
		. $result->{row}{covering}
		. " finding(s)\n";

	return;
} ## end sub _print_saved

sub action_create {
	my ( $self, $opt ) = @_;

	$self->need_arg( $opt->{description}, 'reason, -d' );
	$self->need_arg( $opt->{until},       'until, -u' );
	$self->_print_saved( 'created', $self->call( 'vuln_exception.create', $self->_args($opt) ) );

	return;
}

sub action_edit {
	my ( $self, $opt, $id ) = @_;

	my $args = $self->_args($opt);
	$args->{id} = $self->need_arg( $id, 'exception ID' );
	$self->_print_saved( 'updated', $self->call( 'vuln_exception.edit', $args ) );

	return;
}

sub action_delete {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'vuln_exception.delete', { id => $self->need_arg( $id, 'exception ID' ) } );
	$self->print_json_or( $result, 'vulnerability exception ' . $result->{deleted} . " deleted\n" );

	return;
}

sub action_history {
	my ( $self, $opt, $id ) = @_;

	$self->print_history( $self->call( 'vuln_exception.history', { id => $self->need_arg( $id, 'exception ID' ) } ) );

	return;
}

1;
