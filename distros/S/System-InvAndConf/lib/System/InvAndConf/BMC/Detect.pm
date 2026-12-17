package System::InvAndConf::BMC::Detect;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                       qw(-no_match_vars);
use System::InvAndConf::Util      qw();
use System::InvAndConf::DMIDecode qw();
use System::InvAndConf::Sysctl    qw();

=head1 NAME

System::InvAndConf::BMC::Detect - finding out if there is a BMC and if it can be reached

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where the IPMI device may be, first found wins.
our @DEVICES = qw(/dev/ipmi0 /dev/ipmi/0 /dev/ipmidev/0);

=head1 SYNOPSIS

    use System::InvAndConf::BMC::Detect;

    my $detected = System::InvAndConf::BMC::Detect::detect();
    # { present => 1, device => '/dev/ipmi0', interface => 'KCS', reason => undef }

=head1 DESCRIPTION

A BMC is there if the IPMI device is, or if SMBIOS lists one, as
dmidecode type 38. Without the device, it is there but can not be read,
as the driver is not loaded, ipmi_si and ipmi_devintf on Linux or
ipmi(4) on FreeBSD. Nothing is loaded here.

Paths go through L<System::InvAndConf::Util/root_path>, so tests can use
a fake tree.

=head1 FUNCTIONS

=head2 detect

Returns a hash ref, or undef if there is nothing to go by.

- present :: 1 if there is a BMC, else 0.

- device :: The IPMI device, or undef if missing.

- interface :: The interface SMBIOS gives, such as C<KCS>, C<SMIC>,
C<BT>, or C<SSIF>, or undef.

- reason :: Why a BMC that is there can not be read, or undef.

It is undef if there is no device and SMBIOS can not be read, such as
in a container or without dmidecode, or if in a jail without the device
forwarded to it.

Takes C<os>, as C<$OSNAME>. Default :: C<$OSNAME>

    my $detected = detect( os => 'freebsd' );

=cut

sub detect {
	my (%opts) = @_;

	my $os     = $opts{os} // $OSNAME;
	my $device = device();
	my $smbios = smbios(%opts);
	my $interface;
	$interface = $smbios->{interface} if defined($smbios);

	if ( defined($device) ) {
		return { present => 1, device => $device, interface => $interface, reason => undef };
	}

	# A jail sees no devices unless they are forwarded, nor the host's
	# firmware tables, so there is no telling.
	return undef if $os eq 'freebsd' && System::InvAndConf::Sysctl::jailed();
	return undef if !defined($smbios);

	if ( $smbios->{present} ) {
		my $reason = 'no IPMI device, are ipmi_si and ipmi_devintf loaded';
		$reason = 'no IPMI device, is ipmi(4) loaded' if $os eq 'freebsd';
		return { present => 1, device => undef, interface => $interface, reason => $reason };
	}

	return { present => 0, device => undef, interface => undef, reason => undef };
} ## end sub detect

=head2 device

Returns the first of C<@DEVICES> that exists, or undef.

    my $device = device();    # '/dev/ipmi0'

=cut

sub device {
	foreach my $path (@DEVICES) {
		return $path if -e System::InvAndConf::Util::root_path($path);
	}

	return undef;
}

=head2 smbios

Looks for SMBIOS type 38, IPMI Device Information. Returns a hash ref of
C<present>, 1 or 0, and C<interface>, or undef if it can not be told.

dmidecode is tried first. Without it, on Linux, the entries in
C</sys/firmware/dmi/entries> are looked at instead, which gives
C<present> but not C<interface>.

Takes C<os>, as C<$OSNAME>. Default :: C<$OSNAME>

    my $smbios = smbios();    # { present => 1, interface => 'KCS' }

=cut

sub smbios {
	my (%opts) = @_;

	my $os = $opts{os} // $OSNAME;

	my $structures = System::InvAndConf::DMIDecode::run(38);
	if ( defined($structures) ) {
		foreach my $structure ( @{$structures} ) {
			next if $structure->{_type} ne 'IPMI Device Information';
			return { present => 1, interface => interface_name( $structure->{'Interface Type'} ) };
		}
		return { present => 0, interface => undef };
	}

	if ( $os eq 'linux' ) {
		my $entries_dir = System::InvAndConf::Util::root_path('/sys/firmware/dmi/entries');
		if ( opendir( my $entries_handle, $entries_dir ) ) {
			my @entries = grep { /\A38-/ } readdir($entries_handle);
			closedir($entries_handle);
			return { present => ( @entries ? 1 : 0 ), interface => undef };
		}
	}

	return undef;
} ## end sub smbios

=head2 interface_name

Turns dmidecode's interface type, such as C<KCS (Keyboard Control
Style)>, into its short name, C<KCS>. Returns undef for undef or empty.

    interface_name('SSIF (SMBus System Interface)');    # 'SSIF'

=cut

sub interface_name {
	my ($interface_type) = @_;

	return undef if !defined($interface_type);
	return $1    if $interface_type =~ /\A\s*([^\s(]+)/;

	return undef;
}

1;
