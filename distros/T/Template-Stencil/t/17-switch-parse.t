#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Template::Stencil;

# {% switch %} / {% case %} / {% default %}: how they compile. What the
# compiler emits, what each case pattern decodes to, and every diagnostic.
# (Evaluating a case at render time is tested separately.)

sub inspect { Template::Stencil::_inspect($_[0]) }
sub ops     { inspect($_[0])->{ops} }
sub cases   { [ grep { $_->{op} eq 'SOP_CASE' } @{ ops($_[0]) } ] }
sub one_case {
    my $c = cases("{% switch t %}{% case $_[0] %}x{% end %}");
    return $c->[0];
}
sub err_like {
    my ($src, $re, $name) = @_;
    eval { inspect($src) };
    like($@, $re, $name);
}

# ---- lowering --------------------------------------------------------------

{
    my $src = "{% switch status %}\n"
            . "{% case 200 %}A{% case \"GET\" %}B{% case /^x/ %}C"
            . "{% default %}D{% end %}";
    my $info = inspect($src);
    my @ops  = @{ $info->{ops} };
    is(join(' ', map { $_->{op} } @ops),
       join(' ', qw(SOP_PUSH_PATH
                    SOP_CASE SOP_LITERAL_SHORT SOP_JUMP
                    SOP_CASE SOP_LITERAL_SHORT SOP_JUMP
                    SOP_CASE SOP_LITERAL_SHORT SOP_JUMP
                    SOP_LITERAL_SHORT
                    SOP_POP SOP_END)),
       'topic once, one SOP_CASE per case arm, one POP at the end');
    my %op_at    = map { $_->{at} => $_ } @ops;
    my @case_ops = grep { $_->{op} eq 'SOP_CASE' } @ops;
    my ($pop)    = grep { $_->{op} eq 'SOP_POP' } @ops;
    is($op_at{ $case_ops[0]{target} }{at}, $case_ops[1]{at}, 'case 1 misses to case 2');
    is($op_at{ $case_ops[1]{target} }{at}, $case_ops[2]{at}, 'case 2 misses to case 3');
    is($op_at{ $case_ops[2]{target} }{bytes}, 'D', 'last case misses to the default body');
    is_deeply([ map { $_->{target} } grep { $_->{op} eq 'SOP_JUMP' } @ops ],
              [ ($pop->{at}) x 3 ], 'every arm ends by jumping to the POP');
    is($info->{max_stack}, 1, 'the topic is the one stack slot');
    is($info->{n_cases}, 3, 'three case descriptors');
    ok(!grep({ $_->{op} eq 'SOP_LITERAL_SHORT' && $_->{bytes} =~ /^\s+$/ } @ops),
       'the newline after {% switch %} is not rendered');
}

{
    my @ops = @{ ops('{% switch t %}{% case 1 %}A{% end %}') };
    my ($case_op) = grep { $_->{op} eq 'SOP_CASE' } @ops;
    my ($pop)     = grep { $_->{op} eq 'SOP_POP' } @ops;
    is($case_op->{target}, $pop->{at}, 'no default: the last miss goes to the POP');
}

{
    my @ops = @{ ops('{% switch t %}{% default %}D{% end %}') };
    is(join(' ', map { $_->{op} } @ops),
       'SOP_PUSH_PATH SOP_LITERAL_SHORT SOP_POP SOP_END',
       'a default-only switch');
}

is(inspect('{% switch a || b %}{% case 1 %}x{% end %}')->{max_stack}, 1,
   'the topic may be any expression');
is(inspect('{% switch a %}{% case 1 %}{% if b == c %}x{% end %}{% end %}')
       ->{max_stack}, 3, 'an arm\'s own stack use sits above the topic');
is(inspect('{% switch a %}{% case 1 %}{% switch b %}{% case 2 %}x{% end %}'
           . '{% end %}')->{max_stack}, 2, 'nested switches: one slot each');

# ---- value literals: typed by spelling --------------------------------------

my %number_literals = (
    '200'   => [ 200,    200 ],
    '-5'    => [ -5,     -5 ],
    '+5'    => [ 5,      5 ],
    '0'     => [ 0,      0 ],
    '007'   => [ 7,      7 ],          # decimal, as Switch::Declare reads it
    '3.14'  => [ 3.14,   undef ],
    '.5'    => [ 0.5,    undef ],
    '-.5'   => [ -0.5,   undef ],
    '1e3'   => [ 1000,   undef ],
    '2.5E-3'=> [ 0.0025, undef ],
    '9007199254740993'     => [ 9007199254740993,     '9007199254740993' ],
    '18446744073709551615' => [ 18446744073709551615, '18446744073709551615' ],
    '-9223372036854775808' => [ -9223372036854775808, '-9223372036854775808' ],
    '99999999999999999999' => [ 99999999999999999999, undef ],   # too big: NV only
);
for my $lit (sort keys %number_literals) {
    my ($nv, $int) = @{ $number_literals{$lit} };
    my $c = one_case($lit);
    is($c->{kind}, 'value', "$lit: a value case");
    ok($c->{values}[0]{num} == $nv, "$lit: numeric value is perl's");
    is($c->{values}[0]{int}, $int, "$lit: exact integer " . ($int // 'none'));
}

is_deeply(one_case('"GET"')->{values},  [ { str => 'GET' } ], 'double-quoted string');
is_deeply(one_case("'GET'")->{values},  [ { str => 'GET' } ], 'single-quoted string');
is_deeply(one_case('""')->{values},     [ { str => '' } ],    'empty string');
is_deeply(one_case(q{'it\\'s'})->{values}, [ { str => "it's" } ], 'escaped quote');
is_deeply(one_case(q{"a\\tb"})->{values},  [ { str => 'a\\tb' } ],
          'Stencil string rules: \t is not an escape (D6)');
is_deeply(one_case('"200"')->{values},  [ { str => '200' } ], 'quoted digits are a string');

# ---- ranges and lists ---------------------------------------------------------

{
    my $c = one_case('[400 .. 499]');
    is($c->{kind}, 'range', 'range');
    is_deeply([ map { $_->{int} } @{ $c->{values} } ], [ 400, 499 ], 'range bounds');
    is_deeply([ map { $_->{int} } @{ one_case('[1..10]')->{values} } ], [ 1, 10 ],
              'no-space range: [1..10] is 1 .. 10, not 1. .10');
    is_deeply(one_case('["a" .. "m"]')->{values}, [ { str => 'a' }, { str => 'm' } ],
              'string range');
    my $mixed = one_case('[1 .. "z"]')->{values};
    ok(exists $mixed->[0]{num} && exists $mixed->[1]{str},
       'each bound is typed by its own spelling');
    ok(one_case('[1.5..2.5]')->{values}[1]{num} == 2.5, 'decimal bounds with ..');
}
{
    my $c = one_case('[1, "two", 3,]');
    is($c->{kind}, 'list', 'list');
    is(scalar @{ $c->{values} }, 3, 'trailing comma is allowed');
    ok(exists $c->{values}[1]{str} && exists $c->{values}[2]{num},
       'each element is typed by its own spelling');
    is(scalar @{ one_case('[ 7 ]')->{values} }, 1, 'single-element list');
}

# ---- regex ---------------------------------------------------------------------

{
    my $c = one_case('/^\d+$/i');
    is($c->{kind}, 'regex', 'regex');
    is($c->{pattern}, '^\d+$', 'pattern source kept');
    is($c->{flags}, 'i', 'flags');
    is($c->{anchored}, 1, 'compiled: anchored');
    cmp_ok($c->{states}, '>', 1, 'compiled: has states');
    is(one_case('/abc/xsmi')->{flags}, 'imsx', 'all four flags');
    is(one_case('/a\/b/')->{pattern}, 'a\/b', '\/ is a slash in the pattern');
    is(one_case('/a%}b/')->{pattern}, 'a%}b', '%} inside a regex is pattern text');
    is(one_case('//')->{pattern}, '', 'empty pattern');
}
{
    my $c = cases("{% switch t %}{% case /a\n  b # c\n/x %}x{% end %}")->[0];
    is($c->{pattern}, "a\n  b # c\n", 'a /x pattern may span lines');
    err_like("{% switch t %}{% case /a\nb/x %}x{% end %}{% end %}",
             qr/<string>:2:\d+: 'end' with no open block/,
             '... and line numbers carry on after it');
}

# ---- path operands ------------------------------------------------------------

is_deeply([ @{ one_case('== limit') }{qw(kind path)} ], [ 'path_num', 'limit' ], '== path');
is_deeply([ @{ one_case('eq page.name') }{qw(kind path)} ], [ 'path_str', 'page.name' ], 'eq path');
is_deeply([ @{ one_case('=~ rules[0].slug') }{qw(kind path)} ],
          [ 'path_rx', 'rules[0].slug' ], '=~ path');
is_deeply([ @{ one_case('==loop.index') }{qw(kind path)} ], [ 'path_num', 'loop.index' ],
          '== without a space');

# ---- keywords -------------------------------------------------------------------

is(one_case('undef')->{kind}, 'undef', 'undef');
is(one_case('ref')->{kind}, 'ref', 'bare ref');
ok(!exists one_case('ref')->{type}, 'bare ref has no type');
is(one_case('ref(ARRAY)')->{type}, 'ARRAY', 'ref(ARRAY)');
is(one_case('ref( My::Class )')->{type}, 'My::Class', 'ref(Pkg::Name), spaced');
is(one_case(q{ref("Regexp")})->{type}, 'Regexp', 'ref("quoted")');
is_deeply([ @{ one_case('reftype(HASH)') }{qw(kind type)} ], [ 'reftype', 'HASH' ], 'reftype(HASH)');
is(one_case('reftype')->{kind}, 'reftype', 'bare reftype');
is_deeply([ @{ one_case('isa(My::Plan)') }{qw(kind type)} ], [ 'isa', 'My::Plan' ], 'isa(Class)');

# ---- predicates: registered user filters -----------------------------------------

is_deeply([ @{ one_case('\&is_weekend') }{qw(kind filter)} ], [ 'pred', 'is_weekend' ],
          '\&name');
{
    my $s = Template::Stencil->new(filters => { even => sub { $_[0] % 2 == 0 } });
    eval { $s->render('{% switch n %}{% case \&odd %}x{% end %}', { n => 1 }) };
    like($@, qr/unknown filter 'odd' \(registered: even\)/,
         'an unregistered predicate is refused like an unknown filter');
    eval { $s->render('{% switch n %}{% case \&even %}x{% end %}', { n => 1 }) };
    unlike($@, qr/unknown filter/, 'a registered predicate compiles');
}

# ---- the preamble: whitespace only, and it is dropped ------------------------

{
    my @ops = @{ ops("{% switch t %}\n   \t\n{%# a note %}\n{% case 1 %}x{% end %}") };
    is($ops[1]{op}, 'SOP_CASE', 'whitespace and comments before the first arm vanish');
}
err_like("ab\n{% switch t %} text {% case 1 %}x{% end %}",
         qr/<string>:2:1: only whitespace may come between 'switch' and its first 'case'/,
         'text before the first case is refused, at the switch');
err_like('{% switch t %}{%%}{% case 1 %}x{% end %}',
         qr/only whitespace may come between/, 'so is an escaped {%');
err_like('{% switch t %}{% x %}{% case 1 %}{% end %}',
         qr/<string>:1:15: expected 'case' or 'default' after 'switch'/,
         'a tag before the first case is refused');
err_like('{% switch t %}{% if a %}{% end %}{% end %}',
         qr/expected 'case' or 'default' after 'switch'/, 'so is a block');

# ---- arms are scopes ------------------------------------------------------------------

{
    my @ops = @{ ops('{% switch t %}{% case 1 %}{% set a = 1 %}{% set b = 2 %}'
                   . '{% case 2 %}{% set c = 3 %}{% default %}{% set d = 4 %}{% end %}') };
    my @pb  = map { $_->{count} } grep { $_->{op} eq 'SOP_POP_BINDS' } @ops;
    is_deeply(\@pb, [ 2, 1, 1 ], 'each arm pops only its own set binds');
    my @seq = map { $_->{op} } @ops;
    my ($i) = grep { $seq[$_] eq 'SOP_POP_BINDS' } 0 .. $#seq;
    is($seq[$i + 1], 'SOP_JUMP', 'binds are popped before leaving the arm');
}
is(inspect('{% for i in l %}{% switch i %}{% case 1 %}{% for j in i %}x{% end %}'
         . '{% end %}{% end %}')->{max_frames}, 2, 'loops and switches nest');
is_deeply(inspect('{% switch t %}{% case 1 %}{% include part %}{% end %}')->{includes},
          [ 'part' ], 'an include inside an arm');

# ---- keyword context: case/default are only keywords inside a switch ------------

{
    my $s = Template::Stencil->new;
    is($s->render('[{% case %}|{% default %}|{% case.x %}]',
                  { case => 'C', default => 'D' }),
       '[C|D|]', 'outside a switch, case and default are data names as before');
    is($s->render('{% set case = "x" %}{% case %}', {}), 'x',
       '... and can be set');
    is($s->render('{% default | upper %}', { default => 'd' }), 'D',
       '... and filtered');
}
err_like('{% switch %}', qr/expected an expression/, 'switch is reserved: it needs a topic');
err_like('{% set switch = 1 %}', qr/expected a variable name/, 'switch cannot be set');
err_like('{% for switch in l %}{% end %}', qr/expected a loop variable/,
         'nor be a loop variable');

# ---- diagnostics ------------------------------------------------------------------------

err_like('{% switch t %}{% end %}', qr/<string>:1:1: empty switch body/, 'empty switch');
err_like("{% switch t %}\n\n{% end %}", qr/<string>:1:1: empty switch body/,
         'whitespace-only switch is empty');
err_like('{% switch t %}{% case 1 %}', qr/<string>:1:1: unclosed 'switch' block/,
         'unclosed switch names the opener');
err_like('{% switch t %}{% default %}a{% default %}b{% end %}',
         qr/<string>:1:29: multiple 'default' in one switch/, 'two defaults');
err_like('{% switch t %}{% default %}a{% case 1 %}b{% end %}',
         qr/<string>:1:29: 'case' after 'default' is not allowed/, 'case after default');
err_like('{% switch t %}{% case 1 %}a{% else %}b{% end %}',
         qr/'else' inside 'switch' block \(use 'default'\)/, 'else in a switch');
err_like('{% switch t %}{% case 1 %}a{% elsif x %}b{% end %}',
         qr/'elsif' inside 'switch' block/, 'elsif in a switch');
err_like('{% switch t %}{% case 1 %}{% if a %}{% case 2 %}{% end %}{% end %}',
         qr/<string>:1:37: 'case' inside 'if' block/,
         'a case inside a nested block names that block');
err_like('{% switch t %}{% case 1 %}{% for i in l %}{% default %}{% end %}{% end %}',
         qr/'default' inside 'for' block/, 'so does a default');
err_like(('{% if a %}' x 63) . '{% switch t %}{% case 1 %}{% switch u %}',
         qr/nested deeper than 64/, 'a switch counts toward the depth cap');

my @pattern_errors = (
    # [ pattern, error, column of the error in "{% switch t %}{% case PATTERN %}" ]
    [ '',             qr/expected a case pattern/,                         24 ],
    [ 'status',       qr/unexpected 'status' in case pattern \(to compare with data, use == status or eq status\)/, 23 ],
    [ 'sub { 1 }',    qr/cannot contain Perl code; register a filter and use \\&name/, 23 ],
    [ '1 2',          qr/expected '%\}'/,                                  25 ],
    [ '200abc',       qr/expected '%\}'/,                                  26 ],
    [ '"open',        qr/unterminated string literal/,                     23 ],
    [ '/abc',         qr/unterminated regex in case pattern/,              23 ],
    [ '/abc/g',       qr/unsupported regex flag 'g' \(only i, m, s and x\)/, 28 ],
    [ '/(a)\1/',      qr/regex: backreferences are not supported/,          27 ],
    [ '/a(?=b)/',     qr/regex: lookahead/,                                 25 ],
    [ '/a{256}/',     qr/regex: a \{n,m\} count is above 255/,              25 ],
    [ '/(a{100}){100}/', qr/regex: regex is too complex/,                   24 ],
    [ '[]',           qr/empty list in case pattern/,                       24 ],
    [ '[1 . 2]',      qr/expected '\.\.' in range case pattern/,            26 ],
    [ '[1 .. 2',      qr/expected '\]' to close the range/,                 31 ],
    [ '[1 2]',        qr/expected ',' or '\]' in case list/,                26 ],
    [ '[1,,2]',       qr/expected a number or a quoted string/,             26 ],
    [ '[a]',          qr/expected a number or a quoted string/,             24 ],
    [ '== 5',         qr/expected a data path after '=='/,                  26 ],
    [ '== "x"',       qr/expected a data path after '=='/,                  26 ],
    [ 'eq',           qr/expected a data path after 'eq'/,                  26 ],
    [ '=~ /x/',       qr/expected a data path after '=~'/,                  26 ],
    [ '= x',          qr/expected '==' or '=~' in case pattern/,            23 ],
    [ '\upper',       qr/expected '&' after '\\' in case predicate/,        24 ],
    [ '\&',           qr/expected a filter name after '\\&'/,               25 ],
    [ '\&upper',      qr/'upper' is a built-in filter; a case predicate must be a registered filter/, 25 ],
    [ 'isa',          qr/'isa' needs a class: isa\(My::Class\)/,            27 ],
    [ 'isa()',        qr/expected a name inside 'isa\(\.\.\.\)'/,           27 ],
    [ 'ref(ARRAY',    qr/expected '\)' after the name in 'ref\(\.\.\.\)'/,  33 ],
    [ 'ref("")',      qr/empty name in 'ref\(\.\.\.\)'/,                    29 ],
    [ 'ref(A::)',     qr/expected '\)' after the name/,                     28 ],
);
for my $e (@pattern_errors) {
    my ($pat, $re, $col) = @$e;
    eval { inspect("{% switch t %}{% case $pat %}x{% end %}") };
    like($@, $re, "case $pat: message");
    like($@, qr/<string>:1:$col: /, "case $pat: column $col");
}

err_like("{% switch t %}\n{% case /ab\n  (a)\\1/x %}x{% end %}",
         qr/<string>:3:6: regex: backreferences/,
         'a regex error inside a multi-line pattern points at its own line');

# ---- UTF-8 templates ------------------------------------------------------------------------

{
    my $src = "{% switch t %}{% case \"caf\x{e9}\" %}x{% case /\x{263A}+/ %}y{% end %}";
    utf8::upgrade($src);
    my @c = @{ cases($src) };
    is($c[0]{values}[0]{str}, "caf\x{e9}", 'a UTF-8 case string decodes to characters');
    is($c[1]{pattern}, "\x{263A}+", 'a UTF-8 regex keeps its characters');
    is($c[1]{states}, 3, '... compiled per character: CHAR, SPLIT, MATCH');
}

# ---- and what compiles, renders (evaluation itself: t/26-switch.t) ---------------

is(Template::Stencil->new->render('{% switch t %}{% case 1 %}one{% default %}other{% end %}',
                                  { t => 1 }), 'one', 'a compiled switch renders');

done_testing;
