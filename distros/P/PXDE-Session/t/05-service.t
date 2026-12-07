use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use Linux::Event::Kernel::Timer;
use Linux::Event::Kernel::Signal;
use POSIX qw(SIGUSR1);
use PXDE::Session;
use PXDE::Session::Config;
my ($service) = grep { -f $_ && -x $_ }
    map { "$_/pxde-service" } split /:/, ($ENV{PATH} // '');
unless ($service && eval { require PXDE::Service::Client; 1 } && $< != 0) {
    die "Install development PXDE::Service and run as a normal user\n"
        if $ENV{PXDE_SESSION_REQUIRE_SERVICE};
    plan skip_all => 'Install development PXDE::Service for service tests';
}
my $dir = tempdir(CLEANUP => 1);
chmod 0700, $dir or die $!;
local $ENV{XDG_RUNTIME_DIR} = $dir;
local $ENV{HOME} = $dir;
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
local $ENV{XDG_DATA_HOME} = "$dir/data";
local $ENV{XDG_CACHE_HOME} = "$dir/cache";
local $ENV{DISPLAY};
delete $ENV{DISPLAY};
sub cfg ($command, $timeout = 15) {
    PXDE::Session::Config->new(window_manager => [$^X, '-e', 'sleep 60'],
        service_command => $command, startup_timeout => $timeout,
        shutdown_timeout => 5)
}
my $ready = 0;
my $s = PXDE::Session->new(config => cfg([$service]), on_ready => sub ($session) {
    $ready++;
    ok($session->service_pid, 'service child exists at readiness');
    ok($session->child_pid, 'manager child exists at readiness');
    $session->stop;
});
$s->start;
is($s->state, 'starting', 'not ready just because both children started');
is($s->run, 0, 'headless service starts and stops cleanly');
is($ready, 1, 'service readiness delivered once');
is($s->service_pid, undef, 'service reaped');
is($s->child_pid, undef, 'manager reaped');
ok(!-S "$dir/pxde-service.sock", 'service socket removed');

$s = PXDE::Session->new(config => cfg([$^X, '-e', 'exit 0', '--']));
is($s->run, 1, 'service exit before readiness fails session');
is($s->child_pid, undef, 'manager reaped on service failure');

$s = PXDE::Session->new(config => cfg([$^X, '-e', 'sleep 60', '--'], 0.05));
is($s->run, 1, 'service startup deadline fails session');
is($s->service_pid, undef, 'timed out service reaped');
is($s->child_pid, undef, 'manager reaped on timeout');

$s = PXDE::Session->new(config => cfg([$service]), on_ready => sub ($session) {
    kill 'TERM', $session->service_pid or die $!;
});
is($s->run, 1, 'unexpected service exit after readiness fails session');
is($s->child_pid, undef, 'manager reaped after service exit');

# A component may use the service while closing. Its TERM handler
# records whether the service socket is still present.
my $marker = "$dir/component-stopped";
my $config = PXDE::Session::Config->new(
    window_manager => [$^X, '-e', 'sleep 60'], service_command => [$service],
    startup_timeout => 15, shutdown_timeout => 5,
    components => [{name => 'panel', command => [$^X, '-e', q{
        $SIG{TERM} = sub {
            open my $fh, '>', $ARGV[0] or die $!;
            print {$fh} -S $ARGV[1] ? 'listening' : 'missing';
            close $fh;
            exit 0;
        };
        kill 'USR1', getppid();
        sleep 60;
    }, $marker, "$dir/pxde-service.sock"]}],
);
$s = PXDE::Session->new(config => $config);
my $watch = Linux::Event::Kernel::Signal->new(loop => $s->loop, signals => SIGUSR1,
    on_signal => sub ($w, $n, $count) {
        ok($s->service_pid, 'service started before component');
        $w->cancel;
        $s->stop;
    });
my $guard = Linux::Event::Kernel::Timer->new(loop => $s->loop, after => 20,
    on_timer => sub ($t) { fail('component/service test timed out'); $watch->cancel; $s->stop });
is($s->run, 0, 'component and service shutdown');
$guard->cancel;
my $record;
if (open my $fh, '<', $marker) { local $/; $record = <$fh>; close $fh }
is($record, 'listening', 'service socket still present during component shutdown');
is($s->component_pid('panel'), undef, 'component collected');
is($s->service_pid, undef, 'service collected after component');
ok(!-e "$dir/pxde-service.sock", 'service cleaned its socket on ordered shutdown');
is($s->child_pid, undef, 'window manager collected last');

done_testing;
