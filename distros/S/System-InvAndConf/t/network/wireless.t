#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp               qw(tempdir);
use File::Path               qw(make_path);
use File::Slurp              qw(read_file write_file);
use JSON                     qw();
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Util;
use System::InvAndConf::Network::Inventory::Wireless;
use System::InvAndConf::Network::Inventory::Wireless::backends::Linux;
use System::InvAndConf::Network::Inventory::Wireless::backends::Linux::OpenWrt;

my $W = 'System::InvAndConf::Network::Inventory::Wireless';
my $L = 'System::InvAndConf::Network::Inventory::Wireless::backends::Linux';
my $O = 'System::InvAndConf::Network::Inventory::Wireless::backends::Linux::OpenWrt';

my $fixture = sub {
	return scalar( read_file( 't/data/' . $_[0] ) );
};

is( $W->backend( os => 'linux', family => 'debian' ),  $L, 'Linux backend on Debian' );
is( $W->backend( os => 'linux', family => 'openwrt' ), $O, 'OpenWrt backend on OpenWrt' );
is( $W->collect( os => 'freebsd' ), undef, 'nothing on FreeBSD yet' );

# frequencies
{
	my %channels = ( 2412 => 6 - 5, 2437 => 6, 2484 => 14, 5180 => 36, 5825 => 165, 5935 => 2, 5955 => 1, 60480 => 2 );
	foreach my $frequency ( sort { $a <=> $b } keys(%channels) ) {
		is( $W->can('frequency_channel')->($frequency), $channels{$frequency}, $frequency . ' MHz channel' );
	}
	is( $W->can('frequency_band')->('2437.0'), '2g',  '2.4 GHz' );
	is( $W->can('frequency_band')->(5180),     '5g',  '5 GHz' );
	is( $W->can('frequency_band')->(6115),     '6g',  '6 GHz' );
	is( $W->can('frequency_band')->(927),      's1g', 'sub 1 GHz' );
	is( $W->can('frequency_band')->(20),       undef, 'not a band' );
	is( $W->can('frequency_band')->(undef),    undef, 'undef' );
}

# SSIDs
{
	my $unescape = $W->can('unescape_ssid');
	is( $unescape->('TestNet'),      'TestNet',   'plain' );
	is( $unescape->('caf\xc3\xa9'),  "caf\x{e9}", 'UTF-8' );
	is( $unescape->('\x20lead'),     ' lead',     'escaped space' );
	is( $unescape->('a\x5cb'),       'a\\b',      'escaped backslash' );
	is( $unescape->('bad\xff'),      "bad\xff",   'not UTF-8 kept as bytes' );
	is( $unescape->(''),             undef,       'empty is hidden' );
	is( $unescape->('\x00\x00\x00'), undef,       'NULs are hidden' );
	is( $unescape->(undef),          undef,       'undef' );
}

# security, from the names hostapd, wpa_supplicant, and iw use
{
	my $security = $W->can('security_from_suites');
	my @cases    = (
		[ [ 'WPA-PSK WPA-PSK-SHA256 SAE', [2], 'CCMP' ],      'psk,sae', '2,3', 'ccmp', 'hostapd mixed WPA2 and WPA3' ],
		[ [ 'SAE',                        [2], 'CCMP' ],      'sae',     '3',   'ccmp', 'hostapd WPA3 only' ],
		[ [ 'WPA-PSK',              [ 1, 2 ],  'CCMP TKIP' ], 'psk',     '1,2', 'ccmp,tkip', 'hostapd WPA1 and WPA2' ],
		[ [ 'WPA-EAP',              [2],       'CCMP' ],      'eap',     '2',   'ccmp',      'hostapd enterprise' ],
		[ [ 'OWE',                  [2],       'CCMP' ],      'owe',     '3',   'ccmp',      'hostapd OWE' ],
		[ [ 'WPA2-PSK',             undef,     'CCMP' ],      'psk',     '2',   'ccmp',      'wpa_cli WPA2' ],
		[ [ 'WPA-PSK',              undef,     'TKIP' ],      'psk',     '1',   'tkip',      'wpa_cli WPA1' ],
		[ [ 'SAE',                  undef,     'CCMP' ],      'sae',     '3',   'ccmp',      'wpa_cli SAE' ],
		[ [ 'FT-SAE',               undef,     'CCMP' ],      'sae',     '3',   'ccmp',      'wpa_cli FT SAE' ],
		[ [ 'WPA2/IEEE 802.1X/EAP', undef,     'CCMP' ],      'eap',     '2',   'ccmp',      'wpa_cli enterprise' ],
		[ [ 'WPA2-EAP-SUITE-B-192', undef,     'GCMP-256' ],  'eap',     '3',   'gcmp-256',  'wpa_cli Suite B' ],
		[ [ 'PSK PSK/SHA-256 SAE',  [2],       'CCMP' ],      'psk,sae', '2,3', 'ccmp',      'iw RSN mixed' ],
		[ [ 'IEEE 802.1X',          [2],       'CCMP' ],      'eap',     '2',   'ccmp',      'iw RSN enterprise' ],
		[ [ 'NONE',                 undef,     undef ],       'none',    undef, undef,       'open' ],
		[ [ undef,                  undef,     undef ],       'none',    undef, undef,       'nothing is open' ],
	);
	foreach my $case (@cases) {
		my ( $args, $auth, $wpa, $ciphers, $name ) = @{$case};
		is_deeply( $security->( @{$args} ), { auth => $auth, wpa => $wpa, ciphers => $ciphers }, $name );
	}
}

# iw dev, from OpenWrt on mac80211_hwsim, two access points on phy0, a
# station on phy1, and a 5 GHz access point on phy2
{
	my $interfaces = $L->can('parse_iw_dev')->( $fixture->('iw-dev.txt') );
	is_deeply(
		[
			map { join( ' ', $_->{name}, $_->{radio_index}, $_->{mode}, $_->{ssid}, $_->{channel}, $_->{width} ) }
				@{$interfaces}
		],
		[
			'phy2-ap0 2 ap Lab5 36 80',
			'phy1-sta0 1 station TestNet 6 20',
			'phy0-ap1 0 ap Guest 6 20',
			'phy0-ap0 0 ap TestNet 6 20'
		],
		'iw dev interfaces'
	);
	is_deeply(
		$interfaces->[0],
		{
			name        => 'phy2-ap0',
			radio_index => 2,
			mode        => 'ap',
			mac         => '02:00:00:00:02:00',
			ssid        => 'Lab5',
			frequency   => 5180,
			channel     => 36,
			width       => '80',
			txpower     => 23,
		},
		'iw dev fields'
	);
	my $down
		= $L->can('parse_iw_dev')
		->(
		"phy#0\n\tUnnamed/non-netdev interface\n\t\twdev 0x2\n\t\taddr 00:00:5e:00:53:02\n\t\ttype P2P-device\n\tInterface wlan0\n\t\tifindex 3\n\t\taddr 00:00:5E:00:53:01\n\t\ttype managed\n"
		);
	is_deeply(
		$down,
		[
			{
				name        => 'wlan0',
				radio_index => 0,
				mode        => 'station',
				mac         => '00:00:5e:00:53:01',
				ssid        => undef,
				frequency   => undef,
				channel     => undef,
				width       => undef,
				txpower     => undef,
			}
		],
		'a down station, the P2P device left out'
	);
}

# iw phy
{
	is_deeply(
		$L->can('parse_iw_phy')->( $fixture->('iw-phy-hwsim.txt') ),
		{
			bands     => 's1g,2g,5g,6g',
			standards => 'a,b,g,n,ac,ah,ax,be',
			modes     => 'ibss,station,ap,ap-vlan,monitor,mesh,p2p-client,p2p-go,p2p-device,ocb,nan',
		},
		'hwsim, which has it all'
	);
	my $older = join( "\n",
		'Wiphy phy0',
		"\tSupported interface modes:",
		"\t\t * IBSS",
		"\t\t * managed",
		"\t\t * AP",
		"\t\t * monitor",
		"\tBand 1:",
		"\t\tCapabilities: 0x11ce",
		"\t\t\tHT20/HT40",
		"\t\tFrequencies:",
		"\t\t\t* 2412 MHz [1] (20.0 dBm)",
		"\t\t\t* 2484 MHz [14] (disabled)",
		"\tBand 2:",
		"\t\tFrequencies:",
		"\t\t\t* 5180 MHz [36] (disabled)",
		"\tvalid interface combinations:",
		"\t\t * #{ managed } <= 1, total <= 1, #channels <= 1",
		'' );
	is_deeply(
		$L->can('parse_iw_phy')->($older),
		{ bands => '2g', standards => 'b,g,n', modes => 'ibss,station,ap,monitor' },
		'a 802.11n radio, its 5 GHz band all disabled'
	);
	is_deeply(
		$L->can('parse_iw_phy')->(''),
		{ bands => undef, standards => undef, modes => undef },
		'nothing from iw'
	);
}

# iw reg get
{
	is_deeply( $L->can('parse_iw_reg')->( $fixture->('iw-reg.txt') ), { global => 'US', phys => {} },
		'global country' );
	is_deeply(
		$L->can('parse_iw_reg')
			->("global\ncountry 00: DFS-UNSET\n\t(2402 - 2472 @ 40)\n\nphy#1 (self-managed)\ncountry DE: DFS-ETSI\n"),
		{ global => '00', phys => { 1 => 'DE' } },
		'a self managed radio'
	);
}

# iw link
{
	is_deeply(
		$L->can('parse_iw_link')->( $fixture->('iw-link.txt') ),
		{
			connected  => 1,
			bssid      => '02:00:00:00:00:00',
			ssid       => 'TestNet',
			frequency  =>  2437,
			signal     => -20,
			tx_bitrate =>  6,
		},
		'joined'
	);
	is_deeply(
		$L->can('parse_iw_link')->("Not connected.\n"),
		{ connected => 0, bssid => undef, ssid => undef, frequency => undef, signal => undef, tx_bitrate => undef },
		'not joined'
	);
}

# station dump
{
	is_deeply(
		$L->can('parse_station_dump')->( $fixture->('iw-station-dump.txt') ),
		[
			{
				interface      => 'phy0-ap0',
				mac            => '02:00:00:00:01:00',
				signal         => -20,
				tx_bitrate     => 1,
				rx_bitrate     => 13,
				connected_time => 38,
				inactive_ms    => 4140,
				authorized     => 1,
			}
		],
		'a client'
	);
	is_deeply( $L->can('parse_station_dump')->(''), [], 'no clients' );
}

# scan
{
	my $networks = $L->can('parse_scan')->( $fixture->('iw-scan.txt') );
	is_deeply(
		$networks,
		[
			{
				bssid      => '02:00:00:00:00:00',
				ssid       => 'TestNet',
				hidden     => 0,
				frequency  => 2437,
				channel    => 6,
				band       => '2g',
				signal     => -20,
				interface  => 'phy1-sta0',
				associated => 1,
				auth       => 'psk,sae',
				wpa        => '2,3',
				ciphers    => 'ccmp',
			},
			{
				bssid      => '42:00:00:00:00:00',
				ssid       => undef,
				hidden     => 1,
				frequency  => 2437,
				channel    => 6,
				band       => '2g',
				signal     => -20,
				interface  => 'phy1-sta0',
				associated => 0,
				auth       => 'none',
				wpa        => undef,
				ciphers    => undef,
			},
			{
				bssid      => '02:00:00:00:02:00',
				ssid       => 'Lab5',
				hidden     => 0,
				frequency  => 5180,
				channel    => 36,
				band       => '5g',
				signal     => -27,
				interface  => 'phy1-sta0',
				associated => 0,
				auth       => 'psk',
				wpa        => '2',
				ciphers    => 'ccmp',
			},
		],
		'joined, hidden and open, and WPA2'
	);

	my $old = join( "\n",
		'BSS 00:00:5e:00:53:10(on wlan0)',
		"\tfreq: 2412",
		"\tcapability: ESS Privacy ShortSlotTime (0x0411)",
		"\tsignal: -71.00 dBm",
		"\tSSID: \\x20old\\x20",
		"\tWPA:\t * Version: 1",
		"\t\t * Group cipher: TKIP",
		"\t\t * Pairwise ciphers: TKIP",
		"\t\t * Authentication suites: PSK",
		"\tRSN:\t * Version: 1",
		"\t\t * Group cipher: TKIP",
		"\t\t * Pairwise ciphers: CCMP TKIP",
		"\t\t * Authentication suites: PSK",
		'BSS 00:00:5e:00:53:11(on wlan0)',
		"\tfreq: 2462",
		"\tcapability: ESS Privacy (0x0011)",
		"\tsignal: -80.00 dBm",
		"\tSSID: wep",
		'BSS 00:00:5e:00:53:12(on wlan0)',
		"\tfreq: 5955",
		"\tcapability: ESS (0x0001)",
		"\tsignal: -60.00 dBm",
		"\tSSID: corp",
		"\tRSN:\t * Version: 1",
		"\t\t * Group cipher: GCMP-256",
		"\t\t * Pairwise ciphers: GCMP-256",
		"\t\t * Authentication suites: IEEE 802.1X/SUITE-B-192",
		'',
	);
	is_deeply(
		[
			map {
				join( ' ',
					$_->{ssid}, $_->{band}, $_->{channel}, $_->{auth},
					$_->{wpa}     // '-',
					$_->{ciphers} // '-' )
			} @{ $L->can('parse_scan')->($old) }
		],
		[ ' old  2g 1 psk 1,2 tkip,ccmp', 'wep 2g 11 wep - wep', 'corp 6g 1 eap 3 gcmp-256' ],
		'WPA1 and WPA2, WEP, and WPA3 enterprise on 6 GHz'
	);
	is_deeply( $L->can('parse_scan')->(''), [], 'nothing seen' );
}

# hostapd and wpa_supplicant
{
	is_deeply(
		$L->can('hostapd_security')->( $L->can('parse_key_values')->( $fixture->('hostapd-get-config.txt') ) ),
		{ auth => 'psk,sae', wpa => '2,3', ciphers => 'ccmp' },
		'hostapd mixed mode'
	);
	is_deeply(
		$L->can('hostapd_security')->( { bssid => '42:00:00:00:00:00', ssid => 'Guest' } ),
		{ auth => 'none', wpa => undef, ciphers => undef },
		'hostapd open'
	);

	no warnings 'redefine';
	my %commands = (
		'hostapd_cli -i phy0-ap0 get_config' => $fixture->('hostapd-get-config.txt'),
		'wpa_cli -i phy1-sta0 status'        => $fixture->('wpa-cli-status.txt'),
		'wpa_cli -i wlan1 status'            => "wpa_state=SCANNING\naddress=00:00:5e:00:53:01\n",
	);
	local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands );
	is_deeply(
		$L->interface_security( { name => 'phy1-sta0', mode => 'station' } ),
		{ auth => 'psk', wpa => '2', ciphers => 'ccmp' },
		'wpa_supplicant joined'
	);
	is( $L->interface_security( { name => 'wlan1',    mode => 'station' } ), undef, 'wpa_supplicant not joined' );
	is( $L->interface_security( { name => 'phy9-ap0', mode => 'ap' } ),      undef, 'no hostapd' );
	is( $L->interface_security( { name => 'mon0',     mode => 'monitor' } ), undef, 'a monitor has none' );
}

# a fake sysfs of the three hwsim radios
my $make_root = sub {
	my $root = tempdir( CLEANUP => 1 );
	foreach my $index ( 0 .. 2 ) {
		my $device = $root . '/sys/devices/virtual/mac80211_hwsim/hwsim' . $index;
		my $radio  = $device . '/ieee80211/phy' . $index;
		make_path( $radio, $root . '/sys/class/ieee80211', $root . '/sys/bus/platform/drivers/mac80211_hwsim' );
		write_file( $radio . '/index',      $index . "\n" );
		write_file( $radio . '/macaddress', '02:00:00:00:0' . $index . ":00\n" );
		symlink( $device,                                            $radio . '/device' );
		symlink( $root . '/sys/bus/platform/drivers/mac80211_hwsim', $device . '/driver' );
		symlink( $radio,                                             $root . '/sys/class/ieee80211/phy' . $index );
	} ## end foreach my $index ( 0 .. 2 )
	make_path( $root . '/sys/devices/virtual/net/br-lan' );
	foreach my $port (qw(phy0-ap0 phy0-ap1 phy2-ap0)) {
		make_path( $root . '/sys/class/net/' . $port );
		symlink( $root . '/sys/devices/virtual/net/br-lan', $root . '/sys/class/net/' . $port . '/master' );
	}
	return $root;
}; ## end $make_root = sub
my %iw_commands = (
	'iw dev'                             => $fixture->('iw-dev.txt'),
	'iw reg get'                         => $fixture->('iw-reg.txt'),
	'iw phy phy0 info'                   => $fixture->('iw-phy-hwsim.txt'),
	'iw phy phy1 info'                   => $fixture->('iw-phy-hwsim.txt'),
	'iw phy phy2 info'                   => $fixture->('iw-phy-hwsim.txt'),
	'iw dev phy1-sta0 link'              => $fixture->('iw-link.txt'),
	'iw dev phy0-ap0 station dump'       => $fixture->('iw-station-dump.txt'),
	'iw dev phy0-ap1 station dump'       => '',
	'iw dev phy2-ap0 station dump'       => '',
	'iw dev phy1-sta0 scan'              => $fixture->('iw-scan.txt'),
	'hostapd_cli -i phy0-ap0 get_config' => $fixture->('hostapd-get-config.txt'),
	'hostapd_cli -i phy0-ap1 get_config' => "bssid=42:00:00:00:00:00\nssid=Guest\n",
	'wpa_cli -i phy1-sta0 status'        => $fixture->('wpa-cli-status.txt'),
);

# Linux, the whole of it
{
	no warnings 'redefine';
	my $root = $make_root->();
	my @ran;
	local *System::InvAndConf::Util::root_path          = sub { return $root . $_[0] };
	local *System::InvAndConf::Util::run_command_status = fake_commands( \%iw_commands, ran => \@ran );

	my $wireless = $W->collect( os => 'linux', family => 'debian' );
	is_deeply(
		$wireless->{radios}[0],
		{
			name        => 'phy0',
			config_name => undef,
			driver      => 'mac80211_hwsim',
			device      => 'hwsim0',
			mac         => '02:00:00:00:00:00',
			bands       => 's1g,2g,5g,6g',
			standards   => 'a,b,g,n,ac,ah,ax,be',
			modes       => 'ibss,station,ap,ap-vlan,monitor,mesh,p2p-client,p2p-go,p2p-device,ocb,nan',
			country     => 'US',
			disabled    => undef,
		},
		'a radio'
	);
	is( scalar( @{ $wireless->{radios} } ), 3, 'three radios' );
	is_deeply(
		[ map { $_->{name} } @{ $wireless->{interfaces} } ],
		[qw(phy0-ap0 phy0-ap1 phy1-sta0 phy2-ap0)],
		'interfaces sorted'
	);
	is_deeply(
		$wireless->{interfaces}[0],
		{
			name        => 'phy0-ap0',
			radio       => 'phy0',
			mode        => 'ap',
			mac         => '02:00:00:00:00:00',
			ssid        => 'TestNet',
			bssid       => '02:00:00:00:00:00',
			frequency   => 2437,
			channel     => 6,
			band        => '2g',
			width       => '20',
			txpower     => 30,
			auth        => 'psk,sae',
			wpa         => '2,3',
			ciphers     => 'ccmp',
			hidden      => undef,
			bridge      => 'br-lan',
			connected   => undef,
			signal      => undef,
			tx_bitrate  => undef,
			config_name => undef,
			network     => undef,
		},
		'an access point'
	);
	my ($station) = grep { $_->{name} eq 'phy1-sta0' } @{ $wireless->{interfaces} };
	is_deeply(
		[ @{$station}{qw(radio mode bssid connected signal tx_bitrate auth wpa bridge)} ],
		[ 'phy1', 'station', '02:00:00:00:00:00', 1, -20, 6, 'psk', '2', undef ],
		'a station'
	);
	my ($phy2) = grep { $_->{name} eq 'phy2-ap0' } @{ $wireless->{interfaces} };
	is( $phy2->{auth}, undef, 'no hostapd_cli answer, so not known' );
	is_deeply( [ map { $_->{mac} } @{ $wireless->{stations} } ], ['02:00:00:00:01:00'], 'the station is a client' );
	is( $wireless->{seen}, undef, 'what is around not known unless asked' );
	ok( !grep( { /scan/ } @ran ), 'no scan unless asked' );

	@ran      = ();
	$wireless = $W->collect( os => 'linux', family => 'debian', seen => 1 );
	is_deeply(
		[ sort grep { /scan/ } @ran ],
		[ 'iw dev phy0-ap0 scan dump', 'iw dev phy1-sta0 scan', 'iw dev phy2-ap0 scan dump' ],
		'the station scans, the access points only give what they last saw'
	);
	is_deeply(
		[ map { join( ' ', $_->{bssid}, $_->{own}, $_->{associated} ) } @{ $wireless->{seen} } ],
		[ '02:00:00:00:00:00 1 1', '02:00:00:00:02:00 1 0', '42:00:00:00:00:00 1 0' ],
		'seen, sorted, the host\'s own marked'
	);

	%iw_commands = (
		%iw_commands,
		'iw dev phy0-ap0 scan dump' => "BSS 02:00:00:00:02:00(on phy0-ap0)\n\tfreq: 5180\n\tsignal: -10.00 dBm\n"
	);
	$wireless = $W->collect( os => 'linux', family => 'debian', seen => 1 );
	my ($lab5) = grep { $_->{bssid} eq '02:00:00:00:02:00' } @{ $wireless->{seen} };
	is_deeply( [ @{$lab5}{qw(interface signal)} ], [ 'phy0-ap0', -10 ], 'a BSSID seen twice, the strongest kept' );
	delete( $iw_commands{'iw dev phy0-ap0 scan dump'} );

	local $iw_commands{'iw dev'} = undef;
	eval { $W->collect( os => 'linux', family => 'debian' ) };
	like( $EVAL_ERROR, qr/iw is needed/, 'radios but no iw dies' );
}

# no radios
{
	no warnings 'redefine';
	my $root = tempdir( CLEANUP => 1 );
	local *System::InvAndConf::Util::root_path   = sub { return $root . $_[0] };
	local *System::InvAndConf::Util::run_command = sub { die('nothing should be run') };
	is_deeply(
		$W->collect( os => 'linux', family => 'debian', seen => 1 ),
		{ radios => [], interfaces => [], stations => [], seen => [] },
		'no radios, empty lists'
	);
}

# OpenWrt
{
	my $status = $O->can('parse_wireless_status')->( $fixture->('ubus-wireless-status.json') );
	is_deeply(
		$status,
		{
			radios     => { radio0 => { disabled => 0 }, radio1 => { disabled => 0 }, radio2 => { disabled => 0 } },
			interfaces => {
				'phy0-ap0'  => { config_name => 'default_radio0', network => 'lan',  hidden => 0 },
				'phy0-ap1'  => { config_name => 'guest',          network => 'lan',  hidden => 1 },
				'phy1-sta0' => { config_name => 'default_radio1', network => 'wwan', hidden => 0 },
				'phy2-ap0'  => { config_name => 'default_radio2', network => 'lan',  hidden => 0 },
			},
		},
		'network.wireless status'
	);
	unlike( JSON->new->canonical(1)->encode($status), qr/secret/, 'no keys kept' );
	is( $O->can('parse_wireless_status')->(undef),  undef, 'no ubus' );
	is( $O->can('parse_wireless_status')->('[]'),   undef, 'not an object' );
	is( $O->can('parse_wireless_status')->('nope'), undef, 'not JSON' );

	my $info = JSON->new->decode( $fixture->('ubus-iwinfo-info.json') );
	is_deeply(
		$O->can('iwinfo_security')->( $info->{encryption} ),
		{ auth => 'psk,sae', wpa => '2,3', ciphers => 'ccmp' },
		'iwinfo mixed mode'
	);
	is_deeply(
		$O->can('iwinfo_security')->( { enabled => JSON::false } ),
		{ auth => 'none', wpa => undef, ciphers => undef },
		'iwinfo open'
	);
	is_deeply(
		$O->can('iwinfo_security')
			->( { enabled => JSON::true, wpa => [2], authentication => ['802.1x'], ciphers => ['ccmp'] } ),
		{ auth => 'eap', wpa => '2', ciphers => 'ccmp' },
		'iwinfo enterprise'
	);
	is_deeply(
		$O->can('iwinfo_security')->( { enabled => JSON::true, wep => ['open'], ciphers => ['wep-40'] } ),
		{ auth => 'wep', wpa => undef, ciphers => 'wep-40' },
		'iwinfo WEP'
	);

	no warnings 'redefine';
	my $root = $make_root->();
	my %ubus = (
		'ubus call network.wireless status'            => $fixture->('ubus-wireless-status.json'),
		'ubus call iwinfo info {"device":"radio0"}'    => '{"phy":"phy0"}',
		'ubus call iwinfo info {"device":"radio1"}'    => '{"phy":"phy1"}',
		'ubus call iwinfo info {"device":"radio2"}'    => '{"phy":"phy2"}',
		'ubus call iwinfo info {"device":"phy0-ap0"}'  => $fixture->('ubus-iwinfo-info.json'),
		'ubus call iwinfo info {"device":"phy0-ap1"}'  => '{"phy":"phy0","encryption":{"enabled":false}}',
		'ubus call iwinfo info {"device":"phy1-sta0"}' =>
			'{"phy":"phy1","encryption":{"enabled":true,"wpa":[2],"authentication":["psk"],"ciphers":["ccmp"]}}',
	);
	my @ran;
	local *System::InvAndConf::Util::root_path   = sub { return $root . $_[0] };
	local *System::InvAndConf::Util::run_command = sub {
		my $command = join( ' ', @_ );
		push( @ran, $command );
		return $ubus{$command} // $iw_commands{$command};
	};
	my $wireless = $W->collect( os => 'linux', family => 'openwrt' );
	is_deeply(
		[ map { join( ' ', $_->{name}, $_->{config_name}, $_->{disabled} ) } @{ $wireless->{radios} } ],
		[ 'phy0 radio0 0', 'phy1 radio1 0', 'phy2 radio2 0' ],
		'radios named as in the config'
	);
	is_deeply(
		[
			map {
				join( ' ', $_->{name}, $_->{config_name}, $_->{network}, $_->{hidden} // '-', $_->{auth} // '-' )
			} @{ $wireless->{interfaces} }
		],
		[
			'phy0-ap0 default_radio0 lan 0 psk,sae',
			'phy0-ap1 guest lan 1 none',
			'phy1-sta0 default_radio1 wwan - psk',
			'phy2-ap0 default_radio2 lan 0 -',
		],
		'interfaces with their config, hidden only for access points, phy2-ap0 with no iwinfo or hostapd_cli'
	);
	ok( grep( { $_ eq 'hostapd_cli -i phy2-ap0 get_config' } @ran ), 'falls back to hostapd_cli without iwinfo' );
	unlike( JSON->new->canonical(1)->encode($wireless), qr/secret/, 'no keys in the report' );

	local $ubus{'ubus call network.wireless status'} = undef;
	$wireless = $W->collect( os => 'linux', family => 'openwrt' );
	is( $wireless->{radios}[0]{config_name},    undef, 'no network.wireless, no config names' );
	is( scalar( @{ $wireless->{interfaces} } ), 4,     'but still the interfaces' );
}

done_testing;
