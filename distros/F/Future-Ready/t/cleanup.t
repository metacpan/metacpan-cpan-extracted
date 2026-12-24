use v5.24;
use warnings;
use Test2::V0;
use Future;
use Future::Ready qw(select_ready);

# A broken operation may never become ready. Check the attempt, the other
# disposables and the selection itself. Never block on a stranded wait.
for my $exit (qw(work expiry failure cancel drop)) {
    subtest "cleanup on $exit" => sub {
        my ($work, $late, $bad, $second, $good, $timer) = map { Future->new } 1..6;
        my (@warnings, %attempts);
        $bad->on_cancel(sub {
            ++$attempts{first};
            $late->done;  # synchronous re-entry cannot change the snapshot
            die "first hook died\n";
        });
        $second->on_cancel(sub { ++$attempts{second}; die "second hook died\n" });
        $good->on_cancel(sub { ++$attempts{good} });
        $timer->on_cancel(sub { ++$attempts{timer} });
        my $sibling = select_ready($late);
        my $wait = select_ready($work, $late, owned => [$bad, $second, $good], timeout => $timer);
        my $observed;
        $wait->on_ready(sub { $observed = $good->is_cancelled && $timer->is_ready });

        {
            local $SIG{__WARN__} = sub { push @warnings, shift; die "logger died\n" };
            my $ok = eval {
                $work->done if $exit eq 'work';
                $timer->done if $exit eq 'expiry';
                $timer->fail("clock broke\n", 'clock', 42) if $exit eq 'failure';
                $wait->cancel if $exit eq 'cancel';
                undef $wait if $exit eq 'drop';
                1;
            };
            ok $ok, 'neither the hook nor the warning handler escapes' or diag $@;
        }
        my $pending_timer = $exit ne 'expiry' && $exit ne 'failure';
        is \%attempts, { first => 1, second => 1, good => 1, ($pending_timer ? (timer => 1) : ()) },
            'each pending disposable gets one independent attempt';
        like join('', @warnings), qr/first hook died/, 'first error reported';
        like join('', @warnings), qr/second hook died/, 'second error reported';
        ok $good->is_cancelled, 'healthy input retired';
        ok $timer->is_cancelled, 'private timer retired' if $pending_timer;
        ok $sibling->is_done, 'a separate viewer still receives the late input';
        ok !$work->is_ready, 'borrowed work remains pending' unless $exit eq 'work';
        return if $exit eq 'drop';
        ok $observed, 'cleanup preceded the caller callback';
        if ($exit eq 'failure') {
            ok $wait->is_failed, 'failed timer settles selection';
            is [$wait->failure], ["clock broke\n", 'clock', 42] if $wait->is_failed;
        } elsif ($exit eq 'cancel') {
            ok $wait->is_cancelled, 'explicit wait cancellation stands';
        } else {
            ok $wait->is_done, 'selection completed';
            is [$wait->get], $exit eq 'work' ? [exact_ref($work)] : [],
                'snapshot excludes the input completed by cleanup' if $wait->is_done;
        }
    };
}

my ($end, $clock) = (Future->new, Future->new);
$clock->on_cancel(sub { die "timer hook died\n" });
my $wait = select_ready($end, timeout => $clock);
like warnings { $end->done }, [match qr/timer hook died/], 'timer cancellation is also guarded';
ok $wait->is_done, 'throwing timer cannot strand the caller';
is [$wait->get], [exact_ref($end)] if $wait->is_done;
done_testing;
