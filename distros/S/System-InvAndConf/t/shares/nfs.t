#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use FindBin qw($Bin);
use Test::More;
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Shares::NFS;

require( $Bin . '/lib_fixtures.pl' );

no warnings qw(redefine once);

my $N = 'System::InvAndConf::Shares::NFS';

# helpers
is( $N->can('mask_prefix')->('255.255.255.0'),                     24,                      'mask prefix' );
is( $N->can('mask_prefix')->('255.0.255.0'),                       undef,                   'not a mask' );
is( $N->can('freebsd_network')->( '131.104.48', '255.255.255.0' ), '131.104.48.0/24',       'network and mask' );
is( $N->can('freebsd_network')->('192.168.0/24'),                  '192.168.0.0/24',        'network with a prefix' );
is( $N->can('freebsd_network')->('10.1'),                          '10.1.0.0/16',           'network from its octets' );
is( $N->can('freebsd_network')->( 'cis-net', 'cis-mask' ),         'cis-net/cis-mask',      'named network' );
is( $N->can('freebsd_network')->('3ffe:1ce1:1:fe80::/64'),         '3ffe:1ce1:1:fe80::/64', 'IPv6 network' );
is( $N->can('normalize_client')->('10.0.0.0/255.255.255.0'),       '10.0.0.0/24',           'Linux netmask as CIDR' );
is_deeply(
	$N->can('logical_lines')->("# c\n/a \\\n  host # x\n\n/b\n"),
	[ { text => '/a    host', line => 2, last => 3 }, { text => '/b', line => 5, last => 5 } ],
	'logical lines'
);

# FreeBSD, the man page example
my $freebsd = $N->can('parse_freebsd_exports')->( fixture('exports-freebsd') );
is_deeply( $freebsd->{errors}, [], 'FreeBSD, no errors' );
is( scalar( @{ $freebsd->{lines} } ), 13, 'FreeBSD lines' );
is_deeply(
	$freebsd->{lines}[0],
	{
		dirs    => [ '/usr', '/usr/local' ],
		v4      => 0,
		options => ['maproot=0:10'],
		clients => [ { client => 'friends', kind => 'host', options => ['maproot=0:10'] } ],
		line    => 2,
		last    => 2,
	},
	'FreeBSD, two paths on a line'
);
is_deeply(
	[ map { $_->{client} } @{ $freebsd->{lines}[1]{clients} } ],
	[ 'grumpy.cis.uoguelph.ca', '131.104.48.16' ],
	'FreeBSD, hosts'
);
is_deeply(
	$freebsd->{lines}[2]{clients},
	[ { client => '*', kind => 'any', options => [ 'ro', 'mapall=nobody' ] } ],
	'FreeBSD, no hosts is anyone'
);
is( $freebsd->{lines}[3]{clients}[0]{client}, '131.104.48.0/24', 'FreeBSD, network and mask' );
is_deeply( $freebsd->{lines}[8]{options}, [qw(alldirs quiet ro)], 'FreeBSD, comma separated options' );
is_deeply(
	[ $freebsd->{lines}[11]{v4}, $freebsd->{lines}[11]{dirs}, $freebsd->{lines}[11]{clients}[0] ],
	[ 1, ['/'], { client => '131.104.48.0/24', kind => 'network', options => ['sec=krb5:krb5i:krb5p'] } ],
	'FreeBSD, V4 line'
);
is_deeply(
	$N->can('parse_freebsd_line')->('/a -ro host -network 10.0.0.0/8')->{error},
	'has both hosts and a network',
	'FreeBSD, hosts and a network'
);

# Linux
my $linux = $N->can('parse_linux_exports')->( fixture('exports-linux') );
is_deeply( $linux->{errors}, [], 'Linux, no errors' );
is_deeply(
	$linux->{lines}[1],
	{
		dirs    => ['/srv/data'],
		line    => 3,
		last    => 4,
		clients => [
			{ client => '10.0.0.0/24',   kind => 'network',  options => [ 'sync', 'rw' ] },
			{ client => '@trusted',      kind => 'netgroup', options => [ 'sync', 'rw', 'no_root_squash' ] },
			{ client => '*.example.com', kind => 'host',     options => ['sync'] },
		],
	},
	'Linux, defaults, continuation, netmask, netgroup, wildcard'
);
is_deeply(
	$linux->{lines}[2],
	{
		dirs    => ['/srv/pub'],
		line    => 5,
		last    => 5,
		clients => [ { client => '*', kind => 'any', options => ['ro'] } ]
	},
	'Linux, quoted path, empty client'
);
is_deeply(
	$N->can('parse_exportfs')->( fixture('exportfs-v.txt') )->[2],
	{
		dirs    => ['/srv/a/very/long/path/that/wraps'],
		clients => [
			{
				client  => '*',
				kind    => 'any',
				options => [qw(sync wdelay hide no_subtree_check sec=sys ro secure root_squash no_all_squash)]
			}
		]
	},
	'exportfs, wrapped, world'
);
is_deeply(
	$N->can('parse_zfs_linux')->('rw=@10.0.0.0/24:host1,no_root_squash'),
	[
		{ client => '10.0.0.0/24', kind => 'network', options => [ 'rw', 'no_root_squash' ] },
		{ client => 'host1',       kind => 'host',    options => [ 'rw', 'no_root_squash' ] },
	],
	'ZFS sharenfs on Linux'
);

# collecting
my %installed;
my %commands;
local *System::InvAndConf::Util::find_in_path       = sub { return $installed{ $_[0] } ? '/sbin/' . $_[0] : undef };
local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands );
{
	local $System::InvAndConf::Util::ROOT = fake_root(
		{
			'/etc/exports'                  => fixture('exports-linux'),
			'/etc/exports.d/backup.exports' => "/srv/backup backup1(rw)\n/srv/homes hostname1(ro)\n",
			'/etc/exports.d/ignored.conf'   => "/nope host\n",
		}
	);
	%installed = ( exportfs => 1, zfs => 1 );
	%commands  = (
		'exportfs -v'                                                         => fixture('exportfs-v.txt'),
		'zfs get -H -o name,property,value -t filesystem sharenfs,mountpoint' =>
			fixture('zfs-get-sharenfs-linux.txt'),
	);
	my $nfs = $N->collect( os => 'linux' );
	is_deeply(
		[ map { $_->{name} . ' ' . $_->{source} } @{ $nfs->{shares} } ],
		[
			'/srv/homes /etc/exports',
			'/srv/data /etc/exports',
			'/srv/pub /etc/exports',
			'/srv/backup /etc/exports.d/backup.exports',
			'/srv/a/very/long/path/that/wraps exportfs',
			'/tank/pub zfs:tank/pub',
			'/tank/srv zfs:tank/srv',
		],
		'Linux shares, exports.d, exportfs only where not in a file, ZFS'
	);
	is_deeply(
		[
			map  { $_->{name} . ' ' . $_->{client} . ' ' . $_->{source} }
			grep { $_->{name} eq '/srv/homes' } @{ $nfs->{clients} }
		],
		[ '/srv/homes hostname1 /etc/exports.d/backup.exports:2', '/srv/homes hostname2 /etc/exports:2' ],
		'Linux clients, the last winning'
	);
	is_deeply(
		$nfs->{errors},
		['/srv/homes hostname1 is given more than once, in /etc/exports:2 and /etc/exports.d/backup.exports:2'],
		'Linux, a client given twice'
	);
	is_deeply(
		( grep { $_->{name} eq '/tank/srv' } @{ $nfs->{shares} } )[0]{options},
		{ sharenfs => 'rw=@10.0.0.0/24:host1,no_root_squash' },
		'ZFS share options'
	);
}
{
	local $System::InvAndConf::Util::ROOT = fake_root(
		{
			'/etc/exports'       => fixture('exports-freebsd') . "/usr -ro friends\n",
			'/etc/rc.conf'       => qq{mountd_enable="YES"\nmountd_flags="-r -S -h 10.0.0.1"\n},
			'/etc/rc.conf.local' => '',
		}
	);
	%installed = ();
	local *System::InvAndConf::Shares::NFS::filesystem_of = sub { return $_[0] eq '/usr/local' ? '/usr' : $_[0] };
	my $nfs = $N->collect( os => 'freebsd' );
	is_deeply(
		[ map { $_->{name} } @{ $nfs->{shares} } ],
		[ '/usr', '/usr/local', '/u', '/a', '/u2', '/cdrom', '/private', '/secret', 'V4:' ],
		'FreeBSD shares'
	);
	is_deeply(
		( grep { $_->{name} eq '/usr/local' } @{ $nfs->{clients} } )[0],
		{
			name          => '/usr/local',
			client        => 'friends',
			kind          => 'host',
			options       => ['maproot=0:10'],
			exported_with => ['/usr'],
			source        => '/etc/exports:2'
		},
		'FreeBSD client, exported with'
	);
	is_deeply(
		[ map { $_->{client} } grep { $_->{name} eq 'V4:' } @{ $nfs->{clients} } ],
		[ '131.104.48.0/24', 'grumpy.cis.uoguelph.ca' ],
		'FreeBSD V4 clients'
	);
	is_deeply(
		$nfs->{errors},
		[
			'/usr friends is given more than once, in /etc/exports:2 and /etc/exports:15',
			'friends is exported more than once on the filesystem /usr, in /etc/exports:2 and /etc/exports:15',
		],
		'FreeBSD, a host twice on a filesystem'
	);
}
{
	local $System::InvAndConf::Util::ROOT = fake_root(
		{
			'/etc/rc.conf'       => qq{mountd_flags="-r /etc/exports /etc/exports.extra"\n},
			'/etc/exports.extra' => "/x host\n"
		}
	);
	is_deeply(
		[ $N->can('exports_files')->('freebsd') ],
		[ '/etc/exports', '/etc/exports.extra' ],
		'mountd_flags files'
	);
}

done_testing;
