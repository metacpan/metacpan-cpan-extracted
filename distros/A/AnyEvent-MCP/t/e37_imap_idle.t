use common::sense;
use Test::More;
BEGIN {
   plan skip_all => "extended IMAP IDLE test (PERL_ANYEVENT_MCP_TESTS=1)"
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
   eval { require Mail::IMAPTalk; require IO::Socket::SSL; 1 }
      or plan skip_all => "requires Mail::IMAPTalk IO::Socket::SSL";
   eval { require AnyEvent::Fork; require AnyEvent::Fork::RPC; require Term::ReadKey; 1 }
      or plan skip_all => "requires AnyEvent::Fork AnyEvent::Fork::RPC Term::ReadKey";
}

use lib "lib";
use AnyEvent ();
use AnyEvent::Socket ();
use AnyEvent::Handle ();
use AnyEvent::Util ();
use AnyEvent::Fork ();
use AnyEvent::Fork::RPC ();
use AnyEvent::MCP ();
use AnyEvent::MCP::Config ();
use AnyEvent::MCP::Client::JSONL ();
use AnyEvent::MCP::Server::HTTP ();
use File::Temp ();
use File::Path ();
use Digest::SHA ();
use MIME::Base64 ();
use IO::Socket::SSL ();

my $dir = File::Temp::tempdir (CLEANUP => 1);
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
delete $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL};

sub wait_for {
   my ($start) = @_;

   my $cv = AE::cv;
   my $timeout = AE::timer 15, 0, sub { $cv->croak ("IMAP IDLE test timeout") };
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

   for (1..200) {
      return 1 if $predicate->();
      pause .05;
   }
   0
}

my ($crt, $key) = ("$dir/cert.pem", "$dir/key.pem");
{
   my $noise;
   my $cmd = AnyEvent::Util::run_cmd [
      "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
      "-subj", "/CN=127.0.0.1", "-addext", "subjectAltName=IP:127.0.0.1",
      "-keyout", $key, "-out", $crt
   ], "2>" => \$noise, close_all => 1;
   $cmd->recv == 0
      or plan skip_all => "Cannot generate local TLS test certificate";
}
local $ENV{SSL_CERT_FILE} = $crt;

my @events;
my $verified;
my $secret = "k" x 32;
my $receiver = AnyEvent::MCP::Server::HTTP->new (
   auth => "none",
   on_http_request => sub {
      my ($server, $req, $reply) = @_;
      my $body = eval { AnyEvent::MCP::decode_json $req->{body} };
      my $sig = "v1," . MIME::Base64::encode_base64 (
         Digest::SHA::hmac_sha256 ("$req->{'webhook-id'}.$req->{'webhook-timestamp'}.$req->{body}", $secret), ""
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
my ($base) = $receiver->url (0) =~ m{\A(http://[^/]+)};
my $delivery = {
   mode => "webhook", url => "$base/cb",
   secret => "whsec_" . MIME::Base64::encode_base64 ($secret, ""),
};

my $client;
sub rpc {
   my ($method, $args) = @_;
   wait_for (sub { $client->rpc ($method, $args, $_[0]) })
}

sub success {
   my ($tool, $args) = @_;
   my ($ok, $r) = wait_for (sub { $client->call ($tool, $args, $_[0]) });
   $ok && !$r->{isError} or BAIL_OUT ("$tool: " . ($r->{content}[0]{text} || $r->{message}));
   $r->{structuredContent}
}

sub subscribe {
   my ($args) = @_;
   my ($ok, $r) = rpc "events/subscribe", {
      name => "idle", arguments => $args, delivery => $delivery,
   };
   $ok or BAIL_OUT ("subscribe failed: " . ($r->{message} || "unknown"));
   $r->{id}
}

my $confdir = "$dir/config/anyevent-mcp";
File::Path::mkpath ($confdir);

my $unconfigured = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-imap", "--name", "unconfigured", "--stdio", "--ask", "none"],
);
my ($available, $unconfigured_catalog) = wait_for (sub { $unconfigured->events ($_[0]) });
ok $available && @$unconfigured_catalog == 1 && $unconfigured_catalog->[0]{name} eq "idle",
   "default IDLE event catalog available before account login";
$unconfigured->close;

for my $tls (0, 1) {
   my %peers;
   my ($port, $opens, $done) = (undef, 0, 0);
   my $listener = AnyEvent::Socket::tcp_server "127.0.0.1", 0, sub {
      my ($fh) = @_;
      if ($tls) {
         $fh = IO::Socket::SSL->start_SSL ($fh,
            SSL_server => 1, SSL_cert_file => $crt, SSL_key_file => $key)
            or die "TLS accept: " . IO::Socket::SSL::errstr () . "\n";
      }
      my $id = fileno $fh;
      ++$opens;
      my $close = sub {
         delete $peers{$id};
         $_[0]->destroy;
      };
      my $h = AnyEvent::Handle->new (
         fh => $fh, on_error => $close, on_eof => $close,
         on_read => sub {
            my ($h) = @_;
            while ($h->{rbuf} =~ s/\A([^\r\n]*\r\n)//) {
               my $line = $1;
               if ($line =~ /\ADONE\r\n\z/) {
                  ++$done;
                  my $tag = delete $peers{$id}{idle};
                  $h->push_write ("$tag OK IDLE finished\r\n");
                  next;
               }
               my ($tag, $cmd) = $line =~ /\A(\S+)\s+([A-Z]+)/i;
               $cmd = uc ($cmd || "");
               if ($cmd eq "CAPABILITY") {
                  $h->push_write ("* CAPABILITY IMAP4rev1 IDLE\r\n$tag OK CAPABILITY\r\n");
               } elsif ($cmd eq "LOGIN") {
                  $h->push_write ("$tag OK LOGIN\r\n");
               } elsif ($cmd eq "SELECT" || $cmd eq "EXAMINE") {
                  $h->push_write ("* FLAGS (\\Seen)\r\n* 1 EXISTS\r\n"
                     . "* OK [UIDVALIDITY 42] UIDs valid\r\n* OK [UIDNEXT 2] Next UID\r\n"
                     . "$tag OK [READ-ONLY] EXAMINE\r\n");
               } elsif ($cmd eq "IDLE") {
                  $peers{$id}{idle} = $tag;
                  $h->push_write ("+ idling\r\n");
               } elsif ($cmd eq "NOOP") {
                  $h->push_write ("$tag OK NOOP\r\n");
               } elsif ($cmd eq "LOGOUT") {
                  $h->push_write ("* BYE goodbye\r\n$tag OK LOGOUT\r\n");
               } else {
                  $h->push_write ("$tag BAD unknown $cmd\r\n");
               }
            }
         },
      );
      $peers{$id} = { h => $h };
      $h->push_write ("* OK test IMAP server ready\r\n");
   }, sub { $port = $_[2] };
   defined $port or BAIL_OUT ("IMAP fixture failed to bind");

   my %account = (
      server => "127.0.0.1", port => $port,
      user => "alice", tls => $tls ? "connect" : "none",
      "password-base64" => MIME::Base64::encode_base64 ("secret", ""),
   );
   AnyEvent::MCP::file_save "$confdir/imap-fixture.ini",
      AnyEvent::MCP::Config::serialize_ini [["account", \%account]];

   $client = AnyEvent::MCP::Client::JSONL->new (
      command => [$^X, "-Ilib", "bin/mcp-imap", "--name", "fixture", "--stdio",
                  "--event-mailbox", "INBOX", "--allow-http", "--ask", "none"],
   );
   my ($ok, $catalog) = wait_for (sub { $client->events ($_[0]) });
   ok $ok, ($tls ? "TLS" : "plain") . ": event catalog available";
   is_deeply [map $_->{name}, @$catalog], ["idle"], "one parameterized IMAP event";

   my $a = subscribe { mailbox => "INBOX" };
   my $b = subscribe { mailbox => "INBOX", policy => "debounce", interval => .2, refresh => 60 };
   isnt $a, $b, "distinct policies have independent subscriptions";
   is subscribe ({ mailbox => "INBOX", refresh => 180, policy => "immediate", durable => \0 }),
      $a, "explicit defaults renew the same subscription";
   my $online = wait_until (sub {
      grep $_->{mailbox} eq "INBOX" && $_->{status} eq "online",
         @{(success "idle-status", {})->{watchers}}
   });
   ok $online, "IDLE watcher connected";
   diag AnyEvent::MCP::encode_json (success "idle-status", {}) unless $online;
   is +(success "idle-status", {})->{watchers}[0]{refresh}, 60,
      "shortest subscriber refresh governs shared watcher";
   is scalar grep (defined $_->{idle}, values %peers), 1, "same mailbox has one live IDLE connection";
   my ($bad, $error) = rpc "events/subscribe", {
      name => "idle", arguments => { mailbox => "Archive" }, delivery => $delivery,
   };
   ok !$bad, "unauthorized mailbox rejected";
   ($bad, $error) = rpc "events/subscribe", {
      name => "idle", arguments => { mailbox => "INBOX", refresh => 5 }, delivery => $delivery,
   };
   ok !$bad, "refresh interval below 30 seconds rejected";

   for my $p (values %peers) {
      $p->{h}->push_write ("* 2 EXISTS\r\n") if defined $p->{idle};
   }
   ok wait_until (sub { @events >= 2 }), "live EXISTS delivered to both subscribers";
   my @delivered = splice @events;
   is_deeply [sort map $_->[0], @delivered], [sort ($a, $b)],
      "independent delivery to two subscribers";
   is $delivered[0][1]{data}{mailbox}, "INBOX", "webhook identifies mailbox";
   is $delivered[0][1]{data}{events}[0]{kind}, "exists", "webhook carries IMAP change kind";
   is $delivered[0][1]{data}{events}[0]{number}, 2, "webhook carries message count";
   my $epoch = $delivered[0][1]{data}{events}[0]{source_epoch};

   for my $id (keys %peers) {
      next unless defined $peers{$id}{idle};
      (delete $peers{$id})->{h}->destroy;
   }
   ok wait_until (sub {
      grep $_->{status} eq "offline" && $_->{error} =~ /IMAP Connection closed by other end/,
         @{(success "idle-status", {})->{watchers}}
   }), "disconnect diagnostic retained while watcher is offline";
   ok wait_until (sub {
      scalar grep (defined $_->{idle}, values %peers) == 1
      && scalar grep ($_->{status} eq "online", @{(success "idle-status", {})->{watchers}})
   }), "disconnected IDLE worker reconnects";
   for my $p (values %peers) {
      $p->{h}->push_write ("* 3 EXISTS\r\n") if defined $p->{idle};
   }
   ok wait_until (sub { @events >= 2 }), "event delivery resumes on new connection";
   isnt $events[0][1]{data}{events}[0]{source_epoch}, $epoch,
      "source epoch distinguishes a reconnect gap";
   @events = ();

   my $before = $done;
   my ($worker_pid, @backchannel);
   my $watcher = AnyEvent::Fork->new
      ->require ("AnyEvent::MCP::Worker::IMAP")
      ->AnyEvent::Fork::RPC::run ("AnyEvent::MCP::Worker::IMAP::idle_watch",
         serialiser => $AnyEvent::MCP::JSON_SERIALISER,
         on_event => sub { push @backchannel, [@_]; $worker_pid = $_[1] if $_[0] eq "pid" },
         on_error => sub { push @backchannel, ["error", @_]; },
      );
   my $watch_account = { %account, password => "secret" };
   $watcher->({ account => $watch_account, mailbox => "INBOX", refresh => 1 }, sub { });
   my $renewed = wait_until (sub { $done > $before });
   ok $renewed, "SIGALRM ends IDLE with DONE on same connection";
   diag AnyEvent::MCP::encode_json (\@backchannel) unless $renewed;
   my $after = $done;
   ok wait_until (sub { $done > $after }), "subsequent IDLE refresh works without reconnect";
   is scalar grep (defined $_->{idle}, values %peers), 2, "both watch processes still using original connections";
   kill "TERM", $worker_pid if $worker_pid;
   undef $watcher;

   ok +(success "subscription-revoke", { id => $a })->{deleted}, "first lease revoked";
   is scalar @{(success "idle-status", {})->{watchers}}, 1, "shared watcher retained";
   ok +(success "subscription-revoke", { id => $b })->{deleted}, "last lease revoked";
   ok wait_until (sub { !@{(success "idle-status", {})->{watchers}} }),
      "last subscription releases mailbox worker";
   $client->close;
   $client = AnyEvent::MCP::Client::JSONL->new (
      command => [$^X, "-Ilib", "bin/mcp-imap", "--name", "fixture", "--stdio",
                  "--allow-http", "--ask", "none"],
   );
   ($ok, $catalog) = wait_for (sub { $client->events ($_[0]) });
   ok $ok, "native IDLE available without event flags";
   my $unrestricted = subscribe { mailbox => "Archive" };
   ok wait_until (sub {
      grep $_->{mailbox} eq "Archive" && $_->{status} eq "online",
         @{(success "idle-status", {})->{watchers}}
   }), "any selectable mailbox accepted without allowlist";
   ok +(success "subscription-revoke", { id => $unrestricted })->{deleted},
      "default IDLE subscription revoked";
   $client->close;
   undef $client;
   undef $listener;
   for my $p (values %peers) {
      $p->{h}->destroy;
   }
   %peers = ();
}

$receiver->close;
done_testing;
