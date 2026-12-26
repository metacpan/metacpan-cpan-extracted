#!perl
use 5.006;
use strict;
use warnings;
use Test::More;
use FindBin ();

BEGIN {
	use_ok('Log::Munger') || print "Bail out!\n";
}

# test the working tree's rule files rather than whatever copy happens to be
# installed; without this a stale installed share dir shadows the tree
$ENV{'LOG_MUNGER_RULES_DIR'} = $FindBin::Bin . '/../share' if ( -d $FindBin::Bin . '/../share' );

#
# The two web-server rule files, from the outside.
#
# Both are gateless: they carry no PROGRAM gate because these lines arrive off a
# log file rather than syslog, so the only thing keeping an access line and an
# error line apart is the shape of the line itself. That is a property of the
# engine's first-match-wins ordering rather than of any one pattern, so it is
# asserted here rather than in the files' own tests.
#
# That both files test clean is asserted in t/all_rules_clean.t.
#

#
# access logs
#
my $access = Log::Munger->new( 'rules' => ['http_access_logs'] );
isa_ok( $access, 'Log::Munger' );

# a raw combined line fed straight in as a string (no wrapping hash)
my $combined
	= '127.0.0.1 - frank [10/Oct/2000:13:55:36 -0700] "GET /apache_pb.gif HTTP/1.0" 200 2326 '
	. '"http://www.example.com/start.html" "Mozilla/4.08 [en] (Win98; I ;Nav)"';
is_deeply(
	$access->process_item( 'item' => $combined ),
	{   http_clientip    => '127.0.0.1',
		http_ident       => '-',
		http_auth        => 'frank',
		http_timestamp   => '10/Oct/2000:13:55:36 -0700',
		http_verb        => 'GET',
		http_request     => '/apache_pb.gif',
		http_httpversion => '1.0',
		http_response    => '200',
		http_bytes       => '2326',
		http_referrer    => 'http://www.example.com/start.html',
		http_agent       => 'Mozilla/4.08 [en] (Win98; I ;Nav)',
	},
	'raw combined access line enriches (string item)'
);

# a plain Common Log Format line via a MESSAGE hash (syslog-style delivery)
is_deeply(
	$access->process_item(
		'item' => { MESSAGE => '192.168.1.1 - - [12/Jul/2026:08:15:50 +0000] "GET / HTTP/1.1" 304 -' } ),
	{   http_clientip    => '192.168.1.1',
		http_ident       => '-',
		http_auth        => '-',
		http_timestamp   => '12/Jul/2026:08:15:50 +0000',
		http_verb        => 'GET',
		http_request     => '/',
		http_httpversion => '1.1',
		http_response    => '304',
	},
	'common log format via MESSAGE hash ("-" bytes omitted)'
);

# non-access text does not match
is( $access->process_item( 'item' => 'just some noise' ), undef, 'non-access line => undef' );

#
# error logs
#
my $error = Log::Munger->new( 'rules' => ['http_error_logs'] );
isa_ok( $error, 'Log::Munger' );

# apache 2.4 error line fed straight in as a raw string
is_deeply(
	$error->process_item(
		'item' => '[Wed Oct 11 14:32:52.123456 2000] [core:error] [pid 12345:tid 140234] '
			. '[client 192.168.1.1:1234] AH00128: File does not exist: /var/www/html/favicon.ico'
	),
	{   http_error_timestamp   => 'Wed Oct 11 14:32:52.123456 2000',
		http_error_module      => 'core',
		http_error_loglevel    => 'error',
		http_error_pid         => '12345',
		http_error_tid         => '140234',
		http_error_client_ip   => '192.168.1.1',
		http_error_client_port => '1234',
		http_error_code        => 'AH00128',
		http_error_message     => 'File does not exist: /var/www/html/favicon.ico',
	},
	'apache 2.4 error line enriches (raw string)'
);

# nginx error with the structured tail, via a MESSAGE hash
is_deeply(
	$error->process_item(
		'item' => {
			MESSAGE => '2000/10/11 14:32:52 [error] 12345#0: *67 open() "/x" failed (2: No such file or directory)'
				. ', client: 192.168.1.1, server: example.com, request: "GET /favicon.ico HTTP/1.1", host: "example.com"'
		}
	),
	{   http_error_timestamp    => '2000/10/11 14:32:52',
		http_error_loglevel     => 'error',
		http_error_pid          => '12345',
		http_error_tid          => '0',
		http_error_connectionid => '67',
		http_error_message      => 'open() "/x" failed (2: No such file or directory)',
		http_error_client_ip    => '192.168.1.1',
		http_error_server       => 'example.com',
		http_error_request      => 'GET /favicon.ico HTTP/1.1',
		http_error_host         => 'example.com',
	},
	'nginx error line enriches with structured tail'
);

# nginx cuts a line off at 2048 bytes, and a syslog transport may at 1024, so a
# client can pad one until its own ", client: " is there and nginx's is not. A line
# that long gives no address
foreach my $padding ( 100, 750 ) {
	my $padded = $error->process_item( 'item' => '2026/07/15 10:00:03 [error] 999#0: *4 user "a'
			. ( 'a' x $padding )
			. '" was not found, client: 203.0.113.7, server: example.com' );
	is( $padded->{'http_error_client_ip'}, '203.0.113.7', "nginx: a line padded by $padding still gives its address" );
}
foreach my $padding ( 'a' x 860, 'a' x 1960, "\x{e9}" x 980 ) {
	my $cut = $error->process_item(
		'item' => '2026/07/15 10:00:03 [error] 999#0: *4 user "' . $padding . ', client: 192.0.2.99, server: x' );
	ok( defined($cut) && !exists( $cut->{'http_error_client_ip'} ),
		'nginx: a line long enough to have been cut off gives no address' );
	like( $cut->{'http_error_message'}, qr/, client: 192\.0\.2\.99, server: x\z/, '...and keeps its text' );
}

# with nothing quoted ahead of the tail there is nothing of the client's to be
# planted, so only nginx's own limit applies
is( $error->process_item(
		'item' => '2026/07/15 10:00:03 [error] 999#0: *4 upstream timed out, client: 203.0.113.7, server: example.com, '
			. 'request: "GET /' . ( 'a' x 1500 ) . ' HTTP/1.1"'
	)->{'http_error_client_ip'},
	'203.0.113.7',
	'nginx: a long request still gives its address'
);

#
# the two must not reach into each other. Both are gateless, so with only one
# of them loaded a line belonging to the other has to come back as a miss.
#
is( $error->process_item( 'item' => '127.0.0.1 - - [12/Jul/2026:08:15:50 +0000] "GET / HTTP/1.1" 200 12' ),
	undef, 'access line => undef under error rules' );
is( $access->process_item(
		'item' => '[Wed Oct 11 14:32:52.123456 2000] [core:error] [pid 12345:tid 140234] '
			. '[client 192.168.1.1:1234] AH00128: File does not exist: /favicon.ico'
	),
	undef,
	'error line => undef under access rules'
);

done_testing();
