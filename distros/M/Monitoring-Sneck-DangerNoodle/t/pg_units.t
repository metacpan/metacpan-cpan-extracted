#!perl
#
# Config units of System::InvAndConf areas from other distros, against a
# real PostgreSQL database, set up as t/pg.t does: agents report them in
# their inventory, which makes their job types known, then jobs of them
# are checked, permitted, delivered their CMDB var, and refused signing.
#
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use JSON         ();
use MIME::Base64 ();

# Kept until the end, as the server stops when it goes away.
my $test_pg;
my $pg_uri = $ENV{DANGERNOODLE_TEST_PG};
if ( !defined($pg_uri) ) {
	eval { require Test::PostgreSQL; 1 }
		or plan skip_all => 'DANGERNOODLE_TEST_PG not set and Test::PostgreSQL not available';
	$test_pg = Test::PostgreSQL->new(
		base_port => 15432 + int( rand(20000) ),
		dbname    => 'dangernoodle_test'
	) or plan skip_all => 'no throwaway PostgreSQL, ' . ( $Test::PostgreSQL::errstr // 'for no reason given' );
	$pg_uri = $test_pg->uri;
}

use Monitoring::Sneck::DangerNoodle;
use Monitoring::Sneck::DangerNoodle::Migrations;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::CMDB;
use Monitoring::Sneck::DangerNoodle::Inventory;
use Monitoring::Sneck::DangerNoodle::Templates;
use Monitoring::Sneck::DangerNoodle::Units;
use Monitoring::Sneck::DangerNoodle::Daemon;
use Digest::SHA ();

my $dir = tempdir( CLEANUP => 1 );
open( my $fh, '>', "$dir/dn.yaml" ) or die $OS_ERROR;
print $fh 'base_dir: "'
	. $dir
	. '/base"' . "\n" . 'pg: "'
	. $pg_uri . '"' . "\n"
	. 'access_log_dir: "'
	. $dir . '/log"' . "\n"
	. 'secret_key_file: "'
	. $dir
	. '/secrets.key"' . "\n";
close($fh);
mkdir("$dir/log") or die $OS_ERROR;
$ENV{DANGERNOODLE_CONFIG} = "$dir/dn.yaml";

my $dn = Monitoring::Sneck::DangerNoodle->new;
Monitoring::Sneck::DangerNoodle::Migrations->migrate( $dn->pg, 0 );
is( $dn->migrate, Monitoring::Sneck::DangerNoodle::Migrations->latest, 'migrated' );

my $schema = $dn->schema;
my $jobs   = Monitoring::Sneck::DangerNoodle::Jobs->new(
	schema => $schema,
	config => $dn->config
);
my $cmdb = Monitoring::Sneck::DangerNoodle::CMDB->new(
	schema => $schema,
	config => $dn->config,
	jobs   => $jobs
);
my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $schema );
my $U         = 'Monitoring::Sneck::DangerNoodle::Units';

my $error_of = sub {
	my ($code) = @_;
	return eval { $code->(); 1 } ? '' : $EVAL_ERROR;
};

# which job types can be a unit from another distro's
is( $U->can('unit_of')->('builder_config'),  'builder',                'KEY_config' );
is( $U->can('unit_of')->('kernel_config'),   undef,                    'not one the server has' );
is( $U->can('unit_of')->('packages_config'), undef,                    'not named a CMDB var of its own' );
is( $U->can('unit_of')->('shell'),           undef,                    'not without _config' );
is( $U->can('unit_of')->('Bad_config'),      undef,                    'not with capitals' );
is( $U->can('permission')->( {} ),           'job.create.unit_config', 'permission' );
is( $U->can('permission')->( { allow_rebuild => JSON::true() } ),
	'job.create.unit_config.force', 'with a allow_ flag' );
is( $U->can('permission')->( { force => JSON::false() } ), 'job.create.unit_config', 'force false is not force' );
is(
	Monitoring::Sneck::DangerNoodle::Jobs::job_permission( 'builder_config', { force => 1 } ),
	'job.create.unit_config.force',
	'job_permission hands it on'
);

# a agent reporting it
my $slug  = $schema->resultset('Slug')->create( { name => 'www' } );
my $group = $schema->resultset('Group')->create( { name => 'build' } );
my $host  = $schema->resultset('Instance')->create(
	{
		name     => 'build-01',
		slug_id  => $slug->id,
		group_id => $group->id,
		api_key  => 'a' x 40
	}
);
is_deeply( $U->can('reported')->($schema), {}, 'none reported yet' );
like(
	$error_of->( sub { $jobs->validate_details( 'builder_config', {} ) } ),
	qr/unknown job type "builder_config"/,
	'so its jobs are refused'
);

my $report = sub {
	my (@units) = @_;
	return {
		format_version => 1,
		system         => { os => 'freebsd', hostname => 'build-01.example.org' },
		config_units   => [ map { { unit => $_->[0], job_type => $_->[1], module => $_->[2] } } @units ],
	};
};
$inventory->apply(
	$host->id,
	$report->(
		[ 'kernel',  'kernel_config',  'System::InvAndConf::Kernel::Config' ],
		[ 'builder', 'builder_config', 'System::InvAndConf::Builder::Config' ],
		[ 'odd',     'other_config',   'System::InvAndConf::Odd::Config' ],
	),
	'test'
);
is_deeply(
	$U->can('reported')->($schema),
	{ builder => 'builder_config' },
	'reported, the core and mismatched ones left out'
);

# its jobs
is_deeply(
	$jobs->validate_details( 'builder_config', { allow_rebuild => 1, force => 0, dry_run => 1 } ),
	{ allow_rebuild => JSON::true(), force => JSON::false(), dry_run => JSON::true() },
	'its flags kept, as booleans'
);
like(
	$error_of->( sub { $jobs->validate_details( 'builder_config', { jails => ['www'] } ) } ),
	qr/"jails" is not valid for builder_config jobs/,
	'nothing else'
);
my $multi = $jobs->validate_details( 'multi',
	{ steps => [ { name => 'build', job_type => 'builder_config', details => { allow_rebuild => 1 } } ] } );
is( $multi->{steps}[0]{job_type}, 'builder_config', 'a multi step' );
like(
	$error_of->(
		sub { $jobs->validate_details( 'multi', { steps => [ { name => 'x', job_type => 'nope_config' } ] } ) }
	),
	qr/or the job type of a unit a agent reported/,
	'not one not reported'
);
my $ensure = $jobs->validate_details( 'ensure', { order => [ 'kernel', 'builder' ], allow_rebuild => 1 } );
is_deeply( $ensure->{order}, [ 'kernel', 'builder' ], 'ensured by its key' );
is_deeply(
	[ Monitoring::Sneck::DangerNoodle::Jobs::ensure_steps( $ensure, $U->can('reported')->($schema) ) ]->[1],
	[ 'builder', 'builder_config', { allow_rebuild => JSON::true() } ],
	'handed its allow_ flags'
);
like(
	$error_of->( sub { $jobs->validate_details( 'ensure', { order => ['nope'] } ) } ),
	qr/"nope" in "order" is not one of: .*builder/,
	'a unknown var refused, listing it'
);

# its CMDB var, handed out as KEY.json
my $system = $schema->resultset('CmdbSystem')->create(
	{
		full_name   => 'www:build:build-01',
		instance_id => $host->id,
		vars        => { builder => { jails => { www => { ports => ['www/nginx'] } } } }
	}
);
my $delivered = $cmdb->deliver( { job_type => 'builder_config' }, {}, $host->id );
is_deeply(
	JSON->new->decode( MIME::Base64::decode_base64( $delivered->{files}{'config.json'} ) ),
	{ jails => { www => { ports => ['www/nginx'] } } },
	'config.json handed out'
);
$delivered
	= $cmdb->deliver( { job_type => 'builder_config' }, { force => 1, allow_ports => 1, dry_run => 1 }, $host->id );
is_deeply(
	JSON->new->decode( MIME::Base64::decode_base64( $delivered->{files}{'config.json'} ) ),
	{ jails => { www => { ports => ['www/nginx'] } }, force => 1, allow_ports => 1 },
	'with force and its allow_ flags'
);
my $ensured = $cmdb->deliver( { job_type => 'ensure' }, { order => ['builder'] }, $host->id );
ok( defined( JSON->new->decode( MIME::Base64::decode_base64( $ensured->{files}{'configs.json'} ) )->{builder} ),
	'by ensure too' );
$system->update( { vars => { builder => { jails => { "caf\x{e9} \x{2713}" => {} } } } } );
$delivered = $cmdb->deliver( { job_type => 'builder_config' }, {}, $host->id );
is(
	MIME::Base64::decode_base64( $delivered->{files}{'config.json'} ),
	qq({"jails":{"caf\xC3\xA9 \xE2\x9C\x93":{}}}),
	'config.json handed out as UTF-8'
);
$ensured = $cmdb->deliver( { job_type => 'ensure' }, { order => ['builder'] }, $host->id );
is_deeply(
	JSON::decode_json( MIME::Base64::decode_base64( $ensured->{files}{'configs.json'} ) )->{builder},
	{ jails => { "caf\x{e9} \x{2713}" => {} } },
	'configs.json too'
);
ok( $cmdb->uses_cmdb( { job_type => 'builder_config' } ), 'it uses the CMDB' );
$system->update( { vars => { builder => ['not a hash'] } } );
like(
	$error_of->( sub { $cmdb->deliver( { job_type => 'builder_config' }, {}, $host->id ) } ),
	qr/has a builder var that is not valid, it is not a hash/,
	'only checked as a hash'
);

# never signed
like(
	$error_of->(
		sub {
			Monitoring::Sneck::DangerNoodle::Templates::signing_payload(
				name         => 'build',
				values       => { job_type => 'builder_config', job_details => {} },
				not_after    => time + 600,
				min_interval => 0,
				salt         => ''
			);
		}
	),
	qr/builder_config templates hand out each instance's CMDB builder config, so can not be signed/,
	'not signed by a template'
);

# its drift, as its agent works it out
{
	my $daemon = Monitoring::Sneck::DangerNoodle::Daemon->new( dn => $dn );
	$daemon->{schema} = $schema;
	$daemon->{jobs}   = $jobs;
	my $vars         = { builder => { jails => { www => {} } } };
	my $vars_sha256  = Digest::SHA::sha256_hex( JSON->new->utf8->canonical(1)->encode( $vars->{builder} ) );
	my $drift_report = sub {
		my (%opts) = @_;
		my $with_units = $report->(
			[ 'kernel',  'kernel_config',  'System::InvAndConf::Kernel::Config' ],
			[ 'builder', 'builder_config', 'System::InvAndConf::Builder::Config' ],
		);
		$with_units->{config_units}[1]{drift_sha256} = $opts{sha256};
		$with_units->{config_units}[1]{drift_error}  = $opts{error};
		$with_units->{unit_drift}                    = $opts{drift} // [];
		return $with_units;
	}; ## end $drift_report = sub
	my $statuses = sub {
		return [ map { join( ' ', $_->{kind}, $_->{name}, $_->{status}, $_->{why} // '' ) }
				$daemon->_instance_drift_rows( $host->id, $vars, only => ['builder'] ) ];
	};

	$inventory->apply( $host->id, $drift_report->(), 'test' );
	is_deeply(
		$statuses->(),
		['unit:builder builder unknown its agent has not checked the var as it is now, which a cmdb_push hands it'],
		'unknown before its agent checked it'
	);
	$inventory->apply(
		$host->id,
		$drift_report->(
			sha256 => $vars_sha256,
			drift  => [
				{ unit => 'builder', item => 'create jail www' },
				{ unit => 'builder', item => 'jail old', why => 'it is locked' }
			]
		),
		'test'
	);
	is_deeply(
		$statuses->(),
		[
			'unit:builder create jail www drift its agent would change it to match the var',
			'unit:builder jail old drift it is locked',
		],
		'what it would change, as drift'
	);
	is_deeply( [ Monitoring::Sneck::DangerNoodle::Jobs::verify_vars( 'builder_config', {} ) ],
		['builder'], 'its tasks verified by its own var' );
	is_deeply(
		[ Monitoring::Sneck::DangerNoodle::Jobs::verify_vars( 'ensure', { order => [ 'kernel', 'builder' ] } ) ],
		[ 'kernel', 'builder' ],
		'and as a ensure step'
	);
	ok( $daemon->_has_drift( $host->id, ['builder'] ), 'so --drifted targets it' );

	$inventory->apply( $host->id, $drift_report->( sha256 => $vars_sha256 ), 'test' );
	is_deeply( $statuses->(), ['unit:builder builder ok '], 'ok once there is none' );
	$vars->{builder}{jails}{db} = {};
	like(
		$statuses->()->[0],
		qr/unknown its agent has not checked the var as it is now/,
		'unknown once the var changed'
	);
	$inventory->apply( $host->id, $drift_report->( sha256 => $vars_sha256, error => 'builder.json is not valid, x' ),
		'test' );
	is_deeply(
		$statuses->(),
		['unit:builder builder unknown its agent could not plan it, builder.json is not valid, x'],
		'unknown when it could not be planned'
	);
}

# gone once no agent reports it
$inventory->apply( $host->id, $report->( [ 'kernel', 'kernel_config', 'System::InvAndConf::Kernel::Config' ] ),
	'test' );
is_deeply( $U->can('reported')->($schema), {}, 'no longer reported' );
like(
	$error_of->( sub { $jobs->validate_details( 'builder_config', {} ) } ),
	qr/unknown job type/,
	'and its jobs refused again'
);

# Closes every database handle while the server is still up, then stops
# it, as t/pg.t does, so cached statements do not fail in cleanup.
DBI->visit_handles(
	sub {
		my ( $handle, $info ) = @_;
		if ( $handle->{Type} eq 'db' ) {
			%{ $handle->{CachedKids} // {} } = ();
			$handle->disconnect;
		}
		return 1;
	}
);
undef $test_pg;

done_testing;
