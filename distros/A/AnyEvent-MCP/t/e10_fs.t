use common::sense;
use AnyEvent::MCP ();
use Types::Serialiser ();
use Test::More;
BEGIN {
   plan skip_all => "extended fs test (PERL_ANYEVENT_MCP_TESTS=1)"
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
}

BEGIN { delete $ENV{http_proxy} }
use AnyEvent ();
use AnyEvent::Util ();
use AnyEvent::Handle ();
use AnyEvent::Socket ();
use AnyEvent::MCP::Client::HTTP ();
use AnyEvent::MCP::Client::JSONL ();
use AnyEvent::MCP::Server::Permissions ();
use File::Temp ();
use File::Path ();
use Cwd ();
use MIME::Base64 ();
use IO::Socket::INET ();
use Socket ();
use Time::HiRes ();

my %utility;
for my $name (qw(find grep patch sed)) {
   my ($path) = grep -f && -x _, map "$_/$name", split /:/, $ENV{PATH};
   next unless $path && open my $fh, "-|", $path, "--version";
   my $version = do { local $/; <$fh> };
   $utility{$name} = $path if close $fh && $version =~ /GNU/;
}

sub wait_for {
   my ($start) = @_;
   my $cv = AnyEvent->condvar;
   my $timer = AnyEvent->timer (after => 30, cb => sub { die "Filesystem test timeout\n" });
   $start->(sub { $cv->send ([@_]) });
   @{$cv->recv}
}
sub write_file {
   my ($path, $text) = @_;
   open my $fh, ">", $path or die "$path: $!";
   print $fh $text;
   close $fh or die "$path: $!";
}
sub read_file {
   open my $fh, "<", $_[0] or die "$_[0]: $!";
   local $/;
   scalar <$fh>
}

# mcp-fs resolves filesystem paths; some systems have a symlinked temp root.
my $dir = Cwd::abs_path File::Temp::tempdir (CLEANUP => 1);
File::Path::mkpath (["$dir/work", "$dir/home", "$dir/config/anyevent-mcp/rules", "$dir/bin"], 0, 0700);
symlink $^X, "$dir/bin/perl" or die "$dir/bin/perl: $!";
socket my $agent, Socket::AF_UNIX (), Socket::SOCK_STREAM (), 0 or die $!;
bind $agent, Socket::sockaddr_un ("$dir/agent") or die $!;
File::Path::mkpath ("$dir/home/.ssh", 0, 0700);
write_file "$dir/home/.ssh/known_hosts", "test host key\n";
File::Path::mkpath ("$dir/home/.config/git", 0, 0700);
write_file "$dir/home/.gitconfig", "[user]\nname = Test User\n";
write_file "$dir/home/.config/git/config", "[user]\nemail = test\@example.invalid\n";
write_file "$dir/home/.hgrc", "[ui]\nusername = Test User\n";
my $root = Cwd::abs_path ".";
my $patch = $utility{patch} && Cwd::abs_path $utility{patch};

# This driver records the real bwrap argv and runs workers without namespaces.
# It tests routing, filesystem operations and approval boundaries; it does not
# claim to test kernel isolation.
write_file "$dir/bwrap", "#!$^X\n" . q{
use common::sense;
use JSON::PP ();
use File::Spec ();
if (@ARGV == 1 && $ARGV[0] eq "--help") {
   print "  --disable-userns  Disable nested user namespaces\n" unless $ENV{MCP_TEST_OLD_BWRAP};
   exit;
}
die "unsupported --disable-userns\n" if $ENV{MCP_TEST_OLD_BWRAP} && grep $_ eq "--disable-userns", @ARGV;
open my $log, ">>", "$ENV{PERL_ANYEVENT_MCP_TEST_FS_DIR}/sandbox.log" or die $!;
print $log JSON::PP::encode_json (\@ARGV), "\n";
close $log;
open my $pids, ">>", "$ENV{PERL_ANYEVENT_MCP_TEST_FS_DIR}/worker-pids" or die $!;
print {$pids} "$$\n";
close $pids or die $!;
while (@ARGV) {
   my $option = shift @ARGV;
   last if $option eq "--";
   if ($option =~ /\A--(?:ro-bind(?:-try)?|bind(?:-try)?)\z/) {
      my ($source, $destination) = splice @ARGV, 0, 2;
   } elsif ($option eq "--file") {
      my ($fd, $path) = splice @ARGV, 0, 2;
      die "Unexpected file mount $path\n" unless $path eq "/etc/passwd";
      open my $input, "<&=$fd" or die "passwd FD: $!";
      open my $output, ">", "$ENV{PERL_ANYEVENT_MCP_TEST_FS_DIR}/passwd.log" or die $!;
      print {$output} do { local $/; <$input> };
      close $output or die $!;
   } elsif ($option eq "--setenv") {
      my ($key, $value) = splice @ARGV, 0, 2;
      $ENV{$key} = $value;
   } elsif ($option eq "--chdir") {
      my $dir = shift @ARGV;
      $dir = File::Spec->tmpdir if $dir eq "/tmp" && !-d $dir;
      chdir $dir or die "$dir: $!";
   } elsif ($option =~ /\A--(?:perms|tmpfs|dev|proc|remount-ro|cap-drop|cap-add)\z/) {
      shift @ARGV;
   } elsif ($option !~ /\A--(?:die-with-parent|new-session|unshare-[a-z-]+|disable-userns|clearenv)\z/) {
      die "Unknown sandbox option $option\n";
   }
}
$ENV{PATH} = $ENV{PERL_ANYEVENT_MCP_TEST_FS_SANDBOX_PATH}
   if exists $ENV{PERL_ANYEVENT_MCP_TEST_FS_SANDBOX_PATH};
if ((grep /\A#perl\n   binmode STDIN;/, @ARGV) && open my $mode_file, "<", "$ENV{PERL_ANYEVENT_MCP_TEST_FS_DIR}/response-mode") {
   chomp (my $mode = <$mode_file>);
   close $mode_file;
   unlink "$ENV{PERL_ANYEVENT_MCP_TEST_FS_DIR}/response-mode" or die $!;
   binmode STDIN;
   binmode STDOUT;
   $| = 1;
   4 == read STDIN, my $request, 4 or die "request header: $!";
   my $length = unpack "N", $request;
   $length == read STDIN, $request, $length or die "request body: $!";
   my $frame = pack "N/a*", pack "(w/a*)*", "+", "1", "one\ntwo\nthree\n";

   if ($mode eq "fragmented") {
      require Time::HiRes;
      for (split //, $frame) {
         print;
         Time::HiRes::sleep (0.005);
      }
   } else {
      $frame = (pack "N", 1 << 22) . ("X" x ((1 << 20) + 8192)) if $mode eq "oversized";
      $frame = pack "N/a*", pack "(w/a*)*", "?" if $mode eq "status";
      $frame = pack "N", 0 if $mode eq "empty";
      $frame .= "extra" if $mode eq "extra";
      print $frame;
      sleep 60;
      exit;
   }
}
exec @ARGV;
die "exec: $!";
};
chmod 0700, "$dir/bwrap" or die $!;

# Simulate a concurrent edit after GNU patch has produced its output.
write_file "$dir/bin/patch", "#!$^X\n" . q{
use common::sense;
my $path = $ARGV[-1];
system $ENV{PERL_ANYEVENT_MCP_TEST_FS_PATCH}, @ARGV;
my $status = $?;
if (!$status && $path =~ /stale\z/) {
   open my $fh, ">>", $path or die $!;
   print $fh "changed\n";
   close $fh;
}
exit ($status >> 8);
};
chmod 0700, "$dir/bin/patch" or die $!;
write_file "$dir/ask", "#!$^X\n" . q{
use common::sense;
use JSON::PP ();
local $/;
my $request = JSON::PP::decode_json <STDIN>;
print JSON::PP::encode_json {
   decision => "allow-once", sandbox_grants => $request->{sandbox_grants},
};
};
chmod 0700, "$dir/ask" or die $!;
write_file "$dir/work/read", "one\ntwo\nthree\n";
write_file "$dir/config/anyevent-mcp/rules/fs-default.ini",
   "[rule]\ndecision=allow\naction=read\nmatch.workdir=$dir/work\nsandbox-grants=workdir-read\n";

# trusted stand-ins make argv and grant checks independent of installed VCS clients.
for my $backend (qw(git svn cvs hg)) {
   write_file "$dir/bin/$backend", "#!$^X\n" . q{
use common::sense;
use JSON::PP ();
(my $backend = $0) =~ s{.*/}{};
use Cwd ();
open my $cwd, ">", "$ENV{PERL_ANYEVENT_MCP_TEST_FS_DIR}/vcs-cwd.log" or die $!;
print {$cwd} Cwd::getcwd ();
close $cwd or die $!;
open my $fh, ">>", "$ENV{PERL_ANYEVENT_MCP_TEST_FS_DIR}/vcs.log" or die $!;
print {$fh} JSON::PP::encode_json ([$backend, @ARGV]), "\n";
close $fh or die $!;
print "header\nkeep: $backend\ntrailer\n";
print STDERR "vcs diagnostic\n";
exit ((grep $_ eq "diff", @ARGV) ? 1 : 0);
};
   chmod 0700, "$dir/bin/$backend" or die $!;
}

my @command = ($^X, "-Ilib", "bin/mcp-fs", "--stdio", "--ask", "mcp", "--bwrap", "$dir/bwrap", "$dir/work");
my %env = (
   HOME => "$dir/home", XDG_CONFIG_HOME => "$dir/config",
   no_proxy => "127.0.0.1",
   SSH_AUTH_SOCK => "$dir/agent", MCP_TEST_INHERIT => "inherited value",
   DISPLAY => ":91.2",
   WAYLAND_DISPLAY => "wayland-test",
   XAUTHORITY => "$dir/home/.Xauthority",
   XDG_RUNTIME_DIR => "$dir/run/user",
   DBUS_SESSION_BUS_ADDRESS => "unix:path=$dir/run/user/bus%20one,guid=deadbeef",
   DBUS_SYSTEM_BUS_ADDRESS => "unix:path=$dir/run/system-bus",
   PATH => "$dir/bin:$ENV{PATH}", PERL_ANYEVENT_MCP_TEST_FS_DIR => $dir, PERL_ANYEVENT_MCP_TEST_FS_PATCH => $patch || "",
   PERL_ANYEVENT_MCP_TEST_FS_SANDBOX_PATH => "$dir/bin:$ENV{PATH}",
   PERL_ANYEVENT_MCP_PERMISSION_HELPER => "$dir/ask",
);
my (@prompts, $reduce, $deny, $save_prefix);
my $client = AnyEvent::MCP::Client::JSONL->new (
   command => \@command, env => \%env,
   client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => sub {
      my ($client, $req) = @_;
      my $request = $req->{input_result_meta}{"de.schmorp.anyevent-mcp/permission"}{permission};
      push @prompts, $request;
      if ($save_prefix) {
         return $req->reply ({ action => "accept", content => {
            decision => "allow-always", sandbox_grants => $request->{sandbox_grants},
            map { ("dim_$_", $_ eq "subject" ? "prefix" : $request->{dimensions}{$_}{choices}[0]{id}) }
               keys %{$request->{dimensions}},
         } });
      }
      $req->reply ($deny ? { action => "decline" } : {
         action => "accept", content => {
            decision => "allow-once",
            sandbox_grants => $reduce ? ["workdir-read"] : $request->{sandbox_grants},
         },
      });
   },
);
sub call {
   my ($tool, $args) = @_;
   my ($success, $result) = wait_for (sub { $client->call ($tool, $args, $_[0]) });
   die AnyEvent::MCP::encode_json $result unless $success;
   $result
}

sub workdirs_info {
   my ($result) = @_;
   my (%workdirs, %workdir_vcs, @mounts);
   my $json = AnyEvent::MCP::json->allow_nonref;

   for (split /\n/, $result->{content}[0]{text}) {
      my ($key, $value, $path) = split /\t/, $_, 3;

      if ($key =~ /\A[1-9][0-9]*\z/) {
         $path = $json->decode ($path);
         $workdirs{$key} = $path;
         $workdir_vcs{$path} = $value eq "-" ? [] : [split /,/, $value];
      } elsif ($key =~ /\Amount(?:-try)?\./) {
         push @mounts, [$key, $value, $json->decode ($path)];
      }
   }

   {
      workdirs    => \%workdirs,
      workdir_vcs => \%workdir_vcs,
      mounts      => \@mounts,
   }
}

my ($success, $tools) = wait_for (sub { $client->tools ($_[0]) });
ok $success && (grep $_->{name} eq "exec", @$tools)
   && (grep $_->{name} eq "workdirs", @$tools)
   && (grep $_->{name} eq "workdir-add", @$tools)
   && (grep $_->{name} eq "workdir-remove", @$tools)
   && (grep $_->{name} eq "list-grants", @$tools)
   && (grep $_->{name} eq "file-read", @$tools),
   "module discovery lists core filesystem tools";
my @probes = map AnyEvent::MCP::decode_json ($_), split /\n/, read_file "$dir/sandbox.log";
ok (grep {
   index (join ("\0", @$_), "--setenv\0PATH\0/usr/bin:/usr/sbin:/bin:/sbin:/usr/local/bin:/usr/local/sbin") >= 0
} @probes), "sandbox PATH prefers base-system bin/sbin pairs over local programs";
ok (grep { join ("\0", @$_) =~ /\0perl\0-e\0#perl\n   use 5\.008004;/ } @probes),
   "automatic Perl bootstrap and executable discovery run inside the sandbox";

my ($exec_tool) = grep $_->{name} eq "exec", @$tools;
ok $exec_tool->{inputSchema}{properties}{sandbox_grants}{description} =~ /replaces this default entirely/,
   "exec schema says explicit sandbox_grants replace default";
is_deeply $exec_tool->{inputSchema}{properties}{sandbox_grants}{default}, ["workdir-read"],
   "exec advertises its actual default workdir-read grant";
my @workdir_tool = grep exists $_->{inputSchema}{properties}{workdir} && $_->{name} ne "workdir-remove", @$tools;
ok @workdir_tool == @$tools - 5 && !grep (
   !$_->{inputSchema}{properties}{workdir}{anyOf}
      || @{$_->{inputSchema}{properties}{workdir}{anyOf}} != 2, @workdir_tool),
   "all filesystem workdir selectors advertise integer or string";
my %tool = map { $_->{name} => $_ } @$tools;
ok !exists $exec_tool->{inputSchema}{properties}{workdir}{anyOf}[0]{minimum},
   "ordinary workdir selectors accept negative IDs";
is_deeply $tool{"workdir-remove"}{inputSchema}{properties}{workdir}, { type => "integer", maximum => -1 },
   "workdir removal selects a temporary ID only";
ok $tool{"file-read"}{description} =~ /\{data: BASE64\}.*\{error: STRING\}/,
   "file-read description names structured success and error results";
ok $tool{"file-write"}{description} =~ /\{bytes: INTEGER\}.*\{error: STRING\}/,
   "file-write description names structured success and error results";
ok $tool{"path-op"}{description} =~ /first failure; earlier changes remain/,
   "path-op description warns about partial completion";
like $tool{"vcs-read"}{description}, qr/CVS and SVN history reads need ssh-agent/,
   "VCS read documents CVS and SVN history agent authority";
is_deeply [sort grep /\Avcs-/, keys %tool], [qw(vcs-read vcs-write)], "only two VCS tools";
ok $tool{"vcs-read"}{annotations}{readOnlyHint}, "read tool is read-only";
ok !$tool{"vcs-write"}{annotations}{readOnlyHint}, "write tool is not read-only";
ok exists $tool{"vcs-read"}{annotations}{openWorldHint} && !$tool{"vcs-read"}{annotations}{openWorldHint}
   && !exists $tool{"vcs-write"}{annotations}{openWorldHint}, "only VCS read claims a closed world";
ok !exists $tool{"vcs-read"}{annotations}{destructiveHint}
   && !exists $tool{"vcs-read"}{annotations}{idempotentHint}, "read-only VCS tool omits irrelevant mutation hints";
is_deeply $tool{"vcs-read"}{inputSchema}{properties}{operation}{enum}, [qw(annotate cat diff log status)], "read operations";
is_deeply $tool{"vcs-write"}{inputSchema}{properties}{operation}{enum},
   [qw(add branch checkout commit fetch pull push remove switch tag update)], "write operations";
unlike $exec_tool->{description}, qr/Explicit sandbox_grants replace default/,
   "exec parameter, not tool, documents replacement of its schema default";
my $result = call workdirs => {};
ok !exists $result->{structuredContent} && $result->{content}[0]{text} =~ /^id\tvcs\tpath\n1\t-\t/m,
   "workdirs returns a text table with ID and VCS, without structured duplication";
ok workdirs_info ($result)->{workdirs}{1} eq "$dir/work", "workdir path is JSON-encoded in text table";
ok $result->{content}[0]{text} =~ /\n\nmount\tmode\tpath\n/,
   "workdirs includes a separate configured-mount table";
my $grant_info = call "list-grants" => {};
ok !exists $grant_info->{structuredContent}
   && $grant_info->{content}[0]{text} =~ /^grant\timplies\tdescription\n/m
   && $grant_info->{content}[0]{text} =~ /^workdir-write\tworkdir-read\tChange files in the selected workdir$/m
   && $grant_info->{content}[0]{text} =~ /^ssh-agent\thost-network\tUse your SSH agent/m
   && $grant_info->{content}[0]{text} =~ /^host-wayland\t[^\n]*Access the host Wayland compositor/m,
   "list-grants documents grant names, implications and meanings as text";
ok !-e "$dir/config/anyevent-mcp/global.ini", "stdio does not create global configuration";
ok !@{workdirs_info ($result)->{workdir_vcs}{"$dir/work"}},
   "workdir without metadata reports no VCS";
File::Path::mkpath ("$dir/work/nested/.git", 0, 0700);
$result = call workdirs => {};
ok !@{workdirs_info ($result)->{workdir_vcs}{"$dir/work"}},
   "workdir detection does not recurse into child repositories";
File::Path::rmtree ("$dir/work/nested");
File::Path::mkpath (["$dir/work/CVS", "$dir/work/.hg", "$dir/work/.svn"], 0, 0700);
write_file "$dir/work/.git", "gitdir: elsewhere\n";
$result = call workdirs => {};
ok join (",", @{workdirs_info ($result)->{workdir_vcs}{"$dir/work"}}) eq "cvs,git,hg,svn"
   && !-e "$dir/vcs.log", "workdir detects multiple markers and Git metadata file without running clients";
unlink "$dir/work/.git" or die $!;
mkdir "$dir/work/.git" or die $!;
$result = call workdirs => {};
ok join (",", @{workdirs_info ($result)->{workdir_vcs}{"$dir/work"}}) eq "cvs,git,hg,svn",
   "workdir detects Git metadata directory too";
File::Path::rmtree (["$dir/work/CVS", "$dir/work/.git", "$dir/work/.hg", "$dir/work/.svn"]);
$result = call workdirs => {};
ok !@{workdirs_info ($result)->{workdir_vcs}{"$dir/work"}},
   "workdir detection reflects metadata removal on next listing";

$result = call "file-read" => { path => "" };
ok $result->{isError}, "empty filenames remain invalid";
$result = call "file-read" => { path => "read" };
!$result->{isError} or die AnyEvent::MCP::encode_json $result;
ok MIME::Base64::decode_base64 ($result->{structuredContent}{data}) eq "one\ntwo\nthree\n",
   "file read through sandbox worker";
ok !@prompts, "selected-workdir read rule applies without prompting";
my $worker_log = read_file "$dir/sandbox.log";
my $worker_argv = AnyEvent::MCP::decode_json ((split /\n/, $worker_log)[-1]);
ok $worker_argv->[-3] eq "$dir/bin/perl" && $worker_argv->[-2] eq "-e" && $worker_argv->[-1] =~ /\A#perl\n/,
   "worker executes the original symlink path, not its physical target";
my ($cached_pid) = (read_file "$dir/worker-pids") =~ /([0-9]+)\n\z/;
$result = call "file-read" => { path => "read" };
ok MIME::Base64::decode_base64 ($result->{structuredContent}{data}) eq "one\ntwo\nthree\n"
   && read_file ("$dir/sandbox.log") eq $worker_log,
   "successive compatible Perl calls reuse one sandbox worker";

SKIP: {
   skip "extended GNU sed tests (PERL_ANYEVENT_MCP_TESTS=1)", 17
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
   skip "GNU sed is unavailable", 17 unless $utility{sed};

   $result = call "read-lines" => { path => "read", ranges => ["1\x{661}"] };
   ok $result->{isError}, "read-lines rejects non-ASCII digits";

   $result = call "read-lines" => { path => "read", ranges => ["2,3", "1"] };
   ok @{$result->{content}} == 4
      && !(grep $_->{type} ne "text", @{$result->{content}})
      && $result->{content}[0]{text} eq "[range=2,3]"
      && $result->{content}[1]{text} eq "two\nthree\n"
      && $result->{content}[2]{text} eq "[range=1]"
      && $result->{content}[3]{text} eq "one\n",
      "ordered ranges have separate metadata and unchanged source text entries";
   $result = call "read-lines" => {
      path => "read", ranges => ["2,3", "1"], linenums => Types::Serialiser::true,
   };
   is_deeply [map $_->{text}, @{$result->{content}}], [
      "[range=2,3]", "2:two\n3:three\n", "[range=1]", "1:one\n",
   ], "linenums prefixes absolute line numbers without padding, separately for each range";

   write_file "$dir/work/numbered-lines", "alpha\n\nomega";
   $result = call "read-lines" => {
      path => "numbered-lines", ranges => ["2,3", "1", "4"], linenums => Types::Serialiser::true,
   };
   is_deeply [map $_->{text}, @{$result->{content}}], [
      "[range=2,3]", "2:\n3:omega", "[range=1]", "1:alpha\n", "[range=4]", "",
   ], "linenums handles blank lines, missing final newline and out-of-range requests";

   ok join (",", @{$tool{"read-lines"}{inputSchema}{properties}{encoding}{enum}})
      eq "utf-8,latin1,base64"
      && $tool{"read-lines"}{inputSchema}{properties}{encoding}{default} eq "utf-8",
      "read-lines advertises three explicit byte representations with UTF-8 default";
   ok $tool{"read-lines"}{inputSchema}{properties}{linenums}{type} eq "boolean"
      && !$tool{"read-lines"}{inputSchema}{properties}{linenums}{default},
      "linenums is an optional boolean defaulting to false";

   my $binary_lines = "A\xff\x00\nB\xe4\nC\x80";
   write_file "$dir/work/binary-lines", $binary_lines;
   $result = call "read-lines" => { path => "binary-lines", ranges => ["1,3"] };
   ok $result->{isError} && $result->{content}[0]{text} =~ /UTF-8|utf-8|UTF8/,
      "default UTF-8 rejects invalid input instead of guessing an encoding";
   $result = call "read-lines" => { path => "binary-lines", ranges => ["1"], encoding => "utf-8" };
   ok $result->{isError}, "explicit UTF-8 also rejects invalid bytes";

   $result = call "read-lines" => {
      path => "binary-lines", ranges => ["2,3", "1"], encoding => "latin1",
   };
   ok !$result->{isError} && @{$result->{content}} == 4
      && $result->{content}[0]{text} eq "[range=2,3]"
      && $result->{content}[1]{text} eq "B\xe4\nC\x80"
      && $result->{content}[2]{text} eq "[range=1]"
      && $result->{content}[3]{text} eq "A\xff\x00\n",
      "Latin-1 keeps exact LF/NUL bytes and preserves missing final LF in the source entry";

   $result = call "read-lines" => {
      path => "binary-lines", ranges => ["2,3", "1"], encoding => "base64",
   };
   my $b64_first = MIME::Base64::encode_base64 ("B\xe4\nC\x80", "");
   my $b64_second = MIME::Base64::encode_base64 ("A\xff\x00\n", "");
   ok !$result->{isError} && @{$result->{content}} == 4
      && $result->{content}[0]{text} eq "[range=2,3]"
      && $result->{content}[1]{text} eq $b64_first
      && $result->{content}[2]{text} eq "[range=1]"
      && $result->{content}[3]{text} eq $b64_second,
      "base64 independently encodes exact raw bytes in separate metadata and source entries";
   $result = call "read-lines" => {
      path => "binary-lines", ranges => ["3"], encoding => "base64",
   };
   ok @{$result->{content}} == 2
      && $result->{content}[0]{text} eq "[range=3]"
      && $result->{content}[1]{text} eq MIME::Base64::encode_base64 ("C\x80", ""),
      "base64 preserves absence of the final newline inside the encoded bytes";
   $result = call "read-lines" => {
      path => "binary-lines", ranges => ["2,3"], encoding => "base64", linenums => Types::Serialiser::true,
   };
   ok !$result->{isError}
      && MIME::Base64::decode_base64 ($result->{content}[1]{text}) eq "2:B\xe4\n3:C\x80",
      "base64 encodes numbered lines while retaining raw bytes and unterminated final line";

   write_file "$dir/work/utf8-lines", "\xc3\xa4\n";
   $result = call "read-lines" => { path => "utf8-lines", ranges => ["1"] };
   ok !$result->{isError} && @{$result->{content}} == 2
      && $result->{content}[0]{text} eq "[range=1]"
      && $result->{content}[1]{text} eq chr (0xe4) . "\n",
      "valid UTF-8 is decoded into a separate source entry with default behavior unchanged";
   $result = call "read-lines" => { path => "utf8-lines", ranges => ["1"], encoding => "latin1" };
   ok !$result->{isError} && @{$result->{content}} == 2
      && $result->{content}[0]{text} eq "[range=1]"
      && $result->{content}[1]{text} eq "\xc3\xa4\n",
      "Latin-1 does not reinterpret valid UTF-8 byte sequences";
   $result = call "read-lines" => { path => "read", ranges => ["1"], encoding => "utf-16" };
   ok $result->{isError}, "unsupported read-lines encoding is rejected";

   my $large_bytes = "X" x ((1 << 20) + 100);
   write_file "$dir/work/large-lines", $large_bytes;
   $result = call "read-lines" => { path => "large-lines", ranges => ["1"], encoding => "base64" };
   my $large_b64 = MIME::Base64::encode_base64 (substr ($large_bytes, 0, 1 << 20), "");
   ok !$result->{isError} && @{$result->{content}} == 2
      && $result->{content}[0]{text} eq "[range=1 truncated=1]"
      && $result->{content}[1]{text} eq $large_b64,
      "base64 uses raw byte budget and puts truncated=1 only in range metadata";
   $result = call "read-lines" => {
      path => "large-lines", ranges => ["1"], encoding => "base64", linenums => Types::Serialiser::true,
   };
   ok !$result->{isError}
      && $result->{content}[0]{text} eq "[range=1 truncated=1]"
      && MIME::Base64::decode_base64 ($result->{content}[1]{text})
         eq "1:" . ("X" x ((1 << 20) - 2)),
      "numbering counts prefix bytes against the 1 MiB limit";

}

$result = call "file-write" => { path => "new", data => MIME::Base64::encode_base64 ("hello\n", "") };
ok $result->{structuredContent}{bytes} == 6 && read_file ("$dir/work/new") eq "hello\n",
   "write receives module result";

# the write worker's different grants evict the cached read worker.
my $evicted = AnyEvent->condvar;
my $eviction_deadline = AnyEvent->timer (after => 30, cb => sub { die "Worker eviction timeout\n" });
my $eviction_poll = AnyEvent->timer (after => 0, interval => 0.01, cb => sub {
   $evicted->send unless kill 0 => $cached_pid;
});
$evicted->recv;
undef $eviction_poll;
undef $eviction_deadline;
ok !(kill 0 => $cached_pid), "evicting an incompatible cached worker terminates and reaps it";

SKIP: {
   skip "curl unavailable in filesystem worker", 25 unless $tool{"import-file"};
   require Digest::SHA;
   my $definition = $tool{"import-file"};
   is_deeply $definition->{_meta}, { "openai/fileParams" => ["file"] }, "native file metadata";
   my $file_schema = $definition->{inputSchema}{properties}{file};
   is_deeply [sort keys %{$file_schema->{properties}}], [qw(download_url file_id file_name mime_type)], "all four file fields declared";
   is_deeply [sort @{$file_schema->{required}}], [qw(download_url file_id)], "only mandatory file fields required";
   ok !grep ($_->{type} ne "string", values %{$file_schema->{properties}}), "file fields have string type";

   my $body = pack ("C*", 0..255) x 8193;
   my ($port, @requests);
   my $listener = AnyEvent::Socket::tcp_server "127.0.0.1", 0, sub {
      my $h;
      $h = AnyEvent::Handle->new (
         fh => $_[0],
         on_error => sub { $h->destroy; undef $h },
         on_eof   => sub { $h->destroy; undef $h },
      );
      $h->push_read (line => "\r\n\r\n", sub {
         my ($h, $head) = @_;
         my ($uri) = $head =~ m{\AGET (\S+) HTTP/};
         push @requests, $uri;
         my ($code, $extra, $data) = (200, "", $body);
         if ($uri =~ m{\A/redirect\?}) {
            ($code, $extra, $data) = (302, "Location: /binary?signature=a%2Bb\r\n", "");
         } elsif ($uri eq "/denied") {
            ($code, $data) = (403, "expired signature");
         } elsif ($uri eq "/partial") {
            ($code, $data) = (206, "partial");
         } elsif ($uri eq "/badredirect") {
            ($code, $extra, $data) = (302, "Location: file:///etc/passwd\r\n", "");
         } elsif ($uri eq "/empty") {
            $data = "";
         } elsif ($uri eq "/race") {
            write_file "$dir/work/import-race", "other writer";
         } elsif ($uri eq "/slow") {
            return;
         }
         my $framing = $uri eq "/chunked"
            ? "Transfer-Encoding: chunked\r\n" : "Content-Length: " . (length ($data) + ($uri eq "/short" ? 1 : 0)) . "\r\n";
         $data = (sprintf "%x\r\n", length $data) . $data . "\r\n0\r\n\r\n" if $uri eq "/chunked";
         $h->push_write ("HTTP/1.1 $code Test\r\nConnection: close\r\n$framing$extra\r\n$data");
         $h->on_drain (sub { $h->destroy; undef $h });
      });
   }, sub { $port = $_[2] };
   my $origin = "http://127.0.0.1:$port";
   my $import = sub {
      my ($path, $uri, %options) = @_;
      call "import-file", {
         file => { download_url => "$origin$uri", file_id => "file_fixture" },
         path => $path, %options,
      }
   };
   $result = $import->("import-binary", "/redirect?signature=a%2Bb");
   is_deeply $result->{structuredContent}, { bytes => length ($body), sha256 => Digest::SHA::sha256_hex ($body) },
      "large binary import returns exact size and hash" or diag AnyEvent::MCP::encode_json ($result);
   ok -f "$dir/work/import-binary" && read_file ("$dir/work/import-binary") eq $body, "import preserves binary contents";
   is_deeply \@requests, ["/redirect?signature=a%2Bb", "/binary?signature=a%2Bb"], "signed URL and redirect preserved";
   is_deeply [sort @{$prompts[-1]{sandbox_grants}}], [qw(host-network workdir-write)], "import requests both write and network";
   ok !(grep $_ eq "--unshare-net", @{sandbox_args ()}), "import worker uses granted network";
   unlike read_file ("$dir/sandbox.log"), qr/signature=a%2Bb/, "signed URL not in argv";
   unlike AnyEvent::MCP::encode_json ($prompts[-1]), qr/signature=a%2Bb/, "signed URL not in permission details";
   my $n = @requests;
   $result = $import->("import-binary", "/empty");
   ok $result->{isError} && @requests == $n, "existing destination refused before download";
   ok -f "$dir/work/import-binary" && read_file ("$dir/work/import-binary") eq $body, "existing destination unchanged";
   $result = $import->("import-empty", "/empty");
   ok !$result->{isError} && -f "$dir/work/import-empty" && !-s _, "empty file imported successfully";
   for my $uri (qw(denied partial short badredirect)) {
      $result = $import->("import-$uri", "/$uri");
      ok $result->{isError} && !-e "$dir/work/import-$uri", "$uri response leaves no destination";
   }
   $result = $import->("import-chunked", "/chunked", max_bytes => 65536);
   ok $result->{isError} && !-e "$dir/work/import-chunked", "unknown-length response obeys byte cap";
   $result = $import->("import-slow", "/slow", timeout => 1);
   ok $result->{isError} && !-e "$dir/work/import-slow", "slow response times out without destination";
   $result = $import->("import-race", "/race");
   ok $result->{isError} && read_file ("$dir/work/import-race") eq "other writer", "concurrent destination not clobbered";
   ok !glob ("$dir/work/.mcp-import-*"), "normal success and failure clean up temporary files";
   $n = @requests;
   $deny = 1;
   $result = $import->("import-denied-permission", "/empty");
   ok $result->{isError} && @requests == $n && !-e "$dir/work/import-denied-permission", "permission denial precedes network";
   $deny = 0;
   $reduce = 1;
   $result = $import->("import-reduced", "/empty");
   ok $result->{isError} && @requests == $n && !-e "$dir/work/import-reduced", "reduced grants cannot fetch";
   $reduce = 0;
   $result = call "import-file", { path => "import-bad", file => { file_id => "file_fixture", download_url => "file:///etc/passwd" } };
   ok $result->{isError} && @requests == $n && !-e "$dir/work/import-bad", "non-HTTP source rejected";
}

SKIP: {
   skip "extended GNU find test (PERL_ANYEVENT_MCP_TESTS=1)", 5
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
   skip "GNU find is unavailable", 5 unless $utility{find};

   $result = call list => {};
   ok $result->{content}[0]{text} =~ /\tnew\n/, "compact listing preserved";
   $result = call list => { path => "" };
   ok !$result->{isError} && $result->{content}[0]{text} =~ /\tnew\n/,
      "empty list path selects workdir";
   mkdir "$dir/work/0" or die $!;
   write_file "$dir/work/0/zero", "zero\n";
   $result = call list => {};
   my $listing = $result->{content}[0]{text};
   ok $listing =~ m{\A/\n} && $listing =~ /^d\t0$/m && $listing =~ /^f\t\d+\tnew$/m
      && index ($listing, "d\t0\n") < index ($listing, "\tnew\n"),
      "list displays directories and files as alphabetically sorted entries";
   is scalar (() = $listing =~ m{^/}mg), 1, "list emits one header even when directories precede files";
   $result = call list => { path => "0" };
   ok !$result->{isError} && $result->{content}[0]{text} =~ /\tzero\n/
      && $result->{content}[0]{text} !~ /\tnew\n/,
      "directory named 0 is not treated as empty";
}
SKIP: {
   skip "extended GNU find/grep tests (PERL_ANYEVENT_MCP_TESTS=1)", 10
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
   skip "GNU find/grep are unavailable", 10 unless $utility{find} && $utility{grep};

   $result = call find => { name => "rea" };
   ok $prompts[-1]{tool} eq "find" && !exists $prompts[-1]{dimensions}{subject}{value}
      && !exists $prompts[-1]{subjects} && $prompts[-1]{paths}[0] eq "$dir/work"
      && $result->{content}[0]{text} =~ /\tread\n/,
      "filesystem prompts show affected paths without authorization scopes";
   $result = call find => { name => "zero" };
   ok $result->{content}[0]{text} =~ m{^/0\nf\t\d+\tzero\n}m,
      "recursive find preserves directory headers rather than directory records";
   $result = call find => { path => "", name => "rea" };
   ok !$result->{isError} && $result->{content}[0]{text} =~ /\tread\n/,
      "empty find path selects workdir";
   $result = call grep => { path => ".", pattern => "two" };
   ok $result->{structuredContent}{stdout} =~ /read:2:two/, "grep worker result";
   $result = call grep => { path => "", pattern => "two" };
   ok !$result->{isError} && $result->{structuredContent}{stdout} =~ /read:2:two/,
      "empty grep path selects workdir";
   $result = call grep => { path => "read", pattern => "absent-grep-pattern-2026" };
   ok !$result->{isError} && $result->{structuredContent}{stdout} eq ""
      && $result->{structuredContent}{stderr} eq "",
      "grep no match in one existing file is a successful empty result";
   $result = call grep => { path => ".", pattern => "absent-grep-pattern-2026" };
   ok !$result->{isError} && $result->{structuredContent}{stdout} eq "",
      "grep no matches in a directory is a successful empty result";
   $result = call grep => { path => "read", pattern => q{^absent-grep-pattern-2026$}, mode => "pcre" };
   ok !$result->{isError} && $result->{structuredContent}{stdout} eq "",
      "PCRE grep no matches is a successful empty result";
   $result = call grep => { path => "read", pattern => "[", mode => "pcre" };
   ok $result->{isError} && $result->{content}[0]{text} =~ /grep failed/,
      "malformed grep PCRE remains an error";
   $result = call grep => { path => "nonexistent-path", pattern => "two" };
   ok $result->{isError} && $result->{content}[0]{text} =~ /grep failed/,
      "find traversal failures remain errors";

}

{
   my $root = "$dir/work/search-fixture";
   mkdir $root or die $!;
   mkdir "$root/cache" or die $!;
   mkdir "$root/.git" or die $!;
   my $guide = "# Lifecycle\n\n## Discovery idle\n\nWorkers stop after discovery-only timeout.\n";
   write_file "$root/guide.md", $guide;
   write_file "$root/notes.txt", "first\nneedle\nthird\n";
   write_file "$root/other.pl", "needle\n";
   write_file "$root/omit.md", "needle\n";
   write_file "$root/cache/hidden.md", "needle\n";
   write_file "$root/.git/hidden.md", "needle\n";
   symlink "notes.txt", "$root/link.md" or die $!;

   my %filters = (path => "search-fixture", include => ["*.md", "*.txt"], exclude => ["cache", "omit.md"]);
   SKIP: {
      skip "GNU find/grep unavailable", 3 unless $tool{grep};
      $result = call grep => { %filters, pattern => "needle", context => 1 };
      is $result->{structuredContent}{stdout},
         "$root/notes.txt-1-first\n$root/notes.txt:2:needle\n$root/notes.txt-3-third\n",
         "grep context, includes, excludes, symlinks and directory pruning";
      $result = call grep => { %filters, pattern => "needle", context => 1, limit => 2 };
      ok $result->{structuredContent}{truncated} && $result->{structuredContent}{stdout} eq "$root/notes.txt-1-first\n$root/notes.txt:2:needle\n",
         "grep limit counts context lines too";
      $result = call grep => { %filters, pattern => "needle", include => ["*.pl"] };
      is $result->{structuredContent}{stdout}, "$root/other.pl:1:needle\n", "include selects alternate file types";
   }

   my $fts5 = eval {
      require DBI;
      require DBD::SQLite;
      my $db = DBI->connect ("dbi:SQLite:dbname=:memory:", "", "", { RaiseError => 1, PrintError => 0 });
      $db->do ("create virtual table probe using fts5(body)");
      $db->selectrow_array ("select bm25(probe) from probe where probe match 'test'");
      1
   };
   is !!$tool{search}, !!($utility{find} && $fts5), "search is optional, depending on worker FTS5";
   SKIP: {
      skip "requires GNU find and worker DBD::SQLite with FTS5/BM25 support", 13 unless $tool{search};
      my $rules_file = "$dir/config/anyevent-mcp/rules/fs-default.ini";
      my $rules = read_file $rules_file;
      write_file $rules_file, "";
      $result = call search => { %filters, query => "discovery idle" };
      is $result->{content}[1]{text}, '[path="search-fixture/guide.md" lines=3-5 heading="Lifecycle > Discovery idle"]',
         "ranked passage with workdir-relative path, line range and heading hierarchy";
      is $result->{content}[2]{text}, "## Discovery idle\n\nWorkers stop after discovery-only timeout.\n",
         "search returns original source text";
      ok $prompts[-1]{tool} eq "search" && $prompts[-1]{action} eq "read"
         && $prompts[-1]{paths}[0] eq $root, "search checks ordinary filesystem read permission";

      write_file "$root/binary.md", "needle\0binary";
      write_file "$root/latin.md", "\xffneedle\n";
      $result = call search => { %filters, query => 'needle OR "NOT" *' };
      is $result->{content}[0]{text}, "[files=2 passages=3 skipped=2]", "search skips invalid UTF-8 and binary input";
      is $result->{content}[1]{text}, '[path="search-fixture/notes.txt" lines=1-3]',
         "search shares filters and treats query syntax as words";
      is scalar @{$result->{content}}, 3, "excluded files and directories do not participate in ranking";

      my $name = "\x{fc}ber.md";
      write_file "$root/" . (AnyEvent::MCP::utf8enc $name), AnyEvent::MCP::utf8enc ("\x{dc}ber eine Erinnerung\n");
      $result = call search => { path => "search-fixture", include => [$name], query => "\x{fc}ber" };
      is $result->{content}[1]{text}, qq{[path="search-fixture/$name" lines=1-1]},
         "Unicode filename and case-insensitive query";
      is $result->{content}[2]{text}, "\x{dc}ber eine Erinnerung\n", "Unicode source preserved";

      write_file "$root/long.txt", ("x" x 2500) . " longmarker\n";
      $result = call search => { path => "search-fixture/long.txt", query => "longmarker" };
      ok $result->{content}[1]{text} eq '[path="search-fixture/long.txt" lines=1-1]'
         && $result->{content}[2]{text} eq ("x" x 100) . " longmarker\n",
         "long line splits into bounded passages with original line number";
      write_file "$root/long.txt", "replacementmarker\n";
      $result = call search => { path => "search-fixture/long.txt", query => "longmarker" };
      is scalar @{$result->{content}}, 1, "search observes file changes without a persistent index";
      $result = call search => { path => "search-fixture", query => "needle", limit => 1 };
      ok $result->{content}[0]{text} =~ / more=1\]$/ && @{$result->{content}} == 3,
         "search reports more matching passages when limited";
      $result = call search => { path => "search-fixture", query => '[]*"' };
      ok $result->{isError} && $result->{content}[0]{text} =~ /query needs words/, "reject punctuation-only search";
      $deny = 1;
      $result = call search => { path => "search-fixture", query => "needle" };
      $deny = 0;
      ok $result->{isError}, "search cannot bypass read denial";
      write_file $rules_file, $rules;
   }
   File::Path::rmtree ($root);
}

my $before = @prompts;
$result = call "path-op" => { path => "new", rename => "renamed", reason => "Move the test file" };
ok !$result->{isError} && !-e "$dir/work/new" && -f "$dir/work/renamed", "rename succeeds with combined authority";
my $prompt_ok = @prompts == $before + 1 && join (",", @{$prompts[-1]{paths}}) eq "$dir/work/new,$dir/work/renamed";
ok $prompt_ok,
   "rename requests one approval displaying both affected paths";
my $reason_ok = $prompts[-1]{reason} eq "Move the test file\nPath: \"$dir/work/new\"\nOperations (in order):\n  rename: \"$dir/work/renamed\"";
ok $reason_ok,
   "rename prompt preserves the supplied reason and shows source, operation and resolved destination";
diag "rename: prompts=" . @prompts . ", expected=" . ($before + 1) . ", last=" . AnyEvent::MCP::encode_json ($prompts[-1])
   unless $prompt_ok && $reason_ok;
write_file "$dir/work/partial", "remove first\n";
$result = call "path-op" => { path => "partial", unlink => Types::Serialiser::true, chmod => "0600" };
ok $result->{isError} && !-e "$dir/work/partial",
   "path-op stops on a later error without rolling back successful unlink";
ok $prompts[-1]{reason} =~ /Operations \(in order\):\n  unlink\n  chmod: "0600"\z/,
   "path-op prompt shows every operation and argument in execution order";
$before = @prompts;
$result = call "path-op" => { path => "a/b", mkpath => "0700" };
ok -d "$dir/work/a/b" && @prompts == $before + 1, "mkpath requests combined authority once";
ok @{$prompts[-1]{paths}} == 1 && $prompts[-1]{paths}[0] eq "$dir/work/a/b",
   "mkpath authorizes the target without server-side ancestor probing";
$result = call "path-op" => { path => "deep/one/two", mkpath => "0755" };
ok !$result->{isError} && -d "$dir/work/deep/one/two"
   && ((stat "$dir/work/deep")[2] & 07777) == 0755
   && ((stat "$dir/work/deep/one/two")[2] & 07777) == 0755,
   "worker creates nested directories with the requested mode";
$result = call "path-op" => { path => "deep/one/two", mkpath => "0700" };
ok !$result->{isError} && ((stat "$dir/work/deep/one/two")[2] & 07777) == 0755,
   "mkpath leaves existing directories unchanged";
$result = call "path-op" => { path => "read/child", mkpath => "0700" };
ok $result->{isError} && !-e "$dir/work/read/child",
   "worker rejects a non-directory ancestor";

$before = @prompts;
$result = call stat => { paths => ["read", "renamed"] };
ok @{$result->{structuredContent}{result}} == 2 && @prompts == $before + 1,
   "multi-path stat requests combined authority once";
$before = @prompts;
$result = call stat => { paths => ["read", "$dir/home/.gitconfig"] };
ok !$result->{isError} && @{$result->{structuredContent}{result}} == 2
   && !(grep $_->{type} ne "file", @{$result->{structuredContent}{result}})
   && @prompts == $before + 1
   && join (",", @{$prompts[-1]{sandbox_grants}}) eq "homedir-read,workdir-read",
   "stat combines read grants for paths in different scopes";
my $before_worker = read_file "$dir/sandbox.log";
$reduce = 1;
$result = call stat => { paths => ["read", "$dir/home/.gitconfig"] };
ok $result->{isError} && read_file ("$dir/sandbox.log") eq $before_worker,
   "stat rejects an approval missing the external path grant";
$reduce = 0;
$deny = 1;
$result = call stat => { paths => ["$dir/home/.gitconfig"] };
ok $result->{isError} && read_file ("$dir/sandbox.log") eq $before_worker,
   "external stat denied before worker execution";
$result = call "path-op" => { path => "../home/denied/child", mkpath => "0700" };
ok $result->{isError} && !-e "$dir/home/denied", "external mkpath denied before creating directories";
$deny = 0;
$reduce = 1;
$result = call "path-op" => { path => "../home/reduced/child", mkpath => "0700" };
ok $result->{isError} && !-e "$dir/home/reduced", "external mkpath rejects insufficient authority";
$reduce = 0;
$before = @prompts;
$result = call "path-op" => { path => "../home/deep/child", mkpath => "0700" };
ok !$result->{isError} && -d "$dir/home/deep/child" && @prompts == $before + 1
   && join (",", @{$prompts[-1]{sandbox_grants}}) eq "homedir-write"
   && !defined $prompts[-1]{dimensions}{workdir}{value},
   "mkpath infers external target authority without selected workdir scope";
$before = @prompts;
$result = call "path-op" => { path => "renamed", rename => "$dir/home/moved" };
ok !$result->{isError} && !-e "$dir/work/renamed" && -f "$dir/home/moved",
   "rename executes across paths when the test sandbox permits it";
ok @prompts == $before + 1
   && join (",", @{$prompts[-1]{sandbox_grants}}) eq "homedir-write,workdir-write",
   "rename requests source and destination sandbox grants once";

$reduce = 1;
write_file "$dir/work/reduced", "keep\n";
$result = call "path-op" => { path => "reduced", rename => "not-created" };
ok $result->{isError} && -f "$dir/work/reduced" && !-e "$dir/work/not-created",
   "reduced mutation grant fails before side effects";
$result = call "file-write" => { path => "reduced", data => MIME::Base64::encode_base64 ("bad", "") };
ok $result->{isError} && read_file ("$dir/work/reduced") eq "keep\n",
   "single-path write rejects insufficient reduction";
$reduce = 0;
$deny = 1;
$result = call "path-op" => { path => "reduced", unlink => Types::Serialiser::true };
ok $result->{isError} && -f "$dir/work/reduced", "denial leaves file intact";
$deny = 0;

SKIP: {
   skip "extended GNU patch tests (PERL_ANYEVENT_MCP_TESTS=1)", 10
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
   skip "GNU patch is unavailable", 10 unless $utility{patch};

   $result = call "file-patch" => { path => "read", diff => "@@ -2 @@\n-two\n+TWO\n" };
   ok $result->{structuredContent}{bytes} == 14 && read_file ("$dir/work/read") eq "one\nTWO\nthree\n",
      "shared diff normalization and standalone worker validation";

   write_file "$dir/work/unicode", "plain\n";
   $result = call "file-patch" => { path => "unicode", diff => "@@ -1 @@\n-plain\n+caf\x{e9}\n" };
   ok !$result->{isError} && read_file ("$dir/work/unicode") eq "caf\xc3\xa9\n",
      "Unicode unified diff is encoded as UTF-8 bytes";
   ok $prompts[-1]{details}{"View patch"} eq "File: $dir/work/unicode\n\n@@ -1 @@\n-plain\n+caf\x{e9}\n",
      "patch details include the target and original Unicode diff";

   write_file "$dir/work/binary", "a\0\xff\n";
   my $binary_diff = "@@ -1 @@\n-a\0\xff\n+b\0\xfe\n";
   $result = call "file-patch" => { path => "binary", diff => MIME::Base64::encode_base64 ($binary_diff, "") };
   ok !$result->{isError} && read_file ("$dir/work/binary") eq "b\0\xfe\n",
      "base64 binary diff patches NULs and non-UTF-8 bytes";
   ok $prompts[-1]{details}{"View patch"} =~ /Raw patch: .* bytes.*-a\\x\{00\}\\x\{FF\}\n\+b\\x\{00\}\\x\{FE\}/s,
      "base64 binary patch details show decoded bytes with explicit escaping";

   write_file "$dir/work/base64-unicode", "plain\n";
   $result = call "file-patch" => { path => "base64-unicode",
      diff => MIME::Base64::encode_base64 ("@@ -1 @@\n-plain\n+caf\xc3\xa9\n", "") };
   ok !$result->{isError} && $prompts[-1]{details}{"View patch"} =~ /\+caf\x{e9}\n/,
      "valid UTF-8 base64 patches have readable Unicode details";

   $result = call "file-patch" => { path => "binary", diff => "not-base64!" };
   ok $result->{isError} && read_file ("$dir/work/binary") eq "b\0\xfe\n",
      "invalid base64 diff rejected without modifying file";

   $result = call "file-patch" => { path => "read", diff => "@@ -20 @@\n-TWO\n+bad\n" };
   ok $result->{structuredContent}{error} =~ /offset/ && read_file ("$dir/work/read") eq "one\nTWO\nthree\n",
      "excessive patch relocation leaves original intact";
   write_file "$dir/work/stale", "one\ntwo\n";
   $result = call "file-patch" => { path => "stale", diff => "@@ -2 @@\n-two\n+TWO\n" };
   ok $result->{structuredContent}{error} =~ /changed/ && read_file ("$dir/work/stale") eq "one\ntwo\nchanged\n",
      "concurrent edit prevents patch replacement";
   ok !glob ("$dir/work/*~~new~~*"), "failed patch temporary files are removed";

}

# output selection is shared by arbitrary exec and fixed VCS operations.
my $output_argv = [$^X, "-e", 'print "one\nkeep two\nkeep three\nlast"; print STDERR "unfiltered\n"; exit 7'];
SKIP: {
   skip "extended GNU grep output tests (PERL_ANYEVENT_MCP_TESTS=1)", 4
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
   skip "GNU grep is unavailable", 4 unless $utility{grep};

   $result = call exec => { argv => $output_argv, reason => "filter output", grep => "^keep", max_lines => 1 };
   ok $result->{structuredContent}{stdout} eq "keep two\n"
      && $result->{structuredContent}{stderr} eq "unfiltered\n", "exec filters stdout only before the line limit";
   ok $result->{structuredContent}{exit} == 7 && $result->{structuredContent}{stdout_truncated}
      && !$result->{structuredContent}{capture_truncated}, "postfilter limits preserve original exit status and capture completeness";
   my $output_subject = $prompts[-1]{dimensions}{subject}{value};
   $result = call exec => { argv => $output_argv, reason => "different output filter", grep => "^absent" };
   ok $result->{structuredContent}{stdout} eq "" && $result->{structuredContent}{exit} == 7,
      "no grep matches is distinct from command success";
   ok $prompts[-1]{dimensions}{subject}{value} eq $output_subject, "output options do not change the executable permission subject";
}

$result = call exec => { argv => [$^X, "-e", 'print "abcdef"; print STDERR "uvwxyz"'],
   reason => "independent byte budgets", max_bytes => 3 };
my $valid = $result->{structuredContent}{stdout} eq "abc" && $result->{structuredContent}{stderr} eq "uvw"
   && $result->{structuredContent}{stdout_truncated} && $result->{structuredContent}{stderr_truncated};
ok $valid,
   "stdout and stderr have independent return budgets";
diag AnyEvent::MCP::encode_json $result unless $valid;
$result = call exec => { argv => [$^X, "-e", 'binmode STDOUT; print "\xc3\xa4\xc3\xa4"'],
   reason => "UTF-8 clipping", max_bytes => 3 };
ok !$result->{isError} && $result->{structuredContent}{stdout} eq "\x{e4}" && $result->{structuredContent}{truncated},
   "byte clipping preserves a complete UTF-8 prefix";
SKIP: {
   skip "extended GNU grep output tests (PERL_ANYEVENT_MCP_TESTS=1)", 2
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
   skip "GNU grep is unavailable", 2 unless $utility{grep};

   $result = call exec => { argv => [$^X, "-e", 'print "x" x 1100000; print STDERR "visible\n"; exit 9'],
      reason => "bounded capture before filtering", grep => "^absent" };
   ok $result->{structuredContent}{stdout} eq "" && $result->{structuredContent}{stderr} eq "visible\n"
      && $result->{structuredContent}{capture_truncated} && $result->{structuredContent}{exit} == 9,
      "capture truncation is explicit even when no captured line matches";
   $result = call exec => { argv => $output_argv, reason => "invalid filter", grep => "(" };
   ok $result->{isError} && $result->{structuredContent}{filter_error}
      && $result->{structuredContent}{exit} == 7, "filter failure retains the original command status";
}

my $before_output = @prompts;
$result = call exec => { argv => $output_argv, reason => "invalid limit", max_bytes => 0 };
ok $result->{isError} && @prompts == $before_output, "invalid output limits fail before permission or execution";

for my $backend (qw(git svn cvs hg)) {
   $result = call "vcs-read" => { operation => "diff", backend => $backend, files => ["-strange"] };
   ok !$result->{isError} && $result->{structuredContent}{exit} == 1
      && $result->{structuredContent}{stdout} eq "header\nkeep: $backend\ntrailer\n", "$backend diff preserves differences status and output";
   ok $prompts[-1]{action} eq "vcs-read" && $prompts[-1]{dimensions}{subject}{value} eq $backend,
      "$backend diff uses a fixed-operation permission instead of arbitrary exec";
   ok join (",", sort @{$prompts[-1]{sandbox_grants}}) eq
      ($backend eq "cvs" ? "ssh-agent,workdir-read" : "workdir-read"),
      "$backend diff requests the appropriate sandbox grants";
   is_deeply $prompts[-1]{sandbox_grant_severities}, {
      (map { $_ => "warning" } qw(homedir-read world-read host-network host-gpu shared-tmp host-process-read)),
      (map { $_ => "danger" } qw(homedir-write world-write ssh-agent host-x11 host-wayland
         user-dbus host-dbus host-proc host-process-debug host-process-environment host-process-memory)),
   }, "$backend prompt describes the mcp-fs security boundary";
   my $mounts = sandbox_args ();
   is mount_for ($mounts, "$dir/home/.gitconfig"), $backend eq "git" ? "--ro-bind-try" : undef,
      "$backend read mounts Git config only for Git";
   is mount_for ($mounts, "$dir/home/.config/git/config"), $backend eq "git" ? "--ro-bind-try" : undef,
      "$backend read mounts XDG default Git config only for Git";
   is mount_for ($mounts, "$dir/home/.hgrc"), $backend eq "hg" ? "--ro-bind-try" : undef,
      "$backend read mounts Mercurial config only for Mercurial";
   ok !mount_for ($mounts, "$dir/home"), "$backend read does not mount entire home";
   my @log = split /\n/, read_file "$dir/vcs.log";
   my $argv = AnyEvent::MCP::decode_json $log[-1];
   my $operand = $backend eq "cvs" ? "-strange" : $backend eq "svn" ? "./-strange@" : "./-strange";
   ok $argv->[-1] eq $operand
      && grep ($_ eq "--", @$argv), "$backend filenames cannot become options";
   $result = call "vcs-read" => { operation => "status", backend => $backend, max_lines => 1 };
   ok !$result->{isError} && $result->{structuredContent}{exit} == 0
      && $result->{structuredContent}{stdout} eq "header\n", "$backend status shares output limits";

   $result = call "vcs-read" => { operation => "log", backend => $backend, files => ["-strange"], max_lines => 2 };
   ok !$result->{isError} && $result->{structuredContent}{exit} == 0
      && $result->{structuredContent}{stdout} eq "header\nkeep: $backend\n"
      && $result->{structuredContent}{stdout_truncated}, "$backend log shares bounded output";
   ok $prompts[-1]{action} eq "vcs-read"
      && $prompts[-1]{dimensions}{subject}{value} eq $backend,
      "$backend log shares backend-scoped read permission";
   ok join (",", sort @{$prompts[-1]{sandbox_grants}}) eq
      (($backend eq "cvs" || $backend eq "svn") ? "ssh-agent,workdir-read" : "workdir-read"),
      "$backend log requests appropriate network/SSH authority";
   @log = split /\n/, read_file "$dir/vcs.log";
   $argv = AnyEvent::MCP::decode_json $log[-1];
   ok $argv->[-1] eq $operand
      && grep ($_ eq "--", @$argv), "$backend log file path remains a literal argument";
   ok (($backend eq "git" && grep ($_ eq "--no-decorate", @$argv))
      || ($backend eq "cvs" && grep ($_ eq "-N", @$argv))
      || ($backend eq "svn" && grep ($_ eq "--no-auth-cache", @$argv))
      || ($backend eq "hg" && grep ($_ eq "log", @$argv))),
      "$backend log uses fixed backend options";
   $result = call "vcs-read" => { operation => "annotate", backend => $backend, files => ["-strange"], max_lines => 1 };
   ok !$result->{isError} && $result->{structuredContent}{exit} == 0
      && $result->{structuredContent}{stdout} eq "header\n", "$backend annotate shares output limits";
   ok $prompts[-1]{action} eq "vcs-read" && $prompts[-1]{dimensions}{subject}{value} eq $backend,
      "$backend annotate shares backend-scoped read permission";
   is_deeply [sort @{$prompts[-1]{sandbox_grants}}],
      [($backend eq "cvs" || $backend eq "svn") ? "ssh-agent" : (), "workdir-read"],
      "$backend annotate requests appropriate sandbox grants";
   $argv = AnyEvent::MCP::decode_json ((split /\n/, read_file "$dir/vcs.log")[-1]);
   my @expected = (
      $backend eq "git" ? qw(blame --no-textconv --)
      : $backend eq "svn" ? qw(blame --)
      : $backend eq "cvs" ? qw(annotate --) : qw(annotate -u -n -d --), $operand,
   );
   is_deeply [@$argv[-@expected .. -1]], \@expected, "$backend annotate uses fixed argv and literal filename";
   my ($rev, $rev2) = $backend eq "cvs" ? ("1.1", "1.2") : ("1", "2");
   for my $case (
      [cat => {}, $backend eq "git" ? [qw(cat-file blob --), "$rev:$operand"]
         : $backend eq "cvs" ? [qw(update -p -r), $rev, "--", $operand] : ["cat", "-r", $rev, "--", $operand]],
      [log => {}, $backend eq "git" ? [qw(log --no-decorate --no-walk), $rev, "--", $operand]
         : $backend eq "cvs" ? ["log", "-N", "-r$rev", "--", $operand] : ["log", "-r", $rev, "--", $operand]],
      [annotate => {}, $backend eq "git" ? [qw(blame --no-textconv), $rev, "--", $operand]
         : [$backend eq "svn" ? "blame" : $backend eq "hg" ? qw(annotate -u -n -d) : "annotate", "-r", $rev, "--", $operand]],
      [diff => {}, $backend eq "git" ? [qw(diff --no-ext-diff --no-textconv --no-color --ignore-submodules), $rev, "--", $operand]
         : [$backend eq "svn" ? qw(diff --internal-diff) : $backend eq "cvs" ? qw(diff -u) : "diff", "-r", $rev, "--", $operand]],
      [diff => { revision2 => $rev2 }, $backend eq "git" ? [qw(diff --no-ext-diff --no-textconv --no-color --ignore-submodules), $rev, $rev2, "--", $operand]
         : $backend eq "svn" ? [qw(diff --internal-diff -r), "$rev:$rev2", "--", $operand]
         : [$backend eq "cvs" ? qw(diff -u) : "diff", "-r", $rev, "-r", $rev2, "--", $operand]],
   ) {
      my ($op, $extra, $expected) = @$case;
      $result = call "vcs-read" => {
         backend => $backend, operation => $op, files => ["-strange"], revision => $rev, %$extra, max_lines => 1,
      };
      ok !$result->{isError} && $result->{structuredContent}{exit} == ($op eq "diff" ? 1 : 0)
         && $result->{structuredContent}{stdout} eq "header\n", "$backend historical $op returns bounded output";
      $argv = AnyEvent::MCP::decode_json ((split /\n/, read_file "$dir/vcs.log")[-1]);
      is_deeply [@$argv[-@$expected .. -1]], $expected, "$backend historical $op uses fixed argv";
      is $prompts[-1]{action}, "vcs-read", "$backend historical $op permission action";
      is_deeply [sort @{$prompts[-1]{sandbox_grants}}],
         [($backend eq "cvs" || $backend eq "svn") ? "ssh-agent" : (), "workdir-read"],
         "$backend historical $op read and network grants";
      like $prompts[-1]{reason}, qr/\nrevision: \Q$rev\E/, "$backend historical $op displays revision";
      like $prompts[-1]{reason}, qr/\nrevision2: \Q$rev2\E/, "$backend diff displays second revision"
         if exists $extra->{revision2};
   }
   SKIP: {
      skip "extended GNU grep VCS test (PERL_ANYEVENT_MCP_TESTS=1)", 1
         unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
      skip "GNU grep is unavailable", 1 unless $utility{grep};

      $result = call "vcs-read" => { operation => "diff", backend => $backend, grep => "^keep" };
      ok !$result->{isError} && $result->{structuredContent}{exit} == 1
         && $result->{structuredContent}{stdout} eq "keep: $backend\n", "$backend diff shares postfiltering";
      my $filter_mounts = sandbox_args ();
      ok !grep (mount_for ($filter_mounts, "$dir/home/$_"), qw(.gitconfig .config/git/config .hgrc)),
         "$backend output filter gets no implicit VCS configuration";
   }

}
File::Path::mkpath ("$dir/work/sub", 0, 0700);
$result = call "vcs-read" => { operation => "status", backend => "cvs", files => ["./sub/file", "./-strange"] };
my $cvs_argv = AnyEvent::MCP::decode_json ((split /\n/, read_file "$dir/vcs.log")[-1]);
ok !$result->{isError} && $result->{structuredContent}{exit} == 0, "CVS status accepts operands in different directories";
is_deeply [@$cvs_argv[-3 .. -1]], ["--", "sub/file", "-strange"], "CVS omits redundant ./ from nested and root operands";

for my $backend (qw(git svn cvs hg)) {
   $result = call "vcs-read" => { operation => "diff", backend => $backend, cwd => "sub", files => ["../-strange"] };
   my @log = split /\n/, read_file "$dir/vcs.log";
   my $argv = AnyEvent::MCP::decode_json $log[-1];
   ok !$result->{isError} && read_file ("$dir/vcs-cwd.log") eq "$dir/work/sub"
      && $argv->[-1] eq ($backend eq "cvs" ? "../-strange" : $backend eq "svn" ? "./../-strange@" : "./../-strange")
      && $prompts[-1]{reason} =~ /\Q$dir\/work\/sub\E/,
      "$backend runs in cwd with relative filenames and displays command directory";
}
my $unicode_cwd = "dir-\x{e4}\x{1f431}";
my $unicode_file = "file-\x{e4}\x{1f431}";
my ($cwd_bytes, $file_bytes) = ($unicode_cwd, "./$unicode_file");
utf8::encode $_ for $cwd_bytes, $file_bytes;
mkdir "$dir/work/$cwd_bytes" or die $!;
$result = call "vcs-read" => { operation => "status", backend => "git", cwd => $unicode_cwd, files => [$unicode_file] };
my @unicode_log = split /\n/, read_file "$dir/vcs.log";
my $unicode_argv = AnyEvent::MCP::decode_json $unicode_log[-1];
ok !$result->{isError} && read_file ("$dir/vcs-cwd.log") eq "$dir/work/$cwd_bytes",
   "VCS wrapper encodes Unicode working directory before chdir";
ok $unicode_argv->[-1] eq $file_bytes,
   "VCS pathspec is passed as UTF-8 bytes alongside binary executable path";

ok $tool{"vcs-read"}{inputSchema}{properties}{cwd}{default} eq "."
   && $tool{"vcs-write"}{inputSchema}{properties}{cwd}{default} eq ".",
   "all VCS tools advertise cwd default";
$result = call "vcs-read" => { operation => "status", backend => "git", cwd => "" };
ok !$result->{isError} && read_file ("$dir/vcs-cwd.log") eq "$dir/work",
   "empty VCS cwd selects workdir";
my $before_vcs = read_file "$dir/vcs.log";
$result = call "vcs-read" => { operation => "status", backend => "git", files => [""] };
ok $result->{isError} && read_file ("$dir/vcs.log") eq $before_vcs,
   "empty VCS filename remains invalid";
$result = call "vcs-read" => { operation => "status", backend => "git", cwd => "../home" };
ok !$result->{isError} && $result->{structuredContent}{exit} == 0
   && read_file ("$dir/vcs-cwd.log") eq "$dir/home"
   && join (",", @{$prompts[-1]{sandbox_grants}}) eq "homedir-read"
   && !defined $prompts[-1]{dimensions}{workdir}{value},
   "VCS cwd outside workdir requests its own read authority";
my $external_mounts = sandbox_args ();
ok mount_for ($external_mounts, "$dir/home") eq "--ro-bind-try"
   && !mount_for ($external_mounts, "$dir/work"), "external VCS cwd does not require mounting selected workdir";
# The mock bwrap makes the symlink target visible even without a home grant.
# A real sandbox controls visibility; the VCS wrapper must not reject it separately.
symlink "$dir/home", "$dir/work/external-cwd" or die $!;
$result = call "vcs-read" => { operation => "status", backend => "git", cwd => "external-cwd" };
ok !$result->{isError} && $result->{structuredContent}{exit} == 0
   && read_file ("$dir/vcs-cwd.log") eq "$dir/home"
   && join (",", @{$prompts[-1]{sandbox_grants}}) eq "workdir-read"
   && !mount_for (sandbox_args (), "$dir/home"),
   "worker follows cwd symlink within sandbox visibility without requesting extra authority";
symlink "sub", "$dir/work/internal-cwd" or die $!;
$result = call "vcs-read" => { operation => "status", backend => "git", cwd => "internal-cwd" };
ok !$result->{isError} && read_file ("$dir/vcs-cwd.log") eq "$dir/work/sub",
   "internal cwd symlink is allowed";
$before_vcs = read_file "$dir/vcs.log";
$result = call "vcs-read" => { operation => "status", backend => "git", cwd => "missing-cwd" };
ok $result->{structuredContent}{exit} != 0 && read_file ("$dir/vcs.log") eq $before_vcs,
   "missing cwd cannot start VCS";
$result = call "vcs-read" => { operation => "diff", backend => "cvs", files => ["../home/.gitconfig"] };
ok !$result->{isError} && $result->{structuredContent}{exit} == 1
   && join (",", @{$prompts[-1]{sandbox_grants}}) eq "homedir-read,ssh-agent,workdir-read"
   && $prompts[-1]{dimensions}{workdir}{value} eq "$dir/work",
   "VCS infers combined cwd, external file and SSH grants";
my $external_argv = AnyEvent::MCP::decode_json ((split /\n/, read_file "$dir/vcs.log")[-1]);
is $external_argv->[-1], "../home/.gitconfig", "external file is passed as a literal relative operand";
$before_vcs = read_file "$dir/vcs.log";
$reduce = 1;
$result = call "vcs-read" => { operation => "status", backend => "git", files => ["../home/.gitconfig"] };
ok $result->{isError} && read_file ("$dir/vcs.log") eq $before_vcs,
   "reduced VCS approval cannot omit external file authority";
$reduce = 0;
$deny = 1;
$result = call "vcs-write" => { operation => "add", backend => "git", cwd => "../home", files => [".gitconfig"] };
ok $result->{isError} && read_file ("$dir/vcs.log") eq $before_vcs,
   "external VCS write denied before starting client";
$deny = 0;
$result = call "vcs-write" => { operation => "add", backend => "git", cwd => "../home", files => [".gitconfig"] };
ok !$result->{isError} && $result->{structuredContent}{exit} == 0
   && join (",", @{$prompts[-1]{sandbox_grants}}) eq "homedir-write"
   && $prompts[-1]{action} eq "vcs-write" && !defined $prompts[-1]{dimensions}{workdir}{value}
   && mount_for (sandbox_args (), "$dir/home") eq "--bind-try",
   "external VCS write infers write authority and retains its action";
$before_vcs = read_file "$dir/vcs.log";
$reduce = 1;
$result = call "vcs-read" => { operation => "status", backend => "cvs" };
ok $result->{isError} && read_file ("$dir/vcs.log") eq $before_vcs, "reduced approval cannot omit CVS agent/network authority";
$result = call "vcs-read" => { operation => "log", backend => "svn" };
ok $result->{isError} && read_file ("$dir/vcs.log") eq $before_vcs,
   "reduced approval cannot omit SVN log agent/network authority";
$result = call "vcs-read" => { operation => "diff", backend => "svn", revision => "42" };
ok $result->{isError} && read_file ("$dir/vcs.log") eq $before_vcs,
   "reduced approval cannot omit historical SVN diff agent/network authority";
$reduce = 0;

my $message = "-message: \x{e4}\x{1f431}\nsecond line";
my $message_bytes = AnyEvent::MCP::utf8enc $message;
for my $case (
   [git => add      => "write",   0, { files => ["-strange"] }, [qw(add -- ./-strange)]],
   [git => commit   => "write",   0, { files => ["-strange"], message => $message }, ["commit", "-m", $message_bytes, "--", "./-strange"]],
   [git => fetch    => "write",   1, { remote => "origin" }, [qw(fetch -- origin)]],
   [git => pull     => "write",   1, {}, [qw(pull --no-edit --)]],
   [git => checkout => "write",   0, { revision => "main" }, [qw(checkout --no-guess --no-overwrite-ignore main --)]],
   [git => branch   => "write",   0, { branch => "topic", revision => "HEAD" }, [qw(branch -- topic HEAD)]],
   [git => push     => "publish", 1, { remote => "origin", branch => "topic" }, [qw(push -- origin refs/heads/topic:refs/heads/topic)]],
   [svn => add      => "write",   0, { files => ["-strange"] }, [qw(add -- ./-strange@)]],
   [svn => commit   => "publish", 1, { files => ["-strange"], message => $message }, ["commit", "-m", $message_bytes, "--", "./-strange@"]],
   [svn => update   => "write",   1, { revision => "42", files => ["-strange"] }, [qw(update -r 42 -- ./-strange@)]],
   [svn => switch   => "write",   1, { destination => "^/branches/topic" }, [qw(switch -- ^/branches/topic .)]],
   [svn => branch   => "publish", 1, { source => "^/trunk", destination => "^/branches/topic", message => $message },
      ["copy", "-m", $message_bytes, "--", "^/trunk", "^/branches/topic"]],
   [cvs => add      => "write",   1, { files => ["-strange"] }, [qw(add -- -strange)]],
   [cvs => commit   => "publish", 1, { files => ["-strange"], message => $message }, ["commit", "-m", $message_bytes, "--", "-strange"]],
   [cvs => update   => "write",   1, { revision => "topic" }, [qw(update -d -r topic --)]],
   [cvs => branch   => "publish", 1, { branch => "topic", files => ["-strange"] }, [qw(tag -b -- topic -strange)]],
   [hg  => add      => "write",   0, { files => ["-strange"] }, [qw(add -- ./-strange)]],
   [hg  => commit   => "write",   0, { files => ["-strange"], message => $message }, ["commit", "-m", $message_bytes, "--", "./-strange"]],
   [hg  => pull     => "write",   1, { remote => "default" }, [qw(pull -- default)]],
   [hg  => update   => "write",   0, { revision => "topic" }, [qw(update -r topic)]],
   [hg  => branch   => "write",   0, { branch => "topic" }, [qw(branch -- topic)]],
   [hg  => push     => "publish", 1, { remote => "default", branch => "topic" }, [qw(push --new-branch -b topic -- default)]],
   [git => remove   => "write",   0, { files => ["-strange"] }, [qw(rm -- ./-strange)]],
   [svn => remove   => "write",   0, { files => ["-strange"] }, [qw(delete -- ./-strange@)]],
   [cvs => remove   => "write",   1, { files => ["-strange"] }, [qw(remove -- -strange)]],
   [hg  => remove   => "write",   0, { files => ["-strange"] }, [qw(remove -- ./-strange)]],
   [git => tag      => "write",   0, { tag => "release" }, [qw(tag --no-sign -- release)]],
   [git => tag      => "write",   0, { tag => "release", revision => "HEAD~1", message => $message },
      ["tag", "--no-sign", "-m", $message_bytes, "--", "release", "HEAD~1"]],
   [svn => tag      => "publish", 1, { source => "^/trunk", destination => "^/tags/release", revision => "42", message => $message },
      ["copy", "-r", "42", "-m", $message_bytes, "--", "^/trunk", "^/tags/release"]],
   [cvs => tag      => "publish", 1, { tag => "release", revision => "1.2", files => ["-strange"] },
      [qw(tag -r 1.2 -- release -strange)]],
   [hg  => tag      => "write",   0, { tag => "release", revision => "42", message => $message },
      ["tag", "-r", "42", "-m", $message_bytes, "--", "release"]],
) {
   my ($backend, $operation, $action, $network, $args, $expected) = @$case;
   $result = call "vcs-write" => { backend => $backend, operation => $operation, %$args };
   ok !$result->{isError} && $result->{structuredContent}{exit} == 0, "$backend $operation executes";
   my @log = split /\n/, read_file "$dir/vcs.log";
   my $argv = AnyEvent::MCP::decode_json $log[-1];
   is_deeply [@$argv[-@$expected .. -1]], $expected, "$backend $operation uses fixed argv and literal operands";
   is $prompts[-1]{action}, "vcs-$action", "$backend $operation permission action";
   is $prompts[-1]{dimensions}{subject}{value}, $backend, "$backend $operation permission backend";
   is_deeply [sort @{$prompts[-1]{sandbox_grants}}],
      [$network ? "ssh-agent" : (), "workdir-write"], "$backend $operation permission grants";
   my $mounts = sandbox_args ();
   is mount_for ($mounts, "$dir/home/.gitconfig"), $backend eq "git" ? "--ro-bind-try" : undef,
      "$backend $operation Git config mount";
   is mount_for ($mounts, "$dir/home/.config/git/config"), $backend eq "git" ? "--ro-bind-try" : undef,
      "$backend $operation XDG default Git config mount";
   is mount_for ($mounts, "$dir/home/.hgrc"), $backend eq "hg" ? "--ro-bind-try" : undef,
      "$backend $operation Mercurial config mount";
   like $prompts[-1]{reason}, qr/\Q$message\E/, "$backend $operation shows full commit message" if exists $args->{message};
}

$before_vcs = read_file "$dir/vcs.log";
my $before_vcs_prompts = @prompts;
for my $case (
   [read  => git => "commit", { files => ["-strange"], message => "bad" }],
   [read  => git => "annotate", {}],
   [read  => cvs => "annotate", { files => ["first", "second"] }],
   [read  => git => "cat", { files => ["-strange"] }],
   [read  => svn => "cat", { revision => "42", files => ["a", "b"] }],
   [read  => hg  => "cat", { revision => "42" }],
   [read  => git => "cat", { revision => "HEAD:path", files => ["-strange"] }],
   [read  => git => "log", { revision => "--all" }],
   [read  => svn => "diff", { revision2 => "42" }],
   [read  => cvs => "diff", { revision => "1.1", revision2 => "-u" }],
   [read  => hg  => "status", { revision => "42" }],
   [write => cvs => "remove", {}],
   [write => git => "tag", { tag => "-f" }],
   [write => svn => "tag", { tag => "release" }],
   [write => hg  => "annotate", { files => ["-strange"] }],
   [write => git => "status", {}],
   [write => cvs => "push", {}],
   [write => git => "add", {}],
   [write => git => "commit", { message => "missing files" }],
   [write => git => "commit", { files => ["-strange"] }],
   [write => git => "commit", { files => [""], message => "empty filename" }],
   [write => git => "checkout", { revision => "--force" }],
   [write => git => "checkout", { revision => "main", files => ["-strange"] }],
   [write => git => "push", { branch => "topic" }],
   [write => git => "push", { remote => "origin", branch => ":topic" }],
   [write => git => "fetch", { remote => "--all" }],
   [write => svn => "branch", { source => "^/trunk", destination => "outside", message => "bad" }],
   [write => hg  => "branch", { branch => "--force" }],
) {
   my ($group, $backend, $operation, $args) = @$case;
   $result = call "vcs-$group" => { backend => $backend, operation => $operation, %$args };
   ok $result->{isError} && read_file ("$dir/vcs.log") eq $before_vcs && @prompts == $before_vcs_prompts,
      "invalid $group $backend $operation rejected before prompting or execution";
}
$reduce = 1;
$result = call "vcs-write" => { backend => "git", operation => "add", files => ["-strange"] };
ok $result->{isError} && read_file ("$dir/vcs.log") eq $before_vcs, "reduced VCS approval cannot omit write authority";
$reduce = 0;

# Read and write approvals cover their action groups, not publishing.
my $vcs_rules_file = "$dir/config/anyevent-mcp/rules/fs-default.ini";
my $vcs_rules = read_file $vcs_rules_file;
write_file $vcs_rules_file, $vcs_rules
   . "\n[rule]\ndecision=allow\naction=vcs-read\nmatch.subject=git\nsandbox-grants=workdir-read\n"
   . "\n[rule]\ndecision=allow\naction=vcs-write\nmatch.subject=git\nsandbox-grants=workdir-write,ssh-agent\n";
$before_vcs_prompts = @prompts;
for my $case ([read => "status", {}], [read => "diff", {}], [read => "log", {}],
   [read => "annotate", { files => ["-strange"] }],
   [read => "cat", { files => ["-strange"], revision => "HEAD" }],
   [write => "remove", { files => ["-strange"] }],
   [write => "tag", { tag => "release" }],
   [write => "add", { files => ["-strange"] }], [write => "commit", { files => ["-strange"], message => "test" }],
   [write => "fetch", {}]) {
   my ($group, $operation, $args) = @$case;
   $result = call "vcs-$group" => { backend => "git", operation => $operation, %$args };
   ok !$result->{isError} && @prompts == $before_vcs_prompts, "saved vcs-$group rule covers git $operation";
}
$before_vcs = read_file "$dir/vcs.log";
$deny = 1;
$result = call "vcs-write" => { backend => "git", operation => "push" };
ok $result->{isError} && @prompts == $before_vcs_prompts + 1 && $prompts[-1]{action} eq "vcs-publish"
   && read_file ("$dir/vcs.log") eq $before_vcs, "write rule with network access does not authorize publish";
$deny = 0;
write_file $vcs_rules_file, $vcs_rules;

$result = call exec => { argv => [$^X, "-e", 'print "worker\\n"'], reason => "test worker" };
ok $result->{structuredContent}{stdout} eq "worker\n" && !$result->{isError}, "arbitrary exec uses module permissions";
my $exec_mounts = sandbox_args ();
ok !grep (mount_for ($exec_mounts, "$dir/home/$_"), qw(.gitconfig .config/git/config .hgrc)),
   "ordinary exec gets no implicit VCS configuration";
ok !exists $prompts[-1]{details}, "exec without stdin offers no viewer details";
ok $tool{exec}{inputSchema}{properties}{stdin_encoding}{enum}[2] eq "base64", "exec advertises stdin encoding choices";
like $tool{exec}{inputSchema}{properties}{argv}{description}, qr/prefix through --/,
   "exec argv parameter documents reusable prefix-scoped permission rules";
is scalar @{$prompts[-1]{dimensions}{subject}{choices}}, 3,
   "exec without -- retains exact, executable and unrestricted scopes";

my $exec_source = 'print join ",", @ARGV';
my $exec_prefix = [$^X, "-e", $exec_source, "--"];
$save_prefix = 1;
$result = call exec => { argv => [@$exec_prefix, "one"], reason => "test -- scope" };
$save_prefix = 0;
ok !$result->{isError} && $result->{structuredContent}{stdout} eq "one",
   "exec passes -- through unchanged";
my $command_choices = $prompts[-1]{dimensions}{subject}{choices};
is scalar @$command_choices, 4, "exec with -- offers an additional scope";
like $command_choices->[1]{label}, qr/^Through --: .* \(any following arguments\)\z/,
   "prefix scope is shown between exact command and executable";
is $command_choices->[1]{id}, "prefix", "prefix has a semantic choice ID";
my ($match) = read_file ($vcs_rules_file) =~ /^match\.subject\s*=\s*(\^.*)$/m;
write_file $vcs_rules_file, $vcs_rules;
ok defined $match, "engine saves the selected prefix matcher";
my $coder = AnyEvent::MCP::json->canonical;
for my $case (
   [ $exec_prefix, 1, "empty operand suffix" ],
   [ [@$exec_prefix, "two", "-danger", "a,b\n.*"], 1, "arbitrary following argv" ],
   [ [$^X, "-w", "-e", $exec_source, "--", "two"], 0, "changed preceding options" ],
   [ [$^X, "-e", $exec_source . " ", "--", "two"], 0, "changed preceding argument" ],
   [ [$^X, "-e", $exec_source, "--verbose", "two"], 0, "option resembling delimiter" ],
   [ [$^X, "-e", $exec_source, "two"], 0, "missing delimiter" ],
) {
   my ($argv, $expected, $description) = @$case;
   is !!($coder->encode ($argv) =~ /$match/), !!$expected,
      "prefix scope: $description";
}
$result = call exec => { argv => [$^X, "-e", 'print "--"', "file"], reason => "literal --" };
is scalar @{$prompts[-1]{dimensions}{subject}{choices}}, 3,
   "embedded -- inside an argument does not offer a prefix scope";

my $short_stdin = "print qq(hello from stdin\n);\n";
$result = call exec => { argv => [$^X, "-"], stdin => $short_stdin,
   reason => "inspect stdin test" };
ok !$result->{isError} && $result->{structuredContent}{stdout} eq "hello from stdin\n"
   && $prompts[-1]{details}{"View stdin"} eq $short_stdin,
   "real exec passes original source to display-only details and runs it unchanged";
my $large_stdin = "x" x 65537;
$result = call exec => { argv => [$^X, "-e", 'local $/; my $s = <STDIN>; print length $s'],
   stdin => $large_stdin, reason => "inspect long input" };
ok !$result->{isError} && $result->{structuredContent}{stdout} eq "65537"
   && $prompts[-1]{details}{"View stdin"} eq $large_stdin,
   "long exec input reaches both the worker and display-only details intact";

my $hex_stdin = [$^X, "-e", 'binmode STDIN; local $/; print unpack "H*", <STDIN>'];
$result = call exec => { argv => $hex_stdin, stdin => "\x{e9}", reason => "UTF-8 input" };
ok !$result->{isError} && $result->{structuredContent}{stdout} eq "c3a9",
   "exec stdin defaults to UTF-8 bytes";
$result = call exec => { argv => $hex_stdin, stdin => "\x{e9}\x{ff}\0",
   stdin_encoding => "latin1", reason => "Latin-1 input" };
ok !$result->{isError} && $result->{structuredContent}{stdout} eq "e9ff00"
   && $prompts[-1]{details}{"View stdin"} =~ /latin1 stdin: 3 bytes.*\\x\{E9\}\\x\{FF\}\\x\{00\}/s,
   "Latin-1 converts Unicode code points losslessly and displays escaped bytes";
my $binary = pack "C*", 0, 255, 10, 92, 65;
$result = call exec => { argv => $hex_stdin, stdin => MIME::Base64::encode_base64 ($binary, ""),
   stdin_encoding => "base64", reason => "binary input" };
ok !$result->{isError} && $result->{structuredContent}{stdout} eq "00ff0a5c41"
   && $prompts[-1]{details}{"View stdin"} =~ /base64 stdin: 5 bytes.*\\x\{00\}\\x\{FF\}\\x\{0A\}\\x\{5C\}A/s,
   "Base64 decodes exact bytes; preview escapes control bytes and backslash";

my $prompts_before = @prompts;
my $sandbox_before = read_file "$dir/sandbox.log";
for my $invalid (
   { stdin_encoding => "latin1", stdin => "\x{100}" },
   { stdin_encoding => "base64", stdin => "!!!" },
   { stdin_encoding => "base64", stdin => "YQ==\n" },
   { stdin_encoding => "something", stdin => "abc" },
) {
   $result = call exec => { argv => $hex_stdin, %$invalid, reason => "reject bad stdin" };
   ok $result->{isError} && @prompts == $prompts_before
      && read_file ("$dir/sandbox.log") eq $sandbox_before,
      "invalid stdin encoding/data rejected before permission and worker";
}

my $preview_input = "\x00" x 4100;
$result = call exec => { argv => [$^X, "-e", 'binmode STDIN; local $/; print length <STDIN>'],
   stdin => MIME::Base64::encode_base64 ($preview_input, ""), stdin_encoding => "base64",
   reason => "bounded preview" };
ok !$result->{isError} && $result->{structuredContent}{stdout} eq "4100"
   && $prompts[-1]{details}{"View stdin"} =~ /4100 bytes.*limited to 4096 bytes/s
   && length ($prompts[-1]{details}{"View stdin"}) < 25000,
   "binary stdin preview is bounded without truncating worker input";

my $max_stdin = MIME::Base64::encode_base64 ("x" x (4 * 1024 * 1024), "");
$result = call exec => { argv => [$^X, "-e", 'binmode STDIN; local $/; print length <STDIN>'],
   stdin => $max_stdin, stdin_encoding => "base64", reason => "exact 4 MiB stdin" };
ok !$result->{isError} && $result->{structuredContent}{stdout} eq (4 * 1024 * 1024),
   "maximum decoded stdin fits through the increased MCP message limit";

my $too_large_stdin = MIME::Base64::encode_base64 ("x" x (4 * 1024 * 1024 + 1), "");
$prompts_before = @prompts;
$result = call exec => { argv => $hex_stdin, stdin => $too_large_stdin,
   stdin_encoding => "base64", reason => "reject decoded oversize" };
ok $result->{isError} && @prompts == $prompts_before
   && $result->{content}[0]{text} =~ /stdin exceeds 4 MiB/,
   "stdin size limit applies to decoded bytes before permission";

$result = call exec => { argv => [$^X, "-e", 'print "diff\n"; warn "message\n"; exit 1'], reason => "nonzero is data" };
$valid = !$result->{isError} && $result->{structuredContent}{exit} == 1
   && $result->{structuredContent}{stdout} eq "diff\n"
   && $result->{structuredContent}{stderr} eq "message\n";
ok $valid,
   "nonzero command exit returns ordinary structured data";
diag AnyEvent::MCP::encode_json $result unless $valid;
$result = call exec => {
   argv => [$^X, "-e", q{
      defined (my $pid = fork) or die $!;
      exit 7 if $pid;
      select undef, undef, undef, 0.1;
      print "late stdout\n";
      print STDERR "late stderr\n";
   }],
   reason => "test output after child exit",
};
$valid = !$result->{isError} && $result->{structuredContent}{exit} == 7
   && $result->{structuredContent}{stdout} eq "late stdout\n"
   && $result->{structuredContent}{stderr} eq "late stderr\n";
ok $valid,
   "completion waits for both output streams after the child exits";
diag AnyEvent::MCP::encode_json $result unless $valid;

$result = call exec => {
   argv => [$^X, "-e", q{
      close STDIN;
      close STDOUT;
      close STDERR;
      select undef, undef, undef, 0.1;
      exit 9;
   }],
   reason => "test child exit after output closes",
};
$valid = !$result->{isError} && $result->{structuredContent}{exit} == 9
   && $result->{structuredContent}{stdout} eq ""
   && $result->{structuredContent}{stderr} eq "";
ok $valid,
   "completion waits for child status after both output streams close";
diag AnyEvent::MCP::encode_json $result unless $valid;

$result = call exec => { argv => [$^X, "-e", 'kill TERM => $$'], reason => "signal is data" };
ok !$result->{isError} && $result->{structuredContent}{signal} == 15,
   "signal termination returns an ordinary process result";
SKIP: {
   skip "extended command timeout test (PERL_ANYEVENT_MCP_TESTS=1)", 1
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;

   $result = call exec => {
      argv => [$^X, "-e", '$| = 1; print "before timeout\n"; print STDERR "before timeout\n"; sleep 30'],
      timeout => 1, reason => "test timeout abandons output",
   };
   ok !$result->{isError} && $result->{structuredContent}{timed_out}
      && $result->{structuredContent}{truncated}
      && $result->{structuredContent}{exit} == 0
      && $result->{structuredContent}{signal} == 9
      && $result->{structuredContent}{stdout} eq "before timeout\n"
      && $result->{structuredContent}{stderr} eq "before timeout\n",
      "timeout returns captured output as truncated with the real child status";

}

my $sandbox = read_file "$dir/sandbox.log";
ok $sandbox =~ /--unshare-net/ && $sandbox =~ /--ro-bind/ && $sandbox =~ /--disable-userns/
   && $sandbox !~ /\/run\/anyevent-mcp\.pm/,
   "sandbox retains isolation flags without mounting application source";
my $before_network = @prompts;
$result = call exec => { argv => [$^X, "-e", "print 123"], reason => "host network grant",
   sandbox_grants => [qw(workdir-read host-network)] };
my $host_net_argv = sandbox_args ();
ok !$result->{isError} && @prompts == $before_network + 1
   && (grep $_ eq "host-network", @{$prompts[-1]{sandbox_grants}})
   && !(grep $_ eq "--unshare-net", @$host_net_argv),
   "host-network explicitly selects the host network namespace";
ok $sandbox =~ /"--setenv","PERL_BADLANG","0"/,
   "sandbox suppresses Perl warnings if the requested UTF-8 locale is unavailable";
ok $sandbox =~ /"--file","3","\/etc\/passwd"/, "sandbox supplies passwd via inherited descriptor";
ok read_file ("$dir/passwd.log") =~ /\Asandbox:x:\d+:\d+:Sandbox:\Q$dir\/home\E:\/bin\/sh\n\z/,
   "synthetic passwd exposes user identity and configured HOME only";

$result = call exec => { argv => [$^X, "-e", "print 300"], timeout => 300, reason => "test normal timeout limit" };
ok !$result->{isError} && !grep ($_ eq "long-running", @{$prompts[-1]{sandbox_grants}}),
   "normal timeout limit needs no long-running authority";
$sandbox = read_file "$dir/sandbox.log";
$deny = 1;
$result = call exec => { argv => [$^X, "-e", "print 301"], timeout => 301, reason => "test denied long timeout" };
ok $result->{isError} && read_file ("$dir/sandbox.log") eq $sandbox,
   "denied long timeout never starts a worker";
ok join (",", sort @{$prompts[-1]{sandbox_grants}}) eq "long-running,workdir-read",
   "long timeout automatically requests authority alongside sandbox sandbox_grants";
$deny = 0;
$result = call exec => {
   argv => [$^X, "-e", "print 21600"], sandbox_grants => [], timeout => 21600, reason => "test six-hour limit",
};
ok !$result->{isError} && $result->{structuredContent}{stdout} eq "21600"
   && join (",", @{$prompts[-1]{sandbox_grants}}) eq "long-running",
   "six-hour timeout is accepted with long-running authority and a minimal sandbox";
$sandbox = read_file "$dir/sandbox.log";
$reduce = 1;
$result = call exec => { argv => [$^X, "-e", "print 301"], timeout => 301, reason => "test reduced long timeout" };
ok $result->{isError} && $result->{content}[0]{text} =~ /reduced below long-running/
   && read_file ("$dir/sandbox.log") eq $sandbox,
   "approval without long-running authority never starts a worker";
$reduce = 0;
my $prompt_count = @prompts;
$result = call exec => { argv => [$^X, "-e", "print 21601"], timeout => 21601, reason => "test excessive timeout" };
ok $result->{isError} && @prompts == $prompt_count && read_file ("$dir/sandbox.log") eq $sandbox,
   "timeout above six hours is rejected before asking or starting a worker";
my $cancel_cv = AnyEvent->condvar;
my $running = $client->call (exec => {
   argv => [$^X, "-e", 'open my $fh, ">", $ARGV[0] or die $!; print $fh $$; close $fh; sleep 30', "$dir/work/pid"],
   timeout => 21600, reason => "test cancellation with long-running authority",
}, sub { $cancel_cv->send ([@_]) });
my $ready = AnyEvent->condvar;
my $deadline = AnyEvent->timer (after => 30, cb => sub { die "Worker startup timeout\n" });
my $poll = AnyEvent->timer (after => 0, interval => 0.01, cb => sub {
   $ready->send if -s "$dir/work/pid";
});
$ready->recv;
undef $poll;
undef $deadline;
my $pid = read_file "$dir/work/pid";
$client->cancel ($running);
my $cancel = $cancel_cv->recv;
ok !$cancel->[0] && $cancel->[1]{cancelled}, "cancelled tool completes locally once";
$ready = AnyEvent->condvar;
$deadline = AnyEvent->timer (after => 30, cb => sub { die "Worker cancellation timeout\n" });
$poll = AnyEvent->timer (after => 0, interval => 0.01, cb => sub {
   $ready->send unless kill 0 => $pid;
});
$ready->recv;
undef $poll;
undef $deadline;
ok !(kill 0 => $pid), "cancellation terminates and reaps the worker";
$result = call workdirs => {};
ok workdirs_info ($result)->{workdirs}{1} eq "$dir/work", "server survives worker cancellation";

SKIP: {
   skip "extended GNU sed permission test (PERL_ANYEVENT_MCP_TESTS=1)", 1
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
   skip "GNU sed is unavailable", 1 unless $utility{sed};

   $before = @prompts;
   $result = call "read-lines" => { path => "reduced", ranges => ["1"] };
   ok !$result->{isError} && @{$result->{content}} == 2
      && $result->{content}[0]{text} eq "[range=1]"
      && $result->{content}[1]{text} eq "keep\n"
      && @prompts == $before,
      "workdir-bound read rule applies to other files in the same workdir";

}

$client->close;

# Exercise response framing independently of the real Perl worker's writes.
write_file "$dir/work/framing", "one\ntwo\nthree\n";
for my $case (
   ["fragmented", undef],
   ["oversized", qr/sandbox perl stdout/],
   ["status", qr/invalid perl response status/],
   ["empty", qr/missing perl response status/],
   ["extra", qr/unexpected sandbox perl output/],
) {
   my ($mode, $error) = @$case;
   write_file "$dir/response-mode", "$mode\n";
   $client = AnyEvent::MCP::Client::JSONL->new (command => \@command, env => \%env);
   $result = call "file-read" => { path => "framing" };
   ok $error
      ? $result->{isError} && $result->{content}[0]{text} =~ $error
      : !$result->{isError}
         && MIME::Base64::decode_base64 ($result->{structuredContent}{data}) eq "one\ntwo\nthree\n",
      "$mode Perl response";
   $result = call "file-read" => { path => "framing" };
   ok !$result->{isError}
      && MIME::Base64::decode_base64 ($result->{structuredContent}{data}) eq "one\ntwo\nthree\n",
      "worker remains usable or is replaced after $mode response";
   $client->close;
}

# All-workdirs grants remain flat, but mount only the selected workdir when
# possible. Workdir identity is the original CLI argument, not the realpath.
File::Path::mkpath ("$dir/other", 0, 0700);
write_file "$dir/other/data", "other\n";
my $other_identity = "$dir/other/../other";
my @multi_prompts;
$client = AnyEvent::MCP::Client::JSONL->new (
   command => [@command, $other_identity], env => \%env,
   client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => sub {
      my ($client, $req) = @_;
      my $request = $req->{input_result_meta}{"de.schmorp.anyevent-mcp/permission"}{permission};
      push @multi_prompts, $request;
      $req->reply ({
         action => "accept", content => {
            decision => "allow-once",
            sandbox_grants => $request->{sandbox_grants},
         },
      });
   },
);
sub last_workdir_mounts {
   my @line = split /\n/, read_file "$dir/sandbox.log";
   my $argv = AnyEvent::MCP::decode_json $line[-1];
   my %mount;
   for my $i (0 .. $#$argv - 2) {
      next unless $argv->[$i] =~ /\A--(?:bind|ro-bind)\z/;
      next unless $argv->[$i+1] eq $argv->[$i+2];
      my $path = $argv->[$i+1];
      $mount{$path} = $argv->[$i] if $path eq "$dir/work" || $path eq "$dir/other";
   }
   \%mount
}
$result = call workdirs => {};
my $workdir_ok = workdirs_info ($result)->{workdirs}{2} eq $other_identity;
ok $workdir_ok,
   "workdir table retains the verbatim CLI identity rather than resolved path";
diag AnyEvent::MCP::encode_json $result unless $workdir_ok;
$result = call "file-read" => { path => "data", workdir => 2 };
my $mount = last_workdir_mounts ();
ok MIME::Base64::decode_base64 ($result->{structuredContent}{data}) eq "other\n"
   && @multi_prompts == 1 && $multi_prompts[-1]{dimensions}{workdir}{value} eq $other_identity
   && $mount->{"$dir/other"} eq "--ro-bind" && !exists $mount->{"$dir/work"},
   "workdir A read rule does not authorize B; B alone is mounted read-only";
ok $multi_prompts[-1]{sandbox_grant_descriptions}{"workdir-read"}
      eq "Read files in selected workdir \"$other_identity\"",
   "workdir-read description shows verbatim configured workdir B";
$result = call "file-read" => { path => "data", workdir => $other_identity };
ok !$result->{isError} && MIME::Base64::decode_base64 ($result->{structuredContent}{data}) eq "other\n",
   "verbatim configured workdir path selects B";
$result = call "file-read" => { path => "data", workdir => "$dir/other" };
ok !$result->{isError} && MIME::Base64::decode_base64 ($result->{structuredContent}{data}) eq "other\n",
   "resolved workdir path selects B";
$result = call "file-read" => { path => "data", workdir => "2" };
ok !$result->{isError} && MIME::Base64::decode_base64 ($result->{structuredContent}{data}) eq "other\n",
   "numeric string workdir ID still selects B";
my $selector_prompts = @multi_prompts;
$result = call "file-read" => { path => "data", workdir => "$dir/removed" };
ok $result->{isError} && @multi_prompts == $selector_prompts
   && $result->{content}[0]{text} =~ /Unknown configured workdir/,
   "stale workdir path fails before permission rather than silently retargeting";
$result = call exec => { argv => [$^X, "-e", "print 1"], workdir => 1, reason => "read A" };
$mount = last_workdir_mounts ();
ok !$result->{isError} && $mount->{"$dir/work"} eq "--ro-bind" && !exists $mount->{"$dir/other"}
   && $multi_prompts[-1]{dimensions}{workdir}{value} eq "$dir/work",
   "selected workdir A exec mounts only A and requests A-specific permission";
$result = call exec => { argv => [$^X, "-e", "print 2"], workdir => 2, reason => "read B" };
$mount = last_workdir_mounts ();
ok !$result->{isError} && $mount->{"$dir/other"} eq "--ro-bind" && !exists $mount->{"$dir/work"}
   && $multi_prompts[-1]{dimensions}{workdir}{value} eq $other_identity,
   "selected workdir B exec mounts only B and requests B-specific permission";
$result = call exec => { argv => [$^X, "-e", "print 3"], workdir => 2,
   sandbox_grants => ["all-workdirs-read"], reason => "read all" };
$mount = last_workdir_mounts ();
ok !$result->{isError} && $mount->{"$dir/other"} eq "--ro-bind"
   && $mount->{"$dir/work"} eq "--ro-bind", "all-workdirs-read mounts both read-only";
ok !defined $multi_prompts[-1]{dimensions}{workdir}{value}, "all-workdirs-read permission has no selected-workdir identity";
$result = call exec => { argv => [$^X, "-e", "print 4"], workdir => 2,
   sandbox_grants => ["all-workdirs-read", "workdir-write"], reason => "read all write B" };
$mount = last_workdir_mounts ();
ok !$result->{isError} && $mount->{"$dir/work"} eq "--ro-bind"
   && $mount->{"$dir/other"} eq "--bind"
   && $multi_prompts[-1]{dimensions}{workdir}{value} eq $other_identity,
   "all-read plus selected-write mounts A read-only and B writable";
ok $multi_prompts[-1]{sandbox_grant_descriptions}{"workdir-write"}
      eq "Change files in selected workdir \"$other_identity\"",
   "mixed-mode workdir-write label identifies only the selected writable workdir";
$result = call exec => { argv => [$^X, "-e", "print 5"], workdir => 2,
   sandbox_grants => ["all-workdirs-write"], reason => "write all" };
$mount = last_workdir_mounts ();
ok !$result->{isError} && $mount->{"$dir/work"} eq "--bind"
   && $mount->{"$dir/other"} eq "--bind"
   && !defined $multi_prompts[-1]{dimensions}{workdir}{value}, "all-workdirs-write mounts both writable without workdir identity";
$before = @multi_prompts;
$result = call stat => { workdir => 1, paths => ["read", "$dir/other/data"] };
$mount = last_workdir_mounts ();
ok !$result->{isError} && @multi_prompts == $before + 1
   && !(grep $_->{type} ne "file", @{$result->{structuredContent}{result}})
   && join (",", @{$multi_prompts[-1]{sandbox_grants}}) eq "all-workdirs-read,workdir-read"
   && !defined $multi_prompts[-1]{dimensions}{workdir}{value}
   && $mount->{"$dir/work"} eq "--ro-bind" && $mount->{"$dir/other"} eq "--ro-bind",
   "cross-workdir stat authorizes and mounts both workdirs read-only";
$before = @multi_prompts;
$result = call "path-op" => { workdir => 1, path => "../other/nested/child", mkpath => "0700" };
$mount = last_workdir_mounts ();
ok !$result->{isError} && -d "$dir/other/nested/child" && @multi_prompts == $before + 1
   && join (",", @{$multi_prompts[-1]{sandbox_grants}}) eq "all-workdirs-write"
   && !defined $multi_prompts[-1]{dimensions}{workdir}{value}
   && $mount->{"$dir/work"} eq "--bind" && $mount->{"$dir/other"} eq "--bind",
   "cross-workdir mkpath infers all-workdirs-write";
$result = call "vcs-read" => { workdir => 1, operation => "status", backend => "git", cwd => "../other" };
$mount = last_workdir_mounts ();
ok !$result->{isError} && $result->{structuredContent}{exit} == 0
   && read_file ("$dir/vcs-cwd.log") eq "$dir/other"
   && join (",", @{$multi_prompts[-1]{sandbox_grants}}) eq "all-workdirs-read"
   && !defined $multi_prompts[-1]{dimensions}{workdir}{value}
   && $multi_prompts[-1]{dimensions}{subject}{value} eq "git"
   && $mount->{"$dir/work"} eq "--ro-bind" && $mount->{"$dir/other"} eq "--ro-bind",
   "external VCS cwd infers all-workdirs-read without changing backend scope";
$result = call "vcs-write" => { workdir => 1, operation => "commit", backend => "svn",
   files => ["$dir/other/data"], message => "cross-workdir commit" };
$mount = last_workdir_mounts ();
ok !$result->{isError} && $result->{structuredContent}{exit} == 0
   && join (",", @{$multi_prompts[-1]{sandbox_grants}}) eq "all-workdirs-write,ssh-agent,workdir-write"
   && !defined $multi_prompts[-1]{dimensions}{workdir}{value}
   && $multi_prompts[-1]{action} eq "vcs-publish"
   && $mount->{"$dir/work"} eq "--bind" && $mount->{"$dir/other"} eq "--bind",
   "VCS file operands infer combined workdir and SSH grants without changing publication action";
write_file "$dir/work/cross-source", "cross\n";
$before = @multi_prompts;
$result = call "path-op" => { workdir => 1, path => "cross-source", rename => "$dir/other/moved" };
ok !$result->{isError} && !-e "$dir/work/cross-source" && -f "$dir/other/moved",
   "cross-workdir rename reaches the worker rather than being rejected lexically";
ok @multi_prompts == $before + 1 && !defined $multi_prompts[-1]{dimensions}{workdir}{value}
   && join (",", @{$multi_prompts[-1]{sandbox_grants}}) eq "all-workdirs-write,workdir-write",
   "cross-workdir rename requests all-workdirs-write without a selected identity";
$client->close;

my (@dynamic_prompts, $dynamic_deny, $dynamic_reduce);
$client = AnyEvent::MCP::Client::JSONL->new (
   command => \@command, env => \%env,
   client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => sub {
      my ($client, $req) = @_;
      my $request = $req->{input_result_meta}{"de.schmorp.anyevent-mcp/permission"}{permission};
      push @dynamic_prompts, $request;
      $req->reply ($dynamic_deny ? { action => "decline" } : { action => "accept", content => {
         decision => "allow-once", sandbox_grants => $dynamic_reduce ? ["workdir-write"] : $request->{sandbox_grants},
      } });
   },
);
$dynamic_deny = 1;
$result = call "workdir-add" => { path => "$dir/work/." };
ok $result->{isError} && $result->{content}[0]{text} =~ /already configured/ && !@dynamic_prompts,
   "duplicate permanent workdir rejected without administrative approval";
$result = call "workdir-add" => { path => "$dir/other" };
ok $result->{isError}, "denied administrative approval prevents adding";
$dynamic_deny = 0;
$dynamic_reduce = 1;
$result = call "workdir-add" => { path => "$dir/other" };
ok $result->{isError}, "reduced administrative grants prevent adding";
$dynamic_reduce = 0;
$result = call "workdir-add" => { path => "$dir/other" };
my $dynamic_id = $result->{structuredContent}{id};
ok !$result->{isError} && $dynamic_id < 0 && $dynamic_id >= -99999 && @dynamic_prompts == 3
   && $dynamic_prompts[-1]{action} eq "admin"
   && $dynamic_prompts[-1]{critical}
   && $dynamic_prompts[-1]{dimensions}{subject}{value} eq "$dir/other"
   && join (",", @{$dynamic_prompts[-1]{sandbox_grants}}) eq "world-write", "adding workdir requires critical path-scoped admin approval";
$result = call "workdir-add" => { path => "$dir/other/." };
ok $result->{isError} && $result->{content}[0]{text} =~ /already configured/ && @dynamic_prompts == 3,
   "duplicate temporary workdir rejected without administrative approval";
$result = call "file-read" => { workdir => $dynamic_id, path => "data" };
ok !$result->{isError} && @dynamic_prompts == 4
   && $dynamic_prompts[-1]{dimensions}{workdir}{value} eq "$dir/other", "temporary workdir uses normal path-specific approval";
$result = call exec => { workdir => 1, argv => [$^X, "-e", "print 1"], sandbox_grants => ["all-workdirs-read"], reason => "read all including temporary" };
ok !$result->{isError} && last_workdir_mounts ()->{"$dir/other"} eq "--ro-bind", "all-workdirs includes added directory";
call "workdir-remove" => { workdir => $dynamic_id };
$result = call exec => { workdir => 1, argv => [$^X, "-e", "print 1"], sandbox_grants => ["all-workdirs-read"], reason => "read all after removal" };
ok !$result->{isError} && !exists last_workdir_mounts ()->{"$dir/other"}, "all-workdirs excludes removed directory";
$client->close;

# Saved approvals belong to logical paths, not temporary workdir IDs.
{
   my @dynamic_command = (@command[0 .. $#command - 1], "--name", "dynamic-rules");
   my ($approve, $prompts) = (1, 0);
   my $start = sub {
      $client = AnyEvent::MCP::Client::JSONL->new (
         command => [@dynamic_command, @_], env => \%env,
         client_capabilities => { elicitation => { form => {} },
            extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
         on_request => sub {
            my ($client, $req) = @_;
            ++$prompts;
            my $request = $req->{input_result_meta}{"de.schmorp.anyevent-mcp/permission"}{permission};
            $req->reply ($approve ? { action => "accept", content => {
               decision => "allow-always", sandbox_grants => $request->{sandbox_grants},
               map { ("dim_$_", "exact") } keys %{$request->{dimensions}},
            } } : { action => "decline" });
         },
      );
   };
   $start->("$dir/work");
   my $result = call "workdir-add" => { path => "$dir/other" };
   my $id = $result->{structuredContent}{id};
   ok !$result->{isError} && $id < 0 && $prompts == 1, "save exact administrative approval for temporary path";
   $result = call "file-read" => { workdir => $id, path => "data" };
   ok !$result->{isError} && $prompts == 2, "save exact read approval for temporary workdir";
   my $file = "$dir/config/anyevent-mcp/rules/fs-dynamic-rules.ini";
   my $rules = read_file $file;
   like $rules, qr{^match\.subject\s*=\s*\Q$dir/other\E$}m, "administrative rule matches logical pathname";
   like $rules, qr{^match\.workdir\s*=\s*\Q$dir/other\E$}m, "read rule matches logical pathname";

   $approve = 0;
   $result = call "workdir-remove" => { workdir => $id };
   ok !$result->{isError}, "remove approved temporary workdir";
   is read_file ($file), $rules, "removal preserves saved rules unchanged";
   $result = call "file-read" => { workdir => $id, path => "data" };
   ok $result->{isError} && $result->{content}[0]{text} =~ /Unknown workdir ID/,
      "saved rules do not keep a removed workdir ID usable";

   $result = call "workdir-add" => { path => "$dir/other" };
   $id = $result->{structuredContent}{id};
   ok !$result->{isError} && $id < 0, "saved admin approval permits re-adding the same path";
   $result = call "file-read" => { workdir => $id, path => "data" };
   ok !$result->{isError} && $prompts == 2, "saved read approval applies after re-adding the path";
   $result = call "file-read" => { workdir => 1, path => "read" };
   ok $result->{isError} && $prompts == 3, "saved read approval does not extend to another workdir";

   $client->close;
   $client->wait_stopped;
   $start->("$dir/work");
   $result = call workdirs => {};
   unlike $result->{content}[0]{text}, qr/^-\d+\t/m, "temporary registration disappears on restart";
   $result = call "workdir-add" => { path => "$dir/other" };
   $id = $result->{structuredContent}{id};
   ok !$result->{isError} && $id < 0, "saved admin approval survives restart";
   $result = call "file-read" => { workdir => $id, path => "data" };
   ok !$result->{isError} && $prompts == 3, "saved read approval survives restart";
   is read_file ($file), $rules, "restart and re-add preserve saved rules unchanged";

   $client->close;
   $client->wait_stopped;
   $start->("$dir/other");
   $result = call "file-read" => { path => "data" };
   ok !$result->{isError} && $prompts == 3, "temporary workdir approval also applies to same configured path";
   $client->close;
   $client->wait_stopped;
}


$client = AnyEvent::MCP::Client::JSONL->new (
   command => [@command[0 .. $#command - 1], $other_identity, "$dir/work"], env => \%env,
);
$result = call workdirs => {};
ok workdirs_info ($result)->{workdirs}{1} eq "$dir/work"
   && workdirs_info ($result)->{workdirs}{2} eq $other_identity,
   "IDs survive restart with reversed argument order";
$result = call "file-read" => { path => "read", workdir => 1 };
ok !$result->{isError} && MIME::Base64::decode_base64 ($result->{structuredContent}{data}) eq read_file ("$dir/work/read"),
   "persistent numeric ID selects the same path after reordering";
$client->close;

$client = AnyEvent::MCP::Client::JSONL->new (
   command => [@command[0 .. $#command - 1], $other_identity], env => \%env,
);
$result = call workdirs => {};
ok !exists workdirs_info ($result)->{workdirs}{1}
   && workdirs_info ($result)->{workdirs}{2} eq $other_identity,
   "single configured workdir retains its shared ID";
$result = call "file-read" => { path => "read", workdir => 1 };
ok $result->{isError} && $result->{content}[0]{text} =~ /Unknown workdir ID/,
   "registry entry outside configured workdirs grants no selector access";
$client->close;

# shorten only this test server's registry lifetime to exercise its actual timer.
my $timer_server = q{
   use AnyEvent::MCP::Workdirs ();
   my $new = \&AnyEvent::MCP::Workdirs::new;
   *AnyEvent::MCP::Workdirs::new = sub {
      my ($class, %kv) = @_;
      $new->($class, %kv, expiry => 1)
   };
   $0 = "bin/mcp-fs";
   do "./bin/mcp-fs";
   die $@ if $@;
};
$client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "-e", $timer_server, "--", @command[3 .. $#command]], env => \%env,
);
$result = call workdirs => {};
my $registry_file = "$dir/config/anyevent-mcp/fs-workdir-ids.json";
my $registry = AnyEvent::MCP::decode_json read_file $registry_file;
my $registered = time;
$registry->{1}[1] = 1;

{
   my $lock = AnyEvent::MCP::file_lock $registry_file;
   AnyEvent::MCP::file_replace $registry_file, AnyEvent::MCP::encode_json ($registry);
}

wait_for (sub {
   my ($done) = @_;
   my $timer; $timer = AE::timer 1, 0, sub {
      undef $timer;
      $done->();
   };
});
$registry = AnyEvent::MCP::decode_json read_file $registry_file;
ok $registry->{1}[1] >= $registered,
   "running server timer refreshes its workdir without tool use";
$client->close;

splice @command, 4, 2; # Legacy calls use the default local helper.
$client = AnyEvent::MCP::Client::JSONL->new (
   command => \@command, env => \%env, versions => ["2025-11-25"],
);
$result = call "file-write" => { path => "legacy", data => MIME::Base64::encode_base64 ("legacy", "") };
ok $result->{structuredContent}{bytes} == 6 && -f "$dir/work/legacy", "legacy client uses external asking helper";
$client->close;

# Unsandboxed tools must request the authority they actually have, not a
# misleading workdir-only grant. Reduced grants prevent worker startup.
my (@direct_requests, $full_grant);
my $direct_answer = sub {
   my ($client, $req) = @_;
   my $request = $req->{input_result_meta}{"de.schmorp.anyevent-mcp/permission"}{permission};
   push @direct_requests, $request;
   $req->reply ({
      action => "accept", content => {
         decision => "allow-once",
         sandbox_grants => $full_grant ? $request->{sandbox_grants} : ["workdir-write"],
      },
   });
};
my @captured_server = (
   $^X, "-Ilib", "-e",
   'open STDERR, ">>", shift @ARGV or die $!; do shift @ARGV; die $@ if $@;',
   "$dir/unsandboxed.stderr", "$root/bin/mcp-fs", "--name", "default", "--quiet",
);
$client = AnyEvent::MCP::Client::JSONL->new (
   command => [@captured_server, "--stdio", "--ask", "mcp",
      "--sandbox=none", "--bwrap", "$dir/nonexistent-bwrap", "$dir/work"],
   env => \%env, client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => $direct_answer,
);
$result = call "file-write" => { path => "direct-test", data => MIME::Base64::encode_base64 ("ok", "") };
ok $result->{isError} && !-e "$dir/work/direct-test",
   "unsandboxed file-write rejects insufficient sandbox grants";
my %requested = map { $_ => 1 } @{$direct_requests[-1]{sandbox_grants}};
ok $requested{"world-write"} && $requested{"host-network"} && $requested{"shared-tmp"}
   && $requested{"host-proc"} && $direct_requests[-1]{sandbox_implementation} =~ /UNSANDBOXED/,
   "unsandboxed permission prompt shows full host authority and implementation";
$full_grant = 1;
$result = call "file-write" => { path => "direct-test", data => MIME::Base64::encode_base64 ("ok", "") };
ok !$result->{isError} && read_file ("$dir/work/direct-test") eq "ok",
   "unsandboxed write executes only after approval of full authority";
$full_grant = 0;
my $direct_argv = [$^X, "-e", q{
   open my $fh, ">", "direct-exec-ran" or die $!;
   print {$fh} "ran";
   print "direct";
}];
$result = call exec => { argv => $direct_argv, sandbox_grants => [], reason => "direct test" };
ok $result->{isError} && !-e "$dir/work/direct-exec-ran",
   "explicitly minimal exec grants cannot narrow unsandboxed execution or start the command";
$full_grant = 1;
$result = call exec => { argv => $direct_argv, sandbox_grants => [], reason => "direct test" };
ok !$result->{isError} && $result->{structuredContent}{stdout} eq "direct" && -f "$dir/work/direct-exec-ran",
   "unsandboxed exec runs after full approval even with a narrow client request";
{
   my $path = "$dir/work/one argument";
   open my $fh, ">", $path or die "$path: $!";
   print {$fh} "#!/bin/sh\nprintf literal\n";
   close $fh or die "$path: $!";
   chmod 0700, $path or die "$path: $!";
   $result = call exec => { argv => ["./one argument"], reason => "literal executable name" };
   is $result->{structuredContent}{stdout}, "literal", "single argv element is executed literally";
}
$client->close;

# Persist exactly this command with the full authority direct execution receives.
my @saved_command = (
   $^X, "-Ilib", "-e",
   'open STDERR, ">>", shift @ARGV or die $!; do shift @ARGV; die $@ if $@;',
   "$dir/saved.stderr", "$root/bin/mcp-fs", "--name", "saved-max",
   "--stdio", "--ask", "mcp", "--sandbox=none", "$dir/work",
);
my $saved_argv = [$^X, "-e", 'open my $fh, ">", $ARGV[0] or die $!; print {$fh} "saved"; print "saved"', "$dir/work/saved-max"];
my @save_stages;
$client = AnyEvent::MCP::Client::JSONL->new (
   command => \@saved_command, env => \%env,
   client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => sub {
      my ($client, $req) = @_;
      my $request = $req->{input_result_meta}{"de.schmorp.anyevent-mcp/permission"}{permission};
      push @save_stages, "complete";
      $req->reply ({
         action => "accept", content => {
            decision => "allow-always",
            sandbox_grants => $request->{sandbox_grants},
            dim_subject => $request->{dimensions}{subject}{choices}[0]{id},
            dim_host => $request->{dimensions}{host}{choices}[0]{id},
         },
      });
   },
);
$result = call exec => { argv => $saved_argv, sandbox_grants => [], reason => "save maximal direct grant" };
ok !$result->{isError} && $result->{structuredContent}{stdout} eq "saved"
   && read_file ("$dir/work/saved-max") eq "saved", "maximal direct grant executes the approved command";
is_deeply \@save_stages, ["complete"], "persistent direct approval uses one complete form";
$client->close;
my $saved_rule = read_file "$dir/config/anyevent-mcp/rules/fs-saved-max.ini";
for my $grant (qw(world-write host-network shared-tmp host-proc)) {
   like $saved_rule, qr/^sandbox-grants\s*=.*\b\Q$grant\E\b/m, "saved direct grant retains $grant";
}
unlink "$dir/work/saved-max" or die $!;
$client = AnyEvent::MCP::Client::JSONL->new (
   command => \@saved_command, env => \%env,
   client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => sub { die "Saved maximal grant unexpectedly prompted\n" },
);
$result = call exec => { argv => $saved_argv, sandbox_grants => [], reason => "reuse maximal direct grant" };
ok !$result->{isError} && $result->{structuredContent}{stdout} eq "saved"
   && read_file ("$dir/work/saved-max") eq "saved", "restarted server reuses the saved maximal direct grant without prompting";
$client->close;

# An existing bubblewrap executable that fails must never cause direct fallback.
write_file "$dir/failing-bwrap", "#!$^X\n" . q{
if (@ARGV == 1 && $ARGV[0] eq "--help") { print "  --disable-userns\n"; exit }
open my $fh, ">>", "$ENV{PERL_ANYEVENT_MCP_TEST_FS_DIR}/bwrap-failures" or die $!;
print {$fh} "attempt\n";
close $fh or die $!;
print STDERR "deliberate bubblewrap failure\n";
exit 42;
};
chmod 0700, "$dir/failing-bwrap" or die $!;
for my $mode (qw(bwrap auto)) {
   $client = AnyEvent::MCP::Client::JSONL->new (
      command => [$^X, "-e",
         'open STDERR, ">", shift @ARGV or die $!; exec {$ARGV[0]} @ARGV; die $!;',
         "$dir/failing-startup-$mode", $^X, "-Ilib", "bin/mcp-fs", "--stdio", "--ask", "mcp",
         "--sandbox=$mode", "--bwrap", "$dir/failing-bwrap", "$dir/work"],
      env => \%env, client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
      on_request => $direct_answer,
   );
   my ($listed) = wait_for (sub { $client->tools ($_[0]) });
   ok !$listed && !-e "$dir/work/fallback-exec-$mode",
      "$mode fails startup when sandbox Perl cannot run, without direct fallback";
   my $stderr = read_file "$dir/failing-startup-$mode";
   like $stderr, qr/\Adeliberate bubblewrap failure\nPerl 'perl' cannot run in the worker environment\n\z/,
      "$mode captures and checks the expected startup diagnostics without printing them";
   $client->close;
}

$client = AnyEvent::MCP::Client::JSONL->new (
   command => [@captured_server, "--stdio", "--ask", "mcp",
      "--sandbox=auto", "--bwrap", "$dir/nonexistent-bwrap", "$dir/work"],
   env => \%env, client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => $direct_answer,
);
$result = call "file-write" => { path => "auto-test", data => MIME::Base64::encode_base64 ("auto", "") };
ok !$result->{isError} && read_file ("$dir/work/auto-test") eq "auto"
   && $direct_requests[-1]{sandbox_implementation} =~ /UNSANDBOXED/,
   "auto mode without bubblewrap requests full authority and runs directly";
$client->close;
my $unsandboxed_stderr = read_file "$dir/unsandboxed.stderr";
unlike $unsandboxed_stderr, qr/SANDBOX NONE|bubblewrap unavailable/,
   "explicit none and default-filtered auto modes produce no sandbox warning";

my @warn_server = @captured_server;
$warn_server[4] = "$dir/auto-warning.stderr";
$client = AnyEvent::MCP::Client::JSONL->new (
   command => [@warn_server, "--stdio", "--ask", "mcp",
      "--sandbox=auto", "--bwrap", "$dir/nonexistent-bwrap", "$dir/work"],
   env => { %env, PERL_ANYEVENT_LOG => "filter=warn log=warn" },
   client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => $direct_answer,
);
$result = call workdirs => {};
$client->close;
like read_file ("$dir/auto-warning.stderr"), qr/warn .*bubblewrap unavailable, running without sandbox/,
   "auto fallback emits a warning when logging warnings is enabled";

my $old_sandbox_log = read_file "$dir/sandbox.log";
$client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-fs", "--stdio", "--ask", "mcp",
      "--sandbox=auto", "--bwrap", "$dir/bwrap", "$dir/work"],
   env => \%env, client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => $direct_answer,
);
$result = call "file-read" => { path => "auto-test" };
ok !$result->{isError} && MIME::Base64::decode_base64 ($result->{structuredContent}{data}) eq "auto"
   && length (read_file "$dir/sandbox.log") > length $old_sandbox_log,
   "auto mode selects bubblewrap when present";
my $request_count = @direct_requests;
$result = call "file-write" => { path => "auto-write-test", data => MIME::Base64::encode_base64 ("ok", "") };
ok !$result->{isError} && @direct_requests == $request_count + 1
   && $direct_requests[-1]{sandbox_implementation} eq "bubblewrap"
   && !(grep $_ eq "world-write", @{$direct_requests[-1]{sandbox_grants}}),
   "auto mode with bubblewrap requests only sandboxed authority";
$client->close;

# The server instance name selects rules independently of the routing alias.
File::Path::mkpath ("$dir/config/anyevent-mcp/rules", 0, 0700);
write_file "$dir/config/anyevent-mcp/rules/fs-alias.ini", "[rule]\ndecision=deny\naction=^\nmatch.workdir=$dir/work\n";
chmod 0600, "$dir/config/anyevent-mcp/rules/fs-alias.ini" or die $!;
$client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-fs", "--name", "alias", "--bwrap", "$dir/bwrap", "$dir/work"],
   env => { %env, PERL_ANYEVENT_MCP_MULTIBROKER_ALIAS => "alias", PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "stdio" },
);
$result = call "file-write" => { path => "alias-denied", data => "" };
ok $result->{isError} && !-e "$dir/work/alias-denied", "named service instance selects the ordered deny policy";
$client->close;

SKIP: {
   skip "extended GNU patch metadata test (PERL_ANYEVENT_MCP_TESTS=1)", 1
      unless ($ENV{PERL_ANYEVENT_MCP_TESTS} || 0) >= 1;
   skip "GNU patch is unavailable", 1 unless $utility{patch};

   # Metadata protection remains independent of permission approval.
   link "$dir/work/read", "$dir/work/linked" or die $!;
   $client = AnyEvent::MCP::Client::JSONL->new (
      command => \@command, env => \%env, versions => ["2025-11-25"],
   );
   $result = call "file-patch" => { path => "read", diff => "@@ -2 @@\n-TWO\n+two\n" };
   ok $result->{structuredContent}{error} =~ /multiply-linked/, "patch refuses multiply-linked files";
   $client->close;

}

# Discover the URL independently of normal HTTP startup.
my $probe = IO::Socket::INET->new (
   LocalAddr => "127.0.0.1", LocalPort => 0, Proto => "tcp", Listen => 1,
) or die "allocate filesystem test port: $!\n";
my $port = $probe->sockport;
close $probe;
my $bind = "127.0.0.1:$port";
my ($url, $url_error);
{
   local %ENV = (%ENV, %env, PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "");
   my $cv = AnyEvent::Util::run_cmd (
      [$^X, "-Ilib", "bin/mcp-fs", "--name", "default", "--bind", $bind, "--print-url"],
      ">" => \$url, "2>" => \$url_error,
   );
   $cv->recv == 0 or die "mcp-fs --print-url: $url_error\n";
}
chomp $url;
my ($http_pid, $stderr, $stdout);
END { kill TERM => $http_pid if $http_pid }
my $server_cv;
{
   local %ENV = (%ENV, %env, PERL_ANYEVENT_MCP_MULTIBROKER_PROTOCOL => "");
   $server_cv = AnyEvent::Util::run_cmd (
      [$^X, "-Ilib", "bin/mcp-fs", "--name", "default", "--bind", $bind,
         "--bwrap", "$dir/bwrap", "$dir/work"],
      "<" => "/dev/null", ">" => \$stdout, "2>" => \$stderr, '$$' => \$http_pid, close_all => 1,
   );
}
my $ready;
for (1 .. 1500) {
   $ready = IO::Socket::INET->new (PeerAddr => "127.0.0.1", PeerPort => $port, Proto => "tcp", Timeout => 1);
   last if $ready;
   Time::HiRes::sleep (0.02);
}
$ready or die "filesystem listener did not start: $!\n";
close $ready;
my $web = AnyEvent::MCP::Client::HTTP->new (url => $url);
($success, $result) = wait_for (sub { $web->call (workdirs => {}, $_[0]) });
ok $success && workdirs_info ($result)->{workdirs}{1} eq "$dir/work", "explicitly discovered HTTP URL is usable";
$web->close;
kill TERM => $http_pid;
$server_cv->recv;
undef $http_pid;
ok !$stdout, "filesystem HTTP startup keeps stdout empty";
ok $stderr =~ /Permission rules: \Q$dir\E\/config\/anyevent-mcp\/rules\/fs-default\.ini/,
   "HTTP startup identifies the live permission rule file";

# Program mounts are merged with named-instance overrides; no implicit /opt.
File::Path::mkpath (["$dir/shared", "$dir/only", "$dir/suppressed", "$dir/optional"], 0, 0700);
write_file "$dir/config/anyevent-mcp/global.ini", <<EOF;
[program mcp-fs]
prepend-path = $dir/bin
mount.aa = ro:$dir/suppressed
mount.bb = rw:$dir/shared
mount-try.missing = ro:$dir/optional-later
mount-try.present = rw:$dir/optional
mount-try.suppressed = ro:$dir/suppressed
env.aa = MCP_TEST_SUPPRESSED=program
env.bb = MCP_TEST_EXPLICIT=a value=with equals
env.cc = MCP_TEST_INHERIT
env.dd = SSH_AUTH_SOCK=/forbidden
executable.perl = $^X
[instance mounttest]
prepend-path =
mount.aa =
mount-try.suppressed =
env.aa =
env.bb = MCP_TEST_EXPLICIT=instance value=with equals
mount.cc = ro:$dir/only
EOF
chmod 0600, "$dir/config/anyevent-mcp/global.ini" or die $!;
$full_grant = 1;
$client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-fs", "--name", "mounttest", "--stdio",
      "--ask", "mcp", "--bwrap", "$dir/bwrap", "$dir/work"],
   env => \%env, client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => $direct_answer,
);
sub sandbox_args {
   my @lines = split /\n/, read_file "$dir/sandbox.log";
   AnyEvent::MCP::decode_json $lines[-1]
}
sub mount_for {
   my ($argv, $path) = @_;
   my @mount;
   for my $i (0 .. $#$argv - 2) {
      push @mount, $argv->[$i]
         if $argv->[$i] =~ /\A--(?:ro-bind|bind)(?:-try)?\z/
            && $argv->[$i+1] eq $path && $argv->[$i+2] eq $path;
   }
   $mount[-1]
}
sub private_tmp {
   my ($argv, $path) = @_;
   $path //= "/tmp";
   for my $i (0 .. $#$argv - 1) {
      return $i >= 2 && $argv->[$i-2] eq "--perms" && $argv->[$i-1] eq "1777"
         if $argv->[$i] eq "--tmpfs" && $argv->[$i+1] eq $path;
   }
   0
}
$result = call workdirs => {};
ok join (",", map $_->[0], @{workdirs_info ($result)->{mounts}})
      eq "mount-try.missing,mount-try.present,mount.bb,mount.cc"
   && $result->{content}[0]{text} !~ /\t"\/opt"\n/,
   "instance suppresses inherited required/optional mounts; /opt is not configured";
$result = call exec => { argv => [$^X, "-e", "print 1"], reason => "mount read" };
my $argv = sandbox_args ();
ok !$result->{isError} && mount_for ($argv, "$dir/shared") eq "--bind"
   && mount_for ($argv, "$dir/only") eq "--ro-bind"
   && !mount_for ($argv, "$dir/suppressed") && private_tmp ($argv) && private_tmp ($argv, "/var/tmp"),
   "ordinary grants get writable and read-only mounts with mode-1777 private tmp";
ok !-e "$dir/optional-later" && mount_for ($argv, "$dir/optional-later") eq "--ro-bind-try"
   && mount_for ($argv, "$dir/optional") eq "--bind-try",
   "missing and existing optional mounts are passed directly to bubblewrap";
File::Path::mkpath ("$dir/optional-later", 0, 0700);
$result = call exec => { argv => [$^X, "-e", "print 1"], reason => "mount appears" };
$argv = sandbox_args ();
ok !$result->{isError} && mount_for ($argv, "$dir/optional-later") eq "--ro-bind-try",
   "optional mount is evaluated per sandbox call, not captured at startup";
ok scalar (grep $_ eq "--file", @$argv),
   "ordinary grants supply synthetic passwd";
$result = call exec => { argv => [$^X, "-e", "print 0"], reason => "no filesystem grants",
   sandbox_grants => [] };
$argv = sandbox_args ();
ok !$result->{isError} && private_tmp ($argv) && private_tmp ($argv, "/var/tmp"),
   "even no filesystem grants gives writable private temporary directories";
$result = call exec => { argv => [$^X, "-e", "print 2"], reason => "read host",
   sandbox_grants => ["world-read"] };
$argv = sandbox_args ();
ok !$result->{isError} && mount_for ($argv, "/") eq "--ro-bind-try"
   && mount_for ($argv, "$dir/shared") eq "--bind"
   && mount_for ($argv, "$dir/optional") eq "--bind-try"
   && !mount_for ($argv, "$dir/only") && private_tmp ($argv) && private_tmp ($argv, "/var/tmp"),
   "world-read retains writable exception and private mode-1777 tmp";
ok !(grep $_ eq "--file", @$argv),
   "world-read leaves host passwd visible";
$result = call exec => { argv => [$^X, "-e", "print 3"], reason => "write host",
   sandbox_grants => ["world-write"] };
$argv = sandbox_args ();
ok !$result->{isError} && mount_for ($argv, "/") eq "--bind-try"
   && !mount_for ($argv, "$dir/shared") && !mount_for ($argv, "$dir/only")
   && !mount_for ($argv, "$dir/optional")
   && !private_tmp ($argv), "world-write ignores configured mounts and private tmp";
ok !(grep $_ eq "--file", @$argv),
   "world-write leaves host passwd visible";
$result = call exec => { argv => [$^X, "-e", "print 4"], reason => "read host with shared temp",
   sandbox_grants => ["world-read", "shared-tmp"] };
$argv = sandbox_args ();
ok !$result->{isError} && mount_for ($argv, "/") eq "--ro-bind-try"
   && mount_for ($argv, "/tmp") eq "--bind-try" && mount_for ($argv, "/var/tmp") eq "--bind-try"
   && !private_tmp ($argv), "world-read plus shared-tmp exposes writable host temporary directories";
$result = call exec => { argv => [$^X, "-e", "print 4"], reason => "shared temp",
   sandbox_grants => ["workdir-read", "shared-tmp"] };
$argv = sandbox_args ();
ok !$result->{isError} && mount_for ($argv, "/tmp") eq "--bind-try"
   && mount_for ($argv, "/var/tmp") eq "--bind-try" && !private_tmp ($argv),
   "shared-tmp retains independent authority";

# Probe selected host-root and /etc workdirs using the real sandbox argument
# builder. The mock bwrap logs mounts; its command only prints to /dev/null.
sub direct_sandbox {
   my ($path, $grant, $stderr) = @_;
   my $pid = fork;
   defined $pid or die "direct sandbox fork: $!";
   unless ($pid) {
      %ENV = (%ENV, %env);
      chdir $path or die "chdir $path: $!";
      open STDOUT, ">", "/dev/null" or die $!;
      if (defined $stderr) {
         open STDERR, ">", $stderr or die $!;
      }
      exec {$^X} $^X, "-I$root/lib", "$root/bin/mcp-fs",
         "--exec-cmd", $grant, "--bwrap", "$dir/bwrap", "--", $^X, "-e", "print 1";
      die "exec mcp-fs: $!";
   }
   waitpid $pid, 0;
   $? == 0 or die "mcp-fs --exec-cmd=$grant in $path failed (status $?)\n"
      . (defined $stderr ? read_file ($stderr) : "");
   sandbox_args ()
}
{
   local $ENV{MCP_TEST_OLD_BWRAP} = 1;
   my $argv = direct_sandbox "$dir/work", "workdir-read", "$dir/old-bwrap.stderr";
   ok +(grep $_ eq "--unshare-user", @$argv)
      && !(grep $_ eq "--disable-userns", @$argv),
      "old bubblewrap still unshares the user namespace";
   is read_file ("$dir/old-bwrap.stderr"), "bubblewrap does not support --disable-userns; nested user namespaces are not disabled\n",
      "old bubblewrap reports missing nested namespace protection";
}

my $etc_mounts = direct_sandbox "/etc", "workdir-read";
my ($passwd_index) = grep $etc_mounts->[$_] eq "--file", 0 .. $#$etc_mounts;
my ($etc_index) = grep $etc_mounts->[$_] eq "--ro-bind"
   && ($etc_mounts->[$_+1] // "") eq "/etc", 0 .. $#$etc_mounts - 2;
ok defined $passwd_index && defined $etc_index && $passwd_index < $etc_index,
   "synthetic passwd is created before a selected read-only /etc bind";
ok mount_for ($etc_mounts, "/etc") eq "--ro-bind",
   "read-only /etc workdir is mounted with its host passwd intact";

my $root_mounts = direct_sandbox "/", "workdir-read";
ok mount_for ($root_mounts, "/") eq "--ro-bind-try",
   "root workdir-read has effective world-read mount authority";
for my $path (qw(/tmp /var/tmp)) {
   my $destination = Cwd::abs_path $path || $path;
   ok private_tmp ($root_mounts, $destination),
      "root read's private $path is overlaid at its real destination";
}
my $root_write_mounts = direct_sandbox "/", "workdir-write";
ok mount_for ($root_write_mounts, "/") eq "--bind-try",
   "root workdir-write has effective world-write mount authority";
ok !(grep $_ eq "--remount-ro", @$root_write_mounts),
   "writable root is not subsequently remounted read-only";
ok !private_tmp ($root_write_mounts),
   "writable root exposes its real temporary directories";

sub sandbox_env {
   my ($argv) = @_;

   my %env;
   for my $i (0 .. $#$argv - 2) {
      $env{$argv->[$i+1]} = $argv->[$i+2] if $argv->[$i] eq "--setenv";
   }
   \%env
}
my $child_env = sandbox_env $argv;
ok !exists $child_env->{DISPLAY} && !exists $child_env->{DBUS_SESSION_BUS_ADDRESS}
   && !exists $child_env->{DBUS_SYSTEM_BUS_ADDRESS} && !exists $child_env->{WAYLAND_DISPLAY},
   "ordinary sandbox grants do not inherit host IPC addresses";

my $atspi = "$dir/run/user/at-spi";
$result = call exec => {
   argv => [$^X, "-e", "print 1"], reason => "missing accessibility runtime directory",
   sandbox_grants => ["user-dbus"],
};
$argv = sandbox_args ();
ok !$result->{isError} && !-e $atspi && mount_for ($argv, $atspi) eq "--ro-bind-try",
   "missing runtime directory is not an error and is not created";
File::Path::mkpath "$dir/run/user";

my %ipc_socket = (
   "host-x11"  => "/tmp/.X11-unix/X91",
   "user-dbus" => "$dir/run/user/bus one",
   "host-dbus" => "$dir/run/system-bus",
);
for my $grant (sort keys %ipc_socket) {
   $result = call exec => {
      argv => [$^X, "-e", "print 1"], reason => "test isolated $grant",
      sandbox_grants => [$grant],
   };
   $argv = sandbox_args ();
   $child_env = sandbox_env $argv;
   ok !$result->{isError} && mount_for ($argv, $ipc_socket{$grant}) eq "--ro-bind-try"
      && (grep $_ eq "--unshare-net", @$argv),
      "$grant exposes its own socket without host networking";
   ok !grep ($_ ne $grant && mount_for ($argv, $ipc_socket{$_}), keys %ipc_socket),
      "$grant does not mount the other IPC sockets";
   ok !exists $child_env->{WAYLAND_DISPLAY}
      && !(grep $_ eq "/run/anyevent-mcp/wayland", @$argv), "$grant does not expose Wayland";
   if ($grant eq "user-dbus") {
      ok -d $atspi && ((stat $atspi)[2] & 0777) == 0700
         && mount_for ($argv, $atspi) eq "--ro-bind-try"
         && !mount_for ($argv, "$dir/run/user"),
         "user-dbus creates a private AT-SPI directory and mounts only that directory";
   } else {
      ok !-e $atspi && !mount_for ($argv, $atspi),
         "$grant neither creates nor mounts the AT-SPI directory";
   }
   if ($grant eq "host-x11") {
      ok $child_env->{DISPLAY} eq ":91.2"
         && $child_env->{XAUTHORITY} eq "/run/anyevent-mcp/Xauthority"
         && index (join ("\0", @$argv),
            "--ro-bind-try\0$dir/home/.Xauthority\0/run/anyevent-mcp/Xauthority") >= 0,
         "X11 grant mounts the cookie at a private path without altering HOME";
   } else {
      my $name = $grant eq "user-dbus" ? "DBUS_SESSION_BUS_ADDRESS" : "DBUS_SYSTEM_BUS_ADDRESS";
      my $address = $grant eq "user-dbus"
         ? "unix:path=$dir/run/user/bus%20one,guid=deadbeef" : "unix:path=$ipc_socket{$grant}";
      ok $child_env->{$name} eq $address,
         "$grant preserves its pathname-based bus address";
   }
}
$result = call exec => {
   argv => [$^X, "-e", "print 1"], reason => "Wayland only",
   sandbox_grants => ["host-wayland"],
};
$argv = sandbox_args ();
$child_env = sandbox_env $argv;
ok !$result->{isError} && index (join ("\0", @$argv),
   "--ro-bind-try\0$dir/run/user/wayland-test\0/run/anyevent-mcp/wayland") >= 0
   && $child_env->{WAYLAND_DISPLAY} eq "/run/anyevent-mcp/wayland",
   "Wayland grant binds selected compositor socket at private absolute display path";
ok (grep $_ eq "--unshare-net", @$argv) && !mount_for ($argv, "$dir/run/user"),
   "Wayland needs neither host networking nor the host runtime directory";
ok !exists $child_env->{DISPLAY} && !exists $child_env->{XDG_RUNTIME_DIR}
   && !exists $child_env->{WAYLAND_SOCKET} && !exists $child_env->{DBUS_SESSION_BUS_ADDRESS}
   && !exists $child_env->{DBUS_SYSTEM_BUS_ADDRESS}
   && !(grep mount_for ($argv, $_), values %ipc_socket),
   "Wayland grant does not expose other IPC interfaces";
ok !mount_for ($argv, $atspi), "Wayland does not mount the existing AT-SPI directory";
$result = call exec => {
   argv => [$^X, "-e", "print 1"], reason => "Xauthority with world-read",
   sandbox_grants => [qw(world-read host-x11)],
};
$argv = sandbox_args ();
ok !$result->{isError} && index (join ("\0", @$argv),
   "--ro-bind-try\0$dir/home/.Xauthority\0/run/anyevent-mcp/Xauthority") >= 0,
   "world-read also exposes the cookie at the private path";
$result = call exec => {
   argv => [$^X, "-e", "print 1"], reason => "world-write IPC",
   sandbox_grants => ["world-write"],
};
$argv = sandbox_args ();
$child_env = sandbox_env $argv;
ok !$result->{isError}
   && mount_for ($argv, $ipc_socket{"user-dbus"}) eq "--ro-bind-try"
   && mount_for ($argv, $atspi) eq "--ro-bind-try"
   && mount_for ($argv, $ipc_socket{"host-dbus"}) eq "--ro-bind-try"
   && $child_env->{DISPLAY} eq ":91.2"
   && $child_env->{WAYLAND_DISPLAY} eq "/run/anyevent-mcp/wayland"
   && index (join ("\0", @$argv),
      "--ro-bind-try\0$dir/run/user/wayland-test\0/run/anyevent-mcp/wayland") >= 0
   && (grep $_ eq "--unshare-net", @$argv),
   "world-write implies all IPC capabilities but not host networking, even with missing sockets";
ok !mount_for ($argv, $ipc_socket{"host-x11"}) && !private_tmp ($argv),
   "world-write already exposes X11 through its shared host temporary directory";

ok $child_env->{PATH} eq "/usr/bin:/usr/sbin:/bin:/sbin:/usr/local/bin:/usr/local/sbin",
   "empty instance prepend-path overrides program setting and restores the base PATH";
ok $child_env->{MCP_TEST_EXPLICIT} eq "instance value=with equals",
   "instance environment overrides preserve literal spaces and equals signs";
ok $child_env->{MCP_TEST_INHERIT} eq "inherited value", "bare environment names inherit server values";
ok !exists $child_env->{MCP_TEST_SUPPRESSED}, "empty instance environment entry suppresses program default";
ok !exists $child_env->{SSH_AUTH_SOCK}, "configured environment cannot expose agent without grant";
$result = call exec => { argv => [$^X, "-e", "print 5"], reason => "agent access",
   sandbox_grants => ["workdir-read", "ssh-agent"] };
$argv = sandbox_args ();
my $agent_mount;
for my $i (0 .. $#$argv - 2) {
   $agent_mount = $argv->[$i] if $argv->[$i+1] eq "$dir/agent"
      && $argv->[$i+2] eq "/run/anyevent-mcp/ssh-agent";
}
ok !$result->{isError} && $agent_mount eq "--ro-bind", "agent grant binds only the selected socket at private path";
$child_env = sandbox_env $argv;
ok $child_env->{SSH_AUTH_SOCK} eq "/run/anyevent-mcp/ssh-agent",
   "agent grant sets sandbox socket path despite configured override";
ok !(grep $_ eq "--unshare-net", @$argv) && !mount_for ($argv, "$dir/home"),
   "agent grant implies host-network without mounting home";
ok mount_for ($argv, "$dir/home/.ssh/known_hosts") eq "--ro-bind-try",
   "agent grant exposes known_hosts read-only";
$client->close;

for my $case (
   [undef, "$dir/run/user", "$dir/run/user/wayland-0"],
   ["$dir/absolute-wayland", undef, "$dir/absolute-wayland"],
   ["wayland-test", undef, undef],
   ["wayland-test", "relative-runtime", undef],
   ["", "$dir/run/user", undef],
) {
   my ($display, $runtime, $socket) = @$case;
   # Client::JSONL merges env overrides with %ENV; start without host settings.
   local %ENV = %ENV;
   delete @ENV{qw(WAYLAND_DISPLAY XDG_RUNTIME_DIR)};

   my %wayland_env = %env;
   defined $display ? ($wayland_env{WAYLAND_DISPLAY} = $display) : delete $wayland_env{WAYLAND_DISPLAY};
   defined $runtime ? ($wayland_env{XDG_RUNTIME_DIR} = $runtime) : delete $wayland_env{XDG_RUNTIME_DIR};
   $client = AnyEvent::MCP::Client::JSONL->new (
      command => \@command, env => \%wayland_env,
      client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } }, on_request => $direct_answer,
   );
   $result = call exec => { argv => [$^X, "-e", "print 1"], reason => "Wayland path resolution",
      sandbox_grants => ["host-wayland"] };
   $argv = sandbox_args ();
   $child_env = sandbox_env $argv;
   if (defined $socket) {
      ok !$result->{isError} && index (join ("\0", @$argv),
         "--ro-bind-try\0$socket\0/run/anyevent-mcp/wayland") >= 0
         && $child_env->{WAYLAND_DISPLAY} eq "/run/anyevent-mcp/wayland", "Wayland resolves $socket";
   } else {
      ok !$result->{isError} && !exists $child_env->{WAYLAND_DISPLAY}
         && !(grep $_ eq "/run/anyevent-mcp/wayland", @$argv), "Wayland ignores unusable display or runtime path";
   }
   $client->close;
}

$client = AnyEvent::MCP::Client::JSONL->new (
   command => \@command, env => { %env, DBUS_SESSION_BUS_ADDRESS => "unix:abstract=only" },
   client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } }, on_request => $direct_answer,
);
$result = call exec => {
   argv => [$^X, "-e", "print 1"], reason => "unsupported explicit bus address",
   sandbox_grants => ["user-dbus"],
};
$argv = sandbox_args ();
$child_env = sandbox_env $argv;
ok !$result->{isError} && !mount_for ($argv, "$dir/run/user/bus")
   && !exists $child_env->{DBUS_SESSION_BUS_ADDRESS},
   "explicit abstract bus address is not silently replaced with a different bus";
$client->close;

# A saved world-write grant must also authorize host /tmp paths, which are
# classified as shared-tmp by fs_path_capability.
write_file "$dir/host-tmp-file", "host data\n";
write_file "$dir/config/anyevent-mcp/rules/fs-world-tmp.ini",
   "[rule]\ndecision=allow\naction=read\nsandbox-grants=world-write\n";
$client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-fs", "--name", "world-tmp", "--stdio",
      "--bwrap", "$dir/bwrap", "$dir/work"],
   env => \%env,
);
$result = call "file-read" => { path => "$dir/host-tmp-file" };
ok !$result->{isError} && MIME::Base64::decode_base64 ($result->{structuredContent}{data}) eq "host data\n",
   "world-write grant also authorizes paths classified as shared-tmp";
$client->close;

$client = AnyEvent::MCP::Client::JSONL->new (
   command => \@command, env => { %env, SSH_AUTH_SOCK => "$dir/work/read" },
   client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } }, on_request => $direct_answer,
);
($success) = wait_for (sub { $client->tools ($_[0]) });
$success or die "invalid-agent test server did not initialize\n";
my $before_agent = read_file "$dir/sandbox.log";
$result = call exec => { argv => [$^X, "-e", "print 6"], reason => "invalid agent socket",
   sandbox_grants => ["workdir-read", "ssh-agent"] };
ok $result->{isError} && read_file ("$dir/sandbox.log") eq $before_agent,
   "invalid agent socket fails before starting sandbox";
$client->close;

# A symlinked executable selects configuration by invoked basename, not
# by the hardcoded mcp-fs implementation or by its resolved source path.
File::Path::mkpath ("$dir/symlink-only", 0, 0700);
symlink "$root/bin/mcp-fs", "$dir/boogey" or die $!;
open my $config_out, ">>", "$dir/config/anyevent-mcp/global.ini" or die $!;
print {$config_out} "\n[program boogey]\nmount.symlink = rw:$dir/symlink-only\n";
close $config_out or die $!;
$client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "$dir/boogey", "--stdio",
      "--ask", "mcp", "--bwrap", "$dir/bwrap", "$dir/work"],
   env => \%env, client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => $direct_answer,
);
$result = call workdirs => {};
ok join (",", map $_->[0], @{workdirs_info ($result)->{mounts}}) eq "mount.symlink"
   && workdirs_info ($result)->{mounts}[0][2] eq "$dir/symlink-only",
   "program defaults use invoked basename even for a symlink";
$client->close;

# The server's host PATH must not decide which worker executables exist.
File::Path::mkpath ("$dir/sandbox-bin", 0, 0700);
symlink $^X, "$dir/sandbox-bin/inside-perl" or die $!;
symlink "$dir/bin/git", "$dir/sandbox-bin/git" or die $!;

# Program defaults apply to instances without an explicit override.
$client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-fs", "--name", "program-path",
      "--stdio", "--ask", "mcp", "--bwrap", "$dir/bwrap", "$dir/work"],
   env => \%env, client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => $direct_answer,
);
$result = call workdirs => {};
my $program_path = sandbox_env (sandbox_args ());
ok !$result->{isError} && $program_path->{PATH} eq "$dir/bin:/usr/bin:/usr/sbin:/bin:/sbin:/usr/local/bin:/usr/local/sbin",
   "program prepend-path appends one separator before the fixed PATH";
$client->close;

open $config_out, ">>", "$dir/config/anyevent-mcp/global.ini" or die $!;
print {$config_out} "\n[instance sandbox-path]\nexecutable.perl = inside-perl\nprepend-path = $dir/sandbox-bin::\n";
close $config_out or die $!;
ok !grep ($_ eq "$dir/sandbox-bin", split /:/, $env{PATH}),
   "inside-only configured interpreter is absent from host PATH";
my %path_env = %env;
delete $path_env{PERL_ANYEVENT_MCP_TEST_FS_SANDBOX_PATH};
$client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-fs", "--name", "sandbox-path",
      "--stdio", "--ask", "mcp", "--bwrap", "$dir/bwrap", "$dir/work"],
   env => \%path_env,
   client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => $direct_answer,
);
$result = call "file-read" => { path => "read" };
my $inside_worker = sandbox_args ();
ok sandbox_env ($inside_worker)->{PATH} eq "$dir/sandbox-bin:/usr/bin:/usr/sbin:/bin:/sbin:/usr/local/bin:/usr/local/sbin",
   "trailing colons in prepend-path do not create empty PATH entries";
ok !$result->{isError} && $inside_worker->[-3] eq "$dir/sandbox-bin/inside-perl",
   "worker uses the executable found only in the sandbox PATH";
$result = call "vcs-read" => { operation => "status", backend => "git" };
my $inside_vcs = sandbox_args ();
ok !$result->{isError} && (grep $_ eq "$dir/sandbox-bin/git", @$inside_vcs),
   "VCS client selection also follows sandbox PATH";
$client->close;

open $config_out, ">>", "$dir/config/anyevent-mcp/global.ini" or die $!;
print {$config_out} "\n[instance missing-perl]\nexecutable.perl = /no/such/perl\n";
close $config_out or die $!;
{
   local %ENV = (%ENV, %env);
   my $pid = open my $fh, "-|";
   defined $pid or die $!;
   unless ($pid) {
      open STDERR, ">&STDOUT" or die $!;
      exec {$^X} $^X, "-Ilib", "bin/mcp-fs", "--name", "missing-perl",
         "--stdio", "--bwrap", "$dir/bwrap", "$dir/work";
      die $!;
   }
   my $output = do { local $/; <$fh> };
   my $status = close $fh;
   my $diagnostic = $output =~ /Perl '\/no\/such\/perl' cannot run in the worker environment/;
   ok !$status && $diagnostic,
      "missing mandatory sandbox Perl aborts startup with a useful diagnostic";
   diag "missing-perl exit: $?, output: $output" if $status || !$diagnostic;
   open $fh, "-|", $^X, "-Ilib", "bin/mcp-fs", "--name", "missing-perl",
      "--sandbox=none", "--exec-cmd", "", "--", $^X, "-e", 'print "exec-cmd-ok"' or die $!;
   $output = do { local $/; <$fh> };
   ok close $fh && $output eq "exec-cmd-ok",
      "--exec-cmd works without a usable worker Perl";
}

$client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-fs", "--name", "missing-perl",
      "--stdio", "--ask", "mcp", "--bwrap", "$dir/bwrap",
      "-s", "executable.perl=$^X", "--set", "prepend-path=$dir/bin",
      "-s", "mount.aa=", "-s", "mount.cli=ro:$dir/only", "$dir/work"],
   env => \%env, client_capabilities => { elicitation => { form => {} }, extensions => { "de.schmorp.anyevent-mcp/permission" => { version => 1 } } },
   on_request => $direct_answer,
);
$result = call workdirs => {};
ok workdirs_info ($result)->{workdirs}{1} eq "$dir/work",
   "-s executable.perl overrides an unusable instance Perl path";
ok +(grep $_->[0] eq "mount.cli", @{workdirs_info ($result)->{mounts}})
   && !(grep $_->[0] eq "mount.aa", @{workdirs_info ($result)->{mounts}}),
   "CLI settings add and suppress mounts after program and instance defaults";
$result = call exec => { argv => [$^X, "-e", "print 7"], reason => "CLI configuration override" };
my $set_worker = sandbox_args ();
ok !$result->{isError}
   && sandbox_env ($set_worker)->{PATH} eq "$dir/bin:/usr/bin:/usr/sbin:/bin:/sbin:/usr/local/bin:/usr/local/sbin"
   && mount_for ($set_worker, "$dir/only") eq "--ro-bind",
   "CLI prepend-path and mount overrides configure the worker sandbox";
$client->close;

# Prefixes use argv, not another shell. --sudo overrides a competing prefix.
write_file "$dir/bin/sudo", "#!$^X\n" . q{
   shift @ARGV eq "-n" or die "expected sudo -n\n";
   my $user = "root";
   if (@ARGV && $ARGV[0] eq "-u") { shift @ARGV; $user = shift @ARGV }
   shift @ARGV eq "--" or die "expected sudo --\n";
   open my $fh, ">>", "$ENV{PERL_ANYEVENT_MCP_TEST_FS_DIR}/sudo.log" or die $!;
   print {$fh} "$user\n";
   close $fh;
   exec {$ARGV[0]} @ARGV;
   die "mock sudo exec: $!";
};
chmod 0700, "$dir/bin/sudo" or die $!;
my $prefixed = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-fs", "--stdio",
      "--auto-allow", "*", "--sudo=mail",
      "--exec-prefix", "/this/prefix/must/not/run",
      ($> == 0 ? ("--host-dac") : ()), "--bwrap", "$dir/bwrap", "$dir/work"],
   env => \%env,
);
$client = $prefixed;
$result = call "file-read" => { path => "read" };
ok !$result->{isError}, "--sudo=USER overrides exec-prefix for probe and workers";
my @sudo_calls = split /\n/, read_file "$dir/sudo.log";
ok @sudo_calls >= 2 && !(grep $_ ne "mail", @sudo_calls),
   "sudo user applied to probe and worker";
my @last_sandbox = map AnyEvent::MCP::decode_json ($_), split /\n/, read_file "$dir/sandbox.log";
my $last_sandbox = $last_sandbox[-1];
SKIP: {
   skip "host-DAC test requires root", 1 unless $> == 0;
   ok +(grep $_ eq "--cap-add", @$last_sandbox)
      && (grep $_ eq "CAP_DAC_OVERRIDE", @$last_sandbox)
      && !(grep $_ eq "--unshare-user", @$last_sandbox),
      "--host-dac retains DAC override without isolating the user namespace";
}
ok +(grep $_ eq "--ro-bind", @$last_sandbox)
   && !(grep $_ eq "--file", @$last_sandbox),
   "local prefixed worker binds host passwd instead of passing fd 3 through sudo";
$prefixed->close;

{
   local $ENV{PATH} = "$dir/bin:$ENV{PATH}";
   local $ENV{PERL_ANYEVENT_MCP_TEST_FS_DIR} = $dir;
   for my $mode (qw(none auto)) {
      open my $fh, "-|", $^X, "-Ilib", "bin/mcp-fs",
         "--sandbox=$mode", "--host-dac", "--bwrap", "$dir/missing-bwrap",
         "--sudo", "--exec-prefix", "/never/execute",
         "--exec-cmd", "", "--", $^X, "-e", 'print "plain sudo"'
         or die "direct exec-prefix test: $!";
      my $output = do { local $/; <$fh> };
      ok close $fh && $output eq "plain sudo",
         "--sandbox=$mode ignores --host-dac without bubblewrap; --sudo overrides exec-prefix";
   }
}

done_testing;
