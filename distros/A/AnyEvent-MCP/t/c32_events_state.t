use common::sense;
use AnyEvent::MCP ();

use Test::More;
use Digest::SHA ();
use MIME::Base64 ();
use File::Temp ();
use IO::Socket::INET ();
use POSIX ();
use Time::HiRes ();

use AnyEvent ();
use AnyEvent::HTTP ();
use AnyEvent::MCP::Client::HTTP ();
use AnyEvent::MCP::Server::HTTP ();

my $dir = File::Temp::tempdir (CLEANUP => 1);
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
local $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL};
delete $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL};

my $state_file = "$dir/config/anyevent-mcp/events-persistent.json";
my $port_socket = IO::Socket::INET->new (LocalAddr => "127.0.0.1", LocalPort => 0, Listen => 1)
   or die "allocate port: $!";
my $port = $port_socket->sockport;
close $port_socket;

my ($pid, $client);
END {
   if ($pid) {
      kill TERM => $pid;
      waitpid $pid, 0;
   }
}

sub wait_for {
   my ($start) = @_;

   my $cv = AE::cv;
   my $timeout = AE::timer 15, 0, sub { $cv->croak ("Event test timeout") };
   $start->(sub { $cv->send ([@_]) });
   @{$cv->recv}
}

sub pause {
   my ($seconds) = @_;

   my $cv = AE::cv;
   my $timer = AE::timer $seconds, 0, $cv;
   $cv->recv;
}

sub start_source {
   $pid = fork;
   defined $pid or die "fork: $!";
   unless ($pid) {
      exec $^X, "-Ilib", "bin/mcp-events", "--name", "persistent",
         "--bind", "127.0.0.1:$port", "--allow-http", "--token", "subscriber";
      POSIX::_exit (127);
   }
   $client = AnyEvent::MCP::Client::HTTP->new (
      url => "http://127.0.0.1:$port/", bearer => "subscriber", timeout => 1, proxy => undef,
   );
   for (1..100) {
      my ($ok) = wait_for (sub { $client->connect ($_[0]) });
      return if $ok;
      pause 0.05;
   }
   BAIL_OUT ("Cannot start event source");
}

sub stop_source {
   $client->close;
   undef $client;
   kill KILL => $pid;
   waitpid $pid, 0;
   undef $pid;
}

sub state_text {
   open my $fh, "<:raw", $state_file or die "$state_file: $!";
   local $/;
   scalar <$fh>
}

sub saved_state {
   AnyEvent::MCP::decode_json (state_text ())
}

sub tool {
   my ($name, $args, $error) = @_;

   my ($ok, $result) = wait_for (sub { $client->call ($name, $args, $_[0]) });
   $ok or BAIL_OUT ("Tool transport error: $name: $result->{message}");
   if ($error) {
      ok $result->{isError}, "$name rejects invalid operation";
      return;
   }
   !$result->{isError} or BAIL_OUT ("$name failed: $result->{content}[0]{text}");
   $result->{structuredContent}
}

my $key = "x" x 32;
my (%received, %verified, %fail, %hold, %held);
my $receiver = AnyEvent::MCP::Server::HTTP->new (
   auth => "none",
   on_http_request => sub {
      my ($server, $req, $reply) = @_;
      my ($route) = $req->{uri} =~ m{\A/cb/([a-z]+)\z};
      my $body = eval { AnyEvent::MCP::decode_json $req->{body} };
      my $id = $req->{"webhook-id"};
      my $ts = $req->{"webhook-timestamp"};
      my $sig = "v1," . MIME::Base64::encode_base64 (
         Digest::SHA::hmac_sha256 ("$id.$ts.$req->{body}", $key), ""
      );
      unless (defined $route && ref $body eq "HASH" && $req->{"webhook-signature"} eq $sig
         && abs (time - $ts) <= 10 && length $req->{"x-mcp-subscription-id"}) {
         $reply->(400, "Invalid Signature", {}, "");
         return 1;
      }

      if ($body->{type} eq "verification") {
         ++$verified{$route};
         $reply->(200, "OK", {}, AnyEvent::MCP::encode_json ({ challenge => $body->{challenge} }));
      } else {
         push @{$received{$route}}, [$body, $id];
         if ($hold{$route}) {
            $held{$route} = $reply;
         } else {
            $fail{$route}
               ? $reply->(503, "Try Again", {}, "")
               : $reply->(200, "OK", {}, "{}");
         }
      }
      1
   },
);
$receiver->listen;

sub subscribe {
   my ($channel, $route, $ttl, $error) = @_;

   my ($ok, $result) = wait_for (sub {
      $client->rpc ("events/subscribe", {
         name => "signal",
         arguments => { channel => $channel },
         delivery => {
            mode   => "webhook",
            url    => (join "", $receiver->url (0) =~ m{\A(http://[^/]+)}, "/cb/$route"),
            secret => "whsec_" . MIME::Base64::encode_base64 ($key, ""),
         },
         (defined $ttl ? (ttlMs => $ttl) : ()),
      }, $_[0]);
   });
   if ($error) {
      ok !$ok, "subscribe rejects $channel";
      return;
   }
   $ok or BAIL_OUT ("Cannot subscribe to $channel: $result->{message}");
   $result->{id}
}

sub publish_body {
   my ($channel, $token, $body, $type) = @_;

   my (undef, $hdr) = wait_for (sub {
      my ($done) = @_;
      my $guard; $guard = AnyEvent::HTTP::http_request POST => "http://127.0.0.1:$port/emit/$channel",
         proxy => undef, persistent => 0, recurse => 0,
         headers => { authorization => "Bearer $token", "content-type" => $type // "application/json" },
         body => $body, sub {
            undef $guard;
            $done->(@_);
         };
   });
   $hdr->{Status}
}

sub publish {
   my ($channel, $token, $value) = @_;

   publish_body $channel, $token, (AnyEvent::MCP::encode_json ({ value => $value }))
}

sub wait_count {
   my ($route, $count, $timeout) = @_;

   my $until = Time::HiRes::time + ($timeout // 8);
   while (@{$received{$route} ||= []} < $count && Time::HiRes::time < $until) {
      pause 0.02;
   }
   @{$received{$route}} >= $count or BAIL_OUT ("Missing event $route/$count");
   $received{$route}[$count - 1]
}

sub values_of {
   [map $_->{value}, @{$_[0][0]{data}{events}}]
}

start_source;
is_deeply tool ("channel-list", {})->{channels}, [], "new instance starts empty";
subscribe "missing", "missing", undef, 1;
tool "channel-create", { channel => "bad/name" }, 1;
tool "channel-create", { channel => "missinginterval", policy => "throttle" }, 1;
tool "channel-create", { channel => "invalidinterval", interval => 2 }, 1;
tool "channel-create", { channel => "badbool", durable => "yes" }, 1;

my $throttle = tool "channel-create", {
   channel => "throttle", policy => "throttle", interval => 1.5, durable => \1,
};
is $throttle->{interval}, 1.5, "fractional seconds supported";
my $cred = tool "producer-create", { channel => "throttle", label => "first" };
my $second = tool "producer-create", { channel => "throttle", label => "second" };
isnt $cred->{token}, $second->{token}, "independent tokens";
like $cred->{url}, qr{/emit/throttle\z}, "producer URL identifies channel";
like $cred->{curl}, qr/^curl --fail .*Authorization: Bearer \Q$cred->{token}\E/, "complete curl example detects HTTP failures";
unlike state_text (), qr/\Q$cred->{token}\E/, "plaintext producer token not persisted";
is +(stat $state_file)[2] & 0777, 0600, "private state file";
my $listing = tool "channel-list", { channel => "throttle" };
is scalar @{$listing->{channels}[0]{producers}}, 2, "both producer IDs listed";
unlike AnyEvent::MCP::encode_json ($listing), qr/\Q$cred->{token}\E/, "listing does not reveal token";

is publish ("throttle", $cred->{token}, 0), 409, "durable channel with no subscriber rejects";
my $sub = subscribe "throttle", "throttle";
is publish ("throttle", $cred->{token}, 0), 202, "leading event accepted";
my $first = wait_count "throttle", 1;
is_deeply values_of ($first), [0], "leading event delivered alone";
is $first->[0]{data}{seq}, 0, "rejected input consumes no sequence number";
like $first->[0]{data}{epoch}, qr/^[0-9a-f]{32}$/, "epoch identifies sequence";

pause 0.3;
is publish ("throttle", $second->{token}, 3), 202, "first suppressed event";
my $ch = saved_state ()->{channels}{throttle};
cmp_ok abs ($ch->{due} - $ch->{last} - 1.5), "<", 0.001, "leading window anchored at immediate event";
my $due = $ch->{due};
is publish ("throttle", $cred->{token}, 10), 202, "second suppressed event";
is saved_state ()->{channels}{throttle}{due}, $due, "throttle does not extend deadline";
my $trailing = wait_count "throttle", 2;
is_deeply values_of ($trailing), [3, 10], "ordered coalesced trailing batch";
is $trailing->[0]{data}{seq}, 1, "batch starts with next input sequence";
is $trailing->[0]{data}{epoch}, $first->[0]{data}{epoch}, "same epoch";
pause 0.2;
my $before = Time::HiRes::time;
is publish ("throttle", $cred->{token}, 16), 202, "next suppressed event";
$ch = saved_state ()->{channels}{throttle};
cmp_ok $ch->{due}, ">=", $before + 1.5, "next collection starts on new arrival, not prior batch";
cmp_ok $ch->{due}, "<=", Time::HiRes::time + 1.5, "new collection has one full interval";
my $later = wait_count "throttle", 3;
is_deeply values_of ($later), [16], "second collection delivered";
is $later->[0]{data}{seq}, 3, "sequence advances by number of input objects";

tool "producer-revoke", { channel => "throttle", id => $second->{id} };
is publish ("throttle", $second->{token}, 99), 401, "revoked token rejected";
is publish_body ("throttle", $cred->{token}, "[]"), 400, "nonobject rejected";
is publish_body ("throttle", $cred->{token}, "{}", "text/plain"), 415, "non-JSON media type rejected";
is publish_body ("throttle", $cred->{token}, " " x (240 * 1024 + 1)), 413, "large body rejected";

# A durable pending batch survives a killed source. A volatile one does not.
my %token;
my %id;
for my $name (qw(durable volatile)) {
   tool "channel-create", {
      channel => $name, policy => "debounce", interval => 1.5,
      durable => $name eq "durable" ? \1 : \0,
   };
   $token{$name} = (tool "producer-create", { channel => $name })->{token};
   $id{$name} = subscribe $name, $name;
}
is publish ("volatile", $token{volatile}, 6), 202, "volatile input before restart";
my $volatile_first = wait_count "volatile", 1;
is $volatile_first->[0]{data}{seq}, 0, "volatile sequence starts at zero";

is publish ("durable", $token{durable}, 1), 202, "durable pending accepted";
my $first_due = saved_state ()->{channels}{durable}{due};
pause 0.15;
is publish ("durable", $token{durable}, 2), 202, "second durable input";
cmp_ok saved_state ()->{channels}{durable}{due}, ">", $first_due, "debounce extends deadline";
is publish ("volatile", $token{volatile}, 7), 202, "volatile pending accepted";
ok !exists saved_state ()->{channels}{volatile}{pending}, "volatile work absent from disk";
ok !exists saved_state ()->{channels}{volatile}{epoch}, "volatile sequence absent from disk";
my $durable_epoch = saved_state ()->{channels}{durable}{epoch};
tool "channel-update", { channel => "durable", policy => "immediate" }, 1;
tool "channel-update", { channel => "durable", description => "still pending" };

stop_source;
start_source;
for my $name (qw(durable volatile)) {
   is subscribe ($name, $name), $id{$name}, "$name subscription ID survives restart";
   is $verified{$name}, 1, "$name unchanged renewal needs no challenge";
}
my $durable_first = wait_count "durable", 1;
is_deeply values_of ($durable_first), [1, 2], "durable pending delivered after restart";
is $durable_first->[0]{data}{epoch}, $durable_epoch, "durable epoch survives restart";
is $durable_first->[0]{data}{seq}, 0, "durable pending sequence survives restart";
pause 0.2;
is scalar @{$received{volatile}}, 1, "volatile pending lost on restart";
is publish ("volatile", $token{volatile}, 8), 202, "volatile credential and subscription survive";
my $volatile_after = wait_count "volatile", 2;
is_deeply values_of ($volatile_after), [8], "volatile source usable after restart";
is $volatile_after->[0]{data}{seq}, 0, "volatile sequence resets on restart";
isnt $volatile_after->[0]{data}{epoch}, $volatile_first->[0]{data}{epoch}, "volatile restart changes epoch";

# Durable delivery acknowledgments are independent per recipient. Retry the
# failed one after killing the source, with identical signed IDs and payload.
tool "channel-create", { channel => "retry", durable => \1 };
my $retry_token = (tool "producer-create", { channel => "retry" })->{token};
my $retry_id = subscribe "retry", "retry";
my $healthy_id = subscribe "retry", "healthy";
$fail{retry} = 1;
is publish ("retry", $retry_token, 1), 202, "first retry input";
my $failed = wait_count "retry", 1;
wait_count "healthy", 1;
is publish ("retry", $retry_token, 2), 202, "second input while retry pending";
wait_count "healthy", 2;
pause 0.1;
my $subs = (tool "subscription-list", { channel => "retry" })->{subscriptions};
my %queued = map { $_->{id} => $_->{queued} } @$subs;
is $queued{$healthy_id}, 0, "healthy subscriber acknowledged independently";
is $queued{$retry_id}, 2, "failed subscriber has both batches queued";
is scalar @{$received{retry}}, 1, "failed subscriber is FIFO";
stop_source;
delete $fail{retry};
start_source;
my $retried = wait_count "retry", 2;
is_deeply $retried, $failed, "retry preserves message ID, event ID and payload across restart";
is_deeply values_of (wait_count "retry", 3), [2], "later batch follows successful retry";
is scalar @{$received{healthy}}, 2, "acknowledged deliveries not repeated";
is publish ("retry", $retry_token, 3), 202, "new input after restart";
my $retry_after = wait_count "retry", 4;
is $retry_after->[0]{data}{seq}, 2, "durable sequence continues after restart";
is $retry_after->[0]{data}{epoch}, $failed->[0]{data}{epoch}, "durable sequence retains epoch";

tool "subscription-revoke", { id => $retry_id };
is scalar @{(tool "subscription-list", { channel => "retry" })->{subscriptions}}, 1, "administrative revocation removes one subscription";
is subscribe ("retry", "retry"), $retry_id, "later valid subscribe can recreate revoked subscription";
is $verified{retry}, 2, "revoked subscription re-verifies";

# Overflow keeps the newest input without ending the debounce collection.
tool "channel-create", { channel => "full", policy => "debounce", interval => 1.5, durable => \1 };
my $full_token = (tool "producer-create", { channel => "full" })->{token};
my $full_id = subscribe "full", "full";
my $large = "x" x (130 * 1024);
is publish ("full", $full_token, $large), 202, "large object accepted";
is publish ("full", $full_token, "y" . $large), 202, "batch byte overflow accepts new input";
my $full = tool ("channel-list", { channel => "full" })->{channels}[0];
is $full->{pending}, 1, "oldest object discarded from collection";
is $full->{dropped}, 1, "collection drop counted";
is scalar @{$received{full} ||= []}, 0, "overflow did not form an early batch";
my $full_batch = wait_count "full", 1;
is $full_batch->[0]{data}{seq}, 1, "sequence reveals missing input";
ok values_of ($full_batch)->[0] eq "y" . $large, "newest object retained";
my $full_epoch = $full_batch->[0]{data}{epoch};
tool "channel-delete", { channel => "full" };
is publish ("full", $full_token, 1), 401, "deletion revokes producer";
ok !exists saved_state ()->{subscriptions}{$full_id}, "deletion removes subscription persistently";
tool "channel-create", { channel => "full" };
my $new_full_token = (tool "producer-create", { channel => "full" })->{token};
subscribe "full", "full";
is publish ("full", $new_full_token, 42), 202, "recreated channel accepts input";
my $new_full_batch = wait_count "full", 2;
is $new_full_batch->[0]{data}{seq}, 0, "recreated channel resets sequence";
isnt $new_full_batch->[0]{data}{epoch}, $full_epoch, "recreated channel has new epoch";
tool "channel-delete", { channel => "full" };

tool "channel-create", { channel => "count", policy => "debounce", interval => 1.5 };
my $count_token = (tool "producer-create", { channel => "count" })->{token};
subscribe "count", "count";
my @status = map publish ("count", $count_token, $_), 0..256;
is_deeply \@status, [(202) x 257], "count overflow accepts new input";
my $count_batch = wait_count "count", 1;
is $count_batch->[0]{data}{seq}, 1, "count overflow drops first input";
is_deeply values_of ($count_batch), [1..256], "collection contains newest 256 objects";
tool "channel-delete", { channel => "count" };

# A stalled delivery must not block a healthy subscriber or another channel.
# Overflow may detach an in-flight batch but may not retry it after failure.
tool "channel-create", { channel => "overflow", durable => \1 };
my $overflow_token = (tool "producer-create", { channel => "overflow" })->{token};
my $stalled_id = subscribe "overflow", "stalled";
my $fast_id = subscribe "overflow", "fast";
$hold{stalled} = 1;
my $big = "z" x (200 * 1024);
for my $n (0..2) {
   is publish ("overflow", $overflow_token, "$n$big"), 202, "large immediate object $n accepted";
   wait_count "fast", $n + 1;
   wait_count "stalled", 1;
   pause 0.05;
}
is_deeply [map $_->[0]{data}{seq}, @{$received{fast}}], [0..2], "healthy subscriber receives all input";
is scalar @{$received{stalled}}, 1, "one outstanding request despite overflow";
my $overflow = tool ("channel-list", { channel => "overflow" })->{channels}[0];
is $overflow->{queued}, 2, "channel byte limit drops oldest formed batch";
is $overflow->{dropped}, 1, "batch drop counted once";
is $overflow->{subscriptions}, 2, "overflow does not revoke subscriptions";
is publish ("retry", $retry_token, 4), 202, "other channel accepts input while stalled";
wait_count "healthy", 4;
delete $hold{stalled};
(delete $held{stalled})->(503, "Try Again", {}, "");
wait_count "stalled", 3;
is_deeply [map $_->[0]{data}{seq}, @{$received{stalled}}], [0..2], "discarded in-flight batch not retried";
pause 0.1;
my $overflow_subs = tool ("subscription-list", { channel => "overflow" })->{subscriptions};
is_deeply { map { $_->{id} => $_->{queued} } @$overflow_subs },
   { $stalled_id => 0, $fast_id => 0 }, "both subscriptions remain usable";
is saved_state ()->{channels}{overflow}{dropped}, 1, "durable overflow count saved";

# Simulate pre-sequence persistent state with a formed but unacknowledged
# notification. Its payload and IDs must survive migration unchanged.
tool "channel-create", { channel => "legacy", durable => \1 };
my $legacy_token = (tool "producer-create", { channel => "legacy" })->{token};
my $legacy_id = subscribe "legacy", "legacy";
$hold{legacy} = 1;
is publish ("legacy", $legacy_token, 42), 202, "legacy input accepted";
wait_count "legacy", 1;
stop_source;
delete $held{legacy};
delete $hold{legacy};

my $legacy_state = saved_state;
my $legacy_ch = $legacy_state->{channels}{legacy};
delete @$legacy_ch{qw(epoch next_seq dropped)};
my $legacy_batch = $legacy_ch->{batches}[0];
delete @{$legacy_batch->{event}{data}}{qw(epoch seq)};
my $legacy_expected = [$legacy_batch->{event}, $legacy_batch->{targets}{$legacy_id}{message_id}];
AnyEvent::MCP::file_replace $state_file, AnyEvent::MCP::encode_json ($legacy_state);
start_source;
is_deeply +(wait_count "legacy", 2), $legacy_expected, "pre-sequence notification retried unchanged";
is publish ("legacy", $legacy_token, 43), 202, "new input accepted after migration";
my $legacy_new = wait_count "legacy", 3;
is $legacy_new->[0]{data}{seq}, 0, "new sequence starts after old formed batches";
like $legacy_new->[0]{data}{epoch}, qr/^[0-9a-f]{32}$/, "migrated channel has epoch";

tool "channel-create", { channel => "expiry", durable => \1 };
my $expiry_token = (tool "producer-create", { channel => "expiry" })->{token};
my $expiry_id = subscribe "expiry", "expiry", 1000;
pause 1.2;
is_deeply tool ("subscription-list", { channel => "expiry" })->{subscriptions}, [], "expired subscription not listed";
ok !exists saved_state ()->{subscriptions}{$expiry_id}, "expired subscription removed from disk";
is publish ("expiry", $expiry_token, 1), 409, "no acceptance after expiry";

# A second process of the same instance must fail before binding.
my $duplicate = fork;
defined $duplicate or die "fork: $!";
unless ($duplicate) {
   open STDERR, ">", "$dir/duplicate.stderr" or die $!;
   exec $^X, "-Ilib", "bin/mcp-events", "--name", "persistent",
      "--bind", "127.0.0.1:0", "--producer-origin", "http://127.0.0.1", "--allow-http";
   POSIX::_exit (127);
}
my $cv = AE::cv;
my $child = AE::child $duplicate, sub { $cv->send ($_[1]) };
my $timeout = AE::timer 3, 0, sub { kill KILL => $duplicate };
my $status = $cv->recv;
ok +($status >> 8) != 0, "duplicate instance refused";
my $stderr = do {
   open my $fh, "<", "$dir/duplicate.stderr" or die $!;
   local $/;
   <$fh>
};
like $stderr, qr/\A\Q$state_file\E\.lock: already running or cannot lock: [^\n]+\n\z/,
   "duplicate instance reports lock contention";

stop_source;
$receiver->close;
done_testing;
