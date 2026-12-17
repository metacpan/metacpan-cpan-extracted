package System::InvAndConf::Users;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                     qw(-no_match_vars);
use System::InvAndConf::Users::Inventory::Local qw();
use System::InvAndConf::Users::Keys             qw();

=head1 NAME

System::InvAndConf::Users - local users, groups, and SSH keys, listed and managed, for Linux and FreeBSD

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Its config units, see System::InvAndConf/Extending. Users need zfs and
# mounts, for home dirs.
our %AREA
	= ( configs => [ { key => 'users', module => 'System::InvAndConf::Users::Config', needs => [qw(zfs mounts)] } ] );

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	users => {
		index  => ['name'],
		path   => 'users.users',
		oslvm  => { skipped_list => 'skipped_oslvm_users', max => 50000 },
		fields => {
			name          => 'text',
			uid           => 'bigint',
			gid           => 'bigint',
			primary_group => 'text',
			groups        => 'text_empty',
			home          => 'text',
			shell         => 'text',
			comment       => 'text',
			login_class   => 'text',
			expire        => 'text',
			locked        => 'boolean',
			password_set  => 'boolean',
			ssh_keys      => 'text_empty',
		},
		key => ['name'],
		max => 50000,
	},
	groups => {
		index  => ['name'],
		path   => 'users.groups',
		oslvm  => { skipped_list => 'skipped_oslvm_users', max => 50000 },
		fields => {
			name    => 'text',
			gid     => 'bigint',
			members => 'text_empty',
		},
		key => ['name'],
		max => 50000,
	},
);

=head1 SYNOPSIS

    use System::InvAndConf::Users;

    # what is there, without password hashes
    my $list = System::InvAndConf::Users->collect;
    my $jail = System::InvAndConf::Users->collect( target => { jail => 'www' } );

    # setting them up as a config says
    use System::InvAndConf::Users::Config;
    my $plan = System::InvAndConf::Users::Config->plan(
        config => {
            groups => { ops => { gid => 2000 } },
            users  => {
                jdoe => {
                    uid      => 2001,
                    groups   => [ 'ops', 'wheel' ],
                    shell    => '/bin/sh',
                    ssh_keys => ['ssh-ed25519 AAAAC3... jdoe@laptop'],
                },
                olduser => { state => 'absent' },
            },
            allow_remove => 1,
        },
    );
    my $result = System::InvAndConf::Users::Config->apply($plan);

=head1 DESCRIPTION

Works with the local users and groups of the host, or on FreeBSD a
jail, read from the files themselves, never via NSS, so users from
LDAP or NIS are not taken as local.

- L<System::InvAndConf::Users::Inventory::Local> :: Reads them, with password hashes.

- L<System::InvAndConf::Users::Config> :: Adds, changes, locks, and removes them,
via the OS's own tools.

- L<System::InvAndConf::Users::Keys> :: Parses, fingerprints, and merges
authorized_keys lines.

Each part with OS specific bits picks a backend by OS, as
C<System::InvAndConf::Users::$type::backends::$os_type>. See
L<System::InvAndConf::Users::Type>.

=head1 METHODS

=head2 collect

Lists the users and groups of a target, for an inventory. Returns undef
if they can not be read, such as for a jail that is not running, else a
hash ref of...

- users :: Array ref of hash refs, sorted by name, of...

=over 4

- name, uid, gid, home, shell, comment :: As in the password file.

- primary_group :: The primary group's name, or undef if it has none.

- groups :: Array ref of the supplementary groups.

- login_class :: The login class on FreeBSD, else undef.

- expire :: C<YYYY-MM-DD>, or undef for never.

- locked :: 1 if the password is locked, else 0.

- password_set :: 1 if it has a password, else 0.

- ssh_keys :: Array ref of the fingerprints of its authorized keys, as
C<TYPE SHA256:...>.

=back

C<locked> and C<password_set> are undef when the shadow file can not be
read, such as when not root, and C<ssh_keys> when the keys could not be
read.

- groups :: Array ref of hash refs, sorted by name, of C<name>, C<gid>,
and C<members>, an array ref of the users that have it as a
supplementary group.

Takes...

- target :: A jail, see L<System::InvAndConf::Target>. Default :: the
host

- keys :: If false, the keys are not read and C<ssh_keys> is undef.
Default :: 1

- the options of L<System::InvAndConf::Type/backend>.


    my $list = System::InvAndConf::Users->collect( target => { jail => 'www' } );
    # { users => [ { name => 'jdoe', uid => 2001, primary_group => 'jdoe', groups => ['ops'], ... } ],
    #   groups => [ { name => 'ops', gid => 2000, members => ['jdoe'] }, ... ] }

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $keys  = $opts{keys} // 1;
	my $facts = System::InvAndConf::Users::Inventory::Local->collect( %opts, keys => $keys );
	return undef if !defined($facts);

	return list($facts);
}

=head2 oslvm_options

Returns the options to collect inside an OSLVM with, see
L<System::InvAndConf/OSLVMs>, C<target> for a running jail, or undef for
any other, as only jails are read.

    System::InvAndConf::Users->oslvm_options( { kind => 'jail', name => 'www', running => 1 } );
    # { target => { jail => 'www' } }

=cut

sub oslvm_options {
	my ( $class, $oslvm ) = @_;

	return undef if !$oslvm->{running} || ( $oslvm->{kind} // '' ) ne 'jail';
	return { target => { jail => $oslvm->{name} } };
}

=head1 FUNCTIONS

=head2 list

Turns the hash ref from L<System::InvAndConf::Users::Inventory::Local/collect> into the one
L</collect> returns, leaving out the password hashes.

    my $list = list( System::InvAndConf::Users::Inventory::Local->collect( keys => 1 ) );

=cut

sub list {
	my ($facts) = @_;

	my $users  = $facts->{users}  // {};
	my $groups = $facts->{groups} // {};
	my %by_gid;
	foreach my $name ( sort( keys( %{$groups} ) ) ) {
		# If several groups share a gid, the first by name wins.
		$by_gid{ $groups->{$name}{gid} } //= $name;
	}
	my %member_of;
	foreach my $name ( sort( keys( %{$groups} ) ) ) {
		foreach my $member ( @{ $groups->{$name}{members} } ) {
			push( @{ $member_of{$member} }, $name );
		}
	}
	my $keys = $facts->{keys};
	if ( !defined($keys) ) {
		$keys = {};
	}

	my @users;
	foreach my $name ( sort( keys( %{$users} ) ) ) {
		my $user = $users->{$name};
		my %item = (
			name          => $name,
			uid           => $user->{uid},
			gid           => $user->{gid},
			primary_group => $by_gid{ $user->{gid} },
			groups        => $member_of{$name} // [],
			home          => $user->{home},
			shell         => $user->{shell},
			comment       => $user->{comment},
			login_class   => $user->{login_class},
			expire        => $user->{expire},
			locked        => undef,
			password_set  => undef,
			ssh_keys      => undef,
		);
		if ( $facts->{password_known} ) {
			$item{locked}       = $user->{locked};
			$item{password_set} = $user->{password_set};
		}
		if ( $facts->{keys_known} && defined( $keys->{$name} ) ) {
			$item{ssh_keys} = [ System::InvAndConf::Users::Keys::fingerprints( $keys->{$name} ) ];
		}
		push( @users, \%item );
	} ## end foreach my $name ( sort( keys( %{$users} ) ) )

	my @groups;
	foreach my $name ( sort( keys( %{$groups} ) ) ) {
		my @members = @{ $groups->{$name}{members} };
		push(
			@groups,
			{
				name    => $name,
				gid     => $groups->{$name}{gid},
				members => \@members,
			}
		);
	} ## end foreach my $name ( sort( keys( %{$groups} ) ) )

	return { users => \@users, groups => \@groups };
} ## end sub list

1;
