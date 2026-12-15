package Perlier::Pod;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# The code examples of POD: runs of verbatim paragraphs, as Pod::Simple
# reads them (it joins verbatim paragraphs that only blank lines part), in
# the language `=for highlighter` gives them
# (Pod::Simple::XHTML::WithHighlightConfig, as MetaCPAN reads it): Perl
# until a directive says otherwise, each directive until the next one.
# Verbatim paragraphs in `=begin` regions belong to other formatters.

use Exporter 'import';
our @EXPORT_OK = qw(pods document_pods examples code indented);

# The POD of a syntax tree, in file order, each as
#   { start, row,  # where it starts: character, line counted from 0
#     text,
#     editable }   # whether its examples may change
# Only POD between statements is editable, where perl reads POD too: the
# grammar also takes it inside an expression, where perl reads code. Not
# after __DATA__, which is data, nor after __END__ where the code names
# DATA: a script reads it there.
sub pods($root) {
  my (@pods, $data);
  my @todo = ($root);
  while (my $n = shift @todo) {
    my $type = $n->type;
    if ($type eq 'eof_marker') {
      $data =
        $n->text eq '__DATA__' ||
        substr($root->text, 0, $n->start_char) =~ /\bDATA\b/;
    } elsif ($type eq 'pod') {
      push @pods, {
        start => $n->start_char,
        row => $n->start_row,
        text => $n->text,
        editable => !$data && _between_statements($n),
      };
    } else {
      unshift @todo, $n->child_nodes;
    }
  }
  return @pods;
}

# The POD of a POD document, such as a .pod file, as pods() has it: as
# Pod::Simple reads it, from a line that starts with a command to the end
# of the next line that starts with =cut; what lies outside is no POD
sub document_pods($text) {
  my (@pods, $open);
  my ($pos, $row) = (0, 0);
  for my $line (split /(?<=\n)/, $text) {
    my $at = $pos;
    $pos += length $line;
    # A byte order mark is no text
    $at++ if !$row && $line =~ s/\A\x{FEFF}//;
    my $content = $line =~ s/\r?\n\z//r;
    if (!$open && $content =~ /\A=(?!cut)[a-zA-Z][a-zA-Z0-9]*(?:\s|\z)/) {
      push @pods, $open = { start => $at, row => $row, editable => !!1 };
    } elsif ($open && $content =~ /\A=cut/) {
      $open->{text} = substr $text,
        $open->{start},
        $at + length($content) - $open->{start};
      $open = undef;
    }
    $row++;
  }
  $open->{text} = substr $text, $open->{start} if $open;
  return @pods;
}

# Whether POD node $pod lies in a list of statements, after a whole one
sub _between_statements($pod) {
  my $list = $pod->parent // return !!0;
  return !!0 if $list->type ne 'source_file' && $list->type ne 'block';
  my $prev;
  for my $k ($list->child_nodes) {
    last if $k->start_char >= $pod->start_char;
    $prev = $k if $k->type ne 'comment' && $k->type ne 'pod';
  }
  return !!1 if !$prev;
  return !!0 if $prev->has_error || $prev->is_missing;
  my $last = $prev;
  $last = ($last->child_nodes)[-1] while $last->child_count;
  return (
    $last->type eq ';' ||
    $last->type eq '{' ||
    $prev->type eq 'eof_marker' ||
    ($last->type eq '}' && $prev->type ne 'expression_statement')
  );
}

# The examples of the parts of one POD document, in file order (all POD of
# a file is one document): for each part, a list of
#   { from, to,      # characters in the part: first line to last
#                    # non-blank line, without its line ending
#     row,           # its first line, counted from 0 in the part
#     indent,        # what all its lines start with, tabs or spaces
#     perl,          # whether its language is Perl
#     explicit }     # whether a directive named that language
sub examples(@parts) {
  my %state = (language => 'perl', explicit => !!0);
  return map { [_examples($_, \%state)] } @parts;
}

sub _examples($text, $state) {
  my @examples;
  my @regions; # targets of the =begin regions we are in
  my $config; # text of an open =begin highlighter region
  my $open; # the example the last paragraph was part of
  for my $para (_paragraphs($text)) {
    my $first = $para->{lines}[0];
    if (my ($command, $rest) = $first =~ /\A=([a-zA-Z]\w*)(.*)/s) {
      $open = undef;
      my $body = join "\n", $rest, @{$para->{lines}}[1 .. $#{$para->{lines}}];
      my ($target) = $body =~ /\A\s*(\S+)/;
      $target //= '';
      if ($command eq 'begin') {
        push @regions, $target;
        $config = '' if $target eq 'highlighter';
      } elsif ($command eq 'end' && @regions && $regions[-1] eq $target) {
        # As Pod::Simple, which ignores an =end of another region
        _configure($state, $config) if pop(@regions) eq 'highlighter';
        $config = undef;
      } elsif ($command eq 'for' && $target eq 'highlighter') {
        _configure($state, $body =~ s/\A\s*highlighter//r);
      }
      next;
    }
    if (@regions) {
      $config = join ' ', $config, @{$para->{lines}} if defined $config;
      next;
    }
    if ($first !~ /\A[ \t]/) {
      $open = undef;
      next;
    }
    if ($open) {
      $open->{to} = $para->{to};
      $open->{lines} = [@{$open->{lines}}, @{$para->{all}}];
      next;
    }
    push @examples,
      $open = {
        from => $para->{from},
        to => $para->{to},
        row => $para->{row},
        lines => [@{$para->{all}}],
        perl => $state->{language} eq 'perl',
        explicit => $state->{explicit},
      };
  }
  for my $example (@examples) {
    my @leads = map { /\A([ \t]*)/ } grep { /\S/ } @{delete $example->{lines}};
    my $indent = shift @leads;
    for my $lead (@leads) {
      chop $indent while substr($lead, 0, length $indent) ne $indent;
    }
    $example->{indent} = $indent;
  }
  return @examples;
}

# As Pod::Simple::Role::WithHighlightConfig: whitespace-separated settings,
# a bare word for the language, the last one wins; one that sets no
# language leaves the examples without one
sub _configure($state, $config) {
  my $language;
  for my $setting (split ' ', $config) {
    my ($key, $value) = split /=/, $setting, 2;
    if (!defined $value) {
      $language = $key;
    } elsif ($key eq 'language' && length $value) {
      $language = $value;
    }
  }
  # As it names the language's class: lowercase, word characters only
  $language = lc($language // '') =~ s/\+/p/gr =~ s/\W//gr;
  %$state = (language => $language, explicit => !!1);
  return;
}

# Paragraphs: runs of lines that are not blank (whitespace only), where
# each starts and ends (without the line ending of its last line) and its
# first row. lines: its lines without line endings; all: also the blank
# lines before it since the last paragraph.
sub _paragraphs($text) {
  my (@paras, @blank);
  my ($pos, $row, $inside) = (0, 0, !!0);
  for my $line (split /(?<=\n)/, $text) {
    my $at = $pos;
    $pos += length $line;
    $row++;
    my $content = $line =~ s/\r?\n\z//r;
    if ($content !~ /\S/) {
      push @blank, $content;
      $inside = !!0;
      next;
    }
    if (!$inside) {
      push @paras, { from => $at, row => $row - 1, lines => [], all => [] };
      $inside = !!1;
    }
    push @{$paras[-1]{lines}}, $content;
    push @{$paras[-1]{all}}, @blank, $content;
    $paras[-1]{to} = $at + length $content;
    @blank = ();
  }
  return @paras;
}

# The code of an example, $text in its POD: without its indentation, its
# last line ended as its first; lines blank in POD, also those of
# whitespace, are empty
sub code($text, $indent) {
  my $end = $text =~ /\A[^\n]*\r\n/ ? "\r\n" : "\n";
  return join '',
    map { /\S/ ? substr($_, length $indent) : s/\A[^\r\n]*//r }
      split(/(?<=\n)/, $text),
      $end;
}

# Code as an example again: each line that is not empty indented
sub indented($code, $indent) {
  return $code =~ s/^(?=[^\r\n])/$indent/mgr;
}

1;
