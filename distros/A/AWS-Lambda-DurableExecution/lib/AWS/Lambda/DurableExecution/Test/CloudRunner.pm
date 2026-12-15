package AWS::Lambda::DurableExecution::Test::CloudRunner;
use 5.026000;
use utf8;
use strict;
use warnings;
use Carp qw(croak);
use Scalar::Util qw(blessed);
use JSON::XS ();
use Time::HiRes ();
use AWS::Lambda::DurableExecution::Test::History qw(operations_from_events);
use AWS::Lambda::DurableExecution::Test::Result;
use AWS::Lambda::DurableExecution::Test::Operation;

my $JSON = JSON::XS->new->allow_nonref->canonical;

# the execution never changes after these statuses.
# the others, such as RUNNING, PAUSING and PAUSED, may change.
my %TERMINAL = map { $_ => 1 } qw(SUCCEEDED FAILED TIMED_OUT STOPPED);

sub new {
    my ($class, %args) = @_;
    my $function_name = $args{function_name};
    croak 'function_name is required' unless defined $function_name && $function_name ne '';
    my $client = $args{client} // do {
        require AWS::Lambda::DurableExecution::Client;
        AWS::Lambda::DurableExecution::Client->new;
    };
    return bless {
        function_name => $function_name,
        qualifier     => $args{qualifier},
        client        => $client,
        poll_interval => $args{poll_interval} // 1,
        timeout       => $args{timeout} // 300,
        arn           => undef,
    }, $class;
}

sub client { $_[0]->{client} }

sub execution_arn { $_[0]->{arn} }

sub _arn {
    my ($self, $method) = @_;
    return $self->{arn} // croak "$method: the execution is not started. call start or attach first";
}

sub start {
    my ($self, $event, %args) = @_;
    my $out = $self->{client}->invoke(
        function_name          => $self->{function_name},
        qualifier              => $self->{qualifier},
        payload                => $JSON->encode($event // {}),
        invocation_type        => 'Event',
        durable_execution_name => $args{execution_name},
    );
    my $arn = $out->{DurableExecutionArn};
    croak "the response of Invoke has no DurableExecutionArn. is $self->{function_name} a qualified durable function?"
        unless defined $arn && $arn ne '';
    $self->{arn} = $arn;
    $self->{started} = 1;
    # the asynchronous invocation returns before the service creates the execution.
    $self->{pending_creation} = 1;
    return $arn;
}

sub attach {
    my ($self, $arn) = @_;
    croak 'attach: the execution ARN is required' unless defined $arn && $arn ne '';
    $self->{arn} = $arn;
    $self->{started} = 0;
    $self->{pending_creation} = 0;
    return $self;
}

sub _is_not_found {
    my $error = shift;
    return blessed($error) && $error->can('error_code') && ($error->error_code // '') eq 'ResourceNotFoundException';
}

# returns the execution, or undef if the started execution is not created yet.
sub _get_execution {
    my $self = shift;
    my $arn = $self->{arn};
    my $execution = eval { $self->{client}->get_durable_execution(durable_execution_arn => $arn) };
    if (!$execution) {
        my $error = $@;
        die $error unless $self->{pending_creation} && _is_not_found($error);
        return undef;
    }
    $self->{pending_creation} = 0;
    return $execution;
}

# waits until the started execution is created.
sub _wait_execution {
    my ($self, $method, $timeout) = @_;
    my ($execution) = $self->_poll($method, $timeout, sub {
        my $execution = $self->_get_execution;
        return $execution ? ($execution) : ();
    });
    return $execution;
}

sub run {
    my ($self, $event, %args) = @_;
    $self->start($event, %args);
    return $self->wait_for_result(%args);
}

sub _events {
    my $self = shift;
    my $arn = $self->_arn('events');
    my @events;
    my $marker;
    while (1) {
        my $out = eval {
            $self->{client}->get_durable_execution_history(
                durable_execution_arn  => $arn,
                include_execution_data => 1,
                max_items              => 1000,
                marker                 => $marker,
            );
        };
        if (!$out) {
            my $error = $@;
            # the history may be behind the execution just after it is created.
            die $error unless $self->{started} && !@events && _is_not_found($error);
            return [];
        }
        push @events, @{ $out->{Events} // [] };
        $marker = $out->{NextMarker};
        last unless defined $marker && $marker ne '';
    }
    return \@events;
}

sub _build_result {
    my ($self, $execution) = @_;
    my $events = $self->_events;
    my $status = $execution->{Status} // '';
    $status = 'PENDING' unless $TERMINAL{$status};
    my %output = (Status => $status);
    $output{Result} = $execution->{Result} if $status eq 'SUCCEEDED' && defined $execution->{Result};
    $output{Error} = $execution->{Error} if defined $execution->{Error};

    # the result and the error recorded in the history, if the response omits them.
    my %completed;
    for my $event (@$events) {
        my $type = $event->{EventType} // '';
        my ($key, $value);
        if ($type eq 'ExecutionSucceeded') {
            ($key, $value) = (Result => ($event->{ExecutionSucceededDetails} || {})->{Result});
        } elsif ($type =~ /\AExecution(Failed|TimedOut|Stopped)\z/) {
            ($key, $value) = (Error => ($event->{"${type}Details"} || {})->{Error});
        } else {
            next;
        }
        $completed{$key} = ($value || {})->{Payload};
        # the history truncates a large payload.
        $completed{_truncated}{$key} = 1 if ($value || {})->{Truncated};
    }

    return AWS::Lambda::DurableExecution::Test::Result->new(
        output      => \%output,
        operations  => [ operations_from_events(@$events) ],
        completed   => \%completed,
        invocations => scalar(grep { ($_->{EventType} // '') eq 'InvocationCompleted' } @$events),
        events      => $events,
    );
}

sub result {
    my $self = shift;
    $self->_arn('result');
    my $execution = $self->_get_execution // $self->_wait_execution('result');
    return $self->_build_result($execution);
}

sub _poll {
    my ($self, $method, $timeout, $check) = @_;
    $timeout //= $self->{timeout};
    my $deadline = Time::HiRes::time() + $timeout;
    while (1) {
        my @found = $check->();
        return @found if @found;
        if (Time::HiRes::time() >= $deadline) {
            croak "$method: the execution $self->{arn} is not found after $timeout seconds" if $self->{pending_creation};
            croak "$method: timed out after $timeout seconds";
        }
        Time::HiRes::sleep($self->{poll_interval});
    }
}

sub wait_for_result {
    my ($self, %args) = @_;
    $self->_arn('wait_for_result');
    my ($execution) = $self->_poll('wait_for_result', $args{timeout}, sub {
        my $execution = $self->_get_execution or return ();
        return $TERMINAL{ $execution->{Status} // '' } ? ($execution) : ();
    });
    return $self->_build_result($execution);
}

sub open_callbacks {
    my $self = shift;
    my $result = $self->result;
    return grep { $_->status eq 'STARTED' } $result->operations(type => 'CALLBACK');
}

sub open_callback {
    my ($self, $name) = @_;
    croak 'open_callback: name is required' unless defined $name;
    my @ops = grep { _callback_has_name($_, $name) } $self->open_callbacks;
    croak "open_callback: " . scalar(@ops) . " callbacks named '$name' are open" if @ops > 1;
    return $ops[0];
}

# the callback of wait_for_callback is in a child context that has the name.
sub _callback_has_name {
    my ($op, $name) = @_;
    return 1 if ($op->name // '') eq $name;
    my $parent = $op->parent or return 0;
    return ($parent->sub_type // '') eq 'WaitForCallback' && ($parent->name // '') eq $name;
}

sub wait_for_callback {
    my ($self, $name, %args) = @_;
    croak 'wait_for_callback: name is required' unless defined $name;
    $self->_arn('wait_for_callback');
    my ($callback) = $self->_poll('wait_for_callback', $args{timeout}, sub {
        my $execution = $self->_get_execution or return;
        my $result = $self->_build_result($execution);
        my @ops = grep { $_->status eq 'STARTED' && _callback_has_name($_, $name) } $result->operations(type => 'CALLBACK');
        croak "wait_for_callback: " . scalar(@ops) . " callbacks named '$name' are open" if @ops > 1;
        return @ops if @ops;
        if ($result->status ne 'PENDING') {
            croak "wait_for_callback: the execution doesn't wait for the callback named '$name' (" . $result->_status_summary . ')';
        }
        return;
    });
    return $callback;
}

sub send_callback_success {
    my ($self, %args) = @_;
    $self->{client}->send_callback_success(%args);
    return;
}

sub send_callback_failure {
    my ($self, %args) = @_;
    $self->{client}->send_callback_failure(%args);
    return;
}

sub send_callback_heartbeat {
    my ($self, %args) = @_;
    $self->{client}->send_callback_heartbeat(%args);
    return;
}

1;
__END__

=encoding utf-8

=head1 NAME

AWS::Lambda::DurableExecution::Test::CloudRunner - Run deployed durable functions in tests.

=head1 SYNOPSIS

    use Test::More;
    use AWS::Lambda::DurableExecution::Test::CloudRunner;

    plan skip_all => 'set TEST_FUNCTION_NAME' unless $ENV{TEST_FUNCTION_NAME};

    my $runner = AWS::Lambda::DurableExecution::Test::CloudRunner->new(
        function_name => $ENV{TEST_FUNCTION_NAME}, # a qualified function name, such as my-function:live
    );

    $runner->start({ items => ['apple'] });
    my $callback = $runner->wait_for_callback('approval');
    $runner->send_callback_success(callback_id => $callback->callback_id, result => '"approved"');

    my $result = $runner->wait_for_result;
    is $result->status, 'SUCCEEDED';
    is $result->operation('create-order')->status, 'SUCCEEDED';

    done_testing;

=head1 DESCRIPTION

The runner invokes a deployed durable function, and reads its execution with
C<GetDurableExecution> and C<GetDurableExecutionHistory>.
It returns L<AWS::Lambda::DurableExecution::Test::Result>, the same as L<AWS::Lambda::DurableExecution::Test::LocalRunner>.
The methods C<start>, C<wait_for_callback>, C<send_callback_success> and C<wait_for_result> are common to both runners,
so the same test can run locally and on AWS.

The caller needs the C<lambda:InvokeFunction>, C<lambda:GetDurableExecution>, C<lambda:GetDurableExecutionHistory>
and C<lambda:SendDurableExecutionCallback*> permissions.

=head1 METHODS

=head2 new(%options)

=over

=item function_name

Required. The name or the ARN of the function. Durable functions require a version or an alias,
so include it in the name (C<my-function:live>) or pass C<qualifier>.

=item qualifier

The version or the alias of the function.

=item client

An L<AWS::Lambda::DurableExecution::Client>. The default client reads the credentials and the region from the environment values.

=item poll_interval

The interval of polling, in seconds. The default is 1.

=item timeout

The default timeout of waiting, in seconds. The default is 300.

=back

=head2 start([$event, %options])

Invokes the function asynchronously, and returns the ARN of the execution.
The service creates the execution after Invoke returns,
so the other methods wait until the execution is found.
The C<execution_name> option names the execution. Invoking with the same name doesn't start another execution.

=head2 attach($execution_arn)

Uses the execution that was started elsewhere.

=head2 run([$event, %options])

Starts the execution, and waits for the result.

=head2 wait_for_result(%options)

Waits until the execution completes, and returns an L<AWS::Lambda::DurableExecution::Test::Result>.
C<status> is C<SUCCEEDED>, C<FAILED>, C<TIMED_OUT> or C<STOPPED>.
A paused execution is not complete: it waits until the execution is resumed and completes.
It dies if the execution doesn't complete in C<timeout> seconds.

=head2 result

Returns the current state of the execution. C<status> is C<PENDING> while the execution is running or paused.

The history truncates large payloads. C<result> and C<error> of the result and the operations die
if the payload is truncated; C<raw_result> and C<raw_error> return the truncated payload.

=head2 wait_for_callback($name, %options)

Waits until the execution waits for the callback named C<$name>,
or the callback of C<wait_for_callback> named C<$name>.
Returns the callback as an L<AWS::Lambda::DurableExecution::Test::Operation>.
It dies if the execution completes or C<timeout> seconds pass.

=head2 open_callbacks, open_callback($name)

Return the callbacks that wait for the result now.

=head2 send_callback_success, send_callback_failure, send_callback_heartbeat

Complete the callback. The arguments are the same as L<AWS::Lambda::DurableExecution::Client>.

=head2 execution_arn

The ARN of the execution.

=head1 SEE ALSO

=over

=item L<Testing durable functions|https://docs.aws.amazon.com/durable-execution/testing/>

=back

=cut
