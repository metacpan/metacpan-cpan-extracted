use strict;
use warnings;
use utf8;

use Test::More;
use Test::TCP;
use HTTP::Server::PSGI;
use JSON::XS qw(decode_json encode_json);
use AWS::Lambda::DurableExecution;
use AWS::Lambda::DurableExecution::Retry qw(retry_none);
use AWS::Lambda::DurableExecution::Client;
use AWS::Lambda::DurableExecution::Test::LocalRunner;
use AWS::Lambda::DurableExecution::Test::CloudRunner;

my $CLOUD = 'AWS::Lambda::DurableExecution::Test::CloudRunner';

# the functions deployed on the fake Lambda.
my %FUNCTIONS = (
    'order:live' => durable_execution(sub {
        my ($event, $ctx) = @_;
        my $order = $ctx->step('create-order', sub { { id => $event->{id} } });
        $ctx->wait('pause', 60);
        my $approval = $ctx->wait_for_callback('approval', sub {}, { timeout => 3600 });
        return { order => $order, approval => $approval };
    }),
    'big:live' => durable_execution(sub {
        my ($event, $ctx) = @_;
        my $big = $ctx->step('big', sub { 'x' x 200 });
        $ctx->step('small', sub { 'ok' });
        return $big;
    }),
    'broken:live' => durable_execution(sub {
        my ($event, $ctx) = @_;
        $ctx->step('broken', sub { die "broken\n" }, { retry_strategy => retry_none });
    }),
);

# A fake Lambda API. It runs the functions with LocalRunner.
# An execution runs when GetDurableExecution is called, and the call returns RUNNING once,
# so that the runner polls.
# the history truncates the payloads larger than this.
my $MAX_PAYLOAD = 100;

sub truncate_payloads {
    my $data = shift;
    if (ref $data eq 'HASH') {
        if (defined $data->{Payload} && !ref $data->{Payload} && length $data->{Payload} > $MAX_PAYLOAD) {
            return { Payload => substr($data->{Payload}, 0, $MAX_PAYLOAD), Truncated => JSON::XS::true };
        }
        return { map { $_ => truncate_payloads($data->{$_}) } keys %$data };
    }
    return [ map { truncate_payloads($_) } @$data ] if ref $data eq 'ARRAY';
    return $data;
}

sub fake_lambda {
    my %executions;
    my $seq = 0;
    my $json = JSON::XS->new->utf8->canonical;
    my $respond = sub {
        my ($status, $body, @headers) = @_;
        return [$status, ['Content-Type' => 'application/json', @headers], [ $json->encode($body) ]];
    };
    return sub {
        my $env = shift;
        my $path = $env->{PATH_INFO};
        my %query = map { split /=/, $_, 2 } split /&/, $env->{QUERY_STRING} // '';
        my $body = '';
        $env->{'psgi.input'}->read($body, $env->{CONTENT_LENGTH} // 0);
        local *STDERR;
        open STDERR, '>', \my $stderr;

        if ($env->{REQUEST_METHOD} eq 'POST' && $path =~ m{\A/2015-03-31/functions/(.+)/invocations\z}) {
            my $name = $1;
            my $handler = $FUNCTIONS{$name};
            return $respond->(404, { message => "Function not found: $name" }, 'X-Amzn-ErrorType' => 'ResourceNotFoundException')
                unless $handler || $name eq 'not-durable:live';
            return [202, [], ['']] unless $handler;
            return $respond->(400, { message => 'async only' }) unless ($env->{HTTP_X_AMZ_INVOCATION_TYPE} // '') eq 'Event';
            return $respond->(403, { message => 'x-amz-invocation-type is not signed' })
                unless ($env->{HTTP_AUTHORIZATION} // '') =~ /SignedHeaders=[^,]*\bx-amz-invocation-type\b/;
            $seq++;
            my $execution_name = $env->{HTTP_X_AMZ_DURABLE_EXECUTION_NAME} // "exec-$seq";
            my $arn = "arn:aws:lambda:us-east-1:123456789012:function:$name/durable-execution/$execution_name/id-$seq";
            if (!$executions{$arn}) {
                my $runner = AWS::Lambda::DurableExecution::Test::LocalRunner->new(handler => $handler, arn => $arn);
                $runner->start(decode_json($body));
                # the executions named paused-* are paused twice after the first invocation.
                # the executions named hidden-* are not found by the first two requests,
                # and the executions named never-* are never found,
                # as the service creates the execution after the asynchronous invocation returns.
                my $hidden = $execution_name =~ /\Ahidden/ ? 2 : $execution_name =~ /\Anever/ ? 1e9 : 0;
                $executions{$arn} = { runner => $runner, polled => 0, hidden => $hidden, paused => ($execution_name =~ /\Apaused/ ? 2 : 0) };
            }
            return [202, ['X-Amz-Durable-Execution-Arn' => $arn], ['']];
        }

        my $not_found = sub {
            return $respond->(404, { message => 'Durable Execution does not exist' }, 'X-Amzn-ErrorType' => 'ResourceNotFoundException');
        };
        if ($env->{REQUEST_METHOD} eq 'GET' && $path =~ m{\A/2025-12-01/durable-executions/(.+?)(?:/history)?\z}) {
            my $execution = $executions{$1} or return $not_found->();
            if ($execution->{hidden} > 0) {
                $execution->{hidden}--;
                return $not_found->();
            }
        }

        if ($env->{REQUEST_METHOD} eq 'GET' && $path =~ m{\A/2025-12-01/durable-executions/(.+)/history\z}) {
            my $execution = $executions{$1} or return $respond->(404, { message => 'not found' });
            return $respond->(400, { message => 'IncludeExecutionData' }) unless ($query{IncludeExecutionData} // '') eq 'true';
            my $events = truncate_payloads($execution->{runner}->service->events);
            my $marker = $query{Marker} // 0;
            my $size = 4; # small pages
            my @page = grep { defined } @$events[$marker .. $marker + $size - 1];
            return $respond->(200, {
                Events => \@page,
                ($marker + $size < @$events ? (NextMarker => $marker + $size) : ()),
            });
        }

        if ($env->{REQUEST_METHOD} eq 'GET' && $path =~ m{\A/2025-12-01/durable-executions/(.+)\z}) {
            my $execution = $executions{$1} or return $respond->(404, { message => 'not found' });
            my $runner = $execution->{runner};
            if (!$execution->{polled}++) {
                $execution->{result} = $runner->run;
                return $respond->(200, { DurableExecutionArn => $1, Status => 'RUNNING' });
            }
            if ($execution->{paused}) {
                $execution->{paused}--;
                return $respond->(200, { DurableExecutionArn => $1, Status => 'PAUSED' });
            }
            my $result = $execution->{result};
            my $status = $result->status eq 'PENDING' ? 'RUNNING' : $result->status;
            return $respond->(200, {
                DurableExecutionArn => $1,
                Status              => $status,
                # the response omits a large result. it is in the history.
                ($status eq 'SUCCEEDED' && length $result->raw_result <= $MAX_PAYLOAD ? (Result => $result->raw_result) : ()),
                ($status eq 'FAILED' ? (Error => $result->raw_error) : ()),
            });
        }

        if ($env->{REQUEST_METHOD} eq 'POST' && $path =~ m{\A/2025-12-01/durable-execution-callbacks/(.+)/(succeed|fail|heartbeat)\z}) {
            my ($callback_id, $action) = ($1, $2);
            my @found = grep {
                grep { $_->callback_id eq $callback_id } $_->{runner}->open_callbacks
            } values %executions;
            return $respond->(404, { message => 'callback not found' }, 'X-Amzn-ErrorType' => 'ResourceNotFoundException')
                unless @found;
            # the callback IDs must be unique across the executions.
            return $respond->(500, { message => "callback $callback_id is open in " . scalar(@found) . ' executions' })
                if @found > 1;
            my ($execution) = @found;
            my $runner = $execution->{runner};
            if ($action eq 'succeed') {
                $runner->send_callback_success(callback_id => $callback_id, result => $body);
            } elsif ($action eq 'fail') {
                $runner->send_callback_failure(callback_id => $callback_id, error => decode_json($body));
            } else {
                return $respond->(200, {});
            }
            $execution->{result} = $runner->run;
            return $respond->(200, {});
        }

        return $respond->(400, { message => "unknown request: $env->{REQUEST_METHOD} $path" });
    };
}

my $server = Test::TCP->new(
    listen => 1,
    code   => sub {
        my $sock = shift;
        HTTP::Server::PSGI->new(listen_sock => $sock)->run(fake_lambda());
    },
);

my $client = AWS::Lambda::DurableExecution::Client->new(
    region      => 'us-east-1',
    endpoint    => 'http://127.0.0.1:' . $server->port,
    credentials => { access_key_id => 'AKID', secret_access_key => 'secret' },
);

sub cloud_runner {
    my %args = @_;
    return $CLOUD->new(client => $client, poll_interval => 0.01, timeout => 10, %args);
}

subtest 'Client: invoke' => sub {
    my $out = $client->invoke(
        function_name          => 'order:live',
        payload                => '{"id":1}',
        invocation_type        => 'Event',
        durable_execution_name => 'client-test',
    );
    is $out->{StatusCode}, 202;
    is $out->{DurableExecutionArn}, 'arn:aws:lambda:us-east-1:123456789012:function:order:live/durable-execution/client-test/id-1';

    eval { $client->invoke(function_name => 'unknown:live', payload => '{}') };
    isa_ok $@, 'AWS::Lambda::DurableExecution::Error::Invocation';
    is $@->error_code, 'ResourceNotFoundException';
};

subtest 'run a workflow with a callback' => sub {
    my $runner = cloud_runner(function_name => 'order:live');
    eval { $runner->wait_for_result };
    like $@, qr/not started/;

    my $arn = $runner->start({ id => 42 }, execution_name => 'order-42');
    like $arn, qr{/durable-execution/order-42/};
    is $runner->execution_arn, $arn;

    my $callback = $runner->wait_for_callback('approval');
    is $callback->type, 'CALLBACK';
    is $callback->parent->name, 'approval';
    is_deeply $callback->callback_options, { TimeoutSeconds => 3600 };
    is $runner->open_callback('approval')->callback_id, $callback->callback_id;
    is scalar($runner->open_callbacks), 1;

    my $snapshot = $runner->result;
    is $snapshot->status, 'PENDING';
    is_deeply $snapshot->operation('create-order')->result, { id => 42 };
    is $snapshot->operation('pause')->status, 'SUCCEEDED';
    is $snapshot->operation('pause')->wait_seconds, 60;

    $runner->send_callback_heartbeat(callback_id => $callback->callback_id);
    $runner->send_callback_success(callback_id => $callback->callback_id, result => 'approved');
    my $result = $runner->wait_for_result;
    is $result->status, 'SUCCEEDED';
    is_deeply $result->result, { order => { id => 42 }, approval => 'approved' };
    is $result->operation('approval')->status, 'SUCCEEDED';
    is $result->invocations, 3;
    is scalar($result->events('InvocationCompleted')), 3;
    is_deeply $result->signature, [
        { type => 'STEP', sub_type => 'Step', name => 'create-order', status => 'SUCCEEDED' },
        { type => 'WAIT', sub_type => 'Wait', name => 'pause', status => 'SUCCEEDED' },
        { type => 'CONTEXT', sub_type => 'WaitForCallback', name => 'approval', status => 'SUCCEEDED' },
        { type => 'CALLBACK', sub_type => 'Callback', name => 'approval create callback id', status => 'SUCCEEDED' },
        { type => 'STEP', sub_type => 'Step', name => 'approval submitter', status => 'SUCCEEDED' },
    ];
    is $runner->open_callback('approval'), undef;

    # attach to the execution
    my $other = cloud_runner(function_name => 'order:live')->attach($arn);
    is $other->result->status, 'SUCCEEDED';
    eval { $other->wait_for_callback('approval') };
    like $@, qr/doesn't wait for the callback named 'approval' \(status: SUCCEEDED\)/;
};

subtest 'callback failure' => sub {
    my $runner = cloud_runner(function_name => 'order:live');
    $runner->start({ id => 1 });
    my $callback = $runner->wait_for_callback('approval');
    $runner->send_callback_failure(callback_id => $callback->callback_id, error => { ErrorType => 'Rejected', ErrorMessage => 'no' });
    my $result = $runner->wait_for_result;
    is $result->status, 'FAILED';
    is $result->error->message, 'no';
    is $result->operation('approval create callback id')->error->error_type, 'Rejected';
};

subtest 'failed workflow' => sub {
    my $runner = cloud_runner(function_name => 'broken:live');
    my $result = $runner->run({});
    is $result->status, 'FAILED';
    like $result->error->message, qr/broken/;
    is $result->operation('broken')->status, 'FAILED';
    is $result->operation('broken')->error->message, 'broken';

    # wait_for_callback reports the error of the failed execution.
    $runner = cloud_runner(function_name => 'broken:live');
    $runner->start({});
    eval { $runner->wait_for_callback('approval') };
    like $@, qr/doesn't wait for the callback named 'approval' \(status: FAILED, error: \S+: broken/;
};

subtest 'the execution is created after Invoke returns' => sub {
    my $runner = cloud_runner(function_name => 'order:live');
    $runner->start({ id => 3 }, execution_name => 'hidden-1');
    my $callback = $runner->wait_for_callback('approval');
    $runner->send_callback_success(callback_id => $callback->callback_id, result => 'ok');
    my $result = $runner->wait_for_result;
    is $result->status, 'SUCCEEDED';
    is_deeply $result->result, { order => { id => 3 }, approval => 'ok' };

    $runner = cloud_runner(function_name => 'order:live');
    $runner->start({ id => 4 }, execution_name => 'hidden-2');
    is $runner->result->status, 'PENDING', 'result waits until the execution is found';

    $runner = cloud_runner(function_name => 'order:live');
    $runner->start({ id => 5 }, execution_name => 'never-1');
    eval { $runner->wait_for_result(timeout => 0.2) };
    like $@, qr/wait_for_result: the execution \S+ is not found after 0.2 seconds/;

    # an attached execution must exist.
    $runner = cloud_runner(function_name => 'order:live')->attach('arn:aws:lambda:us-east-1:123456789012:function:order:live/durable-execution/unknown/id');
    eval { $runner->result };
    is $@->error_code, 'ResourceNotFoundException', 'attach does not wait';
};

subtest 'paused execution' => sub {
    my $runner = cloud_runner(function_name => 'broken:live');
    $runner->start({}, execution_name => 'paused-1');
    is $runner->result->status, 'PENDING', 'running';
    is $runner->result->status, 'PENDING', 'paused';
    my $result = $runner->wait_for_result;
    is $result->status, 'FAILED', 'waits until the execution is resumed and completes';
};

subtest 'truncated payloads' => sub {
    my $runner = cloud_runner(function_name => 'big:live');
    my $result = $runner->run({});
    is $result->status, 'SUCCEEDED';
    is length $result->raw_result, $MAX_PAYLOAD, 'the truncated payload in the history';
    eval { $result->result };
    like $@, qr/the result of the execution is truncated in the history/;
    my $big = $result->operation('big');
    is length $big->raw_result, $MAX_PAYLOAD;
    eval { $big->result };
    like $@, qr/result of the operation 'big' is truncated in the history/;
    is $result->operation('small')->result, 'ok', 'the other payloads are complete';
};

subtest 'timeout' => sub {
    my $runner = cloud_runner(function_name => 'order:live');
    $runner->start({ id => 1 });
    eval { $runner->wait_for_result(timeout => 0.2) };
    like $@, qr/wait_for_result: timed out after 0.2 seconds/;
};

subtest 'not a durable function' => sub {
    my $runner = cloud_runner(function_name => 'not-durable:live');
    eval { $runner->start({}) };
    like $@, qr/no DurableExecutionArn/;
    eval { $CLOUD->new(client => $client) };
    like $@, qr/function_name is required/;
};

subtest 'the same test runs locally' => sub {
    my $local = AWS::Lambda::DurableExecution::Test::LocalRunner->new(handler => $FUNCTIONS{'order:live'});
    my $cloud = cloud_runner(function_name => 'order:live');
    for my $runner ($local, $cloud) {
        $runner->start({ id => 7 });
        my $callback = $runner->wait_for_callback('approval');
        $runner->send_callback_success(callback_id => $callback->callback_id, result => 'ok');
        my $result = $runner->wait_for_result;
        is $result->status, 'SUCCEEDED', ref $runner;
        is_deeply $result->result, { order => { id => 7 }, approval => 'ok' };
    }
};

done_testing;
