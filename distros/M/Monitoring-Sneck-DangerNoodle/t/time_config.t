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

my $C = 'Monitoring::Sneck::DangerNoodle::CMDB';
my $J = 'Monitoring::Sneck::DangerNoodle::Jobs';

# validating
my $validate = $C->can('validate_time');
is_deeply(
	[
		$validate->(
			{
				timezone  => 'America/Chicago',
				rtc_local => JSON::false(),
				daemon    => 'chrony',
				servers   => ['ntp1.example.com'],
				pools     => ['pool.ntp.org']
			}
		)
	],
	[],
	'fine'
);
is_deeply( [ $validate->( { rtc_local => 1 } ) ], [], 'rtc_local of 1, as the agent takes it' );
is_deeply( [ $validate->( { rtc_local => 0 } ) ], [], 'rtc_local of 0, as the agent takes it' );
foreach my $bad (
	[ [], qr/it is not a hash/ ],
	[ { ntp       => [] },                 qr/unknown key "ntp"/ ],
	[ { timezone  => '../../etc/passwd' }, qr/timezone "..\/..\/etc\/passwd" is not a zone name/ ],
	[ { rtc_local => {} },                 qr/rtc_local is not true or false/ ],
	[ { rtc_local => 'yes' },              qr/rtc_local is not true or false/ ],
	[ { daemon    => 'ntpdate' },          qr/daemon "ntpdate" is not chrony/ ],
	[ { servers   => ['bad host!'] },      qr/server "bad host!" is not a host name or address/ ],
	[ { servers   => [], pools => [] },    qr/servers and pools are empty/ ],
	)
{
	like( join( ', ', $validate->( $bad->[0] ) ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ [], qr/it is not a hash/ ],...)

# conflicting with the services var
is(
	$C->can('time_conflict')->(
		{
			time     => { daemon => 'chrony' },
			services => { state  => { 'chronyd.service' => 'enabled', nginx => 'enabled' } }
		}
	),
	'time daemon is chrony, but services also sets chronyd.service, set it in one of them',
	'conflict, naming the service'
);
is(
	$C->can('time_conflict')->(
		{ time => { daemon => 'chrony' }, services => { state => { 'systemd-timesyncd' => 'disabled_stopped' } } }
	),
	'time daemon is chrony, but services also sets systemd-timesyncd, set it in one of them',
	'conflict on another time daemon'
);
is(
	$C->can('time_conflict')->( { time => { timezone => 'UTC' }, services => { state => { chronyd => 'enabled' } } } ),
	undef,
	'no daemon, no conflict'
);
is( $C->can('time_conflict')->( { time => { daemon => 'chrony' }, services => { state => { chronyd => undef } } } ),
	undef, 'null state left alone' );
is(
	$C->can('time_conflict')
		->( { time => { daemon => 'chrony' }, services => { vars => { chronyd => { chronyd_flags => '-r' } } } } ),
	undef,
	'vars are fine'
);

# drift
my $drift = $C->can('time_drift')->(
	time => {
		timezone  => 'UTC',
		rtc_local => JSON::false(),
		daemon    => 'chrony',
		servers   => ['ntp1.example.com'],
		pools     => ['pool.ntp.org']
	},
	have    => { timezone => 'America/Chicago', rtc_local => 0, daemon => 'chrony', others => 'timesyncd' },
	servers => [
		{ name => 'pool.ntp.org',          kind => 'pool',   configured => 1 },
		{ name => '2.debian.pool.ntp.org', kind => 'pool',   configured => 1 },
		{ name => '192.0.2.53',            kind => 'dhcp',   configured => 1 },
		{ name => 'ntp9.example.com',      kind => 'server', configured => 0 },
	],
);
is_deeply(
	{ map { $_->{kind} . '/' . $_->{name} => [ $_->{status}, $_->{why} ] } @{$drift} },
	{
		'time_zone/timezone'                => [ 'drift', 'is America/Chicago' ],
		'time_rtc/rtc_local'                => [ 'ok',    undef ],
		'time_daemon/daemon'                => [ 'drift', 'others running too, timesyncd' ],
		'time_server/ntp1.example.com'      => [ 'drift', 'not configured' ],
		'time_server/pool.ntp.org'          => [ 'ok',    undef ],
		'time_server/2.debian.pool.ntp.org' => [ 'drift', 'configured, but not wanted' ],
	},
	'drift, DHCP and unconfigured sources left out'
);
$drift = $C->can('time_drift')->(
	time    => { pools  => ['pool.ntp.org'] },
	have    => { daemon => 'timesyncd' },
	servers => [ { name => 'pool.ntp.org', kind => 'server', configured => 1 } ],
);
is( $drift->[0]{status}, 'ok', 'timesyncd does not tell pools apart' );
is_deeply( [ map { $_->{status} } @{ $C->can('time_drift')->( time => { timezone => 'UTC' }, have => undef ) } ],
	['unknown'], 'no time info' );

# job details and permissions
my $jobs = $J->new( schema => {}, config => {} );
is_deeply( $jobs->validate_details( 'time_config', { dry_run => 1, allow_daemon_change => 1 } ),
	{ dry_run => JSON::true(), allow_daemon_change => JSON::true() }, 'details' );
is( $J->can('job_permission')->( 'time_config', {} ), 'job.create.time_config', 'permission' );
is(
	$J->can('job_permission')->( 'time_config', { allow_daemon_change => 1 } ),
	'job.create.time_config.daemon',
	'daemon permission'
);
my $ensure = $jobs->validate_details( 'ensure', { allow_daemon_change => 1 } );
is_deeply( [ @{ $ensure->{order} }[ -5 .. -1 ] ], [qw(shares dhcp_server time boot bmc)],
	'ensure sets time up after services and shares' );
my ($time_step) = grep { $_->[0] eq 'time' } $J->can('ensure_steps')->($ensure);
is_deeply(
	[ @{$time_step}[ 1, 2 ] ],
	[ 'time_config', { allow_daemon_change => JSON::true() } ],
	'ensure hands the time step only its flag'
);

# delivering, and the conflict refused at pickup
{

	package Stub::System;
	sub new       { my ( $class, %values ) = @_; return bless {%values}, $class }
	sub full_name { return $_[0]{full_name} }
	sub vars      { return $_[0]{vars} }

	package Stub::Jobs;
	sub new { return bless {}, $_[0] }
}
{
	no warnings qw(redefine once);
	my $vars = { time => { timezone => 'UTC', daemon => 'chrony' } };
	local *Monitoring::Sneck::DangerNoodle::CMDB::system_for
		= sub { return Stub::System->new( full_name => 'foo:web:web0', vars => $vars ) };
	my $cmdb = $C->new( schema => {}, config => {}, jobs => Stub::Jobs->new );
	ok( $cmdb->uses_cmdb( { job_type => 'time_config' } ), 'time_config always uses the CMDB' );
	my $delivered = $cmdb->deliver( { job_type => 'time_config' }, {}, 1 );
	is(
		decode_base64( $delivered->{files}{'config.json'} ),
		JSON->new->canonical(1)->encode( $vars->{time} ),
		'config.json as is'
	);
	is( $cmdb->time_conflicts( { job_type => 'time_config' }, 1 ), undef, 'no conflict' );

	$vars->{services} = { state => { chronyd => 'enabled' } };
	my $why = 'time daemon is chrony, but services also sets chronyd, set it in one of them';
	is( $cmdb->time_conflicts( { job_type => 'time_config' }, 1 ), $why, 'conflict for time_config' );
	is( $cmdb->time_conflicts( { job_type => 'ensure', job_details => {} }, 1 ), $why, 'conflict for ensure' );
	is( $cmdb->time_conflicts( { job_type => 'ensure', job_details => { order => ['packages'] } }, 1 ),
		undef, 'not for ensure without time' );
	is( $cmdb->time_conflicts( { job_type => 'service_config' }, 1 ), undef, 'not for service_config' );
	ok( !eval { $cmdb->deliver( { job_type => 'time_config' }, {}, 1 ); 1 }, 'refused at pickup' );
	like( $EVAL_ERROR, qr/\Qthe CMDB system "foo:web:web0": $why\E/, 'saying why' );
}

like(
	Monitoring::Sneck::DangerNoodle::Templates::own_config_problem( 'time_config', 'templates' ),
	qr/time_config templates hand out/,
	'templates of it can not be signed'
);

done_testing;
