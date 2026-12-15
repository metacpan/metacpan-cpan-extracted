package AWS::Lambda::DurableExecution::Test::MemoryService;
use 5.026000;
use utf8;
use strict;
use warnings;
use Carp qw(croak);
use JSON::XS ();
use Storable qw(dclone);
use AWS::Lambda::DurableExecution::Error;

# An in-memory implementation of the durable execution service.
# It implements the client interface (checkpoint and get_execution_state),
# and drives invocations of a durable handler.

my $JSON = JSON::XS->new->allow_nonref->canonical;

# The callback IDs are unique in the process, as they are unique in the service.
# The tests that run many executions find the execution by the callback ID.
my $CALLBACK_SEQ = 0;

# The default start time of executions, in seconds since the epoch.
my $DEFAULT_START_TIME = 1700000000;

# The limits that the service applies to each checkpoint update.
our $STEP_PAYLOAD_LIMIT     = 262144;
our $ERROR_OBJECT_LIMIT     = 262144;
our $INVOKE_INPUT_LIMIT     = 1048576;
our $EXECUTION_RESULT_LIMIT = 6291456;

my %DETAILS_KEY = (
    STEP           => 'StepDetails',
    CONTEXT        => 'ContextDetails',
    CALLBACK       => 'CallbackDetails',
    CHAINED_INVOKE => 'ChainedInvokeDetails',
    WAIT           => 'WaitDetails',
);

# the prefixes of the event types of the operations.
my %EVENT_PREFIX = (
    STEP           => 'Step',
    CONTEXT        => 'Context',
    CALLBACK       => 'Callback',
    CHAINED_INVOKE => 'ChainedInvoke',
    WAIT           => 'Wait',
);

# the suffixes of the event types for the operation status.
my %EVENT_SUFFIX = (
    SUCCEEDED => 'Succeeded',
    FAILED    => 'Failed',
    TIMED_OUT => 'TimedOut',
    STOPPED   => 'Stopped',
    CANCELLED => 'Cancelled',
);

sub new {
    my ($class, %args) = @_;
    my $self = bless {
        arn          => $args{arn} // 'arn:aws:lambda:us-east-1:123456789012:function:test:$LATEST/durable-execution/exec-name/exec-id',
        # the execution timeout of the durable configuration, in seconds. only recorded in the history.
        execution_timeout => $args{execution_timeout},
        operations   => {},
        order        => [],
        token_seq    => 0,
        token        => undef,
        calls        => [],
        page_size    => $args{page_size}, # paginate the initial state if set
        updated      => {},
        revoke_token => $args{revoke_token}, # code ref: return true to omit the token
        invocations  => 0,
        completed    => undef,
        # the virtual clock, in milliseconds since the epoch.
        now          => int(($args{start_time} // $DEFAULT_START_TIME) * 1000),
        # called when a chained invoke starts.
        on_invoke    => $args{on_invoke},
        # the history events.
        events       => [],
        event_seq    => 0,
        # the faults to inject into the checkpoints.
        checkpoint_count => 0,
        revoke_at        => undef,
        failures         => [],
    }, $class;
    $self->{token} = $self->_next_token;
    return $self;
}

sub arn { $_[0]->{arn} }
sub calls { $_[0]->{calls} }
sub invocations { $_[0]->{invocations} }
sub completed { $_[0]->{completed} }

# the virtual clock in seconds since the epoch.
sub now { $_[0]->{now} / 1000 }

sub events { $_[0]->{events} }

sub on_invoke {
    my $self = shift;
    $self->{on_invoke} = shift if @_;
    return $self->{on_invoke};
}

sub _next_token {
    my $self = shift;
    $self->{token_seq}++;
    return "token$self->{token_seq}";
}

sub execution_id {
    my $self = shift;
    my @parts = split m{/}, $self->{arn};
    return $parts[-1];
}

sub execution_name {
    my $self = shift;
    my @parts = split m{/}, $self->{arn};
    return $parts[-2];
}

# the execution in the history events.
sub _execution_event_op {
    my $self = shift;
    return { Id => $self->execution_id, Name => $self->execution_name };
}

sub is_started {
    my $self = shift;
    return exists $self->{operations}{ $self->execution_id };
}

sub start {
    my ($self, $input) = @_;
    croak 'the execution is already started' if $self->is_started;
    $self->_put({
        Id               => $self->execution_id,
        Type             => 'EXECUTION',
        Status           => 'STARTED',
        StartTimestamp   => $self->{now},
        ExecutionDetails => { InputPayload => $JSON->encode($input // {}) },
    });
    $self->_record_event('ExecutionStarted', $self->_execution_event_op, {
        Input            => _payload($self->{operations}{ $self->execution_id }{ExecutionDetails}{InputPayload}),
        ExecutionTimeout => $self->{execution_timeout},
    });
}

#### history events

sub _record_event {
    my ($self, $event_type, $op, $details) = @_;
    my %event = (
        EventId        => ++$self->{event_seq},
        EventType      => $event_type,
        EventTimestamp => $self->{now} / 1000,
    );
    if ($op) {
        for my $key (qw(Id Name ParentId SubType)) {
            $event{$key} = $op->{$key} if defined $op->{$key};
        }
    }
    $event{"${event_type}Details"} = { map { defined $details->{$_} ? ($_ => $details->{$_}) : () } keys %{ $details // {} } };
    push @{ $self->{events} }, \%event;
}

sub _payload {
    my $payload = shift;
    # the service always tells whether the payload is truncated.
    return defined $payload ? { Payload => $payload, Truncated => JSON::XS::false } : undef;
}

# record the event of a checkpointed update.
sub _record_update {
    my ($self, $u, $op) = @_;
    my $type = $u->{Type};
    my $action = $u->{Action};
    my $prefix = $EVENT_PREFIX{$type} // return;
    if ($type eq 'STEP') {
        my %retry = (CurrentAttempt => ($op->{StepDetails} || {})->{Attempt} // 0);
        $retry{NextAttemptDelaySeconds} = $u->{StepOptions}{NextAttemptDelaySeconds}
            if $u->{StepOptions} && defined $u->{StepOptions}{NextAttemptDelaySeconds};
        if ($action eq 'START') {
            $self->_record_event('StepStarted', $op, {});
        } elsif ($action eq 'SUCCEED' || ($action eq 'RETRY' && !defined $u->{Error})) {
            # a retry without an error carries the state of wait_for_condition.
            $self->_record_event('StepSucceeded', $op, { Result => _payload($u->{Payload}), RetryDetails => \%retry });
        } elsif ($action eq 'FAIL' || $action eq 'RETRY') {
            $self->_record_event('StepFailed', $op, { Error => _payload($u->{Error}), RetryDetails => \%retry });
        }
        return;
    }
    if ($action eq 'START') {
        my %details;
        if ($type eq 'WAIT') {
            %details = (Duration => $op->{_wait_seconds}, ScheduledEndTimestamp => $op->{_due} / 1000);
        } elsif ($type eq 'CALLBACK') {
            my $options = $u->{CallbackOptions} || {};
            %details = (
                CallbackId       => $op->{CallbackDetails}{CallbackId},
                Timeout          => $options->{TimeoutSeconds},
                HeartbeatTimeout => $options->{HeartbeatTimeoutSeconds},
            );
        } elsif ($type eq 'CHAINED_INVOKE') {
            my $options = $u->{ChainedInvokeOptions} || {};
            %details = (
                FunctionName => $options->{FunctionName},
                TenantId     => $options->{TenantId},
                Input        => _payload($u->{Payload}),
            );
        }
        $self->_record_event("${prefix}Started", $op, \%details);
    } elsif ($action eq 'SUCCEED' || $action eq 'FAIL') {
        $self->_record_completion($op);
    }
}

# record the event of a completed operation.
sub _record_completion {
    my ($self, $op) = @_;
    my $prefix = $EVENT_PREFIX{ $op->{Type} } // return;
    my $suffix = $EVENT_SUFFIX{ $op->{Status} } // return;
    my $details = $op->{ $DETAILS_KEY{ $op->{Type} } } || {};
    my %event_details;
    if ($op->{Type} eq 'WAIT') {
        %event_details = (Duration => $op->{_wait_seconds});
    } elsif ($op->{Status} eq 'SUCCEEDED') {
        %event_details = (Result => _payload($details->{Result}));
    } else {
        %event_details = (Error => _payload($details->{Error}));
    }
    $self->_record_event("$prefix$suffix", $op, \%event_details);
}

#### fault injection

# omit the checkpoint token in the response of the $n-th checkpoint from now.
sub revoke_token_after {
    my ($self, $n) = @_;
    croak 'revoke_token_after: n must be a positive integer' unless defined $n && $n =~ /\A[1-9][0-9]*\z/;
    $self->{revoke_at} = $self->{checkpoint_count} + $n;
    return;
}

# fail the next $n checkpoints, after skipping $args{after} checkpoints.
sub fail_checkpoints {
    my ($self, $n, %args) = @_;
    croak 'fail_checkpoints: n must be a positive integer' unless defined $n && $n =~ /\A[1-9][0-9]*\z/;
    my $after = $args{after} // 0;
    croak 'fail_checkpoints: after must be a non-negative integer' unless $after =~ /\A[0-9]+\z/;
    my $from = $self->{checkpoint_count} + $after + 1;
    push @{ $self->{failures} }, { from => $from, to => $from + $n - 1, retryable => $args{retryable} ? 1 : 0 };
    return;
}

sub _inject_failure {
    my ($self, $count) = @_;
    my ($failure) = grep { $_->{from} <= $count && $count <= $_->{to} } @{ $self->{failures} };
    return unless $failure;
    if ($failure->{retryable}) {
        AWS::Lambda::DurableExecution::Error::Checkpoint->throw(
            message     => 'ServiceException: a simulated checkpoint failure',
            status_code => 500,
            error_code  => 'ServiceException',
            retryable   => 1,
        );
    }
    _service_error('InvalidParameterValueException', 'a simulated checkpoint failure');
}

# remove the operation and its children, as if its checkpoints were lost.
sub lose_operation {
    my ($self, $id) = @_;
    croak "operation $id is not found" unless $self->{operations}{$id};
    my %remove = ($id => 1);
    my $changed = 1;
    while ($changed) {
        $changed = 0;
        for my $op ($self->user_operations) {
            next if $remove{ $op->{Id} } || !defined $op->{ParentId} || !$remove{ $op->{ParentId} };
            $remove{ $op->{Id} } = 1;
            $changed = 1;
        }
    }
    delete $self->{operations}{$_} for keys %remove;
    delete $self->{updated}{$_} for keys %remove;
    $self->{order} = [ grep { !$remove{$_} } @{ $self->{order} } ];
    return;
}

# reset the operation to STARTED, as if its completion was lost.
sub reset_operation_to_started {
    my ($self, $id) = @_;
    my $op = $self->{operations}{$id} or croak "operation $id is not found";
    $op->{Status} = 'STARTED';
    delete $op->{EndTimestamp};
    if (my $details = $op->{ $DETAILS_KEY{ $op->{Type} } // '' }) {
        delete $details->{$_} for qw(Result Error NextAttemptTimestamp);
    }
    delete $op->{_due};
    return;
}

sub _put {
    my ($self, $op) = @_;
    push @{ $self->{order} }, $op->{Id} unless $self->{operations}{ $op->{Id} };
    $self->{operations}{ $op->{Id} } = $op;
}

sub operation {
    my ($self, $id) = @_;
    return $self->{operations}{$id};
}

# all operations except the EXECUTION, in the order they were started.
sub user_operations {
    my $self = shift;
    return grep { $_->{Type} ne 'EXECUTION' } map { $self->{operations}{$_} } @{ $self->{order} };
}

sub find_operations {
    my ($self, %cond) = @_;
    return grep {
        my $op = $_;
        !grep { ($op->{$_} // '') ne $cond{$_} } keys %cond;
    } $self->user_operations;
}

# client interface
sub checkpoint {
    my ($self, %args) = @_;
    push @{ $self->{calls} }, { method => 'checkpoint', updates => dclone($args{updates}) };
    my $count = ++$self->{checkpoint_count};
    if ($args{checkpoint_token} ne $self->{token}) {
        AWS::Lambda::DurableExecution::Error::Checkpoint->throw(
            message   => "Invalid checkpoint token: $args{checkpoint_token}",
            retryable => 1,
        );
    }
    $self->_inject_failure($count);
    # validate the updates like the service does.
    for my $u (@{ $args{updates} }) {
        die "Payload must be a string" if ref $u->{Payload};
        die "Name is too long" if defined $u->{Name} && length $u->{Name} > 256;
    }
    _validate_limits($args{updates});
    my @changed;
    for my $u (@{ $args{updates} }) {
        my $op = $self->_apply($u);
        next unless $op;
        $self->_record_update($u, $op);
        if ($u->{Type} eq 'CHAINED_INVOKE' && $u->{Action} eq 'START' && $self->{on_invoke}) {
            # run the invoked function, and report its result in this response.
            my %completion = $self->{on_invoke}->(dclone($op));
            if (%completion) {
                $self->_complete($op, 'ChainedInvokeDetails', %completion);
                $self->_record_completion($op);
            }
        }
        push @changed, _public($op);
    }
    my $revoke = $self->{revoke_token} && $self->{revoke_token}->($args{updates});
    if (defined $self->{revoke_at} && $count == $self->{revoke_at}) {
        $self->{revoke_at} = undef;
        $revoke = 1;
    }
    my $is_terminal = grep { $_->{Type} eq 'EXECUTION' } @{ $args{updates} };
    $self->{token} = $self->_next_token;
    return {
        (($revoke || $is_terminal) ? () : (CheckpointToken => $self->{token})),
        NewExecutionState => { Operations => \@changed },
    };
}

sub get_execution_state {
    my ($self, %args) = @_;
    push @{ $self->{calls} }, { method => 'get_execution_state', marker => $args{marker} };
    if (($args{checkpoint_token} // '') ne $self->{token}) {
        AWS::Lambda::DurableExecution::Error::GetExecutionState->throw(
            message   => 'Invalid checkpoint token: ' . ($args{checkpoint_token} // ''),
            retryable => 1,
        );
    }
    my $start = $args{marker};
    my @ops = map { _public($self->{operations}{$_}) } @{ $self->{order} };
    my $size = $self->{page_size} // scalar @ops;
    my @page = grep { defined } @ops[$start .. $start + $size - 1];
    my $next = $start + $size < @ops ? $start + $size : undef;
    return {
        Operations => \@page,
        (defined $next ? (NextMarker => "$next") : ()),
    };
}

sub _byte_length {
    my $str = shift;
    return 0 unless defined $str;
    utf8::encode($str) if utf8::is_utf8($str);
    return length $str;
}

sub _service_error {
    my ($code, $message) = @_;
    AWS::Lambda::DurableExecution::Error::Checkpoint->throw(
        message     => "$code: $message",
        status_code => 400,
        error_code  => $code,
        retryable   => 0,
    );
}

# The service checks the shape of the request before the sizes of the payloads.
sub _validate_limits {
    my $updates = shift;
    my $pos = 0;
    for my $u (@$updates) {
        $pos++;
        if ($u->{Type} eq 'WAIT' && $u->{Action} eq 'START') {
            my $seconds = ($u->{WaitOptions} || {})->{WaitSeconds} // 0;
            _service_error('ValidationException',
                "1 validation error detected: Value '$seconds' at 'updates.$pos.member.waitOptions.waitSeconds' "
                . "failed to satisfy constraint: Member must have value greater than or equal to 1") if $seconds < 1;
        }
        if ($u->{Type} eq 'EXECUTION' && $u->{Action} eq 'SUCCEED' && _byte_length($u->{Payload}) > $EXECUTION_RESULT_LIMIT) {
            _service_error('ValidationException',
                "1 validation error detected: Value at 'updates.$pos.member.payload' "
                . "failed to satisfy constraint: Member must have length less than or equal to $EXECUTION_RESULT_LIMIT");
        }
    }
    for my $u (@$updates) {
        my $size = _byte_length($u->{Payload});
        if ($u->{Type} eq 'STEP' && ($u->{Action} eq 'SUCCEED' || $u->{Action} eq 'RETRY') && $size > $STEP_PAYLOAD_LIMIT) {
            _service_error('InvalidParameterValueException',
                "STEP output payload size must be less than or equal to $STEP_PAYLOAD_LIMIT bytes.");
        }
        if ($u->{Type} eq 'CHAINED_INVOKE' && $u->{Action} eq 'START' && $size > $INVOKE_INPUT_LIMIT) {
            _service_error('InvalidParameterValueException',
                "CHAINED_INVOKE input payload size must be less than or equal to $INVOKE_INPUT_LIMIT bytes.");
        }
        if (defined $u->{Error} && length(JSON::XS->new->utf8->canonical->encode($u->{Error})) > $ERROR_OBJECT_LIMIT) {
            _service_error('InvalidParameterValueException',
                "Error object size must be less than or equal to $ERROR_OBJECT_LIMIT bytes.");
        }
    }
}

# a copy of the operation without the private fields.
sub _public {
    my $op = dclone(shift);
    delete $op->{$_} for grep { /^_/ } keys %$op;
    return $op;
}

sub _apply {
    my ($self, $u) = @_;
    my $id = $u->{Id};
    my $op = $self->{operations}{$id};
    my $type = $u->{Type};
    my $action = $u->{Action};

    if ($type eq 'EXECUTION') {
        $op->{Status} = $action eq 'SUCCEED' ? 'SUCCEEDED' : 'FAILED';
        $self->{completed} = { Status => $op->{Status}, Result => $u->{Payload}, Error => $u->{Error} };
        return $op;
    }

    if ($action eq 'START') {
        die "operation $id already started" if $op && $type ne 'STEP';
        $op //= {
            Id             => $id,
            Type           => $type,
            (defined $u->{SubType}  ? (SubType  => $u->{SubType})  : ()),
            (defined $u->{Name}     ? (Name     => $u->{Name})     : ()),
            (defined $u->{ParentId} ? (ParentId => $u->{ParentId}) : ()),
            StartTimestamp => $self->{now},
        };
        $op->{Status} = 'STARTED';
        if ($type eq 'STEP') {
            $op->{StepDetails} //= { Attempt => 0 };
        } elsif ($type eq 'WAIT') {
            $op->{_wait_seconds} = $u->{WaitOptions}{WaitSeconds};
            $op->{_due} = $self->{now} + $op->{_wait_seconds} * 1000;
            $op->{WaitDetails} = { ScheduledEndTimestamp => $op->{_due} };
        } elsif ($type eq 'CALLBACK') {
            $CALLBACK_SEQ++;
            $op->{CallbackDetails} = { CallbackId => "callback$CALLBACK_SEQ" };
            $op->{_callback_options} = $u->{CallbackOptions};
        } elsif ($type eq 'CHAINED_INVOKE') {
            $op->{ChainedInvokeDetails} = {};
            $op->{_invoke} = { payload => $u->{Payload}, options => $u->{ChainedInvokeOptions} };
        } elsif ($type eq 'CONTEXT') {
            $op->{ContextDetails} = {};
        }
        $self->_put($op);
        return $op;
    }

    die "operation $id is not started" unless $op;
    my $key = $DETAILS_KEY{$type};
    if ($action eq 'SUCCEED') {
        $op->{Status} = 'SUCCEEDED';
        $op->{EndTimestamp} = $self->{now};
        $op->{$key}{Result} = $u->{Payload} if defined $u->{Payload};
        if ($u->{ContextOptions} && $u->{ContextOptions}{ReplayChildren}) {
            $op->{$key}{ReplayChildren} = JSON::XS::true;
        }
    } elsif ($action eq 'FAIL') {
        $op->{Status} = 'FAILED';
        $op->{EndTimestamp} = $self->{now};
        $op->{$key}{Error} = $u->{Error};
    } elsif ($action eq 'RETRY') {
        $op->{Status} = 'PENDING';
        $op->{StepDetails}{Attempt}++;
        $op->{StepDetails}{Error} = $u->{Error} if $u->{Error};
        $op->{StepDetails}{Result} = $u->{Payload} if defined $u->{Payload};
        $op->{_retry_delay} = $u->{StepOptions}{NextAttemptDelaySeconds} // 0;
        $op->{_due} = $self->{now} + $op->{_retry_delay} * 1000;
        $op->{StepDetails}{NextAttemptTimestamp} = $op->{_due};
    } else {
        die "unknown action $action";
    }
    return $op;
}

# the waits and the step retries that wait for the time.
sub _timers {
    my $self = shift;
    return grep {
        ($_->{Type} eq 'WAIT' && $_->{Status} eq 'STARTED')
            || ($_->{Type} eq 'STEP' && $_->{Status} eq 'PENDING')
    } $self->user_operations;
}

# Simulate the passage of time: move the virtual clock to the earliest due time
# of the waits and the step retries, and complete the ones that are due.
# Returns the number of the operations that became ready.
sub advance {
    my $self = shift;
    my @timers = $self->_timers;
    return 0 unless @timers;
    my ($due) = sort { $a <=> $b } map { $_->{_due} // $self->{now} } @timers;
    $self->{now} = $due if $due > $self->{now};
    my $count = 0;
    for my $op (@timers) {
        next if ($op->{_due} // $self->{now}) > $self->{now};
        if ($op->{Type} eq 'WAIT') {
            $op->{Status} = 'SUCCEEDED';
            $op->{EndTimestamp} = $self->{now};
            $self->_record_completion($op);
        } else {
            $op->{Status} = 'READY';
        }
        $self->{updated}{ $op->{Id} } = 1;
        $count++;
    }
    return $count;
}

# whether some operations changed since the last invocation.
sub has_updates { scalar keys %{ $_[0]->{updated} } }

# the callbacks that wait for the result.
sub open_callbacks {
    my $self = shift;
    return grep { $_->{Status} eq 'STARTED' } $self->find_operations(Type => 'CALLBACK');
}

# the chained invokes that wait for the result.
sub open_invokes {
    my $self = shift;
    return grep { $_->{Status} eq 'STARTED' } $self->find_operations(Type => 'CHAINED_INVOKE');
}

sub _find_callback {
    my ($self, $callback_id) = @_;
    my ($op) = grep { $_->{CallbackDetails}{CallbackId} eq $callback_id } $self->find_operations(Type => 'CALLBACK');
    croak "callback $callback_id is not found" unless $op;
    croak "callback $callback_id is already completed" unless $op->{Status} eq 'STARTED';
    return $op;
}

# complete_callback($callback_id, result => $payload)
# complete_callback($callback_id, status => 'FAILED', error => \%error_object)
sub complete_callback {
    my ($self, $callback_id, %args) = @_;
    my $op = $self->_find_callback($callback_id);
    $self->_complete($op, 'CallbackDetails', %args);
    $self->_record_completion($op);
    $self->{updated}{ $op->{Id} } = 1;
}

sub _complete {
    my ($self, $op, $key, %args) = @_;
    if (exists $args{result}) {
        $op->{Status} = 'SUCCEEDED';
        $op->{$key}{Result} = $args{result} if defined $args{result};
    } else {
        $op->{Status} = $args{status} // 'FAILED';
        $op->{$key}{Error} = $args{error} if defined $args{error};
    }
    $op->{EndTimestamp} = $self->{now};
}

sub heartbeat_callback {
    my ($self, $callback_id) = @_;
    $self->_find_callback($callback_id);
    return;
}

# complete_invoke($operation_id, result => $payload)
# complete_invoke($operation_id, status => 'FAILED', error => \%error_object)
sub complete_invoke {
    my ($self, $id, %args) = @_;
    my $op = $self->{operations}{$id};
    croak "invoke $id is not found" unless $op && $op->{Type} eq 'CHAINED_INVOKE';
    croak "invoke $id is already completed" unless $op->{Status} eq 'STARTED';
    $self->_complete($op, 'ChainedInvokeDetails', %args);
    $self->_record_completion($op);
    $self->{updated}{ $op->{Id} } = 1;
}

# invoke the handler once.
sub invoke {
    my ($self, $handler, %args) = @_;
    $self->{invocations}++;
    my @ops = map { _public($self->{operations}{$_}) } @{ $self->{order} };
    my %initial = (Operations => \@ops);
    if (my $size = $self->{page_size}) {
        if (@ops > $size) {
            $initial{Operations} = [ @ops[0 .. $size - 1] ];
            $initial{NextMarker} = "$size";
        }
    }
    my $payload = {
        DurableExecutionArn   => $self->{arn},
        CheckpointToken       => $self->{token},
        InitialExecutionState => \%initial,
        UpdatedOperationIds   => [ sort keys %{ $self->{updated} } ],
    };
    $self->{updated} = {};
    my $start = $self->{now} / 1000;
    my $output;
    my $ok = eval { $output = $handler->($payload, $args{lambda_context}); 1 };
    if (!$ok) {
        # the invocation failed. Lambda retries it.
        my $error = $@;
        $self->_record_invocation($start, AWS::Lambda::DurableExecution::Error->error_object_from($error));
        die $error;
    }
    # the response must be serializable as JSON
    JSON::XS->new->utf8->encode($output);
    $self->_record_invocation($start, undef, $output);
    return $output;
}

sub _record_invocation {
    my ($self, $start, $error, $output) = @_;
    $self->_record_event('InvocationCompleted', undef, {
        StartTimestamp => $start,
        EndTimestamp   => $self->{now} / 1000,
        RequestId      => "invocation-$self->{invocations}",
        Error          => _payload($error),
    });
    return unless ref $output eq 'HASH';
    my $status = $output->{Status} // '';
    my $completed = $self->{completed} // {};
    my $execution = $self->_execution_event_op;
    if ($status eq 'SUCCEEDED') {
        my $result = $output->{Result};
        $result = $completed->{Result} if !defined $result || $result eq '';
        $self->_record_event('ExecutionSucceeded', $execution, { Result => _payload($result) });
    } elsif ($status eq 'FAILED') {
        $self->_record_event('ExecutionFailed', $execution, { Error => _payload($output->{Error} // $completed->{Error}) });
    }
}

# invoke the handler until it completes.
sub run {
    my ($self, $handler, %args) = @_;
    my $max = $args{max_invocations} // 20;
    my $on_pending = $args{on_pending};
    for (1 .. $max) {
        my $out = $self->invoke($handler, %args);
        return $out if $out->{Status} ne 'PENDING';
        $on_pending->($self, $out) if $on_pending;
        $self->advance;
    }
    die "the execution did not complete in $max invocations";
}

1;
__END__

=encoding utf-8

=head1 NAME

AWS::Lambda::DurableExecution::Test::MemoryService - An in-memory durable execution service for tests.

=head1 SYNOPSIS

    use AWS::Lambda::DurableExecution::Test::MemoryService;

    my $service = AWS::Lambda::DurableExecution::Test::MemoryService->new;
    my $handler = durable_execution(\&workflow, client => $service);
    $service->start({ name => 'perl' });
    my $output = $service->invoke($handler);

=head1 DESCRIPTION

This is the low-level part of L<AWS::Lambda::DurableExecution::Test::LocalRunner>.
It keeps the checkpoints in memory, implements the client interface
(C<checkpoint> and C<get_execution_state>), and builds the invocation payloads of a durable handler.

Most tests should use L<AWS::Lambda::DurableExecution::Test::LocalRunner>.
Use this class to check the checkpoints on the wire.
The operations it returns are the raw hash references of the durable execution APIs.

=head1 METHODS

=head2 new(%options)

=over

=item arn

The ARN of the durable execution.

=item page_size

Paginate the execution state by this size.

=item revoke_token

A code reference that receives the checkpointed updates.
When it returns true, the response of the checkpoint omits the checkpoint token.

=item start_time

The start time of the virtual clock, in seconds since the epoch.

=item on_invoke

A code reference that is called with the operation when a chained invoke starts.
It returns C<< (result => $payload) >> or C<< (status => $status, error => \%error) >>
to complete the invoke in the response of the checkpoint, or an empty list to leave it open.

=back

The service limits the sizes of the checkpoints like the service does.
The limits are C<$STEP_PAYLOAD_LIMIT>, C<$ERROR_OBJECT_LIMIT>, C<$INVOKE_INPUT_LIMIT>
and C<$EXECUTION_RESULT_LIMIT> package variables, in bytes.

=head2 start($input)

Starts the execution with the input event.

=head2 invoke($handler, %options)

Invokes the handler once, and returns its output.
The C<lambda_context> option is passed to the handler.

=head2 run($handler, %options)

Invokes the handler, elapsing the waits and step retries, until the execution completes.
It dies if the execution doesn't complete in C<max_invocations> (default 20) invocations.

=head2 advance

Moves the virtual clock to the earliest due time of the started waits and the step retries,
completes the waits that are due, and makes the step retries that are due ready.
Returns the number of the operations that changed.

=head2 now

The virtual clock, in seconds since the epoch.

=head2 on_invoke([$code])

Gets or sets the C<on_invoke> callback.

=head2 complete_callback($callback_id, %args)

Completes the callback with C<result>, or with C<status> and C<error>.

=head2 has_updates

Returns true if some operations changed since the last invocation.

=head2 heartbeat_callback($callback_id)

Checks that the callback waits for the result.

=head2 complete_invoke($operation_id, %args)

Completes the chained invoke with C<result>, or with C<status> and C<error>.

=head2 operation($id), user_operations, find_operations(%cond), open_callbacks, open_invokes

Return the raw operations.

=head2 events

The history events, in the form of C<GetDurableExecutionHistory>.

=head2 revoke_token_after($n)

Omits the checkpoint token in the response of the C<$n>-th checkpoint from now.

=head2 fail_checkpoints($n, after => $skip, retryable => $bool)

Fails the C<$n> checkpoints after C<$skip> checkpoints.

=head2 lose_operation($id), reset_operation_to_started($id)

Remove the operation and its children, or reset the operation to C<STARTED>.

=head2 calls

The requests that the handler sent to the service.

=head2 invocations

The number of the invocations.

=head2 completed

The result or the error that the handler checkpointed on the execution, if any.

=cut
