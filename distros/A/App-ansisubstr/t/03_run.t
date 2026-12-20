use v5.24;
use warnings;
use utf8;
use open IO => ':utf8', ':std';

use Test::More;
use lib '.';
use t::Util;

test option => q(4 0 X),               stdin => "あいうえお\n", expect => "あいXうえお\n";
test option => q(-4),                  stdin => "abcdefgh\n",   expect => "efgh\n";
# an empty LENGTH is to the end of the line
test option => q(5 ''),                stdin => "abcdefgh\n",   expect => "fgh\n";
test option => q(5 '' X),              stdin => "abcdefgh\n",   expect => "abcdeX\n";
test option => q(5 '' X 1 2 Y),        stdin => "abcdefgh\n",   expect => "aYdeX\n";
test option => q(-p 10 '' X),          stdin => "ab\n",         expect => "ab        X\n";
test option => q(-4 2 -- -x),          stdin => "abcdefgh\n",   expect => "abcd-xgh\n";
test option => q(0 0 -- -x),           stdin => "ab\n",         expect => "-xab\n";
test option => q(-p -2 0 X),           stdin => "ab\n",         expect => "Xab\n";
test option => q(1 0 X -p),            stdin => "ab\n",         expect => "aXb\n";
test option => q(--splitwide='<>' 5 2), stdin => "あいうえお\n", expect => "><\n";
test option => q(--splitwide=: 5 2),   stdin => "あいうえお\n", expect => "::\n";
# an empty value does not split wide characters
test option => q(--splitwide '' 5 2),   stdin => "あいうえお\n", expect => "う\n";
test option => q(--splitwide '' 5 2 X), stdin => "あいうえお\n", expect => "あいXえお\n";
test option => q(--splitwide=never 5 2 X), stdin => "あいうえお\n", expect => "あいXえお\n";
test option => q(--splitwide=NEVER 5 2 X), stdin => "あいうえお\n", expect => "あいXえお\n";
test option => q(--splitwide : 5 2),    stdin => "あいうえお\n", expect => "::\n";
test option => q(--splitwide=NBSP 5 2), stdin => "あいうえお\n", expect => "\N{NO-BREAK SPACE}\N{NO-BREAK SPACE}\n";
test option => q(--splitwide='LEFT HALF BLACK CIRCLE,BLACK CIRCLE' 5 2), stdin => "あいうえお\n", expect => "●◖\n";
test option => q(20 0 X),              stdin => "ab\ncd",       expect => "ab\ncd";
test option => q(-p 4 0 X),            stdin => "ab\n",         expect => "ab  X\n";
test option => q(9),                   stdin => "abc\n",        expect => "\n";
test option => q(1 1 X),               stdin => "ab\ncd",       expect => "aX\ncX";
test option => q(0 0 X),               stdin => "\n",           expect => "X\n";
test option => q(4 0 X),               stdin => "abcd\r\n",     expect => "abcdX\r\n";
test option => q(-1 1 X),              stdin => "abcd\r\n",     expect => "abcX\r\n";

# multiple replacements: columns of the original line, applied from
# the rightmost start, and in the given order for the same start
test option => q(4 0 [ 8 0 ]),         stdin => "あいうえおかきくけこ\n", expect => "あい[うえ]おかきくけこ\n";
test option => q(8 0 ] 4 0 [),         stdin => "あいうえおかきくけこ\n", expect => "あい[うえ]おかきくけこ\n";
test option => q(4 0 A 4 0 B),         stdin => "abcdefgh\n",   expect => "abcdBAefgh\n";
test option => q(4 2 X 4 0 A),         stdin => "abcdefgh\n",   expect => "abcdAXgh\n";
test option => q(4 0 A 4 2 X),         stdin => "abcdefgh\n",   expect => "abcdXfgh\n";
test option => q(0 1 X -2 2 ''),       stdin => "abcdef\n",     expect => "Xbcd\n";
test option => q(1 0 X 20 0 Y),        stdin => "ab\n",         expect => "aXb\n";
test option => q(-p 1 0 X 5 0 Y),      stdin => "ab\n",         expect => "aXb   Y\n";
test option => q(0 1 < 5 3 XYZ),       stdin => "あいうえお\n", expect => "<◗い◖XYZお\n";

# -c: color the next REPLACEMENT
use Term::ANSIColor::Concise qw(ansi_color);
test option => q(4 0 -c R X),          stdin => "abcdefgh\n", expect => "abcd" . ansi_color('R', 'X') . "efgh\n";
test option => q(4 0 -cB Y 0 1 X),     stdin => "abcdefgh\n", expect => "Xbcd" . ansi_color('B', 'Y') . "efgh\n";
test option => q(0 0 -cR -- -x),       stdin => "ab\n",       expect => ansi_color('R', '-x') . "ab\n";
test option => q(-p 4 0 -c R X),       stdin => "ab\n",       expect => "ab  " . ansi_color('R', 'X') . "\n";

for my $args (['-c', 'R', 4, 0, 'X'], [4, '-c', 'R', 0, 'X'], [4, 0, 'X', '-c', 'R'], [4, '-cR'], [0, 0, '-c', 'NOSUCH', 'X']) {
    is ansisubstr(@$args)->setstdin("abc\n")->run->status, 2, "status 2: @$args";
}

for my $args ([1, 2, 'X', 3], [1, 2, 'X', 3, 4], [1, 2, 'X', 'a', 0, 'Y']) {
    is ansisubstr(@$args)->setstdin("abc\n")->run->status, 2, "status 2: @$args";
}

for my $args (['-p4', 0, 'X'], [], ['a'], [1, 2, 3, 4], ['--undefined', 1], [0, 0, '-x'], [1, 'b'], ['--splitwide=NO SUCH NAME', 1], [1, '--splitwide'], ['--splitwide=', 1]) {
    is ansisubstr(@$args)->setstdin("abc\n")->run->status, 2, "status 2: @$args";
}

{
    my $r = ansisubstr(0, 1, 'X')->setstdin("ok\n")->run;
    is $r->status, 0, "status 0";
}

for my $opt ('-h', '--help', '-v', '--version') {
    is ansisubstr($opt)->run->status, 0, "status 0: $opt";
}

{
    # invalid UTF-8 is passed through with a warning
    open my $fh, '>:raw', "t/invalid.tmp" or die;
    print $fh "\xff\nab\n";
    close $fh;
    open my $p, '-|:raw', "$^X -Ilib script/ansisubstr 0 0 X < t/invalid.tmp 2>/dev/null" or die;
    my $out = do { local $/; <$p> };
    close $p;
    is $?, 0, "invalid UTF-8: status 0";
    is $out, "\xff\nXab\n", "invalid UTF-8: passed through";
    unlink "t/invalid.tmp";
}

done_testing;
