#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use JSON;
use File::Temp  qw(tempdir);
use File::Path  qw(make_path);
use File::Slurp qw(read_file write_file);
use System::InvAndConf::Util;
use System::InvAndConf::Test qw(plan_ok);
use System::InvAndConf::Logging;
use System::InvAndConf::Logging::Config;

my $L     = 'System::InvAndConf::Logging::Config';
my $check = sub { return $L->check_config(@_) };

# checks
is_deeply(
	[
		$check->(
			{
				remote   => [ { host => 'log1.example.com' } ],
				journald => { SystemMaxUse       => '2G' },
				rotate   => { '/var/log/app.log' => { keep => 7, period => 'daily' } }
			}
		)
	],
	[],
	'valid'
);
is_deeply(
	[ $check->( { remote => [ { host => 'log1', protocol => 'tls' } ] } ) ],
	['remote log1 uses TLS, so needs a ca_file'],
	'TLS needs a CA'
);
like(
	join( ' ', $check->( { remote => [ { host => 'log1', select => 'auth.nope' } ] } ) ),
	qr/unknown level nope/,
	'bad level'
);
like(
	join( ' ', $check->( { remote => [ { host => 'log1', select => 'auth.none' } ] } ) ),
	qr/selects nothing/,
	'none alone selects nothing'
);
like(
	join( ' ', $check->( { remote => [ { host => 'log1' }, { host => 'log1', port => 514 } ] } ) ),
	qr/more than once/,
	'the same target twice'
);
like( join( ' ', $check->( { remote => [ { host => 'bad host' } ] } ) ), qr/not a host name or IP/, 'bad host' );
like( join( ' ', $check->( { journald => { Nope         => 1 } } ) ), qr/not one taken/, 'unknown journald setting' );
like( join( ' ', $check->( { journald => { SystemMaxUse => "2G\n" } } ) ), qr/is not a value/, 'newline refused' );
like(
	join( ' ', $check->( { rotate => { 'rel/path' => { keep => 1, period => 'daily' } } } ) ),
	qr/absolute path/,
	'relative rotate path'
);
is_deeply(
	[ $check->( { rotate => { '/var/log/app.log' => { keep => 7, period => 'daily', compress => 'false' } } } ) ],
	['compress of rotate /var/log/app.log is not true or false'],
	'a string such as false is not a flag'
);
like(
	join( ' ', $check->( { rotate => { '/var/log/a' => { keep => 1 } } } ) ),
	qr/needs a period or max_size/,
	'needs a period or size'
);
like( join( ' ', $check->( { nope => 1 } ) ), qr/unknown key/, 'unknown key' );

# normalize and rendering
my $remote = $L->can('normalize')->(
	{
		remote => [
			{ host => 'log1' },
			{ host => 'log2', protocol => 'tls', ca_file => '/etc/ssl/ca.pem', select => 'auth,authpriv.*' }
		]
	}
)->{remote};
is_deeply(
	$remote,
	[
		{ host => 'log1', port => 514, protocol => 'udp', select => '*.*' },
		{
			host     => 'log2',
			port     => 6514,
			protocol => 'tls',
			select   => 'auth,authpriv.*',
			ca_file  => '/etc/ssl/ca.pem'
		},
	],
	'defaults filled in'
);
my $syslogd = $L->can('remote_dropin')
	->( 'syslogd', [ { host => '2001:db8::1', port => 514, protocol => 'udp', select => '*.*' } ] );
like( $syslogd, qr/^\*\.\*\t\@\[2001:db8::1\]:514$/m, 'syslogd line, IPv6 in brackets' );
like( $syslogd, qr/\A# dangernoodle: \[/,             'starts with the config' );
my $rsyslog = $L->can('remote_dropin')->( 'rsyslog', $remote );
like( $rsyslog, qr/^\*\.\* action\(type="omfwd" target="log1" port="514" protocol="udp"\)$/m, 'rsyslog UDP' );
like(
	$rsyslog,
	qr/^auth,authpriv\.\* action\(.*protocol="tcp" StreamDriver="gtls".*StreamDriver\.CAFile="\/etc\/ssl\/ca\.pem".*resumeRetryCount="-1"\)$/m,
	'rsyslog TLS'
);
my $syslog_ng = $L->can('remote_dropin')->( 'syslog_ng', $remote, 's_src' );
like(
	$syslog_ng,
	qr/^destination d_dangernoodle_2 \{ network\("log2" port\(6514\) transport\("tls"\) tls\(ca-file\("\/etc\/ssl\/ca\.pem"\) peer-verify\(required-trusted\)\)\); \};$/m,
	'syslog-ng TLS destination'
);
like( $syslog_ng, qr/^log \{ source\(s_src\); destination\(d_dangernoodle_1\); \};$/m, 'no filter for *.*' );
like(
	$syslog_ng,
	qr/^log \{ source\(s_src\); filter\(f_dangernoodle_2\); destination\(d_dangernoodle_2\); \};$/m,
	'filter otherwise'
);
my $filter = $L->can('syslog_ng_filter');
is( $filter->('*.*'), undef, '*.* needs no filter' );
is(
	$filter->('auth,authpriv.*;kern.=crit'),
	'(facility(auth,authpriv)) or (facility(kern) and level(crit))',
	'facilities and an exact level'
);
is( $filter->('*.info;mail.none'), '(level(info..emerg)) and not facility(mail)', 'a level and up, less none' );
is( $filter->('*.*;mail.none'),    'not facility(mail)',                          'everything but' );
is( $L->can('size_kb')->('100M'),  102400,                                        'size in kB' );
is( $L->can('size_kb')->('10'),    1,                                             'at least 1' );

my $rotate = $L->can('normalize')->(
	{
		rotate => {
			'/var/log/nginx/*.log' =>
				{ keep => 14, period => 'daily', compress => JSON::true(), max_size => '100M' }
		}
	}
)->{rotate};
like(
	$L->can('rotate_dropin')->( 'newsyslog', $rotate ),
	qr{^/var/log/nginx/\*\.log\t640\t14\t102400\t\@T00\tGX$}m,
	'newsyslog line'
);
like(
	$L->can('rotate_dropin')->( 'logrotate', $rotate ),
	qr{^/var/log/nginx/\*\.log \{\n    daily\n    rotate 14\n    maxsize 100M\n    compress\n    missingok\n    notifempty\n\}$}m,
	'logrotate entry'
);
like(
	$L->can('rotate_dropin')->(
		'logrotate',
		$L->can('normalize')->( { rotate => { '/var/log/app.log' => { keep => 3, max_size => '100m' } } } )
			->{rotate}
	),
	qr{^    size 100M$}m,
	'logrotate size unit uppercased, as it does not take m'
);
like( $L->can('journald_dropin')->( { SystemMaxUse => '2G', Compress => 'yes' } ),
	qr/^\[Journal\]\nCompress=yes\nSystemMaxUse=2G\n\z/m, 'journald' );

# managed, read back and intact
my $managed = $L->can('managed');
is_deeply( $managed->( 'rsyslog', $rsyslog ), { config => $remote, intact => 1 }, 'read back' );
is( $managed->( 'rsyslog', $rsyslog . "*.* \@evil:514\n" )->{intact}, 0,     'changed by hand' );
is( $managed->( 'rsyslog', "*.* \@log1\n" ),                          undef, 'not ours' );

# plans
my %facts = (
	os       => 'linux',
	root     => 1,
	daemon   => 'rsyslog',
	journald => 1,
	rotator  => 'logrotate',
	init     => 'systemd',
	main     => { rsyslog => "\$IncludeConfig /etc/rsyslog.d/*.conf\n", logrotate => "include /etc/logrotate.d\n" },
	dropins  => { rsyslog => undef, journald => undef, logrotate => undef },
);
my $config = {
	remote   => [ { host => 'log1' } ],
	journald => { SystemMaxUse       => '2G' },
	rotate   => { '/var/log/app.log' => { keep => 7, period => 'weekly' } }
};
my $plan = $L->plan( config => $config, facts => \%facts );
plan_ok( $plan, 'the plan is well formed' );
is_deeply(
	[ map { $_->{summary} } @{ $plan->{steps} } ],
	[
		'write /etc/rsyslog.d/50-dangernoodle.conf',
		'check it via rsyslogd -N1',
		'restart systemctl restart rsyslog',
		'write /etc/systemd/journald.conf.d/dangernoodle.conf',
		'restart systemctl restart systemd-journald',
		'write /etc/logrotate.d/dangernoodle',
		'check it via logrotate -d',
	],
	'write, check, and restart each'
);
ok( ( !grep { !$_->{check} } grep { defined( $_->{command} ) } @{ $plan->{steps} } ),
	'every command puts the file back' );

# logrotate checked via its main config, failing on what is of ours: a
# error in the drop-in, or a log another file also rotates
{
	my $globbed = $L->plan(
		config => {
			rotate => {
				'/var/log/nginx/*.log'  => { keep => 14, period => 'daily' },
				'/var/log/app[0-9].log' => { keep => 7,  period => 'daily' }
			}
		},
		facts => \%facts
	);
	my ($check) = grep { ( $_->{summary} // '' ) eq 'check it via logrotate -d' } @{ $globbed->{steps} };
	is_deeply(
		$check->{command},
		[ 'logrotate', '-d', '/etc/logrotate.conf' ],
		'logrotate checked via its main config'
	);
	my %lines = (
		'error: nginx:1 duplicate log entry for /var/log/nginx/access.log'     => 1,
		'error: dangernoodle:3 duplicate log entry for /var/log/app1.log'      => 1,
		'error: dangernoodle:3 unknown unit \'m\''                             => 1,
		'error: found error in file dangernoodle, skipping'                    => 1,
		'error: other:1 duplicate log entry for /var/log/syslog'               => 0,
		'error: nginx:1 duplicate log entry for /var/log/nginx/old/access.log' => 0,
		'error: found error in file nginx, skipping'                           => 0,
		'error: stat of /var/log/other.log failed: No such file or directory'  => 0,
	);
	foreach my $line ( sort( keys(%lines) ) ) {
		is( ( $line =~ $check->{fail_pattern} ) ? 1 : 0, $lines{$line}, 'fails on ' . $line . ': ' . $lines{$line} );
	}
}
is_deeply( [ map { $_->{group} } @{ $plan->{steps} } ],
	[qw(remote remote remote journald journald rotate rotate)], 'grouped' );
my %written = map { $_->{path} => $_->{content} } grep { !defined( $_->{command} ) } @{ $plan->{steps} };
$facts{dropins}{$_} = $written{ $L->can('_path')->( $_, 'dropin', 'linux' ) } foreach qw(rsyslog journald logrotate);
is_deeply( $L->plan( config => $config, facts => \%facts )->{steps}, [], 'nothing to do once written' );
is( $L->can('_restart')->( { os => 'linux', init => 'procd' }, 'syslog_ng' )->[0],
	'/etc/init.d/syslog-ng', 'procd restarts via its init.d script' );
{
	my $unknown = $L->plan(
		config => { remote       => [ { host => 'log1' } ] },
		facts  => { %facts, init => undef, dropins => { rsyslog => undef } }
	);
	is(
		$unknown->{skipped}[0]{why},
		'the init system is not known, so rsyslog can not be restarted',
		'an init not known is not taken as OpenRC'
	);
}

my %bsd = (
	os      => 'freebsd',
	root    => 1,
	daemon  => 'syslogd',
	rotator => 'newsyslog',
	init    => 'rc',
	main    => { syslogd => "include /etc/syslog.d\n", newsyslog => "<include> /etc/newsyslog.conf.d/[!.]*.conf\n" },
	dropins => {},
);
$plan = $L->plan( config => { remote => [ { host => 'log1', protocol => 'tcp' } ] }, facts => \%bsd );
is_deeply( [ map { $_->{why} } @{ $plan->{skipped} } ], ['FreeBSD\'s syslogd only sends over UDP'],
	'syslogd UDP only' );
$plan = $L->plan( config => { remote => [ { host => 'log1' } ], journald => {} }, facts => \%bsd );
is_deeply(
	[ map { $_->{summary} } @{ $plan->{steps} } ],
	[ 'write /etc/syslog.d/dangernoodle.conf', 'restart service syslogd restart' ],
	'syslogd has no check'
);
is_deeply( [ map { $_->{kind} } @{ $plan->{skipped} } ], ['journald'], 'no journald on FreeBSD' );
$plan = $L->plan( config => { remote => [] }, facts => { %bsd, main => { syslogd => "*.* /var/log/all\n" } } );
like(
	$plan->{skipped}[0]{why},
	qr{/etc/syslog\.conf does not read /etc/syslog\.d},
	'a main config not reading the drop-in'
);
$plan = $L->plan( config => { remote => [] }, facts => { %bsd, daemon => undef } );
like( $plan->{skipped}[0]{why}, qr/no syslog daemon/, 'no daemon' );
ok( !eval { $L->plan( config => { remote => 1 },  facts => \%bsd );               1 }, 'invalid dies' );
ok( !eval { $L->plan( config => { remote => [] }, facts => { %bsd, root => 0 } ); 1 }, 'needs root' );
is( scalar( @{ $L->plan( config => { remote => [] }, facts => { %bsd, root => 0 }, dry_run => 1 )->{not_run} } ),
	2, 'dry runs do not' );

# applying, the file put back when the check fails
my $root = tempdir( CLEANUP => 1 );
local $System::InvAndConf::Util::ROOT = $root;
make_path( $root . '/etc/rsyslog.d' );
write_file( $root . '/etc/rsyslog.d/50-dangernoodle.conf', "old\n" );
my $failing = {
	steps => [
		{
			name     => 'edit',
			kind     => 'file',
			path     => '/etc/rsyslog.d/50-dangernoodle.conf',
			original => "old\n",
			content  => "new\n",
			group    => 'remote',
			summary  => 'edit'
		},
		{ command => [ 'sh', '-c', 'exit 1' ], check => 1, group => 'remote', summary => 'check', env => {} },
		{ command => ['true'], group => 'remote', summary => 'restart', env => {} },
	]
};
my $result = $L->apply($failing);
is( $result->{ok},                                              0,       'a failed check fails it' );
is( read_file( $root . '/etc/rsyslog.d/50-dangernoodle.conf' ), "old\n", 'and puts the drop-in back' );
like( $result->{steps}[2]{output}, qr/not done, as an earlier step of remote failed/, 'the restart is not run' );

# inventory
my $collected = System::InvAndConf::Logging->collect(
	facts         => { %facts, syslog_ng_source => undef },
	journald_text => "# /etc/systemd/journald.conf\n[Journal]\n#Storage=auto\nSystemMaxUse=1G\n"
		. "# /etc/systemd/journald.conf.d/dangernoodle.conf\n[Journal]\nSystemMaxUse=2G\n",
);
is( $collected->{syslog_daemon}, 'rsyslog', 'daemon' );
is_deeply( $collected->{journald}, { SystemMaxUse => '2G' }, 'journald, the last setting winning' );
is_deeply(
	$collected->{managed},
	{
		remote          => [ { host => 'log1', port => 514, protocol => 'udp', select => '*.*' } ],
		remote_intact   => 1,
		journald        => { SystemMaxUse => '2G' },
		journald_intact => 1,
		rotate          => { '/var/log/app.log' => { keep => 7, period => 'weekly', compress => 0, missing_ok => 1 } },
		rotate_intact   => 1,
	},
	'what was set, read back'
);
my $facts_found = $L->facts( os => 'linux', processes => [ 'init', 'systemd-journal', 'syslog-ng' ] );
is( $facts_found->{daemon},   'syslog_ng', 'syslog-ng found running' );
is( $facts_found->{journald}, 1,           'journald by its cut short name' );

# paths, by OS
my $path = $L->can('_path');
is( $path->( 'syslog_ng', 'main', 'freebsd' ), '/usr/local/etc/syslog-ng.conf', 'a port on FreeBSD under /usr/local' );
is( $path->( 'syslog_ng', 'dropin', 'freebsd' ), '/usr/local/etc/syslog-ng.d/dangernoodle.conf', 'and its drop-in' );
is( $path->( 'syslogd',   'main',   'freebsd' ), '/etc/syslog.conf',  'the base syslogd in /etc' );
is( $path->( 'rsyslog',   'main',   'openbsd' ), '/etc/rsyslog.conf', 'Linux paths for anything but FreeBSD' );
foreach my $table (qw(DROPINS MAIN_CONFIGS)) {
	no strict 'refs';
	my $by_os = \%{ 'System::InvAndConf::Logging::Config::' . $table };
	is_deeply(
		[ sort( keys( %{ $by_os->{freebsd} } ) ) ],
		[ sort( keys( %{ $by_os->{linux} } ) ) ],
		$table . ' has the same parts on each OS'
	);
}

done_testing();
