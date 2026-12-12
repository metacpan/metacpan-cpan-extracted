package Perlier::Formatter;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# Turns a tree-sitter-perl syntax tree into a Perlier::Doc. Every rule
# here only decides *where* a layout may break; whether it does is up to
# Perlier::Printer.
#
# Same code, same output: nodes without a rule of their own are printed
# token by token, spaced by the kinds of the tokens, never by the source
# (generic printing). Only what cannot be formatted safely (parse errors,
# heredocs, some comments) keeps the original text of its statement.

use Perlier::Doc qw(:all);

# Printers that place comments among their children themselves. Any other
# node with a comment as a direct child is printed generically, which
# keeps the comment where it was relative to its neighbours.
my %COMMENT_AWARE = map { $_ => 1 } qw(
  source_file block block_statement function_call_expression
  method_call_expression
  anonymous_array_expression anonymous_hash_expression
  parenthesized_expression signature binary_expression
  lowprec_logical_expression equality_expression relational_expression
);

# Leaves of the syntax that are printed exactly as written: their insides
# are whitespace-significant or not understood by the grammar at all.
my %VERBATIM = map { $_ => 1 } qw(
  comment pod string_literal interpolated_string_literal quoted_word_list
  match_regexp substitution_regexp quoted_regexp transliteration_expression
  command_string heredoc_token command_heredoc_token heredoc_content
  data_section number version prototype attrlist fileglob_expression
  unterminated_quote ERROR
);

# Items too plain to break
my %SHORT = map { $_ => 1 } qw(
  scalar bareword number string_literal interpolated_string_literal
  func0op_call_expression
);

my %HUGGABLE = map { $_ => 1 } qw(
  anonymous_subroutine_expression anonymous_hash_expression
  anonymous_array_expression
);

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

my %STATEMENTS = map { $_ => 1 } qw(source_file block);

# trailing_comma, bracket_spacing: Prettier's options of those names
sub new ($class, %opt) {
  return bless {
    src => $opt{src},
    trailing_comma => $opt{trailing_comma} // !!1,
    bracket_spacing => $opt{bracket_spacing} // !!1,
    verbatim => [],
  }, $class;
}

# __END__ or __DATA__ and what follows, as printed: perl reads it as data
sub data_section ($self) {
  return $self->{data_section};
}

# Regions left as written, for the report: [reason, first row, last row].
sub verbatim_regions ($self) {
  return @{$self->{verbatim}};
}

sub format_tree ($self, $root) {
  my $doc = eval { [$self->statements($root), hardline()] };
  return $doc if $doc;
  my $err = $@;
  die $err if ref $err ne 'HASH';
  # Not even the statements of the file could be told apart.
  $self->{verbatim} = [[$err->{unformattable}, 1, $root->end_row + 1]];
  return $self->{src};
}

# --- dispatch -------------------------------------------------------------

my %PRINTER;

sub fmt ($self, $n) {
  my $type = $n->type;
  return $n->text if !$n->is_named;
  if ($type eq 'pod' || $type eq 'heredoc_content' || $type eq 'data_section') {
    die { unformattable => "$type inside an expression" };
  }
  return $self->leaf_text($n) if $VERBATIM{$type} || !$n->child_count;
  # Some nodes own text outside their children (-bareword): keep whole.
  return $self->leaf_text($n) if !$self->children_cover($n);
  my $printer = $PRINTER{$type};
  if (
    $printer &&
    !$COMMENT_AWARE{$type} &&
    grep { $_->type eq 'comment' } $n->child_nodes
  ) {
    $printer = undef;
  }
  return $printer ? $printer->($self, $n) : $self->generic($n);
}

sub leaf_text ($self, $n) {
  if ($n->type eq 'ERROR' || $n->is_missing) {
    die { unformattable => 'parse error' };
  }
  return $n->text;
}

# Children in source order, with the original text in between.
sub kids ($n) {
  return $n->child_nodes;
}

sub is_tok ($n, $text) {
  return !$n->is_named && $n->text eq $text;
}

sub last_row ($n) {
  # A node ending with its newline ends on the row before.
  my $row = $n->end_row;
  return $row > $n->start_row && $n->end_column == 0 ? $row - 1 : $row;
}

sub children_cover ($self, $n) {
  my $at = $n->start_char;
  for my $k ($n->child_nodes) {
    return !!0 if substr($self->{src}, $at, $k->start_char - $at) =~ /\S/;
    $at = $k->end_char;
  }
  return substr($self->{src}, $at, $n->end_char - $at) !~ /\S/;
}

# --- generic printing ------------------------------------------------------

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
  func0op_call_expression label autoquoted_bareword bareword package
  identifier boolean filename mandatory_parameter slurpy_parameter
  named_parameter attribute attribute_name yadayada
);
my %SPACED = map { $_ => 1 } qw(
  list_expression func1op_call_expression logical_not_expression
  localization_expression undef_expression require_expression
  require_version_expression goto_expression loopex_expression
  indirect_object optional_parameter variable_group use_version_statement
  package_statement phaser_statement class_phaser_statement class_statement
  role_statement for_statement cstyle_for_statement try_statement
  defer_statement async_block_expression
  await_expression statement_label
);

# The rule generic printing follows for a node type: tight, spaced, or
# undef for a type it knows nothing about (then: spaced).
sub generic_rule ($type) {
  return $TIGHT{$type} ? 'tight' : $SPACED{$type} ? 'spaced' : undef;
}

# Types printed by rules of their own, or as written
sub has_printer ($type) {
  return !!($PRINTER{$type} || $VERBATIM{$type});
}

# Words after which `(` is not a call's: `my (...)`, `if (...)`.
my %SPACED_BEFORE_PAREN = map { $_ => 1 } qw(
  my our local state return if unless while until for foreach elsif catch
  and or not xor x lt gt le ge eq ne cmp
);

# Character pairs that would fuse into another operator when written
# together: `- -1` must not become `--1`, `! ~$x` not `!~$x`.
my %FUSES = map { $_ => 1 } qw(
  -- ++ -> -= += *= /= .= %= &= |= ^= ** << >> <= >= == != =~ !~ ~~ && || //
  .. :: =>
);

# Token by token, spaced by the kinds of the neighbouring tokens only, never
# by how the source happened to be spaced: same code, same output.
sub generic ($self, $n) {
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

sub _generic_child ($self, $n, $k, $tight) {
  return $self->fmt($k) if $k->type ne 'block';
  return $self->block($k, 'always') if $n->type =~ /_statement\z/;
  # ${ \ ... }, @{ $x }, print {$fh} ...: a deref block is no code block
  if (
    $tight ||
    $n->type eq 'indirect_object' &&
      (kids($n->parent))[0]->text =~ /^(?:print|printf|say|exec|system)\z/
  ) {
    my @stmts = grep { $_->is_named } kids($k);
    if (
      @stmts == 1 &&
      $stmts[0]->type =~ /^(?:expression|block)_statement$/ &&
      !grep { is_tok($_, ';') } kids($k)
    ) {
      return ['{', $self->fmt($stmts[0]), '}'];
    }
  }
  return $self->block($k, 'flat_keep');
}

sub _separator ($self, $n, $prev, $k, $tight, $prev_doc, $doc) {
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
    # - f($x) is minus a call, -f($x) a filetest
    return $last eq '-' && $first =~ /[A-Za-z_]/ ? ' ' : '';
  }
  return ' ' if $k->type eq 'block';
  if ($t eq '(') {
    my $call =
      $prev->is_named
        ? $prev->type =~ /^(?:function|bareword|method)$/
        : $p =~ /^\w+$/ && !$SPACED_BEFORE_PAREN{$p};
    return $call ? '' : ' ';
  }
  return ' ';
}

# First or last character a doc prints (undef if it cannot tell).
sub _edge_text ($doc, $end) {
  while (ref $doc) {
    if (ref $doc eq 'ARRAY') {
      my @parts = grep { !ref $_ ? length $_ : 1 } @$doc;
      return if !@parts;
      $doc = $parts[$end];
      next;
    }
    return if $doc->{t} ne 'group' && $doc->{t} ne 'indent';
    $doc = $doc->{c};
  }
  return if !defined $doc || !length $doc;
  return substr $doc, $end, 1;
}

# Original text of a node (or of a range of nodes). Re-indented when no
# multi-line literal lies within, else kept byte for byte.
sub verbatim ($self, $first, $last = $first, $reason = 'verbatim') {
  my $text = substr $self->{src},
    $first->start_char,
    $last->end_char - $first->start_char;
  $text =~ s/\n\z//;
  push @{$self->{verbatim}}, [
    $reason,
    $first->start_row + 1,
    last_row($last) + 1,
  ];
  return $text if $text !~ /\n/;
  my $multiline_literal = !!0;
  for my $node ($first == $last ? ($first) : ($first->parent)) {
    $multiline_literal = 1 if _has_multiline_literal($node, $first, $last);
  }
  return $text if $multiline_literal;

  my @lines = split /\n/, $text, -1;
  my $col = $first->start_column;
  for my $l (@lines[1 .. $#lines]) {
    my ($lead) = $l =~ /^( *)/;
    my $cut = length $lead < $col ? length $lead : $col;
    $l = substr $l, $cut;
  }
  return join_docs(hardline(), @lines);
}

sub _has_multiline_literal ($node, $first, $last) {
  my @todo = ($node);
  while (my $n = shift @todo) {
    next
      if $n->end_char <= $first->start_char ||
        $n->start_char >= $last->end_char;
    my $t = $n->type;
    return !!1
      if ($VERBATIM{$t} || $t =~ /string|regexp|heredoc|pod/) &&
        $t ne 'comment' &&
        $n->start_row != $n->end_row;
    push @todo, $n->child_nodes;
  }
  return !!0;
}

# --- statements ------------------------------------------------------------

sub _heredoc_balance ($n) {
  my ($tokens, $bodies) = (0, 0);
  my @todo = ($n);
  while (my $x = shift @todo) {
    my $t = $x->type;
    $tokens++ if $t eq 'heredoc_token' || $t eq 'command_heredoc_token';
    $bodies++ if $t eq 'heredoc_content';
    push @todo, $x->child_nodes;
  }
  return ($tokens, $bodies);
}

# Statement lists of a file or block: one statement per line, at most one
# blank line kept between them, comments attached to the line they were on.
sub statements ($self, $n, %opt) {
  my @kids = kids($n);
  if ($n->type ne 'source_file') {
    shift @kids if @kids && is_tok($kids[0], '{');
    pop @kids if @kids && $kids[-1]->type eq '}';
  }
  shift @kids if $opt{skip_first_comment};
  my @items; # { doc, first, last, kind }
  my $ignore_next = !!0;
  my $i = 0;
  while ($i < @kids) {
    my $k = $kids[$i++];
    my $type = $k->type;

    if (is_tok($k, ';')) {
      if (@items && $items[-1]{kind} eq 'stmt') {
        push @{$items[-1]{doc}}, ';';
        $items[-1]{semi} = 1;
        $items[-1]{last} = $k;
        next;
      }
      push @items, {
        doc => [';'],
        first => $k,
        last => $k,
        kind => 'stmt',
        semi => 1,
      };
      next;
    }
    if ($type eq 'comment') {
      my $prev = $items[-1];
      if (
        $prev &&
        $k->start_row == last_row($prev->{last}) &&
        $prev->{kind} ne 'pod'
      ) {
        push @{$prev->{doc}}, line_suffix(' ' . $k->text);
        $prev->{last} = $k;
      } else {
        push @items, {
          doc => [$k->text],
          first => $k,
          last => $k,
          kind => 'comment',
        };
      }
      $ignore_next = 1 if $k->text =~ /^#\s*perlier-ignore\b/;
      next;
    }
    if ($type eq 'pod') {
      push @items, {
        doc => [$self->verbatim($k, $k, 'pod')],
        first => $k,
        last => $k,
        kind => 'pod',
      };
      next;
    }
    if ($type eq 'eof_marker') {
      # __END__ / __DATA__: everything after it is data.
      my $rest = substr $self->{src}, $k->start_char;
      $rest =~ s/\n\z//;
      $self->{data_section} = $rest;
      push @{$self->{verbatim}}, [
        '__END__',
        $k->start_row + 1,
        $k->tree->root_node->end_row + 1,
      ];
      push @items, { doc => [$rest], first => $k, last => $k, kind => 'pod' };
      last;
    }
    if ($type eq 'ERROR' || $k->is_missing) {
      # The fragment the grammar gave up on mostly continues the statement
      # before it: both stay as written, the rest of the block is formatted.
      my $first = $k;
      if (@items && $items[-1]{kind} eq 'stmt') {
        $first = (pop @items)->{first};
        # what was recorded inside it is superseded
        @{$self->{verbatim}} = grep {
          $_->[1] <= $first->start_row
        } @{$self->{verbatim}};
      }
      push @items, {
        doc => [$self->verbatim($first, $k, 'parse error')],
        first => $first,
        last => $k,
        kind => 'stmt',
        semi => !!1,
      };
      next;
    }

    # A heredoc's body follows the line of its statement: the statement
    # and the bodies after it stay exactly as written.
    my ($tokens, $bodies) = _heredoc_balance($k);
    if ($tokens > $bodies) {
      my $last = $k;
      my $pending = $tokens - $bodies;
      while ($pending && $i < @kids) {
        $last = $kids[$i++];
        $pending-- if $last->type eq 'heredoc_content';
      }
      push @items, {
        doc => [$self->verbatim($k, $last, 'heredoc')],
        first => $k,
        last => $last,
        kind => 'stmt',
        semi => !!1,
      };
      $ignore_next = !!0;
      next;
    }

    my $doc;
    if ($ignore_next) {
      $doc = $self->verbatim($k, $k, 'perlier-ignore');
      $ignore_next = !!0;
    } else {
      $doc = eval { $self->fmt($k) };
      if (!defined $doc) {
        my $err = $@;
        die $err if ref $err ne 'HASH';
        $doc = $self->verbatim($k, $k, $err->{unformattable});
      }
    }
    push @items, {
      doc => [$doc],
      first => $k,
      last => $k,
      kind => 'stmt',
      semi => $type ne 'expression_statement',
    };
  }

  my @out;
  my $prev;
  for my $it (@items) {
    if ($prev) {
      push @out, $it->{kind} eq 'pod' ? literalline() : hardline();
      if ($it->{first}->start_row > last_row($prev->{last}) + 1) {
        push @out, $it->{kind} eq 'pod' ? literalline() : hardline();
      }
    } elsif ($it->{kind} eq 'pod') {
      push @out, literalline();
    }
    # Every expression statement ends with a semicolon.
    if ($it->{kind} eq 'stmt' && !$it->{semi}) {
      my ($head, @rest) = @{$it->{doc}};
      $it->{doc} = [$head, ';', @rest];
    }
    push @out, $it->{doc};
    $prev = $it;
  }
  return \@out;
}

# format NAME =, then its picture lines as written, from column 0
$PRINTER{format_statement} = sub ($self, $n) {
  my @kids = kids($n);
  my $content = pop @kids;
  my @lines = split /\n/, $content->text;
  shift @lines; # the rest of the line after `=`
  return [
    join(' ', map { $_->text } @kids),
    map { (literalline(), $_) } @lines,
  ];
};

# Blocks of statements. 'always': broken even with one statement (sub
# bodies, if/for/while, ...). 'flat_ok': one statement may stay on one line
# (anonymous subs, map/grep/sort, do/eval); its semicolon then follows the
# layout. 'flat_keep' is 'flat_ok' with the semicolon kept as written: in
# map/grep a block guessed as an expression would change meaning.
sub block ($self, $n, $mode, %opt) {
  my @kids = kids($n);
  if (grep { $_->is_missing } @kids) {
    die { unformattable => 'parse error' };
  }
  my @inner = grep {
    !is_tok($_, '{') && !($_->type eq '}' && !$_->is_named)
  } @kids;
  return '{}' if !@inner;

  # map {; "$_" => 1 }: the leading semicolon tells perl this is no hash
  my $open = @inner > 1 && is_tok($inner[0], ';') ? '{;' : '{';
  shift @inner if $open eq '{;';
  my @stmts = grep { $_->is_named } @inner;
  my $hash =
    @stmts == 1 &&
    $stmts[0]->type eq 'block_statement' &&
    _maybe_hash($stmts[0]);
  my $one =
    @stmts == 1 &&
    ($stmts[0]->type eq 'expression_statement' || $hash) &&
    !grep { $_->type eq 'comment' } @inner;
  if ($mode ne 'always' && $one && !$opt{break}) {
    my $semi = grep { is_tok($_, ';') } @inner;
    # sub { { a => 1 } }: a semicolon after the hash would read as a block's
    $mode = 'flat_keep'
      if $hash || (kids($stmts[0]))[0]->type eq 'anonymous_hash_expression';
    my $stmt = $self->fmt($stmts[0]);
    my $end = $mode eq 'flat_keep' ? ($semi ? ';' : '') : if_break(';', '');
    return group([$open, indent([line(), $stmt, $end]), line(), '}']);
  }
  die { unformattable => 'block starting with ;' } if $open eq '{;';
  # A comment on the line of `{` stays there: `## no critic` applies to the
  # line it is on
  my ($brace) = grep { is_tok($_, '{') } @kids;
  my $first = $inner[0];
  my $brace_comment =
    $brace &&
    $first->type eq 'comment' &&
    $first->start_row == $brace->start_row;
  my @head = ('{');
  push @head, line_suffix(' ' . $first->text) if $brace_comment;
  return group([@head, hardline(), '}'], break => !!1)
    if $brace_comment && @inner == 1;
  my $body = $self->statements($n, skip_first_comment => $brace_comment);
  return group(
    [@head, indent([hardline(), $body]), hardline(), '}'],
    break => !!1,
  );
}

$PRINTER{block} = sub ($self, $n) { $self->block($n, 'always') };
# In a dereference, `{ EXPR }` may be what perl takes for an anonymous hash
# (`%{ { __PACKAGE__->fields } }`): a semicolon would break it.
$PRINTER{block_statement} = sub ($self, $n) {
  return $self->block(
    $n,
    _in_deref_block($n) || _maybe_hash($n) ? 'flat_keep' : 'always',
  );
};

my %HASH_LIKE = map { $_ => 1 } qw(list_expression hash hash_deref_expression);

# `{ $_->%{qw(a b)}, c => 1 }` in map: the grammar reads a block, perl may
# read a hash. Without any semicolon both read the same, so none is added.
sub _maybe_hash ($n) {
  my @inner = grep { $_->is_named } kids($n);
  return !!0
    if grep({ is_tok($_, ';') } kids($n)) ||
      @inner != 1 ||
      $inner[0]->type ne 'expression_statement';
  # In value position (map's block, a sub's last statement) anything can be
  # a hash: { $_->%{qw(a b)} }
  my $parent = $n->parent;
  my @siblings = $parent ? grep { $_->is_named } kids($parent) : ();
  return !!1
    if $parent->type eq 'block' &&
      @siblings &&
      $siblings[-1]->start_char == $n->start_char;
  my ($expr) = grep { $_->is_named } kids($inner[0]);
  return !!($expr && $HASH_LIKE{$expr->type});
}

sub _in_deref_block ($n) {
  my $block = $n->parent;
  return !!0 if !$block || $block->type ne 'block' || !$block->parent;
  return $block->parent->type =~ /^(?:varname|\w+_deref_expression)$/;
}

# --- lists -------------------------------------------------------------------

# Splits list children into items at commas; `=>` keeps key and value in
# one item. Comments go before the next item (own line) or after the
# previous one (same line).
sub list_items ($self, @nodes) {
  @nodes = map { $_->type eq 'list_expression' ? kids($_) : $_ } @nodes;
  my @items;
  my $cur;
  my $last_tok;
  my @leading;
  my $trailing_comma = !!0;
  my $prev;
  my $blank = !!0;
  for my $k (@nodes) {
    # A blank line before an item (or its comments) is kept, as in Prettier.
    $blank = 1
      if $prev && !$cur && !@leading && $k->start_row > last_row($prev) + 1;
    $prev = $k;
    if (is_tok($k, ',')) {
      if ($cur) {
        push @items, $cur;
        $cur = undef;
      }
      $trailing_comma = 1;
      $last_tok = $k;
      next;
    }
    if (is_tok($k, '=>')) {
      die { unformattable => 'list with empty element' } if !$cur;
      push @{$cur->{parts}}, undef;
      $last_tok = $k;
      next;
    }
    if ($k->type eq 'comment') {
      my $same_line = $last_tok && $k->start_row == last_row($last_tok);
      if ($same_line && !$cur && @items) {
        push @{$items[-1]{trailing}}, $k->text;
      } elsif ($same_line && $cur && defined $cur->{parts}[-1]) {
        push @{$cur->{trailing}}, $k->text;
      } elsif ($cur) {
        die { unformattable => 'comment inside a list element' };
      } else {
        push @leading, $k->text;
      }
      next;
    }
    $trailing_comma = !!0;
    if ($cur && defined $cur->{parts}[-1]) {
      die { unformattable => 'list elements without separator' };
    }
    if (!$cur) {
      $cur = {
        parts => [undef],
        leading => [splice @leading],
        trailing => [],
        blank => $blank,
      };
      $blank = !!0;
    }
    $cur->{parts}[-1] = $k;
    $last_tok = $k;
  }
  push @items, $cur if $cur;
  if (@items && grep { !defined } @{$items[-1]{parts}}) {
    die { unformattable => 'list ends with =>' };
  }
  return {
    items => \@items,
    dangling => \@leading,
    trailing_comma => $trailing_comma,
  };
}

sub item_doc ($self, $item, $expand_last = !!0) {
  my @parts = @{$item->{parts}};
  # Hugged, only the last part may break: `KEY => sub {` stays on one line.
  my @docs = map {
    $expand_last ? flat_doc($self->fmt($_)) : $self->fmt($_)
  } @parts[0 .. $#parts - 1];
  push @docs,
    $expand_last ? $self->expanded($parts[-1]) : $self->fmt($parts[-1]);
  return join_docs(' => ', @docs);
}

# A huggable node printed in its broken form, for "last argument
# expansion": foo($x, sub {\n ...\n}) instead of breaking every argument.
sub expanded ($self, $n) {
  return $self->anon_sub($n, break => 1)
    if $n->type eq 'anonymous_subroutine_expression';
  return $self->delimited($n, break => 1);
}

sub _huggable_item ($item) {
  my $last = $item->{parts}[-1];
  return !!0 if !$HUGGABLE{$last->type};
  # [] and {} have nothing to expand
  return $last->type eq 'anonymous_subroutine_expression' ||
    $last->child_count > 2;
}

# As Prettier: the last item expands, unless the one before it is of the
# same kind, ([1, 2], [3, 4]), which would then look unlike it
sub _hugs_last (@items) {
  return !!0 if !_huggable_item($items[-1]);
  return !!1 if @items < 2 || @{$items[-2]{parts}} != 1;
  return $items[-2]{parts}[0]->type ne $items[-1]{parts}[-1]->type;
}

# open + items + close, Prettier style: flat if it fits, else one item
# per line with a trailing comma.
sub list_doc ($self, $open, $close, $nodes, %opt) {
  my $l = $self->list_items(@$nodes);
  my @items = @{$l->{items}};
  my @dangling = @{$l->{dangling}};
  return "$open$close" if !@items && !@dangling;

  my $comments =
    @dangling || grep { @{$_->{leading}} || @{$_->{trailing}} } @items;
  # After `map {...} @x` too: reparsed, the comma ends map's list, which
  # means the same and prints the same (a bare list drops its own).
  my $trailing =
    $opt{trailing_comma} && $self->{trailing_comma} ? if_break(',') : '';
  my $pad = $opt{spaced} ? line() : softline();

  my @docs = map { $self->item_doc($_) } @items;
  my @body;
  for my $i (0 .. $#items) {
    push @body, softline() if $i && $items[$i]{blank};
    push @body, map { [$_, hardline()] } @{$items[$i]{leading}};
    push @body, $docs[$i];
    push @body, $i < $#items ? ',' : $trailing;
    push @body,
      map { (line_suffix(" $_"), break_parent()) } @{$items[$i]{trailing}};
    push @body, line() if $i < $#items;
  }
  push @body, map { [hardline(), $_] } @dangling;
  my $broken = group(
    [$open, indent([$pad, @body]), $pad, $close],
    break => !!$opt{break},
  );

  return $broken
    if $comments || !$opt{hug} || $opt{break} || !_hugs_last(@items);
  return $broken if grep { will_break($_) } @docs[0 .. $#docs - 1];

  my $sp = $opt{spaced} ? ' ' : '';
  my @init = map { ($_, ', ') } @docs[0 .. $#docs - 1];
  my $hugged = $self->item_doc($items[-1], !!1);
  return conditional_group(
    [$open, $sp, @init, $docs[-1], $sp, $close],
    [$open, $sp, @init, group($hugged, break => !!1), $sp, $close],
    group([$open, indent([$pad, @body]), $pad, $close], break => !!1),
  );
}

# A list without delimiters after its head (`die`, `use Module`, `map
# {...}`): head and items on one line if they fit, else one item per line,
# the first beside the head (a head alone on its line reads like a
# statement of its own), without a trailing comma: there is no closing
# delimiter. A single item breaks itself.
sub bare_list_doc ($self, $head, $nodes) {
  my $l = $self->list_items(@$nodes);
  my @items = @{$l->{items}};
  die { unformattable => 'comment in a list without parentheses' }
    if @{$l->{dangling}} ||
      grep { @{$_->{leading}} || @{$_->{trailing}} } @items;
  return $head if !@items;
  my @docs = map { $self->item_doc($_) } @items;
  my $broken = sub (%opt) {
    my ($first, @rest) = @docs;
    return [$head, ' ', $first] if !@rest;
    my $beside = group(
      [
        $head,
        ' ',
        $first,
        ',',
        indent([line(), join_docs([',', line()], @rest)]),
      ],
      %opt,
    );
    return $beside
      if $SHORT{$items[0]{parts}[0]->type} || @{$items[0]{parts}} > 1;
    # A first item that would break leaves the rest hanging below its
    # closing line: then all items go below the head
    return conditional_group(
      [$head, ' ', join_docs(', ', @docs)],
      [
        $head,
        ' ',
        flat_doc($first),
        group(
          [',', indent([line(), join_docs([',', line()], @rest)])],
          break => !!1,
        ),
      ],
      group(
        [$head, indent([line(), join_docs([',', line()], @docs)])],
        break => !!1,
      ),
    );
  };
  # map {...} LIST with a block that breaks: the flat alternatives below
  # would measure only up to its first line break, so the list goes on its
  # closing line and breaks there on its own
  if (will_break($head)) {
    my ($first, @rest) = @docs;
    return [
      $head,
      ' ',
      group([
        $first,
        @rest ? (',', indent([line(), join_docs([',', line()], @rest)])) : (),
      ]),
    ];
  }
  if (_hugs_first(@items)) {
    my @tail = map { (', ', $_) } @docs[1 .. $#docs];
    return conditional_group(
      [$head, ' ', $docs[0], @tail],
      [$head, ' ', group($self->item_doc($items[0], !!1), break => !!1), @tail],
      $broken->(break => !!1),
    );
  }
  return $broken->() if !_hugs_last(@items);
  return $broken->() if grep { will_break($_) } @docs[0 .. $#docs - 1];
  my @init = map { ($_, ', ') } @docs[0 .. $#docs - 1];
  return conditional_group(
    [$head, ' ', @init, $docs[-1]],
    [$head, ' ', @init, group($self->item_doc($items[-1], !!1), break => !!1)],
    $broken->(break => !!1),
  );
}

# bless {...}, $class: the first item expands, the short rest follows its
# closing brace, like Prettier's setTimeout(function () {...}, 500)
sub _hugs_first (@items) {
  return @items > 1 &&
    @{$items[0]{parts}} == 1 &&
    _huggable_item($items[0]) &&
    !grep { @{$_->{parts}} > 1 || !$SHORT{$_->{parts}[0]->type} } @items[1 ..
      $#items];
}

# map {...} LIST, grep, sort, first {...} LIST, print {$fh} LIST: whether
# the node is such a stage, by its shape alone.
sub _is_stage ($n) {
  my @kids = kids($n);
  return !!0 if @kids < 2;
  my $t = $n->type;
  return $kids[1]->type eq 'block'
    if $t eq 'map_grep_expression' || $t eq 'sort_expression';
  return $kids[1]->type eq 'indirect_object'
    if $t eq 'ambiguous_function_call_expression';
  return !!0;
}

# A stage's head (keyword and block or object) and the list it applies to.
sub _stage ($self, $n) {
  my ($kw, $object, @rest) = kids($n);
  my $doc =
    $object->type eq 'block'
      ? $self->block($object, 'flat_keep')
      : $self->generic($object);
  return ([$self->generic_or_text($kw), ' ', $doc], \@rest);
}

# Stages applied to one another (sum0 map {...} grep {...} @x) read like a
# call chain and break like one: one stage per line.
sub stages ($self, $n) {
  my ($head, $rest) = $self->_stage($n);
  my @heads = ($head);
  while (@$rest == 1 && _is_stage($rest->[0])) {
    (my $h, $rest) = $self->_stage($rest->[0]);
    push @heads, $h;
  }
  return $self->bare_list_doc($head, $rest) if @heads == 1;
  # The list the chain starts from goes on a line of its own, too
  my $l = $self->list_items(@$rest);
  die { unformattable => 'comment in a list without parentheses' }
    if @{$l->{dangling}} ||
      grep { @{$_->{leading}} || @{$_->{trailing}} } @{$l->{items}};
  my @docs = map { $self->item_doc($_) } @{$l->{items}};
  push @heads, group(join_docs([',', line()], @docs)) if @docs;
  my ($first, @more) = @heads;
  return group([$first, indent([map { (line(), $_) } @more])]);
}

# Children strictly between the first $open and the last $close token.
sub inside ($n, $open, $close) {
  my @kids = kids($n);
  my ($from) = grep { is_tok($kids[$_], $open) } 0 .. $#kids;
  my ($to) = grep { is_tok($kids[$_], $close) } reverse 0 .. $#kids;
  return if !defined $from || !defined $to || $to <= $from;
  return @kids[$from + 1 .. $to - 1];
}

sub delimited ($self, $n, %opt) {
  my ($open, $close, %style) =
    $n->type eq 'anonymous_hash_expression'
      ? ('{', '}', spaced => $self->{bracket_spacing})
      : ('[', ']');
  my @kids = kids($n);
  my $prefix = '';
  # `+{` and friends: keep whatever precedes the delimiter
  while (@kids && !is_tok($kids[0], $open)) {
    $prefix .= shift(@kids)->text;
  }
  my @inner = inside($n, $open, $close);
  return [
    $prefix,
    $self->list_doc($open, $close, \@inner, %style, trailing_comma => 1, %opt),
  ];
}

$PRINTER{anonymous_array_expression} = sub ($self, $n) { $self->delimited($n) };
$PRINTER{anonymous_hash_expression} = sub ($self, $n) { $self->delimited($n) };

my %HUGS_PARENS = map { $_ => 1 } qw(
  binary_expression lowprec_logical_expression equality_expression
  relational_expression conditional_expression function_call_expression
  method_call_expression anonymous_array_expression anonymous_hash_expression
  anonymous_subroutine_expression
);

$PRINTER{parenthesized_expression} = sub ($self, $n) {
  my @inner = inside($n, '(', ')');
  my $is_list = grep { $_->type eq 'list_expression' } @inner;
  # Grouping parentheses hug an operator chain or what delimits itself
  return ['(', $self->fmt($inner[0]), ')']
    if @inner == 1 && $HUGS_PARENS{$inner[0]->type};
  return $self->list_doc(
    '(',
    ')',
    \@inner,
    trailing_comma => $is_list,
    hug => 1,
  );
};

$PRINTER{signature} = sub ($self, $n) {
  return $self->list_doc('(', ')', [inside($n, '(', ')')], trailing_comma => 1);
};

# --- calls -------------------------------------------------------------------

sub _args ($self, $n) {
  my @inner = inside($n, '(', ')');
  return $self->list_doc('(', ')', \@inner, trailing_comma => 1, hug => 1);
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
  return [(map { $self->generic_or_text($_) } @head), $self->_args($n)];
};

sub generic_or_text ($self, $n) {
  return $n->child_count ? $self->generic($n) : $n->text;
}

# `name LIST` without parentheses (print, die, push, has, ...).
$PRINTER{ambiguous_function_call_expression} = sub ($self, $n) {
  my @kids = kids($n);
  return $self->stages($n) if _is_stage($n);
  my $name = shift @kids;
  return $self->bare_list_doc($self->generic_or_text($name), \@kids);
};

# Method chains. Up to two calls (three after a short receiver such as
# $self or a class name) stay on one line; longer chains that do not fit
# put each ->call on its own line.
$PRINTER{method_call_expression} = sub ($self, $n) {
  my @segs;
  my $head = $n;
  while ($head->type eq 'method_call_expression') {
    my @kids = kids($head);
    return $self->generic($n) if grep { $_->type eq 'comment' } @kids;
    my $inv = shift @kids;
    my $arrow = shift @kids;
    my $method = shift @kids;
    my $seg = ['->', $self->generic_or_text($method)];
    push @$seg, $self->_args($head) if @kids;
    unshift @segs, { doc => $seg, args => [inside($head, '(', ')')] };
    $head = $inv;
  }
  my $head_doc = $self->fmt($head);
  my $short =
    ($head->type eq 'scalar' && length($head->text) <= 5) ||
    $head->type =~ /^(?:bareword|package|function)$/;
  my $cutoff = $short ? 3 : 2;
  my @seg_docs = map { $_->{doc} } @segs;
  my $one_line = [$head_doc, @seg_docs];
  return group($one_line) if @segs <= $cutoff;

  my @rest = @seg_docs;
  my @merged = $short ? (shift @rest) : ();
  my $expanded = [
    $head_doc,
    @merged,
    indent([hardline(), join_docs(hardline(), @rest)]),
  ];
  my $complex_args = grep {
    grep { !_simple_argument($_) } @{$_->{args}}
  } @segs;
  return group($expanded) if $complex_args;
  return conditional_group($one_line, $expanded);
};

# As Prettier's isSimpleCallArgument: a chain whose calls take only these
# may stay on one line
my %SIMPLE_CONTAINER = map { $_ => 1 } qw(
  anonymous_array_expression anonymous_hash_expression list_expression
);

sub _simple_argument ($n, $depth = 0) {
  my $t = $n->type;
  return !!1 if !$n->is_named || $SHORT{$t} || $t eq 'comment';
  return !!0 if !$SIMPLE_CONTAINER{$t} || $depth > 2;
  return !grep { !_simple_argument($_, $depth + 1) } kids($n);
}

# --- operators -------------------------------------------------------------

sub _operator ($n) {
  my ($op) = grep { !$_->is_named } kids($n);
  return $op ? $op->text : '';
}

# Operands and operators of a chain of one precedence level. A comment
# goes after the operand on its line, or before the next operand when on a
# line of its own.
sub _flatten_binary ($self, $n, $level, $out) {
  my ($l, @rest) = kids($n);
  my @comments = grep { $_->type eq 'comment' } @rest;
  my ($op, $r) = grep { $_->type ne 'comment' } @rest;
  if (
    ($l->type eq 'binary_expression' ||
      $l->type eq 'lowprec_logical_expression') &&
    ($PRECEDENCE{_operator($l)} // -1) == $level
  ) {
    $self->_flatten_binary($l, $level, $out);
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
sub _ends_in_block ($n) {
  while ($n) {
    return !!1 if $n->type =~ /^(?:eval|do)_expression$/;
    $n = (kids($n))[-1];
  }
  return !!0;
}

# a && b && c: one group, broken after each operator.
sub binary ($self, $n) {
  my @kids = grep { $_->type ne 'comment' } kids($n);
  return $self->generic($n) if @kids != 3;
  my $op = $kids[1]->text;
  my $level = $PRECEDENCE{$op};
  return $self->generic($n) if !defined $level;
  my @flat;
  $self->_flatten_binary($n, $level, \@flat);
  my $first = shift @flat;
  # eval { ... } or do { ... }: the block ends its line anyway
  if (@flat == 2 && _ends_in_block($kids[0]) && will_break($first)) {
    return [$first, " $flat[0] ", $flat[1]];
  }
  my @rest;
  while (@flat) {
    my ($o, $operand) = splice @flat, 0, 2;
    push @rest, " $o", line(), $operand;
  }
  my $parent = $n->parent;
  my $no_indent =
    $parent &&
    $parent->type =~
      /^(?:assignment_expression|conditional_statement|elsif|loop_statement)$/;
  return group([$first, $no_indent ? @rest : indent(\@rest)]);
}

$PRINTER{binary_expression} = \&binary;
$PRINTER{lowprec_logical_expression} = \&binary;
$PRINTER{equality_expression} = \&binary;
$PRINTER{relational_expression} = \&binary;

my %BREAKS_ITSELF = map { $_ => 1 } qw(
  anonymous_hash_expression anonymous_array_expression
  anonymous_subroutine_expression function_call_expression
  method_call_expression parenthesized_expression map_grep_expression
  sort_expression do_expression eval_expression
  ambiguous_function_call_expression string_literal
  interpolated_string_literal quoted_word_list
);

# lhs = rhs. Values that break in their own way (calls, literals) follow
# the operator; anything else moves below it when it does not fit.
$PRINTER{assignment_expression} = sub ($self, $n) {
  my @kids = kids($n);
  return $self->generic($n) if @kids != 3;
  my ($l, $op, $r) = @kids;
  # Prettier rarely breaks the left side; Perl's are short lists at most
  my $lhs = flat_doc($self->fmt($l));
  my $rhs = $self->fmt($r);
  if ($BREAKS_ITSELF{$r->type}) {
    # Prettier's "fluid" layout: break after the operator only if not even
    # the first line of the value fits beside it.
    my $id = group_id();
    return group([
      $lhs,
      ' ',
      $op->text,
      group(indent(line()), id => $id),
      indent_if_break($rhs, $id),
    ]);
  }
  return group([$lhs, ' ', $op->text, group(indent([line(), $rhs]))]);
};

# A chain of conditionals breaks as a whole, each nested one indented
# below the `:` it follows (Prettier 3.1+).
$PRINTER{conditional_expression} = sub ($self, $n) {
  group($self->_conditional_parts($n));
};

sub _conditional_parts ($self, $n) {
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

# EXPR if COND: the modifier moves to the next line when it does not fit.
sub postfix ($self, $n) {
  my @kids = kids($n);
  return $self->generic($n) if @kids != 3;
  my ($e, $kw, $c) = @kids;
  my $expr = $self->fmt($e);
  # foo(sub {\n ...\n}) if COND: the modifier follows the closing line
  return [$expr, ' ', $kw->text, ' ', $self->fmt($c)] if will_break($expr);
  return group([$expr, indent([line(), $kw->text, ' ', $self->fmt($c)])]);
}
$PRINTER{postfix_conditional_expression} = \&postfix;
$PRINTER{postfix_loop_expression} = \&postfix;
$PRINTER{postfix_for_expression} = \&postfix;

$PRINTER{return_expression} = sub ($self, $n) {
  my @kids = kids($n);
  return 'return' if @kids == 1;
  return $self->bare_list_doc('return', [@kids[1 .. $#kids]]) if @kids >= 2;
};

$PRINTER{expression_statement} = sub ($self, $n) {
  return [map { $self->fmt($_) } kids($n)];
};

# --- declarations and control flow -----------------------------------------

# Signature (or prototype) and attributes after `sub`/`sub NAME`.
sub _sub_parts ($self, $n, $mode, %opt) {
  my @out;
  for my $k (kids($n)) {
    my $t = $k->type;
    if    ($t eq 'block')     { push @out, ' ', $self->block($k, $mode, %opt) }
    elsif ($t eq 'signature') {
      # A hugged sub keeps its signature on the line, like Prettier's
      # parameters of a hugged function: if it does not fit, nothing is hugged.
      push @out, ' ', $opt{break} ? flat_doc($self->fmt($k)) : $self->fmt($k);
    }
    elsif (!@out && !$k->is_named) { push @out, $k->text }    # sub, method
    elsif (is_tok($k, ':'))   { push @out, ' :' }
    elsif ($t eq 'attrlist')  { push @out, $k->text }
    else                      { push @out, ' ', $self->fmt($k) }
  }
  return \@out;
}

sub anon_sub ($self, $n, %opt) {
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
sub _conditional ($self, $n) {
  my @out;
  my @kids = kids($n);
  while (my $k = shift @kids) {
    my $t = $k->type;
    if (is_tok($k, '(')) {
      my @cond;
      push @cond, shift @kids while @kids && !is_tok($kids[0], ')');
      shift @kids;
      die { unformattable => 'condition' } if @cond != 1;
      push @out,
        ' ',
        group([
          '(',
          indent([softline(), $self->fmt($cond[0])]),
          softline(),
          ')',
        ]);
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
$PRINTER{conditional_statement} = \&_conditional;
$PRINTER{elsif} = \&_conditional;
$PRINTER{else} = \&_conditional;

$PRINTER{loop_statement} = \&_conditional;

$PRINTER{map_grep_expression} = sub ($self, $n) {
  return $self->generic($n) if !_is_stage($n);
  return $self->stages($n);
};
$PRINTER{sort_expression} = $PRINTER{map_grep_expression};

sub _kw_block ($self, $n) {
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

1;
