use v5.24;
use warnings;
use utf8;
use open IO => ':utf8', ':std';

use Test::More;
use Text::ANSI::Sed qw(ansi_replace);

*R = \&ansi_replace;

# without color, same as Perl's s///
for my $c (
    [ 'abc',  qr/b/,  'X', 0 ],
    [ 'abcb', qr/b/,  'X', 1 ],
    [ 'abc',  qr/x*/, '-', 1 ],
    [ 'abc',  qr/^/,  '>', 0 ],
    [ 'abc',  qr/$/,  '!', 0 ],
    [ 'abc',  qr/b*/, '-', 1 ],
    [ 'aba',  qr/(?=a)|a/, '-', 1 ],
) {
    my($t, $re, $r, $g) = @$c;
    my $exp = $g ? ($t =~ s/$re/$r/gr) : ($t =~ s/$re/$r/r);
    is R($t, $re, $r, global => $g), $exp, "plain: $t =~ s/$re/$r/" . ($g ? 'g' : '');
}
is R('foo bar', qr/(\w+)/, sub { "[$1]" }, global => 1), '[foo] [bar]', 'code ref with $1';
is R('foo', qr/o/, sub { uc $& }, global => 1), 'fOO', 'code ref with $&';

# with color: sequence at the start stays before, inner ones go after
is R("\e[31m日本\e[m語", qr/日本語/, 'X'),      "\e[31mX\e[m", 'across color change';
is R("\e[31mfoo\e[m", qr/foo/, 'X'),            "\e[31mX\e[m", 'whole colored word';
is R("\e[31mfoo\e[m bar", qr/foo bar/, 'X'),    "\e[31mX\e[m", 'inner reset kept';
is R("\e[31m3\e[m", qr/3/, 'X'),                "\e[31mX\e[m", 'digit after sequence';
is R("\e[31m3\e[m", qr/1/, 'X'),                "\e[31m3\e[m", 'no match inside sequence';
is R("a\e[31mfoo\e[mb", qr/x/, 'X'),            "a\e[31mfoo\e[mb", 'no match, unchanged';
is R("\e[31mfoo\e[m", qr/^/, '> '),             "> \e[31mfoo\e[m", 'insert at ^';
is R("\e[31mfoo\e[m", qr/$/, '!'),              "\e[31mfoo\e[m!", 'insert at $';
is R("\e[31mfoo\e[m", qr/\b/, '|', global => 1), "|\e[31mfoo\e[m|", 'insert at \b';
is R("\e[31mfoo\e[m", qr/o/, '0', global => 1),  "\e[31mf00\e[m", 'adjacent matches';
is R("\e[31mab\e[m", qr/x*/, '-', global => 1),  "-\e[31ma-b\e[m-", 'empty matches';
is R("\e]8;;http://x\e\\link\e]8;;\e\\", qr/link/, 'L'),
    "\e]8;;http://x\e\\L\e]8;;\e\\", 'OSC 8 hyperlink';
is R("e\x{301}x", qr/\X/, 'Y'), "Yx", '\X matches grapheme';
SKIP: {
    # \X of older perl does not take a ZWJ sequence as one grapheme
    "\x{1F468}\x{200D}\x{1F469}" =~ /\A\X\z/
	or skip "\\X of perl $] does not match ZWJ sequence", 1;
    is R("\x{1F468}\x{200D}\x{1F469}x", qr/\X/, 'Y'), "Yx", '\X matches ZWJ sequence';
}
is R("e\e[31m\x{301}\e[m!", qr/\X/, 'Y'), "Y\e[31m\e[m!", '\X over sequence inside grapheme';

is R("abc", qr/b/, 'X', count => \my $n), 'aXc', 'count: result';
is $n, 1, 'count: 1';
R("abc", qr/z/, 'X', count => \my $m);
is $m, 0, 'count: 0';

# a replacement with sequences is followed by the colors at the end
like R("\e[1maxb\e[m", qr/x/, "\e[7mX\e[m"), qr/\e\[7mX\e\[m\e\[m\e\[1mb/, 'colors restored after colored replacement';
is R("\e[1maxb\e[m", qr/x/, "Y"), "\e[1maYb\e[m", 'plain replacement unchanged';
like R("a\e[Kxb", qr/ax/, "\e[7mY\e[m"), qr/\e\[K/, 'non-SGR sequence in range kept';
is R("\e[31mab\e[mcd", qr/bc/, "\e[7mX\e[m"), "\e[31ma\e[7mX\e[m\e[md", 'state at the end is reset';

# colored => 1: captures keep their colors
{
    my $in = "\e[35mfile.c\e[36m:\e[32m12\e[36m:\e[mtext";
    my $out = R($in, qr/^(.*?):(\d+):/, sub { "$2 $1: " }, colored => 1);
    like $out, qr/\e\[32m12\e\[m\e\[35m file\.c: /, 'colored: swapped fields keep colors';
    (my $plain = $out) =~ s/\e\[[\d;]*m//g;
    is $plain, "12 file.c: text", 'colored: text';
}
like R("\e[31mab\e[32mcd\e[m", qr/.*/, sub { $& }, colored => 1), qr/\e\[32mcd/, 'colored: $& keeps inner color';
is R("foo bar", qr/(\w+)/, sub { "[$1]" }, global => 1, colored => 1), "[foo] [bar]", 'colored: plain text unchanged';
is R("ab", qr/(a)|(b)/, sub { defined $2 ? "2" : "1" }, global => 1, colored => 1), "12", 'colored: unmatched group stays undef';
is R("\e[31mab\e[m", qr/^/, sub { "[$&]" }, colored => 1), "[]\e[31mab\e[m", 'colored: empty match';
is R("\e[31mab\e[32mcd\e[m", qr/.*/, sub { $& }), "\e[31mabcd\e[32m\e[m", 'not colored without the option';
R("\e[31mab\e[m", qr/(a)/, sub { $1 }, colored => 1);
"xy" =~ /(x)/;
is $1, 'x', 'colored: captures restored after the call';

like R("\e[31mabc\e[m", qr/(?=b)/, "\e[7m|\e[m"), qr/\e\[7m\|\e\[m\e\[m\e\[31mbc/, 'colors restored after colored insertion';

done_testing;
