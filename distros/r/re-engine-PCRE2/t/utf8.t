use strict;
use warnings;
use utf8;
use Test::More tests => 21;
use re::engine::PCRE2;

# GH #15, #36: subjects and patterns in UTF-8 or not, in any combination

my $u = "\x{100}b\x{101}b";
my @r = $u =~ /(.)b/g;
is(join('|', @r), "\x{100}|\x{101}", 'UTF-8 subject, ASCII pattern, //g');
ok(utf8::is_utf8($r[0]), 'captures of a UTF-8 subject are UTF-8');

ok("xäy" =~ /(ä)/, 'UTF-8 subject and pattern');
is($1, 'ä', 'capture');
is("$-[0] $+[0]", '1 2', 'offsets in characters');

my $s = "x\x{e4}y";
utf8::upgrade($s);
ok($s =~ /(.)y/, 'upgraded subject');
is($1, "\x{e4}", 'capture of an upgraded subject');

my $l = "x\x{e4}y";
utf8::downgrade($l);
ok($l =~ /(ä)/, 'UTF-8 pattern, latin-1 subject');
is("$1 $-[0]", "\x{e4} 1", 'capture and offset in the latin-1 subject');
ok(!utf8::is_utf8($1), 'capture of a latin-1 subject is not UTF-8');
ok("x\x{e4}y\x{101}" =~ /(\x{101})/ && $-[0] == 3, 'UTF-8 subject, pattern above latin-1');
{
    my $b = "\x{ff}\x{e4}";
    utf8::downgrade($b);
    ok($b =~ /\x{100}|(ä)/ && $-[1] == 1,
       'pattern above latin-1, latin-1 subject is matched as UTF-8');
}

{
    no utf8;
    is(($l =~ /(\w+)/)[0], 'x', '/d: native rules for latin-1');
}
is(($u =~ /(\w+)/)[0], "\x{100}b\x{101}b", '/d: unicode rules for UTF-8');
ok("\x{3a3}=\x{3a0}" =~ /^(\S+)=/ && $1 eq "\x{3a3}", '\S in UTF-8');
ok("\x{212A}" =~ /k/i, 'caseless KELVIN SIGN');
SKIP: {
    skip 'no charset modifiers before 5.14', 4 if $] < 5.014;
    # string eval for the modifiers, which older perls can not parse
    is(eval q{($l =~ /(\w+)/u)[0]}, "x\x{e4}y", '/u: unicode rules for latin-1');
    is(eval q{($l =~ /(\w+)/a)[0]}, 'x', '/a: ascii rules');
    ok(eval q{"\x{212A}" !~ /k/aai}, '/aa: no caseless match of ASCII and non-ASCII');
    no utf8;
    my $x = "\xe4\xc4";
    ok(eval q{$x =~ /^\xc4\xe4$/iu}, '/ui: caseless latin-1');
}
is(join(' ', split /,/, "ä,ö,ü"), 'ä ö ü', 'split of UTF-8');
