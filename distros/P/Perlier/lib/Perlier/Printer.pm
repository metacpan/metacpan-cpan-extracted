package Perlier::Printer;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# Lays out a Perlier::Doc in the given width. Same algorithm as Prettier's
# printDocToString: a group is printed flat if its flat form, together with
# whatever must follow on the same line, fits the remaining width; else its
# lines break - all of them, never some. Only a fill breaks some of its
# lines: those before content that does not fit.

use List::Util qw(first);
use Exporter 'import';
our @EXPORT_OK = qw(print_doc columns);

use constant { FLAT => 0, BREAK => 1 };

# One indentation level
use constant STEP => 2;

# Options: width, indent (of the doc's lines, in columns), lead (the
# whitespace that makes that indent, as written; else spaces), column
# (where its first line starts; the indent by default)
sub print_doc($doc, %opt) {
  my $width = $opt{width} // 80;
  my $base = $opt{indent} // 0;
  my $lead = $opt{lead};
  my $margin = sub ($n) {
    defined $lead && $n >= $base ? $lead . ' ' x ($n - $base) : ' ' x $n;
  };
  _propagate_breaks($doc);

  my @out;
  my $pos = $opt{column} // $opt{indent} // 0;
  my (@suffix, @after);
  # The indentation of the line being printed, for text after it
  my $line_lead = $lead // ' ' x $base;
  my @cmds = ([$opt{indent} // 0, BREAK, $doc]);
  my %modes; # group id => the mode it was printed in
  my %layout = (modes => \%modes, width => $width);

  while (@cmds || @suffix) {
    # The doc ends: its last line's suffixes still follow
    if (!@cmds) {
      push @cmds, reverse @suffix;
      @suffix = ();
    }
    my ($ind, $mode, $d) = @{pop @cmds};
    if (!ref $d) {
      push @out, $d;
      $pos = _advance($pos, $d);
      next;
    }
    if (ref $d eq 'ARRAY') {
      push @cmds, [$ind, $mode, $_] for reverse @$d;
      next;
    }
    my $t = $d->{t};
    if ($t eq 'indent') {
      push @cmds, [$ind + STEP, $mode, $d->{c}];
    } elsif ($t eq 'group') {
      my $m =
        $mode == FLAT && !$d->{brk}
          ? FLAT
          : !$d->{brk} &&
            _fits([$ind, FLAT, $d->{c}], \@cmds, $width - $pos, \%layout)
            ? FLAT
            : BREAK;
      $modes{$d->{id}} = $m if defined $d->{id};
      push @cmds, [$ind, $m, $d->{c}];
    } elsif ($t eq 'cgroup') {
      my @states = @{$d->{states}};
      if ($mode == FLAT && !$d->{brk}) {
        push @cmds, [$ind, FLAT, $states[0]];
        next;
      }
      # Like Prettier: an alternative is tried as printed flat; groups
      # inside it that must break still do.
      my $fits = sub ($state) {
        _fits(
          [$ind, FLAT, $state],
          \@cmds,
          $width - $pos,
          \%layout,
          whole => $d->{whole},
        );
      };
      my $chosen =
        first { $fits->($_) } @states[($d->{brk} ? 1 : 0) .. $#states - 1];
      push @cmds,
        defined $chosen ? [$ind, FLAT, $chosen] : [$ind, BREAK, $states[-1]];
    } elsif ($t eq 'fill') {
      push @cmds, _fill($ind, $mode, $d, $width - $pos, \%layout);
    } elsif ($t eq 'if_break') {
      my $m = defined $d->{group} ? $modes{$d->{group}} // FLAT : $mode;
      push @cmds, [$ind, $mode, $m == BREAK ? $d->{brk} : $d->{flat}];
    } elsif ($t eq 'line_suffix') {
      push @suffix, [$ind, $mode, $d->{c}];
    } elsif ($t eq 'after_line') {
      push @after, $d;
    } elsif ($t eq 'line') {
      if ($mode == FLAT && !$d->{hard}) {
        next if $d->{soft};
        push @out, ' ';
        $pos++;
        next;
      }
      if (@suffix) {
        # Print the pending trailing comments first, then this line again.
        push @cmds, [$ind, $mode, $d], reverse @suffix;
        @suffix = ();
        next;
      }
      _flush_after(\@out, \@after, $line_lead);
      _trim_trailing(\@out) if !$d->{keep_space};
      if ($d->{literal}) {
        push @out, "\n";
        ($pos, $line_lead) = (0, '');
      } else {
        $line_lead = $margin->($ind);
        push @out, "\n" . $line_lead;
        $pos = $ind;
      }
    } elsif ($t eq 'trim') {
      _trim_trailing(\@out);
      my $line = '';
      for my $part (reverse @out) {
        $line = $part . $line;
        last if $part =~ /\n/;
      }
      ($pos, $line_lead) = (_advance($opt{column} // $base, $line), '');
    } elsif ($t eq 'break_parent') {
      # only a marker for _propagate_breaks
    } else {
      die "unknown doc command '$t'";
    }
  }
  _flush_after(\@out, \@after, $line_lead);
  _trim_trailing(\@out);
  return join '', @out;
}

# The pending after_line texts (see Perlier::Doc), each on lines of its own
sub _flush_after($out, $after, $line_lead) {
  return if !@$after;
  _trim_trailing($out);
  push @$out, map { "\n" . _shifted($_, $line_lead) } @$after;
  @$after = ();
  return;
}

sub _shifted($d, $line_lead) {
  my ($text, $from) = @$d{qw(text shift_from)};
  return $text if !defined $from || $from eq $line_lead;
  return $text if "$from$line_lead" =~ /[^ ]/;
  my $by = length($line_lead) - length $from;
  return $text if -$by > $d->{shift_max};
  return $text =~ s/^(?=.)/' ' x $by/mger if $by > 0;
  my $cut = -$by;
  return $text =~ s/^ {$cut}//mgr;
}

# The commands for the first content and separator of a fill, and the fill
# of the rest, as Prettier's: the separator stays flat if the content after
# it fits too. What follows the fill is not measured. The rest is the same
# fill from a later part on: copying it each time would be quadratic.
sub _fill($ind, $mode, $d, $rem, $layout) {
  my $from = $d->{from} // 0;
  my $parts = $d->{parts};
  my $left = @$parts - $from;
  return if $left <= 0;
  my ($content, $separator, $next) = @$parts[$from .. $from + 2];
  my $fits = sub ($doc) {
    _fits([$ind, FLAT, $doc], [], $rem, $layout, must_be_flat => !!1);
  };
  my $content_mode = $fits->($content) ? FLAT : BREAK;
  return [$ind, $content_mode, $content] if $left == 1;
  my $separator_mode =
    $left == 2
      ? $content_mode
      : $fits->([$content, $separator, $next])
        ? FLAT
        : BREAK;
  # Popped in reverse: content, separator, then the rest
  return (
    [$ind, $mode, { %$d, from => $from + 2 }],
    [$ind, $separator_mode, $separator],
    [$ind, $content_mode, $content],
  );
}

# How wide text on one line is, with tabs to the next multiple of $tab
sub columns($text, $tab) {
  my $col = 0;
  $col = $_ eq "\t" ? $col + $tab - $col % $tab : $col + 1 for split //, $text;
  return $col;
}

# Width is counted in characters; the caller hands in decoded text.
sub _advance($pos, $text) {
  my $nl = rindex $text, "\n";
  return $nl < 0 ? $pos + length $text : length($text) - $nl - 1;
}

sub _trim_trailing($out) {
  while (@$out) {
    $out->[-1] =~ s/[ \t]+\z//;
    last if length $out->[-1];
    pop @$out;
  }
}

# Whether $next, followed by the rest of the current line from @$rest,
# fits in $width columns. Stops at the first line that is broken anyway,
# unless whole.
# Options: must_be_flat, never if a group in it must break; whole, $next
# fits only if its other lines fit, too, up to the end of its last line
# with the rest that follows there. A line counts only if $next lays out
# text on it itself: the lines of a group breaking in $next are that
# group's to lay out, also with what follows them.
sub _fits($next, $rest, $width, $layout, %opt) {
  my @todo = ($next);
  my $rest_idx = @$rest;
  my $in_rest = !!0;
  # Past the first line of $next; whether the current line holds text
  # that $next lays out itself
  my ($broke, $own) = (!!0, !!0);
  while (1) {
    return !!0 if $width < 0 && ($own || !$broke);
    if (!@todo) {
      return !!1 if $rest_idx == 0;
      push @todo, $rest->[--$rest_idx];
      $in_rest = !!1;
      next;
    }
    my ($ind, $mode, $d) = @{pop @todo};
    if (!ref $d) {
      $own ||= !$in_rest && $mode == FLAT if length $d;
      my $nl = index $d, "\n";
      if ($nl < 0) {
        $width -= length $d;
        next;
      }
      return !!0 if $nl > $width && ($own || !$broke);
      return !!1 if !$opt{whole} || $in_rest;
      ($broke, $own) = (!!1, $mode == FLAT);
      $width = $layout->{width} - (length($d) - rindex($d, "\n") - 1);
      next;
    }
    if (ref $d eq 'ARRAY') {
      push @todo, [$ind, $mode, $_] for reverse @$d;
      next;
    }
    my $t = $d->{t};
    if ($t eq 'indent') {
      push @todo, [$ind + STEP, $mode, $d->{c}];
    } elsif ($t eq 'group') {
      return !!0 if $opt{must_be_flat} && $d->{brk};
      push @todo, [$ind, $d->{brk} ? BREAK : $mode, $d->{c}];
    } elsif ($t eq 'cgroup') {
      return !!0 if $opt{must_be_flat} && $d->{brk};
      my $m = $d->{brk} ? BREAK : $mode;
      push @todo, [$ind, $m, $m == BREAK ? $d->{states}[-1] : $d->{states}[0]];
    } elsif ($t eq 'fill') {
      my $parts = $d->{parts};
      push @todo, [$ind, $mode, $parts->[$_]]
        for reverse(($d->{from} // 0) .. $#$parts);
    } elsif ($t eq 'if_break') {
      my $m = defined $d->{group}
        ? $layout->{modes}{$d->{group}} // FLAT
        : $mode;
      push @todo, [$ind, $mode, $m == BREAK ? $d->{brk} : $d->{flat}];
    } elsif ($t eq 'line' && ($mode == BREAK || $d->{hard})) {
      return !!1 if !$opt{whole} || $in_rest;
      ($broke, $own) = (!!1, !!0);
      $width = $layout->{width} - ($d->{literal} ? 0 : $ind);
    } elsif ($t eq 'line' && !$d->{soft}) {
      $width--;
      $own ||= !$in_rest;
    } elsif ($t eq 'trim' && $broke) {
      $width = $layout->{width};
    }
  }
}

# A group containing a forced break (hardline, broken group) can never be
# flat; marking it up front keeps _fits from considering it.
sub _propagate_breaks($doc) {
  # Documents nest as deep as the code does: long chains go deep
  no warnings 'recursion';
  my %seen;
  my $walk;
  $walk = sub ($d) {
    return !!0 if !ref $d;
    return $seen{$d} if exists $seen{$d};
    my $brk = !!0;
    if (ref $d eq 'ARRAY') {
      for (@$d) {
        $brk = !!1 if $walk->($_);
      }
    } else {
      my $t = $d->{t};
      if ($t eq 'break_parent') {
        $brk = !!1;
      } elsif ($t eq 'group') {
        $d->{brk} = !!1 if $walk->($d->{c});
        $brk = $d->{brk};
      } elsif ($t eq 'cgroup') {
        # Never marked broken from inside: the alternatives exist precisely
        # to choose among layouts whose parts break. But what holds it
        # breaks when even the first alternative must, as Prettier's
        # arguments and member chains add a breakParent then.
        my ($first, @rest) = @{$d->{states}};
        $brk = $walk->($first);
        $walk->($_) for @rest;
      } elsif ($t eq 'if_break') {
        my $b = $walk->($d->{brk});
        my $f = $walk->($d->{flat});
        $brk = $b || $f;
      } elsif ($t eq 'indent') {
        $brk = $walk->($d->{c});
      } elsif ($t eq 'fill') {
        for (@{$d->{parts}}) {
          $brk = !!1 if $walk->($_);
        }
      } elsif ($t eq 'line_suffix') {
        $walk->($d->{c});
      }
    }
    return $seen{$d} = $brk;
  };
  $walk->($doc);
  undef $walk;
  return;
}

1;
