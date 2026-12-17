#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Slurp  qw(read_file write_file);
use JSON         ();
use MIME::Base64 qw(encode_base64);
use System::InvAndConf::Services;
use System::InvAndConf::Services::backends::Linux::systemd;
use System::InvAndConf::Services::backends::FreeBSD;
use System::InvAndConf::Services::Config;
use System::Tasks::Type::service_config;
use System::Tasks;

# How each service is changed is tested in System::InvAndConf::Services. This checks
# the config is read and checked, and each service is planned and run in
# order, vars then state then on_change.

my $C = 'System::Tasks::Type::service_config';

# As the program running the tasks would protect its own service.
@System::Tasks::Type::service_config::REFUSE = ('task_runner');

# What each service is before, and after for the report.
my %before = (
	web         => { exists => 1, enabled => 0, running => 1, masked => 0 },
	old         => { exists => 1, enabled => 1, running => 1, masked => 0 },
	keep        => { exists => 1, enabled => 1, running => 1, masked => 0 },
	sshd        => { exists => 1, enabled => 1, running => 1, masked => 0 },
	task_runner => { exists => 1, enabled => 1, running => 1, masked => 0 },
);
my %after     = %before;
my $vars_root = tempdir( CLEANUP => 1 );
{
	no warnings qw(redefine once);
	*System::InvAndConf::Services::backend = sub { return 'System::InvAndConf::Services::backends::Linux::systemd' };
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
	*System::InvAndConf::Util::run_command = sub { return '/etc/default/' . ( $_[-1] =~ s/\.service\z//r ) . "\n" };
}
$System::InvAndConf::Services::Vars::ROOT = $vars_root;
mkdir("$vars_root/etc");
mkdir("$vars_root/etc/default");
write_file( "$vars_root/etc/default/web", "PORT=\"80\"\nOLD=\"x\"\n" );

my $plan = sub {
	my ( $config, %details ) = @_;
	return $C->can('plan')->( details => { config => $config, %details } );
};

# What a call died with, or '' if it did not.
my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

# reading the config
is( $C->can('plan')->( details => {} )->{missing}, 1, 'no config' );
like( $error_of->( sub { $C->can('plan')->( details => { config => [] } ) } ), qr/config is not a hash/, 'bad JSON' );
like( $error_of->( sub { $C->can('plan')->( details => { config => [] } ) } ), qr/not a hash/,           'not a hash' );
# Checking the config is System::InvAndConf::Services::Config's, done by
# plan. Takes a bad config, returns a qr// matching what plan dies with: it
# ends with the library's own errors for it, so their wording can change.
my $refused_with = sub {
	my ($config) = @_;
	my $errors = join( ', ', System::InvAndConf::Services::Config->check_config($config) );
	return qr/\Q$errors\E\n\z/;
};
like(
	$error_of->( sub { $plan->( { state => { web => 'running' } } ) } ),
	$refused_with->( { state => { web => 'running' } } ),
	'bad state refused by plan'
);
like(
	$error_of->( sub { $plan->( { vars => { web => { 'a-b' => 1 } } } ) } ),
	$refused_with->( { vars => { web => { 'a-b' => 1 } } } ),
	'bad var name'
);
is_deeply(
	$plan->( {}, dry_run => 1 ),
	{
		dry_run   => 1,
		on_change => 'restart',
		missing   => 0,
		services  => [],
		steps     => [],
		not_run   => [],
		skipped   => []
	},
	'nothing named'
);
is_deeply(
	$C->can('plan')->( details => { dry_run => 1 } ),
	{
		dry_run   => 1,
		on_change => 'restart',
		missing   => 1,
		services  => [],
		steps     => [],
		not_run   => [],
		skipped   => []
	},
	'no services config'
);

my $config = {
	vars => {
		web  => { PORT => '8080', OLD => undef },
		keep => {},
	},
	state => {
		web         => 'enabled_started',
		old         => 'disabled_stopped',
		keep        => 'started',
		sshd        => undef,
		task_runner => 'stopped',
	},
};
my $planned = $plan->($config);
my %by_name = map { $_->{service} => $_ } @{ $planned->{services} };
is_deeply( [ sort( keys(%by_name) ) ], [ 'keep', 'old', 'sshd', 'task_runner', 'web' ], 'every service named' );
is_deeply(
	[ map { $_->{action} } @{ $by_name{web}{plans} } ],
	[ 'set', 'enable', 'start', 'restart' ],
	'vars, then state, then a restart as running and vars changed'
);
is_deeply( [ map { $_->{action} } @{ $by_name{old}{plans} } ],  [ 'stop', 'disable' ], 'disabled_stopped' );
is_deeply( [ map { $_->{action} } @{ $by_name{keep}{plans} } ], ['start'],             'no vars, no restart' );
is_deeply( $by_name{sshd}{plans},                               [],                    'null state left alone' );
like( $by_name{task_runner}{error}, qr/refusing/, 'a refused service never changed' );

is_deeply(
	[ map { $_->{action} } @{ $plan->( { %{$config}, on_change => 'none' } )->{services}[4]{plans} } ],
	[ 'set', 'enable', 'start' ],
	'on_change none'
);
my %stopped_web = %{ $before{web} };
{
	local $before{web} = { %stopped_web, running => 0 };
	local $after{web}  = { %stopped_web, running => 0 };
	is_deeply(
		[
			map { $_->{action} }
				@{ ( grep { $_->{service} eq 'web' } @{ $plan->($config)->{services} } )[0]{plans} }
		],
		[ 'set', 'enable', 'start' ],
		'a service not running is started with its new vars, not restarted'
	);
}
like(
	$error_of->( sub { $plan->( { %{$config}, on_change => 'stop' } ) } ),
	$refused_with->( { %{$config}, on_change => 'stop' } ),
	'bad on_change'
);

my $dry = $C->can('report')->( $plan->( $config, dry_run => 1 ) );
like( $dry, qr/\Adry run, nothing was changed\n/,                             'dry run says so' );
like( $dry, qr/^would edit \Q$vars_root\E\/etc\/default\/web\n-PORT="80"\n/m, 'dry run shows the edit' );
like( $dry, qr/^would have set PORT="8080" for web$/m,                        'and what it would do' );
unlike( $dry, qr/already/, 'skips for being so left out' );
is( $C->can('report')->( { missing => 1 } ), "no services config given, nothing to do\n", 'no config' );

# through the runner, with a fake systemctl
my $bin = tempdir( CLEANUP => 1 );
write_file( "$bin/systemctl", "#!/bin/sh\necho \"systemctl \$*\"\nexit 0\n" );
chmod( 0755, "$bin/systemctl" );
my $tmp = tempdir( CLEANUP => 1 );
{
	local $System::InvAndConf::Steps::PATH = $bin;
	local $after{web}                      = { %{ $before{web} }, enabled => 1 };
	local $after{old}                      = { %{ $before{old} }, enabled => 0, running => 0 };
	my $runner = System::Tasks->new( tmp_dir => "$tmp/tmp" );
	my $result = $runner->run(
		task => {
			id          => 11,
			job_type    => 'service_config',
			job_details => { config => $config },
			run_timeout => 60
		},
		output_dir => "$tmp/out",
	);
	is( $result->{state},                        'failed',          'the refused service fails the task' );
	is( read_file("$vars_root/etc/default/web"), "PORT=\"8080\"\n", 'vars set and unset' );
	my $stdout = read_file("$tmp/out/stdout");
	like( $stdout, qr/^systemctl --no-ask-password enable -- web$/m,  'enabled' );
	like( $stdout, qr/^systemctl --no-ask-password restart -- web$/m, 'restarted' );
	like( $stdout, qr/^systemctl --no-ask-password disable -- old$/m, 'old disabled' );
	like( $stdout, qr/^set PORT="8080" for web$/m,                    'reported' );
	like( $stdout, qr/^unset OLD for web$/m,                          'unset reported' );
	like( $stdout, qr/^task_runner: refusing/m,                       'refusal reported' );

	# the refusal wins over a failed step's exit
	my $failing_bin = tempdir( CLEANUP => 1 );
	write_file( "$failing_bin/systemctl", "#!/bin/sh\necho \"systemctl \$*\"\nexit 5\n" );
	chmod( 0755, "$failing_bin/systemctl" );
	local $System::InvAndConf::Steps::PATH = $failing_bin;
	$result = $runner->run(
		task => {
			id          => 12,
			job_type    => 'service_config',
			job_details => { config => $config },
			run_timeout => 60
		},
		output_dir => "$tmp/out-both",
	);
	like( read_file("$tmp/out-both/stdout"), qr/^systemctl --no-ask-password enable -- web$/m, 'a step ran' );
	is( $result->{state}, 'failed', 'a failed step and the refused service fail the task' );
	is( $result->{exit},  1,        'with exit 1, not the step\'s' );
}

# Resource limits are tested in System::InvAndConf::Services::Config. This
# checks the jail resources reach it, with rctl_conf passed through.
{
	no warnings qw(redefine once);
	local *System::InvAndConf::Util::run_command = sub { return "jail:www:maxproc:deny=100\n" };
	my $dir = tempdir( CLEANUP => 1 );
	write_file( "$dir/rctl.conf", "jail:www:maxproc:deny=100\n" );
	my $jailed = $C->can('plan')->(
		details   => { config => { jails => { www => { resources => { maxproc => 200 } } } } },
		os        => 'freebsd',
		rctl_conf => "$dir/rctl.conf",
	);
	my ($www) = grep { $_->{service} eq 'jail:www' } @{ $jailed->{services} };
	is( $www->{error}, undef, 'jail planned' );
	is_deeply(
		[ map { $_->{command} // [ $_->{name}, $_->{path} ] } @{ $www->{plans}[0]{steps} } ],
		[ [ 'rctl', '-a', 'jail:www:maxproc:deny=200' ], [ 'edit', "$dir/rctl.conf" ] ],
		'rule added, then rctl.conf'
	);
	like( $C->can('report')->($jailed), qr/rctl -a jail:www:maxproc:deny=200\n.*edit .*rctl\.conf/s, 'jail report' );
}

# any_var given, a var outside the service's own on FreeBSD
{
	no warnings qw(redefine once);
	local *System::InvAndConf::Services::backend = sub { return 'System::InvAndConf::Services::backends::FreeBSD' };
	local *System::InvAndConf::Util::run_command = sub {
		return "## mongod\n# mongod\n#\nmongod_enable=\"YES\"\n" if grep { $_ eq '/bin/sh' } @_;
		return "mongod_enable=\"YES\"\nfoo=\"old\"\n";
	};
	local $before{mongod} = { exists => 1, enabled => 1, running => 0, masked => 0 };
	local $after{mongod}  = $before{mongod};
	my $mongod = sub {
		my ($wanted) = @_;
		return ( grep { $_->{service} eq 'mongod' } @{ $plan->($wanted)->{services} } )[0];
	};
	my $commands = sub {
		my ($entry) = @_;
		return [ map { $_->{command} } map { @{ $_->{steps} } } @{ $entry->{plans} } ];
	};
	like(
		$mongod->( { vars => { mongod => { foo => 'bar' } } } )->{error} // '',
		qr/foo does not start with mongod_/,
		'a var not its own refused without any_var'
	);
	like(
		$mongod->( { vars => { mongod => { foo => 'bar' } }, any_var => { mongod => JSON::false() } } )->{error}
			// '',
		qr/foo does not start with mongod_/,
		'nor with any_var false'
	);
	my $allowed = $mongod->( { vars => { mongod => { foo => 'bar' } }, any_var => { mongod => JSON::true() } } );
	is( $allowed->{error}, undef, 'allowed with any_var' );
	is_deeply( $commands->($allowed), [ [ 'sysrc', 'foo=bar' ] ], 'set via sysrc' );
	my $removed = $mongod->( { vars => { mongod => { foo => undef } }, any_var => { mongod => 1 } } );
	is_deeply( $commands->($removed), [ [ 'sysrc', '-x', 'foo' ] ], 'null unsets it' );
	is_deeply( $commands->( $mongod->( { vars => { mongod => {} }, any_var => { mongod => 1 } } ) ),
		[], 'one not given left alone' );
	like(
		$error_of->( sub { $plan->( { any_var => { mongod => 'yes' } } ) } ),
		$refused_with->( { any_var => { mongod => 'yes' } } ),
		'any_var checked'
	);
}

done_testing;
