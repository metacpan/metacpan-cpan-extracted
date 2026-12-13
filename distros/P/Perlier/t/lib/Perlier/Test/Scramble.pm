package Perlier::Test::Scramble;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# Rewrites the whitespace between tokens of Perl source without changing
# what the code means: perlier must print the result exactly like the
# original ("same code, same output").
#
# Only whitespace that is insignificant is touched: whether a gap holds a
# newline stays as is next to comments (trailing or own-line comment) and
# after the opening delimiter of a hash or list, a
# blank line stays a blank line, and statements with heredocs, parse
# errors or a perlier-ignore comment are left alone, as they are printed
# as written anyway.

use Exporter 'import';
our @EXPORT_OK = qw(scramble);

# Never split into tokens: their insides are whitespace-significant.
my %OPAQUE = map { $_ => 1 } qw(
  comment pod string_literal interpolated_string_literal quoted_word_list
  match_regexp substitution_regexp quoted_regexp transliteration_expression
  command_string heredoc_token command_heredoc_token heredoc_content
  data_section eof_marker number version prototype attrlist fileglob_expression
  unterminated_quote ERROR
);

# $style: 'random' (spaces and newlines, seeded by $seed) or 'oneline'.
sub scramble($perlier, $src, $style, $seed = 1) {
  my $root = $perlier->parse($src)->root_node;
  my @frozen = _frozen_ranges($root, $src);
  my @leaves;
  _leaves($root, \@leaves);
  srand $seed;
  my $out = '';
  my $at = 0;
  for my $i (0 .. $#leaves) {
    my $leaf = $leaves[$i];
    my $gap = substr $src, $at, $leaf->start_char - $at;
    if ($i && _mutable($gap, $leaves[$i - 1], $leaf, \@frozen)) {
      $gap = _new_gap($gap, $leaves[$i - 1], $leaf, $style);
    }
    $out .= $gap . $leaf->text;
    $at = $leaf->end_char;
  }
  return $out . substr $src, $at;
}

sub _leaves($n, $out) {
  my @kids = $n->child_nodes;
  if (!@kids || $OPAQUE{$n->type} || $n->is_missing) {
    push @$out, $n if $n->end_char > $n->start_char;
    return;
  }
  _leaves($_, $out) for @kids;
}

sub _mutable($gap, $prev, $leaf, $frozen) {
  return !!0 if $gap eq '' || $gap =~ /\S/;
  return !!0 if grep {
    $_->type =~ /^(?:pod|eof_marker|data_section|heredoc_content)$/
  } $prev, $leaf;
  my $pos = $leaf->start_char;
  return !!0 if grep { $pos > $_->[0] && $pos < $_->[1] } @$frozen;
  return !!1;
}

sub _new_gap($gap, $prev, $leaf, $style) {
  my $newlines = () = $gap =~ /\n/g;
  return "\n\n" if $newlines > 1;
  # As in Prettier, a hash broken after its opening delimiter stays broken:
  # that line break is part of the code
  my $comment_edge =
    $prev->type eq 'comment' || $leaf->type eq 'comment' || _opens_hash($prev);
  # A line starting with `=word` would begin POD
  my $may_break = !$comment_edge && $leaf->text !~ /^=/;
  if ($comment_edge) {
    return $newlines ? "\n" . (' ' x int rand 6) : ' ' x (1 + int rand 4)
      if $style eq 'random';
    return $newlines ? "\n" : ' ';
  }
  return ' ' if $style eq 'oneline' || !$may_break;
  my @choices = (' ', '   ', "\n", "\n      ", " \n ");
  return $choices[int rand @choices];
}

sub _opens_hash($leaf) {
  return !!0 if $leaf->text !~ /\A[{(]\z/;
  my $parent = $leaf->parent // return !!0;
  return (
    $parent->type =~
    /\A(?:anonymous_hash_expression|parenthesized_expression)\z/
  );
}

# Ranges [from, to) of statements printed as written: they and the
# statement before them (a parse error joins it) are left alone.
sub _frozen_ranges($root, $src) {
  my @ranges;
  my @todo = ($root);
  while (my $n = shift @todo) {
    my $t = $n->type;
    if (
      $t eq 'ERROR' || $t =~ /^(?:command_)?heredoc_token$/ || $n->is_missing
    ) {
      my $stmt = $n;
      $stmt = $stmt->parent
        while $stmt->parent && $stmt->parent->type ne 'source_file';
      my $from = _sibling($stmt, -1) // $stmt;
      push @ranges, [$from->start_char, _heredoc_end($stmt, $src)];
      next;
    }
    if (
      $t eq 'comment' &&
      $n->text =~ /^#\s*perlier-ignore\b/ &&
      (my $next = _sibling($n, 1))
    ) {
      push @ranges, [$next->start_char, $next->end_char];
    }
    push @todo, $n->child_nodes;
  }
  return @ranges;
}

# A heredoc body follows its statement: freeze up to the end of the body.
sub _heredoc_end($stmt, $src) {
  my $end = $stmt->end_char;
  my $n = $stmt;
  while (($n = _sibling($n, 1)) && $n->type eq 'heredoc_content') {
    $end = $n->end_char;
  }
  return $end;
}

sub _sibling($n, $step) {
  my $parent = $n->parent or return;
  my @kids = $parent->child_nodes;
  my ($i) = grep {
    $kids[$_]->start_char == $n->start_char &&
      $kids[$_]->end_char == $n->end_char
  } 0 .. $#kids;
  my $j = $i + $step;
  return $j >= 0 && $j <= $#kids ? $kids[$j] : undef;
}

1;
