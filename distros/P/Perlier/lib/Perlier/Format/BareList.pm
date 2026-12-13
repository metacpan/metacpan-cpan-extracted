package Perlier::Format::BareList;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# Lists without delimiters after a head (`die LIST`, `use Module LIST`,
# `return LIST`) and stages (`map {...} LIST`): the first item beside the
# head, no trailing comma. A role of Perlier::Formatter: its methods are
# the formatter's.

use Perlier::Doc qw(:all);
use Perlier::Format::Node qw(kids inside is_tok);
use Perlier::Format::Call qw(%SHORT is_stage lone_block_call);
use Perlier::Format::List qw(
  huggable_item written_broken ONE_PER_LINE HUG_LAST HUG_FIRST LEAD_BLOCK
  AFTER_CLOSING_LINE
);

my %PRINTER;

# A list without delimiters after its head (`die`, `use Module`, `map
# {...}`): head and items on one line if they fit, else one item per line,
# the first beside the head (a head alone on its line reads like a
# statement of its own), without a trailing comma: there is no closing
# delimiter. A single item breaks itself.
sub bare_list_doc($self, $head, $nodes) {
  my $l = $self->list_items(@$nodes);
  my @items = @{$l->{items}};
  die { unformattable => 'comment after a list without parentheses' }
    if @{$l->{dangling}};
  return $head if !@items;
  my @docs = map { $self->item_doc($_) } @items;
  # like dies {\n...;\n}, qr//: as a hash written broken, the block
  $docs[0] = group($self->item_doc($items[0], !!1), break => !!1)
    if _block_written_broken($items[0]);
  my $tactic = $self->list_tactic($l, \@docs, head => $head);
  return $self->_commented_bare_list($head, \@items, \@docs)
    if $tactic eq ONE_PER_LINE;
  return _after_closing_line($head, @docs) if $tactic eq AFTER_CLOSING_LINE;
  return $self->_lead_block($head, \@items, \@docs) if $tactic eq LEAD_BLOCK;
  return $self->_hug_first($head, \@items, \@docs) if $tactic eq HUG_FIRST;
  return _plain_bare_list($head, \@items, \@docs) if $tactic ne HUG_LAST;
  my @init = map { ($_, ', ') } @docs[0 .. $#docs - 1];
  return best_fitting(
    flat => [$head, ' ', @init, $docs[-1]],
    variants => [
      [
        $head,
        ' ',
        @init,
        group($self->item_doc($items[-1], !!1), break => !!1),
      ],
    ],
    expanded => _plain_bare_list($head, \@items, \@docs, break => !!1),
  );
}

# bless {...}, 'Class': the first item expands, the rest follows its
# closing line. Where the rest overflows there, the items go on lines of
# their own, but only if they then fit: else the hug stays.
sub _hug_first($self, $head, $items, $docs) {
  my ($first, @rest) = @$docs;
  my $hug = [
    $head,
    ' ',
    group($self->item_doc($items->[0], !!1), break => !!1),
    map { (', ', $_) } @rest,
  ];
  # Hard lines, so that measuring the layout as a whole counts them
  my $lines = sub (@items) {
    return indent([hardline(), join_docs([',', hardline()], @items)]);
  };
  return best_fitting(
    flat => [$head, ' ', join_docs(', ', @$docs)],
    variants => [
      $hug,
      (will_break($first) ? () : [$head, ' ', $first, ',', $lines->(@rest)]),
      [$head, $lines->(@$docs)],
    ],
    expanded => best_fitting(
      variants => [$hug],
      expanded => _plain_bare_list($head, $items, $docs),
    ),
    whole => !!1,
  );
}

# On one line, else one item per line. %opt: of the group that holds the
# first item beside the head.
sub _plain_bare_list($head, $items, $docs, %opt) {
  my ($first, @rest) = @$docs;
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
    if $SHORT{$items->[0]{parts}[0]->type} || @{$items->[0]{parts}} > 1;
  my $below = group(
    [$head, indent([line(), join_docs([',', line()], @$docs)])],
    break => !!1,
  );
  # A first item that would break leaves the rest hanging below its
  # closing line: then all items go below the head
  return $below if will_break($first);
  my $first_beside = [
    $head,
    ' ',
    flat_doc($first),
    group(
      [',', indent([line(), join_docs([',', line()], @rest)])],
      break => !!1,
    ),
  ];
  # A later item that must break rules out all on one line, as when it
  # breaks for its length
  return best_fitting(
    flat => [$head, ' ', join_docs(', ', @$docs)],
    variants => [$first_beside],
    expanded => $below,
  );
}

# dies {...}, qr//: the block stays with its call. On one line, the rest
# goes below it when it does not fit; broken, the rest follows its closing
# line.
sub _lead_block($self, $head, $items, $docs) {
  my ($first, @rest) = @$docs;
  my @items = @$items;
  my $hug_last = sub ($lead) {
    return [
      $head,
      ' ',
      $lead,
      (map { (', ', $_) } @rest[0 .. $#rest - 1]),
      ', ',
      group($self->item_doc($items[-1], !!1), break => !!1),
    ];
  };
  # is_deeply { X->env }, {...}: the last argument expands as usual
  my $may_hug_last =
    huggable_item($items[-1]) &&
    !$self->breaks_before_hug([@items[1 .. $#items]], \@rest);
  my $below = sub ($line) {
    my $rest = [',', $line, join_docs([',', $line], @rest)];
    return _continues_enclosing_list($items[0]) ? $rest : indent($rest);
  };
  # The block broken, the rest follows its closing line. It goes below only
  # where that makes it fit: hard lines, so that measuring the layout as a
  # whole counts them.
  my $broken = group($self->item_doc($items[0], !!1), break => !!1);
  my $after_closing_line = [$head, ' ', $broken, map { (', ', $_) } @rest];
  my $expanded = best_fitting(
    variants => [
      $after_closing_line,
      ($may_hug_last ? $hug_last->($broken) : ()),
      [$head, ' ', $broken, $below->(hardline())],
    ],
    expanded => $after_closing_line,
    whole => !!1,
  );
  # Written broken, the block stays so: a layout that flattened it would
  # leave the next run more choice than this one
  return $expanded if will_break($first);
  my $flat = flat_doc($first);
  return best_fitting(
    flat => [$head, ' ', join_docs(', ', @$docs)],
    variants => [
      ($may_hug_last ? $hug_last->($flat) : ()),
      [$head, ' ', $flat, group($below->(line()), break => !!1)],
    ],
    expanded => $expanded,
  );
}

sub _block_written_broken($item) {
  my $block = @{$item->{parts}} == 1 && lone_block_call($item->{parts}[0]);
  return $block && written_broken((grep { is_tok($_, '{') } kids($block)), [
    inside($block, '{', '}'),
  ]);
}

my %IN_LIST = map { $_ => 1 } qw(
  function_call_expression method_call_expression list_expression
  parenthesized_expression anonymous_array_expression
);

# like(dies {...}, qr//): the items after the block are, to the reader,
# items of the list around the call, so they line up with it
sub _continues_enclosing_list($first) {
  # like dies {...}, qr//: the items are like's own
  return !!0 if lone_block_call($first->{parts}[0]);
  my $call = $first->{parts}[0]->parent;
  $call = $call->parent if $call && $call->type eq 'list_expression';
  return !!0 if !$call || $call->type ne 'ambiguous_function_call_expression';
  my $parent = $call->parent;
  return !!($parent && $IN_LIST{$parent->type});
}

# A stage's head (keyword and block or object) and the list it applies to.
# expanded: the block broken.
sub stage_head($self, $n, %opt) {
  my ($kw, $object, @rest) = kids($n);
  # `stderr_of {...}`, `print {$fh}`: the grammar reads the braces after a
  # name as an indirect object, which holds statements in the first
  my $doc =
    $object->type eq 'block' ||
      grep({ $_->type =~ /_statement$/ } kids($object))
      ? $self->block($object, 'flat_keep', %opt)
      : $self->generic($object);
  return ([$self->generic_or_text($kw), ' ', $doc], \@rest);
}

# Stages applied to one another (sum0 map {...} grep {...} @x) read like a
# call chain and break like one: one stage per line.
sub stages($self, $n) {
  my ($head, $rest) = $self->stage_head($n);
  my @heads = ($head);
  while (@$rest == 1 && is_stage($rest->[0])) {
    (my $h, $rest) = $self->stage_head($rest->[0]);
    push @heads, $h;
  }
  if (@heads == 1) {
    return $self->bare_list_doc($head, $rest) if will_break($head);
    # map {...} LIST that does not fit: the list below its block, one item
    # per line, like the list of a chain of stages
    my $l = $self->list_items(@$rest);
    return $self->bare_list_doc($head, $rest)
      if @{$l->{items}} < 2 ||
        @{$l->{dangling}} ||
        grep { @{$_->{leading}} || @{$_->{trailing}} } @{$l->{items}};
    my @docs = map { $self->item_doc($_) } @{$l->{items}};
    my $one_line = [$head, ' ', join_docs(', ', @docs)];
    return best_fitting(
      flat => $one_line,
      variants => [
        # Only the last item breaks: it starts on the line, as a hugged one
        (will_break($docs[-1]) && !will_break([@docs[0 .. $#docs - 1]])
          ? $one_line
          : ()),
        group(
          [flat_doc($head), indent([line(), join_docs([',', line()], @docs)])],
          break => !!1,
        ),
      ],
      # When the block itself must break, as if it were written broken
      expanded => _after_closing_line($head, @docs),
    );
  }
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

# Comments among the items: one item per line, the first beside the head
# unless a comment comes before it, as in a list in parentheses
sub _commented_bare_list($self, $head, $items, $docs) {
  my @body;
  for my $i (0 .. $#$items) {
    my $item = $items->[$i];
    push @body, hardline() if $i;
    push @body, softline() if $i && $item->{blank};
    push @body, map { [$_, hardline()] } @{$item->{leading}};
    push @body, $docs->[$i], $i < $#$items ? ',' : '';
    push @body,
      map { (line_suffix(" $_"), break_parent()) } @{$item->{trailing}};
  }
  my $beside = !@{$items->[0]{leading}};
  return [
    $head,
    $beside ? (' ', shift(@body), shift(@body)) : (),
    indent([$beside ? () : hardline(), @body]),
    break_parent(),
  ];
}

# HEAD {\n...\n} LIST: the list follows the block's closing line, and breaks
# there on its own
sub _after_closing_line($head, $first, @rest) {
  return [
    $head,
    ' ',
    group([
      $first,
      @rest ? (',', indent([line(), join_docs([',', line()], @rest)])) : (),
    ]),
  ];
}

$PRINTER{map_grep_expression} = sub ($self, $n) {
  return $self->generic($n) if !is_stage($n);
  return $self->stages($n);
};
$PRINTER{sort_expression} = $PRINTER{map_grep_expression};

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
