use common::sense;
use Test::More;
use AnyEvent::MCP::UI::ANSI ();

my $rendered;
sub run {
   my ($arg, @keys) = @_;
   local *Term::ReadKey::GetTerminalSize = sub { 80, 16 };
   local *AnyEvent::MCP::UI::ANSI::key = sub {
      @keys or die "Unexpected wait for input\n";
      shift @keys
   };
   open my $tty, ">", \my $output or die $!;
   my @answer = AnyEvent::MCP::UI::ANSI->new->interact ($tty, $arg);
   close $tty;
   $rendered = $output;
   is scalar @keys, 0, "all deliberate input consumed";
   @answer
}

my $arg = {
   default => "deny",
   body => [vbox => {},
      [label => {text => "Example"}],
      [hbox => {},
         [button => {label => "Deny", action => "deny"}],
         [button => {label => "Allow", action => "allow", explicit => 1}],
      ],
   ],
};
my ($action, $values) = run ($arg, qw(TAB TAB ENTER), "TEXT: ");
is $action, "allow", "critical approval requires Space, not Return";

($action, $values) = run ($arg, "ENTER");
is $action, "deny", "Return without focus uses safe default";

($action, $values) = run ($arg, qw(RIGHT DOWN LEFT ENTER));
is $action, "deny", "arrows traverse buttons in both directions";

($action, $values) = run ($arg, qw(DOWN RIGHT ENTER), "TEXT: ");
is $action, "allow", "arrow traversal does not bypass explicit approval";

($action, $values) = run ($arg,
   "MOUSE:0:2:14:M", "MOUSE:0:10:14:m", # release over a different button
   "MOUSE:0:7:14:M", "MOUSE:0:7:14:m", # gap between buttons
   "MOUSE:0:10:14:m",                  # orphan release
   "MOUSE:0:10:14:M", "MOUSE:0:10:14:m",
);
is $action, "allow", "mouse requires press and release on same control";

($action, $values) = run ($arg, "MOUSE:35:10:14:M", "ENTER");
is $action, "deny", "hover never moves focus to the approval button";
like $rendered, qr/\e\[0;4m\[Allow\]/, "hover underlines the pointed-at control";

($action, $values) = run ($arg, "MOUSE:0:2:14:M", "MOUSE:32:10:14:M",
   "MOUSE:0:10:14:m", "ENTER");
is $action, "deny", "motion between press and release cannot approve";

{
   local $arg->{default} = "allow";
   ($action, $values) = run ($arg, qw(ENTER ESC));
   ok !defined $action, "explicit action cannot be an implicit default";
}

my $prompt = {
   default => "default",
   focus => "message",
   values => {message => ""},
   body => [vbox => {},
      [entry => {name => "message", label => "Denial message"}],
      [hbox => {},
         [button => {label => "Deny", action => "deny-once"}],
         [button => {label => "Allow", action => "allow-once"}],
      ],
   ],
};
($action, $values) = run ($prompt, "ENTER");
is $action, "default", "Return in initially focused field returns virtual default";
is $values->{message}, "", "blank reason is retained";
($action, $values) = run ($prompt, "TEXT:0", "ENTER");
is $action, "default", "Return after typing returns the same action";
is $values->{message}, "0", "typed reason is retained";
($action, $values) = run ($prompt, "TEXT: ", "TEXT: ", "ENTER");
is $action, "default", "whitespace does not affect the renderer's default";
is $values->{message}, "  ", "whitespace is retained for the application";
($action, $values) = run ($prompt, qw(TAB ENTER));
is $action, "default", "Return does not activate the focused deny button";
($action, $values) = run ($prompt, qw(TAB TAB ENTER));
is $action, "default", "Return does not activate the focused allow button";
{
   local $prompt->{default} = "";
   ($action, $values) = run ($prompt, qw(ENTER TAB ENTER TAB ENTER), "TEXT: ");
   is $action, "allow-once", "disabled Return has no effect even on focused decision buttons";
   ($action, $values) = run ($prompt, "TEXT:0", qw(ENTER TAB ENTER), "TEXT: ");
   is $action, "deny-once", "explicit denial remains available after typing";
   is $values->{message}, "0", "disabled Return retains edited text";
}

{
   local $prompt->{default_nonblank} = "message";
   local $prompt->{body}[-1][-1][1]{explicit} = 1;
   ($action, $values) = run ($prompt, qw(ENTER TAB ENTER TAB ENTER ESC));
   ok !defined $action, "blank critical Return never activates a focused button";
   ($action, $values) = run ($prompt, "TEXT: ", "ENTER", "TEXT:0", "ENTER");
   is $action, "default", "nonblank critical Return activates the virtual default";
   is $values->{message}, " 0", "denial reason survives ignored Return";
   ($action, $values) = run ($prompt, "TEXT:0", qw(TAB TAB ENTER));
   is $action, "default", "nonblank critical Return wins even with approval focused";
   is $values->{message}, "0", "zero is a nonblank denial reason";
   ($action, $values) = run ($prompt, "TEXT:\x{a0}", qw(ENTER CLEAR ENTER ESC ESC));
   ok !defined $action, "Unicode whitespace and cleared text cannot trigger critical Return";
   ($action, $values) = run ($prompt, "TEXT:0", qw(CLEAR TAB TAB ENTER), "TEXT: ");
   is $action, "allow-once", "deliberate critical approval remains available after clearing text";
}

my $form = {
   focus => "choice",
   values => {choice => "a"},
   body => [vbox => {},
      (map [label => {text => "Information $_"}], 1 .. 40),
      [choice => {name => "choice", label => "Choice", choices => [["a", "One"], ["b", "Two"]]}],
      [detail => {label => "Preview", text => "Details"}],
      [hbox => {},
         [button => {label => "Done", action => "done"}],
      ],
   ],
};

($action, $values) = run ($form, qw(RIGHT DOWN ENTER),
   "MOUSE:0:2:14:M", "MOUSE:0:2:14:m", qw(TAB ENTER));
is $action, "done", "detail mouse close restores previous focus";
is_deeply $values, {choice => "b"}, "named initial focus follows scrolling and choice returns original value";

my $pinned = {
   default => "deny",
   values => {message => ""},
   body => [vbox => {},
      [label => {text => "Pinned summary", role => "heading"}],
      [vbox => {scroll => 1, expand => 1},
         map [label => {text => "Scrollable line $_"}], 1 .. 40],
      [entry => {name => "message", label => "Denial message"}],
      [hbox => {}, [button => {label => "Deny", action => "deny"}]],
   ],
};
($action, $values) = run ($pinned, qw(PGDN ENTER));
is $action, "deny", "scrolling preserves the default action";
my @frames = split /\e\[H/, $rendered;
like $frames[-1], qr/\e\[1;1H\e\[0m\e\[1mPinned summary/, "summary remains pinned after scrolling";
like $frames[-1], qr/Scrollable line 11/, "central content scrolls independently";
like $frames[-1], qr/Denial message/, "denial field stays visible";
like $frames[-1], qr/\e\[14;1H\e\[0m\e\[0m\[Deny\]/, "decision footer stays visible";

my $grants = [spans => {runs => [
   ["Requested capabilities:", "strong"], ["workdir-write,", "strong"],
   ["host-network,", "warning"], ["ssh-agent", "danger"],
]}];
my $ansi = AnyEvent::MCP::UI::ANSI->new;
is_deeply [$ansi->layout ($grants, 80)], [[
   ["Requested capabilities:", "strong"], [" "], ["workdir-write,", "strong"],
   [" "], ["host-network,", "warning"], [" "], ["ssh-agent", "danger"],
]], "capabilities retain individual roles on a single line";
is_deeply [$ansi->layout ($grants, 35)], [
   [["Requested capabilities:", "strong"]],
   [["workdir-write,", "strong"], [" "], ["host-network,", "warning"]],
   [["ssh-agent", "danger"]],
], "capability names wrap without losing roles";
($action, $values) = run ({
   default => "deny", values => {agent => 1},
   body => [vbox => {},
      $grants,
      [pairs => {rows => [["ssh-agent", "Authenticate", "danger"]]}],
      [check => {name => "agent", label => "ssh-agent", role => "danger"}],
      [hbox => {}, [button => {action => "deny", label => "Deny"}]],
   ],
}, "ENTER");
like $rendered, qr/\e\[1;33mhost-network,/, "warning capability uses ANSI yellow";
like $rendered, qr/\e\[1;31mssh-agent/, "danger capability uses ANSI red";
like $rendered, qr/\e\[1;31mssh-agent +\e\[0mAuthenticate/, "authority detail preserves red";
like $rendered, qr/\e\[1;31m\[x\] ssh-agent/, "selected dangerous grant is red";

my $duration = {
   focus => "lifetime",
   values => {lifetime => "900", amount => "15", unit => "60"},
   body => [vbox => {},
      [radio => {name => "lifetime", label => "Lifetime", choices => [["900", "15 min"], ["custom", "Custom"]]},
         [entry => {name => "amount", compact => 1, max => 8, select_on_edit => ["lifetime", "custom"]}],
         [choice => {name => "unit", compact => 1, choices => [["60", "Minutes"], ["3600", "Hours"]],
            select_on_edit => ["lifetime", "custom"]}],
      ],
      [hbox => {}, [button => {action => "save", label => "Save"}]],
   ],
};
($action, $values) = run ($duration, "TAB", "TEXT:3", qw(TAB RIGHT TAB ENTER));
is $action, "save", "radio group and custom fields can be operated entirely by keyboard";
is_deeply $values, {lifetime => "custom", amount => "3", unit => "3600"}, "typing and changing unit selects custom";
($action, $values) = run ($duration, qw(TAB TAB RIGHT TAB ENTER));
is $values->{lifetime}, "custom", "unit selection alone selects custom";
($action, $values) = run ($duration, qw(TAB TAB TAB ENTER));
is $values->{lifetime}, "900", "traversing the custom fields does not select custom";
($action, $values) = run ($duration, "RIGHT", "LEFT", qw(TAB TAB TAB ENTER));
is $values->{lifetime}, "900", "selecting a preset overrides custom";

my $table = {
   focus => "index",
   values => {index => "2"},
   body => [vbox => {},
      [list => {name => "index", scroll => 1, expand => 1, columns => [["#", 4], ["Action", 12]],
         rows => [map ["$_", "$_", "Action $_"], 1 .. 30]}],
      [hbox => {}, [button => {action => "move", label => "Move"}]],
   ],
};
($action, $values) = run ($table, qw(DOWN DOWN TAB ENTER));
is $action, "move", "table has a single Tab stop";
is $values->{index}, "4", "arrows select table rows";
($action, $values) = run ($table, "MOUSE:0:8:5:M", "MOUSE:0:8:5:m", qw(TAB ENTER));
is $values->{index}, "4", "mouse selects a table row";

for my $case (
   ["\e[<0;10;14M", "MOUSE:0:10:14:M"],
   ["\e[<0;10;14m", "MOUSE:0:10:14:m"],
   ["\e[<35;10;14M", "MOUSE:35:10:14:M"],
   ["\e[<64;10;14M", "UP3"],
   ["\e[<65;10;14M", "DOWN3"],
) {
   pipe my $r, my $w or die $!;
   syswrite $w, $case->[0];
   close $w;
   is AnyEvent::MCP::UI::ANSI::key ($r), $case->[1], "SGR mouse event decoded";
   close $r;
}

done_testing
