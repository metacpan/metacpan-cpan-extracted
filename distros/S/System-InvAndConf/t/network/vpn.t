#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use System::InvAndConf::Util;
use System::InvAndConf::Network::Inventory::VPN;

my $V = 'System::InvAndConf::Network::Inventory::VPN';

my $root  = tempdir( CLEANUP => 1 );
my $write = sub {
	my ( $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};
local $System::InvAndConf::Util::ROOT = $root;

my $private = 'cGFzc3dvcmQtbm90LWEtcmVhbC1rZXktYXQtYWxsAAA=';
my $psk     = 'cHJlc2hhcmVkLW5vdC1yZWFsLWVpdGhlci0xMjM0NTY=';

# a WireGuard server with two peers, one roaming in, and a client
$write->( '/etc/wireguard/wg0.conf', <<"EOF" );
[Interface]
PrivateKey = $private
ListenPort = 51820
Address = 10.0.0.1/24

[Peer]
# laptop
PublicKey = bGFwdG9wLXB1YmxpYy1rZXktZXhhbXBsZS0xMjM0NTY=
PresharedKey = $psk
AllowedIPs = 10.0.0.2/32, 10.0.10.0/24

[Peer]
PublicKey = c2l0ZS1wdWJsaWMta2V5LWV4YW1wbGUtMTIzNDU2Nzg=
Endpoint = 198.51.100.10:51820
AllowedIPs = 10.0.20.0/24
AllowedIPs = 10.0.21.0/24
EOF
$write->( '/usr/local/etc/wireguard/wg1.conf', "[Interface]\nPrivateKey = $private\n" );

# IPsec, with %default, also=, and %any
$write->( '/etc/ipsec.conf', <<'EOF' );
config setup
	charondebug="ike 1"

conn %default
	auto=route
	leftsubnet=10.1.0.0/16

conn base
	rightid=@gw.example.com

conn office
	also=base
	right=198.51.100.1
	rightsubnet=10.2.0.0/16,10.3.0.0/16
	auto=start

conn roadwarriors
	right=%any
	rightsubnet=10.9.0.0/24

include /etc/ipsec.d/*.conf
EOF
$write->( '/etc/ipsec.d/branch.conf', "conn branch\n\tright=192.0.2.200\n\tleftsubnet=10.1.5.0/24\n" );
$write->( '/etc/ipsec.secrets',       ": PSK \"$psk\"\n" );

# OpenVPN, a server, a client with inline keys, and a client in the subdir
$write->( '/etc/openvpn/server/main.conf', <<'EOF' );
port 1195
proto udp
dev tun
server 10.8.0.0 255.255.255.0
server-ipv6 2001:db8:8::/64
push "route 10.1.0.0 255.255.0.0"
route 10.50.0.0 255.255.0.0
key /etc/openvpn/server/main.key
EOF
$write->( '/etc/openvpn/client/office.ovpn', <<"EOF" );
client
dev tun
remote vpn.example.com 443 tcp
remote vpn2.example.com 443 tcp
<key>
$private
</key>
<tls-auth>
remote not.a.directive.example.com 1
</tls-auth>
EOF
$write->( '/usr/local/etc/openvpn/home.conf', "remote 192.0.2.50\n;remote 192.0.2.51\n" );

my $tunnels = $V->collect(
	wg_dump_text => "wg0\t$private\tcHVi\t51820\toff\n"
		. "wg2\t$private\tcHVi\t0\toff\n"
		. "wg2\tZHVtcC1wZWVyLWtleS1leGFtcGxlLTEyMzQ1Njc4OTA=\t$psk\t192.0.2.9:4500\t10.7.0.0/24\t1700000000\t10\t20\toff\n",
	swanctl_text => <<'EOF',
office: IKEv2, no reauthentication, rekeying every 14400s
  local:  %any
  remote: 198.51.100.1
lab: IKEv2, no reauthentication, rekeying every 14400s
  local:  192.0.2.1
  remote: 198.51.100.77
  local public key authentication:
    id: moon.example.com
  remote public key authentication:
    id: lab.example.com
  lab-net: TUNNEL, rekeying every 3600s
    local:  10.1.0.0/16
    remote: 10.77.0.0/16
  lab-mgmt: TUNNEL, rekeying every 3600s
    local:  10.1.1.0/24
    remote: 10.78.0.0/24
EOF
);

my $row = sub {
	my ($tunnel) = @_;
	return join( ' | ',
		map { $_ // '-' } @{$tunnel}{qw(kind name role peer endpoint listen networks local_networks source)} );
};
is_deeply(
	[ map { $row->($_) } @{$tunnels} ],
	[
		'ipsec | branch | route | 192.0.2.200 | 192.0.2.200 | - | - | 10.1.5.0/24 | /etc/ipsec.d/branch.conf',
		'ipsec | lab | - | lab.example.com | 198.51.100.77 | - | 10.77.0.0/16,10.78.0.0/24 | 10.1.0.0/16,10.1.1.0/24 | swanctl --list-conns',
		'ipsec | office | start | @gw.example.com | 198.51.100.1 | - | 10.2.0.0/16,10.3.0.0/16 | 10.1.0.0/16 | /etc/ipsec.conf',
		'ipsec | roadwarriors | route | - | - | - | 10.9.0.0/24 | 10.1.0.0/16 | /etc/ipsec.conf',
		'openvpn | client/office | client | - | vpn.example.com:443 | - | - | - | /etc/openvpn/client/office.ovpn',
		'openvpn | home | client | - | 192.0.2.50:1194 | - | - | - | /usr/local/etc/openvpn/home.conf',
		'openvpn | server/main | server | - | - | 1195 | 10.50.0.0/16,10.8.0.0/24,2001:db8:8::/64 | - | /etc/openvpn/server/main.conf',
		'wireguard | wg0 | peer | bGFwdG9wLXB1YmxpYy1rZXktZXhhbXBsZS0xMjM0NTY= | - | 51820 | 10.0.0.2/32,10.0.10.0/24 | - | /etc/wireguard/wg0.conf',
		'wireguard | wg0 | peer | c2l0ZS1wdWJsaWMta2V5LWV4YW1wbGUtMTIzNDU2Nzg= | 198.51.100.10:51820 | 51820 | 10.0.20.0/24,10.0.21.0/24 | - | /etc/wireguard/wg0.conf',
		'wireguard | wg1 | peer | - | - | - | - | - | /usr/local/etc/wireguard/wg1.conf',
		'wireguard | wg2 | peer | ZHVtcC1wZWVyLWtleS1leGFtcGxlLTEyMzQ1Njc4OTA= | - | - | 10.7.0.0/24 | - | wg show all dump',
	],
	'tunnels from every source, sorted, the dump and swanctl only for what the files lack'
);

my $everything = join( "\n", map { $row->($_) } @{$tunnels} );
unlike( $everything, qr/\Q$private\E/,      'no private key' );
unlike( $everything, qr/\Q$psk\E/,          'no preshared key' );
unlike( $everything, qr/not\.a\.directive/, 'inline blocks skipped' );

# nothing there
{
	my $empty = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $empty;
	is_deeply( $V->collect, [], 'no tunnels' );
}

# parsers on their own
is_deeply( $V->can('parse_wg_dump')->(undef), [], 'no dump' );
is( $V->can('_cidr')->( '10.0.0.0', '255.0.255.0' ),                    undef, 'a mask with holes is not CIDR' );
is( $V->can('parse_openvpn')->( 'x', "mode server\n", '/x' )->{listen}, 1194,  'server on the default port' );

done_testing;
