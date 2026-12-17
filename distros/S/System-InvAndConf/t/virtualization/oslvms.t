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
use System::InvAndConf::Virtualization::Inventory::Docker;
use System::InvAndConf::Virtualization::Inventory::Incus;
use System::InvAndConf::OSRelease;
use System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::Linux;
use System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::FreeBSD;
use System::InvAndConf::Virtualization::Inventory::VirtualMachines::backends::Linux;

my $L = 'System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::Linux';
my $F = 'System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::FreeBSD';

my $root = tempdir( CLEANUP => 1 );
my $put  = sub {
	my ( $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};
local $System::InvAndConf::Util::ROOT = $root;

# docker and podman
$put->( '/proc/4242/root/etc/os-release', qq{ID=alpine\nPRETTY_NAME="Alpine Linux v3.20"\n} );
my $digest     = 'sha256:' . ( '9f' x 32 );
my $containers = [
	{
		Id     => 'a' x 64,
		Name   => '/web-cache-1',
		Image  => 'sha256:' . ( '1a' x 32 ),
		Config => {
			Hostname => 'aaaaaaaaaaaa',
			Image    => 'redis:7',
			Labels   => { 'com.docker.compose.project' => 'web' }
		},
		State           => { Running => JSON::true(), Pid => 4242 },
		NetworkSettings => {
			IPAddress => '',
			Networks  => {
				web_default => {
					IPAddress         => '172.18.0.3',
					GlobalIPv6Address => 'fd00:18::3'
				},
				backend => { IPAddress => '172.19.0.2', GlobalIPv6Address => '' },
			},
		},
		GraphDriver => { Data => { MergedDir => '/var/lib/docker/overlay2/abc/merged' } },
	},
	{
		Id     => 'b' x 64,
		Name   => '/old',
		Image  => 'sha256:' . ( '2b' x 32 ),
		Config => { Image   => 'nginx:1.27' },
		State  => { Running => JSON::false(), Pid => 0 },
	},
];
my $oslvms = System::InvAndConf::Virtualization::Inventory::Docker::inspect_oslvms( 'docker', $containers,
	{ 'sha256:' . ( '1a' x 32 ) => $digest } );
is_deeply(
	[ @{ $oslvms->[0] }{qw(name kind image image_digest ip_addresses managed_by running os_release path)} ],
	[
		'web-cache-1', 'docker', 'redis:7', $digest, '172.18.0.3,172.19.0.2,fd00:18::3',
		'compose:web', 1,
		'Alpine Linux v3.20',
		'/var/lib/docker/overlay2/abc/merged'
	],
	'running docker container'
);
is_deeply(
	[ @{ $oslvms->[1] }{qw(name running os_release image_digest ip_addresses)} ],
	[ 'old', 0, undef, undef, '' ],
	'stopped container has no OS release or digest'
);
my $podman = System::InvAndConf::Virtualization::Inventory::Docker::inspect_oslvms(
	'podman',
	[
		{
			Id          => 'c' x 64,
			Name        => 'db',
			ImageName   => 'docker.io/library/postgres:17',
			ImageDigest => $digest,
			State       => { Running => JSON::false() },
			Config      => { Labels  => { 'io.podman.compose.project' => 'app' } },
		}
	]
);
is_deeply(
	[ @{ $podman->[0] }{qw(name image image_digest managed_by)} ],
	[ 'db', 'docker.io/library/postgres:17', $digest, 'compose:app' ],
	'podman container'
);

# lxc
is_deeply(
	$L->can('parse_lxc_info')->(
		"Name:           web\nState:          RUNNING\nPID:            1234\nIP:             10.0.3.5\nIP:             fe80::1\nIP:             fd00::5\n"
	),
	{
		state        => 'RUNNING',
		pid          => 1234,
		ip_addresses => [ '10.0.3.5', 'fd00::5' ]
	},
	'lxc-info'
);

# incus and lxd, containers here, VMs in t/virtual_machines.t
my $incus_instances = [
	{
		name            => 'web',
		type            => 'container',
		status          => 'Running',
		expanded_config => {
			'image.os'            => 'Debian',
			'image.release'       => 'bookworm',
			'image.description'   => 'Debian bookworm amd64 (20260101_05:24)',
			'volatile.base_image' => 'ab' x 32,
		},
		state => {
			pid     => 5150,
			network => {
				eth0 => {
					addresses => [
						{
							family  => 'inet',
							address => '10.10.10.5',
							scope   => 'global'
						},
						{
							family  => 'inet6',
							address => 'fe80::216:3eff:fe00:1',
							scope   => 'link'
						},
					]
				},
				lo => {
					addresses => [
						{
							family  => 'inet',
							address => '127.0.0.1',
							scope   => 'local'
						}
					]
				},
			}
		},
	},
	{
		name            => 'win',
		type            => 'virtual-machine',
		status          => 'Stopped',
		expanded_config => {
			'limits.cpu'           => '0-3',
			'limits.memory'        => '4GiB',
			'volatile.uuid'        => '6f1c2b3a-4d5e-4f60-8a9b-0c1d2e3f4a5d',
			'volatile.eth0.hwaddr' => '00:16:3E:00:00:01',
		},
	},
	{ name => 'old', status => 'Stopped',        config => {} },
	{ name => 'odd', type   => 'something-else', status => 'Running' },
];
my $incus = $L->can('parse_incus_containers')->( 'incus', $incus_instances );
is_deeply(
	[ @{ $incus->[0] }{qw(name kind os_release image_digest ip_addresses running pid)} ],
	[ 'web', 'incus', 'Debian bookworm', 'sha256:' . ( 'ab' x 32 ), '10.10.10.5', 1, 5150 ],
	'incus container'
);
is_deeply( [ map { $_->{name} } @{$incus} ], [ 'web', 'old' ], 'VMs and other types left out, no type a container' );

# nspawn
is_deeply(
	$L->can('parse_machinectl_list')
		->("web container systemd-nspawn debian 12 10.0.0.5\ndb1 vm libvirt-qemu - - -\n"),
	[
		{ name => 'web', class => 'container', service => 'systemd-nspawn' },
		{ name => 'db1', class => 'vm',        service => 'libvirt-qemu' },
	],
	'machinectl list'
);

# jails
my $jails = $F->can('parse_jls')->(
	{
		'__version'        => '2',
		'jail-information' => {
			jail => [
				{
					jid             => 1,
					name            => 'www',
					'host.hostname' => 'www.example.org',
					path            => '/usr/local/bastille/jails/www/root',
					'ip4.addr'      => [ '192.0.2.20', '127.0.1.1' ],
					'ip6.addr'      => [],
					vnet            => 'inherit',
				},
				{
					jid        => 2,
					name       => 'db',
					path       => '/jails/db',
					'ip4.addr' => '',
					vnet       => 'new'
				},
			]
		}
	}
);
is_deeply(
	[ @{ $jails->[0] }{qw(jid name hostname ip_addresses vnet)} ],
	[ 1, 'www', 'www.example.org', ['192.0.2.20'], 0 ],
	'jls jail, loopback left out'
);
is( $jails->[1]{vnet}, 1, 'vnet jail' );
is( $F->can('jail_manager')->( 'www', '/usr/local/bastille/jails/www/root' ), 'bastille', 'bastille jail' );
is( $F->can('jail_manager')->( 'www', '/iocage/jails/www/root' ),             'iocage',   'iocage jail' );
is( $F->can('jail_manager')->( 'db',  '/jails/db' ),                          undef,      'plain jail' );
$put->( '/usr/local/etc/ezjail/db_example_org', "export jail_db_example_org_hostname=\"db.example.org\"\n" );
is( $F->can('jail_manager')->( 'db.example.org', '/usr/jails/db.example.org' ), 'ezjail', 'ezjail jail' );

# jls --libxo json -n, as FreeBSD 15 gives it, trimmed, with string jids,
# VNET jails without IPs of their own, and every other parameter too
my $jls_n
	= '{"__version": "2", "jail-information": {"jail": ['
	. '{"devfs_ruleset":"5","dying":false,"jid":"1","name":"ldap","osrelease":"15.0-RELEASE-p5","path":"/jails/ldap",'
	. '"persist":true,"vnet":"new","allow.mount":false,"host.hostname":"ldap.example.org", "ip4.addr": [],'
	. '"ip4.saddrsel":true, "ip6.addr": [],"ip6.saddrsel":true}, '
	. '{"jid":"311","name":"www","path":"/jails/www","host.hostname":"www.example.org",'
	. ' "ip4.addr": ["192.0.2.30"], "ip6.addr": ["2001:db8::30"]}]}}';
is_deeply(
	$F->can('parse_jls')->( JSON->new->decode($jls_n) ),
	[
		{
			jid          => 1,
			name         => 'ldap',
			hostname     => 'ldap.example.org',
			path         => '/jails/ldap',
			ip_addresses => [],
			vnet         => 1
		},
		{
			jid          => 311,
			name         => 'www',
			hostname     => 'www.example.org',
			path         => '/jails/www',
			ip_addresses => [ '192.0.2.30', '2001:db8::30' ],
			vnet         => 0
		},
	],
	'jls -n, no IPs and no vnet parameter handled'
);
{
	my @ran;
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return undef if $_[0] ne 'jls'; return '/usr/sbin/jls' };
	local *System::InvAndConf::Util::run_command  = sub {
		my $command = join( ' ', @_ );
		push( @ran, $command );
		return $jls_n              if $command eq 'jls --libxo json -n';
		return "15.0-RELEASE-p5\n" if $command =~ /\Afreebsd-version -j /;
		return "lo0: flags=8049<UP,LOOPBACK> metric 0 mtu 16384\n\tinet 127.0.0.1 netmask 0xff000000\n"
			. "vnet0: flags=8863<UP> metric 0 mtu 1500\n\tinet 192.0.2.20 netmask 0xffffff00\n"
			if $command eq 'ifconfig -j 1';
		return undef;
	}; ## end *System::InvAndConf::Util::run_command = sub
	my $found = $F->jails;
	is( $ran[0], 'jls --libxo json -n', 'jls asked for every parameter' );
	is_deeply(
		[ map { join( ' ', @{$_}{qw(name runtime_id os_release ip_addresses running)} ) } @{$found} ],
		[
			'ldap 1 FreeBSD 15.0-RELEASE-p5 192.0.2.20 1',
			'www 311 FreeBSD 15.0-RELEASE-p5 192.0.2.30,2001:db8::30 1'
		],
		'jails, VNET addresses from ifconfig -j'
	);
	ok( !grep( { $_ eq 'ifconfig -j 311' } @ran ), 'ifconfig -j only for VNET jails' );
}

# OS release of a running container
is( System::InvAndConf::OSRelease::pid_os_release(4242),   'Alpine Linux v3.20', 'OS release via /proc' );
is( System::InvAndConf::OSRelease::pid_os_release('../1'), undef,                'pid must be a number' );

# nothing installed means nothing found, not a failure
{
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return undef };
	my $none = { oslvms => [], oslvms_unread => [], oslvms_unread_errors => {} };
	is_deeply( $L->collect, $none, 'no container tools on Linux' );
	is_deeply( $F->collect, $none, 'no jail or container tools on FreeBSD' );
}

# one runtime failing is not read, the rest still are
{
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return $_[0] eq 'jls' ? '/usr/sbin/jls' : undef };
	local *System::InvAndConf::Util::run_command  = sub { return undef };
	my $read = $F->collect;
	is_deeply(
		[ $read->{oslvms_unread}, $read->{oslvms_unread_errors} ],
		[ ['jail'],               { jail => 'jls failed' } ],
		'jls failing, jails unread'
	);
	local *System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::Linux::lxc = sub { die("lxc-ls failed\n") };
	local *System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::Linux::nspawn
		= sub { return [ { kind => 'nspawn', name => 'build' } ] };
	$read = $L->collect;
	is_deeply(
		[ [ map { $_->{kind} . '/' . $_->{name} } @{ $read->{oslvms} } ], $read->{oslvms_unread} ],
		[ ['nspawn/build'],                                               ['lxc'] ],
		'LXC failing, nspawn still read'
	);
}

# both sides pick from the one incus list, each taking its own
{
	require IO::Socket::UNIX;
	no warnings qw(redefine once);
	local *System::InvAndConf::Util::find_in_path = sub { return '/bin/' . $_[0] };
	local *System::InvAndConf::Util::run_command  = sub { return JSON->new->encode($incus_instances) };
	is( System::InvAndConf::Virtualization::Inventory::Incus::list('incus'), undef, 'no incus socket, no list' );
	make_path("$root/var/lib/incus");
	my $socket = IO::Socket::UNIX->new(
		Type   => IO::Socket::UNIX::SOCK_STREAM(),
		Local  => "$root/var/lib/incus/unix.socket",
		Listen => 1
	) or die($OS_ERROR);
	is( scalar( @{ System::InvAndConf::Virtualization::Inventory::Incus::list('incus') } ), 4, 'incus list' );
	is_deeply( [ map { $_->{name} } @{ $L->incus('incus') } ], [ 'web', 'old' ], 'OSLVM side' );
	is_deeply(
		[
			map { $_->{name} }
				@{ System::InvAndConf::Virtualization::Inventory::VirtualMachines::backends::Linux->incus('incus') }
		],
		['win'],
		'VM side'
	);
	local *System::InvAndConf::Util::run_command = sub { return undef };
	ok( !eval { System::InvAndConf::Virtualization::Inventory::Incus::list('incus'); 1 }, 'incus list failing dies' );
}

done_testing;
