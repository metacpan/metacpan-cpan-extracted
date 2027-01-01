package Praxo::Lifecycle;

use strict;
use warnings;
use Time::HiRes ();
use Scalar::Util qw(blessed);
use Praxo::Errors ();
use Praxo::Execution ();
use Praxo::ExecutionCorrelation ();
use Praxo::Correlation::Model ();

our ($current, $action_id);
my %operations = (
    run => 'run.execute', policy => 'policy.authorize',
    modelAction => 'model.generate', modelAttempt => 'model.generate',
    toolAction => 'tool.invoke', toolAttempt => 'tool.invoke',
);
my %known = (
    AGENT_POLICY_DENIED => ['governance', 'policy.authorize'],
    AGENT_APPROVAL_DENIED => ['governance', 'approval.decide'],
    POLICY_ERROR => ['governance', 'policy.authorize'],
    AGENT_POLICY_FAILED => ['governance', 'policy.authorize'],
    AGENT_CANCELLED => ['lifecycle', 'run.execute'],
    AGENT_DEADLINE_EXCEEDED => ['lifecycle', 'run.execute'],
    AGENT_MAX_STEPS => ['resource', 'run.execute'],
    AGENT_MAX_TOKENS => ['resource', 'run.execute'],
    AGENT_CONTEXT_BUDGET => ['resource', 'context.prepare'],
    AGENT_MODEL_CALL_LIMIT => ['resource', 'model.generate'],
    AGENT_TOOL_CALL_LIMIT => ['resource', 'tool.invoke'],
    AGENT_TOOL_NOT_ALLOWED => ['governance', 'tool.authorize'],
    TOOL_NOT_FOUND => ['tool', 'tool.resolve'],
);

sub new_id {
    my @bytes = map { int(rand(256)) } 1 .. 16;
    $bytes[6] = ($bytes[6] & 15) | 64;
    $bytes[8] = ($bytes[8] & 63) | 128;
    my $hex = unpack('H*', pack('C*', @bytes));
    return join('-', substr($hex, 0, 8), substr($hex, 8, 4),
        substr($hex, 12, 4), substr($hex, 16, 4), substr($hex, 20, 12));
}
sub current { return $current }
sub action_id { return $action_id // '' }

sub classify {
    my ($error, $kind) = @_;
    my $code = Praxo::Errors::error_code($error);
    my $operation = $operations{$kind} // 'run.execute';
    my $category;
    if ($known{$code}) {
        ($category, $operation) = @{ $known{$code} };
    } else {
        ($code, $category) = $kind eq 'policy'
            ? ('AGENT_POLICY_FAILED', 'governance')
            : $kind =~ /^model/ ? ('AGENT_MODEL_FAILED', 'model')
            : $kind =~ /^tool/ ? ('TOOL_INVOCATION_FAILED', 'tool')
            : ('EXECUTION_INTERNAL', 'internal');
    }
    return { code => $code, category => $category, operation => $operation };
}

sub outcome {
    my ($error) = @_;
    my $code = Praxo::Errors::error_code($error);
    return 'policy-denied' if $code =~ /\A(?:AGENT_POLICY_DENIED|AGENT_APPROVAL_DENIED|POLICY_ERROR|AGENT_TOOL_NOT_ALLOWED)\z/;
    return 'cancelled' if $code eq 'AGENT_CANCELLED';
    return 'timeout' if $code eq 'AGENT_DEADLINE_EXCEEDED';
    return 'failed';
}

sub with_run {
    my ($observer, $run_id, $session_id, $code) = @_;
    my $correlation = Praxo::ExecutionCorrelation::current() // {};
    local $current = $observer ? {
        observer => $observer, active => [], identity => {
            run_id => $run_id, session_id => $session_id // '',
            root_run_id => $correlation->{root_run_id} // $run_id,
            parent_run_id => $correlation->{parent_run_id} // '',
        },
    } : undef;
    local $action_id = '';
    return span('run', $code);
}

sub with_action {
    my ($id, $code) = @_;
    local $action_id = $id;
    my $correlation = Praxo::ExecutionCorrelation::current();
    my ($previous_action, $previous_attempt);
    if ($correlation) {
        $previous_action = $correlation->{action_id};
        $previous_attempt = $correlation->{attempt_id};
        $correlation->{action_id} = $id;
        $correlation->{attempt_id} = '';
    }
    my $want = wantarray;
    my (@values, $value);
    my $ok = eval {
        if ($want) { @values = $code->() }
        elsif (defined $want) { $value = $code->() }
        else { $code->() }
        1;
    };
    my $error = $@;
    if ($correlation) {
        $correlation->{action_id} = $previous_action if defined $previous_action;
        $correlation->{action_id} = undef unless defined $previous_action;
        $correlation->{attempt_id} = $previous_attempt if defined $previous_attempt;
        $correlation->{attempt_id} = undef unless defined $previous_attempt;
    }
    die $error unless $ok;
    return $want ? @values : $value;
}

sub check {
    my ($options) = @_;
    Praxo::Execution::check_deadline();
    my $value = $options->{cancellation};
    return unless defined $value;
    my $cancelled = ref($value) eq 'CODE' ? $value->()
        : blessed($value) && $value->can('cancelled') ? $value->cancelled : $value;
    Praxo::Errors::praxo_error('AGENT_CANCELLED', 'run cancelled') if $cancelled;
}

sub action {
    my ($kind, $code) = @_;
    return with_action(new_id(), sub { return span($kind, $code) });
}

sub start {
    my ($kind) = @_;
    return undef unless $current;
    my $event = {
        %{ $current->{identity} }, kind => $kind, phase => 'start',
        action_id => action_id(),
        attempt_id => $kind =~ /Attempt\z/ ? new_id() : '',
        event_id => new_id(), at => Time::HiRes::time(),
    };
    push @{ $current->{active} }, $event;
    _notify($event);
    return $event;
}

sub finish {
    my ($event, $error) = @_;
    return unless $event && $current;
    my $active = $current->{active};
    my $found = grep { $_ == $event } @$active;
    return unless $found;
    @$active = grep { $_ != $event } @$active;
    _notify({
        %$event, phase => 'end', at => Time::HiRes::time(), event_id => new_id(),
        outcome => defined($error) ? outcome($error) : 'completed',
        error => defined($error) ? classify($error, $event->{kind}) : undef,
    });
}

sub span {
    my ($kind, $code) = @_;
    return $code->() unless $current;
    my $event = start($kind);
    my $correlation = Praxo::ExecutionCorrelation::current();
    my $previous_attempt;
    if ($event && $kind =~ /Attempt\z/ && $correlation) {
        $previous_attempt = $correlation->{attempt_id};
        $correlation->{attempt_id} = $event->{attempt_id};
    }
    my $want = wantarray;
    my (@values, $value);
    my $ok = eval {
        if ($want) { @values = $code->() }
        elsif (defined $want) { $value = $code->() }
        else { $code->() }
        1;
    };
    my $error = $ok ? undef : $@;
    if ($event && $kind =~ /Attempt\z/ && $correlation) {
        $correlation->{attempt_id} = $previous_attempt if defined $previous_attempt;
        $correlation->{attempt_id} = undef unless defined $previous_attempt;
    }
    if ($kind eq 'run') {
        finish($_, $error) for reverse @{ $current->{active} };
    } else { finish($event, $error) }
    die $error unless $ok;
    return $want ? @values : $value;
}

sub _notify {
    my ($event) = @_;
    my $observer = $current->{observer};
    local $@;
    eval {
        my $copy = { %$event };
        $copy->{error} = { %{ $event->{error} } } if $event->{error};
        if (ref($observer) eq 'CODE') { $observer->($copy) }
        elsif (blessed($observer) && $observer->can('observe_lifecycle')) {
            $observer->observe_lifecycle($copy);
        }
        1;
    };
}

1;
