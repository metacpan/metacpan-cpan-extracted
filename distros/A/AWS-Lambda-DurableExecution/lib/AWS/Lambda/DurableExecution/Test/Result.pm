package AWS::Lambda::DurableExecution::Test::Result;
use 5.026000;
use utf8;
use strict;
use warnings;
use Carp qw(croak);
use JSON::XS ();
use AWS::Lambda::DurableExecution::Error;
use AWS::Lambda::DurableExecution::Test::Operation;

my $JSON = JSON::XS->new->allow_nonref->canonical;

my %CONDITION_KEY = (
    type      => 'Type',
    sub_type  => 'SubType',
    name      => 'Name',
    status    => 'Status',
    parent_id => 'ParentId',
);

# new(output => \%handler_output, operations => \@raw_operations, ...)
sub new {
    my ($class, %args) = @_;
    return bless {
        output      => $args{output},
        operations  => $args{operations} // [],
        completed   => $args{completed},
        invocations => $args{invocations} // 0,
        events      => $args{events} // [],
        cap_reached => $args{cap_reached} ? 1 : 0,
    }, $class;
}

sub status      { $_[0]->{output}{Status} }
sub output      { $_[0]->{output} }
sub invocations { $_[0]->{invocations} }
sub cap_reached { $_[0]->{cap_reached} }

sub events {
    my ($self, @types) = @_;
    my @events = @{ $self->{events} };
    if (@types) {
        my %types = map { $_ => 1 } @types;
        @events = grep { $types{ $_->{EventType} } } @events;
    }
    return @events;
}

sub raw_result {
    my $self = shift;
    return ($self->_raw_result)[0];
}

# returns the result, and whether it is truncated.
sub _raw_result {
    my $self = shift;
    return undef unless ($self->status // '') eq 'SUCCEEDED';
    my $result = $self->{output}{Result};
    # a large result is checkpointed on the execution instead of the response.
    if ((!defined $result || $result eq '') && $self->{completed}) {
        return ($self->{completed}{Result}, ($self->{completed}{_truncated} || {})->{Result});
    }
    return $result;
}

sub result {
    my $self = shift;
    my ($raw, $truncated) = $self->_raw_result;
    croak 'the result of the execution is truncated in the history' if $truncated;
    return undef if !defined $raw || $raw eq '';
    return $JSON->decode($raw);
}

sub raw_error {
    my $self = shift;
    return ($self->_raw_error)[0];
}

# returns the error, and whether it is truncated.
sub _raw_error {
    my $self = shift;
    my $status = $self->status // '';
    return undef if $status eq 'SUCCEEDED' || $status eq 'PENDING' || $status eq '';
    my $error = $self->{output}{Error};
    # a large error is checkpointed on the execution instead of the response.
    if (!defined $error && $self->{completed}) {
        return ($self->{completed}{Error} // {}, ($self->{completed}{_truncated} || {})->{Error});
    }
    return $error // {};
}

# the status and the error, for the messages of the runners.
sub _status_summary {
    my $self = shift;
    my $summary = 'status: ' . ($self->status // '');
    my $error = $self->raw_error;
    if (ref $error eq 'HASH' && grep { defined } @$error{qw(ErrorType ErrorMessage)}) {
        $summary .= ', error: ' . join ': ', grep { defined && $_ ne '' } @$error{qw(ErrorType ErrorMessage)};
    }
    return $summary;
}

sub error {
    my $self = shift;
    my ($error, $truncated) = $self->_raw_error;
    croak 'the error of the execution is truncated in the history' if $truncated;
    return undef unless defined $error;
    return AWS::Lambda::DurableExecution::Error->from_error_object($error);
}

sub _wrap {
    my ($self, @raw) = @_;
    return map {
        AWS::Lambda::DurableExecution::Test::Operation->new(raw => $_, snapshot => $self->{operations})
    } @raw;
}

sub operations {
    my ($self, %cond) = @_;
    for my $key (keys %cond) {
        croak "unknown condition: $key" unless $CONDITION_KEY{$key};
    }
    my @ops = grep {
        my $op = $_;
        !grep {
            my $value = $op->{ $CONDITION_KEY{$_} };
            defined $cond{$_} ? (!defined $value || $value ne $cond{$_}) : defined $value;
        } keys %cond;
    } @{ $self->{operations} };
    return $self->_wrap(@ops);
}

sub operation {
    my ($self, $name, $index) = @_;
    croak 'operation: name is required' unless defined $name;
    my @ops = grep { ($_->{Name} // '') eq $name } @{ $self->{operations} };
    if (!defined $index) {
        croak "operation: there are " . scalar(@ops) . " operations named '$name'. specify the index" if @ops > 1;
        $index = 0;
    }
    return undef unless $ops[$index];
    return ($self->_wrap($ops[$index]))[0];
}

sub operation_by_index {
    my ($self, $index) = @_;
    my $op = $self->{operations}[$index] or return undef;
    return ($self->_wrap($op))[0];
}

sub signature {
    my $self = shift;
    return [ map {
        +{
            type   => $_->{Type},
            (defined $_->{SubType} ? (sub_type => $_->{SubType}) : ()),
            (defined $_->{Name} ? (name => $_->{Name}) : ()),
            status => $_->{Status},
        }
    } @{ $self->{operations} } ];
}

sub format_tree {
    my $self = shift;
    my $ops = $self->{operations};
    my %ids = map { $_->{Id} => 1 } @$ops;
    my %children;
    my @roots;
    for my $op (@$ops) {
        if (defined $op->{ParentId} && $ids{ $op->{ParentId} }) {
            push @{ $children{ $op->{ParentId} } }, $op;
        } else {
            push @roots, $op;
        }
    }
    my $out = '';
    my $walk;
    $walk = sub {
        my ($op, $depth) = @_;
        my $line = ('  ' x $depth) . ($op->{Name} // '(unnamed)');
        $line .= ' [' . $op->{Type} . (defined $op->{SubType} ? "/$op->{SubType}" : '') . ']';
        $line .= " $op->{Status}";
        my $details = $op->{StepDetails};
        $line .= " attempt=$details->{Attempt}" if $details && $details->{Attempt};
        my ($error) = map { $_->{Error} // () } grep { ref $_ eq 'HASH' }
            map { $op->{$_} } qw(StepDetails ContextDetails CallbackDetails ChainedInvokeDetails);
        if ($error) {
            my $message = join ': ', grep { defined && $_ ne '' } $error->{ErrorType}, $error->{ErrorMessage};
            ($message) = split /\n/, $message;
            $line .= " error=$message" if defined $message && $message ne '';
        }
        $out .= "$line\n";
        $walk->($_, $depth + 1) for @{ $children{ $op->{Id} } // [] };
    };
    $walk->($_, 0) for @roots;
    undef $walk;
    return $out;
}

sub operation_by_id {
    my ($self, $id) = @_;
    my ($op) = grep { $_->{Id} eq $id } @{ $self->{operations} };
    return undef unless $op;
    return ($self->_wrap($op))[0];
}

1;
__END__

=encoding utf-8

=head1 NAME

AWS::Lambda::DurableExecution::Test::Result - The result of a durable execution under test.

=head1 SYNOPSIS

    my $result = $runner->run({ user_id => 1 });
    is $result->status, 'SUCCEEDED';
    is_deeply $result->result, { name => 'perl' };
    is $result->operation('fetch-user')->status, 'SUCCEEDED';

=head1 DESCRIPTION

L<AWS::Lambda::DurableExecution::Test::LocalRunner> returns this object.
It is a snapshot of the execution at the end of the run.

=head1 METHODS

=head2 status

C<SUCCEEDED>, C<FAILED> or C<PENDING>.
The result of L<AWS::Lambda::DurableExecution::Test::CloudRunner> may also be C<TIMED_OUT> or C<STOPPED>.
C<PENDING> means that the execution waits for a callback or a chained invoke,
or that the runner reached C<max_invocations> (see L</cap_reached>).

=head2 result

Returns the value that the workflow returned, decoded from JSON.
It is C<undef> unless the execution succeeded.

=head2 raw_result

Returns the result in JSON.

=head2 error

Returns the error of the failed execution as an L<AWS::Lambda::DurableExecution::Error>.
C<error_type> is the type of the original error, and C<message> is its message.
It is C<undef> unless the execution failed.

=head2 raw_error

Returns the error object of the failed execution: a hash reference that has
C<ErrorType>, C<ErrorMessage>, C<ErrorData> and C<StackTrace>.

=head2 cap_reached

Returns true if the runner stopped because it reached C<max_invocations>.

=head2 invocations

The number of the invocations of the handler since the execution started.

=head2 events([@event_types])

Returns the history events of the execution, oldest first, in the form of C<GetDurableExecutionHistory>.
Pass event types such as C<StepFailed> to filter the events.
L<AWS::Lambda::DurableExecution::Test::LocalRunner> records them on the virtual clock:
an event for each checkpointed update and for each completion by the runner,
C<InvocationCompleted> for each invocation, and the start and the end of the execution.

    my ($failed) = $result->events('StepFailed');
    is $failed->{StepFailedDetails}{RetryDetails}{CurrentAttempt}, 1;

=head2 operations(%conditions)

Returns the operations as L<AWS::Lambda::DurableExecution::Test::Operation>, in the order they were started.
It includes the operations in child contexts.
The conditions C<type>, C<sub_type>, C<name>, C<status> and C<parent_id> filter the operations.
Pass C<< parent_id => undef >> to get the top-level operations.

    my @failed = $result->operations(type => 'STEP', status => 'FAILED');

=head2 operation($name [, $index])

Returns the operation named C<$name>, or C<undef>.
It dies if more than one operation has the name and C<$index> is not given.
C<$index> selects one of them, from 0.

=head2 operation_by_index($index)

Returns the C<$index>-th operation, from 0.

=head2 operation_by_id($id)

Returns the operation that has the ID.

=head2 signature

Returns the shape of the operations: an array reference of hash references that have
C<type>, C<sub_type>, C<name> and C<status>, in the order the operations were started.
It doesn't have IDs or timestamps, so it is stable across runs.
Compare it with the expected one to detect changes of the checkpoints:
a different version of your workflow or of this module may break the running executions.

    is_deeply $result->signature, [
        { type => 'STEP', sub_type => 'Step', name => 'create-order', status => 'SUCCEEDED' },
        { type => 'WAIT', sub_type => 'Wait', name => 'wait-for-shipping', status => 'SUCCEEDED' },
    ];

=head2 format_tree

Returns the operations as an indented tree, for diagnostics.

    diag $result->format_tree;
    # create-order [STEP/Step] SUCCEEDED
    # approval [CONTEXT/WaitForCallback] STARTED
    #   approval create callback id [CALLBACK/Callback] STARTED

=head2 output

Returns the raw output of the last invocation of the handler.

=cut
