use common::sense;
use AnyEvent::MCP ();
use Test::More;
BEGIN {
   plan skip_all => "filesystem subprocess smoke tests require POSIX fork"
      if $^O eq "MSWin32";
}
use AnyEvent ();
use AnyEvent::MCP::Client::JSONL ();
use File::Temp ();
use Cwd ();
use MIME::Base64 ();

my $dir = Cwd::abs_path File::Temp::tempdir (CLEANUP => 1);
my $client = AnyEvent::MCP::Client::JSONL->new (
   command => [$^X, "-Ilib", "bin/mcp-fs", "--stdio", "--sandbox=none", "--no-dynamic",
      "--auto-allow", "*", "-s", "executable.perl=$^X", $dir],
   env => { %ENV, HOME => $dir, XDG_CONFIG_HOME => $dir },
);

sub call {
   my ($tool, $args, $error) = @_;

   my $cv = AE::cv;
   my $timer = AE::timer 120, 0, sub { $cv->croak ("core filesystem test timed out\n") };
   $client->call ($tool, $args, sub { $cv->send ([@_]) });
   my ($ok, $result) = @{$cv->recv};
   $ok or die AnyEvent::MCP::encode_json $result;
   if ($error) {
      ok $result->{isError} && $result->{content}[0]{text} =~ $error, "$tool fails as expected";
      return;
   }
   $result->{isError} and die AnyEvent::MCP::encode_json $result;
   $result->{structuredContent} // $result->{content}[0]{text}
}

my $workdirs = call workdirs => {};
like $workdirs, qr{\Aid\tvcs\tpath\n1\t-\t\Q"$dir"\E\n\nmount\tmode\tpath\n\z},
   "workdirs exposes a compact text table with JSON-encoded paths";
like call ("list-grants" => {}), qr/^workdir-write\tworkdir-read\tChange files in the selected workdir$/m,
   "grant documentation is available without a sandbox worker";

my $bytes = "hello\0world\n";
my $w = call "file-write" => {
   path => "item", data => MIME::Base64::encode_base64 ($bytes, ""),
};
is $w->{bytes}, length $bytes, "file-write accepts binary data";

my $r = call "file-read" => { path => "item" };
is MIME::Base64::decode_base64 ($r->{data}), $bytes, "file-read returns exact bytes";

$r = call "file-read" => { path => "item", workdir => "001" };
is MIME::Base64::decode_base64 ($r->{data}), $bytes, "numeric string IDs accept leading zeroes";

my $stat = call stat => { paths => ["item"] };
is $stat->{result}[0]{type}, "file", "stat identifies a regular file";

call "path-op" => { path => "item", rename => "moved" };
ok !-e "$dir/item" && -f "$dir/moved", "path-op renames files";

$r = call "file-read" => { path => "moved" };
is MIME::Base64::decode_base64 ($r->{data}), $bytes, "renamed file remains readable";

my $exec = call exec => {
   argv => [$^X, "-e", 'binmode STDIN; binmode STDOUT; local $/; print <STDIN>'],
   stdin => "core stdin\n", reason => "Core filesystem subprocess smoke test",
};
is $exec->{stdout}, "core stdin\n", "exec passes stdin and captures stdout";

mkdir "$dir/temporary" or die $!;
call "workdir-add" => { path => "$dir/temporary" }, qr/--no-dynamic/;
call "workdir-remove" => { workdir => -1 }, qr/--no-dynamic/;

$client->close;

for my $case (
   [[$dir, "$dir/."], qr/Duplicate workdir ID 1/, "duplicate logical workdir IDs are rejected at startup"],
   [["--dynamic", $dir], qr/Unknown option.*dynamic/i, "obsolete --dynamic is rejected"],
   [["--process", $dir], qr/Unknown option.*process/i, "obsolete --process is rejected"],
   [["--no-dynamic"], qr/Usage:/, "fixed-workdir server needs a configured workdir"],
) {
   local @ENV{qw(HOME XDG_CONFIG_HOME)} = ($dir, $dir);
   my $pid = open my $fh, "-|";
   defined $pid or die "fork: $!";
   unless ($pid) {
      open STDIN, "<", "/dev/null" or die $!;
      open STDERR, ">&", \*STDOUT or die $!;
      exec $^X, "-Ilib", "bin/mcp-fs", "--stdio", "--sandbox=none", @{$case->[0]}
         or die "exec: $!";
   }
   my $output = do { local $/; <$fh> };
   ok !close ($fh) && $output =~ $case->[1], $case->[2];
}

my @dynamic_command = ($^X, "-Ilib", "bin/mcp-fs", "--stdio", "--sandbox=none",
   "--auto-allow", "*", "-s", "executable.perl=$^X");
my %dynamic_env = (%ENV, HOME => $dir, XDG_CONFIG_HOME => $dir);

$client = AnyEvent::MCP::Client::JSONL->new (
   command => [@dynamic_command, $dir], env => \%dynamic_env,
);
call "workdir-add" => { path => "$dir/missing" }, qr/invalid workdir/;
call "workdir-add" => { path => "relative" }, qr/absolute path/;
call "workdir-add" => { path => "$dir/." }, qr/already configured/;
call "workdir-remove" => { workdir => 1 }, qr/./;
my $added = call "workdir-add" => { path => "$dir/temporary" };
like AnyEvent::MCP::encode_json ($added), qr/\A\{"id":-[1-9][0-9]{0,4}\}\z/, "temporary ID is numeric and in range";
my $id = $added->{id};
like call (workdirs => {}), qr{^$id\t-\t\Q"$dir/temporary"\E$}m, "temporary ID listed";
mkdir "$dir/another" or die $!;
my $other = call "workdir-add" => { path => "$dir/another" };
like AnyEvent::MCP::encode_json ($other), qr/\A\{"id":-[1-9][0-9]{0,4}\}\z/, "second temporary ID is in range";
isnt $other->{id}, $id, "simultaneous workdirs have distinct IDs";
call "workdir-add" => { path => "$dir/temporary" }, qr/already configured/;
call "file-write" => { workdir => $id, path => "item", data => MIME::Base64::encode_base64 ($bytes, "") };
$r = call "file-read" => { workdir => "-0" . -$id, path => "item" };
is MIME::Base64::decode_base64 ($r->{data}), $bytes, "negative numeric string selects temporary workdir";
call "workdir-remove" => { workdir => $id };
call "file-read" => { workdir => $id, path => "item" }, qr/Unknown workdir ID/;
call "workdir-remove" => { workdir => $id }, qr/Unknown temporary workdir ID/;
$added = call "workdir-add" => { path => "$dir/temporary" };
like AnyEvent::MCP::encode_json ($added), qr/\A\{"id":-[1-9][0-9]{0,4}\}\z/, "removed workdir can be added again";
isnt $added->{id}, $other->{id}, "re-added workdir cannot collide with active ID";
$client->close;

$client = AnyEvent::MCP::Client::JSONL->new (
   command => [@dynamic_command], env => \%dynamic_env,
);
unlike call (workdirs => {}), qr/^-?\d+\t/m, "temporary workdirs disappear on restart; empty startup works";
$added = call "workdir-add" => { path => "$dir/temporary" };
like AnyEvent::MCP::encode_json ($added), qr/\A\{"id":-[1-9][0-9]{0,4}\}\z/, "new server allocates a temporary ID";
$r = call "file-read" => { path => "item" };
is MIME::Base64::decode_base64 ($r->{data}), $bytes, "sole temporary workdir is selected implicitly";
call "workdir-remove" => { workdir => $added->{id} };
unlike call (workdirs => {}), qr/^-?\d+\t/m, "last temporary workdir can be removed";
$client->close;

$client = AnyEvent::MCP::Client::JSONL->new (
   command => [(map $_ eq "*" ? "workdir-write" : $_, @dynamic_command), "--ask", "none", $dir],
   env => \%dynamic_env,
);
call "workdir-add" => { path => "$dir/." }, qr/already configured/;
call "workdir-add" => { path => "$dir/temporary" }, qr/[Pp]ermission denied/;
unlike call (workdirs => {}), qr/^-\d+\t/m, "workdir-write wildcard cannot expand workdir set";
$client->close;

$client = AnyEvent::MCP::Client::JSONL->new (
   command => [(map $_ eq "*" ? "world-write,host-network,host-proc,action!=admin" : $_, @dynamic_command), "--ask", "none", $dir],
   env => \%dynamic_env,
);
$r = call "file-read" => { path => "moved" };
is MIME::Base64::decode_base64 ($r->{data}), $bytes, "unsandboxed grant ceiling permits ordinary filesystem requests";
call "workdir-add" => { path => "$dir/temporary" }, qr/[Pp]ermission denied/;
unlike call (workdirs => {}), qr/^-\d+\t/m, "admin exclusion leaves workdir set unchanged";
$client->close;

$client = AnyEvent::MCP::Client::JSONL->new (
   command => [(map $_ eq "*" ? "world-write" : $_, @dynamic_command), "--ask", "none", $dir],
   env => \%dynamic_env,
);
$added = call "workdir-add" => { path => "$dir/temporary" };
ok $added->{id} < 0, "unqualified world-write includes admin requests";
$client->close;

done_testing;
