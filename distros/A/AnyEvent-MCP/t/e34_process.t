use common::sense;
use AnyEvent::MCP ();
use Test::More;
BEGIN {
   plan skip_all => "extended host process tests (PERL_ANYEVENT_MCP_TESTS=1)"
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
   plan skip_all => "requires Linux procfs" unless $^O eq "linux" && -r "/proc/self/stat";
}

use AnyEvent ();
use AnyEvent::MCP::Client::JSONL ();
use File::Temp ();
use Cwd ();

my $dir = Cwd::abs_path File::Temp::tempdir (CLEANUP => 1);

# mock the native executables, not the broker or the worker. In particular,
# record and trace only finish when the worker interrupts their process group.
my $mock = "#!$^X\n" . q{
   use Time::HiRes ();
   my ($name) = $0 =~ m{([^/]+)$};
   open my $log, ">>", $ENV{PROCESS_TEST_LOG} or die $!;
   print {$log} join ("\t", $name, $$, @ARGV), "\n";
   close $log;
   $| = 1;

   if ($name eq "gdb") {
      print join ("\n", @ARGV), "\n";
   } elsif ($name eq "perf" && $ARGV[0] eq "report") {
      my ($file) = map /^--input=(.*)$/ ? $1 : (), @ARGV;
      -s $file or die "missing recording\n";
      if (my ($gate) = map /^--sort=(comm|pid)$/ ? $1 : (), @ARGV) {
         open my $fh, ">", "$ENV{PROCESS_TEST_LOG}.$gate.ready" or die $!;
         close $fh or die $!;
         Time::HiRes::sleep (.02) until -e "$ENV{PROCESS_TEST_LOG}.$gate.release";
         -s $file or die "recording removed during report\n";
      }
      if (my ($symfs) = map /^--symfs=(.*)$/ ? $1 : (), @ARGV) {
         -d $symfs or die "missing symbol tree\n";
      }
      print "report ", join (" ", @ARGV), "\n";
   } elsif ($name eq "perf" && $ARGV[0] eq "stat") {
      if (grep $_ eq "--event=cycles", @ARGV) {
         Time::HiRes::sleep (.02) until -e "$ENV{PROCESS_TEST_LOG}.collector.release";
      }
      Time::HiRes::sleep (.4);
      print "123 task-clock\n";
   } elsif ($name eq "perf" && $ARGV[0] eq "probe") {
      die "mock probe failed\n" if grep /--add=.*=broken$/, @ARGV;
      print "probe ", join (" ", @ARGV), "\n";
   } else {
      if ($name eq "perf" && $ARGV[0] eq "record") {
         my ($file) = map /^--output=(.*)$/ ? $1 : (), @ARGV;
         open my $fh, ">", $file or die $!;
         print {$fh} "profile data\n";
         close $fh;
         die "mock record failed\n" if grep $_ eq "--event=branches:u", @ARGV;
      }
      $SIG{INT} = sub { print "collection finished on INT\n"; exit 0 };
      $SIG{TERM} = sub { print "collection finished on TERM\n"; exit 0 };
      Time::HiRes::sleep (60) while 1;
   }
};
for my $name (qw(perf strace gdb)) {
   open my $fh, ">:raw", "$dir/$name" or die $!;
   print {$fh} $mock;
   close $fh or die $!;
   chmod 0700, "$dir/$name" or die $!;
}

open my $rsh, ">:raw", "$dir/rsh" or die $!;
print {$rsh} "#!$^X\n", q{
   shift @ARGV eq "mock" or die "wrong host";
   exec "/bin/sh", "-c", $ARGV[0];
   die $!;
};
close $rsh or die $!;
chmod 0700, "$dir/rsh" or die $!;

my @command = ($^X, "-Ilib", "bin/mcp-fs", "--stdio", "--sandbox=none", "--ask", "none",
   "-s", "executable.perl=$^X",
   map { ("-s", "executable.$_=$dir/$_") } qw(perf strace gdb));
my %env = (%ENV, HOME => $dir, XDG_CONFIG_HOME => $dir, PROCESS_TEST_LOG => "$dir/log");
my $client;

sub start {
   $client = AnyEvent::MCP::Client::JSONL->new (
      command => [@command, @_],
      env => \%env,
   );
}

sub call {
   my ($tool, $args) = @_;
   my $cv = AE::cv;
   my $timer = AE::timer 40, 0, sub { die "host process test timed out: $tool\n" };
   $client->call ($tool, $args, sub { $cv->send ([@_]) });
   my ($ok, $r) = @{$cv->recv};
   $ok or die AnyEvent::MCP::encode_json $r;
   $r
}

sub output {
   my ($r) = @_;
   $r->{content}[0]{text}
}

sub success {
   my ($tool, $args) = @_;
   my $r = call $tool, $args;
   !$r->{isError} or die "$tool: " . output $r;
   $r
}

sub denied {
   my ($tool, $args, $match) = @_;
   my $r = call $tool, $args;
   ok $r->{isError} && output ($r) =~ $match, "$tool denied";
}

sub pause {
   my $cv = AE::cv;
   my $timer = AE::timer $_[0], 0, sub { $cv->send };
   $cv->recv;
}

start "--auto-allow", "*", $dir;
{
   my $cv = AE::cv;
   my $timer = AE::timer 10, 0, sub { die "tools/list timed out\n" };
   $client->tools (sub { $cv->send ([@_]) });
   my ($ok, $tools) = @{$cv->recv};
   ok $ok, "disabled broker tools/list";
   ok !(grep $_->{name} =~ /^host-process-/, @$tools), "diagnostic tools not advertised without --host-process";
}
$client->close;

start "--host-process", "--auto-allow", "*", $dir;
my $r = success "host-process-list", { pids => [$$], threads => \1 };
my $out = output $r;
like $out, qr/^\Q$$\E\t0\t/m, "aggregate process row";
like $out, qr/^\Q$$\E\t\Q$$\E\t/m, "thread leader row distinguishable";
my ($start) = $out =~ /^\Q$$\E\t0\t\d+\t\d+\t\S+\t(\d+)/m;
ok $start > 0, "start identity";
like output (success "host-process-sample", { pids => [$$] }), qr/cpu_pct\tfaults_delta/, "CPU sample";
like output (success "host-process-inspect", { pid => $$, start => $start, sections => [qw(identity fds)] }),
   qr/\[identity\].*\[fds\]/s, "inspect selected sections";
denied "host-process-inspect", { pid => $$, start => $start + 1 }, qr/identity changed/;
denied "host-process-inspect", { pid => $$, sections => ["fd/0"] }, qr/Invalid diagnostic mode/;
denied "exec", { argv => ["true"], reason => "test", sandbox_grants => ["host-process-debug"] }, qr/only to diagnostic tools/;

denied "host-process-profile", { pid => $$, options => ["--output=/tmp/not-ours"] }, qr/Unsupported/;
denied "host-process-profile", { pid => $$, options => ["--event=cycles:k"] }, qr/Only user-space/;
denied "host-process-trace", { pid => $$, backend => "strace", options => ["--inject=read:error=EIO"] }, qr/Unsupported/;
denied "host-process-probe", { pid => $$, functions => ["func arg"] }, qr/literal function/;
denied "host-process-backtrace", { pid => $$, type => "foo; shell true" }, qr/Invalid literal type/;
denied "host-process-backtrace", { pid => $$, address => "0x123+4" }, qr/Invalid memory address/;

$r = success "host-process-profile", { pid => $$, duration => 1, options => ["--call-graph=dwarf"] };
is $r->{structuredContent}{status}, "ready", "short profile waits for default report";
like output ($r), qr/report .*--input=/, "native report";
like output ($r), qr/collection finished on INT/, "record interrupted and reaped";
my $handle = $r->{structuredContent}{handle};
my ($file) = output ($r) =~ /--input=(\S+)/;
like output (success "host-process-report", { handle => $handle, max_bytes => 16 }),
   qr/\[output truncated at 16 bytes\]/, "short report presentation";
ok -s $file, "retained data";
like output (success "host-process-report", { handle => $handle, options => ["--sort=dso,symbol"] }),
   qr/--sort=dso,symbol/, "alternate native report from same capture";
denied "host-process-report", { handle => $handle, options => ["--input=/etc/passwd"] }, qr/Unsupported/;
mkdir "$dir/symbols" or die $!;
like output (success "host-process-report", {
   handle => $handle, options => ["--symfs=$dir/symbols", "--no-inline"],
}), qr/--symfs=\Q$dir\E\/symbols/, "alternate symbol tree";
denied "host-process-report", { handle => $handle, options => ["--symfs=relative"] }, qr/Invalid value/;

$r = success "host-process-profile", { pid => $$, duration => 30, mode => "stat" };
is $r->{structuredContent}{status}, "running", "long capture returns handle immediately";
my $long = $r->{structuredContent}{handle};
for (1 .. 50) {
   $r = success "host-process-report", { handle => $long };
   last if $r->{structuredContent}{status} ne "running";
   pause .1;
}
is $r->{structuredContent}{status}, "ready", "poll completes";
like output ($r), qr/123 task-clock/, "retained counter result";

$r = success "host-process-trace", { pid => $$, duration => 1, backend => "strace", summary => \0 };
like output ($r), qr/collection finished on INT/, "strace stopped at host deadline";
$r = success "host-process-backtrace", { pid => $$, full => \1, address => "0x1234", bytes => 32, type => "struct foo" };
like output ($r), qr/thread apply all bt full 32/, "fixed GDB full backtrace";
like output ($r), qr/x\/32bx 0x1234/, "bounded memory command";
like output ($r), qr/ptype \/o struct foo/, "fixed type query";
like output ($r), qr/\bdetach\b/, "explicit detach";

$r = success "host-process-probe", { pid => $$, duration => 1, functions => ["Foo::bar", "other"] };
like output ($r), qr/--add=mcp_[0-9a-f]+:f0=Foo\\:\\:bar/, "literal C++ name escaped for perf";
like output ($r), qr/--del=mcp_[0-9a-f]+:\*/, "owned probe group removed";
$r = call "host-process-probe", { pid => $$, duration => 1, functions => ["other", "broken"] };
ok $r->{isError}, "partial probe failure";
like output ($r), qr/--del=mcp_[0-9a-f]+:\*/, "partial probe creation also cleaned";
$client->close;
for (1 .. 60) { last unless -e $file; pause .1 }
ok !-e $file, "orderly shutdown removes recording";

# Fill the cache while a collector and two readers of the oldest completed
# recording are still active. The native mocks wait for explicit release.
sub wait_path {
   my ($path, $exists) = @_;
   for (1 .. 100) {
      last if !!(-e $path) == $exists;
      pause .05;
   }
   !!(-e $path) == $exists
}

sub release {
   open my $fh, ">", "$dir/log.$_[0].release" or die $!;
   close $fh or die $!;
}

sub failed_profile {
   my $r = call "host-process-profile", { pid => $$, duration => 1, options => ["--event=branches"] };
   ok $r->{isError} && $r->{structuredContent}{status} eq "failed" && output ($r) =~ /mock record failed/,
      "failed capture returns diagnostic, not cache exhaustion";
   $r->{structuredContent}{handle}
}

start "--host-process", "--auto-allow", "*", $dir;
$r = success "host-process-profile", { pid => $$, mode => "stat", duration => 30, options => ["--event=cycles"] };
my $collector = $r->{structuredContent}{handle};
is $r->{structuredContent}{status}, "running", "collector held active";

$r = success "host-process-profile", { pid => $$, duration => 1 };
my $held = $r->{structuredContent}{handle};
my ($held_file) = output ($r) =~ /--input=(\S+)/;
my ($scratch) = $held_file =~ m{\A(.*)/[^/]+\z};
$r = success "host-process-profile", { pid => $$, duration => 1 };
my $recent = $r->{structuredContent}{handle};
my @failed = map { failed_profile } 1 .. 5;

my %readers;
for my $gate (qw(comm pid)) {
   my $cv = $readers{$gate} = AE::cv;
   $client->call ("host-process-report", { handle => $held, options => ["--sort=$gate"] },
      sub { $cv->send ([@_]) });
   ok wait_path ("$dir/log.$gate.ready", 1), "reader $gate started";
}
denied "host-process-report", { handle => $held, options => ["--sort=symbol"] }, qr/Too many active report queries/;

for (1 .. 5) {
   success "host-process-report", { handle => $recent };
   my $oldest = shift @failed;
   push @failed, failed_profile;
   denied "host-process-report", { handle => $oldest }, qr/Unknown or expired report handle/;
   ok wait_path ("$scratch/$oldest.data", 0), "evicted failed recording removed";
}
ok -s $held_file, "concurrent readers retain recording under cache pressure";
is +(success "host-process-report", { handle => $collector })->{structuredContent}{status},
   "running", "active collector survives cache pressure";

for my $gate (qw(comm pid)) {
   release $gate;
   my $cv = delete $readers{$gate};
   my $timer = AE::timer 10, 0, sub { $cv->croak ("report reader timed out") };
   my ($ok, $r) = @{$cv->recv};
   ok $ok && !$r->{isError}, "reader $gate completes with recording intact";

   # Make the just-read recording the oldest completed entry again.
   # The first time, one reader remains; the second time, none do.
   if ($gate eq "comm") {
      success "host-process-report", { handle => $recent };
   }
   for my $id (@failed) {
      my $r = call "host-process-report", { handle => $id };
      ok $r->{isError} && $r->{structuredContent}{status} eq "failed", "failed report still retained";
   }
   push @failed, failed_profile;
   my $evicted = $gate eq "comm" ? $recent : $held;
   denied "host-process-report", { handle => $evicted }, qr/Unknown or expired report handle/;
   ok wait_path ("$scratch/$evicted.data", 0), "evicted successful recording removed";
   ok -s $held_file, "one remaining reader still pins recording" if $gate eq "comm";
}

release "collector";
for (1 .. 50) {
   $r = success "host-process-report", { handle => $collector };
   last if $r->{structuredContent}{status} ne "running";
   pause .1;
}
is $r->{structuredContent}{status}, "ready", "original collector completes after eviction pressure";
$client->close;
ok wait_path ($scratch, 0), "shutdown removes remaining scratch directory";

start "--host-process", "--auto-allow", "host-process-read", $dir;
success "host-process-list", { pids => [$$] };
denied "host-process-inspect", { pid => $$, sections => ["environ"] }, qr/Permission denied/i;
denied "host-process-backtrace", { pid => $$ }, qr/Permission denied/i;
denied "host-process-trace", { pid => $$, backend => "strace", duration => 1 }, qr/Permission denied/i;
$r = success "host-process-trace", { pid => $$, duration => 1 };
is $r->{structuredContent}{status}, "ready", "aggregate perf trace under read grant";
$client->close;

start "--host-process", "--auto-allow", "host-process-debug", $dir;
$r = success "host-process-profile", { pid => $$, duration => 1 };
denied "host-process-report", {
   handle => $r->{structuredContent}{handle}, options => ["--symfs=$dir/symbols"],
}, qr/Permission denied/i;
success "host-process-backtrace", { pid => $$, full => \1 };
denied "host-process-backtrace", { pid => $$, address => "0x1234" }, qr/Permission denied/i;
$client->close;

start "--host-process", "--auto-allow", "world-write,host-network,host-proc", $dir;
denied "host-process-list", {}, qr/Permission denied/i;
$client->close;

# The remote worker path must not use the local /proc or bypass the configured
# rsh/worker identity. This mock exercises the real framed remote launcher.
start "--host-process", "--no-dynamic", "--host", "mock", "--rsh", "$dir/rsh", "--auto-allow", "*";
like output (success "host-process-list", { pids => [$$] }), qr/^\Q$$\E\t0\t/m, "remote process-only broker";
$r = success "host-process-profile", { pid => $$, duration => 1 };
is $r->{structuredContent}{status}, "ready", "remote collection and report";
$client->close;

done_testing;
