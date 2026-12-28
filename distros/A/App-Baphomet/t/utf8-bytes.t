#!perl
# a non-ASCII name is the same UTF-8 bytes whichever parser read it, so the
# gates that key, hash, or look one up agree across them, and a name past
# Latin-1 does not die in the ones that only take bytes
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp   qw( tempdir );
use MIME::Base64 qw( encode_base64 );
use Encode       ();

use Log::Parser          ();
use App::Baphomet::Rules ();
use Log::Gate::digest    qw( digest_of );

my $key = 'a key of sixteen bytes or more';

# as UTF-8 bytes, one within Latin-1 and one past it, with the \u form of each
my %names = (
	"jos\xc3\xa9"              => 'jos\u00e9',
	"\xe6\x97\xa5\xe6\x9c\xac" => '\u65e5\u672c',
);

foreach my $name ( sort( keys(%names) ) ) {
	my $escaped = $names{$name};
	my $message = 'Invalid user ' . $name . ' from 192.0.2.7';

	my $text = Log::Parser::parse( 'bsd_syslog', 'Jul 12 08:15:50 host1 sshd[1]: ' . $message );
	is( $text->{message}, $message, $escaped . ' is bytes from bsd_syslog' );

	my $journal
		= Log::Parser::parse( 'journal', '{"MESSAGE":"' . $message . '","SYSLOG_IDENTIFIER":"sshd"}' );
	is( $journal->{message}, $message, '... and the same from journal' );

	my $json_syslog = Log::Parser::parse( 'json_syslog', '{"MESSAGE":"' . $message . '","PROGRAM":"sshd"}' );
	is( $json_syslog->{message}, $message, '... and from json_syslog' );

	my $json
		= Log::Parser::parse( 'json', '{"user":"' . $name . '","' . $name . '":1,"list":["' . $name . '"]}' );
	is( $json->{fields}{user},     $name, '... and from json' );
	is( $json->{fields}{'list.0'}, $name, '... inside a array' );
	is( $json->{fields}{$name},    1,     '... and as a key' );

	my $from_escape = Log::Parser::parse( 'json', '{"user":"' . $escaped . '"}' );
	is( $from_escape->{fields}{user}, $name, '... and written as a \u escape' );

	is(
		eval { digest_of( $json->{fields}{user}, $key ) },
		digest_of( $name, $key ),
		'... so it comes to the one hash, and does not die'
	);
	ok( eval { my @entry = getpwnam( $json->{fields}{user} ); 1 }, '... nor in a account lookup' );
} ## end foreach my $name ( sort( keys(%names) ) )

is_deeply(
	Log::Parser::utf8_bytes( { 'n' => 5, 'u' => undef, 'a' => [ "\x{e9}", 'x' ] } ),
	{ 'n' => 5, 'u' => undef, 'a' => [ "\xc3\xa9", 'x' ] },
	'utf8_bytes encodes the strings and leaves the rest'
);

#
# the rules, whose YAML decodes to characters too
#

my $dir = tempdir( 'CLEANUP' => 1 );
mkdir( $dir . '/json' )   || die($!);
mkdir( $dir . '/syslog' ) || die($!);
my $rules = App::Baphomet::Rules->new( 'rules_dir' => $dir, 'shipped' => 0 );

# writes a rule and returns whether it finds a offense in a line
sub found {
	my ( $name, $gates, $parser, $line ) = @_;

	open( my $rule_fh, '>', $dir . '/' . $name . '.yaml' ) || die($!);
	print $rule_fh "---\nrule_gates:\n" . $gates;
	close($rule_fh);

	my $parsed = Log::Parser::parse( $parser, $line );
	return defined( $rules->load($name)->check( $parsed, 'test', { 'now' => time } ) ) ? 1 : 0;
} ## end sub found

my $ban = "  - ban_var: [ src ]\n";

is(
	found(
		'json/literal', "  - gate:\n      - field: user\n        values: [ \"jos\xc3\xa9\" ]\n" . $ban,
		'json',         "{\"user\":\"jos\xc3\xa9\",\"src\":\"192.0.2.7\"}"
	),
	1,
	'a non-ASCII value of a rule matches a JSON field'
);

is(
	found(
		'syslog/literal',
		"  - daemons: [ app ]\n  - message_regexp:\n      - '^jos\xc3\xa9 from %%%%SRC%%%%'\n  - ban_var: [ SRC ]\n",
		'bsd_syslog',
		"Jul 12 08:15:50 host1 app[1]: jos\xc3\xa9 from 192.0.2.7"
	),
	1,
	'... and a syslog message'
);

is(
	found(
		'json/embedded',
		"  - gate:\n      - field: user\n        op: exists\n"
			. $ban
			. "tests:\n  positive:\n    - message: '{\"user\":\"\xe6\x97\xa5\",\"src\":\"192.0.2.7\"}'\n      found: 1\n      data:\n        user: \"\xe6\x97\xa5\"\n",
		'json',
		'{"user":"neti","src":"192.0.2.7"}'
	),
	1,
	'a non-ASCII line in the embedded tests of a rule passes'
);

my $predicate
	= "  - gate:\n      - field: arg\n        op: contains\n        value: \"%s\"\n        decode: [ %s ]\n" . $ban;

is(
	found(
		'json/dash', sprintf( $predicate, '-enc', 'url, windash' ),
		'json',      '{"arg":"x %E2%80%93enc","src":"192.0.2.7"}'
	),
	1,
	'windash folds a dash that url decoded to bytes'
);

my $blob = encode_base64( Encode::encode( 'UTF-16LE', "user jos\x{e9} x" ), '' );
is(
	found(
		'json/wide', sprintf( $predicate, "jos\xc3\xa9", 'base64, utf16le' ),
		'json',      '{"arg":"' . $blob . '","src":"192.0.2.7"}'
	),
	1,
	'utf16le decodes to what a non-ASCII value is compared as'
);

my $length = "  - gate:\n      - field: user\n        measure: length\n        op: gt\n        value: 5\n" . $ban;
is( found( 'json/length', $length, 'json', "{\"user\":\"\xe6\x97\xa5\xe6\x9c\xac\",\"src\":\"192.0.2.7\"}" ),
	1, 'length counts bytes' );

done_testing();
