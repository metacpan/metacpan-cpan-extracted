package TestUI;

use common::sense;
use AnyEvent::MCP ();
use AnyEvent::MCP::UI ();

my $dialog = \&AnyEvent::MCP::UI::dialog;
no warnings "redefine";
*AnyEvent::MCP::UI::dialog = sub {
   my ($self, %arg) = @_;
   my $file = $ENV{MCP_TEST_UI_QUEUE};
   return $dialog->(@_) unless defined $file;

   open my $fh, "<:raw", $file or die "$file: $!";
   my $queue = AnyEvent::MCP::decode_json (do { local $/; <$fh> });
   close $fh;
   my $answer = shift @$queue or die "Unexpected dialog\n";
   open $fh, ">:raw", $file or die "$file: $!";
   print {$fh} AnyEvent::MCP::encode_json ($queue);
   close $fh or die "$file: $!";

   open $fh, ">>:raw", $ENV{MCP_TEST_UI_LOG} or die $!;
   print {$fh} AnyEvent::MCP::encode_json ({%arg, mode => $self->{mode}}), "\n";
   close $fh or die $!;
   die $answer->{error} if exists $answer->{error};
   ($answer->{action}, {%{$arg{values} || {}}, %{$answer->{values} || {}}})
};

1
