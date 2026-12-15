[![Actions Status](https://github.com/shogo82148/p5-aws-lambda-durable-execution/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/shogo82148/p5-aws-lambda-durable-execution/actions?workflow=test) [![MetaCPAN Release](https://badge.fury.io/pl/AWS-Lambda-DurableExecution.svg)](https://metacpan.org/release/AWS-Lambda-DurableExecution)
# NAME

AWS::Lambda::DurableExecution - AWS Lambda durable functions in Perl.

# SYNOPSIS

Save the following script as `handler.pl`, and set the handler to `handler.handle`.

    use utf8;
    use warnings;
    use strict;
    use AWS::Lambda::DurableExecution;

    my $workflow = durable_execution(sub {
        my ($event, $ctx) = @_;

        # steps checkpoint their results. They don't run again on replay.
        my $order = $ctx->step('create-order', sub {
            return create_order($event->{items});
        });

        # suspend the execution without consuming compute time.
        $ctx->wait('wait-for-shipping', { hours => 1 });

        # wait for an external system to send the result.
        my $approval = $ctx->wait_for_callback('approval', sub {
            my ($callback_id) = @_;
            send_approval_request($order, $callback_id);
        }, { timeout => 24 * 60 * 60 });

        return { order_id => $order->{id}, approval => $approval };
    });
    
    sub handle { $workflow->(@_) }

    1;

# DESCRIPTION

[AWS Lambda durable functions](https://docs.aws.amazon.com/lambda/latest/dg/durable-functions.html)
let you build multi-step workflows that run up to one year.
Durable functions checkpoint the progress, suspend the execution while waiting, and replay from the checkpoints when they are re-invoked.

`durable_execution` wraps your workflow into a Lambda handler.
The workflow receives the input event and an [AWS::Lambda::DurableExecution::Context](https://metacpan.org/pod/AWS%3A%3ALambda%3A%3ADurableExecution%3A%3AContext).
See [AWS::Lambda::DurableExecution::Context](https://metacpan.org/pod/AWS%3A%3ALambda%3A%3ADurableExecution%3A%3AContext) for the available operations:
`step`, `wait`, `create_callback`, `wait_for_callback`, `invoke`, `run_in_child_context`,
`map`, `parallel` and `wait_for_condition`.

## Determinism

Durable functions replay the workflow from the beginning on every invocation.
Completed operations return the checkpointed results without running again.
So the code outside operations must be deterministic.
Put any non-deterministic code (reading the clock, generating random values, calling external APIs) inside a step.

## Requirements

The execution role needs the `lambda:CheckpointDurableExecution` and `lambda:GetDurableExecutionState` permissions
(the `AWSLambdaBasicDurableExecutionRolePolicy` managed policy has them).
The function must be created with the durable configuration.

Durable functions require a qualified function ARN (a version or an alias) to invoke.

## Installation

This module works with the Perl runtime of [AWS::Lambda](https://metacpan.org/pod/AWS%3A%3ALambda).
Pin the version of this distribution in your `cpanfile`, and bundle it with your function.

    requires 'AWS::Lambda::DurableExecution', '== 0.01';

Executions may run up to one year, and they replay the checkpoints recorded by the previous invocations.
A different version of this module may assign different operation IDs or record different checkpoints,
so don't update it while executions of the function are running.
Publish a new version of the function instead.

## Testing

[AWS::Lambda::DurableExecution::Test::LocalRunner](https://metacpan.org/pod/AWS%3A%3ALambda%3A%3ADurableExecution%3A%3ATest%3A%3ALocalRunner) runs the handler in the test process, without AWS.
It keeps the checkpoints in memory, replays the handler like the service does, and skips the waits.

    use Test::More;
    use AWS::Lambda::DurableExecution::Test::LocalRunner;
    require './handler.pl';

    my $runner = AWS::Lambda::DurableExecution::Test::LocalRunner->new(handler => \&handle);
    my $result = $runner->run({ items => ['apple'] });
    is $result->status, 'PENDING'; # waits for the approval

    $runner->send_callback_success(
        callback_id => $runner->open_callback('approval')->callback_id,
        result      => '"approved"',
    );
    $result = $runner->run;
    is $result->status, 'SUCCEEDED';
    is $result->operation('create-order')->status, 'SUCCEEDED';

    done_testing;

[AWS::Lambda::DurableExecution::Test::CloudRunner](https://metacpan.org/pod/AWS%3A%3ALambda%3A%3ADurableExecution%3A%3ATest%3A%3ACloudRunner) runs the same kind of tests against the deployed function.

# FUNCTIONS

## durable\_execution(\\&workflow, %options)

Returns a Lambda handler. The following options are available.

- client

    A client of the durable execution APIs. The default is [AWS::Lambda::DurableExecution::Client](https://metacpan.org/pod/AWS%3A%3ALambda%3A%3ADurableExecution%3A%3AClient).
    [AWS::Lambda::DurableExecution::Test::LocalRunner](https://metacpan.org/pod/AWS%3A%3ALambda%3A%3ADurableExecution%3A%3ATest%3A%3ALocalRunner) can't replace the client given by this option.

# SEE ALSO

- [AWS Lambda durable functions](https://docs.aws.amazon.com/lambda/latest/dg/durable-functions.html)
- [AWS Durable Execution SDK Developer Guide](https://docs.aws.amazon.com/durable-execution/)

# LICENSE

The MIT License (MIT)

Copyright (C) ICHINOSE Shogo.

# AUTHOR

ICHINOSE Shogo <shogo82148@gmail.com>
