package Perlier::Format::Postfix;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# Statement modifiers, EXPR if COND and EXPR for LIST: the modifier below
# the expression when it does not fit, or after the closing line of the
# list or block the expression ends in. A role of Perlier::Formatter: its
# methods are the formatter's.

use Perlier::Doc qw(:all);
use Perlier::Format::Node qw(kids is_tok last_row inside modifier_condition);
use Perlier::Format::Call qw(
  is_call short_chain chain_calls breaks_in_brackets
);
use Perlier::Format::Binary qw(return_value return_commented returned_by);

my %PRINTER;

# EXPR if COND: the modifier moves to the next line when it does not fit.
sub postfix($self, $n) {
  my @all = kids($n);
  my @kids = grep { $_->type ne 'comment' } @all;
  return $self->generic($n) if @kids != 3;
  my ($e, $kw, $c) = @kids;
  my $expr = $self->fmt($e);
  # `$x = $y  ## no critic (...)` before `if`: the comment stays on the
  # expression's line, where Perl::Critic applies it; the modifier follows
  my @comments = grep { $_->type eq 'comment' } @all;
  if (@comments) {
    die { unformattable => 'comment after the modifier' }
      if grep { $_->start_char > $kw->start_char } @comments;
    my @after = map {
      $_->start_row == last_row($e)
        ? line_suffix(' ' . $_->text)
        : indent([hardline(), $_->text])
    } @comments;
    return [
      $expr,
      @after,
      break_parent(),
      indent([hardline(), $kw->text, ' ', $self->fmt($c)]),
    ];
  }
  # f($_) for LIST: the list breaks like one after a name
  my $in_parens = modifier_condition($c);
  my $modifier =
    $kw->text =~ /^for(?:each)?$/
      ? $self->bare_list_doc($kw->text, [$c])
      : $in_parens
        ? [$kw->text, ' ', $self->condition(inside($c, '(', ')'))]
        : [$kw->text, ' ', $self->fmt($c)];
  # As Prettier's do {...} while (...): never on a line of its own
  return [$expr, ' ', $modifier] if _do_block_loop($n);
  my $one_line = !will_break($expr);
  my @variants = (
    # The modifier on one line below the expression
    ($one_line && !will_break($modifier)
      ? [$expr, indent([hardline(), flat_doc($modifier)])]
      : ()),
    # EXPR if any {\n...\n} @x, EXPR for f(sub {\n...\n}): the modifier
    # starts on the expression's line and breaks in its brackets, as a
    # hugged last argument; EXPR if (\n...\n) as if (\n...\n) {
    ($one_line && ($in_parens || breaks_in_brackets($c))
      ? [$expr, ' ', group($modifier, break => !!1)]
      : ()),
  );
  return best_fitting(
    flat => [$expr, ' ', $modifier],
    variants => \@variants,
    expanded => group([$expr, indent([line(), $modifier])]),
    whole => !!1,
  ) if !_ends_in_list($e);
  # foo(sub {\n ...\n}) if COND: the modifier follows the closing line,
  # also when the list breaks for its length, and breaks there itself if
  # need be. Printed broken, the expression lays out on its own and the
  # modifier is measured from that line on.
  return best_fitting(
    flat => [$expr, ' ', $modifier],
    variants => [
      @variants,
      # The modifier below the expression, broken
      ($one_line ? [$expr, group(indent([hardline(), $modifier]))] : ()),
    ],
    expanded => [$expr, ' ', $modifier],
    whole => !!1,
  );
}

sub _do_block_loop($n) {
  return !!0 if $n->type ne 'postfix_loop_expression';
  my ($body) = grep { $_->type ne 'comment' } kids($n);
  return $body->type eq 'do_expression' && (kids($body))[-1]->type eq 'block';
}

# The statement ends in a list or block: itself, assigned, returned or as
# the last argument of a name. Not when an operator chain or a method chain
# too long for one line breaks before: there the modifier would hide at the
# end of the last line.
sub _ends_in_list($n) {
  while (
    $n->type =~
    /^(?:assignment|return|ambiguous_function_call|list)_expression$/
  ) {
    # return (...)
    return !!1
      if $n->type eq 'return_expression' &&
        (return_commented($n) || grep { returned_by($_) } return_value($n));
    $n = (kids($n))[-1];
  }
  my $t = $n->type;
  return !!1
    if is_call($n) ||
      $t eq 'quoted_word_list' ||
      $t =~
        /^(?:anonymous_(?:hash|array|subroutine)|coderef_call|parenthesized|do|eval)_expression$/;
  return !!0 if $t ne 'method_call_expression' || !is_tok((kids($n))[-1], ')');
  return short_chain(chain_calls($n));
}

$PRINTER{postfix_conditional_expression} = \&postfix;
$PRINTER{postfix_loop_expression} = \&postfix;
$PRINTER{postfix_for_expression} = \&postfix;

# This module's rules, by node type, for Perlier::Formatter's dispatch
sub printers() {
  return %PRINTER;
}

# The types among them whose printers place comments among their children
# themselves
sub comment_aware() {
  return qw(
    postfix_conditional_expression postfix_loop_expression
    postfix_for_expression
  );
}

1;
