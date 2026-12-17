#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use System::Tasks::Type::ensure;
use System::Tasks;

my $E = 'System::Tasks::Type::ensure';

# steps
is_deeply(
	$E->can('order')->( {} ),
	[qw(repos kernel zfs mounts packages locale users files services logging shares dhcp_server time boot bmc)],
	'default order'
);
is_deeply( [ $E->can('types')->( { order => [ 'users', 'packages', 'bogus' ] } ) ],
	[ 'user_config', 'package_config' ], 'types' );

my $steps = $E->can('steps')->(
	{
		order   => [ 'packages', 'users', 'services', 'kernel' ],
		dry_run => 1,
		configs => {
			packages => { state => { tmux => 'present' }, allow_remove => 1, update_db => 1 },
			users    => { users => { deploy => {} },        allow_remove => 1 },
			services => { state => { nginx  => 'started' }, on_change    => 'reload' },
		},
	}
);
is_deeply(
	$steps,
	[
		{
			name     => 'packages',
			job_type => 'package_config',
			details  => {
				dry_run => 1,
				config  => { state => { tmux => 'present' }, allow_remove => 1, update_db => 1 }
			}
		},
		{
			name     => 'users',
			job_type => 'user_config',
			details  => { dry_run => 1, config => { users => { deploy => {} }, allow_remove => 1 } }
		},
		{
			name     => 'services',
			job_type => 'service_config',
			details  => { dry_run => 1, config => { state => { nginx => 'started' }, on_change => 'reload' } }
		},
		{ name => 'kernel', job_type => 'kernel_config', details => {}, skip => 'no kernel given' },
	],
	'a step per var, each with its own config, those not given skipped'
);

# through System::Tasks
my @ran;
{
	no warnings qw(redefine once);
	foreach my $type (qw(package_config service_config user_config kernel_config repo_config files_deploy)) {
		no strict 'refs';
		require( 'System/Tasks/Type/' . $type . '.pm' ) if $type ne 'kernel_config';
		my $module = 'System::Tasks::Type::' . $type;
		$module = 'System::Tasks::UnitConfig' if $type eq 'kernel_config';
		*{ $module . '::run' } = sub {
			my ( $class, $tasks, $task ) = @_;
			push( @ran, [ $task->{job_type}, $task->{job_details} ] );
			$tasks->note_change if $task->{job_type} eq 'package_config';
			my $state = 'ok';
			$state = 'failed' if $task->{job_type} eq 'user_config';
			return { state => $state, exit => 1, start_time => time, end_time => time };
		};
	} ## end foreach my $type (qw(package_config service_config user_config kernel_config repo_config files_deploy))
}
my $dir    = tempdir( CLEANUP => 1 );
my $tasks  = System::Tasks->new( tmp_dir => "$dir/tmp" );
my $result = $tasks->run(
	task => {
		id          => 1,
		job_type    => 'ensure',
		job_details => {
			order      => [ 'repos', 'packages', 'users', 'services' ],
			on_failure => 'continue',
			configs    => { packages => {}, users => {}, services => {} },
		},
		run_timeout => 60,
	},
	output_dir => "$dir/out",
);
is_deeply( [ map { $_->[0] } @ran ], [qw(package_config user_config service_config)], 'in order, only those given' );
is_deeply(
	[ map { $_->{name} . ':' . $_->{state} } @{ $result->{step_results} } ],
	[ 'repos:skipped', 'packages:ok', 'users:failed', 'services:ok' ],
	'step results'
);
is( $result->{step_results}[0]{why}, 'no repos given', 'saying why skipped' );
is( $result->{state},                'failed',         'continue still fails' );
is( $result->{changed},              1,                'changed' );

@ran    = ();
$result = $tasks->run(
	task => {
		id          => 2,
		job_type    => 'ensure',
		job_details => { order => [ 'users', 'services' ], configs => { users => {}, services => {} } },
		run_timeout => 60,
	},
	output_dir => "$dir/out2",
);
is_deeply( [ map { $_->[0] } @ran ], ['user_config'], 'stop by default' );
is( $result->{step_results}[1]{state}, 'not_run', 'the rest not run' );

done_testing();
