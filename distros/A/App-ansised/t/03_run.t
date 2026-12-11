use v5.24;
use warnings;
use utf8;
use open IO => ':utf8', ':std';

use Test::More;
use lib '.';
use t::Util;

test option => q(-e 's/foo/X/'),       stdin => "\e[31mfoo\e[m bar\n", expect => "\e[31mX\e[m bar\n";
test option => q('s/o/0/g'),           stdin => "foo\nboo\n",          expect => "f00\nb00\n";
test option => q(-e s/a/b/ -e s/b/c/), stdin => "a\n",                 expect => "c\n";
test option => q(-n -e 's/a/A/p'),     stdin => "a\nb\n",              expect => "A\n";
test option => q(-e 's/a/A/p'),        stdin => "a\n",                 expect => "A\nA\n";
test option => q(-e 's/$/!/'),         stdin => "a\nb",                expect => "a!\nb!";
test option => q(-e 's/日本語/X/'),    stdin => "\e[31m日本\e[m語\n",  expect => "\e[31mX\e[m\n";
test option => q(-e 's/a/日本/'),       stdin => "a\n",                 expect => "日本\n";

# captures keep their colors, except with the e flag
like ansised(q(s/^(.*?):(\d+):/$2 $1: /))->setstdin("\e[35mfile.c\e[36m:\e[32m12\e[36m:\e[mtext\n")->run->stdout,
    qr/\e\[32m12/, 'colored $2';
like ansised('-E', 's/(b+)/[\1]/')->setstdin("a\e[31mb\e[32mb\e[mc\n")->run->stdout,
    qr/\[b\e\[32mb\e\[m\e\[31m\]/, 'colored \1 with -E';
like ansised('s/(\w+)/length($1)/e')->setstdin("\e[31mabc\e[m\n")->run->stdout,
    qr/\A\e\[31m3\e\[m\n\z/, 'plain $1 with e flag';

# case conversion does not touch sequences
for my $script (['s/(\w+)/\U$1/'], ['-E', 's/([a-z]+)/\U\1/']) {
    my $out = ansised(@$script)->setstdin("a\e[31mbc\e[md\n")->run->stdout;
    unlike $out, qr/\e\[\d*M/, "no DL sequence: @$script";
    is $out =~ s/\e\[[\d;]*m//gr, "ABCD\n", "uppercase: @$script";
}
is ansised('s/x(\w+)/\u$1/')->setstdin("x\e[31mab\e[m\n")->run->stdout =~ s/\e\[[\d;]*m//gr,
    "Ab\n", '\u on a colored capture';

is ansised('-e', 's/a/b', '/dev/null')->run->status, 2, "bad script";
is ansised('--undefined', '/dev/null')->run->status, 2, "undefined option";
is ansised()->run->status, 2, "no script";

# -E: sed -E notation, by grapheme
test option => q(-E 's/^(.{2})./\1x/'),  stdin => "e\x{301}か\x{3099}z\n", expect => "e\x{301}か\x{3099}x\n";
test option => q(-E 's/日本語/[&]/'),    stdin => "\e[31m日本\e[m語\n",    expect => "\e[31m[日本\e[m語\e[m\e[31m]\e[m\n";
test option => q('s/a+/x/' -E),          stdin => "aab\n",                 expect => "xb\n";
test option => q(--regexp-extended -e 's/B/x/I' -e 's/x/&&/'), stdin => "ab\n", expect => "axx\n";
test option => q(-nE 's/a/A/p'),         stdin => "a\nb\n",                expect => "A\n";
test option => q(-E 's|a\|b|x|g'),       stdin => "ab|\n",                 expect => "xx|\n";
test option => q(-E 's/a\/b/x\/y/'),     stdin => "a/b\n",                 expect => "x/y\n";
test option => q('s/^.{2}/x/'),          stdin => "e\x{301}か\n",          expect => "xか\n";
is ansised('-E', $_, '/dev/null')->run->status, 2, "-E error: $_"
    for 's/a/b/e', 's/a/b/x', 's/(?:a)/b/', 's/a/\1/', 's//x/';
is ansised('-e', 's/a/b/', '/nonexistent/file')->run->status, 2, "missing file";

# file argument and invalid UTF-8, read as raw bytes
{
    use File::Temp qw(tempfile);
    my($fh, $file) = tempfile(UNLINK => 1);
    binmode $fh;
    print $fh "a\xffb\nb\n";
    close $fh;
    my $err = File::Temp->new;
    open my $out, '-|:raw', "$^X -Ilib script/ansised -e s/b/B/ $file 2>" . $err->filename
	or die;
    my $got = do { local $/; <$out> };
    close $out;
    is $got, "a\xffb\nB\n", 'invalid UTF-8 line passed through';
    my $msg = do { local $/; open my $e, '<', $err->filename; <$e> };
    like $msg, qr/^ansised: /, 'warning for invalid UTF-8';
}

done_testing;
