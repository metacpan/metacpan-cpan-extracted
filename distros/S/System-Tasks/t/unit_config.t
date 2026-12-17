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
use System::InvAndConf;
use System::Tasks::UnitConfig;
use System::Tasks::Type::ensure;
use System::Tasks;

# How each core unit is planned is tested in its own test. This checks
# the units are found, a area from another distro included, and that its
# tasks run and are ensured.

my $U = 'System::Tasks::UnitConfig';

my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

# the core units
my %by_unit = map { $_->{unit} => $_ } @{ $U->can('units')->() };
is( $by_unit{kernel}{job_type},                   'kernel_config',                    'KEY_config' );
is( System::Tasks::type_module('kernel_config'),  'System::Tasks::UnitConfig',        'kernel_config run here' );
is( $by_unit{mounts}{job_type},                   'mount_config',                     'mounts named as before' );
is( $by_unit{shares}{job_type},                   'share_config',                     'shares named as before' );
is( System::Tasks::type_module('boot_config'),    'System::Tasks::Type::boot_config', 'boot_config has its own type' );
is( $U->can('unit_of')->('share_config')->{unit}, 'shares',                           'unit_of' );
is( $U->can('unit_of')->('shell'),                undef,                              'not a unit' );
like( $error_of->( sub { $U->can('plan')->( unit => 'nope' ) } ), qr/\Ano config unit nope$/m, 'unknown unit' );

# a area from another distro
my @planned;
{

	package Fake::Builder::Config;

	sub check_config {
		my ( $class, $config ) = @_;
		return ('jails is not a hash') if ref( $config->{jails} ) ne 'HASH';
		return ();
	}
	sub facts { return { root => 1 } }

	sub plan {
		my ( $class, %opts ) = @_;
		push( @planned, \%opts );
		my %plan = ( dry_run => $opts{dry_run}, skipped => [], steps => [], not_run => [] );
		if ( $opts{config}{refuse} ) {
			push( @{ $plan{skipped} }, { kind => 'thing', name => 'x', why => 'refused', fail => 1 } );
		}
		my $list = $opts{dry_run} ? 'not_run' : 'steps';
		foreach my $jail ( sort( keys( %{ $opts{config}{jails} } ) ) ) {
			push(
				@{ $plan{$list} },
				{
					name    => 'build',
					summary => 'build ' . $jail,
					command => [ '/bin/sh', '-c', 'echo built ' . $jail ],
					env     => {}
				}
			);
		} ## end foreach my $jail ( sort( keys( %{ $opts{config}...})))
		return \%plan;
	} ## end sub plan
	sub apply { return { ok => 1 } }

	package Fake::Builder;
	our %AREA = ( configs => [ { key => 'builder', module => 'Fake::Builder::Config', after => ['zfs'] } ] );
	sub collect { return {} }

	package main;
}
$INC{$_} = __FILE__ foreach qw(Fake/Builder.pm Fake/Builder/Config.pm);
System::InvAndConf->register_area('Fake::Builder');

my $unit = $U->can('unit_of')->('builder_config');
is( $unit->{module}, 'Fake::Builder::Config', 'its unit is found' );
like(
	$error_of->( sub { $U->can('plan')->( unit => 'builder', details => { config => { jails => [] } } ) } ),
	qr/config is not valid, jails is not a hash$/m,
	'checked by its check_config'
);
my $plan = $U->can('plan')->(
	unit    => 'builder',
	details => { config => { jails => { www => {} }, allow_rebuild => 1 }, dry_run => 1, other => 1 }
);
is_deeply( $planned[-1]{config}, { jails => { www => {} }, allow_rebuild => 1 }, 'flags handed on in the config' );
is( $planned[-1]{dry_run}, 1, 'dry_run too' );
ok( !exists( $planned[-1]{other} ) && !exists( $planned[-1]{allow_rebuild} ), 'nothing else' );
is( $U->can('report')->( { unit => 'builder', missing => 1 } ), "no builder config given, nothing to do\n", 'missing' );

# run by System::Tasks
my $tmp    = tempdir( CLEANUP => 1 );
my $result = System::Tasks->new( tmp_dir => "$tmp/tmp" )->run(
	task => {
		id          => 7,
		job_type    => 'builder_config',
		job_details => { config => { jails => { www => {} } } },
		run_timeout => 60
	},
	output_dir => "$tmp/out",
);
is( $result->{state}, 'ok', 'its task runs' );
my $stdout = read_file("$tmp/out/stdout");
like( $stdout, qr/^built www$/m,      'its steps run' );
like( $stdout, qr/^did: build www$/m, 'and are reported' );

# a step not done for being out of time fails the task, rather than it being ok
$result = System::Tasks->new( tmp_dir => "$tmp/tmp" )->run(
	task => {
		id          => 8,
		job_type    => 'builder_config',
		job_details => { config => { jails => { www => {} } } },
		run_timeout => 0
	},
	output_dir => "$tmp/out-timeout",
);
is( $result->{state}, 'run_timed_out', 'out of time is run_timed_out' );
is( $result->{exit},  undef,           'with no exit, as nothing ran' );
unlike( read_file("$tmp/out-timeout/stdout"), qr/^built www$/m, 'and its step is not run' );

# a refused change fails it with exit 1, but a timeout keeps its state
foreach my $refused_case ( [ 60, 'failed', 1 ], [ 0, 'run_timed_out', undef ] ) {
	my ( $run_timeout, $want_state, $want_exit ) = @{$refused_case};
	$result = System::Tasks->new( tmp_dir => "$tmp/tmp" )->run(
		task => {
			id          => 9,
			job_type    => 'builder_config',
			job_details => { config => { jails => { www => {} }, refuse => 1 } },
			run_timeout => $run_timeout
		},
		output_dir => "$tmp/out-refused-$run_timeout",
	);
	is( $result->{state}, $want_state, 'refused, with run_timeout ' . $run_timeout . ', is ' . $want_state );
	is( $result->{exit},  $want_exit,  'with exit ' . ( $want_exit // 'undef' ) );
}

# ensured
is( ( System::Tasks::Type::ensure::types( {} ) )[-1], 'builder_config', 'ensured last' );
is_deeply(
	System::Tasks::Type::ensure::steps(
		{ order => ['builder'], configs => { builder => { jails => {}, allow_rebuild => 1 } } }
	),
	[
		{
			name     => 'builder',
			job_type => 'builder_config',
			details  => { config => { jails => {}, allow_rebuild => 1 } }
		}
	],
	'ensure hands it its config'
);

done_testing;
