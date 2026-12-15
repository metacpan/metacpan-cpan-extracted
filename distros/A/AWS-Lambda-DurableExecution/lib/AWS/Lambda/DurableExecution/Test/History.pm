package AWS::Lambda::DurableExecution::Test::History;
use 5.026000;
use utf8;
use strict;
use warnings;
use Exporter 'import';

our @EXPORT_OK = qw(operations_from_events);

my %TYPE = (
    Step          => 'STEP',
    Wait          => 'WAIT',
    Callback      => 'CALLBACK',
    ChainedInvoke => 'CHAINED_INVOKE',
    Context       => 'CONTEXT',
);

my %STATUS = (
    Started   => 'STARTED',
    Succeeded => 'SUCCEEDED',
    Failed    => 'FAILED',
    TimedOut  => 'TIMED_OUT',
    Stopped   => 'STOPPED',
    Cancelled => 'CANCELLED',
);

my %TERMINAL = map { $_ => 1 } qw(SUCCEEDED FAILED TIMED_OUT STOPPED CANCELLED);

my %DETAILS_KEY = (
    STEP           => 'StepDetails',
    CONTEXT        => 'ContextDetails',
    CALLBACK       => 'CallbackDetails',
    CHAINED_INVOKE => 'ChainedInvokeDetails',
    WAIT           => 'WaitDetails',
);

my $TYPE_RE = join '|', sort { length $b <=> length $a } keys %TYPE;
my $STATUS_RE = join '|', keys %STATUS;

sub _ms {
    my $seconds = shift;
    return undef unless defined $seconds;
    return int($seconds * 1000 + 0.5);
}

# Build the operations from the history events of GetDurableExecutionHistory.
# The operations are in the same form as the operations of the durable execution APIs,
# in the order they were started. The execution itself is excluded.
sub operations_from_events {
    my @events = @_;
    my %by_id;
    my @order;
    for my $event (@events) {
        my $id = $event->{Id};
        next unless defined $id;
        my ($prefix, $suffix) = ($event->{EventType} // '') =~ /\A($TYPE_RE)($STATUS_RE)\z/ or next;
        my $type = $TYPE{$prefix};
        my $status = $STATUS{$suffix};
        my $op = $by_id{$id};
        if (!$op) {
            $op = $by_id{$id} = { Id => $id };
            push @order, $id;
        } elsif ($status eq 'STARTED' && $TERMINAL{ $op->{Status} // '' }) {
            # the operation was lost, and it starts again.
            # the retries of a step start from PENDING, and they keep the details.
            %$op = (Id => $id);
        }
        for my $key (qw(Name ParentId SubType)) {
            $op->{$key} = $event->{$key} if defined $event->{$key};
        }
        $op->{Type} = $type;
        $op->{Status} = $status;
        my $details = $event->{"$event->{EventType}Details"} || {};
        my $op_details = $op->{ $DETAILS_KEY{$type} } //= {};
        my $timestamp = _ms($event->{EventTimestamp});

        if ($status eq 'STARTED') {
            $op->{StartTimestamp} //= $timestamp;
            if ($type eq 'STEP') {
                delete $op_details->{NextAttemptTimestamp};
            } elsif ($type eq 'WAIT') {
                $op->{_wait_seconds} = $details->{Duration};
                $op->{_due} = _ms($details->{ScheduledEndTimestamp});
                $op_details->{ScheduledEndTimestamp} = $op->{_due} if defined $op->{_due};
            } elsif ($type eq 'CALLBACK') {
                $op_details->{CallbackId} = $details->{CallbackId};
                my %options;
                $options{TimeoutSeconds} = $details->{Timeout} if defined $details->{Timeout};
                $options{HeartbeatTimeoutSeconds} = $details->{HeartbeatTimeout} if defined $details->{HeartbeatTimeout};
                $op->{_callback_options} = \%options if %options;
            } elsif ($type eq 'CHAINED_INVOKE') {
                my %options;
                $options{FunctionName} = $details->{FunctionName} if defined $details->{FunctionName};
                $options{TenantId} = $details->{TenantId} if defined $details->{TenantId};
                $op->{_invoke} = {
                    payload => ($details->{Input} || {})->{Payload},
                    options => \%options,
                };
            }
            next;
        }

        my $key = $status eq 'SUCCEEDED' ? 'Result' : 'Error';
        my $value = $details->{$key} || {};
        $op_details->{$key} = $value->{Payload} if defined $value->{Payload};
        # the history truncates a large payload.
        if ($value->{Truncated}) {
            $op->{_truncated}{$key} = 1;
        } elsif ($op->{_truncated}) {
            delete $op->{_truncated}{$key};
            delete $op->{_truncated} unless %{ $op->{_truncated} };
        }
        $op->{EndTimestamp} = $timestamp;

        if ($type eq 'STEP' && (my $retry = $details->{RetryDetails})) {
            $op_details->{Attempt} = $retry->{CurrentAttempt} if defined $retry->{CurrentAttempt};
            if (defined $retry->{NextAttemptDelaySeconds}) {
                # the step will be retried.
                $op->{Status} = 'PENDING';
                delete $op->{EndTimestamp};
                $op->{_retry_delay} = $retry->{NextAttemptDelaySeconds};
                $op->{_due} = $timestamp + $retry->{NextAttemptDelaySeconds} * 1000 if defined $timestamp;
                $op_details->{NextAttemptTimestamp} = $op->{_due} if defined $op->{_due};
            }
        }
    }
    for my $op (values %by_id) {
        my $key = $DETAILS_KEY{ $op->{Type} };
        delete $op->{$key} if $op->{Type} ne 'STEP' && !%{ $op->{$key} };
    }
    return map { $by_id{$_} } @order;
}

1;
__END__

=encoding utf-8

=head1 NAME

AWS::Lambda::DurableExecution::Test::History - Build operations from the history events.

=head1 SYNOPSIS

    use AWS::Lambda::DurableExecution::Test::History qw(operations_from_events);
    my @operations = operations_from_events(@events);

=head1 DESCRIPTION

L<AWS::Lambda::DurableExecution::Test::CloudRunner> uses this module to build the operations of
L<AWS::Lambda::DurableExecution::Test::Result> from the events of C<GetDurableExecutionHistory>.

=head1 FUNCTIONS

=head2 operations_from_events(@events)

Returns the operations in the form of the durable execution APIs, in the order they were started.
The events must include the execution data (C<IncludeExecutionData>) to have the payloads.

=cut
