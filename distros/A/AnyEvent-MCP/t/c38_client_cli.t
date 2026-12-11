use common::sense;
use Test::More;
use File::Temp ();

BEGIN { delete $ENV{http_proxy} }

use AnyEvent ();
use AnyEvent::Util ();
use AnyEvent::MCP ();
use AnyEvent::MCP::Config ();
use AnyEvent::Handle ();
use AnyEvent::Socket ();
use AnyEvent::MCP::Server::HTTP ();
use AnyEvent::MCP::Server::Toolset ();
use AnyEvent::MCP::Server::Permissions ();

my $tools = AnyEvent::MCP::Server::Toolset->new;
$tools->tool (echo => "Echo arguments", {type => "object"}, sub { $_[0]->result ($_[1]) });
$tools->tool (fail => "Fail", {}, sub { $_[0]->error ("fixture failure") });
$tools->tool (text => "Text result", {}, sub {
   $_[0]->reply ({ content => [{ type => "text", text => "hello\nworld" }] });
});
$tools->tool (progress => "Report progress", {}, sub {
   $_[0]->progress (1, 2, "half done");
   $_[0]->result ({ done => 1 });
});
my $pending;
$tools->tool (slow => "Wait indefinitely", {}, sub { $pending = $_[0] });
$tools->tool (question => "Ask a question", {}, sub {
   my ($req, $args) = @_;
   if (exists $req->{params}{inputResponses}) {
      $req->result ({ answer => $req->{params}{inputResponses}{question}{content}{answer} });
   } else {
      $req->reply ({
         resultType => "input_required", requestState => "opaque",
         inputRequests => { question => {
            method => "elicitation/create", params => {
               mode => "form", message => "Question",
               requestedSchema => { type => "object", properties => { answer => { type => "integer" } } },
            },
         } },
      });
   }
});

my $effects = 0;
$tools->tool (permission => "Permission check", {}, sub {
   $_[0]->require_permission ({ action => "read", sandbox_grants => [], reason => "fixture permission" });
   $_[0]->result ({ allowed => ++$effects });
});
my $event = {
   name          => "signal",
   description   => "Fixture event\nSecond line",
   delivery      => ["webhook"],
   inputSchema   => { type => "object", properties => { channel => { type => "string" } } },
   payloadSchema => { type => "object" },
};
$tools->register_event ($event,
   subscribe   => sub { die "Unexpected subscription" },
   unsubscribe => sub { die "Unexpected unsubscription" },
);
my $server = AnyEvent::MCP::Server::HTTP->new (
   toolsets => [$tools], tokens => ["fixture"],
   permissions => AnyEvent::MCP::Server::Permissions->new (ask => "mcp"),
);
$server->listen;

my $dir = File::Temp::tempdir (CLEANUP => 1);
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
mkdir "$dir/config";
mkdir "$dir/config/anyevent-mcp", 0700;
AnyEvent::MCP::file_save "$dir/config/anyevent-mcp/global.ini", "[client fixture]\nurl=" . $server->url (0) . "\nbearer=fixture\n";

sub cli {
   my ($input, @args) = @_;
   my ($out, $err);
   my $cv = AnyEvent::Util::run_cmd [
      $^X, "-Ilib", "bin/mcp-client", "--timeout", "5", @args,
   ], "<" => \$input, ">" => \$out, "2>" => \$err, close_all => 1;
   my $timer = AE::timer 10, 0, sub { $cv->croak ("CLI test timed out") };
   my $status = $cv->recv;
   die "CLI killed by signal " . ($status & 127) . "\n" if $status & 127;
   ($status >> 8, $out, $err)
}

my ($status, $out, $err) = cli "", "--name", "fixture", "tools";
is $status, 0, "named HTTP connection" or BAIL_OUT $err;
like $out, qr/^echo\tEcho arguments$/m, "human tool listing";
($status, $out, $err) = cli "", "--name", "fixture", "--json", "tools";
is $status, 0, "JSON tool listing";
is scalar @{AnyEvent::MCP::decode_json $out}, 7, "full tool list";
($status, $out, $err) = cli "", "--name", "fixture", "events";
is $status, 0, "human event listing" or diag $err;
is $out, "signal\tFixture event\n", "event name and first line of description";
($status, $out, $err) = cli "", "--name", "fixture", "--json", "events";
is $status, 0, "JSON event listing" or diag $err;
is_deeply +(AnyEvent::MCP::decode_json $out), [$event], "complete event definition";
($status, $out, $err) = cli "", "--name", "fixture", "list";
is $status, 2, "old list command rejected";
($status, $out, $err) = cli "", "--name", "fixture", "events", "signal";
is $status, 2, "events rejects arguments";
($status, $out, $err) = cli "", "--name", "fixture", "help", "echo";
is $status, 0, "tool help";
is +(AnyEvent::MCP::decode_json $out)->{inputSchema}{type}, "object", "tool schema";
($status, $out, $err) = cli "", "--name", "fixture", "info";
is $status, 0, "server info";
is +(AnyEvent::MCP::decode_json $out)->{protocol_version}, "2026-07-28", "negotiated protocol";

{
   # A local proxy fixture returns a recognizable discovery result instead
   # of forwarding the request. The real server remains reachable directly.
   my ($port, @headers, @handles);
   my $listener = AnyEvent::Socket::tcp_server "127.0.0.1", 0, sub {
      my $h = AnyEvent::Handle->new (
         fh => $_[0], on_error => sub { $_[0]->destroy }, on_eof => sub { $_[0]->destroy },
      );
      push @handles, $h;
      $h->push_read (line => "\r\n\r\n", sub {
         my ($h, $header) = @_;
         push @headers, $header;
         my ($length) = $header =~ /^Content-Length:\s*(\d+)/mi;
         $h->push_read (chunk => $length, sub {
            my $msg = AnyEvent::MCP::decode_json $_[1];
            my $body = AnyEvent::MCP::encode_json ({
               jsonrpc => "2.0", id => $msg->{id},
               result => { supportedVersions => ["2026-07-28"], capabilities => {}, instructions => "proxy fixture" },
            });
            $h->push_write ("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\n"
               . "Content-Length: " . length ($body) . "\r\n\r\n$body");
         });
      });
   }, sub { $port = $_[2]; () };
   my $proxy = "http://127.0.0.1:$port";
   my $url = $server->url;
   my $config = AnyEvent::MCP::Config->new;
   ($status, $out, $err) = cli "", "login", "name", "proxy-test", "url", $url, "proxy", $proxy;
   is $status, 0, "login through explicit proxy" or diag $err;
   is_deeply $config->load->{section}{"client proxy-test"}, { url => $url, proxy => $proxy }, "proxy saved unchanged";
   like $headers[0], qr{\APOST \Q$url\E HTTP/}, "proxy receives absolute request URL";
   ($status, $out, $err) = cli "", "--name", "proxy-test", "info";
   is $status, 0, "saved proxy used" or diag $err;
   is +(AnyEvent::MCP::decode_json $out)->{instructions}, "proxy fixture", "saved proxy serves discovery";
   ($status, $out, $err) = cli "", "--name", "proxy-test", "--proxy", "none", "tools";
   is $status, 0, "none overrides saved proxy" or diag $err;
   like $out, qr/^echo\tEcho arguments$/m, "none connects directly";
   {
      local $ENV{http_proxy} = $proxy;
      ($status, $out, $err) = cli "", "--url", $url, "info";
      is $status, 0, "omitted proxy uses environment" or diag $err;
      is +(AnyEvent::MCP::decode_json $out)->{instructions}, "proxy fixture", "environment proxy serves discovery";
      ($status, $out, $err) = cli "", "login", "name", "proxy-test", "url", $url, "proxy", "none";
      is $status, 0, "login with none bypasses environment proxy" or diag $err;
      is_deeply $config->load->{section}{"client proxy-test"}, { url => $url, proxy => "none" }, "none persisted";
      ($status, $out, $err) = cli "", "--name", "proxy-test", "tools";
      is $status, 0, "saved none bypasses environment proxy" or diag $err;
      like $out, qr/^echo\tEcho arguments$/m, "saved none connects directly";
      ($status, $out, $err) = cli "", "--name", "proxy-test", "--proxy", $proxy, "info";
      is $status, 0, "explicit proxy overrides saved none" or diag $err;
      is +(AnyEvent::MCP::decode_json $out)->{instructions}, "proxy fixture", "explicit proxy used again";
   }
   ($status, $out, $err) = cli "", "--url", $url, "--proxy", "socks5://localhost:1080", "info";
   is $status, 2, "unsupported proxy scheme rejected";
   ($status, $out, $err) = cli "", "--stdio", "--proxy", "none", "info", "--", $^X, "-e", "exit";
   is $status, 2, "proxy incompatible with stdio";
   ($status, $out, $err) = cli "", "logout", "name", "proxy-test";
   is $status, 0, "remove proxy test profile";
   $_->destroy for @handles;
}

{
   my $file = "$dir/config/anyevent-mcp/global.ini";
   my $config = AnyEvent::MCP::Config->new (file => $file);
   my $url = $server->url;
   my $clean = $server->url (0);

   ($status, $out, $err) = cli "", "login", "url", $url;
   is $status, 0, "login with URL token and implicit default name" or diag $err;
   is_deeply $config->load->{section}{"client default"}, { url => $url }, "URL-only connection saved";
   is +( (stat $file)[2] & 0777), 0600, "saved configuration remains private";
   ($status, $out, $err) = cli "", "call", "echo", "default=yes";
   is $status, 0, "default profile used without --name" or diag $err;
   is +(AnyEvent::MCP::decode_json $out)->{default}, "yes", "default profile call result";

   ($status, $out, $err) = cli "", "login", "name", "work", "url", $clean, "bearer", "fixture";
   is $status, 0, "named bearer login" or diag $err;
   is_deeply $config->load->{section}{"client work"}, { url => $clean, bearer => "fixture" }, "bearer profile saved";
   unlike "$out$err", qr/\bfixture\b/, "login confirmation does not disclose credentials";
   ($status, $out, $err) = cli "", "--name", "work", "tools";
   is $status, 0, "saved bearer connection works" or diag $err;

   my $before = AnyEvent::MCP::file_load $file;
   ($status, $out, $err) = cli "", "login", "name", "work", "url", $clean, "bearer", "wrong";
   is $status, 3, "invalid credentials rejected";
   is AnyEvent::MCP::file_load ($file), $before, "failed login leaves configuration untouched";

   ($status, $out, $err) = cli "", "--name", "work", "login", "url", $url;
   is $status, 0, "login uses --name and replaces credentials" or diag $err;
   is_deeply $config->load->{section}{"client work"}, { url => $url }, "URL-only relogin clears stale bearer";
   ($status, $out, $err) = cli "$clean\nfixture\n", "login", "name", "interactive";
   is $status, 0, "prompted URL and bearer login" or diag $err;
   is_deeply $config->load->{section}{"client interactive"}, { url => $clean, bearer => "fixture" }, "prompted values saved";

   ($status, $out, $err) = cli "", "login", "name", "bad", "url", "file:///tmp/no";
   is $status, 2, "non-HTTP login URL rejected";
   ($status, $out, $err) = cli "", "login", "name", "bad]\n[global", "url", $url;
   is $status, 2, "INI section injection rejected";
   ($status, $out, $err) = cli "", "--name", "work", "login", "name", "work", "url", $url;
   is $status, 2, "duplicate profile option rejected";

   ($status, $out, $err) = cli "", "logout", "name", "work";
   is $status, 0, "logout by name" or diag $err;
   ok !exists $config->load->{section}{"client work"}, "named profile removed";
   ($status, $out, $err) = cli "", "--name", "interactive", "logout";
   is $status, 0, "logout with --name";
   ($status, $out, $err) = cli "", "logout";
   is $status, 0, "logout defaults to default";
   $config->load;
   ok !exists $config->{section}{"client default"}, "default profile removed";
   ok !exists $config->{section}{"client interactive"}, "interactive profile removed";
   is_deeply $config->{section}{"client fixture"}, { url => $clean, bearer => "fixture" }, "unrelated profile preserved";
   ok length $config->{section}{global}{secret}, "master secret preserved";

   ($status, $out, $err) = cli "", "--url", $url, "tools";
   is $status, 0, "direct URL works without saved default";
   ($status, $out, $err) = cli "", "tools";
   is $status, 2, "missing default profile reported as configuration error";
}


($status, $out, $err) = cli "", "--name", "fixture", "call", "echo",
   "text=123", "count:=123", 'items:=["a",false,null]', "empty=";
is $status, 0, "typed and string arguments" or diag $err;
my $r = AnyEvent::MCP::decode_json $out;
is $r->{empty}, "", "empty string";
like $out, qr/"text"\s*:\s*"123"/, "string is not coerced";
like $out, qr/"count"\s*:\s*123/, "explicit JSON number";
is scalar @{$r->{items}}, 3, "array argument";
($status, $out, $err) = cli "", "--name", "fixture", "--json", "call", "echo", '{"v":true}';
is $status, 0, "raw JSON argument";
ok +(AnyEvent::MCP::decode_json $out)->{structuredContent}{v}, "complete MCP result";
($status, $out, $err) = cli '{"name":"\u732b"}', "--name", "fixture", "call", "echo", "-";
is $status, 0, "JSON from stdin";
is +(AnyEvent::MCP::decode_json $out)->{name}, "\x{732b}", "Unicode from stdin";
($status, $out, $err) = cli "", "--name", "fixture", "call", "echo", "name=" . AnyEvent::MCP::utf8enc ("\x{732b}");
is $status, 0, "Unicode command argument";
is +(AnyEvent::MCP::decode_json $out)->{name}, "\x{732b}", "Unicode argv retained";

($status, $out, $err) = cli "", "--name", "fixture", "call", "text";
is $status, 0, "text-only result";
is $out, "hello\nworld\n", "human text output";
($status, $out, $err) = cli "", "--name", "fixture", "call", "fail";
is $status, 1, "tool error exit status";
is $out, "", "human errors not on stdout";
like $err, qr/fixture failure/, "human error diagnostic";
($status, $out, $err) = cli "", "--name", "fixture", "--json", "call", "fail";
is $status, 1, "JSON tool error exit status";
ok +(AnyEvent::MCP::decode_json $out)->{isError}, "JSON tool error retained";
($status, $out, $err) = cli "", "--name", "fixture", "rpc", "unknown";
is $status, 3, "RPC error exit status";
is $out, "", "RPC errors not on stdout";
($status, $out, $err) = cli "", "--name", "fixture", "rpc", "ping";
is $status, 0, "arbitrary RPC";
is +(AnyEvent::MCP::decode_json $out)->{resultType}, "complete", "RPC result";
($status, $out, $err) = cli "", "--name", "fixture", "call", "echo", "a=1", "a=2";
is $status, 2, "duplicate arguments rejected";
($status, $out, $err) = cli "", "--name", "fixture", "call", "echo", "a:=no";
is $status, 2, "invalid JSON rejected";
($status, $out, $err) = cli "", "--name", "fixture", "--progress", "--json", "call", "progress";
is $status, 0, "progress request";
like $err, qr/Progress: 1\/2 half done/, "progress on stderr";
ok +(AnyEvent::MCP::decode_json $out)->{structuredContent}{done}, "progress does not contaminate stdout";

($status, $out, $err) = cli "", "--name", "fixture", "--timeout", ".1", "call", "slow";
is $status, 3, "command deadline";
like $err, qr/timed out/, "timeout diagnostic";
undef $pending;
($status, $out, $err) = cli "", "--name", "fixture", "call", "question";
is $status, 3, "input without local handler fails";
my $helper = "$dir/form";
open my $fh, ">:raw", $helper or die $!;
print {$fh} <<'SH';
#!/bin/sh
cat >/dev/null
printf '%s\n' '{"action":"accept","content":{"answer":42}}'
SH
close $fh or die $!;
chmod 0700, $helper or die $!;
local $ENV{PERL_ANYEVENT_MCP_ELICITATION_HELPER} = $helper;
($status, $out, $err) = cli "", "--name", "fixture", "--ask", "helper", "call", "question";
is $status, 0, "ordinary input helper" or diag $err;
is +(AnyEvent::MCP::decode_json $out)->{answer}, 42, "input continuation";

($status, $out, $err) = cli "", "--name", "fixture", "call", "permission";
ok $status != 0 && !$effects, "native permission without an input handler does not authorize";
my $permission_helper = "$dir/permission";
open $fh, ">:raw", $permission_helper or die $!;
print {$fh} <<'SH';
#!/bin/sh
cat >/dev/null
printf '%s\n' '{"decision":"allow-once"}'
SH
close $fh or die $!;
chmod 0700, $permission_helper or die $!;
local $ENV{PERL_ANYEVENT_MCP_PERMISSION_HELPER} = $permission_helper;
($status, $out, $err) = cli "", "--name", "fixture", "--ask", "helper", "call", "permission";
is $status, 0, "native permission helper" or diag $err;
is +(AnyEvent::MCP::decode_json $out)->{allowed}, 1, "permission continuation executes once";
($status, $out, $err) = cli "", "--name", "fixture", "call", "permission";
ok $status != 0 && $effects == 1, "one-time authorization does not survive next call";

$server->close;

($status, $out, $err) = cli "", "--stdio", "call", "echo", "stdio=yes", "--", $^X, "-Ilib", "-e", '
   use AnyEvent::MCP::Server::Simple;
   mcp_tool echo => "Echo", {}, sub { $_[0]->result ($_[1]) };
   mcp_start (stdio => 1);';
is $status, 0, "stdio subprocess" or diag $err;
is +(AnyEvent::MCP::decode_json $out)->{stdio}, "yes", "stdio result";

done_testing;
