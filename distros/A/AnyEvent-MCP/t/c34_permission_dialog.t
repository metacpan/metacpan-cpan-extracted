use common::sense;
use Test::More;
use AnyEvent::MCP::Permissions::Dialog ();
use AnyEvent::MCP::Server::Permissions ();

{
   package Local::UI;
   sub dialog {
      my ($self, %arg) = @_;
      push @{$self->{seen}}, \%arg;
      @{shift @{$self->{answers}}}
   }
}

my $offer = {
   version => 1,
   action => "admin",
   reason => "Test",
   sandbox_implementation => "bubblewrap",
   sandbox_grants => ["write"],
   sandbox_grant_closure => ["read", "write"],
   sandbox_grant_choices => ["read", "write"],
   dimensions => {
      subject => {
         label => "File",
         value => "x",
         choices => [{id => "exact", label => "This file"}, {id => "any", label => "Any file"}],
         default => "exact",
      },
   },
   paths => ["x"],
   decisions => [qw(allow-once deny-once allow-always deny-always)],
   lifetimes => [{value => "900", label => "15 minutes"}, {value => "indefinite", label => "Indefinite"}],
   lifetime_default => "900",
};

sub run {
   my (@answers) = @_;
   my $ui = bless {answers => \@answers, seen => []}, "Local::UI";
   my $answer = AnyEvent::MCP::Permissions::Dialog::prompt ($ui, $offer);
   ($answer, $ui->{seen})
}

my ($answer, $seen) = run ([undef, {}]);
is_deeply $answer, {decision => "deny-once"}, "window close denies";
is $seen->[0]{default}, "default", "Return has its own action rather than a button";
is $seen->[0]{focus}, "message", "denial message is initially focused";
my ($capabilities) = grep $_->[0] eq "spans" && $_->[1]{runs}[0][0] eq "Requested capabilities:",
   @{$seen->[0]{body}}[2 .. $#{$seen->[0]{body}}];
is_deeply $capabilities->[1]{runs}, [["Requested capabilities:", "strong"], ["write", "strong"]],
   "old offers have bold normal foreground";

{
   local $offer->{multibroker_alias} = "cerebro-fs";
   local $offer->{program} = "mcp-fs";
   local $offer->{name} = "cerebro";
   for my $critical (0, 1) {
      local $offer->{critical} = $critical;
      ($answer, $seen) = run (["allow-always", {}], [undef, {}]);
      for my $dialog (@$seen) {
         is_deeply $dialog->{body}[3], [label => {
            text => '"cerebro-fs" / "mcp-fs" / "cerebro"', role => "heading",
         }], "server identity has its own prominent heading";
         is $dialog->{body}[2][1]{role}, $critical ? "danger" : "eyebrow", "request status retains its role";
      }
   }
}

{
   local $offer->{sandbox_grants} = [qw(write network agent)];
   local $offer->{sandbox_grant_closure} = [qw(read write network agent)];
   local $offer->{sandbox_grant_choices} = [qw(read write inspect network agent)];
   local $offer->{sandbox_grant_severities} = {read => "warning", network => "warning", agent => "danger"};
   ($answer, $seen) = run (["allow-always", {}], [undef, {}]);
   my @spans = grep $_->[0] eq "spans", @{$seen->[0]{body}}[2 .. $#{$seen->[0]{body}}];
   is_deeply $spans[0][1]{runs}, [["Requested capabilities:", "strong"], ["write,", "strong"],
      ["network,", "warning"], ["agent", "danger"]], "requested grant colours remain independent";
   is_deeply $spans[1][1]{runs}, [["Implied capabilities:", "strong"], ["read", "warning"]],
      "implied grants use the same severity hints";
   my ($scroll) = grep $_->[0] eq "vbox" && $_->[1]{scroll}, @{$seen->[0]{body}}[2 .. $#{$seen->[0]{body}}];
   my ($pairs) = grep $_->[0] eq "pairs", map @$_[2 .. $#$_], grep $_->[0] eq "vbox", @$scroll[2 .. $#$scroll];
   is_deeply [map [$_->[0], $_->[2]], @{$pairs->[1]{rows}}],
      [["write", "strong"], ["network", "warning"], ["agent", "danger"], ["read", "warning"]],
      "authority details keep grant severities";
   ($scroll) = grep $_->[0] eq "vbox" && $_->[1]{scroll}, @{$seen->[1]{body}}[2 .. $#{$seen->[1]{body}}];
   my @checks = grep $_->[0] eq "check", map @$_[2 .. $#$_], grep $_->[0] eq "vbox", @$scroll[2 .. $#$scroll];
   is_deeply [map [$_->[1]{name}, $_->[1]{role}], @checks],
      [["grant_write", "strong"], ["grant_network", "warning"], ["grant_agent", "danger"],
       ["grant_read", "warning"], ["grant_inspect", "strong"]],
      "selected grants first, preserving order and severities within both groups";
}

{
   my $permissions = AnyEvent::MCP::Server::Permissions->new (
      sandbox_grants => {read => [], write => ["read"]}, sandbox_grant_severities => {write => "danger"},
   );
   my $prepared = $permissions->check ({action => "write", reason => "Test", sandbox_grants => ["write"],
      sandbox_grant_severities => {write => "normal"}})->{request};
   is_deeply $prepared->{sandbox_grant_severities}, {write => "danger"}, "request cannot override trusted severity";
   for my $native (0, 1) {
      is_deeply $permissions->offer ($prepared, $native)->{sandbox_grant_severities}, {write => "danger"},
         "severity hints reach helper and native offers";
   }
   eval { AnyEvent::MCP::Server::Permissions->new (
      sandbox_grants => {read => []}, sandbox_grant_severities => {read => "pink"},
   ) };
   like $@, qr/Invalid sandbox grant severity/, "invalid server severity is rejected";
}

for my $message ("", " ", "   ", "\t", "\x{a0}") {
   ($answer, $seen) = run (["default", {message => $message}]);
   is_deeply $answer, {decision => "allow-once"}, "blank denial reason allows once";
}
for my $message ("0", "No", "  wrong target  ") {
   ($answer, $seen) = run (["default", {message => $message}]);
   is_deeply $answer, {decision => "deny-once", message => $message}, "nonspace denial reason denies once";
}

($answer, $seen) = run (["allow-once", {message => "ignored"}]);
is_deeply $answer, {decision => "allow-once"}, "explicit one-time approval";

($answer, $seen) = run (["deny-once", {message => "Not this file"}]);
is_deeply $answer, {decision => "deny-once", message => "Not this file"}, "denial with message";

{
   my $space = "\x{a0}";
   for (0, 1) {
      utf8::upgrade $space if $_;
      ($answer, $seen) = run (["deny-once", {message => $space}]);
      is_deeply $answer, {decision => "deny-once"}, "blank explicit denial message ignored (UTF-8 flag $_)";
   }
}

($answer, $seen) = run (
   ["allow-always", {message => ""}],
   ["allow-always", {dim_subject => "exact", grant_read => 0, grant_write => 1, lifetime => "900"}],
);
is_deeply $answer, {decision => "allow-always", scopes => {subject => "exact"},
   sandbox_grants => ["write"], lifetime => "900"}, "persistent allow retains semantic values";
is $seen->[1]{default}, "back", "persistent rule has safe default";
is $seen->[1]{values}{grant_write}, 1, "requested grant selected";
is $seen->[1]{values}{grant_read}, 0, "extra grant not selected";
{
   my $body = $seen->[1]{body};
   my ($scroll) = grep $_->[0] eq "vbox" && $_->[1]{scroll}, @$body[2 .. $#$body];
   my ($choice) = grep $_->[0] eq "choice" && $_->[1]{name} eq "dim_subject",
      @{$scroll->[2]}[2 .. $#{$scroll->[2]}];
   is_deeply $choice->[1]{choices}, [["exact", "This file: x"], ["any", "Any file"]],
      "terse scope label includes the current dimension value";
}

{
   my $value = "x" x 150;
   local $offer->{dimensions}{subject} = {
      label => "Command", value => $value,
      choices => [{id => "command", label => "Exact command: " . substr ($value, 0, 97) . "..."},
                  {id => "all", label => "Any command"}],
   };
   ($answer, $seen) = run (["allow-always", {}], ["allow-always", {
      dim_subject => "command", grant_write => 1, lifetime => "900",
   }]);
   is $answer->{scopes}{subject}, "command", "scope presentation never changes the matcher ID";
   my $encoded = AnyEvent::MCP::encode_json ($seen->[1]{body});
   like $encoded, qr/View current Command/, "long value has a detail viewer";
   like $encoded, qr/\Q$value\E/, "detail viewer retains the complete long value";
}

($answer, $seen) = run (
   ["deny-always", {message => "No"}],
   ["deny-always", {dim_subject => "any", path => "", lifetime => "indefinite"}],
);
is_deeply $answer, {decision => "deny-always", scopes => {subject => "any"},
   path => undef, lifetime => "indefinite", message => "No"}, "persistent deny, all paths";

($answer, $seen) = run (
   ["allow-always", {message => "kept"}],
   ["back", {}],
   ["deny-once", {message => "kept"}],
);
is $seen->[2]{values}{message}, "kept", "back preserves denial message";
is $answer->{decision}, "deny-once", "back does not approve";

my @buttons = @{$seen->[0]{body}[-1]}[2 .. 5];
ok !grep($_->[1]{explicit}, @buttons), "admin alone does not require special interaction";

{
   local $offer->{critical} = 1;
   local $offer->{action} = "write";
   ($answer, $seen) = run (
      ["allow-always", {message => ""}],
      ["allow-always", {dim_subject => "exact", grant_read => 0, grant_write => 1, lifetime => "900"}],
   );
   like $seen->[0]{title}, qr/critical/, "critical is independent of action name";
   unlike AnyEvent::MCP::encode_json ($seen->[0]{body}), qr/click or Space/,
      "critical warning does not suggest Space activation";
   is $seen->[0]{default}, "default", "critical prompt has the ordinary virtual Return action";
   is $seen->[0]{default_nonblank}, "message", "critical Return requires a nonblank denial message";
   is $seen->[1]{default}, "", "critical rule disables Return";
   @buttons = @{$seen->[0]{body}[-1]}[2 .. 5];
   is_deeply [map $_->[1]{explicit} ? 1 : 0, @buttons], [0, 0, 1, 1], "only approval buttons require deliberate activation";
   ok $seen->[1]{body}[-1][-1][1]{explicit}, "saving critical allowance requires deliberate activation";
   for my $message ("", " ", "   ", "\t", "\x{a0}") {
      ($answer, $seen) = run (["default", {message => $message}], ["deny-once", {message => "No"}]);
      is scalar @$seen, 2, "blank critical default action leaves the decision pending";
      is_deeply $answer, {decision => "deny-once", message => "No"}, "critical default cannot approve";
   }
   for my $message ("0", "No", "  wrong target  ") {
      ($answer, $seen) = run (["default", {message => $message}]);
      is scalar @$seen, 1, "nonblank critical default action completes the dialog";
      is_deeply $answer, {decision => "deny-once", message => $message}, "critical Return denies once";
   }
   ($answer, $seen) = run (["allow-once", {message => "ignored"}]);
   is_deeply $answer, {decision => "allow-once"}, "deliberate critical approval remains available";
}

{
   local $offer->{lifetime_max} = 365 * 86400;
   ($answer, $seen) = run (
      ["allow-always", {message => ""}],
      ["allow-always", {dim_subject => "any", grant_read => 1, grant_write => 0,
         lifetime => "custom", lifetime_amount => "0", lifetime_unit => "3600"}],
      ["allow-always", {dim_subject => "any", grant_read => 1, grant_write => 0,
         lifetime => "custom", lifetime_amount => "3", lifetime_unit => "3600"}],
   );
   is_deeply $answer, {decision => "allow-always", scopes => {subject => "any"},
      sandbox_grants => ["read"], lifetime => "10800"}, "custom duration uses the chosen units";
   is $seen->[1]{values}{lifetime_amount}, "15", "custom field starts with current duration";
   is $seen->[1]{values}{lifetime_unit}, "60", "custom field selects a readable unit";
   like AnyEvent::MCP::encode_json ($seen->[2]{body}), qr/positive whole number/, "invalid duration is explained";
   is_deeply $seen->[2]{values}, {dim_subject => "any", grant_read => 1, grant_write => 0,
      lifetime => "custom", lifetime_amount => "0", lifetime_unit => "3600"},
      "scope and grants survive correcting the duration";
   for my $dialog (@$seen[1, 2]) {
      my ($scroll) = grep $_->[0] eq "vbox" && $_->[1]{scroll}, @{$dialog->{body}}[2 .. $#{$dialog->{body}}];
      my @checks = grep $_->[0] eq "check", map @$_[2 .. $#$_], grep $_->[0] eq "vbox", @$scroll[2 .. $#$scroll];
      is_deeply [map $_->[1]{name}, @checks], [qw(grant_write grant_read)],
         "initial grant order remains fixed despite changed selection";
   }
   my ($radio) = grep $_->[0] eq "radio", @{$seen->[1]{body}}[2 .. $#{$seen->[1]{body}}];
   is $radio->[1]{name}, "lifetime", "lifetime is a single radio group";
   is_deeply [map $_->[0], @{$radio->[1]{choices}}], [qw(900 indefinite custom)], "custom is alongside the presets";
   is_deeply $radio->[2][1]{select_on_edit}, ["lifetime", "custom"], "editing amount selects custom";
   is_deeply $radio->[3][1]{select_on_edit}, ["lifetime", "custom"], "changing unit selects custom";
   is_deeply [map $_->[1]{action}, @{$seen->[1]{body}[-1]}[2 .. 4]],
      [qw(back deny-once allow-always)], "footer contains only decision actions";

   ($answer, $seen) = run (
      ["deny-always", {message => "No"}],
      ["deny-always", {dim_subject => "any", path => "", lifetime => "900",
         lifetime_amount => "0", lifetime_unit => "60"}],
   );
   is $answer->{lifetime}, "900", "preset ignores inactive custom fields";
   is $answer->{scopes}{subject}, "any", "preset retains rule scope";

   {
      local $offer->{lifetime_default} = "10800";
      local $offer->{lifetimes} = [@{$offer->{lifetimes}}, {value => "10800", label => "3 hours"}];
      ($answer, $seen) = run (["allow-always", {}], ["allow-always", {
         dim_subject => "exact", grant_write => 1, lifetime => "custom",
         lifetime_amount => "3", lifetime_unit => "3600",
      }]);
      is $seen->[1]{values}{lifetime}, "custom", "remembered custom duration selects Custom";
      is $seen->[1]{values}{lifetime_amount}, "3", "remembered custom amount";
      is $seen->[1]{values}{lifetime_unit}, "3600", "remembered custom unit";
      ($radio) = grep $_->[0] eq "radio", @{$seen->[1]{body}}[2 .. $#{$seen->[1]{body}}];
      is_deeply $radio->[1]{choices}, [["900", "15 min"], ["indefinite", "Indefinite"], ["custom", "Custom"]],
         "compact presets with no redundant custom option";
      is $answer->{lifetime}, "10800", "remembered custom duration is preserved";
   }

   for my $content ({lifetime => "custom"}, {lifetime => "custom", lifetime_seconds => 0},
                    {lifetime => "indefinite", lifetime_seconds => 10800}, {lifetime_seconds => 10800}) {
      eval { AnyEvent::MCP::Permissions::Ask::decision ($offer, {
         action => "accept", content => {decision => "allow-always", %$content},
      }, "complete") };
      like $@, qr/(?:Invalid custom|Select Custom)/, "incomplete or contradictory custom duration is rejected";
   }
}

my $p = AnyEvent::MCP::Server::Permissions->new;
my $request = {action => "write", reason => "Test", sandbox_grants => []};
my $prepared = $p->check ($request)->{request};
ok !exists $p->offer ($prepared)->{critical}, "ordinary offer omits critical flag";
$prepared = $p->check ({%$request, critical => 1})->{request};
for my $native (0, 1) {
   my $public = $p->offer ($prepared, $native);
   like AnyEvent::MCP::encode_json ($public), qr/"critical":true/, "critical reaches helper/native offer";
   like AnyEvent::MCP::Permissions::Ask::message ($public), qr/CRITICAL REQUEST/, "form and plain TTY warning";
}

done_testing
