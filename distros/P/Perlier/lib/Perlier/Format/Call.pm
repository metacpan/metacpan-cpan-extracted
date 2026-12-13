package Perlier::Format::Call;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# Calls: f(...), lc(...) and filetests, `name LIST`, method chains, and
# what tells a call's simple argument or a map/grep/sort stage by its
# shape. A role of Perlier::Formatter: its methods are the formatter's.

use Exporter 'import';
our @EXPORT_OK = qw(
  %SHORT takes_filehandle is_call simple_argument short_chain chain_calls
  is_stage lone_block_call feeds_on_stage breaks_in_brackets
);

use Perlier::Doc qw(:all);
use Perlier::Format::Node qw(
  kids is_tok inside last_row line_directive filehandle_operator
);

my %PRINTER;

sub _args($self, $n) {
  my @inner = inside($n, '(', ')');
  return $self->list_doc('(', ')', \@inner, trailing_comma => 1, may_hug => 1);
}

$PRINTER{coderef_call_expression} = sub ($self, $n) {
  my @kids = kids($n);
  return $self->generic($n) if !grep { is_tok($_, '(') } @kids;
  my @head;
  push @head, shift @kids while @kids && !is_tok($kids[0], '(');
  return [(map { $self->fmt($_) } @head), $self->_args($n)];
};

$PRINTER{function_call_expression} = sub ($self, $n) {
  my @kids = kids($n);
  return $self->generic($n) if !grep { is_tok($_, '(') } @kids;
  my @head;
  push @head, shift @kids while @kids && !is_tok($kids[0], '(');
  die { unformattable => 'comment in call head' }
    if grep { $_->type eq 'comment' } @head;
  return [
    (map { $self->generic_or_text($_) } @head),
    _names_filehandle($n) ? ' ' : (),
    $self->_args($n),
  ];
};

# `print OUT ("x")` prints to OUT, `print OUT("x")` what sub OUT returns:
# after print and its kind, a space between name and `(` makes the name a
# filehandle, which the grammar still reads as a call
sub _names_filehandle($call) {
  my ($name, $open) = kids($call);
  return !!0
    if $name->type ne 'function' || $name->end_char == $open->start_char;
  # What starts with it: `print OUT (1), 2`, `print OUT (1) x 2`
  my $first = $call;
  $first = $first->parent
    while $first->parent && $first->parent->start_char == $call->start_char;
  my $list = $first->parent // return !!0;
  return !!0 if $list->type !~ /function_call_expression\z/;
  my ($function, $arg) =
    grep { $_->is_named && $_->type ne 'comment' } kids($list);
  return $arg->start_char == $call->start_char && takes_filehandle($function);
}

# Whether the function node names print or its kind, also as CORE::print
sub takes_filehandle($function) {
  return $function->type eq 'function' && filehandle_operator($function->text);
}

# lc(...): the parentheses break like a call's. Without a trailing comma:
# these take one argument. A filetest's parentheses only group, and mislead:
# -f($y) . 'z' is -f($y . 'z'). As Prettier turns typeof(x) into typeof x,
# they are dropped around a plain operand; others keep them, apart from the
# operator.
$PRINTER{func1op_call_expression} = sub ($self, $n) {
  my ($op) = kids($n);
  return $self->generic($n) if !_in_parens($n);
  my $plain = _plain_filetest_operand($n);
  return [$op->text, ' ', $self->fmt($plain)] if $plain;
  return [
    $op->text,
    $op->type eq '-x' ? ' ' : '',
    $self->list_doc('(', ')', [inside($n, '(', ')')], may_hug => 1),
  ];
};

# lc(...), -f(...): a named operator with its operand in parentheses
sub _in_parens($n) {
  my (undef, $open, @rest) = kids($n);
  return $open && is_tok($open, '(') && is_tok($rest[-1] // $open, ')');
}

my %PLAIN_OPERAND = map { $_ => 1 } qw(
  scalar string_literal interpolated_string_literal filehandle
);

# -f($x), -d($h{dir}), -e("a"), -t(STDIN): the operand, which reads the
# same without the parentheses
sub _plain_filetest_operand($n) {
  my ($op, @inner) = grep { !is_tok($_, '(') && !is_tok($_, ')') } kids($n);
  return undef
    if $op->type ne '-x' || @inner != 1 || _tighter_operator_follows($n);
  my $operand = $inner[0];
  my $base = $operand;
  $base = (kids($base))[0]
    while $base->type =~ /\A(?:hash|array)_element_expression\z/;
  return $operand
    if $PLAIN_OPERAND{$base->type} ||
      $base->type eq 'container_variable' &&
        $operand->type =~ /_element_expression\z/ ||
      $base->type eq 'bareword' && $base->text =~ /\A[A-Z_][A-Z0-9_]*\z/;
  return undef;
}

# Operators binding tighter than a filetest: perl takes what follows them
# into the operand, -f($y) . 'z' is -f($y . 'z'), where the grammar reads
# (-f $y) . 'z'. Without the parentheses it would read the other, so the
# next run would lay out another tree.
my %BINDS_TIGHTER = map { $_ => 1 } qw(** =~ !~ * / % x + - . << >>);

sub _tighter_operator_follows($n) {
  for (my $x = $n; my $parent = $x->parent; $x = $parent) {
    my ($next) = grep {
      $_->start_char >= $x->end_char && $_->type ne 'comment'
    } kids($parent);
    return !$next->is_named && $BINDS_TIGHTER{$next->text} if $next;
  }
  return !!0;
}

# f(...), and lc(...) with parentheses
sub is_call($n) {
  my $t = $n->type;
  return $t eq 'function_call_expression' if $t ne 'func1op_call_expression';
  return _in_parens($n) && !_plain_filetest_operand($n);
}

# `name LIST` without parentheses (print, die, push, has, ...).
$PRINTER{ambiguous_function_call_expression} = sub ($self, $n) {
  my @kids = kids($n);
  # Comments among the items are the list's to place, as in a list
  # expression; one after the name or with a block or filehandle is not
  return $self->generic($n)
    if $kids[1]->type eq 'comment' ||
      grep({ $_->type eq 'comment' } @kids) &&
        grep { $_->type eq 'indirect_object' } @kids;
  die { unformattable => 'what perl reads in place of a filehandle' }
    if _glued_to_filehandle($n);
  return $self->stages($n) if is_stage($n);
  # No filehandle: the hash prints it as what perl reads
  splice @kids, 1, 1 if _modulus($n);
  my $name = shift @kids;
  return $self->bare_list_doc($self->generic_or_text($name), \@kids);
};

# Method chains. Up to two calls (three after a short receiver such as
# $self or a class name) stay on one line; longer chains that do not fit
# put each ->call on its own line, as do chains with comments before a
# call.
$PRINTER{method_call_expression} = sub ($self, $n) {
  my @segs;
  my $head = $n;
  while ($head->type eq 'method_call_expression') {
    my ($inv, @kids) = kids($head);
    my @comments;
    push @comments, shift @kids while $kids[0]->type eq 'comment';
    shift @kids; # ->
    my $method = shift @kids;
    # `$x->\n# c\nm`, `$x->m # c\n(1)`: no line of its own to put it on.
    # A `# line` directive must stay in the column it was written in.
    return $self->generic($n)
      if $method->type eq 'comment' ||
        @kids && $kids[0]->type eq 'comment' ||
        grep { line_directive($_) } @comments;
    my $seg = ['->', $self->generic_or_text($method)];
    push @$seg, $self->_args($head) if @kids;
    my ($trailing, $leading) = _chain_comments($inv, @comments);
    unshift @segs, {
      doc => $seg,
      line => [@$trailing, hardline(), @$leading, $seg],
      commented => !!@comments,
      args => [inside($head, '(', ')')],
    };
    $head = $inv;
  }
  my $head_doc = $self->fmt($head);
  my $commented = grep { $_->{commented} } @segs;
  my @seg_docs = map { $_->{doc} } @segs;
  my $one_line = [$head_doc, @seg_docs];
  return group($one_line) if !$commented && short_chain(scalar @segs, $head);

  my @rest = @segs;
  my @merged =
    short_receiver($head) && !$segs[0]{commented} ? (shift @rest)->{doc} : ();
  my $expanded = [$head_doc, @merged, indent([map { @{$_->{line}} } @rest])];
  my $complex_args = grep { grep { !simple_argument($_) } @{$_->{args}} } @segs;
  return group($expanded) if $commented || $complex_args;
  # As Prettier's member chains: one line also when only the last call's
  # arguments must break
  my $before_last = [$head_doc, @seg_docs[0 .. $#seg_docs - 1]];
  my @last_breaks =
    will_break($seg_docs[-1]) && !will_break($before_last) ? $one_line : ();
  return best_fitting(
    flat => $one_line,
    variants => \@last_breaks,
    expanded => $expanded,
  );
};

# The comments before a call's arrow: those that end the line of what it
# is called on, and those on lines of their own
sub _chain_comments($inv, @comments) {
  my (@trailing, @leading);
  for my $c (@comments) {
    if ($c->start_row == last_row($inv)) {
      push @trailing, line_suffix(' ' . $c->text);
    } else {
      push @leading, $c->text, hardline();
    }
  }
  return (\@trailing, \@leading);
}

# Up to two calls, three after a short receiver, stay on one line
sub short_chain($calls, $head) {
  return $calls <= (short_receiver($head) ? 3 : 2);
}

# How many calls a method chain makes, and what it starts from
sub chain_calls($n) {
  my $calls = 0;
  for (; $n->type eq 'method_call_expression'; $n = (kids($n))[0]) {
    $calls++;
  }
  return ($calls, $n);
}

sub short_receiver($head) {
  return (
    ($head->type eq 'scalar' && length($head->text) <= 5) ||
    $head->type =~ /^(?:bareword|package|function)$/
  );
}

# Items too plain to break
our %SHORT = map { $_ => 1 } qw(
  scalar bareword number string_literal interpolated_string_literal
  func0op_call_expression quoted_regexp
);

# As Prettier's isSimpleCallArgument: literals and variables, a few levels
# of containers and calls around them, and member access at any depth
my %SIMPLE_LEAF = map { $_ => 1 } qw(
  comment autoquoted_bareword varname package method function
);
my %SIMPLE_CONTAINER = map { $_ => 1 } qw(
  anonymous_array_expression anonymous_hash_expression function_call_expression
  method_call_expression ambiguous_function_call_expression
);
my %MEMBER = map { $_ => 1 } qw(
  array_deref_expression hash_deref_expression scalar_deref_expression
  array_element_expression hash_element_expression container_variable array hash
  glob
);

sub simple_argument($n, $depth = 0) {
  my $t = $n->type;
  return !!1 if !$n->is_named || $SHORT{$t} || $SIMPLE_LEAF{$t};
  # A list is the arguments of its call, no level of its own: else the
  # trailing comma of f(\n$x,\n) would add one
  return !grep { !simple_argument($_, $depth) } kids($n)
    if $MEMBER{$t} || $t eq 'list_expression';
  return !!0 if !($SIMPLE_CONTAINER{$t} || is_call($n)) || $depth > 2;
  return !grep { !simple_argument($_, $depth + 1) } kids($n);
}

# Perl tells by the gap after print's filehandle what it holds, where the
# grammar reads a filehandle either way: `print STDERR(1)` prints what sub
# STDERR returns, `print $fh.5` prints $fh . 5, `print $fh<<E` $fh shifted
# by E. A space would make each a filehandle, and any layout of such a call
# would have to keep the gap by hand.
sub _glued_to_filehandle($call) {
  my ($function, $object, $next) = kids($call);
  return !!0
    if !$next ||
      $object->type ne 'indirect_object' ||
      $next->start_char != $object->end_char ||
      !takes_filehandle($function);
  my $handle = (kids($object))[0]->type;
  return $next->text =~ /\A\(/ if $handle eq 'filehandle';
  return $handle eq 'scalar' && $next->text =~ /\A(?:<<|\.\d)/;
}

# `print $x %2` prints $x % 2: perl takes the variable for a filehandle
# only when a name follows the %, as in `print $fh %h`. The grammar reads a
# filehandle and the hash %2 or %$y, also with a space after the %.
# The variable and that hash, else empty.
sub _modulus($call) {
  my ($function, $object, $first) = kids($call);
  return
    if !$first ||
      $object->type ne 'indirect_object' ||
      !takes_filehandle($function);
  ($first) = grep { $_->is_named } kids($first)
    if $first->type eq 'list_expression';
  my @dividend = kids($object);
  return
    if @dividend != 1 ||
      $dividend[0]->type ne 'scalar' ||
      $first->type ne 'hash' ||
      (kids($first))[1]->text !~ /\A(?:\d+|\$\w+)\z/;
  return ($dividend[0], $first);
}

$PRINTER{hash} = sub ($self, $n) {
  my $call = $n->parent;
  $call = $call->parent if $call->type eq 'list_expression';
  my ($dividend, $hash) =
    $call->type eq 'ambiguous_function_call_expression' ? _modulus($call) : ();
  return $self->generic($n) if !$hash || $hash->start_char != $n->start_char;
  return [$self->fmt($dividend), ' % ', $self->fmt((kids($n))[1])];
};

# map {...} LIST, grep, sort, first {...} LIST, print {$fh} LIST: whether
# the node is such a stage, by its shape alone.
sub is_stage($n) {
  my @kids = kids($n);
  return !!0 if @kids < 2;
  my $t = $n->type;
  return $kids[1]->type eq 'block'
    if $t eq 'map_grep_expression' || $t eq 'sort_expression';
  return $kids[1]->type eq 'indirect_object' && !_modulus($n)
    if $t eq 'ambiguous_function_call_expression';
  return !!0;
}

# dies {...}: a name and the block the grammar reads as its indirect
# object, nothing after. The block, else undef.
sub lone_block_call($n) {
  return undef
    if $n->type ne 'ambiguous_function_call_expression' || !is_stage($n);
  my (undef, $block, @rest) = kids($n);
  return undef if @rest || !grep { $_->type =~ /_statement\z/ } kids($block);
  return $block;
}

my %BRACKETED = map { $_ => 1 } qw(
  anonymous_hash_expression anonymous_array_expression
  anonymous_subroutine_expression coderef_call_expression do_expression
  eval_expression
);

# Whether the node, broken, breaks inside brackets or a block that open on
# its first line: f(...), !f(...), {...}, sub {...}, any {...} @x
sub breaks_in_brackets($n) {
  $n = (kids($n))[-1]
    while $n->type =~ /\A(?:unary|logical_not|refgen)_expression\z/;
  return (
    $BRACKETED{$n->type} ||
    is_call($n) ||
    is_stage($n) ||
    # A longer chain breaks before its arrows instead
    ($n->type eq 'method_call_expression' &&
      is_tok((kids($n))[-1], ')') &&
      short_chain(chain_calls($n)))
  );
}

# map {...} grep {...} @x: a stage applied to another
sub feeds_on_stage($n) {
  my (undef, undef, @rest) = kids($n);
  return @rest == 1 && is_stage($rest[0]);
}

# This module's rules, by node type, for Perlier::Formatter's dispatch
sub printers() {
  return %PRINTER;
}

# The types among them whose printers place comments among their children
# themselves
sub comment_aware() {
  return qw(
    function_call_expression func1op_call_expression method_call_expression
    ambiguous_function_call_expression
  );
}

1;
