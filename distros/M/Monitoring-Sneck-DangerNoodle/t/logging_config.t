#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use JSON ();
use Monitoring::Sneck::DangerNoodle::ACL;
use Monitoring::Sneck::DangerNoodle::CMDB;
use Monitoring::Sneck::DangerNoodle::CMDB::Capture;
use Monitoring::Sneck::DangerNoodle::Jobs;

my $C = 'Monitoring::Sneck::DangerNoodle::CMDB';
my $J = 'Monitoring::Sneck::DangerNoodle::Jobs';

# validating
my $validate = $C->can('validate_logging');
is_deeply(
	[
		$validate->(
			{
				remote => [
					{ host => 'log1.example.com' },
					{
						host     => '2001:db8::1',
						protocol => 'tls',
						ca_file  => '/etc/ssl/ca.pem',
						select   => '*.info;mail.none'
					}
				],
				journald => { SystemMaxUse           => '2G', Compress => JSON::true() },
				rotate   => { '/var/log/nginx/*.log' => { keep => 14, period => 'daily', compress => JSON::true() } },
			}
		)
	],
	[],
	'valid'
);
is_deeply(
	[ $validate->( { remote => [ { host => 'log1', protocol => 'tls' } ] } ) ],
	['remote log1 uses TLS, so needs a ca_file'],
	'TLS needs a CA'
);
like(
	join( ' ', $validate->( { remote => [ { host => 'log1', select => 'nope.*' } ] } ) ),
	qr/unknown facility nope/,
	'bad facility'
);
like(
	join( ' ', $validate->( { remote => [ { host => 'log1', ca_file => '/x' } ] } ) ),
	qr/only for TLS/,
	'CA only for TLS'
);
like( join( ' ', $validate->( { remote => [ { host => 'log1', port => 70000 } ] } ) ), qr/not 1 to 65535/, 'bad port' );
like(
	join( ' ', $validate->( { remote => [ map { { host => 'log' . $_ } } 1 .. 17 ] } ) ),
	qr/more than 16/,
	'too many'
);
like( join( ' ', $validate->( { journald => { Storage => 'auto; rm' } } ) ), qr/is not a value/, 'bad journald value' );
like(
	join( ' ', $validate->( { rotate => { '/var/log/a' => { keep => 2000, period => 'daily' } } } ) ),
	qr/keep .* is not 1 to 1000/,
	'keep range'
);
like(
	join( ' ', $validate->( { rotate => { '/var/log/a' => { keep => 2, period => 'yearly' } } } ) ),
	qr/not hourly, daily, weekly, or monthly/,
	'bad period'
);
is_deeply(
	[
		$validate->(
			{
				rotate =>
					{ '/var/log/a' => { keep => 2, period => 'daily', compress => 'yes', missing_ok => 'no' } }
			}
		)
	],
	[
		'compress of rotate /var/log/a is not true or false',
		'missing_ok of rotate /var/log/a is not true or false'
	],
	'rotate flags as words, refused as the agent refuses them'
);
is_deeply( [ $validate->('x') ], ['it is not a hash'], 'not a hash' );

# conflicts with services
my $conflict = $C->can('logging_conflict');
is(
	$conflict->(
		{ logging => { remote => [] }, services => { state => { 'rsyslog.service' => 'disabled_stopped' } } }
	),
	'logging sets remote, but services stops or disables rsyslog.service, set one of them',
	'stopping rsyslog'
);
is( $conflict->( { logging => { remote => [] }, services => { state => { rsyslog => 'enabled_started' } } } ),
	undef, 'starting it is fine' );
is( $conflict->( { logging => { rotate => {} }, services => { state => { rsyslog => 'stopped' } } } ),
	undef, 'rotate needs no daemon' );
like(
	$conflict->( { logging => { journald => {} }, services => { state => { 'systemd-journald' => 'stopped' } } } ),
	qr/sets journald/,
	'journald'
);

# drift
my $drift = sub {
	my ( $logging, $have ) = @_;
	return { map { $_->{kind} . ' ' . $_->{name} => $_->{status} . ( defined( $_->{why} ) ? ' ' . $_->{why} : '' ) }
			@{ $C->can('logging_drift')->( logging => $logging, have => $have ) } };
};
my $normal = $C->can('normalize_logging')->(
	{
		remote   => [ { host => 'log1' } ],
		journald => { SystemMaxUse       => '2G', Compress => JSON::true() },
		rotate   => { '/var/log/app.log' => { keep => 7, period => 'daily' } }
	}
);
is_deeply(
	$normal,
	{
		remote   => [ { host => 'log1', port => 514, protocol => 'udp', select => '*.*' } ],
		journald => { SystemMaxUse       => '2G', Compress => 'yes' },
		rotate   => { '/var/log/app.log' => { keep => 7, period => 'daily', compress => 0, missing_ok => 1 } },
	},
	'normalized as agents write it'
);
my %have = (
	syslog_daemon => 'rsyslog',
	rotator       => 'logrotate',
	managed       => {
		remote          => $normal->{remote},
		remote_intact   => 1,
		rotate          => $normal->{rotate},
		rotate_intact   => 1,
		journald        => $normal->{journald},
		journald_intact => 1
	},
	journald => { SystemMaxUse => '2G', Compress => 'true' },
);
my $logging = {
	remote   => [ { host => 'log1' } ],
	journald => { SystemMaxUse       => '2G', Compress => JSON::true() },
	rotate   => { '/var/log/app.log' => { keep => 7, period => 'daily' } }
};
is_deeply(
	$drift->( $logging, \%have ),
	{
		'logging_remote udp://log1:514'   => 'ok',
		'logging_journald Compress'       => 'ok',
		'logging_journald SystemMaxUse'   => 'ok',
		'logging_rotate /var/log/app.log' => 'ok',
	},
	'all ok, true however spelled'
);
is_deeply(
	$drift->(
		{ remote => [ { host => 'log2', protocol => 'tcp' } ], journald => { SystemMaxUse => '4G' }, rotate => {} },
		{ %have, managed => { %{ $have{managed} }, remote_intact => 0 } }
	),
	{
		'logging_remote tcp://log2:514'   => 'drift not forwarded',
		'logging_remote udp://log1:514'   => 'drift forwarded, but not wanted',
		'logging_remote drop-in'          => 'drift changed by hand since it was written',
		'logging_journald SystemMaxUse'   => 'drift is 2G',
		'logging_rotate /var/log/app.log' => 'drift rotated, but not wanted',
	},
	'drift, a target not wanted, a hand edit, a log no longer rotated'
);
is_deeply(
	$drift->( { remote => [], rotate => { '/x' => { keep => 1, period => 'daily' } } }, { managed => {} } ),
	{
		'logging_remote ' => 'drift no syslog daemon running that can be set up',
		'logging_rotate ' => 'drift neither logrotate nor newsyslog is there',
	},
	'nothing to set it up with'
);
is_deeply(
	$drift->( { journald => { SystemMaxUse => '2G' } }, undef ),
	{ 'logging_journald ' => 'unknown journald is not running or the inventory does not say' },
	'no inventory'
);
is_deeply( $drift->( { remote => [] }, { %have, managed => {} } ), { 'logging_remote ' => 'ok' }, 'sending nowhere' );

# capture, from the drop-ins, leaving out those changed by hand
my $captured = Monitoring::Sneck::DangerNoodle::CMDB::Capture::logging_capture(
	have => { managed => { %{ $have{managed} }, rotate_intact => 0 } } );
is_deeply( [ sort( keys( %{ $captured->{var} } ) ) ], [ 'journald', 'remote' ], 'captured' );
is_deeply(
	$captured->{left_out},
	[ { area => 'logging', name => 'rotate', why => 'its drop-in was changed by hand' } ],
	'the hand edited one left out'
);
is_deeply(
	[ map { $_->{status} } @{ $C->can('logging_drift')->( logging => $captured->{var}, have => \%have ) } ],
	[ 'ok', 'ok', 'ok' ],
	'what capture gives drift finds as it is'
);

# job details and permissions
my $jobs = $J->new( schema => {}, config => {} );
is_deeply( $jobs->validate_details( 'logging_config', { dry_run => 1 } ), { dry_run => JSON::true() }, 'details' );
ok( !eval { $jobs->validate_details( 'logging_config', { force => 1 } ); 1 }, 'no force' );
is( $J->can('job_permission')->( 'logging_config', {} ), 'job.create.logging_config', 'permission' );
ok( $Monitoring::Sneck::DangerNoodle::Jobs::MULTI_STEP_TYPES{logging_config}, 'a multi step type' );
my $ensure = $jobs->validate_details( 'ensure', { dry_run => 1 } );
is_deeply( [ @{ $ensure->{order} }[ 8, 9 ] ], [qw(services logging)], 'ensure sets logging up after services' );
ok( exists( $Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS{'job.create.logging_config'} ),
	'the permission exists' );

done_testing();
