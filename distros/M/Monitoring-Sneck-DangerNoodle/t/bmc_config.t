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
use Monitoring::Sneck::DangerNoodle::Secrets;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Templates;

my $C = 'Monitoring::Sneck::DangerNoodle::CMDB';
my $J = 'Monitoring::Sneck::DangerNoodle::Jobs';

# validating
my $validate = $C->can('validate_bmc');
is_deeply(
	[
		$validate->(
			{
				users => {
					ADMIN => { state     => 'disabled' },
					ops   => { privilege => 'administrator', password_secret => 'bmc_ops', channels => [ 1, 8 ] },
				},
				anonymous               => 'disabled',
				cipher_suite_privileges => { 1 => 'XaaaXXaaaXXaaXX' },
				lan                     => {
					1 => { ip_source => 'static', ip => '192.0.2.10', netmask => '255.255.255.0', vlan_id => undef }
				},
			}
		)
	],
	[],
	'fine'
);
foreach my $bad (
	[ [], qr/it is not a hash/ ],
	[ { sensors => {} },                                 qr/unknown key "sensors"/ ],
	[ { users   => { 'a b' => {} } },                    qr/BMC user name "a b" is not/ ],
	[ { users   => { ops => { password => 'x' } } },     qr/BMC user ops has a unknown key "password"/ ],
	[ { users   => { ops => { state => 'gone' } } },     qr/state of BMC user ops is not enabled or disabled/ ],
	[ { users   => { ops => { privilege => 'root' } } }, qr/privilege of BMC user ops is not/ ],
	[
		{ users => { ops => { password_secret => '../x' } } },
		qr/password_secret of BMC user ops is not a valid secret name/
	],
	[ { users                   => { ops => { channels => [16] } } }, qr/channels of BMC user ops is not/ ],
	[ { anonymous               => 'enabled' },                       qr/anonymous "enabled" is not disabled/ ],
	[ { cipher_suite_privileges => { 1 => 'Xaaa' } }, qr/cipher_suite_privileges of channel 1 is not 15/ ],
	[ { lan                     => { 0 => {} } },     qr/lan channel "0" is not 1 to 15/ ],
	[ { lan => { 1 => { ip_source => 'static' } } },  qr/is static, so needs ip and netmask/ ],
	[ { lan => { 1 => { ip => '192.0.2.10' } } },     qr/ip of lan channel 1 needs ip_source static/ ],
	[ { lan => { 1 => { vlan_id => 9999 } } },        qr/vlan_id of lan channel 1 is not 1 to 4094/ ],
	[ { lan => { 1 => { mtu => 9000 } } },            qr/lan channel 1 has a unknown key "mtu"/ ],
	)
{
	like( join( ', ', $validate->( $bad->[0] ) ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ [], qr/it is not a hash/ ],...)

is_deeply(
	[
		$C->can('bmc_secret_names')
			->( { users => { a => { password_secret => 'x' }, b => { password_secret => 'x' }, c => {} } } )
	],
	['x'],
	'secret names, unique'
);
is( $C->can('valid_bmc_password')->('s3cret!x'),  1, 'password' );
is( $C->can('valid_bmc_password')->('has space'), 0, 'password with a space' );
is( $C->can('valid_bmc_password')->('a#b'),       0, 'password with a #, which ipmitool exec takes as a comment' );

# drift
my @lan = (
	{
		channel   => 1,
		ip_source => 'static',
		ip        => '192.0.2.10',
		netmask   => '255.255.255.0',
		gateway   => '192.0.2.1',
		vlan_id   => undef,
		raw       => { cipher_suite_privileges => 'aaaaaXXXXXXXXXX' }
	}
);
my @users = (
	{ channel => 1, user_id => 1, name => undef, enabled => 1, privilege => 'administrator', ipmi_messaging => 1 },
	{
		channel        => 1,
		user_id        => 2,
		name           => 'ADMIN',
		enabled        => 1,
		privilege      => 'administrator',
		ipmi_messaging => 1
	},
	{ channel => 1, user_id => 3, name => 'monitor', enabled => 1, privilege => 'user', ipmi_messaging => 1 },
);
my $drift = $C->can('bmc_drift')->(
	bmc => {
		users => {
			ADMIN   => { state     => 'disabled' },
			monitor => { privilege => 'user' },
			ops     => { privilege => 'administrator', password_secret => 'bmc_ops' },
			old     => { state     => 'disabled' },
		},
		anonymous               => 'disabled',
		cipher_suite_privileges => { 1 => 'XaaaXXaaaXXaaXX', 2 => 'XaaaXXaaaXXaaXX' },
		lan => { 1 => { ip_source => 'static', ip => '192.0.2.20', netmask => '255.255.255.0', vlan_id => undef } },
	},
	lan   => \@lan,
	users => \@users,
	known => 1,
);
is_deeply(
	{ map { $_->{kind} . '/' . $_->{name} => [ $_->{status}, $_->{why} ] } @{$drift} },
	{
		'bmc_user/ADMIN'          => [ 'drift',   'enabled' ],
		'bmc_user/monitor'        => [ 'ok',      undef ],
		'bmc_user/ops'            => [ 'drift',   'not there' ],
		'bmc_user/old'            => [ 'ok',      undef ],
		'bmc_anonymous/anonymous' => [ 'drift',   'enabled, administrator on channel 1' ],
		'bmc_cipher_suites/1'     => [ 'drift',   'is aaaaaXXXXXXXXXX' ],
		'bmc_cipher_suites/2'     => [ 'unknown', 'not a LAN channel in the inventory' ],
		'bmc_lan/1'               => [ 'drift',   'ip is 192.0.2.10' ],
	},
	'drift'
);
is( ( grep { $_->{name} eq 'monitor' } @{$drift} )[0]{have}, 'enabled, user on 1', 'have' );
is_deeply( [ map { $_->{status} } @{ $C->can('bmc_drift')->( bmc => { anonymous => 'disabled' }, known => 0 ) } ],
	['unknown'], 'no BMC in the inventory, unknown' );

# job details and permissions
my $jobs = $J->new( schema => {}, config => {} );
is_deeply( $jobs->validate_details( 'bmc_config', { dry_run => 1, force => 0, allow_bmc_network => 1 } ),
	{ dry_run => JSON::true(), force => JSON::false(), allow_bmc_network => JSON::true() }, 'details' );
ok( !eval { $jobs->validate_details( 'bmc_config', { allow_remove => 1 } ); 1 }, 'no allow_remove' );
is( $J->can('job_permission')->( 'bmc_config', {} ), 'job.create.bmc_config', 'permission' );
is(
	$J->can('job_permission')->( 'bmc_config', { allow_bmc_network => 1 } ),
	'job.create.bmc_config.network',
	'network permission'
);
my $ensure = $jobs->validate_details( 'ensure', { allow_bmc_network => 1, allow_remove => 1 } );
is( $ensure->{order}[-1], 'bmc', 'ensure sets the BMC up last' );
my ($bmc_step) = grep { $_->[0] eq 'bmc' } $J->can('ensure_steps')->($ensure);
is_deeply(
	[ $bmc_step->[1], $bmc_step->[2] ],
	[ 'bmc_config',   { allow_bmc_network => JSON::true() } ],
	'ensure hands the BMC step only its flags'
);
ok( ( grep { $_ eq 'bmc_config' } $J->can('step_types')->( 'ensure', $ensure ) ), 'ensure runs bmc_config' );
ok( $Monitoring::Sneck::DangerNoodle::Jobs::MULTI_STEP_TYPES{bmc_config},         'a multi step type' );

# delivering, with the password secrets
{

	package Stub::System;
	sub new       { my ( $class, %values ) = @_; return bless {%values}, $class }
	sub full_name { return $_[0]{full_name} }
	sub vars      { return $_[0]{vars} }

	package Stub::Jobs;
	sub new       { return bless {}, $_[0] }
	sub instances { return [ { id => 1, full_name => 'www:web:web-01' } ] }
}
{
	no warnings qw(redefine once);
	my $bmc
		= { users =>
			{ ops => { privilege => 'administrator', password_secret => 'bmc_ops' }, ADMIN => { state => 'disabled' } }
		};
	local *Monitoring::Sneck::DangerNoodle::CMDB::system_for = sub {
		return Stub::System->new(
			full_name => 'foo:web:web0',
			vars      => { bmc => $bmc, users => { users => { jdoe => { password_hash_secret => 'jdoe_pw' } } } }
		);
	};
	my %values = ( bmc_ops => "s3cret!x\n" );
	my %asked;
	local *Monitoring::Sneck::DangerNoodle::Secrets::value_for = sub {
		my ( $self, $name, $instance ) = @_;
		$asked{$name} = $instance->{full_name};
		return $values{$name} // die("no secret named $name\n");
	};
	my $cmdb = $C->new( schema => {}, config => {}, jobs => Stub::Jobs->new );
	ok( $cmdb->uses_cmdb( { job_type => 'bmc_config' } ), 'bmc_config always uses the CMDB' );
	my $delivered = $cmdb->deliver( { job_type => 'bmc_config' }, { dry_run => 1 }, 1 );
	is(
		decode_base64( $delivered->{files}{'config.json'} ),
		JSON->new->canonical(1)->encode($bmc),
		'config.json as is, canonical'
	);
	is_deeply(
		JSON->new->decode( decode_base64( $delivered->{files}{'bmc_passwords.json'} ) ),
		{ users => { ops => 's3cret!x' } },
		'passwords apart, newline taken off'
	);
	is_deeply( \%asked, { bmc_ops => 'www:web:web-01' }, 'scoped to the instance' );
	my $shown = $cmdb->deliver( { job_type => 'bmc_config' }, {}, 1, secrets => 0 );
	ok( !exists( $shown->{files}{'bmc_passwords.json'} ), 'left out when only shown' );

	is_deeply( [ $cmdb->user_secrets( { job_type => 'bmc_config' }, 1 ) ], ['bmc_ops'], 'secrets named, bmc only' );
	is_deeply(
		[ $cmdb->user_secrets( { job_type => 'ensure', job_details => {} }, 1 ) ],
		[ 'bmc_ops', 'jdoe_pw' ],
		'ensure, both'
	);
	is_deeply( [ $cmdb->user_secrets( { job_type => 'ensure', job_details => { order => ['packages'] } }, 1 ) ],
		[], 'ensure without either' );
	is_deeply(
		[
			$cmdb->user_secrets(
				{ job_type => 'multi', job_details => { steps => [ { name => 'b', job_type => 'bmc_config' } ] } },
				1
			)
		],
		['bmc_ops'],
		'multi with a bmc_config step'
	);

	$values{bmc_ops} = 'has space';
	ok( !eval { $cmdb->deliver( { job_type => 'bmc_config' }, {}, 1 ); 1 }, 'a password a BMC can not take' );
	like( $EVAL_ERROR, qr/secret "bmc_ops" for BMC user ops is not 1 to 20 characters/, 'saying why' );

	$bmc->{anonymous} = 'enabled';
	ok( !eval { $cmdb->deliver( { job_type => 'bmc_config' }, {}, 1 ); 1 }, 'a bmc var not valid' );
	like( $EVAL_ERROR, qr/has a bmc var that is not valid/, 'saying so' );
}

# signing
like(
	Monitoring::Sneck::DangerNoodle::Templates::own_config_problem( 'bmc_config', 'templates' ),
	qr/bmc_config templates hand out/,
	'templates of it can not be signed'
);

done_testing;
