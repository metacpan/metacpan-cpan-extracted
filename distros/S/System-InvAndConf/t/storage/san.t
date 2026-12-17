#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use JSON       ();
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use System::InvAndConf::Storage::Inventory::SAN;
use System::InvAndConf::Storage::Inventory::SAN::backends::Linux;
use System::InvAndConf::Storage::Inventory::SAN::backends::FreeBSD;

my $slurp = sub {
	my ($path) = @_;
	open( my $fh, '<', $path ) or die($OS_ERROR);
	local $INPUT_RECORD_SEPARATOR;
	my $text = <$fh>;
	close($fh);
	return $text;
};

my $S = 'System::InvAndConf::Storage::Inventory::SAN';
my $L = 'System::InvAndConf::Storage::Inventory::SAN::backends::Linux';
my $F = 'System::InvAndConf::Storage::Inventory::SAN::backends::FreeBSD';

is( $S->can('wwn')->('0x21000024FF123456'), '21000024ff123456', 'WWN with 0x' );
is( $S->can('wwn')->('500143802426baf4'),   '500143802426baf4', 'WWN without' );
is( $S->can('wwn')->('0xffffffffffffffff'), undef,              'all Fs is not known' );
is( $S->can('wwn')->('0x0'),                undef,              'zero' );
is( $S->can('state_word')->('LOGGED_IN'),   'logged_in',        'state lower cased' );
is( $S->can('state_word')->('Link Down'),   'link_down',        'state spaces' );

# Linux, from a fake sysfs
{
	my $root = tempdir( CLEANUP => 1 );
	my $put  = sub {
		my ( $path, $content ) = @_;
		( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
		make_path($dir);
		open( my $fh, '>', $root . $path ) or die($OS_ERROR);
		print $fh $content;
		close($fh);
	};
	$put->( '/etc/iscsi/initiatorname.iscsi', "## generated\nInitiatorName=iqn.1993-08.org.debian:01:db1\n" );
	$put->( '/sys/class/iscsi_session/session2/targetname',    "iqn.2005-10.org.example:tank\n" );
	$put->( '/sys/class/iscsi_session/session2/initiatorname', "(null)\n" );
	$put->( '/sys/class/iscsi_session/session2/state',         "LOGGED_IN\n" );
	make_path( $root . '/sys/class/iscsi_session/session2/device/target4:0:0/4:0:0:1/block/sdc' );
	make_path( $root . '/sys/class/iscsi_session/session2/device/target4:0:0/4:0:0:0/block/sdb' );
	$put->( '/sys/class/iscsi_connection/connection2:0/persistent_address', "192.0.2.20\n" );
	$put->( '/sys/class/iscsi_connection/connection2:0/persistent_port',    "3260\n" );
	$put->( '/sys/class/iscsi_session/session10/targetname',                "iqn.2005-10.org.example:logs\n" );
	$put->( '/sys/class/iscsi_session/session10/state',                     "FAILED\n" );
	$put->( '/sys/class/iscsi_connection/connection10:0/address',           "2001:db8::20\n" );
	$put->( '/sys/class/iscsi_connection/connection10:0/port',              "3260\n" );

	$put->( '/sys/class/fc_host/host3/port_name',                "0x21000024ff123456\n" );
	$put->( '/sys/class/fc_host/host3/node_name',                "0x20000024ff123456\n" );
	$put->( '/sys/class/fc_host/host3/port_state',               "Online\n" );
	$put->( '/sys/class/fc_host/host3/speed',                    "16 Gbit\n" );
	$put->( '/sys/class/fc_host/host3/port_id',                  "0x010200\n" );
	$put->( '/sys/class/fc_host/host3/fabric_name',              "0x100000051e012345\n" );
	$put->( '/sys/class/fc_remote_ports/rport-3:0-1/port_name',  "0x500507680b21ac2b\n" );
	$put->( '/sys/class/fc_remote_ports/rport-3:0-1/node_name',  "0x500507680b00ac2b\n" );
	$put->( '/sys/class/fc_remote_ports/rport-3:0-1/port_id',    "0x010500\n" );
	$put->( '/sys/class/fc_remote_ports/rport-3:0-1/roles',      "FCP Target\n" );
	$put->( '/sys/class/fc_remote_ports/rport-3:0-1/port_state', "Online\n" );
	$put->( '/sys/class/fc_remote_ports/rport-3:0-0/port_name',  "0x500507680b21ac2a\n" );
	$put->( '/sys/class/fc_remote_ports/rport-3:0-0/roles',      "FCP Initiator, FCP Target\n" );
	$put->( '/sys/class/fc_remote_ports/rport-3:0-0/port_state', "Blocked\n" );

	local $System::InvAndConf::Util::ROOT = $root;
	my $san = $L->collect;
	is_deeply(
		$san->{iscsi}{sessions},
		[
			{
				target    => 'iqn.2005-10.org.example:tank',
				portal    => '192.0.2.20:3260',
				initiator => 'iqn.1993-08.org.debian:01:db1',
				state     => 'logged_in',
				devices   => 'sdb,sdc',
				raw       => { session => 2 },
			},
			{
				target    => 'iqn.2005-10.org.example:logs',
				portal    => '[2001:db8::20]:3260',
				initiator => 'iqn.1993-08.org.debian:01:db1',
				state     => 'failed',
				devices   => '',
				raw       => { session => 10 },
			},
		],
		'iSCSI sessions, by number, initiator from the file, IPv6 portal bracketed'
	);
	is_deeply(
		[
			map {
				join( ' ', map { $_ // '-' } @{$_}{qw(kind host wwpn roles state speed fabric)} )
			} @{ $san->{fc}{ports} }
		],
		[
			'local host3 21000024ff123456 - online 16 Gbit 100000051e012345',
			'remote host3 500507680b21ac2a fcp initiator,fcp target blocked - -',
			'remote host3 500507680b21ac2b fcp target online - -',
		],
		'FC ports, local then remote by WWPN'
	);
}

# FreeBSD, as iscsictl --libxo json -L -v gives it
my $iscsictl = {
	iscsictl => {
		session => [
			{
				sessionId     => 1,
				initiator     => { name => 'iqn.1994-09.org.freebsd:db1', portal => '', alias => '' },
				target        => { name => 'iqn.2005-10.org.example:tank', portal => '192.0.2.20:3260', alias => '' },
				state         => 'Connected',
				failureReason => '',
				devices       => {
					scbus  => 5,
					bus    => 0,
					target => 0,
					lun    => [ { lun => 0, device => 'da3' }, { lun => 1, device => [ 'pass5', 'da4' ] } ]
				},
			},
			{
				sessionId     => 2,
				initiator     => { name => 'iqn.1994-09.org.freebsd:db1' },
				target        => { name => 'iqn.2005-10.org.example:logs', portal => '192.0.2.21' },
				state         => 'Disconnected',
				failureReason => 'Connection refused',
				devices       => {},
			},
		]
	}
};
is_deeply(
	$F->can('parse_iscsictl')->($iscsictl),
	[
		{
			target    => 'iqn.2005-10.org.example:tank',
			portal    => '192.0.2.20:3260',
			initiator => 'iqn.1994-09.org.freebsd:db1',
			state     => 'connected',
			devices   => 'da3,da4',
			raw       => { session => 1 },
		},
		{
			target    => 'iqn.2005-10.org.example:logs',
			portal    => '192.0.2.21',
			initiator => 'iqn.1994-09.org.freebsd:db1',
			state     => 'disconnected',
			devices   => '',
			raw       => { session => 2 },
		},
	],
	'iscsictl JSON, pass devices left out'
);
is_deeply( $F->can('parse_iscsictl')->(undef),                      [], 'no iscsictl output' );
is_deeply( $F->can('parse_iscsictl')->( { iscsictl => { session => [] } } ), [], 'no sessions' );

is_deeply(
	$F->can('fc_local_ports')->(
		'isp',
		{
			'dev.isp.0.%desc' => 'Qlogic ISP 2532 PCI FC-AL Adapter',
			'dev.isp.0.wwpn'  => '2377900762149827670',
			'dev.isp.0.wwnn'  => '2305843168111899734',
			'dev.isp.0.speed' => '8',
			'dev.isp.1.wwpn'  => '0',
		}
	),
	[
		{
			kind    => 'local',
			host    => 'isp0',
			wwpn    => '21000024ff123456',
			wwnn    => '20000024ff123456',
			port_id => undef,
			roles   => undef,
			state   => undef,
			speed   => '8 Gbit',
			fabric  => undef,
		}
	],
	'FreeBSD local FC ports, a unit without a WWPN left out'
);

# LIO targets, from a fake configfs
{
	my $root = tempdir( CLEANUP => 1 );
	my $put  = sub {
		my ( $path, $content ) = @_;
		( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
		make_path($dir);
		open( my $fh, '>', $root . $path ) or die($OS_ERROR);
		print $fh $content;
		close($fh);
	};
	my $core = '/sys/kernel/config/target/core';
	$put->( "$core/iblock_0/tank-vol0/udev_path",           "/dev/zvol/tank/vol0\n" );
	$put->( "$core/iblock_0/tank-vol0/info",                "Status: ACTIVATED  Max Queue Depth: 128\n" );
	$put->( "$core/iblock_0/tank-vol0/wwn/vpd_unit_serial", "T10 VPD Unit Serial Number: 6a1b2c3d-0001\n" );
	make_path( $root . '/dev/zvol/tank' );
	$put->( '/dev/zd0', '' );
	symlink( '../../zd0', $root . '/dev/zvol/tank/vol0' ) or die($OS_ERROR);
	$put->( '/sys/class/block/zd0/size',        "20971520\n" );
	$put->( "$core/fileio_1/scratch/udev_path", "/srv/scratch.img\n" );
	$put->(
		"$core/fileio_1/scratch/info",
		"Status: ACTIVATED  File: /srv/scratch.img  Size: 1073741824  Mode: O_DSYNC\n"
	);
	make_path( $root . "$core/alua" );

	my $tank = '/sys/kernel/config/target/iscsi/iqn.2003-01.org.linux-iscsi.nas:tank/tpgt_1';
	$put->( "$tank/enable",                    "1\n" );
	$put->( "$tank/attrib/generate_node_acls", "0\n" );
	$put->( "$tank/attrib/authentication",     "1\n" );
	$put->( "$tank/auth/userid_mutual",        "NULL\n" );
	$put->( "$tank/dynamic_sessions",          "\n" );
	make_path( $root . "$tank/np/192.0.2.10:3260", $root . "$tank/np/[2001:db8::10]:3260" );
	make_path( $root . "$tank/lun/lun_0",          $root . "$tank/lun/lun_1" );
	symlink( "../../../../../core/iblock_0/tank-vol0", $root . "$tank/lun/lun_0/7a0f3e21c4" ) or die($OS_ERROR);
	symlink( "../../../../../core/fileio_1/scratch",   $root . "$tank/lun/lun_1/1b2c3d4e5f" ) or die($OS_ERROR);
	$put->(
		"$tank/acls/iqn.1993-08.org.debian:01:db1/info",
		"InitiatorName: iqn.1993-08.org.debian:01:db1\nInitiatorAlias: db1\n"
			. "LIO Session ID: 1   ISID: 0x00 0x02 0x3d 0x00 0x00 0x00  TSIH: 1  SessionType: Normal\n"
			. "Session State: TARG_SESS_STATE_LOGGED_IN\n"
			. "CID: 0  Connection State: TARG_CONN_STATE_LOGGED_IN\n   Address 192.0.2.30 TCP  StatSN: 0x00000001\n"
	);
	$put->( "$tank/acls/iqn.1993-08.org.debian:01:db1/auth/userid_mutual", "target-side\n" );
	$put->(
		"$tank/acls/iqn.1993-08.org.debian:01:web1/info",
		"No active iSCSI Session for Initiator Endpoint: iqn.1993-08.org.debian:01:web1\n"
	);

	my $open = '/sys/kernel/config/target/iscsi/iqn.2003-01.org.linux-iscsi.nas:open/tpgt_1';
	$put->( "$open/enable",                    "0\n" );
	$put->( "$open/attrib/generate_node_acls", "1\n" );
	$put->( "$open/attrib/authentication",     "0\n" );
	$put->( "$open/dynamic_sessions",          "iqn.1998-01.com.vmware:esx1\n" );
	make_path( $root . "$open/np/0.0.0.0:3260" );
	make_path( $root . '/sys/kernel/config/target/iscsi/discovery_auth' );

	$put->(
		'/etc/rtslib-fb-target/saveconfig.json',
		JSON::encode_json(
			{
				targets => [
					{ fabric => 'iscsi',    wwn => 'iqn.2003-01.org.linux-iscsi.nas:tank' },
					{ fabric => 'loopback', wwn => 'naa.x' }
				]
			}
		)
	);

	local $System::InvAndConf::Util::ROOT = $root;
	my $lio = System::InvAndConf::Storage::Inventory::SAN::sort_target_items( $L->can('lio')->() );
	is_deeply(
		[
			map {
				join( ' ', map { $_ // '-' } @{$_}{qw(target portals auth initiators enabled persisted)} )
			} @{ $lio->{targets} }
		],
		[
			'iqn.2003-01.org.linux-iscsi.nas:open 0.0.0.0:3260 none * 0 0',
			'iqn.2003-01.org.linux-iscsi.nas:tank 192.0.2.10:3260,[2001:db8::10]:3260 mutual iqn.1993-08.org.debian:01:db1,iqn.1993-08.org.debian:01:web1 1 1',
		],
		'LIO targets, mutual from an ACL, open one by generate_node_acls, persisted from saveconfig'
	);
	is_deeply(
		$lio->{luns},
		[
			{
				target  => 'iqn.2003-01.org.linux-iscsi.nas:tank',
				lun     => 0,
				backend => 'block',
				path    => '/dev/zvol/tank/vol0',
				size    => 20971520 * 512,
				serial  => '6a1b2c3d-0001',
				name    => 'tank-vol0',
			},
			{
				target  => 'iqn.2003-01.org.linux-iscsi.nas:tank',
				lun     => 1,
				backend => 'fileio',
				path    => '/srv/scratch.img',
				size    => 1073741824,
				serial  => undef,
				name    => 'scratch',
			},
		],
		'LIO LUNs, block size from its device, file size from info'
	);
	is_deeply(
		[
			map {
				join( ' ', map { $_ // '-' } @{$_}{qw(target initiator address)} )
			} @{ $lio->{target_sessions} }
		],
		[
			'iqn.2003-01.org.linux-iscsi.nas:open iqn.1998-01.com.vmware:esx1 -',
			'iqn.2003-01.org.linux-iscsi.nas:tank iqn.1993-08.org.debian:01:db1 192.0.2.30',
		],
		'LIO sessions, from ACL info and dynamic sessions'
	);
}
{
	my $root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $root;
	is_deeply( $L->can('lio')->(), { targets => [], luns => [], target_sessions => [] }, 'no LIO' );
}

# ctld
my $ctl_conf = $F->can('parse_ctl_conf')->( $slurp->('t/data/san-ctl.conf') );
is_deeply(
	$ctl_conf,
	{
		'iqn.2012-06.org.example:tank' => {
			portals       => [ '192.0.2.10:3260', '[2001:db8::10]:3261' ],
			portal_groups => ['pg0'],
			auth          => 'chap',
			initiators    => [ '192.0.2.0/24', 'iqn.1994-09.org.freebsd:db1' ],
		},
		'iqn.2012-06.org.example:backup' => {
			portals       => [ '0.0.0.0:3260', '[::]:3260' ],
			portal_groups => ['default'],
			auth          => 'mutual',
			initiators    => ['*'],
		},
		'iqn.2012-06.org.example:old' => {
			portals       => [ '192.0.2.10:3260', '[2001:db8::10]:3261' ],
			portal_groups => ['pg0'],
			auth          => 'none',
			initiators    => ['*'],
		},
		'iqn.2012-06.org.example:closed' => {
			portals       => [ '0.0.0.0:3260', '[::]:3260' ],
			portal_groups => ['default'],
			auth          => 'deny',
			initiators    => [],
		},
	},
	'ctl.conf, auth groups, own chap, portal group auth, default deny, quoted = and # kept'
);
is( $F->can('parse_ctl_conf')->("target \"iqn.x\" {\n\tauth-group = ag0\n}\n"), undef, 'UCL is not followed' );
is_deeply(
	[
		map { [ $_->{auth}, $_->{initiators} ] } @{
			$F->can('parse_ctl_conf')->(
					  "auth-group ag1 {\n\tinitiator-name iqn.a\n}\n"
					. "target iqn.x {\n\tinitiator-name IQN.B\n\tinitiator-portal 192.0.2.0/24\n}\n"
					. "target iqn.y {\n\tauth-type none\n\tinitiator-name iqn.c\n}\n"
					. "target iqn.z {\n\tauth-group ag1\n}\n"
			)
		}{qw(iqn.x iqn.y iqn.z)}
	],
	[ [ 'deny', [ '192.0.2.0/24', 'iqn.b' ] ], [ 'none', ['iqn.c'] ], [ 'deny', ['iqn.a'] ], ],
	'a target\'s own initiators are its auth, deny without a type, as is a group'
);
is( $F->can('parse_ctl_conf')->("target iqn.x {\n"), undef, 'unclosed brace' );

my $ctld = System::InvAndConf::Storage::Inventory::SAN::sort_target_items(
	$F->can('ctld_items')->(
		ports    => $F->can('parse_ctladm_ports')->( $slurp->('t/data/san-ctladm-portlist.xml') ),
		luns     => $F->can('parse_ctladm_luns')->( $slurp->('t/data/san-ctladm-devlist.xml') ),
		sessions => $F->can('parse_ctladm_sessions')->( $slurp->('t/data/san-ctladm-islist.xml') ),
		config   => $ctl_conf,
	)
);
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(target kind portals auth initiators enabled persisted)} )
		} @{ $ctld->{targets} }
	],
	[
		'iqn.2012-06.org.example:backup ctld 0.0.0.0:3260,[::]:3260 mutual * 1 1',
		'iqn.2012-06.org.example:tank ctld 192.0.2.10:3260,[2001:db8::10]:3261 chap 192.0.2.0/24,iqn.1994-09.org.freebsd:db1 1 1',
	],
	'ctld targets, only the running ones, camsim left out'
);
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(target lun backend path size serial name)} )
		} @{ $ctld->{luns} }
	],
	[
		'iqn.2012-06.org.example:backup 0 ramdisk - 1048576 MYSERIAL0001 -',
		'iqn.2012-06.org.example:tank 0 block /dev/zvol/tank/iscsi/vol0 10737418240 MYSERIAL0000 -',
		'iqn.2012-06.org.example:tank 1 block /srv/iscsi/shared.img 8589934592 MYSERIAL0002 shared',
	],
	'ctld LUNs, by the port map, or ctld_name without one'
);
is_deeply(
	[ map { join( ' ', @{$_}{qw(target initiator address)} ) } @{ $ctld->{target_sessions} } ],
	[
		'iqn.2012-06.org.example:tank iqn.1994-09.org.freebsd:db1 192.0.2.30',
		'iqn.2012-06.org.example:tank iqn.1998-01.com.vmware:esx1 192.0.2.40',
	],
	'ctld sessions, initiators lower cased'
);
my $no_conf = $F->can('ctld_items')->(
	ports    => $F->can('parse_ctladm_ports')->( $slurp->('t/data/san-ctladm-portlist.xml') ),
	luns     => {},
	sessions => [],
	config   => undef
);
is_deeply(
	[ map { [ @{$_}{qw(portals auth initiators persisted enabled)} ] } @{ $no_conf->{targets} } ],
	[ ( [ undef, undef, undef, undef, 1 ] ) x 2 ],
	'without a ctl.conf to go by'
);
{
	my $root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $root;
	is_deeply( $F->can('ctld')->(), { targets => [], luns => [], target_sessions => [] }, 'CTL not loaded' );
	make_path( $root . '/dev/cam' );
	open( my $fh, '>', $root . '/dev/cam/ctl' ) or die($OS_ERROR);
	close($fh);
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub { return undef };
	is_deeply(
		$F->can('ctld')->(),
		{ targets => undef, luns => undef, target_sessions => undef },
		'ctladm failing is not knowing'
	);
}

{
	no warnings 'redefine';
	local $System::InvAndConf::Util::ROOT = tempdir( CLEANUP => 1 );
	local *System::InvAndConf::Util::run_command = sub {
		return join( ' ', @_ ) eq 'iscsictl --libxo json -L -v' ? JSON->new->encode($iscsictl) : undef;
	};
	is( scalar( @{ $F->collect->{iscsi}{sessions} } ), 2, 'iscsictl run with libxo' );
	local *System::InvAndConf::Util::run_command = sub { return undef };
	is_deeply( $F->collect->{iscsi}{sessions}, [], 'no sessions if iscsictl fails' );
}

done_testing;
