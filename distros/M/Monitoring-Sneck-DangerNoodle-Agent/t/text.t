#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use JSON;
use Monitoring::Sneck::DangerNoodle::Agent::Text;

my $to_text  = \&Monitoring::Sneck::DangerNoodle::Agent::Text::to_text;
my $to_bytes = \&Monitoring::Sneck::DangerNoodle::Agent::Text::to_bytes;

# to_text
is( $to_text->("caf\xC3\xA9"),      "caf\x{e9}",        'UTF-8 bytes decoded' );
is( $to_text->("caf\x{e9}"),        "caf\x{e9}",        'text not UTF-8 as bytes left be' );
is( $to_text->("Jos\xE9"),          "Jos\xE9",          'Latin-1 left be' );
is( $to_text->("\x{2713} caf\xE9"), "\x{2713} caf\xE9", 'text with wide characters left be' );
is( $to_text->(undef),              undef,              'undef' );
is( $to_text->('plain'),            'plain',            'ASCII' );

# JSON::XS decoding UTF-8 bytes without utf8 gives them as characters,
# as some areas do with command output
my $from_json = JSON->new->decode(qq(["caf\xC3\xA9"]))->[0];
is( $to_text->($from_json), "caf\x{e9}", 'bytes held as characters decoded' );

my $given = {
	"caf\xC3\xA9" => [ "\xC3\xA9", 5, { deep => "\xE2\x9C\x93" } ],
	flag          => JSON::true(),
	number        => 1.5,
};
my $text = $to_text->($given);
is_deeply(
	$text,
	{ "caf\x{e9}" => [ "\x{e9}", 5, { deep => "\x{2713}" } ], flag => JSON::true(), number => 1.5 },
	'nested, keys too'
);
ok( JSON::is_bool( $text->{flag} ), 'a boolean kept as one' );
is( JSON->new->canonical(1)->encode( [ $text->{number}, $text->{"caf\x{e9}"}[1] ] ), '[1.5,5]', 'numbers kept' );
ok( exists( $given->{"caf\xC3\xA9"} ) && $given->{"caf\xC3\xA9"}[0] eq "\xC3\xA9", 'what was given left alone' );
my $code = sub { };
is( $to_text->( [$code] )->[0], $code, 'other refs kept' );

# to_bytes
is( $to_bytes->("caf\x{e9}"), "caf\xC3\xA9",  'text encoded' );
is( $to_bytes->("\x{2713}"),  "\xE2\x9C\x93", 'wide characters too' );
is( $to_bytes->('plain'),     'plain',        'ASCII' );
is_deeply(
	$to_bytes->( { "caf\x{e9}" => ["\x{e9}"], flag => JSON::false() } ),
	{ "caf\xC3\xA9" => ["\xC3\xA9"], flag => JSON::false() },
	'nested, keys too'
);
is_deeply( $to_text->( $to_bytes->($text) ), $text, 'and back' );

done_testing;
