#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use System::InvAndConf::Services;

my $S = 'System::InvAndConf::Services';

ok( System::InvAndConf::Services::valid_service_name('getty@tty1.service'), 'systemd instance' );
ok( System::InvAndConf::Services::valid_service_name('nginx'),              'plain name' );
ok( !System::InvAndConf::Services::valid_service_name('--now'),             'no leading dash' );
ok( !System::InvAndConf::Services::valid_service_name('a b'),               'no spaces' );
ok( !System::InvAndConf::Services::valid_service_name('$(reboot)'),         'no shell' );
ok( !System::InvAndConf::Services::valid_service_name('foo\x2dbar'),        'no escapes' );

is( $S->backend( os => 'linux', init => 'systemd' ),
	'System::InvAndConf::Services::backends::Linux::systemd', 'systemd' );
is( $S->backend( os => 'linux', init => 'openrc' ), 'System::InvAndConf::Services::backends::Linux::OpenRC', 'OpenRC' );
is( $S->backend( os => 'linux', init => undef ),    'System::InvAndConf::Services::backends::Linux', 'unknown init' );
is( $S->backend( os => 'freebsd' ), 'System::InvAndConf::Services::backends::FreeBSD', 'FreeBSD' );
ok( !eval { $S->backend( os => 'MSWin32' ); 1 }, 'unsupported OS' );
is(
	$S->backend( os => 'linux', init => 'runit', family => 'debian' ),
	'System::InvAndConf::Services::backends::Linux',
	'init with no backend, not the distro'
);
is( $S->backend_variant( os => 'linux',   init => 'openrc' ), 'OpenRC', 'variant is the init system' );
is( $S->backend_variant( os => 'freebsd', init => 'openrc' ), undef,    'no variant off Linux' );

my %services = (
	nginx => { exists => 1, enabled => 0, running => 0, masked => 0 },
	redis => { exists => 1, enabled => 1, running => 1, masked => 0 },
	cups  => {
		exists       => 1,
		enabled      => 0,
		running      => 0,
		masked       => 1,
		enable_state => 'masked'
	},
	udev => {
		exists       => 1,
		enabled      => undef,
		running      => 1,
		masked       => 0,
		enable_state => 'static'
	},
	sshd => { exists => 1, enabled => 1, running => 1, masked => 0 },
	nope => { exists => 0, enabled => 0, running => 0, masked => 0 },
);
my $plan = sub {
	my (%opts) = @_;
	my $facts = {
		init     => 'systemd',
		root     => 1,
		services => \%services,
		%{ delete( $opts{facts} ) // {} }
	};
	return $S->plan( os => 'linux', init => 'systemd', facts => $facts, %opts );
}; ## end $plan = sub
my $refused = sub {
	my $error = '';
	if ( !eval { $plan->(@_); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

my $start = $plan->(
	action   => 'start',
	services => [ 'nginx', 'redis', 'cups', 'nope', 'nginx' ]
);
is_deeply( $start->{services}, ['nginx'], 'only what needs starting, once' );
is_deeply(
	$start->{skipped},
	[
		{ name => 'redis', why => 'already running', fail => 0 },
		{ name => 'cups',  why => 'masked',          fail => 1 },
		{ name => 'nope',  why => 'not found',       fail => 1 }
	],
	'skipped with why'
);
is_deeply(
	$start->{steps}[0]{command},
	[ 'systemctl', '--no-ask-password', 'start', '--', 'nginx' ],
	'systemctl start'
);
is( $start->{steps}[0]{service},     'nginx', 'step names its service' );
is( $start->{steps}[0]{env}{LC_ALL}, 'C',     'LC_ALL' );

is_deeply( $plan->( action => 'stop', services => ['nginx'] )->{skipped}[0]{why}, 'not running', 'stop skips stopped' );
is_deeply( $plan->( action => 'restart', services => ['nginx'] )->{services},     ['nginx'],     'restart always' );
is( $plan->( action => 'reload', services => ['nginx'] )->{skipped}[0]{why}, 'not running', 'reload needs running' );
is( $plan->( action => 'enable', services => ['redis'] )->{skipped}[0]{why}, 'already enabled', 'enabled' );
is(
	$plan->( action => 'disable', services => ['udev'] )->{skipped}[0]{why},
	'can not be disabled, its unit file is static',
	'static units'
);
is( $plan->( action => 'mask',   services => ['cups'] )->{skipped}[0]{why},  'already masked', 'masked' );
is( $plan->( action => 'unmask', services => ['nginx'] )->{skipped}[0]{why}, 'not masked',     'not masked' );
is_deeply(
	$plan->(
		action   => 'mask',
		services => ['nginx'],
		target   => { machine => 'web' }
	)->{steps}[0]{command},
	[ 'systemctl', '-M', 'web', '--no-ask-password', 'mask', '--', 'nginx' ],
	'machine target'
);

my $dry = $plan->(
	action   => 'start',
	services => ['nginx'],
	dry_run  => 1,
	facts    => { root => 0 }
);
is( scalar( @{ $dry->{steps} } ),   0, 'dry run runs nothing' );
is( scalar( @{ $dry->{not_run} } ), 1, 'dry run lists what it would run' );

like(
	$refused->(
		action   => 'start',
		services => ['nginx'],
		facts    => { root => 0 }
	),
	qr/root/,
	'root needed'
);
like( $refused->( action => 'frob',  services => ['nginx'] ), qr/is not disable/, 'bad action' );
like( $refused->( action => 'start', services => [] ),        qr/no services/,    'names needed' );
like( $refused->( action => 'start', services => ['-x'] ),    qr/not valid/,      'bad name' );
like(
	$refused->(
		action   => 'start',
		services => ['x'],
		target   => { jail => 'www' }
	),
	qr/jail targets/,
	'no jails'
);

# protected services
like( $refused->( action => 'stop', services => ['sshd'] ),        qr/needs force/, 'sshd needs force' );
like( $refused->( action => 'stop', services => ['ssh.service'] ), qr/needs force/, 'suffix removed' );
like( $refused->( action => 'stop', services => ['ssh.socket'] ),  qr/needs force/, 'socket activated ssh' );
like( $refused->( action => 'stop', services => ['openssh'] ),     qr/needs force/, 'the FreeBSD port' );

# the init system, found under the fake root
{
	require File::Temp;
	my $fake_root = File::Temp::tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $fake_root;
	is( System::InvAndConf::Services::detect_init(), undef, 'no init under an empty root' );
	mkdir("$fake_root/run");
	mkdir("$fake_root/run/openrc");
	is( System::InvAndConf::Services::detect_init(), 'openrc', 'openrc under the root' );
}

# a skip fails only if it could not be done
is_deeply(
	$plan->( action => 'stop', services => ['nope'] )->{skipped},
	[ { name => 'nope', why => 'not found', fail => 0 } ],
	'a service not there is stopped already'
);
is_deeply(
	$plan->( action => 'enable', services => ['udev'] )->{skipped},
	[ { name => 'udev', why => 'can not be enabled, its unit file is static', fail => 1 } ],
	'a static unit can not be enabled'
);
is_deeply( $plan->( action => 'stop', services => ['sshd'], force => 1 )->{services}, ['sshd'], 'forced' );
is_deeply( $plan->( action => 'start', services => ['sshd'] )->{skipped}[0]{why}, 'already running', 'start is fine' );
like(
	$refused->(
		action   => 'restart',
		services => ['redis'],
		protect  => { redis => 'refuse' },
		force    => 1
	),
	qr/refusing to restart redis/,
	'refused even with force'
);
is_deeply(
	$plan->(
		action   => 'stop',
		services => ['sshd'],
		protect  => { sshd => undef }
	)->{services},
	['sshd'],
	'default removed'
);

# backends without mask
like(
	$refused->(
		action   => 'mask',
		services => ['nginx'],
		os       => 'freebsd',
		facts    => { init => 'FreeBSD' }
	),
	qr/mask is not supported by FreeBSD/,
	'no mask on FreeBSD'
);
like(
	$refused->( action => 'start', services => ['nginx'], init => undef ),
	qr/no supported service manager/,
	'unknown init'
);

# unknown states never skip
my $freebsd = $S->plan(
	os       => 'freebsd',
	action   => 'stop',
	services => ['netif'],
	target   => { jail => 'www' },
	facts    => {
		root     => 1,
		services => { netif => { exists => 1, enabled => 1, running => undef } }
	}
);
is_deeply( $freebsd->{steps}[0]{command}, [ 'service', '-j', 'www', 'netif', 'onestop' ], 'onestop in a jail' );
is(
	$S->plan(
		os       => 'freebsd',
		action   => 'start',
		services => ['nginx'],
		target   => { jail => 'www' },
		facts    => { root => 1, services => { nginx => undef } }
	)->{skipped}[0]{why},
	'jail not running',
	'jail not running'
);

# changes
my $changes = $S->changes( $start, { nginx => { running => 1 } } );
is( $changes, "started nginx\nskipped redis, already running\nskipped cups, masked\nskipped nope, not found\n",
	'changes' );
like(
	$S->changes( $start, { nginx => { running => 0 } } ),
	qr/\Astarted nginx, but it is not running\n/,
	'did not take'
);
is( $S->changes( $dry, undef ), "would have started nginx\n", 'dry run changes' );

# apply
my $result = $S->apply(
	{
		steps => [
			{
				name    => 'start',
				service => 'a',
				command => [ $EXECUTABLE_NAME, '-e', 'print "hi\n"; exit 0' ],
				env     => {}
			},
			{
				name    => 'start',
				service => 'b',
				command => [ $EXECUTABLE_NAME, '-e', 'exit 3' ],
				env     => {}
			},
			{
				name    => 'start',
				service => 'c',
				command => [ $EXECUTABLE_NAME, '-e', 'exit 0' ],
				env     => {}
			},
		]
	}
);
is( $result->{ok}, 0, 'a failure is not ok' );
is_deeply( [ map { $_->{exit} } @{ $result->{steps} } ], [ 0, 3, 0 ], 'keeps going after a failure' );
is( $result->{steps}[0]{output}, "hi\n", 'output' );

# collect wraps list with the init system, undef staying undef
{
	my $listed = [ { name => 'sshd.service', enabled => 1, running => 1 } ];
	no warnings qw(redefine once);
	local *System::InvAndConf::Services::backends::Linux::systemd::list = sub { return $listed };
	is_deeply(
		$S->collect( os => 'linux', init => 'systemd', vars => 0 ),
		{
			init     => 'systemd',
			services => $listed,
			rows     => [
				{
					name            => 'sshd.service',
					enabled         => 1,
					default_enabled => undef,
					rcvar           => undef,
					running         => 1,
					pid             => undef,
					description     => undef
				}
			]
		},
		'collect has init, services, and them as rows'
	);
	$listed = undef;
	is( $S->collect( os => 'linux', init => 'systemd' ), undef, 'collect undef when list is' );
}

done_testing;
