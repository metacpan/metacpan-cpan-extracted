#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp ();
use File::Path ();
use File::Slurp qw(read_file write_file);
use FindBin     qw($Bin);
use System::InvAndConf::Packages::Inventory::Installed;
use System::InvAndConf::Packages::Inventory::Updates;
use System::InvAndConf::Packages::Inventory::Repos;
use System::InvAndConf::Packages::Inventory::Owners;
use System::InvAndConf::Packages::Inventory::Installed::backends::Linux::OpenWrt;
use System::InvAndConf::Packages::Inventory::Updates::backends::Linux::OpenWrt;
use System::InvAndConf::Packages::Inventory::Repos::backends::Linux::OpenWrt;
use System::InvAndConf::Packages::Inventory::Owners::backends::Linux::OpenWrt;

my $I = 'System::InvAndConf::Packages::Inventory::Installed::backends::Linux::OpenWrt';
my $U = 'System::InvAndConf::Packages::Inventory::Updates::backends::Linux::OpenWrt';
my $R = 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux::OpenWrt';
my $O = 'System::InvAndConf::Packages::Inventory::Owners::backends::Linux::OpenWrt';

# backends are picked by the openwrt family, not Alpine's
foreach my $type (qw(Installed Updates Repos Owners)) {
	my $class = 'System::InvAndConf::Packages::Inventory::' . $type;
	is( $class->backend( os => 'linux', family => 'openwrt' ),
		$class . '::backends::Linux::OpenWrt', $type . ' backend' );
}

# installed, from apk query, versions without -rN kept
my $installed_json = read_file( $Bin . '/../data/apk-query-installed.json' );
my $installed      = $I->can('parse_apk_query')->($installed_json);
is_deeply(
	[ map { $_->{name} . ' ' . $_->{version} } @{$installed} ],
	[ 'base-files 1718~981c978eff', 'busybox 1.37.0-r6', 'luci 26.288.56989~75a306d', 'mtd 27' ],
	'apk query installed'
);
is_deeply(
	$installed->[2],
	{
		name      => 'luci',
		version   => '26.288.56989~75a306d',
		arch      => 'noarch',
		origin    => 'feeds/luci/feeds/luci/collections/luci',
		manager   => 'apk',
		repo      => undef,
		automatic => undef,
	},
	'apk query package'
);
is( $I->can('parse_apk_query')->(undef),          undef, 'no apk output' );
is( $I->can('parse_apk_query')->('not json'),     undef, 'bad apk output' );
is( $I->can('parse_apk_query')->('{"name":"x"}'), undef, 'apk output not an array' );
{
	my $root = File::Temp::tempdir( CLEANUP => 1 );
	File::Path::make_path( $root . '/etc/apk' );
	write_file( $root . '/etc/apk/world', "busybox\nbase-files=1718~981c978eff\nluci\n" );
	my @ran;
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub {
		push( @ran, join( ' ', @_ ) );
		return $installed_json;
	};
	my $packages = $I->collect( target => { root => $root } );
	is( $ran[0], 'apk --root ' . $root . ' query --installed --format json --fields name,version,arch,origin *',
		'apk query under a root' );
	is_deeply(
		{ map { $_->{name} => $_->{automatic} } @{$packages} },
		{ 'base-files' => 0, busybox => 0, luci => 0, mtd => 1 },
		'automatic from world'
	);
}

# updates
is_deeply(
	$U->can('parse_apk_query')->(
		'[{"name":"luci","version":"26.288.56989~75a306d"},{"name":"dnsmasq","version":"2.93-r1"}]',
		'[{"name":"luci","version":"26.304.26398~e969939"},{"name":"dnsmasq","version":"2.93-r2"}]'
	),
	[
		{ name => 'dnsmasq', version => '2.93-r1',              new_version => '2.93-r2' },
		{ name => 'luci',    version => '26.288.56989~75a306d', new_version => '26.304.26398~e969939' },
	],
	'apk query upgradable'
);
is_deeply( $U->can('parse_apk_query')->( '[]', '[]' ), [], 'no updates' );
is( $U->can('parse_apk_query')->( '[]', undef ), undef, 'upgradable query failed' );
{
	my $index_dir = File::Temp::tempdir( CLEANUP => 1 );
	is( $U->can('have_indexes')->($index_dir), 0, 'no indexes fetched' );
	local $System::InvAndConf::Packages::Inventory::Updates::backends::Linux::OpenWrt::INDEX_DIR = $index_dir;
	my $ran = 0;
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub { $ran++; return '[]' };
	is( $U->collect, undef, 'undef without indexes, as after a reboot' );
	is( $ran,        0,     'apk not run without indexes' );
	write_file( $index_dir . '/APKINDEX.10e37b37.tar.gz', '' );
	is( $U->can('have_indexes')->($index_dir), 1, 'indexes fetched' );
	is_deeply( $U->collect, [], 'collect with indexes' );
}

# repos
is( $R->can('feed_name')->('https://downloads.openwrt.org/releases/25.12.6/targets/x86/64/packages/packages.adb'),
	'core', 'target feed is core' );
is(
	$R->can('feed_name')->(
		'https://downloads.openwrt.org/releases/25.12.6/targets/x86/64/kmods/6.12.112-1-b4125196ecec75391093e1e2edeba490/packages.adb'
	),
	'kmods',
	'kmods feed'
);
is( $R->can('feed_name')->('https://downloads.openwrt.org/releases/25.12.6/packages/x86_64/luci/packages.adb'),
	'luci', 'named feed' );
is( $R->can('feed_name')->('https://pkg.example.com/openwrt/extra'), 'extra', 'feed without packages.adb' );
my $feeds = $R->can('parse_repositories')
	->( scalar( read_file( $Bin . '/../data/openwrt-distfeeds.list' ) ), '/etc/apk/repositories.d/distfeeds.list' );
is_deeply(
	[ map { $_->{name} } @{$feeds} ],
	[qw(core base kmods luci packages routing telephony video)],
	'distfeeds names'
);
is_deeply(
	$feeds->[1],
	{
		name     => 'base',
		url      => 'https://downloads.openwrt.org/releases/25.12.6/packages/x86_64/base/packages.adb',
		enabled  => 1,
		signed   => 1,
		key      => undef,
		priority => undef,
		file     => '/etc/apk/repositories.d/distfeeds.list',
		managed  => 0,
		extra    => { line => 'https://downloads.openwrt.org/releases/25.12.6/packages/x86_64/base/packages.adb' },
	},
	'distfeeds entry'
);
is_deeply(
	$R->can('parse_repositories')->(
		"# add your custom package feeds here\n#\n# http://www.example.com/path/to/files/packages.adb\n"
			. "\@local https://pkg.example.com/openwrt/packages.adb\n",
		'/etc/apk/repositories.d/customfeeds.list'
	),
	[
		{
			name     => 'local',
			url      => 'https://pkg.example.com/openwrt/packages.adb',
			enabled  => 1,
			signed   => 1,
			key      => undef,
			priority => undef,
			file     => '/etc/apk/repositories.d/customfeeds.list',
			managed  => 0,
			extra    => { line => '@local https://pkg.example.com/openwrt/packages.adb', tag => 'local' },
		}
	],
	'comments skipped, tagged feed'
);
{
	my $root = File::Temp::tempdir( CLEANUP => 1 );
	is( $R->collect( target => { root => $root } ), undef, 'no feed files' );
	File::Path::make_path( $root . '/etc/apk/repositories.d' );
	write_file( $root . '/etc/apk/repositories.d/distfeeds.list',
		"https://downloads.openwrt.org/releases/25.12.6/packages/x86_64/base/packages.adb\n" );
	write_file( $root . '/etc/apk/repositories.d/customfeeds.list', "# none\n" );
	write_file( $root . '/etc/apk/repositories.d/README',           "https://not.a.feed/packages.adb\n" );
	my $repos = $R->collect( target => { root => $root } );
	is_deeply( [ map { $_->{name} . ' ' . $_->{file} } @{$repos} ],
		['base /etc/apk/repositories.d/distfeeds.list'], 'collect reads only .list files' );
}

# owners
is_deeply(
	$O->can('parse_owned_by')->(
		"/www/luci-static/resources/luci.js is owned by luci-base-26.288.56989~75a306d\n"
			. "/bin/busybox is owned by busybox-1.37.0-r6\n"
			. "/sbin/mtd is owned by mtd-27\n"
			. "/lib/modules/6.12.112/8021q.ko is owned by kmod-8021q-6.12.112-r1\n"
			. "ERROR: /nonexist: Could not find owner package\n",
		''
	),
	{
		'/www/luci-static/resources/luci.js' => 'luci-base',
		'/bin/busybox'                       => 'busybox',
		'/sbin/mtd'                          => 'mtd',
		'/lib/modules/6.12.112/8021q.ko'     => 'kmod-8021q',
	},
	'apk info -W with OpenWrt versions'
);
is_deeply(
	$O->can('parse_owned_by')->( "/srv/root/bin/busybox is owned by busybox-1.37.0-r6\n", '/srv/root' ),
	{ '/bin/busybox' => 'busybox' },
	'root taken off'
);

done_testing;
