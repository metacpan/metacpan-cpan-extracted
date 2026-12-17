#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use File::Slurp;
use System::InvAndConf::Services;
use System::InvAndConf::Services::backends::Linux::systemd;
use System::Tasks::Type::service;
use System::Tasks;

my $S = 'System::Tasks::Type::service';

# As the program running the tasks would protect its own service.
@System::Tasks::Type::service::REFUSE = ('task_runner');

# What each service is, per target label, and what status reads after.
my %states = (
	host => {
		nginx       => { exists => 1, enabled => 1, running => 0, masked => 0 },
		redis       => { exists => 1, enabled => 1, running => 1, masked => 0 },
		sshd        => { exists => 1, enabled => 1, running => 1, masked => 0 },
		task_runner => { exists => 1, enabled => 1, running => 1, masked => 0 },
	},
	'machine web' => { nginx => { exists => 1, enabled => 0, running => 0, masked => 0 } },
);
my %after;
my $root = 1;
{
	no warnings qw(redefine once);
	*System::InvAndConf::Services::backend = sub { return 'System::InvAndConf::Services::backends::Linux::systemd' };
	*System::InvAndConf::Services::facts   = sub {
		my ( $class, %opts ) = @_;
		my $label = 'host';
		if ( defined( $opts{target}{machine} ) ) {
			$label = 'machine ' . $opts{target}{machine};
		}
		return {
			init     => 'systemd',
			root     => $root,
			services => $states{$label}
		};
	}; ## end *System::InvAndConf::Services::facts = sub
	*System::InvAndConf::Services::status = sub {
		my ( $class, %opts ) = @_;
		return { map { $_ => $after{$_} } @{ $opts{services} } };
	};
}

my $plan = $S->can('plan')->(
	details => {
		action   => 'start',
		services => [ 'nginx', 'redis', 'nope' ],
		machines => { web => ['nginx'] },
		dry_run  => 1
	}
);
is_deeply( [ map { $_->{label} } @{ $plan->{targets} } ], [ 'host', 'machine web' ], 'host then machines' );
is_deeply( $plan->{targets}[0]{plan}{services},           ['nginx'],                 'only what needs starting' );
is_deeply(
	$plan->{targets}[1]{plan}{not_run}[0]{command},
	[ 'systemctl', '-M', 'web', '--no-ask-password', 'start', '--', 'nginx' ],
	'machine command'
);
my $report = $S->can('report')->($plan);
like( $report, qr/\Adry run, nothing was changed\nwould run: systemctl --no-ask-password start -- nginx\n/, 'dry run' );
like( $report, qr/^would have started nginx$/m,              'host line' );
like( $report, qr/^skipped redis, already running$/m,        'skipped' );
like( $report, qr/^machine web: would have started nginx$/m, 'machine line' );

my $refused = sub {
	my (%details) = @_;
	my $error = '';
	if ( !eval { $S->can('plan')->( details => \%details ); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};
like(
	$refused->(
		action   => 'stop',
		services => ['task_runner'],
		force    => 1
	),
	qr/refusing to stop/,
	'refused service refused'
);
like(
	$refused->(
		action   => 'restart',
		services => ['task_runner.service']
	),
	qr/refusing/,
	'with the suffix'
);
like( $refused->( action => 'stop', services => ['sshd'] ), qr/needs force/, 'sshd needs force' );
is(
	$refused->(
		action   => 'stop',
		services => ['sshd'],
		force    => 1,
		dry_run  => 1
	),
	'',
	'sshd with force'
);
is(
	$refused->(
		action   => 'restart',
		machines => { web => ['task_runner'] },
		dry_run  => 1
	),
	'',
	'only the host service is protected'
);
like( $refused->( action => 'start' ),                       qr/no services given/, 'nothing to do' );
like( $refused->( action => 'frob', services => ['nginx'] ), qr/is not/,            'bad action' );

# through the runner, with a fake systemctl
my $bin = tempdir( CLEANUP => 1 );
write_file( "$bin/systemctl", "#!/bin/sh\necho \"systemctl \$*\"\n[ \"\$4\" = redis ] && exit 4\nexit 0\n" );
chmod( 0755, "$bin/systemctl" );
my $tmp = tempdir( CLEANUP => 1 );
{
	no warnings 'once';
	local $System::InvAndConf::Steps::PATH = $bin;
	%after = ( nginx => { running => 1 }, redis => { running => 0 } );
	my $runner = System::Tasks->new( tmp_dir => "$tmp/tmp" );
	my $result = $runner->run(
		task => {
			id          => 7,
			job_type    => 'service',
			job_details => { action => 'restart', services => [ 'redis', 'nginx' ] },
			run_timeout => 60
		},
		output_dir => "$tmp/out",
	);
	is( $result->{state}, 'failed', 'a failed restart fails the task' );
	is( $result->{exit},  4,        'with its exit' );
	my $stdout = read_file("$tmp/out/stdout");
	like( $stdout, qr/^systemctl --no-ask-password restart -- nginx$/m, 'kept going after the failure' );
	like( $stdout, qr/^restarted redis, but it is not running$/m,       'said it did not take' );
	like( $stdout, qr/^restarted nginx$/m,                              'said what worked' );

	# a skip that means it could not be done fails it, one already so does not
	$states{host}{nope} = { exists => 0 };
	%after              = ( nginx => { running => 1 } );
	$result             = $runner->run(
		task => {
			id          => 11,
			job_type    => 'service',
			job_details => { action => 'start', services => [ 'nginx', 'nope' ] },
			run_timeout => 60
		},
		output_dir => "$tmp/out-not-found",
	);
	is( $result->{state}, 'failed', 'starting a service not found fails the task' );
	is( $result->{exit},  1,        'with exit 1' );
	$stdout = read_file("$tmp/out-not-found/stdout");
	like( $stdout, qr/^started nginx$/m,           'after doing the rest' );
	like( $stdout, qr/^skipped nope, not found$/m, 'saying why' );
	$result = $runner->run(
		task => {
			id          => 12,
			job_type    => 'service',
			job_details => { action => 'stop', services => ['nope'] },
			run_timeout => 60
		},
		output_dir => "$tmp/out-stop-not-found",
	);
	is( $result->{state}, 'ok', 'stopping a service not found is ok' );

	# a skip that could not be done wins over a failed step's exit
	%after  = ( redis => { running => 1 } );
	$result = $runner->run(
		task => {
			id          => 13,
			job_type    => 'service',
			job_details => { action => 'restart', services => [ 'redis', 'nope' ] },
			run_timeout => 60
		},
		output_dir => "$tmp/out-both",
	);
	is( $result->{state}, 'failed', 'a failed restart and a service not found fail the task' );
	is( $result->{exit},  1,        'with exit 1, not the restart\'s' );
	delete( $states{host}{nope} );

	$root   = 0;
	$result = $runner->run(
		task => {
			id          => 8,
			job_type    => 'service',
			job_details => { action => 'start', services => ['nginx'] },
			run_timeout => 60
		},
		output_dir => "$tmp/out-root",
	);
	is( $result->{state}, 'errored', 'not root errors' );
	# why is the library's to say, so the task's stderr is checked against
	# what planning the same job dies with
	my $not_root_error
		= eval { System::Tasks::Type::service::plan( details => { action => 'start', services => ['nginx'] } ); 1 }
		? ''
		: $EVAL_ERROR;
	isnt( $not_root_error, '', 'planning it dies' );
	like( read_file("$tmp/out-root/stderr"), qr/^task error: \Q$not_root_error\E/m, 'saying why' );
}

# set, writing the unit's env file under a temp root
{
	my $vars_root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Services::Vars::ROOT = $vars_root;
	no warnings qw(redefine once);
	local *System::InvAndConf::Util::run_command = sub { return "/etc/default/web (ignore_errors=yes)\n" };
	$states{host}{web} = { exists => 1, enabled => 1, running => 1, masked => 0 };
	$root = 1;

	my $plan = $S->can('plan')->( details => { action => 'set', services => ['web'], vars => { PORT => '8080' } } );
	is( $plan->{targets}[0]{plan}{steps}[0]{name}, 'write', 'set plans a write' );
	like(
		$refused->(
			action   => 'set',
			services => ['task_runner'],
			vars     => { A => 1 }
		),
		qr/refusing/,
		'the vars of a refused service are refused'
	);
	like(
		$S->can('report')->(
			$S->can('plan')->(
				details => {
					action   => 'set',
					services => ['web'],
					vars     => { PORT => '8080' },
					dry_run  => 1
				}
			)
		),
		qr{would write \Q$vars_root\E/etc/default/web\n  PORT="8080"\n},
		'dry run shows the file'
	);

	my $runner = System::Tasks->new( tmp_dir => "$tmp/tmp" );
	my $result = $runner->run(
		task => {
			id          => 9,
			job_type    => 'service',
			job_details => {
				action   => 'set',
				services => ['web'],
				vars     => { PORT => '8080' }
			},
			run_timeout => 60
		},
		output_dir => "$tmp/out-set",
	);
	is( $result->{state},                        'ok',              'set ran' );
	is( read_file("$vars_root/etc/default/web"), "PORT=\"8080\"\n", 'env file written' );
	my $stdout = read_file("$tmp/out-set/stdout");
	like( $stdout, qr/^\+ write /m,                'file step shown' );
	like( $stdout, qr/^set PORT="8080" for web$/m, 'what changed, checked after' );

	$result = $runner->run(
		task => {
			id          => 10,
			job_type    => 'service',
			job_details => {
				action   => 'set',
				services => ['web'],
				append   => { PORT => '8081' }
			},
			run_timeout => 60
		},
		output_dir => "$tmp/out-append",
	);
	is( $result->{state},                        'ok',                   'append ran' );
	is( read_file("$vars_root/etc/default/web"), "PORT=\"8080 8081\"\n", 'word appended' );
	like( read_file("$tmp/out-append/stdout"), qr/^appended 8081 to PORT for web, now "8080 8081"$/m, 'said so' );
}

# only_stale, acting on those the stale check finds
{
	my $stale = [
		{
			pid     => 5,
			command => 'redis',
			files   => ['/usr/lib/libssl.so.3'],
			service => 'redis.service',
			jail    => undef
		},
		{ pid => 6, command => 'vim', files => ['/usr/bin/vim'], service => undef, jail => undef },
	];
	no warnings qw(redefine once);
	local *System::InvAndConf::Services::Stale::find = sub { return $stale };
	my $stale_plan = $S->can('plan')
		->( details => { action => 'restart', services => [ 'redis', 'nginx' ], only_stale => 1, dry_run => 1 } );
	is_deeply( $stale_plan->{targets}[0]{plan}{services}, ['redis'], 'only_stale keeps the stale ones' );
	is_deeply( $stale_plan->{not_stale},                  ['nginx'], 'and says which are not' );
	like( $S->can('report')->($stale_plan), qr/^skipped nginx, not stale$/m, 'reported as skipped' );
	$stale->[0]{service} = 'redis';
	$stale_plan = $S->can('plan')->( details => { action => 'restart', only_stale => 1, dry_run => 1 } );
	is_deeply( $stale_plan->{targets}[0]{plan}{services}, ['redis'], 'with none given, every stale one on the host' );
	$stale      = [];
	$stale_plan = $S->can('plan')->( details => { action => 'reload', only_stale => 1, dry_run => 1 } );
	is_deeply( $stale_plan->{targets}, [], 'nothing stale, nothing to do' );
	like( $S->can('report')->($stale_plan), qr/nothing stale/, 'and says so' );
	ok( !eval { $S->can('plan')->( details => { action => 'stop', only_stale => 1 } ); 1 },
		'only for restart and reload' );
	ok(
		!eval {
			$S->can('plan')
				->( details => { action => 'restart', only_stale => 1, machines => { web => ['nginx'] } } );
			1;
		},
		'not for machines'
	);
	$stale = undef;
	ok( !eval { $S->can('plan')->( details => { action => 'restart', only_stale => 1 } ); 1 },
		'dies if it can not tell' );
}

done_testing;
