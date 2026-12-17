#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use System::InvAndConf::Network::Inventory::Neighbors;

my $N = 'System::InvAndConf::Network::Inventory::Neighbors';

my $slurp = sub {
	my ($path) = @_;
	open( my $fh, '<', $path ) or die($OS_ERROR);
	local $INPUT_RECORD_SEPARATOR;
	my $text = <$fh>;
	close($fh);
	return $text;
};
my @fields = qw(interface protocol source chassis_id chassis_id_type system_name port_id port_id_type
	port_description vlan_id management_addresses capabilities);
my $row = sub {
	my ($item) = @_;
	return join( ' | ', map { $_ // '-' } @{$item}{@fields} );
};

is_deeply(
	[ map { $row->($_) } @{ $N->can('parse_lldpcli')->( $slurp->('t/data/neighbors-lldpcli.json') ) } ],
	[
		'eth0 | lldp | lldpd | 00:1c:73:aa:bb:01 | mac | core-sw1.example.com | Ethernet12 | ifname | web-01 eth0 | 100 | 192.0.2.2,2001:db8::2 | bridge,router',
		'eth1 | cdp | lldpd | SEP0012ABCD3456 | local | SEP0012ABCD3456 | Port 1 | ifname | Port 1 | - | - | bridge,tel',
	],
	'lldpcli, a switch by LLDP, the MAC lower cased, its PVID, and a phone by CDP'
);
is_deeply(
	$N->can('parse_lldpcli')->( $slurp->('t/data/neighbors-lldpcli.json') )->[0]{raw},
	{ vlans => '20,100' },
	'lldpcli, all the VLANs in raw'
);
is_deeply(
	$N->can('parse_lldpcli')->(
		'{"lldp":[{"interface":{"name":"eth0","via":"LLDP","chassis":{"id":{"type":"mac","value":"00:11:22:33:44:55"}},"port":{"id":{"type":"mac","value":"00:11:22:33:44:66"}}}}]}'
	)->[0]{chassis_id},
	'00:11:22:33:44:55',
	'lldpcli, a list of one given as its item'
);
is_deeply( $N->can('parse_lldpcli')->('{"lldp":[{}]}'), [], 'lldpcli, no neighbors' );
is( $N->can('parse_lldpcli')->('not json'), undef, 'lldpcli, not JSON' );

is_deeply(
	[ map { $row->($_) } @{ $N->can('parse_networkctl')->( $slurp->('t/data/neighbors-networkctl.json') ) } ],
	[
		'enp1s0 | lldp | networkd | 00:1c:73:aa:bb:02 | mac | core-sw2 | Ethernet7 | ifname | db-01 enp1s0 | 30 | - | bridge,router'
	],
	'networkctl, ID types from the raw subtypes, capabilities from the mask'
);

is_deeply(
	[ map { $row->($_) } @{ $N->can('parse_nmcli')->( $slurp->('t/data/neighbors-nmcli.txt') ) } ],
	[
		'eth0 | lldp | NetworkManager | 00:1c:73:aa:bb:03 | mac | core-sw3 | Ethernet3 | ifname | uplink: nas-01 | 40 | - | bridge,router'
	],
	'nmcli, escaped colons, -- as nothing, capability names'
);

# the first source that works
{
	my $root = tempdir( CLEANUP => 1 );
	make_path( $root . '/run/systemd/netif', $root . '/run/NetworkManager' );
	local $System::InvAndConf::Util::ROOT = $root;
	my ( %installed, %exit, @ran );
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return $installed{ $_[0] } ? '/usr/bin/' . $_[0] : undef };
	local *System::InvAndConf::Util::run_command_status = sub {
		my ($command) = @_;
		push( @ran, $command );
		my %files = (
			lldpcli    => 'neighbors-lldpcli.json',
			networkctl => 'neighbors-networkctl.json',
			nmcli      => 'neighbors-nmcli.txt'
		);
		return ( $slurp->( 't/data/' . $files{$command} ), $exit{$command} // 0 );
	}; ## end *System::InvAndConf::Util::run_command_status = sub
	%installed = ( lldpcli => 1, networkctl => 1, nmcli => 1 );
	is( $N->collect->[0]{source}, 'lldpd', 'lldpd first' );
	$exit{lldpcli} = 1;
	is( $N->collect->[0]{source}, 'networkd', 'networkd when lldpd is not running' );
	delete( $installed{networkctl} );
	is( $N->collect->[0]{source}, 'NetworkManager', 'then NetworkManager' );
	%installed = ();
	is( $N->collect, undef, 'no source is not knowing' );
	rmdir( $root . '/run/NetworkManager' );
	%installed = ( nmcli => 1 );
	@ran       = ();
	is( $N->collect, undef, 'nmcli without NetworkManager running not tried' );
	is_deeply( \@ran, [], 'nothing run' );
}

done_testing;
