#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use Monitoring::Sneck::DangerNoodle::Agent::Inventory;

# How packages are listed and checked is tested in System::InvAndConf::Packages.
# This checks they are added to the report as the server takes them.

# the host, from the tree as System::InvAndConf::Packages gives it
{
	my $inventory = {
		packages => {
			installed => [ { name => 'openssl', version => '3.5.1-1', update_version => 'unknown' } ],
			updates   => [ { name => 'openssl' }, { name => 'curl' } ],
			totals    => { pending_updates => 2 },
			holds     => [ { name => 'curl' } ],
			repos     => [
				{
					name        => 'vendor',
					url         => 'https://vendor.example.com/apt',
					enabled     => 1,
					signing_key => '/etc/apt/keyrings/vendor.asc',
					raw         => { suites => 'trixie' }
				}
			],
			security => {
				items => [
					{
						package => 'openssl',
						vuln_id => 'CVE-2026-1',
						source  => 'debsecan'
					}
				],
				sources  => [ 'debsecan', 'trivy' ],
				source   => 'debsecan+trivy',
				db_time  => undef,
				scanners => { trivy => { db_time => 10, scanned_at => 20 } },
			},
			auto_updates     => { tool => 'unattended-upgrades', enabled => 1, policy => 'security', raw => {} },
			interpreters     => [],
			language_modules => [],
		},
		skipped => [],
		errors  => {},
	};
	my $report = Monitoring::Sneck::DangerNoodle::Agent::Inventory::report($inventory);
	is_deeply(
		$report->{packages},
		[ { name => 'openssl', version => '3.5.1-1', update_version => 'unknown' } ],
		'packages.installed to packages'
	);
	is( scalar( @{ $report->{vulnerabilities} } ), 1, 'packages.security.items to vulnerabilities' );
	is_deeply( $report->{holds}, [ { name => 'curl' } ], 'packages.holds to holds' );
	is( $report->{repos}[0]{signing_key}, '/etc/apt/keyrings/vendor.asc', 'packages.repos to repos' );
	is_deeply(
		$report->{auto_updates},
		[ { tool => 'unattended-upgrades', enabled => 1, policy => 'security', raw => {} } ],
		'packages.auto_updates to auto_updates, its one row'
	);
	is_deeply(
		[ $report->{interpreters}, $report->{language_modules} ],
		[ [],                      [] ],
		'interpreters and language modules'
	);
	is_deeply(
		[ @{ $report->{system} }{qw(pending_updates vuln_source vuln_db_time trivy_db_time trivy_scan_time)} ],
		[ 2, 'debsecan+trivy', undef, 10, 20 ],
		'system fields, from packages.totals and packages.security'
	);
	my @package_sections = qw(packages holds repos vulnerabilities auto_updates interpreters language_modules);
	my %skipped          = map { $_ => 1 } @{ $report->{skipped} };
	is_deeply( [ grep { $skipped{$_} } @package_sections ], [], 'not skipped' );

	my $none = Monitoring::Sneck::DangerNoodle::Agent::Inventory::report(
		{
			packages => {},
			skipped  => [qw(packages.installed packages.updates packages.security)],
			errors   => { 'packages.installed' => 'boom' }
		}
	);
	%skipped = map { $_ => 1 } @{ $none->{skipped} };
	is_deeply( [ grep { !$skipped{$_} } @package_sections ], [], 'nothing known is skipped, not empty' );
	is( $none->{system}{raw}{errors}{packages}, 'boom', 'error kept' );
	is( $none->{system}{pending_updates},       undef,  'pending updates unknown' );
	is_deeply( $none->{packages}, [], 'and the section empty' );
}

# inside OSLVMs, from the tree of each as System::InvAndConf leaves it
{
	my $inventory = {
		virtualization => { oslvms => [] },
		oslvm          => {
			'jail/www' => {
				packages => {
					installed => [ { name => 'nginx', version => '1.26.2', update_version => '' } ],
					holds     => [ { name => 'nginx' } ],
					repos     => [
						{
							name        => 'FreeBSD',
							url         => 'pkg+https://pkg.FreeBSD.org/x',
							signing_key => undef,
							raw         => {}
						}
					],
					security => {
						items  => [ { package => 'nginx', vuln_id => 'CVE-2026-1', source => 'pkg audit' } ],
						source => 'pkg audit'
					},
					interpreters     => [ { name     => 'perl', version => '5.40.1' } ],
					language_modules => [ { language => 'perl', module  => 'JSON' } ],
				},
				skipped => [],
				errors  => {}
			},
			'jail/db' => {
				packages => { installed => [ { name => 'postgresql17-server' } ] },
				skipped  => [qw(packages.holds packages.security packages.interpreters)],
				errors   => { 'packages.holds' => 'pkg -j failed' }
			},
			'lxc/build' => {
				packages => {
					installed => [ { name => 'gcc', update_version => undef } ],
					holds     => [],
					repos     => [],
					security  => {
						items =>
							[ { package => 'gcc', vuln_id => 'CVE-2026-2', source => 'trivy', target => undef } ],
						source => 'trivy'
					}
				},
				skipped => [],
				errors  => {}
			},
			'incus/web' => {
				skipped => [qw(packages.installed packages.holds packages.repos)],
				errors  => {
					map { $_ => 'no pid to reach its root by' }
						qw(packages.installed packages.holds packages.repos)
				}
			},
			'docker/redis' => {
				packages => {
					installed => [ { name => 'redis' } ],
					security  => {
						items  => [ { package => 'redis', vuln_id => 'CVE-2026-3', source => 'trivy image' } ],
						source => 'trivy image'
					}
				},
				skipped => [],
				errors  => {}
			},
			'podman/old' => {
				skipped => [qw(packages.installed packages.security)],
				errors  => { 'packages.installed' => 'its image has not been scanned yet' }
			},
		},
		skipped => [],
		errors  => {},
	};
	my @want   = map { 'packages.' . $_ } qw(updates installed holds repos security interpreters language_modules);
	my $report = Monitoring::Sneck::DangerNoodle::Agent::Inventory::report($inventory);
	Monitoring::Sneck::DangerNoodle::Agent::Inventory::add_oslvms( $report, $inventory, \@want );

	is_deeply(
		[ map { $_->{oslvm} . ' ' . $_->{name} } @{ $report->{oslvm_packages} } ],
		[ 'docker/redis redis', 'jail/db postgresql17-server', 'jail/www nginx', 'lxc/build gcc' ],
		'oslvm_packages, of jails, containers, and those made from images'
	);
	is_deeply(
		[ map { $_->{oslvm} . ' ' . $_->{vuln_id} . ' ' . $_->{source} } @{ $report->{oslvm_vulnerabilities} } ],
		[ 'docker/redis CVE-2026-3 trivy image', 'jail/www CVE-2026-1 pkg audit', 'lxc/build CVE-2026-2 trivy' ],
		'oslvm_vulnerabilities, each by what found it'
	);
	is_deeply(
		[ sort( @{ $report->{skipped_oslvms} } ) ],
		[ 'incus/web', 'jail/db', 'podman/old' ],
		'skipped_oslvms, those whose packages or vulnerabilities could not be told, each once'
	);
	is_deeply( $report->{oslvm_holds},         [ { oslvm => 'jail/www', name => 'nginx' } ], 'oslvm_holds' );
	is_deeply( $report->{skipped_oslvm_holds}, [ 'incus/web', 'jail/db' ], 'those whose holds could not be listed' );
	is( $report->{oslvm_repos}[0]{oslvm}, 'jail/www', 'oslvm_repos' );
	is_deeply( $report->{skipped_oslvm_repos}, ['incus/web'], 'those whose repos could not be listed' );
	is_deeply(
		[ $report->{oslvm_interpreters}[0]{name}, $report->{oslvm_language_modules}[0]{module} ],
		[ 'perl',                                 'JSON' ],
		'oslvm_interpreters and oslvm_language_modules, of jails'
	);
	is_deeply( $report->{skipped_oslvm_interpreters}, ['jail/db'], 'a jail whose interpreters could not be told' );
	is_deeply(
		{
			map  { $_ => $report->{system}{raw}{errors}{$_} }
			grep { /\Aoslvm_/ } keys( %{ $report->{system}{raw}{errors} } )
		},
		{
			'oslvm_packages:incus/web'  => 'no pid to reach its root by',
			'oslvm_holds:incus/web'     => 'no pid to reach its root by',
			'oslvm_repos:incus/web'     => 'no pid to reach its root by',
			'oslvm_holds:jail/db'       => 'pkg -j failed',
			'oslvm_packages:podman/old' => 'its image has not been scanned yet',
		},
		'why each was skipped, where its tree says, by section and OSLVM'
	);
	ok(
		!(
			grep { /\Aoslvm_(?:packages|vulnerabilities|holds|repos|interpreters|language_modules)\z/ }
			@{ $report->{skipped} }
		),
		'none of the sections skipped as a whole'
	);

	# language modules off
	$report = Monitoring::Sneck::DangerNoodle::Agent::Inventory::report($inventory);
	Monitoring::Sneck::DangerNoodle::Agent::Inventory::add_oslvms( $report, $inventory,
		[ grep { !/language_modules/ } @want ] );
	ok( ( grep { $_ eq 'oslvm_language_modules' } @{ $report->{skipped} } ),
		'language modules not collected there, skipped' );
	is_deeply( $report->{oslvm_language_modules}, [], 'and empty' );
}

done_testing;
