use common::sense;
use AnyEvent::MCP ();

use Test::More;
use Digest::SHA ();
use MIME::Base64 ();
use File::Temp ();
use IO::Socket::INET ();
use POSIX ();

use AnyEvent ();
use AnyEvent::HTTP ();
use AnyEvent::Socket ();
use AnyEvent::MCP::Client::HTTP ();
use AnyEvent::MCP::Client::JSONL ();
use AnyEvent::MCP::Server::HTTP ();

BEGIN { delete $ENV{http_proxy} }

my $dir = File::Temp::tempdir (CLEANUP => 1);
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
local $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL};
delete $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL};

sub wait_for {
   my ($start) = @_;

   my $cv = AE::cv;
   my $timeout = AE::timer 120, 0, sub { $cv->croak ("Event test timeout") };
   $start->(sub { $cv->send ([@_]) });
   @{$cv->recv}
}

sub pause {
   my ($seconds) = @_;

   my $cv = AE::cv;
   my $timer = AE::timer $seconds, 0, $cv;
   $cv->recv;
}

my @children;
END {
   kill "TERM", @children if @children;
   waitpid $_, 0 for @children;
}

my %source;
for my $name (qw(left right)) {
   my $socket = IO::Socket::INET->new (LocalAddr => "127.0.0.1", LocalPort => 0, Listen => 1)
      or die "Cannot allocate test port: $!";
   my $port = $socket->sockport;
   close $socket;
   my $pid = fork;
   defined $pid or die "fork: $!";
   unless ($pid) {
      exec $^X, "-Ilib", "bin/mcp-events",
         "--name", $name, "--bind", "127.0.0.1:$port", "--token", "subscriber",
         "--emit-socket", "$dir/$name.sock", "--allow-http";
      POSIX::_exit (127);
   }
   push @children, $pid;
   $source{$name} = AnyEvent::MCP::Client::HTTP->new (
      url => "http://127.0.0.1:$port/", bearer => "subscriber", timeout => 120, proxy => undef,
   );
}

for my $name (qw(left right)) {
   my $ready;
   my $deadline = AE::now + 120;
   while (AE::now < $deadline) {
      ($ready) = wait_for (sub { $source{$name}->connect ($_[0]) });
      last if $ready;
      pause 0.05;
   }
   $ready or BAIL_OUT ("Event source $name did not start");
   ok -S "$dir/$name.sock", "$name producer socket exists";
}

sub admin {
   my ($client, $tool, $args) = @_;

   my ($ok, $result) = wait_for (sub { $client->call ($tool, $args, $_[0]) });
   $ok && !$result->{isError}
      or BAIL_OUT ("Administration failed: $tool: " . ($result->{content}[0]{text} || $result->{message}));
   $result->{structuredContent}
}

my %producer;
for my $name (qw(left right)) {
   my $ch = admin ($source{$name}, "channel-create", { channel => "debug" });
   is $ch->{policy}, "immediate", "$name explicit channel created";
   $producer{$name} = admin ($source{$name}, "producer-create", { channel => "debug" });
   like $producer{$name}{token}, qr/\A[0-9a-f]{64}\z/, "$name scoped producer credential";
}
admin ($source{left}, "channel-create", { channel => "other" });
my $other = admin ($source{left}, "producer-create", { channel => "other" });

my %key = map { $_ => ("x" x 31) . $_ } qw(l r b);
my %received;
my $receiver = AnyEvent::MCP::Server::HTTP->new (
   auth => "none",
   on_http_request => sub {
      my ($server, $req, $reply) = @_;
      my ($route) = $req->{uri} =~ m{\A/cb/([lrb])\z};
      my $body = eval { AnyEvent::MCP::decode_json $req->{body} };
      my $id = $req->{"webhook-id"};
      my $ts = $req->{"webhook-timestamp"};
      my $sig = "v1," . MIME::Base64::encode_base64 (
         Digest::SHA::hmac_sha256 ("$id.$ts.$req->{body}", $key{$route}), ""
      );
      unless (defined $route && ref $body eq "HASH" && $req->{"webhook-signature"} eq $sig
         && abs (time - $ts) <= 10 && length $req->{"x-mcp-subscription-id"}) {
         $reply->(400, "Invalid Signature", {}, "");
         return 1;
      }

      push @{$received{$route}}, [$body, $id, $req->{"x-mcp-subscription-id"}];
      $reply->(200, "OK", {}, AnyEvent::MCP::encode_json (
         $body->{type} eq "verification"
            ? { challenge => $route eq "b" ? "wrong" : $body->{challenge} }
            : {}
      ));
      1
   },
);
$receiver->listen;

sub broker {
   AnyEvent::MCP::Client::JSONL->new (
      command => [
         $^X, "-Ilib", "bin/mcp-multibroker", "--stdio",
         left     => $source{left}{url},  "--bearer", "subscriber",
         right    => $source{right}{url}, "--bearer", "subscriber", "--hidden",
         guarded  => $source{left}{url},  "--bearer", "subscriber", "--guard",
         disabled => $source{left}{url},  "--bearer", "subscriber", "--disable",
      ],
      @_,
   )
}

my $broker = broker (client_capabilities => { extensions => { "io.modelcontextprotocol/events" => {} } });
my ($success, $result) = wait_for (sub { $broker->events ($_[0]) });
ok $success, "event catalog through broker";
ok exists $broker->{server_capabilities}{events}, "old event capability advertised";
ok exists $broker->{server_capabilities}{extensions}{"io.modelcontextprotocol/events"}, "Beta extension advertised";
is scalar @$result, 1, "identical event names merge";
is $result->[0]{name}, "signal", "unprefixed event name";
my $schema = $result->[0]{inputSchema};
is_deeply [sort keys %{$schema->{properties}}], [qw(left right)], "unguarded broker names are argument keys, including hidden";
is $schema->{minProperties}, 1, "one broker is required";
is $schema->{maxProperties}, 1, "only one broker allowed";

sub subscribe_args {
   my ($name, $route) = @_;

   {
      name      => "signal",
      arguments => { $name => { channel => "debug" } },
      delivery  => {
         mode   => "webhook",
         url    => (join "", $receiver->url (0) =~ m{\A(http://[^/]+)}, "/cb/$route"),
         secret => "whsec_" . MIME::Base64::encode_base64 ($key{$route}, ""),
      },
      ttlMs => 600000,
   }
}

my %params = (left => subscribe_args ("left", "l"), right => subscribe_args ("right", "r"));

for my $name (qw(guarded disabled)) {
   for my $method (qw(events/subscribe events/unsubscribe)) {
      ($success, $result) = wait_for (sub { $broker->rpc ($method, (subscribe_args $name, "l"), $_[0]) });
      ok !$success && $result->{code} == -32602, "$name rejects $method";
   }
}
ok !exists $received{l}, "excluded brokers did not verify callbacks";

# Use different upstream MCP versions. The callback destination and
# downstream profile are independent of the upstream transport.
my $legacy = broker (force_protocol => "2025-11-25");

my %ids;
($success, $result) = wait_for (sub { $legacy->rpc ("events/subscribe", $params{left}, $_[0]) });
ok $success, "legacy upstream subscribe through modern downstream";
# The downstream transport is modern, so auto picks Beta for a local URL.
# A legacy client sees a valid result without a modern envelope.
ok !exists $result->{resultType}, "legacy result has no modern resultType";
ok exists $legacy->{server_capabilities}{events}, "legacy advertises events";
ok !exists $legacy->{server_capabilities}{extensions}{"io.modelcontextprotocol/events"}, "legacy omits Beta extension";
$ids{left} = $result->{id};
is $received{l}[0][2], $ids{left}, "verification callback carries returned subscription ID";
($success, $result) = wait_for (sub { $broker->rpc ("events/subscribe", $params{right}, $_[0]) });
ok $success, "modern subscribe";
is $result->{resultType}, "complete", "modern result envelope";
$ids{right} = $result->{id};
isnt $ids{left}, $ids{right}, "independent source subscription IDs";
is $received{r}[0][2], $ids{right}, "right verification callback carries ID";

my $bad = subscribe_args ("left", "b");
($success, $result) = wait_for (sub { $broker->rpc ("events/subscribe", $bad, $_[0]) });
ok !$success, "bad callback challenge fails";
is $result->{code}, -32027, "Beta callback error survives broker";
is $result->{data}{reason}, "challenge_failed", "RPC error data survives broker";

($success, $result) = wait_for (sub { $broker->rpc ("events/subscribe", { %{$params{left}}, arguments => {} }, $_[0]) });
ok !$success && $result->{code} == -32602, "zero routes rejected";
($success, $result) = wait_for (sub {
   $broker->rpc ("events/subscribe", { %{$params{left}}, arguments => { left => {}, right => {} } }, $_[0]);
});
ok !$success && $result->{code} == -32602, "multiple routes rejected";

# Use the actual Unix-domain producer interface. The client still speaks HTTP.
sub publish {
   my ($name, $channel, $token, $data) = @_;

   my ($body, $hdr) = wait_for (sub {
      my ($done) = @_;
      my $guard; $guard = AnyEvent::HTTP::http_request POST => "http://localhost/emit/$channel",
         proxy => undef, persistent => 0, recurse => 0,
         tcp_connect => sub { AnyEvent::Socket::tcp_connect "unix/", "$dir/$name.sock", $_[2], $_[3] },
         headers => { authorization => "Bearer $token", "content-type" => "application/json" },
         body => AnyEvent::MCP::encode_json ($data), sub {
            undef $guard;
            $done->(@_);
         };
   });
   $hdr->{Status}
}

is publish ("left", "debug", "subscriber", { text => "unauthorized" }), 401, "subscriber token cannot publish";
is publish ("left", "other", $producer{left}{token}, { text => "wrong channel" }), 401, "producer scoped to its own channel";
is publish ("left", "other", $other->{token}, { text => "not matching" }), 409, "volatile channel without subscribers rejects";
is publish ("left", "debug", $producer{left}{token}, { text => "left" }), 202, "authenticated Unix POST accepted";
pause 0.65;
is scalar @{$received{l}}, 2, "one matching left event arrived";
is scalar @{$received{r}}, 1, "right source not triggered";
is $received{l}[1][0]{data}{events}[0]{text}, "left", "echo payload delivered";
is $received{l}[1][0]{name}, "signal", "signed name unchanged";
is $received{l}[1][2], $ids{left}, "event carries original subscription ID";
isnt $received{l}[1][1], $received{l}[1][0]{eventId}, "Beta message ID is independent";

is publish ("right", "debug", $producer{right}{token}, { text => "right" }), 202, "right source accepted";
pause 0.65;
is $received{r}[1][0]{data}{events}[0]{text}, "right", "right echo delivered";

$broker->close;
$legacy->close;
$broker = broker ();
($success, $result) = wait_for (sub { $broker->rpc ("events/subscribe", $params{left}, $_[0]) });
ok $success, "refresh after broker restart without prior list";
is $result->{id}, $ids{left}, "refresh retains downstream ID";
is scalar @{$received{l}}, 2, "refresh does not verify again or emit an event";

admin ($source{left}, "channel-update", { channel => "debug", policy => "debounce", interval => 1 });
is publish ("left", "debug", $producer{left}{token}, { text => "cancel pending" }), 202, "pending echo accepted";
my %unsub = %{$params{left}};
$unsub{delivery} = { %{$unsub{delivery}} };
delete $unsub{delivery}{secret};
($success, $result) = wait_for (sub { $broker->rpc ("events/unsubscribe", \%unsub, $_[0]) });
ok $success, "unsubscribe after restart";
pause 1.25;
is scalar @{$received{l}}, 2, "unsubscribe suppresses pending echo";
($success, $result) = wait_for (sub { $broker->rpc ("events/unsubscribe", \%unsub, $_[0]) });
ok !$success && $result->{code} == -32023, "Beta missing subscription error";

# Nested multibrokers unwrap one argument level each without changing the
# identity of the existing downstream subscription.
my $nested = AnyEvent::MCP::Client::JSONL->new (
   command => [
      $^X, "-Ilib", "bin/mcp-multibroker", "--stdio",
      inner => "---", $^X, "-Ilib", "bin/mcp-multibroker", "--stdio",
      right => $source{right}{url}, "--bearer", "subscriber",
      "---",
   ],
);
($success, $result) = wait_for (sub { $nested->events ($_[0]) });
ok $success && @$result == 1, "nested event catalog";
ok exists $result->[0]{inputSchema}{properties}{inner}{properties}{right}, "nested argument schema";
($success, $result) = wait_for (sub {
   $nested->rpc ("events/subscribe", { %{$params{right}}, arguments => { inner => $params{right}{arguments} } }, $_[0]);
});
ok $success, "nested subscription refresh";
is $result->{id}, $ids{right}, "nested route preserves subscription identity";
$nested->close;

# Direct legacy profile against the right source: eventId == webhook-id.
my $direct = AnyEvent::MCP::Client::HTTP->new (
   url => $source{right}{url}, bearer => "subscriber", proxy => undef, force_protocol => "2025-11-25",
);
my %old = %{subscribe_args ("right", "l")};
$old{arguments} = $old{arguments}{right};
($success, $result) = wait_for (sub { $direct->rpc ("events/subscribe", \%old, $_[0]) });
ok $success, "direct legacy subscribe";
is publish ("right", "debug", $producer{right}{token}, { text => "legacy" }), 202, "legacy echo accepted";
pause 0.65;
is $received{l}[-1][1], $received{l}[-1][0]{eventId}, "old profile uses eventId as webhook-id";

# A stdio child accepts HTTP producer requests on the ordinary derived port.
my $stdio = AnyEvent::MCP::Client::JSONL->new (
   command => [
      $^X, "-Ilib", "bin/mcp-multibroker", "--stdio",
      events => "---", $^X, "-Ilib", "bin/mcp-events", "--name", "stdio-events",
      "--allow-http", "---",
   ],
);
admin ($stdio, "events.channel-create", { channel => "debug" });
my $credential = admin ($stdio, "events.producer-create", { channel => "debug" });
my ($url, $token) = @$credential{qw(url token)};
like $url, qr{\Ahttp://127\.0\.0\.1:\d+/emit/debug\z}, "stdio producer URL uses derived port";
($success, $result) = wait_for (sub { $stdio->rpc ("events/subscribe", (subscribe_args "events", "l"), $_[0]) });
ok $success, "subscribe through stdio event child";
my ($body, $hdr) = wait_for (sub {
   my ($done) = @_;
   my $guard; $guard = AnyEvent::HTTP::http_request POST => $url,
      proxy => undef, persistent => 0, recurse => 0,
      headers => { authorization => "Bearer $token", "content-type" => "application/json" },
      body => '{"text":"stdio echo"}', sub {
         undef $guard;
         $done->(@_);
      };
});
is $hdr->{Status}, 202, "stdio child accepts HTTP POST with derived port and scoped credential";
pause 0.65;
is $received{l}[-1][0]{data}{events}[0]{text}, "stdio echo", "HTTP producer triggers stdio subscription";
$stdio->close;

$broker->close;
$direct->close;
$_->close for values %source;
$receiver->close;
done_testing;
