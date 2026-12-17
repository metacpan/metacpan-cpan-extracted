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
use Monitoring::Sneck::DangerNoodle::Cron;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Templates;

my $C = 'Monitoring::Sneck::DangerNoodle::CMDB';

# validating
my $validate = $C->can('validate_repos');
is_deeply(
	[
		$validate->(
			{
				repos => {
					vendor => {
						url        => 'https://vendor.example.com/apt',
						suites     => ['trixie'],
						components => ['main'],
						priority   => 10
					},
					epel => { state => 'disabled' },
					old  => { state => 'absent' },
				},
				jails => { www => { repos => { FreeBSD => { state => 'enabled' } } } },
			}
		)
	],
	[],
	'fine'
);
foreach my $bad (
	[ [], qr/it is not a hash/ ],
	[ { state => {} },                                 qr/unknown key "state", only repos and jails/ ],
	[ { repos => [] },                                 qr/repos is not a hash/ ],
	[ { repos => { epel => 'disabled' } },             qr/repo epel is not a hash/ ],
	[ { repos => { '-x' => { state => 'enabled' } } }, qr/repo name "-x" is not valid/ ],
	[
		{ repos => { epel => { state => 'off' } } },
		qr/state of epel "off" is not absent, disabled, enabled, present/
	],
	[ { repos => { epel => { state => 'enabled', colour => 1 } } },        qr/repo epel has a unknown key "colour"/ ],
	[ { repos => { epel => { state => 'enabled', url => 'https://x' } } }, qr/url of epel is only for present/ ],
	[ { repos => { vendor => {} } },                                       qr/repo vendor: "url" must be/ ],
	[ { repos => { vendor => { url => 'gopher://x' } } },                  qr/repo vendor: "url" must be/ ],
	[ { repos => { vendor => { url => 'https://x', key => 'nope' } } },    qr/repo vendor: "key" must be/ ],
	[
		{ repos => { vendor => { url => 'https://x', priority => 'high' } } },
		qr/repo vendor: "priority" must be a integer/
	],
	[ { repos => { 'v3.20/main' => { url      => 'https://x' } } }, qr/can not be added/ ],
	[ { jails => { '../x'       => { repos    => {} } } },          qr/jail name "..\/x" is not valid/ ],
	[ { jails => { www          => { packages => {} } } }, qr/jail www has a unknown key "packages", only repos/ ],
	[ { jails => { www => { repos => { epel => { state => 'off' } } } } }, qr/state of epel in jail www "off"/ ],
	)
{
	like( join( ', ', $validate->( $bad->[0] ) ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ [], qr/it is not a hash/ ],...)

# drift
my $drift = sub {
	my ( $repos, %opts ) = @_;
	return {
		map { $_->{repo} => [ $_->{status}, $_->{why}, $_->{have} ] } @{
			$C->can('repo_drift')->(
				repos => $repos,
				have  => [
					{ name => 'epel',    url => 'https://epel.example.com/',      enabled => 1, managed => 0 },
					{ name => 'crb',     url => 'https://crb.example.com',        enabled => 0, managed => 0 },
					{ name => 'vendor',  url => 'https://vendor.example.com/apt', enabled => 1, managed => 1 },
					{ name => 'vendor2', url => 'https://old.example.com',        enabled => 1, managed => 1 },
					{ name => 'vendor3', url => 'https://v3.example.com',         enabled => 0, managed => 1 },
				],
				known => $opts{known} // 1,
			)
		}
	};
}; ## end $drift = sub
is_deeply(
	$drift->(
		{
			epel    => { state => 'disabled' },
			crb     => { state => 'disabled' },
			gone    => { state => 'disabled' },
			missing => { state => 'enabled' },
			vendor  => { url   => 'https://vendor.example.com/apt/' },
			vendor2 => { url   => 'https://new.example.com' },
			vendor3 => { url   => 'https://v3.example.com' },
			new     => { url   => 'https://n.example.com' },
			old     => { state => 'absent' },
		}
	),
	{
		epel    => [ 'drift', 'enabled',     'enabled https://epel.example.com/' ],
		crb     => [ 'ok',    undef,         'disabled https://crb.example.com' ],
		gone    => [ 'ok',    undef,         'not present' ],
		missing => [ 'drift', 'not present', 'not present' ],
		vendor  => [ 'ok',    undef,         'enabled https://vendor.example.com/apt' ],
		vendor2 => [ 'drift', 'url differs', 'enabled https://old.example.com' ],
		vendor3 => [ 'drift', 'disabled',    'disabled https://v3.example.com' ],
		new     => [ 'drift', 'not present', 'not present' ],
		old     => [ 'ok',    undef,         'not present' ],
	},
	'drift per state'
);
is_deeply(
	$drift->( { epel => { url => 'https://epel.example.com' } } ),
	{ epel => [ 'drift', 'not added by DangerNoodle', 'enabled https://epel.example.com/' ] },
	'present on a repo not added by DangerNoodle'
);
is_deeply(
	$drift->( { epel => { state => 'absent' } } ),
	{ epel => [ 'drift', 'present', 'enabled https://epel.example.com/' ] },
	'absent but there'
);
is_deeply(
	$drift->( { epel => { state => 'enabled' } }, known => 0 ),
	{ epel => [ 'unknown', 'no repos in the inventory', '' ] },
	'not known'
);

# handing out
{

	package Stub::RepoSystem;
	sub new       { my ( $class, %values ) = @_; return bless {%values}, $class }
	sub full_name { return $_[0]{full_name} }
	sub vars      { return $_[0]{vars} }
}
{
	no warnings qw(redefine once);
	my $repos = { repos => { epel => { state => 'disabled' } } };
	local *Monitoring::Sneck::DangerNoodle::CMDB::system_for = sub {
		return Stub::RepoSystem->new( full_name => 'foo:web:web0', vars => { repos => $repos } );
	};
	my $cmdb = $C->new( schema => {}, config => {}, jobs => {} );
	ok( $cmdb->uses_cmdb( { job_type => 'repo_config' } ), 'repo_config always uses the CMDB' );
	my $delivered = $cmdb->deliver( { job_type => 'repo_config' }, { dry_run => 1 }, 1 );
	is(
		decode_base64( $delivered->{files}{'config.json'} ),
		JSON->new->canonical(1)->encode($repos),
		'config.json, canonical'
	);
	is( $delivered->{dry_run}, 1, 'details kept' );
	$repos->{repos}{epel}{state} = 'off';
	ok( !eval { $cmdb->deliver( { job_type => 'repo_config' }, {}, 1 ); 1 }, 'bad repos refused at pickup' );
	like( $EVAL_ERROR, qr/repos var that is not valid/, 'saying why' );
}

# jobs
my $jobs    = Monitoring::Sneck::DangerNoodle::Jobs->new( schema => {}, config => {} );
my $details = $jobs->validate_details( 'repo_config', { allow_remove => 1, update_db => 0, dry_run => 1 } );
is_deeply( $details, { allow_remove => JSON::true(), update_db => JSON::false(), dry_run => JSON::true() }, 'flags' );
ok( !eval { $jobs->validate_details( 'repo_config', { force => 1 } ); 1 }, 'only its own' );
is( Monitoring::Sneck::DangerNoodle::Jobs::job_permission( 'repo_config', {} ), 'job.create.repo_config',
	'permission' );
is(
	Monitoring::Sneck::DangerNoodle::Jobs::job_permission( 'repo_config', { allow_remove => 1 } ),
	'job.create.repo_config.remove',
	'removing has its own'
);
like(
	Monitoring::Sneck::DangerNoodle::Templates::own_config_problem( 'repo_config', 'templates' ),
	qr/can not be signed/,
	'templates can not sign it'
);

done_testing;
