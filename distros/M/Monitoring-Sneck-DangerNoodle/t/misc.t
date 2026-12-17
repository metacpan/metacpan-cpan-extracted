#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use Monitoring::Sneck::DangerNoodle;
use Monitoring::Sneck::DangerNoodle::Migrations;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::App;
use Monitoring::Sneck::DangerNoodle::App::Command;

my $key = Monitoring::Sneck::DangerNoodle::generate_key();
like( $key, qr/\A[0-9a-f]{64}\z/, 'generate_key' );
isnt( $key, Monitoring::Sneck::DangerNoodle::generate_key(), 'keys differ' );

my $hash = Monitoring::Sneck::DangerNoodle::hash_key($key);
ok( Monitoring::Sneck::DangerNoodle::key_matches( $key,        $hash ), 'key_matches' );
ok( !Monitoring::Sneck::DangerNoodle::key_matches( $key . 'x', $hash ), 'key_matches wrong key' );
ok( !Monitoring::Sneck::DangerNoodle::key_matches( $key,       undef ), 'key_matches undef hash' );

my $dir = tempdir( CLEANUP => 1 );
open( my $fh, '>', "$dir/good.yaml" ) or die $OS_ERROR;
print $fh qq{base_dir: "/tmp/dn"\nrun_timeout: 60\nadmin_groups: ["wheel"]\n};
close($fh);
my $dn = Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/good.yaml" );
is( $dn->config->{base_dir},       '/tmp/dn',               'config base_dir' );
is( $dn->config->{run_timeout},    60,                      'config run_timeout' );
is( $dn->config->{lost_grace},     900,                     'config default' );
is( $dn->results_dir( 3, 7 ),      '/tmp/dn/results/3-7',   'results_dir' );
is( $dn->config->{access_log_dir}, '/var/log/dangernoodle', 'config access_log_dir default' );

open( $fh, '>', "$dir/log.yaml" ) or die $OS_ERROR;
print $fh qq{access_log_dir: ""\n};
close($fh);
is( Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/log.yaml" )->config->{access_log_dir},
	'', 'access_log_dir off' );
open( $fh, '>', "$dir/log2.yaml" ) or die $OS_ERROR;
print $fh qq{access_log_dir: ["/var/log"]\n};
close($fh);
ok( !eval { Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/log2.yaml" ); 1 },
	'access_log_dir must be a string' );

is( $dn->config->{$_}, 365, 'config ' . $_ . ' default' ) foreach (@Monitoring::Sneck::DangerNoodle::PRUNE_SETTINGS);
open( $fh, '>', "$dir/prune.yaml" ) or die $OS_ERROR;
print $fh qq{prune_jobs: 0\nprune_history: 30\n};
close($fh);
my $pruning = Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/prune.yaml" )->config;
is( $pruning->{prune_jobs},    0,  'prune setting 0' );
is( $pruning->{prune_history}, 30, 'prune setting' );
open( $fh, '>', "$dir/prune2.yaml" ) or die $OS_ERROR;
print $fh qq{prune_scores: -1\n};
close($fh);
ok( !eval { Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/prune2.yaml" ); 1 },
	'prune setting must be days' );

is( $dn->config->{cmdb_push}, 1, 'config cmdb_push default' );
open( $fh, '>', "$dir/push.yaml" ) or die $OS_ERROR;
print $fh qq{cmdb_push: false\n};
close($fh);
is( Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/push.yaml" )->config->{cmdb_push},
	0, 'cmdb_push false is 0, as "false" is true to Perl' );

is( $dn->config->{offline_after},      600,                               'config offline_after default' );
is( $dn->config->{secret_key_file},    '/var/db/dangernoodle/secrets.key', 'config secret_key_file default' );
is( $dn->config->{cmdb_dir},           '',                                 'config cmdb_dir default' );
is( $dn->config->{cmdb_sync_interval}, 0,                                  'config cmdb_sync_interval default' );
is( $dn->config->{syslog_facility},    'daemon',                           'config syslog_facility default' );
is( $dn->config->{syslog_ident},       'dangernoodle',                     'config syslog_ident default' );
open( $fh, '>', "$dir/syslog.yaml" ) or die $OS_ERROR;
print $fh qq{syslog_facility: "kern"\n};
close($fh);
ok( !eval { Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/syslog.yaml" ); 1 }, 'bad syslog facility' );
open( $fh, '>', "$dir/offline.yaml" ) or die $OS_ERROR;
print $fh qq{poll_interval: 30\noffline_after: 90\n};
close($fh);
is( Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/offline.yaml" )->config->{offline_after},
	90, 'offline_after three times poll_interval' );
open( $fh, '>', "$dir/offline2.yaml" ) or die $OS_ERROR;
print $fh qq{offline_after: 120\n};
close($fh);
ok( !eval { Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/offline2.yaml" ); 1 },
	'offline_after under three times poll_interval' );

# unsigned_job_types takes every job type there is
open( $fh, '>', "$dir/unsigned.yaml" ) or die $OS_ERROR;
print $fh 'unsigned_job_types: ['
	. join( ', ', map { '"' . $_ . '"' } sort( keys(%Monitoring::Sneck::DangerNoodle::Jobs::JOB_TYPES) ) ) . "]\n";
close($fh);
is_deeply(
	[
		sort(
			@{ Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/unsigned.yaml" )
					->config->{unsigned_job_types}
			} )
	],
	[ sort( keys(%Monitoring::Sneck::DangerNoodle::Jobs::JOB_TYPES) ) ],
	'unsigned_job_types takes every job type'
);
open( $fh, '>', "$dir/unsigned2.yaml" ) or die $OS_ERROR;
print $fh qq{unsigned_job_types: ["nope"]\n};
close($fh);
ok( !eval { Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/unsigned2.yaml" ); 1 },
	'unsigned_job_types refuses unknown types' );

my $command = 'Monitoring::Sneck::DangerNoodle::App::Command';
is( $command->parse_age('90'),    90,      'parse_age seconds' );
is( $command->parse_age('2h'),    7200,    'parse_age hours' );
is( $command->parse_age('1d12h'), 129600,  'parse_age mixed' );
is( $command->parse_age('2w'),    1209600, 'parse_age weeks' );
ok( !eval { $command->parse_age('2x'); 1 }, 'parse_age bad unit' );
ok( !eval { $command->parse_age('0h'); 1 }, 'parse_age zero' );
ok( !eval { $command->parse_age('');   1 }, 'parse_age empty' );
is( $command->format_age(273600), '3d4h',   'format_age' );
is( $command->format_age(750),    '12m30s', 'format_age minutes' );
is( $command->format_age(0),      '0s',     'format_age zero' );
is( $command->format_age(undef),  '',       'format_age undef' );

my $csv_field = \&Monitoring::Sneck::DangerNoodle::App::Command::_csv_field;
is( $csv_field->('plain'),             'plain',                 'csv plain' );
is( $csv_field->('say "hi", then go'), '"say ""hi"", then go"', 'csv quoted' );
is( $csv_field->(' padded'),           '" padded"',             'csv leading space' );
is( $csv_field->(undef),               '',                      'csv undef' );
like( $command->time_from_age('2h'), qr/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\z/, 'time_from_age age' );
is( $command->time_from_age('2026-10-01'), '2026-10-01', 'time_from_age passes times on' );
ok( $command->time_from_age( '1h', 1 ) gt $command->time_from_age('1h'), 'time_from_age future' );

open( $fh, '>', "$dir/bad.yaml" ) or die $OS_ERROR;
print $fh qq{nope: 1\n};
close($fh);
ok( !eval { Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/bad.yaml" ); 1 }, 'unknown config key' );

open( $fh, '>', "$dir/bad2.yaml" ) or die $OS_ERROR;
print $fh qq{run_timeout: -1\n};
close($fh);
ok( !eval { Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/bad2.yaml" ); 1 }, 'bad timeout' );

ok( !eval { Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/missing.yaml" ); 1 }, 'missing given config' );

# writes a config file and returns the object for it, or undef and the error in $EVAL_ERROR
my $config_count = 0;
my $dn_for       = sub {
	my ($yaml) = @_;
	my $file = $dir . '/pg' . ++$config_count . '.yaml';
	open( my $config_fh, '>', $file ) or die $OS_ERROR;
	print $config_fh $yaml;
	close($config_fh);
	return eval { Monitoring::Sneck::DangerNoodle->new( config_file => $file ) };
};

my $pg = $dn_for->('')->pg;
is( $pg->dsn,      'dbi:Pg:dbname=dangernoodle', 'pg default dsn' );
is( $pg->username, 'dangernoodle',               'pg default user' );

$pg = $dn_for->(qq{pg: "postgresql://someone:pw\@db.example.org:5433/other"\n})->pg;
is( $pg->dsn, 'dbi:Pg:dbname=other;host=db.example.org;port=5433', 'pg url dsn' );
is_deeply( [ $pg->username, $pg->password ], [ 'someone', 'pw' ], 'pg url user and pass' );

$pg = $dn_for->(qq{pg_host: "db.example.org"\n})->pg;
is( $pg->dsn, 'dbi:Pg:dbname=dangernoodle;host=db.example.org', 'pg_host only dsn' );
is_deeply( [ $pg->username, $pg->password ], [ 'dangernoodle', '' ], 'pg_host only user and pass' );

$pg = $dn_for->(qq{pg_port: 5433\n})->pg;
is( $pg->dsn, 'dbi:Pg:dbname=dangernoodle;port=5433', 'pg_port only dsn' );

my $all_yaml
	= qq{pg_host: "::1"\npg_port: 5433\npg_user: "someone"\npg_pass: "p\@ss;word w/ space"\npg_database: "other"\n};
$pg = $dn_for->($all_yaml)->pg;
is( $pg->dsn, 'dbi:Pg:dbname=other;host=::1;port=5433', 'pg_* all dsn' );
is_deeply( [ $pg->username, $pg->password ], [ 'someone', 'p@ss;word w/ space' ], 'pg_* all user and pass' );

foreach my $bad (
	[ qq{pg: "postgresql:///x"\npg_host: "db.example.org"\n}, qr/can not both be used/,   'pg and pg_*' ],
	[ qq{pg_port: 0\n},                                       qr/"pg_port"/,              'pg_port 0' ],
	[ qq{pg_port: 65536\n},                                   qr/"pg_port"/,              'pg_port too big' ],
	[ qq{pg_port: "54x"\n},                                   qr/"pg_port"/,              'pg_port not a number' ],
	[ qq{pg_host: "db;port=1"\n},                             qr/"pg_host"/,              'pg_host semicolon' ],
	[ qq{pg_database: "my db"\n},                             qr/"pg_database"/,          'pg_database space' ],
	[ qq{pg_user: ""\n},                                      qr/"pg_user"/,              'pg_user empty' ],
	[ qq{pg: ""\n},                                           qr/"pg"/,                   'pg empty' ],
	[ qq{pg_pass:\n},                                         qr/"pg_pass" has no value/, 'setting with no value' ],
	[ qq{- pg\n},                                             qr/not a mapping/,          'top level not a mapping' ],
	[ qq{admin_users: &users [ "root" ]\nadmin_groups: *users\n}, qr/is a alias/,             'alias' ],
	[ qq{pg: "postgresql:///x"\n---\npg: "postgresql:///y"\n},    qr/more than one document/, 'two documents' ],
	[ qq{pg_port: 5433\npg_port: 5434\n}, qr/duplicate key 'pg_port'/,                 'a setting given twice' ],
	[ qq{base_dir: [ "/x" ]\n},           qr/"base_dir" in the config must be a path/, 'base_dir a list' ],
	[ qq{socket: true\n},                 qr/"socket" in the config must be a path/,   'socket a boolean' ],
	[ qq{run_timeout: true\n},            qr/"run_timeout" in the config/,             'a number setting given true' ],
	[ qq{prune_jobs: false\n},            qr/"prune_jobs" in the config/,              'a number setting given false' ],
	[ qq{pg_port: true\n},                qr/"pg_port" in the config/,                 'pg_port a boolean' ],
	)
{
	ok( !defined( $dn_for->( $bad->[0] ) ), 'refused ' . $bad->[2] );
	like( $EVAL_ERROR, $bad->[1], 'error for ' . $bad->[2] );
} ## end foreach my $bad ( [ qq{pg: "postgresql:///x"\npg_host: "db.example.org"\n}...])

my $app = Monitoring::Sneck::DangerNoodle::App->new;
foreach my $help_args ( [qw(slug list --help)], [qw(slug -h)], [qw(--help slug)], [qw(-j slug list -h)] ) {
	my ( $command, $global, @rest ) = $app->get_command( @{$help_args} );
	is_deeply(
		[ $command, @rest ],
		[ 'help',   grep { !/\A-/ } @{$help_args} ],
		'help for ' . join( ' ', @{$help_args} )
	);
}
my ( $command_name, $global_opts, @command_args ) = $app->get_command(qw(slug list -- -h));
is_deeply( [ $command_name, @command_args ], [qw(slug list -- -h)], '-h after -- is left alone' );

{
	require Monitoring::Sneck::DangerNoodle::Inventory;
	require Monitoring::Sneck::DangerNoodle::App::Command::inventory;
	my @shown  = Monitoring::Sneck::DangerNoodle::App::Command::inventory::show_types();
	my %shown  = map { $_ => 1 } @shown;
	my @hidden = grep { !$shown{$_} && !/\A(?:oslvm_)?(?:packages|vulnerabilities)\z/ }
		Monitoring::Sneck::DangerNoodle::Inventory::types();
	is_deeply( \@hidden, [], 'inventory show prints every type but packages and vulnerabilities' );
	is( scalar(@shown), scalar( keys(%shown) ), 'each once' );
	ok( !$shown{system}, 'system printed as a row, not a table' );

	# a section added to System::InvAndConf, without columns here
	my $columns = Monitoring::Sneck::DangerNoodle::App::Command::inventory->can('_type_columns');
	no warnings 'once';
	local $Monitoring::Sneck::DangerNoodle::Inventory::TYPES{new_rows}
		= { fields => { name => 'text', size => 'bigint' } };
	is_deeply( [ $columns->( 'new_rows', [] ) ], [qw(key name size)], 'a type without columns, by its fields' );
	ok( ( grep { $_ eq 'new_rows' } Monitoring::Sneck::DangerNoodle::App::Command::inventory::show_types() ),
		'and shown' );
	is( ( $columns->( 'cpus', [] ) )[1], 'vendor', 'columns given kept' );
}
is( Monitoring::Sneck::DangerNoodle::Migrations->latest, 1, 'latest migration' );

done_testing;
