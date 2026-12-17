#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use JSON;
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Util;
use System::InvAndConf::Network::Inventory::ARP;
use System::InvAndConf::Network::Inventory::ARP::backends::FreeBSD;
use System::InvAndConf::Network::Inventory::ARP::backends::Linux;

my $A = 'System::InvAndConf::Network::Inventory::ARP';
my $F = 'System::InvAndConf::Network::Inventory::ARP::backends::FreeBSD';
my $X = 'System::InvAndConf::Network::Inventory::ARP::backends::Linux';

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
	return [ map { join( ' ', $_->{interface}, $_->{family}, $_->{address} ) } @{$entries} ];
};

is( $A->backend( os => 'linux', family => 'debian' ), $X, 'one Linux backend for every distro' );

# Linux
{
	no warnings 'redefine';
	my %commands = ( 'ip -j neigh show' => $slurp->('t/data/arp-ip-neigh.json') );
	local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands );

	my $arp = $X->collect;
	is_deeply(
		$summary->($arp),
		[
			'br0 inet 198.51.100.7',
			'eth0 inet 192.0.2.1',
			'eth0 inet 192.0.2.9',
			'eth0 inet 192.0.2.10',
			'eth0 inet 192.0.2.50',
			'eth0 inet6 2001:db8::20',
			'eth0 inet6 fe80::1',
		],
		'sorted by interface, family, and address in numeric order'
	);
	is_deeply(
		$arp->[3],
		{
			family    => 'inet',
			address   => '192.0.2.10',
			mac       => '00:00:5e:00:53:0a',
			interface => 'eth0',
			state     => 'reachable',
			permanent => 0,
			router    => 0
		},
		'dynamic entry, MAC lower cased'
	);
	is( $arp->[1]{permanent}, 1,        'permanent' );
	is( $arp->[0]{state},     'delay',  'first of several states' );
	is( $arp->[4]{mac},       undef,    'failed has no MAC' );
	is( $arp->[4]{state},     'failed', 'failed state' );
	is( $arp->[6]{router},    1,        'router' );
	is( $arp->[5]{router},    0,        'not a router' );

	ok( !eval { $X->can('parse_ip_neigh_json')->('{}'); 1 }, 'not an array dies' );
	delete( $commands{'ip -j neigh show'} );
	ok( !eval { $X->collect; 1 }, 'dies without ip' );
}

# FreeBSD, arp from a real host with documentation addresses swapped in
{
	no warnings 'redefine';
	my %commands = (
		'arp --libxo json -an' => $slurp->('t/data/arp-freebsd-arp.json'),
		'ndp --libxo json -an' => $slurp->('t/data/arp-freebsd-ndp.json'),
	);
	local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands );

	my $arp = $F->collect;
	is_deeply(
		$summary->($arp),
		[
			'bridge1 inet 198.51.100.1',
			'bridge1 inet 198.51.100.11',
			'igb0 inet 192.0.2.4',
			'igb0 inet 192.0.2.21',
			'igb0 inet 192.0.2.103',
			'igb0 inet6 2001:db8::5',
			'igb0 inet6 2001:db8::20',
			'igb0 inet6 fe80::1',
			'igb0 inet6 fe80::a',
		],
		'both tables, sorted'
	);
	is_deeply(
		$arp->[0],
		{
			family    => 'inet',
			address   => '198.51.100.1',
			mac       => '00:00:5e:00:53:a1',
			interface => 'bridge1',
			state     => 'permanent',
			permanent => 1,
			router    => 0
		},
		'permanent entry on a bridge'
	);
	is_deeply( [ map { $_->{state} } @{$arp} ],
		[ 'permanent', undef, undef, 'permanent', undef, 'reachable', 'delay', 'stale', 'incomplete' ], 'states' );
	is_deeply( [ map { $_->{permanent} } @{$arp} ], [ 1, 0, 0, 1, 0, 1, 0, 0, 0 ], 'permanent' );
	is_deeply( [ map { $_->{router} } @{$arp} ],    [ 0, 0, 0, 0, 0, 0, 0, 1, 0 ], 'router' );
	is( $arp->[8]{mac}, undef, 'incomplete IPv6 has no MAC' );

	$commands{'ndp --libxo json -an'} = '{"__version": "1", "ndp": {"neighbor-cache": []}}';
	is( scalar( @{ $F->collect } ), 5, 'an empty NDP table' );

	ok( !eval { $F->can('parse_arp')->( { arp => {} } ); 1 }, 'no arp-cache dies' );
	ok( !eval { $F->can('parse_ndp')->( { ndp => {} } ); 1 }, 'no neighbor-cache dies' );
	delete( $commands{'ndp --libxo json -an'} );
	ok( !eval { $F->collect; 1 }, 'dies without ndp' );
}

# FreeBSD arp entries not in the real output above, an incomplete one, as
# arp leaves out mac-address, and an expired one
is_deeply(
	$F->can('parse_arp')->(
		JSON->new->decode(
			  '{"arp":{"arp-cache":['
			. '{"ip-address":"192.0.2.50","interface":"igb0","expires":3,"type":"ethernet"},'
			. '{"ip-address":"192.0.2.9","mac-address":"00:00:5E:00:53:09","interface":"igb0","expired":true}]}}'
		)
	),
	[
		{
			family    => 'inet',
			address   => '192.0.2.50',
			mac       => undef,
			interface => 'igb0',
			state     => 'incomplete',
			permanent => 0,
			router    => 0
		},
		{
			family    => 'inet',
			address   => '192.0.2.9',
			mac       => '00:00:5e:00:53:09',
			interface => 'igb0',
			state     => 'expired',
			permanent => 0,
			router    => 0
		},
	],
	'incomplete and expired, MAC lower cased'
);

done_testing;
