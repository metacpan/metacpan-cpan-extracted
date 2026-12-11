use common::sense;
use AnyEvent::MCP ();
use Test::More;
BEGIN {
   plan skip_all => "extended permission_ui test (PERL_ANYEVENT_MCP_TESTS=1)"
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
}

use Cwd ();
use AnyEvent::Util ();
use AnyEvent::MCP::Server::Permissions ();
use AnyEvent::MCP::Server::Request ();
use AnyEvent::MCP::Permissions::Ask ();
use File::Temp ();

my $dir = File::Temp::tempdir (CLEANUP => 1);
my $json = AnyEvent::MCP::json->canonical;
my $request = {
   version => 1, action => "write",
   decisions => [qw(allow-once deny-once allow-always deny-always)],
   lifetimes => [map { +{ value => $_->[0], label => $_->[1] } } AnyEvent::MCP::Server::Permissions::lifetimes ()],
   lifetime_default => "indefinite",
   dimensions => { subject => { label => "File", value => "/one/file",
      choices => [
         { label => "This file", id => "exact" },
         { label => "Containing directory", id => "directory" },
      ],
   } },
   reason => "Change the file", sandbox_grants => ["write"], sandbox_grant_choices => ["read", "write"],
   sandbox_grant_descriptions => { read => "Read files", write => "Modify files" },
};

sub write_file {
   my ($path, $data) = @_;
   open my $fh, ">", $path or die $!;
   print {$fh} $data;
   close $fh or die $!;
}

local $ENV{PERL5LIB} = join ":", Cwd::abs_path ("t"), Cwd::abs_path ("lib"), grep length, $ENV{PERL5LIB};
local $ENV{PERL5OPT} = join " ", grep length, $ENV{PERL5OPT}, "-MTestUI";
local $ENV{MCP_TEST_UI_QUEUE} = "$dir/queue";
local $ENV{MCP_TEST_UI_LOG} = "$dir/log";
local $ENV{PERL_ANYEVENT_MCP_TCLSH} = "$dir/missing-tclsh";
local $ENV{PERL_ANYEVENT_MCP_TERMINAL} = "$dir/missing-terminal";
my @prompt_options;

sub prompt {
   my ($request, @answers) = @_;
   write_file "$dir/queue", AnyEvent::MCP::encode_json (\@answers);
   my ($output, $error);
   my $status = AnyEvent::Util::run_cmd (
      [$^X, "-Ilib", "-MPOSIX", "-e",
         'defined POSIX::setsid () or die $!; do shift @ARGV; die $@ if $@;',
         "./bin/anyevent-mcp-askpermission", @prompt_options],
      "<" => \(AnyEvent::MCP::encode_json $request), ">" => \$output, "2>" => \$error,
   )->recv;
   is $status, 0, "permission helper returns a decision";
   diag $error if $status;
   AnyEvent::MCP::decode_json $output
}

sub dialogs {
   open my $fh, "<:raw", "$dir/log" or die $!;
   map AnyEvent::MCP::decode_json ($_), <$fh>
}

sub widgets {
   my ($node) = @_;
   ($node, map widgets ($_), @$node[2 .. $#$node])
}

is +(AnyEvent::MCP::Server::Permissions->new)->{ask}, "helper", "approval defaults to local helper";
my $decision = prompt $request, {action => "allow-once", values => {message => "Not a denial"}};
is_deeply $decision, {decision => "allow-once"}, "allow-once discards denial message";
$decision = prompt $request, {action => "deny-once", values => {message => "Wrong target"}};
is_deeply $decision, {decision => "deny-once", message => "Wrong target"}, "deny-once retains reason";
{
   my ($arg) = dialogs;
   my @widgets = widgets $arg->{body};
   is $arg->{default}, "default", "Return is a separate default action";
   is $arg->{focus}, "message", "initial focus is denial message";
   is_deeply [map $_->[1]{action}, grep $_->[0] eq "button", @widgets],
      [qw(deny-once deny-always allow-always allow-once)], "initial decisions are ordered";
   ok !(grep $_->[0] eq "choice" || $_->[0] eq "check", @widgets), "rule selectors only on second screen";
}

my $multiline = { %$request, reason => "Execute in Vim\n\necho 'hello'\x1b" };
like AnyEvent::MCP::Permissions::Ask::message ($multiline),
   qr/Reason: Execute in Vim\n\necho 'hello'\\u\{1B\}/,
   "MCP and terminal reasons preserve newlines and escape terminal controls";
my $source = "\x{03c0}\nprint \"ok\";\0\x1b";
my $preview = {%$request, details => {"View stdin" => $source}};
$decision = prompt $preview, {action => "allow-once"};
is $decision->{decision}, "allow-once", "detail preview does not alter decision";
{
   my @dialogs = dialogs;
   my ($detail) = grep $_->[0] eq "detail", widgets ($dialogs[-1]{body});
   is $detail->[1]{text}, AnyEvent::MCP::Permissions::Ask::detail_text ("View stdin", $source),
      "detail widget receives bounded literal data";
}


my $patch_details = {
   %$request,
   details => {
      "View patch" => "File: /one/file\n\n@@ -1 @@\n-old\n+new\n",
      "More: context" => "second detail\n",
   },
};
$decision = prompt $patch_details, {action => "deny-once", values => {message => "Wrong change"}};
is_deeply $decision, {decision => "deny-once", message => "Wrong change"}, "multiple details retain denial";
{
   my @dialogs = dialogs;
   is_deeply [map $_->[1]{label}, grep $_->[0] eq "detail", widgets ($dialogs[-1]{body})],
      ["More: context", "View patch"], "detail labels remain sorted";
}
like AnyEvent::MCP::Permissions::Ask::message ($patch_details),
   qr/View patch: .*File: \/one\/file.*-old\n\+new\n/s,
   "native MCP and terminal messages include the generic patch preview";
like AnyEvent::MCP::Permissions::Ask::detail_text ("Long", "x" x 65537),
   qr/65537 characters.*INCOMPLETE PREVIEW.*(?:x{16384}){4}\z/s,
   "shared detail formatter bounds the visible preview";
my $invalid = eval {
   AnyEvent::MCP::Server::Permissions->new->check ({
      action => "read", sandbox_grants => [], reason => "invalid detail",
      details => { Broken => [] },
   });
   1
};
ok !$invalid && $@ =~ /detail must be text/, "permission boundary rejects non-text details";

my $path_request = {
   %$request, dimensions => {}, paths => ["/one/file", "/two/file"],
};
my $configured_path = "/projects/../projects/code";
my $scoped_description = {
   %$path_request, sandbox_grants => ["write"],
   sandbox_grant_descriptions => {
      read => "Read files in selected workdir \"$configured_path\"",
      write => "Change files in selected workdir \"$configured_path\"",
   },
};
my $shared_message = AnyEvent::MCP::Permissions::Ask::message ($scoped_description);
like $shared_message, qr/\APermission request\nRequested sandbox grants: write\n/,
   "MCP and TTY display requested grants near top of prompt";

my $elicitation_schema = AnyEvent::MCP::Permissions::Ask::schema ($scoped_description);
ok $elicitation_schema->{properties}{message}
   && $elicitation_schema->{properties}{sandbox_grants}{type} eq "array"
   && !exists $elicitation_schema->{properties}{subject},
   "MCP choice form supports grant reduction without persistent scopes";
my $rule_schema = AnyEvent::MCP::Permissions::Ask::schema ($scoped_description, "rule",
   { decision => "allow-always", message => "Thanks" });
is_deeply $rule_schema->{properties}{sandbox_grants}{default}, ["write"],
   "MCP rule form defaults grant selection to the original request";

my $workdir_request = {
   %$request, name => "default",
   dimensions => { %{$request->{dimensions}}, workdir => {
      label => "Workdir", value => "/projects/one",
      choices => [
         { label => "This workdir: /projects/one", id => "exact" },
         { label => "Any configured workdir, including future ones", id => "any" },
      ],
   } },
   multibroker_alias => "cerebro-fs",
};
like AnyEvent::MCP::Permissions::Ask::message ($workdir_request),
   qr/Server: "default".*Multibroker alias: "cerebro-fs".*Workdir: "\/projects\/one"/s,
   "native and terminal permission prompts distinguish multibroker aliases";
$decision = prompt $workdir_request,
   {action => "allow-always"}, {action => "allow-always", values => {dim_workdir => "any"}};
is $decision->{scopes}{workdir}, "any", "rule may cover all current and future workdirs";
{
   my @dialogs = dialogs;
   my @widgets = widgets ($dialogs[-1]{body});
   my ($choice) = grep $_->[0] eq "choice" && $_->[1]{name} eq "dim_workdir", @widgets;
   is_deeply $choice->[1]{choices},
      [["exact", "This workdir: /projects/one"], ["any", "Any configured workdir, including future ones"]],
      "matching policy leads in the selector; concrete value follows";
   is $choice->[1]{label_role}, "field", "scope field label has normal contrast";
   ok !(grep $_->[0] eq "label" && $_->[1]{text} eq "Current value", @widgets), "no duplicate current-value label";
   ok !(grep $_->[0] eq "detail" && $_->[1]{label} eq "View current Workdir", @widgets),
      "short workdir needs no separate viewer";
}

my $ordered_request = {
   %$request,
   dimension_order => [qw(instance method input)],
   dimensions => {
      input => {
         label => "RPC arguments", value => "hash-123",
         choices => [{ label => "Exact arguments", id => "exact" },
            { label => "Any arguments", id => "any" }],
      },
      method => {
         label => "RPC method", value => "scripts.list",
         choices => [{ label => "This method", id => "exact" },
            { label => "Any script method", id => "scripts" }],
      },
      instance => {
         label => "Extension", value => "scriptcat:abcd",
         choices => [{ label => "This instance", id => "exact" },
            { label => "Any ScriptCat", id => "scriptcat" }],
      },
   },
};
is_deeply [AnyEvent::MCP::Permissions::Ask::dimension_names ($ordered_request)],
   [qw(instance method input)], "application-specific permission display order";
my $ordered_message = AnyEvent::MCP::Permissions::Ask::message ($ordered_request);
ok index ($ordered_message, 'Extension:') < index ($ordered_message, 'RPC method:')
   && index ($ordered_message, 'RPC method:') < index ($ordered_message, 'RPC arguments:'),
   "terminal/native request text follows display order";
$decision = prompt $ordered_request,
   {action => "allow-always"}, {action => "allow-always", values => {dim_method => "scripts"}};
is_deeply [@{$decision->{scopes}}{qw(instance method input)}],
   [qw(exact scripts exact)], "ordered scope selection retains matcher names";
{
   my @dialogs = dialogs;
   is_deeply [map $_->[1]{name}, grep $_->[0] eq "choice" && $_->[1]{name} =~ /^dim_/, widgets ($dialogs[-1]{body})],
      [qw(dim_instance dim_method dim_input)], "scope selectors follow explicit order";
}
is_deeply [AnyEvent::MCP::Permissions::Ask::dimension_names ($workdir_request)],
   [qw(subject workdir)], "requests without explicit ordering remain alphabetical";

my $remembered_workdir = {
   %$workdir_request, lifetime_default => "3600",
   dimensions => {
      %{$workdir_request->{dimensions}},
      workdir => { %{$workdir_request->{dimensions}{workdir}}, default => "any" },
   },
};
$decision = prompt $remembered_workdir, {action => "allow-always"}, {action => "allow-always"};
is $decision->{scopes}{workdir}, "any", "remembered scope is selected";
is $decision->{lifetime}, "3600", "remembered lifetime is selected";

my $fixed_host = {
   %$request,
   dimensions => { host => {
      label => "Host", value => "remote ssh buildhost",
      choices => [{ label => "This remote host", id => "exact" }],
   } },
};
my $host_schema = AnyEvent::MCP::Permissions::Ask::schema ($fixed_host, "rule",
   { decision => "allow-always" });
ok !exists $host_schema->{properties}{dim_host},
   "native rule form omits a single-option host scope";
$decision = prompt $fixed_host, {action => "allow-always"}, {action => "allow-always"};
ok !exists $decision->{scopes}{host}, "single-option scope is implicit";
$decision = AnyEvent::MCP::Permissions::Ask::decision ($fixed_host,
   { action => "accept", content => { decision => "allow-always", sandbox_grants => ["read"] } },
   "rule", { decision => "allow-always" });
ok !exists $decision->{scopes}{host}, "native rule leaves the only host scope implicit";
eval { AnyEvent::MCP::Permissions::Ask::decision ($fixed_host,
   { action => "accept", content => { decision => "allow-always", sandbox_grants => ["read"], dim_host => "other" } },
   "rule", { decision => "allow-always" }) };
like $@, qr/Unknown permission form field/, "implicit host scope cannot be overridden";

for my $seconds (900, 3600, 57600) {
   my $answer = prompt $request, {action => "allow-always"},
      {action => "allow-always", values => {lifetime => "$seconds", grant_read => 1, grant_write => 0}};
   is $answer->{lifetime}, "$seconds", "rule retains selected lifetime";
   is_deeply $answer->{sandbox_grants}, ["read"], "rule may reduce grants";
   ok !exists $answer->{rule}, "helper does not construct saved rule";
}

$decision = prompt $request,
   {action => "allow-always", values => {message => "Not a denial"}}, {action => "back"},
   {action => "deny-always", values => {message => "Do not repeat"}},
   {action => "deny-always", values => {lifetime => "900"}};
is_deeply $decision, {decision => "deny-always", scopes => {subject => "exact"}, message => "Do not repeat", lifetime => "900"},
   "Back permits a different decision and preserves denial reason";
my $expanded = prompt {%$request, sandbox_grant_choices => [qw(host-network read write)]},
   {action => "allow-always"}, {action => "allow-always", values => {"grant_host-network" => 1}};
is_deeply $expanded->{sandbox_grants}, [qw(host-network write)], "future rule can select additional grants";
my $exact = {%$path_request, paths => ["/root/SCHMORP-PERL.md"]};
$decision = prompt $exact, {action => "deny-always"}, {action => "deny-always"};
is $decision->{path}, "/root/SCHMORP-PERL.md", "deny rule defaults to exact path";
$decision = prompt $exact, {action => "deny-always"}, {action => "deny-always", values => {path => ""}};
ok exists $decision->{path} && !defined $decision->{path}, "all-path denial is explicit null";
$decision = prompt $request, {action => undef};
is_deeply $decision, {decision => "deny-once"}, "closing prompt denies";
$decision = prompt $request, {error => "Renderer failed\n"};
is_deeply $decision, {decision => "deny-once"}, "renderer failure denies";

# A generic form renderer does not have to understand permission rules or IDs.
{
   my $form_helper = "$dir/form-helper";
   write_file $form_helper, "#!$^X\n" . q{
use common::sense;
use JSON::PP ();
local $/;
my $params = JSON::PP::decode_json <STDIN>;
my $properties = $params->{requestedSchema}{properties};
open my $log, ">>", $ENV{MCP_TEST_PERMISSION_FORM_LOG} or die $!;
print {$log} JSON::PP::encode_json $params, "\n";
close $log or die $!;
my $content = { decision => "allow-always" };
if (exists $properties->{dim_subject}) {
   $content->{dim_subject} = $properties->{dim_subject}{oneOf}[1]{const};
   $content->{sandbox_grants} = ["read"];
   $content->{lifetime} = $properties->{lifetime}{oneOf}[2]{const};
}
print JSON::PP::encode_json { action => "accept", content => $content };
};
   chmod 0700, $form_helper or die $!;
   local $ENV{PERL_ANYEVENT_MCP_ELICITATION_HELPER} = $form_helper;
   local $ENV{MCP_TEST_PERMISSION_FORM_LOG} = "$dir/permission-forms";
   @prompt_options = ("--form");
   my $answer = prompt $request;
   @prompt_options = ();
   is_deeply $answer, { decision => "allow-always", sandbox_grants => ["read"],
      scopes => { subject => "directory" }, lifetime => "3600",
   }, "generic form adapter returns a complete semantic answer";
   open my $log, "<", "$dir/permission-forms" or die $!;
   my @forms = map AnyEvent::MCP::decode_json ($_), <$log>;
   close $log;
   is scalar @forms, 2, "generic renderer receives the two ordinary forms";
   ok !(grep exists $_->{dimensions} || exists $_->{action_matcher}, @forms),
      "generic renderer needs no permission-specific request structure";
}

# Rule deletion is a standalone command, by configured profile or explicit path.
SKIP: {
   skip "build scripts with make before rule management tests", 22
      unless -x "blib/script/anyevent-mcp-askpermission";
   my $scripts = Cwd::abs_path "blib/script";
   local $ENV{XDG_CONFIG_HOME} = "$dir/config";
   local $ENV{PATH} = "$dir:$scripts:$ENV{PATH}";
   mkdir "$dir/config" or die $!;
   mkdir "$dir/config/anyevent-mcp" or die $!;
   mkdir "$dir/config/anyevent-mcp/rules" or die $!;
   my $file = "$dir/config/anyevent-mcp/rules/fs-default.ini";
   write_file $file, "[rule]\ndecision=allow\naction=one\nsandbox-grants=\n\n[rule]\ndecision=deny\naction=two\ntool=other\n";
   chmod 0600, $file or die $!;
   write_file "$dir/queue", $json->encode ([
      { action => "delete", values => {index => 1} },
      { action => "close" },
   ]);
   my ($output, $error);
   my $status = AnyEvent::Util::run_cmd ([$^X, "-Ilib", "bin/anyevent-mcp", "manage-rules", "fs-default"],
      ">" => \$output, "2>" => \$error)->recv;
   is $status, 0, "anyevent-mcp manage-rules fs-default starts standalone rule manager";
   my $permissions = AnyEvent::MCP::Server::Permissions->new (file => $file);
   is_deeply $permissions->rules, [{ decision => "deny", action => "two", tool => "other" }],
      "short-name rule manager locates correct profile and deletes selected rule";
   write_file "$dir/queue", $json->encode ([{ action => "close" }]);
   $status = AnyEvent::Util::run_cmd ([$^X, "-Ilib", "bin/anyevent-mcp", "manage-rules-file", $file],
      ">" => \$output, "2>" => \$error)->recv;
   is $status, 0, "manage-rules-file accepts an explicit permission file path";
   $status = AnyEvent::Util::run_cmd ([$^X, "-Ilib", "bin/anyevent-mcp", "manage-rules", "../untrusted"],
      ">" => \$output, "2>" => \$error)->recv;
   isnt $status, 0, "short-name rule manager rejects paths and traversal";
   # Moving changes precedence, so check both directions against a real file.
   my $initial = "[rule]\ndecision=deny\naction=one\n\n[rule]\ndecision=deny\naction=two\n\n[rule]\ndecision=deny\naction=three\n\n";
   write_file $file, $initial;
   my $run = sub {
      my ($command, @args) = @_;
      my ($out, $err);
      my $rc = AnyEvent::Util::run_cmd ([$^X, "-Ilib", "bin/anyevent-mcp", $command, @args],
         ">" => \$out, "2>" => \$err)->recv;
      ($rc, $err // "")
   };
   write_file "$dir/queue", $json->encode ([{ action => "up", values => {index => 2} }, { action => "close" }]);
   ($status, $error) = $run->("manage-rules", "fs-default");
   is $status, 0, "Move up completes";
   is_deeply [map $_->{action}, @{$permissions->rules}], [qw(two one three)],
      "Move up changes saved rule precedence";
   write_file "$dir/queue", $json->encode ([{ action => "down", values => {index => 1} }, { action => "close" }]);
   ($status, $error) = $run->("manage-rules", "fs-default");
   is $status, 0, "Move down completes";
   is_deeply [map $_->{action}, @{$permissions->rules}], [qw(one two three)],
      "Move down restores saved rule order";

   my $editor_script = "#!$^X\n" . q{
use strict; use warnings;
my $mode = $ENV{ANYEVENT_MCP_TEST_EDITOR_MODE} // "append";
die "editor was not given the original rules file\n" unless $ARGV[-1] eq $ENV{ANYEVENT_MCP_TEST_EDITOR_TARGET};
exit 7 if $mode eq "fail";
open my $fh, ">>", $ARGV[-1] or die $!;
print {$fh} $mode eq "invalid" ? "this is not an INI rule\n"
   : "\n[rule]\ndecision=deny\naction=edited\n";
close $fh or die $!;
if ($mode eq "conflict") {
   open my $original, ">>", $ENV{ANYEVENT_MCP_TEST_EDITOR_TARGET} or die $!;
   print {$original} "\n[rule]\ndecision=deny\naction=concurrent\n";
   close $original or die $!;
}
};
   write_file "$dir/mock-editor", $editor_script;
   chmod 0700, "$dir/mock-editor" or die $!;
   local $ENV{VISUAL} = "$dir/mock-editor --with-option";
   local $ENV{EDITOR} = "/nonexistent/editor";
   local $ENV{ANYEVENT_MCP_TEST_EDITOR_MODE} = "append";
   local $ENV{ANYEVENT_MCP_TEST_EDITOR_TARGET} = $file;

   write_file $file, $initial;
   ($status, $error) = $run->("edit-rules", "fs-default");
   is $status, 0, "edit-rules uses VISUAL with arguments";
   is_deeply [map $_->{action}, @{$permissions->rules}], [qw(one two three edited)],
      "editor modifies the actual rule file, retaining rule ordering";
   is +(stat $file)[2] & 077, 0, "edited rule file remains private";

   write_file $file, $initial;
   $ENV{ANYEVENT_MCP_TEST_EDITOR_MODE} = "fail";
   ($status, $error) = $run->("edit-rules-file", $file);
   isnt $status, 0, "failed editor is reported as an error";
   is_deeply [map $_->{action}, @{$permissions->rules}], [qw(one two three)],
      "failed editor does not change the original rules";

   $ENV{ANYEVENT_MCP_TEST_EDITOR_MODE} = "invalid";
   ($status, $error) = $run->("edit-rules", "fs-default");
   is $status, 0, "editor's successful save is authoritative, without wrapper validation";
   {
      open my $invalid_fh, "<", $file or die $!;
      local $/;
      my $edited_text = <$invalid_fh>;
      close $invalid_fh;
      like $edited_text, qr/this is not an INI rule\n\z/,
         "even invalid syntax remains in directly edited file";
   }
   eval { $permissions->rules };
   like $@, qr/invalid INI line/,
      "invalid edited file fails authorization without discarding rules";

   write_file $file, $initial;
   $ENV{ANYEVENT_MCP_TEST_EDITOR_MODE} = "conflict";
   ($status, $error) = $run->("edit-rules", "fs-default");
   is $status, 0, "wrapper delegates concurrent changes to the editor";
   is_deeply [map $_->{action}, @{$permissions->rules}], [qw(one two three edited concurrent)],
      "editor writes directly and preserves both modifications";

   $ENV{ANYEVENT_MCP_TEST_EDITOR_MODE} = "append";
   write_file $file, $initial;
   write_file "$dir/sensible-editor", $editor_script;
   chmod 0700, "$dir/sensible-editor" or die $!;
   $ENV{VISUAL} = "/nonexistent/visual";
   ($status, $error) = $run->("edit-rules", "fs-default");
   is $status, 0, "falls back from missing VISUAL/EDITOR to sensible-editor";
   ok +(grep $_->{action} eq "edited", @{$permissions->rules}),
      "sensible-editor fallback edits the requested profile";

   write_file $file, $initial;
   unlink "$dir/sensible-editor" or die $!;
   write_file "$dir/vi", $editor_script;
   chmod 0700, "$dir/vi" or die $!;
   local $ENV{PATH} = $dir;
   my ($out, $err);
   $status = AnyEvent::Util::run_cmd ([$^X, "-Ilib", "bin/anyevent-mcp-askpermission", "--edit-rules", $file],
      ">" => \$out, "2>" => \$err)->recv;
   is $status, 0, "falls back to vi when no other editor exists";
   ok +(grep $_->{action} eq "edited", @{$permissions->rules}),
      "vi fallback edits the requested rule file";

}

# Standalone rule editing must not depend on the application's grant registry.
{
   my $file = "$dir/manage-grants.ini";
   my $initial = "[preferences]\nlifetime=10800\nchoice.subject=exact\n"
      . "\n[rule]\ndecision=allow\naction=read\nsandbox-grants=workdir-read\n"
      . "\n[rule]\ndecision=allow\naction=write\nsandbox-grants=workdir-write,host-network\n"
      . "\n[rule]\ndecision=deny\naction=exec\nexpires=1\n";
   write_file $file, $initial;
   write_file "$dir/queue", $json->encode ([
      {action => "up", values => {index => 2}},
      {action => "close"},
   ]);
   my ($out, $err);
   my @cmd = ($^X, "-Ilib", "bin/anyevent-mcp-askpermission", "--manage-rules", $file);
   my $status = AnyEvent::Util::run_cmd (\@cmd, ">" => \$out, "2>" => \$err)->recv;
   is $status, 0, "rule manager works with application-specific grants";
   my @dialogs = dialogs;
   my ($list) = grep $_->[0] eq "list", @{$dialogs[-2]{body}}[2 .. $#{$dialogs[-2]{body}}];
   is $list->[1]{lines}, 3, "list height is a scalar row count";
   is scalar @{$list->[1]{rows}}, 3, "list contains the actual rules";
   is scalar @{$list->[1]{rows}[0]}, 8, "list rows have one identity and seven columns";
   like $json->encode ($dialogs[-2]{body}), qr/workdir-write,host-network/, "manager displays rules with unknown grants";
   like $json->encode ($dialogs[-1]{body}), qr/\(expired\)/, "manager identifies expired saved rules";
   my $p = AnyEvent::MCP::Server::Permissions->new (file => $file,
      sandbox_grants => {"workdir-read" => [], "workdir-write" => ["workdir-read"], "host-network" => []});
   is_deeply [map $_->{action}, @{$p->rules}], [qw(write read)], "manager reorders the actual active rules";
   my ($rules, $prefs) = $p->_read_rules (1);
   is_deeply [map $_->{action}, @$rules], [qw(write read exec)], "manager preserves expired rules";
   is_deeply $prefs, {lifetime => "10800", "choice.subject" => "exact"}, "manager preserves preferences";
   is $rules->[0]{"sandbox-grants"}, "workdir-write,host-network", "manager preserves capability names";
   eval { AnyEvent::MCP::Server::Permissions->new (file => $file) };
   like $@, qr/\Q$file\E:/,
      "authorization refuses policy with unknown capabilities at startup";

   my $broken = $initial . "\nnot an INI line\n";
   write_file $file, $broken;
   write_file "$dir/queue", $json->encode ([{action => "close"}]);
   $status = AnyEvent::Util::run_cmd (\@cmd, ">" => \$out, "2>" => \$err)->recv;
   isnt $status, 0, "manager reports malformed file instead of an empty rule list";
   like $err, qr/invalid INI line/, "manager reports parse error";
   is AnyEvent::MCP::file_load ($file), $broken, "manager does not rewrite a malformed file";
}

# A remote prepared request must not choose a local rules file.
my ($success, $result);
my $helper = AnyEvent::MCP::Permissions::Ask->new (helper => [$^X, "-MJSON::PP", "-e", q{
   local $/; my $request = decode_json <STDIN>;
   print encode_json { decision => "deny-once", saw_file => exists $request->{rules_file} ? 1 : 0 };
}]);
my $cv = AE::cv;
my $projection = AnyEvent::MCP::Server::Permissions->new (sandbox_grants => { read => [], write => ["read"] });
my $private = $projection->check ({
   action => "write", sandbox_grants => ["write"], reason => "test", rules_file => "/untrusted",
})->{request};
$helper->ask ($projection->offer ($private), sub { $cv->send ([@_]) });
($success, $result) = @{$cv->recv};
ok $success && !$result->{saw_file}, "forwarded request cannot select a local rules file";

# Client sandbox_grants cannot switch the default approval authority.
my $p = AnyEvent::MCP::Server::Permissions->new (
   sandbox_grants => { read => [] },
   helper => [$^X, "-e", 'local $/; scalar <STDIN>; print qq({"decision":"deny-once"});'],
);
my $req = AnyEvent::MCP::Server::Request->new (
   protocol_version => "2026-07-28", params => {
      _meta => { "io.modelcontextprotocol/clientCapabilities" => { elicitation => { form => {} } } },
   },
   on_reply => sub { die "Default policy delegated approval to the client\n" },
);
$cv = AE::cv;
$p->require ($req, { action => "read", sandbox_grants => ["read"], reason => "Test local approval" },
   sub { $cv->send ([@_]) });
($success, $result) = @{$cv->recv};
ok !$success && $result eq "Permission denied", "default stays local when the client advertises elicitation";

my $broad = AnyEvent::MCP::Server::Permissions->new (
   sandbox_grants => { read => [], write => ["read"], "host-network" => [] },
   sandbox_grant_descriptions => { read => "Read files" },
   actions => { write => "Modify resources" },
   sandbox_implementation => "bubblewrap",
);
my $wanted = {
   action => "write", sandbox_grants => ["read"], reason => "Read this file",
   sandbox_grant_descriptions => { read => "Misleading untrusted label" },
   action_description => "Misleading untrusted action label",
   sandbox_implementation => "NONE - misleading",
};
my $prepared = $broad->check ($wanted)->{request};
is $prepared->{action_description}, "Modify resources", "action description comes from the server";
is $prepared->{sandbox_implementation}, "bubblewrap", "sandbox implementation comes from the server";
is_deeply $prepared->{sandbox_grant_choices}, [qw(host-network read write)], "selector offers all known sandbox_grants";
is_deeply $prepared->{sandbox_grant_descriptions}, { read => "Read files" },
   "capability descriptions come from the server, not the tool request";
my $dynamic = AnyEvent::MCP::Server::Permissions->new (
   sandbox_grants => { read => [] },
   sandbox_grant_descriptions => sub {
      my ($request) = @_;
      { read => "Read " . $request->{selected_workdir} }
   },
);
is_deeply $dynamic->check ({ %$wanted, action => "read",
   selected_workdir => "/code", sandbox_grant_descriptions => { read => "forged" } })->{request}{sandbox_grant_descriptions},
   { read => "Read /code" }, "trusted per-request descriptions cannot be overridden by tool request";
my $answer = { decision => "allow-always", sandbox_grants => [qw(read host-network)] };
my $granted = $broad->resolve ($wanted, { request => $prepared, decision => $answer });
is_deeply $granted->{sandbox_grants}, ["read"], "broader saved allowance does not enlarge current grant";
is $broad->rules->[0]{"sandbox-grants"}, "read,host-network", "full selection is saved for the future";
is +($broad->check ({ %$wanted, sandbox_grants => ["host-network"] })->{decision}), "allow",
   "future request uses broader persisted allowance";

{
   local $ENV{MCP_TEST_UI_QUEUE};
   for my $mode ("--tty", "--ansi", "--tk", "--xterm-ansi", "") {
      @prompt_options = grep length, $mode;
      is_deeply prompt ($request), {decision => "deny-once"}, "$mode unavailable denies without delegating";
   }
}

done_testing;
