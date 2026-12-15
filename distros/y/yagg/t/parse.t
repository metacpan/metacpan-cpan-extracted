#!/usr/bin/perl

# Bison and yacc syntax that yagg's grammar parser accepts. Found by generating Bison grammars from Bison's own grammar
# and comparing what bison and yagg accept.

use strict;
use warnings;

use Test::More;
use yagg::Grammar;

# [ name, grammar, expected warnings (regex), check ]
my @accepted = (
  ['%token-table is not lexed as %token', "%token-table\n%%\na : 'x' ;\n", qr/"%token-table" is not supported/],
  ['%expect-rr is not lexed as %expect', "%expect-rr 0\n%%\na : 'x' ;\n", qr/"%expect-rr" is not supported/],
  [
    'a mid-rule action in the first rule leaves it the start symbol',
    "%%\na : { } b ;\nb : 'x' ;\n",
    undef,
    sub { is($_[0]{RULES}[0][1][0], 'a', 'start symbol') }
  ],
  [
    'mid-rule action nonterminals are C++ identifiers', "%%\na : 'x' { } 'y' ;\n", undef,
    sub
    {
      ok(!grep(/\W/, grep { $_ ne '$start' } keys %{$_[0]{NTERM}}), 'nonterminal names');
    }
  ],
  [
    "a nonterminal's rules split into groups", "%%\na : b ;\nb : 'x' ;\na : 'y' ;\n", undef,
    sub
    {
      is(scalar(grep { $_->[0] eq 'a' } @{$_[0]{RULES}}), 2, 'rules for a');
    }
  ],
  [
    '%type on a token',
    "%union { int i; }\n%token NUM\n%type <i> NUM e\n%%\ne : NUM ;\n",
    undef, sub { ok(exists $_[0]{TERM}{NUM}, 'NUM is a terminal') }
  ],
  ['%type without a tag', "%type e\n%%\ne : 'x' ;\n"],
  ['a character literal in %token', "%token 'x' 'y'\n%%\ne : 'x' 'y' ;\n"],
  ['a character literal with an alias in %token', "%token '+' \"plus\"\n%%\ne : 'x' \"plus\" 'x' ;\n"],
  [
    'token numbers in precedence declarations',
    "%left PLUS 43\n%%\ne : 'x' ;\n",
    qr/numeric token codes are not supported/
  ],
  ['%defines with a file name', "%defines \"x.h\"\n%%\na : 'x' ;\n", qr/"%defines" is not supported/],
  ['%output with a file name', "%output \"x.c\"\n%%\na : 'x' ;\n", qr/"%output" is not supported/],
  [
    '%name-prefix and %file-prefix without =',
    "%name-prefix \"zz\"\n%file-prefix \"f\"\n%%\na : 'x' ;\n",
    qr/"%name-prefix" is not supported/
  ],
  [
    '%parse-param and %lex-param with code',
    "%parse-param {int *x} {int y}\n%lex-param {int z}\n%%\na : 'x' ;\n",
    qr/"%parse-param" is not supported/
  ],
  ['%prec with a symbol without precedence only warns', "%%\na : 'x' %prec 'y' ;\n", qr/No precedence for symbol/],
  ['declarations in the rules section', "%%\na : b ;\n%token X ;\nb : X ;\n"],
  [
    'another alternative after a semicolon', "%%\na : 'x' ; | 'y' ;\n", undef,
    sub
    {
      is(scalar(grep { $_->[0] eq 'a' } @{$_[0]{RULES}}), 2, 'rules for a');
    }
  ],
  [
    'a named %union',
    "%union value { int i; }\n%type <i> a\n%%\na : 'x' ;\n",
    undef, sub { is($_[0]{TYPES}{a}, 'i', 'type of a') }
  ],
  [
    'types from a declaration that spans lines',
    "%union { int i; }\n%token <i>\n  NUM\n  OTHER\n%%\na : NUM OTHER ;\n",
    undef,
    sub { is_deeply($_[0]{TYPES}, {NUM => 'i', OTHER => 'i'}, 'types') }
  ],
  [
    'types only for the declared symbols',
    "%union { int i; }\n%type <i> b %%\na : b ;\nb : 'x' ;\n",
    undef,
    sub { is_deeply($_[0]{TYPES}, {b => 'i'}, 'types') }
  ],
);

#-----------------------------------------------------------------------------------------------------------------------

# Bison 2 and 3 syntax
sub rule_code
{
  my ($grammar, $lhs) = @_;
  my ($rule) = grep { $_->[0] eq $lhs && defined $_->[3] } @{$grammar->{RULES}};
  return $rule->[3];
}

push @accepted, ([
    'options that only change bison\'s parser',
    "%require \"3.2\"\n%language \"c++\"\n%skeleton \"lalr1.cc\"\n%glr-parser\n"
      . "%header \"x.h\"\n%define parse.error verbose\n%define api.prefix {yy}\n"
      . "%define api.pure full\n%define api.location.type \"loc\"\n%debug\n%%\na : 'x' ;\n",
    qr/"%require" is not supported/
  ],
  [
    '%code blocks, %code top first',
    "%code requires { int r; }\n%code { int c; }\n%code top { int t; }\n%%\na : 'x' ;\n", undef,
    sub
    {
      is_deeply([map { $_->[0] } @{$_[0]{HEAD}}], [' int t; ', ' int r; ', ' int c; '], 'blocks');
    }
  ],
  [
    'several %union blocks',
    "%union { int i; }\n%union { char c; }\n%%\na : 'x' ;\n",
    undef,
    sub { like($_[0]{UNION}, qr/int i;.*char c;/s, 'union') }
  ],
  [
    '%define api.value.type',
    "%define api.value.type variant\n%nterm <std::vector<std::pair<int,int>>> a\n%%\na : 'x' ;\n", undef,
    sub
    {
      is($_[0]{VALUE_TYPE}, 'variant', 'value type');
      is($_[0]{TYPES}{a}, 'std::vector<std::pair<int,int>>', 'type of a');
    }
  ],
  [
    '%define api.value.type {type}',
    "%define api.value.type {double}\n%%\na : 'x' ;\n",
    undef,
    sub { is($_[0]{VALUE_TYPE}, '{double}', 'value type') }
  ],
  [
    '%nterm and %precedence',
    "%nterm <i> a\n%precedence X\n%%\na : X ;\n",
    undef,
    sub { is($_[0]{TYPES}{a}, 'i', 'type of a') }
  ],
  [
    'tags in the middle of %token',
    "%token <i> A B <c> C\n%%\na : A B C ;\n",
    undef, sub { is_deeply($_[0]{TYPES}, {A => 'i', B => 'i', C => 'c'}, 'types') }
  ],
  ['%empty', "%%\na : %empty { } | 'x' ;\n"],
  [
    '%destructor and %printer with <*> and <>',
    "%destructor { free(\$\$); } <*> <> a\n%printer { } <t>\n%%\na : 'x' ;\n",
    qr/"%destructor" is not supported/
  ],
  [
    'a translatable alias',
    "%token NUM _(\"number\")\n%%\na : \"number\" ;\n",
    undef,
    sub { is_deeply($_[0]{RULES}[-1][1], ['NUM'], 'rhs') }
  ],
  ['hexadecimal token numbers', "%token NUM 0x10\n%%\na : NUM ;\n", qr/numeric token codes/],
  [
    'several %start symbols', "%start b a\n%%\na : 'x' ;\nb : 'y' ;\n", undef,
    sub
    {
      is($_[0]{RULES}[0][1][0], 'b', 'start symbol');
      ok(exists $_[0]{NTERM}{a}, 'other start symbol is kept');
    }
  ],
  ['GLR and per-rule directives in rules', "%%\na : 'x' %dprec 1 %merge <m> %expect 0 %expect-rr 0 ;\n"],
  [
    'names with dots and dashes', "%token num.lit\n%%\nstring.opt : num.lit | other-name ;\nother-name : 'x' ;\n",
    undef,
    sub
    {
      ok(exists $_[0]{NTERM}{string_dot_opt}, 'string.opt');
      ok(exists $_[0]{NTERM}{other_dash_name}, 'other-name');
      ok(exists $_[0]{TERM}{num_dot_lit}, 'num.lit');
    }
  ],
  [
    'named references',
    "%%\nexp[res] : exp[left] '+' term { \$res = \$left + \$term; \$[left] = 0; } ;\nexp : term ;\nterm : 'x' ;\n",
    undef,
    sub
    {
      like(rule_code($_[0], 'exp')->[0], qr/\$\$ = \$1 \+ \$3; \$1 = 0;/, 'translated');
    }
  ],
  [
    'named references in strings and comments are left alone',
    "%%\na : b { f(\"\$b\"); /* \$b */ g(\$b); } ;\nb : 'x' ;\n", undef,
    sub
    {
      like(rule_code($_[0], 'a')->[0], qr/f\("\$b"\); \/\* \$b \*\/ g\(\$1\);/, 'translated');
    }
  ],
  [
    'a named reference to the left-hand side',
    "%%\nexp : 'x' { \$exp = 1; } ;\n",
    undef, sub { like(rule_code($_[0], 'exp')->[0], qr/\$\$ = 1;/, 'translated') }
  ],
  [
    'a semantic predicate', "%%\na : 'x' %?{ ok() } 'y' ;\n", undef,
    sub
    {
      my ($mid) = grep { $_->[0] =~ /^yagg_mid_rule/ } @{$_[0]{RULES}};
      like($mid->[3][0], qr/if \(!\( ok\(\) \)\) yyerror/, 'predicate');
      ok($mid->[3][4], 'pure');
    }
  ],
  ['%initial-action', "%initial-action { x = 0; }\n%%\na : 'x' ;\n", qr/initial-action is not supported/],
);

# A yacc grammar in the style of the POSIX yacc specification's example, which must parse unchanged
{
  open my $fh, '<', 't/grammars/posix_calc.y' or die $!;
  local $/;
  push @accepted, ['a POSIX yacc grammar', scalar <$fh>];
}

#-----------------------------------------------------------------------------------------------------------------------

# Mid-rule actions with values (GitHub #42)
sub mid_rule_types
{
  my %t = %{$_[0]{TYPES}};
  [map { $t{$_} } sort grep { /^yagg_mid_rule_/ } keys %t];
}

push @accepted, [
  'mid-rule actions that read the symbols before them', "%%\na : 'x' { f(\$1); } 'y' { g(\$1, \$3); } ;\n", undef,
  sub
  {
    my ($mid) = grep { defined $_->[4] } @{$_[0]{RULES}};
    is($mid->[4][1], 1, 'symbols before the mid-rule action');
  }
  ],
  [
  'a typed mid-rule action',
  "%%\na : 'x' <t>{ \$\$ = \$1; } 'y' ;\n",
  undef, sub { is_deeply(mid_rule_types($_[0]), ['t'], 'mid-rule type') }
  ],
  [
  'a mid-rule action typed with $<type>$', "%%\na : 'x' { \$<t>\$ = 1; } 'y' ;\n", undef,
  sub
  {
    is_deeply(mid_rule_types($_[0]), ['t'], 'mid-rule type');
    my ($mid) = grep { defined $_->[4] } @{$_[0]{RULES}};
    is($mid->[3][0], ' $$ = 1; ', 'tag removed');
  }
  ],
  [
  'a mid-rule action typed with $<type>n after it', "%%\na : 'x' { \$\$ = 1; } 'y' { f(\$<t>2); } ;\n", undef,
  sub
  {
    is_deeply(mid_rule_types($_[0]), ['t'], 'mid-rule type');
    my ($rule) = grep { $_->[0] eq 'a' } @{$_[0]{RULES}};
    is($rule->[3][0], ' f($2); ', 'tag removed');
  }
  ],
  [
  'a mid-rule action with a YAGG_UNDO block', "%%\na : 'x' { f(\$1); YAGG_UNDO { g(); } } 'y' ;\n", undef,
  sub
  {
    my ($mid) = grep { defined $_->[4] } @{$_[0]{RULES}};
    is($mid->[3][2], ' g(); ', 'unaction');
    is($mid->[3][0], ' f($1);  ', 'action without the block');
  }
  ];

# YAGG_UNDO and YAGG_PURE (GitHub #44)
push @accepted, [
  'a YAGG_UNDO block in the middle of an action',
  "%%\na : 'x' { f();\n  YAGG_UNDO { /* } */ g(\"}\"); }\n  h(\$1); } ;\n", undef,
  sub
  {
    my $code = rule_code($_[0], 'a');
    is($code->[2], ' /* } */ g("}"); ', 'unaction');
    is($code->[3], 3, 'unaction line');
    is($code->[0], " f();\n  \n  h(\$1); ", 'action keeps its lines');
    ok(!$code->[4], 'not pure');
  }
  ],
  [
  'YAGG_PURE', "%%\na : 'x' { \$\$ = 1; YAGG_PURE; } ;\n", undef,
  sub
  {
    my $code = rule_code($_[0], 'a');
    ok($code->[4], 'pure');
    is($code->[0], ' $$ = 1; ; ', 'YAGG_PURE removed');
  }
  ],
  [
  'YAGG_PURE in a string or a longer name is code',
  "%%\na : 'x' { f(\"YAGG_PURE\"); MY_YAGG_PURE; } ;\n",
  undef,
  sub { ok(!rule_code($_[0], 'a')->[4], 'not pure') }
  ],
  [
  'two code blocks in a row, as in bison', "%%\na : 'x' { f(); } { g(); } ;\n", undef,
  sub
  {
    my ($mid) = grep { defined $_->[4] } @{$_[0]{RULES}};
    is($mid->[3][0], ' f(); ', 'mid-rule action');
    ok(!defined rule_code($_[0], 'a')->[2], 'no unaction');
  }
  ];

my @rejected = (
  ['%pure', "%%\na : 'x' { f(); } %pure ;\n", qr/%pure is no longer supported. Write YAGG_PURE; in the action instead/],
  [
    'two YAGG_UNDO blocks',
    "%%\na : 'x' { YAGG_UNDO { f(); } YAGG_UNDO { g(); } } ;\n",
    qr/An action can have only one YAGG_UNDO block/
  ],
  [
    'a yagg 1 unaction after an action',
    "%%\na : 'x' { f(); } { if (!m_error_occurred) g(); } ;\n",
    qr/This block reads m_error_occurred, as an unaction in yagg 1 did/
  ],
  ['YAGG_UNDO without a block', "%%\na : 'x' { YAGG_UNDO; } ;\n", qr/YAGG_UNDO must be followed by a \{ ... \} block/],
  ['an undefined second start symbol', "%start a zz\n%%\na : 'x' ;\n", qr/Start symbol zz not found/],
  [
    'a mid-rule action that reads a symbol after it',
    "%%\na : 'x' { f(\$2); } 'y' ;\n",
    qr/\$2 in a mid-rule action refers to a symbol after it/
  ],
  ['a mid-rule action that reads \$0', "%%\na : 'x' { f(\$0); } 'y' ;\n", qr/\$0 refers to a symbol before the rule/],
  ['a mid-rule action with two types', "%%\na : 'x' <s>{ \$<t>\$ = 1; } 'y' ;\n", qr/two types, <s> and <t>/],
  ['an invalid directive', "%frobnicate\n%%\na : 'x' ;\n", qr/Invalid directive: %frobnicate/],
  ['an ambiguous named reference', "%%\nexp : exp '+' exp { \$\$ = \$exp; } | 'x' ;\n", qr/Ambiguous reference: \$exp/],
  ['an invalid named reference', "%%\na : 'x' { \$\$ = \$nope; } ;\n", qr/Invalid reference: \$nope/],
  ['%empty on a non-empty rule', "%%\na : 'x' %empty ;\n", qr/%empty on non-empty rule/],
);

foreach my $test (@accepted)
{
  my ($name, $input, $warning, $check) = @$test;

  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, @_ };

  my $grammar = eval { yagg::Grammar->new(input => $input) };
  ok(defined $grammar, $name) or diag($@, @warnings);

  if (defined $warning)
  {
    ok(grep({ /$warning/ } @warnings), "$name: warning") or diag(@warnings);
  }
  else
  {
    is(join('', @warnings), '', "$name: no warnings");
  }

  $check->($grammar->{GRAMMAR}) if defined $check && defined $grammar;
}

foreach my $test (@rejected)
{
  my ($name, $input, $error) = @$test;

  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, @_ };

  eval { yagg::Grammar->new(input => $input) };
  like(join('', @warnings, $@), $error, $name);
}

{
  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, @_ };

  yagg::Grammar->new(input => "%debug\n%debug\n%%\na : 'x' ;\n");
  is(scalar(@warnings), 1, 'each ignored option warns once');
}

done_testing();
