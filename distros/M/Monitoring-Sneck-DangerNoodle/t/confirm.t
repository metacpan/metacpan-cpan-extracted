#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Slurp qw(write_file);
use JSON        ();
use Monitoring::Sneck::DangerNoodle::App;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::RepoJobs;

# Confirm or roll back, the job details and how the CLI builds them.

my $jobs = Monitoring::Sneck::DangerNoodle::Jobs->new( schema => {}, config => { run_timeout => 600 } );

my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

# the keys on a plain job
my $given_paths = [ '/etc/pf.conf', '/etc/pf.d/*.conf', '/usr/local/etc/[ab].conf' ];
my $clean       = $jobs->validate_details(
	'shell',
	{
		run            => 'pfctl -f /etc/pf.conf',
		confirm        => '60',
		confirm_paths  => $given_paths,
		confirm_notify => { pf => 'reload', sshd => 'restart' },
	}
);
is( $clean->{confirm}, 60, 'confirm a number' );
is_deeply( $clean->{confirm_paths}, $given_paths, 'confirm_paths kept' );
isnt( $clean->{confirm_paths}, $given_paths, 'and copied' );
is_deeply( $clean->{confirm_notify}, { pf => 'reload', sshd => 'restart' }, 'confirm_notify kept' );

foreach my $job_type (qw(files_deploy service_config package_config user_config kernel_config)) {
	is( $jobs->validate_details( $job_type, { confirm => 30 } )->{confirm}, 30, $job_type . ' takes confirm' );
}
foreach my $job_type (qw(sneck_fetch api_key_update inventory keyring_update reboot)) {
	like(
		$error_of->( sub { $jobs->validate_details( $job_type, { confirm => 30 } ) } ),
		qr/"confirm" is not valid for $job_type jobs/,
		$job_type . ' does not'
	);
}

my $long_path = '/' . ( 'a' x 1024 );
my @too_many  = map { '/etc/f' . $_ } ( 1 .. 101 );
foreach my $bad (
	[ { confirm        => 0 },                  qr/"confirm" must be a whole number of seconds, 1 to 3600/ ],
	[ { confirm        => 3601 },               qr/"confirm" must be a whole number of seconds/ ],
	[ { confirm        => '1.5' },              qr/"confirm" must be a whole number of seconds/ ],
	[ { confirm        => [60] },               qr/"confirm" must be a whole number of seconds/ ],
	[ { confirm_paths  => ['/etc/pf.conf'] },   qr/"confirm_paths" needs "confirm"/ ],
	[ { confirm_notify => { pf => 'reload' } }, qr/"confirm_notify" needs "confirm"/ ],
	[ { confirm => 60, confirm_paths  => [] },              qr/"confirm_paths" must be an array of 1 to 100 paths/ ],
	[ { confirm => 60, confirm_paths  => '/etc/pf.conf' },  qr/"confirm_paths" must be an array/ ],
	[ { confirm => 60, confirm_paths  => \@too_many },      qr/"confirm_paths" must be an array of 1 to 100 paths/ ],
	[ { confirm => 60, confirm_paths  => ['etc/pf.conf'] }, qr/confirm_paths "etc\/pf.conf" must be absolute/ ],
	[ { confirm => 60, confirm_paths  => ['/etc/../pf'] },  qr/confirm_paths "\/etc\/..\/pf" must be absolute/ ],
	[ { confirm => 60, confirm_paths  => ["/etc/a\nb"] },   qr/must be absolute, at most 1024 characters/ ],
	[ { confirm => 60, confirm_paths  => [$long_path] },    qr/must be absolute, at most 1024 characters/ ],
	[ { confirm => 60, confirm_paths  => [ '/etc/pf.conf', undef ] }, qr/confirm_paths "" must be absolute/ ],
	[ { confirm => 60, confirm_notify => ['pf'] },                    qr/"confirm_notify" must be a hash/ ],
	[
		{ confirm => 60, confirm_notify => { '-pf' => 'reload' } },
		qr/confirm_notify service name "-pf" is not valid/
	],
	[ { confirm => 60, confirm_notify => { pf => 'stop' } }, qr/confirm_notify of pf must be restart or reload/ ],
	)
{
	like( $error_of->( sub { $jobs->validate_details( 'shell', { run => 'true', %{ $bad->[0] } } ) } ),
		$bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ { confirm => 0 }, qr/"confirm" must be a whole number of seconds, 1 to 3600/...])
ok( $jobs->validate_details( 'shell', { run => 'true', confirm => 60, confirm_paths => ['/a..b/c'] } ),
	'.. only refused as a whole part' );

# multi jobs, top level only, and rollback steps
my @steps = (
	{ name => 'rules',  job_type => 'files_deploy' },
	{ name => 'load',   job_type => 'shell', details => { run => 'pfctl -f /etc/pf.conf' }, when => 'changed:rules' },
	{ name => 'reload', job_type => 'shell', details => { run => 'pfctl -f /etc/pf.conf' }, when => 'rollback' },
);
my $multi = $jobs->validate_details( 'multi',
	{ steps => \@steps, confirm => 90, confirm_paths => ['/etc/pf.conf'], confirm_notify => { pf => 'reload' } } );
is( $multi->{confirm},          90,             'multi takes confirm' );
is( $multi->{steps}[2]{when},   'rollback',     'rollback step kept' );
is( $multi->{confirm_paths}[0], '/etc/pf.conf', 'multi takes confirm_paths' );

foreach my $bad (
	[
		{
			steps   => [ { name => 'a', job_type => 'shell', details => { run => 'x', confirm => 60 } } ],
			confirm => 60
		},
		qr/step a: "confirm" is only valid for the job, not a step/
	],
	[
		{
			steps => [
				{
					name     => 'a',
					job_type => 'shell',
					details  => { run => 'x', confirm_notify => { pf => 'reload' } }
				}
			],
			confirm => 60
		},
		qr/step a: "confirm_notify" is only valid for the job, not a step/
	],
	[ { steps => [ $steps[0], $steps[2] ] }, qr/step reload: "when" may only be rollback for jobs with "confirm"/ ],
	[
		{ steps => [ $steps[0], { %{ $steps[2] }, on_failure => 'continue' } ], confirm => 60 },
		qr/step reload: "on_failure" is not valid for a rollback step/
	],
	[
		{
			steps => [
				$steps[2],
				{ name => 'after', job_type => 'shell', details => { run => 'x' }, when => 'failed:reload' }
			],
			confirm => 60
		},
		qr/step after: "when" cannot name the rollback step "reload"/
	],
	[ { steps => [ { %{ $steps[0] }, when => 'sometimes' } ] }, qr/"when" must be .*or rollback/ ],
	)
{
	like( $error_of->( sub { $jobs->validate_details( 'multi', $bad->[0] ) } ),
		$bad->[1], 'multi refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ { steps => [ { name => 'a',...}]}])

# ensure jobs, top level, not handed to the steps
my $ensure
	= $jobs->validate_details( 'ensure', { order => ['files'], confirm => 45, confirm_paths => ['/etc/pf.conf'] } );
is( $ensure->{confirm}, 45, 'ensure takes confirm' );
my @ensure_steps = Monitoring::Sneck::DangerNoodle::Jobs::ensure_steps($ensure);
ok( !exists( $ensure_steps[0][2]{confirm} ), 'but does not hand it to its steps' );
like(
	$error_of->(
		sub { $jobs->validate_details( 'ensure', { order => ['files'], confirm_paths => ['/etc/pf.conf'] } ) }
	),
	qr/"confirm_paths" needs "confirm"/,
	'ensure checks them too'
);

# confirm against the run timeout, checked before anything touches the database
like(
	$error_of->( sub { $jobs->plan( job_type => 'shell', job_details => { run => 'true', confirm => 600 } ) } ),
	qr/"confirm" must be less than the run timeout, 600/,
	'confirm at the config run timeout refused'
);
like(
	$error_of->(
		sub {
			$jobs->plan( job_type => 'shell', job_details => { run => 'true', confirm => 90 }, run_timeout => 60 );
		}
	),
	qr/"confirm" must be less than the run timeout, 60/,
	'the job run timeout wins'
);

# steps files with confirm at the top
my $dir = tempdir( CLEANUP => 1 );
write_file(
	"$dir/pf.yaml", <<'EOF'
confirm: 60
confirm_paths: [ /etc/pf.conf ]
confirm_notify:
  pf: reload
steps:
  - name: rules
    job_type: files_deploy
  - name: reload
    job_type: shell
    when: rollback
    details:
      run: pfctl -f /etc/pf.conf
EOF
);
my $loaded = Monitoring::Sneck::DangerNoodle::RepoJobs::load_steps_file("$dir/pf.yaml");
is( $loaded->{confirm}, 60, 'steps file confirm' );
is_deeply( $loaded->{confirm_paths},  ['/etc/pf.conf'],   'steps file confirm_paths' );
is_deeply( $loaded->{confirm_notify}, { pf => 'reload' }, 'steps file confirm_notify' );
is( scalar( @{ $loaded->{steps} } ), 2, 'and the steps' );
ok( $jobs->validate_details( 'multi', $loaded ), 'valid' );
is( Monitoring::Sneck::DangerNoodle::RepoJobs::load_steps_file("$dir/pf.yaml")->{steps}[1]{name}, 'reload',
	'steps unchanged' );
write_file( "$dir/plain.json",
	JSON->new->encode( [ { name => 'a', job_type => 'shell', details => { run => 'x' } } ] ) );
is_deeply( [ sort( keys( %{ Monitoring::Sneck::DangerNoodle::RepoJobs::load_steps_file("$dir/plain.json") } ) ) ],
	['steps'], 'nothing more without them' );

# the CLI options
my $app = Monitoring::Sneck::DangerNoodle::App->new;
my ($job_command) = $app->prepare_command('job');
is_deeply(
	$job_command->job_details(
		{
			run            => 'true',
			confirm        => 60,
			confirm_path   => [ '/etc/pf.conf', '/etc/pf.d/*' ],
			confirm_notify => [ 'pf=reload',    'sshd=restart' ]
		}
	),
	{
		run            => 'true',
		confirm        => 60,
		confirm_paths  => [ '/etc/pf.conf', '/etc/pf.d/*' ],
		confirm_notify => { pf => 'reload', sshd => 'restart' }
	},
	'--confirm, --confirm-path, and --confirm-notify'
);
like(
	$error_of->( sub { $job_command->job_details( { confirm => 60, confirm_notify => ['pf=stop'] } ) } ),
	qr/--confirm-notify "pf=stop" is not in the form SERVICE=restart or SERVICE=reload/,
	'bad --confirm-notify'
);
ok( $job_command->has_job_details( { confirm => 60 } ), 'confirm counts as job details' );
my $from_file = $job_command->job_details( { steps => "$dir/pf.yaml", confirm => 120 } );
is( $from_file->{confirm}, 120, '--confirm wins over the steps file' );
is_deeply( $from_file->{confirm_paths}, ['/etc/pf.conf'], 'the rest of the steps file kept' );

foreach my $command_name (qw(job cron template)) {
	my ($command) = $app->prepare_command($command_name);
	my %spec_names;
	foreach my $spec ( $command->opt_spec ) {
		next if ref($spec) ne 'ARRAY' || !defined( $spec->[0] );
		my $spec_name = $spec->[0];
		$spec_name =~ s/[|=!:].*\z//;
		$spec_names{$spec_name} = 1;
	}
	foreach my $option (qw(confirm confirm-path confirm-notify)) {
		ok( $spec_names{$option}, $command_name . ' takes --' . $option );
	}
} ## end foreach my $command_name (qw(job cron template))

done_testing();
