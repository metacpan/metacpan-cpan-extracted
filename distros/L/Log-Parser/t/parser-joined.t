#!perl
use 5.006;
use strict;
use warnings;
use Test::More;

use Log::Parser ();

# a record joined from several physical lines comes with its newlines, and every
# parser with a message has to take it with the message whole

my $detail = "\n    at Foo.pm line 1\n    at Bar.pm line 2";
my %heads  = (
	'bsd_syslog'   => 'Jul 12 08:15:50 mail01 app[123]: it broke',
	'ietf_syslog'  => '<38>1 2026-07-12T08:15:50.313437-05:00 mail01 app 123 - - it broke',
	'syslog'       => 'Jul 12 08:15:50 mail01 app[123]: it broke',
	'apache_error' => '[Thu Jun 27 11:55:44.569531 2013] [core:error] [pid 4101:tid 2992] [client 192.0.2.3:23456] it broke',
	'nginx_error'  => '2026/07/12 08:15:50 [error] 12345#0: *67 it broke',
	'raw'          => 'it broke',
);
foreach my $parser ( sort( keys(%heads) ) ) {
	my $parsed = Log::Parser::parse( $parser, $heads{$parser} . $detail );
	ok( defined($parsed), $parser . ' parses a joined record' ) || next;
	is( $parsed->{message}, 'it broke' . $detail, $parser . ' has the message whole' );
	my $single = Log::Parser::parse( $parser, $heads{$parser} . "\n" );
	is( $single->{message}, 'it broke', $parser . ' still drops the newline ending a line' );
}

# the client is still found, at the head for apache and at the tail for nginx
my $apache = Log::Parser::parse( 'apache_error', $heads{apache_error} . $detail );
is( $apache->{client}, '192.0.2.3', 'the client of a joined apache record' );
my $nginx
	= Log::Parser::parse( 'nginx_error',
		'2026/07/12 08:15:50 [error] 12345#0: *67 FastCGI sent in stderr: "PHP message: it broke' . $detail
		. '" while reading upstream, client: 192.0.2.4, server: example.com, request: "GET / HTTP/1.1", host: "example.com"' );
is( $nginx->{client}, '192.0.2.4', 'the client of a joined nginx record' );
like( $nginx->{message}, qr/Bar\.pm line 2" while reading upstream\z/, 'and its message' );

done_testing;
