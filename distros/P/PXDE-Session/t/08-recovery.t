use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use Linux::Event::Kernel::Timer;
use PXDE::Session;
use PXDE::Session::Config;

my $dir = tempdir(CLEANUP => 1);
my $marker = "$dir/attempts";
sub session ($command, $limit, $delay = 0.1) {
    return PXDE::Session->new(config => PXDE::Session::Config->new(
        window_manager => ['/bin/sleep', '60'], shutdown_timeout => 0.5,
        components => [{name => 'panel', command => $command,
            restart_limit => $limit, restart_delay => $delay}],
    ));
}
sub count {
    open my $fh, '<', $marker or return 0;
    my @lines = <$fh>;
    close $fh;
    return scalar @lines;
}
my $code = q{open my $f, '>>', $ARGV[0] or die $!; print {$f} "$$\n"; close $f; exit 7};
my $s = session([$^X, '-e', $code, $marker], 2);
my $watch = Linux::Event::Kernel::Timer->new(loop => $s->loop, after => 5,
    on_timer => sub ($t) { fail('crash loop watchdog'); $s->stop });
is($s->run, 1, 'exhausted restart budget ends session');
$watch->cancel;
is(count(), 3, 'initial launch and exactly two restarts');
is($s->component_restart_count('panel'), 2, 'two attempts recorded');
is($s->component_pid('panel'), undef, 'crashed component reaped');
is($s->child_pid, undef, 'manager reaped');

# First instance fails, second remains alive until logout.
unlink $marker;
my $once = q{my $exists = -e $ARGV[0]; open my $f, '>>', $ARGV[0] or die $!; print {$f} "$$\n"; close $f; exit 0 unless $exists; sleep 60};
$s = session([$^X, '-e', $once, $marker], 2);
$s->start;
my $first = $s->component_pid('panel');
$watch = Linux::Event::Kernel::Timer->new(loop => $s->loop, every => 0.02,
    on_timer => sub ($t) {
        return unless count() == 2 && $s->component_pid('panel');
        isnt($s->component_pid('panel'), $first, 'new process replaces exited component');
        is($s->state, 'running', 'session stays running during recovery');
        is($s->component_restart_count('panel'), 1, 'one restart attempted');
        $t->cancel;
        $s->stop;
    });
my $guard = Linux::Event::Kernel::Timer->new(loop => $s->loop, after => 5,
    on_timer => sub ($t) { fail('successful recovery watchdog'); $watch->cancel; $s->stop });
is($s->run, 0, 'recovered session logs out normally');
$watch->cancel;
$guard->cancel;
is($s->component_pid('panel'), undef, 'replacement reaped');

# Logout during the delay must cancel the pending restart.
unlink $marker;
$s = session([$^X, '-e', $code, $marker], 2, 2);
$s->start;
$watch = Linux::Event::Kernel::Timer->new(loop => $s->loop, every => 0.02,
    on_timer => sub ($t) {
        return if $s->component_pid('panel');
        is($s->component_restart_count('panel'), 0, 'no restart attempted yet');
        $t->cancel;
        $s->stop;
    });
$guard = Linux::Event::Kernel::Timer->new(loop => $s->loop, after => 5,
    on_timer => sub ($t) { fail('pending restart watchdog'); $watch->cancel; $s->stop });
is($s->run, 0, 'logout during restart delay');
$watch->cancel;
$guard->cancel;
is(count(), 1, 'no replacement launched during shutdown');
is($s->component_restart_count('panel'), 0, 'cancelled restart does not count');
is($s->component_pid('panel'), undef, 'no component left');
is($s->child_pid, undef, 'manager collected');

# A replacement that cannot exec consumes the same limited budget.
my $program = "$dir/vanishing";
open my $fh, '>', $program or die $!;
print {$fh} "#!$^X\nunlink \$0 or die \$!; exit 1;\n";
close $fh or die $!;
chmod 0700, $program or die $!;
$s = session([$program], 2);
$guard = Linux::Event::Kernel::Timer->new(loop => $s->loop, after => 5,
    on_timer => sub ($t) { fail('failed spawn watchdog'); $s->stop });
is($s->run, 1, 'failed replacement consumes restart budget');
$guard->cancel;
is($s->component_restart_count('panel'), 2, 'failed spawn attempts counted');
is($s->component_pid('panel'), undef, 'no replacement left');
is($s->child_pid, undef, 'manager collected after failed replacement');

done_testing;
