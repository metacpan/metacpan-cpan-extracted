use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use POSIX qw(SIGTERM);
use Linux::Event::Kernel::Timer;
use PXDE::Session;
use PXDE::Session::Config;

sub session ($command, $timeout = 0.1) {
    return PXDE::Session->new(config => PXDE::Session::Config->new(
        window_manager => $command, shutdown_timeout => $timeout));
}
# A test watchdog, not part of session supervision.
local $SIG{ALRM} = sub { die "Lifecycle test timed out\n" };
alarm 15;
my $s = session([$^X, '-e', 'exit 7']);
is($s->state, 'new', 'initial state');
is($s->status, undef, 'no final status');
$s->start;
is($s->state, 'running', 'started');
ok($s->child_pid > 0, 'child assigned');
is($s->run, 7, 'child exit status');
is($s->state, 'stopped', 'terminal state');
is($s->child_pid, undef, 'child released');
is($s->run, 7, 'terminal run returns same status');
ok(!eval { $s->start; 1 }, 'cannot start again');

$s = session([$^X, '-e', 'kill 9, $$']);
is($s->run, 137, 'signal status');
$s = session(['/no-such-pxde-session-executable']);
ok(!eval { $s->start; 1 }, 'spawn failure reported');
is($s->state, 'stopped', 'failed start is terminal');
is($s->status, 1, 'failed start status');

$s = session([$^X, '-e', 'exit 99']);
$s->stop;
is($s->run, 0, 'stop before start does not run child');

$s = session([$^X, '-e', 'sleep 60']);
$s->start;
$s->stop;
$s->stop;
is($s->state, 'stopping', 'shutdown waits for exit');
is($s->run, 0, 'requested stop');
is($s->child_pid, undef, 'reaped after stop');

$s = session([$^X, '-e', 'sleep 60']);
$s->start;
kill SIGTERM, $$ or die $!;
is($s->run, 0, 'SIGTERM delivered through event loop');

# Use a pipe to confirm the child installed its signal handler.
# A separate process test below uses a ready file and a one-shot
# child notification via SIGUSR1 rather than timing guesses.
use Linux::Event::Kernel::Signal;
use POSIX qw(SIGUSR1);
my $dir = tempdir(CLEANUP => 1);
my $ready = "$dir/ready";
$s = session([$^X, '-e',
    '$SIG{TERM} = "IGNORE"; open my $f, ">", $ARGV[0] or die $!; close $f; kill "USR1", getppid(); sleep 60',
    $ready]);
my $watch = Linux::Event::Kernel::Signal->new(
    loop => $s->loop, signals => SIGUSR1,
    on_signal => sub ($w, $n, $count) { $w->cancel; $s->stop },
);
is($s->run, 0, 'deadline kills child ignoring TERM');
ok(-e $ready, 'child reached ready point');
is($s->child_pid, undef, 'forced child reaped');
alarm 0;
done_testing;
