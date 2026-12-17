#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path  qw(make_path);
use File::Temp  qw(tempdir);
use File::Slurp qw(write_file read_file);
use JSON;
use System::InvAndConf::Util;
use System::InvAndConf::Test qw(plan_ok fake_commands);
use System::InvAndConf::Storage::Inventory::Mounts;
use System::InvAndConf::Storage::Inventory::Mounts::backends::FreeBSD;
use System::InvAndConf::Storage::Config::Mounts;
use System::InvAndConf::Storage::Config::Mounts::backends::Linux;
use System::InvAndConf::Storage::Config::Mounts::backends::FreeBSD;
use System::InvAndConf::Steps;

my $M   = 'System::InvAndConf::Storage::Config::Mounts';
my $tmp = tempdir( CLEANUP => 1 );

# collecting on Linux from a made up tree
{
	local $System::InvAndConf::Util::ROOT = $tmp;
	make_path( "$tmp/etc/systemd/system", "$tmp/proc/self", "$tmp/run/systemd/system", "$tmp/srv/have" );
	write_file( "$tmp/etc/fstab",        "UUID=abc / ext4 defaults 0 1\nnas:/srv /srv/nfs nfs ro 0 0\n" );
	write_file( "$tmp/proc/self/mounts", "/dev/sda1 / ext4 rw,relatime 0 0\nnas:/srv /srv/nfs nfs4 ro 0 0\n" );
	write_file( "$tmp/proc/swaps",       "Filename Type Size Used Priority\n/dev/sda3 partition 2097148 0 -2\n" );
	write_file( "$tmp/etc/systemd/system/srv-data.mount", "[Mount]\nWhat=/dev/sdb1\nWhere=/srv/data\n" );
	write_file( "$tmp/etc/systemd/system/dev-sdc1.swap",  "[Swap]\nWhat=/dev/sdc1\n" );
	symlink( '/dev/null', "$tmp/etc/systemd/system/srv-masked.mount" );

	my $linux = System::InvAndConf::Storage::Inventory::Mounts->collect( os => 'linux' );
	is( $linux->{fstab_path}, '/etc/fstab', 'host fstab' );
	is_deeply( [ map { $_->{mountpoint} } @{ $linux->{entries} } ], [ '/', '/srv/nfs' ], 'entries' );
	is_deeply( [ map { $_->{mountpoint} } @{ $linux->{mounted} } ], [ '/', '/srv/nfs' ], 'mounted' );
	is_deeply( $linux->{swap},                                      ['/dev/sda3'], 'swap' );
	is( $linux->{systemd}, 1, 'systemd' );
	is_deeply(
		$linux->{units},
		{
			'mount:/srv/data' => '/etc/systemd/system/srv-data.mount',
			'swap:/dev/sdc1'  => '/etc/systemd/system/dev-sdc1.swap'
		},
		'units not from fstab, masked left out'
	);
	is_deeply(
		[ map { [ @{$_}{qw(kind mountpoint mounted mounted_from)} ] } @{ $linux->{items} } ],
		[ map { [ 'mount', $_->{mountpoint}, 1, $_->{source} ] } @{ $linux->{mounted} } ],
		'items, the entries as rows, with what is mounted there'
	);
	my $no_jails
		= System::InvAndConf::Storage::Inventory::Mounts->collect( os => 'linux', target => { jail => 'www' } );
	like( $no_jails->{error}, qr/only on FreeBSD/, 'no jails on Linux' );
	is( $no_jails->{items}, undef, 'so no items, as they can not be told' );
}

# the file a FreeBSD jail is started from, as rc.d/jail picks it, and
# what jail -e gives for it
{
	my $FB        = 'System::InvAndConf::Storage::Inventory::Mounts::backends::FreeBSD';
	my $conf_root = tempdir( CLEANUP => 1 );
	my %rc_conf   = ( jail_web_1_conf => "/usr/local/etc/web.conf\n" );
	no warnings qw(redefine once);
	local *System::InvAndConf::Util::run_command = sub {
		my ( $command, @args ) = @_;
		return undef if $command ne 'sysrc';
		return $rc_conf{ $args[1] };
	};
	local $System::InvAndConf::Util::ROOT = $conf_root;
	make_path( "$conf_root/etc/jail.conf.d", "$conf_root/usr/local/etc" );
	write_file( "$conf_root/usr/local/etc/web.conf",    "web-1 {}\n" );
	write_file( "$conf_root/etc/jail.db.conf",          "db {}\n" );
	write_file( "$conf_root/etc/jail.conf.d/mail.conf", "mail {}\n" );
	is( $FB->can('jail_conf')->('web-1'),
		'/usr/local/etc/web.conf', 'jail_NAME_conf, its name made of letters, digits, and _' );
	is( $FB->can('jail_conf')->('db'), '/etc/jail.db.conf', '/etc/jail.NAME.conf' );
	is( $FB->can('jail_conf')->('mail'),
		'/etc/jail.conf.d/mail.conf', 'the jail.conf.d file, if jail.conf does not include the dir' );
	write_file( "$conf_root/etc/jail.conf", ".include \"/etc/jail.conf.d/*.conf\";\n" );
	is( $FB->can('jail_conf')->('mail'), '/etc/jail.conf', 'jail.conf, if it includes the dir' );
	is( $FB->can('jail_conf')->('www'),  '/etc/jail.conf', 'jail.conf, without a file of its own' );
	$rc_conf{jail_conf} = "/usr/local/etc/jails.conf\n";
	is( $FB->can('jail_conf')->('www'), '/usr/local/etc/jails.conf', 'jail_conf in rc.conf' );

	my $exhibit
		= "name=www\x1fpath=/jails/www\x1fmount.fstab=\"/etc/fstab www\"\x1fexec.start=\"/bin/sh /etc/rc\"\x1fpersist\n"
		. "name=db\x1fpath=/jails/db\x1fhost.hostname='say \"hi\"'\x1fmount.fstab=/etc/fstab.db\n";
	is_deeply(
		$FB->can('parse_jail_exhibit')->( $exhibit, 'www' ),
		{
			name          => 'www',
			path          => '/jails/www',
			'mount.fstab' => '/etc/fstab www',
			'exec.start'  => '/bin/sh /etc/rc',
			persist       => '',
		},
		'jail -e, quotes taken off, a parameter without a value empty'
	);
	is( $FB->can('parse_jail_exhibit')->( $exhibit, 'db' )->{'host.hostname'},
		'say "hi"', 'single quotes around double' );
	is( $FB->can('parse_jail_exhibit')->( "name=a\x1fx=\"q\\\"t\\\\\"\n", 'a' )->{x}, 'q"t\\', 'escapes undone' );
	is( $FB->can('parse_jail_exhibit')->( $exhibit, 'mail' ), undef, 'a jail not there' );
	is( $FB->can('parse_jail_exhibit')->( undef, 'www' ), undef, 'no output' );
}

# collecting on FreeBSD, with a jail
{
	no warnings qw(redefine once);
	my %output = (
		'mount --libxo json -p' => JSON->new->encode(
			{
				mount => {
					fstab => [
						{ device => '/dev/ada0p2', mntpoint => '/', fstype => 'ufs', opts => 'rw' },
						{ device => '/data/www', mntpoint => '/jails/www/srv/data', fstype => 'nullfs', opts => 'rw' },
					]
				}
			}
		),
		'swapctl -l'                   => "Device:       1024-blocks     Used:\n/dev/ada0p3.eli   2097152         0\n",
		'jls --libxo json -j www path' =>
			JSON->new->encode( { 'jail-information' => { jail => [ { path => '/jails/www' } ] } } ),
		'jls --libxo json -j nofstab path' =>
			JSON->new->encode( { 'jail-information' => { jail => [ { path => '/jails/nofstab' } ] } } ),
		'jls --libxo json -j old path' =>
			JSON->new->encode( { 'jail-information' => { jail => [ { path => '/jails/old' } ] } } ),
		'sysrc -n jail_conf'             => "/etc/jail.conf\n",
		"jail -f /etc/jail.conf -e \x1f" => "name=www\x1fpath=/jails/www\x1fmount.fstab=/etc/fstab.www\x1fpersist\n"
			. "name=nofstab\x1fpath=/jails/nofstab\n",
	);
	local *System::InvAndConf::Util::run_command_status = fake_commands( \%output );
	local $System::InvAndConf::Util::ROOT        = "$tmp/freebsd";
	make_path("$tmp/freebsd/etc");
	write_file( "$tmp/freebsd/etc/fstab.www", "/data/www /jails/www/srv/data nullfs rw 0 0\n" );
	# its own file, which jail -e fails on, as on FreeBSD 12
	write_file( "$tmp/freebsd/etc/jail.old.conf", "old {}\n" );

	my $www = System::InvAndConf::Storage::Inventory::Mounts->collect( os => 'freebsd', target => { jail => 'www' } );
	is( $www->{fstab_path},         '/etc/fstab.www', 'jail fstab from mount.fstab, via jail -e' );
	is( $www->{root},               '/jails/www',     'jail root' );
	is( $www->{entries}[0]{device}, '/data/www',      'jail entries' );
	is_deeply( $www->{swap}, ['/dev/ada0p3.eli'], 'swapctl parsed' );
	is_deeply(
		$www->{items},
		[
			{
				kind         => 'mount',
				mountpoint   => '/srv/data',
				device       => '/data/www',
				fstype       => 'nullfs',
				options      => 'rw',
				dump         => 0,
				pass         => 0,
				mounted      => 1,
				mounted_from => '/data/www',
			}
		],
		'jail items, mount points as seen inside it'
	);
	my $swap_items = System::InvAndConf::Storage::Inventory::Mounts::items(
		{
			entries => [ { device => '/dev/ada0p3', mountpoint => 'none', fstype => 'swap', options => 'sw' } ],
			swap    => []
		}
	);
	is_deeply( [ @{ $swap_items->[0] }{qw(kind mounted)} ], [ 'swap', 0 ], 'swap not on' );
	my $unread_items = System::InvAndConf::Storage::Inventory::Mounts::items(
		{
			entries => [
				{ device => '/dev/ada0p3', mountpoint => 'none', fstype => 'swap', options => 'sw' },
				{ device => '/dev/ada0p2', mountpoint => '/srv', fstype => 'ufs',  options => 'rw' }
			],
			mounted => undef,
			swap    => undef
		}
	);
	is_deeply( [ map { $_->{mounted} } @{$unread_items} ], [ undef, undef ], 'not known if not read' );
	is_deeply(
		System::InvAndConf::Storage::Inventory::Mounts->collect( os => 'freebsd', target => { jail => 'nofstab' } )
			->{items},
		[],
		'a jail without an fstab of its own has no items'
	);
	is(
		System::InvAndConf::Storage::Inventory::Mounts->collect( os => 'freebsd', target => { jail => 'stopped' } )
			->{items},
		undef,
		'one that can not be read, items not known'
	);
	my $old = System::InvAndConf::Storage::Inventory::Mounts->collect( os => 'freebsd', target => { jail => 'old' } );
	is_deeply(
		[ $old->{items}, $old->{error} ],
		[ undef,         'jail -e could not read /etc/jail.old.conf for jail old, which needs FreeBSD 13.0 or later' ],
		'jail -e failing, items not known'
	);
	my $M_inventory = 'System::InvAndConf::Storage::Inventory::Mounts';
	is_deeply(
		$M_inventory->oslvm_options( { kind => 'jail', name => 'www', running => 1 } ),
		{ target => { jail => 'www' } },
		'a running jail reached by target'
	);
	is( $M_inventory->oslvm_options( { kind => 'jail', name => 'www',   running => 0 } ), undef, 'not one stopped' );
	is( $M_inventory->oslvm_options( { kind => 'lxc',  name => 'build', running => 1 } ), undef, 'nor a container' );
	ok(
		!eval {
			System::InvAndConf::Storage::Inventory::Mounts->collect( os => 'freebsd', target => { jail => '-x' } );
			1;
		},
		'a jail name not valid dies'
	);
	like(
		System::InvAndConf::Storage::Inventory::Mounts->collect( os => 'freebsd', target => { jail => 'nofstab' } )
			->{error},
		qr/no mount.fstab/,
		'a jail needs mount.fstab'
	);
	like(
		System::InvAndConf::Storage::Inventory::Mounts->collect( os => 'freebsd', target => { jail => 'stopped' } )
			->{error},
		qr/not running/,
		'a jail must be running'
	);
}

# config checks
my $check = sub { return $M->check_config(@_) };
is_deeply(
	[
		$check->(
			{
				mounts => {
					'/srv/nfs' => { device => 'nas:/srv', fstype => 'nfs', options => 'ro,soft' },
					'/old'     => { state  => 'absent' },
				},
				swap  => { '/dev/ada0p3.eli' => {}, 'UUID=abc' => { state => 'absent' } },
				jails => { www => { mounts => { '/srv' => { device => '/data/www', fstype => 'nullfs' } } } },
			}
		)
	],
	[],
	'fine'
);
foreach my $bad (
	[ [], qr/it is not a hash/ ],
	[ { tmpfs  => {} },                                                qr/unknown key "tmpfs"/ ],
	[ { force  => [] },                                                qr/force is not true or false/ ],
	[ { mounts => { 'srv' => {} } },                                   qr/mount point "srv" is not valid/ ],
	[ { mounts => { '/srv' => { state => 'up' } } },                   qr/state of mount \/srv "up"/ ],
	[ { mounts => { '/srv' => {} } },                                  qr/mount \/srv needs a device.*needs a fstype/ ],
	[ { mounts => { '/srv' => { device => 'x', fstype => 'swap' } } }, qr/is swap, which goes under swap/ ],
	[
		{ mounts => { '/srv' => { device => 'x', fstype => 'nfs', pass => 10 } } },
		qr/pass of mount \/srv must be 0 to 9/
	],
	[ { mounts => { '/srv' => { device => 'x', fstype => 'nfs', colour => 1 } } }, qr/has an unknown key "colour"/ ],
	[ { swap   => { 'swap0' => {} } },                         qr/swap device "swap0" is not valid/ ],
	[ { swap   => { '/dev/x' => { state => 'off' } } },        qr/state of swap \/dev\/x "off"/ ],
	[ { jails  => { www => { swap => {} } } },                 qr/jail www has an unknown key "swap"/ ],
	[ { jails  => { www => { mounts => { '/srv' => {} } } } }, qr/mount \/srv in jail www needs a device/ ],
	)
{
	like( join( ', ', $check->( $bad->[0] ) ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ [], qr/it is not a hash/ ],...)

ok( $M->can('protected')->( '/var/db',   ['/var/db/agent'] ),  'holding a protected path' );
ok( $M->can('protected')->( '/',         [] ),                 'root always' );
ok( !$M->can('protected')->( '/srv/nfs', [ '/var', '/usr' ] ), 'others not' );

# planning, from made up facts
my $host = sub {
	my (%extra) = @_;
	return {
		fstab_path => '/etc/fstab',
		fstab      => "UUID=abc / ext4 defaults 0 1\nnas:/srv /srv/nfs nfs ro 0 0\n/dev/sda3 none swap sw 0 0\n",
		root       => '',
		mounted    => [
			{ source => '/dev/sda1', mountpoint => '/',        fstype => 'ext4', options => 'rw' },
			{ source => 'nas:/srv',  mountpoint => '/srv/nfs', fstype => 'nfs4', options => 'ro' },
			{ source => 'nas:/tmp',  mountpoint => '/srv/tmp', fstype => 'nfs4', options => 'rw' },
		],
		swap    => ['/dev/sda3'],
		systemd => 1,
		units   => { 'mount:/srv/data' => '/etc/systemd/system/srv-data.mount' },
		error   => undef,
		%extra,
	};
}; ## end $host = sub
my $facts = sub {
	my (%extra) = @_;
	my $collected = $host->(%extra);
	$collected->{entries} = [ System::InvAndConf::Storage::Fstab::parse( $collected->{fstab} ) ];
	return { os => 'linux', root => 1, host => $collected, jails => {} };
};
# force and allow_remove go in the config, the rest, such as protect, to plan
my $plan_of = sub {
	my ( $config, %opts ) = @_;
	$config = { %{$config} };
	foreach my $flag (qw(force allow_remove)) {
		$config->{$flag} = delete( $opts{$flag} ) if exists( $opts{$flag} );
	}
	my $made = $M->plan( os => 'linux', config => $config, facts => $facts->(), %opts );
	plan_ok( $made, 'the plan is well formed' );
	return $made;
}; ## end $plan_of = sub
my $steps_of = sub {
	return [ map { $_->{name} . ' ' . ( $_->{path} // join( ' ', @{ $_->{command} } ) ) } @{ $_[0]{steps} } ];
};

# not knowing what is mounted or swapped on, the checks against it mean
# nothing, so all is refused, even a forced change of the root device
{
	my $unread = $M->plan(
		os     => 'linux',
		config => {
			mounts       => { '/'         => { device => '/dev/sdb2', fstype => 'ext4', pass => 1 } },
			swap         => { '/dev/sda3' => { state  => 'absent' } },
			force        => 1,
			allow_remove => 1,
		},
		facts => $facts->( mounted => undef, swap => undef )
	);
	plan_ok( $unread, 'the plan is well formed' );
	is_deeply( $steps_of->($unread), [], 'not knowing what is mounted, nothing done' );
	is_deeply(
		[ map { [ $_->{kind}, $_->{name}, $_->{fail} ] } @{ $unread->{skipped} } ],
		[ [ 'mount', '/', 1 ], [ 'swap', '/dev/sda3', 1 ] ],
		'each refused, failing'
	);
}

{
	no warnings qw(redefine once);
	local *System::InvAndConf::Storage::Config::Mounts::backends::Linux::device_exists = sub { return undef };
	my $plan = $plan_of->(
		{
			mounts => {
				'/srv/nfs'  => { device => 'nas:/srv', fstype => 'nfs', options => 'ro' },
				'/srv/new'  => { device => 'nas:/new', fstype => 'nfs', options => 'ro,soft' },
				'/srv/tmp'  => { state  => 'absent' },
				'/srv/data' => { device => '/dev/sdb1', fstype => 'ext4' },
			}
		},
		allow_remove => 1
	);
	is_deeply(
		$steps_of->($plan),
		[
			'edit /etc/fstab',
			'reload systemctl daemon-reload',
			'umount umount /srv/tmp',
			'mkdir /srv/new',
			'mount mount /srv/new'
		],
		'fstab, reload, unmount, make, mount'
	);
	like( $plan->{steps}[0]{content}, qr{^nas:/new\t/srv/new\tnfs\tro,soft\t0\t0$}m, 'new line' );
	unlike( $plan->{steps}[0]{content}, qr{/srv/tmp}, 'absent not in fstab' );
	is( $plan->{steps}[4]{needs}, 'fstab:/etc/fstab', 'mounting needs the fstab' );
	is( $plan->{steps}[0]{group}, 'fstab:/etc/fstab', 'which is its group' );
	is_deeply(
		[ map { $_->{name} . ': ' . $_->{why} } @{ $plan->{skipped} } ],
		['/srv/data: defined by the systemd unit /etc/systemd/system/srv-data.mount'],
		'a unit\'s mount point refused'
	);
	is( $plan->{skipped}[0]{fail}, 1, 'failing' );
	is_deeply( $plan->{steps}[1]{env}{LC_ALL}, 'C', 'commands get an env' );

	# nothing to do
	$plan = $plan_of->( { mounts => { '/srv/nfs' => { device => 'nas:/srv', fstype => 'nfs', options => 'ro' } } } );
	is_deeply( $steps_of->($plan), [], 'already so' );

	# options changed while mounted
	$plan
		= $plan_of->( { mounts => { '/srv/nfs' => { device => 'nas:/srv', fstype => 'nfs', options => 'ro,soft' } } } );
	is_deeply(
		$steps_of->($plan),
		[ 'edit /etc/fstab', 'reload systemctl daemon-reload', 'remount mount -o remount /srv/nfs' ],
		'remounted for new options'
	);

	# device changed while mounted
	$plan = $plan_of->( { mounts => { '/srv/nfs' => { device => 'nas2:/srv', fstype => 'nfs', options => 'ro' } } } );
	like(
		$plan->{skipped}[0]{why},
		qr/mounted from nas:\/srv, so changing it to nas2:\/srv needs force/,
		'device change refused'
	);
	is_deeply( $steps_of->($plan), [], 'nothing done' );
	$plan = $plan_of->(
		{ mounts => { '/srv/nfs' => { device => 'nas2:/srv', fstype => 'nfs', options => 'ro' } } },
		force => 1
	);
	is_deeply(
		$steps_of->($plan),
		[ 'edit /etc/fstab', 'reload systemctl daemon-reload', 'umount umount /srv/nfs', 'mount mount /srv/nfs' ],
		'with force, unmounted and mounted again'
	);
	my ($forced_umount) = grep { $_->{name} eq 'umount' } @{ $plan->{steps} };
	is( $forced_umount->{needs}, 'fstab:/etc/fstab', 'not unmounted if the fstab did not take' );

	# unmounted gets noauto
	$plan = $plan_of->(
		{
			mounts =>
				{ '/srv/nfs' => { device => 'nas:/srv', fstype => 'nfs', options => 'ro', state => 'unmounted' } }
		}
	);
	like( $plan->{steps}[0]{content}, qr{^nas:/srv\t/srv/nfs\tnfs\tro,noauto\t0\t0$}m, 'noauto added' );
	is( $steps_of->($plan)->[-1], 'umount umount /srv/nfs', 'and unmounted' );

	# absent without allow_remove
	$plan = $plan_of->( { mounts => { '/srv/tmp' => { state => 'absent' } } } );
	is( $plan->{skipped}[0]{fail}, 0, 'absent without allow_remove does not fail' );
	is_deeply( $steps_of->($plan), [], 'nor does anything' );

	# protected
	$plan = $plan_of->( { mounts => { '/' => { state => 'absent' } } }, allow_remove => 1 );
	like( $plan->{skipped}[0]{why}, qr/protected/, 'root never just unmounted' );
	$plan = $plan_of->(
		{ mounts => { '/srv/tmp' => { state => 'absent' } } },
		allow_remove => 1,
		protect      => ['/srv/tmp/agent']
	);
	like( $plan->{skipped}[0]{why}, qr/protected/, 'nor what holds a protected path' );

	# swap
	$plan = $plan_of->( { swap => { '/dev/sda3' => { state => 'absent' } } }, allow_remove => 1 );
	like( $plan->{skipped}[0]{why}, qr/the last swap/, 'the last swap kept' );
	is_deeply( $steps_of->($plan), [], 'and left in fstab' );
	$plan = $plan_of->( { swap => { '/dev/sda3' => { state => 'absent' } } }, allow_remove => 1, force => 1 );
	is_deeply(
		$steps_of->($plan),
		[ 'edit /etc/fstab', 'reload systemctl daemon-reload', 'swapoff swapoff /dev/sda3' ],
		'with force, off and out of fstab'
	);
	$plan = $plan_of->( { swap => { '/dev/sdb2' => {} } } );
	like( $plan->{steps}[0]{content}, qr{^/dev/sdb2\tnone\tswap\tsw\t0\t0$}m, 'swap line' );
	is( $steps_of->($plan)->[-1], 'swapon swapon /dev/sdb2', 'and swapped on' );

	# swap named by a link to the node the kernel lists, already on
	{
		# _same_device wants the resolved node to exist, which /dev/sda3 may not here
		make_path("$tmp/dev");
		my $sda3_node = "$tmp/dev/sda3";
		write_file( $sda3_node, '' );
		local *System::InvAndConf::Storage::Config::Mounts::backends::Linux::resolve_device = sub {
			my ( $class, $device ) = @_;
			return $sda3_node if $device eq '/dev/mapper/vg-swap' || $device eq '/dev/sda3';
			return $device;
		};
		$plan = $plan_of->( { swap => { '/dev/mapper/vg-swap' => {} } } );
		ok( !grep( { /swapon/ } @{ $steps_of->($plan) } ), 'swap on as its node is not swapped on again' );
		$plan = $plan_of->( { swap => { '/dev/mapper/vg-swap' => { state => 'absent' } } }, allow_remove => 1 );
		like( $plan->{skipped}[0]{why}, qr/the last swap/, 'and is the last swap when taken out' );
	}

	# dry run
	$plan = $plan_of->( { mounts => { '/srv/new' => { device => 'nas:/new', fstype => 'nfs' } } }, dry_run => 1 );
	is_deeply( $plan->{steps}, [], 'dry run runs nothing' );
	is( scalar( @{ $plan->{not_run} } ), 4, 'but lists it' );
	like( $plan->{not_run}[0]{content}, qr{nas:/new\t/srv/new\tnfs\tdefaults}, 'Linux default options' );
}

# a device not found
{
	no warnings qw(redefine once);
	local *System::InvAndConf::Storage::Config::Mounts::backends::Linux::device_exists = sub { return 0 };
	my $plan = $plan_of->( { mounts => { '/srv/new' => { device => 'UUID=nope', fstype => 'ext4' } } } );
	like( $plan->{skipped}[0]{why}, qr/device UUID=nope not found/, 'refused' );
	$plan = $plan_of->( { mounts => { '/srv/new' => { device => 'UUID=nope', fstype => 'ext4' } } }, force => 1 );
	ok( defined( $plan->{steps}[0] ), 'unless forced' );
}

# a FreeBSD jail
{
	my $jail = {
		fstab_path => '/etc/fstab.www',
		fstab      => undef,
		entries    => [],
		root       => '/jails/www',
		mounted    => [],
		swap       => [],
		systemd    => 0,
		units      => {},
		error      => undef,
	};
	my $plan = $M->plan(
		os     => 'freebsd',
		config => {
			jails => {
				www  => { mounts => { '/srv/data' => { device => '/data/www',  fstype => 'nullfs' } } },
				gone => { mounts => { '/srv'      => { device => '/data/gone', fstype => 'nullfs' } } },
			}
		},
		facts => {
			os    => 'freebsd',
			root  => 1,
			host  => { %{ $host->() }, systemd => 0, units => {}, entries => [] },
			jails => { www => $jail, gone => { error => 'jail gone is not running' } }
		},
	);
	is_deeply(
		$steps_of->($plan),
		[
			'write /etc/fstab.www', 'mkdir /jails/www/srv/data',
			'mount mount -F /etc/fstab.www /jails/www/srv/data'
		],
		'jail fstab written, mounted under the jail'
	);
	is( $plan->{steps}[0]{content}, "/data/www\t/jails/www/srv/data\tnullfs\trw\t0\t0\n", 'FreeBSD default options' );
	is_deeply( [ map { $_->{kind} . ' ' . $_->{name} } @{ $plan->{skipped} } ], ['jail gone'], 'a jail not running' );
	is( $plan->{steps}[1]{relative}, '/srv/data', 'its mkdir made under the jail root' );

	# a symlink in the jail, which mount would follow onto the host
	{
		my $fake_root = tempdir( CLEANUP => 1 );
		make_path( $fake_root . '/jails/www', $fake_root . '/etc' );
		symlink( '/etc', $fake_root . '/jails/www/srv' ) or die $OS_ERROR;
		local $System::InvAndConf::Util::ROOT = $fake_root;
		my $linked = $M->plan(
			os     => 'freebsd',
			config =>
				{ jails => { www => { mounts => { '/srv/data' => { device => '/data/www', fstype => 'nullfs' } } } } },
			facts => {
				os    => 'freebsd',
				root  => 1,
				host  => { %{ $host->() }, systemd => 0, units => {}, entries => [] },
				jails => { www                     => $jail }
			},
		);
		is(
			$linked->{skipped}[0]{why},
			'reached through a symlink inside the jail',
			'a jail mountpoint through a symlink refused'
		);
		is_deeply( $linked->{steps}, [], 'and nothing done' );
	}
	ok( !eval { $M->plan( os => 'linux', config => { jails => { www => {} } }, facts => $facts->() ); 1 },
		'jails only on FreeBSD' );
}

# a source that does not resolve, as /dev/root, told by the device of the mountpoint
SKIP: {
	my $root_device = ( stat('/') )[0];
	my ($node)
		= grep { -b $_ && ( stat($_) )[6] == $root_device } glob('/dev/sd* /dev/nvme* /dev/vd* /dev/mmcblk* /dev/dm-*');
	skip( 'no /dev node for the device of /', 2 ) if !defined($node);
	my $backend = 'System::InvAndConf::Storage::Config::Mounts::backends::Linux';
	ok( $M->can('_same_device')->( $backend, '/dev/root', $node, '/' ), '/dev/root matched by the device of /' );
	ok( !$M->can('_same_device')->( $backend, '/dev/root', $node ), 'not without the mountpoint' );
}

# A bind mount, which Linux lists by the block device of its dir, is told
# by the mountpoint having the device and inode of that dir. A symlink to
# it stands in for the mount here, as stat through it gives the same.
{
	my $bind_root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $bind_root;
	make_path( "$bind_root/data", "$bind_root/srv", "$bind_root/other" );
	symlink( "$bind_root/data", "$bind_root/srv/data" ) or die("symlink: $OS_ERROR");
	my $bind_facts = sub {
		return $facts->(
			fstab   => "/data /srv/data none bind 0 0\n",
			mounted => [ { source => '/dev/sda1', mountpoint => '/srv/data', fstype => 'ext4', options => 'rw' } ],
			swap    => [],
			units   => {},
		);
	};
	my $bind_config = { mounts => { '/srv/data' => { device => '/data', fstype => 'none', options => 'bind' } } };
	my $bound       = $M->plan( os => 'linux', config => $bind_config, facts => $bind_facts->() );
	is_deeply( [ $steps_of->($bound), $bound->{skipped} ], [ [], [] ], 'a bind mount already so, nothing to do' );
	unlink("$bind_root/srv/data");
	symlink( "$bind_root/other", "$bind_root/srv/data" ) or die("symlink: $OS_ERROR");
	my $other = $M->plan( os => 'linux', config => $bind_config, facts => $bind_facts->() );
	like( $other->{skipped}[0]{why}, qr/so changing it to \/data needs force/, 'another dir there needs force' );
}

ok( !eval { $M->plan( os => 'linux', config => { mounts => [] }, facts => $facts->() ); 1 }, 'bad config dies' );
ok(
	!eval {
		$M->plan( os => 'linux', config => { mounts => {} }, facts => { %{ $facts->() }, root => 0 } );
		1;
	},
	'needs root'
);

# doing the steps
make_path("$tmp/do");
write_file( "$tmp/do/fstab", "a /a nfs ro 0 0\n" );
my $result = System::InvAndConf::Steps::apply(
	{
		steps => [
			{
				name     => 'edit',
				item     => 'fstab',
				group    => 'fstab',
				path     => "$tmp/do/fstab",
				original => "changed\n",
				content  => "x\n"
			},
			{
				name    => 'mount',
				item    => '/a',
				group   => '/a',
				needs   => 'fstab',
				command => [ '/bin/echo', 'mounted' ]
			},
			{ name => 'mkdir', item => '/b', group => '/b', path => "$tmp/do/b/c" },
			{
				name    => 'mount',
				item    => '/b',
				group   => '/b',
				command => [ '/bin/sh', '-c', 'echo mounted; exit 3' ]
			},
			{ name => 'mount', item => '/b', group => '/b', command => [ '/bin/echo', 'never' ] },
		]
	}
);
is( $result->{ok}, 0, 'not ok' );
is_deeply(
	[ map { $_->{exit} } @{ $result->{steps} } ],
	[ 1, -1, 0, 3, -1 ],
	'a failure blocks what needs it and its own item'
);
like( $result->{steps}[0]{output}, qr/changed since the plan was made/, 'edit checked against the original' );
ok( -d "$tmp/do/b/c", 'dir made' );

done_testing();
