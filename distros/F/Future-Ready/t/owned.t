use v5.24;
use warnings;
use Test2::V0;
use Future;
use Future::Ready qw(select_ready);

my ($a, $b, $c) = map { Future->done } 1..3;
my $batch = select_ready(owned => [$a], $b, owned => [$c, $a], $b);
is [$batch->get], [map { exact_ref($_) } ($a, $b, $c)], 'owned lists expand in position';
is [select_ready(owned => [$b])->get], [exact_ref($b)], 'owned alone';

for my $owned (0, 1) {
    my $work = Future->new;
    my $left = Future->new;
    my $wait = $owned ? select_ready($work, owned => [$left]) : select_ready($work, $left);
    $work->done;
    is [$wait->get], [exact_ref($work)], 'snapshot excludes cleanup';
    if ($owned) {
        ok $left->is_ready && $left->is_cancelled, 'owned observer is ready even without a disconnect';
    } else {
        ok !$left->is_ready, 'borrowed signal can be checked after selection';
    }
}

{
    package Local::Counting;
    use parent -norequire, 'Future';
    our $calls = 0;
    sub on_ready { ++$calls; shift->SUPER::on_ready(@_) }
}
my $untouched = Local::Counting->new;
for my $args ([], [owned => []], [owned => $a], [owned => [undef]], [$a, 'unknown' => $b],
              [$untouched, owned => [$untouched]], [owned => [$untouched], $untouched],
              [$a, owned => [$untouched, 3]]) {
    ok dies { select_ready(@$args) }, 'invalid call rejected';
}
ok !$untouched->is_ready && !$Local::Counting::calls, 'invalid calls have no effects';

for my $how (qw(cancel drop done)) {
    my ($report, $private, $late) = map { Future->new } 1..3;
    my $other = select_ready($report);
    my $calls = 0;
    $private->on_cancel(sub { ++$calls; $late->done });
    my $wait = select_ready($report, $late, owned => [$private, $private]);
    $wait->cancel if $how eq 'cancel';
    undef $wait if $how eq 'drop';
    $report->done if $how eq 'done';
    ok $private->is_cancelled && $late->is_done, "$how cleans up synchronously";
    is $calls, 1, 'one cancellation';
    if ($how eq 'done') {
        is [$wait->get], [exact_ref($report)], 're-entrant completion excluded';
    } else {
        ok !$report->is_ready && !$other->is_ready, 'borrowed work and sibling still pending';
        $report->done;
    }
    is [$other->get], [exact_ref($report)], 'second viewer still gets report';
}

my ($work, $bad, $good) = map { Future->new } 1..3;
$bad->on_cancel(sub { die "broken hook\n" });
my $view = select_ready($work, owned => [$bad, $good]);
like warnings { $work->done }, [match qr/broken hook/], 'warn about a broken hook';
ok $good->is_cancelled && $view->is_done, 'remaining cleanup and delivery both run';
done_testing;
