package AnyEvent::MCP::UI::TTY;

use common::sense;
use AnyEvent::MCP::UI::ANSI ();

sub new {
   my ($class, %arg) = @_;
   bless \%arg, $class
}

sub visible {
   AnyEvent::MCP::UI::ANSI::literal ($_[0])
}

sub fields {
   my ($self, $node) = @_;
   my ($kind, $p, @children) = @$node;
   my $tty = $self->{tty};
   my $values = $self->{values};

   if ($kind eq "radio") {
      return unless $self->fields ([choice => $p]);
      for (@children) {
         my $select = $_->[1]{select_on_edit};
         next if $select && $select->[0] eq $p->{name}
            && $values->{$p->{name}} ne $select->[1];
         return unless $self->fields ($_);
      }
      return 1;
   }
   if ($kind eq "list") {
      return $self->fields ([choice => {name => $p->{name}, label => $p->{label} || "Select row",
         choices => [map {
            my ($value, @cells) = @$_;
            [$value, join (" | ", @cells)]
         } @{$p->{rows}}],
      }]);
   }
   if ($kind eq "vbox" || $kind eq "hbox") {
      print {$tty} "\n" if $p->{style};
      for (@children) {
         return unless $self->fields ($_);
      }
   } elsif ($kind eq "spans") {
      print {$tty} join (" ", map visible ($_->[0]), @{$p->{runs}}), "\n";
   } elsif ($kind eq "pairs") {
      for (@{$p->{rows}}) {
         print {$tty} visible ($_->[0]), "\n    ", visible ($_->[1]), "\n";
      }
   } elsif ($kind eq "label" || $kind eq "text") {
      print {$tty} visible ($p->{text}), "\n";
   } elsif ($kind eq "detail") {
      print {$tty} "\n", visible ($p->{label}), "\n", visible ($p->{text}), "\n";
   } elsif ($kind eq "button") {
      push @{$self->{buttons}}, $p;
   } else {
      my $name = $p->{name};
      my $value = $values->{$name};
      print {$tty} "\n", visible ($p->{label}), "\n";

      while (1) {
         if ($kind eq "choice") {
            my $choices = $p->{choices};
            my ($default) = map $_+1, grep $choices->[$_][0] eq $value, 0 .. $#$choices;
            print {$tty} map "  " . ($_+1) . ": " . visible ($choices->[$_][1]) . "\n", 0 .. $#$choices;
            print {$tty} "Choice [$default]: ";
            my $line = $self->read;
            return unless defined $line;
            last unless length $line;
            if ($line =~ /\A[1-9][0-9]*\z/ && $line <= @$choices) {
               $values->{$name} = $choices->[$line-1][0];
               last;
            }
         } elsif ($kind eq "check") {
            print {$tty} "Yes or no [", $value ? "y" : "n", "]: ";
            my $line = $self->read;
            return unless defined $line;
            last unless length $line;
            if ($line =~ /\A[yn]\z/i) {
               $values->{$name} = lc $line eq "y" ? 1 : 0;
               last;
            }
         } elsif ($kind eq "entry") {
            print {$tty} "[", visible ($value), "] > ";
            my $line = $self->read;
            return unless defined $line;
            last unless length $line;
            if ($line eq "<<" && $p->{multiline}) {
               my @lines;
               while (1) {
                  my $line = $self->read;
                  return unless defined $line;
                  last if $line eq ".";
                  push @lines, $line;
               }
               $line = join "\n", @lines;
            } elsif ($line eq ":clear") {
               $line = "";
            } else {
               $line =~ s/\A::/:/;
            }
            if (!defined $p->{max} || length $line <= $p->{max}) {
               $values->{$name} = $line;
               last;
            }
         } else {
            die "Unsupported terminal widget: $kind\n";
         }
         print {$tty} "Invalid value. Try again.\n";
      }
   }

   1
}

sub read {
   my ($self) = @_;
   my $tty = $self->{tty};
   my $line = <$tty>;
   return unless defined $line;
   $line =~ s/\r?\n\z//;
   return if $line eq ":cancel";
   $line
}

sub dialog {
   my ($self, %arg) = @_;
   open my $tty, "+<", "/dev/tty" or die "No usable terminal\n";
   binmode $tty, ":encoding(UTF-8)";
   select ((select ($tty), $| = 1)[0]);
   local $self->{tty} = $tty;
   local $self->{values} = {%{$arg{values} || {}}};
   local $self->{buttons} = [];
   print {$tty} "\n", visible ($arg{title}), "\n",
      "Enter keeps a field's value; :clear clears text; << enters multiline text (end with .).\n",
      ":cancel cancels; prefix literal colon commands with another colon.\n";

   return (undef, {}) unless $self->fields ($arg{body});
   my $buttons = $self->{buttons};
   # \S on older perls depends on the string's UTF-8 flag (e.g. U+00A0).
   my $virtual = length $arg{default}
      && (!defined $arg{default_nonblank} || $self->{values}{$arg{default_nonblank}} =~ /\P{White_Space}/)
      && !grep $_->{action} eq $arg{default}, @$buttons;
   my ($default) = map $_+1, grep !$buttons->[$_]{explicit}
      && $buttons->[$_]{action} eq $arg{default}, 0 .. $#$buttons;
   print {$tty} "\n", map "  " . ($_+1) . ": " . visible ($buttons->[$_]{label}) . "\n", 0 .. $#$buttons;
   while (1) {
      print {$tty} "Choice", $virtual ? " [default]" : defined $default ? " [$default]" : "", ": ";
      my $line = $self->read;
      return (undef, {}) unless defined $line;
      return ($arg{default}, $self->{values}) if $virtual && !length $line;
      $line = $default unless length $line;
      return ($buttons->[$line-1]{action}, $self->{values})
         if $line =~ /\A[1-9][0-9]*\z/ && $line <= @$buttons;
   }
}

1
