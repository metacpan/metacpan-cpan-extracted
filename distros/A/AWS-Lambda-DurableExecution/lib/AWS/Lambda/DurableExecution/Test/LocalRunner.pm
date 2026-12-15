package AWS::Lambda::DurableExecution::Test::LocalRunner;
use 5.026000;
use utf8;
use strict;
use warnings;
use Carp qw(croak);
use JSON::XS ();
use Scalar::Util qw(blessed weaken);
use Storable qw(dclone);
use AWS::Lambda::DurableExecution;
use AWS::Lambda::DurableExecution::Error;
use AWS::Lambda::DurableExecution::Test::MemoryService;
use AWS::Lambda::DurableExecution::Test::Result;
use AWS::Lambda::DurableExecution::Test::Operation;

my $DEFAULT_MAX_INVOCATIONS = 50;
my $DEFAULT_MAX_INVOKE_DEPTH = 8;

my $JSON = JSON::XS->new->allow_nonref->canonical;

sub new {
    my ($class, %args) = @_;
    my $handler = $args{handler};
    croak 'handler is required' unless ref $handler eq 'CODE';
    my $max = $args{max_invocations} // $DEFAULT_MAX_INVOCATIONS;
    croak 'max_invocations must be a positive integer' unless $max =~ /\A[1-9][0-9]*\z/;
    my $max_depth = $args{max_invoke_depth} // $DEFAULT_MAX_INVOKE_DEPTH;
    croak 'max_invoke_depth must be a non-negative integer' unless $max_depth =~ /\A[0-9]+\z/;
    my $self = bless {
        handler           => $handler,
        max_invocations   => $max,
        max_invoke_depth  => $max_depth,
        lambda_context    => $args{lambda_context},
        service_args      => {
            (defined $args{arn} ? (arn => $args{arn}) : ()),
            (defined $args{start_time} ? (start_time => $args{start_time}) : ()),
            (defined $args{execution_timeout} ? (execution_timeout => $args{execution_timeout}) : ()),
        },
        # shared with the runners of the invoked durable functions.
        functions         => $args{_functions} // {},
        callback_handlers => $args{_callback_handlers} // {},
        depth             => $args{_depth} // 0,
    }, $class;
    $self->reset;
    return $self;
}

sub service { $_[0]->{service} }

sub reset { ## no critic (ProhibitBuiltinHomonyms)
    my $self = shift;
    my $service = AWS::Lambda::DurableExecution::Test::MemoryService->new(%{ $self->{service_args} });
    weaken(my $weak = $self);
    $service->on_invoke(sub { $weak->_on_invoke(@_) });
    $self->{service} = $service;
    $self->{last_output} = undef;
    $self->{invoked} = {};   # operation ID => the runner of the invoked durable function
    $self->{replied} = {};   # callback IDs that on_callback handled
    $self->{runner_error} = undef;
    $self->{invocation_failed} = 0;
    $self->{last_result} = undef;
    return $self;
}

sub now { $_[0]->{service}->now }

sub execution_arn { $_[0]->{service}->arn }

sub _start {
    my ($self, @args) = @_;
    my $service = $self->{service};
    if (!$service->is_started) {
        $service->start($args[0]);
        return;
    }
    croak 'the execution is already started. call it without the event to continue, or call reset to start over' if @args;
    my $status = $self->{last_output} ? $self->{last_output}{Status} : '';
    croak "the execution is already completed with $status. call reset to start over" if $status ne 'PENDING' && $status ne '';
}

sub _invoke_once {
    my $self = shift;
    local $AWS::Lambda::DurableExecution::CLIENT = $self->{service};
    $self->{runner_error} = undef;
    $self->{invocation_failed} = 0;
    my $output;
    my $ok = eval {
        $output = $self->{service}->invoke($self->{handler}, lambda_context => $self->{lambda_context});
        1;
    };
    my $error = $@;
    if (defined(my $runner_error = $self->{runner_error})) {
        $self->{runner_error} = undef;
        die $runner_error;
    }
    if (!$ok) {
        # Lambda retries the invocation that failed with a retryable error.
        die $error unless blessed $error && $error->isa('AWS::Lambda::DurableExecution::Error::Invocation') && $error->is_retryable;
        $self->{invocation_failed} = 1;
        $output = { Status => 'PENDING' };
    }
    croak 'the handler returned an unexpected response' unless ref $output eq 'HASH' && defined $output->{Status};
    $self->{last_output} = $output;
    return $output;
}

sub _result {
    my ($self, $output, %args) = @_;
    my $service = $self->{service};
    return $self->{last_result} = AWS::Lambda::DurableExecution::Test::Result->new(
        output      => dclone($output),
        operations  => [ map { dclone($_) } $service->user_operations ],
        completed   => $service->completed ? dclone($service->completed) : undef,
        invocations => $service->invocations,
        events      => dclone($service->events),
        cap_reached => $args{cap_reached},
    );
}

sub invoke {
    my ($self, @args) = @_;
    $self->_start(@args);
    return $self->_result($self->_invoke_once);
}

sub run {
    my ($self, @args) = @_;
    $self->_start(@args);
    my $service = $self->{service};
    if ($self->{last_output}) {
        $self->_continue_invoked;
        # The service invokes the handler when an operation is ready.
        $service->advance unless $service->has_updates || $self->{invocation_failed};
    }
    my $output;
    for (1 .. $self->{max_invocations}) {
        $output = $self->_invoke_once;
        # Lambda retries the failed invocation.
        next if $self->{invocation_failed};
        return $self->_result($output) if $output->{Status} ne 'PENDING';
        # elapse the waits and the step retries.
        next if $service->advance;
        # the handlers registered by on_callback reply to the callbacks.
        next if $self->_reply_callbacks;
        # blocked: only the test can complete them.
        return $self->_result($output) if $service->open_callbacks || $service->open_invokes;
        # nothing is pending. the service invokes the handler again.
    }
    return $self->_result($output, cap_reached => 1);
}

sub start {
    my ($self, $event) = @_;
    croak 'the execution is already started. call reset to start over' if $self->{service}->is_started;
    $self->_start($event);
    return $self->execution_arn;
}

sub _is_completed {
    my $self = shift;
    my $status = $self->{last_output} ? $self->{last_output}{Status} : '';
    return $status ne '' && $status ne 'PENDING';
}

sub wait_for_callback {
    my ($self, $name) = @_;
    croak 'wait_for_callback: name is required' unless defined $name;
    my $callback = $self->open_callback($name);
    return $callback if $callback;
    croak "wait_for_callback: the execution is already completed" if $self->_is_completed;
    my $result = $self->run;
    $callback = $self->open_callback($name);
    croak "wait_for_callback: the execution doesn't wait for the callback named '$name' (" . $result->_status_summary . ')'
        unless $callback;
    return $callback;
}

sub wait_for_result {
    my $self = shift;
    croak 'wait_for_result: the execution is not started' unless $self->{service}->is_started;
    return $self->{last_result} if $self->_is_completed && $self->{last_result};
    return $self->run;
}

#### fault injection

sub revoke_token_after {
    my ($self, $n) = @_;
    $self->{service}->revoke_token_after($n);
    return $self;
}

sub fail_checkpoints {
    my ($self, $n, %args) = @_;
    $self->{service}->fail_checkpoints($n, %args);
    return $self;
}

sub _find_operation {
    my ($self, $method, $name) = @_;
    croak "$method: name is required" unless defined $name;
    my @ops = grep { ($_->{Name} // '') eq $name } $self->{service}->user_operations;
    croak "$method: no operation is named '$name'" unless @ops;
    croak "$method: " . scalar(@ops) . " operations are named '$name'" if @ops > 1;
    return $ops[0];
}

sub lose_checkpoint {
    my ($self, $name) = @_;
    my $op = $self->_find_operation('lose_checkpoint', $name);
    $self->{service}->lose_operation($op->{Id});
    return $self;
}

sub reset_checkpoint_to_started {
    my ($self, $name) = @_;
    my $op = $self->_find_operation('reset_checkpoint_to_started', $name);
    $self->{service}->reset_operation_to_started($op->{Id});
    return $self;
}

sub advance_time {
    my $self = shift;
    return $self->{service}->advance ? 1 : 0;
}

sub _wrap {
    my ($self, @raw) = @_;
    my $snapshot = [ map { dclone($_) } $self->{service}->user_operations ];
    my %by_id = map { $_->{Id} => $_ } @$snapshot;
    return map {
        AWS::Lambda::DurableExecution::Test::Operation->new(raw => $by_id{ $_->{Id} }, snapshot => $snapshot)
    } @raw;
}

#### callbacks

sub open_callbacks {
    my $self = shift;
    return $self->_wrap($self->{service}->open_callbacks);
}

sub open_callback {
    my ($self, $name) = @_;
    croak 'open_callback: name is required' unless defined $name;
    my @ops = grep { $self->_callback_has_name($_, $name) } $self->{service}->open_callbacks;
    croak "open_callback: " . scalar(@ops) . " callbacks named '$name' are open" if @ops > 1;
    return undef unless @ops;
    return ($self->_wrap(@ops))[0];
}

# the callback of wait_for_callback is in a child context that has the name.
sub _callback_names {
    my ($self, $op) = @_;
    my @names = defined $op->{Name} ? ($op->{Name}) : ();
    my $parent = defined $op->{ParentId} ? $self->{service}->operation($op->{ParentId}) : undef;
    if ($parent && ($parent->{SubType} // '') eq 'WaitForCallback' && defined $parent->{Name}) {
        push @names, $parent->{Name};
    }
    return @names;
}

sub _callback_has_name {
    my ($self, $op, $name) = @_;
    return scalar grep { $_ eq $name } $self->_callback_names($op);
}

sub on_callback {
    my ($self, $name, $handler) = @_;
    croak 'on_callback: name is required' unless defined $name;
    croak 'on_callback: handler must be a code reference' unless ref $handler eq 'CODE';
    $self->{callback_handlers}{$name} = $handler;
    return $self;
}

# Reply to the open callbacks with the handlers. Returns the number of the completed callbacks.
sub _reply_callbacks {
    my $self = shift;
    my $handlers = $self->{callback_handlers};
    return 0 unless %$handlers;
    my $service = $self->{service};
    my $count = 0;
    for my $op ($service->open_callbacks) {
        my $callback_id = $op->{CallbackDetails}{CallbackId};
        next if $self->{replied}{$callback_id};
        my ($handler) = map { $handlers->{$_} // () } $self->_callback_names($op);
        next unless $handler;
        $self->{replied}{$callback_id} = 1;
        my %reply = $handler->(($self->_wrap($op))[0]);
        next unless %reply;
        if (exists $reply{result}) {
            $service->complete_callback($callback_id, result => $reply{result});
        } elsif (exists $reply{error}) {
            $service->complete_callback($callback_id, status => 'FAILED', error => $reply{error} // {});
        } elsif ($reply{timeout}) {
            $service->complete_callback($callback_id, status => 'TIMED_OUT');
        } else {
            croak 'on_callback: the handler must return result, error or timeout';
        }
        $count++;
    }
    return $count;
}

sub _callback_id {
    my ($method, %args) = @_;
    my $callback_id = $args{callback_id};
    croak "$method: callback_id is required" unless defined $callback_id;
    return $callback_id;
}

sub send_callback_success {
    my ($self, %args) = @_;
    my $callback_id = _callback_id('send_callback_success', %args);
    $self->{service}->complete_callback($callback_id, result => $args{result});
    return;
}

sub send_callback_failure {
    my ($self, %args) = @_;
    my $callback_id = _callback_id('send_callback_failure', %args);
    $self->{service}->complete_callback($callback_id, status => 'FAILED', error => $args{error} // {});
    return;
}

sub send_callback_heartbeat {
    my ($self, %args) = @_;
    my $callback_id = _callback_id('send_callback_heartbeat', %args);
    $self->{service}->heartbeat_callback($callback_id);
    return;
}

sub timeout_callback {
    my ($self, %args) = @_;
    my $callback_id = _callback_id('timeout_callback', %args);
    $self->{service}->complete_callback($callback_id, status => 'TIMED_OUT', error => $args{error});
    return;
}

#### chained invokes

sub open_invokes {
    my $self = shift;
    return $self->_wrap($self->{service}->open_invokes);
}

# find the open invoke by the operation name, or by the function name.
sub _find_invoke {
    my ($self, $method, $name, $all) = @_;
    croak "$method: name is required" unless defined $name;
    my $service = $self->{service};
    my @candidates = $all ? $service->find_operations(Type => 'CHAINED_INVOKE') : $service->open_invokes;
    my @ops = grep { ($_->{Name} // '') eq $name } @candidates;
    @ops = grep { !defined $_->{Name} && ($_->{_invoke}{options}{FunctionName} // '') eq $name } @candidates unless @ops;
    my $state = $all ? '' : 'open ';
    croak "$method: no ${state}invoke is named '$name'" unless @ops;
    croak "$method: " . scalar(@ops) . " ${state}invokes are named '$name'" if @ops > 1;
    return $ops[0];
}

sub register_function {
    my ($self, $function_name, $code) = @_;
    croak 'register_function: function_name is required' unless defined $function_name && $function_name ne '';
    croak 'register_function: the function must be a code reference' unless ref $code eq 'CODE';
    $self->{functions}{$function_name} = { durable => 0, code => $code };
    return $self;
}

sub register_durable_function {
    my ($self, $function_name, $handler) = @_;
    croak 'register_durable_function: function_name is required' unless defined $function_name && $function_name ne '';
    croak 'register_durable_function: the handler must be a code reference' unless ref $handler eq 'CODE';
    $self->{functions}{$function_name} = { durable => 1, code => $handler };
    return $self;
}

sub invoked_runner {
    my ($self, $name) = @_;
    my $op = $self->_find_invoke('invoked_runner', $name, 1);
    return $self->{invoked}{ $op->{Id} };
}

# MemoryService calls it when a chained invoke starts.
# It returns the completion of the invoke, or an empty list to leave it open.
sub _on_invoke {
    my ($self, $op) = @_;
    my $function = $self->{functions}{ $op->{_invoke}{options}{FunctionName} // '' } or return;
    my @completion;
    my $ok = eval {
        my $payload = $op->{_invoke}{payload};
        my $input = defined $payload && $payload ne '' ? $JSON->decode($payload) : undef;
        if ($function->{durable}) {
            @completion = $self->_run_invoked($op, $function->{code}, $input);
        } else {
            @completion = _call_function($function->{code}, $input);
        }
        1;
    };
    if (!$ok) {
        # the runner itself failed. report it after the invocation.
        $self->{runner_error} //= $@;
        return;
    }
    return @completion;
}

sub _call_function {
    my ($code, $input) = @_;
    my $value;
    my $ok = eval { $value = $code->($input); 1 };
    if (!$ok) {
        return (status => 'FAILED', error => AWS::Lambda::DurableExecution::Error->error_object_from($@));
    }
    return (result => $JSON->encode($value));
}

sub _run_invoked {
    my ($self, $op, $handler, $input) = @_;
    my $depth = $self->{depth} + 1;
    if ($depth > $self->{max_invoke_depth}) {
        croak "chained invokes are nested deeper than max_invoke_depth ($self->{max_invoke_depth})";
    }
    my $runner = (ref $self)->new(
        handler            => $handler,
        max_invocations    => $self->{max_invocations},
        max_invoke_depth   => $self->{max_invoke_depth},
        lambda_context     => $self->{lambda_context},
        start_time         => $self->now,
        _functions         => $self->{functions},
        _callback_handlers => $self->{callback_handlers},
        _depth             => $depth,
    );
    $self->{invoked}{ $op->{Id} } = $runner;
    return _invoke_completion($runner->run($input));
}

sub _invoke_completion {
    my $result = shift;
    my $status = $result->status;
    return (result => $result->raw_result) if $status eq 'SUCCEEDED';
    return (status => 'FAILED', error => $result->raw_error // {}) if $status eq 'FAILED';
    return; # still running
}

# continue the invoked durable functions that the test changed.
# returns the number of the invoked functions that ran.
sub _continue_invoked {
    my $self = shift;
    my $service = $self->{service};
    my $count = 0;
    for my $op ($service->open_invokes) {
        my $runner = $self->{invoked}{ $op->{Id} } or next;
        # the test may have changed a function that the invoked function invoked.
        # continuing it may complete a chained invoke of the invoked function.
        $runner->_continue_invoked;
        # an invocation that failed with a retryable error is retried, as Lambda does.
        next unless $runner->{invocation_failed} || $runner->service->has_updates || $runner->_reply_callbacks;
        my @completion = _invoke_completion($runner->run);
        $service->complete_invoke($op->{Id}, @completion) if @completion;
        $count++;
    }
    return $count;
}

sub complete_invoke {
    my ($self, $name, %args) = @_;
    my $op = $self->_find_invoke('complete_invoke', $name);
    $self->{service}->complete_invoke($op->{Id}, result => $args{result});
    return;
}

sub fail_invoke {
    my ($self, $name, %args) = @_;
    my $op = $self->_find_invoke('fail_invoke', $name);
    $self->{service}->complete_invoke($op->{Id}, status => 'FAILED', error => $args{error} // {});
    return;
}

sub timeout_invoke {
    my ($self, $name, %args) = @_;
    my $op = $self->_find_invoke('timeout_invoke', $name);
    $self->{service}->complete_invoke($op->{Id}, status => 'TIMED_OUT', error => $args{error});
    return;
}

sub stop_invoke {
    my ($self, $name, %args) = @_;
    my $op = $self->_find_invoke('stop_invoke', $name);
    $self->{service}->complete_invoke($op->{Id}, status => 'STOPPED', error => $args{error});
    return;
}

1;
__END__

=encoding utf-8

=head1 NAME

AWS::Lambda::DurableExecution::Test::LocalRunner - Run durable functions locally in tests.

=head1 SYNOPSIS

    use Test::More;
    use AWS::Lambda::DurableExecution::Test::LocalRunner;

    require './handler.pl';

    my $runner = AWS::Lambda::DurableExecution::Test::LocalRunner->new(
        handler => \&handle,
    );

    # runs the workflow until it completes, or until it waits for a callback.
    my $result = $runner->run({ items => ['apple'] });
    is $result->status, 'PENDING';

    # complete the callback, like the external system does.
    my $callback = $runner->open_callback('approval');
    $runner->send_callback_success(
        callback_id => $callback->callback_id,
        result      => '{"approved":true}',
    );

    $result = $runner->run;
    is $result->status, 'SUCCEEDED';
    is_deeply $result->result->{approval}, { approved => 1 };
    is $result->operation('create-order')->status, 'SUCCEEDED';

    done_testing;

=head1 DESCRIPTION

The runner runs a durable function in the test process, without AWS.
It keeps the checkpoints in memory (L<AWS::Lambda::DurableExecution::Test::MemoryService>),
and invokes the handler again and again like the durable execution service does:
the handler replays the completed operations, and continues from where it suspended.

Time is virtual. C<run> completes the waits and the step retries in the order of their due times, without sleeping.

Callbacks and chained invokes don't complete by themselves.
C<run> returns a C<PENDING> result when the execution waits for them.
Complete them with the methods below, and call C<run> again.
Or reply to callbacks automatically with L</on_callback>,
and run the invoked functions in the test process with L</register_function> and L</register_durable_function>.

The in-memory service rejects the checkpoints that the service rejects,
such as a step result over 256 KiB and an invoke input over 1 MiB.
The execution fails with an L<AWS::Lambda::DurableExecution::Error::Checkpoint|AWS::Lambda::DurableExecution::Error>,
like it does on AWS.

The handler runs in the test process, so mock the functions that your steps call as usual.

=head1 METHODS

=head2 new(%options)

=over

=item handler

Required. The Lambda handler: the code reference that C<durable_execution> returned, or a function that calls it.
The runner replaces the client of the durable execution APIs while it calls the handler.
A handler created with the C<client> option of C<durable_execution> keeps using that client, so don't pass it.

=item max_invocations

The maximum number of the invocations in a C<run>. The default is 50.

=item lambda_context

The second argument of the handler.

=item arn

The ARN of the durable execution.

=item execution_timeout

The C<ExecutionTimeout> of the durable configuration, in seconds.
It is recorded in the C<ExecutionStarted> event, the same as the service.
The runner doesn't time out the execution.

=item start_time

The time when the execution starts, in seconds since the epoch.
The virtual clock starts at this time. The default is a fixed time.

=item max_invoke_depth

The maximum depth of the nested invokes of registered durable functions. The default is 8.

=back

=head2 run([$event])

Starts the execution with C<$event>, or continues the started execution if C<$event> is omitted.
It invokes the handler and elapses the waits and the step retries
until the execution completes, waits for a callback or a chained invoke, or C<max_invocations> is reached.
Returns an L<AWS::Lambda::DurableExecution::Test::Result>.

The failure of the workflow is not an exception: the result has the status C<FAILED>.
C<run> dies only when the runner can't run the handler.

If an invocation fails with a retryable error, such as a failure of the checkpoint API,
C<run> invokes the handler again, as Lambda retries the invocation.
The C<InvocationCompleted> event of the failed invocation has the error.

=head2 invoke([$event])

Invokes the handler only once, without elapsing time.
Returns an L<AWS::Lambda::DurableExecution::Test::Result>.
If the invocation fails with a retryable error, the result is C<PENDING>.

=head2 start([$event])

Starts the execution without invoking the handler, and returns the ARN of the execution.
C<start>, L</wait_for_callback>, C<send_callback_success> and L</wait_for_result> are common to
L<AWS::Lambda::DurableExecution::Test::CloudRunner>, so the same test can run locally and on AWS.

    $runner->start({ id => 42 });
    my $callback = $runner->wait_for_callback('approval');
    $runner->send_callback_success(callback_id => $callback->callback_id, result => 'yes');
    my $result = $runner->wait_for_result;

=head2 wait_for_callback($name)

Runs the execution until it waits for the callback named C<$name>, and returns the callback.
It dies if the execution doesn't wait for it.

=head2 wait_for_result

Runs the execution, and returns the result.
If the execution has already completed, it returns the last result.

=head2 execution_arn

The ARN of the execution.

=head2 advance_time

Moves the virtual clock to the earliest due time of the started waits and the step retries,
and completes the ones that are due.
Returns true if any operation changed.

=head2 now

Returns the virtual clock, in seconds since the epoch.

=head2 reset

Discards the execution. The next C<run> starts a new execution.

=head2 open_callbacks

Returns the callbacks that wait for the result,
as L<AWS::Lambda::DurableExecution::Test::Operation>.

=head2 open_callback($name)

Returns the open callback that has the name, or C<undef>.
For C<wait_for_callback>, pass the name given to C<wait_for_callback>.
It dies if more than one callback has the name.

=head2 send_callback_success(callback_id => $id, result => $result)

Completes the callback successfully.
C<$result> is the raw payload, in JSON by default.
The arguments are the same as L<AWS::Lambda::DurableExecution::Client>.

=head2 send_callback_failure(callback_id => $id, error => \%error)

Fails the callback. C<%error> has C<ErrorType>, C<ErrorMessage>, C<ErrorData> and C<StackTrace>.

=head2 send_callback_heartbeat(callback_id => $id)

Sends a heartbeat. It dies if the callback is not open.

=head2 timeout_callback(callback_id => $id)

Times out the callback.

=head2 on_callback($name => \&handler)

Registers a handler that replies to the callback named C<$name>,
or to the callback of C<wait_for_callback> named C<$name>.
When the execution waits for the callback, C<run> calls the handler once with the callback,
an L<AWS::Lambda::DurableExecution::Test::Operation>.
The handler returns one of the following lists.

    return (result => $raw_payload);   # completes the callback successfully
    return (error => \%error);         # fails the callback
    return (timeout => 1);             # times out the callback
    return;                            # leaves the callback open

The handlers apply to the invoked durable functions too.

=head2 open_invokes

Returns the chained invokes that wait for the result,
as L<AWS::Lambda::DurableExecution::Test::Operation>.

=head2 complete_invoke($name, result => $result)

Completes the chained invoke successfully. C<$result> is the raw payload in JSON.
C<$name> is the name of the operation, or the function name if the invoke has no name.

=head2 fail_invoke($name, error => \%error)

Fails the chained invoke.

=head2 timeout_invoke($name), stop_invoke($name)

Times out or stops the chained invoke.

=head2 register_function($function_name => \&function)

Runs C<&function> when the workflow invokes C<$function_name>.
C<$function_name> must be the same string that the workflow passes to C<invoke>.
The function receives the input decoded from JSON, and returns the result.
If it dies, the invoke fails.
The workflow receives the result in the same invocation, as it does when the invoked function is quick.

    $runner->register_function('tax-function' => sub {
        my ($input) = @_;
        return { tax => $input->{price} * 0.1 };
    });

=head2 register_durable_function($function_name => \&handler)

Runs the durable function C<&handler> in another runner when the workflow invokes C<$function_name>.
The invoked function has its own checkpoints and its own virtual clock.
It runs until it completes or waits for a callback or an invoke.
If it completes, the workflow receives the result in the same invocation.
If it waits, the invoke stays open.
Complete the callbacks of the invoked function with L</invoked_runner>, and call C<run> again.

The registered functions apply to the invoked durable functions too.

=head2 invoked_runner($name)

Returns the runner of the durable function that the invoke named C<$name> runs.
C<$name> is the name of the operation, or the function name if the invoke has no name.

    my $invoked = $runner->invoked_runner('ask-approval');
    $invoked->send_callback_success(
        callback_id => $invoked->open_callback('approve')->callback_id,
        result      => 'yes',
    );
    $result = $runner->run;

=head2 revoke_token_after($n)

Omits the checkpoint token in the response of the C<$n>-th checkpoint from now.
The service does it when it wants to end the invocation.
The handler ends the invocation with C<PENDING>, and C<run> invokes it again.
Counted are the calls of the checkpoint API, not the operations.

=head2 fail_checkpoints($n, %options)

Fails the next C<$n> checkpoints.
The C<after> option skips the checkpoints before the failures.
With the C<retryable> option, the checkpoints fail with a server error, and the invocation fails;
the updates in the failed checkpoints are lost, and C<run> invokes the handler again.
Without it, they fail with C<InvalidParameterValueException>, and the execution fails.

    $runner->fail_checkpoints(1, after => 2, retryable => 1);

=head2 lose_checkpoint($name)

Removes the operation named C<$name> and its children, as if their checkpoints were lost.
The next invocation runs the operation again.
Use it to check that the steps are safe to run twice.

=head2 reset_checkpoint_to_started($name)

Resets the operation named C<$name> to C<STARTED>, as if its completion was lost.
An C<at-most-once> step fails with L<AWS::Lambda::DurableExecution::Error::StepInterrupted|AWS::Lambda::DurableExecution::Error>
instead of running again.

=head2 service

Returns the L<AWS::Lambda::DurableExecution::Test::MemoryService>, to check the checkpoints on the wire.

=head1 SEE ALSO

=over

=item L<Testing durable functions|https://docs.aws.amazon.com/durable-execution/testing/>

=back

=cut
