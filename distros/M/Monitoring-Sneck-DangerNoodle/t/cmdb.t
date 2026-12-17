#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Spec;
use JSON         ();
use MIME::Base64 ();
use Monitoring::Sneck::DangerNoodle::CMDB;
use Monitoring::Sneck::DangerNoodle::ManagedFiles;
use Monitoring::Sneck::DangerNoodle::Schema;

my $validate = \&Monitoring::Sneck::DangerNoodle::CMDB::validate_path;

foreach my $good (
	'$slug/$conf_type/$instance.$conf_ext',              '$conf_type/$system.$conf_ext',
	'${slug}/${group}/$conf_type/${instance}.$conf_ext', 'cmdbs/$slug-confs/$conf_type/$instance.json'
	)
{
	is_deeply( [ $validate->($good) ], [], 'valid path: ' . $good );
}

foreach my $bad (
	[ '',                                        'must be a path' ],
	[ '/$slug/$conf_type/$instance.$conf_ext',   'relative' ],
	[ '$slug/$conf_type/$host.$conf_ext',        'unknown placeholder \$host' ],
	[ '$slug/$conf_type/$instance.$conf_ext$',   'a \$ not starting' ],
	[ '$slug/json_confs/$instance.json',         '\$conf_type or \$conf_ext' ],
	[ '$slug/$conf_type/web.$conf_ext',          '\$instance or \$system' ],
	[ '$slug$instance/$conf_type.$conf_ext',     'need something between' ],
	[ '$slug//$conf_type/$instance.$conf_ext',   'empty' ],
	[ '$slug/../$conf_type/$instance.$conf_ext', '"\.\."' ],
	)
{
	my @errors = $validate->( $bad->[0] );
	like( join( '; ', @errors ), qr/$bad->[1]/, 'invalid path: ' . $bad->[0] );
} ## end foreach my $bad ( [ '', 'must be a path' ], [ '/$slug/$conf_type/$instance.$conf_ext'...])

my @tokens = Monitoring::Sneck::DangerNoodle::CMDB::_parse_path('$slug/$conf_type/$instance.$conf_ext');
my $regex  = Monitoring::Sneck::DangerNoodle::CMDB::_path_regex( \@tokens, 'json' );
ok( 'foo/json_confs/web0.json' =~ $regex, 'regex matches the json path' );
is_deeply( {%LAST_PAREN_MATCH}, { slug => 'foo', instance => 'web0' }, 'regex captures slug and instance' );
ok( 'foo/yaml_confs/web0.yaml'     !~ $regex, 'json regex skips yaml' );
ok( 'foo/bar/json_confs/web0.json' !~ $regex, 'captures do not cross dirs' );
is( Monitoring::Sneck::DangerNoodle::CMDB::_fill_path( \@tokens, 'shell', { slug => 'foo', instance => 'web0' } ),
	'foo/shell_confs/web0.sh', 'fill path for shell' );

my $repeat = Monitoring::Sneck::DangerNoodle::CMDB::_path_regex(
	[ Monitoring::Sneck::DangerNoodle::CMDB::_parse_path('$slug/$conf_type/$slug-$instance.$conf_ext') ], 'json' );
ok( 'foo/json_confs/foo-web0.json' =~ $repeat, 'repeated placeholder matches the same' );
ok( 'foo/json_confs/bar-web0.json' !~ $repeat, 'repeated placeholder must match the same' );

# full names from vars
my $full_name_of = sub {
	my ( $vars, $config ) = @_;
	my $full_name = eval { Monitoring::Sneck::DangerNoodle::CMDB::system_full_name( $vars, $config // {} ) };
	return $full_name // 'error: ' . $EVAL_ERROR;
};
is( $full_name_of->( { SLUG => 'foo', GROUP => 'web', INSTANCE => 'web0' } ),
	'foo:web:web0', 'full name from SLUG, GROUP, INSTANCE' );
is( $full_name_of->( { DN_FULL_NAME => 'foo:db:web0', SLUG => 'foo', GROUP => 'web', INSTANCE => 'web0' } ),
	'foo:db:web0', 'DN_FULL_NAME wins' );
like( $full_name_of->( { SLUG => 'foo', INSTANCE => 'web0' } ), qr/has no DN_FULL_NAME and no GROUP/,
	'a part missing' );
like( $full_name_of->( { DN_FULL_NAME => 'foo:web0' } ), qr/not in the form/, 'DN_FULL_NAME not a full name' );
like( $full_name_of->( { DN_FULL_NAME => { x => 1 } } ), qr/DN_FULL_NAME is not a string/,
	'DN_FULL_NAME not a string' );
like(
	$full_name_of->( { SLUG => 'foo', GROUP => [], INSTANCE => 'web0' } ),
	qr/GROUP is not a string/,
	'part not a string'
);
like(
	$full_name_of->( { SLUG => 'foo', GROUP => 'we b', INSTANCE => 'web0' } ),
	qr/invalid name "we b"/,
	'part not a name'
);
my %mapped = ( cmdb_full_name_var => 'FQ', cmdb_slug_var => 'S', cmdb_group_var => 'G', cmdb_instance_var => 'I' );
is(
	$full_name_of->(
		{ S => 'foo', G => 'web', I => 'web0', SLUG => 'x', GROUP => 'x', INSTANCE => 'x' }, \%mapped
	),
	'foo:web:web0',
	'mapped part vars'
);
is( $full_name_of->( { FQ => 'foo:db:db0', DN_FULL_NAME => 'x:x:x' }, \%mapped ), 'foo:db:db0',
	'mapped full name var' );

my @instances = (
	{ id => 1, slug => 'foo', group => 'web', instance => 'web0', full_name => 'foo:web:web0' },
	{ id => 2, slug => 'foo', group => 'db',  instance => 'db0',  full_name => 'foo:db:db0' },
	{ id => 3, slug => 'bar', group => 'web', instance => 'web0', full_name => 'bar:web:web0' },
	{ id => 4, slug => 'baz', group => 'web', instance => 'app0', full_name => 'baz:web:app0' },
	{ id => 5, slug => 'baz', group => 'db',  instance => 'app0', full_name => 'baz:db:app0' },
);

# sync, against a temp CMDB and a stub schema
{

	package Stub::Row;
	sub new      { my ( $class, %values ) = @_; return bless {%values}, $class }
	sub id       { return $_[0]{id} }
	sub hostname { return $_[0]{hostname} }

	package Stub::ResultSet;
	sub new    { my ( $class, %values ) = @_; return bless {%values}, $class }
	sub all    { return @{ $_[0]{rows} } }
	sub find   { return undef }
	sub create { push( @{ $_[0]{created} }, $_[1] ); return }

	package Stub::Schema;
	sub new            { my ( $class, %values ) = @_; return bless {%values}, $class }
	sub txn_do         { return $_[1]->() }
	sub set_changed_by { return }
	sub resultset      { return $_[0]{ $_[1] } }
	# The real ones, on top of this txn_do.
	*txn_by      = \&Monitoring::Sneck::DangerNoodle::Schema::txn_by;
	*txn_dry_run = \&Monitoring::Sneck::DangerNoodle::Schema::txn_dry_run;

	package Stub::Jobs;

	sub new {
		my ( $class, $instances ) = @_;
		return bless { instances => $instances }, $class;
	}
	sub instances { return $_[0]{instances} }
}

my $dir   = tempdir( CLEANUP => 1 );
my %files = (
	'foo/json_confs/web0.json'   => '{"ROLE":"web","SLUG":"foo","GROUP":"web","INSTANCE":"web0"}',
	'foo/yaml_confs/web0.yaml'   => "ROLE: web\n",
	'foo/json_confs/db0.json'    => '{"DN_FULL_NAME":"foo:db:db0","services":{"state":{"nginx":"running"}}}',
	'bar/json_confs/web0.json'   => '{"DN_FULL_NAME":"bar:web:web0","files":{"etc/motd":{"source":"motd"}}}',
	'bar/json_confs/gone.json'   => '{"DN_FULL_NAME":"bar:web:gone","packages":{"state":{"nginx":"installed"}}}',
	'bar/json_confs/bad.json'    => '[1]',
	'bar/json_confs/noname.json' => '{"ROLE":"none"}',
	'bar/json_confs/-x.json'     => '{}',
	'.git/json_confs/web0.json'  => '{}',
	'baz/json_confs/app0.json'   => '{"DN_FULL_NAME":"baz:db:app0","SLUG":"baz","GROUP":"web","INSTANCE":"app0"}',
	'baz/json_confs/one.json'    => '{"DN_FULL_NAME":"baz:web:app0"}',
	'baz/json_confs/two.json'    => '{"SLUG":"baz","GROUP":"web","INSTANCE":"app0"}',
	'foo/json_confs/notes.txt'   => 'not a config',
);
foreach my $path ( keys(%files) ) {
	my $full = File::Spec->catfile( $dir, split( m{/}, $path ) );
	make_path( ( File::Spec->splitpath($full) )[1] );
	open( my $handle, '>', $full ) or die($OS_ERROR);
	print {$handle} $files{$path};
	close($handle);
}

{

	package Stub::Stored;
	sub new         { my ( $class, %values ) = @_; return bless {%values}, $class }
	sub full_name   { return $_[0]{full_name} }
	sub instance_id { return undef }
	sub vars        { return {} }
	sub delete      { $_[0]{deleted} = 1; return }
}
my $stored  = Stub::Stored->new( full_name => 'old:web:old0' );
my $systems = Stub::ResultSet->new( rows => [$stored], created => [] );
my $schema  = Stub::Schema->new( CmdbSystem => $systems );
my $cmdb    = Monitoring::Sneck::DangerNoodle::CMDB->new(
	schema => $schema,
	config => { cmdb_dir => $dir, cmdb_path => '$slug/$conf_type/$instance.$conf_ext', cmdb_push => 0 },
	jobs   => Stub::Jobs->new( \@instances ),
);
my $report = $cmdb->sync;

is_deeply(
	[ sort( @{ $report->{added} } ) ],
	[ 'bar:web:gone', 'bar:web:web0', 'baz:db:app0', 'foo:db:db0', 'foo:web:web0' ],
	'sync adds systems by full name, skipping bad names, dot dirs, and duplicates'
);
is_deeply(
	[ sort( @{ $report->{matched} } ) ],
	[ 'bar:web:web0', 'baz:db:app0', 'foo:db:db0', 'foo:web:web0' ],
	'sync matches by full name, DN_FULL_NAME winning'
);
is_deeply(
	$report->{unmatched},
	[ { system => 'bar:web:gone', note => 'is not a instance' } ],
	'sync leaves systems no instance has unmatched'
);
is_deeply(
	{ map { $_->{system} => $_->{error} } @{ $report->{errors} } },
	{
		'bar/json_confs/bad.json'    => 'is not a JSON object',
		'bar/json_confs/noname.json' => 'has no DN_FULL_NAME and no SLUG',
		'baz:web:app0'               => 'is the full name of baz/json_confs/one.json, baz/json_confs/two.json',
	},
	'sync reports bad JSON, no full name, and duplicates'
);
ok( !$stored->{deleted}, 'a config without a full name keeps every system' );
is_deeply( $report->{removed}, [], 'so none are removed' );
my ($web0) = grep { $_->{full_name} eq 'foo:web:web0' } @{ $systems->{created} };
is( $web0->{yaml}, "ROLE: web\n", 'sync reads the other formats via the path' );

is_deeply( [ map { $_->{system} } @{ $report->{invalid_services} } ], ['foo:db:db0'], 'sync reports bad services' );
like( $report->{invalid_services}[0]{error}, qr/state of nginx "running" is not/, 'saying why' );
is_deeply( [ map { $_->{system} } @{ $report->{invalid_packages} } ], ['bar:web:gone'], 'sync reports bad packages' );
like(
	$report->{invalid_packages}[0]{error},
	qr/state of nginx "installed" is not absent, held, latest, present/,
	'saying why'
);
is_deeply( [ map { $_->{system} } @{ $report->{invalid_files} } ], ['bar:web:web0'], 'sync reports bad files' );
like( $report->{invalid_files}[0]{error}, qr/path "etc\/motd" is not absolute/, 'saying why' );

unlink( map { File::Spec->catfile( $dir, split( m{/}, $_ ) ) } qw(bar/json_confs/bad.json bar/json_confs/noname.json) );
$report = $cmdb->sync;
is_deeply( $report->{removed}, ['old:web:old0'], 'every config named, gone systems removed' );
ok( $stored->{deleted}, 'and deleted' );

# services
my $V = \&Monitoring::Sneck::DangerNoodle::CMDB::validate_services;
is_deeply(
	[
		$V->(
			{
				vars => {
					nginx => {
						nginx_flags    => '-q',
						nginx_profiles => undef,
						port           => 8080
					}
				},
				state => { nginx => 'enabled_started', sshd => undef }
			}
		)
	],
	[],
	'valid services, null unsets, numbers fine'
);
is_deeply( [ $V->( [] ) ], ['it is not a hash'], 'not a hash' );
like( join( ',', $V->( { other => 1 } ) ),                           qr/unknown key "other"/, 'unknown key' );
like( join( ',', $V->( { vars  => { nginx => { 'a-b' => 1 } } } ) ), qr/var name "a-b"/,      'bad var name' );
like(
	join( ',', $V->( { vars => { nginx => { a => JSON::true() } } } ) ),
	qr/string, a number, or null/,
	'no booleans'
);
like( join( ',', $V->( { vars => { nginx   => { a => '$(x)' } } } ) ), qr/may not have/,         'bad value' );
like( join( ',', $V->( { vars => { '--now' => {} } } ) ),              qr/service name "--now"/, 'bad service' );
like( join( ',', $V->( { vars => { nginx   => 1 } } ) ), qr/vars of nginx is not a hash/,        'vars not a hash' );
is_deeply( [ $V->( { any_var => { mongod => JSON::true(), nginx => JSON::false(), redis => 1, sshd => undef } } ) ],
	[], 'any_var, true, false, 1, or null' );
like( join( ',', $V->( { any_var => ['mongod'] } ) ), qr/any_var is not a hash/, 'any_var not a hash' );
like(
	join( ',', $V->( { any_var => { mongod => 'yes' } } ) ),
	qr/any_var of mongod is not true or false/,
	'any_var not a bool'
);
like( join( ',', $V->( { any_var => { '--now' => 1 } } ) ), qr/service name "--now"/, 'any_var bad service' );

my $drift = Monitoring::Sneck::DangerNoodle::CMDB::service_drift(
	state => {
		nginx   => 'enabled_started',
		cron    => 'enabled',
		telnetd => 'disabled_stopped',
		cups    => 'stopped',
		udev    => 'enabled',
		dovecot => 'started',
		ignored => undef,
	},
	services => [
		{ name => 'nginx',        enabled => 1,     running => 0 },
		{ name => 'cron.service', enabled => 1,     running => 1 },
		{ name => 'cups',         enabled => 0,     running => 1 },
		{ name => 'udev',         enabled => undef, running => 1 },
	],
	known => 1,
);
is_deeply(
	{ map { $_->{service} => [ $_->{status}, $_->{why} ] } @{$drift} },
	{
		cron    => [ 'ok',      undef ],
		cups    => [ 'drift',   'running' ],
		dovecot => [ 'drift',   'not running' ],
		nginx   => [ 'drift',   'not running' ],
		telnetd => [ 'ok',      undef ],
		udev    => [ 'unknown', 'enabled not known' ],
	},
	'drift: matched with .service, absent taken as disabled and stopped, null left out'
);
is(
	Monitoring::Sneck::DangerNoodle::CMDB::service_drift(
		state    => { a => 'enabled' },
		services => [],
		known    => 0
	)->[0]{status},
	'unknown',
	'no inventory services is unknown'
);

# service vars against the vars in the inventory
my $var_drift = Monitoring::Sneck::DangerNoodle::CMDB::service_var_drift(
	vars => {
		nginx => {
			nginx_flags    => '-q',
			nginx_profiles => undef,
			nginx_workers  => 4,
			nginx_password => 'hunter2',
			nginx_enable   => undef,
		},
		cron    => { cron_flags    => '-s' },
		telnetd => { telnetd_flags => '-x' },
		bad     => 'not a hash',
	},
	services => [
		{
			name        => 'nginx',
			vars        => { nginx_flags => '-c /x', nginx_workers => '4', nginx_enable => 'YES' },
			hidden_vars => 'nginx_password'
		},
		{ name => 'cron.service', vars => undef, hidden_vars => undef },
	],
	known => 1,
);
is_deeply(
	{ map { $_->{service} . '|' . $_->{var} => [ $_->{status}, $_->{why}, $_->{have} ] } @{$var_drift} },
	{
		'nginx|nginx_flags'     => [ 'drift',   'is -c /x',                     '-c /x' ],
		'nginx|nginx_profiles'  => [ 'ok',      undef,                          undef ],
		'nginx|nginx_workers'   => [ 'ok',      undef,                          '4' ],
		'nginx|nginx_password'  => [ 'unknown', 'hidden by the agent',          undef ],
		'nginx|nginx_enable'    => [ 'drift',   'is YES',                       'YES' ],
		'cron|cron_flags'       => [ 'unknown', 'no vars in the inventory',     undef ],
		'telnetd|telnetd_flags' => [ 'unknown', 'service not in the inventory', undef ],
	},
	'var drift: values compared as strings, null means unset, hidden and missing are unknown'
);
is_deeply(
	[ map { $_->{var} } @{$var_drift} ],
	[qw(cron_flags nginx_enable nginx_flags nginx_password nginx_profiles nginx_workers telnetd_flags)],
	'var drift sorted by service then var'
);
is(
	Monitoring::Sneck::DangerNoodle::CMDB::service_var_drift(
		vars     => { a => { b => 'c' } },
		services => [],
		known    => 0
	)->[0]{why},
	'no services in the inventory',
	'no inventory services is unknown for vars too'
);

ok( $cmdb->uses_cmdb( { job_type  => 'service_config' } ), 'service_config always uses the CMDB' );
ok( !$cmdb->uses_cmdb( { job_type => 'service' } ),        'service does not' );
{

	package Stub::System;
	sub new       { my ( $class, %values ) = @_; return bless {%values}, $class }
	sub full_name { return $_[0]{full_name} }
	sub vars      { return $_[0]{vars} }
}
{
	no warnings 'redefine';
	my $services = {
		state => { nginx => 'enabled_started' },
		vars  => { nginx => { nginx_flags => '-q' } }
	};
	local *Monitoring::Sneck::DangerNoodle::CMDB::system_for = sub {
		return Stub::System->new(
			full_name => 'foo:web:web0',
			vars      => { services => $services }
		);
	};
	my $delivered = $cmdb->deliver( { job_type => 'service_config' }, { dry_run => 1 }, 1 );
	is_deeply( JSON->new->decode( MIME::Base64::decode_base64( $delivered->{files}{'config.json'} ) ),
		$services, 'services handed out as config.json' );
	is( $delivered->{dry_run}, 1, 'details kept' );
	$services->{state}{nginx} = 'running';
	ok( !eval { $cmdb->deliver( { job_type => 'service_config' }, {}, 1 ); 1 }, 'bad services refused at pickup' );
	like( $EVAL_ERROR, qr/services var that is not valid/, 'saying why' );

	ok( $cmdb->uses_cmdb( { job_type => 'files_deploy' } ), 'files_deploy always uses the CMDB' );
	my $deploy = { files => [ { path => '/etc/motd', state => 'absent' } ] };
	local *Monitoring::Sneck::DangerNoodle::ManagedFiles::instance_vars = sub { return { instance => 'web0' } };
	local *Monitoring::Sneck::DangerNoodle::ManagedFiles::build_deploy  = sub { return $deploy };
	$delivered = $cmdb->deliver( { job_type => 'files_deploy' }, { force => 1 }, 1 );
	is_deeply( JSON->new->decode( MIME::Base64::decode_base64( $delivered->{files}{'config.json'} ) ),
		{ %{$deploy}, force => 1 }, 'files handed out as config.json, with force' );
	local *Monitoring::Sneck::DangerNoodle::ManagedFiles::build_deploy = sub { die("the template x is not synced\n") };
	ok( !eval { $cmdb->deliver( { job_type => 'files_deploy' }, {}, 1 ); 1 }, 'files that can not be built refused' );
	like( $EVAL_ERROR, qr/could not be built, the template x is not synced/, 'saying why' );
}

# packages
my $VP = \&Monitoring::Sneck::DangerNoodle::CMDB::validate_packages;
is_deeply(
	[
		$VP->(
			{
				state => { sudo => 'present', curl => 'latest' },
				jails => {
					www => { state => { nginx => 'held', telnetd => 'absent' } }
				}
			}
		)
	],
	[],
	'valid packages'
);
foreach my $bad (
	[ [], qr/not a hash/ ],
	[ { packages => {} },                                         qr/unknown key "packages"/ ],
	[ { state    => [] },                                         qr/state is not a hash/ ],
	[ { state    => { '-y' => 'present' } },                      qr/package name "-y" is not valid/ ],
	[ { state    => { curl => undef } },                          qr/state of curl "null" is not/ ],
	[ { state    => { curl => 'installed' } },                    qr/state of curl "installed"/ ],
	[ { jails    => [] },                                         qr/jails is not a hash/ ],
	[ { jails    => { '-j' => {} } },                             qr/jail name "-j" is not valid/ ],
	[ { jails    => { www => [] } },                              qr/jail www is not a hash/ ],
	[ { jails    => { www => { x => 1 } } },                      qr/jail www has a unknown key "x"/ ],
	[ { jails    => { www => { state => { curl => 'gone' } } } }, qr/state of curl in jail www "gone"/ ],
	)
{
	like( join( '; ', $VP->( $bad->[0] ) ), $bad->[1], 'invalid packages: ' . $bad->[1] );
} ## end foreach my $bad ( [ [], qr/not a hash/ ], [ { packages...}])

my $package_drift = sub {
	my (%opts) = @_;
	return {
		map { $_->{package} => [ $_->{status}, $_->{why}, $_->{have} ] } @{
			Monitoring::Sneck::DangerNoodle::CMDB::package_drift(
				known => 1,
				%opts
			)
		}
	};
}; ## end $package_drift = sub
is_deeply(
	$package_drift->(
		state => {
			sudo    => 'present',
			zsh     => 'present',
			curl    => 'latest',
			openssl => 'latest',
			bash    => 'latest',
			nginx   => 'held',
			redis   => 'held',
			telnetd => 'absent',
			ftpd    => 'absent',
		},
		packages => [
			{ name => 'sudo',    version => '1.9', update_version => '' },
			{ name => 'curl',    version => '8.9', update_version => '8.10' },
			{ name => 'openssl', version => '3.5', update_version => '' },
			{ name => 'bash',    version => '5.2', update_version => undef },
			{ name => 'nginx',   version => '1.26' },
			{ name => 'redis',   version => '7.4' },
			{ name => 'telnetd', version => '1' },
		],
		holds => [ 'nginx', 'sudo' ],
	),
	{
		sudo    => [ 'ok',      undef,                       'installed 1.9, held' ],
		zsh     => [ 'drift',   'not installed',             'not installed' ],
		curl    => [ 'drift',   'update to 8.10 pending',    'installed 8.9' ],
		openssl => [ 'ok',      undef,                       'installed 3.5' ],
		bash    => [ 'unknown', 'pending updates not known', 'installed 5.2' ],
		nginx   => [ 'ok',      undef,                       'installed 1.26, held' ],
		redis   => [ 'drift',   'not held',                  'installed 7.4' ],
		telnetd => [ 'drift',   'installed',                 'installed 1' ],
		ftpd    => [ 'ok',      undef,                       'not installed' ],
	},
	'package drift, by state'
);
is(
	Monitoring::Sneck::DangerNoodle::CMDB::package_drift(
		state    => { curl => 'present' },
		packages => [],
		known    => 0
	)->[0]{status},
	'unknown',
	'no inventory packages is unknown'
);

# language modules, versions, mappings, and manual installs
is_deeply(
	[
		$VP->(
			{
				state    => { 'python:requests' => 'latest', 'perl:JSON::XS' => 'present', apache => 'latest' },
				versions => { python => [ '3.11', '3.12' ], php => '8.3' },
				mapping  => { apache => { freebsd => 'apache24', debian => 'apache2', 'rhel/10' => '~' } },
				manual   => 'unexpected',
				jails    => { www => { state => { 'php:intl' => 'present' }, versions => { php => '8.2' } } },
			}
		)
	],
	[],
	'valid packages with modules, versions, mapping, and manual'
);
foreach my $bad (
	[ { versions => { ruby => '3.3' } },                    qr/versions has "ruby", only python and php/ ],
	[ { versions => { python => 'new' } },                  qr/versions\.python "new" is not like 3\.12/ ],
	[ { versions => { python => [] } },                     qr/versions\.python is empty/ ],
	[ { mapping  => { apache => 'apache2' } },              qr/mapping of apache is not a hash/ ],
	[ { mapping  => { apache => { 'Debian 13' => 'x' } } }, qr/has "Debian 13", not a OS or OS\/MAJOR/ ],
	[ { mapping  => { apache => { debian => '-y' } } },     qr/mapping of apache for debian "-y" is not valid/ ],
	[
		{ mapping => { a => { debian => 'perl:JSON::XS' } } },
		qr/mapping of a for debian "perl:JSON::XS" is not valid/
	],
	[ { manual => 'sometimes' }, qr/manual "sometimes" is not ignore, unexpected, or all/ ],
	[ { state  => { 'perl:JSON::XS@5.40' => 'present' } },          qr/is not valid, perl modules are not versioned/ ],
	[ { state  => { 'python:requests@x'  => 'present' } },          qr/version "x" is not like 3\.12/ ],
	[ { jails  => { www                  => { manual => 'no' } } }, qr/manual in jail www "no"/ ],
	)
{
	like( join( '; ', $VP->( $bad->[0] ) ), $bad->[1], 'invalid packages: ' . $bad->[1] );
} ## end foreach my $bad ( [ { versions => { ruby => '3.3'...}}])

is_deeply(
	[ Monitoring::Sneck::DangerNoodle::CMDB::mapping_keys( 'rocky', '9.4', 'rhel centos fedora' ) ],
	[ 'rocky/9', 'rocky', 'rhel', 'centos', 'fedora' ],
	'mapping keys'
);
is_deeply(
	[ Monitoring::Sneck::DangerNoodle::CMDB::mapping_keys( 'freebsd', '14.3-RELEASE-p4', undef ) ],
	[ 'freebsd/14', 'freebsd' ],
	'mapping keys on FreeBSD'
);
is( Monitoring::Sneck::DangerNoodle::CMDB::module_key( 'python', 'Zope.Interface' ), 'zope-interface', 'module_key' );
ok( Monitoring::Sneck::DangerNoodle::CMDB::is_core_module( 'Data::Dumper', '5.40.1' ), 'core module' );
ok( !Monitoring::Sneck::DangerNoodle::CMDB::is_core_module( 'JSON::XS',    '5.40.1' ), 'not a core module' );

# a Debian host with python 3.13 and perl 5.40
my @debian_interpreters = (
	{ name => 'perl',    language => 'perl',   language_version => '5.40', version => '5.40.1' },
	{ name => 'python3', language => 'python', language_version => '3.13', version => '3.13.5' },
	{ name => 'php',     language => 'php',    language_version => '8.4',  version => '8.4.11' },
);
my @debian_packages = (
	{ name => 'apache2', version => '2.4.62', update_version => '' },
	{
		name           => 'python3-requests',
		version        => '2.32.3',
		update_version => '',
		language       => 'python',
		module         => 'requests'
	},
	{
		name           => 'libjson-xs-perl',
		version        => '4.03',
		update_version => '4.04',
		language       => 'perl',
		module         => 'json::xs'
	},
	{
		name             => 'php8.4-intl',
		version          => '8.4.11',
		update_version   => '',
		language         => 'php',
		language_version => '8.4',
		module           => 'intl'
	},
);
my @debian_modules = (
	{
		language         => 'python',
		language_version => '3.13',
		module           => 'httpie',
		version          => '3.2.4',
		source           => 'manual'
	},
	{
		language         => 'perl',
		language_version => '5.40',
		module           => 'App::cpanminus',
		version          => '1.7047',
		source           => 'manual'
	},
	{ language => 'php', language_version => '8.4', module => 'core', version => undef, source => 'core' },
);
my %debian_drift = (
	packages     => \@debian_packages,
	interpreters => \@debian_interpreters,
	modules      => \@debian_modules,
	keys         => [ 'debian/13', 'debian' ],
	mapping      => { apache => { freebsd => 'apache24', debian => 'apache2' }, telnetd => { debian => '~' } },
);
is_deeply(
	$package_drift->(
		%debian_drift,
		state => {
			apache              => 'latest',
			telnetd             => 'absent',
			'python:requests'   => 'latest',
			'python:httpie'     => 'present',
			'python:flask'      => 'present',
			'perl:JSON-XS'      => 'latest',
			'perl:Data::Dumper' => 'present',
			'perl:Moose'        => 'absent',
			'php:intl'          => 'present',
			'php:core'          => 'present',
		},
	),
	{
		'apache (apache2)'  => [ 'ok',    undef,                    'installed 2.4.62' ],
		telnetd             => [ 'ok',    undef,                    'not packaged here' ],
		'python:requests'   => [ 'ok',    undef,                    'installed python3-requests 2.32.3' ],
		'python:httpie'     => [ 'ok',    undef,                    'installed manually 3.2.4' ],
		'python:flask'      => [ 'drift', 'not installed',          'not installed for python 3.13' ],
		'perl:JSON-XS'      => [ 'drift', 'update to 4.04 pending', 'installed libjson-xs-perl 4.03' ],
		'perl:Data::Dumper' => [ 'ok',    undef,                    'core in perl 5.40.1' ],
		'perl:Moose'        => [ 'ok',    undef,                    'not installed' ],
		'php:intl'          => [ 'ok',    undef,                    'installed php8.4-intl 8.4.11' ],
		'php:core'          => [ 'ok',    undef,                    'core in php' ],
	},
	'module drift on Debian'
);
is_deeply(
	$package_drift->(
		%debian_drift,
		state    => { 'python:requests' => 'present' },
		versions => { python            => [ '3.12', '3.13' ] },
	),
	{
		'python:requests@3.12' => [ 'drift', 'not installed', 'not installed for python 3.12' ],
		'python:requests@3.13' => [ 'ok',    undef,           'installed python3-requests 2.32.3' ],
	},
	'a row per version'
);
is_deeply(
	$package_drift->( %debian_drift, state => { 'python:httpie' => 'present' }, manual => 'all' ),
	{
		'python:httpie' =>
			[ 'drift', 'installed manually, not by the package manager', 'installed manually 3.2.4' ],
		'perl:App::cpanminus' => [ 'drift', 'installed manually, not in the CMDB', 'installed manually 1.7047' ],
	},
	'manual all flags those wanted and not'
);
is_deeply(
	$package_drift->( %debian_drift, state => {}, manual => 'unexpected' ),
	{
		'python:httpie'       => [ 'drift', 'installed manually, not in the CMDB', 'installed manually 3.2.4' ],
		'perl:App::cpanminus' => [ 'drift', 'installed manually, not in the CMDB', 'installed manually 1.7047' ],
	},
	'manual unexpected flags those not wanted'
);
is_deeply(
	$package_drift->( %debian_drift, state => { 'python:flask' => 'present' }, modules_skipped => 1 ),
	{
		'python:flask' => [
			'unknown',
			'not installed by a package, and the last inventory skipped language modules',
			'not installed for python 3.13'
		]
	},
	'skipped language modules'
);
is_deeply(
	$package_drift->(
		packages => \@debian_packages,
		state    => { 'python:flask' => 'present', 'perl:Moose' => 'present' }
	),
	{
		'python:flask' => [
			'unknown',
			'no version of python to check it for, set versions.python, or upgrade the agent, which does not report interpreters',
			''
		],
		'perl:Moose' => [
			'unknown', 'not installed by a package, and the agent does not report language modules',
			'not installed'
		],
	},
	'old agents'
);

# FreeBSD, versioned names, and RHEL, whose core modules are packages
is_deeply(
	$package_drift->(
		state    => { 'python:requests' => 'latest', 'php:intl' => 'present' },
		versions => { python            => [ '3.11', '3.12' ] },
		keys     => [ 'freebsd/14', 'freebsd' ],
		packages => [
			{
				name             => 'py311-requests',
				version          => '2.32.3',
				update_version   => '2.32.4',
				language         => 'python',
				language_version => '3.11',
				module           => 'requests'
			},
		],
		interpreters => [ { name => 'php', language => 'php', language_version => '8.3', version => '8.3.14' } ],
	),
	{
		'python:requests@3.11' => [ 'drift', 'update to 2.32.4 pending', 'installed py311-requests 2.32.3' ],
		'python:requests@3.12' => [ 'drift', 'not installed',            'not installed for python 3.12' ],
		'php:intl'             => [ 'drift', 'not installed',            'not installed for php 8.3' ],
	},
	'module drift on FreeBSD'
);
is_deeply(
	$package_drift->(
		state        => { 'perl:Data::Dumper' => 'present' },
		keys         => [ 'rocky/9', 'rocky', 'rhel', 'centos', 'fedora' ],
		packages     => [ { name => 'perl-interpreter', version => '5.32.1' } ],
		interpreters => [ { name => 'perl', language => 'perl', language_version => '5.32', version => '5.32.1' } ],
	),
	{ 'perl:Data::Dumper' => [ 'drift', 'not installed', 'not installed' ] },
	'RHEL core modules need their package'
);

ok( $cmdb->uses_cmdb( { job_type => 'package_config' } ), 'package_config always uses the CMDB' );
{
	no warnings 'redefine';
	my $packages = {
		state => { curl => 'latest' },
		jails => { www  => { state => { nginx => 'present' } } }
	};
	local *Monitoring::Sneck::DangerNoodle::CMDB::system_for = sub {
		return Stub::System->new(
			full_name => 'foo:web:web0',
			vars      => { packages => $packages }
		);
	};
	my $delivered = $cmdb->deliver( { job_type => 'package_config' }, { dry_run => 1 }, 1 );
	is(
		MIME::Base64::decode_base64( $delivered->{files}{'config.json'} ),
		JSON->new->canonical(1)->encode($packages),
		'packages handed out as config.json, canonical so its pin matches'
	);
	$packages->{state}{curl} = 'newest';
	ok( !eval { $cmdb->deliver( { job_type => 'package_config' }, {}, 1 ); 1 }, 'bad packages refused at pickup' );
	like( $EVAL_ERROR, qr/packages var that is not valid/, 'saying why' );
}

$cmdb->{config}{cmdb_path} = '$slug/$conf_type/$instance.cfg.$conf_ext';
ok( !eval { $cmdb->sync; 1 }, 'sync dies when nothing matches' );
like( $EVAL_ERROR, qr/nothing in .* matches the cmdb_path/, 'and says why' );

# resource limits in the services var
{
	my $amount = \&Monitoring::Sneck::DangerNoodle::CMDB::parse_amount;
	is( $amount->( '2g',  'bytes' ),   2147483648, 'size in g' );
	is( $amount->( '512', 'bytes' ),   512,        'plain bytes' );
	is( $amount->( '1K',  'bytes' ),   1024,       'size case apart' );
	is( $amount->( '50%', 'percent' ), 50,         'percent' );
	is( $amount->( 150,   'percent' ), 150,        'percent as a number' );
	is( $amount->( '512', 'count' ),   512,        'count' );
	ok( !eval { $amount->( 'lots', 'bytes' ); 1 }, 'not a size' );
	ok( !eval { $amount->( '2g',   'count' ); 1 }, 'a count has no suffix' );
	ok( !eval { $amount->( '5%',   'bytes' ); 1 }, 'bytes are not a percent' );

	is_deeply(
		[
			$V->(
				{
					resources => { nginx => { memory    => '2g', cpu => '50%', tasks => undef } },
					jails     => { www   => { resources => { memoryuse => '4g', pcpu => 100 } } },
				}
			)
		],
		[],
		'valid resources and jails'
	);
	like(
		join( ',', $V->( { resources => { nginx => { disk => 1 } } } ) ),
		qr/resource "disk" of nginx is not one of cpu, memory, tasks/,
		'unknown service resource'
	);
	like(
		join( ',', $V->( { resources => { nginx => { memory => 'lots' } } } ) ),
		qr/memory of nginx: "lots" is not a size/,
		'bad amount'
	);
	like(
		join( ',', $V->( { resources => { nginx => [] } } ) ),
		qr/resources of nginx is not a hash/,
		'resources not a hash'
	);
	like(
		join( ',', $V->( { jails => { www => { resources => { nope => 1 } } } } ) ),
		qr/resource "nope" of jail www is not one of/,
		'unknown jail resource'
	);
	like(
		join( ',', $V->( { jails => { www => { other => 1 } } } ) ),
		qr/jail www has a unknown key "other", only resources/,
		'unknown jail key'
	);
	like(
		join( ',', $V->( { jails => { 'bad name' => {} } } ) ),
		qr/jail name "bad name" is not valid/,
		'bad jail name'
	);

	my @limits = (
		{
			subject_kind => 'service',
			subject      => 'nginx.service',
			resource     => 'memory',
			action       => 'limit',
			amount       => 2147483648,
			per          => undef
		},
		{
			subject_kind => 'service',
			subject      => 'nginx.service',
			resource     => 'cpu',
			action       => 'limit',
			amount       => 25,
			per          => undef
		},
		{
			subject_kind => 'jail',
			subject      => 'www',
			resource     => 'memoryuse',
			action       => 'deny',
			amount       => 4294967296,
			per          => undef
		},
		{
			subject_kind => 'jail',
			subject      => 'www',
			resource     => 'maxproc',
			action       => 'deny',
			amount       => 50,
			per          => undef
		},
		{
			subject_kind => 'user',
			subject      => 'deploy',
			resource     => 'maxproc',
			action       => 'deny',
			amount       => 10,
			per          => 'user'
		},
	);
	my $services = {
		resources => { nginx => { memory    => '2g', cpu => '50%', tasks => 512 } },
		jails     => { www   => { resources => { memoryuse => '4g', maxproc => undef, pcpu => 100 } } },
	};
	my $drift = Monitoring::Sneck::DangerNoodle::CMDB::resource_drift(
		services => $services,
		limits   => \@limits,
		known    => 1
	);
	is_deeply(
		[ map { [ $_->{kind}, $_->{subject}, $_->{resource}, $_->{status}, $_->{why} ] } @{$drift} ],
		[
			[ 'service_resource', 'nginx', 'cpu',       'drift', 'limited to 25 not 50' ],
			[ 'service_resource', 'nginx', 'memory',    'ok',    undef ],
			[ 'service_resource', 'nginx', 'tasks',     'drift', 'not limited' ],
			[ 'jail_resource',    'www',   'maxproc',   'drift', 'limited to 50' ],
			[ 'jail_resource',    'www',   'memoryuse', 'ok',    undef ],
			[ 'jail_resource',    'www',   'pcpu',      'drift', 'not limited' ],
		],
		'resource drift, units matched without .service, a lifted limit still set'
	);
	is( $drift->[1]{have}, 2147483648, 'have as a number' );
	is_deeply(
		[
			map { $_->{status} } @{
				Monitoring::Sneck::DangerNoodle::CMDB::resource_drift(
					services => $services,
					limits   => [],
					known    => 0
				)
			}
		],
		[ ('unknown') x 6 ],
		'nothing known without the inventory section'
	);
}

# the network var
{
	my $V = \&Monitoring::Sneck::DangerNoodle::CMDB::validate_network;
	is_deeply( [ $V->( { lldp => { interfaces => [ 'eth*', '!docker*' ], system_name => 'web-01', cdp => 'yes' } } ) ],
		[], 'a fine lldp key' );
	is_deeply(
		[ $V->( { lldp => { cdp => 'maybe', interfaces => 'eth0', system_name => 'bad name', nope => 1 } } ) ],
		[
			'lldp has an unknown key "nope", only enabled, interfaces, system_name, cdp, vlans, and firmware_agent',
			'cdp of lldp is not true or false',
			'interfaces of lldp is not a array of interface names or globs',
			'system_name of lldp is not a host name',
		],
		'a bad lldp key, as the agent checks it'
	);
	is_deeply( [ $V->( { lldp => { vlans => [ '*.100', '!*.999' ] } } ) ], [], 'fine vlans' );
	is_deeply(
		[ $V->( { lldp => { vlans => 'eth0.100' } } ) ],
		['vlans of lldp is not a array of interface names or globs'],
		'vlans must be a array'
	);
	is_deeply(
		[ $V->( { lldp => { firmware_agent => 'maybe' } } ) ],
		['firmware_agent of lldp is not true or false'],
		'a bad firmware_agent'
	);
	is_deeply(
		[
			$V->(
				{
					interfaces => { eth0           => { link => { priv_flags => { 'disable-fw-lldp' => 'on' } } } },
					lldp       => { firmware_agent => JSON::false() }
				}
			)
		],
		[],
		'fine private flags and firmware_agent'
	);
	is_deeply(
		[
			$V->(
				{
					interfaces => {
						bond0 => {
							kind      => 'bond',
							members   => [ 'eth0', 'eth1' ],
							mode      => 'lacp',
							mtu       => 9000,
							addresses => ['192.0.2.10/24'],
							gateway   => '192.0.2.1'
						},
						'bond0.100' => { kind  => 'vlan', parent => 'bond0', vlan_id => 100 },
						eth2        => { dhcp  => JSON::true(), addresses => ['2001:db8::2/64'] },
						old0        => { state => 'absent' },
					},
					routes => [ { destination => '203.0.113.0/24', gateway => '192.0.2.254', metric => 50 } ],
				}
			)
		],
		[],
		'a valid network var'
	);
	like(
		join( ',', $V->( { interfaces => { bond0 => { kind => 'bond', members => ['eth0'], mode => 'fast' } } } ) ),
		qr/mode "fast" of bond0 is not/,
		'bad mode'
	);
	like(
		join( ',', $V->( { interfaces => { eth0 => { dhcp => 1, addresses => ['192.0.2.1/24'] } } } ) ),
		qr/eth0 has dhcp and an IPv4 address/,
		'dhcp with an address'
	);
	# on and off read as the agent reads them
	is_deeply( [ $V->( { interfaces => { eth0 => { dhcp => 'no', addresses => ['192.0.2.1/24'] } } } ) ],
		[], 'dhcp of no, so an address is fine' );
	is_deeply(
		[ $V->( { interfaces => { eth0 => { dhcp => 'maybe' } } } ) ],
		['dhcp of eth0 must be true or false'],
		'dhcp neither on nor off'
	);
	is_deeply(
		[ $V->( { interfaces => { br0 => { kind => 'bridge', members => ['eth1'], stp => 'maybe' } } } ) ],
		['stp of br0 must be true or false'],
		'stp neither on nor off'
	);
	is_deeply(
		[ $V->( { interfaces => { bond0 => { kind => 'bond', state => 'absent', members => 'eth0' } } } ) ],
		['members of bond0 is not a array of interfaces'],
		'members not a array, even when absent'
	);
	is_deeply(
		[ $V->( { interfaces => { bond0 => { kind => 'bond' } } } ) ],
		['bond0 needs members, a array of interfaces'],
		'a present bond without members'
	);
	is_deeply( [ $V->( { interfaces => { bond0 => { kind => 'bond', state => 'absent' } } } ) ],
		[], 'an absent bond without members' );
	like(
		join( ',', $V->( { interfaces => { v => { kind => 'vlan', parent => 'eth0' } } } ) ),
		qr/v needs a vlan_id/,
		'vlan without an id'
	);
	like(
		join( ',', $V->( { routes => [ { destination => 'default', gateway => '192.0.2.1' } ] } ) ),
		qr/route 1 needs a destination as CIDR/,
		'default is not a route destination'
	);
	like(
		join( ',', $V->( { interfaces => { eth0 => { gateway6 => '192.0.2.1' } } } ) ),
		qr/gateway6 "192.0.2.1" of eth0 is not a IPv6 address/,
		'wrong family gateway'
	);

	# description, arp, and link
	is_deeply(
		[
			$V->(
				{
					interfaces => {
						eth0 => {
							description => 'uplink to core',
							arp         => JSON::false(),
							link        => {
								speed    => 1000,
								duplex   => 'full',
								autoneg  => 'off',
								wol      => 'g',
								offloads => { TSO        => 'off', 'generic-receive-offload' => 1 },
								rings    => { rx         => 4096 },
								channels => { combined   => 8 },
								coalesce => { 'rx-usecs' => 50, 'adaptive-rx' => 'no' },
								pause    => { rx         => 'on' }
							}
						}
					}
				}
			)
		],
		[],
		'valid description, arp, and link'
	);
	my %bad_link = (
		'description of eth0 must be up to 64 characters' => { description => 'x' x 65 },
		# only what the agent takes
		'description of eth0 must be up to 64 characters of letters' => { description => 'uplink (rack 3)' },
		'arp of eth0 must be true or false'               => { arp         => 'maybe' },
		'unknown link key "rate" of eth0'                 => { link        => { rate   => 1 } },
		'link speed must be a number of Mbps of eth0'     => { link        => { speed  => 'fast' } },
		'link duplex must be half or full of eth0'        => { link        => { duplex => 'both' } },
		'link wol must be wake-on letters'                => { link        => { wol    => 'x' } },
		'link offload tso must be on or off of eth0'      => { link => { offloads   => { tso        => 'maybe' } } },
		'unknown link rings setting "size" of eth0'       => { link => { rings      => { size       => 1 } } },
		'link coalesce rx-usecs must be a number of eth0' => { link => { coalesce   => { 'rx-usecs' => 'few' } } },
		'link pause rx must be on or off of eth0'         => { link => { pause      => { rx         => 'some' } } },
		'link private flag MFP must be on or off of eth0' => { link => { priv_flags => { MFP        => 'some' } } },
		'link private flag "bad flag" is not a flag name of eth0' =>
			{ link => { priv_flags => { 'bad flag' => 'on' } } },
		'link priv_flags must be a hash of private flag names to on or off of eth0' =>
			{ link => { priv_flags => ['MFP'] } },
	);
	foreach my $why ( sort( keys(%bad_link) ) ) {
		like( join( ',', $V->( { interfaces => { eth0 => $bad_link{$why} } } ) ), qr/\Q$why\E/, $why );
	}

	my $network = {
		interfaces => {
			bond0 => {
				kind      => 'bond',
				members   => [ 'eth0', 'eth1' ],
				mode      => 'lacp',
				mtu       => 9000,
				addresses => [ '192.0.2.10/24', '192.0.2.11/24' ],
				gateway   => '192.0.2.1'
			},
			'bond0.100' => { kind => 'vlan', parent => 'bond0', vlan_id => 100, addresses => ['198.51.100.10/24'] },
			eth2        => {
				dhcp        => 1,
				mtu         => 1500,
				description => 'to the lab',
				arp         => 0,
				link        => {
					speed    => 1000,
					duplex   => 'full',
					offloads => { TSO        => 'off', 'rx-gro-list' => 'off' },
					rings    => { rx         => 4096 },
					coalesce => { 'rx-usecs' => 50 },
					pause    => { rx         => 'on' }
				}
			},
			eth4 => {
				description => 'spare',
				arp         => 1,
				link        => { speed => 1000, offloads => { tso => 'on' }, rings => { rx => 512 } }
			},
			old0 => { state => 'absent' },
			new0 => { kind  => 'bridge', members => ['eth3'] },
		},
		routes => [
			{ destination => '203.0.113.0/24', gateway => '192.0.2.254' },
			{ destination => '10.0.0.0/8',     gateway => '192.0.2.253' }
		],
	};
	my @interfaces = (
		{
			name    => 'bond0',
			kind    => 'bond',
			mtu     => 1500,
			members => 'eth0,eth1',
			mode    => 'active-backup',
			parent  => undef,
			vlan_id => undef,
			stp     => undef
		},
		{
			name    => 'bond0.100',
			kind    => 'vlan',
			mtu     => 1500,
			members => undef,
			mode    => undef,
			parent  => 'bond0',
			vlan_id => 100,
			stp     => undef
		},
		{
			name        => 'eth2',
			kind        => 'physical',
			mtu         => 1500,
			members     => undef,
			mode        => undef,
			parent      => undef,
			vlan_id     => undef,
			stp         => undef,
			description => 'to the lab',
			arp         => 0
		},
		{
			name        => 'eth4',
			kind        => 'physical',
			mtu         => 1500,
			members     => undef,
			mode        => undef,
			parent      => undef,
			vlan_id     => undef,
			stp         => undef,
			description => 'old spare',
			arp         => 1
		},
		{
			name    => 'old0',
			kind    => 'bridge',
			mtu     => 1500,
			members => undef,
			mode    => undef,
			parent  => undef,
			vlan_id => undef,
			stp     => 0
		},
	);
	my @addresses = (
		{ interface => 'bond0',     address => '192.0.2.10',    prefix_length => 24 },
		{ interface => 'bond0',     address => '192.0.2.99',    prefix_length => 24 },
		{ interface => 'bond0.100', address => '198.51.100.10', prefix_length => 24 },
		{ interface => 'eth2',      address => '10.9.9.9',      prefix_length => 24 },
	);
	my @routes = (
		{
			destination => 'default',
			gateway     => '192.0.2.2',
			interface   => 'bond0',
			family      => 'inet',
			kind        => 'default'
		},
		{
			destination => '203.0.113.0/24',
			gateway     => '192.0.2.254',
			interface   => 'bond0',
			family      => 'inet',
			kind        => 'static'
		},
	);
	my @link_settings = (
		{ interface => 'eth2', group => 'link',     name => 'speed',    value => '1000' },
		{ interface => 'eth2', group => 'link',     name => 'duplex',   value => 'Full' },
		{ interface => 'eth2', group => 'feature',  name => 'tso',      value => 'off' },
		{ interface => 'eth2', group => 'ring',     name => 'rx',       value => '4096' },
		{ interface => 'eth2', group => 'ring_max', name => 'rx',       value => '4096' },
		{ interface => 'eth2', group => 'coalesce', name => 'rx-usecs', value => '50' },
		{ interface => 'eth2', group => 'pause',    name => 'rx',       value => 'on' },
		{ interface => 'eth4', group => 'link',     name => 'speed',    value => '100' },
		{ interface => 'eth4', group => 'feature',  name => 'tso',      value => 'off' },
		{ interface => 'eth4', group => 'ring',     name => 'rx',       value => '256' },
	);
	my $drift = Monitoring::Sneck::DangerNoodle::CMDB::network_drift(
		network       => $network,
		interfaces    => \@interfaces,
		addresses     => \@addresses,
		routes        => \@routes,
		link_settings => \@link_settings,
		known         => 1
	);
	is_deeply(
		[ map { [ $_->{kind}, $_->{name}, $_->{status}, $_->{why} ] } @{$drift} ],
		[
			[
				'network_interface',
				'bond0',
				'drift',
				'mtu 1500 not 9000, mode active-backup not 802.3ad, missing 192.0.2.11/24, extra 192.0.2.99/24, inet default via 192.0.2.2 not 192.0.2.1'
			],
			[ 'network_interface', 'bond0.100', 'ok', undef ],
			[ 'network_interface', 'eth2',      'ok', undef ],
			[
				'network_interface',
				'eth4',
				'drift',
				'description "old spare" not "spare", speed 100 not 1000, offload tso off not on, ring rx 256 not 512'
			],
			[ 'network_interface', 'new0',                           'drift', 'not there' ],
			[ 'network_interface', 'old0',                           'drift', 'still there' ],
			[ 'network_route',     '203.0.113.0/24 via 192.0.2.254', 'ok',    undef ],
			[ 'network_route',     '10.0.0.0/8 via 192.0.2.253',     'drift', 'no such route' ],
		],
		'network drift, a dhcp address or a link setting not in the inventory not held against it'
	);
	is( $drift->[0]{have}, 'bond', 'have is the kind there' );
	is_deeply(
		[
			map { $_->{status} }
				@{ Monitoring::Sneck::DangerNoodle::CMDB::network_drift( network => $network, known => 0 ) }
		],
		[ ('unknown') x 8 ],
		'unknown without interfaces in the inventory'
	);

	# stp and dhcp read as the agent reads them, so "off" and "no" are off
	is_deeply(
		[
			map { [ $_->{name}, $_->{status}, $_->{why} ] } @{
				Monitoring::Sneck::DangerNoodle::CMDB::network_drift(
					network => {
						interfaces => {
							br0  => { kind => 'bridge', members   => ['eth1'], stp => 'off' },
							br1  => { kind => 'bridge', members   => ['eth2'], stp => 'no' },
							eth0 => { dhcp => 'no',     addresses => ['2001:db8::5/64'] },
						}
					},
					interfaces => [
						{ name => 'br0',  kind => 'bridge', members => 'eth1', stp => 0 },
						{ name => 'br1',  kind => 'bridge', members => 'eth2', stp => 1 },
						{ name => 'eth0', kind => 'physical' },
					],
					addresses => [
						{ interface => 'eth0', address => '2001:db8::5', prefix_length => 64 },
						{ interface => 'eth0', address => '10.9.9.9',    prefix_length => 24 },
					],
					known => 1
				)
			}
		],
		[ [ 'br0', 'ok', undef ], [ 'br1', 'drift', 'stp on' ], [ 'eth0', 'drift', 'extra 10.9.9.9/24' ], ],
		'stp off and dhcp no as the agent applies them'
	);
}

# cabling and VLANs against the neighbors
{
	my $C = 'Monitoring::Sneck::DangerNoodle::CMDB';
	is_deeply(
		[ $C->can('validate_cabling')->( { eth0 => { switch => 'core-sw1', port => 'Ethernet12', pvid => 20 } } ) ],
		[],
		'fine cabling'
	);
	is_deeply(
		[
			$C->can('validate_cabling')
				->( { 'bad name!' => {}, eth0 => { pvid => 5000, nope => 1 }, eth1 => {}, eth2 => [] } )
		],
		[
			'interface name "bad name!" is not valid',
			'unknown key "nope" of eth0, only switch, port, and pvid',
			'pvid of eth0 is not a VLAN ID, 1 to 4094',
			'eth1 needs at least one of switch, port, and pvid',
			'eth2 is not a hash',
		],
		'bad cabling'
	);
	is_deeply(
		[ $C->can('validate_cabling')->( [] ) ],
		['it is not a hash of interface names to hashes'],
		'cabling not a hash'
	);

	my @neighbors = (
		{
			interface   => 'eth0',
			system_name => 'core-sw1.example.com',
			chassis_id  => '00:1c:73:aa:bb:01',
			port_id     => 'Ethernet12',
			vlan_id     => 20,
			vlans       => [ 20, 100 ]
		},
		{
			interface   => 'eth1',
			system_name => 'core-sw2',
			chassis_id  => '00:1c:73:aa:bb:02',
			port_id     => 'Ethernet7',
			vlan_id     => 30,
			vlans       => [30]
		},
		{
			interface   => 'eth2',
			system_name => 'SEP0012ABCD3456',
			port_id     => 'Port 1',
			vlan_id     => undef,
			vlans       => []
		},
		{
			interface        => 'eth2',
			system_name      => 'core-sw1',
			port_id          => 'Ethernet14',
			port_description => 'web-01 eth2',
			vlan_id          => undef,
			vlans            => []
		},
	);
	my $rows = sub {
		return [
			map {
				join( ' | ', map { $_ // '-' } @{$_}{qw(name status why)} )
			} @{ $_[0] }
		];
	};
	is_deeply(
		$rows->(
			$C->can('cabling_drift')->(
				cabling => {
					eth0 => { switch => 'core-sw1',          port => 'ethernet12',  pvid => 20 },
					eth1 => { switch => 'core-sw1',          port => 'Ethernet12',  pvid => 20 },
					eth2 => { switch => '00:1C:73:AA:BB:09', port => 'web-01 eth2', pvid => 40 },
					eth3 => { switch => 'core-sw1' },
				},
				neighbors => \@neighbors
			)
		),
		[
			'eth0 | ok | -',
			'eth1 | drift | switch core-sw2 not core-sw1, port Ethernet7 not Ethernet12, PVID 30 not 20',
			'eth2 | drift | switch core-sw1 not 00:1C:73:AA:BB:09, core-sw1 does not say the port\'s PVID',
			'eth3 | unknown | no neighbor heard on eth3',
		],
		'cabling, by short name, port case, a phone in front, no neighbor'
	);
	is_deeply(
		$rows->(
			$C->can('cabling_drift')->(
				cabling   => { eth2 => { switch => 'core-sw1', port => 'web-01 eth2', pvid => 40 } },
				neighbors => \@neighbors
			)
		),
		['eth2 | unknown | core-sw1 does not say the port\'s PVID'],
		'the best of two neighbors, only the PVID unknown'
	);
	is_deeply(
		$rows->(
			$C->can('vlan_drift')->(
				network => {
					interfaces => {
						bond0       => { kind => 'bond', members => [ 'eth0', 'eth1' ] },
						'bond0.100' => { kind => 'vlan', parent  => 'bond0', vlan_id => 100 },
						'eth2.200'  => { kind => 'vlan', parent  => 'eth2',  vlan_id => 200 },
						'eth9.300'  => { kind => 'vlan', parent  => 'eth9',  vlan_id => 300 },
						'gone.400'  => { kind => 'vlan', parent  => 'eth0',  vlan_id => 400, state => 'absent' },
					}
				},
				interfaces => [],
				neighbors  => \@neighbors,
			)
		),
		[
			'bond0.100 on eth0 | ok | -',
			'bond0.100 on eth1 | drift | core-sw2 does not carry VLAN 100',
			'eth2.200 on eth2 | unknown | SEP0012ABCD3456 does not say which VLANs it carries',
			'eth9.300 on eth9 | unknown | no neighbor heard on eth9',
		],
		'tagged VLANs on each port under them'
	);
	is_deeply(
		$rows->(
			$C->can('vlan_drift')->(
				network    => { interfaces => { 'br0.100' => { kind => 'vlan', parent => 'br0', vlan_id => 100 } } },
				interfaces => [ { name => 'br0', members => 'eth0' } ],
				neighbors  => \@neighbors,
			)
		),
		['br0.100 on eth0 | ok | -'],
		'members from the inventory when the var has none'
	);
	is_deeply(
		$C->can('vlan_drift')->(
			network   => { interfaces => { 'eth0.100' => { kind => 'vlan', parent => 'eth0', vlan_id => 100 } } },
			neighbors => []
		),
		[],
		'no neighbors at all, no rows'
	);
	my $agents = { eth0 => 'disable-fw-lldp', eth9 => 'fw-lldp-agent' };
	is_deeply(
		$rows->(
			$C->can('cabling_drift')->(
				cabling         => { eth3 => { switch => 'core-sw1' }, eth9 => { switch => 'core-sw1' } },
				neighbors       => \@neighbors,
				firmware_agents => $agents,
			)
		),
		[
			'eth3 | unknown | no neighbor heard on eth3',
			'eth9 | unknown | no neighbor heard on eth9, its firmware LLDP agent is on'
		],
		'cabling says when the firmware LLDP agent is why nothing is heard'
	);
	is_deeply(
		$rows->(
			$C->can('vlan_drift')->(
				network    => { interfaces => { 'eth9.300' => { kind => 'vlan', parent => 'eth9', vlan_id => 300 } } },
				interfaces => [],
				neighbors  => \@neighbors,
				firmware_agents => $agents,
			)
		),
		['eth9.300 on eth9 | unknown | no neighbor heard on eth9, its firmware LLDP agent is on'],
		'so does vlan drift'
	);
}

# private flags and the firmware LLDP agent
{
	my $C        = 'Monitoring::Sneck::DangerNoodle::CMDB';
	my @settings = (
		{ interface => 'eth0', group => 'priv_flag', name => 'disable-fw-lldp', value => 'off' },
		{ interface => 'eth0', group => 'priv_flag', name => 'MFP',             value => 'off' },
		{ interface => 'eth1', group => 'priv_flag', name => 'fw-lldp-agent',   value => 'off' },
		{ interface => 'eth2', group => 'priv_flag', name => 'fw-lldp-agent',   value => 'on' },
		{ interface => 'eth3', group => 'feature',   name => 'tso',             value => 'on' },
		{ interface => 'ice0', group => 'priv_flag', name => 'fw_lldp_agent',   value => 'on' },
	);
	is_deeply(
		$C->can('firmware_lldp_agents')->( \@settings ),
		{ eth0 => 'disable-fw-lldp', eth2 => 'fw-lldp-agent', ice0 => 'fw_lldp_agent' },
		'firmware LLDP agents running, by either flag'
	);
	my @interfaces = map { { name => $_, kind => 'physical' } } qw(eth0 eth1 eth2 eth3 ice0);
	my $drift      = $C->can('network_drift')->(
		network => {
			interfaces => { eth2           => { link => { priv_flags => { 'fw-lldp-agent' => 'on', MFP => 'on' } } } },
			lldp       => { firmware_agent => JSON::false(), interfaces => [ 'eth*', '!eth3' ] },
		},
		interfaces    => \@interfaces,
		link_settings => \@settings,
		known         => 1,
	);
	is_deeply(
		[
			map {
				join( ' | ', map { $_ // '-' } @{$_}{qw(kind name wanted have status why)} )
			} @{$drift}
		],
		[
			'network_interface | eth2 | physical | physical | ok | -',
			'network_lldp | eth0 | firmware agent off | firmware agent on | drift | disable-fw-lldp is off',
			'network_lldp | eth1 | firmware agent off | firmware agent off | ok | -',
		],
		'firmware_agent drift, eth2 left to its link, ice0 and eth3 not matched, a flag not reported not held against it'
	);
	$drift = $C->can('network_drift')->(
		network       => { interfaces => { eth0 => { link => { priv_flags => { MFP => 'on' } } } } },
		interfaces    => \@interfaces,
		link_settings => \@settings,
		known         => 1,
	);
	is( $drift->[0]{why}, 'private flag MFP off not on', 'private flag drift' );
	is_deeply(
		$C->can('network_drift')->(
			network       => { lldp => { firmware_agent => JSON::false() } },
			link_settings => \@settings,
			known         => 0
		),
		[],
		'no firmware_agent rows without interfaces in the inventory'
	);
}

done_testing;
