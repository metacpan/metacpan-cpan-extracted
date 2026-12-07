use v5.36;
use Test::More;
use POSIX qw(SIGUSR1 SIGUSR2);
use File::Temp qw(tempdir);
use Linux::Event::Kernel::Signal;
use Linux::Event::Kernel::Timer;
use PXDE::Session;
use PXDE::Session::Config;

sub cfg (@components) {
    PXDE::Session::Config->new(window_manager => [$^X, '-e', 'sleep 60'],
        components => \@components, shutdown_timeout => 0.5);
}
sub component ($name, $code) {
    return { name => $name, command => [$^X, '-e', $code] };
}

# Confirm both children have installed their handlers before shutdown.
# One ignores TERM to exercise the shared forced-stop deadline.
my $dir = tempdir(CLEANUP => 1);
my $marker = "$dir/term-handled";
my $s = PXDE::Session->new(config => cfg(
    {name => 'panel', command => [$^X, '-e',
        '$SIG{TERM} = sub { open my $f, ">", $ARGV[0] or die $!; close $f; exit 0 }; kill "USR1", getppid(); sleep 60',
        $marker]},
    component('desktop', '$SIG{TERM} = "IGNORE"; kill "USR2", getppid(); sleep 60'),
));
my %seen;
my $watch = Linux::Event::Kernel::Signal->new(loop => $s->loop,
    signals => [SIGUSR1, SIGUSR2], on_signal => sub ($w, $number, $count) {
        $seen{$number} = 1;
        if (keys(%seen) == 2) {
            ok($s->component_pid('panel'), 'panel is supervised');
            ok($s->component_pid('desktop'), 'desktop is supervised');
            $w->cancel;
            $s->stop;
        }
    });
my $guard = Linux::Event::Kernel::Timer->new(loop => $s->loop, after => 5,
    on_timer => sub ($t) { fail('component test deadline'); $watch->cancel; $s->stop });
is($s->run, 0, 'both components and manager stopped');
$guard->cancel;
is($s->component_pid('panel'), undef, 'panel reaped');
ok(-e $marker, 'panel TERM handler ran before shutdown deadline');
is($s->component_pid('desktop'), undef, 'desktop reaped after deadline');
is($s->child_pid, undef, 'manager reaped');

$s = PXDE::Session->new(config => cfg(
    component('panel', 'exit 0'), component('desktop', 'sleep 60')));
is($s->run, 1, 'even a clean unexpected component exit fails session');
is($s->component_pid('desktop'), undef, 'remaining component reaped on failure');
is($s->child_pid, undef, 'manager reaped on component failure');

$s = PXDE::Session->new(config => cfg(component('panel', 'sleep 60'),
    {name => 'missing', command => ['/no-such-pxde-component']}));
is($s->run, 1, 'partial component startup failure');
is($s->component_pid('panel'), undef, 'previously started component reaped');
is($s->child_pid, undef, 'manager reaped on spawn failure');

$s = PXDE::Session->new(config => cfg(component('panel', 'sleep 60')),
    on_ready => sub ($session) { kill 'TERM', $session->child_pid or die $! });
is($s->run, 143, 'manager failure shuts down components');
is($s->component_pid('panel'), undef, 'panel reaped after manager exit');

done_testing;
