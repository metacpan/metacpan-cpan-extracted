#!perl
# a non-ASCII name is the same UTF-8 bytes whichever parser read it
use 5.006;
use strict;
use warnings;
use Test::More;

use Log::Parser ();

# as UTF-8 bytes, one within Latin-1 and one past it, with the \u form of each
my %names = (
	"jos\xc3\xa9"              => 'josé',
	"\xe6\x97\xa5\xe6\x9c\xac" => '日本',
);

foreach my $name ( sort( keys(%names) ) ) {
	my $escaped = $names{$name};
	my $message = 'Invalid user ' . $name . ' from 192.0.2.7';

	my $text = Log::Parser::parse( 'bsd_syslog', 'Jul 12 08:15:50 host1 sshd[1]: ' . $message );
	is( $text->{message}, $message, $escaped . ' is bytes from bsd_syslog' );

	my $journal = Log::Parser::parse( 'journal', '{"MESSAGE":"' . $message . '","SYSLOG_IDENTIFIER":"sshd"}' );
	is( $journal->{message}, $message, '... and the same from journal' );

	my $json_syslog = Log::Parser::parse( 'json_syslog', '{"MESSAGE":"' . $message . '","PROGRAM":"sshd"}' );
	is( $json_syslog->{message}, $message, '... and from json_syslog' );

	my $json = Log::Parser::parse( 'json', '{"user":"' . $name . '","' . $name . '":1,"list":["' . $name . '"]}' );
	is( $json->{fields}{user},     $name, '... and from json' );
	is( $json->{fields}{'list.0'}, $name, '... inside a array' );
	is( $json->{fields}{$name},    1,     '... and as a key' );

	my $from_escape = Log::Parser::parse( 'json', '{"user":"' . $escaped . '"}' );
	is( $from_escape->{fields}{user}, $name, '... and written as a \u escape' );
} ## end foreach my $name ( sort( keys(%names) ) )

is_deeply(
	Log::Parser::utf8_bytes( { 'n' => 5, 'u' => undef, 'a' => [ "\x{e9}", 'x' ] } ),
	{ 'n' => 5, 'u' => undef, 'a' => [ "\xc3\xa9", 'x' ] },
	'utf8_bytes encodes the strings and leaves the rest'
);

done_testing;
