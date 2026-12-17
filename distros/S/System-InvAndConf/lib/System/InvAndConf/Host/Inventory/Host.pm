package System::InvAndConf::Host::Inventory::Host;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English    qw(-no_match_vars);
use IO::Select qw();
use POSIX      qw();
use Socket     qw();
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Host::Inventory::Host - host wide facts

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Seconds fqdn waits for the resolver.
our $FQDN_TIMEOUT = 10;

=head1 SYNOPSIS

    use System::InvAndConf::Host::Inventory::Host;

    my $host     = System::InvAndConf::Host::Inventory::Host->collect;
    my $identity = System::InvAndConf::Host::Inventory::Host->identity;

=head1 DESCRIPTION

Collects the facts about the host as a whole, as a hash ref. Fields
that can not be found are undef.

- os :: C<$OSNAME>, such as C<linux> or C<freebsd>.

- os_release :: The OS release, such as C<Debian GNU/Linux 13 (trixie)>
or C<FreeBSD 14.3-RELEASE-p4>.

- distro :: The distro, lower cased, C<ID> from os-release on Linux,
such as C<debian> or C<ubuntu>, and C<freebsd> on FreeBSD.

- distro_version :: Its version, C<VERSION_ID> from os-release on
Linux, such as C<13> or C<24.04>, so undef on rolling distros, and
C<freebsd-version -u> on FreeBSD, such as C<14.3-RELEASE-p4>.

- distro_like :: The distros it is like, C<ID_LIKE> from os-release, lower
cased, such as C<rhel centos fedora> on Rocky, or undef, as on Debian
and FreeBSD.

- kernel :: The kernel release, as from C<uname -r>.

- arch :: The machine, as from C<uname -m>.

- hostname :: The hostname.

- fqdn :: The hostname's canonical name, as the resolver gives it,
lower cased, or undef if it can not be resolved, see L</fqdn>.

- fqdn_reverse_match :: 1 if the first address of C<fqdn> resolves back
to it, 0 if to another name, or undef without a C<fqdn> or a name for
the address.

- system_vendor, system_product, system_version, system_serial,
system_uuid :: From SMBIOS.

- board_vendor, board_name, board_version, board_serial :: From SMBIOS.

- chassis_vendor, chassis_type, chassis_serial, chassis_asset_tag ::
From SMBIOS. The type is its name, such as C<Rack Mount Chassis>.

- bios_vendor, bios_version, bios_date :: From SMBIOS.

- boot_time :: Unix time.

- machine_id :: C</etc/machine-id> on Linux, C<kern.hostuuid> on
FreeBSD, lower cased.

- virtualization_type :: C<vm>, C<container>, or C<none>. A container
wins over the VM it runs in.

- virtualization :: What it runs under, named as by
C<systemd-detect-virt>, such as C<kvm>, C<vmware>, C<lxc>, or C<jail>.
C<unknown> for a VM that does not say what it is.

- reboot_required :: 1 if a reboot is needed to finish updates, 0 if
not, or undef if it could not be told.

- mac :: The mandatory access control framework in use, C<selinux>,
C<apparmor>, C<mac> for FreeBSD's MAC framework with a C<mac_*> module
loaded, or C<none>. Undef if it could not be told.

- mac_mode :: C<enforcing>, C<permissive>, or C<disabled> for SELinux,
and C<enforcing> or C<disabled> for AppArmor. Undef for C<mac> and
C<none>.

- mac_profiles :: How many AppArmor profiles are loaded, or C<mac_*>
modules on FreeBSD. Undef for SELinux and C<none>.

- raw :: Hash ref of extras, each only there where it applies.
C<selinux_policy>, the C<SELINUXTYPE> in C</etc/selinux/config>, such as
C<targeted>. C<apparmor_enforce> and C<apparmor_complain>, how many
profiles are in each mode. C<mac_modules>, the FreeBSD modules, comma
separated.

Most of SMBIOS is only readable by root, as are AppArmor's profiles.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Host::Inventory::Host::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Host::Inventory::Host::backends::Linux>, with
L<System::InvAndConf::Host::Inventory::Host::backends::Linux::Debian>,
L<System::InvAndConf::Host::Inventory::Host::backends::Linux::RHEL>, and
L<System::InvAndConf::Host::Inventory::Host::backends::Linux::SUSE> for how those tell a
reboot is needed.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>. C<fqdn> and C<fqdn_reverse_match>
are added to what the backend gives, see L</fqdn>.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $host = $class->backend(%opts)->collect(%opts);
	( $host->{fqdn}, $host->{fqdn_reverse_match} ) = fqdn( $host->{hostname} );

	return $host;
}

=head2 identity

Returns a hash ref of C<os>, C<os_release>, and C<kernel>, found the
same way as for L</collect>, without collecting the rest. Takes the same
options.

    my $identity = System::InvAndConf::Host::Inventory::Host->identity;
    # { os => 'freebsd', os_release => 'FreeBSD 14.3-RELEASE-p4', kernel => '14.3-RELEASE-p4' }

=cut

sub identity {
	my ( $class, %opts ) = @_;

	return $class->backend(%opts)->identity(%opts);
}

=head1 FUNCTIONS

=head2 fqdn

Looks up a hostname's canonical name with C<getaddrinfo>, and whether
the first address it resolves to has it as its name, via
C<getnameinfo>. Names are lower cased and compared without a trailing
dot. Uses the system resolver, so C</etc/hosts> counts. The lookups are done
in a child that is killed after C<$FQDN_TIMEOUT> seconds, 10 by default,
as a resolver that does not answer can block for minutes.

Returns a list of the FQDN, or undef if the hostname is undef or can not
be resolved in time, and 1 if the reverse lookup gives it back, 0 if it gives
another name, or undef if there is no FQDN or no name for the address.

    my ( $fqdn, $reverse_match ) = fqdn('www');    # ( 'www.example.com', 1 )

=cut

sub fqdn {
	my ($hostname) = @_;

	return ( undef, undef ) if !defined($hostname) || $hostname eq '';

	# The lookups are done in a child, as a resolver that does not answer
	# can block for minutes and an alarm does not stop getaddrinfo.
	pipe( my $reader, my $writer ) or return ( undef, undef );
	my $pid = fork();
	if ( !defined($pid) ) {
		close($reader);
		close($writer);
		return ( undef, undef );
	}
	if ( $pid == 0 ) {
		close($reader);
		my ( $fqdn, $reverse_match ) = _fqdn_lookup($hostname);
		print {$writer} join( "\t", map { $_ // '' } $fqdn, $reverse_match ) . "\n";
		close($writer);
		POSIX::_exit(0);
	}
	close($writer);

	my $answer = '';
	my $select = IO::Select->new($reader);
	my $ends   = time() + $FQDN_TIMEOUT;
	while ( ( my $left = $ends - time() ) > 0 ) {
		last if !$select->can_read($left);
		last if !sysread( $reader, $answer, 4096, length($answer) );
	}
	close($reader);
	kill( 'KILL', $pid );
	waitpid( $pid, 0 );

	return ( undef,                     undef ) if $answer !~ /\A([^\t\n]*)\t([01]?)\n\z/;
	return ( ( $1 eq '' ? undef : $1 ), ( $2 eq '' ? undef : $2 + 0 ) );
} ## end sub fqdn

# _fqdn_lookup
#
# Does the lookups for fqdn, in its child.
#
# Args...
#   - hostname :: The hostname, such as 'www'. Not undef or empty.
#
# Returns a list of the FQDN, lower cased without a trailing dot, or
# undef if it can not be resolved or has no canonical name, and 1 if the
# first address's reverse name is it, 0 if another name, or undef if
# there is no FQDN or no reverse name.
#
# Example...
#   my ( $fqdn, $reverse_match ) = _fqdn_lookup('www');    # ( 'www.example.com', 1 )
sub _fqdn_lookup {
	my ($hostname) = @_;

	my ( $error, @addresses )
		= Socket::getaddrinfo( $hostname, undef,
			{ flags => Socket::AI_CANONNAME(), socktype => Socket::SOCK_STREAM() } );
	return ( undef, undef ) if $error || !@addresses;
	my $fqdn = $addresses[0]{canonname};
	return ( undef, undef ) if !defined($fqdn) || $fqdn eq '';
	$fqdn = lc($fqdn);
	$fqdn =~ s/\.\z//;

	my ( $reverse_error, $reverse_name )
		= Socket::getnameinfo( $addresses[0]{addr}, Socket::NI_NAMEREQD(), Socket::NIx_NOSERV() );
	return ( $fqdn, undef ) if $reverse_error || !defined($reverse_name);
	$reverse_name = lc($reverse_name);
	$reverse_name =~ s/\.\z//;

	return ( $fqdn, ( $reverse_name eq $fqdn ? 1 : 0 ) );
} ## end sub _fqdn_lookup

1;
