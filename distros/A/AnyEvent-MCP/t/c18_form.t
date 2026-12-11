use common::sense;
use Types::Serialiser ();
use Test::More;
use AnyEvent::Util ();
use AnyEvent::MCP ();
use File::Temp ();
use Cwd ();

my $dir = File::Temp::tempdir (CLEANUP => 1);
my $json = AnyEvent::MCP::json->canonical;

sub write_file {
   my ($path, $text) = @_;
   open my $fh, ">:raw", $path or die "$path: $!";
   print {$fh} $text;
   close $fh or die "$path: $!";
}

local $ENV{PERL5LIB} = join ":", Cwd::abs_path ("t"), Cwd::abs_path ("lib"), grep length, $ENV{PERL5LIB};
local $ENV{PERL5OPT} = join " ", grep length, $ENV{PERL5OPT}, "-MTestUI";
local $ENV{MCP_TEST_UI_QUEUE} = "$dir/queue";
local $ENV{MCP_TEST_UI_LOG} = "$dir/log";
local $ENV{PERL_ANYEVENT_MCP_TCLSH} = "$dir/missing-tclsh";
local $ENV{PERL_ANYEVENT_MCP_TERMINAL} = "$dir/missing-terminal";

sub run_form {
   my ($params, $queue, @options) = @_;
   write_file "$dir/queue", AnyEvent::MCP::encode_json ($queue || []);
   my ($output, $error);
   my $status = AnyEvent::Util::run_cmd (
      [$^X, "-Ilib", "-MPOSIX", "-e",
         'defined POSIX::setsid () or die $!; do shift @ARGV; die $@ if $@;',
         "./bin/anyevent-mcp-form-elicitation", @options],
      "<" => \(AnyEvent::MCP::encode_json $params), ">" => \$output, "2>" => \$error,
   )->recv;
   ($status, length $output ? AnyEvent::MCP::decode_json ($output) : undef, $error)
}

sub dialogs {
   open my $fh, "<:raw", "$dir/log" or die $!;
   map AnyEvent::MCP::decode_json ($_), <$fh>
}

my $form = {
   mode => "form", message => "A real question\nwith a second line",
   requestedSchema => {
      type => "object", required => ["a_choice", "b_text", "c_number", "d_boolean"],
      properties => {
         a_choice => { type => "string", oneOf => [
            { const => "literal!\x1f\n", title => "Selected: !" },
            { const => "other", title => "Other" },
         ], default => "other" },
         b_text => { type => "string", title => "Answer:FBTN", default => "--command=not-an-option", maxLength => 4096 },
         c_number => { type => "number", minimum => 0, maximum => 10, default => 5 },
         d_boolean => { type => "boolean", default => Types::Serialiser::false },
         e_optional => { type => "integer" },
      },
   },
};
my $text = "first line\nsecond 'quoted' \\ line\x1f\x{3c0}\tC:\\tmp\\maps literal \\n and \\t";
my ($status, $response, $error) = run_form ($form, [{
   action => "accept", values => {f0 => "2", f1 => $text, f2 => "3.5", f3 => "3", f4 => ""},
}]);
is $status, 0, "form helper returns a valid response";
is $error, "", "successful form has no diagnostics";
is_deeply $response, {
   action => "accept", content => {
      a_choice => "literal!\x1f\n", b_text => $text, c_number => 3.5, d_boolean => Types::Serialiser::true,
   },
}, "values preserve enum identity, multiline Unicode, quotes, backslashes and controls";
ok Types::Serialiser::is_bool ($response->{content}{d_boolean}), "boolean answer retains its JSON type";
unlike $json->encode ($response), qr/"c_number":"3.5"/, "numeric answer is a JSON number";

{
   my ($arg) = dialogs;
   is $arg->{values}{f0}, 3, "enum default is selected by value";
   is $arg->{values}{f1}, "--command=not-an-option", "initial text is literal widget data";
   my @widgets = @{$arg->{body}[-2]}[3 .. $#{$arg->{body}[-2]}];
   is $widgets[1][0], "entry", "schema title cannot select another widget type";
   is $widgets[1][1]{label}, "Answer:FBTN *", "schema title is literal";
   ok $widgets[1][1]{multiline}, "text widget accepts multiline values";
}

($status, $response, $error) = run_form ($form, [{
   action => "accept", values => {f0 => "2", f1 => $text, f2 => "3.5", f3 => "2", f4 => "7"},
}]);
is $status, 0, "integer and false boolean answers submit";
like $json->encode ($response), qr/"e_optional":7(?:,|})/,
   "validated integer remains a JSON number";
ok Types::Serialiser::is_bool ($response->{content}{d_boolean}) && !$response->{content}{d_boolean},
   "false remains a JSON boolean";
is $response->{content}{b_text}, $text, "multiline text round-trips exactly";

my $optional = { message => "Optional answers", requestedSchema => {
   type => "object", properties => {
      a_choice => { type => "string", enum => ["one", "two"] },
      b_boolean => { type => "boolean" },
      c_number => { type => "number" },
      d_text => { type => "string" },
   },
} };
($status, $response) = run_form ($optional, [{ action => "accept" }]);
is_deeply $response, { action => "accept", content => { d_text => "" } },
   "unset optional choices, booleans and numbers are omitted; empty text is retained";

my $limited = { message => "At least two characters", requestedSchema => {
   type => "object", required => ["answer"],
   properties => { answer => { type => "string", minLength => 2, maxLength => 8 } },
} };
($status, $response) = run_form ($limited, [
   { action => "accept", values => {f0 => "x"} }, { action => "accept", values => {f0 => "fixed"} },
]);
is $response->{content}{answer}, "fixed", "invalid answer is corrected in a second dialog";
{
   my @dialogs = dialogs;
   like $json->encode ($dialogs[-1]{body}), qr/text is too short/, "correction dialog explains validation error";
   is $dialogs[-1]{values}{f0}, "x", "correction retains the entered value";
}
my $retry_text = "one\nsecond\tliteral \\n";
($status, $response) = run_form ($limited, [
   {action => "accept", values => {f0 => $retry_text}}, {action => "accept", values => {f0 => "fixed"}},
]);
is $response->{content}{answer}, "fixed", "multiline invalid input can be corrected";
{
   my @dialogs = dialogs;
   is $dialogs[-1]{values}{f0}, $retry_text, "retry preserves raw multiline text";
}
for my $action ("decline", "cancel", undef) {
   ($status, $response) = run_form ($limited, [{ action => $action }]);
   is_deeply $response, {action => $action // "cancel"}, "decline/cancel/close retains its meaning";
}
{
   local $ENV{MCP_TEST_UI_QUEUE};
   for my $mode ("--tk", "--tty", "--ansi", "--xterm-ansi", "") {
      ($status, $response, $error) = run_form ($limited, [], grep length, $mode);
      ok $status && !defined $response, "$mode unavailable without display or terminal fails";
   }
}
($status, $response, $error) = run_form ($limited, [], "--tty", "--tk");
ok $status && !defined $response && $error =~ /mutually exclusive/, "conflicting explicit interfaces are rejected";

for my $schema (
   { type => "object", properties => { bad => { type => "array" } } },
   { type => "object", properties => { bad => { type => "string", format => "email" } } },
   { type => "object", properties => {}, required => ["missing"] },
   { type => "object", properties => { bad => { type => "string", enum => ["same", "same"] } } },
) {
   ($status, $response, $error) = run_form ({ message => "Unsupported", requestedSchema => $schema });
   ok $status && !defined $response, "unsupported or invalid form schema fails without inventing a response";
}
($status, $response) = run_form ({ mode => "url", message => "Not a form" });
ok $status && !defined $response, "URL elicitation is explicitly unsupported";

# Standard multi-select enum fields use arrays of strings, not joined text.
my $multi = {
   message => "Select grants", requestedSchema => {
      type => "object", properties => {
         a_grants => { type => "array", items => { anyOf => [
            { const => "read", title => "Read files" },
            { const => "write", title => "Modify files" },
         ] }, default => ["write"] },
         b_required => { type => "array", items => { type => "string", enum => ["one", "two"] }, minItems => 1 },
      }, required => ["b_required"],
   },
};
($status, $response, $error) = run_form ($multi, [{
   action => "accept", values => {f0_include => 1, f0_0 => 1, f0_1 => 1, f1_0 => 1, f1_1 => 0},
}]);
is $status, 0, "multi-select form submits";
is_deeply $response->{content}, {a_grants => ["read", "write"], b_required => ["one"]},
   "titled and untitled multi-select enums return arrays";
{
   my @dialogs = dialogs;
   is_deeply $dialogs[-1]{values}, {f0_include => 1, f0_0 => 0, f0_1 => 1, f1_0 => 0, f1_1 => 0},
      "multi-select defaults select offered values";
}
($status, $response) = run_form ($multi, [{
   action => "accept", values => {f0_include => 0, f0_0 => 1, f0_1 => 1, f1_0 => 0, f1_1 => 1},
}]);
is_deeply $response->{content}, {b_required => ["two"]}, "optional array can be omitted";
($status, $response) = run_form ($multi, [
   {action => "accept", values => {f0_include => 1, f0_0 => 0, f0_1 => 0, f1_0 => 0, f1_1 => 0}},
   {action => "accept", values => {f0_include => 1, f0_0 => 0, f0_1 => 0, f1_0 => 1, f1_1 => 0}},
]);
is_deeply $response->{content}, {a_grants => [], b_required => ["one"]},
   "empty selected array is distinct from omission; minimum selection is enforced";
my @multi_dialogs = dialogs;
like $json->encode ($multi_dialogs[-1]{body}), qr/too few selections/, "multi-select retry explains invalid cardinality";

for my $mode (qw(tk ansi xterm-ansi tty)) {
   write_file "$dir/queue", AnyEvent::MCP::encode_json ([{
      action => "submit", values => {name => "Demo test", notes => "One\nTwo", choice => "green", extra => 1},
   }]);
   my ($out, $err);
   my $status = AnyEvent::Util::run_cmd ([$^X, "-Ilib", "bin/anyevent-mcp", "ui-demo", $mode, "widgets"],
      ">" => \$out, "2>" => \$err)->recv;
   is $status, 0, "demo accepts $mode";
   is_deeply AnyEvent::MCP::decode_json ($out), {
      renderer => $mode, action => "submit",
      values => {name => "Demo test", notes => "One\nTwo", choice => "green", enabled => 1, extra => 1},
   }, "demo reports selected values";
   my @dialogs = dialogs;
   is $dialogs[-1]{mode}, $mode, "demo forces selected interface";
}

for my $case (qw(read patch exec script critical)) {
   write_file "$dir/queue", AnyEvent::MCP::encode_json ([{action => "deny-once", values => {message => "Demo denial"}}]);
   my ($out, $err);
   my $status = AnyEvent::Util::run_cmd ([$^X, "-Ilib", "bin/anyevent-mcp", "ui-demo", "tk", $case],
      ">" => \$out, "2>" => \$err)->recv;
   is $status, 0, "permission demo accepts $case";
   is_deeply AnyEvent::MCP::decode_json ($out), {
      renderer => "tk", decision => "deny-once", message => "Demo denial",
   }, "permission demo returns a semantic decision";
   if ($case eq "exec" || $case eq "script") {
      my @dialogs = dialogs;
      my $body = $dialogs[-1]{body};
      my ($summary) = grep $_->[0] eq "spans" && $_->[1]{runs}[0][0] eq "Requested capabilities:",
         @$body[2 .. $#$body];
      is_deeply $summary->[1]{runs}, [
         ["Requested capabilities:", "strong"], ["workdir-write,", "strong"],
         ["host-network,", "warning"], ["ssh-agent", "danger"],
      ], "$case demo showcases all capability severities";
   }
}

write_file "$dir/queue", AnyEvent::MCP::encode_json ([
   {action => "allow-always"},
   {action => "allow-always", values => {dim_workdir => "any", lifetime => "3600", "grant_host-network" => 0}},
]);
{
   my ($out, $err);
   my $status = AnyEvent::Util::run_cmd ([$^X, "-Ilib", "bin/anyevent-mcp", "ui-demo", "tk"],
      ">" => \$out, "2>" => \$err)->recv;
   is $status, 0, "default demo exercises persistent rule creation";
   is_deeply AnyEvent::MCP::decode_json ($out), {
      renderer => "tk", decision => "allow-always", scopes => {subject => "exact", workdir => "any"},
      lifetime => "3600", sandbox_grants => ["workdir-write"],
   }, "demo returns the simulated rule decision";
   my @dialogs = dialogs;
   my $body = $json->encode ($dialogs[-1]{body});
   like $body, qr/"label":"ssh-agent","name":"grant_ssh-agent","role":"danger"/,
      "demo rule editor offers a dangerous capability";
}

done_testing;
