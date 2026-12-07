use v5.36;
use utf8;
use Test::More;
BEGIN {
    eval { require Linux::Event; Linux::Event->VERSION('0.120'); require Linux::Event::Loop; require Linux::Event::Kernel::Timer; 1 }
        or do { die $@ if $ENV{PXDE_REQUIRE_ASYNC}; plan skip_all => 'Install Linux::Event 0.120 for launch tests' };
}
use File::Temp qw(tempdir);
use POSIX qw(WNOHANG);
use Encode qw(decode);
use lib 't/lib';
use Fixture;
use PXDE::DesktopEntry;
my $tmp = tempdir(CLEANUP => 1);
my $helper = write_file("$tmp/child.pl", <<'CHILD');
use v5.36;
use Cwd qw(getcwd);
print join("\0", getcwd(), @ARGV), "\0";
exit 7;
CHILD
my $loop = Linux::Event::Loop->new;
my $deadline = Linux::Event::Kernel::Timer->new(loop => $loop, after => 5, on_timer => sub { die 'launch test timeout' });
my $text = "[Desktop Entry]\nType=Application\nName=Launcher\nExec=$^X $helper %F tail\nPath=$tmp\n";
my $entry = PXDE::DesktopEntry->new(text => $text);
my ($output, $exited) = ('', 0);
my $process = $entry->launch(loop => $loop, files => ['a b', '日本語', '$HOME; touch nope'], encoding => 'UTF-8',
    stdout => 'pipe', on_stdout => sub ($p, $bytes) { $output .= $bytes },
    on_exit => sub ($p) { $exited++; $loop->stop });
$loop->run;
ok($exited, 'exit callback delivered');
is($process->exit_code, 7, 'exit status retained');
is_deeply([split /\0/, decode('UTF-8', $output)], [$tmp, 'a b', '日本語', '$HOME; touch nope', 'tail'], 'cwd, encoded Unicode and exact argument boundaries');
is(waitpid($process->pid, WNOHANG), -1, 'child already reaped');
ok(!-e "$tmp/nope", 'argument data not interpreted by shell');
for my $case (
    [$text, {}, qr/requires loop/],
    [$text . "Terminal=true\n", { loop => $loop }, qr/requires terminal/],
    [$text . "DBusActivatable=true\n", { loop => $loop }, qr/D-Bus/],
    [$text . "Hidden=true\n", { loop => $loop }, qr/Hidden/],
    ["[Desktop Entry]\nType=Application\nName=Bus\nDBusActivatable=true\n", { loop => $loop, exec_fallback => 1 }, qr/No usable Exec/],
    ["[Desktop Entry]\nType=Application\nName=Missing\nExec=$tmp/missing\n", { loop => $loop }, qr/posix_spawn/],
    ["[Desktop Entry]\nType=Application\nName=Cwd\nExec=$^X $helper\nPath=$tmp/missing\n", { loop => $loop }, qr/posix_spawn/],
) {
    eval { PXDE::DesktopEntry->new(text => $case->[0])->launch(%{ $case->[1] }) };
    like("$@", $case->[2], 'launch failure reported synchronously');
}
# A fake terminal records its received argv without executing the app.
$output = '';
my $terminal_entry = PXDE::DesktopEntry->new(text => "[Desktop Entry]\nType=Application\nName=Terminal\nExec=example --arg\nTerminal=true\n");
$process = $terminal_entry->launch(loop => $loop, terminal => [$^X, $helper, '--execute'], stdout => 'pipe',
    on_stdout => sub ($p,$bytes) { $output .= $bytes }, on_exit => sub { $loop->stop });
$loop->run;
my @received = split /\0/, $output;
shift @received;
is_deeply(\@received, ['--execute','example','--arg'], 'terminal argv prefix configured by caller');
$process = PXDE::DesktopEntry->new(text => $text . "DBusActivatable=true\n")->launch(
    loop => $loop, exec_fallback => 1, stdout => 'null', on_exit => sub { $loop->stop });
$loop->run;
is($process->exit_code, 7, 'explicit D-Bus Exec fallback works');
# No on_exit is required from consumers; Linux::Event still reaps the child.
$process = $entry->launch(loop => $loop, stdout => 'null');
my $stop = Linux::Event::Kernel::Timer->new(loop => $loop, after => 0.1, on_timer => sub { $loop->stop });
$loop->run;
ok($process->exited, 'default exit callback allows cleanup');
$deadline->cancel;
done_testing;
