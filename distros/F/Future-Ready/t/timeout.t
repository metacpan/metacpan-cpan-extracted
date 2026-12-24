use v5.24;
use warnings;
use Test2::V0;
use Future;
use Future::Ready qw(select_ready);

{
    package Local::Tracked;
    use parent -norequire, 'Future';
    our $registrations = 0;
    sub on_ready { ++$registrations; shift->SUPER::on_ready(@_) }
}
my ($work, $first, $second) = map { Local::Tracked->new } 1..3;
for my $args (
    [timeout => $first, timeout => $second],
    [timeout => undef, timeout => $first],
    [timeout => $first, timeout => undef],
    [timeout => undef, timeout => undef],
) {
    like dies { select_ready($work, @$args) }, qr/timeout/i, 'reject a second timeout';
}
for my $bad ([$work, timeout => 1], [$work, timeout => $work], [timeout => $first],
             [timeout => $first, owned => [$first]], [$work, timeout => {}], [$work, 'timeout']) {
    ok dies { select_ready(@$bad) }, 'invalid timeout';
}
is $Local::Tracked::registrations, 0, 'invalid calls never subscribed';
ok !(grep { $_->is_ready } $work, $first, $second), 'no input or timer taken over';

my $view = select_ready($work, timeout => undef);
ok !$view->is_ready, 'undef disables the timeout';
$view->cancel;
ok !$work->is_ready, 'borrowed work remains pending';
my $cancelled = select_ready($work, timeout => $first);
$first->cancel;
ok $cancelled->is_failed, 'external timeout cancellation fails the selection';
like scalar $cancelled->failure, qr/cancel/i if $cancelled->is_failed;

my $expired = select_ready($work, timeout => $second);
$second->done;
ok !$work->is_ready, 'ordinary expiry preserves the operation';
$work->done;
is [$expired->get], [], 'expiry survives later success';
is [select_ready($work, timeout => Future->done)->get], [exact_ref($work)],
    'empty success wins a tie with ordinary expiry';
my $failed = select_ready($work, timeout => Future->fail("clock\n", 'category', 73));
is [$failed->failure], ["clock\n", 'category', 73], 'timer failure wins a tie';

for my $own_chain (1, 0) {
    my ($report, $timer) = (Future->new, Future->new);
    my $other = select_ready($report);
    my $page = $own_chain
        ? select_ready(owned => [$report->then(sub { Future->done(@_) })], timeout => $timer)
        : select_ready($report, timeout => $timer);
    $timer->done;
    is [$page->get], [], 'the timing-out viewer still sees its original snapshot';
    if ($own_chain) {
        ok $report->is_cancelled, 'cancelling an owned chain can reach its shared dependency';
    } else {
        ok !$report->is_ready && !$other->is_ready, 'borrowing the report keeps the sibling waiting';
        $report->done('rows');
    }
    ok $other->is_done, 'sibling was notified';
    is [$other->get], [exact_ref($report)], 'sibling receives the original report' if $other->is_done;
}
done_testing;
