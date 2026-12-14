use common::sense;
use Types::Serialiser ();
use Test::More;
use AnyEvent ();
use AnyEvent::Socket ();
use AnyEvent::Handle ();
use AnyEvent::MCP::Client::JSONL ();
use AnyEvent::MCP ();
use MIME::Base64 ( );
use File::Temp ( );

my $port;
my @seen;
my $listener = AnyEvent::Socket::tcp_server "127.0.0.1", 0, sub {
   my ($fh) = @_;

   my $handle;
   $handle = AnyEvent::Handle->new (
      fh => $fh,
      on_error => sub { $handle->destroy; undef $handle },
      on_eof   => sub { $handle->destroy; undef $handle },
   );
   $handle->push_read (line => "\r\n\r\n", sub {
      my ($h, $head) = @_;
      my ($method, $path) = $head =~ m{\A(\S+) (\S+) HTTP/};
      my ($length) = $head =~ /^content-length:\s*(\d+)/im;
      my $respond = sub {
         my ($body) = @_;
         push @seen, [$method, $path, $head, $body];
         my ($code, $extra, $data) = (200, "", "alpha\nbeta\nALPHA\n");
         if ($path eq "/cookie") {
            $extra = "Set-Cookie: sid=abc; Path=/\r\n";
         } elsif ($path eq "/headers") {
            $extra = "Content-Disposition: attachment; filename=report.txt\r\nRetry-After: 5\r\nAllow: GET\r\nContent-Range: bytes 0-2/3\r\nWWW-Authenticate: Basic realm=test\r\n";
         } elsif ($path eq "/binary") {
            $data = "\x00\xff\x80";
         } elsif ($path eq "/redirect-twice") {
            $code = 302;
            $extra = "Location: /redirect\r\n";
            $data = "";
         } elsif ($path eq "/redirect") {
            $code = 302;
            $extra = "Location: /unexpected\r\n";
            $data = "";
         } elsif ($path eq "/post") {
            $data = $body;
         } elsif ($path eq "/long") {
            $data = "x" x 100;
         }
         $h->push_write ("HTTP/1.1 $code Test\r\n"
            . "Content-Length: " . length ($data) . "\r\nConnection: close\r\n"
            . "Content-Type: text/plain\r\nX-Debug: trace\r\nLink: </preload.css>; rel=preload\r\n"
            . $extra . "\r\n" . $data);
         $h->on_drain (sub { $h->destroy; undef $handle });
      };
      if ($length) {
         $h->push_read (chunk => $length, sub { $respond->($_[1]) });
      } else {
         $respond->("");
      }
   });
}, sub { $port = $_[2] };

my $client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-http", "--stdio", "--auto-allow", "GET,HEAD,POST", "--ask", "none"],
);
sub wait_for {
   my ($start) = @_;

   my $cv = AE::cv;
   my $timer = AE::timer 120, 0, sub { $cv->croak ("mcp-http test timeout") };
   $start->(sub { $cv->send ([@_]) });
   @{$cv->recv}
}
sub call_http {
   my ($args) = @_;

   my ($ok, $result) = wait_for (sub {
      $client->rpc ("tools/call", { name => "request", arguments => $args }, $_[0]);
   });
   ok $ok, "MCP transport success";
   $result
}

my $base = "http://127.0.0.1:$port";
my ($ok, $tools) = wait_for (sub { $client->rpc ("tools/list", {}, $_[0]) });
ok $ok, "tool list transport works";
is_deeply [sort map $_->{name}, @{$tools->{tools}}],
   [sort qw(request meta-instructions)], "one request tool and metadata";
my ($request_tool) = grep { $_->{name} eq "request" } @{$tools->{tools}};
is $request_tool->{inputSchema}{properties}{verify_tls}{type}, "boolean", "verify_tls is a boolean";
ok $request_tool->{inputSchema}{properties}{verify_tls}{default}, "TLS verification defaults to on";
is $request_tool->{inputSchema}{properties}{recurse}{default}, 10, "redirect recursion defaults to AnyEvent::HTTP's limit";
is $request_tool->{inputSchema}{properties}{response_headers}{type}, "string",
   "response header selection is a regular expression";

my $r = call_http ({ url => "$base/cookie", cookie_jar => {} });
ok !$r->{isError}, "GET succeeded";
is $r->{structuredContent}{status}, 200, "HTTP status returned";
is $r->{structuredContent}{body}, "alpha\nbeta\nALPHA\n", "text response";
is_deeply $r->{structuredContent}{headers}, { "content-type" => "text/plain" },
   "default returns only useful response headers; ignores cookies, link and debugging headers";
ok !exists $r->{structuredContent}{url}, "ordinary response omits redundant final URL";
like $seen[-1][2], qr/^user-agent:\s*mcp-http\/\Q$AnyEvent::MCP::VERSION\E\s*$/im,
   "default User-Agent identifies versioned mcp-http";
is $r->{structuredContent}{cookie_jar}{version}, 2, "versioned cookie jar returned";
ok $r->{structuredContent}{cookie_jar}{"127.0.0.1"}, "jar contains response cookie";
my $jar = $r->{structuredContent}{cookie_jar};

$r = call_http ({ url => "$base/page", verify_tls => Types::Serialiser::false });
is $r->{structuredContent}{status}, 200, "verify_tls=false accepted";
$r = call_http ({ url => "$base/page", verify_tls => Types::Serialiser::true });
is $r->{structuredContent}{status}, 200, "verify_tls=true accepted";
$r = call_http ({ url => "$base/page", verify_tls => "false" });
ok $r->{isError}, "non-boolean verify_tls rejected";

$r = call_http ({
   url => "$base/post", method => "POST", cookie_jar => $jar,
   headers => { "content-type" => "application/octet-stream" },
   body_base64 => MIME::Base64::encode_base64 ("A\0B", ""),
});
is $r->{structuredContent}{body}, "A\0B", "binary request body preserved";
like $seen[-1][2], qr/^cookie:\s*sid=abc/im, "cookie sent from caller-provided jar";
is $seen[-1][0], "POST", "HTTP method forwarded";

$r = call_http ({ url => "$base/page", headers => { "uSeR-aGeNt" => "custom-agent/1" } });
is $r->{structuredContent}{status}, 200, "custom User-Agent request succeeded";
like $seen[-1][2], qr/^user-agent:\s*custom-agent\/1\s*$/im,
   "explicit User-Agent is not overridden";

$r = call_http ({ url => "$base/page", response_headers => "" });
is $r->{structuredContent}{headers}{"x-debug"}, "trace", "empty regex includes non-default response headers";
ok exists $r->{structuredContent}{headers}{link}, "empty regex includes noisy Link header";
ok !exists $r->{structuredContent}{headers}{Status}, "response headers exclude AnyEvent::HTTP pseudo-headers";

$r = call_http ({ url => "$base/page", response_headers => '^X-DEBUG$' });
is_deeply $r->{structuredContent}{headers}, { "x-debug" => "trace" },
   "case-insensitive positive response-header regex selects exactly matching names";

$r = call_http ({ url => "$base/headers" });
is_deeply $r->{structuredContent}{headers}, {
   "content-type" => "text/plain",
   "content-disposition" => "attachment; filename=report.txt",
   "retry-after" => "5",
   "allow" => "GET",
   "content-range" => "bytes 0-2/3",
   "www-authenticate" => "Basic realm=test",
}, "rare useful response headers are retained by default";

$r = call_http ({ url => "$base/page", grep => "alpha" });
is $r->{structuredContent}{body}, "alpha\n", "literal grep selects lines";
$r = call_http ({
   url => "$base/page", regex => "(?i)^alpha",
   substitute => { pattern => "(?i)alpha", replacement => "X" },
});
is $r->{structuredContent}{body}, "X\nX\n", "regex selection followed by global substitution";

$r = call_http ({ url => "$base/binary" });
is $r->{structuredContent}{body_base64}, MIME::Base64::encode_base64 ("\x00\xff\x80", ""),
   "non-UTF-8 response returns Base64";

$r = call_http ({ url => "$base/long", max_bytes => 12 });
is length $r->{structuredContent}{body}, 12, "response size bounded";
ok $r->{structuredContent}{truncated}, "truncated response indicated";
is $r->{structuredContent}{status}, 200, "HTTP status retained after early stop";

my $count = @seen;
$r = call_http ({ url => "$base/redirect" });
is $r->{structuredContent}{status}, 200, "redirect followed by default";
is $r->{structuredContent}{url}, "$base/unexpected", "final URL returned when redirect changes it";
is scalar @seen, $count + 2, "redirected request was sent";
is_deeply $r->{structuredContent}{headers}, { "content-type" => "text/plain" },
   "only final response headers are returned after redirect";

$count = @seen;
$r = call_http ({ url => "$base/redirect", recurse => 0 });
is $r->{structuredContent}{status}, 302, "recurse=0 returns original redirect status";
is $r->{structuredContent}{headers}{location}, "$base/unexpected",
   "redirect location is useful without following redirects";
ok !exists $r->{structuredContent}{url}, "unfollowed redirect omits redundant URL";
is scalar @seen, $count + 1, "recurse=0 does not fetch redirect destination";

$r = call_http ({ url => "$base/redirect-twice", recurse => 1 });
is $r->{structuredContent}{status}, 302, "recurse=1 follows only one redirect";
is $r->{structuredContent}{url}, "$base/redirect", "partial redirect final URL returned";
$r = call_http ({ url => "$base/redirect-twice", recurse => 2 });
is $r->{structuredContent}{status}, 200, "recurse=2 follows both redirects";
is $r->{structuredContent}{url}, "$base/unexpected", "final URL returned after multiple redirects";

for my $bad (
   { url => "http://user:pw\@example.com/" },
   { url => "$base/page", headers => { "x-test" => "bad\nheader" } },
   { url => "$base/page", regex => "[" },
   { url => "$base/page", response_headers => "[" },
   { url => "$base/page", recurse => -1 },
   { url => "$base/page", body => "x", body_base64 => "WA==" },
) {
   my $before = @seen;
   $r = call_http ($bad);
   ok $r->{isError}, "invalid request is rejected";
   is scalar @seen, $before, "invalid request performed no network I/O";
}

my $restricted = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-http", "--stdio", "--ask", "mcp", "--auto-allow", "GET,HEAD"],
   env => { XDG_CONFIG_HOME => File::Temp::tempdir (CLEANUP => 1) },
   client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
);
for my $method (qw(GET HEAD)) {
   ($ok, $r) = wait_for (sub {
      $restricted->rpc ("tools/call", { name => "request", arguments => { url => "$base/page", method => $method } }, $_[0]);
   });
   ok $ok && !$r->{isError} && $r->{structuredContent}{status} == 200, "$method auto-approved";
}
my $before = @seen;
($ok, $r) = wait_for (sub {
   $restricted->rpc ("tools/call", {
      name => "request",
      arguments => { url => "$base/page?q=1", method => "PUT", verify_tls => Types::Serialiser::false },
   }, $_[0]);
});
ok $ok, "permission request transport success";
is $r->{resultType}, "input_required", "new method and URL require approval";
is scalar @seen, $before, "no HTTP call before permission granted";
my $question = (values %{$r->{inputRequests} || {}})[0];
my $permission = $r->{_meta}{"de.schmorp.anyevent-mcp/permission"}{permission};
is $permission->{action}, "PUT", "HTTP method is permission action";
is_deeply [sort keys %{$permission->{dimensions}}], ["url"], "verify_tls does not affect permission dimensions";
is $permission->{dimensions}{url}{value}, "$base/page?q=1", "URL is separate permission dimension";
is_deeply [map $_->{label}, @{$permission->{dimensions}{url}{choices}}], [
   "Exact URL: $base/page?q=1", "This path: $base/page (any query)", "This origin: $base",
   "This hostname: 127.0.0.1 (any scheme or port)", "Any HTTP(S) URL",
], "IP URL offers exact, path, origin, hostname and universal scopes";

($ok, $r) = wait_for (sub {
   $restricted->rpc ("tools/call", {
      name => "request",
      arguments => { url => "HTTPS://Example.COM:443/path?q=1#fragment", method => "PROPFIND" },
   }, $_[0]);
});
is $r->{resultType}, "input_required", "arbitrary HTTP method recognized";
$question = (values %{$r->{inputRequests} || {}})[0];
$permission = $r->{_meta}{"de.schmorp.anyevent-mcp/permission"}{permission};
is $permission->{dimensions}{url}{value}, "https://example.com/path?q=1",
   "URL normalizes origin and removes fragments";
is scalar @{$permission->{dimensions}{url}{choices}}, 6, "DNS hostname offers subdomain scope";

undef $restricted;
undef $client;
undef $listener;
done_testing;
