package AnyEvent::MCP::UI;

use common::sense;
use AnyEvent::MCP ();
use AnyEvent::Util ();
use File::Spec ();
use File::Temp ();

sub new {
   my ($class, %arg) = @_;
   bless \%arg, $class
}

sub terminal_emulator {
   return if $^O eq "MSWin32";
   for my $name (length $ENV{PERL_ANYEVENT_MCP_TERMINAL} ? $ENV{PERL_ANYEVENT_MCP_TERMINAL} : ("x-terminal-emulator", "xterm")) {
      for my $path ($name =~ m{/} ? $name : map File::Spec->catfile ($_, $name), File::Spec->path) {
         return File::Spec->rel2abs ($path) if -f $path && -x _;
      }
   }

   undef
}

sub xterm {
   my ($self, $exe, $arg) = @_;
   my $dir = File::Temp->newdir;
   open my $fh, ">:raw", "$dir/request" or die "Create dialog request: $!";
   print {$fh} AnyEvent::MCP::encode_json ($arg) or die "Write dialog request: $!";
   close $fh or die "Close dialog request: $!";

   my $pid;
   local $SIG{TERM} = local $SIG{INT} = "DEFAULT";
   my @signals = map { AE::signal $_, sub {
      kill TERM => $pid if $pid;
      exit 1;
   } } qw(TERM INT);
   my $status = AnyEvent::Util::run_cmd ([
      $exe, "-T", $arg->{title} || "MCP dialog", "-e", "sh", "-c",
      'request=$1; reply=$2; shift 2; : > "$reply.started" || exit 1; '
         . '"$@" < "$request" > "$reply.tmp" && mv "$reply.tmp" "$reply"',
      "sh", "$dir/request", "$dir/reply",
      $^X, (map "-I" . File::Spec->rel2abs ($_), grep !ref, @INC),
      "-MAnyEvent::MCP::UI::ANSI", "-e", q{
         local $/;
         my $arg = AnyEvent::MCP::decode_json (scalar <STDIN>);
         my @answer = AnyEvent::MCP::UI::ANSI->new->dialog (%$arg);
         print AnyEvent::MCP::encode_json (\@answer);
      },
   ], "<" => "/dev/null", ">" => "/dev/null", '$$' => \$pid, close_all => 1)->recv;
   return if $status && !-f "$dir/reply.started";
   return [undef, {}] if $status || !-f "$dir/reply";
   open $fh, "<:raw", "$dir/reply" or die "Read dialog reply: $!";
   local $/;
   my $answer = AnyEvent::MCP::decode_json (scalar <$fh>);
   ref $answer eq "ARRAY" && @$answer == 2 && ref $answer->[1] eq "HASH"
      or die "Invalid terminal dialog reply\n";
   $answer
}

sub dialog {
   my ($self, %arg) = @_;
   return $self->{ui}->dialog (%arg) if $self->{ui};

   my $mode = $self->{mode};
   if (!$mode || $mode eq "tk") {
      require AnyEvent::MCP::UI::Tk;
      my $ui = AnyEvent::MCP::UI::Tk->new;
      my @answer = eval { $ui->dialog (%arg) };
      if (!$@) {
         $self->{ui} = $ui;
         return @answer;
      }
      die $@ if $mode || !$ui->{unavailable};
   }

   if (!$mode || $mode eq "ansi") {
      require AnyEvent::MCP::UI::ANSI;
      if ($mode || AnyEvent::MCP::UI::ANSI::available ()) {
         $self->{ui} = AnyEvent::MCP::UI::ANSI->new;
         return $self->{ui}->dialog (%arg);
      }
   }

   if ($mode eq "xterm-ansi" || !$mode && ($ENV{DISPLAY} || $ENV{WAYLAND_DISPLAY})) {
      if (eval { require Term::ReadKey; 1 } and my $exe = terminal_emulator ()) {
         my $answer = $self->xterm ($exe, \%arg);
         if ($answer) {
            $self->{mode} = "xterm-ansi";
            return @$answer;
         }
      }
      die "No usable terminal emulator\n" if $mode;
   }

   require AnyEvent::MCP::UI::TTY;
   $self->{ui} = AnyEvent::MCP::UI::TTY->new;
   $self->{ui}->dialog (%arg)
}

1
