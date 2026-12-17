#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Slurp  qw(read_file);
use MIME::Base64 qw(encode_base64);
use System::Tasks::UnitConfig;
use System::InvAndConf::Kernel::Config;
use System::Tasks;

my $U = 'System::Tasks::UnitConfig';
my $C = {
	plan   => sub { return $U->can('plan')->( unit => 'kernel', @_ ) },
	report => $U->can('report'),
};

my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

is( $C->{plan}->( details => {} )->{missing}, 1, 'no config' );
like( $error_of->( sub { $C->{plan}->( details => { config => [] } ) } ), qr/config is not a hash/, 'bad JSON' );
# what the library's own check says, so its wording can change
my $bad_kernel = { modules => { x => 'gone' } };
is( $error_of->( sub { $C->{plan}->( details => { config => $bad_kernel } ) } ),
	'config is not valid, ' . join( ', ', System::InvAndConf::Kernel::Config->check_config($bad_kernel) ) . "\n",
	'bad config' );

my $facts = {
	os     => 'linux',
	root   => 1,
	sysctl => {
		values    => { 'vm.swappiness' => '60', 'net.ipv4.ip_forward' => '0' },
		writable  => { 'vm.swappiness' => 1,    'net.ipv4.ip_forward' => 1 },
		tunable   => {},
		conf_path => '/etc/sysctl.d/zz-dangernoodle.conf',
		conf      => undef,
		persisted => {},
	},
	modules => {
		loaded         => { dccp => { refs => 0 } },
		builtin        => {},
		in_use         => {},
		persist_path   => '/etc/modules-load.d/dangernoodle.conf',
		persist        => undef,
		persisted      => {},
		blacklist_path => '/etc/modprobe.d/dangernoodle.conf',
		blacklist      => undef,
		blacklisted    => {},
	},
};
my $config = {
	sysctl  => { set  => { 'vm.swappiness' => 10, 'net.ipv4.ip_forward' => 1 } },
	modules => { dccp => 'blacklisted' },
};
my $plan
	= $C->{plan}->( details => { config => { %{$config}, allow_remove => 1 } }, facts => $facts, os => 'linux' );
# each step by its name and what it is for, not its summary, which is the
# library's wording
is_deeply(
	[ map { $_->{name} . ' ' . ( $_->{item} // $_->{path} ) } @{ $plan->{plan}{steps} } ],
	[
		'write /etc/modprobe.d/dangernoodle.conf',
		'write /etc/sysctl.d/zz-dangernoodle.conf',
		'sysctl vm.swappiness',
		'unload dccp'
	],
	'planned'
);
is( System::Tasks::plan_failed($plan), 1, 'ip_forward refused without force fails it' );
is(
	System::Tasks::plan_failed(
		$C->{plan}->( details => { config => { %{$config}, force => 1 } }, facts => $facts, os => 'linux' )
	),
	0,
	'with force'
);
is( $C->{plan}->( details => {} )->{missing}, 1, 'no config' );
my $not_root
	= $C->{plan}->( details => { config => $config }, facts => { %{$facts}, root => 0 }, os => 'linux' );
# why is the library's to say, so only that it says one, and it is reported
ok( defined( $not_root->{error} ) && $not_root->{error} ne '', 'not root' );
is( System::Tasks::plan_failed($not_root), 1,                                  'fails it' );
is( $C->{report}->($not_root),             "not done, $not_root->{error}\n", 'reported' );

my $report = $C->{report}->( $plan, [ { summary => 'x', state => 'ok' }, { summary => 'y', state => 'failed' } ] );
like( $report, qr/^sysctl net.ipv4.ip_forward: changing it needs force$/m, 'skipped' );
like( $report, qr/^did: write \/etc\/modprobe.d\/dangernoodle.conf$/m,     'done' );
like( $report, qr/^failed, failed: write \/etc\/sysctl.d/m,                'failed' );
like( $report, qr/^not done: unload module dccp$/m,                        'not reached' );
my $dry
	= $C->{plan}->( details => { config => $config, dry_run => 1 }, facts => { %{$facts}, root => 0 }, os => 'linux' );
like( $C->{report}->($dry), qr/\Adry run, nothing was changed\n.*^would set vm.swappiness to 10$/ms, 'dry run' );

# through the runner, files written by the task, a failure not stopping the rest
{
	no warnings qw(redefine once);
	my $tmp  = tempdir( CLEANUP => 1 );
	my $path = "$tmp/etc/sysctl.d/zz.conf";
	local *System::Tasks::UnitConfig::plan = sub {
		return {
			dry_run => 0,
			missing => 0,
			error   => undef,
			plan    => {
				skipped => [],
				steps   => [
					{
						name    => 'write',
						kind    => 'file',
						path    => $path,
						content => "vm.swappiness = 10\n",
						summary => 'write it'
					},
					{ name => 'sysctl', summary => 'fails', command => [ '/bin/sh', '-c', 'exit 3' ],   env => {} },
					{ name => 'sysctl', summary => 'runs',  command => [ '/bin/sh', '-c', 'echo ran' ], env => {} },
				]
			}
		};
	}; ## end *System::Tasks::UnitConfig::plan = sub
	my $result = System::Tasks->new( tmp_dir => "$tmp/tmp" )->run(
		task       => { id => 5, job_type => 'kernel_config', job_details => {}, run_timeout => 60 },
		output_dir => "$tmp/out",
	);
	is( $result->{state}, 'failed',               'a failed step fails the task' );
	is( $result->{exit},  3,                      'with its exit' );
	is( read_file($path), "vm.swappiness = 10\n", 'file written by the task' );
	my $stdout = read_file("$tmp/out/stdout");
	like( $stdout, qr/^ran$/m,           'the rest still run' );
	like( $stdout, qr/^did: write it$/m, 'reported' );
}

done_testing;
