package Perlier::Format::Generic;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# Generic printing: nodes without a rule of their own, token by token,
# spaced by the kinds of the tokens alone. A role of Perlier::Formatter:
# its methods are the formatter's.

use Perlier::Doc qw(:all);
use Perlier::Format::Node qw(kids is_tok last_row);
use Perlier::Format::Call qw(takes_filehandle simple_argument);

# How generic printing spaces the tokens of the nodes without a printer of
# their own. Tight: variables, subscripts, dereferences, unary and increment
# operators. Spaced: keywords and their operands. t/node-types.t checks that
# every node type of the grammar has a rule.
my %TIGHT = map { $_ => 1 } qw(
  scalar array hash container_variable slice_container_variable
  keyval_container_variable varname arraylen arraylen_deref_expression glob
  glob_slot_expression glob_deref_expression hash_element_expression
  array_element_expression slice_expression anonymous_slice_expression
  keyval_expression array_deref_expression hash_deref_expression
  code_deref_expression scalar_deref_expression amper_deref_expression
  refalias_variable coderef_call_expression refgen_expression unary_expression
  postinc_expression preinc_expression postdec_expression predec_expression
  function method filehandle readline_expression stub_expression
  func0op_call_expression label autoquoted_bareword bareword package identifier
  boolean filename mandatory_parameter slurpy_parameter named_parameter
  attribute attribute_name yadayada
);

my %SPACED = map { $_ => 1 } qw(
  list_expression func1op_call_expression logical_not_expression
  localization_expression undef_expression require_expression
  require_version_expression goto_expression loopex_expression indirect_object
  optional_parameter variable_group use_version_statement package_statement
  phaser_statement class_phaser_statement class_statement role_statement
  for_statement cstyle_for_statement try_statement defer_statement
  async_block_expression await_expression statement_label
);

# The types generic printing knows how to space, for Perlier::Formatter's
# dispatch: those without a rule of their own are printed this way
sub printers() {
  return map { $_ => \&generic } keys %TIGHT, keys %SPACED;
}

# Words after which `(` is not a call's: `my (...)`, `if (...)`.
my %SPACED_BEFORE_PAREN = map { $_ => 1 } qw(
  my our local state return if unless while until for foreach elsif catch and or
  not xor x lt gt le ge eq ne cmp
);

# Character pairs that would fuse into another operator when written
# together: `- -1` must not become `--1`, `! ~$x` not `!~$x`.
my %FUSES = map { $_ => 1 } qw(
  -- ++ -> -= += *= /= .= %= &= |= ^= ** << >> <= >= == != =~ !~ ~~ && || // ..
  :: =>
);

# Token by token, spaced by the kinds of the neighbouring tokens only, never
# by how the source happened to be spaced: same code, same output.
sub generic($self, $n) {
  my @kids = kids($n);
  return $self->leaf_text($n) if !@kids;
  # A list's trailing comma means nothing; an enclosing list may add its own
  pop @kids
    if $n->type eq 'list_expression' && @kids > 1 && is_tok($kids[-1], ',');
  my $tight = $TIGHT{$n->type};
  my @out;
  my $prev;
  my $prev_doc;
  for my $k (@kids) {
    my $doc = $self->_generic_child($n, $k, $tight);
    if ($prev) {
      push @out, $self->_separator($n, $prev, $k, $tight, $prev_doc, $doc);
    }
    push @out, $doc;
    ($prev, $prev_doc) = ($k, $doc);
  }
  return \@out;
}

sub _generic_child($self, $n, $k, $tight) {
  return $self->fmt($k) if $k->type ne 'block';
  return $self->block($k, 'always') if $n->type =~ /_statement\z/;
  # ${ \ ... }, @{ $x }, print {$fh} ...: a deref block is no code block
  if (
    $tight ||
    $n->type eq 'indirect_object' && takes_filehandle((kids($n->parent))[0])
  ) {
    my @stmts = grep { $_->is_named } kids($k);
    if (
      @stmts == 1 &&
      $stmts[0]->type =~ /^(?:expression|block)_statement$/ &&
      !grep { is_tok($_, ';') } kids($k)
    ) {
      my $inner = $self->fmt($stmts[0]);
      my ($expr) = grep { $_->is_named } kids($stmts[0]);
      return ['{', $inner, '}'] if !$tight || !$expr || simple_argument($expr);
      # @{ $x || [] } breaks as Prettier's (a || b): inside its delimiters
      # before inside what they hold
      return group(['{', indent([softline(), $inner]), softline(), '}']);
    }
  }
  return $self->block($k, 'flat_keep');
}

sub _separator($self, $n, $prev, $k, $tight, $prev_doc, $doc) {
  return hardline() if $prev->type eq 'comment';
  if ($k->type eq 'comment') {
    return $k->start_row == last_row($prev) ? ' ' : hardline();
  }
  my $t = $k->is_named ? '' : $k->text;
  my $p = $prev->is_named ? '' : $prev->text;
  return ' ' if $p eq ',' && $t ne ')' && $t ne ']';
  return '' if $t eq ',' || $t eq ';' || $t eq ')' || $t eq ']';
  return '' if $p eq '(' || $p eq '[';
  return '' if $t eq '->' || $p eq '->';
  return '' if $t eq ':' && $n->type eq 'statement_label';
  return '' if $p eq ':' && $k->type eq 'attrlist';
  if ($tight) {
    my ($last) = _edge_text($prev_doc, -1);
    my ($first) = _edge_text($doc, 0);
    # Not sure what meets: a space never fuses tokens
    return ' ' if !defined $last || !defined $first;
    return ' ' if $last =~ /\w/ && $first =~ /\w/ || $FUSES{"$last$first"};
    # - f($x) is minus a call, -f($x) a filetest. -abc => is a string
    # either way, as long as it is no single letter, which a filetest is.
    return ''
      if $last eq '-' &&
        $k->type eq 'autoquoted_bareword' &&
        length $k->text > 1;
    return $last eq '-' && $first =~ /[A-Za-z_]/ ? ' ' : '';
  }
  return ' ' if $k->type eq 'block';
  if ($t eq '(') {
    my $call = $prev->is_named
      ? $prev->type =~ /^(?:function|bareword|method)$/
      : $p =~ /^\w+$/ && !$SPACED_BEFORE_PAREN{$p};
    return $call ? '' : ' ';
  }
  return ' ';
}

# First or last character a doc prints (undef if it cannot tell).
sub _edge_text($doc, $end) {
  while (ref $doc) {
    if (ref $doc eq 'ARRAY') {
      my @parts = grep {
        !ref $_
          ? length $_
          : ref $_ ne 'HASH' || $_->{t} !~ /\A(?:break_parent|after_line)\z/
      } @$doc;
      return if !@parts;
      $doc = $parts[$end];
      next;
    }
    if ($doc->{t} eq 'cgroup') {
      # Every alternative prints the same tokens at its edges
      $doc = $doc->{states}[0];
      next;
    }
    return if $doc->{t} ne 'group' && $doc->{t} ne 'indent';
    $doc = $doc->{c};
  }
  return if !defined $doc || !length $doc;
  return substr $doc, $end, 1;
}

sub generic_or_text($self, $n) {
  return $n->child_count ? $self->generic($n) : $n->text;
}

1;
