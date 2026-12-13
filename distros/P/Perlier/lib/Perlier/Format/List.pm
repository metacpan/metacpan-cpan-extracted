package Perlier::Format::List;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# Lists in delimiters: items split at commas with their comments, one per
# line when they do not fit, with a trailing comma; the last item hugged
# where Prettier would. A role of Perlier::Formatter: its methods are the
# formatter's.

use Exporter 'import';
our @EXPORT_OK = qw(
  huggable_item block_like_braces written_broken ONE_PER_LINE HUG_LAST HUG_FIRST
  LEAD_BLOCK AFTER_CLOSING_LINE PLAIN
);

use Perlier::Doc qw(:all);
use Perlier::Format::Node qw(key kids is_tok last_row inside);
use Perlier::Format::Literal qw(
  multiline_literal holds_multiline_literal qw_parts
);
use Perlier::Format::Call qw(%SHORT is_call is_stage lone_block_call);
use Perlier::Format::Binary qw(%CHAIN);

my %PRINTER;

# How a list lays out when it does not fit on one line; list_tactic
# decides it for every list.
use constant {
  # comments among the items: one item per line
  ONE_PER_LINE => 'one_per_line',
  # the list must break (written broken, expanded by its parent): one item
  # per line
  ALL_BROKEN => 'all_broken',
  # the last item expands: f($x, sub {\n...\n})
  HUG_LAST => 'hug_last',
  # the first item expands, the short rest follows: bless {\n...\n}, $class
  HUG_FIRST => 'hug_first',
  # the block stays with its head, the rest goes below: dies {...}, qr//
  LEAD_BLOCK => 'lead_block',
  # the head ends in a broken block, the list follows its closing line:
  # map {\n...\n} LIST
  AFTER_CLOSING_LINE => 'after_closing_line',
  # on one line, else one item per line
  PLAIN => 'plain',
  # numbers: as many per line as fit, as Prettier's concise arrays
  FILL => 'fill',
};

my %HUGGABLE = map { $_ => 1 } qw(
  anonymous_subroutine_expression anonymous_hash_expression
  anonymous_array_expression quoted_word_list
);

# Splits list children into items at commas; `=>` keeps key and value in
# one item. Comments go before the next item (own line) or after the
# previous one (same line).
sub list_items($self, @nodes) {
  @nodes = map { $_->type eq 'list_expression' ? kids($_) : $_ } @nodes;
  my @items;
  my $cur;
  my $last_tok;
  my @leading;
  my $trailing_comma = !!0;
  my $prev;
  my $blank = !!0;
  for my $i (0 .. $#nodes) {
    my $k = $nodes[$i];
    # A blank line before an item (or its comments) is kept, as in Prettier.
    $blank = 1
      if $prev && !$cur && !@leading && $self->blank_line_between($prev, $k);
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
      # One trailing comment per item: a later one, after a comma on a line
      # of its own, would join it on the item's line
      my $after = !$cur && @items ? $items[-1] : $cur;
      my $same_line =
        $last_tok &&
        $k->start_row == last_row($last_tok) &&
        !($after && @{$after->{trailing}});
      if ($same_line && !$cur && @items) {
        push @{$items[-1]{trailing}}, $k->text;
      } elsif ($same_line && $cur && defined $cur->{parts}[-1]) {
        push @{$cur->{trailing}}, $k->text;
      } elsif (
        $cur &&
        defined $cur->{parts}[-1] &&
        _ends_item(@nodes[$i + 1 .. $#nodes])
      ) {
        # Below an item without its comma: the comma goes before it
        push @items, $cur;
        $cur = undef;
        push @leading, $k->text;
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

# Whether only comments come before the next comma or the list's end
sub _ends_item(@rest) {
  my ($next) = grep { $_->type ne 'comment' } @rest;
  return !$next || is_tok($next, ',');
}

# As Prettier's quoteProps "as-needed": => quotes a name on its left, so
# quotes around one go. Only in hashes, as Prettier only in objects: the
# first argument of a call, `it 'works' => sub {...}`, is a string. Not
# around numbers: '1' is a string, 1 is not, which a list shows, as in
# JSON. __END__ and __DATA__ would end the code to the grammar.
sub _bare_key($n) {
  return undef if $n->type !~ /\A(?:interpolated_)?string_literal\z/;
  my $list = $n->parent;
  my $holder = $list && $list->type eq 'list_expression' && $list->parent;
  return undef
    if !$holder ||
      $holder->type !~ /\A(?:anonymous_hash|parenthesized)_expression\z/;
  my ($open, $content, $close) = $n->child_nodes;
  return undef
    if !$close ||
      $n->child_count != 3 ||
      $open->text !~ /\A['"]\z/ ||
      $content->type ne 'string_content';
  my $name = $content->text;
  return undef
    if $name !~ /\A[A-Za-z_]\w*\z/a || $name =~ /\A__(?:END|DATA)__\z/;
  return $name;
}

sub item_doc($self, $item, $expand_last = !!0) {
  my @parts = @{$item->{parts}};
  my $key = sub ($n) { _bare_key($n) // $self->fmt($n) };
  if (!$expand_last && @parts == 2 && $CHAIN{$parts[1]->type}) {
    return [
      $key->($parts[0]),
      ' =>',
      group(indent([line(), $self->fmt($parts[1])])),
    ];
  }
  # Hugged, only the last part may break: `KEY => sub {` stays on one line.
  my @docs = map {
    $expand_last ? flat_doc($key->($_)) : $key->($_)
  } @parts[0 .. $#parts - 1];
  push @docs,
    $expand_last ? $self->expanded($parts[-1]) : $self->fmt($parts[-1]);
  return join_docs(' => ', @docs);
}

# A huggable node printed in its broken form, for "last argument
# expansion": foo($x, sub {\n ...\n}) instead of breaking every argument.
sub expanded($self, $n) {
  return $self->fmt($n) if multiline_literal($n);
  my $t = $n->type;
  return $self->anon_sub($n, expanded => 1)
    if $t eq 'anonymous_subroutine_expression';
  return $self->word_list($n, expanded => 1) if $t eq 'quoted_word_list';
  return ($self->stage_head($n, expanded => 1))[0] if lone_block_call($n);
  return $self->delimited($n, expanded => 1);
}

sub huggable_item($item) {
  my $last = $item->{parts}[-1];
  return !!1 if multiline_literal($last);
  my $t = $last->type;
  return !!0 if !$HUGGABLE{$t};
  return !!1 if $t eq 'anonymous_subroutine_expression';
  # [], {} and qw() have nothing to expand
  if ($t eq 'quoted_word_list') {
    my $qw = qw_parts($last);
    return !!($qw && @{$qw->{words}});
  }
  return $last->child_count > 2;
}

# As Prettier's isConciselyPrintedArray: two numbers or more, signed or
# not, and comments only on lines of their own: one after an item would
# end up after the last item of its filled line
sub _numbers(@items) {
  return @items > 1 && !grep {
    @{$_->{trailing}} || @{$_->{parts}} > 1 || !_number($_->{parts}[0])
  } @items;
}

sub _number($n) {
  return !!1 if $n->type eq 'number';
  my ($sign, $number, @more) = kids($n);
  return (
    $n->type eq 'unary_expression' &&
    !@more &&
    $sign->text =~ /\A[-+]\z/ &&
    $number &&
    $number->type eq 'number'
  );
}

# As Prettier: the last item expands, unless the one before it is of the
# same kind, ([1, 2], [3, 4]), which would then look unlike it, or it is
# an array of numbers after others, which would hide them in its fill
sub _hugs_last($self, @items) {
  return !!0 if !huggable_item($items[-1]);
  return !!1 if @items < 2;
  my $last = $items[-1]{parts}[-1];
  return !!0
    if $last->type eq 'anonymous_array_expression' &&
      _numbers(@{$self->list_items(inside($last, '[', ']'))->{items}});
  return !!1 if @{$items[-2]{parts}} != 1;
  return $items[-2]{parts}[0]->type ne $last->type;
}

# The grammar reads `like dies {...}, qr//` as dies({...}, qr//), but qr//
# is like's: dies {...} is one argument there, which Prettier would not hug
sub _leads_with_block(@items) {
  return !!0 if @items < 2 || @{$items[0]{parts}} != 1;
  my $first = $items[0]{parts}[0];
  return !!lone_block_call($first)
    if $first->type ne 'anonymous_hash_expression';
  return block_like_braces([inside($first, '{', '}')]);
}

# bless {...}, $class: the first item expands, the short rest follows its
# closing brace, like Prettier's setTimeout(function () {...}, 500)
sub _hugs_first(@items) {
  return (
    @items > 1 &&
    @{$items[0]{parts}} == 1 &&
    huggable_item($items[0]) &&
    !grep { !_short_rest($_) } @items[1 .. $#items]
  );
}

my %VARIABLE = map { $_ => 1 } qw(scalar array hash);
my %DEFAULT = map { $_ => 1 } qw(|| //);

# Too short to leave the closing brace: a short operand, or a default of
# two, as `ref($self) || $self`
sub _short_rest($item) {
  return !!0 if @{$item->{parts}} > 1;
  my $n = $item->{parts}[0];
  return _short_operand($n) if $n->type ne 'binary_expression';
  my ($l, $op, $r, @comments) = kids($n);
  return (
    !@comments &&
    $DEFAULT{$op->text} &&
    _short_operand($l) &&
    _short_operand($r)
  );
}

# Too plain to break, or a function of at most a variable, as `ref $self`,
# `shift`
sub _short_operand($n) {
  return !!1 if $SHORT{$n->type};
  return !!0
    if $n->type !~ /^(?:func1op|ambiguous_function)_call_expression$/ ||
      is_stage($n);
  my @args = grep { $_->is_named && $_->type ne 'function' } kids($n);
  return @args == 0 || (@args == 1 && $VARIABLE{$args[0]->type});
}

# The tactic for a list split by list_items, with its items' docs. Where
# it stands: head, the doc before a list without delimiters (`die`, `map
# {...}`); may_hug, a list in delimiters whose last item may expand (a
# call's arguments); may_fill, an array's, whose numbers may fill lines;
# forced, one that must break.
sub list_tactic($self, $list, $docs, %where) {
  my @items = @{$list->{items}};
  return FILL if $where{may_fill} && _numbers(@items);
  return ONE_PER_LINE
    if @{$list->{dangling}} ||
      grep { @{$_->{leading}} || @{$_->{trailing}} } @items;
  return ALL_BROKEN if $where{forced};
  if (defined $where{head}) {
    # The flat layouts would measure only up to the block's first line
    # break
    return AFTER_CLOSING_LINE if will_break($where{head});
    return LEAD_BLOCK if _leads_with_block(@items);
    return HUG_FIRST if _hugs_first(@items);
  } elsif (!$where{may_hug}) {
    return PLAIN;
  }
  return HUG_LAST
    if $self->_hugs_last(@items) && !$self->breaks_before_hug(\@items, $docs);
  return PLAIN;
}

# As Prettier's printArguments: hugging the last item is no option when
# something before what it expands must break, also a key of that item
sub breaks_before_hug($self, $items, $docs) {
  my @parts = @{$items->[-1]{parts}};
  return (
    grep({ will_break($_) } @$docs[0 .. $#$docs - 1]) ||
    grep({ will_break($self->fmt($_)) } @parts[0 .. $#parts - 1])
  );
}

# open + items + close, Prettier style: flat if it fits, else one item
# per line, with a trailing comma if trailing_comma. Braces pad with a
# space: `{ a => 1 }`. may_hug: the last item may expand, as a call's;
# may_fill: numbers fill lines, as in an array; expanded: the list is its
# parent's hugged item, printed broken.
sub list_doc($self, $open, $close, $nodes, %opt) {
  my $l = $self->list_items(@$nodes);
  my @items = @{$l->{items}};
  my @dangling = @{$l->{dangling}};
  return "$open$close" if !@items && !@dangling;

  my $pad = $open eq '{' ? line() : softline();

  my @docs = map { $self->item_doc($_) } @items;
  # A literal over several lines before the last item would leave the
  # items after it hanging on its last line, as Prettier's literal lines
  # break the list around them
  my $multiline = grep { holds_multiline_literal($_) } @items[0 .. $#items - 1];
  # What breaks the list itself, as any forced break: also its parents see
  # it, as they see a hardline. Written broken, the list stays so, like
  # ruff's magic trailing comma.
  my @own = map { $_ ? break_parent() : () }
    $opt{written_broken},
    $opt{expanded},
    $multiline;
  my $tactic = $self->list_tactic(
    $l,
    \@docs,
    may_hug => $opt{may_hug},
    may_fill => $opt{may_fill},
    forced => will_break(\@own),
  );
  # The last item of a fill is measured on its own, not with the list
  my $id = group_id();
  my $last_comma = $opt{trailing_comma} ? if_break(',', '', group => $id) : '';
  my @body = (
    @own,
    $tactic eq FILL
      ? _filled(\@items, \@docs, $last_comma)
      : _one_per_line(\@items, \@docs, $last_comma),
    map { [hardline(), $_] } @dangling,
  );
  my $broken = group([$open, indent([$pad, @body]), $pad, $close], id => $id);
  return $broken if $tactic ne HUG_LAST;

  my $sp = $open eq '{' ? ' ' : '';
  my @init = map { ($_, ', ') } @docs[0 .. $#docs - 1];
  my $hugged = $self->item_doc($items[-1], !!1);
  return best_fitting(
    flat => [$open, $sp, @init, $docs[-1], $sp, $close],
    variants => [
      [$open, $sp, @init, group($hugged, break => !!1), $sp, $close],
    ],
    expanded => group(
      [$open, indent([$pad, break_parent(), @body]), $pad, $close],
      id => $id,
    ),
  );
}

sub _one_per_line($items, $docs, $last_comma) {
  my @body;
  for my $i (0 .. $#$items) {
    push @body, softline() if $i && $items->[$i]{blank};
    push @body, map { [$_, hardline()] } @{$items->[$i]{leading}};
    push @body, $docs->[$i];
    # After `map {...} @x` too: reparsed, the comma ends map's list, which
    # means the same and prints the same (a bare list drops its own).
    push @body, $i < $#$items ? ',' : $last_comma;
    push @body,
      map { (line_suffix(" $_"), break_parent()) } @{$items->[$i]{trailing}};
    push @body, line() if $i < $#$items;
  }
  return @body;
}

# As Prettier's concise arrays: a blank line stays, and breaks the list
sub _filled($items, $docs, $last_comma) {
  my @parts;
  for my $i (0 .. $#$items) {
    my $item = $items->[$i];
    push @parts, _before_filled($item) if $i;
    push @parts, [
      (map { [$_, hardline()] } @{$item->{leading}}),
      $docs->[$i],
      $i < $#$items ? ',' : $last_comma,
    ];
  }
  return fill(@parts);
}

sub _before_filled($item) {
  return [hardline(), hardline()] if $item->{blank};
  return hardline() if @{$item->{leading}};
  return line();
}

# dies { X->new }, lives { my $x = f() }: one item in braces that makes no
# list is a block to perl (a `&` prototype the grammar cannot know);
# { %h } and { map ... } stay hashes
my %MAKES_LIST = map { $_ => 1 } qw(
  hash array list_expression quoted_word_list map_grep_expression
  sort_expression hash_deref_expression array_deref_expression
);

sub block_like_braces($inner) {
  my @named = grep { $_->is_named && $_->type ne 'comment' } @$inner;
  return @named == 1 && !$MAKES_LIST{$named[0]->type};
}

sub delimited($self, $n, %opt) {
  my ($open, $close) =
    $n->type eq 'anonymous_hash_expression' ? ('{', '}') : ('[', ']');
  my @kids = kids($n);
  my $prefix = '';
  # `+{` and friends: keep whatever precedes the delimiter
  while (@kids && !is_tok($kids[0], $open)) {
    $prefix .= shift(@kids)->text;
  }
  my @inner = inside($n, $open, $close);
  my $block_like = $open eq '{' && block_like_braces(\@inner);
  # [qw(...)] is one literal to the reader: an array ref of words
  my $words =
    $open eq '[' && @inner == 1 && $inner[0]->type eq 'quoted_word_list';
  return [$prefix, '[', $self->word_list($inner[0], expanded => 1), ']']
    if $words && $opt{expanded} && qw_parts($inner[0]);
  return [
    $prefix,
    $self->list_doc(
      $open,
      $close,
      \@inner,
      trailing_comma => !$block_like,
      written_broken =>
        $open eq '{' &&
        _keeps_lines($n, \@inner) &&
        written_broken($kids[0], \@inner),
      may_hug => $words,
      may_fill => $open eq '[',
      expanded => $opt{expanded},
    ),
  ];
}

# Whether a hash written broken stays so. Prettier's objects always hold
# properties; a hash has keys to keep one per line only where it holds a
# pair: not { $o->settings }, { %defaults } or { map {...} @x }.
sub _keeps_lines($n, $inner) {
  return (
    _holds_pair($inner) ||
    (_block_of_inner_call($n) && !_made_by_stage($inner))
  );
}

# Read as a hash, its trailing comma would go into the block
sub _made_by_stage($inner) {
  my @named = grep { $_->is_named && $_->type ne 'comment' } @$inner;
  return @named == 1 && $named[0]->type =~ /^(?:map_grep|sort)_expression$/;
}

sub _holds_pair($inner) {
  my ($list) = grep { $_->is_named && $_->type ne 'comment' } @$inner;
  return !!($list &&
    $list->type eq 'list_expression' &&
    grep { is_tok($_, '=>') } kids($list));
}

# like dies {...}, qr//: the grammar reads the block as a hash, as it does
# in is_deeply {...}, {...}. A call that leads another's items takes a
# block; one alone, a hash.
sub _block_of_inner_call($n) {
  my $call = $n->parent;
  my $outer = $call->parent;
  return (
    _leads_call($n, $call) &&
    $outer->type eq 'ambiguous_function_call_expression' &&
    _leads_call($call, $outer)
  );
}

sub _leads_call($n, $call) {
  return (
    $call->type eq 'ambiguous_function_call_expression' &&
    key((kids($call))[1]) eq key($n)
  );
}

# As Prettier's objects: a hash written with a line break after its opening
# delimiter stays broken, so that one key per line, kept for small diffs,
# is not undone when the keys would fit on one line
sub written_broken($open, $inner) {
  return @$inner && $inner->[0]->start_row > $open->start_row;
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
    if @inner == 1 && ($HUGS_PARENS{$inner[0]->type} || is_call($inner[0]));
  # A list of pairs is a hash's
  my $pairs = grep {
    $_->type eq 'list_expression' && grep { is_tok($_, '=>') } kids($_)
  } @inner;
  return $self->list_doc(
    '(',
    ')',
    \@inner,
    trailing_comma => $is_list,
    may_hug => 1,
    may_fill => 1,
    written_broken => $pairs && written_broken((kids($n))[0], \@inner),
  );
};

$PRINTER{signature} = sub ($self, $n) {
  return $self->list_doc('(', ')', [inside($n, '(', ')')], trailing_comma => 1);
};

# This module's rules, by node type, for Perlier::Formatter's dispatch
sub printers() {
  return %PRINTER;
}

# The types among them whose printers place comments among their children
# themselves
sub comment_aware() {
  return qw(
    anonymous_array_expression anonymous_hash_expression
    parenthesized_expression signature
  );
}

1;
