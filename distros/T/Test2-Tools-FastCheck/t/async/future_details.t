use v5.36;
use lib 't/lib';
use AsyncSuite;
use Test2::V0;
use Test2::Tools::FastCheck;

# What only exists in Future: cancellation, and details about the failures

load_or_skip('Future');

subtest 'details of the failures' => sub {
    my $s      = fc->scheduler_for([ 1, 2 ]);
    my $failed = $s->schedule(Future->fail('not found', http => 404));
    my $many   = $s->schedule(Future->done(1, 2, 3));
    $s->wait_idle->get;

    is [ $failed->failure ], [ 'not found', 'http', 404 ], 'kept';
    is [ $many->get ], [ 1, 2, 3 ], 'several results';
    like "$s", qr/rejected with value "not found","http",404\n.*resolved with value 1,2,3/, 'reported';

    is [ $s->wait_for(Future->fail('not found', http => 404))->failure ], [ 'not found', 'http', 404 ],
       'wait_for';
};

subtest cancellation => sub {
    my $s        = fc->scheduler_for([ 1, 2, 3 ]);
    my $original = Future->new;
    my $held     = $s->schedule($original);
    $held->cancel;
    ok $original->is_cancelled, 'cancelling what is held cancels the task';

    my $ended = $s->schedule(Future->done);
    $ended->cancel;

    my $cancelled = Future->new;
    my $seen      = $s->schedule($cancelled);
    $cancelled->cancel;
    $s->wait_idle->get;
    is [ $seen->failure ], ['cancelled'], 'the other way around, it is a failure';
    is $s->count, 0, 'does not prevent the other tasks from being released';
};

subtest 'nothing can settle it' => sub {
    my $s = fc->scheduler_for([]);
    like dies { $s->schedule(Future->done)->await }, qr/such as a task not released by the scheduler/, 'error';
};

done_testing;
