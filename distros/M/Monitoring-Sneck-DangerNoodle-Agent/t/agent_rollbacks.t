#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Path  qw(make_path);
use File::Slurp qw(read_file write_file);
use System::InvAndConf::Services;
use System::InvAndConf::Services::backends::Linux::systemd;
use Monitoring::Sneck::DangerNoodle::Agent;
use System::Tasks::Confirm;
use System::Tasks::Type::files_deploy;

my $C    = 'System::Tasks::Confirm';
my $root = tempdir( CLEANUP => 1 );
$System::Tasks::Type::files_deploy::ROOT = $root;
make_path("$root/etc");

my $reset = sub {
	write_file( "$root/etc/pf.conf", "pass all\n" );
	return;
};

# a fake systemctl
my $bin = tempdir( CLEANUP => 1 );
write_file( "$bin/systemctl", "#!/bin/sh\necho \"systemctl \$*\"\nexit 0\n" );
chmod( 0755, "$bin/systemctl" );
no warnings qw(redefine once);
local $System::InvAndConf::Steps::PATH       = $bin;
local *System::InvAndConf::Services::backend = sub { return 'System::InvAndConf::Services::backends::Linux::systemd' };
local *System::InvAndConf::Services::facts   = sub {
	return { init => 'systemd', root => 1, services => { pf => { exists => 1, running => 1, masked => 0 } } };
};

# the agent rolls back what a task left behind when it starts again
{
	$reset->();
	my $base = tempdir( CLEANUP => 1 );
	Monitoring::Sneck::DangerNoodle::Agent::save_state(
		"$base/agent.json",
		{
			endpoint   => 'https://dn.example.org',
			slug       => 'www',
			group      => 'web',
			instance   => 'web-01',
			api_key    => 'k' x 32,
			file_paths => ['/etc/pf**'],
		}
	);
	my $agent = Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );
	my $store = $C->new( dir => "$base/rollback", task_id => 9, window => 1, notify => { pf => 'reload' } );
	$store->backup('/etc/pf.conf');
	write_file( "$root/etc/pf.conf", "block all\n" );

	my $reached = 0;
	local *Monitoring::Sneck::DangerNoodle::Agent::reach_endpoint = sub { return $reached };
	my $logged = '';
	{
		local *STDERR;
		open( STDERR, '>', \$logged );
		is( $agent->recover_rollbacks, 1, 'one rolled back' );
	}
	is( read_file("$root/etc/pf.conf"), "pass all\n", 'put back' );
	like( $logged, qr/task 9 rollback: put back \/etc\/pf.conf/, 'logged' );
	like( $logged, qr/systemctl --no-ask-password reload -- pf/, 'and reloaded' );
	is_deeply( [ $C->records("$base/rollback") ], [], 'record removed' );

	# A window still open is confirmed if the endpoint can be reached.
	$store = $C->new( dir => "$base/rollback", task_id => 10, window => 30 );
	$store->backup('/etc/pf.conf');
	$store->start_window;
	write_file( "$root/etc/pf.conf", "block all\n" );
	$reached = 1;
	{
		local *STDERR;
		open( STDERR, '>', \$logged );
		is( $agent->recover_rollbacks, 0, 'none rolled back' );
	}
	is( read_file("$root/etc/pf.conf"), "block all\n", 'change kept' );
	is_deeply( [ $C->records("$base/rollback") ], [], 'record removed' );
}

done_testing;
