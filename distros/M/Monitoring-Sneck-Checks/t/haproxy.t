#!perl
use 5.014;
use strict;
use warnings;
use FindBin;
use Test::More;
use File::Slurp qw(read_file);
use File::Temp  ();
use HTTP::Response;
use IO::Socket::UNIX;
use LWP::UserAgent;
use Monitoring::Sneck::Checks;
use Monitoring::Sneck::Checks::haproxy;

my $data = $FindBin::Bin . '/data/haproxy';

# Sockets go in the system temp directory, not t/tmp, as a UNIX socket's path is limited to
# around 100 bytes, which a deep build directory can pass.
my $socket_dir = File::Temp::tempdir( CLEANUP => 1, TMPDIR => 1 );

# Forks a stats socket for each set in t/data/haproxy that answers "show stat" with that set's
# stat, then closes, as HAProxy does. Returns a hash ref of set to socket path.
my @server_pids;
my %sockets;
foreach my $set ( 'ok', 'server_down', 'backend_down', 'maint', 'garbage' ) {
	my $path   = $socket_dir . '/' . $set . '.sock';
	my $listen = IO::Socket::UNIX->new( Local => $path, Listen => 5 )
		or die( 'can not listen on ' . $path . ', ' . $! );
	my $pid = fork() // die( 'can not fork, ' . $! );
	if ( !$pid ) {
		my $stats = read_file( $data . '/' . $set . '/stat' );
		while ( my $client = $listen->accept ) {
			my $command = <$client> // '';
			print $client $stats if $command eq "show stat\n";
			close($client);
		}
		exit(0);
	}
	close($listen);
	push( @server_pids, $pid );
	$sockets{$set} = $path;
} ## end foreach my $set ( 'ok', 'server_down', 'backend_down'...)
END { kill( 'TERM', @server_pids ) if @server_pids }

my $run = sub {
	my ( $set, @args ) = @_;
	return Monitoring::Sneck::Checks->run( check => 'haproxy', args => [ '-s', $sockets{$set}, @args ] );
};

my $ok_perf = 'stats_sessions=0;;;0 web_sessions=12;;;0 web_up=3;;;0;3 web_down=0%;0;;0;100'
	. ' api_sessions=3;;;0 api_up=2;;;0;2 api_down=0%;0;;0;100';
is(
	$run->('ok')->{stdout},
	"HAPROXY OK - 3 backends, 5/5 servers up | $ok_perf\n",
	'all up, no check counted as up, stats backend without servers'
);
is(
	$run->( 'ok', '-b', 'web', '-b', 'mail' )->{stdout},
	"HAPROXY CRITICAL - 3 backends, 5/5 servers up, mail not there | $ok_perf\n",
	'--backend, one not there'
);
is( $run->( 'ok', '-b', 'web', '-b', 'api' )->{code}, 0, '--backend, all there' );

is(
	$run->('server_down')->{stdout},
	"HAPROXY WARNING - 3 backends, 4/5 servers up, web 1 of 3 down: app3 DOWN (L4CON)"
		. ' | stats_sessions=0;;;0 web_sessions=8;;;0 web_up=2;;;0;3 web_down=33.3%;0;;0;100'
		. " api_sessions=3;;;0 api_up=2;;;0;2 api_down=0%;0;;0;100\n",
	'a server down, quoted last_chk with a comma'
);
my $return = $run->( 'server_down', '-w', '50' );
is( $return->{code}, 0, 'server down under --warning' );
like( $return->{stdout}, qr/\AHAPROXY OK - .*, web 1 of 3 down: app3 DOWN \(L4CON\) \|/, 'still listed' );
like( $run->( 'server_down', '-c', '30' )->{stdout}, qr/web_down=33.3%;0;30;0;100/,      'over --critical' );
is( $run->( 'server_down', '-c', '30' )->{code}, 2, 'over --critical is CRITICAL' );
like(
	$run->( 'server_down', '-x', '^web/app3$' )->{stdout},
	qr/\AHAPROXY OK - 3 backends, 4\/4 servers up \|/,
	'--exclude a server'
);
like(
	$run->( 'server_down', '-x', '^(?:web|stats)$' )->{stdout},
	qr/\AHAPROXY OK - 1 backend, 2\/2 servers up \| api_sessions=3;;;0 api_up/,
	'--exclude backends'
);

$return = $run->( 'backend_down', '-w', '90' );
is( $return->{code}, 2, 'no servers up is CRITICAL whatever --warning is' );
like(
	$return->{stdout},
	qr/\AHAPROXY CRITICAL - 3 backends, 3\/5 servers up, api 2 of 2 down: api1 DOWN \(L4TOUT\), api2 DOWN 1\/2 \(L7STS\) \|/,
	'backend down'
);

is(
	$run->('maint')->{stdout},
	"HAPROXY WARNING - 4 backends, 4/5 servers up, db 1 of 2 down: db2 MAINT (resolution),"
		. ' maint: web/app2 MAINT, api/api2 DRAIN'
		. ' | stats_sessions=0;;;0 web_sessions=12;;;0 web_up=2;;;0;2 web_down=0%;0;;0;100'
		. ' api_sessions=3;;;0 api_up=1;;;0;1 api_down=0%;0;;0;100'
		. " db_sessions=2;;;0 db_up=1;;;0;2 db_down=50%;0;;0;100\n",
	'MAINT and DRAIN not counted, MAINT (resolution) is down'
);
like(
	$run->( 'maint', '-m' )->{stdout},
	qr/\AHAPROXY WARNING - 4 backends, 4\/7 servers up, web 1 of 3 down: app2 MAINT, api 1 of 2 down: api2 DRAIN, db 1 of 2 down: db2 MAINT \(resolution\) \|/,
	'--maint counts them as down, without check status'
);
like(
	$run->( 'maint', '-x', '^db$' )->{stdout},
	qr/\AHAPROXY OK - 3 backends, 3\/3 servers up, maint: web\/app2 MAINT, api\/api2 DRAIN \|/,
	'only maint is OK'
);

like(
	$run->('garbage')->{stdout},
	qr/\AHAPROXY UNKNOWN - \S+garbage\.sock did not give stats CSV\n\z/,
	'not stats CSV'
);
like(
	Monitoring::Sneck::Checks->run( check => 'haproxy', args => [ '-s', $socket_dir . '/nope.sock' ] )->{stdout},
	qr/\AHAPROXY CRITICAL - can not connect to \S+nope\.sock, /,
	'socket not there'
);
SKIP: {
	skip( 'root can connect to any socket', 1 ) if $> == 0;
	chmod( 0, $sockets{ok} );
	like( $run->('ok')->{stdout}, qr/\AHAPROXY UNKNOWN - can not connect to \S+ok\.sock, /, 'socket denied' );
	chmod( oct('0755'), $sockets{ok} );
}

is_deeply(
	Monitoring::Sneck::Checks::haproxy->new->parse_stats(qq{# pxname,svname,status,type,\nweb,"a,""b""",UP,2,\n\n}),
	[ { pxname => 'web', svname => 'a,"b"', status => 'UP', type => '2' } ],
	'parse_stats, quotes'
);
is( Monitoring::Sneck::Checks::haproxy->new->parse_stats("# pxname,svname,\nweb,app1,\n"),
	undef, 'parse_stats, without status or type' );

# the stats page, through a stand in for LWP that hands back $page and keeps the request
my $page = HTTP::Response->new( 200, 'OK', [], scalar( read_file( $data . '/ok/stat' ) ) );
my $request;
{
	no warnings 'redefine';
	local *LWP::UserAgent::request = sub { $request = $_[1]; return $page };
	my $url = sub {
		return Monitoring::Sneck::Checks->run(
			check => 'haproxy',
			args  => [ '-u', 'http://lb.example.org:8404/stats;csv', @_ ]
		);
	};

	is( $url->()->{stdout}, "HAPROXY OK - 3 backends, 5/5 servers up | $ok_perf\n", '--url' );
	is( $request->header('Authorization'),                            undef,        'no login without --user' );
	is( $url->( '-U', 'monitor', '-P', $data . '/password' )->{code}, 0,            '--password-file' );
	is_deeply( [ $request->authorization_basic ], [ 'monitor', 'secret' ], 'logged in with it' );
	$url->( '-U', 'monitor', '--password', 'hunter2' );
	is_deeply( [ $request->authorization_basic ], [ 'monitor', 'hunter2' ], '--password' );
	like(
		$url->( '-U', 'monitor', '-P', $data . '/nope' )->{stdout},
		qr/\AHAPROXY UNKNOWN - can not read \S+nope, /,
		'--password-file not there'
	);

	$page = HTTP::Response->new( 401, 'Unauthorized' );
	is(
		$url->()->{stdout},
		"HAPROXY UNKNOWN - http://lb.example.org:8404/stats;csv, 401 Unauthorized\n",
		'wants a login'
	);
	$page = HTTP::Response->new( 503, 'Service Unavailable' );
	is( $url->()->{code}, 2, 'stats page erroring' );
	$page = HTTP::Response->new(
		500,
		"Can't connect to lb.example.org:8404 (Connection refused)\n",
		[ 'Client-Warning' => 'Internal response' ]
	);
	is(
		$url->()->{stdout},
		"HAPROXY CRITICAL - http://lb.example.org:8404/stats;csv, Can't connect to lb.example.org:8404 (Connection refused)\n",
		'stats page not answering'
	);
	$page = HTTP::Response->new( 200, 'OK', [], '<html><body>Statistics Report</body></html>' );
	like( $url->()->{stdout}, qr/did not give stats CSV, does --url end with ;csv\n\z/, 'HTML, not CSV' );
}

is( Monitoring::Sneck::Checks->run( check => 'haproxy', args => [ '-x', '(' ] )->{code},  3, '--exclude not a regex' );
is( Monitoring::Sneck::Checks->run( check => 'haproxy', args => [ '-P', '/x' ] )->{code}, 3, '-P without --user' );
is( Monitoring::Sneck::Checks->run( check => 'haproxy', args => [ '-U', 'monitor' ] )->{code},
	3, '--user without --url' );
is( Monitoring::Sneck::Checks->run( check => 'haproxy', args => [ '-u', 'ftp://lb.example.org/' ] )->{code},
	3, '--url not http' );

done_testing();
