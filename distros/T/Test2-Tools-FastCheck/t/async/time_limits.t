use v5.36;
use lib 't/lib';
use AsyncSuite;
use Test2::V0;
use Test2::Tools::FastCheck;
use Time::HiRes ();

# EV does not wake up when it receives a signal, contrary to the other event loops

load_or_skip('EV', 'AnyEvent');
is AnyEvent::detect(), 'AnyEvent::Impl::EV', 'event loop';

my $never_ends = fc->property(fc->nat, sub ($n) { AnyEvent->condvar });

my $start = Time::HiRes::time();
my $d     = fc->check($never_ends, plugins => [ fc->timeout(30) ], end_on_failure => 1);
is $d->{error_instance}, 'Property timeout: exceeded limit of 30 milliseconds', 'timeout';
ok Time::HiRes::time() - $start < 5, 'on time';

like dies { fc->check($never_ends, plugins => [ fc->interrupt_after_time_limit(30) ]) },
     qr/Property interrupted after 0 tests/, 'interrupt_after_time_limit';

# The code under test catches the error of the time limit as any other one
my $catches = fc->property(
    fc->nat,
    sub ($n) {
        eval { Test2::Tools::FastCheck::Awaitable::wait_for(AnyEvent->condvar) };
        return 1;
    }
);

$d = fc->check($catches, plugins => [ fc->timeout(30) ], end_on_failure => 1);
is $d->{failed}, 1, 'timeout, even if the error is caught';
like dies { fc->check($catches, plugins => [ fc->interrupt_after_time_limit(30) ]) },
     qr/Property interrupted after 0 tests/, 'interrupt_after_time_limit, even if the error is caught';

# The test may have its own alarm
my $alarms       = 0;
local $SIG{ALRM} = sub { ++$alarms };

Time::HiRes::alarm(0.2);
fc->check($never_ends, plugins => [ fc->timeout(20) ], end_on_failure => 1);
is $alarms, 0, 'alarm later than the limit: not triggered by ours';
Time::HiRes::sleep(0.05) for 1 .. 10;
is $alarms, 1, 'still triggered';

Time::HiRes::alarm(0.03);
$start = Time::HiRes::time();
$d     = fc->check($never_ends, plugins => [ fc->timeout(120) ], end_on_failure => 1);
is $alarms, 2, 'alarm before the limit: triggered';
is $d->{failed}, 1, 'timeout after it';
ok Time::HiRes::time() - $start > 0.11, 'not too early';

{
    local $SIG{ALRM} = 'IGNORE';
    Time::HiRes::alarm(0.03);
    $start = Time::HiRes::time();
    $d     = fc->check($never_ends, plugins => [ fc->timeout(120) ], end_on_failure => 1);

    is $d->{error_instance}, 'Property timeout: exceeded limit of 120 milliseconds',
       'an alarm which is ignored';

    ok Time::HiRes::time() - $start > 0.11, 'not too early';

    sub count_alarm { ++$alarms }

    local $SIG{ALRM} = 'main::count_alarm';
    Time::HiRes::alarm(0.03);
    $d = fc->check($never_ends, plugins => [ fc->timeout(120) ], end_on_failure => 1);
    is $alarms, 3, 'a handler given by its name';

    is $d->{error_instance}, 'Property timeout: exceeded limit of 120 milliseconds',
       'the limit still counts after it';
}

# Only the closest limit counts, whatever the order
for my $limits ([ 30, 60_000 ], [ 60_000, 30 ]) {
    $start = Time::HiRes::time();

    $d = fc->check(
        $never_ends,
        plugins        => [ map { fc->timeout($_) } @$limits ],
        end_on_failure => 1
    );

    is $d->{error_instance}, 'Property timeout: exceeded limit of 30 milliseconds',
       "limits: @$limits";

    ok Time::HiRes::time() - $start < 5, 'on time';
}

# Without any handler, an alarm kills the process: ours must not outlive the run
$SIG{ALRM} = 'DEFAULT';

my $slightly_longer = fc->property(
    fc->nat,
    sub ($n) {
        my $condvar = AnyEvent->condvar;
        my $timer   = AnyEvent->timer(after => 0.0005 * ($n % 5), cb => sub { $condvar->send });
        $condvar->cb(sub (@) { undef $timer });
        return $condvar;
    }
);

for my $limit (1, 2) {
    ok lives { fc->check($slightly_longer, plugins => [ fc->timeout($limit) ], end_on_failure => 1) }
        for 1 .. 100;
}

if (my $pid = fork) {
    waitpid $pid, 0;
    is $? & 127, 14, 'the alarm of a test without any handler still kills it';
} else {
    require POSIX;
    Time::HiRes::alarm(0.03);
    fc->check($never_ends, plugins => [ fc->timeout(1000) ], end_on_failure => 1);
    POSIX::_exit(0);
}

done_testing;
