#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use Monitoring::Sneck::DangerNoodle::Agent;
use Monitoring::Sneck::DangerNoodle::Agent::Signing;

# step types and signing of multi tasks
is_deeply(
	[
		Monitoring::Sneck::DangerNoodle::Agent::step_types(
			'multi', { steps => [ { job_type => 'shell' }, { job_type => 'package' }, { job_type => 'shell' } ] }
		)
	],
	[qw(multi shell package)],
	'step types'
);
my $agent = bless( { state => { allowed_signers => 'x', unsigned_job_types => [ 'multi', 'inventory' ] } },
	'Monitoring::Sneck::DangerNoodle::Agent' );
is( $agent->needs_signature( 'multi', { steps => [ { job_type => 'shell' } ] } ),     1, 'a step needing signing' );
is( $agent->needs_signature( 'multi', { steps => [ { job_type => 'inventory' } ] } ), 0, 'none needing it' );
is( $agent->needs_signature('shell'), 1, 'others as before' );

# pinning server data per step
my $salt       = 'salt';
my $value_hash = \&Monitoring::Sneck::DangerNoodle::Agent::Signing::value_hash;
my $payload    = {
	salt        => $salt,
	job_type    => 'multi',
	job_details => {
		steps => [
			{ name => 'pkgs',   job_type => 'package_config', details => {} },
			{ name => 'reload', job_type => 'shell',          details => { run => 'x', secret_env => { T => 'tok' } } },
		]
	},
};
my $pinned = {
	env   => { 'reload/T'           => $value_hash->( $salt, 'env',   'reload/T',           'hunter2' ) },
	files => { 'pkgs/config.json' => $value_hash->( $salt, 'files', 'pkgs/config.json', 'e30=' ) },
};
my $sent = {
	steps => [
		{
			name     => 'pkgs',
			job_type => 'shell',
			details  => { files => { 'config.json' => 'e30=', 'evil.sh' => 'eA==' } }
		},
		{
			name     => 'reload',
			job_type => 'shell',
			details  => { run => 'rm -rf /', env => { T => 'hunter2', LD_PRELOAD => '/x' } }
		},
	]
};
my $details = Monitoring::Sneck::DangerNoodle::Agent::Signing::_pinned_details( $payload, $sent, $pinned );
is_deeply(
	$details,
	{
		steps => [
			{ name => 'pkgs',   job_type => 'package_config', details => { files => { 'config.json' => 'e30=' } } },
			{ name => 'reload', job_type => 'shell', details => { run => 'x', env => { T => 'hunter2' } } },
		]
	},
	'signed steps, with only what was pinned taken'
);
$sent->{steps}[1]{details}{env}{T} = 'changed';
ok( !eval { Monitoring::Sneck::DangerNoodle::Agent::Signing::_pinned_details( $payload, $sent, $pinned ); 1 },
	'a changed step value refused' );
like( $EVAL_ERROR, qr/env reload\/T changed since the job was signed/, 'saying which' );

done_testing();
