use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use JSON::PP ();
use POSIX qw(WNOHANG);
use Time::HiRes qw(time sleep);
use Socket qw(AF_UNIX SOCK_DGRAM pack_sockaddr_un);
use PXDE::Session::Control;

plan skip_all => 'Session control requires a normal desktop user' if !$< || !$> || $< != $>;
my $dir = tempdir(CLEANUP => 1);
chmod 0700, $dir or die $!;
local $ENV{XDG_RUNTIME_DIR} = $dir;
local $ENV{XDG_CONFIG_HOME} = $dir;
my $socket = "$dir/pxde-session.sock";
my $marker = "$dir/ready";
my $stopped = "$dir/stopped";
my $config = "$dir/session.json";
open my $fh, '>', $config or die $!;
print {$fh} JSON::PP->new->encode({
    window_manager => [$^X, '-e', q{
        $SIG{TERM} = sub { open my $f, '>', $ARGV[1] or die $!; close $f; exit 0 };
        open my $f, '>', $ARGV[0] or die $!; close $f;
        sleep 60;
    }, $marker, $stopped], shutdown_timeout => 1,
});
close $fh or die $!;
sub cli (@args) {
    system($^X, '-Ilib', 'bin/pxde-session', @args);
    return $? >> 8;
}
is(cli('--logout'), 1, 'no session to log out');
is(cli('--run', '--logout'), 255, 'conflicting flags refused');
# Refuse unsafe paths without removing them.
open my $unsafe, '>', $socket or die $!;
close $unsafe;
is(cli('--config', $config, '--run', '--control'), 1, 'regular file refused');
ok(-f $socket, 'unsafe file left alone');
unlink $socket or die $!;
# A bound but closed datagram socket is stale.
{
    socket(my $old, AF_UNIX, SOCK_DGRAM, 0) or die $!;
    bind($old, pack_sockaddr_un($socket)) or die $!;
    chmod 0600, $socket or die $!;
}
my $pid = fork;
die "fork: $!" unless defined $pid;
if (!$pid) {
    exec $^X, '-Ilib', 'bin/pxde-session', '--config', $config, '--run', '--control'
        or POSIX::_exit(127);
}
END { if ($pid) { kill 'KILL', $pid; waitpid $pid, 0 } }
my $until = time + 5;
while ((!-S $socket || !-e $marker) && time < $until) {
    if (waitpid($pid, WNOHANG) == $pid) { $pid = undef; last }
    sleep 0.02;
}
ok($pid && -S $socket && -e $marker, 'control session replaced stale socket and started');
SKIP: {
    skip 'control session failed to start', 8 unless $pid && -S $socket && -e $marker;
    is((stat($socket))[2] & 07777, 0600, 'private socket mode');
    is(cli('--config', $config, '--run', '--control'), 1, 'second control session refused');
    socket(my $bad, AF_UNIX, SOCK_DGRAM, 0) or die $!;
    send($bad, "NOT LOGOUT\n", 0, pack_sockaddr_un($socket)) or die $!;
    is(cli('--logout'), 0, 'logout request sent');
    my $status;
    $until = time + 5;
    while (time < $until) {
        if (waitpid($pid, WNOHANG) == $pid) { $status = $?; $pid = undef; last }
        sleep 0.02;
    }
    is($status, 0, 'session exits cleanly');
    ok(-e $stopped, 'window manager TERM handler ran');
    ok(!-e $socket, 'control socket removed');
    ok(-f "$socket.lock", 'lock file kept for next session');
    is(cli('--logout'), 1, 'ended session cannot receive logout');
}
done_testing;
