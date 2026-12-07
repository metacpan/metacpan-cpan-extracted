use common::sense;
use Test::More;
BEGIN {
   plan skip_all => "extended FRITZ tests (PERL_ANYEVENT_MCP_TESTS=1)"
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
   eval { require XML::LibXML; require URI; 1 } or plan skip_all => "XML::LibXML and URI needed";
}

use Digest::MD5 ();
use Digest::SHA ();
use Encode ();
use MIME::Base64 ();
use File::Temp ();
use URI ();

use AnyEvent ();
use AnyEvent::Socket ();
use AnyEvent::Handle ();
use AnyEvent::Util ();
use AnyEvent::MCP ();
use AnyEvent::MCP::Fritz ();
use AnyEvent::MCP::Client::JSONL ();
use AnyEvent::MCP::Server::HTTP ();

# AVM's published two-stage challenge/password. Its published hash is wrong:
# independently verified these bytes with Python hashlib.pbkdf2_hmac.
is AnyEvent::MCP::Fritz::sid_response ('2$10000$5A1711$2000$5A1722', '1example!'),
   '5A1722$1798a1672bca7c6463d6b245f82b53703b0f50813401b03e4045a5861e689adb', "two-stage SID test vector";
is AnyEvent::MCP::Fritz::sid_response ('abcd1234', "p\x{732b}"),
   'abcd1234-' . Digest::MD5::md5_hex (Encode::encode ("UTF-16LE", "abcd1234-p.")), "legacy SID encoding";

# RFC 2617 / RFC 7616 MD5 example.
my $challenge = AnyEvent::MCP::Fritz::digest_challenge (
   'Digest realm="testrealm@host.com", qop="auth,auth-int", nonce="dcd98b7102dd2f0e8b11d0f600bfb0c093", opaque="5ccc069c403ebaf9f0171e9517f40e41"');
my $header = AnyEvent::MCP::Fritz::digest_header ($challenge, "GET", "/dir/index.html",
   "Mufasa", "Circle Of Life", "", "0a4f113b");
like $header, qr/response="6629fae49393a05397450978507c4ef1"/, "HTTP Digest reference vector";
ok !eval { AnyEvent::MCP::Fritz::xml ('<!DOCTYPE x [<!ENTITY a "entity">]><x>&a;</x>'); 1 }, "reject DTD";
ok !eval { AnyEvent::MCP::Fritz::resolve_url ("http://127.0.0.1:80/", "//example.com/"); 1 }, "origin boundary";

my $dir = File::Temp::tempdir (CLEANUP => 1);
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
delete $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL};

sub wait_for {
   my ($start) = @_;
   my $cv = AE::cv;
   my $timer = AE::timer 15, 0, sub { $cv->croak ("FRITZ test timeout") };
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

my $service_type = "urn:dslforum-org:service:DeviceInfo:1";
my $description = <<"XML";
<root xmlns="urn:dslforum-org:device-1-0"><device><serviceList><service>
<serviceType>$service_type</serviceType><serviceId>urn:DeviceInfo-com:serviceId:DeviceInfo1</serviceId>
<SCPDURL>/info.xml</SCPDURL><controlURL>/upnp/control/info</controlURL><eventSubURL>/event/info</eventSubURL>
</service></serviceList></device></root>
XML
my $scpd = <<'XML';
<scpd xmlns="urn:dslforum-org:service-1-0"><actionList>
<action><name>GetInfo</name><argumentList><argument><name>NewValue</name><direction>out</direction><relatedStateVariable>Value</relatedStateVariable></argument></argumentList></action>
<action><name>SetValue</name><argumentList>
<argument><name>NewValue</name><direction>in</direction><relatedStateVariable>Value</relatedStateVariable></argument>
<argument><name>NewSecond</name><direction>in</direction><relatedStateVariable>Value</relatedStateVariable></argument>
</argumentList></action>
</actionList><serviceStateTable><stateVariable sendEvents="no"><name>Value</name><dataType>string</dataType>
<allowedValueList><allowedValue>A</allowedValue><allowedValue>B</allowedValue></allowedValueList></stateVariable>
</serviceStateTable></scpd>
XML
my $sid = "abcdef0123456789";
my $invalid_login;
my (@seen, @calls, $auth_errors, $login_count, $support_count);
my $nonce = "fixed-nonce";

sub answer {
   my ($method, $path, $head, $body) = @_;
   push @seen, [$method, $path, $head, $body];
   my $u = URI->new ("http://localhost$path");
   my %q = $u->query_form;
   return (200, "", $description) if $u->path eq "/tr64desc.xml";
   return (200, "", $scpd) if $u->path eq "/info.xml";

   if ($u->path eq "/upnp/control/info") {
      my ($auth) = $head =~ /^authorization:\s*(.+?)\r?$/im;
      unless ($auth) {
         return (401, qq(WWW-Authenticate: Digest realm="fixture", nonce="$nonce", qop="auth"\r\n), "");
      }
      my %auth;
      while ($auth =~ /(\w+)\s*=\s*(?:"([^"]*)"|([^,\s]+))/g) {
         $auth{$1} = defined $2 ? $2 : $3;
      }
      my $ha1 = Digest::MD5::md5_hex ("fixture:fixture:");
      my $ha2 = Digest::MD5::md5_hex ("$method:$path");
      my $expected = Digest::MD5::md5_hex (join ":", $ha1, $nonce, @auth{qw(nc cnonce qop)}, $ha2);
      unless ($auth{response} eq $expected && $auth{username} eq "fixture" && $auth{uri} eq $path) {
         ++$auth_errors;
         return (401, "", "");
      }
      my ($action) = $head =~ /^soapaction:\s*"\Q$service_type\E#(\w+)"/im;
      push @calls, [$action, $body];
      if ($action eq "SetValue") {
         return (500, "", '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><s:Fault><detail><UPnPError><errorCode>714</errorCode><errorDescription>fixture fault</errorDescription></UPnPError></detail></s:Fault></s:Body></s:Envelope>');
      }
      return (200, "", qq(<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><u:${action}Response xmlns:u="$service_type"><NewValue>A&amp;B</NewValue></u:${action}Response></s:Body></s:Envelope>));
   }

   if ($u->path eq "/login_sid.lua") {
      my $s = "0000000000000000";
      if ($method eq "POST") {
         ++$login_count;
         my $form = URI->new ("http://localhost/?$body");
         my %form = $form->query_form;
         my $expected = "abcd1234-" . Digest::MD5::md5_hex (Encode::encode ("UTF-16LE", "abcd1234-"));
         $s = $sid if !$invalid_login && $form{username} eq "fixture" && $form{response} eq $expected;
      } elsif ($q{sid} eq $sid) {
         $s = $sid;
      }
      return (200, "", "<SessionInfo><SID>$s</SID><Challenge>abcd1234</Challenge><BlockTime>0</BlockTime></SessionInfo>");
   }
   if ($u->path eq "/data.lua") {
      return (403, "", "missing AVM-SID header") unless $head =~ /^authorization:\s*AVM-SID \Q$sid\E\s*$/im;
      return (200, "", "sid=$q{sid}") if $method eq "GET";
      return (200, "", $body);
   }
   if ($u->path eq "/cgi-bin/firmwarecfg") {
      ++$support_count;
      return (400, "", "bad form") unless $body =~ /name="sid"\r\n\r\n\Q$sid\E\r\n/
         && $body =~ /name="SupportData(?:Enhanced)?"\r\n/;
      return (200, "", "##### TITLE Version fixture\nSupport Data\n");
   }
   return (303, "Location: /unexpected?sid=$sid\r\n", "") if $u->path eq "/redirect";
   return (403, "", "forbidden") if $u->path eq "/forbidden";
   return (500, "", "server error") if $u->path eq "/server-error";
   return (598, "", "real HTTP response") if $u->path eq "/status598";
   return (200, "", "x" x (1048576 + 1)) if $u->path eq "/oversize";
   return (200, "", "\x00\xff") if $u->path eq "/binary";
   return (404, "", "");
}

my $port;
my $hold_support;
my $finish_support;
my $listener = AnyEvent::Socket::tcp_server "127.0.0.1", 0, sub {
   my ($fh) = @_;
   my $handle;
   $handle = AnyEvent::Handle->new (
      fh => $fh, on_error => sub { $handle->destroy; undef $handle },
      on_eof => sub { $handle->destroy; undef $handle },
   );
   $handle->push_read (line => "\r\n\r\n", sub {
      my ($h, $head) = @_;
      my ($method, $path) = $head =~ m{\A(\S+) (\S+) HTTP/};
      my ($length) = $head =~ /^content-length:\s*(\d+)/im;
      my $respond = sub {
         my ($code, $extra, $data) = answer ($method, $path, $head, $_[0]);
         $h->push_write ("HTTP/1.1 $code Test\r\nContent-Length: " . length ($data)
            . "\r\nConnection: close\r\nContent-Type: text/plain\r\n$extra\r\n");
         my $finish = sub {
            $h->push_write ($data);
            $h->on_drain (sub { $h->destroy; undef $handle });
         };
         if ($hold_support && $path eq "/cgi-bin/firmwarecfg") {
            $h->push_write (substr $data, 0, 10, "");
            $finish_support = $finish;
         } else {
            $finish->();
         }
      };
      $length ? $h->push_read (chunk => $length, sub { $respond->($_[1]) }) : $respond->("");
   });
}, sub { $port = $_[2]; () };

my ($call_port, %peers);
my $callsocket = AnyEvent::Socket::tcp_server "127.0.0.1", 0, sub {
   my ($fh) = @_;
   my $id = fileno $fh;
   my $close = sub { delete $peers{$id}; $_[0]->destroy };
   $peers{$id} = AnyEvent::Handle->new (fh => $fh, on_error => $close, on_eof => $close,
      on_read => sub { $_[0]{rbuf} = "" });
}, sub { $call_port = $_[2]; () };

sub cli {
   my (@args) = @_;
   my ($out, $err);
   my $cv = AnyEvent::Util::run_cmd [
      $^X, "-Ilib", "bin/mcp-fritz", "--name", "fixture", "--support-dir", "$dir/dumps", @args,
   ], "<" => "/dev/null", ">" => \$out, "2>" => \$err, close_all => 1;
   my $timer = AE::timer 15, 0, sub { $cv->croak ("CLI timed out") };
   ($cv->recv, $out, $err)
}

my ($status, $out, $err) = cli "login", server => "127.0.0.1", port => $port, "web-port" => $port,
   "call-port" => $call_port, user => "fixture", password => "none";
is $status, 0, "CLI login succeeds" or BAIL_OUT $err;
ok !$auth_errors && @calls == 1, "login checks authenticated SOAP";
is $login_count, 1, "login checks web authentication";
my $file = "$dir/config/anyevent-mcp/fritz-fixture.ini";
ok -f $file && ((stat $file)[2] & 0777) == 0600, "private account";
my $old = AnyEvent::MCP::file_load $file;
$invalid_login = 1;
($status, $out, $err) = cli "login", password => "none";
ok $status && $err =~ /login failed/, "failed SID login";
is +(AnyEvent::MCP::file_load $file), $old, "failed login preserves saved account";
$invalid_login = 0;

my $client;
sub start {
   $client = AnyEvent::MCP::Client::JSONL->new (
      command => [$^X, "-Ilib", "bin/mcp-fritz", "--name", "fixture", "--support-dir", "$dir/dumps", "--stdio", "--ask", "none", @_],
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
my $r = success "tr064-list", {};
is $r->{services}[0]{service_type}, $service_type, "discover service";
$r = success "tr064-list", { service => $service_type };
is_deeply $r->{actions}[0]{arguments}[0]{allowed_values}, [qw(A B)], "discover argument state variable";
is $r->{actions}[0]{arguments}[0]{direction}, "out", "discover direction";
$r = success "tr064-call", { service => $service_type, action => "GetInfo" };
is $r->{outputs}{NewValue}, "A&B", "SOAP output unescaped";
my $n = @calls;
$r = call "tr064-call", { service => $service_type, action => "SetValue", arguments => { NewSecond => "B", NewValue => "<A>" } };
ok $r->{isError}, "SOAP fault returned";
like $r->{structuredContent}{error}, qr/714: fixture fault/, "fault detail";
is scalar @calls, $n + 1, "no retry of failed mutation";
like $calls[-1][1], qr{<NewValue>&lt;A&gt;</NewValue><NewSecond>B</NewSecond>}, "ordered input arguments and XML escaping";
$n = @calls;
ok +(call "tr064-call", { service => $service_type, action => "SetValue", arguments => { wrong => "x" } })->{isError}, "unknown input denied";
is scalar @calls, $n, "invalid input not sent";

$n = $login_count;
$r = success "http", { method => "GET", path => "/data.lua" };
is $r->{body}, "sid=[SID]", "web SID inserted and redacted";
$r = success "http", { method => "POST", path => "/data.lua", form => { page => "support", value => "\x{732b}" }, referer => "/support.lua" };
like $r->{body}, qr/value=%E7%8C%AB/i, "UTF-8 form encoding";
is $login_count, $n + 1, "web SID reused";
$n = @seen;
ok +(call "http", { method => "GET", path => "http://example.com/" })->{isError}, "cross-origin URL denied";
is scalar @seen, $n, "no request on denied origin";
$r = success "http", { method => "POST", path => "/redirect", form => {} };
is $r->{status}, 303, "redirect is a normal result";
is $r->{location}, "http://127.0.0.1:$port/unexpected?sid=[SID]", "redirect location with SID redacted";
is $seen[-1][1], "/redirect", "no automatic redirect";
for my $case (["/forbidden", 403, "forbidden"], ["/server-error", 500, "server error"],
              ["/status598", 598, "real HTTP response"], ["/nonexistent", 404, ""]) {
   my ($path, $status, $body) = @$case;
   $r = success "http", { method => "GET", path => $path };
   is $r->{status}, $status, "HTTP $status returned normally";
   is $r->{body}, $body, "HTTP $status body retained";
}
$r = call "http", { method => "GET", path => "/oversize" };
ok $r->{isError}, "response limit remains a tool error";
is $r->{structuredContent}{status}, 598, "local HTTP abort status";
$r = success "http", { method => "GET", path => "/binary", interface => "tr064" };
is $r->{body_base64}, "AP8=", "binary response";
$hold_support = 1;
$r = success "support-data", {};
is $r->{status}, "running", "support download starts without waiting for report";
my $support_id = $r->{id};
ok $support_id, "support job ID";
ok wait_until (sub { $finish_support && (success "support-data", { id => $support_id })->{bytes} == 10 }), "incremental bytes visible while download held open";
my $count = $support_count;
is +(success "support-data", {})->{id}, $support_id, "start while running returns existing job";
is $support_count, $count, "no second download";
ok +(call "support-data", { id => "unknown" })->{isError}, "unknown job rejected";
$hold_support = 0;
$finish_support->();
undef $finish_support;
ok wait_until (sub {
   $r = success "support-data", { id => $support_id };
   $r->{status} ne "running"
}), "poll observes completion";
is $r->{status}, "done", "download completed";
ok -f $r->{path} && ((stat $r->{path})[2] & 0777) == 0600, "private support file";
is $r->{bytes}, -s $r->{path}, "size returned";
like $seen[-1][3], qr/name="SupportDataEnhanced"/, "extended form default";
$client->close;

{
   my $helper = "$dir/permission-helper";
   open my $fh, ">:raw", $helper or die $!;
   print {$fh} <<'SH';
#!/bin/sh
cat > "$MCP_TEST_FRITZ_OFFER" || exit 1
printf '%s\n' '{"decision":"deny-once"}'
SH
   close $fh or die $!;
   chmod 0700, $helper or die $!;
   local $ENV{PERL_ANYEVENT_MCP_PERMISSION_HELPER} = $helper;
   local $ENV{MCP_TEST_FRITZ_OFFER} = "$dir/offer";
   start "--ask", "helper";
   my $json = AnyEvent::MCP::json;
   my $form = {page => "support", value => "\x{732b}"};
   my $query = {lang => "de", mode => "test"};
   $n = @seen;
   ok +(call "http", {method => "POST", path => "/data.lua?lang=de",
      query => {mode => "test"}, form => $form, referer => "/support.lua"})->{isError},
      "form POST can be denied by the helper";
   is scalar @seen, $n, "permission precedes web login and HTTP request";
   my $offer = $json->decode (AnyEvent::MCP::file_load "$dir/offer");
   is_deeply $json->decode ($offer->{details}{"View POST form"}), $form, "form fields available for inspection";
   is_deeply $json->decode ($offer->{details}{"View query parameters"}), $query, "complete query available for inspection";
   is_deeply $json->decode ($offer->{details}{"View request headers"}), {
      "content-type" => "application/x-www-form-urlencoded", referer => "http://127.0.0.1:$port/support.lua",
   }, "effective content type and referer available for inspection";
   is $offer->{action}, "POST", "HTTP permission action is the method";
   is $offer->{dimensions}{operation}{value}, "web POST /data.lua", "payload does not alter rule matching";
   unlike $json->encode ($offer), qr/\Q$sid\E/, "automatically managed SID absent from offer";

   for my $body ("First line\n\x{732b}\n", "") {
      ok +(call "http", {method => "POST", path => "/data.lua",
         body => $body, content_type => "application/octet-stream"})->{isError}, "raw POST can be denied";
      $offer = $json->decode (AnyEvent::MCP::file_load "$dir/offer");
      is $offer->{details}{"View POST body"}, $body, "raw body retained as complete Unicode text, including empty body";
      is $json->decode ($offer->{details}{"View request headers"})->{"content-type"},
         "application/octet-stream", "explicit content type shown";
      ok !exists $offer->{details}{"View POST form"}, "raw body not presented as form data";
   }
   is scalar @seen, $n, "denied POSTs do not contact router";
   $client->close;
}

($status, $out, $err) = cli "support-data", "normal";
is $status, 0, "direct diagnostic command" or diag $err;
chomp $out;
ok -f $out, "CLI returns saved file path";
like $seen[-1][3], qr/name="SupportData"/, "normal support form";

start "--auto-allow", "read", "--tr064-only";
my ($ok, $catalog) = wait_for (sub { $client->rpc ("tools/list", {}, $_[0]) });
ok $ok, "generic tools listed";
ok !grep ($_->{name} eq "support-data", @{$catalog->{tools}}), "no FRITZ support tool in generic mode";
is +(success "tr064-call", { service => $service_type, action => "GetInfo" })->{outputs}{NewValue}, "A&B", "known read action permitted";
$n = @calls;
ok +(call "tr064-call", { service => $service_type, action => "SetValue" })->{isError}, "mutation requires separate permission";
is scalar @calls, $n, "denial precedes mutation";
ok +(call "http", { method => "GET", path => "/data.lua", interface => "web" })->{isError}, "web unavailable in generic mode";
$client->close;

start "--auto-allow", "action=GET";
is +(success "http", { method => "GET", path => "/data.lua" })->{status}, 200, "GET permission allows GET";
$n = @seen;
ok +(call "http", { method => "POST", path => "/data.lua", form => {} })->{isError}, "GET permission does not allow POST";
is scalar @seen, $n, "denied POST does not contact router";
$client->close;

start "--auto-allow", "action=http";
$n = @seen;
ok +(call "http", { method => "GET", path => "/data.lua" })->{isError}, "old http action does not match";
is scalar @seen, $n, "old rule does not authorize requests";
$client->close;

# Actual TCP call monitor and signed webhook subscription.
my @events;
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
         $reply->(200, "OK", {}, AnyEvent::MCP::encode_json ({ challenge => $body->{challenge} }));
      } else {
         push @events, $body;
         $reply->(200, "OK", {}, "{}");
      }
      1
   },
);
$receiver->listen;
my ($url) = $receiver->url (0) =~ m{\A(http://[^/]+)};
my $delivery = { mode => "webhook", url => "$url/cb", secret => "whsec_" . MIME::Base64::encode_base64 ($key, "") };

start "--auto-allow", "*", "--call-monitor", "--allow-http";
($ok, $catalog) = wait_for (sub { $client->events ($_[0]) });
ok $ok, "event catalog available";
is_deeply [map $_->{name}, @$catalog], ["call"], "one call event";
is scalar keys %peers, 0, "no call connection without subscribers";
my $args = { name => "call", arguments => { kind => "ring" }, delivery => $delivery };
($ok, $r) = wait_for (sub { $client->rpc ("events/subscribe", $args, $_[0]) });
ok $ok, "subscribe to ring" or diag explain $r;
ok wait_until (sub { keys %peers }), "monitor connects";
$_->push_write ("04.12.26 15:10:00;CONNECT;2;4;123;\r\n04.12.26 15:10:01;RING;3;123;456;SIP0;\r\n") for values %peers;
ok wait_until (sub { @events }), "ring webhook delivered";
is scalar @events, 1, "other call kinds filtered";
is $events[0]{data}{filter}, "ring", "event filter";
is $events[0]{data}{events}[0]{caller}, "123", "caller";
is $events[0]{data}{events}[0]{called}, "456", "called";
ok $events[0]{data}{events}[0]{source_epoch}, "source epoch";
($ok, $r) = wait_for (sub { $client->rpc ("events/unsubscribe", $args, $_[0]) });
ok $ok, "unsubscribe";
ok wait_until (sub { !keys %peers }), "last unsubscribe closes TCP connection";
$client->close;
$receiver->close;

done_testing;
