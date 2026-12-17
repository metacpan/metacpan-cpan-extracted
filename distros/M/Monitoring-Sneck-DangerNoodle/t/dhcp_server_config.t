#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use JSON ();
use Monitoring::Sneck::DangerNoodle::ACL;
use Monitoring::Sneck::DangerNoodle::CMDB;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Templates;
use Monitoring::Sneck::DangerNoodle::Cron;

my $C = 'Monitoring::Sneck::DangerNoodle::CMDB';
my $J = 'Monitoring::Sneck::DangerNoodle::Jobs';

# validating
my $validate = $C->can('validate_dhcp_server');
my $var      = {
	daemon => 'kea',
	scopes => {
		'192.0.2.0/24' => {
			ranges      => [ '192.0.2.100-192.0.2.200', '192.0.2.10-192.0.2.20' ],
			routers     => ['192.0.2.1'],
			dns_servers => [ '192.0.2.53', '192.0.2.54' ],
			domain      => 'example.com',
			lease_time  => 3600,
			interface   => 'eth1',
		},
		'2001:db8::/64' => { dns_servers => ['2001:db8::53'] },
	},
	reservations => {
		printer => { mac       => '52:54:00:12:34:56',             ip => '192.0.2.5' },
		nas     => { client_id => '00:01:00:01:2a:3b:4c:5d:52:54', ip => '2001:db8::5' },
	},
};
is_deeply( [ $validate->($var) ], [], 'valid' );
my $errors = sub { join( ' | ', $validate->( { daemon => 'kea', %{ $_[0] } } ) ) };
like( $errors->( { scopes => { '192.0.2.1/24'  => {} } } ), qr/usual form.*192\.0\.2\.0\/24 perhaps/, 'host bits set' );
like( $errors->( { scopes => { '2001:DB8::/64' => {} } } ), qr/2001:db8::\/64 perhaps/, 'IPv6 not lower cased' );
like(
	$errors->( { scopes => { '192.0.2.0/24' => {}, '192.0.2.128/25' => {} } } ),
	qr/scopes 192\.0\.2\.0\/24 and 192\.0\.2\.128\/25 overlap/,
	'overlapping scopes'
);
is( $errors->( { scopes => { '54.0.0.0/24' => {}, '2001:db8::/64' => {}, '54.0.1.0/24' => {} } } ),
	'', 'families compared apart' );
like(
	$errors->( { scopes => { '192.0.2.0/24' => { ranges => ['192.0.2.10-198.51.100.5'] } } } ),
	qr/both in the subnet/,
	'range leaving the subnet'
);
like(
	$errors->( { scopes => { '192.0.2.0/24' => { ranges => ['192.0.2.20-192.0.2.10'] } } } ),
	qr/ends before it starts/,
	'backwards range'
);
like(
	$errors->(
		{ scopes => { '192.0.2.0/24' => { ranges => [ '192.0.2.10-192.0.2.20', '192.0.2.15-192.0.2.30' ] } } }
	),
	qr/overlap/,
	'overlapping ranges'
);
like( $errors->( { scopes => { '2001:db8::/64' => { routers => ['2001:db8::1'] } } } ),
	qr/send RAs/, 'no IPv6 routers' );
like( $errors->( { scopes => { '192.0.2.0/24' => { lease_time => 60 } } } ), qr/seconds from 120/, 'lease too short' );
like(
	$errors->( { scopes => { '192.0.2.0/24' => { lease_time => 7200, max_lease_time => 3600 } } } ),
	qr/max_lease_time is less/,
	'max below the lease time'
);
like(
	$errors->( { reservations => { pc => { mac => '52:54:00:12:34:56', ip => '192.0.2.5' } } } ),
	qr/in none of the scopes/,
	'reservation outside the scopes'
);
like(
	$errors->(
		{
			scopes       => { '192.0.2.0/24' => {} },
			reservations => {
				one => { mac => '52:54:00:12:34:56', ip => '192.0.2.5' },
				two => { mac => '52:54:00:12:34:57', ip => '192.0.2.5' }
			}
		}
	),
	qr/reservations one and two have the same address/,
	'an address twice'
);
like(
	$errors->( { scopes => { '192.0.2.0/24' => {} }, reservations => { pc => { ip => '192.0.2.5' } } } ),
	qr/needs one of mac or client_id/,
	'no identifier'
);
like(
	join( ' ', $validate->( { daemon => 'isc', nope => 1 } ) ),
	qr/unknown key "nope".*daemon is not dnsmasq or kea/,
	'unknown key and daemon'
);

# drift
my @scopes = (
	{
		daemon      => 'kea',
		subnet      => '192.0.2.0/24',
		interface   => 'eth1',
		ranges      => '192.0.2.10-192.0.2.20',
		routers     => '192.0.2.1',
		dns_servers => '192.0.2.53,192.0.2.54',
		domain      => 'Example.com',
		lease_time  => 3600,
	},
	# dnsmasq gives one scope per range
	{ daemon => 'kea',     subnet => '192.0.2.0/24',  ranges      => '192.0.2.100-192.0.2.200' },
	{ daemon => 'dnsmasq', subnet => '2001:db8::/64', dns_servers => '2001:db8::53' },
);
my @reservations = (
	{ daemon => 'kea', name => 'printer', mac       => '52:54:00:12:34:56',             ip => '192.0.2.5' },
	{ daemon => 'kea', name => 'nas',     client_id => '00:01:00:01:2a:3b:4c:5d:52:54', ip => '2001:db8::6' },
);
my $drift = $C->can('dhcp_server_drift')->(
	dhcp_server  => $var,
	scopes       => \@scopes,
	reservations => \@reservations,
	known        => 1,
);
is_deeply(
	[ map { join( ' ', $_->{kind}, $_->{name}, $_->{status} ) } @{$drift} ],
	[
		'dhcp_scope 192.0.2.0/24 ok',
		'dhcp_scope 2001:db8::/64 drift',
		'dhcp_reservation nas drift',
		'dhcp_reservation printer ok',
	],
	'ranges joined, only the daemon\'s scopes, and a reservation moved'
);
is(
	$drift->[0]{wanted},
	'ranges=192.0.2.10-192.0.2.20,192.0.2.100-192.0.2.200 routers=192.0.2.1 dns_servers=192.0.2.53,192.0.2.54 '
		. 'domain=example.com lease_time=3600 interface=eth1',
	'only what the var gives, in order'
);
is( $drift->[1]{why},  'kea does not serve it', 'a scope of another daemon is not it' );
is( $drift->[2]{have}, 'ip=2001:db8::6 client_id=00:01:00:01:2a:3b:4c:5d:52:54', 'what it has' );
$drift = $C->can('dhcp_server_drift')->(
	dhcp_server  => { daemon => 'kea', scopes => { '192.0.2.0/24' => { routers => ['192.0.2.9'] } } },
	scopes       => \@scopes,
	reservations => [],
	known        => 1,
);
is_deeply(
	[ @{ $drift->[0] }{qw(wanted have status)} ],
	[ 'routers=192.0.2.9', 'routers=192.0.2.1', 'drift' ],
	'a setting that differs'
);
$drift = $C->can('dhcp_server_drift')->( dhcp_server => $var, scopes => [], reservations => [], known => 0 );
is_deeply( [ map { $_->{status} } @{$drift} ], [qw(unknown unknown unknown unknown)], 'no inventory, unknown' );

# the var, its file, and the job
my ($cmdb_var) = grep { $_->{var} eq 'dhcp_server' } @Monitoring::Sneck::DangerNoodle::CMDB::CMDB_VARS;
is_deeply(
	[ @{$cmdb_var}{qw(report job_type)} ],
	[qw(invalid_dhcp_server dhcp_server_config)],
	'a CMDB var set up by dhcp_server_config'
);
my $cmdb = bless( {}, $C );
ok( $cmdb->uses_cmdb( { job_type => 'dhcp_server_config' } ), 'dhcp_server_config always uses the CMDB' );
my $jobs = $J->new( schema => {}, config => {} );
is_deeply( $jobs->validate_details( 'dhcp_server_config', { dry_run => 1 } ), { dry_run => JSON::true() }, 'details' );
ok( !eval { $jobs->validate_details( 'dhcp_server_config', { force => 1 } ); 1 }, 'no force' );
is( $J->can('job_permission')->( 'dhcp_server_config', {} ), 'job.create.dhcp_server_config', 'permission' );
ok( $Monitoring::Sneck::DangerNoodle::Jobs::MULTI_STEP_TYPES{dhcp_server_config},    'a multi step type' );
ok( $Monitoring::Sneck::DangerNoodle::Jobs::DISRUPTS_DEPENDENTS{dhcp_server_config}, 'warns of dependents' );
is( $Monitoring::Sneck::DangerNoodle::Jobs::VERIFY_VARS{dhcp_server_config}, 'dhcp_server', 'verified by its drift' );
my $ensure = $jobs->validate_details( 'ensure', { dry_run => 1 } );
is_deeply( [ @{ $ensure->{order} }[ 10, 11 ] ], [qw(shares dhcp_server)], 'ensure sets it up after shares' );
ok( exists( $Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS{'job.create.dhcp_server_config'} ),
	'the permission exists' );
like(
	Monitoring::Sneck::DangerNoodle::Templates::own_config_problem( 'dhcp_server_config', 'templates' ),
	qr/can not be signed/,
	'templates can not sign it'
);

done_testing();
