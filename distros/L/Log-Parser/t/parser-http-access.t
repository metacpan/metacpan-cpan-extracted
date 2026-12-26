#!perl
use 5.006;
use strict;
use warnings;
use Test::More;

use Log::Parser ();

# combined
my $parsed = Log::Parser::parse( 'http_access',
	'203.0.113.9 - neti [12/Jul/2026:08:15:50 -0500] "GET /.env HTTP/1.1" 404 196 "http://example.com/" "zgrab/0.x"'
);
ok( defined($parsed), 'combined line parsed' ) || BAIL_OUT('the most basic line did not parse');
is( $parsed->{format},     'combined',            'format' );
is( $parsed->{host},       '203.0.113.9',         'host' );
is( $parsed->{ident},      undef,                 'ident undef for -' );
is( $parsed->{user},       'neti',             'user' );
is( $parsed->{time},       '12/Jul/2026:08:15:50 -0500', 'time' );
is( $parsed->{request},    'GET /.env HTTP/1.1',  'request' );
is( $parsed->{method},     'GET',                 'method' );
is( $parsed->{path},       '/.env',               'path' );
is( $parsed->{protocol},   'HTTP/1.1',            'protocol' );
is( $parsed->{status},     '404',                 'status' );
is( $parsed->{bytes},      '196',                 'bytes' );
is( $parsed->{referer},    'http://example.com/', 'referer' );
is( $parsed->{user_agent}, 'zgrab/0.x',           'user_agent' );

# common (CLF)
$parsed = Log::Parser::parse( 'http_access',
	'198.51.100.7 - - [12/Jul/2026:08:15:51 -0500] "GET /index.html HTTP/1.1" 200 5120' );
ok( defined($parsed), 'CLF line parsed' );
is( $parsed->{format},     'clf', 'CLF format' );
is( $parsed->{referer},    undef, 'CLF referer undef' );
is( $parsed->{user_agent}, undef, 'CLF user_agent undef' );

# - for bytes, referer, and user agent
$parsed = Log::Parser::parse( 'http_access',
	'198.51.100.7 - - [12/Jul/2026:08:15:51 -0500] "GET / HTTP/1.1" 304 - "-" "-"' );
ok( defined($parsed), 'dashes line parsed' );
is( $parsed->{bytes},      undef,      'bytes undef for -' );
is( $parsed->{referer},    undef,      'referer undef for -' );
is( $parsed->{user_agent}, undef,      'user_agent undef for -' );
is( $parsed->{format},     'combined', 'still the combined format' );

# escaped quotes inside quoted fields
$parsed = Log::Parser::parse( 'http_access',
	'203.0.113.5 - - [12/Jul/2026:08:15:52 -0500] "GET /?q=\" OR 1=1 HTTP/1.1" 400 226 "-" "sneaky \"agent\""' );
ok( defined($parsed), 'escaped quote line parsed' );
is( $parsed->{user_agent}, 'sneaky \"agent\"', 'escaped quotes kept raw in user_agent' );
like( $parsed->{request}, qr/OR 1=1/, 'escaped quote request captured' );

# HTTP/0.9 style request, no protocol
$parsed = Log::Parser::parse( 'http_access',
	'203.0.113.6 - - [12/Jul/2026:08:15:53 -0500] "GET /index.html" 200 512' );
ok( defined($parsed), 'HTTP/0.9 line parsed' );
is( $parsed->{method},   'GET',         'HTTP/0.9 method' );
is( $parsed->{path},     '/index.html', 'HTTP/0.9 path' );
is( $parsed->{protocol}, undef,         'HTTP/0.9 protocol undef' );

# junk request... raw kept, split undef
$parsed = Log::Parser::parse( 'http_access',
	'203.0.113.7 - - [12/Jul/2026:08:15:54 -0500] "\x16\x03\x01" 400 226' );
ok( defined($parsed), 'junk request line parsed' );
is( $parsed->{method}, undef, 'junk request method undef' );
is( $parsed->{request}, '\x16\x03\x01', 'junk request kept raw' );

# the account is the client's to write, and a line must not go unparsed over it
foreach my $user ( 'john doe', '[x] y', 'a [b', 'x [y] z', '- -', 'a  b', '192.0.2.1 - x' ) {
	$parsed = Log::Parser::parse( 'http_access',
		'203.0.113.8 - ' . $user . ' [12/Jul/2026:08:15:54 -0500] "GET /pma/ HTTP/1.1" 401 226 "-" "x [y] z"' );
	ok( defined($parsed), 'a line with the account "' . $user . '" parses' );
	is( $parsed->{host},   '203.0.113.8',                'and its host is the client' );
	is( $parsed->{user},   $user,                        'and the account is whole' );
	is( $parsed->{time},   '12/Jul/2026:08:15:54 -0500', 'and the time is right' );
	is( $parsed->{status}, '401',                        'and so is the status' );
}
$parsed = Log::Parser::parse( 'http_access',
	'2001:db8::8 -  [12/Jul/2026:08:15:54 -0500] "GET /pma/ HTTP/1.1" 401 226' );
ok( defined($parsed), 'a empty account parses, over IPv6' );
is( $parsed->{host}, '2001:db8::8', 'the IPv6 host' );
is( $parsed->{user}, undef,         'and the account is absent' );

# a whole line written as the account, quotes escaped as Apache and nginx do
$parsed
	= Log::Parser::parse( 'http_access',
		'203.0.113.8 - x [1/Jan/2026:00:00:00 +0000] \"GET / HTTP/1.1\" 200 5 [12/Jul/2026:08:15:54 -0500] "GET /pma/ HTTP/1.1" 401 226'
	);
is( $parsed->{status}, '401',   'a line forged in the account does not set the status' );
is( $parsed->{path},   '/pma/', 'nor the path' );

# formats with something ahead of the client... the site must not come out as the host
foreach my $line (
	'www.example.com:80 203.0.113.8 - - [12/Jul/2026:08:15:54 -0500] "GET / HTTP/1.1" 401 226 "-" "x"',
	'www.example.com:80 203.0.113.8 - bob [12/Jul/2026:08:15:54 -0500] "GET / HTTP/1.1" 401 226 "-" "x"',
	'192.0.2.1:80 203.0.113.8 - - [12/Jul/2026:08:15:54 -0500] "GET / HTTP/1.1" 401 226 "-" "x"',
	'www.example.com - 203.0.113.8 - bob [12/Jul/2026:08:15:54 -0500] "GET / HTTP/1.1" 401 226 "-" "x"',
	'203.0.113.8 - [12/Jul/2026:08:15:54 -0500] "GET / HTTP/1.1" 401 226',
	)
{
	is( Log::Parser::parse( 'http_access', $line ), undef, 'not read as a common log line: ' . $line );
}

# garbage
is( Log::Parser::parse( 'http_access', 'Jul 12 08:15:50 mail01 sshd[123]: foo' ),
	undef, 'syslog line returns undef' );
is( Log::Parser::parse( 'http_access', undef ), undef, 'undef returns undef' );

ok( Log::Parser::is_known('http_access'), 'http_access is a known parser' );

done_testing;
