#!/usr/bin/perl
# encode and decode: the result of each built-in scheme, both ways, with the
# examples in the POD and published test vectors, and Perl's own encodings
use strict;
use warnings;
use Test::More;
use Config;
use Vertigan::Encode;

# What the caller has is left alone. First, as this is when modules get loaded
{
	my @args = ("a<b\xe9", '%41+');
	local $_ = 'mine';
	local ($@, $!) = ("mine\n", 13);
	local ($/, $,, $\) = (undef, '-', '!');
	for my $s (qw(http html xml rot13 base16 base32 base64 url64 phc64 crypt64 qp utf8 nf cp1252 json yaml)) { my $r = encode($s, $args[0]); }
	for my $s (qw(http html xml rot13 base64 qp utf8 nf cp1252)) { my @r = decode($s, $args[1]); }
	is_deeply([ @args, $_, $@, $! + 0 ], [ "a<b\xe9", '%41+', 'mine', "mine\n", 13 ], 'arguments, $_, $@ and $! are unchanged');
}

# Each is encoded, and decoded again
my @both = (
	[ 'http',    'hello world & more!', 'hello%20world%20%26%20more%21' ],
	[ 'html',    q{<a href="x">it's `a` & {b}</a>}, '&lt;a href=&quot;x&quot;&gt;it&#39;s &#96;a&#96; &amp; {b}&lt;/a&gt;' ],
	[ 'xml',     q{<tag attr="it's"> & `}, '&lt;tag attr=&quot;it&apos;s&quot;&gt; &amp; `' ],
	[ 'rot13',   'Hello, World!', 'Uryyb, Jbeyq!' ],
	[ 'base16',  "hello\x00\xff", '68656c6c6f00ff' ],
	[ 'base64',  "\x00\x01\x02\x03", "AAECAw==\n" ],
	[ 'url64',   "\xfb\xff\xfe", '-__-' ],
	[ 'phc64',   "\x00\x01\x02\x03", 'AAECAw' ],
	[ 'crypt64', "password\x00", 'k3qQnRrPmF4.' ],
	[ 'b64',     "password\x00", 'k3qQnRrPmF4.' ],
	[ 'qp',      "caf\xc3\xa9", "caf=C3=A9=\n" ],
	[ 'utf8',    "\x{263A}", "\xe2\x98\xba" ],
	[ 'json',    'text', '"text"' ],
	[ 'UTF-16BE', "a\x{263A}", "\x00a\x26\x3a" ],
	[ 'iso-8859-1', "caf\x{e9}", "caf\xe9" ],
);
for (@both) {
	my ($scheme, $plain, $coded) = @$_;
	is_deeply([ scalar encode($scheme, $plain), scalar decode($scheme, $coded) ], [ $coded, $plain ], "$scheme, both ways");
}

# RFC 4648, section 10
my @rfc = ('', qw(f fo foo foob fooba foobar));
is_deeply([ map { encode('base16', $_) } @rfc ], [ '', qw(66 666f 666f6f 666f6f62 666f6f6261 666f6f626172) ], 'base16: RFC 4648');
is_deeply([ map { encode('base32', $_) } @rfc ], [ '', qw(MY====== MZXQ==== MZXW6=== MZXW6YQ= MZXW6YTB MZXW6YTBOI======) ], 'base32: RFC 4648');
is_deeply([ map { encode('base64', $_, '') } @rfc ], [ '', qw(Zg== Zm8= Zm9v Zm9vYg== Zm9vYmE= Zm9vYmFy) ], 'base64: RFC 4648, with no line break');
is_deeply([ map { decode('base32', $_) } '', qw(my mzxq MZXW6 mzxw6yq= MZXW6YTB mzxw6ytboi======) ], \@rfc, 'base32: lower case, with and without padding');
is_deeply([ map { decode('url64', $_) } '', qw(Zg Zg== Zm8 Zm8= Zm9vYmFy) ], [ '', 'f', 'f', 'fo', 'fo', 'foobar' ], 'url64: with and without padding');
is(encode('base64', 'x' x 60, "\r\n"), encode('base64', 'x' x 57, "\r\n") . "eHh4\r\n", 'base64: another line ending, after 76 characters');

my $bytes = join '', map { chr } 0 .. 255;
is_deeply([ grep { decode($_, scalar encode($_, $bytes)) ne $bytes } qw(http base16 base32 base64 url64 phc64 qp) ], [], 'every byte survives each scheme for bytes');

# hex: numbers
is_deeply([ map { encode('hex', $_) } 0, 255, -255, '1e5', undef ], [ '0', 'ff', '-ff', '186a0', '0' ], 'hex of whole numbers');
is_deeply([ map { decode('hex', $_) } 'ff', '-ff', '0xFF', " ff\n", '0', '0x1p4', '1.8p0', '.8p1', '-1p-1' ], [ 255, -255, 255, 255, 0, 16, 1.5, 1, -0.5 ], '  ...and back, with 0x, white space and C99 floats');
is_deeply([ grep { decode('hex', encode('hex', $_)) != $_ } 3.14, -0.1, 1 / 3, 2**70, 1e300, 5e-300 ], [], 'hex of any other number gives exactly that number back');
SKIP: {
	skip 'needs 64-bit integers', 2 unless ($Config{ivsize} >= 8);
	is_deeply([ encode('hex', '18446744073709551615'), encode('hex', '9007199254740993') ], [ 'f' x 16, '20000000000001' ], 'hex of the largest integer, and of one no float can hold');
	is(decode('hex', 'f' x 16), '18446744073709551615', '  ...and back');
}
SKIP: {
	skip 'needs doubles', 1 unless ($Config{nvsize} == 8);
	is_deeply([ encode('hex', 3.14), encode('hex', 2**70) ], [ '0x1.91eb851eb851fp+1', '0x1p+70' ], 'hex: the examples in the POD');
}

# html
is_deeply([ encode('html', 'a<b & c', '<'), encode('html', "a\x{e9}\x{263A}", '^a') ], [ 'a&lt;b & c', 'a&#xE9;&#x263A;' ], 'html: only the characters named');
is(decode('html', '&eacute;&hellip;&copy;&apos;&#65;&#x41;&#X41;&#0065;'), "\x{e9}\x{2026}\x{a9}'AAAA", 'html: named, decimal and hexadecimal entities');
is(decode('html', '&nosuch; &amp;lt; & &;'), '&nosuch; &lt; & &;', '  ...others are left, and nothing is decoded twice');
is_deeply([ decode('html', 'it&#146;s &#x93;5 &#128;&#X94; &#0150;'), decode('html', join '', map { "&#$_;" } 128 .. 159), decode('html', '&#160;&#127;&#1460;') ],
          [ "it\x{2019}s \x{201c}5 \x{20ac}\x{201d} \x{2013}", decode('cp1252', join '', map { chr } 128 .. 159), "\x{a0}\x{7f}\x{5b4}" ], '  ...128 to 159 are the Windows-1252 characters');

# names, arguments and context
is_deeply([ encode('HTTP', 'a b'), encode('Utf-8', "\x{e9}"), decode('BASE16', '41') ], [ 'a%20b', "\xc3\xa9", 'A' ], 'names are in any case');
is_deeply([ encode('http', 'a', ' ', 'b'), decode('http', 'a+', 'b%20', 'c') ], [ 'a%20b', 'a b c' ], 'several arguments are joined');
is_deeply([ [ encode('utf8', "\x{e9}", 'a') ], [ decode('iso-8859-1', "\xe9", 'a') ] ], [ [ "\xc3\xa9", 'a' ], [ "\x{e9}", 'a' ] ], '  ...but a character encoding in list context does each');
is(join('|', map { scalar encode($_, undef) } qw(http html xml rot13 base16 base32 base64 url64 phc64 crypt64 qp utf8 nf)), '|' x 12, 'undef is an empty string');

done_testing;
