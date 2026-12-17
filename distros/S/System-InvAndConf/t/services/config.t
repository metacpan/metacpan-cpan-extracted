#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Slurp qw(read_file write_file);
use JSON        ();
use System::InvAndConf::Util;
use System::InvAndConf::Services;
use System::InvAndConf::Services::backends::Linux::systemd;
use System::InvAndConf::Services::backends::FreeBSD;
use System::InvAndConf::Services::Config;
use System::InvAndConf::Test qw(plan_ok);

# How each action is planned is tested in services.t and vars.t. This
# checks the config is checked, each service is planned in order, vars
# then state then on_change, and resources and jails.

my $C = 'System::InvAndConf::Services::Config';

# What each service is before, and after for changes.
my %before = (
	web  => { exists => 1, enabled => 0, running => 1, masked => 0 },
	old  => { exists => 1, enabled => 1, running => 1, masked => 0 },
	keep => { exists => 1, enabled => 1, running => 1, masked => 0 },
	sshd => { exists => 1, enabled => 1, running => 1, masked => 0 },
	self => { exists => 1, enabled => 1, running => 1, masked => 0 },
);
my %after = %before;
our $backend = 'System::InvAndConf::Services::backends::Linux::systemd';
my $vars_root = tempdir( CLEANUP => 1 );
my @ran;
our $answer = sub { return '/etc/default/' . ( $_[-1] =~ s/\.service\z//r ) . "\n" };
{
	no warnings qw(redefine once);
	*System::InvAndConf::Services::backend = sub { return $backend };
	*System::InvAndConf::Services::facts   = sub {
		my ( $class, %opts ) = @_;
		return { init => 'systemd', root => 1, services => { map { $_ => $before{$_} } @{ $opts{services} } } };
	};
	*System::InvAndConf::Services::status = sub {
		my ( $class, %opts ) = @_;
		return { map { $_ => $after{$_} } @{ $opts{services} } };
	};
	# run as root, as the changes need
	my $real_facts = \&System::InvAndConf::Services::Config::facts;
	*System::InvAndConf::Services::Config::facts = sub { return { %{ $real_facts->(@_) }, root => 1 } };
	# Every unit reads /etc/default/$name.
	*System::InvAndConf::Util::run_command = sub { push( @ran, [@_] ); return $answer->(@_) };
}
$System::InvAndConf::Services::Vars::ROOT = $vars_root;
mkdir("$vars_root/etc");
mkdir("$vars_root/etc/default");
write_file( "$vars_root/etc/default/web", "PORT=\"80\"\nOLD=\"x\"\n" );

# What a call died with, or '' if it did not.
my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

# checking the config
my $check = sub { return $C->check_config(@_) };
is_deeply( [ $check->( {} ) ], [], 'empty is fine' );
foreach my $bad (
	[ [], qr/it is not a hash/ ],
	[ { other     => 1 },                               qr/unknown key "other"/ ],
	[ { vars      => [] },                              qr/vars is not a hash/ ],
	[ { vars      => { web => { 'a-b' => 1 } } },       qr/var name "a-b" of web/ ],
	[ { vars      => { web => { A => "a\nb" } } },      qr/A of web is not a valid value/ ],
	[ { vars      => { '--now' => {} } },               qr/service name "--now"/ ],
	[ { state     => { web => 'running' } },            qr/state of web "running" is not one of disabled/ ],
	[ { any_var   => { web => 'yes' } },                qr/any_var of web is not true or false/ ],
	[ { resources => { web => { disk => 1 } } },        qr/resource "disk" of web is not one of cpu, memory, tasks/ ],
	[ { resources => { web => { memory => 'lots' } } }, qr/memory of web: "lots" is not a size/ ],
	[ { jails => { www => { resources => { nope => 1 } } } }, qr/resource "nope" of jail www/ ],
	[ { jails => { www => { other => 1 } } },                 qr/jail www has an unknown key "other", only resources/ ],
	[ { jails => { '-x' => {} } },                            qr/jail name "-x"/ ],
	)
{
	like( join( ', ', $check->( $bad->[0] ) ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ [], qr/it is not a hash/ ],...)
is_deeply( [ $check->( { any_var => { web => JSON::true(), old => 0, keep => undef } } ) ], [], 'any_var booleans' );
like(
	$error_of->( sub { $C->plan( config => { state => { web => 'running' } } ) } ),
	qr/the config is not valid/,
	'plan dies on a bad config'
);
like( $error_of->( sub { $C->plan( config => { on_change => 'stop' } ) } ), qr/on_change "stop"/, 'bad on_change' );
like( $error_of->( sub { $C->plan( config => { force => 'yes' } ) } ), qr/force is not true or false/, 'bad force' );
is_deeply(
	$C->can('normalize')
		->( { resources => { web => { memory => '1k', cpu => undef } }, any_var => { web => JSON::true() } } ),
	{
		vars      => {},
		state     => {},
		resources => { web => { memory => 1024, cpu => undef } },
		jails     => {},
		any_var   => { web => 1 },
		force     => 0,
		on_change => 'restart',
	},
	'normalized, amounts as numbers, null kept'
);

# amounts and the parsers
my $amount = $C->can('parse_amount');
is( $amount->( '2g',  'bytes' ),   2147483648, 'size' );
is( $amount->( '50%', 'percent' ), 50,         'percent' );
is( $amount->( 512,   'count' ),   512,        'count' );
ok( !eval { $amount->( 'lots', 'bytes' ); 1 }, 'not a size' );
is( $C->can('cpu_quota_percent')->('1.5s'),     150,   'cpu quota in seconds' );
is( $C->can('cpu_quota_percent')->('1min 30s'), 9000,  'cpu quota in parts' );
is( $C->can('cpu_quota_percent')->('infinity'), undef, 'no cpu quota' );
is( $C->can('cpu_quota_percent')->('250000us'), 25,    'cpu quota in us' );
is( $C->can('cpu_quota_percent')->('soon'),     undef, 'junk cpu quota' );
is_deeply(
	$C->can('parse_rctl')->("jail:www:memoryuse:deny=2147483648\nnope\nuser:deploy:maxproc:deny=100/user\n"),
	[
		{
			subject_kind => 'jail',
			subject      => 'www',
			resource     => 'memoryuse',
			action       => 'deny',
			amount       => 2147483648,
			per          => undef,
			source       => 'rctl'
		},
		{
			subject_kind => 'user',
			subject      => 'deploy',
			resource     => 'maxproc',
			action       => 'deny',
			amount       => 100,
			per          => 'user',
			source       => 'rctl'
		},
	],
	'rctl rules, junk skipped'
);

# a service to start that is not there fails the plan, one to stop does not
{
	local $before{ngnix} = { exists => 0, enabled => 0, running => 0, masked => 0 };
	my $typo = $C->plan( config => { state => { ngnix => 'enabled_started' } } );
	ok( System::InvAndConf::Steps::plan_failed($typo), 'a typo in a service to start fails' );
	my $gone = $C->plan( config => { state => { ngnix => 'disabled_stopped' } } );
	ok( !System::InvAndConf::Steps::plan_failed($gone), 'one to stop not there is fine' );
}

# planning, vars, then state, then on_change
my $config = {
	vars  => { web => { PORT => '8080', OLD => undef }, keep => {} },
	state => {
		web  => 'enabled_started',
		old  => 'disabled_stopped',
		keep => 'started',
		sshd => undef,
		self => 'stopped',
	},
};
my $planned = $C->plan( config => $config, protect => { self => 'refuse' } );
my %by_name = map { $_->{service} => $_ } @{ $planned->{services} };
is_deeply( [ map { $_->{service} } @{ $planned->{services} } ], [ 'keep', 'old', 'self', 'sshd', 'web' ], 'sorted' );
plan_ok( $planned, 'the plan is well formed' );
is_deeply(
	[ grep { $_->{fail} } @{ $planned->{skipped} } ],
	[ { kind => 'service', name => 'self', why => $by_name{self}{error}, fail => 1 } ],
	'one not planned fails the plan'
);
is_deeply(
	[ map { $_->{group} . ' ' . $_->{summary} } grep { $_->{group} eq 'web' } @{ $planned->{steps} } ],
	[ 'web edit ' . $vars_root . '/etc/default/web', 'web enable web', 'web restart web' ],
	'its steps, in the group of the service, its start skipped as it is running'
);
is_deeply(
	[ map { $_->{action} } @{ $by_name{web}{plans} } ],
	[ 'set', 'enable', 'start', 'restart' ],
	'vars, then state, then a restart as running and vars changed'
);
is_deeply( [ map { $_->{action} } @{ $by_name{old}{plans} } ],  [ 'stop', 'disable' ], 'disabled_stopped' );
is_deeply( [ map { $_->{action} } @{ $by_name{keep}{plans} } ], ['start'],             'no vars, no restart' );
is_deeply( $by_name{sshd}{plans},                               [],                    'null state left alone' );
like( $by_name{self}{error}, qr/refusing/, 'a protected service refused' );
is_deeply(
	[ map { $_->{action} } @{ $C->plan( config => { %{$config}, on_change => 'none' } )->{services}[4]{plans} } ],
	[ 'set', 'enable', 'start' ],
	'on_change none'
);
{
	local $before{web} = { %{ $before{web} }, running => 0 };
	local $after{web}  = $before{web};
	is_deeply(
		[
			map { $_->{action} }
				@{ ( grep { $_->{service} eq 'web' } @{ $C->plan( config => $config )->{services} } )[0]{plans} }
		],
		[ 'set', 'enable', 'start' ],
		'a service not running is started with its new vars, not restarted'
	);
}
is_deeply( $C->plan( config => {} )->{services}, [], 'nothing named, nothing planned' );

# changes, dry run
my $dry = $C->changes( $C->plan( config => $config, dry_run => 1 ) );
like( $dry, qr/\Adry run, nothing was changed\n/,                             'dry run says so' );
like( $dry, qr/^would edit \Q$vars_root\E\/etc\/default\/web\n-PORT="80"\n/m, 'dry run shows the edit' );
like( $dry, qr/^would have set PORT="8080" for web$/m,                        'and what it would do' );
unlike( $dry, qr/already/, 'skips for being so left out' );
is( $C->changes( { dry_run => 0, services => [] } ), "nothing changed\n", 'nothing to say' );

# apply, with a fake systemctl, a failing one stopping only its service
my $bin = tempdir( CLEANUP => 1 );
write_file( "$bin/systemctl", "#!/bin/sh\necho \"systemctl \$*\"\ncase \"\$*\" in *' old') exit 1;; esac\nexit 0\n" );
chmod( 0755, "$bin/systemctl" );
{
	local $System::InvAndConf::Steps::PATH = $bin;
	local $ENV{PATH} = "$bin:$ENV{PATH}";
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return "$bin/$_[0]" };
	my $result = $C->apply(
		$C->plan(
			config => { vars => $config->{vars}, state => { web => 'enabled_started', old => 'disabled_stopped' } }
		)
	);
	is( $result->{ok}, 0, 'a failing step fails it' );
	my %done;
	push( @{ $done{ $_->{group} } }, $_->{exit} ) foreach @{ $result->{steps} };
	is_deeply( $done{old}, [ 1, -1 ], 'the stop of old failed, so its disable is not done' );
	is_deeply( $done{web}, [ 0, 0, 0 ], 'web still done, set, enable, and restart, it being running' );
	is( read_file("$vars_root/etc/default/web"), "PORT=\"8080\"\n", 'vars set and unset' );
}

# resource limits under systemd, only what differs set
{
	local $answer = sub {
		return "MemoryMax=infinity\nCPUQuotaPerSecUSec=500ms\nTasksMax=512\n" if $_[0] eq 'systemctl';
		return '/etc/default/' . ( $_[-1] =~ s/\.service\z//r ) . "\n";
	};
	my $keep = $C->plan( config => { resources => { keep => { memory => '2g', cpu => '50%', tasks => undef } } } )
		->{services}[0];
	is( $keep->{error}, undef, 'resources planned' );
	is_deeply( [ map { $_->{action} } @{ $keep->{plans} } ], ['resources'], 'a resources plan, no restart' );
	is_deeply(
		$keep->{plans}[0]{steps}[0]{command},
		[
			'systemctl', '--no-ask-password',    'set-property', '--',
			'keep',      'MemoryMax=2147483648', 'TasksMax=infinity'
		],
		'only memory and tasks set, the cpu quota already so'
	);
	my $same = $C->plan( config => { resources => { keep => { cpu => 50 } } } );
	is_deeply( $same->{services}[0]{plans}[0]{skipped}, [ { name => 'keep', why => 'already so' } ], 'already so' );
	like( $C->changes($same), qr/skipped keep, already so/, 'said so' );
	local $backend = 'System::InvAndConf::Services::backends::FreeBSD';
	like(
		$C->plan( config => { resources => { keep => { cpu => 50 } } } )->{services}[0]{error},
		qr/resources need systemd/,
		'resources need systemd'
	);
}

# a jail on FreeBSD, rctl rules and rctl.conf
{
	local $answer
		= sub { return "jail:www:memoryuse:deny=1073741824\njail:www:maxproc:deny=100\njail:www:maxproc:log=90\n" };
	my $dir = tempdir( CLEANUP => 1 );
	write_file( "$dir/rctl.conf", "user:deploy:maxproc:deny=10\njail:www:maxproc:deny=100\njail:www:maxproc:log=90\n" );
	my $wanted = { jails => { www => { resources => { memoryuse => '2g', pcpu => 50, maxproc => undef } } } };
	like( $C->plan( config => $wanted, os => 'linux' )->{services}[0]{error}, qr/need FreeBSD/, 'jails need FreeBSD' );
	my $www = $C->plan( config => $wanted, os => 'freebsd', rctl_conf => "$dir/rctl.conf" )->{services}[0];
	is( $www->{service}, 'jail:www', 'named for the jail' );
	is( $www->{error},   undef,      'jail planned' );
	my @steps = @{ $www->{plans}[0]{steps} };
	is_deeply(
		[ map { $_->{command} // [ $_->{name}, $_->{path} ] } @steps ],
		[
			[ 'rctl', '-r', 'jail:www:maxproc:deny' ],
			[ 'rctl', '-a', 'jail:www:memoryuse:deny=2147483648' ],
			[ 'rctl', '-a', 'jail:www:pcpu:deny=50' ],
			[ 'edit', "$dir/rctl.conf" ],
		],
		'rules removed and added, then rctl.conf'
	);
	is(
		$steps[-1]{content},
		"user:deploy:maxproc:deny=10\njail:www:maxproc:log=90\njail:www:memoryuse:deny=2147483648\njail:www:pcpu:deny=50\n",
		'the jail\'s deny lines replaced, its log rule and the rest kept'
	);
	my ($apply_exit) = System::InvAndConf::Steps::apply_file_step( $steps[-1] );
	is( $apply_exit, 0, 'the rctl.conf edit applies' );
	local $answer
		= sub { return "jail:www:memoryuse:deny=2147483648\njail:www:pcpu:deny=50\njail:www:maxproc:log=90\n" };
	is_deeply(
		$C->plan( config => $wanted, os => 'freebsd', rctl_conf => "$dir/rctl.conf" )
			->{services}[0]{plans}[0]{skipped},
		[ { name => 'jail:www', why => 'already so' } ],
		'then already so'
	);
}

# any_var on FreeBSD, a var outside the service's own
{
	local $backend = 'System::InvAndConf::Services::backends::FreeBSD';
	local $answer  = sub {
		return "## mongod\n# mongod\n#\nmongod_enable=\"YES\"\n" if grep { $_ eq '/bin/sh' } @_;
		return "mongod_enable=\"YES\"\nfoo=\"old\"\nhostname=\"db-01\"\n";
	};
	local $before{mongod} = { exists => 1, enabled => 1, running => 0, masked => 0 };
	local $after{mongod}  = $before{mongod};
	my $commands = sub {
		my ($wanted) = @_;
		my $entry = $C->plan( config => $wanted )->{services}[0];
		return $entry->{error} // [ map { $_->{command} } map { @{ $_->{steps} } } @{ $entry->{plans} } ];
	};
	like(
		$commands->( { vars => { mongod => { foo => 'bar' } } } ),
		qr/foo does not start with mongod_/,
		'a var not its own refused without any_var'
	);
	like(
		$commands->( { vars => { mongod => { foo => 'bar' } }, any_var => { mongod => 0 } } ),
		qr/foo does not start with mongod_/,
		'nor with any_var false'
	);
	is_deeply(
		$commands->( { vars => { mongod => { foo => 'bar' } }, any_var => { mongod => 1 } } ),
		[ [ 'sysrc', 'foo=bar' ] ],
		'set with any_var'
	);
	is_deeply(
		$commands->( { vars => { mongod => { foo => undef } }, any_var => { mongod => 1 } } ),
		[ [ 'sysrc', '-x', 'foo' ] ],
		'null unsets it'
	);

	# vars_all given the config sees it, and only what it names
	my $all = System::InvAndConf::Services->vars_all(
		services => ['mongod'],
		config   => { vars => { mongod => { foo => 'bar', gone => 'x' } }, any_var => { mongod => 1 } }
	);
	is_deeply( $all, { mongod => { mongod_enable => 'YES', foo => 'old' } }, 'vars_all with any_var vars named' );
	is_deeply(
		System::InvAndConf::Services->vars_all(
			services => ['mongod'],
			config   => { vars => { mongod => { foo => 'bar' } } }
		),
		{ mongod => { mongod_enable => 'YES' } },
		'not without any_var'
	);
}

done_testing;
