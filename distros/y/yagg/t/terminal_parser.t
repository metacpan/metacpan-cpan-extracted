#!/usr/bin/perl

# Values in the terminal generator (.lg) file, quoted and bare

use strict;
use warnings;

use Test::More;
use yagg::TerminalParser;

# [ name, pattern, type, values ]
my @tests = (
  ['quoted values', '( "a" | "b" )', 'alternation', ['"a"', '"b"']],
  ['plain words', '( red | x.1 | y_2 )', 'alternation', ['"red"', '"x.1"', '"y_2"']],
  ['other characters', q{( foo-bar | += | 3d | it's )}, 'alternation', ['"foo-bar"', '"+="', '"3d"', q{"it's"}]],
  ['no spaces around |', '(+|-)', 'alternation', ['"+"', '"-"']],
  ['numbers stay numbers', '( 3 | -0.5 | 1e3 | 0x1F )', 'alternation', ['3', '-0.5', '1e3', '0x1F']],
  ['characters stay characters', q{( 'x' | y )}, 'alternation', [q{'x'}, '"y"']],
  ['class and return as words', '[ class | return ]', 'equivalence alternation', ['"class"', '"return"']],
  ['a # before the last value is just a #', '( a#b | "c" )', 'alternation', ['"a#b"', '"c"']],
  ['a # in an equivalence class is just a #', '[ v_# | w ]', 'equivalence alternation', ['"v_#"', '"w"']],
  ['literals before a generator', '( 0 | "#" )', 'alternation generator', ['0', '"#"']],
  ['literals before an equivalence generator', '[ x | y | x# ]', 'equivalence generator', ['"x"', '"y"', '"x#"']],
  ['a bare # generator', '( 0 | # )', 'alternation generator', ['0', '"#"']],
  ['a bare # equivalence generator', '[ x | #]', 'equivalence generator', ['"x"', '"#"']],
  ['a bare generator', '[ id_# ]', 'equivalence generator', '"id_#"'],
  ['a quoted generator', '[ "id_#" ]', 'equivalence generator', '"id_#"'],
  ['a bare alternation generator', '( id_# )', 'alternation generator', '"id_#"'],
  ['a quoted alternation generator', '( "#" )', 'alternation generator', '"#"'],
  ['a bare word alone', 'plus', 'simple', '"plus"'],
  ['other characters alone', '+=', 'simple', '"+="'],
  ['a number alone', '3', 'simple', '3'],
  ['return alone', 'return', 'simple', '"return"'],
  ['class alone', 'class', 'simple', '"class"'],
  ['a # alone', 'x#', 'simple', '"x#"'],
  ['a class of values', 'class Names', 'class', []],
  ['an equivalence class of values', '[ class Names ]', 'equivalence class', []],
);

plan tests => 4 * @tests + 2;

foreach my $test (@tests)
{
  my ($name, $pattern, $type, $values) = @$test;

  foreach my $return ('return T;', '{ return T; }', 'return(T);', '{ return(T); }')
  {
    my $parsed = yagg::TerminalParser->new->Parse("%%\n$pattern $return\n");
    is_deeply([@{$parsed->{TERMINALS}{T}}{'type', 'data'}], [$type, $values], "$name: $pattern $return");
  }
}

# Several rules, so that each pattern starts after the last rule's end
{
  my $parsed = yagg::TerminalParser->new->Parse(
    "%%\na return A;\n( b | c ) { return BC; } # a comment\n<<EOF>> return END;\n// a comment\n-> return ARROW;\n");

  is_deeply(
    {map { $_ => $parsed->{TERMINALS}{$_}{data} } keys %{$parsed->{TERMINALS}}},
    {A => '"a"', BC => ['"b"', '"c"'], END => '""', ARROW => '"->"'},
    'several rules'
  );
}

# A bare value can't end in a backslash, which would escape its quote
{
  my $warnings = '';
  local $SIG{__WARN__} = sub { $warnings .= $_[0] };
  eval { yagg::TerminalParser->new->Parse("%%\n( a\\ | b ) return T;\n") };
  like($warnings, qr/ends in a backslash/, 'bare value ending in a backslash');
}
