#!/usr/bin/perl
# Text and bytes: utf8 with good and bad input, normalisation, octets, and character
# mode, which is one switch for the whole program
use strict;
use warnings;
use Test::More;
use Vertigan::Encode qw(:all);
use Vertigan::Logging qw(log_defaults);
my (@got, @perl);
log_defaults(to => sub { push @got, "$_[0]: $_[1]" });
$SIG{__WARN__} = sub { push @perl, @_ };
sub codes { return join ' ', map { sprintf '%x', ord } split //, $_[0] }

# Bytes that are not UTF-8 become the characters of those numbers, and the rest is
# still decoded. The same on every Perl, whatever is installed
my @bad = (
	[ "\xc3\xa9\xe9",         'e9 e9',                'a stray byte at the end' ],
	[ "\xff\xe2\x98\xba",     'ff 263a',              'one before a good character' ],
	[ "\xed\xa0\x80",         'ed a0 80',             'a surrogate' ],
	[ "a\xc0\xafb",           '61 c0 af 62',          'an overlong form' ],
	[ "\xf4\x90\x80\x80",     'f4 90 80 80',          'above U+10FFFF' ],
	[ "\xf0\x9f\x98",         'f0 9f 98',             'cut short' ],
	[ "\xef\xbf\xbe",         'fffe',                 'a noncharacter, which is legal' ],
	[ "\xf0\x9f\x98\x80\x80", '1f600 80',             'after an emoji' ],
);
is_deeply([ map { "$_->[2]: " . codes(scalar decode('utf8', $_->[0])) } @bad ], [ map { "$_->[2]: $_->[1]" } @bad ], 'decode utf8: bytes that are not UTF-8 are kept, and the rest decoded');
is(decode('utf8', ("\xe2\x98\xba" x 40_000) . "\xff"), ("\x{263a}" x 40_000) . "\xff", '  ...at the end of a long string');
is(decode('utf8', "a\x{263a}"), "a\x{263a}", 'text is returned as it is');
is_deeply([ @got, @perl ], [], '  ...all without a report');

# What UTF-8 can't hold
is(encode('utf8', "a\x{d800}b"), "a\xef\xbf\xbdb", 'encode utf8: a surrogate becomes U+FFFD');
SKIP: {
	skip 'the warning needs Unicode::UTF8', 1 unless ($INC{'Unicode/UTF8.pm'});
	is_deeply(\@got, [ 'warning: encode: utf8: 1 character cannot be represented; replaced with U+FFFD (first at position 1)' ], '  ...with one warning, that gives its position');
}

# Normalisation
is_deeply([ codes(encode('nf', "e\x{301}")), codes(encode('nf', 'e', "\x{301}")), codes(encode('nf', "\x{fb01}")) ], [ 'e9', 'e9', 'fb01' ], 'nf composes');
is_deeply([ codes(decode('nf', "\x{e9}")), codes(decode('nfk', "\x{fb01}\x{e9}")) ], [ '65 301', '66 69 65 301' ], '  ...and decode splits');
is(encode('nfk', "\x{fb01}le \x{ff21}\x{b2}"), 'file A2', 'nfk also makes compatibility characters plain');
is_deeply([ map { encode($_, "e\x{301}") } qw(NaturalForm nform naturalformk nformk) ], [ ("\x{e9}") x 4 ], 'their longer names');
@got = ();
is_deeply([ map { decode($_, 'x') } qw(nafm nfd naturalfo) ], [], '  ...and nothing else that looks like one');
is(scalar(@got), 3, '  ...each reported');

# The switch
is(unicode_mode(), 0, 'character mode is off to begin with');
my $text  = "caf\x{e9}"; utf8::upgrade($text);      # text, as decoding gives
my $bytes = "caf\xe9";   utf8::downgrade($bytes);   # the same characters as bytes
is_deeply([ octets($text), octets($bytes), octets("\x{263a}"), octets(undef) ], [ "caf\xe9", "caf\xe9", "\xe2\x98\xba", undef ], 'off: octets');
is_deeply([ encode('http', $text), decode('http', 'caf%C3%A9') ], [ 'caf%E9', "caf\xc3\xa9" ], 'off: http is of bytes');
is(encode('json', [$text]), qq{["caf\xc3\xa9"]}, 'off: json gives UTF-8');
is_deeply([ unicode_mode(1), unicode_mode() ], [ 0, 1 ], 'turned on, it gives what it was');
is_deeply([ octets($text), octets($bytes) ], [ "caf\xc3\xa9", "caf\xe9" ], 'on: text becomes its UTF-8, and bytes stay');
is_deeply([ map { scalar encode($_, $text) } qw(http base16 url64 phc64 qp base32) ], [ 'caf%C3%A9', '636166c3a9', 'Y2Fmw6k', 'Y2Fmw6k', "caf=C3=A9=\n", 'MNQWNQ5J' ], '  ...in each scheme for bytes');
is(decode('http', 'caf%C3%A9+%E2%98%BA'), "caf\x{e9} \x{263a}", 'on: http gives text');
is(codes(scalar decode('http', 'q=%ED%A0%80')), '71 3d ed a0 80', '  ...with bytes that are not UTF-8 kept');
ok(utf8::is_utf8(decode('http', '%E9')), '  ...as text');
is(encode('json', ["\x{e9}\x{263a}\x{1f600}"]), '["\u00e9\u263a\ud83d\ude00"]', 'on: json is ASCII');
is_deeply([ map { decode('json', $_)->[0] } qq{["caf\x{e9}"]}, qq{["caf\xc3\xa9"]}, qq{["\x{263a}"]} ], [ "caf\x{e9}", "caf\x{e9}", "\x{263a}" ], '  ...and is read from text or bytes');
is(decode('utf8', decode('utf8', "caf\xc3\xa9")), "caf\x{e9}", 'on: decoding twice does no harm');
is_deeply([ unicode_mode(0), octets($text) ], [ 1, "caf\xe9" ], 'and off again');
is_deeply(\@perl, [], 'Perl gave no warnings');
done_testing;
