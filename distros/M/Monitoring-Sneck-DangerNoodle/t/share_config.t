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
my $validate = $C->can('validate_shares');
is_deeply(
	[
		$validate->(
			{
				nfs => {
					'/srv/data' => { clients => { '10.0.0.0/24' => [ 'rw', 'sync' ], '*' => ['ro'], '@ng' => [] } },
					'V4:'       => { path    => '/', clients => { '*' => ['sec=krb5:krb5i'] } },
				},
				smb => {
					data =>
						{ path => '/srv/data', options => { 'read only' => JSON::false(), 'valid users' => '@staff' } },
					homes => {}
				},
				smb_global => { 'server min protocol' => 'SMB2' },
				absent     => { nfs                   => ['/srv/old'], smb => ['scratch'] },
				whole_nfs  => JSON::true(),
				whole_smb  => 0,
			}
		)
	],
	[],
	'fine'
);
is_deeply( [ $validate->( { whole_nfs => '', nfs => {} } ) ],
	[], 'whole_nfs of an empty string, false as the agent takes it' );
foreach my $bad (
	[ [], qr/it is not a hash/ ],
	[ { other     => 1 },                                             qr/unknown key "other"/ ],
	[ { whole_nfs => 1 },                                             qr/whole_nfs needs nfs, even if empty/ ],
	[ { whole_smb => 'yes', smb => {} },                              qr/whole_smb is not true or false/ ],
	[ { nfs       => { srv => { clients => { '*' => [] } } } },       qr/nfs path "srv" is not a absolute path/ ],
	[ { nfs       => { '/a/../b' => { clients => { '*' => [] } } } }, qr{nfs path "/a/\.\./b" is not} ],
	[
		{ nfs => { '/a' => { clients => {} } } },
		qr/clients is not a hash of clients to options, with at least one/
	],
	[
		{ nfs => { '/a' => { clients => { '10.0.0.0/255.0.0.0' => [] } } } },
		qr/is not a host, netgroup, network as CIDR/
	],
	[
		{ nfs => { '/a' => { clients => { '-rw' => [] } } } },
		qr/client "-rw" is not a host, netgroup, network as CIDR/
	],
	[ { nfs => { '/a'  => { clients => { h   => ['-ro'] } } } },          qr/option "-ro" is not valid/ ],
	[ { nfs => { '/a'  => { clients => { h   => ['rw,sync'] } } } },      qr/option "rw,sync" is not valid/ ],
	[ { nfs => { 'V4:' => { clients => { '*' => [] } } } },               qr/nfs V4: needs a path/ ],
	[ { nfs => { '/a'  => { clients => { '*' => [] }, path => '/b' } } }, qr/unknown key "path", only clients$/ ],
	[
		{ nfs => { '/a' => { clients => { '*' => [] } } }, absent => { nfs => ['/a'] } },
		qr/nfs \/a is both listed and absent/
	],
	[ { smb => { global => { path => '/x' } } }, qr/smb share name "global" is not valid/ ],
	[ { smb => { data   => {} } },               qr/smb data needs a path/ ],
	[
		{ smb => { data => { path => '/x', options => { 'Read Only' => 'no' } } } },
		qr/option "Read Only" is not lower case/
	],
	[ { smb => { data => { path => '/x', options => { include => '/y' } } } }, qr/include is not taken/ ],
	[ { smb => { data => { path => '/x', options => { path    => '/y' } } } }, qr/option path is set via path/ ],
	[
		{ smb => { data => { path => '/x', options => { comment => "a\nb" } } } },
		qr/comment may not have control characters/
	],
	[
		{ smb => { Data => { path => '/x' } }, absent => { smb => ['data'] } },
		qr/smb data is both listed and absent/
	],
	[ { smb_global => { 'config file' => '/x' } }, qr/smb_global config file is not taken/ ],
	[ { absent     => { nfs           => 'x' } },  qr/absent nfs is not a array/ ],
	)
{
	like( join( ', ', $validate->( $bad->[0] ) ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ [], qr/it is not a hash/ ],...)

# drift
my %inventory = (
	items => [
		{ protocol => 'nfs', name => '/srv/data', path => '/srv/data', source => '/etc/exports' },
		{
			protocol => 'smb',
			name     => 'Data',
			path     => '/srv/data',
			source   => 'testparm',
			raw      => { options => { path => '/srv/data', 'read only' => 'No', 'valid users' => '@staff, bob' } }
		},
		{ protocol => 'smb', name => 'old', path => '/srv/old', source => 'testparm', raw => { options => {} } },
		{
			protocol => 'smb',
			name     => 'music',
			path     => '/home/x/Music',
			source   => 'usershare',
			raw      => { options => {} }
		},
	],
	clients => [
		{
			protocol => 'nfs',
			name     => '/srv/data',
			client   => '10.0.0.0/24',
			options  => 'rw,sync',
			source   => '/etc/exports:3'
		},
		{ protocol => 'nfs', name => '/srv/data', client => '*',   options => 'rw', source => '/etc/exports:3' },
		{ protocol => 'nfs', name => '/srv/data', client => 'old', options => 'ro', source => '/etc/exports:4' },
		{
			protocol => 'nfs',
			name     => '/srv/data',
			client   => 'other',
			options  => 'ro',
			source   => '/etc/exports.d/x.exports:1'
		},
		{ protocol => 'nfs', name => '/srv/gone', client => 'h', options => '', source => '/etc/exports:5' },
		{ protocol => 'nfs', name => '/tank/x',   client => '*', options => '', source => 'zfs:tank/x' },
	],
	settings => [ { protocol => 'smb', name => 'workgroup', value => 'HOME' } ],
);
my $drift = $C->can('shares_drift')->(
	shares => {
		nfs => {
			'/srv/data' => { clients => { '10.0.0.0/24' => [ 'rw', 'sync' ], '*' => ['ro'], 'new' => ['rw'] } },
		},
		smb => {
			data => {
				path    => '/srv/data',
				options => { 'read only' => JSON::false(), 'valid users' => '@staff', browseable => 'no' }
			},
			new => { path => '/srv/new' },
		},
		smb_global => { workgroup => 'WORK',                        'server min protocol' => 'SMB2' },
		absent     => { nfs       => [ '/srv/gone', '/srv/never' ], smb                   => [ 'old', 'never' ] },
	},
	%inventory,
	known => 1,
);
is_deeply(
	{ map { $_->{kind} . '/' . $_->{name} => [ $_->{status}, $_->{why} ] } @{$drift} },
	{
		'share_client//srv/data *'             => [ 'drift',   'exported with rw' ],
		'share_client//srv/data 10.0.0.0/24'   => [ 'ok',      undef ],
		'share_client//srv/data new'           => [ 'drift',   'not exported' ],
		'share_client//srv/data old'           => [ 'drift',   'exported, but not wanted' ],
		'share_nfs//srv/gone'                  => [ 'drift',   'still exported' ],
		'share_nfs//srv/never'                 => [ 'ok',      undef ],
		'share_smb/data'                       => [ 'ok',      undef ],
		'share_smb/data read only'             => [ 'ok',      undef ],
		'share_smb/data valid users'           => [ 'drift',   'is @staff, bob' ],
		'share_smb/data browseable'            => [ 'unknown', 'not in testparm, which leaves out defaults' ],
		'share_smb/new'                        => [ 'drift',   'not shared' ],
		'share_smb/old'                        => [ 'drift',   'still shared' ],
		'share_smb/never'                      => [ 'ok',      undef ],
		'share_smb_global/workgroup'           => [ 'drift',   'is HOME' ],
		'share_smb_global/server min protocol' => [ 'unknown', 'not in testparm, which leaves out defaults' ],
	},
	'drift, other files and ZFS left out, case of names and booleans aside'
);
$drift = $C->can('shares_drift')->(
	shares => { nfs => {}, whole_nfs => 1, smb => {}, whole_smb => 1 },
	%inventory,
	known => 1,
);
is_deeply(
	[ map { $_->{kind} . ' ' . $_->{name} . ' ' . $_->{why} } @{$drift} ],
	[
		'share_client /srv/data * exported, but not wanted',
		'share_client /srv/data 10.0.0.0/24 exported, but not wanted',
		'share_client /srv/data old exported, but not wanted',
		'share_client /srv/gone h exported, but not wanted',
		'share_smb Data shared, but not wanted',
		'share_smb old shared, but not wanted',
	],
	'whole, usershares, other files, and ZFS left out'
);
is_deeply(
	[
		map { $_->{status} }
			@{ $C->can('shares_drift')->( shares => { smb_global => { workgroup => 'x' } }, known => 0 ) }
	],
	['unknown'],
	'no inventory, unknown'
);

# job details and permissions
my $jobs = $J->new( schema => {}, config => {} );
is_deeply( $jobs->validate_details( 'share_config', { dry_run => 1 } ), { dry_run => JSON::true() }, 'details' );
ok( !eval { $jobs->validate_details( 'share_config', { force => 1 } ); 1 }, 'no force' );
is( $J->can('job_permission')->( 'share_config', {} ), 'job.create.share_config', 'permission' );
ok( $Monitoring::Sneck::DangerNoodle::Jobs::MULTI_STEP_TYPES{share_config}, 'a multi step type' );
my $ensure = $jobs->validate_details( 'ensure', { dry_run => 1 } );
is_deeply( [ @{ $ensure->{order} }[ 8, 10 ] ], [qw(services shares)], 'ensure sets shares up after services' );
my ($share_step) = grep { $_->[0] eq 'shares' } $J->can('ensure_steps')->($ensure);
is_deeply( [ @{$share_step}[ 1, 2 ] ], [ 'share_config', { dry_run => JSON::true() } ], 'ensure hands it dry_run' );

# delivering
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
	my $vars = { shares => { nfs => { '/srv' => { clients => { '*' => ['ro'] } } } } };
	local *Monitoring::Sneck::DangerNoodle::CMDB::system_for
		= sub { return Stub::System->new( full_name => 'foo:nas:nas0', vars => $vars ) };
	my $cmdb = $C->new( schema => {}, config => {}, jobs => Stub::Jobs->new );
	ok( $cmdb->uses_cmdb( { job_type => 'share_config' } ), 'share_config always uses the CMDB' );
	my $delivered = $cmdb->deliver( { job_type => 'share_config' }, {}, 1 );
	is(
		decode_base64( $delivered->{files}{'config.json'} ),
		JSON->new->canonical(1)->encode( $vars->{shares} ),
		'config.json as is'
	);
	$vars->{shares} = { nfs => { srv => {} } };
	ok( !eval { $cmdb->deliver( { job_type => 'share_config' }, {}, 1 ); 1 }, 'not valid, refused at pickup' );
	like( $EVAL_ERROR, qr/the CMDB system "foo:nas:nas0" has a shares var that is not valid/, 'saying why' );
}

like(
	Monitoring::Sneck::DangerNoodle::Templates::own_config_problem( 'share_config', 'templates' ),
	qr/share_config templates hand out/,
	'templates of it can not be signed'
);

done_testing;
