use strict;
use warnings;
use utf8;

use Test::More;
use JSON::XS ();
use AWS::Lambda::DurableExecution;
use AWS::Lambda::DurableExecution::Retry qw(create_retry_strategy retry_none);
use AWS::Lambda::DurableExecution::Test::LocalRunner;
use AWS::Lambda::DurableExecution::Test::History qw(operations_from_events);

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

sub two_steps {
    my $calls = shift;
    return durable_execution(sub {
        my ($event, $ctx) = @_;
        my $a = $ctx->step('first', sub { $calls->{first}++; 1 });
        my $b = $ctx->step('second', sub { $calls->{second}++; 2 });
        return $a + $b;
    });
}

subtest 'revoke_token_after' => sub {
    my %calls;
    my $runner = $RUNNER->new(handler => two_steps(\%calls));
    $runner->revoke_token_after(1);
    my $result = $runner->run({});
    is $result->status, 'SUCCEEDED';
    is $result->result, 3;
    is $result->invocations, 2, 'the service invokes the handler again';
    is_deeply \%calls, { first => 1, second => 1 }, 'the first checkpoint was accepted';

    eval { $runner->revoke_token_after(0) };
    like $@, qr/positive integer/;
};

subtest 'retryable checkpoint failures' => sub {
    my %calls;
    my $runner = $RUNNER->new(handler => two_steps(\%calls));
    $runner->fail_checkpoints(1, retryable => 1);

    my $result = $runner->invoke({});
    is $result->status, 'PENDING', 'the invocation failed';
    my ($invocation) = $result->events('InvocationCompleted');
    is $invocation->{InvocationCompletedDetails}{Error}{Payload}{ErrorType}, 'AWS::Lambda::DurableExecution::Error::Checkpoint';
    like $invocation->{InvocationCompletedDetails}{Error}{Payload}{ErrorMessage}, qr/ServiceException/;

    $result = $runner->run;
    is $result->status, 'SUCCEEDED', 'Lambda retries the invocation';
    is $result->invocations, 2;
    is_deeply \%calls, { first => 2, second => 1 }, 'the first step ran again';

    # run retries without the test
    %calls = ();
    $runner = $RUNNER->new(handler => two_steps(\%calls));
    $runner->fail_checkpoints(2, after => 1, retryable => 1);
    $result = $runner->run({});
    is $result->status, 'SUCCEEDED';
    is $result->invocations, 3;
    is_deeply \%calls, { first => 1, second => 3 };
};

subtest 'non-retryable checkpoint failures' => sub {
    my %calls;
    my $runner = $RUNNER->new(handler => two_steps(\%calls));
    $runner->fail_checkpoints(1, after => 1);
    my $result;
    capture_stderr { $result = $runner->run({}) };
    is $result->status, 'FAILED';
    like $result->error->message, qr/^InvalidParameterValueException: a simulated checkpoint failure/;
    is $result->operation('first')->status, 'SUCCEEDED';
    is $result->operation('second'), undef;

    eval { $runner->fail_checkpoints(0) };
    like $@, qr/positive integer/;
    eval { $runner->fail_checkpoints(1, after => -1) };
    like $@, qr/non-negative integer/;
};

subtest 'lose_checkpoint' => sub {
    my %calls;
    my $runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        my $a = $ctx->step('first', sub { ++$calls{first} });
        $ctx->wait('pause', 10);
        return $a;
    }));
    my $result = $runner->invoke({});
    is $result->status, 'PENDING';
    $runner->lose_checkpoint('first');
    $result = $runner->run;
    is $result->status, 'SUCCEEDED';
    is $result->result, 2, 'the step ran again';
    is $calls{first}, 2;

    eval { $runner->lose_checkpoint('unknown') };
    like $@, qr/no operation is named 'unknown'/;
};

subtest 'reset_checkpoint_to_started' => sub {
    my $calls = 0;
    my $runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        my $r = eval {
            $ctx->step('charge', sub { $calls++; 'charged' }, { semantics => 'at-most-once', retry_strategy => retry_none });
        };
        $r //= 'error: ' . $@->error_type;
        $ctx->wait('pause', 10);
        return $r;
    }));
    my $result = $runner->invoke({});
    is $result->status, 'PENDING';
    is $result->operation('charge')->status, 'SUCCEEDED';
    $runner->reset_checkpoint_to_started('charge');
    $result = $runner->run;
    is $result->status, 'SUCCEEDED';
    is $result->result, 'error: AWS::Lambda::DurableExecution::Error::StepInterrupted', 'the at-most-once step is not run again';
    is $calls, 1;
    is $result->operation('charge')->status, 'FAILED';
};

subtest 'invoked functions retry failed invocations' => sub {
    my $runner = $RUNNER->new(max_invocations => 2, handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        return 'root:' . $ctx->invoke('child', {}, { name => 'call' });
    }));
    $runner->register_durable_function(child => durable_execution(sub {
        my ($event, $ctx) = @_;
        return 'child:' . $ctx->wait_for_callback('approval', sub {});
    }));
    my $result = $runner->run({});
    is $result->status, 'PENDING';
    my $child = $runner->invoked_runner('call');
    $child->send_callback_success(callback_id => $child->open_callback('approval')->callback_id, result => 'ok');

    # the failures use up max_invocations of the child.
    $child->fail_checkpoints(2, retryable => 1);
    is $runner->run->status, 'PENDING';

    $result = $runner->run;
    is $result->status, 'SUCCEEDED', 'the child is invoked again';
    is $result->result, 'root:child:ok';
};

subtest 'history events of a lost operation' => sub {
    my $runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        my $r = $ctx->step('charge', sub { 'charged' }, { semantics => 'at-most-once', retry_strategy => retry_none });
        $ctx->wait('pause', 10);
        return $r;
    }));
    my $result = $runner->invoke({});
    is $result->operation('charge')->status, 'SUCCEEDED';
    $runner->lose_checkpoint('charge');
    $runner->advance_time;
    $runner->revoke_token_after(1); # the invocation ends after the step starts again.
    $result = $runner->invoke;
    my $charge = $result->operation('charge');
    is $charge->status, 'STARTED';

    my ($from_events) = grep { $_->{Id} eq $charge->id } operations_from_events($result->events);
    is $from_events->{Status}, 'STARTED';
    is $from_events->{StartTimestamp}, $charge->raw->{StartTimestamp}, 'the start of the new operation';
    ok !exists $from_events->{EndTimestamp}, 'the end of the lost operation is cleared';
    ok !exists $from_events->{StepDetails}{Result}, 'the result of the lost operation is cleared';
};

subtest 'history events' => sub {
    my $runner = $RUNNER->new(start_time => 1800000000, execution_timeout => 900, handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        my $a = $ctx->step('flaky', sub {
            die "temporary\n" if $_[0]->attempt < 2;
            return 'ok';
        }, { retry_strategy => create_retry_strategy(max_attempts => 2, initial_delay => 5, jitter => 'none') });
        $ctx->wait('pause', 60);
        my $answer = $ctx->wait_for_callback('approval', sub {}, { timeout => 3600 });
        my $quote = $ctx->invoke('pricing', { item => 'apple' }, { name => 'quote' });
        return { a => $a, answer => $answer, quote => $quote };
    }));
    $runner->on_callback(approval => sub { (result => 'yes') });
    $runner->register_function(pricing => sub { 100 });
    my $result = $runner->run({ x => 1 });
    is $result->status, 'SUCCEEDED';

    my @types = map { $_->{EventType} } $result->events;
    is_deeply \@types, [qw(
        ExecutionStarted
        StepStarted StepFailed InvocationCompleted
        StepStarted StepSucceeded WaitStarted InvocationCompleted
        WaitSucceeded ContextStarted CallbackStarted StepStarted StepSucceeded InvocationCompleted
        CallbackSucceeded ContextSucceeded ChainedInvokeStarted ChainedInvokeSucceeded InvocationCompleted
        ExecutionSucceeded
    )] or diag explain \@types;
    is_deeply [ map { $_->{EventId} } $result->events ], [ 1 .. scalar @types ];

    my @events = $result->events;
    is_deeply $events[0]{ExecutionStartedDetails}, {
        Input            => { Payload => '{"x":1}', Truncated => JSON::XS::false },
        ExecutionTimeout => 900,
    };
    is $events[0]{Id}, 'exec-id';
    is $events[0]{Name}, 'exec-name', 'the name of the execution, the same as the service';
    is $events[0]{EventTimestamp}, 1800000000;
    my ($failed) = $result->events('StepFailed');
    is $failed->{Name}, 'flaky';
    is_deeply $failed->{StepFailedDetails}{RetryDetails}, { CurrentAttempt => 1, NextAttemptDelaySeconds => 5 };
    is $failed->{StepFailedDetails}{Error}{Payload}{ErrorMessage}, 'temporary';
    my ($wait) = $result->events('WaitStarted');
    is_deeply $wait->{WaitStartedDetails}, { Duration => 60, ScheduledEndTimestamp => 1800000065 };
    my ($callback) = $result->events('CallbackStarted');
    is $callback->{CallbackStartedDetails}{Timeout}, 3600;
    ok $callback->{CallbackStartedDetails}{CallbackId};
    is $callback->{ParentId}, $result->operation('approval')->id;
    my ($invoke) = $result->events('ChainedInvokeStarted');
    is_deeply $invoke->{ChainedInvokeStartedDetails}, {
        FunctionName => 'pricing',
        Input        => { Payload => '{"item":"apple"}', Truncated => JSON::XS::false },
    };
    my ($succeeded) = $result->events('ExecutionSucceeded');
    is_deeply $succeeded->{ExecutionSucceededDetails}{Result},
        { Payload => $result->raw_result, Truncated => JSON::XS::false },
        'the service always tells whether the payload is truncated';
    is $succeeded->{Name}, 'exec-name';
    is scalar($result->events('InvocationCompleted')), $result->invocations;

    # the operations built from the events are the same as the operations of the service.
    my @from_events = operations_from_events($result->events);
    my @expected = map { $_->raw } $result->operations;
    is scalar @from_events, scalar @expected;
    for my $i (0 .. $#expected) {
        my ($got, $want) = ($from_events[$i], $expected[$i]);
        my $key = { STEP => 'StepDetails', WAIT => 'WaitDetails', CALLBACK => 'CallbackDetails', CHAINED_INVOKE => 'ChainedInvokeDetails', CONTEXT => 'ContextDetails' }->{ $want->{Type} };
        is_deeply
            [ @$got{qw(Id Type SubType Name Status ParentId StartTimestamp EndTimestamp)}, @{ $got->{$key} // {} }{qw(Result Error CallbackId ScheduledEndTimestamp)} ],
            [ @$want{qw(Id Type SubType Name Status ParentId StartTimestamp EndTimestamp)}, @{ $want->{$key} // {} }{qw(Result Error CallbackId ScheduledEndTimestamp)} ],
            "operation $i (" . ($want->{Name} // '') . ')';
    }
};

subtest 'history events of failures' => sub {
    my $runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        my $r = eval { $ctx->wait_for_callback('approval', sub {}) };
        eval { $ctx->invoke('other', {}, { name => 'call' }) };
        $ctx->step('broken', sub { die "broken\n" }, { retry_strategy => retry_none });
    }));
    $runner->on_callback(approval => sub { (timeout => 1) });
    $runner->run({});
    $runner->fail_invoke('call', error => { ErrorType => 'Boom', ErrorMessage => 'boom' });
    my $result;
    capture_stderr { $result = $runner->run };
    is $result->status, 'FAILED';
    my %types = map { $_->{EventType} => $_ } $result->events;
    ok $types{CallbackTimedOut};
    ok $types{ContextFailed};
    is $types{ChainedInvokeFailed}{ChainedInvokeFailedDetails}{Error}{Payload}{ErrorType}, 'Boom';
    is $types{StepFailed}{StepFailedDetails}{Error}{Payload}{ErrorMessage}, 'broken';
    ok !exists $types{StepFailed}{StepFailedDetails}{RetryDetails}{NextAttemptDelaySeconds};
    like $types{ExecutionFailed}{ExecutionFailedDetails}{Error}{Payload}{ErrorMessage}, qr/broken/;

    my @from_events = operations_from_events($result->events);
    is_deeply [ map { $_->{Status} } @from_events ], [ map { $_->status } $result->operations ];
};

subtest 'start, wait_for_callback and wait_for_result' => sub {
    my $runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        my $order = $ctx->step('create-order', sub { $event->{id} });
        my $approval = $ctx->wait_for_callback('approval', sub {});
        return "$order:$approval";
    }));
    eval { $runner->wait_for_result };
    like $@, qr/not started/;

    my $arn = $runner->start({ id => 42 });
    is $arn, $runner->execution_arn;
    eval { $runner->start({}) };
    like $@, qr/already started/;

    my $callback = $runner->wait_for_callback('approval');
    is $callback->type, 'CALLBACK';
    is $runner->wait_for_callback('approval')->callback_id, $callback->callback_id, 'already waiting';
    $runner->send_callback_success(callback_id => $callback->callback_id, result => 'yes');
    my $result = $runner->wait_for_result;
    is $result->status, 'SUCCEEDED';
    is $result->result, '42:yes';
    is $runner->wait_for_result, $result, 'the completed result';

    eval { $runner->wait_for_callback('approval') };
    like $@, qr/already completed/;

    $runner->reset;
    $runner->start({ id => 1 });
    eval { $runner->wait_for_callback('unknown') };
    like $@, qr/doesn't wait for the callback named 'unknown' \(status: PENDING\)/;
};

done_testing;
