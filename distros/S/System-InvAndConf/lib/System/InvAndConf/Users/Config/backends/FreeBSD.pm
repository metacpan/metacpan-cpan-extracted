package System::InvAndConf::Users::Config::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                           qw(-no_match_vars);
use System::InvAndConf::Users::Config qw();

=head1 NAME

System::InvAndConf::Users::Config::backends::FreeBSD - user and group commands for FreeBSD and its jails

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $plan = System::InvAndConf::Users::Config->plan( os => 'freebsd', config => $config, target => { jail => 'www' } );

=head1 DESCRIPTION

Builds the commands L<System::InvAndConf::Users::Config> runs, via C<pw>. For a
jail, each is run inside it via C<jexec>, so the jail's own C<pw> and
files are used.

Each method takes the target and the names, and returns the command as
an array ref, unless said otherwise.

=head1 METHODS

=head2 can_manage

Returns 1, as C<pw> is part of the base system.

=cut

sub can_manage {
	return 1;
}

=head2 group_add

Takes the target, name, and GID, which may be undef.

    System::InvAndConf::Users::Config::backends::FreeBSD->group_add( { jail => 'www' }, 'ops', 2000 );
    # [ 'jexec', 'www', 'pw', 'groupadd', '-n', 'ops', '-g', 2000 ]

=cut

sub group_add {
	my ( $class, $target, $name, $gid ) = @_;

	my @command = ( _prefix($target), 'pw', 'groupadd', '-n', $name );
	if ( defined($gid) ) {
		push( @command, '-g', $gid );
	}

	return \@command;
} ## end sub group_add

=head2 group_mod

Takes the target, name, and a hash ref of C<gid>.

=cut

sub group_mod {
	my ( $class, $target, $name, $changes ) = @_;

	return [ _prefix($target), 'pw', 'groupmod', '-n', $name, '-g', $changes->{gid} ];
}

=head2 group_del

Takes the target and name.

=cut

sub group_del {
	my ( $class, $target, $name ) = @_;

	return [ _prefix($target), 'pw', 'groupdel', '-n', $name ];
}

=head2 user_add

Takes the target, name, and a hash ref of C<uid>, C<group>, C<groups>,
C<home>, C<create_home>, C<shell>, C<comment>, C<expire>, and
C<login_class>, those not given left to the system's defaults.

    System::InvAndConf::Users::Config::backends::FreeBSD->user_add( {}, 'jdoe', { groups => ['wheel'], create_home => 1 } );
    # [ 'pw', 'useradd', '-n', 'jdoe', '-G', 'wheel', '-m' ]

=cut

sub user_add {
	my ( $class, $target, $name, $spec ) = @_;

	my @command = ( _prefix($target), 'pw', 'useradd', '-n', $name, _fields($spec) );
	if ( $spec->{create_home} ) {
		push( @command, '-m' );
	}

	return \@command;
} ## end sub user_add

=head2 user_mod

Takes the target, name, and a hash ref of what to change, as for
L</user_add>, without C<create_home>. An empty C<groups> takes the user
out of every supplementary group, and an C<expire> of C<never> clears it.

=cut

sub user_mod {
	my ( $class, $target, $name, $changes ) = @_;

	return [ _prefix($target), 'pw', 'usermod', '-n', $name, _fields($changes) ];
}

=head2 user_del

Takes the target, name, and 1 to remove the home dir too.

=cut

sub user_del {
	my ( $class, $target, $name, $remove_home ) = @_;

	my @command = ( _prefix($target), 'pw', 'userdel', '-n', $name );
	if ($remove_home) {
		push( @command, '-r' );
	}

	return \@command;
} ## end sub user_del

=head2 password

Takes the target, name, and hash. Returns a list of the command and
what to give it on stdin, via C<pw usermod -H 0>.

    my ( $command, $stdin ) = System::InvAndConf::Users::Config::backends::FreeBSD->password( {}, 'jdoe', '$6$...' );
    # ( [ 'pw', 'usermod', '-n', 'jdoe', '-H', '0' ], "\$6\$...\n" )

=cut

sub password {
	my ( $class, $target, $name, $hash ) = @_;

	return ( [ _prefix($target), 'pw', 'usermod', '-n', $name, '-H', '0' ], $hash . "\n" );
}

=head2 lock

Takes the target and name.

=cut

sub lock {
	my ( $class, $target, $name ) = @_;

	return [ _prefix($target), 'pw', 'lock', $name ];
}

=head2 unlock

Takes the target and name.

=cut

sub unlock {
	my ( $class, $target, $name ) = @_;

	return [ _prefix($target), 'pw', 'unlock', $name ];
}

=head2 keys_command

Takes the target and name. Returns a list of the command writing the
user's authorized keys from stdin, and the user it runs as, undef for a
jail, as C<jexec -l -U> runs it as the user inside the jail.

=cut

sub keys_command {
	my ( $class, $target, $name ) = @_;

	my @script = ( '/bin/sh', '-c', $System::InvAndConf::Users::Config::KEYS_SCRIPT, 'sh' );
	if ( defined( $target->{jail} ) ) {
		return ( [ 'jexec', '-l', '-U', $name, $target->{jail}, @script ], undef );
	}

	return ( \@script, $name );
} ## end sub keys_command

=head2 move_home

Takes the target, name, and the old and new homes. Returns the command
moving the old home to the new one, see
L<System::InvAndConf::Users::Config/Moving Homes>.

=cut

sub move_home {
	my ( $class, $target, $name, $old, $new ) = @_;

	return [
		_prefix($target), '/bin/sh', '-c', $System::InvAndConf::Users::Config::MOVE_HOME_SCRIPT,
		'sh',             $old,      $new, $name
	];
}

# _prefix
#
# Returns what goes before a command for a target, running it inside a
# jail via jexec, or nothing for the host.
#
# Args...
#   - target :: The normalized target.
#
# Returns the list.
#
# Example...
#   _prefix( { jail => 'www' } );    # ( 'jexec', 'www' )
sub _prefix {
	my ($target) = @_;

	return ( 'jexec', $target->{jail} ) if defined( $target->{jail} );
	return ();
}

# _fields
#
# Builds the args pw useradd and usermod share.
#
# Args...
#   - spec :: Hash ref of uid, group, groups, home, shell, comment,
#     expire, and login_class, those not there left out.
#
# Returns the list of args. An expire is given as seconds since the
# epoch, 0 for never.
#
# Example...
#   _fields( { uid => 1001, expire => '2027-01-01' } );    # ( '-u', 1001, '-e', 1798761600 )
sub _fields {
	my ($spec) = @_;

	my %flag_for = (
		uid     => '-u',
		group   => '-g',
		home    => '-d',
		shell   => '-s',
		comment => '-c',
	);

	my @args;
	foreach my $field (qw(uid group)) {
		if ( defined( $spec->{$field} ) ) {
			push( @args, $flag_for{$field}, $spec->{$field} );
		}
	}
	if ( defined( $spec->{groups} ) ) {
		push( @args, '-G', join( ',', @{ $spec->{groups} } ) );
	}
	foreach my $field (qw(home shell comment)) {
		if ( defined( $spec->{$field} ) ) {
			push( @args, $flag_for{$field}, $spec->{$field} );
		}
	}
	if ( defined( $spec->{expire} ) ) {
		push( @args, '-e', System::InvAndConf::Users::Config::_expire_epoch( $spec->{expire} ) );
	}
	if ( defined( $spec->{login_class} ) ) {
		push( @args, '-L', $spec->{login_class} );
	}

	return @args;
} ## end sub _fields

1;
