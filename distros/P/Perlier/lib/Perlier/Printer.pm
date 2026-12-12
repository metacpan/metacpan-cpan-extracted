package Perlier::Printer;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# Lays out a Perlier::Doc in the given width. Same algorithm as Prettier's
# printDocToString: a group is printed flat if its flat form, together with
# whatever must follow on the same line, fits the remaining width; else its
# lines break - all of them, never some (no fill mode, by design).

use Exporter 'import';
our @EXPORT_OK = qw(print_doc);

use constant { FLAT => 0, BREAK => 1 };

# Options: width, tab_width (one indentation level, and a tab's width),
# use_tabs (indent with tabs)
sub print_doc ($doc, %opt) {
  my $width = $opt{width} // 80;
  my $step = $opt{tab_width} // 2;
  my $margin =
    $opt{use_tabs} ? sub ($n) { "\t" x ($n / $step) } : sub ($n) { ' ' x $n };
  _propagate_breaks($doc);

  my @out;
  my $pos = 0;
  my @suffix;
  my @cmds = ([0, BREAK, $doc]);
  my %modes; # group id => the mode it was printed in

  while (@cmds) {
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
      push @cmds, [$ind + $step, $mode, $d->{c}];
    } elsif ($t eq 'group') {
      my $m =
        $mode == FLAT && !$d->{brk}
          ? FLAT
          : !$d->{brk} &&
            _fits([$ind, FLAT, $d->{c}], \@cmds, $width - $pos, \%modes)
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
      my $chosen;
      if (
        !$d->{brk} &&
        _fits([$ind, FLAT, $states[0]], \@cmds, $width - $pos, \%modes)
      ) {
        $chosen = [$ind, FLAT, $states[0]];
      } else {
        # Like Prettier: an alternative is tried as printed flat; groups
        # inside it that must break still do.
        for my $i (1 .. $#states - 1) {
          my $try = [$ind, FLAT, $states[$i]];
          if (_fits($try, \@cmds, $width - $pos, \%modes)) {
            $chosen = $try;
            last;
          }
        }
        $chosen //= [$ind, BREAK, $states[-1]];
      }
      push @cmds, $chosen;
    } elsif ($t eq 'if_break') {
      my $m = defined $d->{group} ? $modes{$d->{group}} // FLAT : $mode;
      push @cmds, [$ind, $mode, $m == BREAK ? $d->{brk} : $d->{flat}];
    } elsif ($t eq 'line_suffix') {
      push @suffix, [$ind, $mode, $d->{c}];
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
      _trim_trailing(\@out);
      if ($d->{literal}) {
        push @out, "\n";
        $pos = 0;
      } else {
        push @out, "\n" . $margin->($ind);
        $pos = $ind;
      }
    } elsif ($t eq 'break_parent') {
      # only a marker for _propagate_breaks
    } else {
      die "unknown doc command '$t'";
    }

    if (!@cmds && @suffix) {
      push @cmds, reverse @suffix;
      @suffix = ();
    }
  }
  _trim_trailing(\@out);
  return join '', @out;
}

# Width is counted in characters; the caller hands in decoded text.
sub _advance ($pos, $text) {
  my $nl = rindex $text, "\n";
  return $nl < 0 ? $pos + length $text : length($text) - $nl - 1;
}

sub _trim_trailing ($out) {
  while (@$out) {
    $out->[-1] =~ s/[ \t]+\z//;
    last if length $out->[-1];
    pop @$out;
  }
}

# Whether $next, followed by the rest of the current line from @$rest,
# fits in $width columns. Stops at the first line that is broken anyway.
sub _fits ($next, $rest, $width, $modes) {
  my @todo = ($next);
  my $rest_idx = @$rest;
  while ($width >= 0) {
    if (!@todo) {
      return !!1 if $rest_idx == 0;
      push @todo, $rest->[--$rest_idx];
      next;
    }
    my ($ind, $mode, $d) = @{pop @todo};
    if (!ref $d) {
      my $nl = index $d, "\n";
      return !!1 if $nl >= 0 && $nl <= $width;
      $width -= length $d;
      next;
    }
    if (ref $d eq 'ARRAY') {
      push @todo, [$ind, $mode, $_] for reverse @$d;
      next;
    }
    my $t = $d->{t};
    if ($t eq 'indent') {
      push @todo, [$ind + 2, $mode, $d->{c}];
    } elsif ($t eq 'group') {
      push @todo, [$ind, $d->{brk} ? BREAK : $mode, $d->{c}];
    } elsif ($t eq 'cgroup') {
      my $m = $d->{brk} ? BREAK : $mode;
      push @todo, [$ind, $m, $m == BREAK ? $d->{states}[-1] : $d->{states}[0]];
    } elsif ($t eq 'if_break') {
      my $m = defined $d->{group} ? $modes->{$d->{group}} // FLAT : $mode;
      push @todo, [$ind, $mode, $m == BREAK ? $d->{brk} : $d->{flat}];
    } elsif ($t eq 'line') {
      return !!1 if $mode == BREAK || $d->{hard};
      $width-- if !$d->{soft};
    }
  }
  return !!0;
}

# A group containing a forced break (hardline, broken group) can never be
# flat; marking it up front keeps _fits from considering it.
sub _propagate_breaks ($doc) {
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
        # to choose among layouts whose parts break.
        $walk->($_) for @{$d->{states}};
      } elsif ($t eq 'if_break') {
        my $b = $walk->($d->{brk});
        my $f = $walk->($d->{flat});
        $brk = $b || $f;
      } elsif ($t eq 'indent') {
        $brk = $walk->($d->{c});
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
