#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Slurp  qw(read_file write_file);
use MIME::Base64 qw(encode_base64);
use System::InvAndConf::Storage::Config::Mounts;
use System::InvAndConf::Storage::Config::ZFS;
use System::Tasks::UnitConfig;
use System::Tasks;

# How mounts and datasets are planned is tested in System::InvAndConf::Storage. This
# checks how the configs are read, planned, run, and reported, and the
# inventory sections.

my $U  = 'System::Tasks::UnitConfig';
my $MC = {
	plan   => sub { return $U->can('plan')->( unit => 'mounts', @_ ) },
	report => $U->can('report'),
};
my $ZC = {
	plan   => sub { return $U->can('plan')->( unit => 'zfs', @_ ) },
	report => $U->can('report'),
};
my $tmp = tempdir( CLEANUP => 1 );

my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

# reading the configs
is( $MC->{plan}->( details => {} )->{missing}, 1, 'no config' );
is( $ZC->{plan}->( details => {} )->{missing}, 1, 'no config' );
like( $error_of->( sub { $MC->{plan}->( details => { config => [] } ) } ), qr/config is not a hash/, 'bad JSON' );
# what the library's own checks say, so their wording can change
my $bad_mounts = { mounts => { '/srv' => {} } };
is( $error_of->( sub { $MC->{plan}->( details => { config => $bad_mounts } ) } ),
	'config is not valid, '
		. join( ', ', System::InvAndConf::Storage::Config::Mounts->check_config($bad_mounts) ) . "\n",
	'bad mounts' );
my $bad_datasets = { datasets => { 'zroot/a' => { state => 'gone' } } };
is( $error_of->( sub { $ZC->{plan}->( details => { config => $bad_datasets } ) } ),
	'config is not valid, ' . join( ', ', System::InvAndConf::Storage::Config::ZFS->check_config($bad_datasets) ) . "\n",
	'bad datasets' );

# planning hands on the flags and what to protect
my @planned;
{
	no warnings qw(redefine once);
	*System::InvAndConf::Storage::Config::Mounts::plan = sub {
		my ( $class, %opts ) = @_;
		push( @planned, \%opts );
		my $fail = 1;
		$fail = 0 if $opts{force};
		return {
			dry_run => $opts{dry_run},
			skipped => [ { kind => 'mount', name => '/srv/x', why => 'protected', fail => $fail } ],
			steps   => [
				{
					name    => 'write',
					item    => 'fstab:f',
					group   => 'fstab:f',
					path    => "$tmp/fstab",
					content => "nas:/srv /srv/nfs nfs ro 0 0\n",
					summary => "write $tmp/fstab"
				},
				{
					name    => 'mount',
					item    => '/srv/nfs',
					group   => '/srv/nfs',
					needs   => 'fstab:f',
					command => [ '/bin/sh', '-c', 'echo mounting' ],
					env     => {},
					summary => 'mount /srv/nfs'
				},
				{
					name    => 'mount',
					item    => '/srv/bad',
					group   => '/srv/bad',
					command => [ '/bin/sh', '-c', 'exit 32' ],
					env     => {},
					summary => 'mount /srv/bad'
				},
				{
					name    => 'remount',
					item    => '/srv/bad',
					group   => '/srv/bad',
					command => [ '/bin/echo', 'never' ],
					env     => {},
					summary => 'remount /srv/bad'
				},
			],
			not_run => [],
		};
	}; ## end *System::InvAndConf::Storage::Config::Mounts::plan = sub
	*System::InvAndConf::Storage::Config::ZFS::plan = sub {
		my ( $class, %opts ) = @_;
		push( @planned, \%opts );
		die("ZFS is not loaded\n") if !$opts{config}{force};
		return { dry_run => 0, skipped => [], steps => [], not_run => [] };
	};
}
my $mounts = { mounts => { '/srv/nfs' => { device => 'nas:/srv', fstype => 'nfs' } }, allow_remove => 1 };
my $plan   = $MC->{plan}->(
	details => { config => $mounts },
	protect => ['/var/db/agent']
);
is_deeply( $planned[0]{config}, $mounts, 'config handed on' );
ok( !exists( $planned[0]{allow_remove} ), 'flags only in the config' );
is_deeply( $planned[0]{protect}, ['/var/db/agent'], 'protect' );
is( System::Tasks::plan_failed($plan), 1, 'a refused mount fails it' );

$plan = $ZC->{plan}->( details => { config => { datasets => {} } } );
is( $plan->{error},                                     'ZFS is not loaded',                    'plan errors kept' );
is( $ZC->{report}->($plan),                             "not done, ZFS is not loaded\n",        'reported' );
is( $ZC->{report}->( { unit => 'zfs', missing => 1 } ), "no zfs config given, nothing to do\n", 'missing' );

# through the runner
my $runner = System::Tasks->new( tmp_dir => "$tmp/tmp" );
my $result = $runner->run(
	task => {
		id          => 7,
		job_type    => 'mount_config',
		job_details => { config => $mounts },
		run_timeout => 60
	},
	output_dir => "$tmp/out",
);
is( $result->{state},        'failed',                         'failed, as a mount failed and one was refused' );
is( $result->{exit},         1,                                'exit 1, as the plan refused something' );
is( $result->{changed},      1,                                'changed' );
is( read_file("$tmp/fstab"), "nas:/srv /srv/nfs nfs ro 0 0\n", 'fstab written by the task' );
is_deeply( $planned[-1]{protect}, ["$tmp/tmp"], 'the tmp dir protected' );
my $stdout = read_file("$tmp/out/stdout");
like( $stdout, qr/^mounting$/m, 'mounted' );
unlike( $stdout, qr/^never$/m, 'later steps of a failed mount skipped' );
like( $stdout, qr/^mount \/srv\/x: protected$/m,    'refused reported' );
like( $stdout, qr/^did: mount \/srv\/nfs$/m,        'what was done' );
like( $stdout, qr/^not done: remount \/srv\/bad$/m, 'what was not' );

$result = $runner->run(
	task => {
		id          => 8,
		job_type    => 'zfs_config',
		job_details => { config => { datasets => {}, force => 1 } },
		run_timeout => 60
	},
	output_dir => "$tmp/out2",
);
is( $result->{state},   'ok', 'nothing to do is ok' );
is( $result->{changed}, 0,    'not changed' );
like( read_file("$tmp/out2/stdout"), qr/nothing changed/, 'says so' );

done_testing();
