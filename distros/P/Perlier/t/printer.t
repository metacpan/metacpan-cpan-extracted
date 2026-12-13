use v5.26;
use warnings;
use feature qw(signatures);
use Test2::V0;
no warnings qw(experimental::signatures); # Test2::V0 turns all warnings on

use Perlier::Doc qw(:all);
use Perlier::Printer qw(print_doc);

sub args(@items) {
  return group([
    'f(',
    indent([softline(), join_docs([',', line()], @items), if_break(',')]),
    softline(),
    ')',
  ]);
}

subtest 'a group is flat when it fits, else every line of it breaks' => sub {
  is print_doc(args('a', 'b'), width => 80), 'f(a, b)';
  is print_doc(args('aaaa', 'bbbb'), width => 10), "f(\n  aaaa,\n  bbbb,\n)";
};

subtest 'nested groups break from the outside in' => sub {
  my $doc = args('x', args('yyyy', 'zzzz'));
  is print_doc($doc, width => 19), 'f(x, f(yyyy, zzzz))';
  is print_doc($doc, width => 18), "f(\n  x,\n  f(yyyy, zzzz),\n)";
  is print_doc($doc, width => 12),
    "f(\n  x,\n  f(\n    yyyy,\n    zzzz,\n  ),\n)";
};

subtest 'the rest of the line counts towards fitting' => sub {
  my $doc = [args('a', 'b'), '; # a long tail'];
  is print_doc($doc, width => 20), "f(\n  a,\n  b,\n); # a long tail";
};

subtest 'a hardline breaks all enclosing groups' => sub {
  my $doc = group(['{', indent([line(), 'x;', hardline(), 'y;']), line(), '}']);
  is print_doc($doc, width => 80), "{\n  x;\n  y;\n}";
};

subtest 'line suffixes wait for the next newline' => sub {
  my $doc = ['a', line_suffix(' # c'), ';', hardline(), 'b;'];
  is print_doc($doc), "a; # c\nb;";
};

subtest 'text after the line: after its suffixes, in order' => sub {
  my $doc = group([
    'f(',
    indent([
      softline(),
      'x',
      after_line('X1'),
      ',',
      line(),
      'y',
      after_line('Y1'),
      line_suffix(' # c'),
    ]),
    softline(),
    ')',
  ]);
  is print_doc([$doc, ';'], width => 80), "f(x, y); # c\nX1\nY1";
  is print_doc([$doc, ';'], width => 5), "f(\n  x,\nX1\n  y # c\nY1\n);";
  my $long = after_line('x' x 40);
  my $variants = best_fitting(
    flat => ['g(', 'a', $long, ', b)'],
    variants => [['g(', 'a', $long, ',', indent([hardline(), 'b)'])]],
    expanded => [
      'g(',
      indent([hardline(), 'a', $long, ',', hardline(), 'b']),
      ')',
    ],
    whole => 1,
  );
  is print_doc($variants, width => 8),
    "g(a, b)\n" . 'x' x 40,
    'its width counts for no line, also measured whole';
};

subtest 'text after the line follows its indentation, as far as allowed' => sub {
  my $body = sub (%opt) {
    after_line("  a\n\n    b\n  E", shift_from => '  ', %opt);
  };
  my $at = sub ($indent, $doc) {
    print_doc(['x', $doc, hardline(), 'y'], indent => $indent);
  };
  is(
    [
      $at->(2, $body->(shift_max => 2)),
      $at->(6, $body->(shift_max => 2)),
      $at->(0, $body->(shift_max => 2)),
      $at->(0, $body->(shift_max => 1)),
      print_doc(['x', $body->(shift_max => 2)], indent => 2, lead => "\t"),
    ],
    [
      "x\n  a\n\n    b\n  E\n  y",
      "x\n      a\n\n        b\n      E\n      y",
      "x\na\n\n  b\nE\ny",
      "x\n  a\n\n    b\n  E\ny",
      "x\n  a\n\n    b\n  E",
    ],
    'spaces only; never more than shift_max to the left',
  );
};

subtest 'fill: a separator breaks only before content that does not fit' => sub {
  my $words = fill(@{join_docs(line(), qw(aa bb cc dd ee))});
  my $doc = group(['(', indent([softline(), $words]), softline(), ')']);
  is print_doc($doc, width => 16), '(aa bb cc dd ee)';
  is print_doc($doc, width => 10), "(\n  aa bb cc\n  dd ee\n)";
  is print_doc($doc, width => 4), "(\n  aa\n  bb\n  cc\n  dd\n  ee\n)";
  # Content too wide for any line gets one of its own
  my $wide = group([
    '(',
    indent([softline(), fill('a', line(), 'bbbbbbbbbb', line(), 'c')]),
    softline(),
    ')',
  ]);
  is print_doc($wide, width => 8), "(\n  a\n  bbbbbbbbbb\n  c\n)";
  is print_doc(fill(), width => 8), '';
  # A trailing separator follows its content
  my $trailing = ['aaaaa', fill('bb', line()), 'c'];
  is warnings { is print_doc($trailing, width => 10), 'aaaaabb c' }, [];
  is print_doc($trailing, width => 6), "aaaaabb\nc";
};

subtest 'fill: content that must break does not fit' => sub {
  my $broken = group(['(', indent([hardline(), 'x']), hardline(), ')']);
  is print_doc(fill('aaaaaa', line(), $broken), width => 10),
    "aaaaaa\n(\n  x\n)";
  ok will_break(fill('a', line(), $broken));
  is flat_doc(fill('a', line(), 'b')), ['a', ' ', 'b'];
};

subtest 'best fitting: first layout that fits' => sub {
  my $body = group(
    ['{', indent([hardline(), 'body;']), hardline(), '}'],
    break => 1,
  );
  my $doc = best_fitting(
    flat => ['call(a, sub ', $body, ')'],
    variants => [['call(a, sub ', $body, ')']],
    expanded => group(
      [
        'call(',
        indent([softline(), 'a,', line(), 'sub ', $body, ',']),
        softline(),
        ')',
      ],
      break => 1,
    ),
  );
  is print_doc($doc, width => 80), "call(a, sub {\n  body;\n})";
  is print_doc($doc, width => 10), "call(\n  a,\n  sub {\n    body;\n  },\n)";
};

subtest 'best fitting: no flat layout when it holds a forced break' => sub {
  my $body = group(['{', indent([hardline(), 'x;']), hardline(), '}']);
  my $doc = best_fitting(
    flat => ['f(sub ', $body, ') if a_long_condition;'],
    variants => [
      ['f(sub ', $body, ')', indent([hardline(), 'if a_long_condition;'])],
    ],
    expanded => 'unused',
  );
  is print_doc($doc, width => 12), "f(sub {\n  x;\n})\n  if a_long_condition;";
};

subtest 'a whole alternative fits past a hardline only if what follows does' => sub {
  my $doc = best_fitting(
    flat => 'x = value_x;',
    variants => [['x =', indent([hardline(), 'value_x;'])]],
    expanded => 'x = fallback;',
    whole => 1,
  );
  is print_doc($doc, width => 12), 'x = value_x;';
  is print_doc($doc, width => 10), "x =\n  value_x;";
  is print_doc($doc, width => 9), 'x = fallback;';
};

subtest 'a whole variant fits only if its last line does' => sub {
  my $body = sub ($line) {
    group(['f({', indent([hardline(), $line]), hardline(), '})'], break => 1);
  };
  my $doc = sub ($line, $tail, %opt) {
    [
      best_fitting(
        variants => [[$body->($line), " // $tail"]],
        expanded => 'fallback',
        %opt,
      ),
      ';',
    ];
  };
  my $short = $doc->('x', 'y', whole => 1);
  is print_doc($short, width => 10), "f({\n  x\n}) // y;";
  # The rest of the closing line overflows: the next layout
  is print_doc($doc->('x', 'yyyyyy', whole => 1), width => 10), 'fallback;';
  # Measured up to the first line only, it would not
  is print_doc($doc->('x', 'yyyyyy'), width => 10), "f({\n  x\n}) // yyyyyy;";
  # A line inside the group that breaks is that group's to lay out
  is print_doc($doc->('a_long_line', 'y', whole => 1), width => 10),
    "f({\n  a_long_line\n}) // y;";
  # So is its closing line, with what follows the variant there
  my $closing = [
    best_fitting(
      variants => [['f(', group(indent([softline(), 'arg']), break => 1)]],
      expanded => 'fallback',
      whole => 1,
    ),
    '_and_more;',
  ];
  is print_doc($closing, width => 12), "f(\n  arg_and_more;";
  # Only text of the variant's own makes the line its own
  my $empty_tail = best_fitting(
    variants => [
      [
        'f(',
        group(indent([softline(), 'a_long_arg']), break => 1),
        softline(),
        '',
        break_parent(),
      ],
    ],
    expanded => 'fallback',
    whole => 1,
  );
  is print_doc($empty_tail, width => 8), "f(\n  a_long_arg";
  # The last line of a literal in flat counts, too
  my $literal = best_fitting(
    flat => ["q(a\nlong_text)", ' if $x'],
    expanded => ["q(a\nlong_text)", indent([hardline(), 'if $x'])],
    whole => 1,
  );
  is print_doc($literal, width => 16), "q(a\nlong_text) if \$x";
  is print_doc($literal, width => 14), "q(a\nlong_text)\n  if \$x";
  # Lines the variant breaks itself are measured, each
  my $own = best_fitting(
    variants => [['x', indent([hardline(), 'a_long_line']), hardline(), 'y']],
    expanded => 'fallback',
    whole => 1,
  );
  is print_doc($own, width => 10), 'fallback';
  is print_doc($own, width => 13), "x\n  a_long_line\ny";
};

subtest 'indent_if_break follows another group' => sub {
  my $id = group_id();
  my $doc = group([
    '$x =',
    group(indent(line()), id => $id),
    indent_if_break(args('aaaa'), $id),
  ]);
  is print_doc($doc, width => 80), '$x = f(aaaa)';
  is print_doc($doc, width => 6), "\$x =\n  f(\n    aaaa,\n  )";
};

subtest 'flat_doc removes the chance to break' => sub {
  is print_doc(flat_doc(args('aaaa', 'bbbb')), width => 5), 'f(aaaa, bbbb)';
};

subtest 'no trailing whitespace, literal lines start at column 0' => sub {
  my $doc = [
    'x',
    indent([hardline(), hardline(), 'y', literalline(), '=pod']),
    '',
  ];
  is print_doc($doc), "x\n\n  y\n=pod";
};

subtest 'trim drops the indentation of its line' => sub {
  my $doc = group([
    'x',
    indent([hardline(), trim(), '#line 1', hardline(), group([' ', 'y'])]),
  ]);
  is print_doc($doc, width => 5), "x\n#line 1\n   y";
};

subtest 'a line after trim is measured from column 0' => sub {
  my $variant = [
    'f(',
    indent([indent([hardline(), trim(), '#line 1 "abc"'])]),
    hardline(),
    ')',
  ];
  my $doc = best_fitting(
    variants => [$variant],
    expanded => 'expanded',
    whole => !!1,
  );
  is print_doc($doc, width => 13), "f(\n#line 1 \"abc\"\n)";
};

done_testing;
