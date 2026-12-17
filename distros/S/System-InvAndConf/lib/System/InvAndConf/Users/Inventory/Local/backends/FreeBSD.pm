package System::InvAndConf::Users::Inventory::Local::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                     qw(-no_match_vars);
use System::InvAndConf::Util                    qw();
use System::InvAndConf::Users::Inventory::Local qw();

=head1 NAME

System::InvAndConf::Users::Inventory::Local::backends::FreeBSD - local users and groups on FreeBSD and in its jails

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $facts = System::InvAndConf::Users::Inventory::Local->collect( os => 'freebsd', target => { jail => 'www' } );

=head1 DESCRIPTION

For the host, reads C</etc/master.passwd>, C</etc/group>, and
C</etc/pw.conf>, under C<$System::InvAndConf::Util::ROOT> for tests.
Without root, C</etc/master.passwd> can not be read, so C</etc/passwd>
is read instead, C<password_known> is 0, and the login class and expire
date are not known.

For a jail, runs C<pw usershow -a>, C<pw groupshow -a>, and C<cat
/etc/pw.conf> inside it via C<jexec>, so the jail's own files are read
by the jail's own tools.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Users::Inventory::Local/collect>. Adds C<password_known>.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $jail;
	if ( defined( $opts{target} ) ) {
		$jail = $opts{target}{jail};
	}
	my $users;
	my $groups;
	my $pw_conf;
	my $password_known = 1;
	if ( defined($jail) ) {
		# run_command_status returns the output and the exit code.
		my @user_result = System::InvAndConf::Util::run_command_status( 'jexec', $jail, 'pw', 'usershow', '-a' );
		my $user_output = $user_result[0];
		my $user_exit   = $user_result[1];
		return undef if !defined($user_output);
		return undef if $user_exit != 0;
		my @group_result = System::InvAndConf::Util::run_command_status( 'jexec', $jail, 'pw', 'groupshow', '-a' );
		my $group_output = $group_result[0];
		my $group_exit   = $group_result[1];
		return undef if !defined($group_output);
		return undef if $group_exit != 0;
		$users   = System::InvAndConf::Users::Inventory::Local::parse_master_passwd($user_output);
		$groups  = System::InvAndConf::Users::Inventory::Local::parse_group($group_output);
		$pw_conf = System::InvAndConf::Util::run_command( 'jexec', $jail, '/bin/cat', '/etc/pw.conf' );
	} else {
		my $master = System::InvAndConf::Util::read_raw('/etc/master.passwd');
		if ( defined($master) ) {
			$users = System::InvAndConf::Users::Inventory::Local::parse_master_passwd($master);
		} else {
			my $passwd = System::InvAndConf::Util::read_raw('/etc/passwd');
			return undef if !defined($passwd);
			$users          = System::InvAndConf::Users::Inventory::Local::parse_passwd($passwd);
			$password_known = 0;
		}
		$groups = System::InvAndConf::Users::Inventory::Local::parse_group(
			System::InvAndConf::Util::read_raw('/etc/group') );
		$pw_conf = System::InvAndConf::Util::read_raw('/etc/pw.conf');
	} ## end else [ if ( defined($jail) ) ]
	my @min_ids = System::InvAndConf::Users::Inventory::Local::parse_min_ids($pw_conf);
	my $min_uid = $min_ids[0];
	my $min_gid = $min_ids[1];

	my %facts = (
		users          => $users,
		groups         => $groups,
		password_known => $password_known,
		min_uid        => $min_uid,
		min_gid        => $min_gid,
		keys_known     => 0,
	);
	if ( $opts{keys} ) {
		if ( defined($jail) ) {
			$facts{keys} = System::InvAndConf::Users::Inventory::Local::read_jail_keys( $jail, $users );
		} else {
			$facts{keys} = System::InvAndConf::Users::Inventory::Local::read_host_keys($users);
		}
		if ( defined( $facts{keys} ) ) {
			$facts{keys_known} = 1;
		}
	} ## end if ( $opts{keys} )

	return \%facts;
} ## end sub collect

1;
