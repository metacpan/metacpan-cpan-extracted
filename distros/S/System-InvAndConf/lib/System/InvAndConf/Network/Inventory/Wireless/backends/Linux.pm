package System::InvAndConf::Network::Inventory::Wireless::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use File::Basename           qw(basename);
use System::InvAndConf::Util qw();
use System::InvAndConf::Network::Inventory::Wireless;

=head1 NAME

System::InvAndConf::Network::Inventory::Wireless::backends::Linux - Wi-Fi on Linux, via iw

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# iw's names for interface modes, to those given.
our %MODES = (
	'managed'                  => 'station',
	'AP'                       => 'ap',
	'AP/VLAN'                  => 'ap-vlan',
	'monitor'                  => 'monitor',
	'mesh point'               => 'mesh',
	'IBSS'                     => 'ibss',
	'P2P-client'               => 'p2p-client',
	'P2P-GO'                   => 'p2p-go',
	'P2P-device'               => 'p2p-device',
	'outside context of a BSS' => 'ocb',
	'NAN'                      => 'nan',
	'WDS'                      => 'wds',
);

# The order standards are listed in.
our @STANDARDS = qw(a b g n ac ad ah ax be);

# The legacy standards of each band, before HT and the rest.
our %BAND_STANDARDS = (
	'2g'  => [qw(b g)],
	'5g'  => ['a'],
	'6g'  => [],
	'60g' => ['ad'],
	's1g' => ['ah'],
);

=head1 DESCRIPTION

Radios are found in C</sys/class/ieee80211>, with their driver,
device, and MAC from there. The rest is from iw, which is needed, as
C<iw> on Debian and OpenWrt...

- iw phy NAME info :: The bands, standards, and modes of a radio.

- iw reg get :: The regulatory country, a radio's own if it has one,
else the global one.

- iw dev :: The interfaces, their mode, SSID, channel, and power.

- iw dev NAME link :: Who a station is joined to, and how well.

- iw dev NAME station dump :: The clients of an access point, mesh, or
IBSS interface.

- iw dev NAME scan, or scan dump :: What a radio sees, for C<seen>.

iw's docs say its output is not stable, but it is the only thing that
tells all of this on every distro, and it has not changed for these in
years. The parsers are tested against real output.

How an interface is secured is from hostapd for an access point, via
C<hostapd_cli get_config>, and wpa_supplicant for a station, via
C<wpa_cli status>, both needing their control sockets, so being root.
Without those it is undef. hostapd does not tell WEP from an open
network, so WEP shows as C<none> here.

=head1 METHODS

=head2 collect

Returns a hash ref of C<radios>, C<interfaces>, C<stations>, and
C<seen>, unsorted, see
L<System::InvAndConf::Network::Inventory::Wireless>. Each is empty if
there are no radios. Dies if there are and C<iw dev> fails.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my %wireless = ( radios => [], interfaces => [], stations => [], seen => [] );

	my @radio_dirs = glob( System::InvAndConf::Util::root_path('/sys/class/ieee80211/*') );
	return \%wireless if !@radio_dirs;

	my $iw_dev = System::InvAndConf::Util::run_command( 'iw', 'dev' );
	die( 'iw dev failed, iw is needed for Wi-Fi' . "\n" ) if !defined($iw_dev);

	my $regulatory = parse_iw_reg( System::InvAndConf::Util::run_command( 'iw', 'reg', 'get' ) // '' );

	# iw dev groups interfaces by the radio's index, phy#N, which is not
	# always the N of its name.
	my %radio_by_index;
	foreach my $radio_dir ( sort @radio_dirs ) {
		my $name  = basename($radio_dir);
		my $index = System::InvAndConf::Util::read_text( $radio_dir . '/index' );
		my $info  = parse_iw_phy( System::InvAndConf::Util::run_command( 'iw', 'phy', $name, 'info' ) // '' );

		my $country = $regulatory->{global};
		if ( defined($index) && defined( $regulatory->{phys}{$index} ) ) {
			$country = $regulatory->{phys}{$index};
		}
		my $driver;
		my $driver_link = readlink( $radio_dir . '/device/driver' );
		if ( defined($driver_link) ) {
			$driver = basename($driver_link);
		}
		my $device;
		my $device_link = readlink( $radio_dir . '/device' );
		if ( defined($device_link) ) {
			$device = basename($device_link);
		}

		push(
			@{ $wireless{radios} },
			{
				name        => $name,
				config_name => undef,
				driver      => $driver,
				device      => $device,
				mac         => System::InvAndConf::Util::read_text( $radio_dir . '/macaddress' ),
				bands       => $info->{bands},
				standards   => $info->{standards},
				modes       => $info->{modes},
				country     => $country,
				disabled    => undef,
			}
		);
		if ( defined($index) ) {
			$radio_by_index{$index} = $name;
		}
	} ## end foreach my $radio_dir ( sort @radio_dirs )

	foreach my $found ( @{ parse_iw_dev($iw_dev) } ) {
		my $name = $found->{name};
		my $mode = $found->{mode};

		my $bridge;
		my $master_link = readlink( System::InvAndConf::Util::root_path( '/sys/class/net/' . $name . '/master' ) );
		if ( defined($master_link) ) {
			$bridge = basename($master_link);
		}

		my %interface = (
			name        => $name,
			radio       => $radio_by_index{ $found->{radio_index} },
			mode        => $mode,
			mac         => $found->{mac},
			ssid        => $found->{ssid},
			bssid       => undef,
			frequency   => $found->{frequency},
			channel     => $found->{channel},
			band        => System::InvAndConf::Network::Inventory::Wireless::frequency_band( $found->{frequency} ),
			width       => $found->{width},
			txpower     => $found->{txpower},
			auth        => undef,
			wpa         => undef,
			ciphers     => undef,
			hidden      => undef,
			bridge      => $bridge,
			connected   => undef,
			signal      => undef,
			tx_bitrate  => undef,
			config_name => undef,
			network     => undef,
		);
		if ( $mode eq 'ap' ) {
			$interface{bssid} = $found->{mac};
		}
		if ( $mode eq 'station' ) {
			my $link = parse_iw_link( System::InvAndConf::Util::run_command( 'iw', 'dev', $name, 'link' ) // '' );
			$interface{connected}  = $link->{connected};
			$interface{bssid}      = $link->{bssid};
			$interface{signal}     = $link->{signal};
			$interface{tx_bitrate} = $link->{tx_bitrate};
		}

		my $security = $class->interface_security( \%interface );
		if ( defined($security) ) {
			$interface{auth}    = $security->{auth};
			$interface{wpa}     = $security->{wpa};
			$interface{ciphers} = $security->{ciphers};
		}
		push( @{ $wireless{interfaces} }, \%interface );

		if ( $mode eq 'ap' || $mode eq 'mesh' || $mode eq 'ibss' ) {
			my $dump = System::InvAndConf::Util::run_command( 'iw', 'dev', $name, 'station', 'dump' );
			push( @{ $wireless{stations} }, @{ parse_station_dump( $dump // '' ) } );
		}
	} ## end foreach my $found ( @{ parse_iw_dev($iw_dev) } )

	if ( $opts{seen} ) {
		$wireless{seen} = seen_networks( $wireless{interfaces} );
	}

	return \%wireless;
} ## end sub collect

=head2 interface_security

Returns how an interface is secured, a hash ref of C<auth>, C<wpa>, and
C<ciphers>, see
L<System::InvAndConf::Network::Inventory::Wireless/security_from_suites>,
or undef if it is not known. An access point's is from
C<hostapd_cli get_config>, a station's from C<wpa_cli status> once it is
joined, and other modes have none. A backend for a distro with a better
source overrides this.

- interface :: The interface's hash ref, as in C<interfaces>.

    my $security = System::InvAndConf::Network::Inventory::Wireless::backends::Linux->interface_security(
        { name => 'wlan0', mode => 'ap' } );
    # { auth => 'psk,sae', wpa => '2,3', ciphers => 'ccmp' }

=cut

sub interface_security {
	my ( $class, $interface ) = @_;

	if ( $interface->{mode} eq 'ap' ) {
		my $output = System::InvAndConf::Util::run_command( 'hostapd_cli', '-i', $interface->{name}, 'get_config' );
		return undef if !defined($output);
		return hostapd_security( parse_key_values($output) );
	}
	if ( $interface->{mode} eq 'station' ) {
		my $output = System::InvAndConf::Util::run_command( 'wpa_cli', '-i', $interface->{name}, 'status' );
		return undef if !defined($output);
		my $status = parse_key_values($output);
		return undef if ( $status->{wpa_state} // '' ) ne 'COMPLETED';
		return System::InvAndConf::Network::Inventory::Wireless::security_from_suites( $status->{key_mgmt}, undef,
			$status->{pairwise_cipher} );
	}

	return undef;
} ## end sub interface_security

=head2 hostapd_security

Returns how an access point is secured from its hostapd config, as
C<hostapd_cli get_config> gives it, as for L</interface_security>.

- config :: Hash ref of the config, as from L</parse_key_values>, such
as C<{ wpa => 2, key_mgmt => 'WPA-PSK SAE', rsn_pairwise_cipher => 'CCMP' }>.

    hostapd_security( { ssid => 'Guest' } );    # { auth => 'none', wpa => undef, ciphers => undef }

=cut

sub hostapd_security {
	my ($config) = @_;

	my $wpa_bits = 0;
	if ( defined( $config->{wpa} ) && $config->{wpa} =~ /\A[0-9]+\z/ ) {
		$wpa_bits = $config->{wpa};
	}
	if ( $wpa_bits == 0 ) {
		return System::InvAndConf::Network::Inventory::Wireless::security_from_suites( undef, undef, undef );
	}

	my @versions;
	if ( $wpa_bits & 1 ) {
		push( @versions, 1 );
	}
	if ( $wpa_bits & 2 ) {
		push( @versions, 2 );
	}
	my $ciphers = join( ' ', $config->{rsn_pairwise_cipher} // '', $config->{wpa_pairwise_cipher} // '' );

	return System::InvAndConf::Network::Inventory::Wireless::security_from_suites( $config->{key_mgmt}, \@versions,
		$ciphers );
} ## end sub hostapd_security

=head2 seen_networks

Scans for the networks around, for C<seen>. A radio with a station
interface scans from it, via C<scan>, falling back to C<scan dump> if
that fails, as it does while wpa_supplicant is scanning. Other radios
only give what they last saw, via C<scan dump> on an access point,
mesh, or IBSS interface, as scanning takes the radio off its channel,
cutting off its clients while it does. Each BSSID is given once, from
where its signal was strongest. Returns an array ref of entries,
unsorted.

- interfaces :: Array ref of the interfaces, as in C<interfaces>.

    my $seen = seen_networks( $wireless{interfaces} );

=cut

sub seen_networks {
	my ($interfaces) = @_;

	my %own_bssids;
	my %scanner_of_radio;
	foreach my $interface ( sort { $a->{name} cmp $b->{name} } @{$interfaces} ) {
		my $mode  = $interface->{mode};
		my $radio = $interface->{radio} // $interface->{name};
		if ( $mode eq 'ap' ) {
			$own_bssids{ $interface->{mac} } = 1;
		}
		next if $mode ne 'station' && $mode ne 'ap' && $mode ne 'mesh' && $mode ne 'ibss';
		my $current = $scanner_of_radio{$radio};
		if ( !defined($current) || ( $mode eq 'station' && $current->{mode} ne 'station' ) ) {
			$scanner_of_radio{$radio} = $interface;
		}
	} ## end foreach my $interface ( sort { $a->{name} cmp $b...})

	my %seen;
	foreach my $radio ( sort keys(%scanner_of_radio) ) {
		my $name = $scanner_of_radio{$radio}{name};
		my $scan;
		if ( $scanner_of_radio{$radio}{mode} eq 'station' ) {
			$scan = System::InvAndConf::Util::run_command( 'iw', 'dev', $name, 'scan' );
		}
		if ( !defined($scan) ) {
			$scan = System::InvAndConf::Util::run_command( 'iw', 'dev', $name, 'scan', 'dump' );
		}
		foreach my $network ( @{ parse_scan( $scan // '' ) } ) {
			$network->{own} = 0;
			if ( $own_bssids{ $network->{bssid} } ) {
				$network->{own} = 1;
			}
			my $before = $seen{ $network->{bssid} };
			if ( !defined($before) || ( $network->{signal} // -1000 ) > ( $before->{signal} // -1000 ) ) {
				$seen{ $network->{bssid} } = $network;
			}
		} ## end foreach my $network ( @{ parse_scan( $scan // ''...)})
	} ## end foreach my $radio ( sort keys(%scanner_of_radio...))

	return [ values(%seen) ];
} ## end sub seen_networks

=head2 parse_iw_dev

Parses C<iw dev> into an array ref of interfaces, each a hash ref of
C<name>, C<radio_index>, the N of its C<phy#N>, C<mode>, C<mac>,
C<ssid>, C<frequency>, C<channel>, C<width>, and C<txpower>, those not
given undef. Interfaces with no netdev, such as a P2P device, are left
out.

    my $interfaces = parse_iw_dev("phy#0\n\tInterface wlan0\n\t\taddr 00:00:5e:00:53:01\n\t\ttype managed\n");
    # [ { name => 'wlan0', radio_index => 0, mode => 'station', mac => '00:00:5e:00:53:01', ssid => undef, ... } ]

=cut

sub parse_iw_dev {
	my ($text) = @_;

	my @interfaces;
	my $radio_index;
	my $current;
	foreach my $line ( split( /\n/, $text ) ) {
		if ( $line =~ /\Aphy#([0-9]+)/ ) {
			$radio_index = $1;
			$current     = undef;
			next;
		}
		if ( $line =~ /\A\s+Interface (\S+)\s*\z/ ) {
			$current = {
				name        => $1,
				radio_index => $radio_index,
				mode        => 'other',
				mac         => undef,
				ssid        => undef,
				frequency   => undef,
				channel     => undef,
				width       => undef,
				txpower     => undef,
			};
			push( @interfaces, $current );
			next;
		} ## end if ( $line =~ /\A\s+Interface (\S+)\s*\z/ )
		if ( $line =~ /\A\s+Unnamed\/non-netdev interface/ ) {
			$current = undef;
			next;
		}
		next if !defined($current);

		if ( $line =~ /\A\s+addr ([0-9a-fA-F:]{17})\s*\z/ ) {
			$current->{mac} = lc($1);
		} elsif ( $line =~ /\A\s+ssid (.*)\z/ ) {
			$current->{ssid} = System::InvAndConf::Network::Inventory::Wireless::unescape_ssid($1);
		} elsif ( $line =~ /\A\s+type (.+?)\s*\z/ ) {
			$current->{mode} = $MODES{$1} // 'other';
		} elsif ( $line =~ /\A\s+channel ([0-9]+) \(([0-9]+)(?:\.[0-9]+)? MHz\)(.*)\z/ ) {
			$current->{channel}   = $1 + 0;
			$current->{frequency} = $2 + 0;
			my $rest = $3;
			if ( $rest =~ /width: ([0-9.+]+) MHz/ ) {
				$current->{width} = $1;
			}
		} elsif ( $line =~ /\A\s+txpower (-?[0-9.]+) dBm/ ) {
			$current->{txpower} = $1 + 0;
		}
	} ## end foreach my $line ( split( /\n/, $text ) )

	return \@interfaces;
} ## end sub parse_iw_dev

=head2 parse_iw_phy

Parses C<iw phy NAME info> into a hash ref of C<bands>, C<standards>,
and C<modes>, comma separated, as described for radios, each undef if
none were found.

A band counts if it has a channel that is not disabled. Its legacy
standards come from the band, C<n> from its HT C<Capabilities>, C<ac>
from C<VHT Capabilities>, C<ax> from C<HE Iftypes>, and C<be> from C<EHT
Iftypes>.

    my $info = parse_iw_phy($output);
    # { bands => '2g,5g', standards => 'a,b,g,n,ac,ax', modes => 'ibss,station,ap,ap-vlan,monitor,mesh' }

=cut

sub parse_iw_phy {
	my ($text) = @_;

	my @modes;
	my %bands;
	my %standards;
	my $in_modes = 0;
	# what the band block being read has, until its frequencies say which
	# band it is
	my %block;
	my $block_band;

	my $end_block = sub {
		if ( defined($block_band) ) {
			$bands{$block_band} = 1;
			foreach my $legacy ( @{ $BAND_STANDARDS{$block_band} // [] } ) {
				$standards{$legacy} = 1;
			}
			foreach my $standard ( keys(%block) ) {
				$standards{$standard} = 1;
			}
		}
		%block      = ();
		$block_band = undef;
	}; ## end $end_block = sub

	foreach my $line ( split( /\n/, $text ) ) {
		if ($in_modes) {
			if ( $line =~ /\A\s+\* (.+?)\s*\z/ ) {
				push( @modes, $MODES{$1} // 'other' );
				next;
			}
			$in_modes = 0;
		}
		if ( $line =~ /\A\s+Supported interface modes:/ ) {
			$in_modes = 1;
			next;
		}
		if ( $line =~ /\A\tBand [0-9]+:/ ) {
			$end_block->();
			next;
		}
		# other blocks at the same depth end a band's
		if ( $line =~ /\A\t\S/ ) {
			$end_block->();
			next;
		}
		if ( $line =~ /\A\s+Capabilities: 0x/ ) {
			$block{n} = 1;
		} elsif ( $line =~ /\A\s+VHT Capabilities/ ) {
			$block{ac} = 1;
		} elsif ( $line =~ /\A\s+HE Iftypes:/ ) {
			$block{ax} = 1;
		} elsif ( $line =~ /\A\s+EHT Iftypes:/ ) {
			$block{be} = 1;
		} elsif ( $line =~ /\A\s+\* ([0-9]+)(?:\.[0-9]+)? MHz(.*)\z/ ) {
			my $frequency = $1;
			my $rest      = $2;
			next if $rest =~ /disabled/;
			$block_band //= System::InvAndConf::Network::Inventory::Wireless::frequency_band($frequency);
		}
	} ## end foreach my $line ( split( /\n/, $text ) )
	$end_block->();

	my %info      = ( bands => undef, standards => undef, modes => undef );
	my @band_list = grep { $bands{$_} } qw(s1g 2g 5g 6g 60g);
	if (@band_list) {
		$info{bands} = join( ',', @band_list );
	}
	my @standard_list = grep { $standards{$_} } @STANDARDS;
	if (@standard_list) {
		$info{standards} = join( ',', @standard_list );
	}
	if (@modes) {
		$info{modes} = join( ',', @modes );
	}

	return \%info;
} ## end sub parse_iw_phy

=head2 parse_iw_reg

Parses C<iw reg get> into a hash ref of C<global>, the global country,
and C<phys>, a hash ref of radio index to the country of a radio with
its own, as self managed ones have.

    my $regulatory = parse_iw_reg("global\ncountry US: DFS-FCC\n\nphy#1 (self-managed)\ncountry DE: DFS-ETSI\n");
    # { global => 'US', phys => { 1 => 'DE' } }

=cut

sub parse_iw_reg {
	my ($text) = @_;

	my %regulatory = ( global => undef, phys => {} );
	my $section;
	foreach my $line ( split( /\n/, $text ) ) {
		if ( $line =~ /\Aglobal\s*\z/ ) {
			$section = 'global';
		} elsif ( $line =~ /\Aphy#([0-9]+)/ ) {
			$section = $1;
		} elsif ( $line =~ /\Acountry ([0-9A-Z]{2}):/ && defined($section) ) {
			if ( $section eq 'global' ) {
				$regulatory{global} = $1;
			} else {
				$regulatory{phys}{$section} = $1;
			}
		}
	} ## end foreach my $line ( split( /\n/, $text ) )

	return \%regulatory;
} ## end sub parse_iw_reg

=head2 parse_iw_link

Parses C<iw dev NAME link> into a hash ref of C<connected>, 1 or 0,
C<bssid>, C<ssid>, C<frequency>, C<signal>, and C<tx_bitrate>, those
undef when it is not connected.

    my $link = parse_iw_link("Connected to 00:00:5e:00:53:01 (on wlan0)\n\tSSID: Home\n\tsignal: -48 dBm\n");
    # { connected => 1, bssid => '00:00:5e:00:53:01', ssid => 'Home', signal => -48, ... }

=cut

sub parse_iw_link {
	my ($text) = @_;

	my %link = (
		connected  => 0,
		bssid      => undef,
		ssid       => undef,
		frequency  => undef,
		signal     => undef,
		tx_bitrate => undef,
	);
	foreach my $line ( split( /\n/, $text ) ) {
		if ( $line =~ /\AConnected to ([0-9a-fA-F:]{17})/ ) {
			$link{connected} = 1;
			$link{bssid}     = lc($1);
		} elsif ( $line =~ /\A\s+SSID: (.*)\z/ ) {
			$link{ssid} = System::InvAndConf::Network::Inventory::Wireless::unescape_ssid($1);
		} elsif ( $line =~ /\A\s+freq: ([0-9]+)/ ) {
			$link{frequency} = $1 + 0;
		} elsif ( $line =~ /\A\s+signal: (-?[0-9]+)/ ) {
			$link{signal} = $1 + 0;
		} elsif ( $line =~ /\A\s+tx bitrate: ([0-9.]+) MBit\/s/ ) {
			$link{tx_bitrate} = $1 + 0;
		}
	} ## end foreach my $line ( split( /\n/, $text ) )

	return \%link;
} ## end sub parse_iw_link

=head2 parse_station_dump

Parses C<iw dev NAME station dump> into an array ref of stations, as
described for C<stations>.

    my $stations = parse_station_dump("Station 00:00:5e:00:53:02 (on wlan0)\n\tsignal:  \t-52 dBm\n");
    # [ { interface => 'wlan0', mac => '00:00:5e:00:53:02', signal => -52, tx_bitrate => undef, ... } ]

=cut

sub parse_station_dump {
	my ($text) = @_;

	my @stations;
	my $current;
	foreach my $line ( split( /\n/, $text ) ) {
		if ( $line =~ /\AStation ([0-9a-fA-F:]{17}) \(on (\S+)\)/ ) {
			$current = {
				interface      => $2,
				mac            => lc($1),
				signal         => undef,
				tx_bitrate     => undef,
				rx_bitrate     => undef,
				connected_time => undef,
				inactive_ms    => undef,
				authorized     => undef,
			};
			push( @stations, $current );
			next;
		} ## end if ( $line =~ /\AStation ([0-9a-fA-F:]{17}) \(on (\S+)\)/)
		next if !defined($current);

		if ( $line =~ /\A\s+signal:\s+(-?[0-9]+)/ ) {
			$current->{signal} = $1 + 0;
		} elsif ( $line =~ /\A\s+tx bitrate:\s+([0-9.]+) MBit\/s/ ) {
			$current->{tx_bitrate} = $1 + 0;
		} elsif ( $line =~ /\A\s+rx bitrate:\s+([0-9.]+) MBit\/s/ ) {
			$current->{rx_bitrate} = $1 + 0;
		} elsif ( $line =~ /\A\s+connected time:\s+([0-9]+) seconds/ ) {
			$current->{connected_time} = $1 + 0;
		} elsif ( $line =~ /\A\s+inactive time:\s+([0-9]+) ms/ ) {
			$current->{inactive_ms} = $1 + 0;
		} elsif ( $line =~ /\A\s+authorized:\s+(yes|no)/ ) {
			$current->{authorized} = 0;
			if ( $1 eq 'yes' ) {
				$current->{authorized} = 1;
			}
		}
	} ## end foreach my $line ( split( /\n/, $text ) )

	return \@stations;
} ## end sub parse_station_dump

=head2 parse_scan

Parses C<iw dev NAME scan>, or C<scan dump>, into an array ref of
networks, as described for C<seen>, less C<own>.

How each is secured is from its RSN and WPA elements, an RSN element
giving WPA2, or WPA3 for SAE, OWE, and Suite B, and a WPA one WPA1. One
with neither but C<Privacy> in its capability is WEP, and one without
that is open.

    my $networks = parse_scan($output);
    # [ { bssid => '00:00:5e:00:53:01', ssid => 'Home', hidden => 0, frequency => 2437, channel => 6,
    #     band => '2g', signal => -40, auth => 'psk', wpa => '2', ciphers => 'ccmp', interface => 'wlan0',
    #     associated => 1 } ]

=cut

sub parse_scan {
	my ($text) = @_;

	my @networks;
	my $current;
	# which element, RSN or WPA, the indented lines are of
	my $element;

	my $finish = sub {
		return if !defined($current);
		my $suites  = delete( $current->{suites} );
		my $privacy = delete( $current->{privacy} );
		my $security;
		if ( defined( $suites->{RSN} ) || defined( $suites->{WPA} ) ) {
			my @versions;
			my @key_mgmt;
			my @ciphers;
			foreach my $kind (qw(WPA RSN)) {
				next if !defined( $suites->{$kind} );
				if ( $kind eq 'WPA' ) {
					push( @versions, 1 );
				} else {
					push( @versions, 2 );
				}
				push( @key_mgmt, $suites->{$kind}{auth}    // '' );
				push( @ciphers,  $suites->{$kind}{ciphers} // '' );
			} ## end foreach my $kind (qw(WPA RSN))
			$security
				= System::InvAndConf::Network::Inventory::Wireless::security_from_suites( join( ' ', @key_mgmt ),
					\@versions, join( ' ', @ciphers ) );
		} elsif ($privacy) {
			$security = { auth => 'wep', wpa => undef, ciphers => 'wep' };
		} else {
			$security
				= System::InvAndConf::Network::Inventory::Wireless::security_from_suites( undef, undef, undef );
		}
		$current->{auth}    = $security->{auth};
		$current->{wpa}     = $security->{wpa};
		$current->{ciphers} = $security->{ciphers};
		$current->{hidden}  = 0;
		if ( !defined( $current->{ssid} ) ) {
			$current->{hidden} = 1;
		}
		$current->{band}
			= System::InvAndConf::Network::Inventory::Wireless::frequency_band( $current->{frequency} );
		$current->{channel}
			= System::InvAndConf::Network::Inventory::Wireless::frequency_channel( $current->{frequency} );
		push( @networks, $current );
		$current = undef;
	}; ## end $finish = sub

	foreach my $line ( split( /\n/, $text ) ) {
		if ( $line =~ /\ABSS ([0-9a-fA-F:]{17})\s*\(on (\S+)\)(.*)\z/ ) {
			$finish->();
			my $status = $3;
			$current = {
				bssid      => lc($1),
				ssid       => undef,
				hidden     => 0,
				frequency  => undef,
				channel    => undef,
				band       => undef,
				signal     => undef,
				interface  => $2,
				associated => 0,
				suites     => {},
				privacy    => 0,
			};
			if ( $status =~ /-- (?:associated|joined)/ ) {
				$current->{associated} = 1;
			}
			$element = undef;
			next;
		} ## end if ( $line =~ /\ABSS ([0-9a-fA-F:]{17})\s*\(on (\S+)\)(.*)\z/)
		next if !defined($current);

		# a line one tab in starts a new field, ending any element
		if ( $line =~ /\A\t(?!\t)/ ) {
			$element = undef;
		}
		if ( $line =~ /\A\t(RSN|WPA):/ ) {
			$element = $1;
			$current->{suites}{$element} = {};
		}
		if ( defined($element) ) {
			if ( $line =~ /\* Pairwise ciphers: (.+?)\s*\z/ ) {
				$current->{suites}{$element}{ciphers} = $1;
			} elsif ( $line =~ /\* Authentication suites: (.+?)\s*\z/ ) {
				$current->{suites}{$element}{auth} = $1;
			}
			next;
		}

		if ( $line =~ /\A\tfreq: ([0-9]+)/ ) {
			$current->{frequency} = $1 + 0;
		} elsif ( $line =~ /\A\tsignal: (-?[0-9]+)/ ) {
			$current->{signal} = $1 + 0;
		} elsif ( $line =~ /\A\tSSID: (.*)\z/ && !defined( $current->{ssid} ) ) {
			$current->{ssid} = System::InvAndConf::Network::Inventory::Wireless::unescape_ssid($1);
		} elsif ( $line =~ /\A\tcapability: (.*)\z/ ) {
			if ( $1 =~ /\bPrivacy\b/ ) {
				$current->{privacy} = 1;
			}
		}
	} ## end foreach my $line ( split( /\n/, $text ) )
	$finish->();

	return \@networks;
} ## end sub parse_scan

=head2 parse_key_values

Parses the C<key=value> lines hostapd_cli and wpa_cli print into a hash
ref. Lines without a C<=> are skipped.

    parse_key_values("wpa=2\nkey_mgmt=WPA-PSK\n");    # { wpa => 2, key_mgmt => 'WPA-PSK' }

=cut

sub parse_key_values {
	my ($text) = @_;

	my %values;
	foreach my $line ( split( /\n/, $text ) ) {
		next if $line !~ /\A([^=\s]+)=(.*)\z/;
		$values{$1} = $2;
	}

	return \%values;
} ## end sub parse_key_values

1;
