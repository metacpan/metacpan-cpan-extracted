#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use System::InvAndConf::Packages::Names;
use System::InvAndConf::Packages::Config;

my $N = 'System::InvAndConf::Packages::Names';

# what each target has
my %pythons = (
	freebsd => [
		{ name => 'perl',    language => 'perl',   language_version => '5.40', version => '5.40.1' },
		{ name => 'python3', language => 'python', language_version => '3.11', version => '3.11.13' },
		{ name => 'php',     language => 'php',    language_version => '8.3',  version => '8.3.14' },
	],
	debian => [
		{ name => 'perl',    language => 'perl',   language_version => '5.40', version => '5.40.1' },
		{ name => 'python3', language => 'python', language_version => '3.13', version => '3.13.5' },
		{ name => 'php',     language => 'php',    language_version => '8.4',  version => '8.4.11' },
	],
	none => [],
);

# resolves for an OS and family, with what the target has
my $resolve = sub {
	my ( $os, $family, $release, $interpreters, %opts ) = @_;
	return $N->resolve(
		os           => $os,
		family       => $family,
		release      => $release,
		interpreters => $interpreters,
		%opts
	);
}; ## end $resolve = sub

# split_name
is_deeply(
	System::InvAndConf::Packages::Names::split_name('python:requests@3.12'),
	{ language => 'python', module => 'requests', version => '3.12' },
	'split_name with a version'
);
is_deeply(
	System::InvAndConf::Packages::Names::split_name('perl:JSON-XS'),
	{ language => 'perl', module => 'JSON::XS', version => undef },
	'split_name perl dist form'
);
is( System::InvAndConf::Packages::Names::split_name('libssl3:amd64'), undef, 'not a language' );
is( System::InvAndConf::Packages::Names::split_name('curl'),          undef, 'plain name' );
like(
	System::InvAndConf::Packages::Names::split_name('perl:JSON::XS@5.40')->{error},
	qr/not versioned/,
	'perl takes no version'
);
like( System::InvAndConf::Packages::Names::split_name('php:intl@eight')->{error}, qr/not like/,     'bad version' );
like( System::InvAndConf::Packages::Names::split_name('python:-x')->{error},      qr/not a python/, 'bad module' );

# module_key
is( System::InvAndConf::Packages::Names::module_key( 'perl',   'JSON-XS' ),        'json::xs',       'perl key' );
is( System::InvAndConf::Packages::Names::module_key( 'python', 'Zope.Interface' ), 'zope-interface', 'python key' );

# mapping_keys
is_deeply(
	[
		System::InvAndConf::Packages::Names::mapping_keys(
			{ ID => 'rocky', VERSION_ID => '9.4', ID_LIKE => 'rhel centos fedora' }, 'linux'
		)
	],
	[ 'rocky/9', 'rocky', 'rhel', 'centos', 'fedora' ],
	'mapping keys, most specific first'
);
is_deeply(
	[ System::InvAndConf::Packages::Names::mapping_keys( { ID => 'freebsd', VERSION_ID => '14.3' }, 'freebsd' ) ],
	[ 'freebsd/14', 'freebsd' ],
	'mapping keys on FreeBSD'
);
is_deeply( [ System::InvAndConf::Packages::Names::mapping_keys( { ID => 'arch' }, 'linux' ) ],
	['arch'], 'rolling release has no version key' );

# is_core
ok( System::InvAndConf::Packages::Names::is_core( 'Data::Dumper', '5.40.1' ),  'Data::Dumper is core' );
ok( !System::InvAndConf::Packages::Names::is_core( 'JSON::XS',    '5.40.1' ),  'JSON::XS is not' );
ok( System::InvAndConf::Packages::Names::is_core( 'Data::Dumper', '5.999.0' ), 'a newer perl than known' );

# FreeBSD
my $freebsd = $resolve->(
	'freebsd',
	undef,
	{ ID => 'freebsd', VERSION_ID => '14.3' },
	$pythons{freebsd},
	state => {
		'python:requests'   => 'latest',
		'perl:JSON::XS'     => 'present',
		'perl:Data::Dumper' => 'present',
		'php:intl'          => 'present',
		apache              => 'latest',
		telnetd             => 'absent',
		sudo                => 'present',
	},
	mapping => {
		apache  => { freebsd => 'apache24', debian => 'apache2' },
		telnetd => { freebsd => '~',        debian => 'telnetd' },
	},
);
is_deeply(
	$freebsd->{state},
	{
		'py311-requests' => 'latest',
		'p5-JSON-XS'     => 'present',
		'php83-intl'     => 'present',
		apache24         => 'latest',
		sudo             => 'present',
	},
	'FreeBSD state'
);
is_deeply( $freebsd->{names}{telnetd},             [], '~ is left out' );
is_deeply( $freebsd->{names}{'perl:Data::Dumper'}, [], 'core module is left out' );
is_deeply( $freebsd->{errors},                     [], 'no errors' );

# several versions, and in the name
my $both = $resolve->(
	'freebsd', undef, { ID => 'freebsd' },
	$pythons{freebsd},
	state    => { 'python:requests' => 'latest', 'python:PyYAML@3.12' => 'present' },
	versions => { python            => [ '3.11', '3.12' ] },
);
is_deeply( $both->{names}{'python:requests'},    [ 'py311-requests', 'py312-requests' ], 'a module per version' );
is_deeply( $both->{names}{'python:PyYAML@3.12'}, ['py312-pyyaml'],                       '@version wins, lower cased' );

# matching installed names ignoring case
my $cased = $resolve->(
	'freebsd', undef, { ID => 'freebsd' },
	$pythons{freebsd},
	state     => { 'python:Jinja2' => 'present' },
	installed => [ { name => 'py311-Jinja2' } ]
);
is_deeply( $cased->{state}, { 'py311-Jinja2' => 'present' }, 'installed spelling kept' );

# no version to go by
my $unknown
	= $resolve->( 'freebsd', undef, { ID => 'freebsd' }, $pythons{none}, state => { 'python:requests' => 'latest' } );
like( $unknown->{errors}[0], qr/\Apython:requests, no version of python/, 'no python, no version' );
is( $unknown->{names}{'python:requests'}, undef, 'errored names are undef' );

# Debian
my $debian_release = { ID => 'debian', VERSION_ID => '13' };
my $debian         = $resolve->(
	'linux', 'debian',
	$debian_release,
	$pythons{debian},
	state => {
		'python:requests' => 'latest',
		'perl:JSON::XS'   => 'present',
		'php:intl'        => 'present',
		apache            => 'latest',
		telnetd           => 'absent',
	},
	versions => { php => '8.3' },
	mapping  => {
		apache  => { freebsd => 'apache24', debian => 'apache2' },
		telnetd => { freebsd => '~',        debian => 'telnetd' },
	},
);
is_deeply(
	$debian->{state},
	{
		'python3-requests' => 'latest',
		'libjson-xs-perl'  => 'present',
		'php8.3-intl'      => 'present',
		apache2            => 'latest',
		telnetd            => 'absent',
	},
	'Debian state'
);
my $debian_wrong = $resolve->(
	'linux', 'debian', $debian_release, $pythons{debian},
	state    => { 'python:requests' => 'latest' },
	versions => { python            => [ '3.11', '3.13' ] },
);
like( $debian_wrong->{errors}[0], qr/debian only packages python 3\.13/, 'Debian only has its own python' );

# ubuntu falls back to debian in the mapping
my $ubuntu = $resolve->(
	'linux', 'debian',
	{ ID => 'ubuntu', VERSION_ID => '24.04', ID_LIKE => 'debian' },
	$pythons{debian},
	state   => { apache => 'latest' },
	mapping => { apache => { debian => 'apache2', 'ubuntu/22' => 'apache2-bin' } },
);
is_deeply( $ubuntu->{state}, { apache2 => 'latest' }, 'ID_LIKE fallback' );

# RHEL
my $rocky8 = { ID => 'rocky', VERSION_ID => '8.10', ID_LIKE => 'rhel centos fedora' };
my $rocky9 = { ID => 'rocky', VERSION_ID => '9.4',  ID_LIKE => 'rhel centos fedora' };
my $rhel   = $resolve->(
	'linux', 'rhel', $rocky9, [],
	state    => { 'python:requests' => 'latest', 'perl:Data::Dumper' => 'present', 'php:intl' => 'present' },
	versions => { python => [ '3.9', '3.12' ], php => '8.2' },
);
is_deeply(
	$rhel->{state},
	{
		'python3-requests'    => 'latest',
		'python3.12-requests' => 'latest',
		'perl-Data-Dumper'    => 'present',
		'php-intl'            => 'present',
	},
	'RHEL platform python, a stream, and core modules packaged'
);
my $rhel8 = $resolve->(
	'linux', 'rhel', $rocky8, [],
	state    => { 'python:requests' => 'latest' },
	versions => { python            => [ '3.6', '3.9', '3.11' ] }
);
is_deeply(
	$rhel8->{names}{'python:requests'},
	[ 'python3-requests', 'python39-requests', 'python3.11-requests' ],
	'RHEL 8 naming'
);
my $stream = $resolve->(
	'linux', 'rhel', $rocky9,
	[ { name => 'php', language => 'php', language_version => '8.1', version => '8.1.30' } ],
	state    => { 'php:intl' => 'present' },
	versions => { php        => '8.3' }
);
like( $stream->{errors}[0], qr/php 8\.1 is installed, the module stream/, 'RHEL php is the stream' );
my $fedora = $resolve->(
	'linux', 'rhel',
	{ ID => 'fedora', VERSION_ID => '42' },
	[ { name => 'python3', language => 'python', language_version => '3.13', version => '3.13.5' } ],
	state => { 'python:requests' => 'latest' }
);
is_deeply( $fedora->{state}, { 'python3-requests' => 'latest' }, 'Fedora' );

# SUSE, Arch, Alpine, Gentoo
my $suse = $resolve->(
	'linux', 'suse',
	{ ID => 'opensuse-tumbleweed', ID_LIKE => 'opensuse suse' },
	[],
	state    => { 'python:requests' => 'latest', 'php:intl' => 'present', 'perl:JSON::XS' => 'present' },
	versions => { python => '3.11', php => '8.3' }
);
is_deeply( $suse->{state}, { 'python311-requests' => 'latest', 'php8-intl' => 'present', 'perl-JSON-XS' => 'present' },
	'SUSE' );
my $arch = $resolve->(
	'linux', 'arch',
	{ ID => 'arch' },
	[ { name => 'python', language => 'python', language_version => '3.13', version => '3.13.7' } ],
	state => { 'python:requests' => 'latest', 'perl:JSON::XS' => 'present' }
);
is_deeply( $arch->{state}, { 'python-requests' => 'latest', 'perl-json-xs' => 'present' }, 'Arch' );
my $alpine = $resolve->(
	'linux', 'alpine',
	{ ID => 'alpine', VERSION_ID => '3.22.1' },
	[],
	state    => { 'python:requests' => 'latest', 'php:intl' => 'present' },
	versions => { python            => '3.12',   php        => '8.3' }
);
is_deeply( $alpine->{state}, { 'py3-requests' => 'latest', 'php83-intl' => 'present' }, 'Alpine' );
my $gentoo = $resolve->(
	'linux', 'gentoo',
	{ ID => 'gentoo' },
	[],
	state    => { 'python:requests' => 'latest', 'perl:JSON::XS' => 'present', 'php:intl' => 'present' },
	versions => { python => '3.12', php => '8.3' }
);
is_deeply(
	$gentoo->{state},
	{ 'dev-python/requests' => 'latest', 'dev-perl/JSON-XS' => 'present' },
	'Gentoo python and perl'
);
like( $gentoo->{errors}[0], qr/USE flags/, 'Gentoo php refused' );

# colliding names
my $collide = $resolve->(
	'linux', 'debian', $debian_release, $pythons{debian},
	state   => { 'perl:JSON::XS' => 'present', jsonxs => 'absent' },
	mapping => { jsonxs          => { debian => 'libjson-xs-perl' } },
);
like( $collide->{errors}[0], qr/resolves to libjson-xs-perl as jsonxs does/, 'two names to one in different states' );

# a mapping to a bad name
my $bad = $resolve->(
	'linux', 'debian', $debian_release, $pythons{debian},
	state   => { foo => 'present' },
	mapping => { foo => { debian => '-y' } },
);
like( $bad->{errors}[0], qr/not a valid package name/, 'mapped names are checked' );

# a family without rules
my $other = $resolve->(
	'linux', 'nixos',
	{ ID => 'nixos' },
	[],
	state   => { 'python:requests' => 'latest', curl => 'present', apache => 'latest' },
	mapping => { apache            => { nixos => 'apacheHttpd' } }
);
like( $other->{errors}[0], qr/no naming rules/, 'no rules for the family' );
is_deeply( $other->{state}, { curl => 'present', apacheHttpd => 'latest' }, 'plain and mapped names still work' );

# parse
is_deeply(
	$N->parse( 'py311-requests', os => 'freebsd' ),
	{ language => 'python', language_version => '3.11', module => 'requests' },
	'parse FreeBSD python'
);
is_deeply(
	$N->parse( 'libjson-xs-perl', os => 'linux', family => 'debian' ),
	{ language => 'perl', language_version => undef, module => 'json::xs' },
	'parse Debian perl'
);
is_deeply(
	$N->parse( 'python39-requests', os => 'linux', family => 'rhel' ),
	{ language => 'python', language_version => '3.9', module => 'requests' },
	'parse RHEL 8 python'
);
is_deeply(
	$N->parse( 'php8-intl', os => 'linux', family => 'suse' ),
	{ language => 'php', language_version => '8', module => 'intl' },
	'parse SUSE php'
);
is( $N->parse( 'curl', os => 'freebsd' ), undef, 'not a module' );

# annotate
my @packages = ( { name => 'py311-requests' }, { name => 'curl' } );
$N->annotate( \@packages, os => 'freebsd' );
is_deeply(
	\@packages,
	[
		{ name => 'py311-requests', language => 'python', language_version => '3.11', module => 'requests' },
		{ name => 'curl' }
	],
	'annotate only marks modules'
);

# Config plan takes them
{
	require System::InvAndConf::Packages::Config::backends::FreeBSD;
	my $plan = System::InvAndConf::Packages::Config->plan(
		action       => 'install',
		packages     => [ 'python:requests', 'perl:Data::Dumper', 'curl' ],
		os           => 'freebsd',
		dry_run      => 1,
		versions     => { python => '3.12' },
		release      => { ID     => 'freebsd' },
		interpreters => $pythons{freebsd},
		facts        =>
			{ family => 'freebsd', installed => [ { name => 'curl' } ], held => [], held_known => 1, root => 0 },
	);
	is_deeply( $plan->{packages}, ['py312-requests'], 'plan installs the resolved name' );
	is_deeply(
		$plan->{skipped},
		[
			{ name => 'perl:Data::Dumper', why => 'resolves to no package here' },
			{ name => 'curl',              why => 'already installed' }
		],
		'plan skips a core module'
	);
	is_deeply( $plan->{resolved}{'python:requests'}, ['py312-requests'], 'plan says what it resolved' );
	ok(
		!eval {
			System::InvAndConf::Packages::Config->plan(
				action       => 'install',
				packages     => ['python:requests'],
				os           => 'freebsd',
				dry_run      => 1,
				release      => { ID => 'freebsd' },
				interpreters => [],
				facts        => { family => 'freebsd', installed => [], held => [], held_known => 1, root => 0 },
			);
			1;
		},
		'plan dies on what can not be resolved'
	);
	like( $EVAL_ERROR, qr/no version of python/, 'saying why' );
}

done_testing;
