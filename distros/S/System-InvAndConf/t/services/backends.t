#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use System::InvAndConf::Util;
use System::InvAndConf::Services;
use System::InvAndConf::Services::backends::FreeBSD;
use System::InvAndConf::Services::backends::Linux::OpenRC;
use System::InvAndConf::Services::backends::Linux::systemd;

# Commands are answered from %answers, keyed by the command joined by
# spaces, each an array ref of the output and exit code.
my %answers;
my @ran;
{
	no warnings 'redefine';
	*System::InvAndConf::Util::run_command_status = sub {
		my $command = join( ' ', @_ );
		push( @ran, $command );
		return @{ $answers{$command} // [ undef, -1 ] };
	};
}

# systemd
my $systemd = 'System::InvAndConf::Services::backends::Linux::systemd';
is_deeply(
	$systemd->can('status_from_show')
		->( $systemd->can('parse_show')->("LoadState=loaded\nActiveState=active\nUnitFileState=enabled\n") ),
	{ exists => 1, enabled => 1, running => 1, masked => 0, enable_state => 'enabled' },
	'running and enabled'
);
is_deeply(
	$systemd->can('status_from_show')
		->( { LoadState => 'not-found', ActiveState => 'inactive', UnitFileState => '' } ),
	{ exists => 0, enabled => undef, running => 0, masked => 0, enable_state => undef },
	'not found'
);
is_deeply(
	$systemd->can('status_from_show')
		->( { LoadState => 'masked', ActiveState => 'inactive', UnitFileState => 'masked-runtime' } ),
	{ exists => 1, enabled => 0, running => 0, masked => 1, enable_state => 'masked-runtime' },
	'masked'
);

my $show = 'systemctl -M web --no-pager show -p LoadState -p ActiveState -p UnitFileState -- ';
$answers{ $show . 'nginx' } = [ "LoadState=loaded\nActiveState=inactive\nUnitFileState=static\n", 0 ];
my $status = $systemd->status( { machine => 'web' }, [ 'nginx', 'redis' ] );
is( $status->{nginx}{enabled},      undef,    'static is neither' );
is( $status->{nginx}{enable_state}, 'static', 'raw state kept' );
is( $status->{redis},               undef,    'unreachable is undef' );

$answers{'systemctl --no-pager --no-legend list-units --type=service --all --plain'} = [
	"cron.service                loaded active   running Regular background program processing daemon\n"
		. "nfs.service                 loaded inactive dead    NFS server\n",
	0
];
$answers{'systemctl --no-pager --no-legend list-unit-files --type=service'}
	= [ "cron.service       enabled  enabled\ngetty\@.service    enabled  enabled\nnfs.service   disabled -\n", 0 ];
is_deeply(
	$systemd->list( {} ),
	[
		{
			name            => 'cron.service',
			enabled         => 1,
			default_enabled => 1,
			running         => 1,
			rcvar           => undef,
			description     => 'Regular background program processing daemon'
		},
		{
			name            => 'nfs.service',
			enabled         => 0,
			default_enabled => undef,
			running         => 0,
			rcvar           => undef,
			description     => 'NFS server'
		},
	],
	'systemd list, without templates'
);
is_deeply(
	$systemd->can('parse_unit_files')->("ssh.service enabled disabled\nold.service enabled\n"),
	[
		{ name => 'ssh.service', state => 'enabled', preset => 'disabled' },
		{ name => 'old.service', state => 'enabled', preset => undef },
	],
	'unit files with and without a preset'
);

# OpenRC
my $openrc = 'System::InvAndConf::Services::backends::Linux::OpenRC';
is_deeply(
	$openrc->can('parse_rc_update')->("                sshd |      default\n           hwclock | boot default\n"),
	{ sshd => ['default'], hwclock => [ 'boot', 'default' ] },
	'rc-update show'
);
$answers{'rc-update show'}            = [ "  sshd | boot default\n", 0 ];
$answers{'rc-service -e sshd'}        = [ '',                        0 ];
$answers{'rc-service sshd status'}    = [ " * status: started\n",    0 ];
$answers{'rc-service -e chronyd'}     = [ '',                        0 ];
$answers{'rc-service chronyd status'} = [ " * status: stopped\n",    3 ];
$answers{'rc-service -e nope'}        = [ '',                        1 ];
$status                               = $openrc->status( {}, [ 'sshd', 'chronyd', 'nope' ] );
is_deeply(
	$status->{sshd},
	{ exists => 1, enabled => 1, running => 1, masked => 0, runlevels => [ 'boot', 'default' ] },
	'OpenRC running and enabled'
);
is_deeply( [ @{ $status->{chronyd} }{qw(exists enabled running)} ], [ 1, 0, 0 ], 'OpenRC stopped' );
is( $status->{nope}{exists}, 0, 'OpenRC not found' );
is_deeply(
	[ map { join( ' ', @{ $_->{command} } ) } $openrc->steps( 'disable', 'sshd', {}, $status->{sshd} ) ],
	[ 'rc-update del sshd boot', 'rc-update del sshd default' ],
	'disable takes it out of every runlevel'
);
is_deeply(
	[ $openrc->steps( 'enable', 'chronyd', {}, $status->{chronyd} ) ]->[0]{command},
	[ 'rc-update', 'add', 'chronyd', 'default' ],
	'enable adds to default'
);
is_deeply( [ $openrc->steps( 'reload', 'sshd', {}, $status->{sshd} ) ]->[0]{command},
	[ 'rc-service', 'sshd', 'reload' ], 'rc-service' );

# FreeBSD
my $freebsd = 'System::InvAndConf::Services::backends::FreeBSD';
is_deeply(
	$freebsd->can('parse_enabled')->("/etc/rc.d/sshd\n/usr/local/etc/rc.d/nginx\n"),
	[ 'sshd', 'nginx' ],
	'service -e'
);
is( $freebsd->can('running_from_status')->( 1, "sshd is not running.\n" ),      0,     'not running' );
is( $freebsd->can('running_from_status')->( 0, "sshd is running as pid 1.\n" ), 1,     'running' );
is( $freebsd->can('running_from_status')->( 1, '' ),                            undef, 'no status command' );

$answers{'service -j www -l'}              = [ "netif\nnginx\nsshd\n",         0 ];
$answers{'service -j www nginx enabled'}   = [ '',                             0 ];
$answers{'service -j www nginx onestatus'} = [ "nginx is running as pid 7.\n", 0 ];
$answers{'service -j www netif enabled'}   = [ '',                             0 ];
$answers{'service -j www netif onestatus'} = [ '',                             1 ];
$status                                    = $freebsd->status( { jail => 'www' }, [ 'nginx', 'netif', 'redis' ] );
is_deeply( $status->{nginx}, { exists => 1, enabled => 1, running => 1,     masked => 0 }, 'FreeBSD running' );
is_deeply( $status->{netif}, { exists => 1, enabled => 1, running => undef, masked => 0 }, 'no status command' );
is( $status->{redis}{exists}, 0, 'FreeBSD not found' );
is_deeply( $freebsd->status( { jail => 'db' }, ['x'] ),                { x => undef }, 'jail not running' );
is_deeply( [ $freebsd->steps( 'enable', 'nginx', {} ) ]->[0]{command}, [ 'service', 'nginx', 'enable' ], 'enable' );

$answers{'service -l'}              = [ "hostname\nnginx\nsshd\n",                    0 ];
$answers{'service -e'}              = [ "/usr/local/etc/rc.d/nginx\n",                0 ];
$answers{'service nginx onestatus'} = [ "nginx is not running.\n",                    1 ];
$answers{'sysrc -D -A -e'}          = [ "sshd_enable=\"YES\"\nnginx_enable=\"NO\"\n", 0 ];
my $rcvar_script = $System::InvAndConf::Services::backends::FreeBSD::RCVAR_SCRIPT;
$answers{ join( ' ', '/bin/sh', '-c', $rcvar_script, 'sh', 'hostname', 'nginx', 'sshd' ) }
	= [ "## hostname\n## nginx\nnginx_enable=\"YES\"\n## sshd\nsshd_enable=\"NO\"\n", 0 ];
is_deeply(
	$freebsd->list( {} ),
	[
		{
			name            => 'hostname',
			enabled         => 1,
			default_enabled => 1,
			rcvar           => '',
			running         => undef,
			pid             => undef,
			description     => undef
		},
		{
			name            => 'nginx',
			enabled         => 1,
			default_enabled => 0,
			rcvar           => 'nginx_enable',
			running         => 0,
			pid             => undef,
			description     => undef
		},
		{
			name            => 'sshd',
			enabled         => 0,
			default_enabled => 1,
			rcvar           => 'sshd_enable',
			running         => undef,
			pid             => undef,
			description     => undef
		},
	],
	'FreeBSD list, a script without a rcvar enabled as it always runs'
);
my $default_enabled = $freebsd->can('default_enabled');
is( $default_enabled->( { background_fsck => 'YES' }, 'background_fsck' ), 1, 'default by its rcvar, not its name' );
is( $default_enabled->( { dumpdev => 'AUTO' },        'dumpdev' ),         0, 'only yes is on, as for checkyesno' );
is( $default_enabled->( { ntpdate_enable => 'NO' },   'ntpdate_enable' ),  0, 'no is off' );
is( $default_enabled->( {},                           'redis_enable' ),    0, 'not in the defaults is off' );
is( $default_enabled->( {},                           '' ),                1, 'no rcvar always runs' );
is( $default_enabled->( undef,                        'redis_enable' ),    undef, 'defaults not read' );

# rcvars, as service NAME rcvar and the scripts give them
my $rcvars
	= $freebsd->can('parse_rcvars')
	->(   "## bgfsck\n# background_fsck : Run fsck in background\n#\nbackground_fsck=\"YES\"\n#   (default: \"\")\n\n"
		. "#@ /etc/rc.d/bgfsck\n#= name=\"background_fsck\"\n#= rcvar=\"background_fsck\"\n"
		. "## cleartmp\n# cleartmp : Purge /tmp directory\n#\n\n#@ /etc/rc.d/cleartmp\n"
		. "#= name=\"cleartmp\"\n#= rcvar1=\"clear_tmp_enable\"\n#> clear_tmp_X\n#> rcvar1\n"
		. "## mysql-server\n# mysql\n#\nmysql_enable=\"NO\"\n#   (default: \"\")\n"
		. "#@ /usr/local/etc/rc.d/mysql-server\n#= name=mysql\n#= rcvar=mysql_enable\n#= rcvar2=\"\${name}_x_enable\"\n"
		. "## savecore\n# savecore : Save a core dump of the operating system\n#\nsavecore_enable=\"NO\"\n"
		. "#@ /etc/rc.d/savecore\n#= name=\"savecore\"\n#= rcvar=\"savecore_enable\"\n"
		. "#> dumpdev\n#> dumpdir\n#> hostname\n#> name\n#> savecore_flags\n"
		. "## utx\n#@ /etc/rc.d/utx\n#= name=\"utx\"\n"
		. "## gone\n" );
is_deeply(
	$rcvars,
	{
		bgfsck => {
			name          => 'background_fsck',
			rcvar         => 'background_fsck',
			path          => '/etc/rc.d/bgfsck',
			hidden_rcvars => [],
			reads         => []
		},
		cleartmp => {
			name          => 'cleartmp',
			rcvar         => '',
			path          => '/etc/rc.d/cleartmp',
			hidden_rcvars => ['clear_tmp_enable'],
			reads         => [ 'clear_tmp_X', 'rcvar1' ]
		},
		'mysql-server' => {
			name          => 'mysql',
			rcvar         => 'mysql_enable',
			path          => '/usr/local/etc/rc.d/mysql-server',
			hidden_rcvars => ['mysql_x_enable'],
			reads         => []
		},
		savecore => {
			name          => 'savecore',
			rcvar         => 'savecore_enable',
			path          => '/etc/rc.d/savecore',
			hidden_rcvars => [],
			reads         => [ 'dumpdev', 'dumpdir', 'hostname', 'name', 'savecore_flags' ]
		},
		utx  => { name => 'utx', rcvar => '', path => '/etc/rc.d/utx', hidden_rcvars => [], reads => [] },
		gone => { name => undef, rcvar => '', path => undef,           hidden_rcvars => [], reads => [] },
	},
	'rcvars: rc names, a hidden rcvar with ${name} filled in, the vars read, the name from the script, and one not found'
);
my $matcher = $freebsd->can('matcher');
my %known   = map { $_ => 1 } qw(clear_tmp_X clear_tmp_enable dumpdev dumpdir hostname savecore_enable);
is_deeply(
	$matcher->( 'cleartmp', $rcvars->{cleartmp}, \%known ),
	{ prefixes => { cleartmp_ => 3, clear_tmp_ => 1 }, names => {}, reads => { clear_tmp_X => 1 } },
	'cleartmp, by its hidden rcvar and what it reads, rcvar1 being a local'
);
is_deeply(
	$matcher->( 'bgfsck', $rcvars->{bgfsck}, \%known ),
	{ prefixes => { background_fsck_ => 3 }, names => { background_fsck => 1 }, reads => {} },
	'a rcvar not ending in _enable is a name as is'
);
is_deeply(
	$matcher->( 'ipfw', { name => 'ipfw', rcvar => 'firewall_enable', hidden_rcvars => [], reads => [] }, \%known ),
	{ prefixes => { ipfw_ => 3, firewall_ => 1 }, names => {}, reads => {} },
	'ipfw, by its rcvar'
);
is_deeply(
	$matcher->( 'savecore', $rcvars->{savecore}, \%known ),
	{ prefixes => { savecore_ => 3 }, names => {}, reads => { dumpdev => 1, dumpdir => 1, hostname => 1 } },
	'savecore, the rc.conf vars it reads, not its locals'
);
is_deeply(
	$matcher->( 'php-fpm', undef, \%known ),
	{ prefixes => { php_fpm_ => 3 }, names => {}, reads => {} },
	'guessed without rcvars'
);
$answers{ join( ' ', 'jexec', 'www', '/bin/sh', '-c', $rcvar_script, 'sh', 'mysql-server', 'php-fpm' ) }
	= [ "## mysql-server\n# mysql\n#\nmysql_enable=\"NO\"\n#> mysql_dbdir\n## php-fpm\n", 0 ];
$answers{'sysrc -j www -a -e'}    = [ "mysql_dbdir=\"/db\"\n", 0 ];
$answers{'sysrc -j www -D -A -e'} = [ "hostname=\"\"\n",       0 ];
is_deeply(
	$freebsd->var_matchers( { jail => 'www' }, [ 'mysql-server', 'php-fpm' ] ),
	{
		'mysql-server' => { prefixes => { mysql_   => 3 }, names => {}, reads => { mysql_dbdir => 1 } },
		'php-fpm'      => { prefixes => { php_fpm_ => 3 }, names => {}, reads => {} },
	},
	'var matchers in a jail, run inside it via jexec, rc.conf vars read inside it too'
);

# enabled and running
$answers{'service -j www -e'}             = [ "/etc/rc.d/sshd\n/usr/local/etc/rc.d/nginx\n/etc/rc.d/netif\n", 0 ];
$answers{'service -j www sshd onestatus'} = [ "sshd is not running.\n",                                       1 ];
is_deeply( $freebsd->enabled( { jail => 'www' } ), [ 'netif', 'nginx', 'sshd' ], 'FreeBSD enabled' );
is_deeply( $freebsd->running( { jail => 'www' } ), ['nginx'], 'FreeBSD running, enabled ones asked' );
$answers{'service -j www redis onestatus'} = [ "redis is running as pid 9.\n", 0 ];
$answers{'service -j www -l'}              = [ "netif\nnginx\nredis\nsshd\n",  0 ];
is_deeply( $freebsd->running( { jail => 'www' }, all => 1 ), [ 'nginx', 'redis' ], 'FreeBSD running, all' );
is( $freebsd->running( { jail => 'db' } ), undef, 'jail not running' );
is( System::InvAndConf::Services->enabled( os => 'freebsd', target => { jail => 'db' } ),
	undef, 'through System::InvAndConf::Services' );

$answers{'systemctl --no-pager --no-legend list-unit-files --type=service --state=enabled,enabled-runtime'}
	= [ "ssh.service enabled enabled\ngetty@.service enabled enabled\ncron.service enabled-runtime -\n", 0 ];
$answers{'systemctl --no-pager --no-legend list-units --type=service --state=running --plain'}
	= [ "ssh.service loaded active running OpenBSD Secure Shell server\n", 0 ];
is_deeply( $systemd->enabled( {} ), [ 'cron.service', 'ssh.service' ], 'systemd enabled, no templates' );
is_deeply( $systemd->running( {} ), ['ssh.service'],                   'systemd running' );
is( $systemd->running( { machine => 'web' } ), undef, 'machine not reachable' );

my $started_dir = tempdir( CLEANUP => 1 );
open( my $touch_fh, '>', $started_dir . '/sshd' ) or die($OS_ERROR);
close($touch_fh);
{
	no warnings 'once';
	local $System::InvAndConf::Services::backends::Linux::OpenRC::STARTED_DIR = $started_dir;
	is_deeply( $openrc->running( {} ), ['sshd'], 'OpenRC running' );
	$answers{'rc-service -l'} = [ "chronyd\nsshd\n", 0 ];
	is_deeply( [ map { $_->{running} } @{ $openrc->list( {} ) } ], [ 0, 1 ], 'OpenRC list has running' );
	local $System::InvAndConf::Services::backends::Linux::OpenRC::STARTED_DIR = $started_dir . '/nope';
	is( $openrc->running( {} ), undef, 'no started dir' );
}
is_deeply( $openrc->enabled( {} ), ['sshd'], 'OpenRC enabled' );

# the whole way, through System::InvAndConf::Services
@ran = ();
my $plan = System::InvAndConf::Services->plan(
	os       => 'freebsd',
	action   => 'start',
	services => [ 'nginx', 'netif' ],
	target   => { jail => 'www' },
	dry_run  => 1
);
is_deeply( $plan->{skipped}, [ { name => 'nginx', why => 'already running', fail => 0 } ], 'facts found by plan' );
is_deeply( $plan->{not_run}[0]{command}, [ 'service', '-j', 'www', 'netif', 'onestart' ],  'onestart' );

done_testing;
