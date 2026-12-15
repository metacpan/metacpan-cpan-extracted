use strict;
use warnings;
use utf8;

use Test::More;
use AWS::Lambda::DurableExecution;
use AWS::Lambda::DurableExecution::Retry qw(create_retry_strategy retry_none);
use AWS::Lambda::DurableExecution::BatchResult;
use AWS::Lambda::DurableExecution::Test::LocalRunner;

my $RUNNER = 'AWS::Lambda::DurableExecution::Test::LocalRunner';

sub capture_stderr(&) {
    my $code = shift;
    my $buf = '';
    open my $fh, '>', \$buf or die $!;
    local *STDERR = $fh;
    $code->();
    close $fh;
    return $buf;
}

# the handler in the same form as handler.pl
my $order_workflow = durable_execution(sub {
    my ($event, $ctx) = @_;
    my $order = $ctx->step('create-order', sub { { id => 42, items => $event->{items} } });
    $ctx->wait('wait-for-shipping', { hours => 1 });
    my $approval = $ctx->wait_for_callback('approval', sub {
        my ($callback_id) = @_;
        # send the callback id to the approver here.
    }, { timeout => 3600 });
    return { order_id => $order->{id}, approval => $approval };
});
sub handle { $order_workflow->(@_) }

subtest 'run a workflow' => sub {
    my $runner = $RUNNER->new(handler => \&handle);
    my $result = $runner->run({ items => ['apple'] });
    is $result->status, 'PENDING', 'waits for the callback';
    ok !$result->cap_reached;
    is $result->result, undef;
    is $result->error, undef;

    my $order = $result->operation('create-order');
    is $order->type, 'STEP';
    is $order->sub_type, 'Step';
    is $order->status, 'SUCCEEDED';
    is_deeply $order->result, { id => 42, items => ['apple'] };
    is $order->raw_result, '{"id":42,"items":["apple"]}';
    is $order->attempt, 0;
    is $order->parent, undef;

    my $wait = $result->operation('wait-for-shipping');
    is $wait->type, 'WAIT';
    is $wait->status, 'SUCCEEDED', 'the wait elapsed';
    is $wait->wait_seconds, 3600;

    my @callbacks = $runner->open_callbacks;
    is scalar @callbacks, 1;
    my $callback = $runner->open_callback('approval');
    is $callback->type, 'CALLBACK';
    is $callback->callback_id, $callbacks[0]->callback_id;
    is $callback->parent->name, 'approval', 'wait_for_callback runs in a child context';
    is $callback->parent->sub_type, 'WaitForCallback';
    is_deeply $callback->callback_options, { TimeoutSeconds => 3600 };
    is $runner->open_callback('unknown'), undef;

    $runner->send_callback_heartbeat(callback_id => $callback->callback_id);
    $runner->send_callback_success(callback_id => $callback->callback_id, result => '{"approved":true}');
    is scalar($runner->open_callbacks), 0;

    my $invocations = $result->invocations;
    $result = $runner->run;
    is $result->status, 'SUCCEEDED';
    # wait_for_callback returns the raw payload by default.
    is_deeply $result->result, { order_id => 42, approval => '{"approved":true}' };
    is $result->raw_result, '{"approval":"{\\"approved\\":true}","order_id":42}';
    is $result->invocations, $invocations + 1;

    # the result is a snapshot
    is $callback->status, 'STARTED';
    is $result->operation('approval')->status, 'SUCCEEDED';

    eval { $runner->run };
    like $@, qr/already completed with SUCCEEDED/;

    $runner->reset;
    $result = $runner->run({ items => ['banana'] });
    is $result->status, 'PENDING', 'reset starts a new execution';
    is_deeply $result->operation('create-order')->result->{items}, ['banana'];
};

subtest 'event' => sub {
    my $runner = $RUNNER->new(handler => \&handle);
    my $result = $runner->run;
    is_deeply $result->operation('create-order')->result, { id => 42, items => undef }, 'the default event is {}';

    eval { $runner->run({ items => [] }) };
    like $@, qr/already started/;
};

subtest 'callback failure' => sub {
    my $runner = $RUNNER->new(handler => \&handle);
    $runner->run({});
    my $callback = $runner->open_callback('approval');
    $runner->send_callback_failure(callback_id => $callback->callback_id, error => {
        ErrorType    => 'Rejected',
        ErrorMessage => 'not approved',
    });
    my $result;
    capture_stderr { $result = $runner->run };
    is $result->status, 'FAILED';
    is $result->result, undef;
    is $result->error->error_type, 'AWS::Lambda::DurableExecution::Error::Callback';
    is $result->error->message, 'not approved';
    is $result->operation('approval')->status, 'FAILED';
    is $result->operation('approval create callback id')->error->error_type, 'Rejected';

    eval { $runner->send_callback_success(callback_id => $callback->callback_id, result => '1') };
    like $@, qr/already completed/;
    eval { $runner->send_callback_heartbeat(callback_id => 'unknown') };
    like $@, qr/not found/;
    eval { $runner->send_callback_success(result => '1') };
    like $@, qr/callback_id is required/;
};

subtest 'callback timeout' => sub {
    my $runner = $RUNNER->new(handler => \&handle);
    $runner->run({});
    $runner->timeout_callback(callback_id => $runner->open_callback('approval')->callback_id);
    my $result;
    capture_stderr { $result = $runner->run };
    is $result->status, 'FAILED';
    is $result->operation('approval create callback id')->status, 'TIMED_OUT';
    like $result->error->message, qr/TIMED_OUT/;
};

subtest 'step retries' => sub {
    my @attempts;
    my $handler = durable_execution(sub {
        my ($event, $ctx) = @_;
        return $ctx->step('flaky', sub {
            my $step = shift;
            push @attempts, $step->attempt;
            die "temporary error\n" if $step->attempt < 3;
            return 'ok';
        }, {
            retry_strategy => create_retry_strategy(max_attempts => 5, initial_delay => 1, jitter => 'none'),
        });
    });
    my $runner = $RUNNER->new(handler => $handler);

    my $result = $runner->invoke({});
    is $result->status, 'PENDING', 'invoke runs the handler once';
    is $result->operation('flaky')->status, 'PENDING';
    is $result->operation('flaky')->attempt, 1;
    is $result->operation('flaky')->error->message, 'temporary error';
    is $result->invocations, 1;

    ok $runner->advance_time;
    ok !$runner->advance_time, 'nothing to advance';
    $result = $runner->invoke;
    is $result->status, 'PENDING';
    is_deeply \@attempts, [1, 2];

    $result = $runner->run;
    is $result->status, 'SUCCEEDED';
    is $result->result, 'ok';
    is_deeply \@attempts, [1, 2, 3];
    is $result->invocations, 3;
    is $result->operation('flaky')->attempt, 2;
};

subtest 'step failure' => sub {
    my $runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        $ctx->step('broken', sub { die "broken\n" }, { retry_strategy => retry_none });
    }));
    my $result;
    my $stderr = capture_stderr { $result = $runner->run({}) };
    is $result->status, 'FAILED';
    like $result->error->message, qr/broken/;
    is $result->operation('broken')->status, 'FAILED';
    is $result->operation('broken')->error->message, 'broken';
    like $stderr, qr/broken/;
};

subtest 'chained invokes' => sub {
    my $runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        my $user = $ctx->invoke('user-function:live', { id => 1 }, { name => 'fetch-user' });
        my $price = $ctx->invoke('price-function:live', { item => 'apple' });
        return { user => $user, price => $price };
    }));

    my $result = $runner->run({});
    is $result->status, 'PENDING';
    my ($invoke) = $runner->open_invokes;
    is $invoke->name, 'fetch-user';
    is $invoke->function_name, 'user-function:live';
    is_deeply $invoke->input, { id => 1 };
    is $invoke->raw_input, '{"id":1}';
    $runner->complete_invoke('fetch-user', result => '{"name":"perl"}');

    $result = $runner->run;
    is $result->status, 'PENDING';
    ($invoke) = $runner->open_invokes;
    is $invoke->name, undef;
    eval { $runner->complete_invoke('fetch-user', result => '1') };
    like $@, qr/no open invoke is named 'fetch-user'/;
    $runner->complete_invoke('price-function:live', result => '100'); # by the function name

    $result = $runner->run;
    is $result->status, 'SUCCEEDED';
    is_deeply $result->result, { user => { name => 'perl' }, price => 100 };
    is_deeply [ map { $_->status } $result->operations(type => 'CHAINED_INVOKE') ], ['SUCCEEDED', 'SUCCEEDED'];
};

subtest 'chained invoke failures' => sub {
    my $handler = durable_execution(sub {
        my ($event, $ctx) = @_;
        my $r = eval { $ctx->invoke('other', {}, { name => 'call' }) };
        return $@ ? { error => ref($@), type => $@->error_type, message => $@->message } : $r;
    });

    my %cases = (
        fail_invoke    => [ { error => { ErrorType => 'Boom', ErrorMessage => 'boom' } }, 'FAILED', 'boom' ],
        timeout_invoke => [ {}, 'TIMED_OUT', 'the invocation of other is TIMED_OUT' ],
        stop_invoke    => [ {}, 'STOPPED', 'the invocation of other is STOPPED' ],
    );
    for my $method (sort keys %cases) {
        my ($args, $status, $message) = @{ $cases{$method} };
        my $runner = $RUNNER->new(handler => $handler);
        $runner->run({});
        $runner->$method('call', %$args);
        my $result = $runner->run;
        is $result->status, 'SUCCEEDED', $method;
        is $result->result->{error}, 'AWS::Lambda::DurableExecution::Error::Invoke';
        is $result->result->{message}, $message;
        is $result->operation('call')->status, $status;
    }
};

subtest 'operations' => sub {
    my $runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        my $batch = $ctx->map('double', [1, 2, 3], sub {
            my ($child, $item, $index) = @_;
            return $child->step('calc', sub { $item * 2 });
        });
        $ctx->run_in_child_context('child', sub {
            my $child = shift;
            $child->step('inner', sub { 'x' });
        });
        $ctx->step(sub { 'anonymous' });
        return [ $batch->get_results ];
    }));
    my $result = $runner->run({});
    is $result->status, 'SUCCEEDED';
    is_deeply $result->result, [2, 4, 6];

    my $map = $result->operation('double');
    is $map->sub_type, 'Map';
    my $batch = AWS::Lambda::DurableExecution::BatchResult->from_hash($map->result);
    is_deeply [ $batch->get_results ], [2, 4, 6];
    my @iterations = $map->children;
    is scalar @iterations, 3;
    is_deeply [ map { $_->sub_type } @iterations ], [ ('MapIteration') x 3 ];
    is_deeply [ map { ($_->children)[0]->result } @iterations ], [2, 4, 6];

    eval { $result->operation('calc') };
    like $@, qr/there are 3 operations named 'calc'/;
    is $result->operation('calc', 1)->result, 4;
    is $result->operation('calc', 3), undef;
    is $result->operation('unknown'), undef;

    is $result->operation('inner')->parent->name, 'child';
    is_deeply [ map { $_->name } $result->operations(parent_id => undef) ], ['double', 'child', undef];
    is_deeply [ map { $_->result } $result->operations(type => 'STEP', name => 'calc') ], [2, 4, 6];
    is scalar($result->operations(sub_type => 'RunInChildContext')), 1;
    eval { $result->operations(unknown => 1) };
    like $@, qr/unknown condition/;

    is $result->operation_by_index(0)->name, 'double';
    my $last = ($result->operations)[-1];
    is $last->result, 'anonymous';
    is $result->operation_by_id($last->id)->result, 'anonymous';
    is $result->operation_by_id('unknown'), undef;
    ok $last->is_terminal;
    is $last->raw->{Id}, $last->id;
};

subtest 'max_invocations' => sub {
    my $runner = $RUNNER->new(max_invocations => 3, handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        $ctx->wait(1) for 1 .. 10;
        return 'done';
    }));
    my $result = $runner->run({});
    is $result->status, 'PENDING';
    ok $result->cap_reached;
    is $result->invocations, 3;

    $result = $runner->run;
    ok $result->cap_reached;
    is $result->invocations, 6;

    eval { $RUNNER->new(handler => sub {}, max_invocations => 0) };
    like $@, qr/max_invocations/;
    eval { $RUNNER->new };
    like $@, qr/handler is required/;
};

subtest 'large result' => sub {
    local $AWS::Lambda::DurableExecution::RESPONSE_SIZE_LIMIT = 100;
    my $runner = $RUNNER->new(handler => durable_execution(sub { 'x' x 200 }));
    my $result = $runner->run({});
    is $result->status, 'SUCCEEDED';
    is $result->output->{Result}, '', 'the result is checkpointed';
    is $result->result, 'x' x 200;
};

subtest 'lambda_context' => sub {
    my $context = { function_name => 'test' };
    my $got;
    my $runner = $RUNNER->new(lambda_context => $context, handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        $got = $ctx->lambda_context;
        return 1;
    }));
    $runner->run({});
    is $got, $context;
};

subtest 'the client is restored' => sub {
    my $runner = $RUNNER->new(handler => \&handle);
    $runner->run({});
    is $AWS::Lambda::DurableExecution::CLIENT, undef;
    ok scalar(grep { $_->{method} eq 'checkpoint' } @{ $runner->service->calls }), 'the service received the checkpoints';
};

done_testing;
