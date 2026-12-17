package System::InvAndConf::Packages::Inventory::Updates;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Type';
use System::InvAndConf::Target qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Updates - pending package updates

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Inventory::Updates;

    my $updates = System::InvAndConf::Packages::Inventory::Updates->collect;
    print scalar( @{$updates} ), " updates pending\n" if defined($updates);

=head1 DESCRIPTION

Collects an array ref of the packages with an update available, as hash
refs, against the package database as it is, without refreshing it, as
that is left to the system's own timers. dnf may still refresh metadata
that has expired, and Arch's checkupdates fetches its own copy of the
sync databases. Only the host can be asked, and on FreeBSD a running
C<jail> too, against the jail's own repo catalog. Returns undef for
any other target, such as a container's root, or if it can not be told,
such as on Gentoo, where it means resolving all of @world.

- name :: The package name.

- version :: The installed version, if the tool says.

- new_version :: The version the update would bring, if the tool says.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Packages::Inventory::Updates::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Packages::Inventory::Updates::backends::Linux>, which knows
none, with L<System::InvAndConf::Packages::Inventory::Updates::backends::Linux::Debian>,
L<System::InvAndConf::Packages::Inventory::Updates::backends::Linux::RHEL>,
L<System::InvAndConf::Packages::Inventory::Updates::backends::Linux::SUSE>,
L<System::InvAndConf::Packages::Inventory::Updates::backends::Linux::Arch>,
L<System::InvAndConf::Packages::Inventory::Updates::backends::Linux::Alpine>, and
L<System::InvAndConf::Packages::Inventory::Updates::backends::Linux::OpenWrt>, which returns
undef until the indexes are fetched after a reboot.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Packages::Type/collect>. Only the host is done, and on
FreeBSD a C<jail>, others giving undef.

    my $jail_updates = System::InvAndConf::Packages::Inventory::Updates->collect( target => { jail => 'www' } );

=cut

sub collect {
	my ( $class, %opts ) = @_;

	$opts{target} = System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) );
	return $class->SUPER::collect(%opts) if System::InvAndConf::Target::is_host( $opts{target} );
	return undef                         if !defined( $opts{target}{jail} );
	my $backend = $class->backend( %opts, missing_ok => 1 ) // return undef;
	# only the FreeBSD backend can ask a jail, via pkg -j
	my $backend_is_freebsd = 0;
	if ( $backend =~ /::FreeBSD\z/ ) {
		$backend_is_freebsd = 1;
	}
	return undef if !$backend_is_freebsd;

	return $backend->collect(%opts);
} ## end sub collect

1;
