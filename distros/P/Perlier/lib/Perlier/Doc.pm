package Perlier::Doc;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# The document IR (after Wadler's "prettier printer" and Lindig's strict
# variant, in the shape Prettier uses): formatting rules only *describe*
# where a layout may break; the printer alone decides, per group, whether
# the group fits flat into the remaining width.
#
# A doc is one of
#   - a plain string                         text, printed as is
#   - an array ref                           concatenation
#   - a hash ref with key `t`                a command (constructors below)
# Plain data keeps the IR cheap to build and trivial to inspect in tests.

use Exporter 'import';

our @EXPORT_OK = qw(
  group best_fitting indent line softline hardline literalline if_break
  line_suffix break_parent join_docs will_break flat_doc group_id
  indent_if_break fill after_line trim
);
our %EXPORT_TAGS = (all => \@EXPORT_OK);

# shouldBreak forces the group (and so every enclosing group) to break,
# e.g. for blocks that are never printed on one line.
# id: lets if_break and indent_if_break follow this group's layout.
sub group($doc, %opt) {
  return { t => 'group', c => $doc, brk => !!$opt{break}, id => $opt{id} };
}

my $next_id = 0;
sub group_id() {
  return 'g' . ++$next_id;
}

# The first of a fixed sequence of layouts that fits, as Prettier's
# conditionalGroup:
#   flat      all on one line. Left out when it holds a forced break: it
#             would pass as fitting up to that break, and what follows it
#             would go unmeasured.
#   variants  tried in order, printed as they are: each breaks the part
#             that sets it apart (group(..., break => 1), hardline). One
#             fits if its first line does, unless whole.
#   expanded  the fallback, printed broken.
#   whole     flat and each variant fit only if their other lines fit,
#             too: those they break themselves, a literal's last one, and
#             the last one with what follows there (`}) || $default;`). A
#             line inside a group that breaks is that group's to lay out,
#             unless the variant's own text continues on it.
# Without flat, the first variant tells enclosing groups whether they must
# break: leave flat out only where every layout breaks anyway.
sub best_fitting(%opt) {
  die "best_fitting needs an expanded layout\n" if !defined $opt{expanded};
  my @states = (
    (defined $opt{flat} && !will_break($opt{flat}) ? $opt{flat} : ()),
    @{$opt{variants} // []},
  );
  return group($opt{expanded}, break => !!1) if !@states;
  return {
    t => 'cgroup',
    states => [@states, $opt{expanded}],
    brk => !!0,
    whole => !!$opt{whole},
  };
}

# Content and separators, alternating, as Prettier's fill: a separator
# breaks only when the content after it does not fit on the line, so that
# as much content as fits goes on each line.
sub fill(@parts) {
  return { t => 'fill', parts => \@parts };
}

sub indent($doc) {
  return { t => 'indent', c => $doc };
}

# A space when flat, a newline plus indentation when broken.
sub line() {
  return { t => 'line' };
}

# Nothing when flat, a newline plus indentation when broken.
sub softline() {
  return { t => 'line', soft => !!1 };
}

# Always a newline; breaks every enclosing group.
sub hardline() {
  return [{ t => 'line', hard => !!1 }, break_parent()];
}

# A newline without indentation, for text that must start at column 0 (POD).
# keep_space: the line before it keeps its trailing blanks, as perl reads
# them (format pictures).
sub literalline(%opt) {
  return [
    {
      t => 'line',
      hard => !!1,
      literal => !!1,
      keep_space => !!$opt{keep_space},
    },
    break_parent(),
  ];
}

# Drops the indentation of the line it starts: what follows starts at
# column 0
sub trim() {
  return { t => 'trim' };
}

sub if_break($broken, $flat = '', %opt) {
  return {
    t => 'if_break',
    brk => $broken,
    flat => $flat,
    group => $opt{group},
  };
}

# Indented only if the group with the given id broke.
sub indent_if_break($doc, $id) {
  return if_break(indent($doc), $doc, group => $id);
}

# Deferred until the next newline: trailing comments stay at the end of
# their line however the rest of the line is laid out.
sub line_suffix($doc) {
  return { t => 'line_suffix', c => $doc };
}

# Text with lines of its own, printed when the line it is on ends, after
# that line's suffixes: a heredoc's body. Lines with nothing on them stay
# empty; with shift_from, the indentation of that line as written, the
# others follow that line's indentation when it changes from all spaces to
# all spaces, losing at most shift_max of theirs. id names it to the
# formatter.
sub after_line($text, %opt) {
  return { t => 'after_line', text => $text, %opt };
}

sub break_parent() {
  return { t => 'break_parent' };
}

sub join_docs($sep, @docs) {
  my @out;
  for my $i (0 .. $#docs) {
    push @out, $sep if $i;
    push @out, $docs[$i];
  }
  return \@out;
}

# The doc as printed flat, with its lines no longer able to break (Prettier's
# removeLines). Hard lines stay.
sub flat_doc($doc) {
  return $doc if !ref $doc;
  return [map { flat_doc($_) } @$doc] if ref $doc eq 'ARRAY';
  my $t = $doc->{t};
  return $doc->{hard} ? $doc : $doc->{soft} ? '' : ' ' if $t eq 'line';
  return flat_doc($doc->{c}) if $t eq 'group';
  return flat_doc($doc->{parts}) if $t eq 'fill';
  return { %$doc, c => flat_doc($doc->{c}) } if $t eq 'indent';
  return flat_doc($doc->{states}[0]) if $t eq 'cgroup';
  return flat_doc($doc->{flat}) if $t eq 'if_break';
  return { %$doc, c => flat_doc($doc->{c}) } if $t eq 'line_suffix';
  return $doc;
}

# Whether the doc contains a forced break, which makes any group around it
# break as well.
sub will_break($doc) {
  my @todo = ($doc);
  while (@todo) {
    my $d = pop @todo;
    next if !ref $d;
    if (ref $d eq 'ARRAY') {
      push @todo, @$d;
      next;
    }
    my $t = $d->{t};
    return !!1 if $t eq 'break_parent';
    return !!1 if ($t eq 'group' || $t eq 'cgroup') && $d->{brk};
    return !!1 if $t eq 'line' && $d->{hard};
    push @todo, $d->{c} if exists $d->{c};
    push @todo, @{$d->{parts}} if $t eq 'fill';
    push @todo, $d->{states}[0] if $t eq 'cgroup';
    push @todo, $d->{brk}, $d->{flat} if $t eq 'if_break';
  }
  return !!0;
}

1;
