#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use JSON         ();
use MIME::Base64 qw(decode_base64);
use Monitoring::Sneck::DangerNoodle::CMDB;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Templates;

my $J = 'Monitoring::Sneck::DangerNoodle::Jobs';

my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

# validating
my $jobs  = $J->new( schema => {}, config => {} );
my $clean = $jobs->validate_details( 'ensure', { allow_remove => 1, update_db => 0 } );
is_deeply(
	$clean->{order},
	[qw(repos kernel zfs mounts packages locale users files services logging shares dhcp_server time boot bmc)],
	'default order'
);
is( $clean->{allow_remove}, JSON::true(),  'flags' );
is( $clean->{update_db},    JSON::false(), 'false kept' );

my $configured = $J->new( schema => {}, config => { ensure_order => [ 'packages', 'services' ] } );
is_deeply(
	$configured->validate_details( 'ensure', {} )->{order},
	[ 'packages', 'services' ],
	'ensure_order from the config'
);
is_deeply( $configured->validate_details( 'ensure', { order => ['users'] } )->{order},
	['users'], 'the job\'s own wins' );

foreach my $bad (
	[ { order      => [] },                   qr/"order" must be a array of one or more of/ ],
	[ { order      => ['firewall'] },         qr/"firewall" in "order" is not one of/ ],
	[ { order      => [ 'users', 'users' ] }, qr/"users" is in "order" more than once/ ],
	[ { steps      => [] },                   qr/"steps" is not valid for ensure jobs/ ],
	[ { on_failure => 'panic' },              qr/"on_failure" must be stop, continue, or ignore/ ],
	[ { on_change  => 'explode' },            qr/services: "on_change" must be restart, reload, or none/ ],
	)
{
	like( $error_of->( sub { $jobs->validate_details( 'ensure', $bad->[0] ) } ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ { order => [] }, qr/"order" must be a array of one or more of/...])
is_deeply( [ Monitoring::Sneck::DangerNoodle::Jobs::ensure_order_errors( [ 'repos', 'services' ] ) ], [],
	'order fine' );

# steps, permissions, and types
is_deeply(
	[
		Monitoring::Sneck::DangerNoodle::Jobs::ensure_steps(
			{ order => [ 'packages', 'files' ], allow_remove => JSON::true(), any_var => 1 }
		)
	],
	[ [ 'packages', 'package_config', { allow_remove => JSON::true() } ], [ 'files', 'files_deploy', {} ] ],
	'each type gets only what it takes'
);
is_deeply(
	[
		Monitoring::Sneck::DangerNoodle::Jobs::job_permissions(
			'ensure', { order => [ 'packages', 'services' ], allow_remove => 1 }
		)
	],
	[ 'job.create.ensure', 'job.create.package_config.remove', 'job.create.service_config' ],
	'union of the types\' permissions'
);
is_deeply(
	[ Monitoring::Sneck::DangerNoodle::Jobs::step_types( 'ensure', { order => [ 'users', 'kernel' ] } ) ],
	[ 'ensure', 'user_config', 'kernel_config' ],
	'step types'
);
my $signing = $J->new( schema => {}, config => { required_signatures => 1, unsigned_job_types => ['ensure'] } );
is( $signing->signatures_required( 'ensure', { order => ['users'] } ), 1, 'signed as its types need' );

# handing out
{

	package Stub::EnsureSystem;
	sub new  { my ( $class, %values ) = @_; return bless {%values}, $class }
	sub name { return $_[0]{name} }
	sub vars { return $_[0]{vars} }
}
{
	no warnings qw(redefine once);
	my $vars = {
		packages => { state  => { nginx => 'present' } },
		kernel   => { sysctl => { set   => { 'vm.swappiness' => 10 } } },
		other    => 1,
	};
	my $system;
	local *Monitoring::Sneck::DangerNoodle::CMDB::system_for = sub { return $system };
	my $cmdb = Monitoring::Sneck::DangerNoodle::CMDB->new( schema => {}, config => {}, jobs => {} );
	ok( $cmdb->uses_cmdb( { job_type => 'ensure' } ), 'ensure always uses the CMDB' );

	$system = Stub::EnsureSystem->new( name => 'foo:web0', vars => $vars );
	my $delivered = $cmdb->deliver(
		{ job_type => 'ensure' },
		{ order    => [ 'repos', 'packages', 'kernel', 'services' ], allow_remove => 1, update_db => 1, dry_run => 1 },
		1
	);
	is_deeply( [ keys( %{ $delivered->{files} } ) ], ['configs.json'], 'one file' );
	my $configs = JSON->new->decode( decode_base64( $delivered->{files}{'configs.json'} ) );
	is_deeply( [ sort( keys( %{$configs} ) ) ], [ 'kernel', 'packages' ], 'only the vars it has' );
	is_deeply(
		$configs->{packages},
		{ %{ $vars->{packages} }, allow_remove => 1, update_db => 1 },
		'as package_config gets it, with its flags'
	);
	is_deeply( $configs->{kernel}, { %{ $vars->{kernel} }, allow_remove => 1 }, 'each type its own flags' );
	is( $delivered->{dry_run}, 1, 'dry_run stays in the details' );
	$delivered = $cmdb->deliver( { job_type => 'ensure' }, { order => ['services'] }, 1 );
	is( decode_base64( $delivered->{files}{'configs.json'} ), '{}', 'nothing in the order it has' );

	$vars->{packages}{state}{nginx} = 'installed';
	ok( !eval { $cmdb->deliver( { job_type => 'ensure' }, { order => ['packages'] }, 1 ); 1 }, 'a bad var refused' );

	$system = undef;
	ok( !eval { $cmdb->deliver( { job_type => 'ensure' }, { order => ['packages'] }, 1 ); 1 }, 'no system refused' );
	is_deeply(
		$cmdb->deliver( { job_type => 'ensure', allow_missing_cmdb => 1 }, { order => ['packages'] }, 1 ),
		{ order => ['packages'] },
		'unless allowed'
	);

	$system = Stub::EnsureSystem->new(
		name => 'foo:web0',
		vars => { users => { users => { jdoe => { password_hash_secret => 'pw' } } } }
	);
	is_deeply( [ $cmdb->user_secrets( { job_type => 'ensure', job_details => { order => ['users'] } }, 1 ) ],
		['pw'], 'user secrets' );
	is_deeply( [ $cmdb->user_secrets( { job_type => 'ensure', job_details => { order => ['packages'] } }, 1 ) ],
		[], 'not without users in the order' );
	is_deeply( [ $cmdb->user_secrets( { job_type => 'ensure', job_details => {} }, 1 ) ],
		['pw'], 'default order before filled in' );
}

like(
	Monitoring::Sneck::DangerNoodle::Templates::own_config_problem( 'ensure', 'templates' ),
	qr/can not be signed/,
	'templates can not sign it'
);

done_testing;
