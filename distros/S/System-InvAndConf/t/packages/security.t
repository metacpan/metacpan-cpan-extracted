#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp ();
use JSON       ();
use System::InvAndConf::Packages::Inventory::Security;
use System::InvAndConf::Packages::Inventory::Security::backends::FreeBSD;
use System::InvAndConf::Packages::Inventory::Security::backends::Linux::Debian;
use System::InvAndConf::Packages::Inventory::Security::backends::Linux::RHEL;
use System::InvAndConf::Packages::Inventory::Security::backends::Linux::SUSE;
use System::InvAndConf::Packages::Inventory::Security::backends::Linux::Arch;
use System::InvAndConf::Packages::Inventory::Security::backends::Linux::Gentoo;
use System::InvAndConf::Packages::Inventory::Security::scanners::Trivy;

my $B = 'System::InvAndConf::Packages::Inventory::Security::backends';
my $F = "${B}::FreeBSD";

my $audit_json
	= '{"pkg_count":1,"packages":{"curl":{"version":"8.4.0","issue_count":1,"issues":[{"Affected":["curl<8.5.0"],"description":"curl -- multiple vulnerabilities","cve":["CVE-2023-46218","CVE-2023-46219"],"url":"https://vuxml.FreeBSD.org/freebsd/1f4d1a0b-9e01-11ee-a6fb-6cc21735f730.html"}]}}}';
is_deeply(
	$F->can('parse_pkg_audit_json')->($audit_json),
	[
		{
			package => 'curl',
			version => '8.4.0',
			vuln_id => '1f4d1a0b-9e01-11ee-a6fb-6cc21735f730',
			cves    => 'CVE-2023-46218,CVE-2023-46219',
			summary => 'curl -- multiple vulnerabilities',
			url     => 'https://vuxml.FreeBSD.org/freebsd/1f4d1a0b-9e01-11ee-a6fb-6cc21735f730.html',
		}
	],
	'pkg audit json'
);
is( $F->can('parse_pkg_audit_json')->('curl-8.4.0 is vulnerable:'), undef, 'not pkg audit json' );

my $text_vulns = $F->can('parse_pkg_audit_text')->(<<'TEXT');
curl-8.4.0 is vulnerable:
  curl -- multiple vulnerabilities
  CVE: CVE-2023-46219
  CVE: CVE-2023-46218
  WWW: https://vuxml.FreeBSD.org/freebsd/1f4d1a0b-9e01-11ee-a6fb-6cc21735f730.html

  curl -- another one
  WWW: https://vuxml.FreeBSD.org/freebsd/2f4d1a0b-9e01-11ee-a6fb-6cc21735f730.html

1 problem(s) in 1 installed package(s) found.
TEXT
is( scalar( @{$text_vulns} ),  2,                                      'pkg audit text' );
is( $text_vulns->[0]{cves},    'CVE-2023-46219,CVE-2023-46218',        'pkg audit text CVEs' );
is( $text_vulns->[1]{vuln_id}, '2f4d1a0b-9e01-11ee-a6fb-6cc21735f730', 'pkg audit text VuXML ID' );

my $debsecan_vulns = "${B}::Linux::Debian"->can('parse_debsecan_detail')->( <<'TEXT', { '7zip' => '24.09+dfsg-8' } );
CVE-2025-11001 (fixed)
  7-Zip ZIP File Parsing Directory Traversal Remote Code Execution Vulne ...
  installed: 7zip 24.09+dfsg-8
             (built from 7zip 24.09+dfsg-8)
  fixed in unstable: 7zip 25.00+dfsg-1 (source package)
  fix is available for the selected suite (trixie)

TEMP-0000000-ABCDEF
  something odd
  installed: libfoo1 1.2-3
TEXT
is( scalar( @{$debsecan_vulns} ), 2, 'debsecan detail' );
is_deeply(
	$debsecan_vulns->[0],
	{
		package => '7zip',
		version => '24.09+dfsg-8',
		vuln_id => 'CVE-2025-11001',
		cves    => 'CVE-2025-11001',
		summary => '7-Zip ZIP File Parsing Directory Traversal Remote Code Execution Vulne ...',
		url     => 'https://security-tracker.debian.org/tracker/CVE-2025-11001',
	},
	'debsecan CVE'
);
is( $debsecan_vulns->[1]{cves}, undef, 'debsecan non CVE ID' );

is_deeply(
	"${B}::Linux::RHEL"->can('parse_dnf_updateinfo')->(
		"RHSA-2024:1234 Important/Sec. openssl-libs-1:3.0.7-27.el9.x86_64\n",
		[ { name => 'openssl-libs', version => '1:3.0.7-25.el9' } ]
	),
	[
		{
			package       => 'openssl-libs',
			version       => '1:3.0.7-25.el9',
			fixed_version => '1:3.0.7-27.el9',
			vuln_id       => 'RHSA-2024:1234',
			severity      => 'Important',
			summary       => 'Important/Sec., fixed in 1:3.0.7-27.el9'
		}
	],
	'dnf updateinfo, the installed version and the fix'
);
is_deeply(
	"${B}::Linux::RHEL"->can('parse_dnf_updateinfo')->(
			  "Name               Type     Severity  Package                         Issued\n"
			. "FEDORA-2024-1a2b3c security Moderate  openssl-1:3.2.1-2.fc40.x86_64   2024-03-01 00:00:00\n"
	),
	[
		{
			package       => 'openssl',
			version       => undef,
			fixed_version => '1:3.2.1-2.fc40',
			vuln_id       => 'FEDORA-2024-1a2b3c',
			severity      => 'Moderate',
			summary       => 'Moderate, fixed in 1:3.2.1-2.fc40'
		}
	],
	'dnf5 advisory list, the header left out'
);

my $zypper = <<'XML';
<?xml version='1.0'?>
<stream>
<update-status version="0.6">
<update-list>
<update kind="patch" name="openSUSE-SLE-15.6-2024-1234" edition="1" arch="noarch" status="needed" category="security" severity="important">
<summary>Security update for openssl-3 &amp; friends</summary>
<description>Fixes things.</description>
<issue-list>
<issue type="cve" id="CVE-2024-2511"/>
<issue type="bugzilla" id="1222548"/>
<issue id="CVE-2024-4603" type="cve"/>
</issue-list>
</update>
<update kind="patch" name="openSUSE-SLE-15.6-2024-9999" status="applied" category="security"><summary>Old</summary></update>
</update-list>
</update-status>
</stream>
XML
is_deeply(
	"${B}::Linux::SUSE"->can('parse_zypper_patches')->($zypper),
	[
		{
			package => 'openssl-3',
			vuln_id => 'openSUSE-SLE-15.6-2024-1234',
			cves    => 'CVE-2024-2511,CVE-2024-4603',
			summary => 'Security update for openssl-3 & friends, important'
		}
	],
	'zypper security patches still needed'
);

is_deeply(
	"${B}::Linux::Arch"->can('parse_arch_audit')
		->( "Package curl is affected by CVE-2023-38545, CVE-2023-38546. High risk!\n", { curl => '8.3.0-1' } ),
	[
		{
			package => 'curl',
			version => '8.3.0-1',
			vuln_id => 'CVE-2023-38545',
			cves    => 'CVE-2023-38545',
			summary => 'High risk!',
			url     => 'https://security.archlinux.org/CVE-2023-38545'
		},
		{
			package => 'curl',
			version => '8.3.0-1',
			vuln_id => 'CVE-2023-38546',
			cves    => 'CVE-2023-38546',
			summary => 'High risk!',
			url     => 'https://security.archlinux.org/CVE-2023-38546'
		},
	],
	'arch-audit'
);

is_deeply(
	"${B}::Linux::Gentoo"->can('parse_glsa_check')->(
		"202401-01 [N] OpenSSL: Multiple Vulnerabilities ( dev-libs/openssl )\n",
		{ 'dev-libs/openssl' => '3.0.13-r2' }
	),
	[
		{
			package => 'dev-libs/openssl',
			version => '3.0.13-r2',
			vuln_id => 'GLSA-202401-01',
			summary => 'OpenSSL: Multiple Vulnerabilities',
			url     => 'https://security.gentoo.org/glsa/202401-01'
		}
	],
	'glsa-check'
);

# merge
my $merged = System::InvAndConf::Packages::Inventory::Security::merge(
	[
		{ package => 'libssl3', vuln_id => 'CVE-2024-9143', cves => 'CVE-2024-9143', source => 'debsecan' },
		{ package => 'curl',    vuln_id => 'RHSA-1',        cves => undef,           source => 'dnf' },
	],
	[
		{
			package       => 'libssl3',
			vuln_id       => 'CVE-2024-9143',
			cves          => 'CVE-2024-9143',
			severity      => 'low',
			fixed_version => '3.0.15-1',
			source        => 'trivy'
		},
		{ package => 'zlib1g', vuln_id => 'CVE-2023-45853', cves => 'CVE-2023-45853', source => 'trivy' },
		{
			package => 'log4j',
			vuln_id => 'CVE-2024-9143',
			cves    => 'CVE-2024-9143',
			target  => 'a.jar',
			source  => 'trivy'
		},
	],
	'trivy'
);
is( scalar( @{$merged} ),        4,                'merge drops scanner copies of CVEs the native tool found' );
is( $merged->[0]{source},        'debsecan,trivy', 'merged source' );
is( $merged->[0]{severity},      'low',            'merged severity' );
is( $merged->[0]{fixed_version}, '3.0.15-1',       'merged fixed version' );
is( $merged->[1]{source},        'dnf',            'advisories without CVEs kept apart' );
ok( ( grep { ( $_->{target} // '' ) eq 'a.jar' } @{$merged} ), 'language findings never merged away' );
is_deeply(
	[
		map { $_->{package} . ' ' . $_->{source} } @{
			System::InvAndConf::Packages::Inventory::Security::merge(
				[
					{
						package => 'libssl3t64',
						vuln_id => 'CVE-2025-1',
						cves    => 'CVE-2025-1',
						source  => 'debsecan'
					}
				],
				[ { package => 'zlib1g', vuln_id => 'CVE-2025-1', cves => 'CVE-2025-1', source => 'trivy' } ],
				'trivy'
			)
		}
	],
	[ 'libssl3t64 debsecan', 'zlib1g trivy' ],
	'the same CVE for another package not merged, both kept'
);
is(
	System::InvAndConf::Packages::Inventory::Security::merge(
		[
			{
				package => 'curl',
				vuln_id => 'x',
				cves    => 'CVE-2023-1,CVE-2023-2,CVE-2023-3',
				source  => 'pkg audit'
			}
		],
		[
			map { { package => 'curl', vuln_id => $_, cves => $_, source => 'trivy' } }
				qw(CVE-2023-1 CVE-2023-2 CVE-2023-3)
		],
		'trivy'
	)->[0]{source},
	'pkg audit,trivy',
	'the scanner named once, however many CVEs matched'
);

# pkg audit for a jail, by name and version against the host's database
{
	my $dir = File::Temp::tempdir( CLEANUP => 1 );
	open( my $fh, '>', "$dir/vuln.xml" ) or die($OS_ERROR);
	close($fh);
	local $System::InvAndConf::Packages::Inventory::Security::backends::FreeBSD::VULN_XML = "$dir/vuln.xml";
	my @ran;
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command_status = sub {
		push( @ran, join( ' ', @_ ) );
		return ( $audit_json, 1 );
	};
	my $jail = $F->collect( target => { jail => 'www' }, installed => [ { name => 'curl', version => '8.4.0' } ] );
	is( $ran[-1], 'pkg audit -q --raw=json-compact curl-8.4.0', 'audited by name and version' );
	is_deeply( [ map { $_->{package} } @{ $jail->{items} } ],                        ['curl'], 'jail vulnerabilities' );
	is_deeply( $F->collect( target => { jail => 'www' }, installed => [] )->{items}, [],       'no packages, none' );
	local $System::InvAndConf::Packages::Inventory::Security::backends::FreeBSD::VULN_XML = "$dir/nonexistent";
	is( $F->collect, undef, 'no vulnerability database, no checking' );
}

# native plus scanner
{
	no warnings qw(redefine once);
	my %scanner_opts;
	local *System::InvAndConf::Packages::Inventory::Security::backends::Linux::Debian::collect = sub {
		return {
			items   => [ { package => 'openssl', vuln_id => 'CVE-2024-9143', cves => 'CVE-2024-9143' } ],
			source  => 'debsecan',
			db_time => 1,
		};
	};
	local *System::InvAndConf::Packages::Inventory::Security::scanners::Trivy::host = sub {
		my ( $class, %opts ) = @_;
		%scanner_opts = %opts;
		return {
			items => [
				{
					package => 'log4j',
					vuln_id => 'CVE-2021-44228',
					cves    => 'CVE-2021-44228',
					target  => 'a.jar',
					source  => 'trivy'
				}
			],
			db_time    => 2,
			scanned_at => 3,
		};
	}; ## end *System::InvAndConf::Packages::Inventory::Security::scanners::Trivy::host = sub
	my %opts     = ( os => 'linux', family => 'debian', state_dir => '/nonexistent', trivy => { interval => 60 } );
	my $security = System::InvAndConf::Packages::Inventory::Security->collect(%opts);
	is_deeply( $security->{sources},                             [ 'debsecan', 'trivy' ], 'both sources' );
	is_deeply( [ map { $_->{source} } @{ $security->{items} } ], [ 'debsecan', 'trivy' ], 'source filled in' );
	is_deeply( $security->{scanners}, { trivy => { db_time => 2, scanned_at => 3 } }, 'scanner times' );
	is( $scanner_opts{os},       0,  'scanner only does language packages with a native source' );
	is( $scanner_opts{interval}, 60, 'scanner options passed on' );
	is_deeply( System::InvAndConf::Packages::Inventory::Security->collect( %opts, scanners => [] )->{sources},
		['debsecan'], 'scanner left out' );
	ok( !eval { System::InvAndConf::Packages::Inventory::Security->collect( %opts, scanners => ['nope'] ); 1 },
		'unknown scanner' );

	local *System::InvAndConf::Packages::Inventory::Security::backends::Linux::Debian::collect = sub { return undef };
	System::InvAndConf::Packages::Inventory::Security->collect(%opts);
	is( $scanner_opts{os}, 1, 'scanner does OS packages without a native source' );
	local *System::InvAndConf::Packages::Inventory::Security::scanners::Trivy::host = sub { return undef };
	is( System::InvAndConf::Packages::Inventory::Security->collect(%opts),
		undef, 'nothing checked is undef, not clean' );
}

done_testing;
