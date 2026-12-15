package Perlier::Format::Statements;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# Statement lists and blocks: one statement per line, comments and POD
# among them, the bodies of their heredocs, and the statements kept as
# written (parse errors, perlier-ignore, those the caller names). A role of
# Perlier::Formatter: its methods are the formatter's.

use Exporter 'import';
use List::Util ();
our @EXPORT_OK = qw(heredoc_positions);

use Perlier::Doc qw(:all);
use Perlier::Format::Node qw(
  key kids is_tok last_row written lines line_directive data_start
  last_body_after
);
use Perlier::Format::Literal qw(%VERBATIM multiline_literal);

my %PRINTER;

# Original text of a node (or of a range of nodes). Re-indented when no
# multi-line literal lies within, else kept byte for byte.
sub verbatim($self, $first, $last = $first, $reason = 'verbatim') {
  my $text = written(
    $self->{src},
    $first,
    $last,
    keep_space => $reason eq 'pod',
  );
  push @{$self->{verbatim}}, [$reason, lines($self->{src}, $first, $last)];
  push @{$self->{written}}, [$first->start_char, $last->end_char];
  return $text if $text !~ /\n/;
  my $multiline_literal = !!0;
  for my $node ($first == $last ? ($first) : ($first->parent)) {
    $multiline_literal = 1 if _has_multiline_literal($node, $first, $last);
  }
  # Kept for failing formatted: its literals may be what the grammar misread
  return $text if $multiline_literal || $reason eq 'left as written';

  my @lines = split /\n/, $text, -1;
  my $col = $first->start_column;
  for my $l (@lines[1 .. $#lines]) {
    my ($lead) = $l =~ /^( *)/;
    my $cut = length $lead < $col ? length $lead : $col;
    $l = substr $l, $cut;
  }
  return join_docs(hardline(), @lines);
}

# A `# perlier-ignore` comment: the next statement stays as written, also
# with other comments between them
sub is_ignore($node) {
  return $node->type eq 'comment' && $node->text =~ /^#\s*perlier-ignore\b/;
}

sub _has_multiline_literal($node, $first, $last) {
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

# Where heredoc tokens and bodies start, in order: counted per statement by
# range, not by walking each statement's subtree again. The n-th body is
# the n-th token's, as perl reads them.
sub heredoc_positions($root) {
  my %at = (tokens => [], bodies => [], body => []);
  my @todo = ($root);
  while (my $x = shift @todo) {
    my $t = $x->type;
    push @{$at{tokens}}, $x->start_char
      if $t eq 'heredoc_token' || $t eq 'command_heredoc_token';
    if ($t eq 'heredoc_content') {
      push @{$at{bodies}}, $x->start_char;
      push @{$at{body}}, $x;
    }
    unshift @todo, $x->child_nodes;
  }
  return \%at;
}

# The body of heredoc token $n; undef where the grammar lost count
sub heredoc_body($self, $n) {
  my $at = $self->{heredocs};
  return undef if @{$at->{tokens}} != @{$at->{bodies}};
  my $i = _first_at($at->{tokens}, $n->start_char);
  my $body = $at->{body}[$i];
  return $body && $body->start_char > $n->end_char ? $body : undef;
}

# Whether the token of heredoc body $body lies before node $first
sub _token_before($self, $body, $first) {
  my $at = $self->{heredocs};
  return !!0 if @{$at->{tokens}} != @{$at->{bodies}};
  my $i = _first_at($at->{bodies}, $body->start_char);
  return $at->{tokens}[$i] < $first->start_char;
}

# Whether a blank line lies between nodes $prev and $k, besides the lines
# of the heredoc bodies there
sub blank_line_between($self, $prev, $k) {
  my $at = $self->{heredocs};
  my $rows = 0;
  for my $i (
    _first_at($at->{bodies}, $prev->end_char) ..
      _first_at($at->{bodies}, $k->start_char) - 1,
  ) {
    my $body = $at->{body}[$i];
    $rows += $body->end_row - $body->start_row + 1;
  }
  return $k->start_row - $rows > last_row($prev) + 1;
}

# The statements from $kids->[$i] on that the bodies of its heredocs end:
# the index of the last of them, undef if any lies outside this list.
# Bodies are found by their tokens: a block's statements may hold tokens
# whose bodies are elsewhere.
sub _heredoc_cluster($self, $kids, $i) {
  my $at = $self->{heredocs};
  return undef if @{$at->{tokens}} != @{$at->{bodies}};
  my %index = map { $kids->[$_]->start_char => $_ } $i .. $#$kids;
  my $end = $i;
  for (my $j = $i; $j <= $end; $j++) {
    my $k = $kids->[$j];
    next if !$k->is_named || $k->type eq 'heredoc_content';
    for my $t (
      _first_at($at->{tokens}, $k->start_char) ..
        _first_at($at->{tokens}, $k->end_char) - 1,
    ) {
      my $body = $at->{bodies}[$t];
      next if $body < $k->end_char;
      my $last = $index{$body} // return undef;
      $end = $last if $last > $end;
    }
  }
  return $end;
}

# __END__ / __DATA__ $eof: the data after it (see data_start), byte for
# byte, is the tail; returns the rest of its own line, which ends as the
# code's lines do
sub _data_after($self, $eof) {
  my ($line) =
    substr($self->{src}, $eof->end_char) =~ /\A([^\n]*?)\r?(?:\n|\z)/;
  $self->{tail} = substr $self->{src}, data_start($eof, $self->{src});
  push @{$self->{verbatim}}, [
    '__END__',
    $eof->start_row + 1,
    $eof->tree->root_node->end_row + 1,
  ];
  return $line;
}

# Whether the statements of a cluster, $kids->[$from .. $to], can all be
# formatted, with their heredoc bodies after the lines of their tokens:
# then none of them may be kept as written, which would print bodies the
# others print, too. Nor may what the grammar could not read follow: it
# would be kept as written with the statement before it.
sub _formattable_cluster($self, $kids, $from, $to, $ignored) {
  return !!0 if $ignored;
  my $next = List::Util::first { !is_tok($_, ';') } @$kids[$to + 1 .. $#$kids];
  return !!0 if $next && ($next->type eq 'ERROR' || $next->is_missing);
  for my $k (@$kids[$from .. $to]) {
    next if !$k->is_named || $k->type eq 'heredoc_content';
    if ($k->type eq 'comment') {
      return !!0 if is_ignore($k);
      next;
    }
    # __END__ on the line of a token, its body below: printed after it
    next if $k->type eq 'eof_marker';
    return !!0
      if $k->type =~ /\A(?:ERROR|pod)\z/ ||
        $k->is_missing ||
        $self->{keep}{key($k)} ||
        !$self->_heredoc_safe($k);
  }
  return !!1;
}

# Whether statement $k with heredocs formats with each body after the
# line of its token. A line break inside a literal is none the printer
# knows of: a body would follow it too late. The statements of a block
# with several start on lines of their own, after any body pending.
sub _heredoc_safe($self, $k) {
  my $doc = eval { $self->fmt($k) };
  if (!defined $doc) {
    die $@ if ref $@ ne 'HASH';
    return !!0;
  }
  my @todo = ($k);
  while (my $n = shift @todo) {
    next
      if $n->start_row == $n->end_row ||
        $n->type eq 'heredoc_content' ||
        ($n->type eq 'block' && (grep { $_->is_named } kids($n)) > 1);
    return !!0 if multiline_literal($n);
    push @todo, $n->child_nodes;
  }
  my %printed = map { $_ => 1 } _after_line_ids($doc);
  my ($from, $to) = ($k->start_char, $k->end_char);
  my @written =
    grep { $_->[0] >= $from && $_->[1] <= $to } @{$self->{written} // []};
  my $at = $self->{heredocs};
  for my $i (
    _first_at($at->{tokens}, $from) .. _first_at($at->{tokens}, $to) - 1,
  ) {
    my $token = $at->{tokens}[$i];
    next if $printed{$token};
    # Inside a statement of it kept as written together with its body
    my $body = $at->{bodies}[$i] // return !!0;
    return !!0 if !grep { $_->[0] <= $token && $body < $_->[1] } @written;
  }
  return !!1;
}

# The ids of the after_line texts in a doc. Docs share parts: each is
# looked at once.
sub _after_line_ids($doc) {
  my (@ids, %seen);
  my @todo = ($doc);
  while (@todo) {
    my $d = pop @todo;
    next if !ref $d || $seen{$d}++;
    if (ref $d eq 'ARRAY') {
      push @todo, @$d;
      next;
    }
    push @ids, $d->{id} if $d->{t} eq 'after_line';
    push @todo, grep { defined } @$d{qw(c brk flat)};
    push @todo, @{$d->{parts}} if $d->{parts};
    push @todo, @{$d->{states}} if $d->{states};
  }
  return @ids;
}

sub _heredoc_balance($self, $n) {
  my ($from, $to) = ($n->start_char, $n->end_char);
  return map { _count_between($self->{heredocs}{$_}, $from, $to) } qw(
    tokens bodies
  );
}

# How many of the sorted @$at lie in [$from, $to)
sub _count_between($at, $from, $to) {
  return _first_at($at, $to) - _first_at($at, $from);
}

sub _first_at($at, $pos) {
  my ($lo, $hi) = (0, scalar @$at);
  while ($lo < $hi) {
    my $mid = ($lo + $hi) >> 1;
    $at->[$mid] < $pos ? ($lo = $mid + 1) : ($hi = $mid);
  }
  return $lo;
}

# Statement lists of a file or block: one statement per line, at most one
# blank line kept between them, comments attached to the line they were on.
# kids: only these of its children.
sub statements($self, $n, %opt) {
  my @kids = $opt{kids} ? @{$opt{kids}} : $n->child_nodes;
  if (!$opt{kids} && $n->type ne 'source_file') {
    shift @kids if @kids && is_tok($kids[0], '{');
    pop @kids if @kids && $kids[-1]->type eq '}';
  }
  shift @kids if $opt{skip_first_comment};
  my @items; # { doc, first, last, kind }
  my $ignore_next = !!0;
  # Up to this index, bodies are printed with their tokens
  my $cluster_end = -1;
  my $i = 0;
  while ($i < @kids) {
    my $k = $kids[$i++];
    my $type = $k->type;

    # A body printed with its token: of a statement here, or of one that
    # holds this block, its token before the block
    if (
      $type eq 'heredoc_content' &&
      ($i - 1 <= $cluster_end || $self->_token_before($k, $n))
    ) {
      # Blank lines after it are counted from its end
      $items[-1]{last} = $k if @items;
      next;
    }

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
          doc => [$self->_own_line_comment($k)],
          first => $k,
          last => $k,
          kind => 'comment',
        };
      }
      $ignore_next = 1 if is_ignore($k);
      next;
    }
    if ($type eq 'pod') {
      my $doc = $self->verbatim($k, $k, 'pod');
      if (
        !$opt{kids} &&
        $k->end_char == length $self->{src} &&
        $k->text !~ /^=cut(?:[ \t\r][^\n]*)?\z/m
      ) {
        # Without =cut, POD runs to the end of the file: the blanks and line
        # ending (or none) of its last line are POD
        $self->{tail} = substr $self->{src}, $k->start_char;
        $doc = '';
      }
      push @items, {
        doc => [$doc],
        first => $k,
        last => $k,
        kind => 'pod',
      };
      next;
    }
    if ($type eq 'eof_marker') {
      push @items, {
        doc => [$k->text, $self->_data_after($k), hardline()],
        first => $k,
        last => $k,
        kind => 'pod',
      };
      last;
    }
    if ($type eq 'ERROR' || $k->is_missing) {
      # The fragment the grammar gave up on mostly continues the statement
      # before it: both stay as written, the rest of the block is formatted.
      my $first = $k;
      if (@items && $items[-1]{kind} eq 'stmt') {
        $first = (pop @items)->{first};
        # what was recorded inside it is superseded
        @{$self->{verbatim}} =
          grep { $_->[1] <= $first->start_row } @{$self->{verbatim}};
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

    # A statement whose heredoc bodies follow it: with the statements
    # that share its lines up to the last body, formatted, or else all
    # kept as written
    my ($tokens, $bodies) = $self->_heredoc_balance($k);
    if ($tokens > $bodies && $i - 1 > $cluster_end) {
      # Bodies outside the list are those of a statement that holds it
      my $end = $self->_heredoc_cluster(\@kids, $i - 1);
      if (
        defined $end &&
        $self->_formattable_cluster(\@kids, $i - 1, $end, $ignore_next)
      ) {
        $cluster_end = $end;
      } else {
        my $at = $i - 1;
        $i = ($end // $#kids) + 1;
        # __END__ on the line: as written up to it, or to the bodies below
        # it, which perl reads before the data
        if (
          my ($eof) = grep { $_->type eq 'eof_marker' } @kids[$at .. $i - 1]
        ) {
          my $body = last_body_after($eof);
          my $line = $self->_data_after($eof);
          push @items, {
            doc => [
              $self->verbatim($k, $body // $eof, 'heredoc'),
              $body ? () : $line,
              hardline(),
            ],
            first => $k,
            last => $body // $eof,
            kind => 'pod',
          };
          last;
        }
        my $last = $kids[$i - 1];
        # Its `;` below the terminator, which the grammar puts after the body
        $last = $kids[$i++] if $i < @kids && is_tok($kids[$i], ';');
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
    } elsif (
      $tokens &&
      $i - 1 > $cluster_end &&
      !$ignore_next &&
      !$self->{keep}{key($k)}
    ) {
      # Bodies of its own, inside it
      if (!$self->_heredoc_safe($k)) {
        push @items, {
          doc => [$self->verbatim($k, $k, 'heredoc')],
          first => $k,
          last => $k,
          kind => 'stmt',
          semi => !!1,
        };
        next;
      }
    }

    my ($doc, $kept);
    if ($ignore_next) {
      $doc = $self->verbatim($k, $k, 'perlier-ignore');
      $ignore_next = !!0;
    } elsif ($self->{keep}{key($k)}) {
      $doc = $self->verbatim($k, $k, 'left as written');
      $kept = 1;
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
      # as written: also without a semicolon
      semi => $kept || $type ne 'expression_statement',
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
    } elsif ($it->{kind} eq 'pod' && $n->type ne 'source_file') {
      # Off the block's first line, which is indented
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

# A `# line` directive keeps the column it was written in: perl reads it
# at column 0 only
sub _own_line_comment($self, $k) {
  return $k->text if !line_directive($k);
  my $line_start = rindex($self->{src}, "\n", $k->start_char - 1) + 1;
  my $lead = substr $self->{src}, $line_start, $k->start_char - $line_start;
  return $lead =~ /\A[ \t]*\z/ ? [trim(), $lead, $k->text] : $k->text;
}

# Blocks of statements. 'always': broken even with one statement (sub
# bodies, if/for/while, ...). 'flat_ok': one statement may stay on one line
# (anonymous subs, map/grep/sort, do/eval); its semicolon then follows the
# layout. 'flat_keep' is 'flat_ok' with the semicolon kept as written: in
# map/grep a block guessed as an expression would change meaning.
sub block($self, $n, $mode, %opt) {
  my @kids = kids($n);
  if (grep { $_->is_missing } @kids) {
    die { unformattable => 'parse error' };
  }
  my @inner =
    grep { !is_tok($_, '{') && !($_->type eq '}' && !$_->is_named) } @kids;
  return '{}' if !@inner;

  # map {; "$_" => 1 }: the leading semicolon tells perl this is no hash
  my $open = @inner > 1 && is_tok($inner[0], ';') ? '{;' : '{';
  shift @inner if $open eq '{;';
  my @stmts = grep { $_->is_named } @inner;
  my $hash =
    @stmts == 1 &&
    $stmts[0]->type eq 'block_statement' &&
    _maybe_hash($stmts[0]);
  # A heredoc body written inside the braces stays there
  my $one =
    @stmts == 1 &&
    ($stmts[0]->type eq 'expression_statement' || $hash) &&
    !grep { $_->type =~ /\A(?:comment|heredoc_content)\z/ } $n->child_nodes;
  # Hugged (expanded), the block is broken, but its one statement keeps the
  # semicolon rules of the flat form
  if ($mode ne 'always' && $one) {
    my $semi = grep { is_tok($_, ';') } @inner;
    # sub { { a => 1 } }: a semicolon after the hash would read as a block's
    $mode = 'flat_keep'
      if $hash || (kids($stmts[0]))[0]->type eq 'anonymous_hash_expression';
    my $stmt = $self->fmt($stmts[0]);
    my $end = $mode eq 'flat_keep' ? ($semi ? ';' : '') : if_break(';', '');
    return group(
      [$open, indent([line(), $stmt, $end]), line(), '}'],
      break => !!$opt{expanded},
    );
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
sub _maybe_hash($n) {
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

sub _in_deref_block($n) {
  my $block = $n->parent;
  return !!0 if !$block || $block->type ne 'block' || !$block->parent;
  return $block->parent->type =~ /^(?:varname|\w+_deref_expression)$/;
}

$PRINTER{expression_statement} = sub ($self, $n) {
  return [map { $self->fmt($_) } kids($n)];
};

# This module's rules, by node type, for Perlier::Formatter's dispatch
sub printers() {
  return %PRINTER;
}

# The types among them whose printers place comments among their children
# themselves
sub comment_aware() {
  return qw(block block_statement);
}

1;
