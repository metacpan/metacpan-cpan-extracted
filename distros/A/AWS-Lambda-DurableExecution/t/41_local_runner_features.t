use strict;
use warnings;
use utf8;

use Test::More;
use AWS::Lambda::DurableExecution;
use AWS::Lambda::DurableExecution::Retry qw(create_retry_strategy retry_none);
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

subtest 'virtual clock' => sub {
    my $runner = $RUNNER->new(start_time => 1800000000, handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        $ctx->parallel([
            sub { $_[0]->wait('long', { hours => 1 }) },
            sub {
                $_[0]->step('flaky', sub {
                    my $step = shift;
                    die "retry\n" if $step->attempt < 2;
                    return 'ok';
                }, { retry_strategy => create_retry_strategy(max_attempts => 3, initial_delay => 5, jitter => 'none') });
            },
        ]);
        return 'done';
    }));
    is $runner->now, 1800000000;

    my $result = $runner->invoke({});
    is $result->status, 'PENDING';
    is $result->operation('long')->status, 'STARTED';
    is $result->operation('long')->raw->{WaitDetails}{ScheduledEndTimestamp}, (1800000000 + 3600) * 1000;
    is $result->operation('flaky')->status, 'PENDING';
    is $result->operation('flaky')->raw->{StepDetails}{NextAttemptTimestamp}, (1800000000 + 5) * 1000;

    ok $runner->advance_time;
    is $runner->now, 1800000005, 'the retry comes first';
    is $runner->service->operation($result->operation('flaky')->id)->{Status}, 'READY';
    is $runner->service->operation($result->operation('long')->id)->{Status}, 'STARTED', 'the wait is not due yet';

    $result = $runner->invoke;
    is $result->operation('flaky')->status, 'SUCCEEDED';
    is $result->operation('long')->status, 'STARTED';

    $result = $runner->run;
    is $result->status, 'SUCCEEDED';
    is $runner->now, 1800003600;
    is $result->operation('long')->raw->{EndTimestamp}, 1800003600 * 1000;
    ok !$runner->advance_time, 'nothing to advance';
};

subtest 'service limits' => sub {
    my $step_runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        return $ctx->step('large', sub { 'x' x 262144 });
    }));
    my $result;
    capture_stderr { $result = $step_runner->run({}) };
    is $result->status, 'FAILED', 'a step result over 256 KiB';
    like $result->error->message, qr/^InvalidParameterValueException: STEP output payload size must be less than or equal to 262144 bytes\./;
    is $result->error->error_type, 'AWS::Lambda::DurableExecution::Error::Checkpoint';

    my $invoke_runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        return $ctx->invoke('other', 'x' x 1048576);
    }));
    capture_stderr { $result = $invoke_runner->run({}) };
    is $result->status, 'FAILED', 'an invoke input over 1 MiB';
    like $result->error->message, qr/CHAINED_INVOKE input payload size/;

    {
        local $AWS::Lambda::DurableExecution::Test::MemoryService::ERROR_OBJECT_LIMIT = 100;
        my $runner = $RUNNER->new(handler => durable_execution(sub {
            my ($event, $ctx) = @_;
            $ctx->step('broken', sub { die 'x' x 200 }, { retry_strategy => retry_none });
        }));
        capture_stderr { $result = $runner->run({}) };
        is $result->status, 'FAILED', 'a large error object';
        like $result->error->message, qr/Error object size must be less than or equal to 100 bytes/;
    }

    {
        local $AWS::Lambda::DurableExecution::RESPONSE_SIZE_LIMIT = 100;
        local $AWS::Lambda::DurableExecution::Test::MemoryService::EXECUTION_RESULT_LIMIT = 150;
        my $runner = $RUNNER->new(handler => durable_execution(sub { 'x' x 200 }));
        capture_stderr { $result = $runner->run({}) };
        is $result->status, 'FAILED', 'a large execution result';
        like $result->error->message, qr/^ValidationException: .*'updates\.1\.member\.payload'/;
    }
};

subtest 'register_function' => sub {
    my @inputs;
    my $runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        my $tax = $ctx->invoke('tax-function', { price => 100 }, { name => 'tax' });
        my $error = eval { $ctx->invoke('broken-function', {}); 1 } ? undef : $@;
        return { tax => $tax, error => [ ref $error, $error->error_type, $error->message ] };
    }));
    $runner->register_function('tax-function' => sub {
        my ($input) = @_;
        push @inputs, $input;
        return { tax => $input->{price} / 10 };
    });
    $runner->register_function('broken-function' => sub { die "broken\n" });

    my $result = $runner->run({});
    is $result->status, 'SUCCEEDED';
    is $result->invocations, 1, 'the result returns in the same invocation';
    is_deeply $result->result, {
        tax   => { tax => 10 },
        error => [ 'AWS::Lambda::DurableExecution::Error::Invoke', 'Error', 'broken' ],
    };
    is_deeply \@inputs, [ { price => 100 } ];
    is $result->operation('tax')->status, 'SUCCEEDED';
    is_deeply $result->operation('tax')->result, { tax => 10 };

    eval { $runner->register_function('x') };
    like $@, qr/code reference/;
    eval { $runner->register_durable_function('' => sub {}) };
    like $@, qr/function_name is required/;
};

subtest 'register_durable_function' => sub {
    my $pricing = durable_execution(sub {
        my ($event, $ctx) = @_;
        my $price = $ctx->step('lookup', sub { { apple => 100 }->{ $event->{item} } });
        $ctx->wait('cool-down', 60);
        return { item => $event->{item}, price => $price };
    });
    my $runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        my $quote = $ctx->invoke('pricing:live', { item => 'apple' }, { name => 'quote' });
        return $quote;
    }));
    $runner->register_durable_function('pricing:live' => $pricing);

    my $result = $runner->run({});
    is $result->status, 'SUCCEEDED';
    is_deeply $result->result, { item => 'apple', price => 100 };
    is $result->invocations, 1;

    my $invoked = $runner->invoked_runner('quote');
    isa_ok $invoked, $RUNNER;
    is $invoked->service->invocations, 2, 'the invoked function suspended on the wait';
    eval { $runner->invoked_runner('unknown') };
    like $@, qr/no invoke is named 'unknown'/;
};

subtest 'invoked durable function waits for a callback' => sub {
    my $approval = durable_execution(sub {
        my ($event, $ctx) = @_;
        my $answer = $ctx->wait_for_callback('approve', sub {});
        die "rejected\n" if $answer ne 'yes';
        return $answer;
    });
    my $runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        return $ctx->invoke('approval', {}, { name => 'ask' });
    }));
    $runner->register_durable_function(approval => $approval);

    my $result = $runner->run({});
    is $result->status, 'PENDING';
    is $result->operation('ask')->status, 'STARTED';
    my $invoked = $runner->invoked_runner('ask');
    my $callback = $invoked->open_callback('approve');
    ok $callback;
    is scalar($runner->open_callbacks), 0, 'the callback belongs to the invoked function';

    # the outer run doesn't change anything until the test completes the callback.
    $result = $runner->run;
    is $result->status, 'PENDING';

    $invoked->send_callback_success(callback_id => $callback->callback_id, result => 'yes');
    $result = $runner->run;
    is $result->status, 'SUCCEEDED';
    is $result->result, 'yes';

    # failure of the invoked function
    $runner->reset;
    $runner->run({});
    $invoked = $runner->invoked_runner('ask');
    $invoked->send_callback_success(callback_id => $invoked->open_callback('approve')->callback_id, result => 'no');
    capture_stderr { $result = $runner->run };
    is $result->status, 'FAILED';
    is $result->operation('ask')->status, 'FAILED';
    is $result->operation('ask')->error->message, 'rejected';
};

subtest 'nested invoked durable functions' => sub {
    my %runs;
    my $runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        return 'root:' . $ctx->invoke('middle', {}, { name => 'call-middle' });
    }));
    $runner->register_durable_function(middle => durable_execution(sub {
        my ($event, $ctx) = @_;
        $runs{middle}++;
        return 'middle:' . $ctx->invoke('leaf', {}, { name => 'call-leaf' });
    }));
    $runner->register_durable_function(leaf => durable_execution(sub {
        my ($event, $ctx) = @_;
        return 'leaf:' . $ctx->wait_for_callback('approval', sub {});
    }));

    my $result = $runner->run({});
    is $result->status, 'PENDING';
    my $leaf = $runner->invoked_runner('call-middle')->invoked_runner('call-leaf');
    my $callback = $leaf->open_callback('approval');
    ok $callback;

    # the blocked functions are not invoked again.
    is $runner->run->status, 'PENDING';
    is $runs{middle}, 1;

    # completing the callback of the leaf resumes the middle and the root.
    $leaf->send_callback_success(callback_id => $callback->callback_id, result => 'ok');
    $result = $runner->run;
    is $result->status, 'SUCCEEDED';
    is $result->result, 'root:middle:leaf:ok';
    is $runs{middle}, 2;
};

subtest 'max_invoke_depth' => sub {
    my $recursive;
    $recursive = durable_execution(sub {
        my ($event, $ctx) = @_;
        return $ctx->invoke('recursive', {});
    });
    my $runner = $RUNNER->new(handler => $recursive, max_invoke_depth => 3);
    $runner->register_durable_function(recursive => $recursive);
    eval { $runner->run({}) };
    like $@, qr/nested deeper than max_invoke_depth \(3\)/;
    undef $recursive;
};

subtest 'on_callback' => sub {
    my $handler = durable_execution(sub {
        my ($event, $ctx) = @_;
        my $first = $ctx->wait_for_callback('first', sub {});
        my $callback = $ctx->create_callback('second');
        my $second = eval { $callback->result } // "error: $@";
        return [ $first, $second ];
    });

    my @seen;
    my $runner = $RUNNER->new(handler => $handler);
    $runner->on_callback(first => sub {
        my ($callback) = @_;
        push @seen, $callback->callback_id;
        return (result => 'one');
    });
    $runner->on_callback(second => sub { return (result => 'two') });
    my $result = $runner->run({});
    is $result->status, 'SUCCEEDED';
    is_deeply $result->result, ['one', 'two'];
    is scalar @seen, 1;

    $runner = $RUNNER->new(handler => $handler);
    $runner->on_callback(first => sub { (result => 'one') });
    $runner->on_callback(second => sub { (error => { ErrorType => 'No', ErrorMessage => 'denied' }) });
    $result = $runner->run({});
    is_deeply $result->result, ['one', 'error: denied'];

    $runner = $RUNNER->new(handler => $handler);
    $runner->on_callback(first => sub { (result => 'one') });
    $runner->on_callback(second => sub { (timeout => 1) });
    $result = $runner->run({});
    like $result->result->[1], qr/TIMED_OUT/;

    # an empty reply leaves the callback open, and the handler is not called again.
    my $calls = 0;
    $runner = $RUNNER->new(handler => $handler);
    $runner->on_callback(first => sub { $calls++; return });
    $result = $runner->run({});
    is $result->status, 'PENDING';
    $result = $runner->run;
    is $result->status, 'PENDING';
    is $calls, 1;
    $runner->send_callback_success(callback_id => $runner->open_callback('first')->callback_id, result => 'manual');
    $runner->on_callback(second => sub { (result => 'auto') });
    $result = $runner->run;
    is_deeply $result->result, ['manual', 'auto'];

    $runner = $RUNNER->new(handler => $handler);
    $runner->on_callback(first => sub { (foo => 1) });
    eval { $runner->run({}) };
    like $@, qr/must return result, error or timeout/;
    eval { $runner->on_callback(first => 'x') };
    like $@, qr/code reference/;
};

subtest 'on_callback applies to invoked durable functions' => sub {
    my $runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        return $ctx->invoke('approval', {});
    }));
    $runner->register_durable_function(approval => durable_execution(sub {
        my ($event, $ctx) = @_;
        return $ctx->wait_for_callback('approve', sub {});
    }));
    $runner->on_callback(approve => sub { (result => 'auto') });
    my $result = $runner->run({});
    is $result->status, 'SUCCEEDED';
    is $result->result, 'auto';
};

subtest 'signature and format_tree' => sub {
    my $runner = $RUNNER->new(handler => durable_execution(sub {
        my ($event, $ctx) = @_;
        $ctx->step('create-order', sub { 1 });
        $ctx->step('flaky', sub {
            die "temporary\n" if $_[0]->attempt < 2;
            return 1;
        }, { retry_strategy => create_retry_strategy(max_attempts => 2, initial_delay => 1, jitter => 'none') });
        $ctx->wait_for_callback('approval', sub {});
        $ctx->step(sub { 1 });
        return 1;
    }));
    my $result = $runner->run({});
    is_deeply $result->signature, [
        { type => 'STEP', sub_type => 'Step', name => 'create-order', status => 'SUCCEEDED' },
        { type => 'STEP', sub_type => 'Step', name => 'flaky', status => 'SUCCEEDED' },
        { type => 'CONTEXT', sub_type => 'WaitForCallback', name => 'approval', status => 'STARTED' },
        { type => 'CALLBACK', sub_type => 'Callback', name => 'approval create callback id', status => 'STARTED' },
        { type => 'STEP', sub_type => 'Step', name => 'approval submitter', status => 'SUCCEEDED' },
    ];
    is $result->format_tree, <<'EOS';
create-order [STEP/Step] SUCCEEDED
flaky [STEP/Step] SUCCEEDED attempt=1 error=Error: temporary
approval [CONTEXT/WaitForCallback] STARTED
  approval create callback id [CALLBACK/Callback] STARTED
  approval submitter [STEP/Step] SUCCEEDED
EOS

    $runner->send_callback_success(callback_id => $runner->open_callback('approval')->callback_id, result => 'ok');
    $result = $runner->run;
    is $result->signature->[-1]{name}, undef, 'unnamed step';
    like $result->format_tree, qr/^\(unnamed\) \[STEP\/Step\] SUCCEEDED$/m;
};

done_testing;
