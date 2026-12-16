package Perlier;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

use version;
our $VERSION = version->declare('1.3.2');

use Encode ();
use List::Util ();

use Perlier::Config;
use Perlier::Format::Node ();
use Perlier::Format::Statements ();
use Perlier::Formatter;
use Perlier::Pod qw(examples code indented);
use Perlier::Printer qw(print_doc columns);
use Perlier::Tree;
use Perlier::Verify;

sub new($class, %arg) {
  my ($inc, $verify, $stable, $examples) =
    delete @arg{qw(inc verify check_stable examples)};
  return bless {
    options => { Perlier::Config::layout(%arg) },
    inc => $inc // [],
    verify => $verify // !!1,
    check_stable => $stable // !!1,
    examples => $examples // !!1,
  }, $class;
}

# With the line width for $file (see Perlier::Config); %arg wins, and
# then nothing is looked up
sub for_file($class, $file, %arg) {
  return $class->new(%arg) if exists $arg{print_width};
  return $class->new(%{Perlier::Config::for_file($file)}, %arg);
}

sub options($self) {
  return { %{$self->{options}} };
}

sub parse($self, $text) {
  return Perlier::Tree->parse($text);
}

# Text in, text out (decoded characters), no checks. range, tab_width, pod:
# see format_source.
sub format_text($self, $text, %opt) {
  if ($opt{pod}) {
    my $plan = $self->_document_plan($text, \%opt, !!0);
    return ($self->_format_examples($text, $plan), []);
  }
  my $root = $self->parse($text)->root_node;
  my $range = _range($root, $text, $opt{range}, $opt{tab_width});
  my $examples = $self->_examples($text, $root, $range && $opt{range}, !!0);
  return $self->_render(
    $text,
    $root,
    $range,
    [_unreadable($root, $range)],
    $examples,
  );
}

# The text with the statements of $range (see _range; all if undef)
# formatted, except the units of @$kept, and the POD examples of $examples
# (see _examples)
sub _render($self, $text, $root, $range, $kept, $examples) {
  my $keep = _keys(map { $_->{node} } @$kept);
  my %kept = map { $_->{id} => 1 } @$kept;
  my ($out, $verbatim) = !$range
    ? $self->_format($text, $root, $keep)
    : $self->_format_range(
      $text,
      $root,
      [grep { !$kept{$_->{id}} } @{$range->{units}}],
      $keep,
      $range->{tab_width},
    );
  return ($self->_format_examples($out, $examples), $verbatim);
}

# $keep: the statements to leave as written, by Perlier::Format::Node::key
sub _formatter($self, $text, $keep) {
  return Perlier::Formatter->new(src => $text, keep => $keep);
}

# indent, column: see Perlier::Printer
sub _print($self, $doc, %at) {
  return print_doc($doc, width => $self->{options}{print_width}, %at);
}

sub _format($self, $text, $root, $keep) {
  my $f = $self->_formatter($text, $keep);
  my $out = $self->_print($f->format_tree($root));
  # Data and POD are not code: their bytes stay. So does a byte order mark,
  # as in Prettier; tree-sitter skips it, as perl does.
  my $bom = $text =~ /\A\x{FEFF}/ ? "\x{FEFF}" : '';
  $out = $bom . _line_endings($out, $text) . ($f->tail // '');
  return ($out, [$f->verbatim_regions]);
}

# Formats only the statements of @$units (see _range) in place: each run
# of them in one list, from where the first starts to where the last ends,
# at the indentation of the line it starts on, made of that line's
# whitespace as written, its tabs $tab columns wide. The rest of the text
# stays as it is, and so do its line endings.
sub _format_range($self, $text, $root, $units, $keep, $tab) {
  my @runs;
  for my $u (@$units) {
    my $last = @runs && $runs[-1][-1];
    my $next =
      $last &&
      $last->{list} == $u->{list} &&
      $last->{path}[0] + 1 == $u->{path}[0];
    $next ? push(@{$runs[-1]}, $u) : push(@runs, [$u]);
  }
  # Where each run reaches, in file order. Widened, runs of one list may
  # meet: they are one. A run inside another is formatted with it.
  my @spans;
  for my $span (
    sort { $a->{start} <=> $b->{start} } map { _span($text, $_) } @runs,
  ) {
    my $last = @spans && $spans[-1];
    if ($last && $span->{start} < $last->{end}) {
      next if $span->{end} <= $last->{end} && $span->{list} != $last->{list};
      die "overlapping ranges of different lists\n"
        if $span->{list} != $last->{list};
      $last->{to} = $span->{to} if $span->{to} > $last->{to};
      @$last{qw(end suffix)} = @$span{qw(end suffix)}
        if $span->{end} > $last->{end};
      next;
    }
    push @spans, $span;
  }
  my (@edits, @verbatim);
  for my $span (@spans) {
    my $f = $self->_formatter($text, $keep);
    my @kids = @{$span->{kids}}[$span->{from} .. $span->{to}];
    my $doc = $f->format_statements($root, $span->{list_node}, \@kids);
    push @verbatim, $f->verbatim_regions;
    next if !defined $doc;
    my $start = $span->{start};
    my $line = rindex($text, "\n", $start - 1) + 1;
    my $before = substr $text, $line, $start - $line;
    my ($lead) = $before =~ /\A([ \t]*)/;
    my $printed = $self->_print(
      $doc,
      indent => columns($lead, $tab),
      lead => $lead,
      column => columns($before, $tab),
    );
    push @edits, [
      $start,
      $span->{end},
      _line_endings($printed . $span->{suffix}, $text),
    ];
  }
  my $out = $text;
  # From the end, so that the positions before stay where they were
  for my $edit (reverse @edits) {
    substr $out, $edit->[0], $edit->[1] - $edit->[0], $edit->[2];
  }
  return ($out, \@verbatim);
}

# What a run of statements reaches, as children of its list: from what
# shares a line with it and has a heredoc, or a perlier-ignore comment
# before it, to its semicolon, the bodies of its heredocs, and what the
# grammar could not read after it, which statements() keeps with it. Never
# __END__: statements() would print the rest of its line, which the span
# leaves in the text. suffix: what the printed run needs after it.
sub _span($text, $run) {
  my $list = $run->[0]{node}->parent;
  my @kids = $list->child_nodes;
  my ($from, $to) = map {
    my $key = Perlier::Format::Node::key($_->{node});
    List::Util::first { Perlier::Format::Node::key($kids[$_]) eq $key } 0 ..
      $#kids;
  } $run->[0], $run->[-1];
  # A statement with a heredoc owns the next line: what follows it on its
  # line goes with it
  my $moved = 1;
  while ($moved) {
    $moved = 0;
    my $row = $kids[$from]->start_row;
    for (my $k = $from - 1; $k >= 0 && $kids[$k]->end_row == $row; $k--) {
      ($from, $moved) = ($k, 1) if _has_heredoc($kids[$k]);
    }
  }
  $from = _ignored(\@kids, $from) // $from;
  # ... and so does what follows it there: their bodies interleave
  my $owns_line = sub {
    my $row = $kids[$to]->end_row;
    return grep {
      $kids[$_]->end_row == $row && _has_heredoc($kids[$_])
    } $from .. $to;
  };
  $moved = 1;
  while ($moved) {
    $moved = 0;
    next if !$owns_line->();
    my $row = $kids[$to]->end_row;
    while (
      $to < $#kids &&
      $kids[$to + 1]->start_row == $row &&
      $kids[$to + 1]->type !~ /\A(?:heredoc_content|eof_marker)\z/
    ) {
      ($to, $moved) = ($to + 1, 1);
    }
  }
  $to++
    while $to < $#kids &&
      ($kids[$to + 1]->type =~ /\A(?:;|heredoc_content|ERROR)\z/ ||
        $kids[$to + 1]->is_missing);
  my $end = $kids[$to]->end_char;
  # Nodes may end after the line ending that follows them (a heredoc's
  # terminator, a format's `.`); the printed text ends before it
  $end--
    while $end > $kids[$from]->start_char && substr($text, $end - 1, 1) =~ /\s/;
  # Printed, a body above the line of __END__ moves below the code there:
  # __END__ goes on a line of its own. A body below that line is not in
  # the span, which leaves its statement as written.
  my $next = $kids[$to + 1];
  my $before_end =
    $next &&
    $next->type eq 'eof_marker' &&
    $next->start_row == $kids[$to]->end_row &&
    $owns_line->() &&
    grep { _holds($_, qr/\Aheredoc_content\z/) } @kids[$from .. $to];
  return {
    list => $run->[0]{list},
    list_node => $list,
    kids => \@kids,
    from => $from,
    to => $to,
    start => $kids[$from]->start_char,
    end => $before_end ? $next->start_char : $end,
    suffix => $before_end ? "\n" : '',
  };
}

# The perlier-ignore comment that keeps $kids->[$i] as written, if any: the
# comments right before it
sub _ignored($kids, $i) {
  for (my $k = $i - 1; $k >= 0 && $kids->[$k]->type eq 'comment'; $k--) {
    return $k if Perlier::Format::Statements::is_ignore($kids->[$k]);
  }
  return undef;
}

sub _has_heredoc($node) {
  return _holds($node, qr/heredoc_token\z/);
}

# Whether $node or a node below it has a type that matches $type
sub _holds($node, $type) {
  my @todo = ($node);
  while (my $n = shift @todo) {
    return !!1 if $n->type =~ $type;
    push @todo, $n->child_nodes;
  }
  return !!0;
}

# Lines end as the text's first line does, as Prettier's endOfLine auto.
# The printer ends lines with \n; code kept as written may bring \r\n.
# Heredocs and strings over several lines of a mixed file change with
# them: verification then refuses the file.
sub _line_endings($out, $text) {
  $out =~ s/\r\n/\n/g;
  $out =~ s/\n/\r\n/g if $text =~ /\A[^\n]*\r\n/;
  return $out;
}

# Bytes in, a Perlier::Result out. The formatted text is only offered when
# it compiles to the same program, keeps every comment, and is stable.
# $file, if given, is where the code lives: it is compiled as if from there.
# Where the file fails as a whole, the statements that fail are left as
# written and the rest is formatted, if that passes.
# range => [$start, $end]: format only the statements this range of the
# text touches (see _range); tab_width: how wide a tab is in the
# indentation the range keeps, 2 by default.
sub format_source($self, $bytes, $file = undef, %opt) {
  my ($text, $encoding) = _decode($bytes);
  return $self->_format_document($text, $encoding, $bytes, %opt)
    if $opt{pod} // is_pod_document($file);
  my $root = $self->parse($text)->root_node;
  my $range = _range($root, $text, $opt{range}, $opt{tab_width});
  my $source = {
    text => $text,
    root => $root,
    range => $range,
    examples => $self->_examples(
      $text,
      $root,
      $range && $opt{range},
      $self->{verify},
    ),
    bytes => $bytes,
    encoding => $encoding,
    verify => Perlier::Verify->new(
      perlier => $self,
      inc => $self->{inc},
      file => $file,
      encoding => $encoding,
    ),
  };
  my $try = $self->_try($source, []);
  # Examples are proven when planned: one that fails here stays as written
  # with all others, rather than the file's statements
  if (defined $try->{why} && $try->{why} =~ /\A(?:POD example|pod changed)/) {
    $source->{examples} = { %{$source->{examples}}, format => [] };
    $try = $self->_try($source, []);
  }
  if (defined $try->{why} && !Perlier::Verify->about_original($try->{why})) {
    $try = $self->_keep($source, $try);
  }
  $try = $self->_again($try, $file) if !$opt{_again} && !$source->{range};
  my @kept = map {
    [$_->{why}, Perlier::Format::Node::lines($text, $_->{node})]
  } @{$try->{kept}};
  my %res = (
    input => $bytes,
    output => $try->{output},
    verbatim => $try->{verbatim},
    kept => \@kept,
    notes => $source->{examples}{notes},
  );
  return Perlier::Result->new(
    %res,
    status => 'refused',
    reason => $try->{why},
    second => $try->{second},
  ) if defined $try->{why};
  return Perlier::Result->new(
    %res,
    status => $try->{output} eq $bytes ? 'unchanged' : 'formatted',
  );
}

# Whether the file at $path is a POD document, as a .pod file is: only its
# Perl examples are formatted
sub is_pod_document($path) {
  return !!(defined $path && $path =~ /\.pod\z/);
}

# The examples of POD document $text to format (see _examples). tab_width
# is checked as for Perl, though no tab is measured.
sub _document_plan($self, $text, $opt, $prove) {
  Perlier::Config::valid_width(tab_width => $opt->{tab_width})
    if defined $opt->{tab_width};
  return $self->_examples($text, undef, $opt->{range}, $prove);
}

# A POD document, such as a .pod file: only its Perl examples change
sub _format_document($self, $text, $encoding, $bytes, %opt) {
  my $plan = $self->_document_plan($text, \%opt, $self->{verify});
  my $formatted = $self->_format_examples($text, $plan);
  my $out = Encode::encode($encoding, $formatted);
  my %res = (
    input => $bytes,
    output => $out,
    verbatim => [],
    notes => $plan->{notes},
  );
  return Perlier::Result->new(%res, status => 'unchanged') if $out eq $bytes;
  my $why = !$self->{verify}
    ? undef
    : Perlier::Verify->new(perlier => $self, document => 1)->differences(
      $text,
      $formatted,
      $bytes,
      $out,
    );
  return Perlier::Result->new(%res, status => 'refused', reason => $why)
    if defined $why;
  return Perlier::Result->new(%res, status => 'formatted');
}

# What was left as written is found anew by the next run, which must come
# to the same statements and change nothing
sub _again($self, $try, $file) {
  return $try if defined $try->{why} || !@{$try->{kept} // []};
  my $again = $self->format_source($try->{output}, $file, _again => 1);
  return $try if $again->status eq 'unchanged';
  return { %$try, why => 'not idempotent', second => $again->output };
}

# The result with the units of @$kept (see _units) left as written, and
# why it fails, if it does
sub _try($self, $source, $kept) {
  my ($text, $bytes, $range) = @$source{qw(text bytes range)};
  my ($out, $verbatim) = $self->_render(
    $text,
    $source->{root},
    $range,
    $kept,
    $source->{examples},
  );
  my $out_bytes = Encode::encode($source->{encoding}, $out);
  my %try = (output => $out_bytes, verbatim => $verbatim, kept => $kept);
  return \%try if $out_bytes eq $bytes || !$self->{verify};

  # A range, formatted in place, may come out differently the next time:
  # worth checking whatever the options. The next run's range is not known;
  # this one's statements are, at the same places in the result, and those
  # left as written stay so, as they fail again. (Without a range, _again
  # makes the next run itself.)
  if ($self->{check_stable} || $range) {
    my $root = $self->parse($out)->root_node;
    my ($same_range, $same_kept) = _same($root, $range, $kept);
    return { %try, why => 'not idempotent' } if !$same_kept;
    my ($again) = $self->_render(
      $out,
      $root,
      $same_range,
      $same_kept,
      $source->{examples},
    );
    return { %try, why => 'not idempotent', second => $again }
      if $again ne $out;
  }
  my $why = $source->{verify}->differences($text, $out, $bytes, $out_bytes);
  return { %try, why => $why };
}

# $range and @$kept in the result, whose tree is $root; nothing if its
# statements are not those of the original. The text before each list of a
# range is the same, so the same child indexes lead there.
sub _same($root, $range, $kept) {
  my @lists;
  my $same_range;
  if ($range) {
    for my $list (@{$range->{lists}}) {
      my $node = _node_at($root, $list->{path}) // return;
      my @units = _units($node);
      return if @units != $list->{count};
      push @lists, { node => $node, units => \@units };
    }
    $same_range = {
      %$range,
      units => [
        map {
          _in_list($lists[$_->{list}]{units}[$_->{path}[0]], $_->{list})
        } @{$range->{units}},
      ],
    };
  }
  my @same_kept;
  for my $unit (@$kept) {
    my $list = defined $unit->{list} ? $lists[$unit->{list}]{node} : $root;
    my $node = _unit_at($list, $unit->{path}) // return;
    push @same_kept, { %$unit, node => $node };
  }
  return ($same_range, \@same_kept);
}

sub _keys(@nodes) {
  return { map { Perlier::Format::Node::key($_) => 1 } @nodes };
}

# Statements left as written, one by one, until the rest passes: bisection
# over the statements of the file finds k that fail among n in about
# 2k*log2(n) verifications. A statement that fails, if it is a package,
# class or sub with a body, then gets the same over its body's statements,
# and so on down.
# $failed is the result that failed as a whole: it is returned if leaving
# all of the file's statements as written fails too, or if the search takes
# more verifications than finding about MOST_KEPT statements would.
use constant MOST_KEPT => 4;

# Statements the grammar cannot read are the likely culprits: if leaving
# them as written passes, only they are searched.
sub _keep($self, $source, $failed) {
  my @units = $source->{range}
    ? @{$source->{range}{units}}
    : _units($source->{root});
  return $failed if !@units;
  my @broken = _broken(@units);
  my $n = scalar map { ($_, _inner($_)) } @units;
  my $limit = 3 + MOST_KEPT * (2 * length(sprintf '%b', $n) + 2);
  my ($runs, %tried) = (0, '' => $failed);
  my $test = sub ($kept) {
    my $id = join ',', sort map { $_->{id} } @$kept;
    return $tried{$id} //= do {
      die { over_budget => 1 } if ++$runs > $limit;
      $self->_try($source, $kept);
    };
  };
  my $result = eval {
    my $suspects = @broken && !defined $test->(\@broken)->{why};
    @units = @broken if $suspects;
    return undef if !$suspects && defined $test->(\@units)->{why};
    my @kept = $self->_search(\@units, [], $failed->{why}, $test);
    my @todo = grep { _inner($_) } @kept;
    while (my $unit = shift @todo) {
      my @rest = grep { $_ != $unit } @kept;
      my $without = $test->(\@rest);
      if (!defined $without->{why}) {
        @kept = @rest;
        next;
      }
      my @inner = _inner($unit);
      next if defined $test->([@rest, @inner])->{why};
      my @found = $self->_search(\@inner, \@rest, $without->{why}, $test);
      @kept = (@rest, @found);
      push @todo, grep { _inner($_) } @found;
    }
    my $final = $test->(\@kept);
    defined $final->{why}
      ? undef
      : {
        %$final,
        kept => [
          sort { $a->{node}->start_char <=> $b->{node}->start_char } @kept,
        ],
      };
  };
  return $result // $failed if !$@;
  die $@ if ref $@ ne 'HASH' || !$@->{over_budget};
  return {
    %$failed,
    why =>
      "$failed->{why}; no statements to leave as written found in " .
      "$limit verifications",
  };
}

# Leaving $base as written fails with $why, leaving @$units as well passes.
# Returns the units of @$units that must stay as written, each with why it
# fails when formatted.
sub _search($self, $units, $base, $why, $test) {
  return { %{$units->[0]}, why => $why } if @$units == 1;
  my $half = int(@$units / 2);
  my @first = @$units[0 .. $half - 1];
  my @second = @$units[$half .. $#$units];
  my $with_first = $test->([@$base, @first]);
  return $self->_search(\@first, $base, $why, $test)
    if !defined $with_first->{why};
  my @need = $self->_search(
    \@second,
    [@$base, @first],
    $with_first->{why},
    $test,
  );
  my $without_first = $test->([@$base, @need]);
  return @need if !defined $without_first->{why};
  return (
    $self->_search(\@first, [@$base, @need], $without_first->{why}, $test),
    @need,
  );
}

my %NOT_A_UNIT = map { $_ => 1 } qw(comment pod ERROR heredoc_content);
my %HAS_BODY = map { $_ => 1 } qw(
  package_statement class_statement subroutine_declaration_statement
  method_declaration_statement
);

# What may be left as written: the statements below $node, up to __END__.
# A path of indexes names each across the original and the result.
sub _units($node, @path) {
  my @units;
  for my $k ($node->child_nodes) {
    last if $k->type eq 'eof_marker';
    next if !$k->is_named || $k->is_missing || $NOT_A_UNIT{$k->type};
    my @at = (@path, scalar @units);
    push @units, { node => $k, path => \@at, id => join('.', @at) };
  }
  return @units;
}

# The statements to format, of $range or the file, that the grammar
# cannot read (see _broken)
sub _unreadable($root, $range) {
  return _broken($range ? @{$range->{units}} : _units($root));
}

# The statements of @units that the grammar cannot read, each as deep down
# as the error lies: formatted, they would lose what it skipped
sub _broken(@units) {
  return map {
    my $node = $_->{node};
    my @inner = _inner($_);
    my $outside =
      grep { $_->type ne 'block' && $_->has_error } $node->child_nodes;
    !$node->has_error
      ? ()
      : @inner && !$outside
        ? _broken(@inner)
        : { %$_, why => 'parse error' };
  } @units;
}

# The statements of a package's, class's or sub's body
sub _inner($unit) {
  return if !$HAS_BODY{$unit->{node}->type};
  my ($body) = grep { $_->type eq 'block' } $unit->{node}->child_nodes;
  return if !$body;
  my @inner = _units($body, @{$unit->{path}});
  return @inner if !defined $unit->{list};
  return map { _in_list($_, $unit->{list}) } @inner;
}

# A unit of the $k-th list of a range: its path starts there
sub _in_list($unit, $k) {
  return { %$unit, list => $k, id => "$k:" . join('.', @{$unit->{path}}) };
}

# The statement at $path below the list $list, the file or a block
sub _unit_at($list, $path) {
  my ($first, @rest) = @$path;
  my $unit = (_units($list))[$first];
  $unit = $unit && (_inner($unit))[$_] for @rest;
  return $unit && $unit->{node};
}

# Where ranges of the text, [$start, $end) in characters, apply: the
# statements each touches, of the innermost list of statements that holds
# it (the file, or a block whose statements stand on lines of their own).
# A position ($start == $end) touches the statement it is in or ends.
# $ranges: one [$start, $end] or a list of them; $end may be undef for the
# end of the text. Each range touches statements by itself. Undef for no range
# or one over all of the text: the whole file.
#   { lists => [{ path => child indexes from the root, count => units }],
#     units => [units of the lists that a range touches],
#     tab_width => $tab_width }
sub _range($root, $text, $ranges, $tab_width) {
  $tab_width //= 2;
  Perlier::Config::valid_width(tab_width => $tab_width);
  return undef if !$ranges;
  my $length = length $text;
  my @ranges = _ranges($length, $ranges);
  return undef if grep { $_->[0] == 0 && $_->[1] == $length } @ranges;

  # Each range touches statements by itself, a position as a position
  my (%lists, @order);
  for my $r (sort { $a->[0] <=> $b->[0] || $a->[1] <=> $b->[1] } @ranges) {
    my ($list, $path, $touched) = _touched($root, @$r);
    my $id = join '.', @$path;
    push @order, $id if !$lists{$id};
    $lists{$id} //= { path => $path, node => $list, touched => {} };
    $lists{$id}{touched}{$_} = 1 for @$touched;
  }
  # A list inside a statement that another range formats goes with it
  my @spans = map {
    my $l = $lists{$_};
    my @units = _units($l->{node});
    map {
      [$units[$_]{node}->start_char, $units[$_]{node}->end_char]
    } keys %{$l->{touched}};
  } @order;
  my @lists = grep {
    my $n = $lists{$_}{node};
    !grep {
      $_->[0] <= $n->start_char &&
        $n->end_char <= $_->[1] &&
        ($_->[1] - $_->[0]) > ($n->end_char - $n->start_char)
    } @spans;
  } @order;
  my (@out, @units);
  for my $k (0 .. $#lists) {
    my $l = $lists{$lists[$k]};
    my @all = _units($l->{node});
    push @out, { path => $l->{path}, count => scalar @all };
    push @units,
      map { _in_list($all[$_], $k) } sort { $a <=> $b } keys %{$l->{touched}};
  }
  return { lists => \@out, units => \@units, tab_width => $tab_width };
}

# $ranges (see _range) as a list of [$start, $end], within the text
sub _ranges($length, $ranges) {
  return map {
    my ($from, $to) = @$_;
    $from //= 0;
    $to //= $length;
    die "the range ends before it starts\n" if $to < $from;
    [map { $_ < 0 ? 0 : $_ > $length ? $length : $_ } $from, $to];
  } ref $ranges->[0] ? @$ranges : ($ranges);
}

my %STATEMENT_BLOCK = map { $_ => 1 } qw(else elsif);

# Whether $block is a list of statements a range may format alone: one that
# block() prints broken, with its statements on lines of their own, and the
# range within its braces
sub _statement_list($block, $from, $to) {
  my $type = $block->type;
  return !!0 if $type ne 'block' && $type ne 'block_statement';
  my $parent = $block->parent->type;
  return !!0
    if $type eq 'block'
      ? $parent !~ /_statement\z/ && !$STATEMENT_BLOCK{$parent}
      : $parent ne 'source_file' && $parent ne 'block';
  my @kids = $block->child_nodes;
  my ($open) = grep { !$_->is_named && $_->type eq '{' } @kids;
  my ($close) = grep { !$_->is_named && $_->type eq '}' } reverse @kids;
  my ($first) = grep { $_->is_named } @kids;
  return (
    $open &&
    $close &&
    $first &&
    $first->start_row > $open->start_row &&
    $from >= $open->end_char &&
    $to <= $close->start_char
  );
}

# The innermost list of statements that holds [$from, $to), its path, and
# the indexes of its units that the range touches
sub _touched($root, $from, $to) {
  my ($list, $node) = ($root, $root);
  my (@path, @at);
  DOWN: while (1) {
    my @kids = $node->child_nodes;
    for my $i (0 .. $#kids) {
      my $k = $kids[$i];
      next
        if $k->start_char > $from ||
          $k->end_char < $to ||
          $k->end_char <= $from;
      # What perlier-ignore keeps stays whole: no list inside it
      last DOWN if defined _ignored(\@kids, $i);
      push @at, $i;
      $node = $k;
      if (_statement_list($k, $from, $to)) {
        $list = $k;
        @path = @at;
      }
      next DOWN;
    }
    last;
  }
  # A statement reaches to the end of its semicolon
  my @kids = $list->child_nodes;
  my %end = map {
    my $i = $_;
    my $end = $kids[$i]->end_char;
    $end = $kids[$i + 1]->end_char if $i < $#kids && $kids[$i + 1]->type eq ';';
    (Perlier::Format::Node::key($kids[$i]) => $end);
  } 0 .. $#kids;
  my @units = _units($list);
  my @touched = grep {
    my ($start, $end) = (
      $units[$_]{node}->start_char,
      $end{Perlier::Format::Node::key($units[$_]{node})},
    );
    $from == $to
      ? $start <= $from && $from <= $end
      : $start < $to && $from < $end;
  } 0 .. $#units;
  return ($list, \@path, \@touched);
}

sub _node_at($root, $path) {
  my $node = $root;
  $node = $node && ($node->child_nodes)[$_] for @$path;
  return $node;
}

# --- POD examples ---------------------------------------------------------

# The Perl examples of the POD of $text that formatting changes, those
# that $ranges (see _range; all if undef) touch, and why others stay as
# written, where their authors should know:
#   { document, pods => how many, format => [[pod, example], ...],
#     notes => [[why, first line, last line], ...], prove => $prove }
# $root: the text's syntax tree; undef for a POD document, such as a .pod
# file, where all is POD or ignored. $prove: whether a change must be
# verified (see _example).
sub _examples($self, $text, $root, $ranges, $prove) {
  my %plan = (
    document => !$root,
    format => [],
    notes => [],
    prove => $prove,
  );
  return \%plan if !$self->{examples};
  my @ranges = $ranges ? _ranges(length $text, $ranges) : ();
  my @pods = _pods($text, $root);
  $plan{pods} = @pods;
  my @examples = examples(map { $_->{text} } @pods);
  for my $i (grep { $pods[$_]{editable} } 0 .. $#pods) {
    my $pod = $pods[$i];
    for my $j (0 .. $#{$examples[$i]}) {
      my $e = $examples[$i][$j];
      next if !_formattable($e);
      my ($from, $to) = map { $pod->{start} + $_ } @$e{qw(from to)};
      next
        if @ranges &&
          !grep {
            $_->[0] == $_->[1]
              ? $from <= $_->[0] && $_->[0] <= $to
              : $from < $_->[1] && $_->[0] < $to
          } @ranges;
      my $example = substr $pod->{text}, $e->{from}, $e->{to} - $e->{from};
      my $done = $self->_example($example, $e, $prove);
      push @{$plan{format}}, [$i, $j] if defined $done->{out};
      next if !$done->{note};
      my $first = $pod->{row} + $e->{row} + 1;
      push @{$plan{notes}}, [
        $done->{note},
        $first,
        $first + ($example =~ tr/\n//),
      ];
    }
  }
  return \%plan;
}

# The POD of $text, whose syntax tree is $root, or which is a POD document
# without one (see Perlier::Pod)
sub _pods($text, $root) {
  return $root ? Perlier::Pod::pods($root) : Perlier::Pod::document_pods($text);
}

# Whether perlier may format example $e: Perl, and indented on every line,
# as it will be again
sub _formattable($e) {
  return $e->{perl} && length $e->{indent};
}

# $out with the examples of $plan (see _examples) formatted. Its POD is that
# of the text the plan was made for, the same examples in the same places.
sub _format_examples($self, $out, $plan) {
  return $out if !@{$plan->{format}};
  my @pods = _pods(
    $out,
    $plan->{document} ? undef : $self->parse($out)->root_node,
  );
  return $out if @pods != $plan->{pods};
  my @examples = examples(map { $_->{text} } @pods);
  my @edits;
  for my $at (@{$plan->{format}}) {
    my ($i, $j) = @$at;
    my ($pod, $e) = ($pods[$i], $examples[$i][$j]);
    next if !$e || !_formattable($e) || !$pod->{editable};
    my $example = substr $pod->{text}, $e->{from}, $e->{to} - $e->{from};
    my $new = $self->_example($example, $e, $plan->{prove})->{out} // next;
    push @edits, [
      $pod->{start} + $e->{from},
      length $example,
      indented($new =~ s/\r?\n\z//r, $e->{indent}),
    ];
  }
  # From the end, so that the positions before stay where they were
  substr $out, $_->[0], $_->[1], $_->[2]
    for sort { $b->[0] <=> $a->[0] } @edits;
  return $out;
}

my $NOT_PERL =
  'POD block is not Perl; mark it with =for highlighter language=...';

# Below that, a line holds too little code: deep examples overflow instead
use constant EXAMPLE_WIDTH => 20;

# Example $e (see Perlier::Pod), $text in its POD, formatted:
#   { out => its code formatted, if that changes it, or else
#     note => why it stays as written, where its author should know, or
#     left => why it stays as written otherwise }
# Its code is formatted as a file of its own, at the width left beside its
# indentation (tabs to 8 columns, as Pod::Simple expands them). $prove: the
# result must be verified (see _example_differences), else it stays.
sub _example($self, $text, $e, $prove) {
  my $width = $self->{options}{print_width};
  $width = List::Util::max(
    $width - columns($e->{indent}, 8),
    List::Util::min($width, EXAMPLE_WIDTH),
  );
  my $code = code($text, $e->{indent});
  my $key = join "\0", $width, $e->{explicit} ? 1 : 0, $prove ? 1 : 0, $code;
  return $self->{example}{$key} //= do {
    my $perlier =
      $self->{nested}{$width} //= Perlier->new(
        %{$self->{options}},
        print_width => $width,
        examples => !!0,
      );
    $self->_format_example($perlier, $code, $e->{explicit}, $prove);
  };
}

sub _format_example($self, $perlier, $code, $explicit, $prove) {
  my $root = $perlier->parse($code)->root_node;
  if ($root->has_error) {
    # Perl with parts left out: no other language reads so
    my $elided =
      !$perlier
        ->parse($code =~ s/\.\.\./___/gr)
        ->root_node
        ->has_error;
    return $explicit || $elided
      ? { left => 'parse error' }
      : { note => $NOT_PERL };
  }
  return { left => 'a list fragment' } if _list_fragment($root);
  my ($out) = $perlier->format_text($code);
  return { left => 'unchanged' } if $out eq $code;
  return { note => $NOT_PERL } if !$explicit && !_looks_like_perl($root);
  my ($again) = $perlier->format_text($out);
  return { left => 'not idempotent' } if $again ne $out;
  my $why = $prove ? $self->_example_differences($code, $out) : undef;
  return defined $why ? { left => $why } : { out => $out };
}

# Whether the code ends a statement with a comma, as items of a list do,
# such as `key => sub { ... },`: formatted, the comma would become `;`
sub _list_fragment($root) {
  my @kids = $root->child_nodes;
  for my $i (0 .. $#kids) {
    next if $kids[$i]->type ne 'expression_statement';
    next if $i < $#kids && $kids[$i + 1]->type eq ';';
    my $last = $kids[$i];
    $last = ($last->child_nodes)[-1] while $last->child_count;
    return !!1 if $last->type eq ',';
  }
  return !!0;
}

my %PERLISH = map { $_ => 1 } qw(
  -> => scalar array hash glob arraylen block function_call_expression yadayada
  use_statement package_statement subroutine_declaration_statement
);

# Whether code that parses as Perl is likely Perl: each of its statements
# ends with a semicolon, or has a variable, an arrow, a block, a call
# with parentheses or `...`. Shell commands, prose and module names also parse,
# and would gain a semicolon.
sub _looks_like_perl($root) {
  my @kids = $root->child_nodes;
  for my $i (0 .. $#kids) {
    my $k = $kids[$i];
    next
      if !$k->is_named ||
        $k->type =~ /\A(?:comment|pod|eof_marker|data_section)\z/;
    next if $i < $#kids && $kids[$i + 1]->type eq ';';
    return !!0 if !_holds_perlish($k);
  }
  return !!1;
}

sub _holds_perlish($node) {
  my @todo = ($node);
  while (my $n = shift @todo) {
    return !!1 if $PERLISH{$n->type};
    push @todo, $n->child_nodes;
  }
  return !!0;
}

# Undef if the code of an example, $is, reads as $was does by the tokens
# (see Perlier::Verify, fragment), else why not; never compiled
sub _example_differences($self, $was, $is) {
  ($was, $is) = map { s/\r(?=\n|\z)//gr } $was, $is;
  my $proven =
    $self->{proven}{"$was\0$is"} //= do {
      my $verify = Perlier::Verify->new(perlier => $self, fragment => 1);
      my ($was_bytes, $is_bytes) =
        map { Encode::encode('UTF-8', $_) } $was, $is;
      [$verify->differences($was, $is, $was_bytes, $is_bytes)];
    };
  return $proven->[0];
}

sub _decode($bytes) {
  my $copy = $bytes;
  my $text = eval { Encode::decode('UTF-8', $copy, Encode::FB_CROAK()) };
  return ($text, 'UTF-8') if defined $text;
  return (Encode::decode('latin1', $bytes), 'latin1');
}

package Perlier::Result;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

use constant STATUS => { map { $_ => $_ } qw(formatted unchanged refused) };

sub new($class, %f) {
  die "unknown status $f{status}" if !STATUS->{$f{status}};
  return bless { %f }, $class;
}

sub status($self) {
  return $self->{status};
}
sub reason($self) {
  return $self->{reason};
}
sub output($self) {
  return $self->{output};
}
sub input($self) {
  return $self->{input};
}
sub verbatim($self) {
  return @{$self->{verbatim}};
}
# Statements left as written because they failed formatted:
# [reason, first line, last line]
sub kept($self) {
  return @{$self->{kept} // []};
}
# POD examples left as written that their authors should mark as another
# language: [reason, first line, last line]
sub notes($self) {
  return @{$self->{notes} // []};
}
sub second($self) {
  return $self->{second};
}
sub is_refused($self) {
  return $self->{status} eq 'refused';
}
sub changed($self) {
  return $self->{status} eq 'formatted';
}

1;

__END__

=encoding utf-8

=head1 NAME

Perlier - an opinionated formatter for Perl, in the spirit of Prettier

=head1 SYNOPSIS

=for highlighter language=shell

  perlier --write lib t

=for highlighter perl

  use Perlier;
  my $result = Perlier->for_file($path)->format_source($bytes, $path);
  print $result->output if !$result->is_refused;

=head1 DESCRIPTION

Layout follows Prettier: the same code always comes out the same, however it
was laid out. Each result is verified: the original and the formatted code
must compile to the same op tree (L<B::Deparse>), keep every comment, POD and
heredoc, and format to themselves again. A statement that fails is left as
written, and the rest formatted; a file that fails even so is left alone.

The Perl examples in POD, its verbatim paragraphs, are formatted too, each
by itself, and only where the tokens prove it: an example is never
compiled. C<=for highlighter> names the language of those after it
(L<Pod::Simple::XHTML::WithHighlightConfig>, as MetaCPAN reads it), Perl
until then. An example that does not read as Perl is left as written,
with a note. In a POD document, such as a F<.pod> file, only the examples
change.

See L<perlier> for the command line, and the README at
L<https://github.com/pmb0/perlier> for examples.

=head1 OPTIONS

One: C<print_width>, the line width, 80 by default (Prettier's
C<printWidth>). The rest of the layout is fixed: two spaces per
indentation level, never tabs; a list that breaks ends with a comma;
braces are padded, C<{ a =E<gt> 1 }>; lines end as the file's first line
does.

C<for_file> takes it from the environment variable
C<PERLIER_PRINT_WIDTH>, else from C<max_line_length> in F<.editorconfig>,
as editors read it: the F<.editorconfig> nearest to the file first, up to
one with C<root = true>, and in each the last section that matches the
file and sets it. C<off> and C<unset> mean the default. A width is a
whole number from 1 to 10000; F<.editorconfig> ignores any other, as
editors do with values they cannot read.

=head1 METHODS

=head2 new

  my $perlier = Perlier->new(%options, inc => \@dirs, verify => 1);

C<%options>: see L</OPTIONS>. C<inc>: library paths for compiling the code
to verify it. C<verify>: whether to verify (default true). C<check_stable>:
whether a verified result must also format to itself (default true).
C<examples>: whether to format the Perl examples in POD (default true).

=head2 for_file

  my $perlier = Perlier->for_file($path, %arguments);

Like C<new>, with the line width for C<$path> (see L</OPTIONS>);
C<%arguments> win.

=head2 format_source

  my $result = $perlier->format_source($bytes, $path);
  my $result = $perlier->format_source($bytes, $path, range => [$start, $end]);

C<$path> (optional) is the file the code was read from: verification
compiles the code as if it ran from there (C<$0>, C<__FILE__>, L<FindBin>).
Returns a result with C<status> (C<formatted>, C<unchanged> or C<refused>),
C<output> (bytes), if refused, C<reason>, C<kept>: the statements left as
written because they failed formatted, and C<notes>: the POD examples left
as written because they do not read as Perl; each as C<[reason, first
line, last line]>.

C<pod>: whether the bytes are a POD document, as a C<$path> ending in
F<.pod> is by default. Then only its Perl examples change, and nothing is
compiled.

C<range>: format only the statements that the characters from C<$start>
(inclusive) to C<$end> (exclusive) touch, counted in Unicode code points
of the decoded text; C<$end> may be undef for the end of the text. Several
ranges are a list of such pairs, C<< range => [[$start, $end], ...] >>, all
into the text as given; the statements any of them touches are
formatted, those of overlapping ranges together. A range is
widened to whole statements of the innermost block that holds it, each
printed at the indentation of the line it starts on, with that line's
whitespace as written, tabs or spaces; so are the POD examples a range
touches. The rest of the text stays byte for byte. The result is
verified as a whole.

C<tab_width>: how many columns a tab in that whitespace counts for when
measuring lines against the width, 2 by default; perlier never writes
tabs. The command line takes it from F<.editorconfig>, as editors do:
C<tab_width>, else a numeric C<indent_size>, else 2; C<--print-width> does
not change it.

=head2 is_pod_document

  Perlier::is_pod_document($path);

Whether C<format_source> reads the file at C<$path> as a POD document by
default: a F<.pod> file.

=head2 format_text

  my ($text, $verbatim) = $perlier->format_text($text, range => [$start, $end]);

Characters in, characters out, without verification; C<range>,
C<tab_width> and C<pod> as for C<format_source>.

=head1 LICENSE

Copyright (C) 2026 Philipp Busse.

This library is free software; you can redistribute it and/or modify it
under the same terms as Perl itself.

It includes tree-sitter (L<https://github.com/tree-sitter/tree-sitter>) and
the generated sources of tree-sitter-perl
(L<https://github.com/tree-sitter-perl/tree-sitter-perl>), both under the MIT
license: see vendor/*/LICENSE in the distribution.

=head1 AUTHOR

Philipp Busse E<lt>pmb@heise.deE<gt>

=cut
