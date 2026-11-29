#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Template::Stencil;

# Switch::Declare's own test suite, ported arm for arm. {% switch %} is a
# port of that keyword, so its tests are the specification: each section
# below follows one of its t/ files, in its order, with the same values.
#
# Not portable, and why:
#   t/02-expression   a switch is not an expression in a template; the
#                     nearest thing (an arm's output landing inline) is
#                     covered in the 02 section below
#   t/06 (inline sub) a template cannot contain perl code; \&name predicates
#                     are registered filters (D2), so only that half ports
#   t/09-codegen      optree shape; the equivalent is t/11-bytecode-shape.t
#   t/11-dispatch     the O(1) dispatch-table lowering is not ported (it is
#                     an optimisation, listed as optional in the plan)
#   t/12-scope        a lexical pragma; keyword context is in t/17
#   t/21 (constants)  no `use constant` in a template; == path / eq path
#                     cover the use case and are ported below
#   t/22-bind         destructuring, excluded by request
#
# Whole file runs under `use warnings` with a zero-warning assertion at the
# end, exactly as Switch::Declare's undef and numeric-guard tests do.

my @warnings;
$SIG{__WARN__} = sub { push @warnings, $_[0] };

my ($seen, $pred_calls);
my $s = Template::Stencil->new(filters => {
    is_even => sub { $pred_calls++; $_[0] % 2 == 0 },
    is_big  => sub { $pred_calls++; $_[0] > 100 },
    spy     => sub { $seen = $_[0]; 1 },
    falsy   => sub { 0 },
});

# switch over $topic with the given arms; extra data as key => value
sub render_switch {
    my ($arms, $topic, %more) = @_;
    return $s->render("{% switch t %}$arms\{% end %}", { t => $topic, %more });
}

# ---- t/01-basic ------------------------------------------------------------

is(render_switch('{% case 200 %}ok{% default %}no', 200), 'ok',  'numeric match');
is(render_switch('{% case 200 %}ok{% default %}no', 500), 'no',  'numeric default');
is(render_switch('{% case "GET" %}g{% default %}?', 'GET'),  'g', 'string match');
is(render_switch('{% case "GET" %}g{% default %}?', 'POST'), '?', 'string default');
is(render_switch('{% case 0 %}num-zero{% default %}str', '0'), 'num-zero',
   'numeric == coerces string topic');
for my $pair ([1, 'a'], [2, 'b'], [3, 'c'], [9, 'z']) {
    my ($v, $want) = @$pair;
    is(render_switch('{% case 1 %}a{% case 2 %}b{% case 3 %}c{% default %}z', $v),
       $want, "multi-arm v=$v");
}
is(render_switch('{% case 1 %}x', 42), '', 'no match, no default renders nothing');

# ---- t/02-expression (what ports: an arm's output lands inline) ------------

is($s->render('[{% switch t %}{% case 404 %}missing{% case 200 %}ok'
            . '{% default %}other{% end %}]', { t => 404 }), '[missing]',
   'the matched arm renders in place');
is($s->render('1 + {% switch t %}{% case 2 %}40{% default %}0{% end %} + 1',
              { t => 2 }), '1 + 40 + 1', 'a switch inside surrounding text');

# ---- t/03-regex -------------------------------------------------------------

is(render_switch('{% case /\d/ %}has-digit{% default %}none', 'abc123'), 'has-digit', 'regex match');
is(render_switch('{% case /\d/ %}has-digit{% default %}none', 'abcdef'), 'none', 'regex no-match');
is(render_switch('{% case /^\d+$/ %}all-digits{% default %}no', '12345'), 'all-digits', 'anchored regex');
is(render_switch('{% case /^hello$/i %}ci{% default %}no', 'HELLO'), 'ci', 'case-insensitive flag');
is(render_switch('{% case /^hello$/ %}cs{% default %}no', 'Hello'), 'no', 'without flag is case-sensitive');
is(render_switch('{% case /a\/b/ %}slash{% default %}no', 'a/b'), 'slash', 'escaped slash in regex');

# ---- t/04-range ---------------------------------------------------------------

my @cases = (399 => 'out', 400 => 'in', 450 => 'in', 499 => 'in', 500 => 'out');
while (my ($v, $want) = splice @cases, 0, 2) {
    is(render_switch('{% case [400 .. 499] %}in{% default %}out', $v), $want, "numeric range v=$v");
}
is(render_switch('{% case [-10 .. 0] %}neg{% default %}no', -5),    'neg', 'negative range');
is(render_switch('{% case [1.0 .. 2.0] %}mid{% default %}no', 1.5), 'mid', 'float range');
is(render_switch('{% case [1..10] %}y{% default %}n', 5),           'y',   'no-space range');
is(render_switch('{% case ["a" .. "m"] %}early{% default %}late', 'c'), 'early', 'string range');

# ---- t/05-list ------------------------------------------------------------------

is(render_switch('{% case ["a", "b", "c"] %}in{% default %}out', 'b'), 'in',  'string in list');
is(render_switch('{% case ["a", "b", "c"] %}in{% default %}out', 'z'), 'out', 'string not in list');
is(render_switch('{% case [1, 3, 7, 9] %}odd{% default %}no', 7), 'odd', 'number in list');
is(render_switch('{% case [1, 3, 7, 9] %}odd{% default %}no', 4), 'no',  'number not in list');
is(render_switch('{% case [1] %}one{% default %}no', 1), 'one', 'single-element list');

# ---- t/06-predicate (the \&name half; inline subs are not portable) ---------------

is(render_switch('{% case \&is_even %}even{% default %}odd', 2), 'even', 'predicate true');
is(render_switch('{% case \&is_even %}even{% default %}odd', 3), 'odd',  'predicate false');
render_switch('{% case \&spy %}1{% default %}0', 'hello');
is($seen, 'hello', 'predicate receives the topic');
is(render_switch('{% case 1 %}one{% case \&is_big %}big{% default %}small', 150), 'big',
   'predicate arm in a chain');
is(render_switch('{% case \&falsy %}y{% default %}n', 1), 'n', 'a false predicate falls through');
is(render_switch('{% case 0 %}zero{% case [1 .. 5] %}low{% case \&is_even %}even{% default %}other', 8),
   'even', 'a predicate mixed with literal and range arms');

# ---- t/07-once --------------------------------------------------------------------

{
    package TopicFetchCounter;
    sub TIEHASH  { bless { h => $_[1], n => 0 }, $_[0] }
    sub FETCH    { $_[0]{n}++ if $_[1] eq 't'; $_[0]{h}{ $_[1] } }
    sub EXISTS   { exists $_[0]{h}{ $_[1] } }
    sub FIRSTKEY { my @k = sort keys %{ $_[0]{h} }; $k[0] }
    sub NEXTKEY  { undef }
}
{
    tie my %d, 'TopicFetchCounter', { t => 'c' };
    my $r = $s->render('{% switch t %}{% case "a" %}A{% case "b" %}B{% case "c" %}C'
                     . '{% case "d" %}D{% default %}Z{% end %}', \%d);
    is($r, 'C', 'matched the correct arm');
    is(tied(%d)->{n}, 1, 'topic evaluated exactly once');
}
{
    tie my %d, 'TopicFetchCounter', { t => 'c' };
    my $r = $s->render('{% switch t %}{% case "x" %}X{% case "y" %}Y{% end %}', \%d);
    is($r, '', 'no arm ran on no-match');
    is(tied(%d)->{n}, 1, 'evaluated once on no-match too');
}

# ---- t/08-nested -------------------------------------------------------------------

my $classify = '{% switch x %}{% case 1 %}{% switch y %}{% case "a" %}1a{% default %}1?'
             . '{% end %}{% case 2 %}two{% default %}n/a{% end %}';
is($s->render($classify, { x => 1, y => 'a' }), '1a',  'nested match');
is($s->render($classify, { x => 1, y => 'b' }), '1?',  'nested default');
is($s->render($classify, { x => 2, y => 'x' }), 'two', 'outer match');
is($s->render($classify, { x => 9, y => 'x' }), 'n/a', 'outer default');
is($s->render('{% switch a %}{% case 1 %}one{% default %}x{% end %}'
            . '{% switch b %}{% case 2 %}two{% default %}x{% end %}',
              { a => 1, b => 2 }), 'onetwo', 'two switches in one template');

# ---- t/13-scrutinee (the topic forms a template has) ---------------------------------

is(render_switch('{% case "b" %}2{% default %}0', 'b'), '2', 'a plain path topic');
is($s->render('{% switch 3 %}{% case 3 %}three{% default %}no{% end %}', {}), 'three',
   'a literal topic');
is($s->render('{% switch h.key %}{% case "val" %}hv{% default %}no{% end %}',
              { h => { key => 'val' } }), 'hv', 'a hash-element topic');
is($s->render('{% switch a[1] %}{% case 20 %}a20{% default %}no{% end %}',
              { a => [ 10, 20, 30 ] }), 'a20', 'an array-element topic');
is($s->render('{% for i in l %}{% switch i %}{% case 2 %}two{% default %}.{% end %}'
            . '{% end %}', { l => [ 1, 2, 3 ] }), '.two.', 'a loop variable topic');
is($s->render('{% set v = "s" %}{% switch v %}{% case "s" %}set{% default %}no{% end %}',
              {}), 'set', 'a set-binding topic');
is($s->render('{% switch a || b %}{% case 6 %}six{% default %}no{% end %}',
              { b => 6 }), 'six', 'an expression topic');
is($s->render('{% switch loop %}{% case undef %}U{% default %}D{% end %}', {}), 'U',
   'loop outside a loop is undef');
is(render_switch('{% default %}D', 'anything'), 'D', 'default-only');

# ---- t/14-recursion (re-entrancy: the same switch, many times and nested) -------------

{
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    open my $fh, '>', "$dir/inner.tmpl" or die $!;
    print $fh '{% switch n %}{% case 1 %}one{% case 2 %}two{% default %}many{% end %}';
    close $fh;
    my $e = Template::Stencil->new(template_dir => $dir);
    is($e->render('{% switch t %}{% case "go" %}[{% include inner %}]{% end %}',
                  { t => 'go', n => 2 }), '[two]',
       'a switch inside an include, inside a switch arm');
    is($e->render('{% for n in l %}{% include inner %}{% end %}', { l => [ 1, 2, 3 ] }),
       'onetwomany', 'the same switch, many times, in a loop');
}
is($s->render('{% for i in l %}{% switch i %}{% case [1, 3] %}{% for j in l %}'
            . '{% switch j %}{% case 2 %}!{% default %}.{% end %}{% end %}'
            . '{% default %}-{% end %}{% end %}', { l => [ 1, 2, 3 ] }),
   '.!.-.!.', 'switches nested through loops');

# ---- t/15-edge ---------------------------------------------------------------------------

is(render_switch('{% case -5 %}neg{% default %}no', -5),     'neg',  'negative literal');
is(render_switch('{% case +5 %}pos{% default %}no', 5),      'pos',  'explicit-plus literal');
is(render_switch('{% case 3.14 %}pi{% default %}no', 3.14),  'pi',   'float literal');
is(render_switch('{% case 1e3 %}k{% default %}no', 1000),    'k',    'exponent literal');
is(render_switch('{% case 0 %}zero{% default %}no', 0),      'zero', 'zero literal');
is(render_switch(q{{% case 'a\\b' %}bs{% default %}no}, 'a\\b'), 'bs', 'single-quoted backslash');
is(render_switch(q{{% case "it\\"s" %}q{% default %}no}, 'it"s'), 'q', 'escaped quote in a literal');
is(render_switch('{% case "" %}empty{% default %}no', ''),   'empty', 'empty string literal');
is(render_switch('{% case /\d{2,4}/ %}q{% default %}no', 'ab12cd'), 'q', 'regex quantifier {2,4}');
is(render_switch('{% case /a/i %}i{% default %}no', 'A'),      'i',  'flag i');
is(render_switch('{% case /^b$/m %}m{% default %}no', "a\nb"), 'm',  'flag m');
is(render_switch('{% case /a.b/s %}s{% default %}no', "a\nb"), 's',  'flag s');
is(render_switch('{% case / a b c /x %}x{% default %}no', 'abc'), 'x', 'flag x');
is(render_switch('{% case /^abc$/im %}im{% default %}no', 'ABC'), 'im', 'combined flags im');
is(render_switch('{% case [5 .. 5] %}pt{% default %}no', 5),  'pt',  'single-point range');
is(render_switch('{% case [10 .. 1] %}in{% default %}out', 5), 'out', 'reversed range never matches');
is(render_switch('{% case [-5 .. -1] %}in{% default %}out', -3), 'in', 'negative range');
is(render_switch('{% case [1, 2, 3,] %}in{% default %}out', 3), 'in', 'trailing comma in list');
is(render_switch('{% case [1] %}one{% default %}no', 9), 'no', 'single-element list miss');
is(render_switch('{% case [1, "two", 3] %}in{% default %}out', 'two'), 'in', 'mixed-type list membership');

# ---- t/16-undef ----------------------------------------------------------------------------

is(render_switch('{% case undef %}UNDEF{% case 1 %}one{% default %}D', undef), 'UNDEF',
   'case undef matches an undef topic');
is(render_switch('{% case undef %}UNDEF{% case 0 %}zero{% default %}D', 0), 'zero',
   'case undef is skipped when the topic is defined (even 0)');
is(render_switch('{% case undef %}UNDEF{% case "" %}empty{% default %}D', ''), 'empty',
   'case undef is skipped for the empty string');
is(render_switch('{% case 0 %}zero{% case "" %}empty{% case /^$/ %}blank{% default %}DEF', undef),
   'DEF', 'undef matches no value pattern and falls to default');
is(render_switch('{% case 42 %}n{% default %}D', undef),        'D', 'number pattern: no undef match');
is(render_switch('{% case "x" %}s{% default %}D', undef),       'D', 'string pattern: no undef match');
is(render_switch('{% case /foo/ %}r{% default %}D', undef),     'D', 'regex pattern: no undef match');
is(render_switch('{% case [1 .. 9] %}g{% default %}D', undef),  'D', 'range pattern: no undef match');
is(render_switch('{% case [1, 2, 3] %}l{% default %}D', undef), 'D', 'list pattern: no undef match');
{
    $pred_calls = 0;
    is(render_switch('{% case \&is_even %}pred{% default %}D', undef), 'D',
       'predicate pattern: no undef match');
    is($pred_calls, 0, 'a predicate is not even called for an undef topic');
}
is(render_switch('{% case "a" %}1{% case "b" %}2{% case "c" %}3{% case "d" %}4{% default %}D', undef),
   'D', 'many string arms: an undef topic falls to default');
is(render_switch('{% case "a" %}1{% case "b" %}2{% case "c" %}3{% case "d" %}4'
    . '{% case undef %}NULL{% default %}D', undef), 'NULL',
   'case undef works alongside many string arms');
is(render_switch('{% case undef %}U{% case 5 %}five{% default %}D', 5), 'five',
   'a defined topic is unaffected by a case undef');
{
    tie my %d, 'TopicFetchCounter', { t => undef };
    is($s->render('{% switch t %}{% case undef %}U{% case 1 %}one{% default %}D{% end %}',
                  \%d), 'U', 'an undef-yielding topic matches case undef');
    is(tied(%d)->{n}, 1, 'undef topic evaluated exactly once');
}

# ---- t/17-ref ------------------------------------------------------------------------------

{
    package Widget;      sub new { bless {}, shift }
    package Widget::Sub; our @ISA = ('Widget'); sub new { bless {}, shift }
}
my $ref_arms = '{% case ref(ARRAY) %}array{% case ref(HASH) %}hash{% case ref(CODE) %}code'
         . '{% case ref(SCALAR) %}scalar{% case ref(Regexp) %}regex{% case ref %}other-ref'
         . '{% default %}plain';
is(render_switch($ref_arms, [1, 2, 3]),   'array',  'ref(ARRAY)');
is(render_switch($ref_arms, { a => 1 }),  'hash',   'ref(HASH)');
is(render_switch($ref_arms, sub { 1 }),   'code',   'ref(CODE)');
is(render_switch($ref_arms, \my $scalar), 'scalar', 'ref(SCALAR)');
is(render_switch($ref_arms, qr/x/),       'regex',  'ref(Regexp)');
is(render_switch($ref_arms, 'hello'),     'plain',  'non-ref falls to default');
is(render_switch($ref_arms, 0),           'plain',  'number is not a ref');
is(render_switch('{% case ref(ARRAY) %}a{% case ref %}R{% default %}p', \*STDOUT), 'R',
   'bare ref matches a non-listed reference type (GLOB)');
is(render_switch('{% case ref(ARRAY) %}A{% case ref %}R{% default %}p', [1]), 'A',
   'specific ref(ARRAY) is chosen before bare ref');
is(render_switch('{% case ref(Widget) %}w{% default %}?', Widget->new), 'w',
   'ref(Class) matches an object of exactly that class');
is(render_switch('{% case ref(Widget) %}w{% case ref %}sub{% default %}?', Widget::Sub->new), 'sub',
   'ref(Class) is exact: a subclass is not the parent class');
is(render_switch('{% case ref(ARRAY) %}a{% case ref %}r{% default %}D', undef), 'D',
   'undef topic -> default for ref patterns');
is(render_switch(q{{% case ref("ARRAY") %}a{% default %}no}, [1]), 'a', 'quoted type name');

# ---- t/18-reftype ---------------------------------------------------------------------------

is(render_switch('{% case reftype(ARRAY) %}a{% default %}no', [1, 2]),    'a', 'reftype(ARRAY), unblessed');
is(render_switch('{% case reftype(HASH) %}h{% default %}no', { a => 1 }), 'h', 'reftype(HASH), unblessed');
is(render_switch('{% case reftype(CODE) %}c{% default %}no', sub { }),    'c', 'reftype(CODE), unblessed');
{
    my $arr_obj  = bless [ 1, 2, 3 ], 'My::ArrayObj';
    my $hash_obj = bless { x => 1 },  'My::HashObj';
    is(render_switch('{% case ref(ARRAY) %}a{% default %}D', $arr_obj), 'D',
       'ref(ARRAY) does not match a blessed arrayref');
    is(render_switch('{% case reftype(ARRAY) %}a{% default %}D', $arr_obj), 'a',
       'reftype(ARRAY) matches a blessed arrayref');
    is(render_switch('{% case reftype(HASH) %}h{% default %}D', $hash_obj), 'h',
       'reftype(HASH) matches a blessed hashref');
    is(render_switch('{% case reftype(ARRAY) %}a{% default %}D', $hash_obj), 'D',
       'reftype(ARRAY) does not match a blessed hashref');
}
is(render_switch('{% case reftype %}ref{% default %}no', [1]),  'ref', 'bare reftype matches a ref');
is(render_switch('{% case reftype %}ref{% default %}no', 'x'),  'no',  'bare reftype: non-ref -> default');
is(render_switch('{% case reftype(ARRAY) %}a{% default %}D', 42), 'D', 'number -> default');
is(render_switch('{% case reftype(HASH) %}h{% case reftype %}r{% default %}D', undef), 'D',
   'undef topic -> default for reftype patterns');

# ---- t/19-isa ---------------------------------------------------------------------------------

{
    package Animal; sub new { bless {}, shift }
    package Cat;    our @ISA = ('Animal'); sub new { bless {}, shift }
    package Dog;    our @ISA = ('Animal'); sub new { bless {}, shift }
}
my $cat = Cat->new;
is(render_switch('{% case isa(Cat) %}cat{% default %}no', $cat),       'cat',    'isa matches the object\'s own class');
is(render_switch('{% case isa(Animal) %}animal{% default %}no', $cat), 'animal', 'isa matches a parent class');
is(render_switch('{% case isa(Dog) %}dog{% default %}no', $cat),       'no',     'isa does not match an unrelated class');
is(render_switch('{% case isa(Cat) %}cat{% case isa(Animal) %}animal{% default %}no', $cat), 'cat',
   'first matching isa arm wins');
my $describe = '{% case isa(Cat) %}meow{% case isa(Dog) %}woof{% default %}???';
is(render_switch($describe, Cat->new), 'meow', 'isa dispatch: cat');
is(render_switch($describe, Dog->new), 'woof', 'isa dispatch: dog');
is(render_switch('{% case isa(Animal) %}a{% default %}no', 'Animal'), 'no',
   'a plain class-name string is not an object -> no match');
is(render_switch('{% case isa(Animal) %}a{% default %}no', [1, 2]), 'no', 'an unblessed ref -> no match');
is(render_switch('{% case isa(Animal) %}a{% default %}no', 42),     'no', 'a number -> no match');
is(render_switch('{% case isa(Animal) %}a{% default %}no', undef),  'no', 'undef -> no match, no die');
is(render_switch(q{{% case isa("Animal") %}a{% default %}no}, $cat), 'a', 'quoted class name');

# ---- t/20-numeric-guard -------------------------------------------------------------------------

is(render_switch('{% case 1 %}one{% default %}D', 'one'), 'D',
   'non-numeric string does not match a numeric case (no warning)');
is(render_switch('{% case 0 %}zero{% default %}D', 'one'), 'D',
   'non-numeric string does not mis-match case 0');
is(render_switch('{% case 1 %}one{% default %}D', 1),     'one',    'integer matches');
is(render_switch('{% case 0 %}zero{% default %}D', 0),    'zero',   'zero matches');
is(render_switch('{% case 3.5 %}pi-ish{% default %}D', 3.5), 'pi-ish', 'float matches');
is(render_switch('{% case 1 %}one{% default %}D', '1'),   'one',    "numeric string '1' matches case 1");
is(render_switch('{% case 42 %}n{% default %}D', ' 42 '), 'n', 'whitespace-padded numeric string matches');
is(render_switch('{% case [1 .. 9] %}g{% default %}D', 'x'),   'D', 'range: non-numeric -> default');
is(render_switch('{% case [1, 2, 3] %}l{% default %}D', 'x'),  'D', 'numeric list: non-numeric -> default');
is(render_switch('{% case [1 .. 9] %}g{% default %}D', 5),     'g', 'range still matches a number');
is(render_switch('{% case [1, 2, 3] %}l{% default %}D', 2),    'l', 'numeric list still matches a number');
is(render_switch('{% case [1, "two", 3] %}in{% default %}out', 'two'), 'in',
   'mixed list: the string element matches without warning');
{
    tie my %d, 'TopicFetchCounter', { t => 'not a number' };
    is($s->render('{% switch t %}{% case 1 %}a{% case 2 %}b{% case [3 .. 4] %}cd'
                . '{% default %}D{% end %}', \%d), 'D',
       'multi-arm numeric switch: non-numeric topic -> default');
    is(tied(%d)->{n}, 1, 'topic evaluated exactly once across numeric arms');
}

# ---- t/21-const-var (the == / eq / =~ half) --------------------------------------------------------

is(render_switch('{% case == n %}h{% default %}D', 5,   n => 5),   'h', '== path matches numerically');
is(render_switch('{% case == n %}h{% default %}D', 6,   n => 5),   'D', '== path misses');
is(render_switch('{% case eq s %}h{% default %}D', 'x', s => 'x'), 'h', 'eq path matches stringwise');
is(render_switch('{% case eq s %}h{% default %}D', 'y', s => 'x'), 'D', 'eq path misses');
is(render_switch('{% case == five %}h{% default %}D', '5', five => 5), 'h', "==: '5' == 5");
is(render_switch('{% case eq five %}h{% default %}D', 5, five => '5'), 'h', "eq: 5 eq '5'");
is(render_switch('{% case =~ digits %}h{% default %}D', '123', digits => qr/^\d+$/), 'h', '=~ qr// matches');
is(render_switch('{% case =~ digits %}h{% default %}D', '12a', digits => qr/^\d+$/), 'D', '=~ qr// misses');
is(render_switch('{% case =~ ci %}h{% default %}D', 'xFOOy', ci => qr/foo/i), 'h', '=~ honours qr// flags');
is(render_switch('{% case =~ sub %}h{% default %}D', 'hello', sub => 'ell'), 'h',
   '=~ a string operand is a pattern');
is(render_switch('{% case =~ digits %}x{% default %}D', undef, digits => qr/^\d+$/), 'D',
   '=~ undef topic -> default');
is(render_switch('{% case =~ upat %}x{% default %}D', 'x'), 'D', '=~ undef pattern -> no match');
is(render_switch('{% case =~ eacute %}h{% default %}D', "caf\x{e9}", eacute => qr/\x{e9}/), 'h',
   '=~ matches a utf8 topic');
is(render_switch('{% case == n %}n{% case =~ digits %}rx{% default %}D', '42',
      n => 5, digits => qr/^\d+$/), 'rx', '=~ coexists with == and eq arms');
is(render_switch('{% case == n %}x{% case eq s %}y{% default %}D', undef, n => 5, s => 'x'), 'D',
   'undef topic matches neither == nor eq path');
is(render_switch('{% case == uv %}x{% default %}D', 5, uv => undef),   'D', 'undef == path does not match');
is(render_switch('{% case eq uv %}x{% default %}D', 'a', uv => undef), 'D', 'undef eq path does not match');
is(render_switch('{% case == word %}x{% default %}D', 5, word => 'hello'), 'D',
   '== a path that is not a number misses');
is(render_switch('{% case == n %}x{% case undef %}NULL{% default %}D', undef, n => 5), 'NULL',
   'case undef still catches an undef topic');

# ---- the headline: nothing warned ---------------------------------------------------------------------

is_deeply(\@warnings, [], 'the ported suite produced no warnings')
    or diag("unexpected warnings:\n", @warnings);

done_testing;
