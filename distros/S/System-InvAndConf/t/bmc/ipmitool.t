#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use File::Slurp qw(read_file);
use FindBin     qw($Bin);
use Test::More;
use System::InvAndConf::BMC::IPMItool;

my $I = 'System::InvAndConf::BMC::IPMItool';

sub fixture {
	my ($name) = @_;

	return scalar( read_file( $Bin . '/../data/' . $name ) );
}

is_deeply(
	$I->can('parse_fields')->("Device ID : 32\nAux Firmware Rev Info :\n    0x01\n    0x00\nDevice ID : 33\n"),
	{ 'Device ID' => '32', 'Aux Firmware Rev Info' => '0x01 0x00' },
	'fields, continued and repeated'
);
is_deeply( $I->can('parse_fields')->(undef), {}, 'fields of undef' );

is_deeply(
	$I->can('parse_mc_info')->( fixture('mc-info.txt') ),
	{
		device_id         => '32',
		device_revision   => '1',
		firmware_revision => '1.71',
		aux_firmware      => '0x01 0x00 0x00 0x00',
		ipmi_version      => '2.0',
		manufacturer_id   => '10876',
		manufacturer_name => 'Supermicro',
		product_id        => '2167',
		product_name      => undef,
	},
	'mc info'
);

is( $I->can('parse_lan_channel')->( fixture('channel-info-lan.txt') ),  1, 'LAN channel' );
is( $I->can('parse_lan_channel')->( fixture('channel-info-ipmb.txt') ), 0, 'IPMB channel' );
is( $I->can('parse_lan_channel')->(''),                                 0, 'empty channel info' );

is_deeply(
	$I->can('parse_lan')->( fixture('lan-print-static.txt'), 1 ),
	{
		channel   => 1,
		ip_source => 'static',
		ip        => '192.0.2.10',
		netmask   => '255.255.255.0',
		gateway   => '192.0.2.1',
		mac       => '0c:c4:7a:00:00:01',
		vlan_id   => undef,
		raw       => {
			gateway_mac             => '00:00:00:00:00:00',
			backup_gateway          => undef,
			auth_types              => 'NONE MD2 MD5 PASSWORD',
			cipher_suites           => '1,2,3,6,7,8,11,12',
			cipher_suite_privileges => 'XaaaXXaaaXXaaXX',
		},
	},
	'lan, static'
);
my $dhcp = $I->can('parse_lan')->( fixture('lan-print-dhcp.txt'), 8 );
is( $dhcp->{channel},                      8,                 'lan, dhcp channel' );
is( $dhcp->{ip_source},                    'dhcp',            'lan, dhcp' );
is( $dhcp->{vlan_id},                      '40',              'lan, VLAN' );
is( $dhcp->{raw}{cipher_suite_privileges}, 'aaaaaXXXXXXXXXX', 'lan, cipher privileges' );
is( $dhcp->{raw}{gateway_mac},             undef,             'lan, missing field' );
my $unset = $I->can('parse_lan')->( fixture('lan-print-unset.txt'), 1 );
is_deeply( [ @{$unset}{qw(ip netmask gateway mac)} ], [ undef, undef, undef, undef ], 'lan, unset' );
is( $I->can('parse_lan')->( "IP Address Source : Weird\n", 1 )->{ip_source}, 'weird', 'lan, other source' );

is_deeply(
	$I->can('parse_users')->( fixture('getaccess.txt'), 1 ),
	[
		{
			channel        => 1,
			user_id        => '2',
			name           => 'ADMIN',
			enabled        => 1,
			privilege      => 'administrator',
			ipmi_messaging => 1,
			link_auth      => 1,
			callin         => 1,
		},
		{
			channel        => 1,
			user_id        => '3',
			name           => 'monitor',
			enabled        => 0,
			privilege      => 'user',
			ipmi_messaging => 1,
			link_auth      => 0,
			callin         => 0,
		},
	],
	'users, empty slots left out'
);
my $old_users = $I->can('parse_users')->( fixture('getaccess-old.txt'), 2 );
is_deeply( [ map { $_->{user_id} } @{$old_users} ], [ '1', '2' ], 'users, anonymous with access kept' );
is( $old_users->[0]{name},    undef, 'users, anonymous has no name' );
is( $old_users->[0]{enabled}, undef, 'users, no enable status' );
is_deeply( $I->can('parse_users')->( '', 1 ), [], 'users, none' );

# Running, with ipmitool mocked.
{
	no warnings 'redefine';
	my @calls;
	local *System::InvAndConf::Util::run_command_status = sub {
		my ( $command, @args ) = @_;
		push( @calls, join( ' ', $command, @args ) );
		return ( undef, -1 ) if $args[0] eq 'mc';
		return ( "",     1 ) if $args[0] eq 'channel' && $args[2] == 2;
		return ( fixture('channel-info-lan.txt'), 0 );
	};
	ok( !eval { $I->can('mc_info')->(); 1 }, 'mc info dies when it fails' );
	like( $EVAL_ERROR, qr/\Aipmitool mc info failed/, 'mc info error' );
	is( $I->can('lan_channel')->(1), 1, 'lan channel' );
	is( $I->can('lan_channel')->(2), 0, 'no such channel' );
	is_deeply( \@calls, [ 'ipmitool mc info', 'ipmitool channel info 1', 'ipmitool channel info 2' ], 'commands run' );
}

done_testing;
