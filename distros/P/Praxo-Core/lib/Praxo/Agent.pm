package Praxo::Agent;

use strict;
use warnings;
use Exporter 'import';
use Scalar::Util qw(looks_like_number);
use Praxo::Json ();
use Praxo::Models ();
use Praxo::Errors qw(praxo_error error_code);
use Praxo::Execution ();
use Praxo::ExecutionCorrelation ();

our @EXPORT_OK = qw(run_agent);

package Praxo::Agent::FuncTool;

sub new {
    my ($class, $name, $description, $function, $parameters, $risk) = @_;
    return bless {
        name => $name // '',
        description => $description // '',
        function => $function,
        parameters => $parameters,
        risk => $risk,
    }, $class;
}

sub name { $_[0]->{name} }
sub description { $_[0]->{description} }
sub invoke { $_[0]->{function}->($_[1]) }

sub spec {
    my ($self) = @_;
    return Praxo::Models::tool_spec(
        name => $self->{name},
        description => $self->{description},
        parameters => $self->{parameters},
        risk => $self->{risk},
    );
}

package Praxo::Agent::ToolRegistry;

sub new {
    my ($class) = @_;
    return bless { tools => {} }, $class;
}

sub register {
    my ($self, $tool) = @_;
    my $name = ref($tool) ? $tool->name : $tool->{name};
    $self->{tools}{$name} = $tool;
    return $tool;
}

sub get {
    my ($self, $name) = @_;
    Praxo::Errors::praxo_error('TOOL_NOT_FOUND', "tool not found: $name")
        unless exists $self->{tools}{$name};
    return $self->{tools}{$name};
}

sub specs {
    my ($self) = @_;
    my @specs = map {
        if (ref($_) && ref($_) ne 'HASH' && $_->can('spec')) {
            $_->spec;
        } else {
            my $name = ref($_) ? $_->name : $_->{name};
            my $description = ref($_) ? $_->description : $_->{description};
            my ($parameters, $risk);
            if (ref($_) && ref($_) ne 'HASH') {
                $parameters = $_->can('parameters') ? $_->parameters : $_->{parameters};
                $risk = $_->can('risk') ? $_->risk : $_->{risk};
            } else {
                $parameters = $_->{parameters};
                $risk = $_->{risk};
            }
            Praxo::Models::tool_spec(
                name => $name,
                description => $description,
                parameters => $parameters,
                risk => $risk,
            )
        }
    } values %{ $self->{tools} };
    return [ sort { $a->{name} cmp $b->{name} } @specs ];
}

package Praxo::Agent::AgentOptions;

sub new {
    my ($class, $model) = @_;
    return bless {
        model => $model,
        tools => undef,
        events => undef,
        policy => undef,
        system_prompt => '',
        context => undef,
        max_steps => 8,
        max_tokens => 0,
        tool_choice => undef,
        allowed_tools => [],
        on_delta => undef,
        on_stream => undef,
        middleware => [],
        model_middleware => [],
        on_tool_result => undef,
        cancellation => undef,
        max_parallel_tools => 1,
        require_policy => 0,
        require_tool_scope => 0,
        interrupt_on => [],
        on_interrupt_decision => undef,
        on_interrupt => undef,
        deadline => undef,
        outcome_ledger => undef,
    }, $class;
}

package Praxo::Agent::StaticModel;

sub new {
    my ($class, $content) = @_;
    return bless { content => $content // '' }, $class;
}

sub generate {
    my ($self, $request) = @_;
    return Praxo::Models::response(
        message => Praxo::Models::message_assistant($self->{content}),
    );
}

package Praxo::Agent::Agent;

my $run_sequence = 0;

sub new {
    my ($class, $options) = @_;
    Praxo::Errors::praxo_error(
        'AGENT_INVALID_OPTIONS',
        'agent: require policy: policy is required',
    ) if $options->{require_policy} && !$options->{policy};
    Praxo::Errors::praxo_error(
        'AGENT_INVALID_OPTIONS',
        'agent: require tool scope: allowed_tools must not be empty',
    ) if $options->{require_tool_scope} && !@{ $options->{allowed_tools} // [] };
    return bless { options => $options }, $class;
}

sub _deadline_error {
    my $error;
    eval {
        Praxo::Errors::praxo_error(
            'AGENT_DEADLINE_EXCEEDED', 'agent: execution deadline exceeded',
        );
        1;
    };
    $error = $@;
    return $error;
}

sub run {
    my ($self, $session, $prompt) = @_;
    my $options = $self->{options};
    my $deadline = $options->{deadline};
    my $run_id = 'run-' . time() . '-' . (++$run_sequence);
    return Praxo::ExecutionCorrelation::_run_scope(
        $run_id, $session->{id}, sub {
            if (defined $deadline
                && (!looks_like_number($deadline) || $deadline <= 0)) {
                die _deadline_error();
            }
            if (defined $deadline) {
                return Praxo::Execution::with_deadline_scope($deadline, sub {
                    return $self->_run_impl($session, $prompt, $run_id);
                });
            }
            return $self->_run_impl($session, $prompt, $run_id);
        },
    );
}

sub _run_impl {
    my ($self, $session, $prompt, $run_id) = @_;
    my $options = $self->{options};
    my $max_steps = ($options->{max_steps} // 0) > 0 ? $options->{max_steps} : 8;
    my @messages = @{ $session->{messages} // [] };
    if (length($options->{system_prompt} // '')) {
        unshift @messages, Praxo::Models::message_text(
            Praxo::Models::SYSTEM, $options->{system_prompt},
        );
    }
    push @messages, Praxo::Models::message_text(Praxo::Models::USER, $prompt // '');
    my $usage = Praxo::Models::usage();
    my $step = 0;
    my $result;
    my $committed = 0;
    my $ok = eval {
        Praxo::Execution::check_deadline();
        _emit($options, 'run.started', $session->{id}, $run_id);
        for $step (1 .. $max_steps) {
            Praxo::Execution::check_deadline();
            _authorize($options, Praxo::Models::action(
                kind => 'model.generate', session_id => $session->{id},
            ));
            if ($options->{context}) {
                my ($compacted, $context_ok) = $options->{context}->compact(\@messages);
                Praxo::Errors::praxo_error('AGENT_CONTEXT_BUDGET', 'context budget') unless $context_ok;
                @messages = @$compacted;
            }
            my $request = Praxo::Models::request(
                messages => \@messages,
                tools => $options->{tools} ? $options->{tools}->specs() : [],
                tool_choice => $options->{tool_choice},
            );
            Praxo::Execution::check_deadline();
            my $response = $options->{on_delta} && $options->{model}->can('generate_stream')
                ? $options->{model}->generate_stream($request, $options->{on_delta})
                : $options->{model}->generate($request);
            Praxo::Execution::check_deadline();
            $usage = Praxo::Models::usage_plus($usage, $response->{usage} // {});
            my $total = ($usage->{inputTokens} // 0) + ($usage->{outputTokens} // 0);
            Praxo::Errors::praxo_error('AGENT_MAX_TOKENS', 'token budget')
                if ($options->{max_tokens} // 0) > 0 && $total > $options->{max_tokens};
            my $message = $response->{message};
            push @messages, $message;
            my $calls = $message->{toolCalls} // [];
            if (!@$calls) {
                $result = Praxo::Models::run_result(
                    run_id => $run_id,
                    output => $message->{content} // '',
                    steps => $step,
                    usage => $usage,
                );
                $committed = 1;
                _emit($options, 'run.completed', $session->{id}, $run_id);
                eval {
                    Praxo::Execution::record_outcome(
                        $options->{outcome_ledger},
                        run_id => $run_id,
                        session_id => $session->{id},
                        state => 'succeeded',
                        reason => 'OK',
                        effect_certainty => 'unknown',
                        retry_authorized => 0,
                    );
                    1;
                } or do {
                    Praxo::Errors::attach_result_secondary($result, $@);
                };
                last;
            }
            for my $call (@$calls) {
                push @messages, _invoke_tool($options, $call, $run_id, $session->{id});
            }
        }
        if (!$result) {
            Praxo::Errors::praxo_error('AGENT_MAX_STEPS', 'maximum steps');
        }
        1;
    };
    if (!$ok) {
        my $error = $@;
        if (Praxo::Execution::deadline_expired()
            && error_code($error) ne 'AGENT_DEADLINE_EXCEEDED') {
            my $deadline_error = _deadline_error();
            Praxo::Errors::attach_secondary($deadline_error, $error);
            $error = $deadline_error;
        }
        if (!$committed
            && Praxo::Errors::error_code($error) eq 'AGENT_CANCELLED') {
            eval {
                _emit_stream($options, $run_id, $session->{id}, 'values', 0, {
                    status => 'cancelled',
                    reason => 'AGENT_CANCELLED',
                });
                1;
            } or Praxo::Errors::attach_secondary($error, $@);
        }
        eval {
            _emit($options, 'run.failed', $session->{id}, $run_id, {
                error => "$error",
            });
            1;
        } or Praxo::Errors::attach_secondary($error, $@);
        eval {
            my $code = error_code($error);
            my $state = $code eq 'AGENT_CANCELLED' ? 'cancelled' : 'failed';
            my $reason = $code eq '' ? 'EXECUTION_INTERNAL' : $code;
            Praxo::Execution::record_outcome(
                $options->{outcome_ledger},
                run_id => $run_id,
                session_id => $session->{id},
                state => $state,
                reason => $reason,
                effect_certainty => 'unknown',
                retry_authorized => 0,
            );
            1;
        } or Praxo::Errors::attach_secondary($error, $@);
        die $error;
    }
    return $result;
}

sub _invoke_tool {
    my ($options, $call, $run_id, $session_id) = @_;
    my $original_name = $call->{name};
    my $original_arguments = _deep_copy($call->{arguments} // {});
    Praxo::Errors::praxo_error(
        'AGENT_INVALID_OPTIONS',
        "agent: tool $original_name is not allowed",
    ) unless _tool_allowed($options, $original_name);
    _authorize($options, Praxo::Models::action(
        kind => 'tool.invoke', session_id => $session_id,
        tool_name => $original_name, arguments => $original_arguments,
    ));
    Praxo::Errors::praxo_error('TOOL_NOT_FOUND', 'tool is not registered')
        unless $options->{tools};
    Praxo::Errors::praxo_error(
        'AGENT_INVALID_OPTIONS',
        "agent: tool $call->{name} is not allowed",
    ) unless _tool_allowed($options, $call->{name});
    my ($skip, $result) = _apply_interrupt(
        $options, $call, $run_id, $session_id,
    );
    if ($skip) {
        return Praxo::Models::message_tool(
            Praxo::Json::stringify($result // ''),
            $call->{id} // '',
        );
    }
    Praxo::Errors::praxo_error(
        'AGENT_INVALID_OPTIONS',
        "agent: tool $call->{name} is not allowed",
    ) unless _tool_allowed($options, $call->{name});
    if ($call->{name} ne $original_name
        || !Praxo::Json::equals($call->{arguments} // {}, $original_arguments)) {
        _authorize($options, Praxo::Models::action(
            kind => 'tool.invoke', session_id => $session_id,
            tool_name => $call->{name}, arguments => $call->{arguments},
        ));
    }
    my $tool = $options->{tools}->get($call->{name});
    _emit($options, 'tool.call', $session_id, $run_id, {
        name => $call->{name}, arguments => _deep_copy($call->{arguments} // {}),
    });
    Praxo::Execution::check_deadline();
    my $value = $tool->invoke($call->{arguments} // {});
    Praxo::Execution::check_deadline();
    return Praxo::Models::message_tool(
        Praxo::Json::stringify($value),
        $call->{id} // '',
    );
}

sub _apply_interrupt {
    my ($options, $call, $run_id, $session_id) = @_;
    return (0, undef) unless _interrupt_on($options, $call->{name});
    my $handler = $options->{on_interrupt_decision};
    my $approval = $options->{on_interrupt};
    Praxo::Errors::praxo_error(
        'AGENT_INTERRUPT_UNHANDLED',
        'agent: approval handler not configured: ' . $call->{name},
    ) unless $handler || $approval;
    _emit($options, 'tool.interrupt', $session_id, $run_id, {
        name => $call->{name},
        arguments => _deep_copy($call->{arguments} // {}),
    });
    my $snapshot = {
        id => $call->{id} // '',
        name => $call->{name} // '',
        arguments => _deep_copy($call->{arguments} // {}),
    };
    my $interrupt_call = {
        id => $call->{id} // '',
        name => $call->{name} // '',
        arguments => _deep_copy($call->{arguments} // {}),
    };
    my $interrupt = Praxo::Models::interrupt(
        run_id => $run_id,
        session_id => $session_id,
        call => $interrupt_call,
    );
    my $unchanged = sub {
        return ($call->{id} // '') eq $snapshot->{id}
            && ($call->{name} // '') eq $snapshot->{name}
            && Praxo::Json::equals($call->{arguments} // {}, $snapshot->{arguments})
            && ($interrupt->{call}{id} // '') eq $snapshot->{id}
            && ($interrupt->{call}{name} // '') eq $snapshot->{name}
            && Praxo::Json::equals(
                $interrupt->{call}{arguments} // {}, $snapshot->{arguments});
    };
    my $ensure_unchanged = sub {
        return if $unchanged->();
        Praxo::Errors::praxo_error(
            'AGENT_APPROVAL_DENIED',
            'agent: tool call denied by approval: ' . $snapshot->{name}
                . ': arguments changed after approval',
        );
    };
    if ($handler) {
        my $decision = $handler->($interrupt);
        $ensure_unchanged->();
        Praxo::Errors::praxo_error(
            'AGENT_INTERRUPT_DECISION_INVALID',
            'agent: invalid interrupt decision',
        ) unless ref($decision) eq 'HASH';
        my $action = $decision->{action} // '';
        if ($action eq Praxo::Models::INTERRUPT_APPROVE()) {
            return (0, undef);
        }
        if ($action eq Praxo::Models::INTERRUPT_EDIT()) {
            Praxo::Errors::praxo_error(
                'AGENT_INTERRUPT_DECISION_INVALID',
                'agent: edit requires arguments',
            ) unless defined $decision->{arguments};
            $call->{arguments} = _deep_copy($decision->{arguments});
            return (0, undef);
        }
        if ($action eq Praxo::Models::INTERRUPT_REJECT()) {
            Praxo::Errors::praxo_error(
                'AGENT_APPROVAL_DENIED',
                'agent: tool call denied by approval: ' . $snapshot->{name}
                    . ': ' . ($decision->{reason} // ''),
            );
        }
        if ($action eq Praxo::Models::INTERRUPT_RESPOND()) {
            return (1, $decision->{response} // '');
        }
        Praxo::Errors::praxo_error(
            'AGENT_INTERRUPT_DECISION_INVALID',
            'agent: invalid interrupt decision: ' . $action,
        );
    }
    my $approved = $approval->($interrupt);
    $ensure_unchanged->();
    Praxo::Errors::praxo_error(
        'AGENT_APPROVAL_DENIED',
        'agent: tool call denied by approval: ' . $snapshot->{name},
    ) unless $approved;
    return (0, undef);
}

sub _tool_allowed {
    my ($options, $name) = @_;
    my $allowed = $options->{allowed_tools} // [];
    return 1 unless ref($allowed) eq 'ARRAY' && @$allowed;
    return scalar grep { $_ eq $name } @$allowed;
}

sub _interrupt_on {
    my ($options, $name) = @_;
    my $on = $options->{interrupt_on};
    return 0 unless defined $on;
    return exists $on->{$name} ? 1 : 0 if ref($on) eq 'HASH';
    return scalar grep { $_ eq $name } @$on if ref($on) eq 'ARRAY';
    return $on eq $name ? 1 : 0 unless ref($on);
    return 0;
}

sub _deep_copy {
    my ($value) = @_;
    return undef unless defined $value;
    return Praxo::Json::parse(Praxo::Json::stringify($value));
}

sub _authorize {
    my ($options, $action) = @_;
    return unless $options->{policy};
    my $decision = $options->{policy}->($action);
    Praxo::Errors::praxo_error('POLICY_ERROR', 'policy: invalid authorization decision')
        unless Praxo::Models::valid_decision($decision);
    Praxo::Errors::praxo_error('POLICY_ERROR', 'policy denied the action')
        unless $decision->{allowed};
}

sub _emit {
    my ($options, $type, $session_id, $run_id, $data) = @_;
    return unless $options->{events};
    $options->{events}->emit(Praxo::Models::event(
        type => $type, session_id => $session_id, run_id => $run_id, data => $data,
    ));
}

sub _emit_stream {
    my ($options, $run_id, $session_id, $kind, $step, $data) = @_;
    return unless $options->{on_stream};
    $options->{on_stream}->({
        runId => $run_id,
        sessionId => $session_id,
        kind => $kind,
        step => $step,
        data => $data,
    });
}

package Praxo::Agent;

sub run_agent {
    my ($options, $session, $prompt) = @_;
    return Praxo::Agent::Agent->new($options)->run($session, $prompt);
}

1;
