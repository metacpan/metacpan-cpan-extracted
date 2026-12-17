#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Slurp  qw(write_file);
use JSON         ();
use MIME::Base64 qw(decode_base64 encode_base64);
use Monitoring::Sneck::DangerNoodle::CMDB;
use Monitoring::Sneck::DangerNoodle::Daemon;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::RepoJobs;
use Monitoring::Sneck::DangerNoodle::Secrets;
use Monitoring::Sneck::DangerNoodle::Signing;
use Monitoring::Sneck::DangerNoodle::Templates;
use Monitoring::Sneck::DangerNoodle::App::Command::job;

my $J = 'Monitoring::Sneck::DangerNoodle::Jobs';
my $jobs
	= $J->new( schema => {}, config => { required_signatures => 1, unsigned_job_types => [ 'multi', 'package' ] } );

my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

# validating
my $steps = [
	{ name => 'nginx', job_type => 'package', details => { action => 'install', packages => ['nginx'] } },
	{
		name         => 'reload',
		job_type     => 'shell',
		details      => { run => 'service nginx reload', secret_env => { TOKEN => 'api_token' } },
		when         => 'changed:nginx',
		on_failure   => 'continue',
		timeout      => '60',
		changed_exit => 2,
	},
];
my $clean = $jobs->validate_details( 'multi', { steps => $steps, on_failure => 'ignore', dry_run => 1 } );
is( $clean->{on_failure},        'ignore',     'on_failure kept' );
is( $clean->{dry_run},           JSON::true(), 'dry_run a bool' );
is( $clean->{steps}[1]{timeout}, 60,           'timeout a number' );
is_deeply( $clean->{steps}[0]{details}, { action => 'install', packages => ['nginx'] }, 'step details cleaned' );
is( $clean->{steps}[1]{when}, 'changed:nginx', 'when kept' );

foreach my $bad (
	[ {},                                         qr/"steps" must be a array/ ],
	[ { steps => [] },                            qr/"steps" must be a array/ ],
	[ { steps => $steps, colour => 1 },           qr/"colour" is not valid for multi jobs/ ],
	[ { steps => $steps, on_failure => 'panic' }, qr/"on_failure" must be stop, continue, or ignore/ ],
	[ { steps => [ { job_type => 'shell', details => { run => 'x' } } ] }, qr/step 1 needs a name/ ],
	[ { steps => [ { name => 'a/b', job_type => 'shell' } ] },             qr/step 1 needs a name/ ],
	[ { steps => [ $steps->[0], $steps->[0] ] },                      qr/step name "nginx" is used more than once/ ],
	[ { steps => [ { name => 'x', job_type => 'multi' } ] },          qr/step x: "job_type" must be one of/ ],
	[ { steps => [ { name => 'x', job_type => 'keyring_update' } ] }, qr/step x: "job_type" must be one of/ ],
	[ { steps => [ { name => 'x', job_type => 'inventory' } ] },      qr/step x: "job_type" must be one of/ ],
	[ { steps => [ { name => 'x', job_type => 'reboot' } ] },         qr/step x: "job_type" must be one of/ ],
	[ { steps => [ { name => 'x', job_type => 'shell', details => {} } ] }, qr/step x: "run" is required/ ],
	[
		{ steps => [ { name => 'x', job_type => 'shell', details => { run => 'x' }, when => 'changed:y' } ] },
		qr/must name a earlier step/
	],
	[
		{ steps => [ { name => 'x', job_type => 'shell', details => { run => 'x' }, when => 'maybe:y' } ] },
		qr/"when" must be changed:STEP/
	],
	[
		{ steps => [ { name => 'x', job_type => 'shell', details => { run => 'x' }, timeout => 0 } ] },
		qr/"timeout" must be a whole number/
	],
	[
		{ steps => [ { name => 'x', job_type => 'package_upgrade', changed_exit => 2 } ] },
		qr/"changed_exit" is only for shell/
	],
	[
		{ steps => [ { name => 'x', job_type => 'shell', details => { run => 'x' }, changed_exit => 0 } ] },
		qr/"changed_exit" must be a exit from 1 to 255/
	],
	[
		{ steps => [ { name => 'x', job_type => 'shell', details => { run => 'x' }, retry => 1 } ] },
		qr/step x: "retry" is not valid for a step/
	],
	[ { steps => [ map { { name => 's' . $_, job_type => 'package_upgrade' } } 1 .. 51 ] }, qr/at most 50 steps/ ],
	)
{
	like( $error_of->( sub { $jobs->validate_details( 'multi', $bad->[0] ) } ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ {}, qr/"steps" must be a array/...])

# permissions and signing
is_deeply(
	[ Monitoring::Sneck::DangerNoodle::Jobs::job_permissions( 'multi', $clean ) ],
	[ 'job.create.multi', 'job.create.package.install', 'job.create.shell' ],
	'union of the steps\' permissions'
);
is_deeply( [ Monitoring::Sneck::DangerNoodle::Jobs::job_permissions( 'shell', { run => 'x' } ) ],
	['job.create.shell'], 'others as before' );
is_deeply( [ Monitoring::Sneck::DangerNoodle::Jobs::step_types( 'multi', $clean ) ],
	[qw(multi package shell)], 'step types' );
is( $jobs->signatures_required( 'multi', $clean ),                              1, 'signed if a step type needs it' );
is( $jobs->signatures_required( 'multi', { steps => [ $clean->{steps}[0] ] } ), 0, 'not if none do' );
is( $jobs->signatures_required('package'), 0, 'others as before' );

# secrets
is_deeply( [ Monitoring::Sneck::DangerNoodle::Secrets::secret_names($clean) ], ['api_token'], 'step secret names' );
{
	no warnings qw(redefine once);
	local *Monitoring::Sneck::DangerNoodle::Secrets::check_use = sub { return };
	local *Monitoring::Sneck::DangerNoodle::Secrets::_key      = sub { return 'k' };
	local *Monitoring::Sneck::DangerNoodle::Secrets::_decrypt  = sub { return 'hunter2' };
	local *Monitoring::Sneck::DangerNoodle::Secrets::find      = sub {
		return bless( { id => 1 }, 'Stub::Secret' );
	};
	{

		package Stub::Secret;
		sub id           { return 1 }
		sub secret_value { return bless( {}, 'Stub::Value' ) }

		package Stub::Value;
		sub value { return 'x' }
	}
	my $secrets  = bless( {}, 'Monitoring::Sneck::DangerNoodle::Secrets' );
	my $resolved = $secrets->resolve( $clean, {} );
	is( $resolved->{steps}[1]{details}{env}{TOKEN}, 'hunter2', 'step secrets resolved' );
	ok( !exists( $resolved->{steps}[1]{details}{secret_env} ), 'and taken out' );
	is_deeply(
		$secrets->values_for($clean),
		{ env => { 'reload/TOKEN' => 'hunter2' }, files => {} },
		'values named STEP/NAME'
	);
}

# server data hashes, per step
my $delivered = {
	%{$clean},
	steps => [
		{
			%{ $clean->{steps}[0] },
			details => { %{ $clean->{steps}[0]{details} }, files => { 'packages.json' => 'e30=' } }
		},
		{ %{ $clean->{steps}[1] }, details => { run => 'service nginx reload', env => { TOKEN => 'hunter2' } } },
	]
};
my $hashes = Monitoring::Sneck::DangerNoodle::Signing::server_data_hashes( 'salt', $clean, $delivered );
is_deeply(
	$hashes,
	{
		env => {
			'reload/TOKEN' =>
				Monitoring::Sneck::DangerNoodle::Signing::value_hash( 'salt', 'env', 'reload/TOKEN', 'hunter2' )
		},
		files => {
			'nginx/packages.json' =>
				Monitoring::Sneck::DangerNoodle::Signing::value_hash( 'salt', 'files', 'nginx/packages.json', 'e30=' )
		},
	},
	'hashes named STEP/NAME'
);

# CMDB
{

	package Stub::MultiSystem;
	sub new        { my ( $class, %values ) = @_; return bless {%values}, $class }
	sub name       { return $_[0]{name} }
	sub vars       { return $_[0]{vars} }
	sub get_column { return '{"x":1}' }
}
{
	no warnings qw(redefine once);
	local *Monitoring::Sneck::DangerNoodle::CMDB::system_for = sub {
		return Stub::MultiSystem->new(
			name => 'foo:web0',
			vars => { repos => { repos => { epel => { state => 'disabled' } } }, x => 1 }
		);
	};
	my $cmdb   = Monitoring::Sneck::DangerNoodle::CMDB->new( schema => {}, config => {}, jobs => {} );
	my $values = {
		job_type    => 'multi',
		cmdb_files  => { json => 'vars.json' },
		cmdb_env    => 1,
		job_details => {
			steps => [
				{ name => 'repos', job_type => 'repo_config',     details => {} },
				{ name => 'run',   job_type => 'script',          details => { script => "#!/bin/sh\n" } },
				{ name => 'up',    job_type => 'package_upgrade', details => {} },
			]
		},
	};
	ok(
		$cmdb->uses_cmdb( { job_type => 'multi', job_details => { steps => [ { job_type => 'repo_config' } ] } } ),
		'multi with a CMDB step uses it'
	);
	ok( !$cmdb->uses_cmdb( { job_type => 'multi', job_details => { steps => [ { job_type => 'shell' } ] } } ),
		'without one does not' );
	my $got = $cmdb->deliver( $values, $values->{job_details}, 1 );
	ok( defined( $got->{steps}[0]{details}{files}{'config.json'} ), 'repo_config step gets config.json' );
	ok( !exists( $got->{steps}[0]{details}{files}{'vars.json'} ),   'but not cmdb_files' );
	is( decode_base64( $got->{steps}[1]{details}{files}{'vars.json'} ), '{"x":1}', 'script step gets cmdb_files' );
	is( $got->{steps}[1]{details}{env}{CMDB_x},                         1,         'and cmdb_env' );
	is_deeply( $got->{steps}[2]{details}, {}, 'package_upgrade step gets nothing' );
	ok( !exists( $values->{job_details}{steps}[0]{details}{files} ), 'what was given is not changed' );

	my ( $files, $env ) = Monitoring::Sneck::DangerNoodle::Daemon::_step_cmdb_data( $values->{job_details}, $got );
	is_deeply(
		[ sort( keys( %{$files} ) ) ],
		[ 'repos/config.json', 'run/vars.json' ],
		'job.cmdb names files STEP/NAME'
	);
	is_deeply( [ keys( %{$env} ) ], ['run/CMDB_x'], 'and env' );
}

# CMDB values for multi
ok(
	!eval {
		Monitoring::Sneck::DangerNoodle::Jobs::_check_cmdb( 'multi', { cmdb_files => { json => 'v.json' } },
			$clean );
		1;
	},
	'cmdb_files needs a ansible or script step'
);
ok( eval { Monitoring::Sneck::DangerNoodle::Jobs::_check_cmdb( 'multi', { cmdb_env => 1 }, $clean ); 1 },
	'cmdb_env with a shell step' );

# step results
my $results = Monitoring::Sneck::DangerNoodle::Jobs::clean_step_results(
	JSON->new->encode(
		[
			{
				name       => 'nginx',
				job_type   => 'package',
				state      => 'ok',
				exit       => 0,
				changed    => JSON::true(),
				start_time => 10,
				end_time   => 12
			},
			{
				name     => 'reload',
				job_type => 'shell',
				state    => 'skipped',
				why      => 'nginx did not change',
				extra    => 'dropped'
			},
		]
	)
);
is( $results->[0]{changed}, JSON::true(),  'changed' );
is( $results->[1]{changed}, JSON::false(), 'not changed' );
ok( !exists( $results->[1]{extra} ), 'unknown keys dropped' );
like(
	$error_of->( sub { Monitoring::Sneck::DangerNoodle::Jobs::clean_step_results('{') } ),
	qr/not valid JSON/,
	'bad JSON'
);
like(
	$error_of->(
		sub {
			Monitoring::Sneck::DangerNoodle::Jobs::clean_step_results(
				'[{"name":"a","job_type":"shell","state":"fine"}]');
		}
	),
	qr/state must be one of/,
	'bad state'
);

# templates
like(
	$error_of->(
		sub {
			Monitoring::Sneck::DangerNoodle::Templates::signing_payload(
				name   => 'x',
				values => {
					job_type    => 'multi',
					job_details => { steps => [ { name => 'pkgs', job_type => 'package_config' } ] }
				},
				not_after => time + 3600,
			);
		}
	),
	qr/step pkgs: package_config templates hand out/,
	'templates can not sign a multi job with a CMDB step'
);
my $payload = {
	job_type    => 'multi',
	job_details => { steps => [ { name => 'a', job_type => 'package_upgrade', details => {} } ] }
};
is(
	Monitoring::Sneck::DangerNoodle::Templates::signature_covers(
		payload  => $payload,
		job_type => 'multi',
		details  => { %{ $payload->{job_details} }, dry_run => JSON::true() },
		matched  => [],
	),
	undef,
	'a multi dry run is covered'
);

# steps files
my $dir = tempdir( CLEANUP => 1 );
write_file( "$dir/backup.sh", "#!/bin/sh\necho backup\n" );
write_file( "$dir/notes.txt", "hi\n" );
write_file(
	"$dir/steps.yaml", <<'EOF'
steps:
  - name: backup
    job_type: script
    script_file: backup.sh
    files: [ notes.txt ]
  - name: upgrade
    job_type: package
    when: "changed:backup"
    details:
      action: refresh
      update_db: true
EOF
);
my $loaded = Monitoring::Sneck::DangerNoodle::RepoJobs::load_steps_file("$dir/steps.yaml")->{steps};
is( $loaded->[0]{details}{script},                              "#!/bin/sh\necho backup\n", 'script_file read' );
is( decode_base64( $loaded->[0]{details}{files}{'notes.txt'} ), "hi\n",                     'files read' );
ok( !exists( $loaded->[0]{script_file} ), 'file keys taken out of the step' );
is( $loaded->[1]{details}{update_db}, JSON::true(), 'YAML flags made booleans' );
ok( $jobs->validate_details( 'multi', { steps => $loaded } ), 'and valid' );
write_file( "$dir/steps.json",
	JSON->new->encode( [ { name => 'a', job_type => 'shell', details => { run => 'x' } } ] ) );
is( Monitoring::Sneck::DangerNoodle::RepoJobs::load_steps_file("$dir/steps.json")->{steps}[0]{name}, 'a', 'JSON array' );
write_file( "$dir/flags.json",
	JSON->new->encode( [ { name => 'a', job_type => 'package', details => { update_db => JSON::false() } } ] ) );
is( Monitoring::Sneck::DangerNoodle::RepoJobs::load_steps_file("$dir/flags.json")->{steps}[0]{details}{update_db},
	JSON::false(), 'JSON flags taken as booleans' );
write_file( "$dir/bad.yaml", "steps:\n  - name: a\n    script_file: ../x\n" );
like(
	$error_of->( sub { Monitoring::Sneck::DangerNoodle::RepoJobs::load_steps_file("$dir/bad.yaml") } ),
	qr/step a: .*not a plain name/,
	'bad file name'
);
like(
	$error_of->( sub { Monitoring::Sneck::DangerNoodle::RepoJobs::load_steps_file("$dir/notes.txt") } ),
	qr/not valid YAML, the top level is not a mapping/,
	'not steps'
);
write_file( "$dir/no-steps.yaml", "confirm: 60\n" );
like(
	$error_of->( sub { Monitoring::Sneck::DangerNoodle::RepoJobs::load_steps_file("$dir/no-steps.yaml") } ),
	qr/no-steps.yaml needs steps/,
	'a mapping without steps'
);

# reviewing before signing
my $mismatch_payload = {
	job_type    => 'multi',
	salt        => 'salt',
	job_details => {
		steps => [
			{ name => 'users', job_type => 'user_config', details => {} },
			{ name => 'run',   job_type => 'shell',       details => { run => 'x', secret_env => { T => 'tok' } } },
		]
	},
	server_data => {
		'a:b:c' => {
			files => {
				'users/users.json' =>
					Monitoring::Sneck::DangerNoodle::Signing::value_hash( 'salt', 'files', 'users/users.json', 'e30=' ),
				'users/user_passwords.json' => 'whatever',
			},
			env => { 'run/T' => 'whatever' },
		}
	},
};
is_deeply(
	[
		Monitoring::Sneck::DangerNoodle::App::Command::job::_cmdb_mismatches(
			$mismatch_payload, [ { full_name => 'a:b:c', files => { 'users/users.json' => 'e30=' }, env => {} } ]
		)
	],
	[],
	'step configs checked, step secrets skipped'
);

done_testing;
