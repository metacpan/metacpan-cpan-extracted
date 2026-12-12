use v5.26;
use warnings;
use feature qw(signatures);
use Test2::V0;
no warnings qw(experimental::signatures); # Test2::V0 turns all warnings on

use Perlier::Doc qw(:all);
use Perlier::Printer qw(print_doc);

sub args (@items) {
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
  is print_doc($doc, width => 19), "f(x, f(yyyy, zzzz))";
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

subtest 'conditional group: first alternative that fits' => sub {
  my $body = group(
    ['{', indent([hardline(), 'body;']), hardline(), '}'],
    break => 1,
  );
  my $doc = conditional_group(
    ['call(a, sub ', $body, ')'],
    ['call(a, sub ', $body, ')'],
    group(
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

done_testing;
