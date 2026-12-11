use common::sense;
use Test::More;
BEGIN {
   plan skip_all => "extended multibroker_eager test (PERL_ANYEVENT_MCP_TESTS=1)"
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
}

use AnyEvent ();
use AnyEvent::MCP::Client::JSONL ();
use File::Temp ();
use File::Path ();
use IPC::Open3 ();
use Symbol ();

sub write_file {
   my ($file, $body) = @_;
   open my $fh, ">", $file or die "$file: $!";
   print {$fh} $body or die "$file: $!";
   close $fh or die "$file: $!";
}

sub shell_quote {
   my $text = shift;
   $text =~ s/'/'\\''/g;
   "'$text'"
}

sub wait_for {
   my ($start) = @_;
   my $cv = AnyEvent->condvar;
   my $timer = AnyEvent->timer (after => 30, cb => sub { $cv->send (undef) });
   $start->(sub { $cv->send ([@_]) });
   my $r = $cv->recv;
   die "eager broker test timeout\n" unless defined $r;
   @$r
}

sub await_file {
   my ($path) = @_;
   my $cv = AnyEvent->condvar;
   my ($tick, $timeout);
   $tick = AnyEvent->timer (after => 0, interval => 0.02, cb => sub {
      $cv->send (1) if -f $path;
   });
   $timeout = AnyEvent->timer (after => 30, cb => sub { $cv->send (0) });
   $cv->recv
}

my $dir = File::Temp::tempdir (CLEANUP => 1);
my $child = "$dir/child.pl";
write_file $child, q{
use common::sense;
use AnyEvent ();
use AnyEvent::MCP::Server::Simple;
my $marker = shift;
my $idle = shift;
my $force_stdio = shift;
my $deny_once = shift // 0;
mcp_config idle_exit => $idle, on_idle_shutdown => sub {
   if ($deny_once--) {
      open my $fh, ">", "$marker.denied" or die $!;
      close $fh;
      return 0;
   }
   1
} if defined $idle;
open my $fh, ">", $marker or die "$marker: $!";
print {$fh} $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_ALIAS};
close $fh;
END {
   if (defined $idle) {
      open my $fh, ">", "$marker.exited" or die $!;
      print {$fh} "exited\n";
      close $fh;
   }
}
mcp_tool probe => "probe startup", {}, sub {
   $_[0]->result ({
      prefix => $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_ALIAS},
      protocol => $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL},
      pid => $$,
   });
};
mcp_tool slow => "delayed", {}, sub {
   my ($req) = @_;
   my $timer;
   $timer = AnyEvent->timer (after => 0.15, cb => sub {
      undef $timer;
      $req->result ({ pid => $$ });
   });
};
mcp_tool hold => "long-running operation", {}, sub {
   my ($req) = @_;
   my $timer;
   $timer = AE::timer 1.25, 0, sub {
      undef $timer;
      $req->result ({ pid => $$ });
   };
};
$force_stdio ? mcp_stdio () : mcp_start ();
};

my ($direct, $shell) = ("$dir/direct", "$dir/shell");
my $command = sub {
   my $file = shift;
   "stdio:" . join (" ", map shell_quote ($_), $^X, "-Ilib", $child, $file)
};

my $client = AnyEvent::MCP::Client::JSONL->new (
   command => [
      $^X, "-Ilib", "bin/mcp-multibroker",
      direct => "---", $^X, "-Ilib", $child, $direct, "---", "--hidden",
      shell  => $command->($shell),
   ],
   env => {
      PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
      XDG_CONFIG_HOME => "$dir/config",
   },
);

my ($success, $result) = wait_for (sub { $client->connect ($_[0]) });
ok $success, "multibroker upstream connects without using downstream tools";
ok await_file ($direct), "hidden direct argv child starts without discovery or calls";
ok await_file ($shell), "shell command child also starts automatically";

($success, $result) = wait_for (sub { $client->call ("direct.probe", {}, $_[0]) });
ok $success && $result->{structuredContent}{prefix} eq "direct"
   && $result->{structuredContent}{protocol} eq "stdio",
   "hidden child handles MCP tools";

($success, $result) = wait_for (sub { $client->call ("shell.probe", {}, $_[0]) });
ok $success && $result->{structuredContent}{prefix} eq "shell",
   "shell child handles MCP tools";
ok -f $shell, "shell child startup marker exists";
$client->close;

# --required makes startup and unexpected disconnects mandatory.
my $required_marker = "$dir/required";
my $required_client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker",
      required => "---", $^X, "-Ilib", $child, $required_marker, "---", "--required"],
   env => {
      PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
      XDG_CONFIG_HOME => "$dir/required-config",
   },
);
($success, $result) = wait_for (sub { $required_client->connect ($_[0]) });
ok $success && await_file ($required_marker), "required child starts automatically";
($success, $result) = wait_for (sub { $required_client->call ("required.probe", {}, $_[0]) });
ok $success && $result->{structuredContent}{prefix} eq "required",
   "required child has initialized successfully";
$required_client->close;

# Required children must also cause a nonzero broker exit when they die later.
my $crashing_child = "$dir/crash-child.pl";
write_file $crashing_child, q{
use common::sense;
use AnyEvent ();
use AnyEvent::MCP::Server::Simple;
mcp_tool probe => "probe", {}, sub { $_[0]->result ({ ok => 1 }) };
my $timer = AnyEvent->timer (after => 0.5, cb => sub { exit 17 });
mcp_start;
};
my $broker_exit = sub {
   my (@args) = @_;
   my $err = Symbol::gensym;
   local $ENV{XDG_CONFIG_HOME} = "$dir/required-config";
   my $pid = IPC::Open3::open3 (my $in, my $out, $err,
      $^X, "-Ilib", "bin/mcp-multibroker", "--stdio", @args);
   require Time::HiRes;
   require POSIX;
   my ($status, $finished);
   my $deadline = Time::HiRes::time () + 10;
   while (Time::HiRes::time () < $deadline) {
      if (waitpid ($pid, POSIX::WNOHANG ()) == $pid) {
         $status = $? >> 8;
         $finished = 1;
         last;
      }
      Time::HiRes::sleep (0.02);
   }
   unless ($finished) {
      kill TERM => $pid;
      waitpid ($pid, 0);
   }
   close $in;
   close $out;
   local $/;
   my $diagnostic = <$err> // "";
   close $err;
   ($status, $diagnostic)
};
my ($exit_status, $error_text) = $broker_exit->(
   bad => "---", $^X, "-e", "exit 13", "---", "--required"
);
ok defined $exit_status && $exit_status == 1 && $error_text =~ /bad: required child/,
   "required child startup failure exits multibroker with error";
($exit_status, $error_text) = $broker_exit->(
   crash => "---", $^X, "-Ilib", $crashing_child, "---", "--required"
);
ok defined $exit_status && $exit_status == 1 && $error_text =~ /crash: required child/,
   "unexpected death after required child startup exits multibroker with error";

($exit_status, $error_text) = $broker_exit->(
   http => "http://127.0.0.1:12345/", "--required"
);
ok defined $exit_status && $exit_status != 0
   && $error_text =~ /--required requires a stdio broker/,
   "HTTP children cannot be marked required";

# Idle policies apply to subprocesses, not remote HTTP servers.
for my $option ("--idle", "--idle=0", "--discovery-idle=10") {
   ($exit_status, $error_text) = $broker_exit->(
      http => "http://127.0.0.1:12345/", $option
   );
   ok defined $exit_status && $exit_status != 0
      && $error_text =~ /require a stdio broker/,
      "HTTP $option is rejected";
}
($exit_status, $error_text) = $broker_exit->(
   old => "---", $^X, "-e", "exit", "---", "--eager"
);
ok defined $exit_status && $exit_status != 0 && $error_text =~ /Unknown option: eager/,
   "obsolete eager option is rejected";
for my $option ("--idle=-1", "--discovery-idle=-1") {
   ($exit_status, $error_text) = $broker_exit->(
      invalid => "---", $^X, "-e", "exit", "---", $option
   );
   ok defined $exit_status && $exit_status != 0 && $error_text =~ /Negative idle timeout/,
      "negative idle timeout rejected ($option)";
}

# Disabled entries stay in argv but never produce clients, even with idle
# or required set before --disable. They are also absent from explicit discovery.
my $disabled_marker = "$dir/disabled";
my $enabled_marker = "$dir/enabled";
$client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker",
      off => "---", $^X, "-Ilib", $child, $disabled_marker, "---",
         "--idle", "--required", "--disable",
      off_http => "http://127.0.0.1:1/", "--required", "--disable",
      live => $command->($enabled_marker),
   ],
   env => {
      PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
      XDG_CONFIG_HOME => "$dir/disabled-config",
   },
);
($success, $result) = wait_for (sub { $client->connect ($_[0]) });
ok $success && await_file ($enabled_marker) && !-e $disabled_marker,
   "--disable overrides idle/required and does not start the disabled child";
($success, $result) = wait_for (sub { $client->tools ($_[0]) });
ok $success && (grep $_->{name} eq "live.probe", @$result)
   && !grep (/\Aoff(?:_http)?\./, map $_->{name}, @$result),
   "disabled entries are omitted from normal tool discovery";
($success, $result) = wait_for (sub { $client->call ("discover-brokers", {}, $_[0]) });
ok $success && !exists $result->{structuredContent}{off}
   && !exists $result->{structuredContent}{off_http}
   && exists $result->{structuredContent}{live},
   "disabled entries are absent from discover-brokers";
($success, $result) = wait_for (sub { $client->call ("list-tools", { broker => "off" }, $_[0]) });
ok $success && $result->{isError}, "explicit discovery cannot reach disabled stdio entry";
($success, $result) = wait_for (sub { $client->call ("list-tools", { broker => "off_http" }, $_[0]) });
ok $success && $result->{isError}, "explicit discovery cannot reach disabled HTTP entry";
($success, $result) = wait_for (sub { $client->call ("off.probe", {}, $_[0]) });
ok $success && $result->{isError}, "direct calls cannot reach disabled entry";
($success, $result) = wait_for (sub {
   $client->call ("call-tool", { name => "off.probe" }, $_[0]);
});
ok $success && $result->{isError}, "call-tool cannot reach disabled entry";
($success, $result) = wait_for (sub { $client->call ("live.probe", {}, $_[0]) });
ok $success && $result->{structuredContent}{prefix} eq "live"
   && -f $enabled_marker && !-e $disabled_marker,
   "other configured entries continue to work without starting disabled child";
$client->close;

($exit_status, $error_text) = $broker_exit->(
   off => $command->($disabled_marker), "--disable",
   off => $command->("$dir/duplicate"),
);
ok defined $exit_status && $exit_status != 0 && $error_text =~ /Duplicate broker prefix 'off'/,
   "disabled prefix remains reserved against duplicate configuration";

# Exact disabled prefixes take precedence over underscore-to-hyphen aliases.
# A disabled off_http must not silently route to a different off-http broker.
my $hyphen_marker = "$dir/hyphen";
my $alias_client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker",
      off_http => $command->($disabled_marker), "--disable",
      "off-http" => $command->($hyphen_marker),
   ],
   env => {
      PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
      XDG_CONFIG_HOME => "$dir/alias-config",
   },
);
($success, $result) = wait_for (sub { $alias_client->call ("off_http.probe", {}, $_[0]) });
ok $success && $result->{isError},
   "disabled exact underscore prefix does not fall through to hyphen alias";
($success, $result) = wait_for (sub {
   $alias_client->call ("list-tools", { broker => "off_http" }, $_[0]);
});
ok $success && $result->{isError},
   "disabled underscore prefix cannot be explicitly discovered through alias fallback";
($success, $result) = wait_for (sub { $alias_client->call ("off-http.probe", {}, $_[0]) });
ok $success && $result->{structuredContent}{prefix} eq "off-http" && -f $hyphen_marker,
   "other hyphenated broker remains independently callable";
$alias_client->close;

# Direct argv preserves every byte without shell evaluation or option stealing.
my $argv_child = "$dir/argv child.pl";
write_file $argv_child, q{
use common::sense;
use AnyEvent::MCP::Server::Simple;
mcp_tool argv => "argv bytes", {}, sub {
   $_[0]->result ({
      argv => [map unpack ("H*", $_), @ARGV],
      alias => $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_ALIAS},
      protocol => $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL},
   });
};
mcp_start;
};
my @args = ("", "white space", "'\"\\", "--", "--idle", "--discovery-idle=5", "--required", "--bearer", "--ask", "*", "\xce\xbb", "\xff",
   "; touch $dir/shell-ran", "\$(touch $dir/shell-ran)", "> $dir/shell-ran");
$client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker",
      direct => "---", $^X, "-Ilib", $argv_child, @args, "---",
      shell => "stdio:" . join (" ", map shell_quote ($_), $^X, "-Ilib", $argv_child, "---"),
   ],
   env => {
      PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
      XDG_CONFIG_HOME => "$dir/argv-config",
   },
);
($success, $result) = wait_for (sub { $client->call ("direct.argv", {}, $_[0]) });
ok $success, "direct argv child responds";
is_deeply $result->{structuredContent}{argv}, [map unpack ("H*", $_), @args],
   "direct argv preserves empty arguments, option names, shell syntax and non-ASCII bytes";
is $result->{structuredContent}{alias}, "direct", "direct argv child inherits its alias";
is $result->{structuredContent}{protocol}, "stdio", "direct argv child inherits its stdio protocol";
ok !-e "$dir/shell-ran", "child arguments are not evaluated as shell source";
($success, $result) = wait_for (sub { $client->call ("shell.argv", {}, $_[0]) });
ok $success, "legacy shell entry following direct argv still works";
is_deeply $result->{structuredContent}{argv}, [unpack "H*", "---"],
   "legacy shell form can pass the reserved delimiter as an argument";
$client->close;

for my $case (
   [["child", "---", "---"], qr/Empty stdio argv/],
   [["child", "---", "", "---"], qr/Empty stdio argv/],
   [["child", "---", $^X], qr/Missing closing ---/],
   [["child", "---", $^X, "---", "--bearer", "token"], qr/Authentication options require an HTTP broker/],
   [["child", "---", $^X, "---", "--unknown-child-option"], qr/Unknown option/],
) {
   my $stderr = Symbol::gensym;
   my $pid = IPC::Open3::open3 (my $in, my $out, $stderr,
      $^X, "-Ilib", "bin/mcp-multibroker", "--stdio", @{$case->[0]});
   close $in;
   local $/;
   my $diagnostic = <$stderr>;
   my $status = waitpid ($pid, 0);
   ok $status == $pid && ($? >> 8) != 0 && $diagnostic =~ $case->[1],
      "malformed argv entry or misplaced downstream option is rejected";
   close $out;
   close $stderr;
}

SKIP: {
   skip "extended idle lifetime tests (PERL_ANYEVENT_MCP_TESTS=1)", 7 unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;

   my $idle = "$dir/idle";
   my $idle_command = $command->($idle) . " 0.05";
   $client = AnyEvent::MCP::Client::JSONL->new (
      command => [$^X, "-Ilib", "bin/mcp-multibroker", idle => $idle_command],
      env => {
         PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
         XDG_CONFIG_HOME => "$dir/idle-config",
      },
   );
   ($success, $result) = wait_for (sub { $client->call ("idle.slow", {}, $_[0]) });
   my $first_pid = $result->{structuredContent}{pid};
   ok $success && $first_pid, "long-running request survives configured idle interval";
   ok await_file ("$idle.exited"), "managed idle shutdown terminates child gracefully";
   ($success, $result) = wait_for (sub { $client->call ("idle.probe", {}, $_[0]) });
   ok $success && $result->{structuredContent}{pid} != $first_pid,
      "next access reconnects after managed idle shutdown";
   $client->close;

   my $required_idle = "$dir/required-idle";
   $client = AnyEvent::MCP::Client::JSONL->new (
      command => [$^X, "-Ilib", "bin/mcp-multibroker",
         idle => $command->($required_idle) . " 0.05", "--required"],
      env => {
         PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
         XDG_CONFIG_HOME => "$dir/required-idle-config",
      },
   );
   ($success, $result) = wait_for (sub { $client->call ("idle.slow", {}, $_[0]) });
   $first_pid = $result->{structuredContent}{pid};
   ok await_file ("$required_idle.exited"),
      "required child may exit after explicitly accepted managed idle shutdown";
   ($success, $result) = wait_for (sub { $client->call ("idle.probe", {}, $_[0]) });
   ok $success && $result->{structuredContent}{pid} != $first_pid,
      "required child reconnects after managed idle shutdown without killing broker";
   $client->close;

   my $plain_marker = "$dir/plain";
   my $plain = AnyEvent::MCP::Client::JSONL->new (
      command => [$^X, "-Ilib", $child, $plain_marker, "0.05", "stdio"],
   );
   ($success, $result) = wait_for (sub { $plain->call ("probe", {}, $_[0]) });
   $first_pid = $result->{structuredContent}{pid};
   ok $success && $first_pid, "ordinary MCP client starts idle_exit-configured server";
   my $cv = AnyEvent->condvar;
   my $wait = AnyEvent->timer (after => 0.2, cb => sub { $cv->send });
   $cv->recv;
   ($success, $result) = wait_for (sub { $plain->call ("probe", {}, $_[0]) });
   ok $success && $result->{structuredContent}{pid} == $first_pid
      && !-f "$plain_marker.exited",
      "no idle exit for ordinary stdio client without multibroker handshake";
   $plain->close;

}

SKIP: {
   skip "extended idle veto/retry tests (PERL_ANYEVENT_MCP_TESTS=1)", 5
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;

   my $deferred = "$dir/deferred-idle";
   my $client = AnyEvent::MCP::Client::JSONL->new (
      command => [$^X, "-Ilib", "bin/mcp-multibroker",
         idle => $command->($deferred) . " 0.05 0 1"],
      env => {
         PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
         XDG_CONFIG_HOME => "$dir/deferred-idle-config",
      },
   );
   my ($success, $result) = wait_for (sub { $client->call ("idle.probe", {}, $_[0]) });
   my $first_pid = $result->{structuredContent}{pid};
   ok $success && $first_pid, "child with temporary idle-exit veto starts";
   ok await_file ("$deferred.denied"), "child declines first managed idle shutdown";
   ok !-f "$deferred.exited", "declined idle shutdown keeps child running";
   ok await_file ("$deferred.exited"), "idle exit retried and eventually accepted";
   ($success, $result) = wait_for (sub { $client->call ("idle.probe", {}, $_[0]) });
   ok $success && $result->{structuredContent}{pid} != $first_pid,
      "next use reconnects after deferred managed idle shutdown";
   $client->close;
}


# Foreign child lifetime: discovery-only timeout, actual use, and restart.
sub pause {
   my ($seconds) = @_;
   my $cv = AE::cv;
   my $timer = AE::timer $seconds, 0, sub { $cv->send };
   $cv->recv;
}

{
   my $foreign = "$dir/foreign";
   my $disabled = "$dir/idle-disabled";
   my $normal = "$dir/no-short-idle";
   $client = AnyEvent::MCP::Client::JSONL->new (
      command => [$^X, "-Ilib", "bin/mcp-multibroker",
         foreign => $command->($foreign) . " 0", "--hidden", "--required",
            "--idle=1", "--discovery-idle=0.1",
         disabled => $command->($disabled) . " 0", "--idle=0", "--discovery-idle=0.05",
         normal => $command->($normal) . " 0", "--idle=1", "--discovery-idle=0",
      ],
      env => {
         PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
         XDG_CONFIG_HOME => "$dir/foreign-config",
      },
   );
   ($success, $result) = wait_for (sub { $client->connect ($_[0]) });
   ok $success && await_file ($foreign) && await_file ($disabled) && await_file ($normal),
      "all enabled children start, even hidden and idle-managed";
   ok await_file ("$foreign.exited"), "discovery-only child exits quickly without actual use";
   ok !-f "$disabled.exited", "discovery-idle alone does not enable shutdown";
   ok !-f "$normal.exited", "zero discovery-idle disables shortened timeout";
   unlink $foreign, "$foreign.exited";
   ($success, $result) = wait_for (sub { $client->call ("list-tools", {}, $_[0]) });
   ok $success && $result->{content}[0]{text} !~ /^foreign\./m, "compact discovery omits hidden child";
   pause 0.15;
   ok !-f $foreign, "compact discovery does not restart hidden child";
   ($success, $result) = wait_for (sub { $client->tools ($_[0]) });
   ok $success && !grep (/^foreign\./, map $_->{name}, @$result), "native listing still hides ordinary tools";
   ok await_file ($foreign), "native listing checks hidden child for file tools";
   ok await_file ("$foreign.exited"), "native listing does not establish an active session";
   unlink $foreign, "$foreign.exited";
   ($success, $result) = wait_for (sub { $client->call ("list-tools", { broker => "foreign" }, $_[0]) });
   ok $success && !$result->{isError} && await_file ($foreign), "explicit discovery restarts hidden child";
   ok await_file ("$foreign.exited"), "tool listing does not establish an active working session";
   unlink "$foreign.exited";
   ($success, $result) = wait_for (sub { $client->call ("foreign.hold", {}, $_[0]) });
   my $pid = $result->{structuredContent}{pid};
   ok $success && $pid, "outstanding actual operation survives even the full idle timeout";
   pause 0.25;
   ($success, $result) = wait_for (sub { $client->call ("foreign.probe", {}, $_[0]) });
   ok $success && $result->{structuredContent}{pid} == $pid,
      "after actual use discovery-only timeout no longer applies";
   ok await_file ("$foreign.exited"), "used child eventually exits on normal idle timeout";
   ($success, $result) = wait_for (sub { $client->call ("foreign.probe", {}, $_[0]) });
   ok $success && $result->{structuredContent}{pid} != $pid,
      "required child restarts after intentional forced idle shutdown";
   ok !-f "$disabled.exited", "idle=0 child stayed alive";
   $client->close;
   $client->wait_stopped;
}

{
   my $shutdown_child = "$dir/shutdown-child.pl";
   write_file $shutdown_child, q{
use common::sense;
use AnyEvent::MCP ();
my ($marker, $mode) = @ARGV;
$| = 1;
sub mark {
   open my $fh, ">", "$marker.$_[0].$$" or die $!;
   close $fh;
}
$SIG{TERM} = sub {
   mark "term";
   exit 0 if $mode eq "term";
};
while (defined (my $line = <STDIN>)) {
   my $req = AnyEvent::MCP::decode_json $line;
   next unless exists $req->{id};
   print AnyEvent::MCP::encode_json ({
      jsonrpc => "2.0", id => $req->{id},
      result => $req->{method} eq "initialize"
         ? { protocolVersion => "2025-11-25", capabilities => {},
             serverInfo => { name => "shutdown-test", version => "1" } }
         : {},
   }), "\n";
}
mark "eof";
if ($mode eq "eof") {
   select undef, undef, undef, 0.2;
   mark "clean";
   exit 0;
}
sleep 1 while 1;
};
   for my $mode (qw(eof term kill)) {
      my $marker = "$dir/shutdown-$mode";
      my $child = AnyEvent::MCP::Client::JSONL->new (
         command => [$^X, "-Ilib", $shutdown_child, $marker, $mode],
         force_protocol => "2025-11-25",
      );
      ($success, $result) = wait_for (sub { $child->connect ($_[0]) });
      ok $success, "$mode child initializes";
      my $pid = $child->{pid};
      $child->close;
      if ($mode eq "eof") {
         ($success, $result) = wait_for (sub { $child->connect ($_[0]) });
         ok $success && $child->{pid} != $pid && -f "$marker.clean.$pid",
            "reconnect waits for voluntary exit of previous child";
         ok !-f "$marker.term.$pid", "EOF exit does not receive TERM";
         $child->close;
         $child->wait_stopped;
      } else {
         my $status = $child->wait_stopped;
         ok -f "$marker.eof.$pid" && -f "$marker.term.$pid",
            "$mode child receives EOF before escalation";
         ok !kill (0 => $pid), "$mode child is reaped";
         is $status & 127, 9, "TERM-resistant child receives KILL" if $mode eq "kill";
      }
   }
}
done_testing;
