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
use System::InvAndConf::Packages::Inventory::Repos;
use System::InvAndConf::Packages::Inventory::Repos::backends::FreeBSD;
use System::InvAndConf::Packages::Inventory::Repos::backends::Linux;
use System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Debian;
use System::InvAndConf::Packages::Inventory::Repos::backends::Linux::RHEL;
use System::InvAndConf::Packages::Inventory::Repos::backends::Linux::SUSE;
use System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Arch;
use System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Alpine;
use System::InvAndConf::Packages::Config::Repos;
use System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Gentoo;

# writes files under a root, relative path to content
my $root  = tempdir( CLEANUP => 1 );
my $write = sub {
	my ( $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};
my $by_name = sub {
	return { map { $_->{name} => $_ } @{ $_[0] // [] } };
};

# helpers
$write->( '/ini/x.repo', "# x\n[a]\nbaseurl=https://x/1\n  https://x/2?y=1\n  enabled = 0\n; c\n\n[b]\nk=v\n" );
is_deeply(
	{ %{ System::InvAndConf::Packages::Inventory::Repos->read_ini( $root . '/ini/x.repo' ) } },
	{
		a => { baseurl => 'https://x/1 https://x/2?y=1', enabled => '0' },
		b => { k       => 'v' }
	},
	'read_ini, continued values joined, indented keys kept'
);
is( System::InvAndConf::Packages::Inventory::Repos->read_ini( $root . '/ini/nope' ),
	undef, 'read_ini of a missing file' );
is( System::InvAndConf::Packages::Inventory::Repos->to_int(' 10 '),              10,    'to_int' );
is( System::InvAndConf::Packages::Inventory::Repos->to_int('x'),                 undef, 'to_int not an integer' );
is( System::InvAndConf::Packages::Inventory::Repos->is_true( 'True', 0 ),        1,     'is_true' );
is( System::InvAndConf::Packages::Inventory::Repos->is_true( '0', 1 ),           0,     'is_true false' );
is( System::InvAndConf::Packages::Inventory::Repos->is_true( undef, 7 ),         7,     'is_true default' );
is( System::InvAndConf::Packages::Inventory::Repos->fs_root( {} ),               '',    'host fs_root' );
is( System::InvAndConf::Packages::Inventory::Repos->fs_root( { root => '/x' } ), '/x',  'root fs_root' );
{
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command_status = fake_commands(
		{ 'jls --libxo json -j www path' => '{"jail-information": {"jail": [{"path": "/jails/www"}]}}' } );

	is( System::InvAndConf::Packages::Inventory::Repos->fs_root( { jail => 'www' } ), '/jails/www', 'jail fs_root' );
	is( System::InvAndConf::Packages::Inventory::Repos->fs_root( { jail => 'db' } ),  undef,        'jail not found' );
}

# Debian
my $D = 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Debian';
$write->(
	'/etc/apt/sources.list',
	"# deb cdrom:[Debian]/ trixie main\ndeb http://deb.debian.org/debian trixie main contrib\n"
		. "deb-src http://deb.debian.org/debian trixie main\ndeb http://security.debian.org/debian-security trixie-security main\n"
);
$write->(
	'/etc/apt/sources.list.d/vendor.list',
	"#dangernoodle-disabled# deb [arch=amd64 signed-by=/usr/share/keyrings/vendor.gpg] https://vendor.example.com/apt stable main\n"
);
$write->( '/etc/apt/sources.list.d/local.list', "deb [trusted=yes] file:/srv/repo ./\n" );
$write->( '/etc/apt/sources.list.d/empty.list', "# nothing\n" );
$write->(
	'/etc/apt/sources.list.d/dangernoodle-tools.sources',
	"# Added\nTypes: deb\nURIs: https://tools.example.com/apt\nSuites: trixie\nComponents: main\n"
		. "Signed-By: /etc/apt/keyrings/dangernoodle-tools.asc\n"
);
$write->( '/etc/apt/sources.list.d/dup.list', "deb https://dup.example.com/a x main\n" );
$write->(
	'/etc/apt/sources.list.d/dup.sources',
	"Types: deb\nURIs: https://dup.example.com/b\nSuites: x\nComponents: main\nEnabled: no\n"
		. "Signed-By:\n -----BEGIN PGP PUBLIC KEY BLOCK-----\n .\n abc\n -----END PGP PUBLIC KEY BLOCK-----\n"
);
my $debian = $by_name->( $D->collect( target => { root => $root } ) );
is_deeply(
	[ sort( keys( %{$debian} ) ) ],
	[ 'dup.list', 'dup.sources', 'local', 'sources.list', 'tools', 'vendor' ],
	'Debian names, a file each, empty left out, clashes by file name'
);
is_deeply(
	$debian->{'sources.list'},
	{
		name     => 'sources.list',
		url      => 'http://deb.debian.org/debian http://security.debian.org/debian-security',
		enabled  => 1,
		signed   => 1,
		key      => undef,
		priority => undef,
		file     => '/etc/apt/sources.list',
		managed  => 0,
		extra    => {
			types      => 'deb deb-src',
			suites     => 'trixie trixie-security',
			components => 'main contrib'
		},
	},
	'sources.list rolled up'
);
is( $debian->{vendor}{enabled},        0,                                          'disabled by marker' );
is( $debian->{vendor}{key},            '/usr/share/keyrings/vendor.gpg',           'signed-by' );
is( $debian->{local}{signed},          0,                                          'trusted=yes is unsigned' );
is( $debian->{tools}{managed},         1,                                          'managed' );
is( $debian->{tools}{key},             '/etc/apt/keyrings/dangernoodle-tools.asc', 'deb822 Signed-By' );
is( $debian->{'dup.sources'}{enabled}, 0,                                          'deb822 Enabled: no' );
is( $debian->{'dup.sources'}{key},     'inline',                                   'inline key' );
is( $D->collect( target => { root => "$root/nope" } ), undef,                      'no /etc/apt' );

# RHEL
my $R = 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux::RHEL';
$write->( '/etc/dnf/dnf.conf', "[main]\ngpgcheck=True\n" );
$write->(
	'/etc/yum.repos.d/epel.repo',
	"[epel]\nname=EPEL \$releasever\nmetalink=https://mirrors.fedoraproject.org/metalink?repo=epel-\$releasever\n"
		. "enabled=1\ngpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-EPEL-9\n\n[epel-testing]\nname=x\n"
		. "baseurl=https://a.example.com/x\n  https://b.example.com/x\nenabled=0\ngpgcheck=0\npriority=10\n"
);
$write->( '/etc/yum.repos.d/dangernoodle-vendor.repo', "[vendor]\nbaseurl=https://vendor.example.com/el9\n" );
my $rhel = $by_name->( $R->collect( target => { root => $root } ) );
is_deeply(
	$rhel->{epel},
	{
		name     => 'epel',
		url      => 'https://mirrors.fedoraproject.org/metalink?repo=epel-$releasever',
		enabled  => 1,
		signed   => 1,
		key      => 'file:///etc/pki/rpm-gpg/RPM-GPG-KEY-EPEL-9',
		priority => 99,
		file     => '/etc/yum.repos.d/epel.repo',
		managed  => 0,
		extra    => { url_type => 'metalink', description => 'EPEL $releasever' },
	},
	'RHEL repo, gpgcheck from dnf.conf'
);
is( $rhel->{'epel-testing'}{url},      'https://a.example.com/x https://b.example.com/x', 'continued baseurl' );
is( $rhel->{'epel-testing'}{enabled},  0,                                                 'disabled' );
is( $rhel->{'epel-testing'}{signed},   0,                                                 'gpgcheck=0' );
is( $rhel->{'epel-testing'}{priority}, 10,                                                'priority' );
is( $rhel->{vendor}{managed},          1,                                                 'managed' );
is( $R->collect( target => { root => "$root/nope" } ), undef,                             'no yum.repos.d' );

# SUSE
my $S = 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux::SUSE';
$write->(
	'/etc/zypp/repos.d/repo-oss.repo',
	"[repo-oss]\nname=Main\nenabled=1\nautorefresh=1\nbaseurl=http://download.opensuse.org/distribution/leap/15.6/repo/oss/\ntype=rpm-md\nkeeppackages=0\n"
);
my $suse = $S->collect( target => { root => $root } );
is( $suse->[0]{signed},   1,  'SUSE gpgcheck default on' );
is( $suse->[0]{priority}, 99, 'SUSE priority default' );
is_deeply(
	$suse->[0]{extra},
	{
		url_type    => 'baseurl',
		description => 'Main',
		type        => 'rpm-md',
		autorefresh => 1
	},
	'SUSE extra'
);

# Arch
my $A = 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Arch';
$write->(
	'/etc/pacman.d/mirrorlist',
	"#Server = https://no.example.com/\$repo\nServer = https://mirror.example.com/\$repo/os/\$arch\n"
);
my $arch = $A->can('parse_pacman_conf')->(
	"[options]\nSigLevel = Required DatabaseOptional\n[core]\nInclude = /etc/pacman.d/mirrorlist\n"
		. "#[testing]\n#Include = /etc/pacman.d/mirrorlist\n[local]\nSigLevel = Never\nServer = file:///srv/local\n",
	$root
);
is_deeply(
	$arch,
	[
		{
			name     => 'core',
			url      => 'https://mirror.example.com/$repo/os/$arch',
			enabled  => 1,
			signed   => 1,
			key      => undef,
			priority => undef,
			file     => '/etc/pacman.conf',
			managed  => 0,
			extra    => { include => '/etc/pacman.d/mirrorlist' },
		},
		{
			name     => 'local',
			url      => 'file:///srv/local',
			enabled  => 1,
			signed   => 0,
			key      => undef,
			priority => undef,
			file     => '/etc/pacman.conf',
			managed  => 0,
			extra    => {},
		},
	],
	'pacman.conf'
);

# Alpine
my $alpine = $by_name->(
	System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Alpine->can('parse_repositories')->(
		"https://dl-cdn.alpinelinux.org/alpine/v3.20/main\n#https://dl-cdn.alpinelinux.org/alpine/v3.20/community\n"
			. "# a comment\n\@edge https://dl-cdn.alpinelinux.org/alpine/edge/main\n"
			. "# dangernoodle local key=local-5f8a.rsa.pub\nhttps://pkg.example.com/alpine/main\n"
	)
);
is_deeply( [ sort( keys( %{$alpine} ) ) ], [ 'edge', 'local', 'v3.20/community', 'v3.20/main' ], 'Alpine names' );
is( $alpine->{'v3.20/community'}{enabled}, 0, 'commented URL is disabled' );
is( $alpine->{edge}{extra}{line},          '@edge https://dl-cdn.alpinelinux.org/alpine/edge/main', 'tagged line' );
is( $alpine->{local}{managed},             1,                                                       'managed' );
is( $alpine->{local}{key},                 '/etc/apk/keys/local-5f8a.rsa.pub',                      'managed key' );
{
	my @warnings;
	local $SIG{__WARN__} = sub { push( @warnings, @_ ) };
	my $short_urls
		= System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Alpine->can('parse_repositories')
		->("/packages\nhttps://example.com\nhttp://mirror.example.com:8080/main\n");
	is_deeply(
		[ map { $_->{name} } @{$short_urls} ],
		[ 'packages', 'example.com', 'mirror.example.com_8080/main' ],
		'Alpine names of one part, the scheme left out, a port\'s : made _'
	);
	ok(
		!(
			grep { System::InvAndConf::Packages::Config::Repos::valid_repo_name( $_->{name} ) == 0 } @{$short_urls}
		),
		'all valid repo names'
	);
	is_deeply( \@warnings, [], 'without warnings' );
}

# Gentoo
my $G = 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Gentoo';
$write->(
	'/usr/share/portage/config/repos.conf',
	"[DEFAULT]\nmain-repo = gentoo\n\n[gentoo]\nlocation = /var/db/repos/gentoo\nsync-type = rsync\n"
		. "sync-uri = rsync://rsync.gentoo.org/gentoo-portage\nsync-rsync-verify-metamanifest = yes\n"
		. "sync-openpgp-key-path = /usr/share/openpgp-keys/gentoo-release.asc\n"
);
$write->(
	'/etc/portage/repos.conf/local.conf',
	"[gentoo]\nsync-type = git\nsync-uri = https://github.com/gentoo-mirror/gentoo.git\n\n[mine]\nlocation = /var/db/repos/mine\npriority = 50\n"
);
my $gentoo = $by_name->( $G->collect( target => { root => $root } ) );
is( $gentoo->{gentoo}{url},    'https://github.com/gentoo-mirror/gentoo.git', 'override wins' );
is( $gentoo->{gentoo}{signed}, 1,                                             'verify kept from defaults' );
is( $gentoo->{gentoo}{file},   '/etc/portage/repos.conf/local.conf',          'last file' );
is( $gentoo->{mine}{signed},   undef,                                         'local repo, no sync' );
is( $gentoo->{mine}{priority}, 50,                                            'priority' );

# FreeBSD
my $F = 'System::InvAndConf::Packages::Inventory::Repos::backends::FreeBSD';
my $pkg_vv
	= "Version                 : 1.21.3\nRepositories:\n  FreeBSD: { \n    url             : \"pkg+https://pkg.FreeBSD.org/FreeBSD:14:amd64/quarterly\",\n"
	. "    enabled         : yes,\n    priority        : 0,\n    mirror_type     : \"SRV\",\n    signature_type  : \"FINGERPRINTS\",\n"
	. "    fingerprints    : \"/usr/share/keys/pkg\"\n  }\n  local: { \n    url             : \"file:///usr/local/poudriere/data/packages/x\",\n"
	. "    enabled         : no,\n    priority        : 10,\n    signature_type  : \"NONE\"\n  }\n";
is_deeply(
	$F->can('parse_pkg_config')->($pkg_vv),
	[
		{
			name     => 'FreeBSD',
			url      => 'pkg+https://pkg.FreeBSD.org/FreeBSD:14:amd64/quarterly',
			enabled  => 1,
			signed   => 1,
			key      => '/usr/share/keys/pkg',
			priority => 0,
			file     => undef,
			managed  => 0,
			extra    => { signature_type => 'fingerprints', mirror_type => 'srv' },
		},
		{
			name     => 'local',
			url      => 'file:///usr/local/poudriere/data/packages/x',
			enabled  => 0,
			signed   => 0,
			key      => undef,
			priority => 10,
			file     => undef,
			managed  => 0,
			extra    => { signature_type => 'none' },
		},
	],
	'pkg -vv'
);
{
	no warnings 'redefine';
	my @ran;
	local *System::InvAndConf::Util::run_command = sub {
		push( @ran, join( ' ', @_ ) );
		return qq({"jail-information": {"jail": [{"path": "$root"}]}}) if $_[0] eq 'jls';
		return $pkg_vv;
	};
	$write->( '/etc/pkg/FreeBSD.conf',                            "FreeBSD: {\n  url: \"x\"\n}\n" );
	$write->( '/usr/local/etc/pkg/repos/FreeBSD.conf',            "FreeBSD: { enabled: no }\n" );
	$write->( '/usr/local/etc/pkg/repos/dangernoodle-local.conf', "# Added\nlocal: {\n  url: \"x\"\n}\n" );
	my $freebsd = $by_name->( $F->collect( target => { jail => 'www' } ) );
	is( $ran[0],                      'pkg -j www -vv',                        'via pkg -j' );
	is( $freebsd->{FreeBSD}{file},    '/usr/local/etc/pkg/repos/FreeBSD.conf', 'last config naming it' );
	is( $freebsd->{FreeBSD}{managed}, 0,                                       'not managed' );
	is( $freebsd->{local}{managed},   1,                                       'managed' );
}

is( System::InvAndConf::Packages::Inventory::Repos::backends::Linux->collect, undef, 'unknown family' );

# the inventory keeps no user or password from a URL
{
	no warnings qw(redefine once);
	local *System::InvAndConf::Packages::Inventory::Repos::collect = sub {
		return [ { name => 'x', url => 'https://user:p@ss@repo.example.com/debian', key => undef, extra => {} } ];
	};
	is(
		System::InvAndConf::Packages::Inventory::Repos->inventory->[0]{url},
		'https://repo.example.com/debian',
		'repo URL credentials not kept'
	);
}

done_testing;
