#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use FindBin qw($Bin);
use Test::More;
use JSON ();
use System::InvAndConf::Shares::Config;
use System::InvAndConf::Test qw(plan_ok);

require( $Bin . '/lib_fixtures.pl' );

no warnings qw(redefine once);

my $M = 'System::InvAndConf::Shares::Config';

# config checks
is_deeply( [ $M->check_config( {} ) ], [], 'empty config' );
is_deeply(
	[
		$M->check_config(
			{
				nfs => {
					'srv'    => { clients => { '*'                  => ['ro'] } },
					'/srv/a' => { clients => { '10.0.0.0/255.0.0.0' => [], 'h' => ['-ro'] }, path => '/x' },
					'/srv/b' => { clients => {} },
					'V4:'    => { clients => { '*' => [] } },
				},
				smb => {
					'global' => { path => '/srv' },
					data     =>
						{ options => { 'Read Only' => 'no', include => '/x', 'path' => '/y', comment => "a\nb" } },
				},
				smb_global => { 'config file' => '/x' },
				absent     => { nfs           => ['/srv/a'], smb => ['DATA'], other => [] },
				whole_nfs  => 2,
				whole_smb  => 1,
				other      => 1,
			}
		)
	],
	[
		'unknown key "other", only nfs, smb, smb_global, absent, whole_nfs, and whole_smb',
		'whole_nfs is not true or false',
		'absent has an unknown key "other", only nfs and smb',
		'nfs /srv/a has an unknown key "path", only clients',
		'nfs /srv/a client "10.0.0.0/255.0.0.0" is not a host, netgroup, network as CIDR, or *',
		'nfs /srv/a h option "-ro" is not valid',
		'nfs /srv/b clients is not a hash of clients to options, with at least one',
		'nfs V4: needs a path, the NFSv4 root',
		'nfs path "srv" is not an absolute path without whitespace, quotes, \, or #',
		'nfs /srv/a is both listed and absent',
		'smb data needs a path',
		'smb data option "Read Only" is not lower case letters, digits, spaces, :, _, or -',
		'smb data comment may not have control characters, such as newlines',
		'smb data include is not taken, as it pulls in files that are not managed',
		'smb data option path is set via path',
		'smb share name "global" is not valid',
		'smb DATA is both listed and absent',
		'smb_global config file is not taken, as it pulls in files that are not managed',
	],
	'config errors'
);
# as /etc/exports would read them as options and export to anyone
is_deeply(
	[ $M->check_config( { nfs => { '/srv' => { clients => { '-rw' => [], '@-x' => [], 'a-b' => [] } } } } ) ],
	[
		'nfs /srv client "-rw" is not a host, netgroup, network as CIDR, or *',
		'nfs /srv client "@-x" is not a host, netgroup, network as CIDR, or *',
	],
	'a client starting with -'
);
is_deeply(
	[ $M->check_config( { whole_nfs => JSON::true() } ) ],
	['whole_nfs needs nfs, even if empty, as it removes what is not listed'],
	'whole_nfs needs nfs'
);

# helpers
my ( $before, $block, $after )
	= $M->can('split_block')->( "/a h\n" . $M->can('exports_block')->( ['/b h'] ) . "/c h\n" );
is_deeply(
	[ $before, $block, $after ],
	[
		"/a h\n",
		"# BEGIN DangerNoodle exports, changes here are overwritten\n/b h\n# END DangerNoodle exports\n",
		"/c h\n"
	],
	'split block'
);
is_deeply( [ $M->can('split_block')->("/a h\n") ], [ "/a h\n", undef, '' ], 'no block' );
is( $M->can('remove_exports')->( "# c\n/a h \\\n  h2\n/b h\n", 'linux', ['/a'] ), "# c\n/b h\n", 'Linux remove' );
is(
	$M->can('remove_exports')
		->( "/usr /usr/local -ro friends\n/usr/local h\nV4: /usr/local h\n", 'freebsd', ['/usr/local'] ),
	"/usr -ro friends\nV4: /usr/local h\n",
	'FreeBSD remove, off a line and a whole line, V4 left'
);
is_deeply(
	[
		$M->can('linux_lines')
			->( { '/srv' => { clients => { '*' => ['ro'], host => [ 'rw', 'sync' ], h2 => [] } } } )
	],
	['/srv h2 host(rw,sync) *(ro)'],
	'Linux lines'
);
my $man = {
	'/usr' => {
		clients => {
			friends                  => ['maproot=0:10'],
			'grumpy.cis.uoguelph.ca' => ['maproot=daemon'],
			'131.104.48.16'          => ['maproot=daemon'],
			'*'                      => [ 'ro', 'mapall=nobody' ]
		}
	},
	'/usr/local' => { clients => { friends          => ['maproot=0:10'] } },
	'/a'         => { clients => { '192.168.0.0/24' => [], '3ffe:1ce1:1:fe80::/64' => [] } },
	'V4:'        => {
		path    => '/',
		clients => { '131.104.48.0/24' => ['sec=krb5:krb5i:krb5p'], 'grumpy.cis.uoguelph.ca' => ['sec=sys:krb5'] }
	},
};
is_deeply(
	$M->can('freebsd_lines')->( $man, { '/usr' => '/usr', '/usr/local' => '/usr', '/a' => '/a' } ),
	{
		lines => [
			'/a -network 192.168.0.0/24',
			'/a -network 3ffe:1ce1:1:fe80::/64',
			'/usr -maproot=daemon 131.104.48.16 grumpy.cis.uoguelph.ca',
			'/usr -ro -mapall=nobody',
			'/usr /usr/local -maproot=0:10 friends',
			'V4: / -sec=krb5:krb5i:krb5p -network 131.104.48.0/24',
			'V4: / -sec=sys:krb5 grumpy.cis.uoguelph.ca',
		],
		refused => [],
	},
	'FreeBSD lines, the man page example'
);
is_deeply(
	$M->can('freebsd_lines')->(
		{
			'/usr'       => { clients => { friends => ['ro'] } },
			'/usr/local' => { clients => { friends => ['maproot=0'] } }
		},
		{ '/usr' => '/usr', '/usr/local' => '/usr' }
	)->{refused},
	[
		map {
			{
				name   => $_,
				client => 'friends',
				why    =>
					'has different options for /usr and /usr/local, which are on one filesystem, and FreeBSD allows a host once per filesystem'
			}
		} ( '/usr', '/usr/local' )
	],
	'FreeBSD, different options on one filesystem refused'
);
is(
	$M->can('edit_smb_conf')->(
		"# c\n[global]\n\tworkgroup = X\n\tlog level = 1\n\n[homes]\n\tbrowseable = no\n\n[old]\n\tpath = /old\n",
		remove  => ['OLD'],
		set     => { workgroup => 'HOME', 'server min protocol' => 'SMB2' },
		include => '/etc/samba/dangernoodle-shares.conf'
	),
	"# c\n[global]\n\tworkgroup = HOME\n\tlog level = 1\n\tserver min protocol = SMB2\n\n[homes]\n\tbrowseable = no\n\ninclude = /etc/samba/dangernoodle-shares.conf\n",
	'edit smb.conf'
);
is(
	$M->can('edit_smb_conf')->( "[homes]\n\tbrowseable = no\n", remove => 'all', set => { workgroup => 'HOME' } ),
	"[global]\n\tworkgroup = HOME\n",
	'edit smb.conf, all shares removed, global added'
);
is(
	$M->can('smb_include')
		->( { data => { path => '/srv/data', options => { 'read only' => JSON::false(), comment => 'x' } } } ),
	"# Managed by DangerNoodle, changes here are overwritten.\n\n[data]\n\tpath = /srv/data\n\tcomment = x\n\tread only = no\n",
	'shares file'
);

# NFS on Linux
my $linux_facts = sub {
	my (%nfs) = @_;
	return {
		os   => 'linux',
		root => 1,
		nfs  => {
			exports        => "# exports\n/srv/old old(rw)\n",
			others         => { '/etc/exports.d/backup.exports' => "/srv/backup backup1(rw)\n" },
			read_by_mountd => 1,
			exportfs       => 1,
			mountd_running => 0,
			filesystems    => {},
			exists         => { '/srv/data' => 1, '/srv/backup' => 1, '/srv/old' => 1, '/tank/srv' => 1 },
			zfs            => { '/tank/srv' => 'tank/srv' },
			%nfs,
		},
	};
}; ## end $linux_facts = sub
my $plan_of = sub {
	my ( $config, %opts ) = @_;
	my $made = $M->plan( config => $config, facts => delete( $opts{facts} ), %opts );
	plan_ok( $made, 'the plan is well formed' );
	return $made;
};
my $plan = $plan_of->(
	{
		nfs => {
			'/srv/data'   => { clients => { '10.0.0.0/24' => [ 'rw', 'sync' ], '*'     => ['ro'] } },
			'/srv/backup' => { clients => { backup1       => ['rw'],           backup2 => ['ro'] } },
			'/srv/old'    => { clients => { old           => ['ro'] } },
			'/srv/none'   => { clients => { '*'           => ['ro'] } },
			'/tank/srv'   => { clients => { '*'           => ['ro'] } },
		}
	},
	facts => $linux_facts->()
);
is_deeply(
	[ map { $_->{name} . ': ' . $_->{why} } @{ $plan->{skipped} } ],
	[
		'/srv/backup backup1: is also exported in /etc/exports.d/backup.exports, which is not edited',
		'/srv/none: is not a dir, so its export, if any, is left as it is',
		'/srv/old old: is also exported in /etc/exports outside the DangerNoodle block, set whole_nfs or remove it there',
		'/tank/srv: is shared via sharenfs on tank/srv, which System::InvAndConf::Storage::Config::ZFS sets',
	],
	'Linux refusals'
);
is_deeply(
	[ map { $_->{summary} } @{ $plan->{steps} } ],
	[ 'set the exports in /etc/exports', 'export them via exportfs -ra' ],
	'Linux steps'
);
is(
	$plan->{steps}[0]{content},
	"# exports\n/srv/old old(rw)\n"
		. $M->can('exports_block')->( [ '/srv/backup backup2(ro)', '/srv/data 10.0.0.0/24(rw,sync) *(ro)' ] ),
	'Linux, the block added'
);
# a dir not there now, its filesystem perhaps not mounted, keeps its export
{
	my $block = $M->can('exports_block')->( [ '/srv/none *(ro)', '/srv/data *(ro)' ] );
	my $kept  = $plan_of->(
		{
			nfs =>
				{ '/srv/none' => { clients => { '*' => ['ro'] } }, '/srv/data' => { clients => { '*' => ['rw'] } } }
		},
		facts => $linux_facts->( exports => $block )
	);
	is(
		$kept->{steps}[0]{content},
		$M->can('exports_block')->( [ '/srv/data *(rw)', '/srv/none *(ro)' ] ),
		'an export whose dir is gone is left, not dropped'
	);
}

# a dir an earlier unit makes this run
{
	my $made = $plan_of->(
		{ nfs => { '/srv/new' => { clients => { '*' => ['ro'] } } } },
		facts   => $linux_facts->(),
		planned => {
			zfs => {
				steps => [
					{
						name       => 'create',
						item       => 'tank/new',
						mountpoint => '/srv/new',
						summary    => 'x',
						command    => ['zfs']
					}
				]
			}
		}
	);
	is_deeply( $made->{skipped}, [], 'a share on a dataset made first is not refused' );
	like( $made->{steps}[0]{content}, qr{^/srv/new \*\(ro\)$}m, 'and exported' );
}

$plan = $plan_of->(
	{ nfs => { '/srv/old' => { clients => { old => ['ro'] } } }, whole_nfs => 1 },
	facts => $linux_facts->()
);
is( $plan->{steps}[0]{content}, $M->can('exports_block')->( ['/srv/old old(ro)'] ), 'whole_nfs, the whole file' );
$plan = $plan_of->( { nfs => {}, absent => { nfs => [ '/srv/old', '/srv/backup' ] } }, facts => $linux_facts->() );
is_deeply(
	[ map { $_->{name} . ': ' . $_->{why} } @{ $plan->{skipped} } ],
	['/srv/backup: is exported in /etc/exports.d/backup.exports, which is not edited'],
	'absent in another file refused'
);
is( $plan->{steps}[0]{content}, "# exports\n" . $M->can('exports_block')->( [] ), 'absent removed' );
$plan = $plan_of->( { nfs => {} }, facts => $linux_facts->( exportfs => 0 ) );
like( $plan->{skipped}[0]{why}, qr/exportfs is not installed/, 'no exportfs' );
$plan = $plan_of->( { nfs => { 'V4:' => { path => '/srv', clients => { '*' => [] } } } }, facts => $linux_facts->() );
like( $plan->{skipped}[0]{why}, qr/FreeBSD only/, 'V4 on Linux refused' );
$plan = $plan_of->(
	{ nfs => {}, absent => { nfs => ['/srv/old'] } },
	facts   => $linux_facts->(),
	dry_run => 1
);
is_deeply( [ scalar( @{ $plan->{steps} } ), scalar( @{ $plan->{not_run} } ) ], [ 0, 2 ], 'dry run' );

# without nfs, the block is left as it is, absent only taking out what is
# outside it
my $kept_block = $M->can('exports_block')->( ['/srv/kept *(ro)'] );
$plan = $plan_of->(
	{ absent => { nfs => [ '/srv/old', '/srv/kept' ] } },
	facts => $linux_facts->( exports => "# exports\n/srv/old old(rw)\n" . $kept_block )
);
is( $plan->{steps}[0]{content}, "# exports\n" . $kept_block, 'only absent, the block kept, outside it removed' );
is_deeply(
	[ map { $_->{name} . ': ' . $_->{why} . ' ' . $_->{fail} } @{ $plan->{skipped} } ],
	['/srv/kept: is only in the DangerNoodle block, which absent does not touch, so it is left as it is 0'],
	'one only in the block noted, without failing'
);

# NFS on FreeBSD
my $freebsd_facts = sub {
	my (%nfs) = @_;
	return {
		os   => 'freebsd',
		root => 1,
		nfs  => {
			exports        => "/home -ro friends\n",
			others         => {},
			read_by_mountd => 1,
			exportfs       => 0,
			mountd_running => 1,
			filesystems    => { '/usr' => '/usr', '/usr/local' => '/usr', '/home' => '/usr', '/srv' => '/srv' },
			exists         => { '/usr' => 1, '/usr/local' => 1, '/srv' => 1 },
			zfs            => {},
			%nfs,
		},
	};
}; ## end $freebsd_facts = sub
$plan = $plan_of->(
	{
		nfs => {
			'/usr'       => { clients => { friends => ['maproot=0:10'], other => ['ro'] } },
			'/usr/local' =>
				{ clients => { other => ['ro'], '@ng' => [], '*.x.com' => [], net => ['network=10.0.0.0'] } },
			'/srv' => { clients => { '10.0.0.0/24' => ['alldirs'] } },
		}
	},
	facts => $freebsd_facts->()
);
is_deeply(
	[ map { $_->{name} . ': ' . $_->{why} } @{ $plan->{skipped} } ],
	[
		'/usr friends: is also exported on the filesystem /usr in /etc/exports outside the DangerNoodle block, set whole_nfs or remove it there',
		'/usr/local *.x.com: is a wildcard, which FreeBSD does not take',
		'/usr/local @ng: is a netgroup, which FreeBSD names without @',
		'/usr/local net: has the option network=10.0.0.0, give the network as the client',
	],
	'FreeBSD refusals, the host on another path of the filesystem'
);
is(
	$plan->{steps}[0]{content},
	"/home -ro friends\n"
		. $M->can('exports_block')->( [ '/srv -alldirs -network 10.0.0.0/24', '/usr /usr/local -ro other' ] ),
	'FreeBSD lines'
);
is_deeply(
	[ map { $_->{name} } @{ $plan->{steps} } ],
	[ 'edit', 'reload', 'check' ],
	'FreeBSD, reload then check showmount'
);
is_deeply( $plan->{steps}[2]{expect}, [ '/srv', '/usr', '/usr/local' ], 'showmount must list them' );
$plan = $plan_of->(
	{ nfs => { '/srv' => { clients => { '*' => [] } } } },
	facts => $freebsd_facts->( mountd_running => 0 )
);
is_deeply( [ map { $_->{name} } @{ $plan->{steps} } ], ['edit'], 'mountd not running, no reload' );
is( $plan->{skipped}[0]{fail}, 0, 'mountd not running does not fail' );
$plan = $plan_of->( { nfs => {} }, facts => $freebsd_facts->( read_by_mountd => 0 ) );
like( $plan->{skipped}[0]{why}, qr/mountd_flags lists exports files without/, 'mountd not reading /etc/exports' );

# Samba
my $smb_facts = sub {
	my (%smb) = @_;
	return {
		os   => 'linux',
		root => 1,
		smb  => {
			installed    => 1,
			conf_path    => '/etc/samba/smb.conf',
			conf         => "[global]\n\tworkgroup = X\n\n[homes]\n\tbrowseable = no\n\n[old]\n\tpath = /old\n",
			include_path => '/etc/samba/dangernoodle-shares.conf',
			include      => undef,
			includes     => { '/etc/samba/extra.conf' => "log level = 2\n[extra]\n\tpath = /extra\n" },
			exists       => { '/srv/data'             => 1, '/tank/x' => 1, '/old' => 1, '/extra' => 1 },
			zfs          => { '/tank/x'               => 'tank/x' },
			running      => 1,
			%smb,
		},
	};
}; ## end $smb_facts = sub
$plan = $plan_of->(
	{
		smb => {
			data  => { path => '/srv/data', options => { 'read only' => JSON::false() } },
			gone  => { path => '/srv/gone' },
			zfs   => { path => '/tank/x' },
			old   => { path => '/old' },
			Extra => { path => '/extra' },
		},
		smb_global => { workgroup => 'HOME', 'log level' => 3, 'server string' => 'x' },
	},
	facts => $smb_facts->()
);
is_deeply(
	[ map { $_->{name} . ': ' . $_->{why} } @{ $plan->{skipped} } ],
	[
		'Extra: is also defined in /etc/samba/extra.conf, which is not edited',
		'gone: /srv/gone is not a dir',
		'old: is also defined in /etc/samba/smb.conf, set whole_smb or remove it there',
		'zfs: is shared via sharesmb on tank/x, which System::InvAndConf::Storage::Config::ZFS sets',
		'log level: is also set in /etc/samba/extra.conf, which smb.conf includes',
	],
	'Samba refusals'
);
{
	my $kept = $plan_of->(
		{ smb => { gone => { path => '/srv/gone', options => { comment => 'new' } } } },
		facts => $smb_facts->(
			include =>
				"# Managed by DangerNoodle, changes here are overwritten.\n\n[gone]\n\tpath = /srv/gone\n\tcomment = old\n"
		)
	);
	is(
		$kept->{skipped}[0]{why},
		'/srv/gone is not a dir, so the share is kept as it is',
		'a share whose dir is gone is kept'
	);
	ok( !grep( { ( $_->{path} // '' ) eq '/etc/samba/dangernoodle-shares.conf' } @{ $kept->{steps} } ),
		'its file left as it is' );
}
is_deeply(
	[ map { $_->{summary} } @{ $plan->{steps} } ],
	[
		'set the shares in /etc/samba/dangernoodle-shares.conf',
		'edit /etc/samba/smb.conf',
		'check the config via testparm',
		'reload smbd',
	],
	'Samba steps'
);
is(
	$plan->{steps}[1]{content},
	"[global]\n\tworkgroup = HOME\n\tserver string = x\n\n[homes]\n\tbrowseable = no\n\n[old]\n\tpath = /old\ninclude = /etc/samba/dangernoodle-shares.conf\n",
	'smb.conf, global set, include added'
);
like( $plan->{steps}[0]{content}, qr/^\[data\]\n\tpath = \/srv\/data\n\tread only = no\n/m, 'shares file' );
$plan = $plan_of->(
	{ smb => { homes => { options => { browseable => 'no' } } }, whole_smb => 1 },
	facts => $smb_facts->( running => 0 )
);
is_deeply(
	[ map { $_->{name} . ': ' . $_->{why} . ' ' . $_->{fail} } @{ $plan->{skipped} } ],
	[
		'extra: is defined in /etc/samba/extra.conf, which is not edited, remove it there 1',
		'smbd: is not running, the config takes effect when it starts 0',
	],
	'whole_smb, a share in another include refused, smbd not running'
);
is(
	$plan->{steps}[1]{content},
	"[global]\n\tworkgroup = X\n\ninclude = /etc/samba/dangernoodle-shares.conf\n",
	'whole_smb, the shares taken out of smb.conf'
);
$plan = $plan_of->( { smb => {}, absent => { smb => ['old'] } }, facts => $smb_facts->() );
is_deeply(
	[ map { $_->{summary} } @{ $plan->{steps} } ],
	[ 'edit /etc/samba/smb.conf', 'check the config via testparm', 'reload smbd' ],
	'absent share removed'
);
unlike( $plan->{steps}[0]{content}, qr/\[old\]/,   'old gone' );
unlike( $plan->{steps}[0]{content}, qr/include =/, 'no include without shares' );

# with only absent, the shares file is left as it is
$plan = $plan_of->(
	{ absent => { smb => [ 'old', 'data' ] } },
	facts => $smb_facts->(
		conf =>
			"[global]\n\tworkgroup = X\n\n[old]\n\tpath = /old\ninclude = /etc/samba/dangernoodle-shares.conf\n",
		include => "[data]\n\tpath = /srv/data\n"
	)
);
is_deeply(
	[ map { $_->{summary} } @{ $plan->{steps} } ],
	[ 'edit /etc/samba/smb.conf', 'check the config via testparm', 'reload smbd' ],
	'only absent, the shares file not touched'
);
is(
	$plan->{steps}[0]{content},
	"[global]\n\tworkgroup = X\n\ninclude = /etc/samba/dangernoodle-shares.conf\n",
	'old taken out of smb.conf, the include kept'
);
is_deeply(
	[ map { $_->{name} . ': ' . $_->{why} . ' ' . $_->{fail} } @{ $plan->{skipped} } ],
	['data: is only in /etc/samba/dangernoodle-shares.conf, which absent does not touch, so it is left as it is 0'],
	'one only in the shares file noted, without failing'
);
$plan = $plan_of->( { smb_global => { workgroup => 'x' } }, facts => $smb_facts->() );
is_deeply( $plan->{steps}, [], 'global already set, case aside' );
$plan = $plan_of->( { smb => {} }, facts => $smb_facts->( installed => 0 ) );
like( $plan->{skipped}[0]{why}, qr/testparm is not installed/, 'no Samba' );

# applying, rolled back when the check fails
{
	local $System::InvAndConf::Util::ROOT = fake_root( { '/etc/exports' => "# exports\n" } );
	my @ran;
	my $exportfs_exit = 1;
	local *System::InvAndConf::Steps::run_step = sub {
		push( @ran, join( ' ', @{ $_[0]{command} } ) );
		return ( $exportfs_exit, "exportfs: bad option\n" );
	};
	$plan = $plan_of->(
		{ nfs => { '/srv/data' => { clients => { '*' => ['ro'] } } } },
		facts => $linux_facts->( exports => "# exports\n" )
	);
	my $applied = $M->apply($plan);
	is( $applied->{ok},               0,             'check failed' );
	is( fixture_root('/etc/exports'), "# exports\n", 'put back' );
	like( $applied->{steps}[1]{output}, qr/put \/etc\/exports back/, 'said so' );
	is_deeply( \@ran, [ 'exportfs -ra', 'exportfs -ra' ], 'rerun after putting it back' );

	@ran           = ();
	$exportfs_exit = 0;
	$plan          = $plan_of->(
		{ nfs => { '/srv/data' => { clients => { '*' => ['ro'] } } } },
		facts => $linux_facts->( exports => "# exports\n" )
	);
	$applied = $M->apply($plan);
	is( $applied->{ok}, 1, 'applied' );
	like( fixture_root('/etc/exports'), qr{^/srv/data \*\(ro\)$}m, 'written' );
}
{
	local $System::InvAndConf::Util::ROOT      = fake_root( {} );
	local *System::InvAndConf::Steps::run_step = sub { return ( 0, "Export list for localhost:\n/usr  h\n" ) };
	$plan = $plan_of->(
		{ nfs => { '/usr' => { clients => { h => [] } }, '/srv' => { clients => { '*' => [] } } } },
		facts => $freebsd_facts->( exports => undef )
	);
	my $applied = $M->apply($plan);
	is( $applied->{ok}, 0, 'showmount missing a path' );
	like( $applied->{steps}[2]{output}, qr{not in the output: /srv\nremoved /etc/exports\n}, 'new file removed' );
	ok( !-e $System::InvAndConf::Util::ROOT . '/etc/exports', 'gone' );
}
{
	local $System::InvAndConf::Util::ROOT      = fake_root( { '/etc/samba/smb.conf' => "[global]\n" } );
	local *System::InvAndConf::Steps::run_step = sub { return ( 0, "Unknown parameter encountered: \"bogus\"\n" ) };
	$plan = $plan_of->(
		{ smb_global => { bogus => 1 } },
		facts => $smb_facts->( conf => "[global]\n", includes => {}, running => 1 )
	);
	my $applied = $M->apply($plan);
	is( $applied->{ok},                      0,            'testparm error' );
	is( fixture_root('/etc/samba/smb.conf'), "[global]\n", 'smb.conf put back' );
	like( $applied->{steps}[2]{output}, qr/not done, as an earlier step of smb failed/, 'reload not run' );
}

# facts
{
	local $System::InvAndConf::Util::ROOT = fake_root(
		{
			'/etc/exports'                  => "/srv/data h(rw)\n",
			'/etc/exports.d/backup.exports' => "/srv/backup h(rw)\n",
			'/srv/data/x'                   => '',
			'/etc/samba/smb.conf'   => "[global]\ninclude = /etc/samba/extra.conf\ninclude = /etc/samba/%m.conf\n",
			'/etc/samba/extra.conf' => "[x]\n",
		}
	);
	my %installed = ( exportfs => 1, testparm => 1 );
	local *System::InvAndConf::Util::find_in_path = sub { return $installed{ $_[0] } ? '/usr/sbin/' . $_[0] : undef };
	local *System::InvAndConf::Util::run_command_status = sub { return ( undef, -1 ) };
	my $facts = $M->facts( os => 'linux', config => { nfs => { '/srv/data' => {} }, smb => {} } );
	is( $facts->{nfs}{exports}, "/srv/data h(rw)\n", 'facts, exports' );
	is_deeply( $facts->{nfs}{others}, { '/etc/exports.d/backup.exports' => "/srv/backup h(rw)\n" }, 'facts, others' );
	is_deeply( $facts->{nfs}{exists}, { '/srv/data'                     => 1 },                     'facts, exists' );
	is( $facts->{smb}{conf_path}, '/etc/samba/smb.conf', 'facts, smb.conf' );
	is_deeply( $facts->{smb}{includes}, { '/etc/samba/extra.conf' => "[x]\n" }, 'facts, includes, macros left out' );
	ok( !exists( $M->facts( os => 'linux', config => { nfs => {} } )->{smb} ), 'facts, Samba only when wanted' );
}

done_testing;

# fixture_root
#
# Reads a file from the fake root.
#
# Args...
#   - path :: The path in the root.
#
# Returns its text.
sub fixture_root {
	my ($path) = @_;

	return scalar( File::Slurp::read_file( $System::InvAndConf::Util::ROOT . $path ) );
}
