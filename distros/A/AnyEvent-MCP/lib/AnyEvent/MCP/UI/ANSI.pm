package AnyEvent::MCP::UI::ANSI;

use common::sense;
use AnyEvent::MCP ();

sub new {
   my ($class, %arg) = @_;
   bless \%arg, $class
}

# Use the terminal's locale when available. Without wcwidth, overestimate
# non-ASCII widths rather than overwrite adjacent controls.
my $charwidth = eval { require Text::CharWidth; 1 };

sub width {
   my ($s) = @_;
   return length $s if $s !~ /[^\x20-\x7e]/;
   if ($charwidth) {
      my $w = Text::CharWidth::mbswidth (AnyEvent::MCP::utf8enc $s);
      return $w if $w >= 0;
   }
   length ($s) + ($s =~ tr/\x80-\x{10ffff}/\x80-\x{10ffff}/)
}

sub literal {
   my ($s) = @_;
   $s =~ s/\t/    /g;
   $s =~ s/([\x00-\x09\x0b-\x1f\x7f-\x9f\x{202a}-\x{202e}\x{2066}-\x{2069}])/sprintf "\\u{%X}", ord $1/ge;
   $s
}

sub wrap {
   my ($s, $cols) = @_;
   my @rows;
   for my $line (split /\n/, literal ($s), -1) {
      my $row = "";
      my $n = 0;
      while ($line =~ /(\X)/g) {
         my $ch = $1;
         my $w = width $ch;
         if ($n + $w > $cols && length $row) {
            push @rows, $row;
            $row = "";
            $n = 0;
         }
         $row .= $ch;
         $n += $w;
      }
      push @rows, $row;
   }
   @rows ? @rows : ""
}

sub row {
   my ($text, $role, $index, $cols) = @_;
   map [[$_, $role, $index]], wrap ($text, $cols)
}

sub control {
   my ($self, $node) = @_;
   push @{$self->{controls}}, $node;
   $#{$self->{controls}}
}

sub table_line {
   my ($cells, $sizes) = @_;
   join "  ", map {
      my $i = $_;
      my $w = $sizes->[$i];
      my ($s, @rest) = wrap ($cells->[$i], $w);
      $s = (wrap ($s, $w - 3))[0] . "..." if @rest;
      $s . (" " x ($w - width ($s)))
   } 0 .. $#$sizes
}

sub table_sizes {
   my ($columns, $cols) = @_;
   my @sizes = map $_->[1], @$columns;
   my $total = length (join "  ", map " " x $_, @sizes);
   while ($total > $cols) {
      my ($i) = sort {$sizes[$b] <=> $sizes[$a]} 0 .. $#sizes;
      return if $sizes[$i] <= 5;
      --$sizes[$i]; --$total;
   }
   @sizes
}
sub layout {
   my ($self, $node, $cols) = @_;
   my ($kind, $p, @children) = @$node;
   my $values = $self->{values};

   if ($kind eq "vbox" || $kind eq "hbox") {
      my @rows;
      if ($kind eq "hbox" && @children && !grep $_->[0] ne "button", @children) {
         my @labels = map "[" . literal ($_->[1]{label}) . "]", @children;
         if (width (join "  ", @labels) <= $cols) {
            return [map {
               my $i = $_;
               ([$labels[$i], $children[$i][1]{role}, $self->control ($children[$i])],
                $i == $#labels ? () : ["  "])
            } 0 .. $#children];
         }
      }
      push @rows, [[]] if $p->{style};
      for (@children) {
         my @child = $self->layout ($_, $cols);
         if ($p->{compact} && @rows && @child == 1
             && width (join "", map $_->[0], @{$rows[-1]}) + 3
                + width (join "", map $_->[0], @{$child[0]}) <= $cols) {
            push @{$rows[-1]}, ["   "], @{$child[0]};
         } else {
            push @rows, @child;
         }
      }
      return @rows;
   }

   if ($kind eq "spans") {
      my @rows;
      my $used = 0;
      for my $run (@{$p->{runs}}) {
         my @lines = wrap ($run->[0], $cols);
         if (@rows && @lines == 1 && $used + 1 + width ($lines[0]) <= $cols) {
            push @{$rows[-1]}, [" "], [$lines[0], $run->[1]];
            $used += 1 + width ($lines[0]);
         } else {
            push @rows, map [[$_, $run->[1]]], @lines;
            $used = width $lines[-1];
         }
      }
      return @rows;
   }
   if ($kind eq "pairs") {
      my $left = 0;
      for (@{$p->{rows}}) {
         my $w = width (literal ($_->[0]));
         $left = $w if $w > $left;
      }
      my @rows;
      for my $pair (@{$p->{rows}}) {
         my ($name, $desc) = map literal ($_), @$pair[0,1];
         my $role = $pair->[2] || "strong";
         if ($left + 24 <= $cols) {
            my $prefix = $name . (" " x ($left - width ($name) + 2));
            for my $line (wrap ($desc, $cols - $left - 2)) {
               push @rows, [[$prefix, $role], [$line, ""]];
               $prefix = " " x ($left + 2);
            }
         } else {
            push @rows, row ($name, $role, undef, $cols),
               map [["    " . $_, ""]], wrap ($desc, $cols - 4);
         }
      }
      return @rows;
   }
   if ($kind eq "radio") {
      return $self->layout ([hbox => {compact => 1},
         [label => {text => "$p->{label}:", role => "section"}],
         (map [radio_item => {name => $p->{name}, value => $_->[0], label => $_->[1]}], @{$p->{choices}}),
         @children,
      ], $cols);
   }
   if ($kind eq "list") {
      my @sizes = table_sizes ($p->{columns}, $cols);
      my @rows;
      push @rows, row (table_line ([map $_->[0], @{$p->{columns}}], \@sizes), "section", undef, $cols)
         if @sizes;
      for my $item (@{$p->{rows}}) {
         my ($value, @cells) = @$item;
         my $index = $self->control ([list_row => {name => $p->{name}, value => $value}]);
         my $selected = $values->{$p->{name}} eq $value;
         if (@sizes) {
            push @rows, row (table_line (\@cells, \@sizes), $selected ? "selected" : "", $index, $cols);
         } else {
            push @rows, row (join ("  ", @cells), $selected ? "selected" : "", $index, $cols);
         }
      }
      return @rows;
   }
   if ($kind eq "label" || $kind eq "text") {
      return row ($p->{text}, $p->{role}, undef, $cols);
   }

   my $index = $self->control ($node);
   my $name = $p->{name};
   my $value = $values->{$name};
   if ($kind eq "button" || $kind eq "detail") {
      return row ("[" . $p->{label} . "]", $p->{role}, $index, $cols);
   }
   if ($kind eq "radio_item") {
      my $selected = $value eq $p->{value};
      return row (($selected ? "(*) " : "( ) ") . $p->{label}, $selected ? "selected" : "", $index, $cols);
   }
   if ($kind eq "check") {
      return row (($value ? "[x] " : "[ ] ") . $p->{label}, $p->{role}, $index, $cols);
   }
   if ($kind eq "choice") {
      my ($choice) = grep $_->[0] eq $value, @{$p->{choices}};
      $choice or die "No initial choice for $name\n";
      my $text = "< " . $choice->[1] . " >";
      return row ($text, "", $index, $cols)
         if $p->{compact};
      return (row ($p->{label}, $p->{label_role} || "caption", undef, $cols),
              row ($text, "", $index, $cols));
   }
   if ($kind eq "entry") {
      my $cursor = $self->{editing} && $index == $self->{focus} ? "_" : "";
      my $text = "> " . $value . $cursor;
      return row ("[" . $value . $cursor . "]", "", $index, $cols) if $p->{compact};
      return (row ($p->{label}, "caption", undef, $cols),
              row ($text, "", $index, $cols));
   }
   die "Unsupported ANSI widget: $kind\n"
}

my %style = (
   heading => "1", operation => "1", strong => "1", section => "1;34", eyebrow => "1;34",
   caption => "2", warning => "1;33", danger => "1;31", primary => "1", selected => "1;34",
);

sub draw {
   my ($self, $tty, $header, $rows, $footer, $height, $cols) = @_;
   my $nhead = @$header;
   my $space = $height - $nhead - @$footer - 2;
   my $max = @$rows > $space ? @$rows - $space : 0;
   $self->{top} = $max if $self->{top} > $max;
   $self->{top} = 0 if $self->{top} < 0;
   my $focus = $self->{focus};
   $self->{visible_focus} = 0;
   $self->{hit} = {};
   if ($self->{follow} && defined $focus) {
      for my $i (0 .. $#$rows) {
         next unless grep defined $_->[2] && $_->[2] == $focus, @{$rows->[$i]};
         $self->{top} = $i if $i < $self->{top};
         $self->{top} = $i - $space + 1 if $i >= $self->{top} + $space;
         last;
      }
   }
   $self->{follow} = 0;

   my $out = "\e[H";
   for my $i (0 .. $height - 1) {
      my $row = $i < $nhead ? $header->[$i]
              : $i < $nhead + $space ? $rows->[$self->{top} + $i - $nhead]
              : $i < $height - 2 ? $footer->[$i - $nhead - $space]
              : undef;
      if ($i == $height - 2) {
         my $hint = $self->{editing} ? "Editing: Enter/Tab finish, Ctrl-U clear, Ctrl-N newline (multiline)"
                  : $self->{viewing} ? "Arrows/PgUp/PgDn/wheel scroll   Esc closes details"
                  : "Tab/Arrows focus   Enter/Space select   PgUp/PgDn scroll   Esc";
         $row = [[(wrap ($hint, $cols))[0], "caption"]];
      } elsif ($i == $height - 1) {
         my $hint = $max ? sprintf "Lines %d-%d of %d", $self->{top}+1,
            $self->{top}+$space, scalar @$rows : "";
         $row = [[$hint, "caption"]];
      }
      $out .= sprintf "\e[%d;1H\e[0m", $i+1;
      my $x = 1;
      for my $segment (@{$row || []}) {
         my ($text, $role, $index) = @$segment;
         my $attr = $style{$role} || "0";
         if (defined $focus && defined $index && $index == $focus && !$self->{viewing}) {
            $attr .= ";7";
            $self->{visible_focus} = 1;
         }
         my $w = width $text;
         $attr .= ";4" if defined $index && $self->{mouse}
            && $self->{mouse}[1] == $i+1
            && $x <= $self->{mouse}[0] && $self->{mouse}[0] < $x+$w;
         $out .= "\e[" . $attr . "m" . $text;
         if (defined $index && $w) {
            push @{$self->{hit}{$i+1}}, [$x, $x+$w-1, $index];
         }
         $x += $w;
      }
      $out .= "\e[0m\e[K";
   }
   print {$tty} AnyEvent::MCP::utf8enc ($out) or die "Write terminal: $!";
}

sub byte {
   my ($tty, $timeout) = @_;
   my $mask = "";
   vec ($mask, fileno $tty, 1) = 1;
   my $ready = select $mask, undef, undef, $timeout;
   return unless $ready > 0;
   my $n = sysread $tty, my $b, 1;
   return if !defined $n && $!{EINTR};
   defined $n or die "Read terminal: $!\n";
   die "Terminal closed\n" unless $n;
   $b
}

sub key {
   my ($tty) = @_;
   my $b = byte ($tty, .15);
   return unless defined $b;

   if ($b eq "\e") {
      my $s = byte ($tty, .08);
      return "ESC" unless defined $s;
      if ($s eq "[" || $s eq "O") {
         while (length $s < 32 && $s !~ /.[\x40-\x7e]\z/) {
            my $c = byte ($tty, .08);
            last unless defined $c;
            $s .= $c;
         }
         if ($s =~ /\A\[<(\d+);(\d+);(\d+)([Mm])\z/) {
            return "UP3" if $1 == 64 && $4 eq "M";
            return "DOWN3" if $1 == 65 && $4 eq "M";
            return "MOUSE:$1:$2:$3:$4";
         }
         my %keys = (
            "[A" => "UP", "[B" => "DOWN", "[C" => "RIGHT", "[D" => "LEFT",
            "OA" => "UP", "OB" => "DOWN", "OC" => "RIGHT", "OD" => "LEFT",
            "[Z" => "BACKTAB", "[5~" => "PGUP", "[6~" => "PGDN",
            "[H" => "HOME", "[F" => "END", "OH" => "HOME", "OF" => "END",
         );
         if ($s eq "[200~") {
            # Bracketed paste must never act as a series of button presses.
            my $tail = "";
            while (1) {
               my $c = byte ($tty, 1);
               die "Incomplete terminal paste\n" unless defined $c;
               $tail = substr ($tail . $c, -6);
               last if $tail eq "\e[201~";
            }
            return "PASTE";
         }
         return $keys{$s} || "UNKNOWN";
      }
      return "UNKNOWN";
   }

   return "TAB" if $b eq "\t";
   return "ENTER" if $b eq "\r" || $b eq "\n";
   return "BACKSPACE" if $b eq "\x7f" || $b eq "\x08";
   return "CLEAR" if $b eq "\x15";
   return "NEWLINE" if $b eq "\x0e";
   return "ESC" if $b eq "\x03" || $b eq "\x04";
   return "UNKNOWN" if ord $b < 32;
   my $n = $b =~ /[\xc2-\xdf]/ ? 2 : $b =~ /[\xe0-\xef]/ ? 3 : $b =~ /[\xf0-\xf4]/ ? 4 : 1;
   while (length $b < $n) {
      my $c = byte ($tty, .08);
      return "UNKNOWN" unless defined $c;
      $b .= $c;
   }
   my $s = eval { AnyEvent::MCP::utf8dec $b };
   defined $s ? "TEXT:$s" : "UNKNOWN"
}

sub interact {
   my ($self, $tty, $arg) = @_;
   $self->{values} = {%{$arg->{values} || {}}};
   $self->{top} = 0;
   $self->{focus} = undef;
   $self->{editing} = 0;
   $self->{viewing} = undef;
   delete $self->{mouse};
   my $oldtop;
   my $pressed;
   my $initial = 1;
   my $initial_entry;
   my $resized;
   local $SIG{WINCH} = sub { $resized = 1 };

   while (1) {
      $resized = 0;
      my ($cols, $height) = Term::ReadKey::GetTerminalSize ($tty);
      --$cols; # Do not use the terminal's autowrap column.
      if ($cols < 35 || $height < 10) {
         print {$tty} "\e[H\e[0mTerminal too small. Resize or Esc to cancel.\e[K\e[J";
         return (undef, {}) if key ($tty) eq "ESC";
         next;
      }
      $self->{controls} = [];
      my (@header, @rows, @footer);
      if ($self->{viewing}) {
         @rows = (row ($self->{viewing}{label}, "heading", undef, $cols),
                  row ($self->{viewing}{text}, "", undef, $cols));
         @footer = row ("[Close]", "", -1, $cols);
      } else {
         my ($kind, $props, @children) = @{$arg->{body}};
         my ($scroll) = grep $children[$_][1]{scroll} && $children[$_][1]{expand},
            0 .. $#children;
         if ($kind eq "vbox" && defined $scroll) {
            @header = map $self->layout ($_, $cols), @children[0 .. $scroll-1];
            @rows = $self->layout ($children[$scroll], $cols);
            @footer = map $self->layout ($_, $cols), @children[$scroll+1 .. $#children];
         } elsif ($kind eq "vbox" && @children && $children[-1][0] eq "hbox") {
            my $last = pop @children;
            @rows = $self->layout ([$kind, $props, @children], $cols);
            @footer = $self->layout ($last, $cols);
         } else {
            @rows = $self->layout ($arg->{body}, $cols);
         }
         if (@header + @footer > $height - 5) {unshift @rows, @header; @header = ()}
         if (@footer > $height - 5) {push @rows, @footer; @footer = ()}
         if ($initial) {
            $initial = 0;
            if (defined $arg->{focus}) {
               ($self->{focus}) = grep $self->{controls}[$_][1]{name} eq $arg->{focus}
                  && ($self->{controls}[$_][0] !~ /\A(?:list_row|radio_item)\z/ || $self->{controls}[$_][1]{value} eq $self->{values}{$arg->{focus}})
                  , 0 .. $#{$self->{controls}};
               # Do not hide the request to focus an initially offscreen entry.
               $initial_entry = defined $self->{focus}
                  && $self->{controls}[$self->{focus}][0] eq "entry";
               $self->{follow} = !$initial_entry;
            }
         }
      }

      $self->draw ($tty, \@header, \@rows, \@footer, $height, $cols);
      if ($initial_entry) {
         undef $initial_entry;
         undef $self->{focus} unless $self->{visible_focus};
      }
      my $key;
      do { $key = key $tty } until defined $key || $resized;
      if ($resized) {undef $pressed; next}
      next unless defined $key;
      my $page = $height - @header - @footer - 3;
      if ($key =~ /\AMOUSE:(\d+):(\d+):(\d+):([Mm])\z/) {
         my ($button, $x, $y, $event) = ($1, $2, $3, $4);
         $self->{mouse} = [$x, $y];
         next if $button & 32; # motion never changes keyboard focus or activates a control
         my ($hit) = grep $_->[0] <= $x && $x <= $_->[1], @{$self->{hit}{$y} || []};
         if ($event eq "M") {
            undef $pressed;
            if ($button == 0 && $hit) {
               $pressed = $hit->[2];
               unless ($self->{viewing}) {
                  $self->{editing} = 0 if !defined $self->{focus} || $self->{focus} != $pressed;
                  $self->{focus} = $pressed;
               }
            }
            next;
         }
         my $activate = $button == 0 && $hit && defined $pressed && $pressed == $hit->[2];
         undef $pressed;
         next unless $activate;
         $key = "CLICK";
      } else {
         undef $pressed;
      }
      my $focus = $self->{focus};
      my ($kind, $p) = defined $focus && !$self->{viewing} ? @{$self->{controls}[$focus]} : ();
      my $virtual = defined $arg->{default} && !grep $_->[0] eq "button"
         && $_->[1]{action} eq $arg->{default}, @{$self->{controls}};

      if ($self->{viewing}) {
         if ($key eq "ESC" || $key eq "ENTER" || $key eq "CLICK") {
            $self->{viewing} = undef;
            $self->{top} = $oldtop;
            next;
         }
      } elsif ($key eq "ENTER" && $virtual) {
         # \S on older perls depends on the string's UTF-8 flag (e.g. U+00A0).
         return ($arg->{default}, $self->{values}) if length $arg->{default}
            && (!defined $arg->{default_nonblank} || $self->{values}{$arg->{default_nonblank}} =~ /\P{White_Space}/);
         next;
      } elsif (($self->{editing} || $kind eq "entry" && ($p->{select_on_edit} || $virtual)
               && $key =~ /\A(?:TEXT:.+|BACKSPACE|CLEAR)\z/s)
               && $key ne "CLICK") {
         if ($key eq "ENTER" || $key eq "ESC") {
            $self->{editing} = 0;
            next;
         }
         if ($key =~ /\A(?:BACKSPACE|CLEAR|NEWLINE|TEXT:.*)\z/s) {
            my $v = \$self->{values}{$p->{name}};
            my $old = $$v;
            if ($key eq "BACKSPACE") {
               $$v =~ s/\X\z//;
            } elsif ($key eq "CLEAR") {
               $$v = "";
            } elsif ($key eq "NEWLINE") {
               $$v .= "\n" if $p->{multiline} && (!defined $p->{max} || length $$v < $p->{max});
            } elsif ($key =~ /\ATEXT:(.*)\z/s) {
               my $s = ($self->{editing} ? $$v : "") . $1;
               $$v = $s if $1 !~ /[\x00-\x1f\x7f-\x9f]/ && (!defined $p->{max} || length $s <= $p->{max});
            }
            if ($p->{select_on_edit} && ($old ne $$v || !$self->{editing})) {
               $self->{values}{$p->{select_on_edit}[0]} = $p->{select_on_edit}[1];
            }
            $self->{editing} = 1;
            $self->{follow} = 1;
            next;
         }
         next if $key =~ /\A(?:LEFT|RIGHT|UP|DOWN)\z/;
      } elsif ($key eq "ESC") {
         return (undef, {});
      } elsif (($key eq "ENTER" || $key eq "CLICK" || $key eq "TEXT: ") && defined $focus) {
         unless ($self->{visible_focus}) {
            $self->{follow} = 1;
            next;
         }
         if ($kind eq "button") {
            next if $p->{explicit} && $key eq "ENTER";
            return ($p->{action}, $self->{values});
         }
         if ($kind eq "entry") {$self->{editing} = 1; next}
         if ($kind eq "detail") {
            $self->{viewing} = $p;
            $oldtop = $self->{top};
            $self->{top} = 0;
            next;
         }
         if ($kind eq "list_row" || $kind eq "radio_item") {
            $self->{values}{$p->{name}} = $p->{value};
            next;
         }
         if ($kind eq "check") {
            $self->{values}{$p->{name}} = !$self->{values}{$p->{name}} ? 1 : 0;
            next;
         }
         $key = "RIGHT" if $kind eq "choice";
      }

      if (!$self->{viewing} && ($key =~ /\A(?:TAB|BACKTAB|UP|DOWN)\z/
            || $kind ne "choice" && ($key eq "LEFT" || $key eq "RIGHT"))) {
         my $n = @{$self->{controls}};
         next unless $n;
         $self->{editing} = 0;
         my $step = $key =~ /\A(?:TAB|DOWN|RIGHT)\z/ ? 1 : -1;
         my $i = defined $focus ? $focus : $step > 0 ? -1 : 0;
         my $tab = $key eq "TAB" || $key eq "BACKTAB";
         for (1 .. $n) {
            $i = ($i + $step) % $n;
            my ($k, $props) = @{$self->{controls}[$i]};
            if ($k eq "list_row" || $k eq "radio_item") {
               my $same = $kind eq $k && $props->{name} eq $p->{name};
               next if $tab && $same;
               next if !$same && $props->{value} ne $self->{values}{$props->{name}};
               $self->{values}{$props->{name}} = $props->{value};
            }
            $self->{focus} = $i;
            last;
         }
         $self->{follow} = 1;
      } elsif (!$self->{viewing} && $kind eq "choice" && ($key eq "LEFT" || $key eq "RIGHT")) {
         my $choices = $p->{choices};
         my ($i) = grep $choices->[$_][0] eq $self->{values}{$p->{name}}, 0 .. $#$choices;
         $self->{values}{$p->{name}} = $choices->[($i + ($key eq "RIGHT" ? 1 : -1)) % @$choices][0];
         if ($p->{select_on_edit}) {
            $self->{values}{$p->{select_on_edit}[0]} = $p->{select_on_edit}[1];
         }
      } elsif ($key eq "UP") { --$self->{top} }
      elsif ($key eq "DOWN") { ++$self->{top} }
      elsif ($key eq "UP3") { $self->{top} -= 3 }
      elsif ($key eq "DOWN3") { $self->{top} += 3 }
      elsif ($key eq "PGUP") { $self->{top} -= $page }
      elsif ($key eq "PGDN") { $self->{top} += $page }
      elsif ($key eq "HOME") { $self->{top} = 0 }
      elsif ($key eq "END") { $self->{top} = scalar @rows }
      elsif ($key eq "ENTER" && !$self->{viewing} && !defined $focus && defined $arg->{default}) {
         next unless grep $_->[0] eq "button" && $_->[1]{action} eq $arg->{default}
            && !$_->[1]{explicit}, @{$self->{controls}};
         return ($arg->{default}, $self->{values});
      }
   }
}

sub available {
   return unless $ENV{TERM} && $ENV{TERM} ne "dumb" && eval { require Term::ReadKey; 1 };
   open my $tty, "+<", "/dev/tty" or return;
   -t $tty
}

sub dialog {
   my ($self, %arg) = @_;
   require Term::ReadKey;
   $ENV{TERM} && $ENV{TERM} ne "dumb" or die "No ANSI terminal\n";
   open my $tty, "+<", "/dev/tty" or die "Cannot open permission terminal: $!\n";
   binmode $tty, ":raw";
   select ((select ($tty), $| = 1)[0]);

   my @answer;
   my $ok = eval {
      local $SIG{TERM} = local $SIG{INT} = local $SIG{HUP} = sub { die "Terminal interrupted\n" };
      Term::ReadKey::ReadMode (3, $tty);
      print {$tty} "\e[?1049h\e[?7l\e[?25l\e[?2004h\e[?1000h\e[?1003h\e[?1006h";
      @answer = $self->interact ($tty, \%arg);
      1
   };
   my $error = $@;
   print {$tty} "\e[0m\e[?1006l\e[?1003l\e[?1000l\e[?2004l\e[?25h\e[?7h\e[?1049l";
   Term::ReadKey::ReadMode (0, $tty);
   close $tty;
   die $error unless $ok;
   @answer
}

1
