#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use Monitoring::Sneck::DangerNoodle::Target qw(compile_patterns);
use Monitoring::Sneck::DangerNoodle::Waivers;
use Monitoring::Sneck::DangerNoodle::VulnExceptions;
use Monitoring::Sneck::DangerNoodle::SBOM;
use Monitoring::Sneck::DangerNoodle::App;

# Built the way active does, without a database.
my $exception = sub {
	my (%opts) = @_;
	return {
		id    => $opts{id},
		state => $opts{state} // 'accepted',
		scope =>
			Monitoring::Sneck::DangerNoodle::Waivers::compile_scope( { groups => $opts{groups} // [], vars => {} } ),
		package_modules => Monitoring::Sneck::DangerNoodle::VulnExceptions::package_modules( $opts{packages} ),
		map { $_ => compile_patterns( $opts{$_}, 1 ) }
			@Monitoring::Sneck::DangerNoodle::VulnExceptions::MATCH_FIELDS, 'oslvms', 'images',
	};
}; ## end $exception = sub
my $match   = \&Monitoring::Sneck::DangerNoodle::VulnExceptions::match;
my $web     = { slug    => 'www',        group => 'web',   groups => [], instance => 'web-01' };
my $batch   = { slug    => 'www',        group => 'batch', groups => [], instance => 'job-01' };
my $openssh = { vuln_id => 'DSA-5724-1', cves  => 'CVE-2024-6387, CVE-2024-6409', package => 'openssh' };
my $log4j   = {
	vuln_id => 'GHSA-jfh8',
	cves    => 'CVE-2021-44228',
	package => 'org.apache.logging.log4j:log4j-core',
	target  => '/opt/app/lib/log4j-core.jar'
};
my $plain = { vuln_id => 'CVE-2025-0001', package => 'zlib' };

my $by_cve = $exception->( id => 1, cves => ['CVE-2024-6387'], groups => ['batch'] );
is( $match->( [$by_cve], $batch, $openssh )->{id}, 1, 'CVE in the list matches' );
ok( !defined( $match->( [$by_cve], $web, $openssh ) ), 'outside the instance scope' );
is( $match->( [ $exception->( id => 2, cves => ['CVE-2025-*'] ) ], $web, $plain )->{id}, 2, 'CVE matches the ID too' );
ok( !defined( $match->( [ $exception->( id => 3, cves => ['CVE-2023-*'] ) ], $web, $openssh ) ), 'other CVE' );

my $jar = $exception->(
	id       => 4,
	packages => ['org.apache.logging.log4j:*'],
	targets  => ['/opt/app/*'],
	state    => 'not_affected'
);
is( $match->( [$jar], $web, $log4j )->{state}, 'not_affected', 'package and target' );
ok( !defined( $match->( [$jar], $web, { %{$log4j}, target => '/srv/other.jar' } ) ), 'every field given must match' );
ok( !defined( $match->( [ $exception->( id => 5, targets => ['*'] ) ], $web, $plain ) ),
	'no target never matches targets' );
is(
	$match->(
		[ $exception->( id => 6, vuln_ids => ['DSA-*'] ), $exception->( id => 7, packages => ['openssh'] ) ],
		$web, $openssh
	)->{id},
	6,
	'oldest wins'
);
is(
	$match->(
		[ $exception->( id => 8, packages => ['libstdc++6'] ) ],
		$web,
		{ vuln_id => 'X', package => 'libstdc++6' }
	)->{id},
	8,
	'packages matched as text'
);

# OSLVMs and images
my $in_jail  = { %{$plain}, oslvm => 'jail/www' };
my $in_image = { %{$plain}, oslvm => 'docker/cache', image => 'redis:7' };
my $by_jail  = $exception->( id => 9, cves => ['CVE-2025-0001'], oslvms => ['jail/*'] );
is( $match->( [$by_jail], $web, $in_jail )->{id}, 9, 'OSLVM scope' );
ok( !defined( $match->( [$by_jail], $web, $plain ) ), 'OSLVM scope never covers the host' );
my $by_image = $exception->( id => 10, cves => ['CVE-2025-0001'], images => ['redis:*'] );
is( $match->( [$by_image], $web, $in_image )->{id}, 10, 'image scope' );
ok( !defined( $match->( [$by_image], $web, $in_jail ) ), 'not from a image never matches images' );
is( $match->( [ $exception->( id => 11, cves => ['CVE-2025-0001'] ) ], $web, $in_image )->{id},
	11, 'no OSLVM or image patterns covers them all' );

my %values = ( slugs => ['www'], groups => 'web' );
my @errors = Monitoring::Sneck::DangerNoodle::Target::scope_errors( \%values );
like( $errors[0], qr/"groups" must be a array/, 'scope_errors' );
is_deeply( $values{instances}, [], 'scope_errors defaults' );
is_deeply( $values{vars},      {}, 'scope_errors defaults vars' );
is_deeply( [ Monitoring::Sneck::DangerNoodle::Target::pattern_errors( { cves => ['CVE-2024-*'] }, ['cves'], 1 ) ],
	[], 'pattern_errors as text' );
ok(
	defined(
		( Monitoring::Sneck::DangerNoodle::Target::pattern_errors( { checks => ['a--b'] }, ['checks'] ) )[0]
	),
	'pattern_errors by name'
);

# SBOM analysis
my $instance = {
	full_name       => 'www:batch:job-01',
	packages        => [ { name => 'openssh-server', version => '1:9.2p1-2', origin => 'openssh', manager => 'dpkg' } ],
	vulnerabilities => [
		{
			%{$openssh},
			severity              => 'critical',
			exception_id          => 1,
			exception_state       => 'accepted',
			exception_description => 'no sshd exposed',
			exception_ticket_id   => 'OPS-12',
			exception_until       => '2026-12-31 23:59:59+00',
		},
		{
			%{$plain},
			package                 => 'openssh',
			exception_id            => 4,
			exception_state         => 'not_affected',
			exception_justification => 'code_not_reachable',
			exception_description   => 'unused',
		},
		{ vuln_id => 'CVE-2025-9', package => 'openssh' },
	],
};
my @vulns = @{ Monitoring::Sneck::DangerNoodle::SBOM::cyclonedx( [$instance] )->{vulnerabilities} };
is_deeply(
	$vulns[0]{analysis},
	{
		state    => 'exploitable',
		response => ['will_not_fix'],
		detail   => 'no sshd exposed; ticket OPS-12; until 2026-12-31 23:59:59+00'
	},
	'accepted is exploitable, will not fix'
);
is_deeply(
	$vulns[1]{analysis},
	{ state => 'not_affected', justification => 'code_not_reachable', detail => 'unused' },
	'not affected with its justification'
);
ok( !exists( $vulns[2]{analysis} ), 'no analysis without a exception' );
my ($package)
	= grep { $_->{name} eq 'openssh-server' }
	@{ Monitoring::Sneck::DangerNoodle::SBOM::spdx( [$instance] )->{packages} };
like( $package->{externalRefs}[1]{comment}, qr/accepted: no sshd exposed; ticket OPS-12/, 'SPDX accepted comment' );
like( $package->{externalRefs}[2]{comment}, qr/not affected: unused/,                     'SPDX not affected comment' );

# language modules, matched by what the package is on every OS
is_deeply(
	Monitoring::Sneck::DangerNoodle::VulnExceptions::package_modules(
		[ 'perl:JSON-XS', 'python:Requests@3.12', 'openssl*' ]
	),
	{ 'perl:json::xs' => 1, 'python:requests@3.12' => 1 },
	'package_modules picks and normalizes module names'
);
is_deeply(
	Monitoring::Sneck::DangerNoodle::VulnExceptions::module_names( 'python', '3.11', 'requests' ),
	[ 'python:requests', 'python:requests@3.11' ],
	'module_names'
);
my $by_module = $exception->( id => 8, packages => ['perl:JSON::XS'] );
my $jsonxs    = { vuln_id => 'CVE-2025-0002', package => 'p5-JSON-XS', module => ['perl:json::xs'] };
is( $match->( [$by_module], $web, $jsonxs )->{id}, 8, 'a module matches its package' );
is( $match->( [$by_module], $web, { %{$jsonxs}, package => 'libjson-xs-perl' } )->{id}, 8, 'on any OS' );
ok( !defined( $match->( [$by_module], $web, { %{$jsonxs}, module => undef } ) ), 'not without the module' );
my $by_version = $exception->( id => 9, packages => ['python:requests@3.12'] );
ok(
	!defined(
		$match->(
			[$by_version],
			$web,
			{
				vuln_id => 'x',
				package => 'py311-requests',
				module  => [ 'python:requests', 'python:requests@3.11' ]
			}
		)
	),
	'a version must match'
);
is(
	$match->(
		[$by_version], $web,
		{ vuln_id => 'x', package => 'py312-requests', module => [ 'python:requests', 'python:requests@3.12' ] }
	)->{id},
	9,
	'and does'
);

# the CLI command
my $app = Monitoring::Sneck::DangerNoodle::App->new;
is(
	$app->plugin_for('vuln-exception'),
	'Monitoring::Sneck::DangerNoodle::App::Command::vuln_exception',
	'command name'
);
is_deeply(
	Monitoring::Sneck::DangerNoodle::App::Command::vuln_exception->option_values->{state},
	[ 'accepted', 'not_affected' ],
	'state values'
);

done_testing;
