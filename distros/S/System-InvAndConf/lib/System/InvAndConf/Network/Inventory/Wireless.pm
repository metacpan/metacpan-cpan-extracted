package System::InvAndConf::Network::Inventory::Wireless;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Encode qw();
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Network::Inventory::Wireless - Wi-Fi radios, their interfaces, clients, and the networks they see

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Network::Inventory::Wireless;

    my $wireless = System::InvAndConf::Network::Inventory::Wireless->collect;
    # { radios => [ ... ], interfaces => [ ... ], stations => [ ... ], seen => [ ... ] }

    # scanning for the networks around it too
    my $wireless = System::InvAndConf::Network::Inventory::Wireless->collect( seen => 1 );

=head1 DESCRIPTION

The Wi-Fi radios of a Linux host, the interfaces on them, the clients
of its access points, and, if asked, the networks it can see. Only
Linux is read so far, so on FreeBSD it returns undef. A host without
radios gives empty lists.

Lists of values, such as C<auth>, are comma separated, as elsewhere in
the report. Passwords and keys are never read, let alone returned.

=head2 Radios

C<radios>, one per radio, a C<phyN>, sorted by C<name>...

- name :: Such as C<phy0>.

- config_name :: OpenWrt's name for it, such as C<radio0>, else undef.

- driver :: Such as C<ath9k> or C<iwlwifi>.

- device :: The device it is on, such as the PCI address
C<0000:01:00.0>, from sysfs.

- mac :: Its permanent MAC.

- bands :: Of C<2g>, C<5g>, C<6g>, C<60g>, and C<s1g>, those it has
channels for that are not disabled.

- standards :: Of C<a>, C<b>, C<g>, C<n>, C<ac>, C<ad>, C<ah>, C<ax>,
and C<be>, the 802.11 ones it supports.

- modes :: The interface modes it supports, as for C<mode> below.

- country :: The regulatory country in use, such as C<US>, or C<00>
for the world domain.

- disabled :: On OpenWrt, 1 if the radio is disabled in its config,
else 0. Undef elsewhere.

=head2 Interfaces

C<interfaces>, one per interface on a radio, sorted by C<name>...

- name :: Such as C<wlan0> or C<phy0-ap0>.

- radio :: The radio it is on, such as C<phy0>.

- mode :: C<ap>, C<station>, C<mesh>, C<monitor>, C<ibss>, C<ap-vlan>,
C<p2p-client>, C<p2p-go>, C<p2p-device>, C<ocb>, C<nan>, C<wds>, or
C<other>.

- mac :: Its MAC.

- ssid :: The network it serves or is joined to, undef if none.

- bssid :: For an access point, its own MAC. For a station, that of the
access point it is joined to. Else undef.

- frequency, channel, band, width :: Where it is now, the frequency in
MHz and width as iw gives it, such as C<20>, C<80>, or C<80+80>. Undef
if it is down.

- txpower :: In dBm.

- auth :: Of C<psk>, C<sae>, C<eap>, C<owe>, and C<wep>, the ways in
it allows, or C<none> for an open network. Undef if not known.

- wpa :: The WPA versions, such as C<2,3> for WPA2 and WPA3 mixed.
Undef for an open network or if not known.

- ciphers :: The pairwise ciphers, such as C<ccmp>. Undef as for
C<wpa>, save for a WEP network, which has C<wep> or the WEP ciphers
iwinfo gives.

- hidden :: For an access point on OpenWrt, 1 if it does not broadcast
its SSID, else 0. Undef elsewhere.

- bridge :: The bridge it is a port of, else undef.

- connected, signal, tx_bitrate :: For a station, 1 if it is joined to
an access point, else 0, the signal in dBm, and the bitrate it sends at
in Mbit/s. Undef for other modes.

- config_name, network :: On OpenWrt, the section of the
C<wifi-iface> it is from, such as C<default_radio0>, and the networks
it is in, such as C<lan>. Else undef.

=head2 Stations

C<stations>, the clients of the host's access points, mesh, and IBSS
interfaces, sorted by C<interface> and C<mac>...

- interface :: The interface it is on.

- mac :: The client's MAC.

- signal :: In dBm.

- tx_bitrate, rx_bitrate :: In Mbit/s, to and from it.

- connected_time :: Seconds since it joined.

- inactive_ms :: Milliseconds since it was last heard.

- authorized :: 1 if it is through authentication, else 0.

Clients come and go, and their signal changes all the time, so this
differs from one run to the next.

=head2 Seen

C<seen>, the access points the host can see, only if C<seen> is given,
sorted by C<bssid>. A radio with a station interface scans from it,
which takes a few seconds per band. A radio that only serves access
points is not made to scan, as that would cut off its clients while it
did, so only what it last saw is given, such as from hostapd's scan as
it started. Each BSSID is given once, as seen the strongest...

- bssid :: Its MAC.

- ssid :: Its network, or undef if it hides it.

- hidden :: 1 if it hides its SSID, else 0.

- frequency, channel, band :: Where it is.

- signal :: In dBm.

- auth, wpa, ciphers :: As for interfaces, from what it announces.

- interface :: The interface that saw it.

- associated :: 1 if that interface is joined to it, else 0.

- own :: 1 if it is one of this host's own access points, else 0.

=head2 Options

- seen :: If true, the networks around are scanned for, and given in
C<seen>, else that is undef, as it is not known. Default :: 0

=head2 Backends

- Linux :: L<System::InvAndConf::Network::Inventory::Wireless::backends::Linux>

- Linux OpenWrt :: L<System::InvAndConf::Network::Inventory::Wireless::backends::Linux::OpenWrt>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect> and L</Options>. Returns undef
on FreeBSD, as there is no backend for it. Dies if there are radios and
iw is not there.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	# undef without a backend for the OS, as on FreeBSD
	my $wireless = $class->SUPER::collect(%opts);
	return undef if !defined($wireless);

	my @radios     = sort { $a->{name} cmp $b->{name} } @{ $wireless->{radios} };
	my @interfaces = sort { $a->{name} cmp $b->{name} } @{ $wireless->{interfaces} };
	my @stations   = sort { $a->{interface} cmp $b->{interface} || $a->{mac} cmp $b->{mac} } @{ $wireless->{stations} };
	my @seen       = sort { $a->{bssid} cmp $b->{bssid} } @{ $wireless->{seen} };

	return {
		radios     => \@radios,
		interfaces => \@interfaces,
		stations   => \@stations,
		seen       => $opts{seen} ? \@seen : undef,
	};
} ## end sub collect

=head2 frequency_band

Returns the band of a frequency in MHz, C<2g>, C<5g>, C<6g>, C<60g>, or
C<s1g>, or undef if it is in none.

    System::InvAndConf::Network::Inventory::Wireless::frequency_band(5180);    # '5g'

=cut

sub frequency_band {
	my ($frequency) = @_;

	return undef if !defined($frequency) || $frequency !~ /\A[0-9]+(?:\.[0-9]+)?\z/;

	if ( $frequency >= 750 && $frequency < 1000 ) {
		return 's1g';
	}
	if ( $frequency >= 2400 && $frequency < 2500 ) {
		return '2g';
	}
	if ( $frequency >= 4900 && $frequency < 5925 ) {
		return '5g';
	}
	if ( $frequency >= 5925 && $frequency <= 7125 ) {
		return '6g';
	}
	if ( $frequency >= 57000 && $frequency <= 71000 ) {
		return '60g';
	}

	return undef;
} ## end sub frequency_band

=head2 frequency_channel

Returns the channel number of a frequency in MHz, or undef if it is not
in a band with channels known here.

    System::InvAndConf::Network::Inventory::Wireless::frequency_channel(2437);    # 6
    System::InvAndConf::Network::Inventory::Wireless::frequency_channel(5955);    # 1, 6 GHz

=cut

sub frequency_channel {
	my ($frequency) = @_;

	my $band = frequency_band($frequency);
	return undef if !defined($band);
	$frequency = int($frequency);

	if ( $band eq '2g' ) {
		if ( $frequency == 2484 ) {
			return 14;
		}
		return ( $frequency - 2407 ) / 5;
	}
	if ( $band eq '5g' ) {
		return ( $frequency - 5000 ) / 5;
	}
	if ( $band eq '6g' ) {
		# 5935 is channel 2, the one off the 5 MHz grid
		if ( $frequency == 5935 ) {
			return 2;
		}
		return ( $frequency - 5950 ) / 5;
	}
	if ( $band eq '60g' ) {
		return ( $frequency - 56160 ) / 2160;
	}

	return undef;
} ## end sub frequency_channel

=head2 unescape_ssid

Turns an SSID as iw and hostapd print it, with bytes that are not
printable as C<\xNN>, back into text, decoded as UTF-8 if it is that.
Returns undef for undef, an empty SSID, or one of only NULs, as hidden
networks give.

    System::InvAndConf::Network::Inventory::Wireless::unescape_ssid('caf\xc3\xa9');    # "caf\x{e9}"
    System::InvAndConf::Network::Inventory::Wireless::unescape_ssid('\x00\x00');        # undef

=cut

sub unescape_ssid {
	my ($escaped) = @_;

	return undef if !defined($escaped);

	my $bytes = $escaped;
	$bytes =~ s/\\x([0-9a-fA-F]{2})/chr(hex($1))/ge;
	return undef if $bytes eq '';
	return undef if $bytes =~ /\A\x00+\z/;

	my $text = eval { Encode::decode( 'UTF-8', $bytes, Encode::FB_CROAK ) };
	if ( defined($text) ) {
		return $text;
	}

	return $bytes;
} ## end sub unescape_ssid

=head2 security_from_suites

Works out C<auth>, C<wpa>, and C<ciphers> from what a network says it
allows, as named by iw, hostapd, and wpa_supplicant. Returns a hash ref
of those three, as described for interfaces.

- key_mgmt :: The key management, such as C<WPA-PSK SAE> from hostapd,
C<WPA2-PSK> from wpa_supplicant, or C<PSK PSK/SHA-256 SAE> from iw's
RSN element. Undef or C<NONE> for an open network.

- wpa_versions :: Array ref of the WPA versions the element or config
says, such as C<[2]> for an RSN element or hostapd's C<wpa=2>. SAE, OWE,
and Suite B add 3, and PSK and EAP alongside an RSN element are 2. Undef
to work them out from the names alone, as wpa_supplicant's C<WPA2-PSK>.

- ciphers :: Space separated pairwise ciphers, such as C<CCMP TKIP>.

    security_from_suites( 'WPA-PSK SAE', [2], 'CCMP' );
    # { auth => 'psk,sae', wpa => '2,3', ciphers => 'ccmp' }

=cut

sub security_from_suites {
	my ( $key_mgmt, $wpa_versions, $ciphers ) = @_;

	if ( !defined($key_mgmt) || $key_mgmt =~ /\A\s*(?:NONE)?\s*\z/ ) {
		return { auth => 'none', wpa => undef, ciphers => undef };
	}

	my @auth;
	my $has_psk   = 0;
	my $has_eap   = 0;
	my $has_wpa3  = 0;
	my $is_suiteb = 0;
	if ( $key_mgmt =~ /PSK/ ) {
		$has_psk = 1;
		push( @auth, 'psk' );
	}
	if ( $key_mgmt =~ /SAE/ ) {
		$has_wpa3 = 1;
		push( @auth, 'sae' );
	}
	if ( $key_mgmt =~ /EAP|802\.1X/ ) {
		$has_eap = 1;
		push( @auth, 'eap' );
	}
	if ( $key_mgmt =~ /OWE/ ) {
		$has_wpa3 = 1;
		push( @auth, 'owe' );
	}
	if ( $key_mgmt =~ /SUITE-B/ ) {
		$has_wpa3  = 1;
		$is_suiteb = 1;
	}

	my %versions;
	if ( defined($wpa_versions) ) {
		foreach my $version ( @{$wpa_versions} ) {
			if ( $version == 1 ) {
				$versions{1} = 1;
			}
			if ( $version == 2 && ( $has_psk || ( $has_eap && !$is_suiteb ) ) ) {
				$versions{2} = 1;
			}
		}
	} else {
		# wpa_supplicant's names, such as WPA-PSK, WPA2-PSK, and
		# WPA2/IEEE 802.1X/EAP
		if ( $key_mgmt =~ /\AWPA[\-\/]/ ) {
			$versions{1} = 1;
		} elsif ( !$has_wpa3 || ( $key_mgmt =~ /WPA2/ && !$is_suiteb ) ) {
			$versions{2} = 1;
		}
	}
	if ($has_wpa3) {
		$versions{3} = 1;
	}

	my @cipher_names;
	foreach my $cipher ( split( /\s+/, $ciphers // '' ) ) {
		next if $cipher eq '';
		my $name = lc($cipher);
		next if grep { $_ eq $name } @cipher_names;
		push( @cipher_names, $name );
	}

	my $cipher_list;
	if (@cipher_names) {
		$cipher_list = join( ',', @cipher_names );
	}
	my $version_list;
	if (%versions) {
		$version_list = join( ',', sort { $a <=> $b } keys(%versions) );
	}

	return { auth => join( ',', @auth ), wpa => $version_list, ciphers => $cipher_list };
} ## end sub security_from_suites

1;
