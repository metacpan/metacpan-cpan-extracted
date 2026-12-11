use common::sense;
use AnyEvent::MCP ();
use Test::More;
# These tests and their subprocesses connect to private loopback listeners.
BEGIN { delete $ENV{http_proxy} }
use AnyEvent ();
use AnyEvent::MCP::Server::Permissions ();
use AnyEvent::MCP::Permissions::Ask ();
use AnyEvent::MCP::Server::HTTP ();
use AnyEvent::MCP::Server ();
use AnyEvent::MCP::Server::Toolset ();
use AnyEvent::MCP::Client::HTTP ();
use File::Temp ();

sub wait_for {
   my ($start) = @_;
   my $cv = AnyEvent->condvar;
   my $timer = AnyEvent->timer (after => 30, cb => sub { die "Permission test timeout\n" });
   $start->(sub { $cv->send ([@_]) });
   @{$cv->recv}
}

sub offer { AnyEvent::MCP::Server::Permissions->offer ($_[0], 1) }

my $dir = File::Temp::tempdir (CLEANUP => 1);
local $ENV{XDG_CONFIG_HOME} = $dir;
my $slash_name = AnyEvent::MCP::Server::Permissions->new (name => "fs-a/b");
my $percent_name = AnyEvent::MCP::Server::Permissions->new (name => "fs-a%2Fb");
like $slash_name->{file}, qr!fs-a%2Fb\.ini\z!,
   "slash in arbitrary permission-rule namespace is escaped for the filename";
isnt $slash_name->{file}, $percent_name->{file},
   "arbitrary permission-rule names with slash and literal percent remain distinct";

my $graph = { read => [], write => ["read"], all => ["write"] };
sub with_dim {
   my ($request, $name, $value, $choices) = @_;
   +{ %$request, dimensions => {
      %{$request->{dimensions} || {}},
      $name => {
         %{$request->{dimensions}{$name}},
         value => $value,
         choices => defined $choices ? $choices : [{ label => "any", match => "^" }],
      },
   } }
}

my $request = {
   action => "read",
   dimensions => { subject => {
      label => "File", value => "/one/file",
      choices => [
         { label => "file", match => "/one/file" },
         { label => "directory", match => "^/one/" },
      ],
   } },
   sandbox_grants => ["write"], reason => "read the file",
};
my $p = AnyEvent::MCP::Server::Permissions->new (sandbox_grants => $graph);
is_deeply $p->check ({ %$request, dimension_order => ["subject"] })->{request}{dimension_order},
   ["subject"], "permission engine forwards optional display order without changing dimensions";
for my $bad (["unknown"], ["subject", "subject"], ["subject", {}], "subject") {
   eval { $p->check ({ %$request, dimension_order => $bad }) };
   like $@, qr/Invalid permission dimension order/,
      "permission engine rejects unknown, duplicate or malformed dimension ordering";
}
ok !-e "$dir/anyevent-mcp", "unnamed permissions access no configuration";
ok keys (%{$p->closure (["all"])}) == 3, "capability implication closure";

my $host_p = AnyEvent::MCP::Server::Permissions->new (
   file => "$dir/host-rules.ini", sandbox_grants => $graph,
);
{
   my $file = "$dir/unicode-rules.ini";
   my $policy = AnyEvent::MCP::Server::Permissions->new (file => $file, sandbox_grants => $graph);
   $policy->save ([{ decision => "allow", action => "read", "sandbox-grants" => "read",
      "match.subject" => "\x{e4}\x{1f431}" }]);
   my $loaded = AnyEvent::MCP::Server::Permissions->new (file => $file, sandbox_grants => $graph);
   is $loaded->rules->[0]{"match.subject"}, "\x{e4}\x{1f431}",
      "permission rules round-trip Unicode via shared UTF-8 loader/saver";
   my $lock = AnyEvent::MCP::file_lock $file;
   AnyEvent::MCP::file_replace $file, "[rule]\ndecision = allow\naction = read\nmatch.subject = \xff\n";
   close $lock;
   eval { $loaded->rules };
   like $@, qr/UTF-8/i,
      "invalid UTF-8 permission rules fail rather than granting authority";
}
my $host_request = {
   action => "read", sandbox_grants => ["read"], reason => "read remote files",
   dimensions => {
      host => {
         label => "Host", value => "remote alpha",
         choices => [
            { label => "This host", match => "remote alpha" },
            { label => "All hosts", match => "^" },
         ],
      },
      workdir => {
         label => "Workdir", value => "/work",
         choices => [
            { label => "This configured workdir", match => "/work" },
            { label => "Any configured workdir", match => "^" },
         ],
      },
   },
};
my $host_prepared = $host_p->check ($host_request)->{request};
my $host_decision = { decision => "allow-always", sandbox_grants => ["read"], scopes => { host => "#1", workdir => "#0" } };
$host_p->resolve ($host_request, { request => $host_prepared, decision => $host_decision });
my $second_host = with_dim ($host_request, "host", "remote beta", [
   { label => "This host", match => "remote beta" },
   { label => "All hosts", match => "^" },
]);
is $host_p->check ($second_host)->{decision}, "allow",
   "all-host rule matches the same workdir on another remote host";
my $local_request = with_dim ($host_request, "host", "local", [
   { label => "This host", match => "local" },
   { label => "All hosts", match => "^" },
]);
is $host_p->check ($local_request)->{decision}, "allow",
   "all-host workdir rule also matches local execution";
is $host_p->check (with_dim ($second_host, "workdir", "/other"))->{decision}, "ask",
   "all-host choice does not broaden an exact workdir scope";
$host_p->save ([{ decision => "allow", action => "read",
   "match.host" => "remote alpha", "match.workdir" => "/work", "sandbox-grants" => "read" }]);
is $host_p->check ($second_host)->{decision}, "ask",
   "exact-host rule does not grant authority on another remote host";
is $host_p->check ($local_request)->{decision}, "ask",
   "remote host-specific rule does not grant authority locally";
$host_p->save ([{ decision => "allow", action => "read",
   "match.workdir" => "/work", "sandbox-grants" => "read" }]);
is $host_p->check ($second_host)->{decision}, "allow",
   "old workdir-only rules remain valid across remote hosts";
is $host_p->check ($local_request)->{decision}, "allow",
   "old workdir-only rules still apply locally";
$host_p->save ([{ decision => "allow", action => "read",
   "match.host" => "local", "match.workdir" => "/work", "sandbox-grants" => "read" }]);
is $host_p->check ($second_host)->{decision}, "ask",
   "new local host-specific rule does not grant access remotely";
is $host_p->check ($local_request)->{decision}, "allow",
   "new local host-specific rule applies to local workdir";

# Preferences are independent of rule matching, order, and expiry.
my $pref = AnyEvent::MCP::Server::Permissions->new (
   file => "$dir/pref-rules.ini", sandbox_grants => $graph,
);
my $pref_request = with_dim ($host_request, "subject", "command one", [
   { id => "exact", label => "Exact command", match => "command one" },
   { id => "prefix", label => "Command prefix", match => "^command " },
   { id => "any", label => "Any command", match => "^" },
]);
$pref_request = { %$pref_request, dimensions => {
   %{$pref_request->{dimensions}},
   subject => { %{$pref_request->{dimensions}{subject}}, label => "Command" },
   host => { label => "Host", value => "remote alpha", choices => [
      { id => "exact", label => "This host", match => "remote alpha" },
      { id => "any", label => "All hosts", match => "^" },
   ] },
   workdir => { label => "Workdir", value => "/work", choices => [
      { id => "exact", label => "This workdir", match => "/work" },
      { id => "any", label => "Any workdir", match => "^" },
   ] },
} };
my $prepared_pref = $pref->check ($pref_request)->{request};
ok !exists $prepared_pref->{dimensions}{subject}{default}, "fresh profile uses first choice";
is $prepared_pref->{lifetime_default}, "indefinite", "fresh profile starts indefinite";
my $decision_pref = {
   decision => "allow-always", sandbox_grants => ["read"],
   scopes => { host => "exact", workdir => "any", subject => "prefix" }, lifetime => "3600",
};
$pref->resolve ($pref_request, { request => $prepared_pref, decision => $decision_pref });
my $new_pref_request = with_dim ($pref_request, "subject", "different command two", [
   { id => "any", label => "Any command", match => "^" },
   { id => "exact", label => "Exact command", match => "different command two" },
   { id => "prefix", label => "Command prefix", match => "^different command " },
]);
$new_pref_request = with_dim ($new_pref_request, "host", "remote beta", [
   { id => "exact", label => "This host", match => "remote beta" },
   { id => "any", label => "All hosts", match => "^" },
]);
$new_pref_request->{dimensions}{subject}{default} = "different command two";
$pref = AnyEvent::MCP::Server::Permissions->new (file => "$dir/pref-rules.ini", sandbox_grants => $graph);
is $pref->check ($new_pref_request)->{decision}, "ask", "preferences do not authorize another command";
my $remembered = $pref->check ($new_pref_request)->{request};
is $remembered->{dimensions}{subject}{default}, "^different command ",
   "stable choice ID selects a new matcher despite reordered choices and application default";
is $remembered->{dimensions}{host}{default}, "remote beta", "exact host preference transfers to a new host";
is $remembered->{dimensions}{workdir}{default}, "^", "workdir preference is independent";
is $remembered->{lifetime_default}, "3600", "one-hour lifetime survives reopening";
is $new_pref_request->{dimensions}{subject}{default}, "different command two", "request remains unmodified";
my $without_prefix = with_dim ($new_pref_request, "subject", "different command two", [
   { id => "exact", label => "Exact command", match => "different command two" },
   { id => "any", label => "Any command", match => "^" },
]);
is $pref->check ($without_prefix)->{request}{dimensions}{subject}{default}, "different command two",
   "unavailable preference falls back to application default";
my $pref_rules = $pref->rules;
$pref->save ([map { +{ %$_, expires => 0 } } @$pref_rules]);
is_deeply $pref->rules, [], "expired authorization is removed";
$pref->save ($pref->rules);
is $pref->check ($new_pref_request)->{request}{dimensions}{subject}{default}, "^different command ",
   "preferences survive expiry and pruning";
is $pref->check ($new_pref_request)->{request}{lifetime_default}, "3600", "lifetime survives pruning";
my $pending_pref = $pref->check ($new_pref_request)->{request};
my $single_pref = with_dim ({ %$new_pref_request, action => "write" }, "subject", "different command two", [
   { id => "exact", label => "Exact command", match => "different command two" },
]);
$single_pref->{dimensions}{subject}{default} = "different command two";
my $single_prepared = $pref->check ($single_pref)->{request};
my $single_decision = {
   decision => "deny-always", scopes => { host => "any", workdir => "exact" }, lifetime => "900",
};
$pref->resolve ($single_pref, { request => $single_prepared, decision => $single_decision });
$remembered = $pref->check ($new_pref_request)->{request};
is $remembered->{dimensions}{subject}{default}, "^different command ", "implicit single choice does not overwrite preference";
is $remembered->{lifetime_default}, "900", "later rule replaces lifetime preference";
is $pref->resolve ($new_pref_request, { request => $pending_pref,
   decision => { decision => "allow-once", sandbox_grants => ["read"] } })->{decision}, "allow",
   "concurrent preference changes do not invalidate a pending approval";
$pref->save ([]);
is $pref->check ($new_pref_request)->{request}{lifetime_default}, "900", "deleting all rules preserves preferences";
{
   my $file = "$dir/readonly-pref.ini";
   my $policy = AnyEvent::MCP::Server::Permissions->new (file => $file, sandbox_grants => $graph);
   for my $readonly (1, 0) {
      {
         my $lock = AnyEvent::MCP::file_lock $file;
         AnyEvent::MCP::file_save $file, "[preferences]\nreadonly = $readonly\nchoice.subject = prefix\nlifetime = 3600\n";
      }
      my $prepared = $policy->check ($pref_request)->{request};
      is $prepared->{dimensions}{subject}{default}, "^command ", "readonly=$readonly uses stored scope default";
      is $prepared->{lifetime_default}, "3600", "readonly=$readonly uses stored lifetime";
      my $decision = {
         decision => "allow-always", sandbox_grants => ["read"],
         scopes => { host => "any", workdir => "exact", subject => "exact" }, lifetime => "900",
      };
      $policy->resolve ($pref_request, { request => $prepared, decision => $decision });
      is_deeply [@{$policy->rules->[0]}{qw(match.host match.workdir match.subject)}], ["^", "/work", "command one"],
         "readonly=$readonly saves the selected authorization normally";
      is $policy->check ($pref_request)->{decision}, "allow", "readonly=$readonly rule grants access";
      $policy->save ([]);
      my $next = $policy->check ($new_pref_request)->{request};
      is $next->{dimensions}{subject}{default}, $readonly ? "^different command " : "different command two",
         "readonly=$readonly controls updating the selected scope kind";
      is $next->{dimensions}{host}{default}, $readonly ? undef : "^",
         "readonly=$readonly controls remembering a previously unset dimension";
      is $next->{lifetime_default}, $readonly ? "3600" : "900",
         "readonly=$readonly controls updating lifetime";
      like AnyEvent::MCP::file_load ($file), qr/^readonly\s*=\s*$readonly$/m,
         "readonly=$readonly flag survives saving and deleting rules";
   }
}
for my $ids (["bad id", "other"], ["same", "same"]) {
   eval { $pref->check (with_dim ($pref_request, "subject", "command one", [
      { id => $ids->[0], label => "Exact", match => "command one" },
      { id => $ids->[1], label => "Any", match => "^" },
   ])) };
   like $@, qr/Invalid or duplicate permission choice ID/, "malformed or duplicate choice ID rejected";
}

my $grant = $p->check ($request);
ok $grant->{decision} eq "ask", "default asks";
ok join (",", @{$grant->{request}{sandbox_grant_choices}}) eq "all,read,write", "offered all sandbox_grants";
my $prepared = $grant->{request};
my $decision = { decision => "allow-once", sandbox_grants => ["read"] };
$grant = $p->resolve ($request, { request => $prepared, decision => $decision });
ok $grant->{decision} eq "allow" && join (",", @{$grant->{sandbox_grants}}) eq "read", "reduced one-time grant";
ok $p->check ($request)->{decision} eq "ask", "one-time grant not saved";

my $broader = $p->resolve ($request, { request => $prepared, decision => { decision => "allow-once", sandbox_grants => ["all"] } });
ok join (",", @{$broader->{sandbox_grants}}) eq "write", "broad selection cannot enlarge current grant";
eval { $p->resolve ($request, { request => { %$prepared, reason => "different" }, decision => $decision }) };
ok $@ =~ /does not match/, "approval bound to exact prepared request";
eval { $p->check (with_dim ($request, "subject", "/one/file", [{ label => "other", match => "/other" }])) };
ok $@ =~ /scope does not match/, "offered scope must cover request";

my $default_request = {
   %$request,
   dimensions => { subject => {
      %{$request->{dimensions}{subject}},
      default => "^/one/",
   } },
};
my $default_prepared = $p->check ($default_request)->{request};
my $default_schema = AnyEvent::MCP::Permissions::Ask::schema (offer ($default_prepared), "rule",
   { decision => "allow-always" });
is $default_schema->{properties}{dim_subject}{default}, "#1",
   "permission dimension advertises a default matcher independent of choice order";
is +(AnyEvent::MCP::Permissions::Ask::schema (offer ($prepared), "rule",
   { decision => "allow-always" }))->{properties}{dim_subject}{default}, "#0",
   "without explicit default the first dimension choice stays selected";
for my $bad ("/not-offered", undef, [], "") {
   my $invalid = { %$default_request, dimensions => { subject => {
      %{$default_request->{dimensions}{subject}}, default => $bad,
   } } };
   eval { $p->check ($invalid) };
   like $@, qr/default was not offered/, "reject invalid dimension default";
}

# Invalid saved policies fail closed and remain available for explicit repair.
my $bad_file = "$dir/bad-rules.ini";
my $file_perm = AnyEvent::MCP::Server::Permissions->new (file => $bad_file, sandbox_grants => $graph);
my $bad_prepared = $file_perm->check ($request)->{request};
my $bad_answer = { decision => "allow-always", sandbox_grants => ["write"], scopes => { subject => "#0" } };
for my $bad_rule (
   "[rule]\ndecision=deny\naction=^\nsubject=/old\n",
   "[rule]\ndecision=allow\naction=read\nmatch.subject=^[\nsandbox-grants=write\n",
   "[unexpected]\naction=read\n",
   "[rule]\ndecision=allow\naction=read\nexpires=bad\nsandbox-grants=write\n",
   "not an INI line\n",
) {
   my $raw = "[rule]\ndecision=allow\naction=read\nsandbox-grants=write\n\n" . $bad_rule;
   AnyEvent::MCP::file_save $bad_file, $raw;
   eval { $file_perm->rules };
   like $@, qr/\Q$bad_file\E:/, "invalid saved policy cannot be read";
   eval { $file_perm->check ($request) };
   like $@, qr/\Q$bad_file\E:/, "invalid saved policy cannot authorize a request";
   eval { AnyEvent::MCP::Server::Permissions->new (file => $bad_file, sandbox_grants => $graph) };
   like $@, qr/\Q$bad_file\E:/, "invalid saved policy prevents startup";
   eval { $file_perm->resolve ($request, { request => $bad_prepared, decision => $bad_answer }) };
   like $@, qr/\Q$bad_file\E:/, "outstanding approval cannot replace an invalid saved policy";
   eval { $file_perm->save ([]) };
   like $@, qr/\Q$bad_file\E:/, "ordinary save cannot replace an invalid saved policy";
   is AnyEvent::MCP::file_load ($bad_file), $raw, "invalid policy preserved verbatim";
}
AnyEvent::MCP::file_save $bad_file, "";
is $file_perm->check ($request)->{decision}, "ask", "explicit repair restores permission checks";
$file_perm->resolve ($request, { request => $bad_prepared, decision => $bad_answer });
is $file_perm->check ($request)->{decision}, "allow",
   "normal approval works after explicit repair";
is_deeply $file_perm->rules, [{ decision => "allow", action => "read", "sandbox-grants" => "write", "match.subject" => "/one/file" }],
   "new rule saved after explicit repair";

$p->save ([
   { decision => "allow", action => "read", "match.subject" => "/one/file", "sandbox-grants" => "all" },
   { decision => "deny", action => "^" },
]);
ok $p->check ($request)->{decision} eq "allow", "first matching allowance wins";
ok $p->check ({ %$request, action => "other" })->{decision} eq "deny", "blanket denial";
$p->save ([
   { decision => "deny", action => "^" },
   { decision => "allow", action => "read", "sandbox-grants" => "all" },
]);
ok $p->check ($request)->{decision} eq "deny", "earlier denial wins";
$p->save ([{ decision => "ask", action => "^" }, { decision => "deny", action => "^" }]);
ok $p->check ($request)->{decision} eq "ask", "ordered ask overrides later denial";

$p = AnyEvent::MCP::Server::Permissions->new (name => "example", sandbox_grants => $graph);
$prepared = $p->check ($request)->{request};
$decision = { decision => "allow-always", sandbox_grants => ["write"], scopes => { subject => "#1" } };
$p->resolve ($request, { request => $prepared, decision => $decision });
ok -f $p->{file} && !((stat $p->{file})[2] & 077), "private persistent rule file";
ok !-e "$p->{file}.lock", "permission persistence uses no separate lock file";
chmod 0666, $p->{file} or die $!;
ok $p->check ($request)->{decision} eq "allow", "user-selected rule permissions are accepted";
ok $p->check (with_dim ($request, "subject", "/one/other"))->{decision} eq "allow", "offered broad scope persisted";
ok $p->check (with_dim ($request, "subject", "/two/file", []))->{decision} eq "ask", "persistent scope does not expand";
my $deny_request = { %$request, action => "other" };
$prepared = $p->check ($deny_request)->{request};
$decision = { decision => "deny-always", scopes => { subject => "#0" } };
$p->resolve ($deny_request, { request => $prepared, decision => $decision });
is +((stat $p->{file})[2] & 0777), 0666, "rule saves preserve the existing mode";
ok $p->check ($deny_request)->{decision} eq "deny", "persistent denial";
$p->save ([]);
$prepared = $p->check ($request)->{request};
$p->save ([{ decision => "deny", action => "^" }]);
ok $p->resolve ($request, { request => $prepared, decision => { decision => "allow-once", sandbox_grants => ["write"] } })->{decision} eq "deny",
   "policy change supersedes pending answer";

$p->save ([]);
$prepared = $p->check ($request)->{request};
my $decline = AnyEvent::MCP::Permissions::Ask::decision (offer ($prepared), { action => "decline" });
ok $decline->{decision} eq "deny-once", "elicitation decline means denial";
my $broader_form = AnyEvent::MCP::Permissions::Ask::decision (offer ($prepared), {
   action => "accept", content => { decision => "allow-once", sandbox_grants => ["all"] },
});
ok $broader_form->{sandbox_grants}[0] eq "all", "form can select broader future allowance";
my $schema = AnyEvent::MCP::Permissions::Ask::schema (offer ($prepared));
my $rule_schema = AnyEvent::MCP::Permissions::Ask::schema (offer ($prepared), "rule", {
   decision => "allow-always",
});
ok !exists $schema->{properties}{subject}
   && $schema->{properties}{sandbox_grants}{type} eq "array"
   && $schema->{properties}{message}
   && $rule_schema->{properties}{dim_subject}{oneOf}[1]{const} eq "#1"
   && $rule_schema->{properties}{dim_subject}{oneOf}[1]{title} eq "directory",
   "initial form permits grant reduction; only rule stage exposes persistent scope";

my ($success, $result);
my $helper = AnyEvent::MCP::Permissions::Ask->new (helper => [$^X, "-e", '
   local $/; my $request = <STDIN>;
   print qq({"decision":"deny-once"});
']);
($success, $result) = wait_for (sub { $helper->ask (offer ($prepared), $_[0]) });
ok $success && $result->{decision} eq "deny-once", "external helper JSON exchange";
$helper = AnyEvent::MCP::Permissions::Ask->new (helper => [$^X, "-e", 'local $/; scalar <STDIN>; print "garbage"']);
($success, $result) = wait_for (sub { $helper->ask (offer ($prepared), $_[0]) });
ok !$success && $result =~ /Invalid.*JSON/, "malformed helper response rejected";
$helper = AnyEvent::MCP::Permissions::Ask->new (helper => [$^X, "-e", 'sleep 30'], timeout => 0.02);
($success, $result) = wait_for (sub { $helper->ask (offer ($prepared), $_[0]) });
ok !$success && $result =~ /timed out/, "helper deadline";
$helper = AnyEvent::MCP::Permissions::Ask->new (helper => [$^X, "-e", 'local $/; scalar <STDIN>; print "x" x 100'], max_size => 10);
($success, $result) = wait_for (sub { $helper->ask (offer ($prepared), $_[0]) });
ok !$success && $result =~ /size limit/, "helper output bounded";
# Exit-status shorthand is exclusive to permission helpers and requires EOF.
my $local_offer = $p->offer ($prepared);
$local_offer->{reason} = "line one\nline two";
for my $case (
   [q{exit 0}, "allow-once"],
   [q{exit 1}, "deny-once"],
   [q{exit 2}, undef],
   [q{exit 126}, undef],
   [q{print " "; exit 0}, undef],
   [q{print "null"; exit 0}, undef],
   [q{print "[]"; exit 0}, undef],
   [q{print qq({"decision":"allow-once"}); exit 1}, undef],
   [q{kill TERM => $$; exit 0}, undef],
   [q{print qq({\n"decision":"allow-once"\n}); exit 0}, "allow-once"],
) {
   my ($code, $expected) = @$case;
   $helper = AnyEvent::MCP::Permissions::Ask->new (helper => [
      $^X, "-MJSON::PP", "-e", q{
         my $line = <STDIN>;
         defined $line && $line =~ /\n\z/ && !defined <STDIN> or exit 3;
         JSON::PP::decode_json ($line)->{reason} eq "line one\nline two" or exit 4;
      } . $code,
   ]);
   ($success, $result) = wait_for (sub { $helper->ask ($local_offer, $_[0]) });
   is $success ? $result->{decision} : undef, $expected, "permission helper: $code";
}
$helper = AnyEvent::MCP::Permissions::Ask->new (helper => ["sh", "-c", "cat >/dev/null"]);
($success, $result) = wait_for (sub { $helper->ask ({ %$local_offer, reason => "x" x (1 << 20) }, $_[0]) });
ok $success && $result->{decision} eq "allow-once", "unconditional approval drains large stdin before exiting";
$helper = AnyEvent::MCP::Helper->new (helper => ["sh", "-c", "cat >/dev/null"]);
($success, $result) = wait_for (sub { $helper->ask ($local_offer, $_[0]) });
ok !$success, "ordinary form helper does not treat empty stdout as approval";
$helper = AnyEvent::MCP::Permissions::Ask->new (helper => ["$dir/nonexistent-helper"]);
($success, $result) = wait_for (sub { $helper->ask ($local_offer, $_[0]) });
ok !$success, "exec failure is not interpreted as a deliberate denial";

{
   my $policy = AnyEvent::MCP::Server::Permissions->new (
      program => "test-program", sandbox_grants => $graph,
   );
   my $wanted = with_dim ($request, "subject", "/one/file", [
      { id => "exact", label => "File", match => "/one/file" },
      { id => "any", label => "Any", match => "^" },
   ]);
   $wanted->{context} = { argv => ["cat", "/one/file"] };
   $wanted->{rules_file} = "/private";
   my $prepared = $policy->check ($wanted)->{request};
   my $offer = $policy->offer ($prepared);
   is_deeply $offer->{dimensions}{subject}{choices}, [
      { id => "exact", label => "File" }, { id => "any", label => "Any" },
   ], "public scope choices expose IDs and labels only";
   ok !exists $offer->{action_matcher} && !exists $offer->{rules_file}, "private permission fields are not exposed";
   is_deeply $offer->{sandbox_grant_closure}, [qw(read write)], "offer exposes implied grants";
   is_deeply $offer->{context}, $wanted->{context}, "application metadata survives projection";
   is $offer->{program}, "test-program", "application name is independent metadata";
   ok $offer->{dimensions}{subject}{custom_regex}, "local unrestricted scope offers custom regex";
   ok !exists $policy->offer ($prepared, 1)->{dimensions}{subject}{custom_regex},
      "native offers omit custom regex";
   my $answer = { decision => "allow-always", sandbox_grants => ["read"],
      scopes => { subject => { regex => "^/one/" } } };
   eval { $policy->resolve ($wanted, { request => $prepared, decision => $answer }, undef, 1) };
   like $@, qr/Invalid custom permission regex/, "native permission answer cannot select arbitrary regex";
   for my $regex ("^/two/", "not-anchored", "^[", '^/one/(?{1})') {
      eval { $policy->resolve ($wanted, { request => $prepared, decision => {
         %$answer, scopes => { subject => { regex => $regex } },
      } }) };
      ok $@ && !@{$policy->rules}, "invalid or nonmatching custom regex cannot save a rule";
   }
   $policy->resolve ($wanted, { request => $prepared, decision => $answer });
   is $policy->rules->[0]{"match.subject"}, "^/one/", "engine constructs rule from local custom regex";
   $policy->save ([]);
   $wanted = with_dim ($wanted, "subject", "/one/file", [{ label => "File", match => "/one/file" }]);
   $prepared = $policy->check ($wanted)->{request};
   eval { $policy->resolve ($wanted, { request => $prepared, decision => $answer }) };
   like $@, qr/Invalid custom permission regex/, "custom regex requires an unrestricted offered scope";
}

$p = AnyEvent::MCP::Server::Permissions->new (sandbox_grants => $graph, ask => "mcp");
my ($effects, $prompts, $captured_state);
my $server = AnyEvent::MCP::Server::HTTP->new (auth => "none", on_tools_call => sub {
   my ($server, $req, $args) = @_;
   $p->require ($req, {
      action => $req->{tool}, sandbox_grants => ["write"], reason => "change value",
   }, sub {
      my ($success, $grant) = @_;
      return $req->error ($grant) unless $success;
      ++$effects;
      $req->result ({ sandbox_grants => $grant, value => $args->{value} });
   });
});
$server->listen;
my $client = AnyEvent::MCP::Client::HTTP->new (
   url => $server->url, client_capabilities => { elicitation => { form => {} } },
   on_request => sub {
      ++$prompts;
      $_[1]->reply ({ action => "accept", content => { decision => "allow-once", sandbox_grants => ["read"] } });
   },
);
($success, $result) = wait_for (sub { $client->call (change => { value => 42 }, $_[0]) });
ok $success && $result->{structuredContent}{value} == 42 && $effects == 1, "MCP permission continuation executes once";
ok $prompts == 1 && $result->{structuredContent}{sandbox_grants}[0] eq "read", "MCP grant reduction reaches tool";

$client->{on_request} = sub { ++$prompts; $_[1]->reply ({ action => "decline" }) };
($success, $result) = wait_for (sub { $client->call (change => {}, $_[0]) });
ok $success && $result->{isError} && $effects == 1, "MCP decline denies without executing";

($success, $result) = wait_for (sub { $client->rpc ("tools/call", { name => "change", arguments => { value => 7 } }, $_[0]) });
$captured_state = $result->{requestState};
ok $success && $result->{resultType} eq "input_required", "raw call exposes permission challenge";
my $continuation = {
   name => "change", arguments => { value => 8 }, requestState => $captured_state,
   inputResponses => { permission => { action => "accept", content => { decision => "allow-once", sandbox_grants => ["write"] } } },
};
($success, $result) = wait_for (sub { $client->rpc ("tools/call", $continuation, $_[0]) });
ok $success && $result->{isError} && $effects == 1, "permission state cannot approve changed arguments";
$continuation->{arguments}{value} = 7;
($success, $result) = wait_for (sub { $client->rpc ("tools/call", $continuation, $_[0]) });
ok $result->{isError} && $effects == 1, "consumed state cannot be replayed";

$p = AnyEvent::MCP::Server::Permissions->new (sandbox_grants => $graph, ask => "none");
my $before = $prompts;
($success, $result) = wait_for (sub { $client->call (change => {}, $_[0]) });
ok $success && $result->{isError} && $effects == 1 && $prompts == $before,
   "ask none declines unmatched permission without elicitation or side effects";
$p->save ([{ decision => "allow", action => "change", "sandbox-grants" => "write" }]);
($success, $result) = wait_for (sub { $client->call (change => { value => 99 }, $_[0]) });
ok $success && !$result->{isError} && $result->{structuredContent}{value} == 99
   && $effects == 2 && $prompts == $before,
   "ask none preserves explicit allow rules without prompting";
$p->save ([{ decision => "deny", action => "^" }]);
($success, $result) = wait_for (sub { $client->call (change => {}, $_[0]) });
ok $success && $result->{isError} && $effects == 2 && $prompts == $before,
   "ask none also honors explicit deny rules";

$client->close;
$server->close;
my $local_asks = 0;
$p = AnyEvent::MCP::Server::Permissions->new (
   sandbox_grants => $graph, ask => sub { ++$local_asks; $_[1]->(1, { decision => "allow-once", sandbox_grants => ["read"] }) },
);
$server = AnyEvent::MCP::Server::HTTP->new (auth => "none", on_tools_call => sub {
   my ($server, $req) = @_;
   $p->require ($req, { action => "read", sandbox_grants => ["read"], reason => "read" }, sub {
      $_[0] ? $req->result ({ allowed => 1 }) : $req->error ($_[1]);
   });
});
$server->listen;
$client = AnyEvent::MCP::Client::HTTP->new (url => $server->url);
($success, $result) = wait_for (sub { $client->call (read => {}, $_[0]) });
ok $success && $result->{structuredContent}{allowed} && $local_asks == 1, "pluggable asynchronous asking callback";
$client->close;
$server->close;

$p = AnyEvent::MCP::Server::Permissions->new (sandbox_grants => $graph, ask => "auto", helper => [$^X, "-e", '
   local $/; scalar <STDIN>; print qq({"decision":"allow-once","sandbox_grants":["read"]});
']);
$server = AnyEvent::MCP::Server::HTTP->new (auth => "none", versions => ["2025-06-18"], on_tools_call => sub {
   my ($server, $req) = @_;
   $p->require ($req, { action => "read", sandbox_grants => ["read"], reason => "read" }, sub {
      $_[0] ? $req->result ({ allowed => 1 }) : $req->error ($_[1]);
   });
});
$server->listen;
$client = AnyEvent::MCP::Client::HTTP->new (url => $server->url);
($success, $result) = wait_for (sub { $client->call (read => {}, $_[0]) });
ok $success && $result->{structuredContent}{allowed}, "legacy request falls back to helper";
$client->close;
$server->close;

# Validate every stored rule, including rules after a matching denial.
$p = AnyEvent::MCP::Server::Permissions->new (sandbox_grants => $graph);
$p->{rules} = [{ decision => "deny", action => "^" }, { decision => "allow", action => "read", "sandbox-grants" => "bad" }];
eval { $p->check ($request) };
ok $@ =~ /Unknown/, "invalid later rule is not hidden";
$p->{rules} = [{ action => "read", "sandbox-grants" => "write" }];
eval { $p->check ($request) };
ok $@ =~ /decision/, "rule without decision is rejected before release";
$p->{rules} = [{ decision => "allow", action => "read", "sandbox-grants" => "write" }];
ok $p->check ($request)->{decision} eq "allow", "explicit decision and action permit the grant";
$p->{rules} = [];
$prepared = $p->check ($request)->{request};
eval { $p->resolve ($request, { request => $prepared, decision => { decision => "allow-always", sandbox_grants => ["read"], scopes => { subject => "^/" } } }) };
ok $@ =~ /not offered/, "unoffered persistent scope rejected";
my $valid_scope = { decision => "allow-always", sandbox_grants => ["write"], scopes => { subject => "#0" } };
eval { $p->resolve ($request, { request => $prepared,
   decision => { %$valid_scope, rule => { unrelated => "surprise" } },
}) };
ok $@ =~ /Unknown permission answer field/ && !@{$p->rules},
   "unexpected persistent rule fields cannot introduce additional authority";
{
   local $p->{sandbox_grants}{read} = ["write"];
   ok keys (%{$p->closure (["read"])}) == 2, "cyclic implications terminate";
}

# Route a modern permission request to a client-side external prompt.
my $prompt_runs = 0;
$p = AnyEvent::MCP::Server::Permissions->new (sandbox_grants => $graph, ask => "mcp");
$server = AnyEvent::MCP::Server::HTTP->new (auth => "none", on_tools_call => sub {
   my ($server, $req) = @_;
   $p->require ($req, { action => "read", sandbox_grants => ["read"], reason => "read" }, sub {
      $_[0] ? $req->result ({ allowed => 1 }) : $req->error ($_[1]);
   });
});
$server->listen;
$client = AnyEvent::MCP::Client::HTTP->new (
   url => $server->url, client_capabilities => { elicitation => { form => {} } , extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => sub {
      ++$prompt_runs;
      AnyEvent::MCP::Permissions::Ask->elicitation ($_[1], helper => [$^X, "-e", '
         local $/; scalar <STDIN>;
         print qq({"decision":"allow-once","sandbox_grants":["read"]});
      ']);
   },
);
($success, $result) = wait_for (sub { $client->call (read => {}, $_[0]) });
ok $success && $result->{structuredContent}{allowed} && $prompt_runs == 1, "client helper answers MCP permission prompt";
$client->close;
$server->close;

# Cancellation ends a running local helper and calls completion only once.
$helper = AnyEvent::MCP::Permissions::Ask->new (helper => [$^X, "-e", 'sleep 30']);
my $completions = 0;
$helper->ask (offer ($prepared), sub { ++$completions; ($success, $result) = @_ });
$helper->cancel;
$helper->cancel;
ok !$success && $result =~ /cancelled/ && $completions == 1, "helper cancellation completes once";

SKIP: {
   skip "extended helper descendant test (PERL_ANYEVENT_MCP_TESTS=1)", 1 unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;

   # A reaped parent may leave a descendant holding stdout open.
   $helper = AnyEvent::MCP::Permissions::Ask->new (timeout => 0.05, helper => [$^X, "-e", '
      local $/; scalar <STDIN>;
      if (!fork) { sleep 1; exit }
      exit;
   ']);
   ($success, $result) = wait_for (sub { $helper->ask (offer ($prepared), $_[0]) });
   ok !$success && $result =~ /timed out/ && !$helper->{pid}, "reaped helper PID is not retained while output remains open";

}

# Two processes append different grants without losing either update.
my $file = "$dir/concurrent.ini";
my $shared = AnyEvent::MCP::Server::Permissions->new (file => $file, sandbox_grants => { read => [] });
my @children;
for my $tool (qw(one two)) {
   my $request = { action => $tool, sandbox_grants => ["read"], reason => $tool };
   my $prepared = $shared->check ($request)->{request};
   my $pid = fork;
   die $! unless defined $pid;
   if (!$pid) {
      $shared->resolve ($request, {
         request => $prepared,
         decision => { decision => "allow-always", sandbox_grants => ["read"] },
      });
      exit 0;
   }
   push @children, $pid;
}
my $statuses = 0;
for my $pid (@children) {
   waitpid $pid, 0;
   $statuses ||= $?;
}
ok !$statuses && @{$shared->rules} == 2, "locked concurrent persistence keeps both rules";
ok $shared->check ({ action => "one", sandbox_grants => ["read"], reason => "one" })->{decision} eq "allow"
   && $shared->check ({ action => "two", sandbox_grants => ["read"], reason => "two" })->{decision} eq "allow",
   "both concurrent grants usable";

# Workdir identity is just another dimension.
my $wperm = AnyEvent::MCP::Server::Permissions->new (sandbox_grants => $graph);
my $raw_workdir = "/projects/../projects/a";
my $wreq = { action => "read", sandbox_grants => ["read"], reason => "selected workdir",
   dimensions => { workdir => { label => "Workdir", value => $raw_workdir,
      choices => [
         { label => "This workdir", match => $raw_workdir },
         { label => "Any workdir", match => "^" },
      ],
   } },
};
$wperm->save ([{ decision => "allow", action => "read",
   "match.workdir" => $raw_workdir, "sandbox-grants" => "read" }]);
is $wperm->check ($wreq)->{decision}, "allow", "selected workdir matches";
is $wperm->check (with_dim ($wreq, "workdir", "/projects/b"))->{decision}, "ask",
   "other workdir does not match";
my %unscoped = (%$wreq, dimensions => {});
is $wperm->check (\%unscoped)->{decision}, "ask", "missing workdir does not match";
$wperm->save ([]);
my $wprepared = $wperm->check ($wreq)->{request};
my $workdir_form = AnyEvent::MCP::Permissions::Ask::schema (offer ($wprepared), "rule",
   { decision => "allow-always" });
is_deeply [map $_->{const}, @{$workdir_form->{properties}{dim_workdir}{oneOf}}], ["#0", "#1"],
   "native form advertises workdir choice IDs";
my $wdecision = { decision => "allow-always", sandbox_grants => ["read"], scopes => { workdir => "#1" } };
$wperm->resolve ($wreq, { request => $wprepared, decision => $wdecision });
is $wperm->rules->[0]{"match.workdir"}, "^", "any workdir selection constructs unrestricted matcher";
is $wperm->check (with_dim ($wreq, "workdir", "/projects/future"))->{decision}, "allow",
   "any-workdir matcher includes future workdirs";
{
   local $ENV{PERL_ANYEVENT_MCP_MULTIBROKER_ALIAS} = "second-fs";
   $wperm->save ([]);
   my $alias_request = $wperm->check ($wreq)->{request};
   is $alias_request->{multibroker_alias}, "second-fs", "alias included in permission display";
}
# Independent origin and subject dimensions share one matching mechanism.
my $origin_perm = AnyEvent::MCP::Server::Permissions->new (sandbox_grants => $graph);
my $origin_req = {
   action => "exec", sandbox_grants => [], reason => "execute browser code",
   dimensions => {
      subject => { label => "Code", value => 'execute:"tab":"code"',
         choices => [{ label => "this code", match => 'execute:"tab":"code"' }] },
      origin => { label => "Origin", value => "https://example.com:8443",
         choices => [
            { label => "exact", match => "https://example.com:8443" },
            { label => "any port", match => '^https:\/\/example\.com(?::[0-9]+)?\z' },
            { label => "any origin", match => "^" },
         ] },
   },
};
my $origin_prepared = $origin_perm->check ($origin_req)->{request};
my $origin_schema = AnyEvent::MCP::Permissions::Ask::schema (offer ($origin_prepared), "rule",
   { decision => "allow-always" });
is_deeply [map $_->{const}, @{$origin_schema->{properties}{dim_origin}{oneOf}}],
   ["#0", "#1", "#2"],
   "native rule editor exposes origin scopes";
my $origin_decision = { decision => "allow-always", sandbox_grants => [], scopes => { origin => "#0" } };
$origin_perm->resolve ($origin_req, { request => $origin_prepared, decision => $origin_decision });
is $origin_perm->check ($origin_req)->{decision}, "allow", "exact origin rule matches";
is $origin_perm->check (with_dim ($origin_req, "origin", "https://example.com:9443"))->{decision}, "ask",
   "exact origin does not cover another port";
is $origin_perm->check (with_dim ($origin_req, "subject", "other"))->{decision}, "ask",
   "origin permission cannot bypass subject identity";
$origin_perm->save ([]);
$origin_prepared = $origin_perm->check ($origin_req)->{request};
$origin_decision = AnyEvent::MCP::Permissions::Ask::decision (offer ($origin_prepared), {
   action => "accept", content => {
      decision => "allow-always", sandbox_grants => [],
      dim_origin => "#1",
   },
}, "rule", { decision => "allow-always" });
$origin_perm->resolve ($origin_req, { request => $origin_prepared, decision => $origin_decision });
is $origin_perm->check (with_dim ($origin_req, "origin", "https://example.com:9443"))->{decision},
   "allow", "any-port origin scope allows another port";
is $origin_perm->check (with_dim ($origin_req, "origin", "http://example.com:8443"))->{decision},
   "ask", "any-port scope preserves scheme";
$origin_perm->save ([]);
eval { $origin_perm->resolve ($origin_req, { request => $origin_prepared, decision => {
   decision => "allow-always", sandbox_grants => [], scopes => { origin => "https://other.example" },
} }) };
like $@, qr/scope was not offered/, "forged origin scope rejected";
$origin_perm->save ([{ decision => "allow", action => "exec", "sandbox-grants" => "" }]);
is $origin_perm->check ($origin_req)->{decision}, "allow", "explicit unscoped manual rule matches";

# Exercise the native MCP elicitation path with an external permission helper.
# Both the helper's rule and the relayed MCP response must retain origin.
my $relay_perm = AnyEvent::MCP::Server::Permissions->new (sandbox_grants => $graph, ask => "mcp");
$server = AnyEvent::MCP::Server::HTTP->new (auth => "none", on_tools_call => sub {
   my ($server, $req) = @_;
   $relay_perm->require ($req, $origin_req, sub {
      $_[0] ? $req->result ({ allowed => 1 }) : $req->error ($_[1]);
   });
});
$server->listen;
my $relay_forms = 0;
$client = AnyEvent::MCP::Client::HTTP->new (
   url => $server->url, client_capabilities => { elicitation => { form => {} } , extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => sub {
      ++$relay_forms;
      AnyEvent::MCP::Permissions::Ask->elicitation ($_[1], helper => [
         $^X, "-Ilib", "-MJSON::PP", "-MAnyEvent::MCP::Permissions::Ask", "-e", '
            my $request = JSON::PP::decode_json (do { local $/; <STDIN> });
            my $result = {
               decision => "allow-always", sandbox_grants => [],
               scopes => { origin => $request->{dimensions}{origin}{choices}[0]{id} },
            };
            print JSON::PP::encode_json $result;
         ',
      ]);
   },
);
($success, $result) = wait_for (sub { $client->call (execute => {}, $_[0]) });
ok $success && $result->{structuredContent}{allowed} && $relay_forms == 1,
   "external helper completes native permission in one invocation with origin scope";
is $relay_perm->rules->[0]{"match.origin"}, $origin_req->{dimensions}{origin}{value},
   "helper-selected origin survives native elicitation and is persisted";
is $relay_perm->check ({
   %{with_dim ($origin_req, "origin", "https://other.example")},
})->{decision}, "ask", "relayed origin rule cannot authorize another origin";
$client->close;
$server->close;

# A dimension with a name unknown to the engine works without special cases.
my $custom_perm = AnyEvent::MCP::Server::Permissions->new (sandbox_grants => $graph);
my $custom_req = {
   action => "read", sandbox_grants => [], reason => "custom resource",
   dimensions => { tenant => {
      label => "Tenant", value => "acme",
      choices => [
         { label => "This tenant", match => "acme" },
         { label => "Any tenant", match => "^" },
      ],
   } },
};
my $custom_prepared = $custom_perm->check ($custom_req)->{request};
my $custom_schema = AnyEvent::MCP::Permissions::Ask::schema (offer ($custom_prepared),
   "rule", { decision => "allow-always" });
is_deeply [map $_->{const}, @{$custom_schema->{properties}{dim_tenant}{oneOf}}], ["#0", "#1"],
   "unknown named dimension appears automatically in native rule editor";
my $custom_decision = { decision => "allow-always", sandbox_grants => [], scopes => { tenant => "#0" } };
$custom_perm->resolve ($custom_req, { request => $custom_prepared, decision => $custom_decision });
is $custom_perm->rules->[0]{"match.tenant"}, "acme",
   "unknown dimension matcher persists under generic rule key";
is $custom_perm->check (with_dim ($custom_req, "tenant", "other"))->{decision}, "ask",
   "saved arbitrary dimension cannot authorize another identity";
eval { $custom_perm->check ({ %$custom_req, subject => "old field" }) };
like $@, qr/Obsolete permission request scope/, "obsolete request scope fails closed";
eval { $custom_perm->check ({ %$custom_req, dimensions => { tenant => {
   label => "Tenant", value => "acme", choices => [{ label => "wrong", match => "other" }],
} } }) };
like $@, qr/scope does not match/, "unmatched arbitrary dimension choice rejected";

# Human permission messages work on allows and denies.
my $reason_perm = AnyEvent::MCP::Server::Permissions->new (
   name => "reasoned-denial", sandbox_grants => $graph,
);
my $reason_req = {
   action => "read", paths => ["/root/SCHMORP-PERL.md"],
   sandbox_grants => ["read"], reason => "read the file",
};
my $reason_prepared = $reason_perm->check ($reason_req)->{request};
my $intermediate = AnyEvent::MCP::Permissions::Ask::decision (offer ($reason_prepared), {
   action => "accept", content => { decision => "deny-always", message => "Use the Vim buffer instead" },
}, "choice");
ok $intermediate->{decision} eq "deny-always"
   && $intermediate->{message} eq "Use the Vim buffer instead",
   "first native MCP form records message and selects rule editing";
my $reason_schema = AnyEvent::MCP::Permissions::Ask::schema (offer ($reason_prepared), "rule", $intermediate);
ok +($reason_schema->{properties}{path}{default} eq "/root/SCHMORP-PERL.md"
   && (grep $_ eq "back", @{$reason_schema->{properties}{decision}{enum}})),
   "rule form offers exact-file scope and Back";
my $reason_decision = AnyEvent::MCP::Permissions::Ask::decision (offer ($reason_prepared), {
   action => "accept", content => {
      decision => "deny-always", path => "/root/SCHMORP-PERL.md",
   },
}, "rule", $intermediate);
$grant = $reason_perm->resolve ($reason_req, {
   request => $reason_prepared, decision => $reason_decision,
});
ok $grant->{decision} eq "deny" && $grant->{message} eq "Use the Vim buffer instead",
   "denial returns user-provided message immediately";
ok $reason_perm->rules->[0]{path} eq "/root/SCHMORP-PERL.md"
   && $reason_perm->rules->[0]{message} eq "Use the Vim buffer instead",
   "persistent deny stores exact path and message";
my $reopened = AnyEvent::MCP::Server::Permissions->new (
   name => "reasoned-denial", sandbox_grants => $graph,
);
$grant = $reopened->check ($reason_req);
ok $grant->{decision} eq "deny" && $grant->{message} eq "Use the Vim buffer instead",
   "later model instances receive persisted denial message";
ok $reopened->check ({ %$reason_req, paths => ["/root/another-file"] })->{decision} eq "ask",
   "exact-file denial does not broaden to neighboring filenames";
ok $reopened->check ({ %$reason_req, sandbox_grants => ["write"],
   paths => ["/root/SCHMORP-PERL.md", "/root/another-file"] })->{decision} eq "deny",
   "exact-file denial still applies to multi-path requests needing broader grants";
eval { $reopened->require_permission ({}, $reason_req) };
ok $@ =~ /Permission denied: Use the Vim buffer instead/,
   "synchronous tool errors expose persisted denial message";
$reason_perm->save ([]);
eval { $reason_perm->resolve ($reason_req, { request => $reason_prepared, decision => {
   decision => "deny-always", path => "/root/another-file",
} }) };
ok $@ =~ /Unrequested denial path/, "persistent path scope must be requested";

my $allowed_with_reason = AnyEvent::MCP::Permissions::Ask::decision (offer ($reason_prepared), {
   action => "accept", content => { decision => "allow-once", message => "Should not be attached" },
}, "choice");
ok $allowed_with_reason->{decision} eq "allow-once"
   && !exists $allowed_with_reason->{message},
   "approval ignores the denial-only message from form answers";


{
   local $ENV{PERL_ANYEVENT_MCP_PERMISSION_ASK} = "auto";
   my $p = AnyEvent::MCP::Server::Permissions->new (sandbox_grants => $graph);
   ok $p->{ask} eq "auto", "environment defaults generic permission prompting to auto";
   $p = AnyEvent::MCP::Server::Permissions->new (ask => "helper", sandbox_grants => $graph);
   ok $p->{ask} eq "helper", "explicit ask overrides generic environment default";
   $p = AnyEvent::MCP::Server::Permissions->new (ask => sub {}, sandbox_grants => $graph);
   ok ref $p->{ask} eq "CODE", "custom asking callback overrides generic environment mode";
}
{
   local $ENV{PERL_ANYEVENT_MCP_PERMISSION_ASK} = "invalid";
   eval { AnyEvent::MCP::Server::Permissions->new (sandbox_grants => $graph) };
   ok $@ =~ /Invalid permission ask mode/, "invalid permission ask environment fails promptly";
}
{
   local $ENV{PERL_ANYEVENT_MCP_PERMISSION_ASK} = "";
   my $p = AnyEvent::MCP::Server::Permissions->new (sandbox_grants => $graph);
   ok $p->{ask} eq "helper", "empty environment leaves local helper as default";
}

{
   mkdir "$dir/modes" or die $!;
   open my $fh, ">", "$dir/modes/anyevent-mcp-askpermission" or die $!;
   print {$fh} "#!$^X\n", q{
use common::sense;
use JSON::PP ();
local $/;
my $request = JSON::PP::decode_json <STDIN>;
open my $log, ">", "$ENV{MCP_TEST_PERMISSION_MODE_LOG}" or die $!;
print {$log} JSON::PP::encode_json (\@ARGV);
close $log or die $!;
print JSON::PP::encode_json { decision => "allow-once", sandbox_grants => $request->{sandbox_grants} };
};
   close $fh or die $!;
   chmod 0700, "$dir/modes/anyevent-mcp-askpermission" or die $!;
   local $ENV{PATH} = "$dir/modes:$ENV{PATH}";
   local $ENV{MCP_TEST_PERMISSION_MODE_LOG} = "$dir/mode-log";
   local $ENV{PERL_ANYEVENT_MCP_PERMISSION_HELPER} = "$dir/not-a-custom-helper";

   for my $mode (qw(tty tk ansi xterm-ansi)) {
      my $permissions = AnyEvent::MCP::Server::Permissions->new (ask => $mode, sandbox_grants => { read => [] });
      my $server = AnyEvent::MCP::Server::HTTP->new (auth => "none", on_tools_call => sub {
         my ($server, $req) = @_;
         $permissions->require ($req, { action => "read", sandbox_grants => ["read"], reason => "test explicit prompt mode" }, sub {
            $_[0] ? $req->result ({ allowed => 1 }) : $req->error ($_[1]);
         });
      });
      $server->listen;
      my $client = AnyEvent::MCP::Client::HTTP->new (url => $server->url);
      my ($success, $result) = wait_for (sub { $client->call (read => {}, $_[0]) });
      ok $success && $result->{structuredContent}{allowed}, "$mode permission mode uses the built-in helper";
      open my $log, "<", "$dir/mode-log" or die $!;
      my $argv = AnyEvent::MCP::decode_json do { local $/; <$log> };
      close $log;
      is_deeply $argv, ["--$mode"], "$mode permission mode forces its interface and bypasses the custom helper";
      $client->close;
      $server->close;
   }
}


# Expiry is filtered on each read; disk cleanup waits for an ordinary save.
{
   my $permissions = AnyEvent::MCP::Server::Permissions->new (
      name => "expiry", sandbox_grants => $graph,
   );
   my $now = time;
   my $future = $now + 86400;
   my @rules = (
      { decision => "deny", action => "^", expires => 0 },
      { decision => "ask", action => "^", expires => $now },
      { decision => "allow", action => "read", "sandbox-grants" => "write", expires => $future },
      { decision => "deny", action => "^" },
   );
   $permissions->save (\@rules);
   is_deeply $permissions->rules, [@rules[2, 3]], "reads omit expired allow/deny/ask rules, including expires=now";
   is $permissions->check ($request)->{decision}, "allow", "expired denials and asks do not hide a later allowance";
   open my $fh, "<", $permissions->{file} or die $!;
   my $raw = do { local $/; <$fh> };
   close $fh or die $!;
   like $raw, qr/^expires = 0$/m, "reading rules does not rewrite the file";

   my $reopened = AnyEvent::MCP::Server::Permissions->new (
      name => "expiry", sandbox_grants => $graph,
   );
   is_deeply $reopened->rules, [@rules[2, 3]], "expiry timestamp survives a new permission engine";
   $permissions->save ([{ %{$rules[2]}, expires => 0 }, $rules[3]]);
   is $reopened->check ($request)->{decision}, "deny", "next check rereads and skips an expired allowance";
   $permissions->save ($permissions->rules);
   open $fh, "<", $permissions->{file} or die $!;
   $raw = do { local $/; <$fh> };
   close $fh or die $!;
   unlike $raw, qr/^expires=/m, "ordinary save removes expired rules from disk";

   my $memory = AnyEvent::MCP::Server::Permissions->new (sandbox_grants => $graph, rules => \@rules);
   is_deeply $memory->rules, [@rules[2, 3]], "in-memory rules use the same expiry filtering";
   for my $bad (undef, "", "-1", "1.5", "tomorrow", []) {
      $memory->{rules} = [{ decision => "deny", action => "^", expires => $bad }];
      eval { $memory->rules };
      like $@, qr/Invalid permission rule expiry/, "invalid expiry is rejected on read";
   }

   my $schema = AnyEvent::MCP::Permissions::Ask::schema (offer ($prepared), "rule", { decision => "allow-always" });
   is_deeply $schema->{properties}{lifetime}{oneOf}, [
      { const => "indefinite", title => "Indefinite" }, { const => "900", title => "15 minutes" },
      { const => "3600", title => "1 hour" }, { const => "57600", title => "16 hours" },
      { const => "custom", title => "Custom duration" },
   ], "native rule form offers presets and custom duration";
   is $schema->{properties}{lifetime_seconds}{maximum}, 365 * 86400, "custom duration has an explicit upper bound";
   is $schema->{properties}{lifetime_seconds}{minimum}, 1, "custom duration must be positive";
   is $schema->{properties}{lifetime}{default}, "indefinite", "native lifetime defaults to indefinite";
   ok !exists AnyEvent::MCP::Permissions::Ask::schema (offer ($prepared))->{properties}{lifetime},
      "initial decision form does not offer rule lifetime";

   for my $choice (qw(allow-always deny-always)) {
      for my $lifetime ("indefinite", "900", "3600", "57600", "1800", "31536000") {
         $permissions->save ([]);
         my $prepared = $permissions->check ($request)->{request};
         my $before = time;
         my $decision = AnyEvent::MCP::Permissions::Ask::decision (offer ($prepared), {
            action => "accept", content => {
               decision => $choice, ($choice eq "allow-always" ? (sandbox_grants => ["write"]) : ()), dim_subject => "#0", lifetime => $lifetime,
            },
         }, "rule", { decision => $choice });
         $permissions->resolve ($request, { request => $prepared, decision => $decision });
         my $saved = $permissions->rules->[0];
         if ($lifetime eq "indefinite") {
            ok !exists $saved->{expires}, "$choice indefinite rule omits expires";
         } else {
            ok $saved->{expires} >= $before + $lifetime && $saved->{expires} <= time + $lifetime,
               "$choice persists $lifetime seconds as an absolute Unix timestamp";
         }
      }
   }
   $permissions->save ([]);
   my $remembered = offer ($permissions->check ($request)->{request});
   is $remembered->{lifetime_default}, "31536000", "custom duration is remembered";
   ok scalar (grep $_->{value} eq "31536000", @{$remembered->{lifetimes}}), "remembered custom duration is selectable";

   for my $bad (undef, "", "0", "-1", "1.5", "31536001", "99999999999999999999", "forever", []) {
      $permissions->save ([]);
      my $prepared = $permissions->check ($request)->{request};
      eval { $permissions->resolve ($request, { request => $prepared, decision => {
         decision => "deny-always", scopes => { subject => "#0" }, lifetime => $bad,
      } }) };
      like $@, qr/Invalid permission rule lifetime/, "invalid lifetime is rejected";
      is_deeply $permissions->rules, [], "invalid lifetime does not save a rule";
   }
}

# A local helper answering a native rule form must retain its selected lifetime.
{
   my $permissions = AnyEvent::MCP::Server::Permissions->new (sandbox_grants => $graph, ask => "mcp");
   my $server = AnyEvent::MCP::Server::HTTP->new (auth => "none", on_tools_call => sub {
      my ($server, $req) = @_;
      $permissions->require ($req, { action => "read", sandbox_grants => ["read"], reason => "temporary read" }, sub {
         $_[0] ? $req->result ({ allowed => 1 }) : $req->error ($_[1]);
      });
   });
   $server->listen;
   my $client = AnyEvent::MCP::Client::HTTP->new (
      url => $server->url, client_capabilities => { elicitation => { form => {} } , extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
      on_request => sub {
         AnyEvent::MCP::Permissions::Ask->elicitation ($_[1], helper => [$^X, "-Ilib", "-e", '
            use JSON::PP ();
            use AnyEvent::MCP::Permissions::Ask ();
            local $/;
            my $request = JSON::PP::decode_json <STDIN>;
            print JSON::PP::encode_json {
               decision => "allow-always", sandbox_grants => ["read"], lifetime => "10800",
            };
         ']);
      },
   );
   my $before = time;
   my ($success, $result) = wait_for (sub { $client->call (read => {}, $_[0]) });
   ok $success && $result->{structuredContent}{allowed}, "native staged permission succeeds through local helper";
   ok $permissions->rules->[0]{expires} >= $before + 10800
      && $permissions->rules->[0]{expires} <= time + 10800,
      "native helper forwarding retains the custom three-hour lifetime";
   $client->close;
   $server->close;
}

# Ordered command-line rules match dispatched tool, action and grant closure.
# They precede saved rules but do not bypass the permission checks themselves.
{
   my $perm = AnyEvent::MCP::Server::Permissions->new (
      sandbox_grants => $graph,
      auto_rules => [
         ["deny", "tool=read-lines,action=write,grants=read"],
         ["allow", "tool=read-lines,action=read,grants=write"],
         ["deny", "tool=unchecked"],
         ["allow", "inspect"],
      ],
      rules => [{ decision => "deny", action => "^" }],
   );
   my $call = { action => "read", tool => "unchecked", sandbox_grants => ["write"], reason => "test" };
   is_deeply $perm->check ($call, "read-lines"),
      { decision => "allow", sandbox_grants => ["write"] },
      "auto allow uses the dispatched tool and overrides saved deny";
   is $perm->check ($call, "read_lines")->{decision}, "deny",
      "underscored and hyphenated tool names are distinct";
   is $perm->check ({ %$call, action => "write" }, "read-lines")->{decision}, "deny",
      "earlier matching deny wins for an action and implied read grant";
   is $perm->check ($call, "unchecked")->{decision}, "deny",
      "auto deny uses actual tool, not the request-supplied display label";
   is $perm->check ($call, "read")->{decision}, "deny",
      "named tools are exact and unmatched rules fall through to saved policy";
   is $perm->check ({ %$call, sandbox_grants => ["all"] }, "read-lines")->{decision}, "deny",
      "allow ceiling refuses broader required authority";
   is $perm->check ({ %$call, sandbox_grants => [] }, "read-lines")->{decision}, "allow",
      "allow ceiling includes requests with no capabilities";
   is $perm->check ({ %$call, action => "inspect", sandbox_grants => ["all"] }, "other")->{decision}, "allow",
      "capability wildcard matches arbitrary grants on allow";
   eval { $perm->check ({ %$call, sandbox_grants => ["invalid"] }, "read-lines") };
   like $@, qr/Unknown sandbox grant/, "automatic approval still validates sandbox grants";
   eval { $perm->check ({ %$call, action => "" }, "read-lines") };
   like $@, qr/Permission action/, "automatic approval still validates action";

   for my $bad ("", "a,,b", "read*,read", "read lines", "read,", "action=*,read",
                "foo=read", "action=", "tool=", "action!=*", "grants!=read",
                "grants=read+write", "grants=nonexistent", "grants=*,read", "grants=,") {
      eval { $perm->auto_rules ([["allow", $bad]]) };
      like $@, qr/(?:Invalid automatic permission rule|Unknown sandbox grant)/,
         "invalid automatic rule '$bad' rejected";
   }
   $perm->auto_rules ([
      ["deny", "grants=read"], ["allow", "*"],
   ]);
   is $perm->check ({ %$call, sandbox_grants => ["write"] }, "arbitrary")->{decision}, "deny",
      "deny capability fires when requested authority implies it";
   is $perm->check ({ %$call, sandbox_grants => [] }, "arbitrary")->{decision}, "allow",
      "deny named capability does not match an empty grant set";
   $perm->auto_rules ([["deny", "*"], ["allow", "*"]]);
   is $perm->check ({ %$call, sandbox_grants => [] }, "arbitrary")->{decision}, "deny",
      "deny wildcard matches even zero capabilities";
   $perm->auto_rules ([["allow", "*"], ["deny", "*"]]);
   is $perm->check ({ %$call, sandbox_grants => ["all"] }, "arbitrary")->{decision}, "allow",
      "allow wildcard matches any capability and earlier allow wins";
   $perm->auto_rules ([]);
   is $perm->check ($call, "read-lines")->{decision}, "deny",
      "empty command-line rule list falls through to saved rules";

   $perm->auto_rules ([["allow", "tool=read-lines,action=read,grants=write"], ["deny", "tool=unchecked"]]);
   my $toolset = AnyEvent::MCP::Server::Toolset->new;
   my $runs = 0;
   $toolset->tool (read_lines => "read", {}, sub {
      my ($req) = @_;
      my $grants = $req->require_permission ({
         tool => "wrong-label", action => "read", sandbox_grants => ["write"], reason => "read",
      });
      ++$runs;
      $req->result ({ grants => $grants });
   });
   $toolset->tool (unchecked => "no explicit permission check", {}, sub {
      ++$runs;
      $_[0]->result ({ ok => 1 });
   });
   my $server = AnyEvent::MCP::Server->new (toolsets => [$toolset], permissions => $perm);
   my $rpc = sub {
      my ($name) = @_;
      my $reply;
      $server->rpc ({
         jsonrpc => "2.0", id => 1, method => "tools/call",
         params => { name => $name, arguments => {} },
      }, sub { $reply = shift }, protocol_version => "2025-11-25");
      $reply
   };
   my $reply = $rpc->("read-lines");
   is_deeply $reply->{result}{structuredContent}{grants}, ["write"],
      "auto-allowed tool executes with requested grants despite persistent deny";
   is $runs, 1, "allowed tool ran once";
   $reply = $rpc->("unchecked");
   ok $reply->{result}{structuredContent}{ok},
      "tool without permission checks runs despite auto-deny";
   is $runs, 2, "unchecked callback executed";
   $perm->auto_rules ([["deny", "tool=read-lines"]]);
   $reply = $rpc->("read-lines");
   like $reply->{result}{content}[0]{text}, qr/Permission denied/,
      "auto-deny is enforced when a tool reaches its permission check";
   is $runs, 2, "denied checked callback not executed";
}

# Grant lists compile to a ceiling for allow and individual denies for deny.
# An explicitly empty grant selector is not a wildcard.
{
   my $perm = AnyEvent::MCP::Server::Permissions->new (
      sandbox_grants => { %$graph, extra => [] },
      auto_axis => "grants",
      rules => [{ decision => "deny", action => "^" }],
   );
   my $call = { action => "read", sandbox_grants => [], reason => "test" };
   $perm->auto_rules ([["allow", "write,extra"]]);
   for my $grants ([], ["read"], ["write"], ["extra"], ["read", "extra"], ["write", "extra"]) {
      is $perm->check ({ %$call, sandbox_grants => $grants }, "x")->{decision}, "allow",
         "combined allowance covers " . join ("+", @$grants);
   }
   for my $grants (["all"], ["all", "extra"]) {
      is $perm->check ({ %$call, sandbox_grants => $grants }, "x")->{decision}, "deny",
         "combined allowance rejects broader " . join ("+", @$grants);
   }

   $perm->auto_rules ([["deny", "write,extra"], ["allow", "*"]]);
   for my $grants (["write"], ["extra"], ["all"], ["write", "extra"], ["all", "extra"], ["read", "extra"]) {
      is $perm->check ({ %$call, sandbox_grants => $grants }, "x")->{decision}, "deny",
         "combined denial matches either implied grant: " . join ("+", @$grants);
   }
   for my $grants ([], ["read"]) {
      is $perm->check ({ %$call, sandbox_grants => $grants }, "x")->{decision}, "allow",
         "combined denial leaves narrower request untouched: " . join ("+", @$grants);
   }

   $perm->auto_rules ([["allow", "grants="]]);
   is $perm->check ($call, "x")->{decision}, "allow",
      "empty capability field allows a grant-free request";
   is $perm->check ({ %$call, sandbox_grants => ["read"] }, "x")->{decision}, "deny",
      "empty capability field does not allow a request with grants";
   $perm->auto_rules ([["deny", "grants="], ["allow", "*"]]);
   is $perm->check ($call, "x")->{decision}, "allow",
      "empty automatic denial matches no grant-free request";
   is $perm->check ({ %$call, sandbox_grants => ["read"] }, "x")->{decision}, "allow",
      "empty automatic denial matches no grant-bearing request";
}

# Selector continuation, exclusions and exact names use ordinary rule matching.
{
   my $perm = AnyEvent::MCP::Server::Permissions->new (
      actions => { map { $_ => $_ } qw(read write inspect admin publish) },
      sandbox_grants => $graph,
      auto_axis => "grants",
      auto_rules => [["allow", "all,action!=admin,publish"]],
   );
   my $call = { action => "read", sandbox_grants => ["write"], reason => "test" };
   is_deeply $perm->check ($call, "x"), { decision => "allow", sandbox_grants => ["write"] },
      "grant shorthand excludes selected actions and returns only requested grants";
   for my $action (qw(admin publish)) {
      is $perm->check ({ %$call, action => $action }, "x")->{decision}, "ask",
         "excluded $action falls through to normal prompting";
   }

   $perm->save ([{ decision => "allow", action => "admin", "sandbox-grants" => "all" }]);
   is $perm->check ({ %$call, action => "admin" }, "x")->{decision}, "allow",
      "excluded admin may still match a saved allowance";

   $perm->auto_rules ([["allow", "action=read,inspect,write,action!=write,grants=write,tool=a.b,tool=x"]]);
   for my $action (qw(read inspect)) {
      for my $tool ("a.b", "x") {
         is $perm->check ({ %$call, action => $action }, $tool)->{decision}, "allow",
            "positive action and tool sets are intersected";
      }
   }
   is $perm->check ({ %$call, action => "write" }, "x")->{decision}, "ask",
      "negative action selector narrows positive list";
   is $perm->check ($call, "axb")->{decision}, "ask",
      "automatic tool names are quoted, not regexes";
   is $perm->check ($call)->{decision}, "ask",
      "missing dispatched tool does not match a tool selector";
   $perm->auto_rules ([["allow", "action=*,action!=admin,publish,tool!=x"]]);
   is $perm->check ($call, "axb")->{decision}, "allow",
      "wildcard with exclusions permits unrestricted requested grants";
   is $perm->check ($call, "x")->{decision}, "ask",
      "negative tool selector excludes named tool";
   is $perm->check ($call)->{decision}, "ask",
      "negative tool selector also requires a dispatched tool name";
   is $perm->check ({ action => "read", reason => "test" }, "axb")->{decision}, "allow",
      "omitted request grants are empty";

   for my $spec ("action=typo", "action!=typo") {
      eval { $perm->auto_rules ([["allow", $spec]]) };
      like $@, qr/Unknown action/, "closed action namespace validates $spec";
   }

   $perm->auto_rules ([["allow", "*"]]);
   $perm->{rules} = [{ decision => "allow", action => "^", "sandbox-grants" => "invalid" }];
   is $perm->check ($call, "x")->{decision}, "allow", "automatic match avoids reading invalid saved rules";
   $perm->auto_rules ([]);
   eval { $perm->check ($call, "x") };
   like $@, qr/Unknown sandbox grant/, "saved rules still validated when needed";
}

# Saved tool matchers are independent of application dimensions and labels.
{
   my $perm = AnyEvent::MCP::Server::Permissions->new (
      rules => [
         { decision => "allow", action => "read", tool => "a_b", "sandbox-grants" => "" },
         { decision => "allow", action => "^", tool => '^broker\.', "match.tool" => "echo", "sandbox-grants" => "" },
      ],
   );
   my $call = { action => "read", tool => "a_b", reason => "test" };
   is $perm->check ($call, "a_b")->{decision}, "allow", "saved exact tool matches dispatched name";
   is $perm->check ($call, "a-b")->{decision}, "ask", "saved tool names are exact";
   is $perm->check ($call)->{decision}, "ask", "display tool is not trusted by saved rule";
   my $downstream = { %$call, dimensions => { tool => { value => "echo", label => "Tool", choices => [] } } };
   is $perm->check ($downstream, "broker.echo")->{decision}, "allow", "saved tool regex and dimension both match";
   is $perm->check ($call, "broker.echo")->{decision}, "ask", "missing application dimension cannot match";
   is $perm->check ($downstream, "brokerXecho")->{decision}, "ask", "saved tool regex matches actual name";
}

# Saved multi-grant denials deliberately retain their all-of semantics.
{
   my $perm = AnyEvent::MCP::Server::Permissions->new (
      sandbox_grants => { %$graph, extra => [] },
      rules => [{ decision => "deny", action => "^", "sandbox-grants" => "write,extra" }],
   );
   my $call = { action => "read", reason => "test" };
   is $perm->check ({ %$call, sandbox_grants => ["write"] })->{decision}, "ask",
      "saved denial still requires all specified grants";
   is $perm->check ({ %$call, sandbox_grants => ["all", "extra"] })->{decision}, "deny",
      "saved denial matches all implied grants";
}

done_testing;
