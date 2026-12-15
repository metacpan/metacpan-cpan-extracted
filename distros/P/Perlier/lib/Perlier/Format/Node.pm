package Perlier::Format::Node;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# What every part of the formatter asks of syntax tree nodes: where they
# are, what they hold, which text they were written as.

use Exporter 'import';
our @EXPORT_OK = qw(
  key kids is_tok last_row written lines inside modifier_condition
  line_directive filehandle_operator data_start last_body_after
);

# What names a node across formatters of the same source
sub key($n) {
  return $n->start_char . ':' . $n->end_char;
}

# Children in source order. Heredoc bodies are not among them: they are
# printed with their tokens.
sub kids($n) {
  return grep { $_->type ne 'heredoc_content' } $n->child_nodes;
}

sub is_tok($n, $text) {
  return !$n->is_named && $n->text eq $text;
}

# A comment perl reads as `# line 42 "file"` where it starts a line: it
# sets the line number and file name of what follows. Broader than perl's
# test, which also wants nothing after the file name.
sub line_directive($comment) {
  return $comment->text =~ /\A#[ \t]*line[ \t]+\d+(?![^ \t\r])/;
}

my %TAKES_FILEHANDLE = map { $_ => 1 } qw(print printf say exec system);

# Whether a function name, also as CORE::print, is print or its kind: the
# functions that take a filehandle before their list
sub filehandle_operator($name) {
  return $TAKES_FILEHANDLE{$name =~ s/\ACORE:://r};
}

# The last body of the heredocs begun on the line of __END__ or __DATA__
# $eof, which perl reads before the data; undef without
sub last_body_after($eof) {
  my ($body) = reverse grep {
    $_->type eq 'heredoc_content' && $_->start_char > $eof->start_char
  } $eof->parent->child_nodes;
  return $body;
}

# Where the data after $eof starts in $text: on the line after it or after
# last_body_after; the length of $text where no line follows
sub data_start($eof, $text) {
  my $nl = index $text, "\n", (last_body_after($eof) // $eof)->end_char;
  return $nl < 0 ? length $text : $nl + 1;
}

sub last_row($n) {
  # A node ending with its newline ends on the row before.
  my $row = $n->end_row;
  return $row > $n->start_row && $n->end_column == 0 ? $row - 1 : $row;
}

# The text of the nodes from $first to $last. A statement the grammar
# closes with a made-up token, as `)`, ends where that token was put: after
# the whitespace that follows the code. POD keeps all its text.
sub written($src, $first, $last, %opt) {
  my $text = substr $src,
    $first->start_char,
    $last->end_char - $first->start_char;
  my $end = $opt{keep_space} ? qr/\n\z/ : qr/\s+\z/;
  return $text =~ s/$end//r;
}

# The first and last line of that text, counted from 1
sub lines($src, $first, $last = $first) {
  my $rows = written($src, $first, $last) =~ tr/\n//;
  return ($first->start_row + 1, $first->start_row + 1 + $rows);
}

# Children strictly between the first $open and the last $close token.
sub inside($n, $open, $close) {
  my @kids = kids($n);
  my ($from) = grep { is_tok($kids[$_], $open) } 0 .. $#kids;
  my ($to) = grep { is_tok($kids[$_], $close) } reverse 0 .. $#kids;
  return if !defined $from || !defined $to || $to <= $from;
  return @kids[$from + 1 .. $to - 1];
}

# The parenthesized condition of a statement modifier, EXPR if (COND) or
# do {...} while (COND), laid out as that of if (COND) {...}
sub modifier_condition($n) {
  my $stmt = $n->parent;
  return !!0
    if $n->type ne 'parenthesized_expression' ||
      !$stmt ||
      $stmt->type !~ /^postfix_(?:conditional|loop)_expression$/;
  my ($body) = grep { $_->type ne 'comment' } kids($stmt);
  my @inner = inside($n, '(', ')');
  return (
    $body->start_char != $n->start_char &&
    @inner == 1 &&
    $inner[0]->type ne 'comment'
  );
}

1;
