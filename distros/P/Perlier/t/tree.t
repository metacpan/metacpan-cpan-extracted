use v5.26;
use warnings;
use feature qw(signatures);
use utf8;
use Test2::V0;
no warnings qw(experimental::signatures); # Test2::V0 turns all warnings on

use Perlier::Tree;

sub leaves ($node) {
  my @kids = $node->child_nodes;
  return @kids ? map { leaves($_) } @kids : $node;
}

sub fields ($n) {
  return {
    type => $n->type,
    text => $n->text,
    named => !!$n->is_named,
    chars => [$n->start_char, $n->end_char],
    rows => [$n->start_row, $n->end_row],
    columns => [$n->start_column, $n->end_column],
  };
}

subtest 'positions count characters, not bytes' => sub {
  my $tree = Perlier::Tree->parse("my \$s = 'äö𝄞';\nf(\$s); # ü\n");
  my ($str) = grep { $_->type eq 'string_content' } leaves($tree->root_node);
  my ($comment) = grep { $_->type eq 'comment' } leaves($tree->root_node);
  is(
    [fields($str), fields($comment)],
    [
      {
        type => 'string_content',
        text => 'äö𝄞',
        named => !!1,
        chars => [9, 12],
        rows => [0, 0],
        columns => [9, 12],
      },
      {
        type => 'comment',
        text => '# ü',
        named => !!1,
        chars => [22, 25],
        rows => [1, 1],
        columns => [7, 10],
      },
    ],
  );
  ok(utf8::is_utf8($str->text), 'text of non-ASCII source is characters');
};

subtest 'ASCII source' => sub {
  my $root = Perlier::Tree->parse("f(1);\n")->root_node;
  is(fields($root), {
    type => 'source_file',
    text => "f(1);\n",
    named => !!1,
    chars => [0, 6],
    rows => [0, 1],
    columns => [0, 0],
  });
  is([map { $_->type } $root->child_nodes], ['expression_statement', ';']);
  is($root->child_count, 2);
  is($root->parent, undef, 'the root has no parent');
  my ($stmt) = $root->child_nodes;
  is($stmt->parent->type, 'source_file');
  is($stmt->tree->root_node->type, 'source_file');
};

subtest 'nodes keep their tree alive' => sub {
  my $node = do {
    my $tree = Perlier::Tree->parse('f(1);');
    ($tree->root_node->child_nodes)[0];
  };
  is($node->text, 'f(1)');
};

subtest 'only Unicode text is parsed' => sub {
  like(dies { Perlier::Tree->parse("\x{D800}") }, qr/not Unicode text/);
};

done_testing;
