#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Slurp  qw(read_file);
use JSON         ();
use MIME::Base64 qw(encode_base64);
use System::Tasks::Type::package_config;
use System::InvAndConf::Packages::Names;
use System::Tasks;

my $C = 'System::Tasks::Type::package_config';

# What a call died with, or '' if it did not.
my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

# reading
is( $C->can('plan')->( details => {} )->{missing}, 1, 'no config' );
like( $error_of->( sub { $C->can('plan')->( details => { config => [] } ) } ), qr/config is not a hash/, 'bad JSON' );
# the flag error is System::InvAndConf::Util's, so its wording can change
my ($update_db_error) = System::InvAndConf::Util::flag_errors( { update_db => 'yes' }, 'update_db' );
foreach my $bad (
	[ { extra     => {} },                                   qr/unknown key "extra"/ ],
	[ { update_db => 'yes' },                                qr/\Q$update_db_error\E/ ],
	[ { state     => { curl => 'newest' } },                 qr/state of curl "newest" is not valid/ ],
	[ { state     => { '-y' => 'present' } },                qr/package name "-y" is not valid/ ],
	[ { jails     => { '-j' => {} } },                       qr/jail name "-j" is not valid/ ],
	[ { jails     => { www => { state => { a => 'x' } } } }, qr/state of a in jail www "x"/ ],
	)
{
	like( $error_of->( sub { $C->can('plan')->( details => { config => $bad->[0] } ) } ),
		$bad->[1], 'invalid: ' . $bad->[1] );
} ## end foreach my $bad ( [ { extra => {} }, qr/unknown key "extra"/...])

# a Debian host
my %debian = (
	family     => 'debian',
	release    => { ID => 'debian' },
	root       => 1,
	held_known => 1,
	installed  => [
		{ name => 'curl',    version => '8.9.0' },
		{ name => 'sudo',    version => '1.9' },
		{ name => 'nginx',   version => '1.26.1' },
		{ name => 'redis',   version => '7.4' },
		{ name => 'telnetd', version => '1' },
		{ name => 'perl',    version => '5.40' },
		{ name => 'libfoo',  version => '1.0' },
	],
	held => [ 'nginx', 'redis' ],
);
my %state = (
	curl    => 'latest',
	sudo    => 'latest',
	zsh     => 'present',
	nginx   => 'latest',
	redis   => 'absent',
	telnetd => 'absent',
	perl    => 'absent',
	tmux    => 'held',
);
# dry_run is a job detail, the rest flags of the config
my $debian_plan = sub {
	my (%flags) = @_;
	my $dry_run = delete( $flags{dry_run} );
	return $C->can('plan')->(
		details => { config => { state => \%state, %flags }, dry_run => $dry_run },
		facts   => \%debian,
		updates => { '' => [ { name => 'curl' }, { name => 'nginx' } ] },
	);
};
my $actions = sub {
	my ($target) = @_;
	return { map { $_->{action} => $_->{plan}{packages} } @{ $target->{plans} } };
};

my $kept = $debian_plan->( dry_run => 1 );
is_deeply(
	$actions->( $kept->{targets}[0] ),
	{ unhold => ['nginx'], install => [ 'tmux', 'zsh' ], upgrade => [ 'curl', 'nginx' ], hold => ['tmux'] },
	'without allow_remove, nothing removed, only pending updates taken, held ones unheld first'
);
is_deeply(
	[ map { $_->{name} } @{ $kept->{targets}[0]{skipped} } ],
	[ 'perl', 'redis', 'telnetd' ],
	'absent ones skipped saying so'
);
is( $C->can('failed')->($kept), 0, 'which does not fail the task' );

my $removing = $debian_plan->( dry_run => 1, allow_remove => 1 );
is_deeply(
	$actions->( $removing->{targets}[0] ),
	{
		unhold  => [ 'nginx', 'redis' ],
		remove  => [ 'redis', 'telnetd' ],
		install => [ 'tmux',  'zsh' ],
		upgrade => [ 'curl',  'nginx' ],
		hold    => ['tmux']
	},
	'with allow_remove, removed, a held one unheld first'
);
is_deeply(
	[ map { $_->{action} } @{ $removing->{targets}[0]{plans} } ],
	[qw(unhold remove install upgrade hold)],
	'in order'
);
like( $removing->{targets}[0]{skipped}[0]{why}, qr/needed, so needs force/, 'perl is protected' );
is( $C->can('failed')->($removing), 1, 'which fails the task' );
is_deeply(
	$actions->( $debian_plan->( dry_run => 1, allow_remove => 1, force => 1 )->{targets}[0] )->{remove},
	[ 'perl', 'redis', 'telnetd' ],
	'unless forced'
);
like(
	join( ' ', @{ $removing->{targets}[0]{plans}[1]{plan}{steps}[0]{command} } ),
	qr/\Aapt-get .*remove .*redis telnetd\z/,
	'removed with apt-get'
);
is_deeply(
	$actions->( $debian_plan->( dry_run => 1, update_db => 1 )->{targets}[0] )->{upgrade},
	[ 'curl', 'nginx', 'sudo' ],
	'with update_db, every latest one is upgraded, as the refresh may bring new ones'
);
is( $debian_plan->( dry_run => 1, update_db => 1 )->{targets}[0]{plans}[0]{action}, 'refresh', 'refreshed first' );
is_deeply(
	$actions->(
		$C->can('plan')->(
			details => { config => { state => { sudo => 'latest' } }, dry_run => 1 },
			facts   => \%debian,
			updates => { '' => undef },
		)->{targets}[0]
	),
	{ upgrade => ['sudo'] },
	'every latest one upgraded when updates can not be told'
);
like(
	$C->can('plan')->(
		details => { config        => { state => { sudo => 'present' } } },
		facts   => { %debian, root => 0 },
		updates => { ''            => [] },
	)->{targets}[0]{error} // 'none',
	qr/none/,
	'nothing to do needs no root'
);
like(
	$C->can('plan')->(
		details => { config        => { state => { zsh => 'present' } } },
		facts   => { %debian, root => 0 },
		updates => { ''            => [] },
	)->{targets}[0]{error},
	# the action is said, the why after it is the library's
	qr/\Ainstall could not be planned, \S/,
	'changes need root, saying which action'
);
like(
	$C->can('plan')->(
		details => { config => { jails => { www => { state => { nginx => 'present' } } } } },
		facts   => \%debian,
		updates => { '' => [] },
	)->{targets}[0]{error},
	qr/jails are only managed on FreeBSD/,
	'no jails off FreeBSD'
);

# FreeBSD, with jails
my %freebsd = (
	family     => 'freebsd',
	root       => 1,
	held_known => 1,
	installed  => [ { name => 'sudo', version => '1.9' } ],
	held       => [],
	jails      => {
		www => {
			installed => [ { name => 'nginx', version => '1.26.1' }, { name => 'pkg', version => '2.0' } ],
			held      => []
		}
	},
);
my $jailed = $C->can('plan')->(
	details => {
		config => {
			state => { sudo => 'present' },
			jails => {
				www => { state => { nginx        => 'latest', php83 => 'held', pkg => 'absent' } },
				db  => { state => { postgresql17 => 'present' } }
			},
			allow_remove => 1,
		},
		dry_run => 1,
	},
	facts   => \%freebsd,
	updates => { '' => [], 'jail/www' => [ { name => 'nginx' } ] },
);
is_deeply( [ map { $_->{label} } @{ $jailed->{targets} } ], [ '', 'jail/db', 'jail/www' ], 'host, then jails' );
is_deeply( $actions->( $jailed->{targets}[0] ),             {},                            'host has nothing to do' );
like( $jailed->{targets}[1]{error}, qr/jail not running or without pkg/, 'a jail not running' );
is_deeply(
	$actions->( $jailed->{targets}[2] ),
	{ install => ['php83'], upgrade => ['nginx'], hold => ['php83'] },
	'jail actions'
);
like( $jailed->{targets}[2]{skipped}[0]{why}, qr/needs force/, 'pkg protected in jails' );
like(
	join( ' ', @{ $jailed->{targets}[2]{plans}[0]{plan}{steps}[0]{command} } ),
	qr/\Apkg -j www .*install.* php83\z/,
	'via pkg -j'
);

# reporting
my $dry_text = $C->can('report')->($removing);
like( $dry_text,                    qr/\Adry run, nothing was changed\n/,                      'dry run says so' );
like( $dry_text,                    qr/^would remove redis, telnetd$/m,                        'dry run actions' );
like( $dry_text,                    qr/^perl: not removed, it is needed, so needs force$/m,    'dry run skipped' );
like( $C->can('report')->($jailed), qr/^jail db: not done, jail not running or without pkg$/m, 'jails prefixed' );

my $done  = $debian_plan->( allow_remove => 1, force => 1 );
my $after = {
	'' => {
		installed => [
			{ name => 'curl',   version => '8.9.1' },
			{ name => 'sudo',   version => '1.9' },
			{ name => 'nginx',  version => '1.26.2' },
			{ name => 'zsh',    version => '5.9' },
			{ name => 'tmux',   version => '3.4' },
			{ name => 'libfoo', version => '1.0' },
		],
		held => ['tmux'],
	}
};
is_deeply(
	[ split( /\n/, $C->can('report')->( $done, $after ) ) ],
	[
		'removed perl',
		'removed redis',
		'removed telnetd',
		'upgraded curl 8.9.0 to 8.9.1',
		'upgraded nginx 1.26.1 to 1.26.2',
		'unheld nginx',
		'installed tmux 3.4',
		'held tmux',
		'installed zsh 5.9',
	],
	'what changed, from before and after'
);
push( @{ $after->{''}{installed} }, { name => 'perl', version => '5.40' } );
@{ $after->{''}{installed} } = grep { $_->{name} ne 'libfoo' } @{ $after->{''}{installed} };
like( $C->can('report')->( $done, $after ), qr/^also removed libfoo$/m, 'what the package manager took along' );
is( $C->can('report')->( { missing => 1, dry_run => 0, targets => [] } ),
	"no packages given, nothing to do\n", 'missing' );

# through the runner, a failed step stopping its host or jail but not the rest
{
	no warnings qw(redefine once);
	my $step = sub { return { name => 'x', command => [ '/bin/sh', '-c', $_[0] ], env => {} } };
	local *System::Tasks::Type::package_config::plan = sub {
		return {
			dry_run => 0,
			missing => 0,
			targets => [
				{
					label     => '',
					jail      => undef,
					state     => {},
					error     => undef,
					skipped   => [],
					installed => [],
					held      => [],
					plans     => [
						{
							action => 'remove',
							plan   => { packages => ['a'], skipped => [], steps => [ $step->('exit 4') ] }
						},
						{
							action => 'install',
							plan   => { packages => ['b'], skipped => [], steps => [ $step->('echo never') ] }
						},
					]
				},
				{
					label     => 'jail/www',
					jail      => 'www',
					state     => {},
					error     => undef,
					skipped   => [],
					installed => [],
					held      => [],
					plans     => [
						{
							action => 'install',
							plan   => { packages => ['c'], skipped => [], steps => [ $step->('echo jail ran') ] }
						}
					]
				},
			]
		};
	}; ## end *System::Tasks::Type::package_config::plan = sub
	local *System::Tasks::Type::package_config::after = sub { return {} };
	my $tmp    = tempdir( CLEANUP => 1 );
	my $result = System::Tasks->new( tmp_dir => "$tmp/tmp" )->run(
		task       => { id => 5, job_type => 'package_config', job_details => {}, run_timeout => 60 },
		output_dir => "$tmp/out",
	);
	is( $result->{state}, 'failed', 'a failed step fails the task' );
	is( $result->{exit},  4,        'with its exit' );
	my $stdout = read_file("$tmp/out/stdout");
	unlike( $stdout, qr/^never$/m, 'the rest of that host is not done' );
	like( $stdout, qr/^jail ran$/m, 'but the jails still are' );
}

# language modules, mappings, and versions
# why a perl module name is not valid is System::InvAndConf::Packages::Names's
my $perl_version_error = System::InvAndConf::Packages::Names::split_name('perl:JSON::XS@5.40')->{error};
foreach my $bad (
	[ { versions => { ruby => '3.3' } },                     qr/versions has "ruby", not python or php/ ],
	[ { versions => { python => 'new' } },                   qr/versions\.python "new" is not like 3\.12/ ],
	[ { versions => { python => [] } },                      qr/versions\.python is empty/ ],
	[ { mapping  => { apache => 'apache2' } },               qr/mapping of apache is not a hash/ ],
	[ { mapping  => { apache => { debian => '-y' } } },      qr/mapping of apache for debian "-y" is not valid/ ],
	[ { manual   => 'sometimes' },                           qr/manual is not ignore, unexpected, or all/ ],
	[ { state    => { 'perl:JSON::XS@5.40' => 'present' } }, qr/"perl:JSON::XS\@5\.40" is not valid, \Q$perl_version_error\E/ ],
	[ { jails    => { www => { versions => { php => 'x' } } } }, qr/versions\.php in jail www "x"/ ],
	[ { jails    => { www => { other => 1 } } },                 qr/unknown key "other" in jail www/ ],
	)
{
	like( $error_of->( sub { $C->can('plan')->( details => { config => $bad->[0] } ) } ),
		$bad->[1], 'invalid: ' . $bad->[1] );
} ## end foreach my $bad ( [ { versions => { ruby => '3.3'...}}])
is_deeply(
	[
		$C->can('check_config')->(
			{
				state    => { 'python:requests' => 'latest' },
				versions => { python            => [ '3.11', '3.12' ], php => '8.3' },
				mapping  => { apache            => { debian => 'apache2', freebsd => '~' } },
				manual   => 'unexpected',
			}
		)
	],
	[],
	'versions, mapping, and manual taken'
);

my %debian_modules = (
	%debian,
	release   => { ID => 'debian', VERSION_ID => '13' },
	installed => [ @{ $debian{installed} }, { name => 'python3-requests', version => '2.32.3' } ],
);
my $debian_interpreters = {
	'' => [
		{ name => 'perl',    language => 'perl',   language_version => '5.40', version => '5.40.1' },
		{ name => 'python3', language => 'python', language_version => '3.13', version => '3.13.5' },
	]
};
my $modules = $C->can('plan')->(
	details => {
		config => {
			state => {
				'python:requests'   => 'latest',
				'python:httpie'     => 'present',
				'perl:JSON::XS'     => 'present',
				'perl:Data::Dumper' => 'present',
				'php:intl'          => 'present',
				apache              => 'latest',
			},
			mapping => { apache => { debian => 'apache2', freebsd => 'apache24' } },
		},
		dry_run => 1,
	},
	facts        => \%debian_modules,
	updates      => { '' => [] },
	interpreters => $debian_interpreters,
);
my $module_target = $modules->{targets}[0];
is_deeply(
	$actions->($module_target),
	{ install => [ 'apache2', 'libjson-xs-perl', 'python3-httpie' ] },
	'resolved names planned, installed ones left be'
);
is_deeply( $module_target->{resolved}{'perl:Data::Dumper'}, [], 'core module resolves to none' );
is( $module_target->{given_state}{'python:requests'}, 'latest', 'given state kept' );
is_deeply(
	$module_target->{skipped},
	[
		{
			name => 'php:intl',
			why  => 'not resolved, no version of php to resolve it for, set versions.php or install php',
			fail => 1
		}
	],
	'one that can not be resolved'
);
is( $C->can('failed')->($modules), 1, 'fails the task' );
my $module_report = $C->can('report')->($modules);
like( $module_report, qr/^python:requests is python3-requests$/m,           'report says what it resolved to' );
like( $module_report, qr/^perl:Data::Dumper resolves to no package here$/m, 'and what resolved to none' );
like( $module_report, qr/^php:intl: not resolved, no version of php/m,      'and what could not be' );
unlike( $module_report, qr/^python:requests: /m, 'nothing else said of those resolved' );

my $jail_modules = $C->can('plan')->(
	details => {
		config => {
			state   => { sudo   => 'present' },
			mapping => { apache => { freebsd => 'apache24' } },
			jails   => {
				www => {
					state    => { 'python:requests' => 'latest', apache => 'present', 'php:intl' => 'present' },
					versions => { python            => [ '3.11', '3.12' ] },
				}
			}
		},
		dry_run => 1,
	},
	facts => {
		%freebsd,
		jails => {
			www => {
				installed => [ { name => 'py311-requests', version => '2.32.3' } ],
				held      => []
			}
		}
	},
	updates      => { '' => [], 'jail/www' => [] },
	interpreters => {
		'jail/www' => [
			{ name => 'python3', language => 'python', language_version => '3.11', version => '3.11.13' },
			{ name => 'php',     language => 'php',    language_version => '8.2',  version => '8.2.29' },
		]
	},
);
my ($www) = grep { ( $_->{jail} // '' ) eq 'www' } @{ $jail_modules->{targets} };
is_deeply(
	$actions->($www),
	{ install => [ 'apache24', 'php82-intl', 'py312-requests' ] },
	"jail versions its own, the host's mapping, its php from what it has"
);
# names the package manager takes for one installed, Gentoo's without the category
{
	my %gentoo = (
		family     => 'gentoo',
		release    => { ID => 'gentoo' },
		root       => 1,
		held_known => 1,
		installed  => [ { name => 'dev-libs/openssl', version => '3.0.13' }, { name => 'app-misc/tmux', version => '3.4' } ],
		held       => [],
	);
	my $gentoo_plan = $C->can('plan')->(
		details => { config => { state => { openssl => 'absent', tmux => 'latest' }, allow_remove => 1 }, dry_run => 1 },
		facts   => \%gentoo,
		updates => { '' => undef },
	);
	my %by_action = map { $_->{action} => $_->{plan}{packages} } @{ $gentoo_plan->{targets}[0]{plans} };
	is_deeply( $by_action{remove},  ['openssl'], 'a name without its category is removed' );
	is_deeply( $by_action{upgrade}, ['tmux'],    'and upgraded, not installed' );
	ok( !exists( $by_action{install} ), 'nothing installed' );
	my $gentoo_after = $C->can('report')->(
		{ %{$gentoo_plan}, dry_run => 0 },
		{ '' => { installed => [ { name => 'app-misc/tmux', version => '3.5' } ], held => [] } }
	);
	like( $gentoo_after, qr/^removed dev-libs\/openssl$/m,        'reported as removed, not also removed' );
	like( $gentoo_after, qr/^upgraded app-misc\/tmux 3.4 to 3.5$/m, 'and the upgrade reported' );
}

# Arch, where installing after update_db's refresh without upgrading is a partial upgrade
{
	my %arch = (
		family     => 'arch',
		release    => { ID => 'arch' },
		root       => 1,
		held_known => 1,
		installed  => [ { name => 'curl', version => '8.9' } ],
		held       => [],
	);
	my $arch_plan = sub {
		my (%flags) = @_;
		return $C->can('plan')->(
			details => { config => { state => { tmux => 'present' }, update_db => 1, %flags } },
			facts   => \%arch,
			updates => { '' => [] },
		);
	};
	my $refused = $arch_plan->();
	like( $refused->{targets}[0]{error}, qr/\Ainstall could not be planned, Arch can not install after a refresh/,
		'refused without allow_full' );
	is_deeply( $refused->{targets}[0]{plans}, [], 'and nothing of it done, the refresh included' );
	my $full = $arch_plan->( allow_full => 1 );
	my ($install) = grep { $_->{action} eq 'install' } @{ $full->{targets}[0]{plans} };
	is_deeply(
		[ map { join( ' ', @{ $_->{command} } ) } @{ $install->{plan}{steps} } ],
		['pacman -Syu --noconfirm --needed tmux'],
		'with allow_full, installed with a full upgrade'
	);
}

# a action that can not be planned leaves the target undone, not only the actions after it
{
	my %alpine = (
		family     => 'alpine',
		release    => { ID => 'alpine' },
		root       => 1,
		held_known => 1,
		installed  => [],
		held       => [],
	);
	my $alpine_plan = $C->can('plan')->(
		details => { config => { state => { curl => 'held' } } },
		facts   => \%alpine,
		updates => { '' => [] },
	);
	like( $alpine_plan->{targets}[0]{error}, qr/\Ahold could not be planned/, 'hold can not be planned' );
	is_deeply( $alpine_plan->{targets}[0]{plans}, [], 'so curl is not installed either' );
}

done_testing;
