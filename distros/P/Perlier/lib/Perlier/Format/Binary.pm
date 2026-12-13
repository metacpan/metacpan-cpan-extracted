package Perlier::Format::Binary;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# Operators: chains of binary operators, assignment, the conditional
# operator, and `return`, which puts a chain in parentheses. A role of
# Perlier::Formatter: its methods are the formatter's.

use Exporter 'import';
our @EXPORT_OK = qw(%CHAIN return_value return_commented returned_by);

use Perlier::Doc qw(:all);
use Perlier::Format::Node qw(kids is_tok last_row inside modifier_condition);
use Perlier::Format::Literal qw(multiline_literal starts_multiline_literal);
use Perlier::Format::Call qw(
  takes_filehandle is_call is_stage feeds_on_stage breaks_in_brackets
);

my %PRINTER;

# Operators that chain into one flat group, by precedence level: a && b
# && c breaks as one, a && b || c keeps the && part as a nested group.
my %PRECEDENCE = (
  (map { $_ => 1 } qw(or xor)),
  and => 2,
  (map { $_ => 3 } ('||', '//')),
  '&&' => 4,
  (map { $_ => 5 } qw(| ^)),
  '&' => 6,
  (map { $_ => 7 } qw(== != <=> eq ne cmp ~~)),
  (map { $_ => 8 } qw(< > <= >= lt gt le ge)),
  (map { $_ => 9 } qw(<< >>)),
  (map { $_ => 10 } qw(+ - .)),
  (map { $_ => 11 } qw(* / % x)),
  (map { $_ => 12 } qw(=~ !~)),
  '**' => 13,
  (map { $_ => 2.5 } qw(.. ...)),
);

# As Prettier's object properties: an operator chain as a value moves below
# its key before it breaks itself
our %CHAIN = map { $_ => 1 } qw(
  binary_expression equality_expression relational_expression
);

sub _operator($n) {
  my ($op) = grep { !$_->is_named } kids($n);
  return $op ? $op->text : '';
}

# Operands and operators of a chain of one precedence level. A comment
# goes after the operand on its line, or before the next operand when on a
# line of its own.
sub _flatten_binary($self, $n, $level, $out) {
  my ($l, @rest) = kids($n);
  my @comments = grep { $_->type eq 'comment' } @rest;
  my ($op, $r) = grep { $_->type ne 'comment' } @rest;
  if (
    ($l->type eq 'binary_expression' ||
      $l->type eq 'lowprec_logical_expression') &&
    ($PRECEDENCE{_operator($l)} // -1) == $level
  ) {
    $self->_flatten_binary($l, $level, $out);
  } elsif ($op->text =~ /\A[-+]\z/ && _bare_return($l)) {
    # return -1: perl reads a signed value, the grammar (return) - 1
    push @$out, [
      'return ',
      $op->text,
      $r->text =~ /\A[-+]/ ? ' ' : '',
      $self->fmt($r),
    ];
    return;
  } else {
    push @$out, $self->fmt($l);
  }
  my @leading;
  for my $c (@comments) {
    if ($c->start_row == last_row($l)) {
      $out->[-1] = [$out->[-1], line_suffix(' ' . $c->text), break_parent()];
    } else {
      push @leading, $c->text, hardline();
    }
  }
  push @$out, $op->text, [@leading, $self->fmt($r)];
}

# my $ok = eval { ... }: the node's last token closes an eval or do block
sub _ends_in_block($n) {
  while ($n) {
    return !!1 if $n->type =~ /^(?:eval|do)_expression$/;
    $n = (kids($n))[-1];
  }
  return !!0;
}

# A pair's value, which item_doc indents below its key
sub _after_fat_comma($n) {
  my $before;
  for my $k (kids($n->parent)) {
    last if $k->start_char == $n->start_char;
    $before = $k if $k->type ne 'comment';
  }
  return $before && is_tok($before, '=>');
}

# 1.0.0 is a v-string to perl, "\1\0\0"; the grammar reads numbers joined
# by `.`. A space would make them that.
sub _v_string($left, $dot, $right) {
  return (
    $left->end_char == $dot->start_char &&
    $dot->end_char == $right->start_char &&
    $left->text =~ /\d\z/ &&
    $right->text =~ /\A\d/
  );
}

sub _bare_return($n) {
  return $n->type eq 'return_expression' && !return_value($n);
}

# `print $fh -1` prints -1 to $fh: perl takes a variable followed by a sign
# that hugs its operand for a filehandle. The grammar reads a difference,
# which `$fh - 1` would be.
sub _filehandle_and_sign($n, $left, $op, $right) {
  return !!0
    if $op->text !~ /\A[-+]\z/ ||
      $left->end_char == $op->start_char ||
      $op->end_char != $right->start_char ||
      $left->type !~ /\A(?:scalar|container_variable)\z/;
  my $call = $n->parent // return !!0;
  my $first = $n;
  if ($call->type eq 'list_expression') {
    return !!0
      if (grep { $_->is_named } $call->child_nodes)[0]->start_char !=
        $n->start_char;
    $first = $call;
    $call = $call->parent // return !!0;
  }
  return !!0 if $call->type !~ /function_call_expression\z/;
  my ($function, $arg) = grep { $_->is_named } $call->child_nodes;
  return takes_filehandle($function) && $arg->start_char == $first->start_char;
}

my %BINARY = map { $_ => 1 } qw(
  binary_expression lowprec_logical_expression equality_expression
  relational_expression
);

my %LOGICAL = map { $_ => 1 } qw(|| // && or and xor);

# Prettier tells logical from other binary operators by node type, and
# parentheses are no node to it
sub _chain_kind($n) {
  ($n) = grep { $_->type ne 'comment' } inside($n, '(', ')')
    while $n && $n->type eq 'parenthesized_expression';
  return undef if !$n || !$PRECEDENCE{_operator($n)} || !$BINARY{$n->type};
  return $LOGICAL{_operator($n)} ? 'logical' : 'binary';
}

# What holds a condition in parentheses: if (...), while (...) {...},
# EXPR if (...), do {...} while (...)
sub _condition($parent) {
  return (
    $parent->type =~ /^(?:conditional_statement|elsif|loop_statement)$/ ||
    modifier_condition($parent)
  );
}

# Neither part of a chain of its kind nor, if logical, a condition, which
# Prettier breaks as a whole, as it does around a comment
sub _lone_operator($n) {
  return !!0 if grep { $_->type eq 'comment' } kids($n);
  my $kind = _chain_kind($n);
  my $parent = $n->parent;
  return !!0 if $kind eq 'logical' && $parent && modifier_condition($parent);
  $parent = $parent->parent
    while $parent && $parent->type eq 'parenthesized_expression';
  return !!0 if $kind eq 'logical' && $parent && _condition($parent);
  my ($left, $right) = grep { $_->is_named } kids($n);
  my @neighbours = map { _chain_kind($_) // '' } $parent, $left, $right;
  return !grep { $_ eq $kind } @neighbours;
}

# a && b && c: one group, broken after each operator.
sub binary($self, $n) {
  my @kids = grep { $_->type ne 'comment' } kids($n);
  return $self->generic($n) if @kids != 3;
  my $op = $kids[1]->text;
  return $n->text if $op eq '.' && _v_string(@kids);
  return $n->text if _filehandle_and_sign($n, @kids);
  my $level = $PRECEDENCE{$op};
  return $self->generic($n) if !defined $level;
  return [$self->fmt($kids[0]), " $op ", $self->fmt($kids[2])]
    if multiline_literal($kids[2]);
  my @flat;
  $self->_flatten_binary($n, $level, \@flat);
  my $first = shift @flat;
  # eval { ... } or do { ... }: the block ends its line anyway. A comment
  # after it breaks $first, too, but ends no line of the block
  if (
    @flat == 2 && _ends_in_block($kids[0]) && will_break($self->fmt($kids[0]))
  ) {
    return [$first, " $flat[0] ", $flat[1]];
  }
  my $returned = returned_by($n);
  $returned = undef if $returned && return_commented($returned);
  my $lone = _lone_operator($n);
  return _returned_lone($first, @flat, _bracketed(@kids[0, 2]))
    if $returned && $lone;
  my @rest;
  while (@flat) {
    my ($o, $operand) = splice @flat, 0, 2;
    push @rest, " $o", line(), $operand;
  }
  # As Prettier's printBinaryishExpression: a lone operator keeps its right
  # operand on the line where a broken left operand closes, `}) || [];`
  @rest = group([@rest]) if $lone;
  my $parent = $n->parent;
  # Where the chain gets its own indentation, its operands align
  my $no_indent =
    $parent &&
    ($parent->type eq 'assignment_expression' ||
      _condition($parent) ||
      _after_fat_comma($n) ||
      $returned);
  my $chain = [$first, $no_indent ? @rest : indent(\@rest)];
  return group($chain) if !$returned;
  # As Prettier's return of a binary expression, in parentheses when it
  # breaks, but only together with its operators. After a comment, the
  # return puts it between parentheses itself.
  return group([
    if_break('('),
    indent([softline(), @$chain]),
    softline(),
    if_break(')'),
  ]);
}

# return A || B: in parentheses only when the operator breaks, each
# operand on its own line. When they do not fit there and an operand
# breaks inside brackets, `}) || B` or `A && f(sub {`, that operand breaks
# instead, without parentheses (Prettier would add them).
sub _returned_lone($left, $op, $right, $breaks_left, $breaks_right) {
  my $parens = sub ($l, $r) {
    return ['(', indent([$l, $left, " $op", $r, $right]), $l, ')'];
  };
  # Flattened, an operand must not hold a forced break
  $breaks_left &&= !will_break($right);
  $breaks_right &&= !will_break($left);
  return best_fitting(
    flat => [$left, " $op ", $right],
    variants => [
      (will_break([$left, $right])
        ? ()
        : flat_doc($parens->(hardline(), hardline()))),
      # The right operand starts on the first line, as a hugged argument
      ($breaks_right
        ? [flat_doc($left), " $op ", group($right, break => !!1)]
        : ()),
      ($breaks_left
        ? [group($left, break => !!1), " $op ", flat_doc($right)]
        : ()),
    ],
    expanded => group($parens->(hardline(), hardline())),
    whole => !!1,
  );
}

# Whether breaking the left operand ends it, and breaking the right one
# starts it, in brackets: either leaves the operator beside a bracket
sub _bracketed($left, $right) {
  $left = (kids($left))[0]
    while $left->type =~ /\A(?:hash|array)_element_expression\z/;
  return (breaks_in_brackets($left), breaks_in_brackets($right));
}

$PRINTER{$_} = \&binary for keys %BINARY;

my %BREAKS_ITSELF = map { $_ => 1 } qw(
  anonymous_hash_expression anonymous_array_expression
  anonymous_subroutine_expression function_call_expression
  method_call_expression parenthesized_expression map_grep_expression
  sort_expression do_expression eval_expression
  ambiguous_function_call_expression string_literal interpolated_string_literal
  quoted_word_list
);

# As Prettier: a condition that is no operator chain stays beside the
# operator, $x = $ok\n  ? ...\n  : .... Not one with comments: that is
# printed token by token, without this layout
sub _breaks_itself($n) {
  return !!1 if $BREAKS_ITSELF{$n->type} || is_call($n);
  return !!0 if $n->type ne 'conditional_expression';
  my ($condition, @rest) = kids($n);
  return !$BINARY{$condition->type} && !grep { $_->type eq 'comment' } @rest;
}

# lhs = rhs. Values that break in their own way (calls, literals) follow
# the operator; anything else moves below it when it does not fit.
$PRINTER{assignment_expression} = sub ($self, $n) {
  my @kids = kids($n);
  return $self->generic($n) if @kids != 3;
  my ($l, $op, $r) = @kids;
  # Prettier rarely breaks the left side; Perl's are short lists at most
  my $lhs = flat_doc($self->fmt($l));
  my $rhs = $self->fmt($r);
  # As Prettier's template literals: what starts a literal over several
  # lines stays beside the operator, its lines stay where they are
  return [$lhs, ' ', $op->text, ' ', $rhs] if starts_multiline_literal($r);
  return group([$lhs, ' ', $op->text, group(indent([line(), $rhs]))])
    if !_breaks_itself($r);
  # Prettier's "fluid" layout: break after the operator only if not even
  # the first line of the value fits beside it.
  my $id = group_id();
  my $fluid = group([
    $lhs,
    ' ',
    $op->text,
    group(indent(line()), id => $id),
    indent_if_break($rhs, $id),
  ]);
  # map { short } LIST: on a line of its own rather than its block broken
  # around one short line. Chained stages break like a call chain instead.
  return $fluid
    if !is_stage($r) || feeds_on_stage($r) || will_break([$lhs, $rhs]);
  return best_fitting(
    flat => [$lhs, ' ', $op->text, ' ', $rhs],
    variants => [[$lhs, ' ', $op->text, indent([hardline(), flat_doc($rhs)])]],
    expanded => $fluid,
    whole => !!1,
  );
};

# A chain of conditionals breaks as a whole, each nested one indented
# below the `:` it follows (Prettier 3.1+).
$PRINTER{conditional_expression} = sub ($self, $n) {
  group($self->_conditional_parts($n));
};

sub _conditional_parts($self, $n) {
  my @kids = kids($n);
  return $self->generic($n) if @kids != 5;
  my ($c, undef, $a, undef, $b) = @kids;
  my $chained =
    $b->type eq 'conditional_expression' &&
    !grep { $_->type eq 'comment' } kids($b);
  my $else = $chained ? $self->_conditional_parts($b) : $self->fmt($b);
  return [
    $self->fmt($c),
    indent([line(), '? ', $self->fmt($a), line(), ': ', $else]),
  ];
}

# `return (`, as Prettier: always when a comment leads the value; around an
# operator chain alone when it breaks. `return (LIST)` is `return LIST`;
# `return A or B` is `(return A) or B`, so `or`/`and` are no value of
# `return`, also to the grammar.
$PRINTER{return_expression} = sub ($self, $n) {
  my @value = return_value($n);
  return 'return' if !@value;
  if (return_commented($n)) {
    return $self->generic($n) if $value[0]->type ne 'comment';
    return [
      'return ',
      $self->list_doc(
        '(',
        ')',
        \@value,
        trailing_comma => !!grep { $_->type eq 'list_expression' } @value,
      ),
    ];
  }
  return ['return ', $self->fmt($value[0])] if returned_by($value[0]);
  return $self->bare_list_doc('return', \@value);
};

# What `return` returns. Without the parentheses that perlier puts around
# it, so that they come and go with the line breaks.
sub return_value($ret) {
  my (undef, @value) = kids($ret);
  return @value if @value != 1 || $value[0]->type ne 'parenthesized_expression';
  my @inner = inside($value[0], '(', ')');
  my @code = grep { $_->type ne 'comment' } @inner;
  return @inner
    if @inner &&
      ($inner[0]->type eq 'comment' || (@code == 1 && $CHAIN{$code[0]->type}));
  return @value;
}

sub return_commented($ret) {
  return !!grep { $_->type eq 'comment' } return_value($ret);
}

# The `return` of an operator chain that is its whole value
sub returned_by($n) {
  return undef if !$CHAIN{$n->type};
  my $ret = $n->parent // return undef;
  $ret = $ret->parent // return undef
    if $ret->type eq 'parenthesized_expression';
  return undef if $ret->type ne 'return_expression';
  my @code = grep { $_->type ne 'comment' } return_value($ret);
  return @code == 1 && $code[0]->start_char == $n->start_char ? $ret : undef;
}

# This module's rules, by node type, for Perlier::Formatter's dispatch
sub printers() {
  return %PRINTER;
}

# The types among them whose printers place comments among their children
# themselves
sub comment_aware() {
  return qw(
    binary_expression lowprec_logical_expression equality_expression
    relational_expression return_expression
  );
}

1;
