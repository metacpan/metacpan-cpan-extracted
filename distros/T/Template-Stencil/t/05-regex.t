#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Template::Stencil;

# The non-backtracking regex engine behind {% case /re/ %} and
# {% case =~ path %} (include/stencil_regex.h), driven through the
# _rx_compile / _rx_match test hooks.
#
# Perl is the oracle: every expectation below that is not marked as a
# deliberate difference is also checked against perl's own engine, run with
# /a (ASCII \d \w \s \b - the engine's documented semantics).

sub rx_match { Template::Stencil::_rx_match(@_) }
sub rx_info  { Template::Stencil::_rx_compile(@_) }

# perl's answer, or undef if perl cannot run it here
my $HAVE_ORACLE = $] >= 5.018;   # /a needs 5.14; \s matching \x0B needs 5.18
sub perl_match {
    my ($p, $f, $s) = @_;
    local $SIG{__WARN__} = sub { };   # e.g. perl's "False [] range" warning
    my $re = eval "qr/\$p/a$f" or die "perl rejected /$p/$f: $@";
    return $s =~ $re ? 1 : 0;
}

# ---- table: [ pattern, flags, subject, expected, note ] -------------------
# note 'ours' marks a deliberate difference from perl (not oracle-checked).

my @matches = (
    # literals and escapes
    [ 'abc',          '',  'xxabcxx',   1 ],
    [ 'abc',          '',  'ab',        0 ],
    [ '',             '',  'anything',  1 ],
    [ '',             '',  '',          1 ],
    [ 'a\/b',         '',  'a/b',       1 ],
    [ 'a\.b',         '',  'a.b',       1 ],
    [ 'a\.b',         '',  'axb',       0 ],
    [ '\t\n\r\f\e\a', '',  "\t\n\r\f\e\a", 1 ],
    [ '\x41\x{263A}', '',  "A\x{263A}", 1 ],
    [ '\x4',          '',  "\x04",      1 ],
    [ '\0',           '',  "a\0b",      1 ],
    [ '\012',         '',  "\n",        1 ],
    [ '\\\\',         '',  'a\\b',      1 ],
    [ '\[\]\(\)\{\}\*\+\?\|\^\$', '', '[](){}*+?|^$', 1 ],
    [ 'a]b}c',        '',  'a]b}c',     1 ],

    # dot
    [ 'a.c',          '',  'abc',       1 ],
    [ 'a.c',          '',  "a\nc",      0 ],
    [ 'a.c',          's', "a\nc",      1 ],
    [ '^.$',          '',  "\x{263A}",  1 ],   # one code point, 3 bytes
    [ '^..$',         '',  "\x{263A}",  0 ],

    # classes
    [ '[abc]',        '',  'xbx',       1 ],
    [ '[abc]',        '',  'xyz',       0 ],
    [ '[^abc]',       '',  'abc',       0 ],
    [ '[^abc]',       '',  'abcd',      1 ],
    [ '^[a-c]+$',     '',  'abcba',     1 ],
    [ '^[a-c]+$',     '',  'abcd',      0 ],
    [ '[]a]',         '',  ']',         1 ],
    [ '[^]a]',        '',  ']',         0 ],
    [ '[a-]',         '',  '-',         1 ],
    [ '[-a]',         '',  '-',         1 ],
    [ '[\]]',         '',  ']',         1 ],
    [ '[\\\\]',       '',  '\\',        1 ],
    [ '[\b]',         '',  "\x08",      1 ],
    [ '[\d_]',        '',  '_',         1 ],
    [ '^[a-\d]$',     '',  '-',         1 ],    # perl's "false range": all literal
    [ '^[a-\d]$',     '',  '5',         1 ],
    [ '^[a-\d]$',     '',  'b',         0 ],
    [ '^[\W]$',       '',  "\x{263A}",  1 ],
    [ '^[\w]$',       '',  "\x{263A}",  0 ],
    [ '^[^\d]$',      '',  'x',         1 ],
    [ '[\x{2600}-\x{26FF}]', '', "a\x{263A}", 1 ],
    [ '[\x{2600}-\x{26FF}]', '', "a\x{2700}", 0 ],
    [ '^[^\x{263A}]$', '', "\x{263A}",  0 ],
    [ '^[^\x{263A}]$', '', "\x{263B}",  1 ],
    [ '[.]',          '',  'a',         0 ],
    [ '[$^]',         '',  '^',         1 ],
    [ '[#]',          'x', '#',         1 ],    # no comments inside a class
    [ '[ ]',          'x', ' ',         1 ],    # nor ignored whitespace

    # shorthands: ASCII only
    [ '^\d+$',        '',  '12345',     1 ],
    [ '^\d+$',        '',  '12a',       0 ],
    [ '\D',           '',  '123',       0 ],
    [ '^\w+$',        '',  'ab_12',     1 ],
    [ '\w',           '',  "\xE9",      0 ],
    [ '\W',           '',  "\xE9",      1 ],
    [ '\s',           '',  "\x0B",      1 ],
    [ '\s',           '',  "\xA0",      0 ],
    [ '\S',           '',  ' ',         0 ],

    # anchors and perl's newline rules
    [ '^abc',         '',  'abcd',      1 ],
    [ '^abc',         '',  'xabc',      0 ],
    [ 'abc$',         '',  'xabc',      1 ],
    [ 'abc$',         '',  "abc\n",     1 ],    # $ before a final newline
    [ 'abc$',         '',  "abc\n\n",   0 ],
    [ 'abc$',         '',  "abc\nx",    0 ],
    [ 'abc\Z',        '',  "abc\n",     1 ],
    [ 'abc\z',        '',  "abc\n",     0 ],
    [ 'abc\z',        '',  'abc',       1 ],
    [ '\Aabc',        '',  'abc',       1 ],
    [ '\Aabc',        'm', "x\nabc",    0 ],    # \A ignores /m
    [ '^b',           '',  "a\nb",      0 ],
    [ '^b',           'm', "a\nb",      1 ],
    [ 'a$',           'm', "a\nb",      1 ],
    [ '\n^',          'm', "a\n",       0 ],    # no ^ after a trailing \n
    [ '\n^b',         'm', "a\nb",      1 ],
    [ '\bfoo\b',      '',  'a foo b',   1 ],
    [ '\bfoo\b',      '',  'afoob',     0 ],
    [ '\Boo\B',       '',  'afoob',     1 ],
    [ "\\b\x{263A}",  '',  "-\x{263A}", 0 ],    # no \b between two non-words
    [ "\\b\x{263A}",  '',  "a\x{263A}", 1 ],    # word, then non-word
    [ "a\\b",         '',  "a\x{263A}", 1 ],

    # quantifiers
    [ '^a*$',         '',  '',          1 ],
    [ '^a+$',         '',  '',          0 ],
    [ '^a?b$',        '',  'b',         1 ],
    [ '^a{3}$',       '',  'aaa',       1 ],
    [ '^a{3}$',       '',  'aaaa',      0 ],
    [ '^a{2,}$',      '',  'aaaaa',     1 ],
    [ '^a{2,}$',      '',  'a',         0 ],
    [ '^a{2,3}$',     '',  'aaa',       1 ],
    [ '^a{2,3}$',     '',  'aaaa',      0 ],
    [ '^a{0}b$',      '',  'b',         1 ],
    [ '\d{2,4}',      '',  'ab12cd',    1 ],
    [ '^a*?b+?c??$',  '',  'aabbc',     1 ],    # lazy: same answer
    [ '^(?:ab)+$',    '',  'ababab',    1 ],
    [ '^(?:ab)+$',    '',  'ababa',     0 ],
    [ '^(a|bc){2}$',  '',  'bca',       1 ],
    [ '^(a*)*$',      '',  'aaa',       1 ],    # empty loops terminate
    [ '^(a*)*b$',     '',  'aaac',      0 ],
    [ '^(|a)+$',      '',  'aa',        1 ],
    [ '^(?:a{0,2}){2}$', '', 'aaa',     1 ],

    # alternation and groups
    [ 'cat|dog',      '',  'hotdog',    1 ],
    [ '^(cat|dog)$',  '',  'cats',      0 ],
    [ '^(a|)$',       '',  '',          1 ],
    [ '^()$',         '',  '',          1 ],
    [ '^(?<year>\d{4})-(?\'m\'\d\d)$', '', '2026-07', 1 ],
    [ '^(?P<x>a)b$',  '',  'ab',        1 ],
    [ 'a(?#comment)b', '', 'ab',        1 ],

    # flags
    [ '^hello$',      'i', 'HeLLo',     1 ],
    [ '^hello$',      '',  'Hello',     0 ],
    [ '^[a-c]+$',     'i', 'AbC',       1 ],
    [ '^[^a]$',       'i', 'A',         0 ],
    [ '^\w$',         'i', 'K',         1 ],
    [ ' a b c ',      'x', 'abc',       1 ],
    [ "a # comment\n b", 'x', 'ab',     1 ],
    [ 'a\ b',         'x', 'a b',       1 ],
    [ 'a +',          'x', 'aaa',       1 ],    # space before a quantifier
    [ '^a{1} ?$',     'x', 'a',         1 ],    # ... and before its lazy ?
    [ '^ABC$',        'im', "x\nabc",   1 ],

    # the start-byte prefilter skips to the next byte a match can begin
    # with; these once failed because the skip reused the marks of the
    # position it skipped from (an assertion that failed there holds here)
    [ '[A]??\BA',          'i', "b\x{D7}\x{263A}A\nbA", 1 ],
    [ '(( )?^)\w',         'm', " \na",                  1 ],
    [ 'needle',            '',  ('x' x 200) . 'needle', 1 ],
    [ 'needle',            '',  ('x' x 200) . 'needl',  0 ],
    [ '\bcat',             '',  'concat cat',           1 ],
    [ '\bcat\b',           '',  'concat catalog',       0 ],
    [ "\x{263A}x",         '',  ("\x{263A}" x 50) . 'x', 1 ],
    [ "[\x{e9}\x{263A}]!", '',  ('a' x 50) . "\x{263A}!", 1 ],

    # an empty class ([^\w\W] matches no character) can never match, even
    # quantified. perl 5.38 gets the quantified form wrong - it reports a
    # match for /[^\wa\W]{1}-/ with $& = "-", and panics on
    # "ab" =~ /[^\w\W]{1}?[\W]/ - so these are checked by hand, not by perl.
    [ '[^\w\W]',           '', 'anything', 0, 'ours' ],
    [ '[^\wa\W]{1}-',      '', '1 Ab-c',   0, 'ours' ],
    [ '[^\w\W]{1}?[\W]',  '', 'ab',       0, 'ours' ],
    [ '^[^\w\W]{0}-$',     '', '-',        1, 'ours' ],
    [ '^[^\w\W]*-$',       '', '-',        1, 'ours' ],
    # perl 5.38 never returns from this one - an infinite loop on a 3-char
    # UTF-8 subject - which is why a data pattern must never reach it
    [ '\s\W[b\x{263A}]\zc?\Z', '', do { my $x = "\x{D7}--"; utf8::upgrade($x); $x }, 0, 'ours' ],

    # deliberate differences (D4): /i folds ASCII only
    [ "\xE9",         'i', "\xC9",      0, 'ours' ],
    [ "^\x{3C3}\$",   'i', "\x{3A3}",   0, 'ours' ],
);

for my $row (@matches) {
    my ($p, $f, $s, $want, $note) = @$row;
    my $name = sprintf '/%s/%s on %s', map { my $x = $_;
        $x =~ s/([^\x20-\x7E])/sprintf '\\x{%X}', ord $1/ge; $x } $p, $f, $s;
    is(rx_match($p, $f, $s), $want, $name);
    if ($HAVE_ORACLE && !$note) {
        is(perl_match($p, $f, $s), $want, "perl agrees: $name");
    }
}

# ---- representation: bytes vs UTF-8 must not matter ----------------------

{
    my @subjects = ("caf\xE9", "a\x{263A}b", "\xE9\xE9", "plain");
    my @pats     = ("\xE9", '^caf.$', '\W', "[\xE0-\xFF]", '^\w+$');
    my $bad = 0;
    for my $p (@pats) {
        for my $s (@subjects) {
            my @r;
            for my $pf (0, 1) {
                for my $sf (0, 1) {
                    my ($pp, $ss) = ($p, $s);
                    if ($pf) { utf8::upgrade($pp) } else { next unless utf8::downgrade($pp, 1) }
                    if ($sf) { utf8::upgrade($ss) } else { next unless utf8::downgrade($ss, 1) }
                    push @r, rx_match($pp, '', $ss);
                }
            }
            $bad++ if grep { $_ != $r[0] } @r;
        }
    }
    is($bad, 0, 'latin-1 and UTF-8 forms of pattern and subject agree');
}

# ---- malformed UTF-8 in a subject ------------------------------------------

{
    require Encode;
    my $bad = "a\xC3";          # truncated sequence
    Encode::_utf8_on($bad);
    is(rx_match('^a.$', '', $bad), 1, 'a malformed byte is one character');
    is(rx_match("^a\xC3\$", '', $bad), 0, '... that no literal matches');
    is(rx_match('^a[^x]$', '', $bad), 1, '... that a negated class matches');
    is(rx_match('^a\W$', '', $bad), 1, '... and \W matches');
    my $lone = "\x80\x80";
    Encode::_utf8_on($lone);
    is(rx_match('^..$', '', $lone), 1, 'lone continuation bytes are one char each');
    my $bad_pat = "a\xC3";
    Encode::_utf8_on($bad_pat);
    like(rx_info($bad_pat)->{error}, qr/malformed UTF-8 in the pattern/,
         'a malformed pattern is refused');
}

# ---- rejections -------------------------------------------------------------

my @rejections = (
    [ '(a)\1',        qr/backreferences are not supported/,   3 ],
    [ '(?<n>a)\k<n>', qr/backreferences are not supported/,   7 ],
    [ '(a)\g1',       qr/backreferences are not supported/,   3 ],
    [ '(?P=n)',       qr/backreferences are not supported/,   0 ],
    [ 'a(?=b)',       qr/lookahead/,                          1 ],
    [ 'a(?!b)',       qr/lookahead/,                          1 ],
    [ '(?<=a)b',      qr/lookbehind/,                         0 ],
    [ '(?<!a)b',      qr/lookbehind/,                         0 ],
    [ '(?>a+)b',      qr/atomic groups/,                      0 ],
    [ 'a*+',          qr/possessive/,                         2 ],
    [ 'a++',          qr/possessive/,                         2 ],
    [ 'a?+',          qr/possessive/,                         2 ],
    [ 'a{1,2}+',      qr/possessive/,                         6 ],
    [ '(?{ 1 })',     qr/embedded code/,                      0 ],
    [ '(??{ 1 })',    qr/embedded code/,                      0 ],
    [ '(?R)',         qr/recursion/,                          0 ],
    [ '(a)(?1)',      qr/recursion/,                          3 ],
    [ '(?&n)',        qr/recursion/,                          0 ],
    [ '(?P>n)',       qr/recursion/,                          0 ],
    [ '(?-1)',        qr/recursion/,                          0 ],
    [ '(?(1)a|b)',    qr/conditionals/,                       0 ],
    [ '(?i)a',        qr/inline modifiers/,                   0 ],
    [ '(?i:a)',       qr/inline modifiers/,                   0 ],
    [ '(?^:a)',       qr/inline modifiers/,                   0 ],
    [ '(?-i:a)',      qr/inline modifiers/,                   0 ],
    [ '(?|a|b)',      qr/branch reset/,                       0 ],
    [ '(*FAIL)',      qr/backtracking verbs/,                 0 ],
    [ '(*pla:a)',     qr/backtracking verbs/,                 0 ],
    [ '\p{L}',        qr/Unicode properties/,                 0 ],
    [ '\PL',          qr/Unicode properties/,                 0 ],
    [ '\Ga',          qr/\\G is not supported/,               0 ],
    [ 'a\Kb',         qr/\\K is not supported/,               1 ],
    [ '\X',           qr/unsupported escape '\\X'/,           0 ],
    [ '\N{U+41}',     qr/unsupported escape '\\N'/,           0 ],
    [ '\h',           qr/unsupported escape '\\h'/,           0 ],
    [ '\R',           qr/unsupported escape '\\R'/,           0 ],
    [ '[\h]',         qr/unsupported escape '\\h' in a character class/, 1 ],
    [ '[\1]',         qr/octal escapes other than \\0/,       1 ],
    [ '[[:alpha:]]',  qr/POSIX classes/,                      1 ],
    [ 'a{',           qr/unescaped '\{'/,                     1 ],
    [ 'a{x}',         qr/unescaped '\{'/,                     1 ],
    [ 'a{1, 2}',      qr/unescaped '\{'/,                     1 ],
    [ '{2}',          qr/quantifier follows nothing/,         0 ],
    [ '*a',           qr/quantifier follows nothing/,         0 ],
    [ 'a|*',          qr/quantifier follows nothing/,         2 ],
    [ '(+)',          qr/quantifier follows nothing/,         1 ],
    [ 'a**',          qr/nested quantifiers/,                 2 ],
    [ 'a{2}{3}',      qr/nested quantifiers/,                 4 ],
    [ '^*',           qr/cannot follow an anchor/,            1 ],
    [ '\b+',          qr/cannot follow an anchor/,            2 ],
    [ 'a{3,2}',       qr/n greater than m/,                   1 ],
    [ 'a{256}',       qr/count is above 255/,                 1 ],
    [ 'a{1,99999999999999999999}', qr/count is above 255/,    1 ],
    [ '(a',           qr/unmatched '\('/,                     0 ],
    [ 'a)',           qr/unmatched '\)'/,                     1 ],
    [ '[a',           qr/unterminated character class/,       0 ],
    [ '[z-a]',        qr/invalid range .*end before start/,   2 ],
    [ 'a\\',          qr/trailing backslash/,                 1 ],
    [ '\x',           qr/\\x needs hex digits/,               0 ],
    [ '\x{}',         qr/empty \\x\{\}/,                      0 ],
    [ '\x{41',        qr/unterminated \\x\{/,                 0 ],
    [ '\x{110000}',   qr/above U\+10FFFF/,                    0 ],
    [ '\q',           qr/unsupported escape '\\q'/,           0 ],
    [ '(?<a)',        qr/malformed named group/,              0 ],
    [ '(?#open',      qr/unterminated \(\?#/,                 0 ],
    [ '(?~a)',        qr/unsupported group syntax/,           0 ],
);

for my $r (@rejections) {
    my ($p, $re, $at) = @$r;
    my $info = rx_info($p);
    ok(!$info->{ok}, "rejected: /$p/");
    like($info->{error} // '', $re, "  message for /$p/");
    is($info->{at}, $at, "  position for /$p/");
}

eval { rx_match('(a)\1', '', 'aa') };
like($@, qr/^regex: backreferences are not supported \(at byte 3\)/,
     '_rx_match croaks with the compile error');

# ---- caps --------------------------------------------------------------------

# 512 bytes that compile to a single state: the length cap is its own cap
ok(rx_info('(?#' . ('c' x 507) . ')a')->{ok},         '512-byte pattern ok');
like(rx_info('(?#' . ('c' x 508) . ')a')->{error}, qr/longer than 512 bytes/,
     '513-byte pattern refused');

ok(rx_info('a{255}')->{ok},                           '{255} ok');
ok(rx_info('a{254}')->{ok} && rx_info('a{254}')->{insts} == 255,
   '254 copies + MATCH = 255 states');
ok(rx_info('a{255}')->{insts} == 256,                 '{255}: exactly at the 256-state cap');
like(rx_info('a{255}b')->{error}, qr/more than 256 states/, 'one more state refused');
like(rx_info('(a{100}){100}')->{error}, qr/too complex/, '(a{100}){100} refused, not expanded');
like(rx_info('(?:(?:a{16}){16}){16}')->{error}, qr/too complex/, 'nested repeat bomb refused');

{
    # repeats of something that emits no states: the state cap cannot see
    # these, the work cap does - and quickly
    my $t0 = time;
    my $i  = rx_info('((((){255}){255}){255}){255}');
    like($i->{error}, qr/too complex/, 'nested empty repeats refused');
    cmp_ok(time - $t0, '<=', 2, '... without expanding them');
}

ok(rx_info(('(' x 32) . 'a' . (')' x 32))->{ok},      'groups nested 32 deep ok');
like(rx_info(('(' x 33) . 'a' . (')' x 33))->{error}, qr/deeper than 32/, '33 deep refused');
like(rx_info('(' x 100_000)->{error}, qr/longer than 512/, 'a huge nest is refused up front');
like(rx_info('(' x 500)->{error}, qr/deeper than 32/, '500 open parens refused without recursing');

ok(rx_info(join '', map { "[$_]" } 'a' .. 'z', 'A' .. 'Z', 0 .. 9, '_', '-')->{ok},
   '64 classes ok');
like(rx_info(join '', map { "[$_]" } 'a' .. 'z', 'A' .. 'Z', 0 .. 9, '_', '-', '+')->{error},
     qr/too many character classes/, '65 classes refused');
# 3-byte UTF-8 characters, so 129 of them fit in the 512-byte length cap
ok(rx_info('[' . join('', map { chr(0x1000 + 2 * $_) } 1 .. 128) . ']')->{ok},
   '128 ranges above U+00FF ok');
like(rx_info('[' . join('', map { chr(0x1000 + 2 * $_) } 1 .. 129) . ']')->{error},
     qr/character classes are too large/, '129 refused');

{
    my $i = rx_info('\d\d\d\D\D');
    is($i->{classes}, 2, 'repeated shorthands share one class each');
}
is(rx_info('^abc')->{anchored}, 1, '^ anchors the search');
is(rx_info('\Aabc')->{anchored}, 1, '\A anchors the search');
is(rx_info('^abc', 'm')->{anchored}, 0, '^ under /m does not');
is(rx_info('abc')->{anchored}, 0, 'unanchored');

# ---- differential fuzz against perl -----------------------------------------

SKIP: {
    skip 'perl >= 5.18 needed as the oracle (/a, \s and VT)', 3 unless $HAVE_ORACLE;

    # The oracle can hang: perl's engine loops forever on some patterns
    # (see the table above), and a running match cannot be interrupted. An
    # alarm with no handler kills the process outright, so a hang FAILS
    # this test instead of freezing the run.
    alarm 600;

    srand 5_2026;
    # characters with no case mapping outside ASCII, so /i (ASCII-only in
    # this engine) and perl's Unicode /i agree
    my @chars  = ('a', 'b', 'c', 'A', 'B', '1', '_', ' ', '-', "\n",
                  "\xD7", "\x{263A}");
    my @lits   = ('a', 'b', 'c', 'A', 'B', '1', '_', ' ', '-', '\n',
                  "\xD7", "\x{263A}", '\x{263A}', '\.', '\-');
    my @shorts = ('.', '\d', '\D', '\w', '\W', '\s', '\S');
    my @anch   = ('^', '$', '\A', '\z', '\Z', '\b', '\B');
    my @quant  = ('*', '+', '?', '{0,2}', '{1}', '{2,}', '{1,3}',
                  ($] >= 5.034 ? '{,2}' : ()));
    my @members = ('a', 'b', 'A', '1', ' ', '-', '\d', '\w', '\s', '\W',
                   'a-c', 'A-Z', "\xD7", "\x{263A}", '\x{2600}-\x{26FF}');

    my $gen; $gen = sub {
        my $d = shift;
        my @parts;
        for (1 .. 1 + int rand 3) {
            my $r = rand;
            my ($atom, $quantifiable) = (undef, 1);
            if    ($r < 0.35) { $atom = $lits[rand @lits] }
            elsif ($r < 0.55) { $atom = $shorts[rand @shorts] }
            elsif ($r < 0.70) {
                my $neg = rand() < 0.3;
                my @m   = map { $members[rand @members] } 1 .. 1 + int rand 3;
                # no empty classes like [^\w\W]: perl mis-answers them
                # when quantified (see the table above)
                @m = grep { $_ ne '\W' } @m if $neg && grep { $_ eq '\w' } @m;
                @m = ('a') unless @m;
                $atom = '[' . ($neg ? '^' : '') . join('', @m) . ']';
            }
            elsif ($r < 0.82) { $atom = $anch[rand @anch]; $quantifiable = 0 }
            elsif ($d > 0) {
                $atom = (rand() < 0.5 ? '(' : '(?:') . $gen->($d - 1) . ')';
            }
            else { $atom = $lits[rand @lits] }
            $atom .= $quant[rand @quant] . (rand() < 0.2 ? '?' : '')
                if $quantifiable && rand() < 0.35;
            push @parts, $atom;
        }
        my $s = join '', @parts;
        $s .= '|' . $gen->($d - 1) if $d > 0 && rand() < 0.25;
        return $s;
    };

    my ($n, $checked, $both_refused, $stricter, $bad) = (2500, 0, 0, 0, 0);
    my $oracle_died = 0;
    local $SIG{__WARN__} = sub { };  # perl warns on e.g. [1-\d]; we only want answers
    for (1 .. $n) {
        my $p = $gen->(2);
        my $f = join '', grep { rand() < 0.3 } qw(i m s x);
        my $ours = rx_info($p, $f);
        my $re   = eval "qr/\$p/a$f";
        if (!$ours->{ok} || !$re) {
            if (!$ours->{ok} && !$re) { $both_refused++; next }   # agreement
            # Expected, deliberate strictness (we refuse, perl accepts):
            #  - a quantified group that is nothing but an anchor, (^)*
            #  - a quantifier-shaped brace with nothing before it, which
            #    perl reads as literal text: / {1}/x is "{1}" to perl
            #  - a possessive quantifier, which /x can spell as / a* +/x
            if (!$ours->{ok} && $re
                && $ours->{error} =~ /cannot follow an anchor|quantifier follows nothing|possessive/) {
                $stricter++;
                next;
            }
            $bad++;
            diag("compile disagreement on /$p/$f: ours=" . ($ours->{error} // 'ok')
                 . " perl=" . ($re ? 'ok' : $@)) if $bad <= 5;
            next;
        }
        for (1 .. 8) {
            my $s = join '', map { $chars[rand @chars] } 1 .. int rand 9;
            utf8::upgrade($s) if rand() < 0.5;
            # perl's own engine can die here: 5.38 panics on
            # "ab" =~ /[^\w\W]{1}?[\W]/a ("regrepeat() called with
            # unrecognized node type"). No verdict, so no comparison.
            my $want = eval { $s =~ $re ? 1 : 0 };
            if (!defined $want) { $oracle_died++; next }
            my $got  = rx_match($p, $f, $s);
            $checked++;
            if ($got != $want) {
                $bad++;
                (my $show = $s) =~ s/([^\x20-\x7E])/sprintf '\\x{%X}', ord $1/ge;
                diag("mismatch /$p/$f on \"$show\": perl $want, ours $got") if $bad <= 5;
            }
        }
    }
    # Long subjects, mostly filler that cannot start a match, so the
    # start-byte prefilter makes several long skips within one match.
    my @filler = ('-', '-', '-', ' ', "\x{2603}", "\xD7", '=');
    my ($long_checked, $long_bad) = (0, 0);
    for (1 .. 800) {
        my $p  = $gen->(1);
        my $f  = join '', grep { rand() < 0.3 } qw(i m s x);
        my $re = eval "qr/\$p/a$f";
        next unless $re && rx_info($p, $f)->{ok};
        for (1 .. 4) {
            my $sub = join '', map { rand() < 0.85 ? $filler[rand @filler] : $chars[rand @chars] }
                      1 .. 10 + int rand 70;
            utf8::upgrade($sub) if rand() < 0.5;
            my $want = eval { $sub =~ $re ? 1 : 0 };
            next unless defined $want;
            $long_checked++;
            if (rx_match($p, $f, $sub) != $want) {
                $long_bad++;
                (my $show = $sub) =~ s/([^\x20-\x7E])/sprintf '\\x{%X}', ord $1/ge;
                diag("long-subject mismatch /$p/$f on \"$show\": perl $want") if $long_bad <= 5;
            }
        }
    }
    is($long_bad, 0, "$long_checked long-subject matches agree with perl (prefilter skips)");

    alarm 0;
    is($bad, 0, "$checked random matches agree with perl"
              . " ($both_refused patterns refused by both)");
    cmp_ok($stricter, '<', $n / 20, "few patterns refused by design only ($stricter)");
    note("perl's engine died on $oracle_died subject(s); not compared") if $oracle_died;
}

done_testing;
