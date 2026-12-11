use common::sense;
use Test::More;
BEGIN {
   plan skip_all => "extended MQTT tests (PERL_ANYEVENT_MCP_TESTS=1)"
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
   eval { require AnyEvent::MQTT; 1 } or plan skip_all => "AnyEvent::MQTT needed";
}

use Digest::SHA ();
use MIME::Base64 ();
use File::Temp ();
use AnyEvent ();
use AnyEvent::Socket ();
use AnyEvent::Handle ();
use AnyEvent::Util ();
use AnyEvent::MCP ();
use AnyEvent::MCP::Config ();
use AnyEvent::MCP::Client::JSONL ();
use AnyEvent::MCP::Server::HTTP ();

my $dir = File::Temp::tempdir (CLEANUP => 1);
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
delete $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL};

sub wait_for {
   my ($start) = @_;
   my $cv = AE::cv;
   my $timer = AE::timer 15, 0, sub { $cv->croak ("MQTT test timeout") };
   $start->(sub { $cv->send ([@_]) });
   @{$cv->recv}
}

sub pause {
   my $cv = AE::cv;
   my $timer = AE::timer $_[0], 0, $cv;
   $cv->recv;
}

sub wait_until {
   my ($predicate) = @_;
   for (1..150) {
      return 1 if $predicate->();
      pause .05;
   }
   0
}

# A private wire fixture, not a mock of AnyEvent::MQTT. Retained PUBLISH
# deliberately precedes SUBACK and the RPC reply precedes PUBACK.
my (%peers, @connects, @published, @acks);
my %retained = ("home/a" => "value", "home/b" => "\x00\xff", '$SYS/test' => "system");
my ($port, $refuse_connect);
my $mid = 0;

sub matches {
   my ($filter, $topic) = @_;
   return if $topic =~ /^\$/ && $filter =~ /^[+#]/;
   my @level = split m{/}, $topic, -1;
   for (split m{/}, $filter, -1) {
      return 1 if $_ eq "#";
      return unless @level;
      my $part = shift @level;
      return unless $_ eq "+" || $_ eq $part;
   }
   !@level
}

sub packet {
   my ($h, $type, %args) = @_;
   $h->push_write (Net::MQTT::Message->new (message_type => $type, %args)->bytes);
}

sub incoming {
   my ($topic, $payload) = @_;
   for my $p (values %peers) {
      next unless defined $p->{filter} && matches ($p->{filter}, $topic);
      packet $p->{h}, 3, topic => $topic, message => $payload, qos => 0, retain => 0;
   }
}

my $listener = AnyEvent::Socket::tcp_server "127.0.0.1", 0, sub {
   my ($fh) = @_;
   my $id = fileno $fh;
   my $close = sub {
      delete $peers{$id};
      $_[0]->destroy;
   };
   my $h = AnyEvent::Handle->new (
      fh => $fh, on_error => $close, on_eof => $close,
      on_read => sub {
         my ($h) = @_;
         while (my $msg = Net::MQTT::Message->new_from_bytes ($h->{rbuf}, 1)) {
            my $type = $msg->message_type;
            if ($type == 1) {
               push @connects, $msg;
               packet $h, 2, return_code => $refuse_connect ? 4 : 0;
            } elsif ($type == 8) {
               my ($filter, $qos) = @{$msg->topics->[0]};
               if ($filter eq "denied/#") {
                  packet $h, 9, message_id => $msg->message_id, qos_levels => [128];
                  next;
               }
               $peers{$id}{filter} = $filter;
               for my $topic (sort keys %retained) {
                  next unless matches ($filter, $topic);
                  packet $h, 3, topic => $topic, message => $retained{$topic},
                     qos => 1, message_id => ++$mid, retain => 1;
               }
               packet $h, 9, message_id => $msg->message_id, qos_levels => [$qos];
            } elsif ($type == 3) {
               push @published, $msg;
               if ($msg->retain) {
                  if (length $msg->message) {
                     $retained{$msg->topic} = $msg->message;
                  } else {
                     delete $retained{$msg->topic};
                  }
               }
               incoming $msg->topic, $msg->message;
               if ($msg->topic eq "rpc/request") {
                  incoming "rpc/response", '{"transaction":"wrong"}';
                  incoming "rpc/response", $msg->message;
               }
               packet $h, 4, message_id => $msg->message_id if $msg->qos;
            } elsif ($type == 4) {
               push @acks, $msg->message_id;
            } elsif ($type == 12) {
               packet $h, 13;
            } elsif ($type == 14) {
               $close->($h);
               last;
            } else {
               BAIL_OUT ("Unexpected MQTT packet type $type");
            }
         }
      },
   );
   $peers{$id} = { h => $h };
}, sub { $port = $_[2]; () };

sub login {
   my $stderr;
   my $cv = AnyEvent::Util::run_cmd [
      $^X, "-Ilib", "bin/mcp-mqtt", "--name", "fixture", "login",
      server => "127.0.0.1", port => $port, user => "", tls => "none",
   ], "<" => "/dev/null", "2>" => \$stderr, close_all => 1;
   my $timer = AE::timer 15, 0, sub { $cv->croak ("login timed out") };
   ($cv->recv, $stderr)
}

my ($status, $stderr) = login;
is $status, 0, "anonymous login succeeds" or diag $stderr;
is $connects[-1]->protocol_name, "MQTT", "MQTT protocol name";
is $connects[-1]->protocol_version, 4, "MQTT 3.1.1 wire protocol";
my $file = "$dir/config/anyevent-mcp/mqtt-fixture.ini";
ok -f $file && ((stat $file)[2] & 0777) == 0600, "private credential file";
my $saved = AnyEvent::MCP::file_load $file;
$refuse_connect = 1;
($status, $stderr) = login;
ok $status && $stderr =~ /Connection refused/, "failed login reported";
is +(AnyEvent::MCP::file_load $file), $saved, "failed login preserves saved account";
$refuse_connect = 0;

SKIP: {
   skip "IO::Pty and Term::ReadKey needed for password login test", 5
      unless eval { require IO::Pty; require Term::ReadKey; 1 };
   my $pty = IO::Pty->new;
   $pty->slave;
   my $pid = fork;
   defined $pid or die "fork: $!";
   unless ($pid) {
      $pty->make_slave_controlling_terminal;
      my $slave = $pty->slave;
      close $pty;
      open STDIN, "<&", $slave or die $!;
      open STDOUT, ">&", $slave or die $!;
      open STDERR, ">&", $slave or die $!;
      close $slave;
      exec $^X, "-Ilib", "bin/mcp-mqtt", "--name", "fixture", "login", user => "test-user";
      die "exec login: $!";
   }
   $pty->close_slave;
   my ($sent, $output);
   my $handle = AnyEvent::Handle->new (
      fh => $pty,
      on_error => sub { $_[0]->destroy },
      on_eof => sub { $_[0]->destroy },
      on_read => sub {
         my ($h) = @_;
         $output .= delete $h->{rbuf};
         $h->{rbuf} = "";
         if (!$sent && $output =~ /MQTT password for .*: /) {
            $sent = 1;
            $h->push_write ("test-secret\n");
         }
      },
   );
   my $cv = AE::cv;
   my $child = AE::child $pid, sub { $cv->send ($_[1]) };
   my $timer = AE::timer 10, 0, sub { kill KILL => $pid };
   is $cv->recv, 0, "password login via private terminal" or diag $output;
   ok $sent, "interactive password prompt";
   unlike $output, qr/test-secret/, "password not echoed";
   is $connects[-1]->user_name, "test-user", "authenticated username";
   is $connects[-1]->password, "test-secret", "authenticated password";
   $handle->destroy;
}

my $client;
sub start {
   $client = AnyEvent::MCP::Client::JSONL->new (
      command => [$^X, "-Ilib", "bin/mcp-mqtt", "--name", "fixture", "--stdio", "--ask", "none", @_],
   );
}

sub call {
   my ($tool, $args) = @_;
   my ($ok, $r) = wait_for (sub { $client->call ($tool, $args, $_[0]) });
   $ok or BAIL_OUT ("$tool: $r->{message}");
   $r
}

sub success {
   my $r = call (@_);
   !$r->{isError} or BAIL_OUT ("$_[0]: $r->{content}[0]{text}");
   $r->{structuredContent}
}

start "--auto-allow", "*";
my $r = success "get", { topic => "home/a", timeout => 2 };
is $r->{message}{payload}, "value", "retained message received before SUBACK";
is $r->{end}, "count", "get finishes on first message";
ok $r->{message}{retain}, "retain flag preserved";
$r = success "get", { topic => "missing", timeout => .05 };
is $r->{end}, "timeout", "missing retained lookup times out";
ok !defined $r->{message}, "no fabricated message";
$r = success "get", { topic => "home/b" };
is $r->{message}{payload_base64}, "AP8=", "invalid UTF-8 payload round-trips as base64";
$r = success "collect", { filter => "#", topics_only => \1, timeout => .1 };
is_deeply $r->{topics}, [qw(home/a home/b)], "retained topic survey excludes system topics";
$r = success "collect", { filter => '$SYS/#', topics_only => \1, timeout => .1 };
is_deeply $r->{topics}, ['$SYS/test'], "explicit system-topic survey";

$r = success "publish", { topic => "test/retained", payload => "0", retain => \1 };
is $r->{publication}, "acknowledged", "QoS 1 acknowledged";
is $retained{"test/retained"}, "0", "scalar zero and retain preserved";
$r = success "publish", { topic => "test/retained", payload => "", retain => \1, qos => 0 };
is $r->{publication}, "sent", "QoS 0 sent";
ok wait_until (sub { !exists $retained{"test/retained"} }), "empty retained publication deletes state";
$r = success "publish", { topic => "test/binary", payload_base64 => "AP8=", retain => \1 };
is $retained{"test/binary"}, "\x00\xff", "binary publication";
$r = success "publish", { topic => "test/unicode", payload => "\x{732b}", retain => \1 };
is $retained{"test/unicode"}, "\xe7\x8c\xab", "UTF-8 publication";
$r = success "get", { topic => "test/unicode" };
is $r->{message}{payload}, "\x{732b}", "UTF-8 reception";

$retained{"rpc/response"} = '{"transaction":"abc","old":true}';
$r = success "collect", {
   filter => "rpc/response", publish => { topic => "rpc/request", payload => '{"transaction":"abc"}' },
   json_match => { transaction => "abc" }, timeout => 300,
};
is $r->{publication}, "acknowledged", "RPC request acknowledged";
is $r->{end}, "count", "RPC accepts 300-second timeout and stops at matching response";
is $r->{messages}[0]{payload}, '{"transaction":"abc"}', "ignores retained replay and unrelated reply, accepts before PUBACK";
ok +(call "collect", {
   filter => "rpc/response", publish => { topic => "rpc/request", payload => "" }, timeout => 301,
})->{isError}, "RPC timeout above 300 seconds rejected";
ok +(call "get", { topic => "home/a", timeout => 21 })->{isError}, "get retains its 20-second limit";
$r = success "collect", {
   filter => "rpc/response", publish => { topic => "rpc/no-response", payload => "" }, timeout => .05,
};
is $r->{publication}, "acknowledged", "no response does not imply publication failed";
is $r->{end}, "timeout", "exchange response timeout";
is_deeply $r->{messages}, [], "no retained response returned";

my $n = @published;
$r = call "collect", { filter => "denied/#", publish => { topic => "rpc/request", payload => "" }, timeout => .1 };
ok $r->{isError}, "SUBACK refusal is an error, not QoS 0";
is $r->{structuredContent}{publication}, "not-sent", "request not published on refused subscription";
is scalar @published, $n, "no packet sent after refusal";
ok +(call "publish", { topic => "bad/#", payload => "" })->{isError}, "invalid publish topic";
ok +(call "collect", { filter => "bad/#/level" })->{isError}, "invalid filter";
ok +(call "publish", { topic => "a", payload_base64 => "!!!" })->{isError}, "invalid base64";
$client->close;

start "--auto-allow", "read";
$n = @published;
$r = call "collect", { filter => "rpc/response", publish => { topic => "rpc/request", payload => "" } };
ok $r->{isError}, "exchange requires publication permission too";
is scalar @published, $n, "permission denial precedes send";
$client->close;

# Signed callback receiver, separate event instances and retained replay exclusion.
my @events;
my $verified;
my $key = "k" x 32;
my $receiver = AnyEvent::MCP::Server::HTTP->new (
   auth => "none",
   on_http_request => sub {
      my ($server, $req, $reply) = @_;
      my $body = eval { AnyEvent::MCP::decode_json $req->{body} };
      my $sig = "v1," . MIME::Base64::encode_base64 (
         Digest::SHA::hmac_sha256 ("$req->{'webhook-id'}.$req->{'webhook-timestamp'}.$req->{body}", $key), ""
      );
      return $reply->(400, "Invalid Signature", {}, "") || 1
         unless ref $body eq "HASH" && $req->{"webhook-signature"} eq $sig;
      if ($body->{type} eq "verification") {
         ++$verified;
         $reply->(200, "OK", {}, AnyEvent::MCP::encode_json ({ challenge => $body->{challenge} }));
      } else {
         push @events, [$req->{"x-mcp-subscription-id"}, $body];
         $reply->(200, "OK", {}, "{}");
      }
      1
   },
);
$receiver->listen;
my ($url) = $receiver->url (0) =~ m{\A(http://[^/]+)};
my $delivery = { mode => "webhook", url => "$url/cb", secret => "whsec_" . MIME::Base64::encode_base64 ($key, "") };

sub rpc {
   my ($method, $args) = @_;
   wait_for (sub { $client->rpc ($method, $args, $_[0]) })
}

sub subscribe {
   my ($args, $ttl) = @_;
   my ($ok, $r) = rpc "events/subscribe", {
      name => "message", arguments => $args, delivery => $delivery,
      (defined $ttl ? (ttlMs => $ttl) : ()),
   };
   $ok or BAIL_OUT ("subscribe: $r->{message}");
   $r->{id}
}

sub online {
   my ($filter) = @_;
   grep $_->{filter} eq $filter && $_->{status} eq "online", @{(success "status", {})->{monitors}}
}

my @opts = ("--auto-allow", "*", "--event-filter", "home/+", "--event-filter", "rpc/response", "--allow-http");
start @opts;
my ($ok, $catalog) = wait_for (sub { $client->events ($_[0]) });
ok $ok, "native event catalog";
is_deeply [map $_->{name}, @$catalog], ["message"], "one parameterized event";
my $a = subscribe { filter => "home/+" };
my $b = subscribe { filter => "home/+", payload_equals => "trigger" };
my $c = subscribe { filter => "rpc/response" };
isnt $a, $b, "same filter with different arguments independent";
isnt $a, $c, "different filter independent";
is subscribe ({ filter => "home/+", policy => "immediate", durable => \0 }), $a, "normalized renewal stable";
is $verified, 3, "renewal does not repeat verification";
ok wait_until (sub { online ("home/+") && online ("rpc/response") }), "monitors online";
is scalar grep ($_->{filter} eq "home/+", values %peers), 1, "same filter shares MQTT connection";
is scalar @events, 0, "retained replay does not trigger native events";
($ok, $r) = rpc "events/subscribe", { name => "message", arguments => { filter => "#" }, delivery => $delivery };
ok !$ok, "filter outside authorized exact allowlist refused";
incoming "home/a", "other";
ok wait_until (sub { @events >= 1 }), "first live MQTT event delivered";
is $events[0][0], $a, "payload match excludes other subscription";
my $epoch = $events[0][1]{data}{events}[0]{source_epoch};
incoming "home/a", "trigger";
ok wait_until (sub { @events >= 3 }), "both matching subscriptions receive trigger";
is_deeply [sort map $_->[0], @events[1,2]], [sort ($a, $b)], "one delivery to each subscription";

for my $id (keys %peers) {
   next unless $peers{$id}{filter} eq "home/+";
   (delete $peers{$id})->{h}->destroy;
}
ok wait_until (sub {
   (online "home/+") && (grep $_->{filter} eq "home/+", values %peers)
}), "monitor reconnects and resubscribes";
incoming "home/b", "other";
ok wait_until (sub { @events >= 4 }), "delivery after reconnect";
isnt $events[-1][1]{data}{events}[0]{source_epoch}, $epoch, "source epoch changes after reconnect";
$client->close;
ok wait_until (sub { !keys %peers }), "connections closed at broker exit";

start @opts;
ok wait_until (sub { online ("home/+") && online ("rpc/response") }), "persisted subscriptions restore after restart";
$r = success "subscription-list", {};
is scalar @{$r->{subscriptions}}, 3, "three independent leases retained";
($ok, $r) = rpc "events/unsubscribe", {
   name => "message", arguments => { filter => "home/+" }, delivery => $delivery,
};
ok $ok, "native unsubscribe";
ok +(success "subscription-revoke", { id => $b })->{deleted}, "administrative revoke";
ok wait_until (sub { !grep $_->{filter} eq "home/+", @{(success "status", {})->{monitors}} }), "last subscription releases MQTT filter";
ok online ("rpc/response"), "other monitor remains active";
$client->close;

start "--auto-allow", "*", "--allow-http";
($ok, $catalog) = wait_for (sub { $client->events ($_[0]) });
ok $ok, "native message events advertised without flags";
is_deeply [map $_->{name}, @$catalog], ["message"], "default event catalog";
ok +(success "status", {})->{events}, "status reports native events available";
my $unrestricted = subscribe { filter => "unrestricted/#" };
ok wait_until (sub { online "unrestricted/#" }), "no event-filter restricts default subscriptions";
ok +(success "subscription-revoke", { id => $unrestricted })->{deleted}, "default event lease revoked";
$client->close;
$receiver->close;

done_testing;
