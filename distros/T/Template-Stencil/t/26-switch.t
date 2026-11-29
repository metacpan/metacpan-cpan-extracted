#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use B ();
use File::Temp ();
use Template::Stencil;

# {% switch %} at render time: what each kind of case matches. Runs under
# `use warnings` and asserts at the end that nothing warned.

my @warnings;
$SIG{__WARN__} = sub { push @warnings, $_[0] };

my $calls = 0;
my $s = Template::Stencil->new(filters => {
    even   => sub { $calls++; $_[0] % 2 == 0 },
    perl_truth  => sub { $calls++; $_[0] },          # returns the topic itself
    boom   => sub { die "kaboom\n" },
    never   => sub { $calls++; 0 },
});

# render {% switch t %}...{% end %} with data { t => $topic, %more }
sub render_switch {
    my ($arms, $topic, %more) = @_;
    return $s->render("{% switch t %}$arms\{% end %}", { t => $topic, %more });
}

# ---- basics ----------------------------------------------------------------

my $status_arms = '{% case 200 %}ok{% case 404 %}missing{% case [500 .. 599] %}server'
         . '{% default %}other';
is(render_switch($status_arms, 200),  'ok',      'first case');
is(render_switch($status_arms, 404),  'missing', 'second case');
is(render_switch($status_arms, 503),  'server',  'range case');
is(render_switch($status_arms, 301),  'other',   'default');
is(render_switch('{% case 1 %}a{% case 1 %}b{% default %}c', 1), 'a',
   'the first matching case wins - no fallthrough');
is(render_switch('{% case 1 %}a{% case 2 %}b', 3), '', 'no match and no default renders nothing');
is(render_switch('{% default %}d', 'x'), 'd', 'a default-only switch');
is($s->render("<{% switch t %}\n  {% case 1 %}one{% end %}>", { t => 1 }), '<one>',
   'whitespace before the first case is not rendered');
is($s->render('{% switch t %}{% case 1 %}[{% t %}|{% u | upper %}]{% end %}',
              { t => 1, u => 'x' }), '[1|X]', 'an arm renders tags');
is($s->render('{% switch a || b %}{% case "B" %}b{% end %}', { b => 'B' }), 'b',
   'the topic may be an expression');
is($s->render('{% switch 2 %}{% case 2 %}two{% end %}', {}), 'two',
   'the topic may be a literal');

# ---- the topic is evaluated once -----------------------------------------------

{
    package TopicFetchCounter;
    sub TIEHASH  { my ($c, %h) = @_; bless { h => {%h}, n => 0 }, $c }
    sub FETCH    { $_[0]{n}++ if $_[1] eq 't'; $_[0]{h}{ $_[1] } }
    sub EXISTS   { exists $_[0]{h}{ $_[1] } }
    sub FIRSTKEY { my @k = sort keys %{ $_[0]{h} }; $k[0] }
    sub NEXTKEY  { undef }
}
{
    tie my %data, 'TopicFetchCounter', t => 7, lim => 9, nm => 'x', rx => qr/^8/;
    my $out = $s->render('{% switch t %}{% case "x" %}a{% case /^9/ %}b'
        . '{% case [1, 2] %}c{% case [10 .. 20] %}d{% case == lim %}e'
        . '{% case eq nm %}f{% case =~ rx %}g{% case \&never %}h'
        . '{% case 7 %}seven{% end %}', \%data);
    is($out, 'seven', 'a tied topic is matched correctly');
    is(tied(%data)->{n}, 1, '... and FETCHed exactly once across nine cases');
}

# ---- undef --------------------------------------------------------------------------

{
    my $undef_arms = '{% case 0 %}zero{% case "" %}empty{% case /^$/ %}blank'
          . '{% case [0 .. 9] %}range{% case ["", 0] %}list{% case ref %}ref'
          . '{% case reftype %}reftype{% case isa(X) %}isa{% case == t %}num'
          . '{% case eq t %}str{% case =~ t %}rx{% case \&never %}pred'
          . '{% default %}DEFAULT';
    $calls = 0;
    is(render_switch($undef_arms, undef), 'DEFAULT', 'undef matches no value pattern of any kind');
    is($calls, 0, '... and a predicate is not even called');
    is(render_switch('{% case 0 %}z{% case undef %}U{% default %}D', undef), 'U',
       'case undef matches an undef topic');
    is($s->render('{% switch nope %}{% case undef %}U{% end %}', {}), 'U',
       'a missing path is undef');
    is($s->render('{% switch a.b.c %}{% case undef %}U{% end %}', { a => 1 }), 'U',
       'so is a path through a non-reference');
    is(render_switch('{% case undef %}U{% case 0 %}zero{% default %}D', 0), 'zero',
       'case undef does not match 0');
    is(render_switch('{% case undef %}U{% default %}D', ''), 'D', '... nor the empty string');
}

# ---- numbers: looks_like_number, then == ----------------------------------------------

is(render_switch('{% case 200 %}y{% default %}n', '200'),    'y', "'200' == 200");
is(render_switch('{% case 42 %}y{% default %}n', ' 42 '),    'y', "' 42 ' == 42 (perl's looks_like_number)");
is(render_switch('{% case 0 %}y{% default %}n', 'one'),      'n', "'one' does not match 0 (no warning)");
is(render_switch('{% case 1 %}y{% default %}n', '1abc'),     'n', "'1abc' is not a number");
is(render_switch('{% case 3.14 %}y{% default %}n', 3.14),    'y', '3.14 is perl\'s 3.14');
is(render_switch('{% case 0.3 %}y{% default %}n', 0.1 + 0.2), 'n', '0.1 + 0.2 != 0.3, as in perl');
{
    no warnings 'numeric';
    my $sum = 0.1 + 0.2;
    my $str = "$sum";                  # the float now carries a string, "0.3"
    is(render_switch('{% case 0.3 %}y{% default %}n', $sum), 'n',
       'a stringified float still compares by its float, as perl does');
    my $word = 'abc';
    my $zero = $word + 0;              # numified, but still not a number
    is(render_switch('{% case 0 %}y{% default %}n', $word), 'n',
       'a numified non-numeric string is still not a number');
}
is(render_switch('{% case 1e3 %}y{% default %}n', 1000),     'y', '1e3 == 1000');
is(render_switch('{% case -5 %}y{% default %}n', -5),        'y', 'negative');
is(render_switch('{% case +5 %}y{% default %}n', '5.0'),     'y', "'5.0' == +5");
is(render_switch('{% case .5 %}y{% default %}n', 0.5),       'y', '.5');
is(render_switch('{% case 1 %}y{% default %}n', [1]),        'n', 'a reference is not a number');
is(render_switch('{% case 1 %}y{% default %}n', 'NaN'),      'n', 'NaN equals nothing');
is(render_switch('{% case 9007199254740993 %}y{% default %}n', 9007199254740993), 'y',
   'a large integer matches exactly');
is(render_switch('{% case 9007199254740993 %}y{% default %}n', 9007199254740992), 'n',
   '... and its neighbour does not (a double would say equal)');
is(render_switch('{% case 9007199254740993 %}y{% default %}n', '9007199254740993'), 'y',
   '... from a string too');
is(render_switch('{% case 9007199254740993 %}y{% default %}n', '9007199254740992'), 'n',
   '... exactly');
is(render_switch('{% case 18446744073709551615 %}y{% default %}n', ~0), 'y', 'UV_MAX');
is(render_switch('{% case 18446744073709551615 %}y{% default %}n', -1), 'n', '-1 is not UV_MAX');
is(render_switch('{% case -9223372036854775808 %}y{% default %}n', -9223372036854775807 - 1), 'y',
   'IV_MIN');

# ---- strings: eq -------------------------------------------------------------------------

is(render_switch('{% case "GET" %}y{% default %}n', 'GET'), 'y', 'eq');
is(render_switch('{% case "GET" %}y{% default %}n', 'get'), 'n', 'case sensitive');
is(render_switch('{% case "" %}y{% default %}n', ''),       'y', 'empty string');
is(render_switch('{% case "5" %}y{% default %}n', 5),        'y', 'an integer topic, stringwise');
is(render_switch('{% case "-12" %}y{% default %}n', -12),    'y', 'a negative integer, stringwise');
is(render_switch('{% case "0.1" %}y{% default %}n', 0.1),    'y', 'a float topic stringifies as perl does');
is(render_switch('{% case "5.0" %}y{% default %}n', 5),      'n', "5 ne '5.0'");
{
    my $latin1 = "caf\xE9";
    utf8::downgrade($latin1);
    my $src = "{% switch t %}{% case \"caf\x{e9}\" %}y{% default %}n{% end %}";
    utf8::upgrade($src);
    is($s->render($src, { t => $latin1 }), 'y', 'a latin-1 topic eq a UTF-8 template string');
    my $wide = "caf\x{e9}";
    utf8::upgrade($wide);
    my $bytes_src = "{% switch t %}{% case \"caf\xE9\" %}y{% default %}n{% end %}";
    is($s->render($bytes_src, { t => $wide }), 'y', 'and the other way round');
    is($s->render("{% switch t %}{% case \"\x{263A}\" %}y{% default %}n{% end %}",
                  { t => "\x{263A}" }), 'y', 'wide characters');
}
{
    my $n = 42;
    render_switch('{% case "x" %}y{% case "42" %}z', $n);
    ok(!(B::svref_2object(\$n)->FLAGS & B::SVf_POK()),
       'comparing an integer topic with eq does not cache a string in it');
}

# ---- ranges --------------------------------------------------------------------------------

my @range = (399 => 'out', 400 => 'in', 450 => 'in', 499 => 'in', 500 => 'out',
             '450' => 'in', 449.5 => 'in', 'abc' => 'out');
while (my ($v, $want) = splice @range, 0, 2) {
    is(render_switch('{% case [400 .. 499] %}in{% default %}out', $v), $want, "numeric range: $v");
}
is(render_switch('{% case [5 .. 5] %}y{% default %}n', 5),  'y', 'single-point range');
is(render_switch('{% case [10 .. 1] %}y{% default %}n', 5), 'n', 'a reversed range never matches');
is(render_switch('{% case [-10 .. 0] %}y{% default %}n', -5), 'y', 'negative range');
is(render_switch('{% case [1.5 .. 2.5] %}y{% default %}n', 2), 'y', 'float bounds');
is(render_switch('{% case ["a" .. "m"] %}early{% default %}late', 'c'),    'early', 'string range');
is(render_switch('{% case ["a" .. "m"] %}early{% default %}late', 'mz'),   'late',  'string range, stringwise');
is(render_switch('{% case ["a" .. "m"] %}early{% default %}late', 'm'),    'early', 'string range, inclusive');
is(render_switch('{% case [1 .. "z"] %}y{% default %}n', 5),      'y', 'mixed bounds: 5 >= 1 and "5" le "z"');
is(render_switch('{% case [1 .. "z"] %}y{% default %}n', 'abc'),  'n', 'mixed bounds: the numeric one needs a number');

# ---- lists ------------------------------------------------------------------------------

is(render_switch('{% case [1, 2, 3] %}y{% default %}n', 2),     'y', 'membership');
is(render_switch('{% case [1, 2, 3] %}y{% default %}n', 4),     'n', 'not a member');
is(render_switch('{% case [1, 2, 3] %}y{% default %}n', '2.0'), 'y', "'2.0' == 2");
is(render_switch('{% case [1, "two", 3] %}y{% default %}n', 'two'), 'y', 'a mixed list: the string element');
is(render_switch('{% case [1, "two", 3] %}y{% default %}n', 3),     'y', 'a mixed list: a number element');
is(render_switch('{% case [1, "two", 3] %}y{% default %}n', 'x'),   'n', 'a mixed list: neither (no warning)');

# ---- dispatch tables (6+ consecutive string arms) ---------------------------------------
# A run of string arms is looked up by binary search rather than tested in
# turn; the answer must be exactly what testing in turn would give.
{
    my $arms = join '', map { "{% case \"$_\" %}[$_]" } qw(GET POST PUT DELETE PATCH HEAD GET);
    my $table_arms = "{% case undef %}U{% case 0 %}zero$arms\{% case /^OPT/ %}opt{% default %}-";
    my %want = (GET => '[GET]', HEAD => '[HEAD]', DELETE => '[DELETE]', OPTIONS => 'opt',
                get => '-', GE => '-', GETS => '-', '' => '-', 0 => 'zero');
    is(render_switch($table_arms, $_), $want{$_}, "table: '$_'") for sort keys %want;
    is(render_switch($table_arms, undef), 'U', 'table: an undef topic goes on to case undef');
    my $digit_arms = join '', map { "{% case \"$_\" %}n$_" } 1 .. 8;
    is(render_switch($digit_arms, 5), 'n5',   'table: an integer topic matches its string key');
    is(render_switch($digit_arms, 5.0), 'n5', 'table: 5.0 stringifies as 5');
    is(render_switch($digit_arms, '05'), '',  "table: '05' is not '5' - these are strings");
    my $prefix_arms = join '', map { "{% case \"$_\" %}<$_>" } '', 'a', 'ab', 'abc', 'b', 'abd';
    is(render_switch($prefix_arms, $_), "<$_>", "table: prefix keys, '$_'") for '', 'a', 'ab', 'abc', 'abd', 'b';
    is(render_switch($prefix_arms, 'abcd'), '', 'table: a longer topic than any key');
    my $chars = Template::Stencil->new(chars => 1);   # compare characters
    my $utf8_tmpl = "{% switch t %}" . join('', map { "{% case \"$_\" %}<$_>" }
             "caf\x{e9}", "\x{263A}", 'zzz', "na\x{ef}ve", 'a', "\x{ff}") . "{% end %}";
    utf8::upgrade($utf8_tmpl);
    for my $k ("caf\x{e9}", "\x{263A}", 'zzz', "na\x{ef}ve", 'a', "\x{ff}") {
        my $l1 = $k;
        my @forms = ([ 'UTF-8', do { my $x = $k; utf8::upgrade($x); $x } ]);
        push @forms, [ 'latin-1', $l1 ] if utf8::downgrade($l1, 1);
        for my $f (@forms) {
            is($chars->render($utf8_tmpl, { t => $f->[1] }), "<$k>",
               sprintf 'table: key U+%04X... found from a %s topic', ord $k, $f->[0]);
        }
    }

    # differential: random key sets against the obvious perl
    srand 77;
    my @alpha = ('a', 'b', 'ab', "\x{e9}", "\x{263A}", '', 'z', 'aa');
    my $bad   = 0;
    for my $round (1 .. 150) {
        my @keys = map { join '', map { $alpha[rand @alpha] } 1 .. int rand 3 } 1 .. 6 + int rand 20;
        my $src  = '{% switch t %}' . join('', map { "{% case \"$keys[$_]\" %}$_;" } 0 .. $#keys)
                 . '{% default %}none{% end %}';
        utf8::upgrade($src);
        for (1 .. 10) {
            my $topic = rand() < 0.7 ? $keys[rand @keys]
                                     : join '', map { $alpha[rand @alpha] } 1 .. int rand 4;
            utf8::downgrade($topic, 1) if rand() < 0.5;
            my ($first) = grep { $keys[$_] eq $topic } 0 .. $#keys;
            my $want = defined $first ? "$first;" : 'none';
            my $got  = $s->render($src, { t => $topic });
            $bad++ if $got ne $want;
        }
    }
    is($bad, 0, 'table: 1500 random lookups agree with testing each key in turn');
}

# ---- regex -------------------------------------------------------------------------------

is(render_switch('{% case /^\d+$/ %}y{% default %}n', '12345'), 'y', 'regex');
is(render_switch('{% case /^\d+$/ %}y{% default %}n', 12345),   'y', 'an integer topic is matched as its digits');
is(render_switch('{% case /^\d+$/ %}y{% default %}n', '12a'),   'n', 'regex miss');
is(render_switch('{% case /^hello$/i %}y{% default %}n', 'HeLLo'), 'y', '/i');
is(render_switch('{% case /^b$/m %}y{% default %}n', "a\nb"),   'y', '/m');
is(render_switch('{% case /a.b/s %}y{% default %}n', "a\nb"),   'y', '/s');
is(render_switch('{% case / a b /x %}y{% default %}n', 'ab'),   'y', '/x');
is(render_switch('{% case /^x$/ %}y{% default %}n', "x\n"),     'y', '$ before a final newline');
is(render_switch('{% case /^HASH\(/ %}y{% default %}n', {}),    'y', 'a reference is matched as its string');
is(render_switch("{% case /\x{263A}/ %}y{% default %}n", "a\x{263A}"), 'y', 'a wide-character pattern');

# ---- == path / eq path ----------------------------------------------------------------------

is(render_switch('{% case == lim %}y{% default %}n', 10, lim => 10),     'y', '== path');
is(render_switch('{% case == lim %}y{% default %}n', '10', lim => 10.0), 'y', '== path is numeric');
is(render_switch('{% case == lim %}y{% default %}n', 10, lim => 'ten'),  'n', '== a non-numeric operand misses');
is(render_switch('{% case == lim %}y{% default %}n', 10),                'n', '== a missing operand misses');
is(render_switch('{% case == lim %}y{% default %}n', 'x', lim => 'x'),   'n', '== needs numbers on both sides');
is(render_switch('{% case eq nm %}y{% default %}n', 'x', nm => 'x'),     'y', 'eq path');
is(render_switch('{% case eq nm %}y{% default %}n', 5, nm => '5'),       'y', 'eq path is stringwise');
is(render_switch('{% case eq nm %}y{% default %}n', '5.0', nm => 5),     'n', "'5.0' ne 5");
is(render_switch('{% case eq nm %}y{% default %}n', '', nm => undef),    'n', 'eq an undef operand misses');
is(render_switch('{% case eq a.b[1] %}y{% default %}n', 'q', a => { b => [ 'p', 'q' ] }), 'y',
   'the operand can be any path');
is($s->render('{% for i in l %}{% switch i %}{% case == loop.index1 %}={% default %}!'
            . '{% end %}{% end %}', { l => [ 1, 5, 3 ] }), '=!=',
   'the operand can be loop metadata');
is($s->render('{% set want = "b" %}{% switch t %}{% case eq want %}y{% end %}',
              { t => 'b' }), 'y', 'the operand can be a set binding');
eval { $s->render('{% switch t %}{% case eq o.x %}y{% end %}',
                  { t => 1, o => bless({ x => 1 }, 'Obj') }) };
like($@, qr/cannot traverse blessed reference in 'o\.x'/,
     'an operand path through an object is an error, as in any path');

# ---- =~ path: a pattern from the data ----------------------------------------------------------

is(render_switch('{% case =~ p %}y{% default %}n', 'abc', p => qr/b/),     'y', '=~ qr//');
is(render_switch('{% case =~ p %}y{% default %}n', 'ABC', p => qr/b/i),    'y', '=~ qr//i');
is(render_switch('{% case =~ p %}y{% default %}n', "a\nb", p => qr/^b$/m), 'y', '=~ qr//m');
is(render_switch('{% case =~ p %}y{% default %}n', "a\nb", p => qr/a.b/s), 'y', '=~ qr//s');
is(render_switch('{% case =~ p %}y{% default %}n', 'ab', p => qr/ a b /x), 'y', '=~ qr//x');
is(render_switch('{% case =~ p %}y{% default %}n', 'abc', p => qr/B/),     'n', '=~ qr// miss');
is(render_switch('{% case =~ p %}y{% default %}n', 'ab', p => qr/^(?<x>a)b$/a), 'y',
   '=~ qr//a with a named group');
is(render_switch('{% case =~ p %}y{% default %}n', 'hello', p => 'ell'),   'y', '=~ a string is a pattern');
is(render_switch('{% case =~ p %}y{% default %}n', 'x', p => undef),       'n', '=~ undef misses');
is(render_switch('{% case =~ p %}y{% default %}n', 'x'),                   'n', '=~ a missing path misses');
is(render_switch('{% case =~ p %}y{% default %}n', "caf\x{e9}", p => qr/\x{e9}/), 'y', '=~ a UTF-8 pattern');
for my $bad (
    [ [1],         qr/case =~ p: not a pattern \(a qr\/\/ or a string\)/, 'an arrayref' ],
    [ qr/(a)\1/,   qr/case =~ p: regex: backreferences are not supported \(at byte 3\)/,
                   'a backreference' ],
    [ '(a',        qr/case =~ p: regex: unmatched '\('/, 'a broken string pattern' ],
    [ qr/(?i)a/,   qr/inline modifiers/, 'an inline modifier' ],
    [ 'x' x 600,   qr/longer than 512 bytes/, 'an over-long pattern' ],
) {
    my ($pat, $re, $what) = @$bad;
    eval { render_switch('{% case =~ p %}y{% default %}n', 'aa', p => $pat) };
    like($@, $re, "=~ $what is a render error");
}
SKIP: {
    skip 'qr//xx needs perl 5.26', 1 if $] < 5.026;
    my $xx = eval 'qr/a b/xx';
    eval { render_switch('{% case =~ p %}y{% default %}n', 'ab', p => $xx) };
    like($@, qr/the \/xx flag is not supported/, '=~ qr//xx is a render error');
}
{
    # a hostile pattern in the data costs linear time, like any other
    my $t0 = time;
    is(render_switch('{% case =~ p %}y{% default %}n', ('a' x 50_000) . '!', p => qr/^(a+)+$/), 'n',
       'an evil data pattern on a 50k subject');
    cmp_ok(time - $t0, '<=', 5, '... answers promptly');
}

# ---- =~ path: the engine's cache of compiled data patterns ----------------------
# A data pattern is compiled once per engine and reused, keyed by its exact
# bytes, flags and encoding. None of that may ever change an answer.
{
    my $cache_engine = Template::Stencil->new;
    my $pattern_tmpl = '{% switch t %}{% case =~ p %}y{% default %}n{% end %}';
    is($cache_engine->render($pattern_tmpl, { t => 'A', p => qr/a/ }),  'n', 'cache: qr/a/ on "A"');
    is($cache_engine->render($pattern_tmpl, { t => 'A', p => qr/a/i }), 'y', 'cache: the same bytes with /i are another pattern');
    is($cache_engine->render($pattern_tmpl, { t => 'A', p => qr/a/ }),  'n', 'cache: ... and the first is still itself');
    is($cache_engine->render($pattern_tmpl, { t => 'A', p => 'a' }),    'n', 'cache: a string with the same bytes');
    my @pats = map { qr/^$_$/ } 'a' .. 'f';        # more than the cache holds
    for my $round (1 .. 3) {
        my $ok = 1;
        for my $i (0 .. $#pats) {
            for my $j (0 .. $#pats) {
                my $want = $i == $j ? 'y' : 'n';
                $ok = 0 if $cache_engine->render($pattern_tmpl, { t => ('a' .. 'f')[$j], p => $pats[$i] }) ne $want;
            }
        }
        ok($ok, "cache: six patterns rotating through four entries, round $round");
    }
    my $l1 = "\xE9";
    my $utf8_tmpl = "\x{e9}"; utf8::upgrade($utf8_tmpl);
    my $bytes = "\xC3\xA9";                      # the UTF-8 bytes, as latin-1 text
    is($cache_engine->render($pattern_tmpl, { t => "\x{e9}", p => $utf8_tmpl }), 'y', 'cache: a UTF-8 pattern');
    is($cache_engine->render($pattern_tmpl, { t => "\x{e9}", p => $bytes }), 'n',
       'cache: its bytes as latin-1 are a different pattern');
    is($cache_engine->render($pattern_tmpl, { t => "\x{e9}", p => $l1 }), 'y', 'cache: latin-1 \xE9');
    my %d = (t => 'abc', p => qr/^a/);
    is($cache_engine->render($pattern_tmpl, \%d), 'y', 'cache: before the data changes');
    $d{p} = qr/^b/;
    is($cache_engine->render($pattern_tmpl, \%d), 'n', 'cache: a changed pattern takes effect');
    for (1 .. 3) {
        eval { $cache_engine->render($pattern_tmpl, { t => 'a', p => '(a' }) };
        like($@, qr/unmatched '\('/, 'cache: a refused pattern is refused every time');
    }
}

# ---- predicates: registered filters -------------------------------------------------------------

$calls = 0;
is(render_switch('{% case \&even %}even{% default %}odd', 4), 'even', 'predicate true');
is(render_switch('{% case \&even %}even{% default %}odd', 3), 'odd',  'predicate false');
is($calls, 2, 'called once per evaluation');
is(render_switch('{% case \&perl_truth %}y{% default %}n', '0'),   'n', "perl perl_truth: '0' is false");
is(render_switch('{% case \&perl_truth %}y{% default %}n', '0.0'), 'y', "perl perl_truth: '0.0' is true");
is(render_switch('{% case \&perl_truth %}y{% default %}n', []),    'y',
   'perl perl_truth, not template perl_truth: an empty arrayref is true');
eval { render_switch('{% case \&boom %}y', 1) };
like($@, qr/^Template::Stencil: <string>:1: case predicate 'boom' died: kaboom/,
     'a dying predicate is a render error with its location');
eval { Template::Stencil::_render('{% switch t %}{% case \&even %}y{% end %}', { t => 2 }) };
like($@, qr/unknown filter 'even' in case predicate/, 'no engine, no predicates');

# ---- ref / reftype / isa ------------------------------------------------------------------------

{
    package Animal; sub new { bless {}, shift }
    package Dog;    our @ISA = ('Animal');
    package ArrayObj;    sub new { bless [], shift }
}
my $ref_arms = '{% case ref(ARRAY) %}array{% case ref(HASH) %}hash{% case ref(CODE) %}code'
         . '{% case ref(SCALAR) %}scalar{% case ref(Regexp) %}regex'
         . '{% case ref(Dog) %}dog{% case ref %}other-ref{% default %}plain';
is(render_switch($ref_arms, [1]),          'array',     'ref(ARRAY)');
is(render_switch($ref_arms, {}),           'hash',      'ref(HASH)');
is(render_switch($ref_arms, sub { 1 }),    'code',      'ref(CODE)');
is(render_switch($ref_arms, \my $sc),      'scalar',    'ref(SCALAR)');
is(render_switch($ref_arms, qr/x/),        'regex',     'ref(Regexp)');
is(render_switch($ref_arms, Dog->new),     'dog',       'ref(Class) is the exact class');
is(render_switch($ref_arms, Animal->new),  'other-ref', 'a parent class is not ref(Dog)');
is(render_switch($ref_arms, \*STDOUT),     'other-ref', 'bare ref: any reference');
is(render_switch($ref_arms, 'ARRAY'),      'plain',     'a string is not a reference');
is(render_switch('{% case reftype(ARRAY) %}a{% case reftype(HASH) %}h{% default %}p', ArrayObj->new),
   'a', 'reftype sees through blessing');
is(render_switch('{% case ref(ARRAY) %}a{% default %}p', ArrayObj->new), 'p', 'ref does not');
is(render_switch('{% case reftype %}r{% default %}p', ArrayObj->new), 'r', 'bare reftype');
is(render_switch('{% case isa(Animal) %}y{% default %}n', Dog->new),    'y', 'isa: a derived object');
is(render_switch('{% case isa(Animal) %}y{% default %}n', Animal->new), 'y', 'isa: the class itself');
is(render_switch('{% case isa(Dog) %}y{% default %}n', Animal->new),    'n', 'isa: not a parent');
is(render_switch('{% case isa(Animal) %}y{% default %}n', 'Animal'),    'n', 'isa: not a class-name string');
is(render_switch('{% case isa(HASH) %}y{% default %}n', {}),            'n', 'isa: not an unblessed reference');
is(render_switch(q{{% case isa("Animal") %}y{% default %}n}, Dog->new), 'y', 'isa("quoted")');

# ---- scoping, nesting, loops, includes, strict ---------------------------------------------------

is($s->render('{% switch t %}{% case 1 %}{% set x = "in" %}{% x %}{% end %}[{% x %}]',
              { t => 1, x => 'out' }), 'in[out]', 'a set in an arm ends with the arm');
is($s->render('{% switch t %}{% case 1 %}{% set x = "a" %}{% default %}{% x %}{% end %}',
              { t => 2, x => 'data' }), 'data', 'an arm that did not run binds nothing');
is($s->render('{% switch a %}{% case 1 %}{% switch b %}{% case 2 %}12{% default %}1?{% end %}'
            . '{% default %}?{% end %}', { a => 1, b => 2 }), '12', 'nested switches');
is($s->render('{% for i in l %}{% switch i %}{% case [1, 3] %}o{% default %}e{% end %}{% end %}',
              { l => [ 1 .. 4 ] }), 'oeoe', 'a switch in a loop');
is($s->render('{% switch t %}{% case 1 %}{% for i in l %}{% i %}{% end %}{% end %}',
              { t => 1, l => [ 1, 2 ] }), '12', 'a loop in an arm');
{
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    open my $fh, '>', "$dir/part.tmpl" or die $!;
    print $fh '{% switch u %}{% case "in" %}[{% t %}]{% end %}';
    close $fh;
    my $e = Template::Stencil->new(template_dir => $dir);
    is($e->render('{% switch t %}{% case 1 %}<{% include part %}>{% end %}',
                  { t => 1, u => 'in' }), '<[1]>', 'an include inside an arm, with its own switch');
}
{
    my $st = Template::Stencil->new(strict => 1);
    is($st->render('{% switch gone %}{% case undef %}U{% end %}', {}), 'U',
       'strict: a missing topic is not an error - a switch is a condition');
    is($st->render('{% switch t %}{% case == gone %}y{% default %}n{% end %}', { t => 1 }), 'n',
       'strict: a missing operand is not an error');
    eval { $st->render('{% switch t %}{% case 1 %}{% gone %}{% end %}', { t => 1 }) };
    like($@, qr/undef value for 'gone'/, 'strict: printing undef in an arm still is');
}

# ---- errors unwind cleanly ------------------------------------------------------------------------

eval { $s->render("{% switch t %}\n{% case 1 %}\n{% case \\&boom %}x{% end %}", { t => 2 }) };
like($@, qr/<string>:3: case predicate 'boom' died/, 'the error names the case\'s line');
is(render_switch($status_arms, 404), 'missing', 'and the next render is unaffected');

# ---- headline: nothing warned ----------------------------------------------------------------------

is_deeply(\@warnings, [], 'no warnings anywhere above') or diag @warnings;

done_testing;
