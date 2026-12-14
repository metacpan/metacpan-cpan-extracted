package AnyEvent::MCP::Permissions::Dialog;

use common::sense;
use AnyEvent::MCP ();
use AnyEvent::MCP::Permissions::Ask ();

# The caller's text is not part of the authority description.
sub display {
   my ($s) = @_;
   $s =~ s/([\x00-\x08\x0b-\x1f\x7f-\x9f\x{202a}-\x{202e}\x{2066}-\x{2069}])/sprintf "\\u{%X}", ord $1/ge;
   $s
}

sub label {
   my ($text, $role) = @_;
   [label => { text => display ($text), role => $role || "normal" }]
}

sub grant_role {
   my ($request, $grant) = @_;
   my $severity = $request->{sandbox_grant_severities}{$grant};
   $severity eq "warning" || $severity eq "danger" ? $severity : "strong"
}

sub grant_summary {
   my ($request, $title, @grants) = @_;
   return label ("$title (none)", "strong") unless @grants;

   [spans => {runs => [
      [$title, "strong"],
      (map [display ($grants[$_] . ($_ < $#grants ? "," : "")),
         grant_role ($request, $grants[$_])], 0 .. $#grants),
   ]}]
}

sub button {
   my ($action, $label, $role) = @_;
   [button => { action => $action, label => $label, role => $role || "normal", expand => 1 }]
}

sub panel {
   [vbox => { style => "panel" }, @_]
}

# Large items have an explicitly bounded inline preview, never a silently
# clipped text field. The detail viewer states its own (larger) preview limit.
sub preview {
   my ($title, $s, $limit, $lines, $role) = @_;
   $role ||= "mono";
   my $shown = substr $s, 0, $limit;
   if ($shown =~ /\A((?:[^\n]*\n){$lines})/ && length $1 < length $shown) {
      $shown = $1;
   }
   return label ($s, $role) if length $shown == length $s;

   (
      label ("Incomplete inline preview: " . length ($shown) . " of " . length ($s) . " characters.", "warning"),
      label ($shown . "...", $role),
      [detail => {label => $title, text => AnyEvent::MCP::Permissions::Ask::detail_text ($title, $s)}],
   )
}

sub location {
   my ($request) = @_;
   my $json = AnyEvent::MCP::json;
   my @paths = @{$request->{paths} || []};
   my @info;
   push @info, label ("Workdir: " . $json->encode ($request->{selected_workdir}), "mono")
      if defined $request->{selected_workdir};

   my %paths = map { $_ => 1 } @paths;
   my $argv = ref $request->{context} eq "HASH" && $request->{context}{argv};
   for my $name (AnyEvent::MCP::Permissions::Ask::dimension_names $request) {
      my $dim = $request->{dimensions}{$name};
      next if $name eq "workdir" && defined $request->{selected_workdir}
         && $request->{selected_workdir} eq $dim->{value};
      next if $name eq "subject" && ($paths{$dim->{value}}
         || ref $argv eq "ARRAY" && $dim->{value} eq $json->encode ($argv));
      push @info, preview ("View $dim->{label}", "$dim->{label}: " . $json->encode ($dim->{value}), 480, 4);
   }

   if (@paths) {
      push @info, label ("Affected paths (" . @paths . ")", "section");
      my $all = join "\n", map $json->encode ($_), @paths;
      my @shown = @paths[0 .. (@paths > 4 ? 3 : $#paths)];
      my $first = join "\n", map $json->encode ($_), @shown;
      if (@shown == @paths && length $first <= 1024) {
         push @info, label ($first, "mono");
      } else {
         push @info, label ((@shown < @paths ? "Showing first " . @shown . " of " . @paths . " paths." : "")
               . (length $first > 1024 ? " Path text is shortened." : ""), "warning"),
            label (substr ($first, 0, 1024) . (length $first > 1024 ? "..." : ""), "mono"),
            [detail => {label => "View affected paths (" . @paths . ")",
               text => AnyEvent::MCP::Permissions::Ask::detail_text ("Affected paths", $all)}];
      }
   }
   @info ? panel (@info) : ()
}

sub command {
   my ($request) = @_;
   my $context = $request->{context};
   return unless ref $context eq "HASH" && ref $context->{argv} eq "ARRAY";

   my $argv = $context->{argv};
   my $json = AnyEvent::MCP::json;
   my $exact = $json->encode ($argv);
   my @info = (
      label ("COMMAND / ARGV (" . @$argv . " arguments)", "section"),
      (defined $context->{stdin_bytes}
         ? label ($context->{stdin_bytes} ? "Standard input: $context->{stdin_bytes} bytes ($context->{stdin_encoding})"
                                         : "Standard input: none", $context->{stdin_bytes} ? "warning" : "caption")
         : ()),
   );

   # JSON is unambiguous about argument boundaries; don't imply shell parsing.
   if (length $exact <= 720) {
      push @info, label ("Complete argument vector (JSON; scroll if needed)", "caption"),
                  label ($exact, "mono");
   } else {
      push @info, label ("Argument vector (JSON)", "caption"),
                  preview ("View exact argv", $exact, 720, 4);
   }
   # Show multiline arguments as readable text, independently of JSON escaping.
   my @multiline = grep $argv->[$_] =~ /\n/, 0 .. $#$argv;
   if (@multiline) {
      my $i = $multiline[0];
      push @info, label ("Argument $i (multiline text)", "section"),
                  preview ("View argument $i", $argv->[$i], 720, 6);
      push @info, label ("Other multiline arguments are represented in the argument vector.", "caption") if @multiline > 1;
   }
   panel (@info)
}

sub header {
   my ($request, $rule, $decision, $demo) = @_;
   my $admin = $request->{action} eq "admin";
   my $critical = $request->{critical};
   my $unsandboxed = $request->{sandbox_implementation} =~ /\ANONE\b/i;
   my $json = AnyEvent::MCP::json;
   my $identity = join " / ", map $json->encode ($request->{$_}),
      grep defined $request->{$_}, qw(multibroker_alias program name);
   my $title = join "    ", (defined $request->{tool} ? "Tool: " . $json->encode ($request->{tool}) : ()),
      "Action: " . $json->encode ($request->{action});
   my @grants = @{$request->{sandbox_grants}};
   my %requested = map { $_ => 1 } @grants;
   my @implied = grep !$requested{$_}, @{$request->{sandbox_grant_closure} || []};
   (
      label (join (" / ", ($demo ? "DEMO ONLY" : "ANYEVENT::MCP"),
         $critical ? "CRITICAL REQUEST" : $rule ? "PERSISTENT RULE" : "PERMISSION REQUEST"), $critical ? "danger" : "eyebrow"),
      (length $identity ? label ($identity, "heading") : ()),
      label ($title, "operation"),
      ($rule ? label ($decision eq "allow-always" ? "Allow future matching requests" : "Deny future matching requests", "section")
             : length $request->{action_description} ? label ($request->{action_description}, "caption") : ()),
      grant_summary ($request, $rule ? "Originally requested:" : "Requested capabilities:", @grants),
      (@implied ? grant_summary ($request, "Implied capabilities:", @implied) : ()),
      ($demo ? label ("Simulation: no execution or saved rules.", "caption") : ()),
      ($critical || $admin || $unsandboxed ? [vbox => { style => "alert" },
         ($critical ? label ($rule
            ? "CRITICAL: Return does nothing. Approve deliberately. When in doubt, deny."
            : "CRITICAL: Return never allows. Enter a denial message and press Return to deny.", "danger") : ()),
         ($admin ? label ("ADMINISTRATIVE ACTION: can change available authority.", "danger") : ()),
         ($unsandboxed ? label ("NO SANDBOX: full host-user privileges.", "danger") : ()),
      ] : ()),
   )
}

sub authority {
   my ($request) = @_;
   my @grants = @{$request->{sandbox_grants}};
   my %requested = map { $_ => 1 } @grants;
   my @implied = grep !$requested{$_}, @{$request->{sandbox_grant_closure} || []};

   panel (
      label ("AUTHORITY DETAILS", "section"),
      label ("Sandbox: " . ($request->{sandbox_implementation} || "not specified"), "caption"),
      (@grants || @implied
         ? [pairs => {rows => [map [display ($_), display (($requested{$_} ? "" : "(implied) ")
               . ($request->{sandbox_grant_descriptions}{$_} || "")), grant_role ($request, $_)], @grants, @implied]}]
         : label ("No additional sandbox grants requested.")),
   )
}

sub prompt {
   my ($ui, $request, $demo) = @_;
   $request->{version} == 1 or die "Unsupported permission offer\n";
   my %offered = map { $_ => 1 } @{$request->{decisions}};
   my $message = "";

   my @details = map {
      my $preview = AnyEvent::MCP::Permissions::Ask::detail_text ($_, $request->{details}{$_});
      [detail => { label => display ($_), text => $preview }]
   } sort keys %{$request->{details} || {}};

   while (1) {
      my ($action, $values) = $ui->dialog (
         title   => $demo ? "MCP permission demo" : $request->{critical} ? "MCP critical permission request" : "MCP permission request",
         default => "default",
         ($request->{critical} ? (default_nonblank => "message") : ()),
         focus   => "message",
         values  => { message => $message },
         width   => 1060,
         body    => [vbox => {},
            header ($request, 0, undef, $demo),
            [vbox => {scroll => 1, expand => 1},
               command ($request),
               location ($request),
               @details,
               authority ($request),
               panel (
                  label ("CALLER'S EXPLANATION", "section"),
                  preview ("View caller explanation", $request->{reason}, 480, 4, "normal"),
                  label ("The explanation and preview are not restrictions on authority.", "caption"),
               ),
            ],
            [entry => {name => "message", label => $request->{critical}
               ? "Denial message (Return denies if nonblank)"
               : "Denial message (Return allows if blank, denies otherwise)", max => 2048}],
            [hbox => {},
               button ("deny-once", "Deny once"),
               ($offered{"deny-always"} ? button ("deny-always", "Deny rule...") : ()),
               ($offered{"allow-always"} ? [button => {action => "allow-always", label => "Allow rule...",
                  expand => 1, explicit => $request->{critical} ? 1 : 0, role => $request->{critical} ? "danger" : "normal"}] : ()),
               [button => {action => "allow-once", label => "Allow once", expand => 1,
                  explicit => $request->{critical} ? 1 : 0, role => $request->{critical} ? "danger" : "normal"}],
            ],
         ],
      );

      return {decision => "deny-once"} unless defined $action;
      $message = $values->{message};
      if ($action eq "default") {
         # \S on older perls depends on the string's UTF-8 flag (e.g. U+00A0).
         next if $request->{critical} && $message !~ /\P{White_Space}/;
         $action = $message =~ /\P{White_Space}/ ? "deny-once" : "allow-once";
      }
      my $answer = AnyEvent::MCP::Permissions::Ask::decision ($request, {
         action => "accept", content => {decision => $action, message => $message},
      }, "choice");

      return $answer unless $action =~ /-always\z/;
      $answer = rule ($ui, $request, $answer, $demo);
      return $answer unless $answer->{decision} eq "back";
   }
}

my @duration_units = (["60", "Minutes"], ["3600", "Hours"], ["86400", "Days"], ["604800", "Weeks"], ["1", "Seconds"]);

sub duration_fields {
   my ($values, $current, $max) = @_;
   @$values{qw(lifetime_amount lifetime_unit)} = ("1", "3600");
   if (AnyEvent::MCP::Permissions::Ask::valid_duration ($current, $max)) {
      for my $unit (sort {$b->[0] <=> $a->[0]} @duration_units) {
         next if $current % $unit->[0];
         @$values{qw(lifetime_amount lifetime_unit)} = ("" . ($current / $unit->[0]), $unit->[0]);
         last;
      }
   }
}

sub selected_duration {
   my ($values, $max) = @_;
   my ($unit) = grep $_->[0] eq $values->{lifetime_unit}, @duration_units;
   return unless $unit && AnyEvent::MCP::Permissions::Ask::valid_duration
      ($values->{lifetime_amount}, int ($max / $unit->[0]));
   "" . ($values->{lifetime_amount} * $unit->[0])
}

# Scope labels are supplied by the application, not derived from matcher IDs.
sub scope_label {
   my ($s, $dim) = @_;
   if (lc $s eq "this " . lc $dim->{label} || lc $s eq "exact " . lc $dim->{label}) {
      # A terse label explicitly referring to the current dimension.
      my $value = $dim->{value};
      $value = substr ($value, 0, 97) . "..." if length $value > 100;
      $s .= ": $value";
   }
   $s =~ s/\n/\\n/g;
   $s =~ s/\t/\\t/g;
   display ($s)
}

sub rule {
   my ($ui, $request, $previous, $demo) = @_;
   my $decision = $previous->{decision};
   my $allow = $decision eq "allow-always";
   my $properties = AnyEvent::MCP::Permissions::Ask::schema ($request, "rule", $previous)->{properties};
   my (%values, @scopes, @grants);
   for my $name (AnyEvent::MCP::Permissions::Ask::dimension_names $request) {
      my $field = "dim_$name";
      my $p = $properties->{$field};
      my $dim = $request->{dimensions}{$name};
      my @choices = map [$_->{id}, scope_label ($_->{label}, $dim)], @{$dim->{choices}};
      if ($p) {
         $values{$field} = $p->{default} // $p->{oneOf}[0]{const};
         push @scopes, [choice => {name => $field, label => display ($p->{title}), label_role => "field",
            choices => \@choices}];
      } else {
         push @scopes, label ("$dim->{label}: $choices[0][1]");
      }
      my $value = display ($dim->{value});
      if (length $value > 100 || $value =~ /[\n\t]/ || !grep index ($_->[1], $value) >= 0, @choices) {
         my $title = "View current $dim->{label}";
         push @scopes, [detail => {label => display ($title), text =>
            AnyEvent::MCP::Permissions::Ask::detail_text ($title, $dim->{value})}];
      }
   }
   if (my $p = $properties->{path}) {
      $values{path} = $p->{default};
      push @scopes, [choice => {name => "path", label => "Affected file scope", label_role => "field",
         choices => [map [$_->{const}, display ($_->{title})], @{$p->{oneOf}}]}];
   }
   if ($allow) {
      my %selected = map { $_ => 1 } @{$request->{sandbox_grants}};
      for my $grant (sort {$selected{$b} <=> $selected{$a}} @{$request->{sandbox_grant_choices}}) {
         $values{"grant_$grant"} = $selected{$grant} ? 1 : 0;
         my $description = $request->{sandbox_grant_descriptions}{$grant};
         push @grants, [check => {name => "grant_$grant",
            label => display ($grant), role => grant_role ($request, $grant)}];
         push @grants, label ($description, "caption") if length $description;
      }
   }
   my $lifetime = $properties->{lifetime};
   $values{lifetime} = $lifetime->{default} // $lifetime->{oneOf}[0]{const};
   my @lifetimes = map [$_->{value}, display ($_->{label})], @{$request->{lifetimes}};
   my $max = $request->{lifetime_max};
   my @duration = ([choice => {name => "lifetime", label => "Rule lifetime", choices => \@lifetimes}]);
   if ($max) {
      duration_fields (\%values, $values{lifetime}, $max);
      my %short = ("900" => "15 min", "3600" => "1 h", "57600" => "16 h");
      # The engine also offers the remembered custom duration as a preset
      # for simpler helpers. Here the editable custom option is sufficient.
      if (AnyEvent::MCP::Permissions::Ask::valid_duration ($values{lifetime}, $max)
          && !exists $short{$values{lifetime}}) {
         @lifetimes = grep $_->[0] ne $values{lifetime}, @lifetimes;
         $values{lifetime} = "custom";
      }
      for (@lifetimes) {
         $_->[1] = $short{$_->[0]} if exists $short{$_->[0]};
      }
      push @lifetimes, ["custom", "Custom"];
      @duration = ([radio => {name => "lifetime", label => "Lifetime", choices => \@lifetimes},
         [entry => {name => "lifetime_amount", label => "Amount", width => 8, max => length $max,
            select_on_edit => ["lifetime", "custom"], compact => 1}],
         [choice => {name => "lifetime_unit", label => "Unit", choices => \@duration_units, width => 9,
            select_on_edit => ["lifetime", "custom"], compact => 1}],
      ]);
   }
   my $error = "";
   while (1) {
      my ($action, $selected) = $ui->dialog (
         title   => $demo ? "MCP permission demo rule" : $request->{critical} ? "MCP critical permission rule" : "MCP persistent permission rule",
         default => $request->{critical} ? "" : "back",
         values  => {%values},
         width   => 1060,
         body    => [vbox => {},
            header ($request, 1, $decision, $demo),
            [vbox => {scroll => 1, expand => 1},
               panel (
                  label ("RULE SCOPE", "section"),
                  label ("All selected scopes must match. Action: $request->{action}", "caption"),
                  @scopes,
               ),
               (@grants ? panel (
                  label ("FUTURE SANDBOX GRANTS", "section"),
                  label ("The rule can allow more authority than this request needs. The current operation receives at most what it requested.", "caption"),
                  @grants,
               ) : ()),
               (!$allow && length $previous->{message} ? panel (
                  label ("DENIAL MESSAGE", "section"),
                  label ($previous->{message}),
               ) : ()),
            ],
            @duration,
            (length $error ? label ($error, "warning") : ()),

            label ("Displayed command input and previews are not automatically rule constraints.", "caption"),
            [hbox => {},
               button ("back", "Back"),
               button ("deny-once", "Cancel request"),
               [button => {action => $decision, label => $allow ? "Save allow rule" : "Save deny rule",
                  role => $allow && $request->{critical} ? "danger" : "primary", expand => 1,
                  explicit => $allow && $request->{critical} ? 1 : 0}],
            ],
         ],
      );

      return {decision => "deny-once"} unless defined $action && $action ne "deny-once";
      return {decision => "back"} if $action eq "back";

      my $duration = $selected->{lifetime};
      if ($max && $duration eq "custom") {
         $duration = selected_duration ($selected, $max);
         unless (defined $duration) {
            %values = (%values, %$selected);
            $error = "Enter a positive whole number, for a duration of at most "
               . AnyEvent::MCP::Permissions::Ask::duration_label ($max) . ".";
            next;
         }
      }

      my %content = (decision => $action,
         map { $_ => $selected->{$_} } grep !/^(?:grant_|lifetime_)/, keys %$selected);
      $content{lifetime} = $duration if defined $duration;
      $content{sandbox_grants} = [grep $selected->{"grant_$_"}, @{$request->{sandbox_grant_choices}}]
         if $allow && @{$request->{sandbox_grant_choices}};

      return AnyEvent::MCP::Permissions::Ask::decision ($request, {
         action => "accept", content => \%content,
      }, "rule", $previous)
   }
}

1
