package System::InvAndConf::Users::Config::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                           qw(-no_match_vars);
use System::InvAndConf::Util          qw();
use System::InvAndConf::Users::Config qw();

=head1 NAME

System::InvAndConf::Users::Config::backends::Linux - user and group commands for Linux

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $plan = System::InvAndConf::Users::Config->plan( os => 'linux', config => $config );

=head1 DESCRIPTION

Builds the commands L<System::InvAndConf::Users::Config> runs, via the shadow
tools, C<useradd>, C<usermod>, C<userdel>, C<groupadd>, C<groupmod>,
C<groupdel>, and C<chpasswd>. On Alpine these come from the C<shadow>
package, as busybox has its own C<adduser>. Jails are refused before
any of these are called.

Each method takes the target and the names, and returns the command as
an array ref, unless said otherwise.

=head1 METHODS

=head2 can_manage

Returns 1 if C<useradd> is installed, else 0.

=cut

sub can_manage {
	my ( $class, $facts ) = @_;

	return 1 if defined( System::InvAndConf::Util::find_in_path('useradd') );
	return 0;
}

=head2 group_add

Takes the target, name, and GID, which may be undef.

    System::InvAndConf::Users::Config::backends::Linux->group_add( {}, 'ops', 2000 );    # [ 'groupadd', '-g', 2000, 'ops' ]

=cut

sub group_add {
	my ( $class, $target, $name, $gid ) = @_;

	my @command = ('groupadd');
	if ( defined($gid) ) {
		push( @command, '-g', $gid );
	}

	return [ @command, $name ];
} ## end sub group_add

=head2 group_mod

Takes the target, name, and a hash ref of C<gid>.

=cut

sub group_mod {
	my ( $class, $target, $name, $changes ) = @_;

	return [ 'groupmod', '-g', $changes->{gid}, $name ];
}

=head2 group_del

Takes the target and name.

=cut

sub group_del {
	my ( $class, $target, $name ) = @_;

	return [ 'groupdel', $name ];
}

=head2 user_add

Takes the target, name, and a hash ref of C<uid>, C<group>, C<groups>,
C<home>, C<create_home>, C<shell>, C<comment>, and C<expire>, those not
given left to the system's defaults.

    System::InvAndConf::Users::Config::backends::Linux->user_add( {}, 'jdoe', { groups => ['wheel'], create_home => 1 } );
    # [ 'useradd', '-G', 'wheel', '-m', 'jdoe' ]

=cut

sub user_add {
	my ( $class, $target, $name, $spec ) = @_;

	my @command = ('useradd');
	push( @command, _fields($spec) );
	if ( $spec->{create_home} ) {
		push( @command, '-m' );
	} else {
		push( @command, '-M' );
	}
	if ( defined( $spec->{expire} ) && $spec->{expire} ne 'never' ) {
		push( @command, '-e', $spec->{expire} );
	}

	return [ @command, $name ];
} ## end sub user_add

=head2 user_mod

Takes the target, name, and a hash ref of what to change, as for
L</user_add>, without C<create_home>. An empty C<groups> takes the user
out of every supplementary group, and an C<expire> of C<never> clears it.

=cut

sub user_mod {
	my ( $class, $target, $name, $changes ) = @_;

	my @command = ( 'usermod', _fields($changes) );
	if ( defined( $changes->{expire} ) ) {
		my $expire = $changes->{expire};
		if ( $expire eq 'never' ) {
			$expire = '';
		}
		push( @command, '-e', $expire );
	}

	return [ @command, $name ];
} ## end sub user_mod

=head2 user_del

Takes the target, name, and 1 to remove the home dir too.

=cut

sub user_del {
	my ( $class, $target, $name, $remove_home ) = @_;

	my @command = ('userdel');
	if ($remove_home) {
		push( @command, '-r' );
	}

	return [ @command, $name ];
} ## end sub user_del

=head2 password

Takes the target, name, and hash. Returns a list of the command and
what to give it on stdin.

    my ( $command, $stdin ) = System::InvAndConf::Users::Config::backends::Linux->password( {}, 'jdoe', '$6$...' );
    # ( [ 'chpasswd', '-e' ], "jdoe:\$6\$...\n" )

=cut

sub password {
	my ( $class, $target, $name, $hash ) = @_;

	return ( [ 'chpasswd', '-e' ], $name . ':' . $hash . "\n" );
}

=head2 lock

Takes the target and name.

=cut

sub lock {
	my ( $class, $target, $name ) = @_;

	return [ 'usermod', '-L', $name ];
}

=head2 unlock

Takes the target and name.

=cut

sub unlock {
	my ( $class, $target, $name ) = @_;

	return [ 'usermod', '-U', $name ];
}

=head2 keys_command

Takes the target and name. Returns a list of the command writing the
user's authorized keys from stdin, and the user it runs as.

=cut

sub keys_command {
	my ( $class, $target, $name ) = @_;

	return ( [ '/bin/sh', '-c', $System::InvAndConf::Users::Config::KEYS_SCRIPT, 'sh' ], $name );
}

=head2 move_home

Takes the target, name, and the old and new homes. Returns the command
moving the old home to the new one, see
L<System::InvAndConf::Users::Config/Moving Homes>.

=cut

sub move_home {
	my ( $class, $target, $name, $old, $new ) = @_;

	return [ '/bin/sh', '-c', $System::InvAndConf::Users::Config::MOVE_HOME_SCRIPT, 'sh', $old, $new, $name ];
}

# _fields
#
# Builds the args useradd and usermod share.
#
# Args...
#   - spec :: Hash ref of uid, group, groups, home, shell, and comment,
#     those not there left out.
#
# Returns the list of args.
#
# Example...
#   _fields( { uid => 1001, groups => [ 'ops', 'wheel' ] } );    # ( '-u', 1001, '-G', 'ops,wheel' )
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

	return @args;
} ## end sub _fields

1;
