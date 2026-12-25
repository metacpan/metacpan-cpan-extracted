package Test2::Tools::FastCheck::Precondition;

use v5.36;

# Ported from src/check/precondition/{Pre,PreconditionFailure}.ts

use Exporter 'import';
use Scalar::Util qw(blessed);

our @EXPORT_OK = qw(pre is_precondition_failure);

sub new ($class, $interrupt_execution = !!0) {
    return bless { interrupt_execution => $interrupt_execution }, $class;
}

sub interrupt_execution ($self) { $self->{interrupt_execution} }

sub is_precondition_failure ($error) { blessed($error) && $error->isa(__PACKAGE__) }

# Abandon the current run without failing it when the condition is not fulfilled. Arguments are
# evaluated in list context, where a match gives nothing if it fails, and all its captures otherwise.
# The only capture of a match, when false, cannot be told from a false condition: the run is skipped.
sub pre (@condition) {
    die __PACKAGE__->new unless @condition == 1 ? $condition[0] : @condition;
    return;
}

1;
