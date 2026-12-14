use common::sense;
use AnyEvent::MCP ();
use Types::Serialiser ();
# These tests and their subprocesses connect to private loopback listeners.
BEGIN { delete $ENV{http_proxy} }
use AnyEvent ();
use AnyEvent::Handle ();
use AnyEvent::Util ();
use AnyEvent::MCP::Client::HTTP ();
use AnyEvent::MCP::Client::JSONL ();
use AnyEvent::MCP::Server::HTTP ();
use AnyEvent::MCP::Server::Toolset ();
use AnyEvent::MCP::Permissions::Ask ();
use File::Temp ();
use File::Path ();
use IO::Socket::INET ();
use Time::HiRes ();

print "1..226\n";
my $test;
sub ok($$) {
   my ($condition, $name) = @_;
   print (($condition ? "ok " : "not ok "), ++$test, " - $name\n");
}
sub wait_for {
   my ($start) = @_;
   my $cv = AnyEvent->condvar;
   # slow CPAN testers can take tens of seconds just to start a broker.
   my $timer = AnyEvent->timer (after => 120, cb => sub { $cv->send (undef) });
   $start->(sub { $cv->send ([@_]) });
   my $result = $cv->recv;
   die "Broker test timeout\n" unless defined $result;
   @$result
}
sub tool_text {
   $_[0]{content}[0]{text}
}
sub tool_names {
   tool_text ($_[0]) =~ /^(\S+)\n(?=  )/mg
}
sub tool_count {
   my @names = tool_names ($_[0]);
   scalar @names
}
sub tool_schema {
   my ($json) = tool_text ($_[0]) =~ /\ninputSchema:\n(.*)\z/s;
   defined $json ? AnyEvent::MCP::decode_json ($json) : undef
}
sub write_file {
   my ($path, $text) = @_;
   open my $fh, ">", $path or die "$path: $!";
   print $fh $text;
   close $fh or die "$path: $!";
}
sub shell_quote {
   my ($text) = @_;
   $text =~ s/'/'\\''/g;
   "'$text'"
}

my $dir = File::Temp::tempdir (CLEANUP => 1);
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
local $ENV{PERL_ANYEVENT_MCP_PERMISSION_HELPER} = "$dir/ask";
write_file "$dir/ask", "#!$^X\n" . q{
use JSON::PP ();
local $/;
my $request = JSON::PP::decode_json <STDIN>;
print JSON::PP::encode_json {
   decision => "allow-once", sandbox_grants => $request->{sandbox_grants},
};
};
chmod 0700, "$dir/ask" or die "chmod: $!";
write_file "$dir/child", q{
BEGIN { $ENV{PERL_ANYEVENT_LOG} = "filter=error log=error" } # fixture output is not under test.
use common::sense;
use AnyEvent ();
use AnyEvent::MCP::Server::Permissions ();
use AnyEvent::MCP::Server::Simple;
my $cancelled = 0;
my $pending;
mcp_config instructions => $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_ALIAS} eq "silent"
   ? undef : $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_ALIAS};
mcp_config permissions => AnyEvent::MCP::Server::Permissions->new (
   actions => { read => "Read test value" },
);
mcp_tool echo => "echo", {}, sub {
   if ($_[1]{protected}) {
      $_[0]->require_permission ({
         tool => "echo", action => "read", sandbox_grants => [], reason => "Protected test value",
      });
   }
   $_[0]->progress (1, 2, "Child working") if $_[1]{progress};
   $_[0]->result ({
      %{$_[1]},
      alias => $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_ALIAS},
      protocol => $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL},
      extension => $_[0]{peer}{aemcp_multibroker},
      permission_ask => $ENV{PERL_ANYEVENT_MCP_PERMISSION_ASK},
   });
};
mcp_tool slow => "slow", {}, sub {
   $pending = $_[0];
   $pending->{on_cancel} = sub { ++$cancelled; undef $pending };
};
mcp_tool status => "status", {}, sub { $_[0]->result ({ cancelled => $cancelled }) };
mcp_start;
};

my $toolset = AnyEvent::MCP::Server::Toolset->new;
my $file_meta = { "openai/fileParams" => ["file"], "example/extension" => { flags => ["a", 1] } };
my $file_schema = { type => "object", properties => { map { $_ => { type => "string" } } qw(download_url file_id mime_type file_name) },
   required => [qw(download_url file_id)], additionalProperties => Types::Serialiser::false };
$toolset->tool (echo => "HTTP echo", { type => "object" }, _meta => $file_meta, sub {
   my ($req, $args) = @_;
   return $req->result ($args) unless $args->{progress};
   $req->progress (1, 2, "HTTP working");
   my $timer; $timer = AE::timer 0.3, 0, sub {
      undef $timer;
      $req->result ($args);
   };
});
$toolset->{tool}{echo}{definition}{annotations} = {
   readOnlyHint    => Types::Serialiser::true,
   destructiveHint => Types::Serialiser::true,
   idempotentHint  => Types::Serialiser::false,
   openWorldHint   => Types::Serialiser::false,
   title           => "Read a value",
};
$toolset->{tool}{echo}{definition}{inputSchema}{properties} = {
   file => $file_schema,
   nested => { type => "object", properties => {
      secret_marmot => { type => "string", description => "Chromatic wombat identifier" },
   }},
};
$toolset->tool (caps => "sandbox_grants", {}, sub {
   $_[0]->result ($_[0]{params}{_meta}{"io.modelcontextprotocol/clientCapabilities"});
});
$toolset->{tool}{caps}{definition}{annotations} = {
   readOnlyHint    => Types::Serialiser::false,
   destructiveHint => Types::Serialiser::true,
   idempotentHint  => Types::Serialiser::false,
};
$toolset->tool (fail => "failure", {}, sub { $_[0]->error ("backend failure") });
$toolset->tool (challenge => "input challenge", {}, sub {
   my ($req) = @_;
   if (exists $req->{params}{inputResponses}) {
      return $req->result ({
         response => $req->{params}{inputResponses}{permission},
         state => $req->{params}{requestState},
      })
   }
   my $offer = {
      version => 1, action => "challenge", reason => "permission",
      decisions => [qw(allow-once deny-once allow-always deny-always)],
      sandbox_grants => ["read"], sandbox_grant_choices => ["read"],
      sandbox_grant_closure => ["read"], sandbox_grant_descriptions => {},
      dimensions => {}, lifetimes => [{ value => "indefinite", label => "Indefinite" }],
      lifetime_default => "indefinite",
   };
   $req->reply ({
      resultType => "input_required", requestState => "opaque",
      _meta => { "de.schmorp.anyevent-mcp/permission" => { permission => $offer } },
      inputRequests => { permission => {
         method => "elicitation/create",
         params => AnyEvent::MCP::Permissions::Ask::form ($offer, "complete"),
      }},
   });
});
my $http = AnyEvent::MCP::Server::HTTP->new (
   toolsets => [$toolset], tokens => ["secret"], instructions => "HTTP instructions",
);
$http->listen;
my @command = (
   $^X, "-Ilib", "bin/mcp-multibroker", "--ask", "mcp",
   http => $http->url (0), "--bearer", "secret",
   child => "stdio:" . join (" ", map { shell_quote $_ } $^X, "-Ilib", "$dir/child"),
);
sub client {
   AnyEvent::MCP::Client::JSONL->new (
      command => \@command,
      env => { PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio" },
      @_,
   )
}
my $client = client;
my ($success, $result) = wait_for (sub { $client->tools ($_[0]) });
ok $success && @$result == 13, "combined tool listing";
my %tools = map { $_->{name} => $_ } @$result;
ok exists $tools{"http.echo"} && exists $tools{"child.echo"} && exists $tools{"call-tool"}
   && exists $tools{"child.meta-instructions"} && exists $tools{"meta-instructions"}, "namespaces and builtins";
($success, $result) = wait_for (sub { $client->call ("child.meta-instructions", {}, $_[0]) });
ok $success && $result->{content}[0]{text} eq "child", "downstream synthetic instructions are callable";
($success, $result) = wait_for (sub { $client->call ("meta-instructions", {}, $_[0]) });
ok $success && $result->{content}[0]{text} =~ /Proxy MCP servers.*PREFIX\.TOOL/,
   "multibroker synthetic instructions are callable with custom routing";
($success, $result) = wait_for (sub {
   $client->call ("meta-instructions", { padding => "x" x (2 * 1024 * 1024) }, $_[0]);
});
ok $success && $result->{content}[0]{text} =~ /Proxy MCP servers/,
   "multibroker accepts upstream requests larger than 1 MiB";
ok !$tools{"list-tools"}{inputSchema}{additionalProperties},
   "list-tools schema forbids unknown arguments";
ok $tools{"http.echo"}{annotations}{readOnlyHint}, "tool definition extensions preserved";
my $canonical = AnyEvent::MCP::json->canonical;
ok $canonical->encode ($tools{"http.echo"}{_meta}) eq $canonical->encode ($file_meta)
   && $canonical->encode ($tools{"http.echo"}{inputSchema}{properties}{file}) eq $canonical->encode ($file_schema),
   "file metadata and schema survive downstream discovery";
my $file_arg = { download_url => "https://example.invalid/signed?secret=a%2Bb", file_id => "file_example",
   mime_type => "application/octet-stream", file_name => "example.bin" };
($success, $result) = wait_for (sub { $client->call ("http.echo", { file => $file_arg }, $_[0]) });
ok $success && $canonical->encode ($result->{structuredContent}{file}) eq $canonical->encode ($file_arg),
   "direct call forwards file object unchanged";

{
   my $filtered = client (command => [@command[0..2], "--no-readonly-hint", @command[3..$#command]]);
   my ($success, $list) = wait_for (sub { $filtered->tools ($_[0]) });
   ok $success && @$list == 13, "--no-readonly-hint preserves the tool listing";
   my %filtered = map { $_->{name} => $_ } @$list;
   my %expected = %tools;
   my $json = AnyEvent::MCP::json->canonical;
   for my $name ("http.echo", "child.meta-instructions") {
      $expected{$name} = {
         %{$tools{$name}},
         annotations => {
            %{$tools{$name}{annotations}},
            readOnlyHint    => Types::Serialiser::false,
            destructiveHint => Types::Serialiser::false,
            idempotentHint  => Types::Serialiser::true,
         },
      };
      ok $json->encode ($filtered{$name}) eq $json->encode ($expected{$name}),
         "$name advertises the three replacement hints and preserves all other properties";
   }
   ok $json->encode (\%filtered) eq $json->encode (\%expected),
      "local tools and downstream tools with false or absent readOnlyHint are unchanged";
   for my $tool ("list-tools", "search-tools") {
      my $args = $tool eq "list-tools" ? {broker => "http", name => "echo"} : {query => "secret marmot"};
      my ($a, $original) = wait_for (sub { $client->call ($tool, $args, $_[0]) });
      my ($b, $masked) = wait_for (sub { $filtered->call ($tool, $args, $_[0]) });
      ok $a && $b && !$original->{isError} && !$masked->{isError} && tool_text ($original) eq tool_text ($masked),
         "$tool output unchanged";
   }
   ($success, my $result) = wait_for (sub { $filtered->call ("http.echo", {value => 42}, $_[0]) });
   ok $success && $result->{structuredContent}{value} == 42, "masked tool remains directly callable";
   ($success, $result) = wait_for (sub {
      $filtered->call ("call-tool", {name => "http.echo", arguments => {value => 43}}, $_[0]);
   });
   ok $success && $result->{structuredContent}{value} == 43, "masked tool remains callable through call-tool";
   $filtered->close;
}

($success, $result) = wait_for (sub { $client->call ("http.echo", { value => 42 }, $_[0]) });
ok $success && $result->{structuredContent}{value} == 42, "HTTP downstream call";
my @progress;
my ($progress_at, $done_at);
$client->{on_notification} = sub {
   my ($client, $method, $params) = @_;
   if ($method eq "notifications/progress") {
      push @progress, [$method, $params];
      $progress_at = Time::HiRes::time () if $params->{progressToken} eq "http-progress";
   }
};
($success, $result) = wait_for (sub {
   my ($done) = @_;
   $client->call ("http.echo", { progress => 1 }, sub {
      $done_at = Time::HiRes::time ();
      $done->(@_);
   }, _meta => { progressToken => "http-progress" });
});
ok $success && $result->{structuredContent}{progress}, "HTTP child returns after streamed notification";
ok @progress && $progress[-1][1]{progressToken} eq "http-progress"
   && $progress[-1][1]{message} eq "HTTP working", "HTTP SSE progress forwarded through multibroker";
ok defined $progress_at && $done_at - $progress_at > 0.1,
   "progress arrives over HTTP while downstream operation is still running";
@progress = ();
($success, $result) = wait_for (sub { $client->call ("http.caps", {}, $_[0]) });
ok $success && $result->{structuredContent}{extensions}{"anyevent-mcp/multibroker"}{version} == 1,
   "multibroker advertises versioned extension to HTTP downstream clients too";
($success, $result) = wait_for (sub { $client->call ("child.echo", {}, $_[0]) });
ok $success && $result->{structuredContent}{alias} eq "child"
   && $result->{structuredContent}{protocol} eq "stdio", "stdio child receives prefixed environment";
ok $result->{structuredContent}{extension},
   "stdio child negotiates multibroker extension during discovery";
($success, $result) = wait_for (sub {
   $client->call ("child.echo", { progress => 1 }, $_[0], _meta => { progressToken => "child-progress" });
});
ok $success && $result->{structuredContent}{progress}, "stdio child returns after notification";
ok @progress && $progress[-1][1]{progressToken} eq "child-progress"
   && $progress[-1][1]{message} eq "Child working", "stdio progress forwarded through multibroker";
delete $client->{on_notification};
my $ask_client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker", "--ask", "auto", child => $command[-1]],
   env => {
      PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
      PERL_ANYEVENT_MCP_PERMISSION_ASK => "helper",
   },
);
($success, $result) = wait_for (sub { $ask_client->call ("child.echo", {}, $_[0]) });
ok $success && $result->{structuredContent}{permission_ask} eq "mcp",
   "multibroker --ask auto makes spawned child delegate permissions by MCP";
($success, $result) = wait_for (sub { $ask_client->call ("child.echo", { protected => 1 }, $_[0]) });
ok $success && $result->{structuredContent}{protected},
   "spawned child permission prompt is handled locally by auto-mode multibroker";
$ask_client->close;

$ask_client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker", child => $command[-1]],
   env => {
      PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
      PERL_ANYEVENT_MCP_PERMISSION_ASK => "helper",
   },
);
($success, $result) = wait_for (sub { $ask_client->call ("child.echo", {}, $_[0]) });
ok $success && $result->{structuredContent}{permission_ask} eq "mcp",
   "default multibroker delegates child permission prompts despite inherited helper mode";
($success, $result) = wait_for (sub { $ask_client->call ("child.echo", { protected => 1 }, $_[0]) });
ok $success && $result->{structuredContent}{protected},
   "default multibroker handles delegated child permission prompt locally";
$ask_client->close;
($success, $result) = wait_for (sub {
   $client->call ("call-tool", { name => "child.echo", arguments => { wrapped => 1 } }, $_[0]);
});
ok $success && $result->{structuredContent}{wrapped}, "call-tool wrapper";
($success, $result) = wait_for (sub { $client->call ("discover-brokers", {}, $_[0]) });
ok $success && $result->{structuredContent}{http} eq "HTTP instructions"
   && $result->{structuredContent}{child} eq "child", "discover instructions";
($success, $result) = wait_for (sub { $client->call ("list-tools", {}, $_[0]) });
ok $success && tool_count ($result) == 13 && !exists $result->{structuredContent},
   "list-tools returns compact text only";
($success, $result) = wait_for (sub { $client->call ("search-tools", { query => "HTTP echo" }, $_[0]) });
ok $success && !$result->{isError}
   && (grep $_ eq "http.echo", tool_names ($result)) && !exists $result->{structuredContent},
   "BM25 tool search finds a matching downstream tool";
($success, $result) = wait_for (sub { $client->call ("search-tools", { query => "search" }, $_[0]) });
ok $success && !$result->{isError}
   && !grep (!/\./, tool_names ($result)),
   "search excludes the broker's own directly exposed tools";
($success, $result) = wait_for (sub { $client->call ("search-tools", { query => "secret marmot" }, $_[0]) });
ok $success && tool_count ($result) == 1
   && (tool_names ($result))[0] eq "http.echo"
   && tool_text ($result) =~ /    secret_marmot: string -- Chromatic wombat identifier/
   && tool_text ($result) !~ /"properties"\s*:/,
   "nested argument names and descriptions are fully rendered without JSON Schema boilerplate";
($success, $result) = wait_for (sub {
   $client->call ("list-tools", { broker => "http", name => "echo" }, $_[0]);
});
ok $success && tool_schema ($result)->{properties}{nested}{properties}{secret_marmot}{description}
     eq "Chromatic wombat identifier"
   && tool_text ($result) !~ /annotations|readOnlyHint/,
   "single-tool detail returns exact nested schema, omitting MCP annotations";
($success, $result) = wait_for (sub { $client->call ("search-tools", { query => "zzzznomatchzzzz" }, $_[0]) });
ok $success && tool_text ($result) eq "No matching tools.",
   "unmatched query returns empty results";
($success, $result) = wait_for (sub { $client->call ("search-tools", { query => "   " }, $_[0]) });
ok $success && $result->{isError}, "search requires nonempty keywords";
($success, $result) = wait_for (sub { $client->call ("list-tools", { broker => "child" }, $_[0]) });
ok $success && tool_count ($result) == 4
   && !grep (!/\Achild\./, tool_names ($result)),
   "list-tools with broker returns only that exact downstream broker";
($success, $result) = wait_for (sub { $client->call ("list-tools", { broker => "http" }, $_[0]) });
ok $success && tool_count ($result) == 4
   && !grep (!/\Ahttp\./, tool_names ($result)),
   "list-tools with another broker excludes local and other downstream tools";
($success, $result) = wait_for (sub { $client->call ("list-tools", { broker => "absent" }, $_[0]) });
ok $success && $result->{isError}, "list-tools rejects unknown exact broker name";
($success, $result) = wait_for (sub { $client->call ("list-tools", { broker => "child", bogus => 1 }, $_[0]) });
ok $success && $result->{isError}
   && $result->{content}[0]{text} =~ /Unknown list-tools argument 'bogus'/,
   "list-tools rejects unrecognized input fields instead of ignoring them";

# Hidden brokers remain discoverable and callable, but do not advertise tools.
my $hidden_http = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker",
      http => $http->url (0), "--bearer", "secret", "--hidden",
      child => $command[-1]],
   env => { PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio" },
);
($success, $result) = wait_for (sub { $hidden_http->tools ($_[0]) });
my @hidden_files = grep $_->{name} =~ /\Ahttp\./, @$result;
ok $success && @$result == 10 && @hidden_files == 1 && $hidden_files[0]{name} eq "http.echo",
   "native discovery advertises only the file tool of the hidden HTTP child";
ok $canonical->encode ($hidden_files[0]{_meta}) eq $canonical->encode ($file_meta),
   "hidden file tool retains native metadata";
($success, $result) = wait_for (sub { $hidden_http->call ("list-tools", {}, $_[0]) });
ok $success && tool_count ($result) == 9 && !grep (/\Ahttp\./, tool_names ($result)),
   "unfiltered list-tools omits hidden child";
($success, $result) = wait_for (sub { $hidden_http->call ("list-tools", { broker => "http" }, $_[0]) });
ok $success && tool_count ($result) == 4
   && !grep (!/\Ahttp\./, tool_names ($result)),
   "explicit list-tools includes hidden HTTP child";
($success, $result) = wait_for (sub { $hidden_http->call ("search-tools", { query => "chromatic WOMBAT" }, $_[0]) });
ok $success && tool_text ($result) eq "No matching tools.",
   "unqualified search excludes hidden HTTP broker";
($success, $result) = wait_for (sub {
   $hidden_http->call ("search-tools", { query => "chromatic WOMBAT", broker => "http" }, $_[0]);
});
ok $success && tool_count ($result) == 1 && (tool_names ($result))[0] eq "http.echo"
   && tool_text ($result) !~ /readOnlyHint|annotations/,
   "explicit search includes hidden broker, omits annotations, and matches case-insensitively";
ok tool_text ($result) =~ /File inputs require a direct tool call/, "compact discovery warns about direct file calls";
($success, $result) = wait_for (sub {
   $hidden_http->call ("search-tools", { query => "echo", broker => "absent" }, $_[0]);
});
ok $success && $result->{isError}, "search rejects unknown broker";
($success, $result) = wait_for (sub { $hidden_http->call ("discover-brokers", {}, $_[0]) });
ok $success && $result->{structuredContent}{http} =~ /Hidden tools; use list-tools broker=http/
   && $result->{structuredContent}{http} =~ /HTTP instructions/
   && $result->{structuredContent}{child} eq "child", "discover-brokers identifies hidden child";
($success, $result) = wait_for (sub { $hidden_http->call ("http.echo", { direct => 1 }, $_[0]) });
ok $success && $result->{structuredContent}{direct}, "hidden HTTP child callable directly";
($success, $result) = wait_for (sub {
   $hidden_http->call ("call-tool", { name => "http.echo", arguments => { wrapped => 1 } }, $_[0]);
});
ok $success && $result->{structuredContent}{wrapped}, "hidden HTTP child callable through call-tool";
$hidden_http->close;

my $hidden_stdio = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker",
      http => $http->url (0), "--bearer", "secret",
      child => "---", $^X, "-Ilib", "$dir/child", "---", "--hidden"],
   env => { PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio" },
);
($success, $result) = wait_for (sub { $hidden_stdio->tools ($_[0]) });
ok $success && @$result == 9 && !grep (/\Achild\./, map $_->{name}, @$result),
   "hidden stdio child omitted from normal tools/list";
($success, $result) = wait_for (sub { $hidden_stdio->call ("list-tools", {}, $_[0]) });
ok $success && tool_count ($result) == 9,
   "unfiltered list-tools omits hidden stdio child";
($success, $result) = wait_for (sub { $hidden_stdio->call ("list-tools", { broker => "child" }, $_[0]) });
ok $success && tool_count ($result) == 4,
   "explicit list-tools includes hidden stdio child";
($success, $result) = wait_for (sub {
   $hidden_stdio->call ("search-tools", { query => "echo" }, $_[0]);
});
ok $success && !$result->{isError}
   && !grep (/\Achild\./, tool_names ($result)),
   "unqualified search excludes hidden stdio child";
($success, $result) = wait_for (sub {
   $hidden_stdio->call ("search-tools", { query => "echo", broker => "child" }, $_[0]);
});
ok $success && !$result->{isError}
   && grep (/\Achild\.echo\z/, tool_names ($result)),
   "explicit search finds hidden stdio child";
($success, $result) = wait_for (sub { $hidden_stdio->call ("discover-brokers", {}, $_[0]) });
ok $success && $result->{structuredContent}{child} =~ /Hidden tools; use list-tools broker=child/,
   "discover-brokers identifies hidden stdio child";
($success, $result) = wait_for (sub { $hidden_stdio->call ("child.echo", { direct => 1 }, $_[0]) });
ok $success && $result->{structuredContent}{direct}, "hidden stdio child callable directly";
($success, $result) = wait_for (sub {
   $hidden_stdio->call ("call-tool", { name => "child.echo", arguments => { wrapped => 1 } }, $_[0]);
});
ok $success && $result->{structuredContent}{wrapped}, "hidden stdio child callable through call-tool";
$hidden_stdio->close;

# Guarded children share one broker-level rule file, with independent
# broker and tool scopes. Unguarded children are unaffected.
my $guard_config = "$dir/guard-config";
my $guard_rules = "$guard_config/anyevent-mcp/rules/multibroker-guard-test.ini";
my $guarded = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker", "--name", "guard-test", "--ask", "none",
      guarded => $http->url (0), "--bearer", "secret", "--guard",
      other => "---", $^X, "-Ilib", "$dir/child", "---", "--guard",
      plain => $http->url (0), "--bearer", "secret"],
   env => {
      PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
      XDG_CONFIG_HOME => $guard_config,
   },
);
($success, $result) = wait_for (sub { $guarded->call ("guarded.echo", {}, $_[0]) });
ok $success && $result->{isError} && $result->{content}[0]{text} =~ /denied/i,
   "--guard blocks direct calls without permission";
($success, $result) = wait_for (sub {
   $guarded->call ("call-tool", { name => "guarded.echo" }, $_[0]);
});
ok $success && $result->{isError} && $result->{content}[0]{text} =~ /denied/i,
   "--guard also blocks calls through call-tool";
($success, $result) = wait_for (sub { $guarded->call ("other.echo", {}, $_[0]) });
ok $success && $result->{isError}, "second guarded child requires permission too";
($success, $result) = wait_for (sub { $guarded->call ("plain.echo", { yes => 1 }, $_[0]) });
ok $success && $result->{structuredContent}{yes}, "unguarded child remains callable";
($success, $result) = wait_for (sub { $guarded->tools ($_[0]) });
ok $success && (grep $_->{name} eq "guarded.echo", @$result),
   "guard does not hide tool discovery";

File::Path::mkpath ("$guard_config/anyevent-mcp/rules");
write_file $guard_rules, "[rule]\ndecision=allow\naction=call\nmatch.broker=guarded\nmatch.tool=echo\nsandbox-grants=\n";
($success, $result) = wait_for (sub { $guarded->call ("guarded.echo", { yes => 1 }, $_[0]) });
ok $success && $result->{structuredContent}{yes}, "saved rule permits one tool on one broker";
($success, $result) = wait_for (sub { $guarded->call ("other.echo", {}, $_[0]) });
ok $success && $result->{isError}, "saved rule does not grant same tool on other broker";
($success, $result) = wait_for (sub { $guarded->call ("guarded.fail", {}, $_[0]) });
ok $success && $result->{isError} && $result->{content}[0]{text} =~ /denied/i,
   "saved rule does not grant other tools on same broker";

write_file $guard_rules, "[rule]\ndecision=allow\naction=call\nmatch.broker=guarded\nsandbox-grants=\n";
($success, $result) = wait_for (sub { $guarded->call ("guarded.fail", {}, $_[0]) });
ok $success && $result->{isError} && $result->{content}[0]{text} eq "backend failure",
   "broker-scoped rule grants all tools on that broker";
($success, $result) = wait_for (sub { $guarded->call ("other.echo", {}, $_[0]) });
ok $success && $result->{isError}, "broker-scoped rule excludes other guarded brokers";

write_file $guard_rules, "[rule]\ndecision=allow\naction=call\nmatch.tool=echo\nsandbox-grants=\n";
($success, $result) = wait_for (sub { $guarded->call ("guarded.echo", { yes => 1 }, $_[0]) });
ok $success && $result->{structuredContent}{yes}, "tool-scoped rule covers first guarded broker";
($success, $result) = wait_for (sub { $guarded->call ("other.echo", { yes => 1 }, $_[0]) });
ok $success && $result->{structuredContent}{yes}, "tool-scoped rule covers second guarded broker";
($success, $result) = wait_for (sub { $guarded->call ("guarded.fail", {}, $_[0]) });
ok $success && $result->{isError} && $result->{content}[0]{text} =~ /denied/i,
   "tool-scoped rule does not grant another tool";
$guarded->close;

my $guard_prompt = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker", "--ask", "mcp",
      guarded => $http->url (0), "--bearer", "secret", "--guard"],
   env => {
      PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
      XDG_CONFIG_HOME => "$dir/guard-prompt",
   },
   client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
);
($success, $result) = wait_for (sub {
   $guard_prompt->rpc ("tools/call", { name => "guarded.echo", arguments => {} }, $_[0]);
});
my $guard_request = $result->{_meta}{"de.schmorp.anyevent-mcp/permission"}{permission};
ok $success && $result->{resultType} eq "input_required" && $guard_request->{action} eq "call",
   "guard uses the existing MCP permission prompt";
ok $guard_request->{dimensions}{broker}{value} eq "guarded"
   && $guard_request->{dimensions}{tool}{value} eq "echo",
   "guard prompt separates broker and unqualified tool dimensions";
ok @{$guard_request->{dimensions}{broker}{choices}} == 2
   && @{$guard_request->{dimensions}{tool}{choices}} == 2,
   "guard prompt offers this/all broker and this/all tool choices";
$guard_prompt->{on_request} = sub {
   my ($client, $req) = @_;
   my $grants = $req->{input_result_meta}{"de.schmorp.anyevent-mcp/permission"}{permission}{sandbox_grants};
   $req->reply ({ action => "accept", content => {
      decision => "allow-once", (@$grants ? (sandbox_grants => $grants) : ()),
   } });
};
($success, $result) = wait_for (sub {
   $guard_prompt->call ("guarded.echo", { direct => 1 }, $_[0]);
});
ok $success && $result->{structuredContent}{direct},
   "guard permission continuation resumes direct tool call";
($success, $result) = wait_for (sub {
   $guard_prompt->call ("call-tool", { name => "guarded.echo", arguments => { wrapped => 1 } }, $_[0]);
});
ok $success && $result->{structuredContent}{wrapped},
   "guard permission continuation resumes call-tool wrapper";
$guard_prompt->close;

my $guard_auto = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker", "--name", "guard-auto", "--ask", "none",
      "--auto-allow", "guarded.echo",
      guarded => $http->url (0), "--bearer", "secret", "--guard"],
   env => {
      PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
      XDG_CONFIG_HOME => "$dir/guard-auto",
   },
);
($success, $result) = wait_for (sub { $guard_auto->call ("guarded.echo", { direct => 1 }, $_[0]) });
ok $success && $result->{structuredContent}{direct},
   "existing --auto-allow recognizes guarded direct tool name";
($success, $result) = wait_for (sub {
   $guard_auto->call ("call-tool", { name => "guarded.echo", arguments => { wrapped => 1 } }, $_[0]);
});
ok $success && $result->{structuredContent}{wrapped},
   "existing --auto-allow recognizes wrapped target tool rather than call-tool";
($success, $result) = wait_for (sub { $guard_auto->call ("guarded.fail", {}, $_[0]) });
ok $success && $result->{isError} && $result->{content}[0]{text} =~ /denied/i,
   "automatic allow does not grant other guarded tools";
$guard_auto->close;

($success, $result) = wait_for (sub { $client->call ("missing.tool", {}, $_[0]) });
ok $success && $result->{isError}, "unknown route is a tool error";
($success, $result) = wait_for (sub { $client->call ("call-tool", { name => "call-tool" }, $_[0]) });
ok $success && $result->{isError}, "recursive wrapper rejected";
($success, $result) = wait_for (sub { $client->call ("http.fail", {}, $_[0]) });
ok $success && $result->{isError} && $result->{content}[0]{text} eq "backend failure", "downstream tool error preserved";
($success, $result) = wait_for (sub {
   $client->rpc ("tools/call", { name => "http.challenge", arguments => {} }, $_[0]);
});
ok $success && $result->{resultType} eq "input_required" && $result->{requestState} eq "opaque",
   "raw modern challenge forwarded";
my $inputs = 0;
$client->{client_capabilities} = { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } };
$client->{on_request} = sub {
   my ($client, $req) = @_;
   ++$inputs;
   my $grants = $req->{input_result_meta}{"de.schmorp.anyevent-mcp/permission"}{permission}{sandbox_grants};
   $req->reply ({ action => "accept", content => { decision => "allow-once", (@$grants ? (sandbox_grants => $grants) : ()) } });
};
($success, $result) = wait_for (sub { $client->call ("http.challenge", {}, $_[0]) });
ok $success && $inputs == 1 && $result->{structuredContent}{state} eq "opaque"
   && $result->{structuredContent}{response}{content}{decision} eq "allow-once", "input response and state round trip";
($success, $result) = wait_for (sub { $client->call ("child.echo", { protected => 1 }, $_[0]) });
ok $success && $inputs == 2 && $result->{structuredContent}{protected},
   "spawned child permission prompt forwarded through mcp-mode multibroker";
($success, $result) = wait_for (sub {
   $client->call ("http.caps", {}, $_[0], _meta => {
      "io.modelcontextprotocol/clientCapabilities" => { testing => { value => 17 } },
   });
});
ok $success && $result->{structuredContent}{testing}{value} == 17
   && !exists $result->{structuredContent}{elicitation}, "per-call sandbox_grants preserved";

my $cancel_cv = AnyEvent->condvar;
my $id = $client->call ("child.slow", {}, sub { $cancel_cv->send ([@_]) });
# A second request proves the first has reached the child before cancellation.
wait_for (sub { $client->call ("child.status", {}, $_[0]) });
$client->cancel ($id);
my $cancel = $cancel_cv->recv;
ok !$cancel->[0] && $cancel->[1]{cancelled}, "local cancellation completes once";
($success, $result) = wait_for (sub { $client->call ("child.status", {}, $_[0]) });
ok $success && $result->{structuredContent}{cancelled} == 1, "cancellation reaches downstream request";
($success, $result) = wait_for (sub { $client->call ("child.echo", { after => 1 }, $_[0]) });
ok $success && $result->{structuredContent}{after}, "connection survives cancellation";
$client->close;

$client = client (versions => ["2025-11-25"]);
($success, $result) = wait_for (sub { $client->call ("http.challenge", {}, $_[0]) });
ok $success && $result->{structuredContent}{response}{content}{decision} eq "allow-once",
   "legacy caller uses local helper for modern input";
($success, $result) = wait_for (sub { $client->call ("http.caps", {}, $_[0]) });
ok $success && !exists $result->{structuredContent}{elicitation},
   "explicit mcp mode does not advertise upstream form support for a legacy caller";
$client->close;

# A failed child must not hide the tools and instructions of reachable peers.
my $partial = AnyEvent::MCP::Client::JSONL->new (
   command => [@command, gone => "stdio:/bin/false", silent => $command[-1]],
   env => { PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio" },
);
($success, $result) = wait_for (sub { $partial->tools ($_[0]) });
ok $success && @$result == 16, "unreachable peer omitted from listing";
($success, $result) = wait_for (sub { $partial->call ("discover-brokers", {}, $_[0]) });
ok $success && ref $result->{structuredContent}{gone} eq "HASH"
   && $result->{structuredContent}{gone}{error} =~ /\S/
   && $result->{structuredContent}{http} eq "HTTP instructions",
   "unreachable broker reports error alongside successful broker instructions";
ok $success && exists $result->{structuredContent}{silent}
   && !defined $result->{structuredContent}{silent},
   "reachable broker without instructions remains explicitly null";
$partial->close;
# Explicit local interfaces apply to permission forms from HTTP children too.
write_file "$dir/anyevent-mcp-askpermission", "#!$^X\n" . q{
use JSON::PP ();
local $/;
my $request = JSON::PP::decode_json <STDIN>;
open my $log, ">", $ENV{MCP_TEST_UI_LOG} or die $!;
print {$log} JSON::PP::encode_json (\@ARGV);
close $log or die $!;
print JSON::PP::encode_json { decision => "allow-once", sandbox_grants => $request->{sandbox_grants} };
};
chmod 0700, "$dir/anyevent-mcp-askpermission" or die $!;
for my $mode (qw(tty tk ansi xterm-ansi)) {
   my $local = AnyEvent::MCP::Client::JSONL->new (
      command => [$^X, "-Ilib", "bin/mcp-multibroker", "--ask", $mode,
         http => $http->url (0), "--bearer", "secret",
         child => "stdio:" . join (" ", map { shell_quote $_ } $^X, "-Ilib", "$dir/child")],
      env => {
         PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
         PERL_ANYEVENT_MCP_PERMISSION_HELPER => "$dir/not-a-custom-helper",
         PATH => "$dir:$ENV{PATH}", MCP_TEST_UI_LOG => "$dir/ui-log",
      },
      on_request => sub { die "Explicit local permission reached upstream\n" },
   );
   my ($success, $result) = wait_for (sub { $local->call ("http.challenge", {}, $_[0]) });
   ok $success && $result->{structuredContent}{response}{content}{decision} eq "allow-once",
      "$mode handles an HTTP child's permission locally";
   open my $log, "<", "$dir/ui-log" or die $!;
   my $argv = AnyEvent::MCP::decode_json do { local $/; <$log> };
   close $log;
   ok @$argv == 1 && $argv->[0] eq "--$mode", "$mode selects its built-in permission renderer";
   unlink "$dir/ui-log" or die $!;
   ($success, $result) = wait_for (sub { $local->call ("child.echo", { protected => 1 }, $_[0]) });
   ok $success && $result->{structuredContent}{protected} && $result->{structuredContent}{permission_ask} eq "mcp",
      "$mode handles a spawned child's permission locally";
   open $log, "<", "$dir/ui-log" or die $!;
   $argv = AnyEvent::MCP::decode_json do { local $/; <$log> };
   close $log;
   ok @$argv == 1 && $argv->[0] eq "--$mode", "$mode selects renderer for stdio child";
   $local->close;
}

# A real child can persist a semantic approval through one local helper call.
{
   write_file "$dir/persistent-ask", "#!$^X\n" . q{
use common::sense;
use JSON::PP ();
local $/;
my $offer = JSON::PP::decode_json <STDIN>;
open my $log, ">>", $ENV{MCP_TEST_PERSISTENT_LOG} or die $!;
print {$log} JSON::PP::encode_json $offer, "\n";
close $log or die $!;
print JSON::PP::encode_json {
   decision => "allow-always", sandbox_grants => $offer->{sandbox_grants},
   scopes => { map { ($_ => $offer->{dimensions}{$_}{default}) } keys %{$offer->{dimensions}} },
   lifetime => "3600",
};
};
   chmod 0700, "$dir/persistent-ask" or die $!;
   my $local = AnyEvent::MCP::Client::JSONL->new (
      command => [$^X, "-Ilib", "bin/mcp-multibroker", "--ask", "helper",
         child => "stdio:" . join (" ", map { shell_quote $_ } $^X, "-Ilib", "$dir/child")],
      env => {
         PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
         PERL_ANYEVENT_MCP_PERMISSION_HELPER => "$dir/persistent-ask",
         MCP_TEST_PERSISTENT_LOG => "$dir/persistent-log",
      },
      on_request => sub { die "Local permission reached upstream\n" },
   );
   my ($success, $result) = wait_for (sub { $local->call ("child.echo", { protected => 1 }, $_[0]) });
   ok $success && $result->{structuredContent}{protected}, "real child accepts persistent local semantic approval";
   ($success, $result) = wait_for (sub { $local->call ("child.echo", { protected => 1 }, $_[0]) });
   ok $success && $result->{structuredContent}{protected}, "saved permission covers next invocation";
   open my $log, "<", "$dir/persistent-log" or die $!;
   my @offers = map AnyEvent::MCP::decode_json ($_), <$log>;
   close $log;
   ok @offers == 1 && $offers[0]{program} eq "child" && !exists $offers[0]{action_matcher},
      "multibroker launches helper once with a public semantic offer";
   $local->close;
}

# Broker management tools are normal activity; prefixed downstream tools
# remain trace-only, independently of the downstream server's own logging.
sub broker_log {
   my ($spec) = @_;

   my $file = "$dir/broker-" . ++$main::log_id . ".log";
   my $logged = client (env => {
      PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
      PERL_ANYEVENT_LOG => "log=file=$file $spec",
   });
   wait_for (sub { $logged->call ("child.echo", {}, $_[0]) });
   wait_for (sub { $logged->call ("call-tool", {name => "child.echo"}, $_[0]) });
   wait_for (sub { $logged->call ("discover-brokers", {}, $_[0]) });
   wait_for (sub { $logged->call ("list-tools", {}, $_[0]) });
   wait_for (sub { $logged->tools ($_[0]) });
   $logged->close;
   open my $fh, "<", $file or die "$file: $!";
   local $/;
   <$fh>
}
my $default_log = broker_log "";
ok $default_log =~ /mcp-multibroker\/default\[\d+\] call-tool name=child\.echo\n/,
   "call-tool activity identifies its downstream tool";
ok $default_log =~ /mcp-multibroker\/default\[\d+\] discover-brokers\n/,
   "direct discover-brokers invocation appears in broker activity";
ok $default_log =~ /mcp-multibroker\/default\[\d+\] list-tools\n/,
   "direct list-tools invocation appears in broker activity";
ok $default_log !~ /mcp-multibroker\/default\[\d+\] (?:child\.echo|child\.meta-instructions)\b/,
   "normal broker activity excludes prefixed downstream tool calls";
ok $default_log =~ /mcp-multibroker\/default\[\d+\] debug main: multibroker list-tools\n/,
   "multibroker diagnostics default to debug, even with a configured file destination";
my $trace_log = broker_log "filter=trace";
ok $trace_log =~ /mcp-multibroker\/default\[\d+\] trace main: multibroker child\.echo\n/,
   "explicit trace configuration reveals proxied tool calls";
my @traces = $trace_log =~ /trace main: multibroker child\.echo\n/g;
ok @traces == 2,
   "direct proxying and call-tool forwarding each generate one trace message";
my $info_log = broker_log "filter=info";
ok $info_log !~ /debug main: multibroker list-tools/,
   "explicit filter level overrides broker's default debug";
ok $info_log =~ /mcp-multibroker\/default\[\d+\] call-tool name=child\.echo\n/,
   "management activity remains visible with a restricted diagnostic filter";

sub audit_records {
   open my $fh, "<", $_[0] or die "$_[0]: $!";
   map AnyEvent::MCP::decode_json ($_), <$fh>
}

for my $full (0, 1) {
   my $file = "$dir/audit-$full";
   my $logged = client (
      command => [@command[0..2], "--name", "audit", "--quiet", "--audit-log", $file,
         ($full ? "--audit-log-full" : ()), @command[3..$#command-2], "dash-name" => $command[-1]],
      client_capabilities => { elicitation => { form => {} } },
      on_request => sub {
         $_[1]->reply ({ action => "accept", content => { decision => "allow-once", sandbox_grants => ["read"] } });
      },
   );
   my $text = "audit private\n\x{263a}";
   my ($success, $echo) = wait_for (sub {
      $logged->call ("dash_name.echo", { value => $text, progress => 1 }, $_[0],
         _meta => { progressToken => "audit-progress" });
   });
   ok $success && $echo->{structuredContent}{value} eq $text, "audit preserves direct call";
   ($success, my $wrapped) = wait_for (sub {
      $logged->call ("call-tool", { name => "dash_name.echo", arguments => { value => $text } }, $_[0]);
   });
   ok $success && $wrapped->{structuredContent}{value} eq $text, "audit preserves wrapped call";
   wait_for (sub { $logged->tools ($_[0]) });
   wait_for (sub { $logged->call ("http.fail", {}, $_[0]) });
   wait_for (sub { $logged->rpc ("unknown", {}, $_[0]) });
   ($success, my $answer) = wait_for (sub { $logged->call ("http.challenge", {}, $_[0]) });
   ok $success && $answer->{structuredContent}{state} eq "opaque", "audit preserves input continuation";

   my $id = $logged->call ("dash_name.slow", {}, sub {});
   wait_for (sub { $logged->call ("dash_name.status", {}, $_[0]) });
   my @pending = audit_records $file;
   my ($start) = grep $_->{event} eq "start" && $_->{tool} eq "dash-name.slow", @pending;
   ok $start && !(grep $_->{event} eq "end" && $_->{id} == $start->{id}, @pending),
      "unfinished request is already in audit log";
   $logged->cancel ($id);
   ($success, my $status) = wait_for (sub { $logged->call ("dash_name.status", {}, $_[0]) });
   ok $success && $status->{structuredContent}{cancelled} == 1, "audit preserves cancellation";

   my @records = audit_records $file;
   $logged->close;
   ok +((stat $file)[2] & 0777) == 0600, "audit file is private";
   my @starts = grep $_->{event} eq "start", @records;
   my @ends = grep $_->{event} eq "end", @records;
   my %end = map { $_->{id} => $_ } @ends;
   ok @starts == @ends && @ends == keys %end
      && !(grep !$end{$_->{id}} || $end{$_->{id}}{duration} < 0
         || $_->{instance} ne "audit" || !$_->{pid} || !$_->{time} || !$_->{bytes}, @starts),
      "audit pairs completions with timed starts";
   my @echo = grep $_->{tool} eq "dash-name.echo", @starts;
   ok @echo == 2 && !(grep $end{$_->{id}}{status} ne "ok", @echo),
      "direct and wrapped alias calls have the same audit identity";
   ok scalar (grep $_->{method} eq "tools/list" && $_->{status} eq "ok", @ends),
      "native discovery is audited";
   ok scalar (grep $_->{tool} eq "http.fail" && $_->{status} eq "tool_error", @ends),
      "tool error is audited";
   ok scalar (grep $_->{method} eq "unknown" && $_->{status} eq "rpc_error", @ends),
      "RPC error is audited";
   ok scalar (grep $_->{tool} eq "http.challenge" && $_->{status} eq "input_required", @ends),
      "input challenge is audited";
   ok $end{$start->{id}}{status} eq "cancelled" && !$end{$start->{id}}{bytes}
      && (grep $_->{method} eq "notifications/cancelled" && $_->{status} eq "accepted", @ends),
      "cancellation and its notification are audited without a fabricated reply";
   my ($progress) = grep $_->{event} eq "notify" && $_->{notification} eq "notifications/progress", @records;
   ok $progress && $progress->{id} == $echo[0]{id}, "outgoing progress is correlated";
   ok !(grep {
      $full && $_->{bytes}
         ? !exists $_->{message} || length (AnyEvent::MCP::encode_json $_->{message}) != $_->{bytes}
         : exists $_->{message}
   } @records), "audit content mode and UTF-8 byte counts";
   ok $full
      ? $echo[0]{message}{params}{arguments}{value} eq $text
         && $echo[1]{message}{params}{name} eq "call-tool"
         && $canonical->encode ($end{$echo[0]{id}}{message}{result}) eq $canonical->encode ($echo)
         && $progress->{message}{params}{message} eq "Child working"
         && (grep $_->{tool} eq "http.challenge" && $_->{message}{params}{requestState} eq "opaque", @starts)
      : index (AnyEvent::MCP::encode_json (\@records), "audit private") < 0,
      "audit includes complete messages only when requested";
}

# The broker accepts underscore spellings for hyphenated aliases, without
# changing names returned by discovery or overriding an exact alias.
my $aliased = AnyEvent::MCP::Client::JSONL->new (
   command => [@command, "dash-name" => $command[-1]],
   env => { PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio" },
);
($success, $result) = wait_for (sub { $aliased->call ("list-tools", {broker => "dash_name"}, $_[0]) });
ok $success && tool_count ($result) == 4
   && !grep (!/\Adash-name\./, tool_names ($result)),
   "list-tools accepts an underscore alias but returns real tool names";
($success, $result) = wait_for (sub { $aliased->call ("dash_name.echo", {}, $_[0]) });
ok $success && $result->{structuredContent}{alias} eq "dash-name",
   "direct prefixed calls accept underscore aliases";
($success, $result) = wait_for (sub {
   $aliased->call ("call-tool", { name => "dash_name.echo" }, $_[0])
});
ok $success && $result->{structuredContent}{alias} eq "dash-name",
   "call-tool accepts underscore aliases";
$aliased->close;

my $exact = AnyEvent::MCP::Client::JSONL->new (
   command => [@command, "dash-name" => $command[-1], "dash_name" => $command[-1]],
   env => { PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio" },
);
($success, $result) = wait_for (sub { $exact->call ("dash_name.echo", {}, $_[0]) });
ok $success && $result->{structuredContent}{alias} eq "dash_name",
   "an exact underscore alias takes precedence over the hyphen fallback";
$exact->close;

# Two delayed HTTP peers must receive discovery concurrently.
my (%pending, %timers, %parallel);
my @delayed_servers;
for my $label (qw(first second)) {
   my $server = AnyEvent::MCP::Server::HTTP->new (
      auth => "none",
      on_http_request => sub {
         my ($server, $request, $reply) = @_;
         my $message = eval { AnyEvent::MCP::decode_json $request->{body} };
         my $method = $message->{method} // "";
         return 0 unless $method eq "server/discover" || $method eq "tools/list";

         my $group = $method eq "server/discover" ? "discover" : "tools";
         push @{$pending{$group}}, [$reply, $message->{id}, $label];
         $parallel{$group} = 1 if @{$pending{$group}} == 2;
         $timers{$group} ||= AnyEvent->timer (after => 0.15, cb => sub {
            for my $item (@{delete $pending{$group} || []}) {
               my ($send, $id, $name) = @$item;
               my $result = $group eq "discover"
                  ? { supportedVersions => ["2026-07-28"], capabilities => { tools => {} },
                      instructions => $name }
                  : { tools => [{ name => "echo", description => $name,
                      inputSchema => { type => "object" } }] };
               $result->{resultType} = "complete";
               $result->{_meta} = { "io.modelcontextprotocol/serverInfo" =>
                  { name => $name, version => "0" } };
               $send->(200, "OK", {}, AnyEvent::MCP::encode_json ({
                  jsonrpc => "2.0", id => $id, result => $result,
               }));
            }
            delete $timers{$group};
         });
         1
      },
   );
   $server->listen;
   push @delayed_servers, $server;
}
my $parallel_client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker",
      first => $delayed_servers[0]->url (0),
      second => $delayed_servers[1]->url (0)],
   env => { PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio" },
);
($success, $result) = wait_for (sub { $parallel_client->call ("discover-brokers", {}, $_[0]) });
ok $success && $parallel{discover}
   && $result->{structuredContent}{first} eq "first"
   && $result->{structuredContent}{second} eq "second",
   "discover-brokers contacts independent HTTP peers concurrently";
($success, $result) = wait_for (sub { $parallel_client->call ("list-tools", {}, $_[0]) });
my @remote = grep /\A(?:first|second)\./, tool_names ($result);
ok $success && $parallel{tools}
   && join (",", @remote) eq "first.echo,second.echo",
   "list-tools contacts peers concurrently but retains sorted tool order";
$parallel_client->close;
$_->close for @delayed_servers;

my $none_client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker", "--ask", "none",
      http => $http->url (0), "--bearer", "secret",
      child => $command[-1]],
   env => { PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio" },
);
($success, $result) = wait_for (sub { $none_client->call ("http.challenge", {}, $_[0]) });
ok $success && $result->{structuredContent}{response}{action} eq "decline",
   "broker --ask none auto-declines downstream elicitation requests";
($success, $result) = wait_for (sub {
   $none_client->call ("child.echo", { protected => 1 }, $_[0]);
});
ok $success && $result->{isError},
   "broker --ask none declines child permission requests without executing";
$none_client->close;

# --force-protocol applies to one downstream connection only and overrides
# a legacy server that reports an impossible 2024 version on this transport.
my ($forced_inits, $forced_discovers);
$http->{on_http_request} = sub {
   my ($server, $request, $reply) = @_;
   my $message = AnyEvent::MCP::decode_json $request->{body};
   ++$forced_discovers if $message->{method} eq "server/discover";
   return 0 unless $message->{method} eq "initialize";
   ++$forced_inits;
   $reply->(200, "OK", { "Content-Type" => "application/json" }, AnyEvent::MCP::encode_json ({
      jsonrpc => "2.0", id => $message->{id},
      result => {
         protocolVersion => "2024-11-05", capabilities => {},
         serverInfo => { name => "bad-version", version => "0" },
      },
   }));
   1;
};
my $force_client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker",
      legacy => $http->url (0), "--bearer", "secret", "--force-protocol", "2025-11-25",
      normal => $http->url (0), "--bearer", "secret"],
   env => { PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio" },
);
($success, $result) = wait_for (sub {
   $force_client->call ("legacy.echo", { forced => 1 }, $_[0]);
});
ok $success && $result->{structuredContent}{forced} && $forced_inits == 1
   && !$forced_discovers, "--force-protocol overrides legacy child response without modern discovery";
($success, $result) = wait_for (sub {
   $force_client->call ("normal.echo", { ordinary => 1 }, $_[0]);
});
ok $success && $result->{structuredContent}{ordinary} && $forced_discovers == 1,
   "force override is per downstream and does not affect normally negotiated peers";
$force_client->close;
delete $http->{on_http_request};

# Different fs configurations overlap without either being a subset.
# yama's nested fs namespace has the same definitions as alpha, in reverse order.
{
   my @servers;
   my @args;
   for my $prefix (qw(alpha beta gamma yama hidden)) {
      my $set = AnyEvent::MCP::Server::Toolset->new;
      my @names = $prefix eq "beta" ? qw(common read process different constraint hint write)
                : $prefix eq "gamma" ? qw(common dynamic)
                : qw(common read dynamic different constraint hint write);
      @names = reverse @names if $prefix eq "yama";
      for my $name (@names) {
         $set->tool (
            ($prefix eq "yama" ? "fs.$name" : $name),
            $name eq "different" && $prefix eq "beta" ? "Changed description" : "$name fixture",
            {
               type => "object",
               properties => { value => { type => $name eq "constraint" && $prefix eq "beta" ? "integer" : "string" } },
            },
            readonly => ($name eq "hint" && $prefix eq "beta" ? 1 : 0),
            sub { $_[0]->result ({ provider => $prefix }) },
         );
      }
      $set->tool (local => "local fixture", {}, sub { $_[0]->result ({}) }) if $prefix eq "yama";
      my $server = AnyEvent::MCP::Server::HTTP->new (toolsets => [$set], auth => "none");
      $server->listen;
      push @servers, $server;
      push @args, $prefix => $server->url (0), ($prefix eq "hidden" ? "--hidden" : ());
   }
   my $overlap = AnyEvent::MCP::Client::JSONL->new (
      command => [$^X, "-Ilib", "bin/mcp-multibroker", @args],
      env => { PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio" },
   );

   ($success, $result) = wait_for (sub { $overlap->call ("list-tools", {}, $_[0]) });
   my $text = tool_text ($result);
   my %listed = map { $_ => 1 } tool_names ($result);
   ok $success && $text =~ /Identical complete tool sets \(interchange prefixes\): alpha, yama\.fs\./
      && $text !~ /^yama\.fs\./m && $listed{"yama.local"},
      "complete nested namespace equivalence ignores order, not unrelated tools";
   ok $text =~ /Shared definitions \(next 1; interchange prefixes\): alpha, beta, gamma\.\n\nalpha\.common\n/
      && $text =~ /Shared definitions \(next 2; interchange prefixes\): alpha, beta\.\n\nalpha\.read\n(?:  [^\n]*\n)+\nalpha\.write\n/
      && $text =~ /Shared definitions \(next 1; interchange prefixes\): alpha, gamma\.\n\nalpha\.dynamic\n/
      && !$listed{"beta.common"} && !$listed{"gamma.common"} && !$listed{"beta.read"}
      && !$listed{"beta.write"} && !$listed{"gamma.dynamic"},
      "non-subset overlaps and strict subsets are partitioned by provider set";
   ok $listed{"alpha.dynamic"} && $listed{"beta.process"},
      "unique configuration-specific definitions remain available";
   ok $listed{"alpha.different"} && $listed{"beta.different"}
      && $listed{"alpha.constraint"} && $listed{"beta.constraint"}
      && $listed{"alpha.hint"} && $listed{"beta.hint"},
      "different descriptions, argument schemas and annotations prevent equivalence";
   ok $text !~ /\bhidden\b.*(?:interchange prefixes|alpha|beta|gamma|yama\.fs)/m
      && !$listed{"hidden.common"} && $text !~ /interchange prefixes\):[^\n]*\bhidden\b/,
      "hidden namespace not exposed by equivalence";
   ok scalar (grep /^Identical complete tool sets/, split /\n/, $text) == 1,
      "complete equivalence stated only once";

   ($success, $result) = wait_for (sub { $overlap->call ("search-tools", { query => "read" }, $_[0]) });
   $text = tool_text ($result);
   ok $success && tool_count ($result) == 1 && (tool_names ($result))[0] eq "alpha.read"
      && $text =~ /Identical complete tool sets \(interchange prefixes\): alpha, yama\.fs\./
      && $text =~ /Shared definitions \(next 1; interchange prefixes\): alpha, beta\./
      && $text !~ /interchange prefixes\):[^\n]*gamma/,
      "search distinguishes complete equivalence from matching subset";
   ($success, $result) = wait_for (sub { $overlap->call ("search-tools", { query => "yama" }, $_[0]) });
   $text = tool_text ($result);
   ok $success && $text =~ /Identical complete tool sets \(interchange prefixes\): alpha, yama\.fs\./
      && $text =~ /^alpha\.read$/m && $text =~ /^yama\.local$/m,
      "search still matches names of equivalent nested providers";
   ($success, $result) = wait_for (sub { $overlap->call ("search-tools", { query => "read", broker => "beta" }, $_[0]) });
   ok $success && tool_count ($result) == 1 && (tool_names ($result))[0] eq "beta.read"
      && tool_text ($result) !~ /interchange prefixes/,
      "explicit broker search is not expanded to other brokers";
   ($success, $result) = wait_for (sub { $overlap->call ("list-tools", { broker => "hidden" }, $_[0]) });
   ok $success && (grep $_ eq "hidden.read", tool_names ($result))
      && tool_text ($result) !~ /interchange prefixes/,
      "explicit hidden broker listing remains unchanged";
   ($success, $result) = wait_for (sub { $overlap->call ("list-tools", { broker => "yama", name => "fs.read" }, $_[0]) });
   ok $success && tool_text ($result) =~ /^yama\.fs\.read\n/ && tool_schema ($result)->{properties}{value}{type} eq "string",
      "exact nested tool detail remains unchanged";
   ($success, $result) = wait_for (sub { $overlap->tools ($_[0]) });
   my %names = map { $_->{name} => 1 } @$result;
   ok $success && $names{"alpha.read"} && $names{"beta.read"} && $names{"yama.fs.read"} && !$names{"hidden.read"},
      "native tools/list still forwards each visible qualified definition";
   ($success, $result) = wait_for (sub { $overlap->call ("call-tool", { name => "yama.fs.read" }, $_[0]) });
   ok $success && $result->{structuredContent}{provider} eq "yama",
      "equivalent nested prefix routes to the requested provider";
   $overlap->close;
   $_->close for @servers;
}

my $bulk = AnyEvent::MCP::Server::Toolset->new;
$bulk->tool (huge => "elephant\nSecond description line", {
   type => "object", required => ["payload"], properties => {
      payload => { type => "string", description => "elephant " . ("z" x 20000) },
      mode => { enum => ["quick", "thorough"], default => "quick" },
      items => { type => "array", items => { type => "integer" }, minItems => 1, maxItems => 20 },
      selector => { anyOf => [{ type => "string" }, { type => "integer" }] },
      headers => { type => "object", additionalProperties => { type => "string" } },
      timeout => { type => "number", minimum => 1, maximum => 300, default => 30,
         description => "Time to wait" },
      substitute => {
         type => "object", required => ["pattern", "replacement"],
         additionalProperties => Types::Serialiser::false,
         properties => {
            pattern => { type => "string", maxLength => 512, description => "Match pattern" },
            replacement => { type => "string", maxLength => 512, description => "Replacement" },
         },
      },
   },
}, sub { $_[0]->result ({}) });
for my $i (0 .. 24) {
   $bulk->tool (sprintf ("heavy%02d", $i), "heavy", {
      type => "object", properties => {
         payload => { type => "string", description => "heavy " . ("q" x 3700) },
      },
   }, sub { $_[0]->result ({}) });
}
for my $i (0 .. 3) {
   $bulk->tool (sprintf ("same%02d", $i), "samecase", {
      type => "object", properties => {
         workdir => {
            type => "integer", minimum => $i == 2 ? 2 : 1,
            description => "Workdir ID",
         },
         reason => {
            type => "string", description => $i == 3 ? "Different reason" : "Why access needed",
         },
      },
   }, sub { $_[0]->result ({}) });
}
for my $i (0 .. 5) {
   $bulk->tool (sprintf ("path%02d", $i), "pathcase", {
      type => "object",
      properties => {
         path => { type => "string",
            ($i == 1 ? () : (description => "Search root; omitted/empty = .")) },
      },
      ($i == 1 || $i >= 4 ? (required => ["path"]) : ()),
   }, sub { $_[0]->result ({}) });
}
for my $i (0 .. 29) {
   $bulk->tool (sprintf ("widget%02d", $i), $i == 29 ? "needle needle needle" : "needle",
      { type => "object" }, sub { $_[0]->result ({}) });
}
my $bulk_server = AnyEvent::MCP::Server::HTTP->new (toolsets => [$bulk], auth => "none");
$bulk_server->listen;
my $bulk_client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker", bulk => $bulk_server->url (0), "bulk-copy" => $bulk_server->url (0)],
   env => { PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio" },
);
($success, $result) = wait_for (sub { $bulk_client->call ("search-tools", { query => "needle" }, $_[0]) });
ok $success && tool_count ($result) == 25 && tool_text ($result) =~ /5 more matching tool definitions/
   && tool_text ($result) =~ /Identical complete tool sets \(interchange prefixes\): bulk, bulk-copy\./,
   "search returns 25 distinct definitions and reports 5 more despite equivalent brokers";
my @ranked_names = tool_names ($result);
ok $ranked_names[0] eq "bulk.widget29"
   && $ranked_names[1] eq "bulk.widget00" && $ranked_names[24] eq "bulk.widget23",
   "BM25 rewards term frequency and breaks equal scores by tool name";
($success, $result) = wait_for (sub { $bulk_client->call ("search-tools", { query => "elephant" }, $_[0]) });
my $large = tool_text ($result);
ok $success && tool_count ($result) == 1 && $large =~ /^bulk\.huge$/m
   && $large =~ /  payload!: string -- elephant z{20000}/
   && $large =~ /  mode: any enum\("quick" \| "thorough"\) = "quick"/
   && $large =~ /  items: integer\[\] items=1\.\.20/
   && $large =~ /  selector: anyOf\(string \| integer\)/
   && $large =~ /  headers: \{string: string, \.\.\.\}/
   && $large =~ /  timeout: number 1\.\.300 = 30 -- Time to wait/
   && $large =~ /    pattern!: string len<=512 -- Match pattern/
   && $large =~ /    replacement!: string len<=512 -- Replacement/
   && $large =~ /  elephant\n  Second description line/
   && length $large > 20000, "complete nested maps, bounds, descriptions, and values without truncation";
($success, $result) = wait_for (sub {
   $bulk_client->call ("list-tools", { broker => "bulk", name => "huge" }, $_[0]);
});
ok $success && !exists $result->{structuredContent}
   && length (tool_schema ($result)->{properties}{payload}{description}) > 20000,
   "retrieve one complete oversized schema without JSON in structuredContent";
($success, $result) = wait_for (sub { $bulk_client->call ("search-tools", { query => "heavy" }, $_[0]) });
my $heavy = tool_text ($result);
ok $success && tool_count ($result) == 25 && !exists $result->{structuredContent},
   "large search retains all 25 ranked candidates";
ok length $heavy < 7000 && length $heavy > 3700,
   "repeated large schemas are replaced with references, without truncating first occurrence";
ok $heavy =~ /  payload: string -- heavy q{3700}/
   && $heavy =~ /  payload: <as before>/
   && $heavy !~ /schema_omitted|annotations|retrieve.*list-tools/,
   "complete first description and subsequent identical parameter references retained";
($success, $result) = wait_for (sub { $bulk_client->call ("list-tools", { broker => "bulk" }, $_[0]) });
my $list = tool_text ($result);
ok $list =~ /bulk\.path00\n  path: string -- Search root; omitted\/empty = \.\n/,
   "first path description is emitted";
ok $list =~ /bulk\.path01\n  path!: string\n/,
   "required parameter without description replaces previous description state";
ok $list =~ /bulk\.path02\n  path: string -- Search root; omitted\/empty = \.\n/,
   "description reappearing after an undescribed parameter is not suppressed";
ok $list =~ /bulk\.path03\n  path: <as before>\n/,
   "unchanged optional parameter reuses preceding full signature";
ok $list =~ /bulk\.path04\n  path!: string\n/,
   "requiredness change forces full signature even with identical property schema";
ok $list =~ /bulk\.path05\n  path!: <as before>\n/,
   "unchanged required parameter reuses preceding full signature";
ok $success && $list =~ /bulk\.same00\n  reason: string -- Why access needed\n  workdir: integer >=1 -- Workdir ID\n/,
   "first occurrence of a parameter shows its entire schema";
ok $list =~ /bulk\.same01\n  reason: <as before>\n  workdir: <as before>\n/,
   "identical parameter schema is replaced by an explicit reference";
ok $list =~ /bulk\.same02\n  reason: <as before>\n  workdir: integer >=2\n/,
   "changed constraint forces full signature but identical description stays omitted";
ok $list =~ /bulk\.same03\n  reason: string -- Different reason\n  workdir: integer >=1\n/,
   "changed description appears and reverted constraint forces full signature";
($success, $result) = wait_for (sub { $bulk_client->call ("search-tools", { query => "samecase" }, $_[0]) });
ok $success && tool_count ($result) == 4
   && tool_text ($result) =~ /  reason: <as before>/
   && tool_text ($result) =~ /  workdir: <as before>/,
   "search-tools uses the same response-local parameter compression";
($success, $result) = wait_for (sub { $bulk_client->call ("list-tools", { broker => "bulk" }, $_[0]) });
ok $success && tool_text ($result) =~ /bulk\.same00\n  reason: string -- Why access needed\n/,
   "each discovery response starts with fresh parameter state";
($success, $result) = wait_for (sub {
   $bulk_client->call ("list-tools", { broker => "bulk", name => "missing" }, $_[0]);
});
ok $success && tool_text ($result) eq "No tools.", "unknown single tool returns empty result";
($success, $result) = wait_for (sub { $bulk_client->call ("list-tools", { name => "huge" }, $_[0]) });
ok $success && $result->{isError}, "single-tool lookup requires broker";
$bulk_client->close;
$bulk_server->close;

$http->close;

my $pure_stdio = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-multibroker", child => $command[-1]],
   env => {
      PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio",
      XDG_CONFIG_HOME => "$dir/stdio_config",
   },
);
($success, $result) = wait_for (sub { $pure_stdio->tools ($_[0]) });
ok $success && @$result == 9, "broker with only stdio children";
ok !-e "$dir/stdio_config", "pure stdio broker reads no global configuration";
$pure_stdio->close;


# Test named bind configuration and command-line precedence with ephemeral ports.
for my $cli (1, 0) {
   my $probe = IO::Socket::INET->new (
      LocalAddr => "127.0.0.1", LocalPort => 0, Proto => "tcp", Listen => 1,
   ) or die "allocate test port: $!\n";
   my $port = $probe->sockport;
   close $probe;
   my @auth_options = $cli ? ("--token", "upstream-first", "--token", "upstream-second") : ();
   File::Path::mkpath ("$dir/http_config/$cli/anyevent-mcp", 0, 0700);
   write_file "$dir/http_config/$cli/anyevent-mcp/global.ini",
      "[instance default]\nbind = " . ($cli ? "127.0.0.2:$port" : "127.0.0.1:$port") . "\n"
      . ($cli ? "" : "\n[global]\nuser.alice=1\n");
   chmod 0600, "$dir/http_config/$cli/anyevent-mcp/global.ini" or die "chmod: $!";
   my ($url, $url_error, $alice_url);
   {
      local $ENV{XDG_CONFIG_HOME} = "$dir/http_config/$cli";
      my $cv = AnyEvent::Util::run_cmd (
         [$^X, "-Ilib", "bin/mcp-multibroker", @auth_options, ($cli ? ("--bind=127.0.0.1:$port", "--print-url") : "--print-url=default")],
         ">" => \$url, "2>" => \$url_error,
      );
      $cv->recv == 0 or die "multibroker --print-url: $url_error\n";
      unless ($cli) {
         $cv = AnyEvent::Util::run_cmd (
            [$^X, "-Ilib", "bin/mcp-multibroker", "--print-url=alice"],
            ">" => \$alice_url, "2>" => \$url_error,
         );
         $cv->recv == 0 or die "multibroker --print-url=alice: $url_error\n";
         $alice_url =~ s/\s+# user [^\n]*\n?\z//;
      }
   }
   chomp $url;
   $url =~ s/\s+# user [^\n]*\z//;
   my $pid;
   END { kill TERM => $pid if $pid }
   my $server_cv;
   my ($stdout, $stderr);
   {
      local %ENV = (
         %ENV,
         PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "",
         XDG_CONFIG_HOME => "$dir/http_config/$cli",
      );
      $server_cv = AnyEvent::Util::run_cmd (
         [$^X, "-Ilib", "bin/mcp-multibroker", @auth_options,
          "--audit-log", "$dir/http-audit-$cli",
          ($cli ? ("--bind=127.0.0.1:$port") : ("--ask", "none", "--auto-allow", "user=default")),
          child => $command[-1], ($cli ? () : "--guard")],
         "<" => "/dev/null", ">" => \$stdout, "2>" => \$stderr, '$$' => \$pid, close_all => 1,
      );
   }
   $server_cv->cb (sub { undef $pid });
   my $http_failures = 0;
   my $http_diag = sub {
      my ($step, $value) = @_;
      ++$http_failures;
      print STDERR "multibroker HTTP cli=$cli $step: ", AnyEvent::MCP::encode_json ($value), "\n";
   };
   ok $url =~ m{\Ahttp://127\.0\.0\.1:}, "--bind overrides configured address"
      if $cli;
   my ($printed_port, $path) = $url =~ m{\Ahttp://127\.0\.0\.1:([0-9]+)(/.*)\z};
   $printed_port == $port or die "--print-url returned wrong port\n";
   my $socket;
   my $deadline = Time::HiRes::time + 120;
   while (Time::HiRes::time < $deadline) {
      $socket = IO::Socket::INET->new (PeerAddr => "127.0.0.1", PeerPort => $port, Proto => "tcp", Timeout => 1);
      last if $socket;
      Time::HiRes::sleep (0.02);
   }
   $socket or die "CORS test socket: $!\n";
   print {$socket}
      "OPTIONS $path HTTP/1.1\r\nHost: localhost\r\n"
      . "Origin: http://localhost:5001\r\n"
      . "Access-Control-Request-Method: POST\r\n"
      . "Access-Control-Request-Headers: content-type,authorization\r\n\r\n";
   my $preflight;
   {
      local $/ = "\r\n\r\n";
      $preflight = <$socket>;
   }
   close $socket;
   my $allowed = "*";
   my $preflight_ok = $preflight =~ /HTTP\/1\.1 204/
      && $preflight =~ /^Access-Control-Allow-Origin: \Q$allowed\E\r?$/m;
   ok $preflight_ok, "CORS preflight allows any origin by default";
   $http_diag->("preflight", $preflight) unless $preflight_ok;
   my $web = AnyEvent::MCP::Client::HTTP->new (url => $url);
   ($success, $result) = wait_for (sub { $web->call ("child.echo", { web => 1 }, $_[0]) });
   my $http_ok = $success && $result->{structuredContent}{web};
   ok $http_ok, ($cli ? "CLI bind overrides named bind; cookie URL works" : "named bind works; cookie URL works");
   $http_diag->("cookie", [$success, $result]) unless $http_ok;
   $web->close;
   my ($clean, $token) = $url =~ m{\A(https?://[^/]+/)([^/]+)/\z};
   $web = AnyEvent::MCP::Client::HTTP->new (url => $clean, bearer => $token);
   ($success, $result) = wait_for (sub { $web->call ("child.echo", { bearer => 1 }, $_[0]) });
   $http_ok = $success && $result->{structuredContent}{bearer};
   ok $http_ok, "same token authenticates clean URL as bearer";
   $http_diag->("bearer", [$success, $result]) unless $http_ok;
   $web->close;
   if ($cli) {
      $web = AnyEvent::MCP::Client::HTTP->new (url => $clean, bearer => "upstream-second");
      ($success, $result) = wait_for (sub { $web->call ("child.echo", { alternate => 1 }, $_[0]) });
      $http_ok = $success && $result->{structuredContent}{alternate};
      ok $http_ok, "second upstream --token authenticates";
      $http_diag->("second token", [$success, $result]) unless $http_ok;
      $web->close;
   } else {
      $web = AnyEvent::MCP::Client::HTTP->new (url => $url);
      ($success, $result) = wait_for (sub {
         $web->call ("call-tool", { name => "child.status" }, $_[0]);
      });
      ok $success && exists $result->{structuredContent}{cancelled},
         "user-only allowance covers other guarded tools through call-tool";
      ($success, $result) = wait_for (sub {
         $web->call ("child.echo", { protected => 1 }, $_[0]);
      });
      ok $success && $result->{isError} && $result->{content}[0]{text} =~ /denied/i,
         "guard allowance does not approve downstream permission requests";
      $web->close;
      $web = AnyEvent::MCP::Client::HTTP->new (url => $alice_url);
      ($success, $result) = wait_for (sub { $web->call ("child.echo", {}, $_[0]) });
      ok $success && $result->{isError} && $result->{content}[0]{text} =~ /denied/i,
         "guard allowance does not match another authenticated user";
      ($success, $result) = wait_for (sub {
         $web->call ("child.echo", {}, $_[0], _meta => { "anyevent-mcp/user" => "global:default" });
      });
      ok $success && $result->{isError} && $result->{content}[0]{text} =~ /denied/i,
         "untrusted upstream cannot assert a different user to get automatic approval";
      $web->close;
   }
   if ($cli) {
      my $file = "$dir/http-audit-$cli";
      rename $file, "$file.old" or die "rotate audit log: $!";
      mkdir $file or die "mkdir: $!";
      kill HUP => $pid or die "SIGHUP: $!";

      my $tick;
      wait_for (sub {
         my ($done) = @_;
         $tick = AE::timer 0, .02, sub {
            return unless $stderr =~ /audit log \Q$file\E: reopen:/;
            undef $tick;
            $done->();
         };
      });
      $web = AnyEvent::MCP::Client::HTTP->new (url => $url);
      ($success, $result) = wait_for (sub { $web->call ("child.echo", { rotated => 1 }, $_[0]) });
      my @old = audit_records "$file.old";
      ok $success && $result->{structuredContent}{rotated} && $old[-1]{tool} eq "child.echo"
         && $old[-1]{event} eq "end" && $old[-1]{status} eq "ok",
         "failed HUP reopen retains old audit log";
      rmdir $file or die "rmdir: $!";
      kill HUP => $pid or die "SIGHUP: $!";
      wait_for (sub {
         my ($done) = @_;
         $tick = AE::timer 0, .02, sub {
            return unless -f $file;
            undef $tick;
            $done->();
         };
      });
      ($success, $result) = wait_for (sub { $web->call ("child.echo", { reopened => 1 }, $_[0]) });
      my @new = audit_records $file;
      ok $success && $result->{structuredContent}{reopened} && $new[-1]{status} eq "ok"
         && $new[-1]{tool} eq "child.echo" && $new[0]{id} > $old[-1]{id} && $new[0]{pid} == $old[-1]{pid},
         "HUP reopens audit log without resetting request identities";
      ok +(stat $file)[2] % 01000 == 0600 && scalar (audit_records "$file.old") == @old,
         "rotation creates a private file and stops writing the old log";
      $web->close;
   }
   ok -f "$dir/http_config/$cli/anyevent-mcp/global.ini", "default HTTP startup stores its master secret";
   kill TERM => $pid if $pid;
   my ($ended, $exit) = wait_for (sub {
      my ($done) = @_;
      $server_cv->cb (sub { undef $pid; $done->(1, $_[0]->recv) });
   });
   ok !$stdout, "HTTP broker startup keeps stdout empty";
   my @audit = audit_records "$dir/http-audit-$cli";
   ok scalar (grep $_->{event} eq "end" && $_->{tool} eq "child.echo" && $_->{status} eq "ok", @audit),
      "HTTP broker audits successful calls";
   unless ($cli) {
      my @alice = grep $_->{event} eq "end" && $_->{user} eq "global:alice"
         && $_->{tool} eq "child.echo", @audit;
      ok @alice == 2 && !(grep $_->{status} ne "tool_error", @alice),
         "HTTP audit records authenticated principal even with spoofed delegation";
   }
   print STDERR "multibroker HTTP cli=$cli server exit=$exit stderr: ",
      AnyEvent::MCP::encode_json (substr ($stderr // "", 0, 4096)), "\n" if $http_failures;
}
