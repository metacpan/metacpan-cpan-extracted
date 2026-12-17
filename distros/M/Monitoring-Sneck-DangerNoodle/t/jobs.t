#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::ACL;

my $jobs = Monitoring::Sneck::DangerNoodle::Jobs->new( schema => {}, config => {} );

is_deeply( $jobs->validate_details( 'shell', { run => 'uptime' } ), { run => 'uptime' }, 'shell' );
is_deeply(
	$jobs->validate_details( 'shell', { run => 'env', env => { FOO => 'bar' } } ),
	{ run => 'env', env => { FOO => 'bar' } },
	'shell with env'
);
ok( !eval { $jobs->validate_details( 'shell', {} ); 1 }, 'shell needs run' );
ok(
	!eval {
		$jobs->validate_details( 'shell', { run => 'x', yaml => 'y' } );
		1;
	},
	'shell rejects yaml'
);
ok(
	!eval {
		$jobs->validate_details( 'shell', { run => 'x', env => { '1X' => 'y' } } );
		1;
	},
	'bad env name'
);

is_deeply(
	$jobs->validate_details(
		'package_upgrade',
		{
			packages  => [ 'openssl', 'libssl3:amd64', 'dev-libs/openssl' ],
			update_db => 1
		}
	),
	{
		packages  => [ 'openssl', 'libssl3:amd64', 'dev-libs/openssl' ],
		update_db => JSON::true()
	},
	'package_upgrade'
);
is( $jobs->validate_details( 'package_upgrade', { full => 1 } )->{full},
	JSON::true(), 'full upgrade needs no packages' );
ok( !eval { $jobs->validate_details( 'package_upgrade', {} ); 1 }, 'package_upgrade needs packages or full' );
is_deeply(
	$jobs->validate_details( 'package_upgrade', { jails => { www => ['nginx'] } } ),
	{ packages => [], jails => { www => ['nginx'] } },
	'package_upgrade jails alone'
);
ok(
	!eval {
		$jobs->validate_details( 'package_upgrade', { jails => { '-x' => ['nginx'] } } );
		1;
	},
	'bad jail name'
);
ok(
	!eval {
		$jobs->validate_details( 'package_upgrade', { jails => { www => [] } } );
		1;
	},
	'jail needs packages'
);
ok(
	!eval {
		$jobs->validate_details( 'package_upgrade', { jails => { www => ['-y'] } } );
		1;
	},
	'bad jail package'
);
ok(
	!eval {
		$jobs->validate_details( 'package_upgrade', { jails => ['www'] } );
		1;
	},
	'jails must be a hash'
);
ok(
	!eval {
		$jobs->validate_details( 'package_upgrade', { packages => ['-y'] } );
		1;
	},
	'no options as names'
);
ok(
	!eval {
		$jobs->validate_details( 'package_upgrade', { packages => ['a b'] } );
		1;
	},
	'no spaces in names'
);
ok(
	!eval {
		$jobs->validate_details( 'package_upgrade', { packages => ['x'], run => 'y' } );
		1;
	},
	'only its own keys'
);

# phased updates
is( $jobs->validate_details( 'package_upgrade', { full => 1, include_phased => 1 } )->{include_phased},
	JSON::true(), 'package_upgrade include_phased' );
is(
	$jobs->validate_details( 'package', { action => 'install', packages => ['tmux'], include_phased => 1 } )
		->{include_phased},
	JSON::true(),
	'package include_phased'
);

# package jobs
is_deeply(
	$jobs->validate_details( 'package', { action => 'install', packages => ['tmux'], dry_run => 1 } ),
	{ action => 'install', packages => ['tmux'], dry_run => JSON::true() },
	'package install, simulated'
);
is_deeply( $jobs->validate_details( 'package', { action => 'refresh' } ), { action => 'refresh' }, 'refresh alone' );
is_deeply(
	$jobs->validate_details( 'package', { action => 'refresh', jails => { www => [] } } ),
	{ action => 'refresh', jails => { www => [] } },
	'refresh a jail'
);
is( $jobs->validate_details( 'package', { action => 'upgrade', full => 1 } )->{full}, JSON::true(), 'full upgrade' );
ok( !eval { $jobs->validate_details( 'package', { packages => ['tmux'] } ); 1 }, 'needs a action' );
ok(
	!eval {
		$jobs->validate_details( 'package', { action => 'frob', packages => ['tmux'] } );
		1;
	},
	'unknown action'
);
ok( !eval { $jobs->validate_details( 'package', { action => 'install' } ); 1 }, 'install needs packages' );
ok(
	!eval {
		$jobs->validate_details( 'package', { action => 'remove', full => 1 } );
		1;
	},
	'full only for upgrade'
);
ok(
	!eval {
		$jobs->validate_details( 'package', { action => 'install', jails => { www => [] } } );
		1;
	},
	'jail needs packages'
);
ok(
	!eval {
		$jobs->validate_details( 'package', { action => 'install', packages => ['-y'] } );
		1;
	},
	'bad name'
);
ok(
	!eval {
		$jobs->validate_details( 'package', { action => 'install', packages => ['x'], run => 'y' } );
		1;
	},
	'only its own keys'
);
is_deeply(
	$jobs->validate_details( 'package', { action => 'hold', packages => ['linux-image-amd64'], dry_run => 1 } ),
	{
		action   => 'hold',
		packages => ['linux-image-amd64'],
		dry_run  => JSON::true()
	},
	'hold'
);
ok( !eval { $jobs->validate_details( 'package', { action => 'hold' } ); 1 }, 'hold needs packages' );
ok(
	!eval {
		$jobs->validate_details( 'package', { action => 'unhold', packages => ['curl'], update_db => 1 } );
		1;
	},
	'no update_db for unhold'
);

# service jobs
is_deeply(
	$jobs->validate_details(
		'service',
		{
			action   => 'restart',
			services => ['nginx.service'],
			jails    => { www => ['nginx'] },
			machines => { web => ['getty@tty1'] },
			force    => 1,
			dry_run  => 0
		}
	),
	{
		action   => 'restart',
		services => ['nginx.service'],
		jails    => { www => ['nginx'] },
		machines => { web => ['getty@tty1'] },
		force    => JSON::true(),
		dry_run  => JSON::false()
	},
	'service job'
);
is_deeply(
	$jobs->validate_details( 'service', { action => 'mask', machines => { web => ['cups'] } } ),
	{ action => 'mask', machines => { web => ['cups'] } },
	'a machine alone'
);
ok( !eval { $jobs->validate_details( 'service', { action => 'start' } ); 1 }, 'needs services' );
is_deeply(
	$jobs->validate_details( 'service', { action => 'restart', only_stale => 1 } ),
	{ action => 'restart', only_stale => JSON::true() },
	'only_stale needs no services'
);
is_deeply(
	$jobs->validate_details( 'service', { action => 'reload', only_stale => 1, jails => { www => [] } } ),
	{ action => 'reload', only_stale => JSON::true(), jails => { www => [] } },
	'only_stale takes a jail with no services'
);
ok( !eval { $jobs->validate_details( 'service', { action => 'stop', only_stale => 1 } ); 1 },
	'only_stale only for restart and reload' );
ok(
	!eval {
		$jobs->validate_details( 'service', { action => 'restart', only_stale => 1, machines => { web => ['cups'] } } );
		1;
	},
	'only_stale not for machines'
);
ok(
	!eval {
		$jobs->validate_details( 'service', { action => 'frob', services => ['x'] } );
		1;
	},
	'unknown action'
);
ok(
	!eval {
		$jobs->validate_details( 'service', { action => 'start', services => ['--now'] } );
		1;
	},
	'bad name'
);
ok(
	!eval {
		$jobs->validate_details( 'service', { action => 'start', jails => { www => [] } } );
		1;
	},
	'jail needs services'
);
ok(
	!eval {
		$jobs->validate_details( 'service', { action => 'start', machines => { '-x' => ['a'] } } );
		1;
	},
	'bad machine name'
);
ok(
	!eval {
		$jobs->validate_details( 'service', { action => 'start', services => ['a'], full => 1 } );
		1;
	},
	'only its own keys'
);
ok( Monitoring::Sneck::DangerNoodle::Jobs::valid_service_name('getty@tty1.service'), 'systemd instance name' );
ok( !Monitoring::Sneck::DangerNoodle::Jobs::valid_service_name('a b'),               'no spaces' );
my $permission = \&Monitoring::Sneck::DangerNoodle::Jobs::job_permission;
is( $permission->( 'shell',           { run      => 'x' } ),      'job.create.shell',           'other types' );
is( $permission->( 'package_upgrade', { packages => ['x'] } ),    'job.create.package_upgrade', 'package_upgrade' );
is( $permission->( 'package',         { action   => 'remove' } ), 'job.create.package.remove',  'per action' );
is( $permission->( 'service',         { action   => 'stop' } ),   'job.create.service.stop',    'service per action' );
is( $permission->( 'service',         { action   => 'frob' } ), 'job.create.service.start', 'service unknown action' );

# service vars
is_deeply(
	$jobs->validate_details(
		'service',
		{
			action   => 'set',
			services => ['nginx'],
			vars     => { nginx_flags => '-q' },
			then     => 'reload',
			jails    => { www => ['nginx'] }
		}
	),
	{
		action   => 'set',
		services => ['nginx'],
		vars     => { nginx_flags => '-q' },
		then     => 'reload',
		jails    => { www => ['nginx'] }
	},
	'service set'
);
is_deeply(
	$jobs->validate_details(
		'service',
		{
			action   => 'unset',
			services => ['nginx'],
			vars     => ['nginx_flags'],
			any_var  => 1
		}
	),
	{
		action   => 'unset',
		services => ['nginx'],
		vars     => ['nginx_flags'],
		any_var  => JSON::true()
	},
	'service unset'
);
my $service_error = sub {
	my $error = '';
	if ( !eval { $jobs->validate_details( 'service', $_[0] ); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};
like(
	$service_error->( { action => 'set', services => [ 'a', 'b' ], vars => { a_x => 1 } } ),
	qr/takes one service/,
	'one service'
);
like(
	$service_error->(
		{
			action   => 'set',
			services => ['a'],
			jails    => { www => [ 'a', 'b' ] },
			vars     => { a_x => 1 }
		}
	),
	qr/takes one service/,
	'one service per jail'
);
like(
	$service_error->( { action => 'set', services => ['a'], vars => ['a_x'] } ),
	qr/must be a hash/,
	'set needs a hash'
);
like(
	$service_error->( { action => 'unset', services => ['a'], vars => { a => 1 } } ),
	qr/must be a array/,
	'unset needs a array'
);
like(
	$service_error->( { action => 'set', services => ['a'], vars => { 'a-b' => 1 } } ),
	qr/var name "a-b"/,
	'bad var name'
);
like(
	$service_error->( { action => 'set', services => ['a'], vars => { a => '$(x)' } } ),
	qr/may not have/,
	'bad value'
);
like(
	$service_error->(
		{
			action   => 'set',
			services => ['a'],
			vars     => { a => 1 },
			then     => 'stop'
		}
	),
	qr/restart or reload/,
	'bad then'
);
like(
	$service_error->( { action => 'start', services => ['a'], vars => { a => 1 } } ),
	qr/only for set and unset/,
	'vars only for set and unset'
);
is_deeply(
	$jobs->validate_details(
		'service',
		{
			action   => 'set',
			services => ['kld'],
			append   => { kld_list => 'if_bridge' },
			remove   => { kld_x    => 'a' }
		}
	),
	{
		action   => 'set',
		services => ['kld'],
		append   => { kld_list => 'if_bridge' },
		remove   => { kld_x    => 'a' }
	},
	'append and remove without vars'
);
like(
	$service_error->(
		{
			action   => 'set',
			services => ['a'],
			vars     => { a_x => 1 },
			append   => { a_x => 'y' }
		}
	),
	qr/only be set, appended to, or removed from once/,
	'one way per var'
);
like(
	$service_error->( { action => 'set', services => ['a'], append => { a_x => ' ' } } ),
	qr/must be some/,
	'words needed'
);
like(
	$service_error->(
		{
			action   => 'unset',
			services => ['a'],
			vars     => ['a_x'],
			remove   => { a_x => 'y' }
		}
	),
	qr/"remove" is only for set/,
	'not with unset'
);
like( $service_error->( { action => 'set', services => ['a'] } ), qr/unless appending or removing/,
	'something needed' );
is( $permission->( 'service', { action => 'set' } ), 'job.create.service.set', 'set' );

# service_config
is_deeply(
	$jobs->validate_details( 'service_config', { on_change => 'reload', dry_run => 1 } ),
	{
		on_change => 'reload',
		dry_run   => JSON::true()
	},
	'service_config'
);
ok(
	!eval {
		$jobs->validate_details( 'service_config', { any_var => 1 } );
		1;
	},
	'any_var is the CMDB\'s, not the job\'s'
);
ok(
	!eval {
		$jobs->validate_details( 'service_config', { on_change => 'stop' } );
		1;
	},
	'bad on_change'
);
ok(
	!eval {
		$jobs->validate_details( 'service_config', { services => ['x'] } );
		1;
	},
	'services come from the CMDB'
);
is( $permission->( 'service_config', {} ), 'job.create.service_config', 'service_config' );
ok( exists( $Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS{'job.create.service_config'} ),
	'job.create.service_config known' );
ok( !exists( $Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS{'job.create.service_config.any_var'} ),
	'job.create.service_config.any_var gone' );

# cmdb_push, filled in when picked up, never signed
is_deeply( $jobs->validate_details( 'cmdb_push', {} ), {}, 'cmdb_push takes nothing' );
ok( !eval { $jobs->validate_details( 'cmdb_push', { files => {} } ); 1 },   'files are the CMDB\'s' );
ok( !eval { $jobs->validate_details( 'cmdb_push', { confirm => 60 } ); 1 }, 'no confirm window' );
is( $permission->( 'cmdb_push', {} ), 'job.create.cmdb_push', 'cmdb_push permission' );
ok( exists( $Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS{'job.create.cmdb_push'} ), 'job.create.cmdb_push known' );
is( Monitoring::Sneck::DangerNoodle::Jobs->new( schema => {}, config => { required_signatures => 2 } )
		->signatures_required('cmdb_push'),
	0, 'never signed, even when others must be' );
ok( !$Monitoring::Sneck::DangerNoodle::Jobs::MULTI_STEP_TYPES{cmdb_push}, 'not a multi step' );

# package_config
is_deeply(
	$jobs->validate_details(
		'package_config',
		{
			dry_run        => 1,
			force          => 0,
			update_db      => 1,
			allow_full     => 1,
			include_phased => 0,
			allow_remove   => 1
		}
	),
	{
		dry_run        => JSON::true(),
		force          => JSON::false(),
		update_db      => JSON::true(),
		allow_full     => JSON::true(),
		include_phased => JSON::false(),
		allow_remove   => JSON::true()
	},
	'package_config'
);
ok(
	!eval {
		$jobs->validate_details( 'package_config', { packages => ['curl'] } );
		1;
	},
	'packages come from the CMDB'
);
is( $permission->( 'package_config', {} ), 'job.create.package_config', 'package_config' );
is(
	$permission->( 'package_config', { allow_remove => 1 } ),
	'job.create.package_config.remove',
	'removing is its own'
);
ok( exists( $Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS{$_} ), $_ . ' known' )
	foreach ( 'job.create.package_config', 'job.create.package_config.remove' );

# files_deploy
is_deeply(
	$jobs->validate_details( 'files_deploy', { dry_run => 1, force => 0 } ),
	{ dry_run => JSON::true(), force => JSON::false() },
	'files_deploy'
);
ok(
	!eval {
		$jobs->validate_details( 'files_deploy', { files => ['/etc/motd'] } );
		1;
	},
	'files come from the CMDB'
);
is( $permission->( 'files_deploy', {} ), 'job.create.files_deploy', 'files_deploy' );
ok( exists( $Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS{$_} ), $_ . ' known' )
	foreach ( 'job.create.files_deploy', 'files.list', 'files.sync', 'template.sign' );
{

	package Stub::Secrets;
	sub new     { return bless {}, $_[0] }
	sub resolve { return $_[1] }
}
{
	no warnings 'redefine';
	my %delivered_for;
	local *Monitoring::Sneck::DangerNoodle::CMDB::deliver = sub {
		%delivered_for = %{ $_[1] };
		return { files => { 'files_deploy.json' => 'eyJ2ZXJzaW9uIjoxfQ==' } };
	};
	my $server_data = $jobs->_server_data(
		'salt', {},
		{ job_type => 'files_deploy' },
		[ { id => 1, full_name => 'www:web:web-01' } ],
		Stub::Secrets->new
	);
	is( $delivered_for{job_type}, 'files_deploy', 'pinning knows the job type' );
	ok( exists( $server_data->{'www:web:web-01'}{files}{'files_deploy.json'} ), 'so files_deploy.json is pinned' );
}
is( $permission->( 'service', { action => 'unset', any_var => 1 } ),
	'job.create.service.set_any', 'any_var is its own' );
ok( exists( $Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS{ 'job.create.service.' . $_ } ),
	$_ . ' permission known' )
	foreach (qw(set unset set_any));
is( $permission->( 'package', { action => 'refresh' } ), 'job.create.package.refresh', 'refresh' );
is( $permission->( 'package', {} ),                      'job.create.package.upgrade', 'no action' );
is( $permission->( 'package', undef ),                   'job.create.package.upgrade', 'no details' );
ok( exists( $Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS{ $permission->( 'package', { action => $_ } ) } ),
	$_ . ' permission known' )
	foreach (qw(install remove upgrade refresh hold unhold));

# repo jobs
my $pgp = "-----BEGIN PGP PUBLIC KEY BLOCK-----\n\nmDMEat+ZDBYJ\n=p3Bx\n-----END PGP PUBLIC KEY BLOCK-----\n";
is_deeply(
	$jobs->validate_details(
		'repo',
		{
			action     => 'add',
			name       => 'docker',
			url        => 'https://download.docker.com/linux/debian',
			suites     => ['trixie'],
			components => ['stable'],
			key        => $pgp,
			update_db  => 1,
		}
	),
	{
		action     => 'add',
		name       => 'docker',
		url        => 'https://download.docker.com/linux/debian',
		suites     => ['trixie'],
		components => ['stable'],
		key        => $pgp,
		update_db  => JSON::true(),
	},
	'repo add'
);
is_deeply(
	$jobs->validate_details(
		'repo',
		{
			action => 'enable',
			name   => 'v3.20/community',
			jails  => ['www'],
			host   => 1
		}
	),
	{
		action => 'enable',
		name   => 'v3.20/community',
		jails  => ['www'],
		host   => JSON::true()
	},
	'repo enable, with / in the name'
);
my $repo_error = sub {
	my $error = '';
	if ( !eval { $jobs->validate_details( 'repo', $_[0] ); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};
like( $repo_error->( { action => 'add', name => 'a/b', url => 'https://x' } ),  qr/can not be added/, 'no / to add' );
like( $repo_error->( { action => 'add', name => 'x' } ),                        qr/"url" must be/, 'add needs a URL' );
like( $repo_error->( { action => 'add', name => 'x', url => 'https://x/"y' } ), qr/"url" must be/, 'quotes in URL' );
like(
	$repo_error->( { action => 'add', name => 'x', url => 'https://x', key => 'nope' } ),
	qr/"key" must be/,
	'not a key'
);
like(
	$repo_error->(
		{
			action         => 'add',
			name           => 'x',
			url            => 'https://x',
			key            => $pgp,
			allow_unsigned => 1
		}
	),
	qr/can not be given with/,
	'key and unsigned'
);
like(
	$repo_error->( { action => 'disable', name => 'x', url => 'https://x' } ),
	qr/"url" is only for add/,
	'add options only for add'
);
like( $repo_error->( { action => 'disable', name => '../x' } ), qr/"name" must be/,   'bad name' );
like( $repo_error->( { action => 'nuke',    name => 'x' } ),    qr/"action" must be/, 'bad action' );
like(
	$repo_error->( { action => 'add', name => 'x', url => 'https://x', suites => ['a b'] } ),
	qr/suite "a b"/,
	'bad suite'
);
like(
	$repo_error->(
		{
			action   => 'add',
			name     => 'x',
			url      => 'https://x',
			url_type => 'mirror'
		}
	),
	qr/"url_type"/,
	'bad url type'
);
like( $repo_error->( { action => 'enable', name => 'x', jails => ['-x'] } ), qr/jail name/, 'bad jail' );
is( $permission->( 'repo', { action => 'disable' } ), 'job.create.repo.disable', 'repo per action' );
is(
	$permission->( 'repo', { action => 'add', allow_unsigned => 1 } ),
	'job.create.repo.add_unsigned',
	'unsigned is its own'
);
is( $permission->( 'repo', { action => 'add' } ), 'job.create.repo.add',    'add' );
is( $permission->( 'repo', {} ),                  'job.create.repo.enable', 'repo no action' );
ok( exists( $Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS{ 'job.create.repo.' . $_ } ),
	$_ . ' repo permission known' )
	foreach (qw(add add_unsigned remove enable disable));

is_deeply( $jobs->validate_details( 'sneck_fetch', {} ), {}, 'sneck_fetch' );
ok( !eval { $jobs->validate_details( 'sneck_fetch', { run => 'x' } ); 1 }, 'sneck_fetch takes nothing' );
is_deeply( $jobs->validate_details( 'api_key_update', undef ), {}, 'api_key_update' );

my $ansible
	= $jobs->validate_details( 'ansible', { yaml => '- hosts: all', files => { 'vars.yml' => 'Zm9v' }, verbose => 1 } );
is( $ansible->{yaml}, '- hosts: all', 'ansible yaml' );
ok( $ansible->{verbose}, 'ansible verbose' );
ok(
	!eval {
		$jobs->validate_details( 'ansible', { yaml => 'x', files => { 'script' => 'Zm9v' } } );
		1;
	},
	'reserved file name'
);
ok(
	!eval {
		$jobs->validate_details( 'ansible', { yaml => 'x', files => { '../x' => 'Zm9v' } } );
		1;
	},
	'path in file name'
);
ok(
	!eval {
		$jobs->validate_details( 'ansible', { yaml => 'x', files => { '.x' => 'Zm9v' } } );
		1;
	},
	'dot file'
);
ok(
	!eval {
		$jobs->validate_details( 'ansible', { yaml => 'x', files => { 'x' => 'not base64!' } } );
		1;
	},
	'bad base64'
);

ok( $jobs->validate_details( 'script', { script => "#!/bin/sh\necho hi\n" } ), 'script' );
ok( !eval { $jobs->validate_details( 'nope', {} ); 1 },                        'unknown type' );

ok( Monitoring::Sneck::DangerNoodle::Jobs::valid_file_name('foo.tar.gz'),    'valid file name' );
ok( !Monitoring::Sneck::DangerNoodle::Jobs::valid_file_name('ansible.yaml'), 'ansible.yaml reserved' );

# staging
my $validate     = \&Monitoring::Sneck::DangerNoodle::Jobs::validate_stages;
my %stage_values = (
	canary_count => ' 10% ',
	batch        => '05',
	max_failures => '0',
	canary       => []
);
is_deeply( [ $validate->( \%stage_values ) ], [], 'good staging' );
is( $stage_values{canary_count}, '10%', 'staging trimmed' );
is( $stage_values{batch},        '5',   'staging tidied' );
%stage_values = ( batch => '' );
$validate->( \%stage_values );
is( $stage_values{batch}, undef, 'blank staging is undef' );

foreach my $bad (
	[ canary_count => '100%' ],
	[ canary_count => '0' ],
	[ batch        => '0' ],
	[ batch        => '101%' ],
	[ batch        => 'half' ],
	[ max_failures => '-1' ],
	[ canary       => 'www:web:web-01' ],
	[ canary       => ['/(/'] ],
	)
{
	my $shown = $bad->[1];
	if ( ref($shown) ) {
		$shown = $shown->[0];
	}
	ok( defined( ( $validate->( { @{$bad} } ) )[0] ), 'bad ' . $bad->[0] . ' ' . $shown );
} ## end foreach my $bad ( [ canary_count => '100%' ], [...])
ok( defined( ( $validate->( { canary => ['*'], canary_count => '1' } ) )[0] ), 'canary and canary_count clash' );

my $resolve = \&Monitoring::Sneck::DangerNoodle::Jobs::_resolve_count;
is( $resolve->( '10%', 25, 1 ), 3, 'percent rounds up' );
is( $resolve->( '10%', 25, 0 ), 2, 'percent rounds down' );
is( $resolve->( '1%',  5,  1 ), 1, 'percent at least 1 rounding up' );
is( $resolve->( '4',   25, 1 ), 4, 'plain count' );

# reboot jobs, see REBOOT
is_deeply( $jobs->validate_details( q{reboot}, {} ), { delay => 1 }, q{reboot delay defaults to 1 minute} );
is_deeply( $jobs->validate_details( q{reboot}, { delay => q{1440} } ), { delay => 1440 }, q{reboot delay up to 1440} );
foreach my $bad_delay ( 0, 1441, q{1.5}, q{soon}, [5] ) {
	my $shown = ref($bad_delay) ? q{array} : $bad_delay;
	ok( !eval { $jobs->validate_details( q{reboot}, { delay => $bad_delay } ); 1 }, q{reboot refuses delay } . $shown );
}
ok( !eval { $jobs->validate_details( q{reboot}, { run => q{x} } ); 1 }, q{reboot refuses run} );
is( Monitoring::Sneck::DangerNoodle::Jobs::job_permission( q{reboot}, {} ),
	q{job.create.reboot}, q{reboot permission} );
ok( exists( $Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS{q{job.create.reboot}} ),
	q{job.create.reboot is a known permission} );

# chain links, see CHAINS
{
	my $validate = \&Monitoring::Sneck::DangerNoodle::Jobs::validate_link;
	my ( $link, @errors ) = $validate->( {} );
	is_deeply(
		$link,
		{
			when           => q{succeeded},
			after_reboot   => JSON::false(),
			reboot_timeout => undef,
			delay          => 0,
			barrier        => JSON::false(),
			require        => undef,
			only_succeeded => JSON::false(),
			delegate       => JSON::false()
		},
		q{link defaults}
	);
	is( scalar(@errors), 0, q{and no errors} );
	( $link, @errors ) = $validate->( { when => q{always}, after_reboot => 1, delay => q{30} } );
	is( $link->{reboot_timeout}, 3600,      q{reboot_timeout defaults with after_reboot} );
	is( $link->{delay},          30,        q{delay kept} );
	is( $link->{when},           q{always}, q{when kept} );

	foreach my $bad (
		[ { when => q{maybe} },                           qr/"when"/ ],
		[ { after_reboot => 1, reboot_timeout => 59 },    qr/"reboot_timeout" must be/ ],
		[ { after_reboot => 1, reboot_timeout => 86401 }, qr/"reboot_timeout" must be/ ],
		[ { reboot_timeout => 600 },                      qr/needs "after_reboot"/ ],
		[ { delay => -1 },                                qr/"delay" must be/ ],
		[ { delay => [1] },                               qr/"delay" must be/ ],
		)
	{
		( $link, @errors ) = $validate->( $bad->[0] );
		like( join( q{ }, @errors ), $bad->[1], q{bad link } . join( q{,}, sort( keys( %{ $bad->[0] } ) ) ) );
	} ## end foreach my $bad ( [ { when => q{maybe} }, qr/"when"/...])
}

# spread_by, keeping pairs apart
{
	my $spread = \&Monitoring::Sneck::DangerNoodle::Jobs::_spread;
	my $key    = \&Monitoring::Sneck::DangerNoodle::Jobs::spread_key;
	my @vms    = (
		{
			id        => 1,
			full_name => 'www:db:db-01',
			runs_on   => 'www:kvm:kvm-01',
			chassis   => 'C1',
			cmdb_vars => { pair => 'a' }
		},
		{
			id        => 2,
			full_name => 'www:db:db-02',
			runs_on   => 'www:kvm:kvm-02',
			chassis   => 'C1',
			cmdb_vars => { pair => 'a' }
		},
		{
			id        => 3,
			full_name => 'www:web:web-01',
			runs_on   => 'www:kvm:kvm-01',
			chassis   => 'C2',
			cmdb_vars => { pair => 'b' }
		},
		{
			id        => 4,
			full_name => 'www:web:web-02',
			runs_on   => 'www:kvm:kvm-01',
			chassis   => 'C2',
			cmdb_vars => { ha => { pair => 'b' } }
		},
		{ id => 5, full_name => 'www:web:web-03', runs_on => undef, chassis => undef, cmdb_vars => undef },
	);
	is( $key->( $vms[0], 'hypervisor' ),  'www:kvm:kvm-01', 'hypervisor key' );
	is( $key->( $vms[0], 'chassis' ),     'C1',             'chassis key' );
	is( $key->( $vms[0], 'var:pair' ),    'a',              'var key' );
	is( $key->( $vms[3], 'var:ha.pair' ), 'b',              'nested var key' );
	is( $key->( $vms[4], 'hypervisor' ),  undef,            'no key' );
	is( $key->( $vms[0], undef ),         undef,            'no spread_by' );
	my $names = sub {
		return [
			map {
				[ map { $_->{id} } @{$_} ]
			} @{ $_[0] }
		];
	};
	is_deeply(
		$names->( $spread->( \@vms, 5, 'hypervisor' ) ),
		[ [ 1, 2, 5 ], [3], [4] ],
		'one per hypervisor per stage, as many stages as the biggest host needs'
	);
	is_deeply( $names->( $spread->( \@vms, 2, 'hypervisor' ) ), [ [ 1, 2 ], [ 3, 5 ], [4] ], 'batch size kept too' );
	is_deeply( $names->( $spread->( \@vms, 5, 'chassis' ) ),    [ [ 1, 3, 5 ], [ 2, 4 ] ],   'by chassis' );
	is_deeply( $names->( $spread->( \@vms, 5, 'var:pair' ) ),   [ [ 1, 3, 4, 5 ], [2] ],     'by a CMDB var' );
	is_deeply( $names->( $spread->( [], 5, 'hypervisor' ) ),    [],                          'nothing to spread' );

	my %values = ( spread_by => ' hypervisor ' );
	is_deeply( [ $validate->( \%values ) ], [], 'spread_by valid' );
	is( $values{spread_by}, 'hypervisor', 'spread_by trimmed' );
	%values = ( spread_by => '' );
	$validate->( \%values );
	is( $values{spread_by}, undef, 'blank spread_by is undef' );
	foreach my $bad ( 'pool', 'var:', 'var:a b', [] ) {
		like( join( "\n", $validate->( { spread_by => $bad } ) ), qr/"spread_by" must be/, 'bad spread_by refused' );
	}
	is_deeply( [ $validate->( { spread_by => 'switch' } ) ], [], 'spread_by switch valid' );
}

# spread_by switch, a host behind a MLAG pair sharing with both
{
	my $sets = \&Monitoring::Sneck::DangerNoodle::Jobs::_spread_sets;
	my $name = \&Monitoring::Sneck::DangerNoodle::Jobs::_switch_name;
	is( $name->('Core-SW1.example.com'), 'core-sw1',          'switch name without its domain' );
	is( $name->('00:1C:73:AA:BB:01'),    '00:1c:73:aa:bb:01', 'a chassis MAC kept whole' );
	is( $name->('192.0.2.2'),            '192.0.2.2',         'a address kept whole' );
	is( $name->(' '),                    undef,               'nothing' );
	my @hosts = (
		{ id => 1, full_name => 'a', switches => ['sw1'] },
		{ id => 2, full_name => 'b', switches => [ 'sw1', 'sw2' ] },
		{ id => 3, full_name => 'c', switches => ['sw2'] },
		{ id => 4, full_name => 'd', switches => ['sw3'] },
		{ id => 5, full_name => 'e', switches => [] },
	);
	my $names = sub {
		return [
			map {
				[ map { $_->{full_name} } @{$_} ]
			} @{ $_[0] }
		];
	};
	is_deeply(
		$names->( $sets->( \@hosts, 10 ) ),
		[ [ 'b', 'd', 'e' ], [ 'a', 'c' ] ],
		'none sharing a switch in a stage, the MLAG one first'
	);
	is_deeply( $names->( $sets->( \@hosts, 2 ) ), [ [ 'b', 'd' ], [ 'a', 'c' ], ['e'] ], 'the batch size kept' );
	is_deeply( $names->( $sets->( [],      2 ) ), [],                                    'nothing to spread' );
	is( Monitoring::Sneck::DangerNoodle::Jobs::spread_key( $hosts[1], 'switch' ), 'sw1,sw2', 'switch key' );
	is( Monitoring::Sneck::DangerNoodle::Jobs::spread_key( $hosts[4], 'switch' ), undef,     'no switches, no key' );
}

# network_config needs a confirm window
{
	ok( !eval { $jobs->validate_details( 'network_config', {} ); 1 }, 'refused without confirm' );
	like( $EVAL_ERROR, qr/"confirm" is needed for network_config/, 'saying why' );
	is_deeply( $jobs->validate_details( 'network_config', { confirm => 120 } ), { confirm => 120 }, 'fine with one' );
	is_deeply(
		$jobs->validate_details( 'network_config', { dry_run => 1 } ),
		{ dry_run => JSON::true() },
		'a dry run needs none'
	);
	is_deeply(
		[ Monitoring::Sneck::DangerNoodle::Jobs::job_permissions( 'network_config', {} ) ],
		['job.create.network_config'],
		'its permission'
	);
}

# what a config task is verified by
my $verify_vars = \&Monitoring::Sneck::DangerNoodle::Jobs::verify_vars;
is_deeply( [ $verify_vars->( 'package_config', {} ) ],           ['packages'], 'a config job its var' );
is_deeply( [ $verify_vars->( 'network_config', {} ) ],           ['network'],  'network too' );
is_deeply( [ $verify_vars->( 'package_config', { dry_run => 1 } ) ], [],       'not a dry run' );
is_deeply( [ $verify_vars->( 'shell', { run => 'true' } ) ],    [],           'not a shell job' );
is_deeply( [ $verify_vars->( 'ensure', { order => [ 'packages', 'services' ] } ) ],
	[ 'packages', 'services' ], 'ensure its steps' );
is_deeply(
	[
		$verify_vars->(
			'multi',
			{
				steps => [
					{ name => 'a', job_type => 'package_config', details => {} },
					{ name => 'b', job_type => 'service_config', details => { dry_run => 1 } },
					{ name => 'c', job_type => 'files_deploy',   when    => 'rollback' },
					{ name => 'd', job_type => 'shell',          details => { run => 'true' } },
				]
			}
		)
	],
	['packages'],
	'multi its steps, not dry runs or rollbacks'
);

# failure correlation
{
	my $correlate = \&Monitoring::Sneck::DangerNoodle::Jobs::correlate;
	my %common    = ( 'system.os_release=14.3' => 1 );
	my $found     = $correlate->(
		failed => {
			1 => { %common, 'system.bios_version=2.1' => 1, 'packages.zsh=5.9' => 1 },
			2 => { %common, 'system.bios_version=2.1' => 1 },
		},
		succeeded => {
			3 => { %common, 'system.bios_version=2.4' => 1, 'packages.zsh=5.9' => 1 },
			4 => { %common, 'system.bios_version=2.4' => 1 },
		},
		remaining => { 5 => { 'system.bios_version=2.1' => 1 }, 6 => { 'system.bios_version=2.4' => 1 } },
	);
	is_deeply(
		$found,
		[
			{
				feature   => 'system.bios_version=2.1',
				present   => 1,
				score     => 1,
				failed    => 2,
				succeeded => 0,
				remaining => 1
			},
			{
				feature   => 'system.bios_version=2.4',
				present   => 0,
				score     => 1,
				failed    => 0,
				succeeded => 2,
				remaining => 1
			},
		],
		'correlate finds what sets the failed apart, both ways, and leaves out what all share'
	);
	is_deeply( $correlate->( failed => { 1 => {} }, succeeded => {} ), [], 'correlate needs a succeeded one' );
	is( scalar( @{ $correlate->( %{ { failed => { 1 => { a => 1, b => 1 } }, succeeded => { 2 => {} } } }, limit => 1 ) } ),
		1, 'correlate limit' );
	is_deeply(
		[ sort $Monitoring::Sneck::DangerNoodle::Jobs::CORRELATE_FEATURES{packages}->( { name => 'zsh', version => '5.9' } ) ],
		['packages.zsh=5.9'],
		'package feature'
	);
	is_deeply( [ $Monitoring::Sneck::DangerNoodle::Jobs::CORRELATE_FEATURES{packages}->( { name => 'zsh', oslvm => 'jail/www' } ) ],
		[], 'jailed packages left out' );
	my $firmware_features = $Monitoring::Sneck::DangerNoodle::Jobs::CORRELATE_FEATURES{firmware};
	is_deeply(
		[
			$firmware_features->(
				{ kind => 'nic', driver => 'ixgbe', driver_version => '5.19.9', model => '82599ES', firmware => '0x800003df' }
			)
		],
		[ 'firmware.driver=ixgbe 5.19.9', 'firmware.firmware=82599ES 0x800003df' ],
		'firmware features'
	);
	is_deeply( [ $firmware_features->( { kind => 'bmc', vendor => 'Supermicro', firmware => '1.71' } ) ],
		['firmware.firmware=Supermicro 1.71'], 'firmware feature, vendor without a model' );
	is_deeply( [ $firmware_features->( { kind => 'bmc', firmware => '1.71' } ) ],
		['firmware.firmware=bmc 1.71'], 'firmware feature, kind without a model or vendor' );
	is_deeply( [ $firmware_features->( { kind => 'bios', vendor => 'Dell Inc.', firmware => '2.19.0' } ) ],
		[], 'BIOS left out, a system feature already' );
}

# a boolean is not a number, though it stringifies as one
foreach my $timeout (qw(pickup_timeout run_timeout)) {
	my $error = '';
	if ( !eval { $jobs->plan( job_type => 'shell', job_details => { run => 'true' }, $timeout => JSON::true() ); 1 } ) {
		$error = $EVAL_ERROR;
	}
	like( $error, qr/"$timeout" must be a positive integer/, $timeout . ' true refused' );
}

done_testing;
