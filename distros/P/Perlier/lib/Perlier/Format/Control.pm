package Perlier::Format::Control;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# Declarations and control flow: subs, if/elsif/else, loops, do and eval
# blocks, `use` and `my (...)`. A role of Perlier::Formatter: its methods
# are the formatter's.

use Perlier::Doc qw(:all);
use Perlier::Format::Node qw(kids is_tok inside);

my %PRINTER;

# Signature (or prototype) and attributes after `sub`/`sub NAME`.
sub _sub_parts($self, $n, $mode, %opt) {
  my @out;
  my $gap = ' ';
  for my $k (kids($n)) {
    my $t = $k->type;
    if    ($t eq 'block')     { push @out, ' ', $self->block($k, $mode, %opt) }
    elsif ($t eq 'signature') {
      # A hugged sub keeps its signature on the line, like Prettier's
      # parameters of a hugged function: if it does not fit, nothing is hugged.
      push @out, $gap,
        $opt{expanded} ? flat_doc($self->fmt($k)) : $self->fmt($k);
    }
    elsif (!@out && !$k->is_named) { push @out, $k->text }    # sub, method
    elsif (is_tok($k, ':'))   { push @out, ' :' }
    elsif (is_tok($k, ';'))   { push @out, ';' }    # sub f($$);
    elsif ($t eq 'attrlist')  { push @out, $k->text }
    else                      { push @out, $gap, $self->fmt($k) }
    # As Prettier's function add(x) and function (x): the parameters of a
    # named sub follow its name, those of an anonymous one a space
    $gap = $t eq 'bareword' ? '' : ' ';
  }
  return \@out;
}

sub anon_sub($self, $n, %opt) {
  return $self->_sub_parts($n, 'flat_ok', %opt);
}

$PRINTER{anonymous_subroutine_expression} = sub ($self, $n) {
  $self->anon_sub($n);
};
$PRINTER{subroutine_declaration_statement} = sub ($self, $n) {
  return $self->_sub_parts($n, 'always');
};
$PRINTER{method_declaration_statement} =
  $PRINTER{subroutine_declaration_statement};
$PRINTER{anonymous_method_expression} =
  $PRINTER{anonymous_subroutine_expression};

# if/unless/elsif/else: `} elsif (...) {` and `} else {` cuddled.
sub _conditional($self, $n) {
  my @out;
  my @kids = kids($n);
  while (my $k = shift @kids) {
    my $t = $k->type;
    if (is_tok($k, '(')) {
      my @cond;
      push @cond, shift @kids while @kids && !is_tok($kids[0], ')');
      shift @kids;
      die { unformattable => 'condition' } if @cond != 1;
      push @out, ' ', $self->condition($cond[0]);
    } elsif ($t eq 'block') {
      push @out, ' ', $self->block($k, 'always');
    } elsif ($k->is_named && ($t eq 'elsif' || $t eq 'else')) {
      push @out, ' ', $self->_conditional($k);
    } elsif (!$k->is_named) {
      push @out, $k->text;
    } else {
      die { unformattable => "unexpected $t in if" };
    }
  }
  return \@out;
}

# if (COND), } while (COND);: as Prettier's, a condition that does not fit
# goes on lines of its own, `)` below it
sub condition($self, $n) {
  return group(['(', indent([softline(), $self->fmt($n)]), softline(), ')']);
}

$PRINTER{conditional_statement} = \&_conditional;
$PRINTER{elsif} = \&_conditional;
$PRINTER{else} = \&_conditional;

$PRINTER{loop_statement} = \&_conditional;

# for my $x (LIST) {...}: the list breaks like a call's arguments, but
# numbers fill lines, as an array's. The variables of
# `for my ($k, $v) (%h)` stay on the line.
$PRINTER{for_statement} = sub ($self, $n) {
  my @kids = kids($n);
  my ($open) = grep { is_tok($kids[$_], '(') } reverse 0 .. $#kids;
  my ($close) = grep { is_tok($kids[$_], ')') } reverse 0 .. $#kids;
  return $self->generic($n)
    if !defined $open ||
      $close < $open ||
      $kids[-1]->type ne 'block' ||
      grep { $_->type eq 'comment' } @kids[0 .. $open];
  my $head = '';
  for my $k (@kids[0 .. $open - 1]) {
    my $tight =
      $head eq '' || $head =~ /\($/ || is_tok($k, ',') || is_tok($k, ')');
    $head .= ($tight ? '' : ' ') . $k->text;
  }
  return [
    $head,
    ' ',
    $self->list_doc(
      '(',
      ')',
      [@kids[$open + 1 .. $close - 1]],
      trailing_comma => 1,
      may_hug => 1,
      may_fill => 1,
    ),
    ' ',
    $self->block($kids[-1], 'always'),
  ];
};

sub _kw_block($self, $n) {
  my @kids = kids($n);
  return $self->generic($n) if @kids != 2 || $kids[1]->type ne 'block';
  return [$kids[0]->text, ' ', $self->block($kids[1], 'flat_ok')];
}
$PRINTER{do_expression} = \&_kw_block;
$PRINTER{eval_expression} = \&_kw_block;

# use Module VERSION LIST;
$PRINTER{use_statement} = sub ($self, $n) {
  my @list = grep { !is_tok($_, ';') } kids($n);
  my @head = splice @list, 0, 2;
  # A version follows the module without a comma, a list's first item with one
  push @head, shift @list
    if @list &&
      $list[0]->type =~ /^(?:number|version)$/ &&
      !(@list > 1 && is_tok($list[1], ','));
  my $head = join ' ', map { $_->text } @head;
  return [$head, ';'] if !@list;
  return [$self->bare_list_doc($head, \@list), ';'];
};

# my ($a, @b): the list breaks like any other.
$PRINTER{variable_declaration} = sub ($self, $n) {
  my @kids = kids($n);
  # my ($x) :shared: attributes are rare enough for generic printing
  return $self->generic($n)
    if !grep { is_tok($_, '(') } @kids or !is_tok($kids[-1], ')');
  my @head;
  push @head, (shift @kids)->text while @kids && !is_tok($kids[0], '(');
  return [
    join(' ', @head),
    ' ',
    $self->list_doc('(', ')', [inside($n, '(', ')')], trailing_comma => 1),
  ];
};

# This module's rules, by node type, for Perlier::Formatter's dispatch
sub printers() {
  return %PRINTER;
}

# The types among them whose printers place comments among their children
# themselves
sub comment_aware() {
  return;
}

1;
