use common::sense;
use Test::More;
use Types::Serialiser ();
use AnyEvent ();
use AnyEvent::MCP ();
use AnyEvent::MCP::Client::JSONL ();
use File::Temp ();
use POSIX ();

BEGIN {
   plan skip_all => "extended atspi test (PERL_ANYEVENT_MCP_TESTS=1)"
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
   eval { require Net::DBus; require Net::DBus::Reactor; require X11::Protocol; 1 }
      or plan skip_all => "Net::DBus and X11::Protocol needed";
   for my $program (qw(dbus-daemon Xvfb xdotool)) {
      grep -x "$_/$program", split /:/, $ENV{PATH}
         or plan skip_all => "$program not installed";
   }
}

# Private display and bus. Never use the invoking user's desktop.
my $dir = File::Temp::tempdir (CLEANUP => 1);
local $ENV{HOME} = $dir;
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
local $ENV{XDG_RUNTIME_DIR} = $dir;
local $ENV{XDG_CACHE_HOME} = "$dir/cache";
delete @ENV{qw(DISPLAY WAYLAND_DISPLAY XAUTHORITY DBUS_SESSION_BUS_ADDRESS AT_SPI_BUS_ADDRESS)};
my ($xp, $dp, $fixture, $xfh, $dfh, $screen);
END {
   local $?;
   kill TERM => $fixture if $fixture;
   waitpid $fixture, 0 if $fixture;
   kill TERM => $dp if $dp;
   close $dfh if $dfh;
   kill TERM => $xp if $xp;
   close $xfh if $xfh;

   # -displayfd can encounter occupied sockets before finding a free display.
   if (open my $fh, "<", "$dir/xvfb.stderr") {
      while (<$fh>) {
         next if $screen =~ /^\d+$/ && /\A(?:_XSERVTransSocketUNIXCreateListener: \.\.\.SocketCreateListener\(\) failed|_XSERVTransMakeAllCOTSServerListeners: server already running)\n\z/;
         print STDERR $_;
      }
   }
}

$xp = open $xfh, "-|", $^X, "-e",
   'open STDERR, ">", shift @ARGV or die $!; exec {$ARGV[0]} @ARGV; die $!;',
   "$dir/xvfb.stderr", "Xvfb", "-displayfd", "1", "-screen", "0", "800x600x24",
   "-nolisten", "tcp", "-ac", "-extension", "GLX";
$xp or BAIL_OUT ("Cannot start Xvfb");
chomp ($screen = <$xfh>);
$screen =~ /^\d+$/ or BAIL_OUT ("No private X display");
$ENV{DISPLAY} = ":$screen";

$dp = open $dfh, "-|", "dbus-daemon", "--session", "--nofork", "--print-address=1", "--nosyslog";
$dp or BAIL_OUT ("Cannot start D-Bus");
chomp ($ENV{DBUS_SESSION_BUS_ADDRESS} = <$dfh>);
length $ENV{DBUS_SESSION_BUS_ADDRESS} or BAIL_OUT ("No private D-Bus address");
$ENV{AT_SPI_BUS_ADDRESS} = $ENV{DBUS_SESSION_BUS_ADDRESS};

my $root = "/org/a11y/atspi/accessible/root";
my $win = "/org/a11y/atspi/accessible/window";
my $entry = "/org/a11y/atspi/accessible/entry";
my $app_name = "org.example.ATSPITest";

pipe my $ready, my $signal or die "$!";
$fixture = fork;
defined $fixture or die "$!";
unless ($fixture) {
   close $ready;
   my $bus = Net::DBus::Binding::Bus->new (address => $ENV{DBUS_SESSION_BUS_ADDRESS}, private => 1);
   my $app = Net::DBus::Binding::Bus->new (address => $ENV{DBUS_SESSION_BUS_ADDRESS}, private => 1);
   $bus->request_name ("org.a11y.Bus");
   $bus->request_name ("org.a11y.atspi.Registry");
   $app->request_name ($app_name);
   my $unique = $app->get_unique_name;
   my $busname = $bus->get_unique_name;

   my $s = ord "s";
   my $i = ord "i";
   my $u = ord "u";
   my $b = ord "b";
   my $v = [ord "v"];
   my $ref = [ord "r", [$s, ord "o"]];
   my $refs = [ord "a", [$ref]];
   my $strings = [ord "a", [$s]];
   my $dict = [ord "e", [$s, $v]];
   my $text = "initial";
   my $value = 0;
   my $checked = 0;
   my $enabled = 1;
   my $visible = 1;
   my $null = "/org/a11y/atspi/null";
   my %children = ($root => [$null, $win], $win => [$null, $entry], $entry => []);
   my %names = ($root => "fixture", $win => "Fixture \x{2014} Window", $entry => "Test entry");
   my %roles = ($root => "application", $win => "frame", $entry => "text");
   my %parent = ($root => [$busname,$root], $win => [$unique,$root], $entry => [$unique,$win]);

   sub reply {
      my ($con, $msg, @ret) = @_;
      my $reply = $con->make_method_return_message ($msg);
      $reply->iterator (1)->append (@ret) if @ret;
      $con->send ($reply);
      1
   }

   $bus->register_object_path ("/org/a11y/bus", sub {
      my ($con, $msg) = @_;
      my $method = $msg->get_member;
      my @args = $msg->get_args_list;
      return reply $con, $msg, $ENV{DBUS_SESSION_BUS_ADDRESS}, $s if $method eq "GetAddress";
      if ($method eq "Set") {
         $enabled = $args[2];
         return reply $con, $msg;
      }
      reply $con, $msg, {
         IsEnabled => Net::DBus::dbus_boolean ($enabled),
         ScreenReaderEnabled => Net::DBus::dbus_boolean (0),
      }, $dict
   });
   $bus->register_object_path ($root, sub {
      reply $_[0], $_[1], $visible ? [["",$null],[$unique,$root]] : [], $refs
   });
   for my $path ($root, $win, $entry) {
      $app->register_object_path ($path, sub {
         my ($con, $msg) = @_;
         my $method = $msg->get_member;
         my $interface = $msg->get_interface;
         my @args = $msg->get_args_list;
         my $p = {
            Name => $names{$path}, Description => "",
            Parent => Net::DBus::dbus_struct ([$parent{$path}[0], Net::DBus::dbus_object_path ($parent{$path}[1])]),
            ChildCount => Net::DBus::dbus_int32 (scalar @{$children{$path}}),
         };
         $method ne "GetAll" or die "GetAll must not be sent to applications (QTBUG-137344)\n";
         if ($method eq "Get" && $args[0] =~ /[.]Text$/) {
            $p = {
               CharacterCount => Net::DBus::dbus_int32 (length $text),
               CaretOffset => Net::DBus::dbus_int32 (0),
            };
         } elsif ($method eq "Get" && $args[0] =~ /[.]Value$/) {
            $p = {
               CurrentValue => Net::DBus::dbus_double ($value),
               MinimumValue => Net::DBus::dbus_double (0),
               MaximumValue => Net::DBus::dbus_double (100),
               MinimumIncrement => Net::DBus::dbus_double (0.5),
            };
         }
         return reply $con, $msg, $p->{$args[1]}, $v if $method eq "Get" && exists $p->{$args[1]};
         return reply $con, $msg, [map [$unique,$_], @{$children{$path}}], $refs if $method eq "GetChildren";
         return reply $con, $msg, $roles{$path}, $s if $method eq "GetRoleName";
         return reply $con, $msg, [(1 << 8) | ($checked << 4),0], [ord "a",[$u]] if $method eq "GetState";
         return reply $con, $msg, [map "org.a11y.atspi.$_", qw(Accessible Component Text EditableText Value Action Selection)], $strings
            if $method eq "GetInterfaces";
         return reply $con, $msg, { (AnyEvent::MCP::utf8enc ("\x{e4}")) => AnyEvent::MCP::utf8enc ("\x{65e5}") },
            [ord "e",[$s,$s]] if $method eq "GetAttributes";
         return reply $con, $msg, [], [ord "a",[[ord "r",[$u,$refs]]]] if $method eq "GetRelationSet";
         return reply $con, $msg, [1,2,30,40], [ord "r",[$i,$i,$i,$i]] if $method eq "GetExtents";
         return reply $con, $msg, [["toggle","Toggle fixture",""]], [ord "a",[[ord "r",[$s,$s,$s]]]] if $method eq "GetActions";
         return reply $con, $msg, AnyEvent::MCP::utf8enc (substr ($text,$args[0],$args[1]-$args[0])), $s if $method eq "GetText";
         $text = AnyEvent::MCP::utf8dec ($args[0]) if $method eq "SetTextContents";
         if ($method eq "InsertText") {
            $args[2] == length $args[1] or die "Wrong insertion byte count\n";
            substr ($text,$args[0],0) = AnyEvent::MCP::utf8dec ($args[1]);
         }
         substr ($text,$args[0],$args[1]-$args[0]) = "" if $method eq "DeleteText";
         $checked = !$checked if $method eq "DoAction";
         if ($method eq "Set") {
            $value = $args[2];
            return reply $con, $msg;
         }
         return reply $con, $msg, 1, $b if $method =~ /\A(?:SetTextContents|InsertText|DeleteText|DoAction|GrabFocus|SelectChild|DeselectChild|ClearSelection|SelectAll|AddSelection|SetSelection|RemoveSelection)\z/;
         die "Unexpected fixture method $interface.$method (@args)\n";
      });
   }

   my $reactor = Net::DBus::Reactor->main;
   $reactor->manage ($bus);
   $reactor->manage ($app);
   print $signal "ready\n";
   close $signal;
   $reactor->run;
   POSIX::_exit (0);
}
close $signal;
<$ready> eq "ready\n" or BAIL_OUT ("D-Bus fixture failed");
close $ready;

sub client {
   AnyEvent::MCP::Client::JSONL->new (
      command => [$^X, "-Ilib", "bin/mcp-atspi", "--stdio", "--auto-allow", $_[0], "--ask", "none"],
   )
}

sub rpc {
   my ($client, $method, $args) = @_;
   my $cv = AE::cv;
   my $timer = AE::timer 15, 0, sub { $cv->croak ("AT-SPI test timeout") };
   $client->rpc ($method, $args, sub { $cv->send ([@_]) });
   my ($ok, $r) = @{$cv->recv};
   ok $ok, "$method transport";
   $r
}

sub tool {
   my ($client, $name, $args) = @_;
   rpc $client, "tools/call", { name => $name, arguments => $args }
}

sub success {
   my $r = tool @_;
   ok !$r->{isError}, "$_[1] succeeded" or diag AnyEvent::MCP::json->encode ($r);
   $r->{structuredContent}
}

my $c = client "*";
my $r = success $c, "applications", {};
is scalar @{$r->{applications}}, 1, "same bus discovered twice, one application";
ok !@{$r->{diagnostics}{errors} || []}, "null application and window references ignored";
is scalar @{$r->{applications}[0]{windows}}, 1, "null window omitted";
ok !$r->{applications}[0]{incomplete}, "null window does not make enumeration incomplete";
my $id = $r->{applications}[0]{id};
my $w = $r->{applications}[0]{windows}[0]{id};
ok $w, "window ID";
is $r->{applications}[0]{windows}[0]{name}, "Fixture \x{2014} Window", "Unicode window title";
$r = success $c, "tree", { object => $id };
my ($e) = $r->{tree} =~ /^\s*(\S+) text "Test entry"/m;
ok $e, "entry ID";
is $r->{visited}, 3, "null descendants not visited";
ok !$r->{truncated}, "null descendants do not truncate tree";
is +(success ($c,"tree",{object=>$id,limit=>1}))->{visited}, 1, "bounded traversal";
is +(success ($c,"tree",{object=>$id,role=>"text"}))->{tree}, "    $e text \"Test entry\"", "role filter";
$r = success $c, "inspect", {object=>$e};
is_deeply $r->{geometry}, [1,2,30,40], "geometry";
is $r->{actions}[0][0], "toggle", "advertised action";
is $r->{attributes}{"\x{e4}"}, "\x{65e5}", "Unicode attribute key and value";
is_deeply $r->{text}, { CharacterCount => 7, CaretOffset => 0 }, "individual text properties";
is_deeply $r->{value}, { CurrentValue => 0, MinimumValue => 0, MaximumValue => 100, MinimumIncrement => 0.5 },
   "individual value properties";
is +(success ($c,"read-text",{object=>$e}))->{text}, "initial", "text";
success $c,"edit-text",{object=>$e,operation=>"set",text=>"hello"};
success $c,"edit-text",{object=>$e,operation=>"insert",start=>5,text=>"!"};
success $c,"edit-text",{object=>$e,operation=>"delete",start=>0,end=>1};
is +(success ($c,"read-text",{object=>$e}))->{text}, "ello!", "text edits";
success $c,"edit-text",{object=>$e,operation=>"set",text=>"\x{e4}"};
success $c,"edit-text",{object=>$e,operation=>"insert",start=>1,text=>"\x{65e5}"};
is +(success ($c,"read-text",{object=>$e}))->{text}, "\x{e4}\x{65e5}", "Unicode text edits";
is +(success ($c,"read-text",{object=>$e,start=>1,end=>2}))->{text}, "\x{65e5}", "Unicode character range";
success $c,"invoke",{object=>$e,action=>"toggle"};
ok grep ($_ eq "checked", @{(success ($c,"inspect",{object=>$e}))->{state}}), "invoked action changed state";
success $c,"set-value",{object=>$e,value=>42.5};
is +(success ($c,"inspect",{object=>$e}))->{value}{CurrentValue},42.5,"value set";
success $c,"select",{object=>$e,operation=>"text-add",start=>0,end=>2};
success $c,"focus",{object=>$e};
success $c,"keyboard",{keys=>["Ctrl+a"]};
success $c,"mouse",{x=>30,y=>30};
ok +(tool ($c,"keyboard",{keys=>["exec"]}))->{isError}, "reject xdotool command";
ok +(tool ($c,"mouse",{x=>"--help",y=>0}))->{isError}, "reject non-numeric coordinate";
ok +(tool ($c,"set-value",{object=>$e,value=>$_}))->{isError}, "reject non-finite value $_"
   for "NaN", "Inf", "-Inf", "1e10000";
ok +(tool ($c,"tree",{object=>$id,limit=>1001}))->{isError}, "reject excessive limit";
ok +(tool ($c,"accessibility",{enabled=>"false"}))->{isError}, "reject string boolean";
$r = success $c,"accessibility",{enabled=>Types::Serialiser::false()};
ok !$r->{enabled}, "explicit accessibility setting";

my $read = client "read";
$r = success $read,"applications",{ };
my $read_window = $r->{applications}[0]{windows}[0]{id};
ok +(tool ($read,"focus",{object=>$read_window}))->{isError}, "read-only denies semantic writes";
ok +(tool ($read,"keyboard",{keys=>["Return"]}))->{isError}, "read-only denies global input";
ok +(tool ($read,"inspect",{object=>$w}))->{isError}, "other broker's object ID not reusable";

done_testing;
