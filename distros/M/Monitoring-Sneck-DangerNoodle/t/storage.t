#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use JSON         ();
use MIME::Base64 qw(decode_base64);
use Monitoring::Sneck::DangerNoodle::CMDB;
use Monitoring::Sneck::DangerNoodle::Inventory;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Templates;

my $C = 'Monitoring::Sneck::DangerNoodle::CMDB';

# validating mounts
my $validate = $C->can('validate_mounts');
is_deeply(
	[
		$validate->(
			{
				mounts => {
					'/srv/nfs' =>
						{ device => 'nas:/srv', fstype => 'nfs', options => 'ro,soft,x-systemd.automount' },
					'/scratch' =>
						{ device => 'tmpfs', fstype => 'tmpfs', state => 'unmounted', dump => 0, pass => 0 },
					'/old' => { state => 'absent' },
				},
				swap  => { '/dev/ada0p3.eli' => {}, 'UUID=abc' => { state => 'absent', options => 'sw' } },
				jails => { www => { mounts => { '/srv' => { device => '/data/www', fstype => 'nullfs' } } } },
			}
		)
	],
	[],
	'fine'
);
foreach my $bad (
	[ [], qr/it is not a hash/ ],
	[ { tmpfs  => {} }, qr/unknown key "tmpfs"/ ],
	[ { mounts => { 'srv'   => {} } },                                  qr/mount point "srv" is not valid/ ],
	[ { mounts => { '/srv/' => {} } },                                  qr/mount point "\/srv\/" is not valid/ ],
	[ { mounts => { '/srv'  => { state => 'up' } } },                   qr/state of mount \/srv "up"/ ],
	[ { mounts => { '/srv'  => {} } },                                  qr/needs a device.*needs a fstype/ ],
	[ { mounts => { '/srv'  => { device => 'x', fstype => 'swap' } } }, qr/is swap, which goes under swap/ ],
	[
		{ mounts => { '/srv' => { device => 'x', fstype => 'nfs', options => 'a b' } } },
		qr/options of mount \/srv are not valid/
	],
	[ { mounts => { '/srv'  => { device => '-o', fstype => 'nfs' } } }, qr/needs a device/ ],
	[ { swap   => { 'swap0' => {} } },                                  qr/swap device "swap0" is not valid/ ],
	[ { jails  => { '../x'  => {} } },                                  qr/jail name "..\/x" is not valid/ ],
	[ { jails  => { www     => { swap => {} } } }, qr/jail www has a unknown key "swap", only mounts/ ],
	)
{
	like( join( ', ', $validate->( $bad->[0] ) ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ [], qr/it is not a hash/ ],...)

# validating ZFS
$validate = $C->can('validate_zfs');
is_deeply(
	[
		$validate->(
			{
				datasets => {
					'zroot/srv'  => { properties => { compression => 'zstd', recordsize => '16K' } },
					'zroot/vm/a' => { type       => 'volume', properties => { volsize => '40G' } },
					'zroot/b'    => { inherit    => ['atime'] },
					'zroot/old'  => { state      => 'absent' },
				}
			}
		)
	],
	[],
	'fine'
);
foreach my $bad (
	[ { pools    => {} },                       qr/unknown key "pools"/ ],
	[ { datasets => { 'zroot/a@snap' => {} } }, qr/dataset name "zroot\/a\@snap"/ ],
	[
		{ datasets => { 'zroot/a' => { state => 'absent', inherit => [] } } },
		qr/inherit of dataset zroot\/a is only for present/
	],
	[ { datasets => { 'zroot/a' => { type => 'bookmark' } } }, qr/must be filesystem or volume/ ],
	[
		{ datasets => { 'zroot/a' => { properties => { keylocation => 'x' } } } },
		qr/encrypted datasets are not yet/
	],
	[
		{ datasets => { 'zroot/a' => { properties => { quota => 'lots' } } } },
		qr/quota of dataset zroot\/a is not a size/
	],
	[
		{ datasets => { 'zroot/a' => { properties => { volsize => '1G' } } } },
		qr/volsize of dataset zroot\/a is only for volumes/
	],
	[ { datasets => { 'zroot/a' => { properties => { Bad => 1 } } } }, qr/property name "Bad"/ ],
	[
		{ datasets => { 'zroot/a' => { properties => { atime => 'off' }, inherit => ['atime'] } } },
		qr/both set and inherited/
	],
	)
{
	like( join( ', ', $validate->( $bad->[0] ) ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ { pools => {} }, qr/unknown key "pools"/...])

# mount drift
my $have = [
	{
		kind         => 'mount',
		mountpoint   => '/srv/nfs',
		device       => 'nas:/srv',
		fstype       => 'nfs',
		options      => 'ro,soft',
		mounted      => 1,
		mounted_from => 'nas:/srv'
	},
	{
		kind       => 'mount',
		mountpoint => '/srv/old',
		device     => 'nas:/old',
		fstype     => 'nfs',
		options    => 'ro',
		mounted    => 0
	},
	{
		kind       => 'mount',
		mountpoint => '/scratch',
		device     => 'tmpfs',
		fstype     => 'tmpfs',
		options    => 'size=1g,noauto',
		mounted    => 0
	},
	{
		kind         => 'mount',
		mountpoint   => '/data',
		device       => 'UUID=abc',
		fstype       => 'ext4',
		options      => 'defaults',
		mounted      => 1,
		mounted_from => '/dev/sdb1'
	},
	{
		kind       => 'swap',
		mountpoint => 'none',
		device     => '/dev/sda3',
		fstype     => 'swap',
		options    => 'sw',
		mounted    => 1
	},
];
my $drift = $C->can('mount_drift')->(
	mounts => {
		'/srv/nfs' => { device => 'nas:/srv', fstype => 'nfs', options => 'soft,ro' },
		'/srv/old' => { device => 'nas:/old', fstype => 'nfs' },
		'/scratch' => { device => 'tmpfs',    fstype => 'tmpfs', options => 'size=2g', state => 'unmounted' },
		'/data'    => { device => 'UUID=abc', fstype => 'ext4' },
		'/new'     => { device => 'nas:/new', fstype => 'nfs' },
		'/gone'    => { state  => 'absent' },
	},
	swap  => { '/dev/sda3' => {}, '/dev/sdb2' => {} },
	have  => $have,
	known => 1,
);
is_deeply(
	{ map { $_->{kind} . ' ' . $_->{name} => [ $_->{status}, $_->{why} ] } @{$drift} },
	{
		'mount /srv/nfs' => [ 'ok',    undef ],
		'mount /srv/old' => [ 'drift', 'not mounted' ],
		'mount /scratch' => [ 'drift', 'options are size=1g,noauto' ],
		'mount /data'    => [ 'ok',    undef ],
		'mount /new'     => [ 'drift', 'not in fstab' ],
		'mount /gone'    => [ 'ok',    undef ],
		'swap /dev/sda3' => [ 'ok',    undef ],
		'swap /dev/sdb2' => [ 'drift', 'not in fstab' ],
	},
	'mount drift, options in any order, UUIDs not compared with what is mounted'
);
is( ( grep { $_->{name} eq '/srv/nfs' } @{$drift} )[0]{have}, 'in fstab, mounted from nas:/srv', 'have' );
$drift = $C->can('mount_drift')
	->( mounts => { '/srv/nfs' => { device => 'nas:/srv2', fstype => 'nfs' } }, swap => {}, have => $have, known => 1 );
is( $drift->[0]{why}, 'device is nas:/srv, mounted from nas:/srv', 'device differs' );
$drift = $C->can('mount_drift')
	->( mounts => { '/srv/nfs' => { state => 'absent' } }, swap => {}, have => $have, known => 1 );
is( $drift->[0]{why}, 'in fstab', 'absent but there' );
$drift
	= $C->can('mount_drift')->( mounts => { '/srv/nfs' => { state => 'absent' } }, swap => {}, have => [], known => 0 );
is( $drift->[0]{status}, 'unknown', 'not known' );

# ZFS drift
$drift = $C->can('zfs_drift')->(
	datasets => {
		'zroot/srv' =>
			{ properties => { compression => 'zstd', recordsize => '16K', atime => 'off' }, inherit => ['quota'] },
		'zroot/vm'  => { type => 'volume' },
		'zroot/new' => {},
		'zroot/old' => { state   => 'absent' },
		'zroot/b'   => { inherit => ['compression'] },
	},
	have => [
		{
			name => 'zroot/srv',
			type => 'filesystem',
			raw  => {
				properties => { compression => 'zstd',                 recordsize => '16384', quota => '1073741824' },
				sources    => { compression => 'inherited from zroot', recordsize => 'local', quota => 'local' }
			}
		},
		{ name => 'zroot/vm',  type => 'filesystem', raw => {} },
		{ name => 'zroot/old', type => 'filesystem', raw => {} },
		{
			name => 'zroot/b',
			type => 'filesystem',
			raw  => { properties => { compression => 'lz4' }, sources => { compression => 'local' } }
		},
	],
	known => 1,
);
is_deeply(
	{ map { $_->{name} => [ $_->{status}, $_->{why} ] } @{$drift} },
	{
		'zroot/srv'             => [ 'ok',      undef ],
		'zroot/srv compression' => [ 'ok',      undef ],
		'zroot/srv recordsize'  => [ 'ok',      undef ],
		'zroot/srv atime'       => [ 'unknown', 'not set, so its default, which is not reported' ],
		'zroot/srv quota'       => [ 'drift',   'set on it, 1073741824' ],
		'zroot/vm'              => [ 'drift',   'is a filesystem' ],
		'zroot/new'             => [ 'drift',   'missing' ],
		'zroot/old'             => [ 'drift',   'present' ],
		'zroot/b'               => [ 'ok',      undef ],
		'zroot/b compression'   => [ 'drift',   'set on it, lz4' ],
	},
	'ZFS drift, inherited values count, sizes as bytes'
);

# handing out
{

	package Stub::StorageSystem;
	sub new       { my ( $class, %values ) = @_; return bless {%values}, $class }
	sub full_name { return $_[0]{full_name} }
	sub vars      { return $_[0]{vars} }
}
{
	no warnings qw(redefine once);
	my $vars = {
		mounts => { mounts   => { '/srv/nfs'  => { device     => 'nas:/srv', fstype => 'nfs' } } },
		zfs    => { datasets => { 'zroot/srv' => { properties => { compression => 'zstd' } } } },
	};
	local *Monitoring::Sneck::DangerNoodle::CMDB::system_for = sub {
		return Stub::StorageSystem->new( full_name => 'foo:web:web0', vars => $vars );
	};
	my $cmdb = $C->new( schema => {}, config => {}, jobs => {} );
	foreach my $pair ( [ 'mount_config', 'mounts' ], [ 'zfs_config', 'zfs' ] ) {
		my ( $type, $var ) = @{$pair};
		ok( $cmdb->uses_cmdb( { job_type => $type } ), $type . ' always uses the CMDB' );
		my $delivered = $cmdb->deliver( { job_type => $type }, {}, 1 );
		is(
			decode_base64( $delivered->{files}{'config.json'} ),
			JSON->new->canonical(1)->encode( $vars->{$var} ),
			$type . ' gets config.json'
		);
	} ## end foreach my $pair ( [ 'mount_config', 'mounts' ]...)
	my $delivered = $cmdb->deliver( { job_type => 'ensure' }, { order => [ 'zfs', 'mounts', 'packages' ] }, 1 );
	is_deeply(
		[ sort( keys( %{ JSON->new->decode( decode_base64( $delivered->{files}{'configs.json'} ) ) } ) ) ],
		[ 'mounts', 'zfs' ],
		'ensure hands both out'
	);
	$vars->{zfs}{datasets}{'zroot/srv'}{state} = 'gone';
	ok( !eval { $cmdb->deliver( { job_type => 'zfs_config' }, {}, 1 ); 1 }, 'bad zfs refused at pickup' );
	like( $EVAL_ERROR, qr/zfs var that is not valid/, 'saying why' );
}

# inventory
my $clean = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => {} )->normalize(
	{
		fstab => [
			{
				kind       => 'mount',
				mountpoint => '/srv/nfs',
				device     => 'nas:/srv',
				fstype     => 'nfs',
				options    => 'ro',
				dump       => '0',
				mounted    => JSON::true()
			},
			{ kind => 'swap', mountpoint => undef, device => '/dev/sda3', fstype => 'swap', options => 'sw' },
		],
		oslvm_fstab =>
			[ { oslvm => 'jail/www', kind => 'mount', mountpoint => '/srv', device => '/data', fstype => 'nullfs' } ],
		zfs_datasets => [
			{
				name       => 'zroot/srv',
				type       => 'filesystem',
				mountpoint => '/srv',
				raw        => { properties => { atime => 'off' } }
			}
		],
	}
);
is_deeply(
	[ map { $_->{key} } @{ $clean->{fstab} } ],
	[ 'fstab|mount|/srv/nfs', 'fstab|swap|/dev/sda3' ],
	'fstab keys'
);
is( $clean->{fstab}[0]{dump},       0,                           'dump a number' );
is( $clean->{fstab}[0]{mounted},    1,                           'mounted a bool' );
is( $clean->{oslvm_fstab}[0]{key},  'jail/www|fstab|mount|/srv', 'jail fstab keys' );
is( $clean->{zfs_datasets}[0]{key}, 'zfs_datasets|zroot/srv',    'dataset keys' );
is_deeply( $clean->{zfs_datasets}[0]{raw}, { properties => { atime => 'off' } }, 'properties kept in raw' );

# jobs
my $jobs = Monitoring::Sneck::DangerNoodle::Jobs->new( schema => {}, config => {} );
foreach my $type (qw(mount_config zfs_config)) {
	is_deeply(
		$jobs->validate_details( $type, { allow_remove => 1, force => 0, dry_run => 1 } ),
		{ allow_remove => JSON::true(), force => JSON::false(), dry_run => JSON::true() },
		$type . ' flags'
	);
	ok( !eval { $jobs->validate_details( $type, { update_db => 1 } ); 1 }, $type . ' only its own' );
	is(
		Monitoring::Sneck::DangerNoodle::Jobs::job_permission( $type, {} ),
		'job.create.' . $type,
		$type . ' permission'
	);
	is(
		Monitoring::Sneck::DangerNoodle::Jobs::job_permission( $type, { allow_remove => 1 } ),
		'job.create.' . $type . '.remove',
		$type . ' removing has its own'
	);
	like(
		Monitoring::Sneck::DangerNoodle::Templates::own_config_problem( $type, 'templates' ),
		qr/can not be signed/,
		$type . ' not signable'
	);
} ## end foreach my $type (qw(mount_config zfs_config))
is_deeply(
	[
		Monitoring::Sneck::DangerNoodle::Jobs::ensure_steps(
			{ order => [ 'kernel', 'zfs', 'mounts' ], force => JSON::true() }
		)
	],
	[
		[ 'kernel', 'kernel_config', { force => JSON::true() } ],
		[ 'zfs',    'zfs_config',    { force => JSON::true() } ],
		[ 'mounts', 'mount_config',  { force => JSON::true() } ],
	],
	'ensure runs them'
);
is_deeply(
	$jobs->validate_details( 'ensure', {} )->{order},
	[qw(repos kernel zfs mounts packages locale users files services logging shares dhcp_server time boot bmc)],
	'zfs then mounts after the kernel, the BMC last'
);

done_testing;
