#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp               ();
use File::Path               ();
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Packages::RPM;
use System::InvAndConf::Packages::Inventory::Installed;
use System::InvAndConf::Packages::Inventory::Installed::backends::FreeBSD;
use System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Debian;
use System::InvAndConf::Packages::Inventory::Installed::backends::Linux::RHEL;
use System::InvAndConf::Packages::Inventory::Installed::backends::Linux::SUSE;
use System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Arch;
use System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Alpine;
use System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Gentoo;

my $B = 'System::InvAndConf::Packages::Inventory::Installed::backends';

# writes a file under a dir, making the dirs on the way
sub write_file {
	my ( $path, $content ) = @_;
	my $dir = $path;
	$dir =~ s{/[^/]+\z}{};
	File::Path::make_path($dir);
	open( my $fh, '>', $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
	return;
} ## end sub write_file

# FreeBSD, the repo and automatic flag come with the query
is_deeply(
	"${B}::FreeBSD"->can('parse_pkg_query')->(
			  "openssl\t3.0.15,1\tFreeBSD:14:amd64\tsecurity/openssl\tFreeBSD\t0\n"
			. "nginx\t1.26.2\tFreeBSD:14:amd64\twww/nginx\tunknown-repository\t1\n"
			. "old\t1.0\tFreeBSD:14:amd64\tmisc/old\n"
	),
	[
		{
			name      => 'openssl',
			version   => '3.0.15,1',
			arch      => 'FreeBSD:14:amd64',
			origin    => 'security/openssl',
			manager   => 'pkg',
			repo      => 'FreeBSD',
			automatic => 0,
		},
		{
			name      => 'nginx',
			version   => '1.26.2',
			arch      => 'FreeBSD:14:amd64',
			origin    => 'www/nginx',
			manager   => 'pkg',
			repo      => undef,
			automatic => 1,
		},
		{
			name      => 'old',
			version   => '1.0',
			arch      => 'FreeBSD:14:amd64',
			origin    => 'misc/old',
			manager   => 'pkg',
			repo      => undef,
			automatic => undef,
		},
	],
	'pkg query with %R and %a, unknown repo and missing fields undef'
);
is( "${B}::FreeBSD"->can('parse_pkg_query')->(undef), undef, 'nothing to parse' );

# Debian
my $D = "${B}::Linux::Debian";
is_deeply(
	$D->can('parse_dpkg_query')->("ii \topenssl\t3.5.1-1\tamd64\topenssl\nrc \told\t1.0\tamd64\told\n"),
	[
		{
			name      => 'openssl',
			version   => '3.5.1-1',
			arch      => 'amd64',
			origin    => 'openssl',
			manager   => 'dpkg',
			repo      => undef,
			automatic => undef
		}
	],
	'dpkg-query keeps only installed'
);
is_deeply(
	[
		map { $_->{name} } @{
			$D->can('parse_dpkg_query')
				->("hi \theld\t1.0\tamd64\theld\nri \tgoing\t1.0\tamd64\tgoing\nhn \tnever\t1.0\tamd64\tnever\n")
		}
	],
	[ 'held', 'going' ],
	'dpkg-query keeps held and marked for removal'
);
is_deeply(
	[
		map { $_->{name} } @{
			$D->can('parse_dpkg_query')->(
					  "iF \thalfconf\t1.0\tamd64\thalfconf\niW \tawaiting\t1.0\tamd64\tawaiting\n"
					. "it \tpending\t1.0\tamd64\tpending\nrc \tconfonly\t1.0\tamd64\tconfonly\n"
					. "un \tnever\t1.0\tamd64\tnever\n"
			)
		}
	],
	[ 'halfconf', 'awaiting', 'pending' ],
	'dpkg-query keeps half configured and those waiting on triggers, not config files only or never installed'
);
my $policy = <<'POLICY';
perl-base:
  Installed: 5.40.1-6+deb13u1
  Candidate: 5.40.1-6+deb13u1
  Version table:
 *** 5.40.1-6+deb13u1 500
        500 http://deb.debian.org/debian trixie/main amd64 Packages
        500 http://deb.debian.org/debian trixie/main i386 Packages
        100 /var/lib/dpkg/status
bash:
  Installed: 5.2.37-2+b5
  Candidate: 5.2.37-2+b10
  Version table:
     5.2.37-2+b10 500
        500 http://deb.debian.org/debian trixie/main amd64 Packages
 *** 5.2.37-2+b5 100
        100 /var/lib/dpkg/status
libc6:i386:
  Installed: 2.41-12
  Candidate: 2.41-12
  Version table:
 *** 2.41-12 500
        500 https://user:secret@mirror.example.net/debian trixie/main i386 Packages
        100 /var/lib/dpkg/status
not-installed:
  Installed: (none)
  Candidate: 1.0-1
  Version table:
     1.0-1 500
        500 http://deb.debian.org/debian trixie/main amd64 Packages
POLICY
is_deeply(
	$D->can('parse_apt_cache_policy')->($policy),
	{
		'perl-base'  => 'deb.debian.org/debian trixie/main',
		'bash'       => undef,
		'libc6:i386' => 'mirror.example.net/debian trixie/main',
	},
	'apt-cache policy, the installed version from a mirror or only the status file, credentials dropped'
);
is( $D->can('parse_apt_cache_policy')->(undef), undef, 'no policy to parse' );
my $extended_states = <<'STATES';
Package: perl-base
Architecture: amd64
Auto-Installed: 1

Package: bash
Architecture: amd64
Auto-Installed: 0

Package: libc6
Architecture: i386
Auto-Installed: 1

Package: oldstyle
Auto-Installed: 1

Package: libc-l10n
Architecture: amd64
Auto-Installed: 1
STATES
is_deeply(
	$D->can('parse_extended_states')->($extended_states),
	{ 'perl-base:amd64' => 1, 'libc6:i386' => 1, 'oldstyle' => 1, 'libc-l10n:amd64' => 1 },
	'extended_states, only Auto-Installed 1, keyed by arch when given'
);
{
	my $debian_packages = [
		{ name => 'perl-base', version => '5.40.1-6+deb13u1', arch => 'amd64' },
		{ name => 'bash',      version => '5.2.37-2+b5',      arch => 'amd64' },
		{ name => 'libc6',     version => '2.41-12',          arch => 'amd64' },
		{ name => 'libc6',     version => '2.41-12',          arch => 'i386' },
		{ name => 'oldstyle',  version => '1.0',              arch => 'all' },
		{ name => 'libc-l10n', version => '2.41-12',          arch => 'all' },
	];
	$D->can('add_details')->(
		$debian_packages,
		$D->can('parse_extended_states')->($extended_states),
		$D->can('parse_apt_cache_policy')->($policy)
	);
	is_deeply(
		[ map { [ @{$_}{qw(name arch repo automatic)} ] } @{$debian_packages} ],
		[
			[ 'perl-base', 'amd64', 'deb.debian.org/debian trixie/main',     1 ],
			[ 'bash',      'amd64', undef,                                   0 ],
			[ 'libc6',     'amd64', undef,                                   0 ],
			[ 'libc6',     'i386',  'mirror.example.net/debian trixie/main', 1 ],
			[ 'oldstyle',  'all',   undef,                                   1 ],
			[ 'libc-l10n', 'all',   undef,                                   1 ],
		],
		'repo and automatic joined by name and arch, one of arch all marked under the native arch, libc6:i386 not marking amd64'
	);
	$D->can('add_details')->( $debian_packages, undef, undef );
	is_deeply(
		[ map { [ @{$_}{qw(repo automatic)} ] } @{$debian_packages} ],
		[ ( [ undef, undef ] ) x 6 ],
		'both undef when neither could be read'
	);

	my $root = File::Temp::tempdir( CLEANUP => 1 );
	is_deeply( $D->can('auto_installed')->($root), {}, 'no extended_states, nothing marked automatic' );
	write_file( "$root/var/lib/apt/extended_states", $extended_states );
	is_deeply(
		$D->can('auto_installed')->($root),
		{ 'perl-base:amd64' => 1, 'libc6:i386' => 1, 'oldstyle' => 1, 'libc-l10n:amd64' => 1 },
		'extended_states read under a root'
	);

	# apt-cache run in batches, as name:arch, under the root with its cache off
	my @ran;
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub {
		push( @ran, join( ' ', @_ ) );
		return $policy;
	};
	local $System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Debian::APT_CACHE_BATCH = 2;
	my $repos = $D->can('apt_cache_policy')->( $root, $debian_packages );
	is_deeply(
		\@ran,
		[
			"apt-cache -o Dir=$root -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= policy perl-base:amd64 bash:amd64",
			"apt-cache -o Dir=$root -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= policy libc6:amd64 libc6:i386",
			"apt-cache -o Dir=$root -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= policy oldstyle libc-l10n",
		],
		'apt-cache policy in batches, pointed at the root, arch all by name alone'
	);
	is( $repos->{'perl-base'}, 'deb.debian.org/debian trixie/main', 'batches merged' );
	@ran = ();
	$D->can('apt_cache_policy')->( undef, [ $debian_packages->[0] ] );
	is_deeply( \@ran, ['apt-cache policy perl-base:amd64'], 'host apt-cache as is' );
	local *System::InvAndConf::Util::run_command = sub { return undef };
	is( $D->can('apt_cache_policy')->( undef, $debian_packages ), undef, 'apt-cache failing is unknown' );
}

# rpm, then dnf for RHEL
is_deeply(
	System::InvAndConf::Packages::RPM::parse_query(
		"openssl\t1:3.0.7-25.el9\tx86_64\topenssl-3.0.7-25.el9.src.rpm\nbash\t0:5.1.8-9.el9\tx86_64\tbash-5.1.8-9.el9.src.rpm\ngpg-pubkey\t0:abc-def\t(none)\t(none)\n"
	),
	[
		{ name => 'openssl', version => '1:3.0.7-25.el9', arch => 'x86_64', origin => 'openssl', manager => 'rpm' },
		{ name => 'bash',    version => '5.1.8-9.el9',    arch => 'x86_64', origin => 'bash',    manager => 'rpm' },
	],
	'rpm query'
);
my $R = "${B}::Linux::RHEL";
is_deeply(
	$R->can('parse_dnf_repoquery')->(
			  "openssl\t1:3.0.7-25.el9\tx86_64\tbaseos\tdependency\n"
			. "bash\t0:5.1.8-9.el9\tx86_64\t\@anaconda\tuser\n"
			. "local-tool\t1.0-1.el9\tnoarch\t\@\@commandline\tUser\n"
			. "vim-data\t2:9.0-1.el9\tnoarch\tappstream\tWeak Dependency\n"
			. "mystery\t1.0-1\tx86_64\t\@System\tunknown\n"
			. "blank\t1.0-1\tx86_64\t\tGroup\n"
	),
	{
		"openssl\t1:3.0.7-25.el9\tx86_64" => { repo => 'baseos',       automatic => 1 },
		"bash\t5.1.8-9.el9\tx86_64"       => { repo => 'anaconda',     automatic => 0 },
		"local-tool\t1.0-1.el9\tnoarch"   => { repo => '@commandline', automatic => 0 },
		"vim-data\t2:9.0-1.el9\tnoarch"   => { repo => 'appstream',    automatic => 1 },
		"mystery\t1.0-1\tx86_64"          => { repo => undef,          automatic => undef },
		"blank\t1.0-1\tx86_64"            => { repo => undef,          automatic => 0 },
	},
	'dnf repoquery rows, dnf4 @ prefix dropped, @System and unknown reasons undef'
);
{
	my $rpm_packages
		= System::InvAndConf::Packages::RPM::parse_query(
			  "openssl\t1:3.0.7-25.el9\tx86_64\topenssl-3.0.7-25.el9.src.rpm\n"
			. "bash\t0:5.1.8-9.el9\tx86_64\tbash-5.1.8-9.el9.src.rpm\n"
			. "orphan\t0:2.0-1.el9\tx86_64\torphan-2.0-1.el9.src.rpm\n" );
	$R->can('add_details')->(
		$rpm_packages,
		$R->can('parse_dnf_repoquery')
			->("openssl\t1:3.0.7-25.el9\tx86_64\tbaseos\tdependency\nbash\t5.1.8-9.el9\tx86_64\t\@baseos\tuser\n")
	);
	is_deeply(
		[ map { [ @{$_}{qw(name repo automatic)} ] } @{$rpm_packages} ],
		[ [ 'openssl', 'baseos', 1 ], [ 'bash', 'baseos', 0 ], [ 'orphan', undef, undef ] ],
		'dnf rows joined to the rpm list by name, evr, and arch, no match undef'
	);
	$R->can('add_details')->( $rpm_packages, undef );
	is_deeply(
		[ map { [ @{$_}{qw(repo automatic)} ] } @{$rpm_packages} ],
		[ ( [ undef, undef ] ) x 3 ],
		'without dnf both undef'
	);
}

# rpm, then zypper and AutoInstalled for SUSE
my $S          = "${B}::Linux::SUSE";
my $zypper_xml = <<'XML';
<?xml version='1.0'?>
<stream>
<search-result version="0.0">
<solvable-list>
<solvable status="installed" name="bash" kind="package" edition="5.2.26-15.1" arch="x86_64" repository="repo-oss"/>
<solvable status="installed" name="bash" kind="package" edition="5.2.26-15.1" arch="x86_64" repository="repo-mirror"/>
<solvable status="installed" name="local-tool" kind="package" edition="1.0-1.1" arch="noarch" repository="(System Packages)"/>
<solvable status="installed" name="openssl" kind="package" edition="1:3.1.4-150600.5.3" arch="x86_64" repository="repo-update"/>
<solvable status="installed" name="kde" kind="pattern" edition="20240101-1.1" arch="x86_64" repository="repo-oss"/>
</solvable-list>
</search-result>
</stream>
XML
is_deeply(
	$S->can('parse_zypper_search')->($zypper_xml),
	{ "bash\t5.2.26-15.1\tx86_64" => 'repo-oss', "openssl\t1:3.1.4-150600.5.3\tx86_64" => 'repo-update' },
	'zypper search XML, first repo kept, system packages and patterns left out'
);
is_deeply(
	$S->can('parse_auto_installed')->("libzstd1\n\nlibopenssl3\n"),
	{ libzstd1 => 1, libopenssl3 => 1 },
	'AutoInstalled names'
);
{
	my $rpm_packages
		= System::InvAndConf::Packages::RPM::parse_query( "bash\t0:5.2.26-15.1\tx86_64\tbash-5.2.26-15.1.src.rpm\n"
			. "openssl\t1:3.1.4-150600.5.3\tx86_64\topenssl-3.1.4-150600.5.3.src.rpm\n"
			. "local-tool\t0:1.0-1.1\tnoarch\tlocal-tool-1.0-1.1.src.rpm\n" );
	$S->can('add_details')->( $rpm_packages, $S->can('parse_zypper_search')->($zypper_xml), { openssl => 1 } );
	is_deeply(
		[ map { [ @{$_}{qw(name repo automatic)} ] } @{$rpm_packages} ],
		[ [ 'bash', 'repo-oss', 0 ], [ 'openssl', 'repo-update', 1 ], [ 'local-tool', undef, 0 ] ],
		'zypper repos and AutoInstalled joined'
	);
	my $root = File::Temp::tempdir( CLEANUP => 1 );
	is_deeply( $S->can('auto_installed')->($root), {}, 'no AutoInstalled, nothing marked automatic' );
	write_file( "$root/var/lib/zypp/AutoInstalled", "libzstd1\n" );
	is_deeply( $S->can('auto_installed')->($root), { libzstd1 => 1 }, 'AutoInstalled read under a root' );
	$S->can('add_details')->( $rpm_packages, undef, undef );
	is_deeply(
		[ map { [ @{$_}{qw(repo automatic)} ] } @{$rpm_packages} ],
		[ ( [ undef, undef ] ) x 3 ],
		'without zypper or the file both undef'
	);
}

# Arch
my $A = "${B}::Linux::Arch";
is_deeply(
	$A->can('parse_pacman_query')->("openssl 3.3.1-1\ncurl 8.9.0-1\n"),
	[
		{
			name      => 'openssl',
			version   => '3.3.1-1',
			arch      => undef,
			origin    => undef,
			manager   => 'pacman',
			repo      => undef,
			automatic => undef
		},
		{
			name      => 'curl',
			version   => '8.9.0-1',
			arch      => undef,
			origin    => undef,
			manager   => 'pacman',
			repo      => undef,
			automatic => undef
		}
	],
	'pacman -Q'
);
is_deeply( $A->can('parse_name_list')->("glibc\nzlib\n"), { glibc => 1, zlib => 1 }, 'pacman -Qdq names' );
is_deeply(
	$A->can('parse_sync_list')->(
		"core openssl 3.3.1-1 [installed]\nextra curl 8.9.0-1\ncore zlib 1:1.3.1-2 [installed: 1:1.3.1-1]\nextra openssl 3.3.1-1\n"
	),
	{ "openssl\t3.3.1-1" => 'core', "curl\t8.9.0-1" => 'extra', "zlib\t1:1.3.1-2" => 'core' },
	'pacman -Sl, the first repo listing a name and version'
);
{
	my $arch_packages = $A->can('parse_pacman_query')->("openssl 3.3.1-1\nzlib 1:1.3.1-1\nyay 12.3.5-1\n");
	$A->can('add_details')
		->( $arch_packages, { zlib => 1 }, { "openssl\t3.3.1-1" => 'core', "zlib\t1:1.3.1-2" => 'core' } );
	is_deeply(
		[ map { [ @{$_}{qw(name repo automatic)} ] } @{$arch_packages} ],
		[ [ 'openssl', 'core', 0 ], [ 'zlib', undef, 1 ], [ 'yay', undef, 0 ] ],
		'sync repo by name and version, dependencies automatic, AUR and outdated without a repo'
	);
	$A->can('add_details')->( $arch_packages, undef, undef );
	is_deeply(
		[ map { [ @{$_}{qw(repo automatic)} ] } @{$arch_packages} ],
		[ ( [ undef, undef ] ) x 3 ],
		'both undef when pacman did not say'
	);
}

# Alpine
my $K = "${B}::Linux::Alpine";
is_deeply(
	$K->can('parse_apk_list')->(
		"musl-1.2.5-r0 x86_64 {musl} (MIT) [installed]\nlibcrypto3-3.3.2-r0 x86_64 {openssl} (Apache-2.0) [installed]\n"
	),
	[
		{
			name      => 'musl',
			version   => '1.2.5-r0',
			arch      => 'x86_64',
			origin    => 'musl',
			manager   => 'apk',
			repo      => undef,
			automatic => undef
		},
		{
			name      => 'libcrypto3',
			version   => '3.3.2-r0',
			arch      => 'x86_64',
			origin    => 'openssl',
			manager   => 'apk',
			repo      => undef,
			automatic => undef
		},
	],
	'apk list'
);
is_deeply(
	$K->can('parse_world')->("busybox=1.36.1-r0\ncurl\@edge\nnginx\nzsh>5\n# note\n\n"),
	{ busybox => 1, curl => 1, nginx => 1, zsh => 1 },
	'apk world names without constraints and tags'
);
{
	my $apk_packages
		= $K->can('parse_apk_list')
		->(
		"busybox-1.36.1-r0 x86_64 {busybox} (GPL-2.0-only) [installed]\nlibcrypto3-3.3.2-r0 x86_64 {openssl} (Apache-2.0) [installed]\n"
		);
	$K->can('add_details')->( $apk_packages, { busybox => 1 } );
	is_deeply(
		[ map { [ @{$_}{qw(name repo automatic)} ] } @{$apk_packages} ],
		[ [ 'busybox', undef, 0 ], [ 'libcrypto3', undef, 1 ] ],
		'not in world is automatic, no repo'
	);
	$K->can('add_details')->( $apk_packages, undef );
	is_deeply( [ map { $_->{automatic} } @{$apk_packages} ], [ undef, undef ], 'no world file, undef' );
}

# Gentoo
my $G      = "${B}::Linux::Gentoo";
my $gentoo = File::Temp::tempdir( CLEANUP => 1 );
File::Path::make_path( "$gentoo/var/db/pkg/dev-libs/openssl-3.0.13-r2", "$gentoo/var/db/pkg/sys-apps/portage-3.0.65" );
write_file( "$gentoo/var/db/pkg/dev-libs/openssl-3.0.13-r2/CHOST", "x86_64-pc-linux-gnu\n" );
is_deeply(
	$G->collect( target => { root => $gentoo } ),
	[
		{
			name      => 'dev-libs/openssl',
			version   => '3.0.13-r2',
			arch      => 'x86_64-pc-linux-gnu',
			origin    => undef,
			manager   => 'portage',
			repo      => undef,
			automatic => undef
		},
		{
			name      => 'sys-apps/portage',
			version   => '3.0.65',
			arch      => undef,
			origin    => undef,
			manager   => 'portage',
			repo      => undef,
			automatic => undef
		},
	],
	'Gentoo packages from the Portage database under a root, without a world file or repository files'
);
is_deeply(
	$G->can('parse_world')->(
			  "app-shells/zsh\ndev-lang/python:3.12\n=www-servers/nginx-1.26.2\n>=dev-libs/openssl-3.0\n"
			. "sys-apps/portage::gentoo\n\@kde\n# comment\n"
	),
	{
		'app-shells/zsh'    => 1,
		'dev-lang/python'   => 1,
		'www-servers/nginx' => 1,
		'dev-libs/openssl'  => 1,
		'sys-apps/portage'  => 1,
	},
	'world atoms down to category/name, sets left out'
);
write_file( "$gentoo/var/db/pkg/dev-libs/openssl-3.0.13-r2/repository", "gentoo\n" );
write_file( "$gentoo/var/db/pkg/sys-apps/portage-3.0.65/repository",    "gentoo\n" );
write_file( "$gentoo/var/lib/portage/world",                            "app-shells/zsh\n" );
is_deeply(
	[ map { [ @{$_}{qw(name repo automatic)} ] } @{ $G->collect( target => { root => $gentoo } ) } ],
	[ [ 'dev-libs/openssl', 'gentoo', 1 ], [ 'sys-apps/portage', 'gentoo', 1 ] ],
	'repository files and the world file read, not in world is automatic'
);
write_file( "$gentoo/var/lib/portage/world",      "=dev-libs/openssl-3.0.13-r2\n" );
write_file( "$gentoo/var/lib/portage/world_sets", "\@tools\n\@module-rebuild\n" );
write_file( "$gentoo/etc/portage/sets/tools",     "sys-apps/portage:0\n" );
is_deeply(
	$G->can('world_atoms')->($gentoo),
	{ 'dev-libs/openssl' => 1, 'sys-apps/portage' => 1 },
	'world plus the sets in world_sets that are files, others skipped'
);
is_deeply(
	[ map { [ @{$_}{qw(name automatic)} ] } @{ $G->collect( target => { root => $gentoo } ) } ],
	[ [ 'dev-libs/openssl', 0 ], [ 'sys-apps/portage', 0 ] ],
	'a versioned world entry and a set file both count as asked for'
);

# each tool pointed at a root its own way, and FreeBSD jails
{
	my $root = File::Temp::tempdir( CLEANUP => 1 );
	File::Path::make_path( "$root/www/var/db/pkg", "$root/empty/var/db/pkg" );
	open( my $fh, '>', "$root/www/var/db/pkg/local.sqlite" ) or die($OS_ERROR);
	close($fh);

	my @ran;
	my %answers;
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command_status = fake_commands( \%answers, ran => \@ran );
	$D->collect( target => { root => '/proc/1/root' } );
	like( $ran[-1], qr{\Adpkg-query --admindir=/proc/1/root/var/lib/dpkg -W }, 'dpkg-query admindir' );
	System::InvAndConf::Packages::RPM::installed('/proc/1/root');
	like( $ran[-1], qr{\Arpm --root /proc/1/root -qa }, 'rpm root' );
	$A->collect( target => { root => '/proc/1/root' } );
	is( $ran[-1], 'pacman --dbpath /proc/1/root/var/lib/pacman -Q', 'pacman dbpath' );
	$K->collect( target => { root => '/proc/1/root' } );
	is( $ran[-1], 'apk --root /proc/1/root list --installed', 'apk root' );

	# the follow up commands go by the same root
	my $pacman = 'pacman --dbpath /proc/1/root/var/lib/pacman';
	$answers{"$pacman -Q"}   = "openssl 3.3.1-1\nzlib 1:1.3.1-2\n";
	$answers{"$pacman -Qdq"} = "zlib\n";
	$answers{"$pacman -Sl"}  = "core openssl 3.3.1-1 [installed]\n";
	is_deeply(
		[ map { [ @{$_}{qw(name repo automatic)} ] } @{ $A->collect( target => { root => '/proc/1/root' } ) } ],
		[ [ 'openssl', 'core', 0 ], [ 'zlib', undef, 1 ] ],
		'pacman -Qdq and -Sl with the same dbpath'
	);
	is_deeply( [ @ran[ -3 .. -1 ] ], [ "$pacman -Q", "$pacman -Qdq", "$pacman -Sl" ], 'pacman commands' );
	File::Path::make_path("$root/alpine/etc/apk");
	write_file( "$root/alpine/etc/apk/world", "busybox\n" );
	$answers{"apk --root $root/alpine list --installed"}
		= "busybox-1.36.1-r0 x86_64 {busybox} (GPL-2.0-only) [installed]\nmusl-1.2.5-r0 x86_64 {musl} (MIT) [installed]\n";
	is_deeply(
		[ map { [ @{$_}{qw(name automatic)} ] } @{ $K->collect( target => { root => "$root/alpine" } ) } ],
		[ [ 'busybox', 0 ], [ 'musl', 1 ] ],
		'apk world read under the root'
	);
	my $dnf_installroot = 'dnf -q --installroot=/proc/1/root repoquery --installed --queryformat ';
	local *System::InvAndConf::Util::find_in_path = sub { return '/usr/bin/' . $_[0] };
	$R->can('dnf_details')->('/proc/1/root');
	like(
		$ran[-1],
		qr{\A\Q$dnf_installroot\E%\{name\}\\t%\{evr\}\\t%\{arch\}\\t%\{from_repo\}\\t%\{reason\}\\n\z},
		'dnf repoquery installroot'
	);
	$R->can('dnf_details')->(undef);
	like( $ran[-1], qr{\Adnf -q repoquery --installed --queryformat }, 'dnf repoquery for the host' );
	$S->collect( target => { root => '/proc/1/root' } );
	is( scalar( grep { /\Azypper / } @ran ), 0, 'zypper not pointed at a root' );
	local *System::InvAndConf::Util::find_in_path = sub { return undef };
	is( $R->can('dnf_details')->(undef), undef, 'no dnf, nothing known' );

	my $F     = "${B}::FreeBSD";
	my $query = q{query %n\t%v\t%q\t%o\t%R\t%a};
	is_deeply( $F->collect( target => { root => "$root/empty", jail => 3 } ), [], 'no package database, none' );
	$answers{"pkg -j 1 $query"} = "nginx\t1.26.1\tFreeBSD:14:amd64\twww/nginx\tFreeBSD\t0\n";
	is_deeply( [ map { $_->{name} } @{ $F->collect( target => { root => "$root/www", jail => 1 } ) } ],
		['nginx'], 'pkg -j after pkg -r fails' );
	is_deeply( [ @ran[ -2, -1 ] ], [ "pkg -r $root/www $query", "pkg -j 1 $query" ], 'pkg -r tried first' );
	is( $F->collect( target => { jail => 2 } ), undef, 'jail not running' );
}

is_deeply( System::InvAndConf::Packages::Inventory::Installed->versions( [ { name => 'curl', version => '8.9.0' } ] ),
	{ curl => '8.9.0' }, 'versions' );
is_deeply(
	System::InvAndConf::Packages::Inventory::Installed->aliases(
		[ { name => 'libc6', arch => 'amd64' }, { name => 'libc6', arch => 'i386' } ], 'debian'
	),
	{ libc6 => ['libc6'], 'libc6:amd64' => ['libc6'], 'libc6:i386' => ['libc6'] },
	'aliases, Debian name:arch'
);
is_deeply(
	System::InvAndConf::Packages::Inventory::Installed->aliases(
		[ { name => 'dev-libs/tool' }, { name => 'app-misc/tool' } ], 'gentoo'
	),
	{
		'dev-libs/tool' => ['dev-libs/tool'],
		'app-misc/tool' => ['app-misc/tool'],
		tool            => [ 'app-misc/tool', 'dev-libs/tool' ]
	},
	'aliases, Gentoo bare name, in two categories'
);
is_deeply(
	System::InvAndConf::Packages::Inventory::Installed->aliases(
		[ { name => 'openssl', arch => 'x86_64' } ], 'rhel'
	),
	{ openssl => ['openssl'] },
	'aliases, others only by name'
);

done_testing;
