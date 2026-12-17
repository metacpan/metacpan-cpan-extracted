package System::InvAndConf::Services::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);

=head1 NAME

System::InvAndConf::Services::backends::Linux - services under an unknown Linux init system

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Used when the init system is not one there is a backend for, so nothing
can be listed or managed. It is also the parent of the init system
backends, which override what they need.

Backends are classes whose methods are called as class methods.

=head1 METHODS

=head2 can_manage

Returns 1 if this backend can change services. 0 here. A backend may
still list them, as procd does.

=cut

sub can_manage {
	return 0;
}

=head2 actions

Returns the list of actions of L<System::InvAndConf::Services/Actions> it can do.
None here.

=cut

sub actions {
	return ();
}

=head2 targets

Returns the list of target kinds it can reach, such as C<jail>. None
here.

=cut

sub targets {
	return ();
}

=head2 list

Takes a normalized target. Returns what L<System::InvAndConf::Services/list> does.
undef here.

=cut

sub list {
	return undef;
}

=head2 status

Takes a normalized target and an array ref of names. Returns what
L<System::InvAndConf::Services/status> does. Each name's status is undef here.

=cut

sub status {
	my ( $class, $target, $names ) = @_;

	my %status;
	foreach my $name ( @{$names} ) {
		$status{$name} = undef;
	}

	return \%status;
} ## end sub status

=head2 enabled

Takes a normalized target. Returns what L<System::InvAndConf::Services/enabled>
does. undef here.

=cut

sub enabled {
	return undef;
}

=head2 running

Takes a normalized target and the option C<all>. Returns what
L<System::InvAndConf::Services/running> does. undef here.

=cut

sub running {
	return undef;
}

=head2 steps

Takes the action, a service name, the normalized target, and its hash
ref from L</status>. Returns the list of steps, each a hash ref of
C<command> and optionally C<env>. Dies here.

=cut

sub steps {
	die("no supported service manager found\n");
}

=head2 var_targets

Returns the list of target kinds, beyond the host, whose vars it can
set. None here.

=cut

sub var_targets {
	return ();
}

=head2 var_prefix

Takes a service name. Returns the guess of the prefix of its vars, which
the FreeBSD backend uses in its matcher and to guess the rcvar, see
L<System::InvAndConf::Services::backends::FreeBSD/var_prefix>. undef
here, as on Linux a service's vars are in a file of its own.

=cut

sub var_prefix {
	return undef;
}

=head2 var_matchers

Takes a normalized target and an array ref of service names. Returns a
hash ref of each name to what its vars look like, see
L<System::InvAndConf::Services::backends::FreeBSD/matcher>, or undef if
every var read for it is its own, as where each service has a file of
its own. undef for each here.

=cut

sub var_matchers {
	my ( $class, $target, $names ) = @_;

	return { map { $_ => undef } @{$names} };
}

=head2 var_facts

Takes a normalized target and a service name. Returns a hash ref of
C<kind>, how its vars are kept, C<path>, the file if any, C<current>,
its contents, undef if not there, and C<vars>, a hash ref of the vars
set, or undef if they can not be read. undef here.

=cut

sub var_facts {
	return undef;
}

=head2 vars

Takes a normalized target and an array ref of service names. Returns a
hash ref of each name to a hash ref of the vars set for it, every var
where they are kept, before any prefix filtering, or undef for a service
whose vars can not be read. Reads as little as it can, such as rc.conf
once for every service. Here, each name's hash ref from L</var_facts>,
so undef.

=cut

sub vars {
	my ( $class, $target, $names ) = @_;

	my %vars;
	foreach my $name ( @{$names} ) {
		my $facts = $class->var_facts( $target, $name );
		$vars{$name} = undef;
		if ( defined($facts) ) {
			$vars{$name} = $facts->{vars};
		}
	}

	return \%vars;
} ## end sub vars

=head2 var_steps

Takes a normalized target, a service name, its hash ref from
L</var_facts>, a hash ref of vars to set, and an array ref of vars to
unset. Returns the list of steps, each a command as for L</steps>, or a
file step as from L<System::InvAndConf::Steps/file_step>. Dies here.

=cut

sub var_steps {
	die("no supported service manager found\n");
}

1;
