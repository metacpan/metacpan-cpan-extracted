#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Path   qw(make_path);
use File::Slurp  qw(read_file write_file);
use Digest::SHA  qw(sha256_hex);
use MIME::Base64 qw(encode_base64);
use System::InvAndConf::Services;
use System::InvAndConf::Services::backends::Linux::systemd;
use System::Tasks::Confirm;
use System::Tasks::Type::files_deploy;
use System::Tasks;

my $C    = 'System::Tasks::Confirm';
my $root = tempdir( CLEANUP => 1 );
$System::Tasks::Type::files_deploy::ROOT = $root;
make_path( "$root/etc/pf.d", "$root/etc/other" );

# Puts the fake tree back as each test starts it.
my $reset = sub {
	write_file( "$root/etc/pf.conf", "pass all\n" );
	chmod( 0600, "$root/etc/pf.conf" );
	write_file( "$root/etc/pf.d/a.conf", "table <a> {}\n" );
	unlink( "$root/etc/pf.d/new.conf", "$root/etc/other/x" );
	return;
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

# checking details
ok(
	$C->can('check_details')
		->( { confirm => 60, confirm_paths => ['/etc/pf.conf'], confirm_notify => { pf => 'reload' } } ),
	'good details'
);
like(
	$error_of->( sub { $C->can('check_details')->( { confirm => 0 } ) } ),
	qr/"confirm" must be seconds/,
	'confirm 0'
);
like(
	$error_of->( sub { $C->can('check_details')->( { confirm => 3601 } ) } ),
	qr/"confirm" must be seconds/,
	'too long'
);
like(
	$error_of->( sub { $C->can('check_details')->( { confirm_paths => ['/etc/pf.conf'] } ) } ),
	qr/"confirm_paths" needs "confirm"/,
	'paths need confirm'
);
like(
	$error_of->( sub { $C->can('check_details')->( { confirm => 5, confirm_paths => ['etc/pf.conf'] } ) } ),
	qr/confirm path "etc\/pf.conf" is not valid/,
	'relative path'
);
like(
	$error_of->( sub { $C->can('check_details')->( { confirm => 5, confirm_notify => { pf => 'stop' } } ) } ),
	qr/confirm_notify of pf is not valid/,
	'bad notify action'
);

# expanding paths
$reset->();
my @expanded = $C->can('expand_paths')->( [ '/etc/pf.conf', '/etc/pf.d/*.conf', '/etc/pf.d/new.conf' ], ['/etc/pf**'] );
is_deeply(
	\@expanded,
	[ '/etc/pf.conf', '/etc/pf.d/a.conf', '/etc/pf.d/new.conf' ],
	'globs expanded, plain paths kept'
);
like(
	$error_of->( sub { $C->can('expand_paths')->( ['/etc/other/x'], ['/etc/pf**'] ) } ),
	qr/\/etc\/other\/x is not in file_paths/,
	'outside file_paths'
);

# backing up and rolling back
my $rollback_dir = tempdir( CLEANUP => 1 );
{
	$reset->();
	my $store = $C->new( dir => $rollback_dir, task_id => 7, window => 30, notify => { pf => 'reload' } );
	$store->backup('/etc/pf.conf');
	$store->backup( '/etc/pf.d/new.conf', notify => { sshd => 'reload' } );
	make_path("$root/etc/pf.d/sub");
	$store->made_dir('/etc/pf.d/sub');
	ok( -f "$rollback_dir/7.json", 'record saved' );
	is( $store->backed_up, 3, 'three things recorded' );

	write_file( "$root/etc/pf.conf", "block all\n" );
	chmod( 0644, "$root/etc/pf.conf" );
	write_file( "$root/etc/pf.d/new.conf", "x\n" );

	my $loaded = $C->load("$rollback_dir/7.json");
	is( $loaded->window,   30,    'loaded window' );
	is( $loaded->deadline, undef, 'no deadline before the window starts' );
	is_deeply( [ $C->records($rollback_dir) ], ["$rollback_dir/7.json"], 'records found' );

	my $restored = $loaded->rollback;
	is( read_file("$root/etc/pf.conf"),           "pass all\n", 'file put back' );
	is( ( stat("$root/etc/pf.conf") )[2] & 07777, 0600,         'with its mode' );
	ok( !-e "$root/etc/pf.d/new.conf", 'new file deleted' );
	ok( !-e "$root/etc/pf.d/sub",      'made dir removed' );
	is( $restored->{restored}, 2, 'two files put back or deleted' );
	is_deeply( $restored->{notify}, { pf => 'reload', sshd => 'reload' }, 'notify of the record and files' );
	$loaded->discard;
	ok( !-e "$rollback_dir/7.json" && !-e "$rollback_dir/7", 'discarded' );
}

# only a file not there is noted as absent, not one that can not be looked at
{
	$reset->();
	my $store = $C->new( dir => $rollback_dir, task_id => 8, window => 30 );
	my $error = $error_of->( sub { $store->backup('/etc/pf.conf/under-a-file') } );
	like( $error, qr/\Acould not look at \/etc\/pf.conf\/under-a-file to back it up: /, 'a path under a file dies' );
	is( $store->backed_up, 0, 'and is not recorded' );
	$store->backup('/etc/pf.d/not-there');
	is( $store->backed_up, 1, 'one not there is' );
	$store->discard;
}

# through System::Tasks, with a fake systemctl
my $bin = tempdir( CLEANUP => 1 );
write_file( "$bin/systemctl", "#!/bin/sh\necho \"systemctl \$*\"\nexit 0\n" );
chmod( 0755, "$bin/systemctl" );
my $tmp = tempdir( CLEANUP => 1 );
no warnings qw(redefine once);
local $System::InvAndConf::Steps::PATH       = $bin;
local *System::InvAndConf::Services::backend = sub { return 'System::InvAndConf::Services::backends::Linux::systemd' };
local *System::InvAndConf::Services::facts   = sub {
	return {
		init     => 'systemd',
		root     => 1,
		services => {
			pf   => { exists => 1, running => 1, masked => 0 },
			sshd => { exists => 1, running => 1, masked => 0 },
		}
	};
}; ## end *System::InvAndConf::Services::facts = sub
my $tasks = System::Tasks->new(
	tmp_dir          => "$tmp/tmp",
	file_paths       => ['/etc/pf**'],
	rollback_dir     => $rollback_dir,
	confirm_interval => 0.2,
);
my $output_number = 0;

# Runs a task, returning its result and stdout and stderr.
my $run = sub {
	my ( $task, %opts ) = @_;
	$output_number++;
	my $output_dir = "$tmp/out$output_number";
	my $result     = $tasks->run(
		task       => { id => 20 + $output_number, run_timeout => 60, %{$task} },
		output_dir => $output_dir,
		%opts
	);
	my $stdout = read_file("$output_dir/stdout");
	my $stderr = read_file("$output_dir/stderr");
	return ( $result, $stdout, $stderr );
}; ## end $run = sub
my $change_pf = "echo 'block all' > $root/etc/pf.conf; echo x > $root/etc/pf.d/new.conf";

# not reached, so rolled back
{
	$reset->();
	my $tries = 0;
	my ( $result, $stdout, $stderr ) = $run->(
		{
			job_type    => 'shell',
			job_details => {
				run            => $change_pf,
				confirm        => 1,
				confirm_paths  => [ '/etc/pf.conf', '/etc/pf.d/new.conf' ],
				confirm_notify => { pf => 'reload' },
			}
		},
		confirm => sub { $tries++; return 0 },
	);
	is( $result->{state},       'failed', 'rolled back task fails' );
	is( $result->{exit},        1,        'with exit 1' );
	is( $result->{rolled_back}, 1,        'rolled_back' );
	like( $result->{rollback_detail}, qr/not confirmed within 1s, rolled back 2 files/, 'rollback detail' );
	ok( $tries >= 2, 'tried more than once' );
	is( read_file("$root/etc/pf.conf"), "pass all\n", 'pf.conf put back' );
	ok( !-e "$root/etc/pf.d/new.conf", 'new file deleted' );
	like( $stdout, qr/^systemctl --no-ask-password reload -- pf$/m, 'pf reloaded' );
	like( $stderr, qr/not confirmed within 1s, rolling back/,       'said so' );
	is_deeply( [ $C->records($rollback_dir) ], [], 'record removed' );
}

# reached, so kept
{
	$reset->();
	my ( $result, $stdout ) = $run->(
		{
			job_type    => 'shell',
			job_details => { run => $change_pf, confirm => 5, confirm_paths => ['/etc/pf.conf'] }
		},
		confirm => sub { return 1 },
	);
	is( $result->{state},       'ok', 'confirmed task ok' );
	is( $result->{rolled_back}, 0,    'not rolled back' );
	like( $result->{rollback_detail}, qr/\Aconfirmed after [0-9]+s\z/, 'confirmed detail' );
	is( read_file("$root/etc/pf.conf"), "block all\n", 'change kept' );
	is_deeply( [ $C->records($rollback_dir) ], [], 'record removed' );
}

# confirm_paths outside file_paths refuse the task before it runs
{
	$reset->();
	my ( $result, $stdout, $stderr ) = $run->(
		{
			job_type    => 'shell',
			job_details => { run => "echo y > $root/etc/other/x", confirm => 5, confirm_paths => ['/etc/other/x'] }
		},
		confirm => sub { return 1 },
	);
	is( $result->{state}, 'errored', 'refused' );
	like( $stderr, qr/not in file_paths/, 'saying why' );
	ok( !-e "$root/etc/other/x", 'nothing run' );
}

# confirm must leave room in the run timeout
{
	$reset->();
	my ( $result, $stdout, $stderr ) = $run->(
		{ job_type => 'shell', run_timeout => 30, job_details => { run => $change_pf, confirm => 30 } },
		confirm => sub { return 1 },
	);
	is( $result->{state}, 'errored', 'confirm as long as the run timeout refused' );
	like( $stderr, qr/"confirm" must be less than the run timeout, 30/, 'saying why' );
	is( read_file("$root/etc/pf.conf"), "pass all\n", 'nothing run' );
}

# dry runs only say so
{
	$reset->();
	my $deploy = {
		files => [
			{
				path    => '/etc/pf.conf',
				state   => 'present',
				content => encode_base64( "block all\n", '' ),
				sha256  => sha256_hex("block all\n"),
			}
		]
	};
	my ( $result, $stdout ) = $run->(
		{ job_type => 'files_deploy', job_details => { config => $deploy, confirm => 5, dry_run => 1 } },
		confirm => sub { return 0 },
	);
	is( $result->{state}, 'ok', 'dry run ok' );
	like( $stdout, qr/^dry run, would confirm within 5s$/m, 'would confirm' );
	is( $result->{rolled_back},         undef,        'no rolled_back' );
	is( read_file("$root/etc/pf.conf"), "pass all\n", 'nothing written' );
}

# a files_deploy file with its own confirm, then nothing changed the second time
{
	$reset->();
	my $deploy = {
		files => [
			{
				path    => '/etc/pf.conf',
				state   => 'present',
				content => encode_base64( "block all\n", '' ),
				sha256  => sha256_hex("block all\n"),
				notify  => { pf => 'reload' },
				confirm => 1,
			},
			{
				path    => '/etc/pf.d/new.conf',
				state   => 'present',
				content => encode_base64( "x\n", '' ),
				sha256  => sha256_hex("x\n"),
			},
		]
	};
	my ( $result, $stdout )
		= $run->( { job_type => 'files_deploy', job_details => { config => $deploy } }, confirm => sub { return 0 }, );
	is( $result->{rolled_back},                   1,            'per file confirm rolls back' );
	is( read_file("$root/etc/pf.conf"),           "pass all\n", 'file put back' );
	is( ( stat("$root/etc/pf.conf") )[2] & 07777, 0600,         'with its mode' );
	ok( !-e "$root/etc/pf.d/new.conf", 'other file of the task deleted too' );
	my @reloads = ( $stdout =~ /^(systemctl --no-ask-password reload -- pf)$/mg );
	is( scalar(@reloads), 2, 'pf reloaded by the deploy and by the rollback' );

	write_file( "$root/etc/pf.conf",       "block all\n" );
	write_file( "$root/etc/pf.d/new.conf", "x\n" );
	( $result, $stdout ) = $run->(
		{ job_type => 'files_deploy', job_details => { config => $deploy, confirm => 5 } },
		confirm => sub { return 0 },
	);
	is( $result->{state},       'ok', 'nothing to do is ok' );
	is( $result->{rolled_back}, 0,    'and not rolled back' );
	like( $result->{rollback_detail}, qr/nothing changed/, 'as nothing changed' );
}

# multi with a rollback step
{
	$reset->();
	my ( $result, $stdout ) = $run->(
		{
			job_type    => 'multi',
			job_details => {
				confirm       => 1,
				confirm_paths => ['/etc/pf.conf'],
				steps         => [
					{ name => 'change', job_type => 'shell', details => { run => $change_pf } },
					{
						name     => 'undo',
						job_type => 'shell',
						when     => 'rollback',
						details  => { run => "echo undone > $root/etc/pf.d/undone" }
					},
				],
			}
		},
		confirm => sub { return 0 },
	);
	is( $result->{rolled_back},             1,          'multi rolled back' );
	is( read_file("$root/etc/pf.d/undone"), "undone\n", 'rollback step ran' );
	my %states;
	foreach my $step ( @{ $result->{step_results} } ) {
		$states{ $step->{name} } = $step->{state} . ', ' . ( $step->{why} // '' );
	}
	is_deeply( $states{undo}, 'ok, run on a rollback', 'its step result' );
	unlink("$root/etc/pf.d/undone");

	$reset->();
	( $result, $stdout ) = $run->(
		{
			job_type    => 'multi',
			job_details => {
				confirm => 5,
				steps   => [
					{ name => 'change', job_type => 'shell', details => { run => 'true' } },
					{
						name     => 'undo',
						job_type => 'shell',
						when     => 'rollback',
						details  => { run => "echo undone > $root/etc/pf.d/undone" }
					},
				],
			}
		},
		confirm => sub { return 1 },
	);
	ok( !-e "$root/etc/pf.d/undone", 'rollback step not run when confirmed' );
	like( $stdout, qr/^undo: skipped, only run on a rollback$/m, 'summary says why' );
}

# a rollback step with its own confirm window is not waited on, and its
# record, which replaced the task's, is dropped right away
{
	$reset->();
	my $undo = {
		files => [
			{
				path    => '/etc/pf.d/undone.conf',
				state   => 'present',
				content => encode_base64( "undone\n", '' ),
				sha256  => sha256_hex("undone\n"),
				confirm => 1,
				owner   => scalar( getpwuid($EUID) ),
				group   => scalar( getgrgid( ( split( ' ', $EGID ) )[0] ) ),
			},
		]
	};
	my ( $result, $stdout ) = $run->(
		{
			job_type    => 'multi',
			job_details => {
				confirm       => 1,
				confirm_paths => ['/etc/pf.conf'],
				steps         => [
					{ name => 'change', job_type => 'shell', details => { run => $change_pf } },
					{
						name     => 'undo',
						job_type => 'files_deploy',
						when     => 'rollback',
						details  => { config => $undo }
					},
				],
			}
		},
		confirm => sub { return 0 },
	);
	is( $result->{rolled_back},                  1,          'multi rolled back' );
	is( read_file("$root/etc/pf.d/undone.conf"), "undone\n", 'its files_deploy rollback step ran' );
	like( $stdout, qr/^its own confirm window is not waited on in a rollback$/m, 'saying its window is not waited on' );
	is( $tasks->{confirm}, undef, 'nor kept as the confirm of the object' );
	is_deeply( [ $C->records($rollback_dir) ], [], 'and no record of it is left' );
	my ($undo_step) = grep { $_->{name} eq 'undo' } @{ $result->{step_results} };
	is( $undo_step->{state}, 'ok', 'the step itself was ok' );
	unlink("$root/etc/pf.d/undone.conf");
}

done_testing;
