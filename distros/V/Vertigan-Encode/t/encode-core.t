#!/usr/bin/perl
# With only the modules that come with Perl: the optional ones are hidden, so that
# what is done without them is tested even where they are installed. Also input made
# to be slow, which each of these does in much less than a second
use strict;
use warnings;
my @seen;
BEGIN {
	my %hide = map { $_ => 1 } qw(Cpanel/JSON/XS.pm JSON/XS.pm YAML/XS.pm YAML/PP.pm Unicode/UTF8.pm HTML/Escape.pm HTML/Entities.pm);
	unshift @INC, sub { die "hidden for this test\n" if ($hide{ $_[1] }); return };
	$SIG{__DIE__} = sub { push @seen, @_ unless ($^S || !defined $^S); push @seen, $_[0] if ($_[0] =~ /^hidden/) };
}
use Test::More;
use Vertigan::Encode qw(:all);
use Vertigan::Logging qw(log_defaults);
my @got;
log_defaults(to => sub { push @got, "$_[0]: $_[1]" });

my $data = { list => [ 1, { two => 2 } ], text => "caf\x{e9} \x{263a}" };
is_deeply(decode('json', encode('json', $data)), $data, 'json');
is_deeply(scalar decode('yaml', encode('yaml', $data)), $data, 'yaml');
is_deeply([ encode('yaml', [ "\x{263a}" ]) =~ /(\xe2\x98\xba)/, decode('yaml', "---\nt: caf\xc3\xa9\n")->{t} ], [ "\xe2\x98\xba", "caf\x{e9}" ], '  ...as UTF-8 both ways');
is(encode('utf8', "\x{263a}\x{d800}"), "\xe2\x98\xba\xef\xbf\xbd", 'encode utf8');
is(join(' ', map { sprintf '%x', ord } split //, decode('utf8', "\xc3\xa9\xff\xe2\x98\xba\xed\xa0\x80\xef\xbf\xbe")), 'e9 ff 263a ed a0 80 fffe', 'decode utf8, with bad bytes');
is(encode('html', q{<"'`&>{}}), '&lt;&quot;&#39;&#96;&amp;&gt;{}', 'encode html');
decode('yaml', "---\n- a\n  hunter2: 'oops\n", { error => \my $said });
like($said, qr/^decode: cannot parse yaml input: (?:error at line \d+|syntax error)$/, '  ...and a message that never holds the input');
is(decode('html', '&eacute;&hearts;&apos;&amp;lt;&nosuch;&#x263A;&#X41;&#146;'), "\x{e9}\x{2665}'&lt;&nosuch;\x{263a}A\x{2019}", 'decode html');
is(decode('html', '&#xFFFFFFFFFFFFFFFF;&#99999999999999999999;&#x110000;&#0;&#xD800;&#x10FFFF;'), "&#xFFFFFFFFFFFFFFFF;&#99999999999999999999;&#x110000;&#0;\x{fffd}\x{10ffff}", '  ...and numbers that are no character');
is_deeply(\@seen, [], 'a die handler does not hear of the modules that are missing');

# Each of these took from half a minute to hours before it was put right
my $n = 1_000_000;
is(decode('hex', '1' . ' ' x $n . '1', { error => \my $why }), undef, 'hex: a million spaces between digits');
is(scalar(() = split_csv(' ' x $n . 'x' . '"' x $n)), 1, 'split_csv: a million spaces, then as many quotes');
is(length erase('scripts', '</script>' . '<script></b>' x ($n / 8)), 1.5 * $n + 9, 'erase scripts: 125,000 that are never closed');
is(scalar(() = decode('html', '&' x $n)), 1, 'html: a million ampersands');
is_deeply(\@got, [], 'nothing was reported');
done_testing;
