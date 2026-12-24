use v5.24;
use warnings;
use Test2::V0;
use Future;
use Future::Ready qw(select_ready);

{
    package Local::Caller;
    use Future::Ready;
    ::ok(!__PACKAGE__->can('select_ready'), 'no default export');
}
like dies { Future::Ready->import('subscribe_ready') }, qr/subscribe_ready/, 'no public registration';
like dies { select_ready() }, qr/input/i, 'at least one input';
like dies { select_ready(Future->new, {}) }, qr/Future/, 'bad object';

my $empty = Future->done;
my $other = Future->done;
my $failed = Future->fail("query failed\n", 'db', 7);
my $cancelled = Future->new->cancel;
my $pending = Future->new;
my $wait = select_ready($failed, $pending, $empty, $failed, $cancelled, $other);
ok $wait->is_done, 'immediate selection';
is [$wait->get], [map { exact_ref($_) } ($failed, $empty, $cancelled, $other)],
    'deduplicate by identity and preserve declaration order';
is [$failed->failure], ["query failed\n", 'db', 7], 'original failure intact';
is [$empty->get], [], 'an empty report is still ready';
ok $cancelled->is_cancelled && !$pending->is_ready, 'states intact';

{
    package Local::NoRead;
    use parent -norequire, 'Future';
    sub get { die 'selection read result' }
    sub failure { die 'selection read failure' }
}
for my $how (qw(done fail cancel)) {
    my $source = Local::NoRead->new;
    my $view = select_ready($pending, $source);
    is ref($view), 'Local::NoRead', 'instance constructor of first subclass';
    $source->$how($how eq 'done' ? (1..10_000) : $how eq 'fail' ? ("err\n") : ());
    ok $view->is_done, "selection succeeds on $how";
    is [Future->can('get')->($view)], [exact_ref($source)] if $view->is_done;
    Future->can('failure')->($source) if $source->is_failed;
}

for my $reason (qw(done fail cancel)) {
    my ($work, $stop) = (Future->new, Future->new);
    my $a = select_ready($work, $stop);
    my $b = select_ready($pending, $stop);
    $work->done;
    $stop->$reason($reason eq 'fail' ? ("stop\n", 'signal') : ());
    is [$a->get], [exact_ref($work)], "subsequent $reason cannot change earlier snapshot";
    is [$b->get], [exact_ref($stop)], 'second viewer got its own outcome';
    ok !$pending->is_ready, 'shared work kept running';
    $stop->failure if $stop->is_failed;
}
done_testing;
