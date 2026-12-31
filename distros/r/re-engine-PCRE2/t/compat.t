use strict;
use warnings;
use Test::More tests => 13;
use re::engine::PCRE2;
our ($REGMARK, $REGERROR);

# GH #7: core tests which failed

ok("a\nb" =~ /a.b/s, '/s: . matches a newline');
ok("a\nb" !~ /a.b/, 'no /s: . does not match a newline');
ok("a\nb\nc\n" =~ /(b.)c(?!\N)/s && $1 eq "b\n", '/s with \N');

"foo" =~ /foo(*ACCEPT:foo)/;
is($REGMARK, 'foo', '$REGMARK of (*ACCEPT:NAME)');
"xy" =~ /(*MARK:bar)x(*MARK:baz)y/;
is($REGMARK, 'baz', '$REGMARK of the last (*MARK:NAME)');
ok(!$REGERROR, '$REGERROR is false after a match');

{
    my $s = "\xc0a";
    utf8::downgrade($s);
    ok($s =~ /\xe0\pL/i, '\p selects Unicode rules');
    my $l = "\xe4";
    utf8::downgrade($l);
    ok($l =~ /^\w\x{100}?$/, '\x{100} selects Unicode rules');
}

SKIP: {
    skip '\b{} needs 5.22', 1 if $] < 5.022;
    ok(eval q{ "ab cd" =~ /\b{wb}cd/ }, '\b{wb} of the core engine');
}

# The core engine with its super-linear cache matches these, PCRE2 stops
# at its match limit
my $s = "bbbbXcX" . ("a" x 31);
ok($s =~ /.X(.+)+X/, 'pathological pattern');
is("$-[0] $+[0] $-[1]", '3 7 5', 'and its captures');
ok(("bbbbXXXaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa") !~ /.XX(.+)+X/, 'pathological, no match');
{
    use re::engine::PCRE2 matchlimit => 1000;
    ok(!eval { $s =~ /.X(.+)+X/; 1 }, 'a match limit set on purpose dies');
}
