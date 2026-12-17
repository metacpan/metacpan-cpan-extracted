package System::InvAndConf::Users::Inventory::Local::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                     qw(-no_match_vars);
use System::InvAndConf::Util                    qw();
use System::InvAndConf::Users::Inventory::Local qw();

=head1 NAME

System::InvAndConf::Users::Inventory::Local::backends::Linux - local users and groups on Linux

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $facts = System::InvAndConf::Users::Inventory::Local->collect( os => 'linux' );

=head1 DESCRIPTION

Reads C</etc/passwd>, C</etc/shadow>, and C</etc/group>, under
C<$System::InvAndConf::Util::ROOT> for tests. Without root, C</etc/shadow>
can not be read, so C<password_known> is 0 and every user is taken to
have no password. Jails are refused.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Users::Inventory::Local/collect>. Adds C<password_known>.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target};
	if ( defined($target) && defined( $target->{jail} ) ) {
		die("jails are only on FreeBSD\n");
	}

	my $passwd = System::InvAndConf::Util::read_raw('/etc/passwd');
	return undef if !defined($passwd);

	my $users  = System::InvAndConf::Users::Inventory::Local::parse_passwd($passwd);
	my $shadow = System::InvAndConf::Util::read_raw('/etc/shadow');
	System::InvAndConf::Users::Inventory::Local::parse_shadow( $users, $shadow );
	my @min_ids = System::InvAndConf::Users::Inventory::Local::parse_min_ids(
		System::InvAndConf::Util::read_raw('/etc/login.defs') );
	my $min_uid        = $min_ids[0];
	my $min_gid        = $min_ids[1];
	my $password_known = 0;

	if ( defined($shadow) ) {
		$password_known = 1;
	}

	my %facts = (
		users  => $users,
		groups => System::InvAndConf::Users::Inventory::Local::parse_group(
			System::InvAndConf::Util::read_raw('/etc/group')
		),
		password_known => $password_known,
		min_uid        => $min_uid,
		min_gid        => $min_gid,
		keys_known     => 0,
	);
	if ( $opts{keys} ) {
		$facts{keys}       = System::InvAndConf::Users::Inventory::Local::read_host_keys($users);
		$facts{keys_known} = 1;
	}

	return \%facts;
} ## end sub collect

1;
