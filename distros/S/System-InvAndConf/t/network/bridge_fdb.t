#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp               qw(tempdir);
use File::Path               qw(make_path);
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Util;
use System::InvAndConf::Network::Inventory::BridgeFDB;
use System::InvAndConf::Network::Inventory::BridgeFDB::backends::FreeBSD;
use System::InvAndConf::Network::Inventory::BridgeFDB::backends::Linux;

my $B = 'System::InvAndConf::Network::Inventory::BridgeFDB';
my $F = 'System::InvAndConf::Network::Inventory::BridgeFDB::backends::FreeBSD';
my $X = 'System::InvAndConf::Network::Inventory::BridgeFDB::backends::Linux';

my $slurp = sub {
	my ($path) = @_;
	open( my $fh, '<', $path ) or die($OS_ERROR);
	local $INPUT_RECORD_SEPARATOR;
	my $text = <$fh>;
	close($fh);
	return $text;
};
my $summary = sub {
	my ($entries) = @_;
	return [ map { join( ' ', $_->{bridge}, $_->{port}, $_->{vlan_id} // '-', $_->{mac}, $_->{permanent} ) }
			@{$entries} ];
};

is( $B->backend( os => 'linux', family => 'debian' ), $X, 'one Linux backend for every distro' );
is( $B->is_multicast('33:33:00:00:00:01'),            1,  'IPv6 multicast' );
is( $B->is_multicast('ff:ff:ff:ff:ff:ff'),            1,  'broadcast' );
is( $B->is_multicast('00:00:5e:00:53:01'),            0,  'unicast' );

# Linux, from a real bridge, br0, with VLAN filtering on, documentation
# MACs swapped in, and a virbr0 without
{
	no warnings 'redefine';
	my $fdb_json = $slurp->('t/data/bridge-fdb-linux.json');
	my %commands = ( 'bridge -j fdb show' => $fdb_json );
	local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands );
	my $root = tempdir( CLEANUP => 1 );
	local *System::InvAndConf::Util::root_path = sub { return $root . $_[0] };
	foreach my $bridge_flag ( [ 'br0', 1 ], [ 'virbr0', 0 ] ) {
		my ( $bridge, $flag ) = @{$bridge_flag};
		my $dir = $root . '/sys/class/net/' . $bridge . '/bridge';
		make_path($dir);
		open( my $fh, '>', $dir . '/vlan_filtering' ) or die($OS_ERROR);
		print $fh $flag . "\n";
		close($fh);
	}

	is_deeply(
		$summary->( $B->collect( os => 'linux' ) ),
		[
			'br0 v0 - 00:00:5e:00:53:20 0',
			'br0 v0 1 00:00:5e:00:53:99 1',
			'br0 v0 100 00:00:5e:00:53:98 1',
			'virbr0 vnet0 - 00:00:5e:00:53:30 0',
		],
		'learned and static kept, the ports\' own, self, and multicast left out, a static copy without a VLAN dropped'
	);
	is_deeply(
		$summary->( $B->collect( os => 'linux', skip => ['virbr*'] ) ),
		[ 'br0 v0 - 00:00:5e:00:53:20 0', 'br0 v0 1 00:00:5e:00:53:99 1', 'br0 v0 100 00:00:5e:00:53:98 1' ],
		'a skipped bridge'
	);
	is_deeply(
		$summary->( $B->sort_entries( $X->can('parse_bridge_fdb_json')->( $fdb_json, {} ) ) ),
		[
			'br0 v0 - 00:00:5e:00:53:20 0',
			'br0 v0 - 00:00:5e:00:53:98 1',
			'br0 v0 - 00:00:5e:00:53:99 1',
			'virbr0 vnet0 - 00:00:5e:00:53:30 0',
		],
		'no VLANs for a bridge that does not filter them, its static copies one entry'
	);
	ok( !eval { $X->can('parse_bridge_fdb_json')->( '{}', {} ); 1 }, 'not an array dies' );

	# without the bridge tool, nothing to read unless there are bridges
	delete( $commands{'bridge -j fdb show'} );
	ok( !eval { $X->collect; 1 }, 'no bridge tool with a bridge dies' );
	$root = tempdir( CLEANUP => 1 );
	is_deeply( $X->collect, [], 'no bridge tool and no bridges' );
}

# FreeBSD, not yet checked against real output
{
	no warnings 'redefine';
	my %commands = (
		'ifconfig -g bridge'    => "bridge0\n",
		'ifconfig bridge0 addr' => $slurp->('t/data/bridge-fdb-freebsd.txt'),
	);
	local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands );

	is_deeply(
		$summary->( $B->collect( os => 'freebsd' ) ),
		[
			'bridge0 igb1 - 00:00:5e:00:53:21 0',
			'bridge0 igb1 - 00:00:5e:00:53:99 1',
			'bridge0 tap0 - 00:00:5e:00:53:20 0',
		],
		'learned and static, broadcast left out, VLAN 0 as none'
	);
	is(
		$F->can('parse_ifconfig_addr')->( 'bridge0', "00:00:5e:00:53:20 Vlan10 tap0 5 flags=0<>\n" )->[0]{vlan_id},
		10,
		'a VLAN'
	);

	$commands{'ifconfig -g bridge'} = '';
	is_deeply( $F->collect, [], 'no bridges' );
	delete( $commands{'ifconfig -g bridge'} );
	ok( !eval { $F->collect; 1 }, 'dies without ifconfig' );
}

done_testing;
