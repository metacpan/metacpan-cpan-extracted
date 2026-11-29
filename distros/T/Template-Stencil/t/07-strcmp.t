#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Encode ();
use Template::Stencil;

# include/stencil_str.h compares strings by code point across the
# latin-1 / UTF-8 boundary without allocating - the comparison a switch
# `case "literal"` and a string range will use. Perl's own `cmp` is the
# oracle: for every pair, the sign must agree, whichever internal form
# each side happens to be in.

sub str_cmp { Template::Stencil::_str_cmp($_[0], $_[1]) }
sub sgn { $_[0] <=> 0 }

sub up   { my $s = shift; utf8::upgrade($s);   $s }

# ---- hand-picked pairs, each in every representable flag combination ----

my @pairs = (
    [ '',          ''           ],
    [ 'a',         ''           ],
    [ 'abc',       'abd'        ],
    [ 'abc',       'ab'         ],
    [ "caf\xE9",   "caf\xE9"    ],   # the same text, latin-1 vs UTF-8
    [ "caf\xE9",   "cafe"       ],
    [ "\x7F",      "\x80"       ],   # ASCII / high-latin-1 boundary
    [ "\xFF",      "\x{100}"    ],   # latin-1 top vs first non-latin-1
    [ "\xE9",      "\x{263A}"   ],
    [ "z",         "\x{1F600}"  ],
    [ "\x{263A}a", "\x{263A}b"  ],
    [ "\xC3\xA9",  "\xE9"       ],   # latin-1 bytes that look like UTF-8
    [ "a\x00b",    "a\x00c"     ],   # embedded NUL
);

for my $p (@pairs) {
    my ($x, $y) = @$p;
    my $want = sgn($x cmp $y);
    for my $x_utf8 (0, 1) {
        for my $y_utf8 (0, 1) {
            my $xs = $x_utf8 ? up($x) : $x;
            my $ys = $y_utf8 ? up($y) : $y;
            if (!$x_utf8) { next unless utf8::downgrade($xs, 1) }
            if (!$y_utf8) { next unless utf8::downgrade($ys, 1) }
            my $label = sprintf '%s(%s) vs %s(%s)',
                join('.', map { sprintf '%X', ord } split //, $x) || 'empty',
                $x_utf8 ? 'u8' : 'l1',
                join('.', map { sprintf '%X', ord } split //, $y) || 'empty',
                $y_utf8 ? 'u8' : 'l1';
            is(str_cmp($xs, $ys), $want, "cmp $label");
            is(str_cmp($ys, $xs), -$want, "reverse $label");
        }
    }
}

# ---- differential fuzz against perl's cmp ---------------------------------

srand 20260711;
my @alphabet = ('a', 'b', 'z', "\x00", "\x7F", "\x80", "\xC3", "\xE9",
                "\xFF", "\x{100}", "\x{263A}", "\x{1F600}");
my ($bad, $mixed, $n) = (0, 0, 3000);
for (1 .. $n) {
    my @s = map {
        join '', map { $alphabet[rand @alphabet] } 1 .. int rand 6
    } 1 .. 2;
    # Often make one side a prefix of, or equal to, the other.
    $s[1] = substr($s[0], 0, int rand(1 + length $s[0])) if rand() < 0.3;
    $s[1] = $s[0] if rand() < 0.2;
    for my $s (@s) {
        if (rand() < 0.5) { utf8::upgrade($s) }
        else              { utf8::downgrade($s, 1) }   # fails silently if wide
    }
    $mixed++ if utf8::is_utf8($s[0]) != utf8::is_utf8($s[1]);
    my $want = sgn($s[0] cmp $s[1]);
    my $got  = str_cmp($s[0], $s[1]);
    if ($got != $want) {
        $bad++;
        diag sprintf 'mismatch: [%s] vs [%s] want %d got %d',
            map({ join '.', map { sprintf '%X', ord } split // } @s),
            $want, $got
            if $bad <= 5;
    }
}
is($bad, 0, "$n random pairs agree with perl's cmp");
cmp_ok($mixed, '>', $n / 5, 'the fuzz exercised the mixed latin-1/UTF-8 path');

# ---- malformed UTF-8: no over-read, and never equal to latin-1 -------------
# Perl itself warns or croaks on these, so they are checked against the
# documented rule instead: a UTF-8 sequence that is not ASCII and not a
# valid C2/C3 pair is greater than every latin-1 character.

sub bad_utf8 { my $s = shift; Encode::_utf8_on($s); $s }

is(str_cmp("\xFF",   bad_utf8("\x80")),      -1, 'lone continuation byte is above latin-1');
is(str_cmp("\xFF",   bad_utf8("\xC0\x80")),  -1, 'overlong C0 80 is above latin-1');
is(str_cmp("\xC3",   bad_utf8("\xC3")),      -1, 'truncated C3 at end is above latin-1');
is(str_cmp("\xE9",   bad_utf8("\xC3A")),     -1, 'C3 without a continuation is above latin-1');
is(str_cmp("a",      bad_utf8("a\xC3")),     -1, 'shorter latin-1 prefix before a truncated tail');
is(str_cmp("ab",     bad_utf8("a\xC3")),     -1, 'decided at the malformed byte');
is(str_cmp(bad_utf8("\xF8\x88"), "\xFF"),     1, 'reversed: malformed side is greater');
is(str_cmp(bad_utf8("\x80"), bad_utf8("\x80")), 0, 'same malformed bytes, same form: memcmp equal');

done_testing;
