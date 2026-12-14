use common::sense;
use AnyEvent::MCP ();
use Test::More;
BEGIN {
   plan skip_all => "extended fs_remote test (PERL_ANYEVENT_MCP_TESTS=1)"
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
}


BEGIN {
   plan skip_all => "mock remote shell test requires POSIX sh and fork"
      if $^O eq "MSWin32" || !-x "/bin/sh";
}
use AnyEvent ();
use AnyEvent::MCP::Client::JSONL ();
use File::Temp ();
use Cwd ();
use MIME::Base64 ();

sub put {
   my ($path, $data) = @_;
   open my $fh, ">:raw", $path or die "$path: $!";
   print {$fh} $data or die "$path: $!";
   close $fh or die "$path: $!";
}
sub get {
   open my $fh, "<:raw", $_[0] or die "$_[0]: $!";
   local $/;
   scalar <$fh>
}
sub call {
   my ($client, $tool, $args) = @_;
   my $cv = AE::cv;
   my $timer = AE::timer 30, 0, sub { die "remote filesystem test timed out\n" };
   $client->call ($tool, $args, sub { $cv->send ([@_]) });
   my ($ok, $result) = @{$cv->recv};
   $ok or die AnyEvent::MCP::encode_json ($result);
   $result
}

sub workdirs_info {
   my ($result) = @_;
   my (%workdirs, %vcs, @mounts, $host);
   my $json = AnyEvent::MCP::json->allow_nonref;

   for (split /\n/, $result->{content}[0]{text}) {
      my ($key, $value, $path) = split /\t/, $_, 3;

      if ($key =~ /\A-?[1-9][0-9]*\z/) {
         $path = $json->decode ($path);
         $workdirs{$key} = $path;
         $vcs{$path} = $value eq "-" ? [] : [split /,/, $value];
      } elsif ($key eq "host") {
         $host = $json->decode ($value);
      } elsif ($key =~ /\Amount(?:-try)?\./) {
         push @mounts, [$key, $value, $json->decode ($path)];
      }
   }

   {
      workdirs => \%workdirs,
      vcs     => \%vcs,
      mounts  => \@mounts,
      host    => $host,
   }
}

my $dir = Cwd::abs_path File::Temp::tempdir (CLEANUP => 1);
mkdir "$dir/work" or die $!;
mkdir "$dir/home" or die $!;
mkdir "$dir/config" or die $!;
mkdir "$dir/work/.git" or die $!;
mkdir "$dir/required" or die $!;
mkdir "$dir/optional" or die $!;
mkdir "$dir/work/remote-runtime" or die $!;
mkdir "$dir/home/local-runtime" or die $!;
mkdir "$dir/config/anyevent-mcp" or die $!;
put "$dir/config/anyevent-mcp/global.ini", <<EOF;
[program mcp-fs]
executable.perl = $^X
mount.required = ro:$dir/required
mount-try.missing = ro:$dir/optional-later
mount-try.present = rw:$dir/optional
EOF
put "$dir/work/quote'file", "remote bytes\n";
put "$dir/rsh", "#!$^X\n" . q{
   shift @ARGV if $ARGV[0] eq "-x";
   my $host = shift;
   $host eq "mock" || $host eq "mock2" or die "wrong remote host $host\n";
   @ARGV == 1 or die "wrong remote shell argv\n";
   # Keep the fixed loader short without restricting the tester's Perl path,
   # which may be very long in a CPAN Testers installation.
   length ($ARGV[0]) - length ($^X) < 256 or die "remote loader exceeds short-command budget\n";
   # An ssh-agent used locally for transport authentication is not forwarded
   # automatically. The mock must emulate a remote environment without it.
   delete $ENV{SSH_AUTH_SOCK};
   $ENV{DISPLAY} = ":82.3";
   $ENV{WAYLAND_DISPLAY} = "wayland-remote";
   $ENV{XAUTHORITY} = "$ENV{FS_REMOTE_TARGET_DIR}/remote-auth";
   $ENV{XDG_RUNTIME_DIR} = "$ENV{FS_REMOTE_TARGET_DIR}/remote-runtime";
   $ENV{DBUS_SESSION_BUS_ADDRESS} = "unix:path=$ENV{FS_REMOTE_TARGET_DIR}/remote-session-bus";
   $ENV{DBUS_SYSTEM_BUS_ADDRESS} = "unix:path=$ENV{FS_REMOTE_TARGET_DIR}/remote-system-bus";
   umask 027;
   open my $log, ">>", $ENV{FS_REMOTE_LOG} or die $!;
   print {$log} $ARGV[0] =~ /remote kill:/ ? "kill\n" : "connect\n";
   close $log;
   print "shell startup noise\n" if -e $ENV{FS_REMOTE_NOISY};
   if (-e $ENV{FS_REMOTE_FORK}) {
      my $pid = fork;
      defined $pid or die "remote mock fork: $!\n";
      if ($pid) { waitpid $pid, 0; exit $? >> 8 }
   }
   exec "/bin/sh", "-c", $ARGV[0];
   die "remote shell: $!";
};
chmod 0700, "$dir/rsh" or die $!;

# A stand-in for bubblewrap that records its mounts and invokes the worker.
# It tests argument transport and FD 3, not kernel namespace enforcement.
put "$dir/bwrap", "#!$^X\n" . q{
   if (@ARGV == 1 && $ARGV[0] eq "--help") {
      print "  --disable-userns  Disable nested user namespaces\n" unless $ENV{MCP_TEST_OLD_BWRAP};
      exit;
   }
   die "unsupported --disable-userns\n" if $ENV{MCP_TEST_OLD_BWRAP} && grep $_ eq "--disable-userns", @ARGV;
   die "missing --disable-userns\n" if !$ENV{MCP_TEST_OLD_BWRAP} && !grep $_ eq "--disable-userns", @ARGV;
   die "missing --unshare-user\n" unless grep $_ eq "--unshare-user", @ARGV;
   while (@ARGV) {
      my $option = shift @ARGV;
      last if $option eq "--";
      if ($option =~ /\A--(?:ro-bind(?:-try)?|bind(?:-try)?)\z/) {
         my ($source, $target) = splice @ARGV, 0, 2;
         $source ne "__MCP_REMOTE_AGENT__" or die "unsubstituted SSH agent placeholder\n";
         $source ne "__MCP_REMOTE_ATSPI__" or die "unsubstituted AT-SPI placeholder\n";
         open my $log, ">>", $ENV{FS_REMOTE_MOUNT_LOG} or die $!;
         print {$log} "$option\t$source\t$target\n" or die $!;
         close $log or die $!;
      } elsif ($option eq "--file") {
         my ($fd, $path) = splice @ARGV, 0, 2;
         $path eq "/etc/passwd" or die "unexpected --file $path\n";
         open my $fh, "<&=$fd" or die "passwd fd: $!";
         local $/;
         my $passwd = <$fh>;
         $passwd =~ /\Asandbox:x:\d+:\d+:Sandbox:/ or die "invalid remote passwd\n";
         open my $out, ">", $ENV{FS_REMOTE_PASSWD} or die $!;
         print {$out} $passwd;
         close $out;
      } elsif ($option eq "--setenv") {
         my ($name, $value) = splice @ARGV, 0, 2;
         if ($name eq "MCP_TEST_RAW") {
            open my $log, ">:raw", $ENV{FS_REMOTE_RAW_ENV} or die $!;
            print {$log} unpack "H*", $value;
            close $log or die $!;
         }
         $ENV{$name} = $value;
      } elsif ($option eq "--chdir") {
         chdir (shift @ARGV) or die "chdir: $!";
      } elsif ($option =~ /\A--(?:perms|tmpfs|dev|proc|remount-ro|cap-drop)\z/) {
         shift @ARGV;
      } elsif ($option !~ /\A--(?:die-with-parent|new-session|unshare-[a-z-]+|disable-userns|clearenv)\z/) {
         die "unknown bwrap argument '$option'\n";
      }
   }
   exec @ARGV;
   die "remote worker exec: $!";
};
chmod 0700, "$dir/bwrap" or die $!;

my %env = (
   HOME => "$dir/home",
   XDG_CONFIG_HOME => "$dir/config",
   DISPLAY => ":99.1",
   WAYLAND_DISPLAY => "wayland-local",
   XAUTHORITY => "$dir/home/local-auth",
   XDG_RUNTIME_DIR => "$dir/home/local-runtime",
   DBUS_SESSION_BUS_ADDRESS => "unix:path=$dir/home/local-session-bus",
   DBUS_SYSTEM_BUS_ADDRESS => "unix:path=$dir/home/local-system-bus",
   FS_REMOTE_TARGET_DIR => "$dir/work",
   PATH => $ENV{PATH},
   FS_REMOTE_LOG => "$dir/rsh.log",
   FS_REMOTE_PASSWD => "$dir/passwd",
   FS_REMOTE_MOUNT_LOG => "$dir/mounts.log",
   FS_REMOTE_RAW_ENV => "$dir/raw-env.log",
   FS_REMOTE_NOISY => "$dir/noisy",
   FS_REMOTE_FORK => "$dir/fork",
);
my @base = ($^X, "-Ilib", "bin/mcp-fs", "--stdio", "--auto-allow", "*",
   "-h", "mock", "-e", "$dir/rsh", "--bwrap", "$dir/bwrap");

my $client = AnyEvent::MCP::Client::JSONL->new (
   command => [@base, "$dir/work"], env => \%env,
);
my $r = call $client, workdirs => {};
is workdirs_info ($r)->{host}, "mock", "remote host exposed";
ok !exists $r->{structuredContent} && $r->{content}[0]{text} =~ /\Ahost\t"mock"\nid\tvcs\tpath\n/,
   "remote workdirs is a host-identified text table, without structured duplication";
is workdirs_info ($r)->{workdirs}{1}, "$dir/work", "remote logical workdir exposed";
is_deeply workdirs_info ($r)->{vcs}{"$dir/work"}, ["git"], "remote VCS marker discovered";
is get ("$dir/rsh.log"), "connect\n", "startup uses one remote shell connection";
ok !-e "$dir/optional-later"
   && join (",", map $_->[0], @{workdirs_info ($r)->{mounts}})
      eq "mount-try.missing,mount-try.present,mount.required",
   "remote startup retains optional missing mount without probing it";

rmdir "$dir/work/.git" or die $!;
$r = call $client, workdirs => {};
is_deeply workdirs_info ($r)->{vcs}{"$dir/work"}, ["git"], "remote markers remain static";
is get ("$dir/rsh.log"), "connect\n", "workdirs uses cached remote snapshot";

$r = call $client, "file-read" => { path => "quote'file" };
ok !$r->{isError} && MIME::Base64::decode_base64 ($r->{structuredContent}{data}) eq "remote bytes\n",
   "file-read survives remote shell quoting";
my $mounts = get ("$dir/mounts.log");
ok index ($mounts, "--ro-bind-try\t$dir/optional-later\t$dir/optional-later\n") >= 0
   && index ($mounts, "--bind-try\t$dir/optional\t$dir/optional\n") >= 0
   && index ($mounts, "--ro-bind\t$dir/required\t$dir/required\n") >= 0,
   "remote worker receives required and optional mounts with the correct bwrap options";
my $before = () = $mounts =~ /\Q$dir\/optional-later\E/g;
mkdir "$dir/optional-later" or die $!;
$r = call $client, exec => { argv => [$^X, "-e", "print 1"], reason => "Optional remote mount appeared" };
$mounts = get ("$dir/mounts.log");
my $after = () = $mounts =~ /\Q$dir\/optional-later\E/g;
ok !$r->{isError} && $after > $before,
   "optional mount remains a bwrap try mount on later remote worker invocations";
like get ("$dir/passwd"), qr/\Asandbox:x:\d+:\d+:Sandbox:/, "synthetic passwd passed to remote bwrap";

$r = call $client, "file-write" => {
   path => "new", data => MIME::Base64::encode_base64 ("written\n", ""),
};
ok !$r->{isError} && get ("$dir/work/new") eq "written\n", "file-write executes remotely";
$r = call $client, "stat" => { paths => ["new"] };
ok !$r->{isError} && $r->{structuredContent}{result}[0]{type} eq "file", "remote stat works";

my $cv = AE::cv;
$client->tools (sub { $cv->send ([@_]) });
my ($found, $tools) = @{$cv->recv};
$found or die "remote tools/list failed";
my %available = map { $_->{name} => 1 } @$tools;
ok !$available{search}, "remote worker does not need SQLite for optional search";
SKIP: {
   skip "GNU find unavailable remotely", 1 unless $available{list};
   $r = call $client, list => { path => "." };
   ok !$r->{isError} && $r->{content}[0]{text} =~ /quote'file/,
      "external GNU find operates through the remote sandbox";
}
SKIP: {
   skip "GNU sed unavailable remotely", 1 unless $available{"read-lines"};
   $r = call $client, "read-lines" => { path => "quote'file", ranges => ["1"] };
   ok !$r->{isError} && $r->{content}[1]{text} eq "remote bytes\n",
      "external GNU sed operates through the remote sandbox";
}
SKIP: {
   skip "GNU grep/find unavailable remotely", 2 unless $available{grep};
   $r = call $client, grep => { path => ".", pattern => "remote bytes" };
   ok !$r->{isError} && $r->{structuredContent}{stdout} =~ /quote'file:1:remote bytes/,
      "external GNU grep operates through the remote sandbox";
   $r = call $client, grep => { path => ".", pattern => "remote bytes", include => ["quote*"], exclude => ["quote'file"], context => 5 };
   ok !$r->{isError} && $r->{structuredContent}{stdout} eq "", "remote grep respects filename filters";
}
SKIP: {
   skip "GNU patch unavailable remotely", 1 unless $available{"file-patch"};
   $r = call $client, "file-patch" => {
      path => "quote'file", diff => "@@ -1 @@\n-remote bytes\n+patched bytes\n",
   };
   my $patched = -f "$dir/work/quote'file" ? get ("$dir/work/quote'file") : undef;
   my $worked = !$r->{isError} && defined $patched && $patched eq "patched bytes\n";
   ok $worked,
      "file-patch uses the existing sandboxed Perl worker remotely";
   diag "remote file-patch result=", AnyEvent::MCP::encode_json ($r),
      " file=", AnyEvent::MCP::encode_json ($patched) unless $worked;
}

$r = call $client, exec => { argv => [$^X, "-e", 'print "remote exec\n"'], reason => "Test command" };
ok !$r->{isError} && $r->{structuredContent}{stdout} eq "remote exec\n", "remote command output preserved";
my $atspi = "$dir/work/remote-runtime/at-spi";
ok !-e $atspi && !-e "$dir/home/local-runtime/at-spi"
   && index (get ("$dir/mounts.log"), "/at-spi") < 0,
   "remote startup and ordinary operations do not create or mount AT-SPI";
$r = call $client, exec => {
   argv => [$^X, "-e", 'print join "|", @ENV{qw(DISPLAY XAUTHORITY DBUS_SESSION_BUS_ADDRESS DBUS_SYSTEM_BUS_ADDRESS WAYLAND_DISPLAY)}'],
   sandbox_grants => [qw(host-x11 user-dbus host-dbus host-wayland)], reason => "Remote IPC must use remote host paths",
};
$mounts = get ("$dir/mounts.log");
ok !$r->{isError}
   && $r->{structuredContent}{stdout} eq ":82.3|/run/anyevent-mcp/Xauthority|unix:path=$dir/work/remote-session-bus|unix:path=$dir/work/remote-system-bus|/run/anyevent-mcp/wayland"
   && index ($mounts, "--ro-bind-try\t/tmp/.X11-unix/X82\t/tmp/.X11-unix/X82\n") >= 0
   && index ($mounts, "--ro-bind-try\t$dir/work/remote-session-bus\t$dir/work/remote-session-bus\n") >= 0
   && index ($mounts, "--ro-bind-try\t$dir/work/remote-system-bus\t$dir/work/remote-system-bus\n") >= 0
   && index ($mounts, "--ro-bind-try\t$dir/work/remote-auth\t/run/anyevent-mcp/Xauthority\n") >= 0
   && index ($mounts, "--ro-bind-try\t$dir/work/remote-runtime/wayland-remote\t/run/anyevent-mcp/wayland\n") >= 0
   && index ($mounts, "--ro-bind-try\t$atspi\t$atspi\n") >= 0
   && -d $atspi && ((stat $atspi)[2] & 0777) == 0700
   && !-e "$dir/home/local-runtime/at-spi"
   && index ($mounts, "$dir/home/local-auth") < 0
   && index ($mounts, "wayland-local") < 0,
   "remote IPC grants use only target host display, Wayland, bus and cookie paths";
rmdir $atspi or die $!;
$r = call $client, exec => {
   argv => [$^X, "-e", "print 1"], reason => "Recreate remote accessibility directory",
   sandbox_grants => [qw(user-dbus ssh-agent)],
};
ok !$r->{isError} && -d $atspi && !-e "$dir/home/local-runtime/at-spi",
   "remote launcher recreates AT-SPI directory with a simultaneous SSH agent grant";
for my $value ("a\x{e4}z", "a\x{e4}\x{1f431}z") {
   $r = call $client, exec => {
      argv => [$^X, "-e", 'binmode STDOUT; print $ARGV[0]', $value],
      reason => "Unicode argv over binary remote protocol",
   };
   ok !$r->{isError} && $r->{structuredContent}{stdout} eq $value,
      "remote exec encodes Unicode argv as UTF-8 bytes";
}
put "$dir/noisy", "1";
$r = call $client, exec => { argv => [$^X, "-e", "print 1"], reason => "Noisy remote shell" };
ok $r->{isError} && AnyEvent::MCP::encode_json ($r) =~ /unexpected first stdout line.*shell startup noise/,
   "unexpected remote shell stdout fails the PID handshake clearly";
unlink "$dir/noisy" or die $!;

# Unlike ordinary mock rsh, this mode separates the local transport PID
# from the remote worker, so killing the former cannot terminate the latter.
put "$dir/fork", "1";
my $cancel_cv = AE::cv;
my $running = $client->call (exec => {
   argv => [$^X, "-e", q{
      open my $fh, ">", $ARGV[0] or die $!;
      print {$fh} $$;
      close $fh;
      sleep 2;
      open my $later, ">", $ARGV[1] or die $!;
      print {$later} "survived\n";
      close $later;
   }, "$dir/work/remote-pid", "$dir/work/remote-survived"],
   timeout => 30, reason => "Cancel a detached remote process",
}, sub { $cancel_cv->send ([@_]) });
my $ready = AE::cv;
my $deadline = AE::timer 10, 0, sub { die "remote worker startup timeout\n" };
my $poll = AE::timer 0, 0.01, sub { $ready->send if -s "$dir/work/remote-pid" };
$ready->recv;
undef $poll;
undef $deadline;
$client->cancel ($running);
my $cancel = $cancel_cv->recv;
ok !$cancel->[0] && $cancel->[1]{cancelled}, "remote request can be cancelled";
$ready = AE::cv;
$deadline = AE::timer 3, 0, sub { $ready->send };
$ready->recv;
undef $deadline;
ok !-e "$dir/work/remote-survived", "remote worker is killed, not merely its local transport";
like get ("$dir/rsh.log"), qr/^kill$/m, "cancellation uses a second remote-shell kill command";
unlink "$dir/fork" or die $!;

$r = call $client, exec => {
   argv => [$^X, "-e", 'binmode STDIN; local $/; print <STDIN>'],
   stdin => "stdin survives the launcher\n", reason => "Test remote stdin",
};
ok !$r->{isError} && $r->{structuredContent}{stdout} eq "stdin survives the launcher\n",
   "remote launcher leaves command stdin unread";
$r = call $client, exec => {
   argv => [$^X, "-e", 'print join "|", @ARGV',
      "__MCP_REMOTE_AGENT__", "--setenv", "SSH_AUTH_SOCK", "literal"],
   reason => "Keep ordinary command arguments untouched",
};
ok !$r->{isError}
   && $r->{structuredContent}{stdout} eq "__MCP_REMOTE_AGENT__|--setenv|SSH_AUTH_SOCK|literal",
   "remote launcher does not reinterpret untrusted command arguments";
$r = call $client, "path-op" => { path => "new", rename => "renamed" };
ok !$r->{isError} && get ("$dir/work/renamed") eq "written\n", "remote path mutation works";
$r = call $client, exec => {
   argv => [$^X, "-e", 'print exists $ENV{SSH_AUTH_SOCK} ? "agent" : "no-agent"'],
   sandbox_grants => ["ssh-agent"], reason => "Check absent remote SSH agent",
};
ok !$r->{isError} && $r->{structuredContent}{stdout} eq "no-agent",
   "remote ssh-agent grant tolerates an absent forwarded agent";
$client->close;

mkdir "$dir/config/anyevent-mcp/rules" or die $!;
put "$dir/config/anyevent-mcp/rules/fs-default.ini",
   "[rule]\ndecision=allow\naction=read\nmatch.workdir=$dir/work\nsandbox-grants=workdir-read\n";
# The same named profile intentionally applies to local and remote instances.
my $shared = AnyEvent::MCP::Client::JSONL->new (
   command => [@base[0..3], "--ask", "mcp", @base[6..$#base], "$dir/work"],
   env => \%env,
);
$r = call $shared, "file-read" => { path => "renamed" };
ok !$r->{isError} && MIME::Base64::decode_base64 ($r->{structuredContent}{data}) eq "written\n",
   "same --name intentionally shares broad saved rules across hosts";
$shared->close;

my @prompts;
my $answer_prompt = sub {
      my ($client, $req) = @_;
      my $request = $req->{input_result_meta}{"de.schmorp.anyevent-mcp/permission"}{permission};
      push @prompts, $request;
      $req->reply ({
         action => "accept", content => {
            decision => "allow-once", sandbox_grants => $request->{sandbox_grants},
         },
      });
};
my $prompted = AnyEvent::MCP::Client::JSONL->new (
   command => [@base[0..3], "--ask", "mcp", "--name", "remote-prompt",
      @base[6..$#base], "$dir/work"],
   env => \%env, client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => $answer_prompt,
);
$r = call $prompted, "file-read" => { path => "renamed" };
ok !$r->{isError} && @prompts == 1, "remote read requests permission";
is $prompts[0]{dimensions}{host}{value}, "remote mock",
   "remote host permission identity excludes transport";
is_deeply $prompts[0]{dimensions}{host}{choices}, [
   { id => "exact", label => "This host: mock" },
   { id => "any", label => "All hosts" },
], "host scope offers a specific host and an explicit all-hosts choice";
is $prompts[0]{dimensions}{workdir}{value}, "$dir/work",
   "remote workdir is a plain logical path, independent of host";
is $prompts[0]{dimensions}{workdir}{choices}[0]{label}, "This workdir: $dir/work",
   "workdir scope identifies the selected directory";
$prompted->close;

my $alternate_rsh = AnyEvent::MCP::Client::JSONL->new (
   command => [@base[0..3], "--ask", "mcp", "--name", "remote-prompt",
      "-h", "mock", "-e", "$dir/rsh -x", "--bwrap", "$dir/bwrap", "$dir/work"],
   env => \%env, client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => $answer_prompt,
);
$r = call $alternate_rsh, "file-read" => { path => "renamed" };
ok !$r->{isError} && @prompts == 2,
   "same remote host remains accessible using another remote-shell command";
is $prompts[1]{dimensions}{host}{value}, $prompts[0]{dimensions}{host}{value},
   "host permission identity is unchanged across remote transports";
is $prompts[1]{dimensions}{workdir}{value}, $prompts[0]{dimensions}{workdir}{value},
   "remote workdir permission identity is unchanged across transports";
$alternate_rsh->close;

my $other = AnyEvent::MCP::Client::JSONL->new (
   command => [@base[0..5], "-h", "mock2", "-e", "$dir/rsh -x", "--bwrap", "$dir/bwrap", "$dir/work"],
   env => \%env,
);
$r = call $other, workdirs => {};
my ($other_id) = keys %{workdirs_info ($r)->{workdirs}};
is $other_id, 1, "same absolute workdir on a second host has the same compact ID";
is workdirs_info ($r)->{host}, "mock2", "host identity is reported independently of workdir ID";
$r = call $other, "file-read" => { path => "renamed" };
ok !$r->{isError} && MIME::Base64::decode_base64 ($r->{structuredContent}{data}) eq "written\n",
   "remote-shell arguments are parsed without involving the local shell";
$other->close;

my $local = AnyEvent::MCP::Client::JSONL->new (
   command => [@base[0..5], "--bwrap", "$dir/bwrap", "$dir/work"],
   env => \%env,
);
$r = call $local, workdirs => {};
is_deeply workdirs_info ($r)->{workdirs}, { 1 => "$dir/work" },
   "local and remote instances compress the same logical pathname to the same ID";
$local->close;

my $local_old_rule = AnyEvent::MCP::Client::JSONL->new (
   command => [@base[0..3], "--ask", "mcp", "--bwrap", "$dir/bwrap", "$dir/work"],
   env => \%env,
);
$r = call $local_old_rule, "file-read" => { path => "renamed" };
ok !$r->{isError}, "old workdir-only saved rule applies both locally and remotely";
$local_old_rule->close;

my $local_prompt = AnyEvent::MCP::Client::JSONL->new (
   command => [@base[0..3], "--ask", "mcp", "--name", "remote-prompt",
      "--bwrap", "$dir/bwrap", "$dir/work"],
   env => \%env, client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => $answer_prompt,
);
$r = call $local_prompt, "file-read" => { path => "renamed" };
ok !$r->{isError} && @prompts == 3, "new local approval requests a host dimension";
is $prompts[2]{dimensions}{host}{value}, "local", "local host has its own permission identity";
is_deeply $prompts[2]{dimensions}{host}{choices}, [
   { id => "exact", label => "This host: local" },
   { id => "any", label => "All hosts" },
], "new local rule defaults to this host but may cover all hosts";
is $prompts[2]{dimensions}{workdir}{value}, "$dir/work", "local workdir uses the same plain path";
$local_prompt->close;

symlink "$dir/work", "$dir/alias" or die "remote workdir symlink: $!";
my $aliased = AnyEvent::MCP::Client::JSONL->new (
   command => [@base, "$dir/alias"], env => \%env,
);
$r = call $aliased, workdirs => {};
my ($alias_id) = keys %{workdirs_info ($r)->{workdirs}};
ok $alias_id != 1 && workdirs_info ($r)->{workdirs}{$alias_id} eq "$dir/alias",
   "remote workdir identity retains the logical symlink rather than its physical target";
$r = call $aliased, "file-read" => { path => "renamed" };
ok !$r->{isError} && MIME::Base64::decode_base64 ($r->{structuredContent}{data}) eq "written\n",
   "physically resolved remote workdir is usable for subsequent operations";
$aliased->close;

mkdir "$dir/alternate" or die $!;
put "$dir/alternate/rebound", "rebound\n";
unlink "$dir/alias" or die $!;
symlink "$dir/alternate", "$dir/alias" or die $!;
my $moved_alias = AnyEvent::MCP::Client::JSONL->new (
   command => [@base[0..5], "-h", "mock2", "-e", "$dir/rsh", "--bwrap", "$dir/bwrap", "$dir/alias"],
   env => \%env,
);
$r = call $moved_alias, workdirs => {};
is workdirs_info ($r)->{workdirs}{$alias_id}, "$dir/alias",
   "identical logical workdir gets the same ID even when its physical target differs between hosts";
$r = call $moved_alias, "file-read" => { path => "rebound" };
ok !$r->{isError} && MIME::Base64::decode_base64 ($r->{structuredContent}{data}) eq "rebound\n",
   "remote host independently resolves changed symlink target for filesystem access";
$moved_alias->close;

my $dynamic_client = AnyEvent::MCP::Client::JSONL->new (
   command => \@base, env => \%env,
);
mkdir "$dir/alternate/.hg" or die $!;
$r = call $dynamic_client, "workdir-add" => { path => "$dir/alias" };
my $dynamic_id = $r->{structuredContent}{id};
ok $dynamic_id < 0 && $dynamic_id >= -99999, "remote temporary ID allocated without initial workdirs";
$r = call $dynamic_client, workdirs => {};
is workdirs_info ($r)->{workdirs}{$dynamic_id}, "$dir/alias", "temporary remote logical path retained";
is_deeply workdirs_info ($r)->{vcs}{"$dir/alias"}, ["hg"], "remote temporary VCS markers probed";
$r = call $dynamic_client, "file-read" => { workdir => $dynamic_id, path => "rebound" };
ok !$r->{isError} && MIME::Base64::decode_base64 ($r->{structuredContent}{data}) eq "rebound\n",
   "temporary remote workdir resolves symlink and supports file reads";
$r = call $dynamic_client, "workdir-add" => { path => "$dir/missing" };
ok $r->{isError}, "invalid remote temporary directory rejected";
$r = call $dynamic_client, "workdir-remove" => { workdir => $dynamic_id };
ok !$r->{isError}, "temporary remote workdir removed";
$r = call $dynamic_client, "file-read" => { workdir => $dynamic_id, path => "rebound" };
ok $r->{isError}, "removed remote ID no longer selects a workdir";
$dynamic_client->close;

my $direct = AnyEvent::MCP::Client::JSONL->new (
   command => [@base[0..5], "-h", "mock", "-e", "$dir/rsh", "--sandbox=none", "$dir/work"],
   env => \%env,
);
$r = call $direct, "file-read" => { path => "renamed" };
ok !$r->{isError} && MIME::Base64::decode_base64 ($r->{structuredContent}{data}) eq "written\n",
   "remote unsandboxed mode works";
$direct->close;

my $auto = AnyEvent::MCP::Client::JSONL->new (
   command => [@base[0..5], "-h", "mock", "-e", "$dir/rsh",
      "--sandbox=auto", "--bwrap", "$dir/does-not-exist", "$dir/work"],
   env => \%env,
);
$r = call $auto, "file-read" => { path => "renamed" };
ok !$r->{isError} && MIME::Base64::decode_base64 ($r->{structuredContent}{data}) eq "written\n",
   "remote sandbox=auto falls back to full-authority mode when bwrap is absent";
$auto->close;

my $old = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-e",
      'open STDERR, ">", shift @ARGV or die $!; exec {$ARGV[0]} @ARGV; die $!;',
      "$dir/old-bwrap.stderr", @base, "$dir/work"],
   env => { %env, MCP_TEST_OLD_BWRAP => 1 },
);
$r = call $old, "file-read" => { path => "renamed" };
ok !$r->{isError} && MIME::Base64::decode_base64 ($r->{structuredContent}{data}) eq "written\n",
   "old remote bubblewrap still unshares the user namespace";
like get ("$dir/old-bwrap.stderr"), qr/^bubblewrap does not support --disable-userns; nested user namespaces are not disabled$/m,
   "old remote bubblewrap reports missing nested namespace protection";
$old->close;

put "$dir/broken-bwrap", "#!$^X\n" . q{if (@ARGV == 1 && $ARGV[0] eq "--help") { print "  --disable-userns\n"; exit } exit 19;};
chmod 0700, "$dir/broken-bwrap" or die $!;
my $broken = AnyEvent::MCP::Client::JSONL->new (
   command => [@base[0..5], "-h", "mock", "-e", "$dir/rsh",
      "--sandbox=auto", "--bwrap", "$dir/broken-bwrap", "$dir/work"],
   env => \%env,
);
$r = call $broken, "file-read" => { path => "renamed" };
ok $r->{isError}, "remote sandbox=auto does not fall back when bwrap is present but fails";
$broken->close;

my $unicode_workdir = "$dir/work-\x{e4}\x{1f431}";
my $unicode_home = "$dir/home-\x{e4}";
my $file = "name-\x{1f431}";
my ($raw_workdir, $raw_home, $raw_file) = ($unicode_workdir, $unicode_home, $file);
utf8::encode $_ for $raw_workdir, $raw_home, $raw_file;
mkdir $raw_workdir or die $!;
mkdir $raw_home or die $!;
put "$raw_workdir/$raw_file", "unicode paths\n";
put "$raw_home/.gitconfig", "[user]\nname = Remote Test\n";
my $unicode_bin = "$dir/bin-\x{e4}\x{1f431}";
my $raw_bin = $unicode_bin;
utf8::encode $raw_bin;
mkdir $raw_bin or die $!;
put "$raw_bin/git", "#!$^X\nprint 'raw git output';\n";
chmod 0700, "$raw_bin/git" or die $!;
open my $cfg, ">>:raw", "$dir/config/anyevent-mcp/global.ini" or die $!;
my $config_text = "[program mcp-fs]\nprepend-path = $unicode_bin\nexecutable.git = $unicode_bin/git\n"
   . "mount-try.unicode = ro:$unicode_bin\nenv.unicode = MCP_TEST_UNICODE=value-\x{e4}\x{1f431}\nenv.raw = MCP_TEST_RAW\n";
utf8::encode $config_text;
print {$cfg} $config_text;
close $cfg or die $!;
my %unicode_env = (%env, HOME => $raw_home, MCP_TEST_RAW => "\xff");
my $unicode_client = AnyEvent::MCP::Client::JSONL->new (
   command => [@base, $raw_workdir], env => \%unicode_env,
);
$r = call $unicode_client, workdirs => {};
ok (grep $_ eq $unicode_workdir, values %{workdirs_info ($r)->{workdirs}}),
   "remote startup probe decodes explicitly encoded Unicode workdir";
$r = call $unicode_client, "file-read" => { path => $file };
ok !$r->{isError} && MIME::Base64::decode_base64 ($r->{structuredContent}{data}) eq "unicode paths\n",
   "remote sandbox and worker accept Unicode workdir and filename";
my $before_vcs_mounts = length get ("$dir/mounts.log");
$r = call $unicode_client, "vcs-read" => { operation => "status", backend => "git", files => [$file] };
ok !$r->{isError} && $r->{structuredContent}{stdout} eq "raw git output",
   "remote VCS preserves discovered executable bytes and Unicode pathspec";
my $vcs_mounts = substr (get ("$dir/mounts.log"), $before_vcs_mounts);
ok index ($vcs_mounts, "--ro-bind-try\t$raw_home/.gitconfig\t$raw_home/.gitconfig\n") >= 0
   && index ($vcs_mounts, "--ro-bind-try\t$raw_home/.config/git/config\t$raw_home/.config/git/config\n") >= 0,
   "remote Git implicitly mounts its Unicode home config files read-only";
ok index ($vcs_mounts, "$dir/home/.gitconfig") < 0 && index ($vcs_mounts, "/.hgrc") < 0,
   "remote Git does not mount other home configuration";
ok index (get ("$dir/mounts.log"), "--ro-bind-try\t$raw_bin\t$raw_bin\n") >= 0,
   "Unicode configured mount is transmitted as UTF-8 path bytes";
my $before_exec_mounts = length get ("$dir/mounts.log");
$r = call $unicode_client, exec => {
   argv => [$^X, "-e",
      'binmode STDOUT; print "$ENV{PATH}\n$ENV{MCP_TEST_UNICODE}\n", unpack "H*", $ENV{MCP_TEST_RAW}'],
   reason => "Configured Unicode and inherited raw environment",
};
my ($path_env, $unicode_env_value, $raw_env_value) = split /\n/, $r->{structuredContent}{stdout};
my $exec_mounts = substr (get ("$dir/mounts.log"), $before_exec_mounts);
ok $exec_mounts !~ m{/\.(?:gitconfig|hgrc|config/git/config)(?:\t|\n)},
   "remote exec does not get implicit VCS config mounts";
ok !$r->{isError} && index ($path_env, "$unicode_bin:") == 0,
   "configured Unicode prepend-path is encoded for sandbox environment";
ok $unicode_env_value eq "value-\x{e4}\x{1f431}",
   "configured Unicode environment value reaches subprocess as UTF-8";
ok $raw_env_value eq "ff" && -e "$dir/raw-env.log"
   && get ("$dir/raw-env.log") eq "ff",
   "inherited non-UTF-8 environment value is not transcoded";
$r = call $unicode_client, exec => {
   argv => [$^X, "-e", 'binmode STDOUT; print $ENV{HOME}'],
   reason => "Unicode HOME inside remote sandbox",
};
ok !$r->{isError} && $r->{structuredContent}{stdout} eq $unicode_home,
   "remote sandbox passes Unicode HOME as UTF-8 bytes";
ok index (get ("$dir/passwd"), ":Sandbox:$raw_home:/bin/sh") >= 0,
   "remote synthetic passwd stores the UTF-8 HOME bytes";
$r = call $unicode_client, exec => {
   argv => [$^X, "-e", 'binmode STDIN; local $/; print unpack "H*", <STDIN>'],
   stdin => MIME::Base64::encode_base64 ("\xff\0\x80", ""),
   stdin_encoding => "base64", reason => "Raw stdin must remain binary",
};
ok !$r->{isError} && $r->{structuredContent}{stdout} eq "ff0080",
   "remote subprocess input remains unchanged binary data";
$unicode_client->close;

my $unicode_direct = AnyEvent::MCP::Client::JSONL->new (
   command => [@base[0..5], "-h", "mock", "-e", "$dir/rsh",
      "--sandbox=none", $raw_workdir],
   env => \%unicode_env,
);
$r = call $unicode_direct, exec => {
   argv => [$^X, "-MCwd", "-e", 'binmode STDOUT; print Cwd::getcwd'],
   reason => "Unicode workdir through unsandboxed remote chdir",
};
ok !$r->{isError} && $r->{structuredContent}{stdout} eq $unicode_workdir,
   "remote unsandboxed execution encodes Unicode workdir for chdir";
$unicode_direct->close;

# Remote prefixes run before the Perl launcher, through the existing SSH shell.
put "$dir/sudo", "#!$^X\n" . q{
   shift @ARGV eq "-n" or die "expected sudo -n\n";
   my $user = "root";
   if (@ARGV && $ARGV[0] eq "-u") { shift @ARGV; $user = shift @ARGV }
   shift @ARGV eq "--" or die "expected sudo --\n";
   open my $fh, ">>", $ENV{FS_REMOTE_SUDO_LOG} or die $!;
   print {$fh} "$user\n";
   close $fh;
   exec {$ARGV[0]} @ARGV;
   die "sudo mock exec: $!";
};
chmod 0700, "$dir/sudo" or die $!;
my %sudo_env = (%env, PATH => "$dir:$ENV{PATH}", FS_REMOTE_SUDO_LOG => "$dir/sudo.log");
my $sudo_remote = AnyEvent::MCP::Client::JSONL->new (
   command => [@base, "--sudo=mail", "--exec-prefix", "/nonexistent/exec-prefix", "$dir/work"],
   env => \%sudo_env,
);
$r = call $sudo_remote, exec => {
   argv => [$^X, "-e", 'print "remote sudo"'],
   reason => "verify remote sudo prefix",
};
ok !$r->{isError} && $r->{structuredContent}{stdout} eq "remote sudo",
   "remote --sudo overrides --exec-prefix and preserves worker framing";
my @sudo_log = split /\n/, get "$dir/sudo.log";
ok @sudo_log >= 2 && !(grep $_ ne "mail", @sudo_log),
   "remote probe and workers run through sudo -u";

put "$dir/fork", "1";
my $before_sudo = @sudo_log;
$r = call $sudo_remote, exec => {
   argv => [$^X, "-e", q{
      sleep 3;
      open my $fh, ">", $ARGV[0] or die $!;
      print {$fh} "survived\n";
   }, "$dir/work/timeout-survived"],
   timeout => 1, reason => "Remote timeout uses the configured sudo prefix to kill",
};
ok !$r->{isError} && $r->{structuredContent}{timed_out},
   "remote timeout still reports the timed-out command";
my $timeout_cv = AE::cv;
my $timeout_wait = AE::timer 3.5, 0, sub { $timeout_cv->send };
$timeout_cv->recv;
undef $timeout_wait;
@sudo_log = split /\n/, get "$dir/sudo.log";
ok @sudo_log >= $before_sudo + 2 && !(grep $_ ne "mail", @sudo_log)
   && !-e "$dir/work/timeout-survived",
   "remote timeout kills the worker through the same sudo prefix";
unlink "$dir/fork" or die $!;
$sudo_remote->close;

unlink "$dir/sudo.log";
my $custom_prefix = AnyEvent::MCP::Client::JSONL->new (
   command => [@base, "--exec-prefix", "'$dir/sudo' -n --", "$dir/work"],
   env => \%sudo_env,
);
$r = call $custom_prefix, exec => {
   argv => [$^X, "-e", 'print "custom prefix"'],
   reason => "verify remote generic argv prefix",
};
ok !$r->{isError} && $r->{structuredContent}{stdout} eq "custom prefix",
   "remote --exec-prefix supports shellword quoting without changing worker argv";
$custom_prefix->close;

done_testing;
