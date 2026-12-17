#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use System::InvAndConf::Util;
use System::InvAndConf::Test qw(plan_ok);
use System::InvAndConf::Storage::Inventory::ZFS;
use System::InvAndConf::Storage::Config::ZFS;

my $Z = 'System::InvAndConf::Storage::Inventory::ZFS';
my $M = 'System::InvAndConf::Storage::Config::ZFS';

# helpers
is( $Z->can('size_bytes')->('16K'),   16384,       'K' );
is( $Z->can('size_bytes')->('1.5G'),  1610612736,  'decimal G' );
is( $Z->can('size_bytes')->('40GiB'), 42949672960, 'GiB' );
is( $Z->can('size_bytes')->('none'),  0,           'none' );
is( $Z->can('size_bytes')->('lots'),  undef,       'not a size' );
ok( $Z->can('same_value')->( 'recordsize',      '16384',       '16K' ),  'sizes as bytes' );
ok( $Z->can('same_value')->( 'atime',           'off',         'OFF' ),  'on and off without case' );
ok( !$Z->can('same_value')->( 'mountpoint',     '/srv',        '/SRV' ), 'the rest exactly' );
ok( $Z->can('same_value')->( 'refreservation',  '10838245376', 'auto' ), 'refreservation auto, as worked out' );
ok( !$Z->can('same_value')->( 'refreservation', 'none',        'auto' ), 'but not none' );
ok( !$Z->can('same_value')->( 'compression',    undef,         'zstd' ), 'unset differs' );

foreach my $good (qw(zroot zroot/srv zroot/srv/pg_16 tank/a:b.c-d)) {
	ok( $Z->can('valid_name')->($good), 'dataset ' . $good );
}
foreach my $bad ( 'zroot/', '/zroot', 'zroot/srv@snap', 'zroot//srv', 'zroot/../x', 'zroot/a b', '1pool' ) {
	ok( !$Z->can('valid_name')->($bad), 'bad dataset ' . $bad );
}
ok( $Z->can('valid_property')->('com.example:backup'), 'user property' );
ok( !$Z->can('valid_property')->('Compression'),       'bad property' );
ok( !$Z->can('valid_value')->('-o'),                   'bad value' );
ok( 'zroot/iocage/jails/www' =~ $Z->can('glob_regex')->('zroot/iocage/**'), '** across parts' );
ok( 'zroot/iocage/jails/www' !~ $Z->can('glob_regex')->('zroot/iocage/*'),  '* within a part' );

# collecting
{
	no warnings qw(redefine once);
	my %output = (
		'zpool list -H -o name'                                       => "zroot\n",
		'zfs list -H -p -o name,type,mountpoint -t filesystem,volume' =>
			"zroot\tfilesystem\t/zroot\nzroot/srv\tfilesystem\t/srv\nzroot/vm\tvolume\t-\nzroot/iocage/x\tfilesystem\t/iocage/x\n",
		'zfs get -H -p -o name,property,value,source -s local,received -t filesystem,volume all' =>
			"zroot/srv\tcompression\tzstd\tlocal\nzroot/vm\tvolsize\t1073741824\tlocal\nzroot/iocage/x\tatime\toff\tlocal\n",
		'zfs get -H -p -o name,property,value,source all zroot/srv' =>
			"zroot/srv\tcompression\tzstd\tlocal\nzroot/srv\tatime\ton\tdefault\n",
	);
	local *System::InvAndConf::Util::run_command               = sub { return $output{ join( ' ', @_ ) } };
	local *System::InvAndConf::Util::run_command_status        = sub { return ( '', 0 ) };
	local *System::InvAndConf::Storage::Inventory::ZFS::loaded = sub { return 1 };

	my $all = $Z->collect( ignore => ['zroot/iocage/**'] );
	is_deeply( $all->{pools},                             ['zroot'],                            'pools' );
	is_deeply( [ sort( keys( %{ $all->{datasets} } ) ) ], [ 'zroot', 'zroot/srv', 'zroot/vm' ], 'ignored left out' );
	is_deeply( $all->{datasets}{'zroot/srv'}{properties}, { compression => 'zstd' },            'only set properties' );
	is( $all->{datasets}{'zroot/vm'}{type}, 'volume', 'type' );

	my $some = $Z->collect( names => [ 'zroot/srv', 'zroot/nope' ] );
	is_deeply( [ keys( %{ $some->{datasets} } ) ], ['zroot/srv'], 'only those named and there' );
	is( $some->{datasets}{'zroot/srv'}{sources}{atime}, 'default', 'every property, with sources' );

	local *System::InvAndConf::Storage::Inventory::ZFS::loaded = sub { return 0 };
	is_deeply( $Z->collect, { loaded => 0, pools => [], datasets => {} }, 'nothing run if not loaded' );
}

# config checks
my $check = sub { return $M->check_config(@_) };
is_deeply(
	[
		$check->(
			{
				datasets => {
					'zroot/srv'     => { properties => { compression => 'zstd', recordsize => '16K' } },
					'zroot/vm/a'    => { type       => 'volume', properties => { volsize => '40G' } },
					'zroot/srv/old' => { state      => 'absent' },
					'zroot/srv/b'   => { inherit    => ['compression'] },
				}
			}
		)
	],
	[],
	'fine'
);
foreach my $bad (
	[ [], qr/it is not a hash/ ],
	[ { pools        => {} },                                   qr/unknown key "pools"/ ],
	[ { allow_remove => 2 },                                    qr/allow_remove is not true or false/ ],
	[ { datasets     => { 'zroot/a b' => {} } },                qr/dataset name "zroot\/a b"/ ],
	[ { datasets     => { 'zroot/a' => { state => 'gone' } } }, qr/state of dataset zroot\/a "gone"/ ],
	[
		{ datasets => { 'zroot/a' => { state => 'absent', type => 'volume' } } },
		qr/type of dataset zroot\/a is only for present/
	],
	[ { datasets => { 'zroot/a' => { type => 'snapshot' } } }, qr/must be filesystem or volume/ ],
	[
		{ datasets => { 'zroot/a' => { properties => { encryption => 'on' } } } },
		qr/encrypted datasets are not yet/
	],
	[
		{ datasets => { 'zroot/a' => { properties => { recordsize => 'big' } } } },
		qr/recordsize of dataset zroot\/a is not a size/
	],
	[
		{ datasets => { 'zroot/a' => { properties => { volsize => '1G' } } } },
		qr/volsize of dataset zroot\/a is only for volumes/
	],
	[
		{ datasets => { 'zroot/a' => { properties => { atime => 'off' }, inherit => ['atime'] } } },
		qr/both set and inherited/
	],
	[ { datasets => { 'zroot/a' => { colour => 1 } } }, qr/has an unknown key "colour"/ ],
	)
{
	like( join( ', ', $check->( $bad->[0] ) ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ [], qr/it is not a hash/ ],...)

# planning, from made up facts
my $facts = {
	root => 1,
	zfs  => {
		loaded   => 1,
		pools    => ['zroot'],
		datasets => {
			'zroot/srv' => {
				type       => 'filesystem',
				mountpoint => '/srv',
				properties =>
					{ compression => 'lz4', atime => 'off', recordsize => '131072', casesensitivity => 'sensitive' },
				sources =>
					{ compression => 'local', atime => 'local', recordsize => 'default', casesensitivity => '-' },
			},
			'zroot/vm/a' => {
				type       => 'volume',
				mountpoint => '-',
				properties => { volsize => '42949672960' },
				sources    => { volsize => 'local' },
			},
			'zroot/srv/old'  => { type => 'filesystem', mountpoint => '/srv/old', properties => {}, sources => {} },
			'zroot/srv/kids' =>
				{ type => 'filesystem', mountpoint => '/srv/kids', properties => {}, sources => {} },
			'zroot/var/db' => { type => 'filesystem', mountpoint => '/var/db', properties => {}, sources => {} },
		},
	},
	all => {
		'zroot'              => { type => 'filesystem', mountpoint => '/zroot' },
		'zroot/ROOT/default' => { type => 'filesystem', mountpoint => '/' },
		'zroot/srv'          => { type => 'filesystem', mountpoint => '/srv' },
		'zroot/srv/old'      => { type => 'filesystem', mountpoint => '/srv/old' },
		'zroot/srv/kids'     => { type => 'filesystem', mountpoint => '/srv/kids' },
		'zroot/var/db'       => { type => 'filesystem', mountpoint => '/var/db' },
		'zroot/var/db/agent' => { type => 'filesystem', mountpoint => '/var/db/agent' },
	},
	dependents => {
		'zroot/srv/old'  => [],
		'zroot/srv/kids' => ['zroot/srv/kids@daily'],
		'zroot/var/db'   => ['zroot/var/db/agent']
	},
};
# force and allow_remove go in the config, the rest, such as protect, to plan
my $plan_of = sub {
	my ( $datasets, %opts ) = @_;
	my %config = ( datasets => $datasets );
	foreach my $flag (qw(force allow_remove)) {
		$config{$flag} = delete( $opts{$flag} ) if exists( $opts{$flag} );
	}
	my $made = $M->plan( config => \%config, facts => $facts, %opts );
	plan_ok( $made, 'the plan is well formed' );
	return $made;
}; ## end $plan_of = sub
my $commands_of = sub {
	return [ map { join( ' ', @{ $_->{command} } ) } @{ $_[0]{steps} } ];
};

my $plan = $plan_of->(
	{
		'zroot/srv'        => { properties => { compression => 'zstd', recordsize => '128K' }, inherit => ['atime'] },
		'zroot/srv/new/pg' => { properties => { recordsize  => '16K',  mountpoint => '/var/db/postgres' } },
		'zroot/vm/b'       => { type       => 'volume', properties => { volsize => '10G', volblocksize => '16K' } },
		'zroot/srv/old'    => { state      => 'absent' },
	},
	allow_remove => 1
);
is_deeply(
	$commands_of->($plan),
	[
		'zfs create -p -V 10G -o volblocksize=16K zroot/vm/b',
		'zfs create -p -o mountpoint=/var/db/postgres -o recordsize=16K zroot/srv/new/pg',
		'zfs set compression=zstd zroot/srv',
		'zfs inherit atime zroot/srv',
		'zfs destroy zroot/srv/old',
	],
	'create, set, inherit, then destroy, sizes compared as bytes'
);
is( $plan->{steps}[0]{env}{LC_ALL}, 'C',                     'env' );
is( $plan->{steps}[0]{group},       $plan->{steps}[0]{item}, 'grouped by dataset' );
is_deeply( $plan->{skipped}, [], 'nothing skipped' );

$plan = $plan_of->(
	{
		'zroot/crypt'       => { properties => { casesensitivity => 'insensitive' } },
		'zroot/crypt/a'     => {},
		'zroot/crypt/a/b/c' => {},
		'zroot/srv/x'       => {},
	}
);
is_deeply(
	{ map { $_->{item} => $_->{needs} } @{ $plan->{steps} } },
	{
		'zroot/crypt'       => undef,
		'zroot/crypt/a'     => 'zroot/crypt',
		'zroot/crypt/a/b/c' => 'zroot/crypt/a',
		'zroot/srv/x'       => undef
	},
	'a create needs that of its nearest ancestor made too, so -p never makes it bare'
);
is_deeply(
	{ map { $_->{item} => $_->{mountpoint} } @{ $plan->{steps} } },
	{
		'zroot/crypt'       => '/zroot/crypt',
		'zroot/crypt/a'     => '/zroot/crypt/a',
		'zroot/crypt/a/b/c' => '/zroot/crypt/a/b/c',
		'zroot/srv/x'       => '/srv/x'
	},
	'where each will be mounted, as it inherits it'
);

$plan = $plan_of->( { 'zroot/srv' => { inherit => ['recordsize'] } } );
is_deeply( $commands_of->($plan), [], 'not set here, nothing to inherit' );

$plan = $plan_of->( { 'zroot/srv' => { properties => { casesensitivity => 'insensitive' } } } );
like( $plan->{skipped}[0]{why}, qr/can only be set when the dataset is made/, 'creation only refused' );

$plan = $plan_of->( { 'zroot/srv' => { type => 'volume' } } );
like( $plan->{skipped}[0]{why}, qr/is a filesystem, not a volume/, 'type mismatch' );

$plan = $plan_of->( { 'zroot/vm/a' => { type => 'volume', properties => { volsize => '20G' } } } );
like( $plan->{skipped}[0]{why}, qr/shrinking a volume needs force/, 'shrinking refused' );
$plan = $plan_of->( { 'zroot/vm/a' => { type => 'volume', properties => { volsize => '20G' } } }, force => 1 );
is_deeply( $commands_of->($plan), ['zfs set volsize=20G zroot/vm/a'], 'unless forced' );
$plan = $plan_of->( { 'zroot/vm/a' => { type => 'volume', properties => { volsize => '80G' } } } );
is_deeply( $commands_of->($plan), ['zfs set volsize=80G zroot/vm/a'], 'growing is fine' );

$plan = $plan_of->( { 'zroot/vm/c' => { type => 'volume' } } );
like( $plan->{skipped}[0]{why}, qr/a new volume needs a volsize/, 'new volume needs volsize' );

$plan = $plan_of->( { 'tank/x' => {} } );
like( $plan->{skipped}[0]{why}, qr/pool tank is not imported/, 'pool not imported' );

$plan = $plan_of->( { 'zroot/srv/old' => { state => 'absent' } } );
is( $plan->{skipped}[0]{fail}, 0, 'absent without allow_remove does not fail' );

$plan = $plan_of->( { 'zroot/srv/kids' => { state => 'absent' } }, allow_remove => 1 );
like( $plan->{skipped}[0]{why}, qr/has children or snapshots, zroot\/srv\/kids\@daily/, 'children refused' );
$plan = $plan_of->( { 'zroot/srv/kids' => { state => 'absent' } }, allow_remove => 1, force => 1 );
is_deeply( $commands_of->($plan), ['zfs destroy -r zroot/srv/kids'], 'unless forced, with -r' );

foreach my $never (
	[ 'zroot',              qr/root dataset of its pool/ ],
	[ 'zroot/ROOT/default', qr/boot environment/ ],
	[ 'zroot/var/db',       qr/holds \/var\/db\/agent/ ],
	)
{
	$facts->{zfs}{datasets}{ $never->[0] } //=
		{ type => 'filesystem', mountpoint => '/', properties => {}, sources => {} };
	$facts->{dependents}{ $never->[0] } //= [];
	$plan = $plan_of->(
		{ $never->[0] => { state => 'absent' } },
		allow_remove => 1,
		force        => 1,
		protect      => ['/var/db/agent']
	);
	like( $plan->{skipped}[0]{why}, $never->[1], 'never destroyed: ' . $never->[0] );
} ## end foreach my $never ( [ 'zroot', qr/root dataset of its pool/...])

# a legacy dataset, mounted through fstab, known only by the mount table
{
	my $legacy = 'zroot/legacy';
	local $facts->{all}{$legacy} = { type => 'filesystem', mountpoint => 'legacy' };
	local $facts->{zfs}{datasets}{$legacy}
		= { type => 'filesystem', mountpoint => 'legacy', properties => {}, sources => {} };
	local $facts->{dependents}{$legacy} = [];
	local $facts->{mounted}             = { $legacy => ['/var/db/agent'] };
	my $config = { $legacy => { state => 'absent' } };
	$plan = $plan_of->( $config, allow_remove => 1, protect => ['/var/db/agent'] );
	like(
		$plan->{skipped}[0]{why},
		qr/zroot\/legacy holds \/var\/db\/agent/,
		'a legacy dataset mounted on a protected path kept'
	);
	$facts->{mounted} = {};
	$plan = $plan_of->( $config, allow_remove => 1 );
	is_deeply( $commands_of->($plan), ['zfs destroy zroot/legacy'], 'and destroyed when not mounted' );
	$facts->{mounted} = undef;
	$plan = $plan_of->( $config, allow_remove => 1 );
	like(
		$plan->{skipped}[0]{why},
		qr/is legacy, and what is mounted could not be read/,
		'kept when that is not known'
	);
}

$plan = $plan_of->( { 'zroot/srv' => { properties => { compression => 'zstd' } } }, dry_run => 1 );
is_deeply( $plan->{steps}, [], 'dry run runs nothing' );
is( scalar( @{ $plan->{not_run} } ), 1, 'but lists it' );

ok( !eval { $M->plan( config => { datasets => {} }, facts => { %{$facts}, zfs => { loaded => 0 } } ); 1 },
	'ZFS must be loaded' );
like( $EVAL_ERROR, qr/ZFS is not loaded/, 'saying so' );
ok( !eval { $M->plan( config => { datasets => {} }, facts => { %{$facts}, root => 0 } ); 1 }, 'needs root' );
ok( eval { $M->plan( config => { datasets => {} }, facts => { %{$facts}, root => 0 }, dry_run => 1 ); 1 },
	'unless a dry run' );

# the datasets as rows of an inventory
{
	no warnings qw(redefine);
	local *System::InvAndConf::Storage::Inventory::ZFS::collect = sub {
		return {
			loaded   => 1,
			pools    => ['zroot'],
			datasets => {
				'zroot/srv' => {
					type       => 'filesystem',
					mountpoint => '/srv',
					properties => { compression => 'zstd' },
					sources    => { compression => 'local' }
				},
				'zroot' => { type => 'filesystem', mountpoint => 'none' },
			}
		};
	}; ## end *System::InvAndConf::Storage::Inventory::ZFS::collect = sub
	my $inventory = System::InvAndConf::Storage::Inventory::ZFS->inventory;
	is_deeply(
		$inventory->{items},
		[
			{
				name       => 'zroot',
				type       => 'filesystem',
				mountpoint => 'none',
				raw        => { properties => {}, sources => {} }
			},
			{
				name       => 'zroot/srv',
				type       => 'filesystem',
				mountpoint => '/srv',
				raw        => { properties => { compression => 'zstd' }, sources => { compression => 'local' } }
			},
		],
		'inventory, the datasets as rows, by name, properties and their sources in raw'
	);
	is( $inventory->{loaded}, 1, 'with what collect gives' );
	local *System::InvAndConf::Storage::Inventory::ZFS::collect
		= sub { return { loaded => 0, pools => [], datasets => {} } };
	is_deeply( System::InvAndConf::Storage::Inventory::ZFS->inventory->{items}, [], 'no rows without ZFS' );
}

done_testing();
