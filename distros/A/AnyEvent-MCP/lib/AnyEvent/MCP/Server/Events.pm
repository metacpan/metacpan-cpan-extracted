package AnyEvent::MCP::Server::Events;

# Shared event-source engine. Like Server::Simple's default toolset, one
# instance per server process. Frontends own input and authorization.

use common::sense;
use Exporter 'import';
use Digest::SHA ();
use MIME::Base64 ();
use File::Basename ();
use File::Path ();
use Fcntl ();
use POSIX ();
use Time::HiRes ();

use AnyEvent ();
use AnyEvent::HTTP ();
use AnyEvent::MCP ();
use AnyEvent::MCP::Server::Simple;

our @EXPORT_OK = qw(
   $json $channels $subscriptions %verification
   events_init events_changed random_id timestamp channel_valid equal_secret
   save_state load_state live_subscriptions drop_subscription kick
   event_subscription accept_event
);

our $json = AnyEvent::MCP::json->utf8->canonical;
our ($channels, $subscriptions);
our %verification;
my %sending;
my ($state, $lock, $timer, $state_file, $allow_http, $event_name, $on_change);

sub events_init {
   ($state_file, $allow_http, $event_name, $on_change) = @_;
}

sub events_changed {
   $on_change->() if $on_change;
}

sub random_id {
   $_[0] . unpack "H*", AnyEvent::MCP::random_bytes (16)
}

sub timestamp {
   POSIX::strftime "%Y-%m-%dT%H:%M:%SZ", gmtime $_[0]
}

sub channel_valid {
   defined $_[0] && !ref $_[0] && $_[0] =~ /\A[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}\z/
}

sub equal_secret {
   my ($a, $b) = @_;

   defined $b && !ref $b && length $a == length $b && utf8::downgrade ($b, 1)
      && !(unpack "%32C*", $a ^ $b)
}

sub save_state {
   my %disk = %$channels;

   for my $name (keys %disk) {
      next if $disk{$name}{durable};
      $disk{$name} = { %{$disk{$name}} };
      delete @{$disk{$name}}{qw(pending batches due last leading epoch next_seq dropped)};
   }

   unless (eval {
      AnyEvent::MCP::file_replace $state_file, $json->encode ({ %$state, channels => \%disk });
      1
   }) {
      AE::log error => "Cannot save event state: $@";
      exit 1;
   }
}

sub trim_queue;

sub load_state {
   File::Path::mkpath (File::Basename::dirname ($state_file), 0, 0700);
   sysopen $lock, "$state_file.lock", Fcntl::O_CREAT () | Fcntl::O_RDWR (), 0600
      or die "$state_file.lock: $!\n";
   flock $lock, Fcntl::LOCK_EX () | Fcntl::LOCK_NB ()
      or die "$state_file.lock: already running or cannot lock: $!\n";

   if (-e $state_file) {
      open my $fh, "<:raw", $state_file or die "$state_file: $!\n";
      my @stat = stat $fh;
      -f _ && $stat[4] == $> && !($stat[2] & 0077)
         or die "$state_file: state file must be private and owned by the current user\n";
      local $/;
      $state = eval { $json->decode (scalar <$fh>) };
      ref $state eq "HASH" && $state->{version} == 1
         && $state->{namespace} =~ /\A[0-9a-f]{32}\z/
         && ref $state->{channels} eq "HASH" && ref $state->{subscriptions} eq "HASH"
         or die "$state_file: invalid or unsupported event state\n";
   } else {
      $state = { version => 1, namespace => (random_id ""), channels => {}, subscriptions => {} };
   }

   ($channels, $subscriptions) = @$state{qw(channels subscriptions)};
   for my $name (keys %$channels) {
      my $ch = $channels->{$name};
      channel_valid ($name) && ref $ch eq "HASH" && ref $ch->{producers} eq "HASH"
         && $ch->{policy} =~ /\A(?:immediate|throttle|debounce)\z/
         or die "$state_file: invalid channel definition\n";
      $ch->{pending} ||= [];
      $ch->{batches} ||= [];
      ref $ch->{pending} eq "ARRAY" && ref $ch->{batches} eq "ARRAY"
         or die "$state_file: invalid channel queue\n";

      # start a new sequence for volatile channels and pre-sequence state;
      # never alter already formed (possibly already delivered) payloads.
      unless ($ch->{durable} && defined $ch->{epoch}) {
         $ch->{epoch} = random_id "";
         $ch->{next_seq} = scalar @{$ch->{pending}};
         $ch->{dropped} = 0;
      }
      trim_queue $name, $ch;
   }
   save_state;
}

sub post_webhook {
   my ($sub, $id, $body, $done) = @_;

   my $ts = time;
   my $sig = MIME::Base64::encode_base64 (Digest::SHA::hmac_sha256 ("$id.$ts.$body", (MIME::Base64::decode_base64 $sub->{key})), "");
   my $response = "";

   AnyEvent::HTTP::http_request POST => $sub->{url},
      headers => {
         "content-type"          => "application/json",
         "webhook-id"            => $id,
         "webhook-timestamp"     => "$ts",
         "webhook-signature"     => "v1,$sig",
         "x-mcp-subscription-id" => $sub->{id},
      },
      body       => $body,
      tls_ctx    => "high",
      proxy      => undef,
      recurse    => 0,
      persistent => 0,
      timeout    => 10,
      on_body    => sub {
         return 0 if length ($response) + length ($_[0]) > 4096;
         $response .= $_[0];
         1
      },
      sub { $done->($response, $_[1]) }
}

sub live_subscriptions {
   my ($name) = @_;

   grep $_->{channel} eq $name && $_->{expires} > time, values %$subscriptions
}

sub prune_batches {
   my ($ch) = @_;

   @{$ch->{batches}} = grep keys %{$_->{targets}}, @{$ch->{batches}};
}

sub drop_subscription {
   my ($id) = @_;

   if (my $pending = delete $verification{$id}) {
      $pending->{cancel}->(1);
   }
   delete $sending{$id};
   if (my $sub = delete $subscriptions->{$id}) {
      my $ch = $channels->{$sub->{channel}};
      delete $_->{targets}{$id} for @{$ch->{batches}};
      prune_batches $ch;
      unless (live_subscriptions $sub->{channel}) {
         $ch->{pending} = [];
         delete @{$ch}{qw(due last leading)};
      }
      if ($ch->{automatic} && !grep $_->{channel} eq $sub->{channel}, values %$subscriptions) {
         delete $channels->{$sub->{channel}};
      }
      return 1;
   }
   0
}

sub trim_queue {
   my ($name, $ch) = @_;

   # the current collection must fit in one notification. count the
   # encoded array bytes, including commas and brackets.
   my $pending = $ch->{pending};
   my $bytes = length $json->encode ($pending);
   my $dropped = 0;
   while (@$pending > 256 || $bytes > 240 * 1024) {
      $bytes -= length ($json->encode (shift @$pending)) + (@$pending ? 1 : 0);
      ++$dropped;
   }

   # bound each channel independently; do not make a slow subscriber
   # on one channel interfere with another. sizes need not be persisted.
   $bytes = 0 unless @$pending;
   my $count = @$pending;
   my @sizes;
   for my $batch (@{$ch->{batches}}) {
      my $events = $batch->{event}{data}{events};
      $count += @$events;
      push @sizes, length $json->encode ($events);
      $bytes += $sizes[-1];
   }

   while ($count > 256 || $bytes > 512 * 1024) {
      my $batch = shift @{$ch->{batches}};
      my $n = @{$batch->{event}{data}{events}};
      $count -= $n;
      $bytes -= shift @sizes;
      $dropped += $n;
      # an outstanding request can finish, but no longer owns delivery work.
      %{$batch->{targets}} = ();
   }

   if ($dropped) {
      $ch->{dropped} += $dropped;
      mcp_log "Queue overflow channel=$name: discarded $dropped events";
   }
}

sub form_batch {
   my ($name, $ch, $now, $leading) = @_;

   my $events = $ch->{pending};
   $ch->{pending} = [];
   delete $ch->{due};
   return unless @$events;

   my @subs = live_subscriptions $name;
   mcp_log "Emit channel=$name: " . @$events . " events, " . @subs . " subscriptions";
   return unless @subs;

   my $id = random_id "evt_";
   push @{$ch->{batches}}, {
      event => {
         eventId   => $id,
         name      => $event_name,
         timestamp => (timestamp $now),
         data      => {
            ($ch->{automatic} ? %{$ch->{event_fields} || { filter => $ch->{filter} }} : (channel => $name)),
            epoch   => $ch->{epoch},
            seq     => $ch->{next_seq} - @$events,
            events  => $events,
         },
         cursor    => undef,
      },
      targets => {
         map {
            $_->{id} => {
               message_id => $_->{profile} eq "openai" ? $id : (random_id "msg_"),
               next       => $now,
               attempts   => 0,
            }
         } @subs
      },
   };
   $ch->{last} = $now;
   $ch->{leading} = $leading ? 1 : 0;
}

sub pump;

sub kick {
   $timer = AE::timer 0, 0, \&pump;
}

sub send_delivery {
   my ($ch, $batch, $sub, $target) = @_;

   my $id = $sub->{id};
   $sending{$id} = post_webhook $sub, $target->{message_id}, $json->encode ($batch->{event}), sub {
      my (undef, $hdr) = @_;

      delete $sending{$id};
      mcp_log "Event delivery channel=$sub->{channel}: HTTP $hdr->{Status}";
      unless (exists $batch->{targets}{$id}) {
         kick;
         return;
      }

      if ($hdr->{Status} >= 200 && $hdr->{Status} < 300) {
         delete $batch->{targets}{$id};
         prune_batches $ch;
      } else {
         my $delay = 2 ** (++$target->{attempts} < 9 ? $target->{attempts} : 9);
         $target->{next} = Time::HiRes::time + ($delay < 300 ? $delay : 300);
      }
      save_state if $ch->{durable};
      kick;
   };
}

# expire subscriptions and form due batches before choosing any new deliveries.
sub advance {
   my ($now) = @_;

   my $dirty;
   my $changed;
   for my $id (keys %$subscriptions) {
      next if $subscriptions->{$id}{expires} > $now;
      drop_subscription $id;
      $dirty = $changed = 1;
   }

   for my $name (keys %$channels) {
      my $ch = $channels->{$name};
      next unless defined $ch->{due} && $ch->{due} <= $now;
      form_batch $name, $ch, $now;
      $dirty ||= $ch->{durable};
   }

   save_state if $dirty;
   events_changed if $changed;
}

sub pump {
   undef $timer;
   my $now = Time::HiRes::time;
   advance $now;

   my @deadlines = map $_->{expires}, values %$subscriptions;
   for my $ch (values %$channels) {
      push @deadlines, $ch->{due} if defined $ch->{due};
      my %seen;
      for my $batch (@{$ch->{batches}}) {
         for my $id (keys %{$batch->{targets}}) {
            next if $seen{$id}++ || exists $sending{$id};
            my $target = $batch->{targets}{$id};
            if ($target->{next} <= $now) {
               send_delivery $ch, $batch, $subscriptions->{$id}, $target;
            } else {
               push @deadlines, $target->{next};
            }
         }
      }
   }

   if (@deadlines) {
      my ($next) = sort { $a <=> $b } @deadlines;
      $timer = AE::timer +($next > $now ? $next - $now : 0), 0, \&pump;
   }
}

sub subscription_reply {
   my ($req, $sub) = @_;

   $req->reply ({
      id            => $sub->{id},
      refreshBefore => (timestamp $sub->{expires}),
      cursor        => undef,
      truncated     => \0,
   });
}

sub event_subscription {
   my ($req, $args, $name, $new_channel) = @_;

   unless (defined $name) {
      keys %$args == 1 && channel_valid ($args->{channel})
         or return $req->rpc_error (-32602, "Expected channel");
      $name = $args->{channel};
   }

   my $delivery = $req->{params}{delivery};
   ref $delivery eq "HASH" && $delivery->{mode} eq "webhook"
      or return $req->rpc_error (-32602, "Expected webhook delivery");

   my $url = $delivery->{url};
   defined $url && !ref $url && length $url <= 2048 && $url !~ /[\x00-\x20\x7f#]/
      && ($url =~ m{\Ahttps://(?:[a-z0-9.-]+|\[[0-9a-f:.]+\])(?::[0-9]+)?(?:/[^#]*)?\z}i
          || $allow_http && $url =~ m{\Ahttp://(?:127[.]0[.]0[.]1|\[::1\])(?::[0-9]+)?(?:/[^#]*)?\z})
      or return $req->rpc_error (-32602, "Invalid callback URL");

   advance (Time::HiRes::time);
   my $mode = $req->event_profile;
   my $id = "sub_" . Digest::SHA::sha256_hex ($json->encode ([$state->{namespace}, $req->{user}, $url, $req->{event}, $args]));
   mcp_log "$req->{method} channel=$name";

   if ($req->{method} eq "events/unsubscribe") {
      my $old = exists $verification{$id} || exists $subscriptions->{$id};
      save_state if drop_subscription $id;
      events_changed;
      kick;
      return $req->rpc_error (-32023, "Subscription not found", { kind => "subscription" })
         if !$old && $mode eq "beta";
      return $req->reply ({});
   }

   exists $channels->{$name} || $new_channel
      or return $req->rpc_error (-32602, "Unknown channel");
   my $secret = $delivery->{secret};
   defined $secret && !ref $secret && $secret =~ /\Awhsec_([A-Za-z0-9+\/]+={0,2})\z/
      or return $req->rpc_error (-32602, "Invalid signing secret");
   my $encoded = $1;
   my $key = MIME::Base64::decode_base64 $encoded;
   length $key >= 24 && length $key <= 64 && MIME::Base64::encode_base64 ($key, "") eq $encoded
      or return $req->rpc_error (-32602, "Invalid signing secret");

   my $ttl = $req->{params}{ttlMs};
   !defined $ttl || !ref $ttl && $ttl =~ /\A[0-9]+\z/ && $ttl > 0
      or return $req->rpc_error (-32602, "Invalid ttlMs");
   $ttl = 86400000 if !defined $ttl || $ttl > 86400000;

   exists $verification{$id}
      and return $req->rpc_error (-32603, "Callback verification in progress");
   my $old = $subscriptions->{$id};
   # count distinct subscriptions and pending initial verifications
   my $count = keys %$subscriptions;
   $count += grep !exists $subscriptions->{$_}, keys %verification;
   !$old && $count >= 64
      and return $req->rpc_error (-32603, "Too many subscriptions");

   my $sub = {
      id      => $id,
      channel => $name,
      url     => $url,
      key     => $encoded,
      profile => $mode,
      expires => time + int (($ttl + 999) / 1000),
   };

   if ($old && equal_secret ($old->{key}, $encoded)) {
      $subscriptions->{$id} = $sub;
      save_state;
      events_changed;
      kick;
      return subscription_reply $req, $sub;
   }

   my $challenge = random_id "challenge_";
   my $guard;
   $verification{$id} = {
      channel => $sub->{channel},
      cancel => sub {
         undef $guard;
         $req->rpc_error (-32603, "Subscription cancelled") if $_[0] && !$req->{finished};
      },
   };
   $req->{on_cancel} = sub {
      undef $guard;
      delete $verification{$id};
   };
   $guard = post_webhook $sub, (random_id "msg_verification_"),
      AnyEvent::MCP::encode_json ({ type => "verification", challenge => $challenge }), sub {
         my ($body, $hdr) = @_;

         undef $guard;
         delete $verification{$id} or return;
         return if $req->{finished};
         my $echo = eval { AnyEvent::MCP::decode_json $body };
         unless ($hdr->{Status} >= 200 && $hdr->{Status} < 300
              && ref $echo eq "HASH" && equal_secret ($challenge, $echo->{challenge})) {
            mcp_log "Callback verification failed channel=$sub->{channel}: HTTP $hdr->{Status}";
            return $req->rpc_error ($mode eq "beta" ? -32027 : -32015,
               "Callback verification failed", { reason => "challenge_failed" });
         }

         $sub->{expires} = time + int (($ttl + 999) / 1000);
         $channels->{$name} ||= $new_channel;
         $subscriptions->{$id} = $sub;
         save_state;
         events_changed;
         kick;
         mcp_log "Subscription active channel=$sub->{channel} expires=" . timestamp ($sub->{expires});
         subscription_reply $req, $sub;
      };
}

sub accept_event {
   my ($name, $data) = @_;

   my $now = Time::HiRes::time;
   advance $now;
   kick;
   return unless live_subscriptions $name;
   my $ch = $channels->{$name};

   ++$ch->{next_seq};
   push @{$ch->{pending}}, $data;
   trim_queue $name, $ch;
   if ($ch->{policy} eq "debounce") {
      $ch->{due} = $now + $ch->{interval};
   } elsif ($ch->{policy} eq "immediate" || !defined $ch->{due} && (!defined $ch->{last} || $now >= $ch->{last} + $ch->{interval})) {
      form_batch $name, $ch, $now, 1;
   } else {
      $ch->{due} //= ($ch->{leading} ? $ch->{last} : $now) + $ch->{interval};
   }

   save_state if $ch->{durable};
   1
}

1;
