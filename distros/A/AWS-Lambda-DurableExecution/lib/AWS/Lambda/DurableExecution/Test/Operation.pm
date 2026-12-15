package AWS::Lambda::DurableExecution::Test::Operation;
use 5.026000;
use utf8;
use strict;
use warnings;
use Carp qw(croak);
use Storable qw(dclone);
use AWS::Lambda::DurableExecution::Error;
use AWS::Lambda::DurableExecution::Serdes;

my $SERDES = 'AWS::Lambda::DurableExecution::Serdes';

my %DETAILS_KEY = (
    STEP           => 'StepDetails',
    CONTEXT        => 'ContextDetails',
    CALLBACK       => 'CallbackDetails',
    CHAINED_INVOKE => 'ChainedInvokeDetails',
    WAIT           => 'WaitDetails',
);

my %TERMINAL = map { $_ => 1 } qw(SUCCEEDED FAILED TIMED_OUT STOPPED CANCELLED);

# new(raw => \%operation, snapshot => \@operations)
# snapshot is the list of all the operations of the execution, to find the parent and the children.
sub new {
    my ($class, %args) = @_;
    return bless {
        raw      => $args{raw},
        snapshot => $args{snapshot} // [ $args{raw} ],
    }, $class;
}

sub id        { $_[0]->{raw}{Id} }
sub name      { $_[0]->{raw}{Name} }
sub type      { $_[0]->{raw}{Type} }
sub sub_type  { $_[0]->{raw}{SubType} }
sub status    { $_[0]->{raw}{Status} }
sub parent_id { $_[0]->{raw}{ParentId} }

sub is_terminal { $TERMINAL{ $_[0]->status // '' } ? 1 : 0 }

# a copy of the operation in the form of the durable execution APIs.
sub raw {
    my $op = dclone($_[0]->{raw});
    delete $op->{$_} for grep { /^_/ } keys %$op;
    return $op;
}

sub parent {
    my $self = shift;
    my $parent_id = $self->parent_id;
    return undef unless defined $parent_id;
    my ($raw) = grep { $_->{Id} eq $parent_id } @{ $self->{snapshot} };
    return $raw ? (ref $self)->new(raw => $raw, snapshot => $self->{snapshot}) : undef;
}

sub children {
    my $self = shift;
    my $id = $self->id;
    return map { (ref $self)->new(raw => $_, snapshot => $self->{snapshot}) }
        grep { ($_->{ParentId} // '') eq $id } @{ $self->{snapshot} };
}

sub _details {
    my $self = shift;
    my $key = $DETAILS_KEY{ $self->type // '' } // return {};
    return $self->{raw}{$key} // {};
}

sub raw_result { $_[0]->_details->{Result} }

# the history of the cloud truncates a large payload.
sub _check_truncated {
    my ($self, $key) = @_;
    return unless ($self->{raw}{_truncated} || {})->{$key};
    my $name = $self->name // $self->id;
    croak lc($key) . " of the operation '$name' is truncated in the history";
}

sub result {
    my ($self, %args) = @_;
    $self->_check_truncated('Result');
    my $raw = $self->raw_result;
    return undef unless defined $raw;
    my $serdes = $SERDES->coerce($args{serdes}, $SERDES->json);
    return $serdes->deserialize($raw);
}

sub error {
    my $self = shift;
    $self->_check_truncated('Error');
    my $error = $self->_details->{Error};
    return undef unless defined $error;
    return AWS::Lambda::DurableExecution::Error->from_error_object($error);
}

sub attempt {
    my $self = shift;
    return undef unless ($self->type // '') eq 'STEP';
    return $self->_details->{Attempt} // 0;
}

sub callback_id { ($_[0]->type // '') eq 'CALLBACK' ? $_[0]->_details->{CallbackId} : undef }

sub callback_options { $_[0]->{raw}{_callback_options} }

sub wait_seconds { $_[0]->{raw}{_wait_seconds} }

sub function_name {
    my $invoke = $_[0]->{raw}{_invoke} or return undef;
    return $invoke->{options}{FunctionName};
}

sub raw_input {
    my $invoke = $_[0]->{raw}{_invoke} or return undef;
    return $invoke->{payload};
}

sub input {
    my ($self, %args) = @_;
    my $raw = $self->raw_input;
    return undef unless defined $raw;
    my $serdes = $SERDES->coerce($args{serdes}, $SERDES->json);
    return $serdes->deserialize($raw);
}

1;
__END__

=encoding utf-8

=head1 NAME

AWS::Lambda::DurableExecution::Test::Operation - An operation of a durable execution under test.

=head1 SYNOPSIS

    my $op = $result->operation('fetch-user');
    is $op->status, 'SUCCEEDED';
    is_deeply $op->result, { id => 1 };

=head1 DESCRIPTION

A view of an operation that L<AWS::Lambda::DurableExecution::Test::Result> and
L<AWS::Lambda::DurableExecution::Test::LocalRunner> return.
It is a snapshot: it doesn't change when the execution continues.

=head1 METHODS

=head2 id, name, type, sub_type, status, parent_id

The fields of the operation.
C<type> is one of C<STEP>, C<WAIT>, C<CALLBACK>, C<CHAINED_INVOKE> and C<CONTEXT>.
C<sub_type> tells the method that created the operation, such as C<Step>, C<WaitForCallback>, C<Map> and C<MapIteration>.

=head2 is_terminal

Returns true if the operation completed: C<SUCCEEDED>, C<FAILED>, C<TIMED_OUT>, C<STOPPED> or C<CANCELLED>.

=head2 parent, children

The parent operation and the child operations.

=head2 result(%options)

Returns the result of the operation, decoded from JSON.
Pass C<serdes> if the operation used another serializer. See L<AWS::Lambda::DurableExecution::Serdes>.
The result of C<map> and C<parallel> is a hash reference that
L<AWS::Lambda::DurableExecution::BatchResult/from_hash> accepts.

=head2 raw_result

Returns the result as it was checkpointed.

=head2 error

Returns the error of the operation as an L<AWS::Lambda::DurableExecution::Error>.
C<error_type> is the type of the original error.

=head2 attempt

The C<Attempt> field of a step: the number of the failed attempts that were retried.

=head2 callback_id, callback_options

The callback ID, and the timeout options of a callback.

=head2 wait_seconds

The duration of a wait.

=head2 function_name, input(%options), raw_input

The function name and the payload of a chained invoke.

=head2 raw

Returns a copy of the operation in the form of the durable execution APIs.

=cut
