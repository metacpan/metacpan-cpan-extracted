package System::InvAndConf::Network::Inventory::Wireless::backends::Linux::OpenWrt;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use JSON                     qw();
use System::InvAndConf::Util qw();
use parent 'System::InvAndConf::Network::Inventory::Wireless::backends::Linux';

=head1 NAME

System::InvAndConf::Network::Inventory::Wireless::backends::Linux::OpenWrt - Wi-Fi on OpenWrt, via iw and ubus

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

As the Linux backend, needing iw, plus what OpenWrt knows of its own
config, from ubus...

- network.wireless status :: Each radio's name in
C</etc/config/wireless>, such as C<radio0>, and if it is disabled, and
each interface's C<wifi-iface> section, its networks, and if it hides
its SSID. Its keys are never kept.

- iwinfo info :: Which radio each name is, and how each interface is
secured, so hostapd_cli and wpa_cli are not needed. This is from
C<rpcd-mod-iwinfo>, there on images with LuCI. Without it, the Linux
backend's way is used.

=head1 METHODS

=head2 collect

As the Linux backend's, with C<config_name> and C<disabled> filled in
for radios, and C<hidden>, C<config_name>, and C<network> for
interfaces, where ubus has them.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $wireless = $class->SUPER::collect(%opts);
	return $wireless if !@{ $wireless->{radios} };

	my $status = parse_wireless_status(
		System::InvAndConf::Util::run_command( 'ubus', 'call', 'network.wireless', 'status' ) );
	return $wireless if !defined($status);

	my %radio_by_phy;
	foreach my $config_name ( sort keys( %{ $status->{radios} } ) ) {
		my $info = iwinfo_info($config_name);
		next if !defined($info) || !defined( $info->{phy} );
		next if defined( $radio_by_phy{ $info->{phy} } );
		$radio_by_phy{ $info->{phy} } = $config_name;
	}
	foreach my $radio ( @{ $wireless->{radios} } ) {
		my $config_name = $radio_by_phy{ $radio->{name} };
		next if !defined($config_name);
		$radio->{config_name} = $config_name;
		$radio->{disabled}    = $status->{radios}{$config_name}{disabled};
	}

	foreach my $interface ( @{ $wireless->{interfaces} } ) {
		my $configured = $status->{interfaces}{ $interface->{name} };
		next if !defined($configured);
		$interface->{config_name} = $configured->{config_name};
		$interface->{network}     = $configured->{network};
		if ( $interface->{mode} eq 'ap' ) {
			$interface->{hidden} = $configured->{hidden};
		}
	}

	return $wireless;
} ## end sub collect

=head2 interface_security

How an interface is secured, from C<iwinfo info>, see
L</iwinfo_security>, falling back to the Linux backend's way if ubus
can not say. Undef for a station that is not joined to anything.

=cut

sub interface_security {
	my ( $class, $interface ) = @_;

	if ( $interface->{mode} eq 'station' && !$interface->{connected} ) {
		return undef;
	}
	if ( $interface->{mode} ne 'ap' && $interface->{mode} ne 'station' ) {
		return undef;
	}

	my $info = iwinfo_info( $interface->{name} );
	if ( defined($info) && ref( $info->{encryption} ) eq 'HASH' ) {
		return iwinfo_security( $info->{encryption} );
	}

	return $class->SUPER::interface_security($interface);
} ## end sub interface_security

=head2 iwinfo_info

Returns C<ubus call iwinfo info> for an interface or radio, decoded, or
undef if ubus fails or does not give a hash.

- device :: The interface, such as C<phy0-ap0>, or radio, such as
C<radio0>.

    my $info = iwinfo_info('radio0');    # { phy => 'phy0', ... }

=cut

sub iwinfo_info {
	my ($device) = @_;

	my $json = System::InvAndConf::Util::run_command( 'ubus', 'call', 'iwinfo', 'info',
		JSON->new->canonical(1)->encode( { device => $device } ) );
	return undef if !defined($json);

	my $info = eval { JSON->new->decode($json) };
	return undef if ref($info) ne 'HASH';

	return $info;
} ## end sub iwinfo_info

=head2 iwinfo_security

Returns C<auth>, C<wpa>, and C<ciphers>, as described in
L<System::InvAndConf::Network::Inventory::Wireless>, from the
C<encryption> of C<iwinfo info>, where C<802.1x> is C<eap>.

- encryption :: Hash ref, such as C<< { enabled => 1, wpa => [2], authentication => ['psk'], ciphers => ['ccmp'] } >>.

    iwinfo_security( { enabled => JSON::false } );    # { auth => 'none', wpa => undef, ciphers => undef }

=cut

sub iwinfo_security {
	my ($encryption) = @_;

	if ( !$encryption->{enabled} ) {
		return { auth => 'none', wpa => undef, ciphers => undef };
	}

	my @ciphers = map { lc($_) } @{ $encryption->{ciphers} // [] };
	my $cipher_list;
	if (@ciphers) {
		$cipher_list = join( ',', @ciphers );
	}

	if ( defined( $encryption->{wep} ) || grep { /\Awep/ } @ciphers ) {
		return { auth => 'wep', wpa => undef, ciphers => $cipher_list };
	}

	my @auth;
	foreach my $method ( @{ $encryption->{authentication} // [] } ) {
		my $name = lc($method);
		if ( $name eq '802.1x' ) {
			$name = 'eap';
		}
		push( @auth, $name );
	}
	my @versions = sort { $a <=> $b } @{ $encryption->{wpa} // [] };
	my $version_list;
	if (@versions) {
		$version_list = join( ',', @versions );
	}

	return { auth => join( ',', @auth ), wpa => $version_list, ciphers => $cipher_list };
} ## end sub iwinfo_security

=head2 parse_wireless_status

Parses C<ubus call network.wireless status> into a hash ref of
C<radios>, by name, each a hash ref of C<disabled>, 1 or 0, and
C<interfaces>, by interface name, each a hash ref of C<config_name>,
the C<wifi-iface> section, C<network>, comma separated, and C<hidden>,
1 or 0. Interfaces not up, so with no name, are left out. Returns undef
for undef or if it is not a JSON object.

- json :: The output.

    my $status = parse_wireless_status($json);
    # { radios => { radio0 => { disabled => 0 } },
    #   interfaces => { 'phy0-ap0' => { config_name => 'default_radio0', network => 'lan', hidden => 0 } } }

=cut

sub parse_wireless_status {
	my ($json) = @_;

	return undef if !defined($json);
	my $decoded = eval { JSON->new->decode($json) };
	return undef if ref($decoded) ne 'HASH';

	my %status = ( radios => {}, interfaces => {} );
	foreach my $radio_name ( keys( %{$decoded} ) ) {
		my $radio = $decoded->{$radio_name};
		next if ref($radio) ne 'HASH';
		$status{radios}{$radio_name} = { disabled => 0 };
		if ( $radio->{disabled} ) {
			$status{radios}{$radio_name}{disabled} = 1;
		}

		foreach my $interface ( @{ $radio->{interfaces} // [] } ) {
			next if ref($interface) ne 'HASH' || !defined( $interface->{ifname} );
			my $config = $interface->{config} // {};
			my $network;
			if ( ref( $config->{network} ) eq 'ARRAY' && @{ $config->{network} } ) {
				$network = join( ',', @{ $config->{network} } );
			}
			my $hidden = 0;
			if ( $config->{hidden} ) {
				$hidden = 1;
			}
			$status{interfaces}{ $interface->{ifname} } = {
				config_name => $interface->{section},
				network     => $network,
				hidden      => $hidden,
			};
		} ## end foreach my $interface ( @{ $radio->{interfaces}...})
	} ## end foreach my $radio_name ( keys( %{$decoded} ) )

	return \%status;
} ## end sub parse_wireless_status

1;
