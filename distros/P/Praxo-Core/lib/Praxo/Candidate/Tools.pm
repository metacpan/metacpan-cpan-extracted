package Praxo::Candidate::Tools;

use strict;
use warnings;
use Scalar::Util qw(blessed);
use Praxo::Models ();
use Praxo::Errors ();
use Praxo::Json ();
use Praxo::Execution ();
use Praxo::Candidate::Errors ();
use Praxo::Lifecycle ();

sub invoke {
    my ($options, $calls, $run_id, $session_id) = @_;
    my $limit = $options->{max_parallel_tools} // 1;
    $limit = 1 if $limit < 1;
    my @remaining = @$calls;
    my @effective_calls;
    my @results;
    while (@remaining) {
        _check_cancelled($options);
        my @batch = splice(@remaining, 0, $limit);
        my @prepared = map {
            _prepare_tool($options, $_, $run_id, $session_id)
        } @batch;
        my @outcomes = map { _run_prepared_tool($options, $_) } @prepared;
        my $observation_error;
        for my $outcome (@outcomes) {
            push @effective_calls, $outcome->{call};
            my $ok = eval {
                _observe_tool_result($options, $outcome);
                1;
            };
            if (!$ok) {
                my $error = $@;
                $observation_error //= Praxo::Candidate::Boundary::classify(
                    $error, 'hook.invoke',
                );
            }
        }
        my $first_error;
        for my $outcome (@outcomes) {
            if ($outcome->{error}) {
                $first_error = $outcome->{error};
                last;
            }
        }
        $first_error //= $observation_error;
        die $first_error if $first_error;
        push @results, map { $_->{message} } @outcomes;
        _check_cancelled($options);
    }
    return (\@effective_calls, \@results);
}

sub _prepare_tool {
    my @args = @_;
    return Praxo::Lifecycle::with_action(Praxo::Lifecycle::new_id(), sub {
        my $token = Praxo::Lifecycle::start('toolAction');
        my $prepared = _prepare_tool_impl(@args);
        $prepared->{lifecycle_token} = $token;
        return $prepared;
    });
}

sub _prepare_tool_impl {
    my ($options, $call, $run_id, $session_id) = @_;
    my $original_name = $call->{name};
    my $original_arguments = _deep_copy($call->{arguments} // {});
    my $working = _deep_copy($call);
    _authorize_scope($options, $working->{name});
    _authorize_tool($options, $working->{name},
        _deep_copy($working->{arguments} // {}), $session_id);
    for my $middleware (@{ $options->{middleware} // [] }) {
        next unless $middleware->{before_tool};
        my $replacement = Praxo::Candidate::Boundary::call('middleware.invoke', sub {
            return $middleware->{before_tool}->($working);
        });
        $working = $replacement if ref($replacement) eq 'HASH';
    }
    _authorize_scope($options, $working->{name});
    my ($skip, $value) = _apply_interrupt(
        $options, $working, $run_id, $session_id,
    );
    _authorize_scope($options, $working->{name});
    if ($working->{name} ne $original_name
        || !Praxo::Json::equals($working->{arguments} // {}, $original_arguments)) {
        _authorize_tool($options, $working->{name},
            _deep_copy($working->{arguments} // {}), $session_id);
    }
    my $execution = _deep_copy($working);
    if ($skip) {
        return { call => $execution, skip => 1, value => $value };
    }
    my $tool = Praxo::Candidate::Boundary::call('tool.resolve', sub {
        Praxo::Errors::praxo_error('TOOL_NOT_FOUND', 'tool is not registered')
            unless $options->{tools};
        return $options->{tools}->get($execution->{name});
    });
    _emit($options, 'tool.call', $session_id, $run_id, {
        name => $execution->{name},
        arguments => _deep_copy($execution->{arguments} // {}),
    });
    return { call => $execution, tool => $tool, skip => 0 };
}

sub _run_prepared_tool {
    my ($options, $prepared) = @_;
    my $token = $prepared->{lifecycle_token};
    return Praxo::Lifecycle::with_action($token ? $token->{action_id} : '', sub {
        my $outcome = _run_prepared_tool_impl($options, $prepared);
        Praxo::Lifecycle::finish($token, $outcome->{error});
        return $outcome;
    });
}

sub _run_prepared_tool_impl {
    my ($options, $prepared) = @_;
    Praxo::Execution::check_deadline();
    if ($prepared->{skip}) {
        my $message = Praxo::Candidate::Boundary::call('tool.result', sub {
            return Praxo::Models::message_tool(
                Praxo::Json::stringify($prepared->{value} // ''),
                $prepared->{call}{id} // '',
            );
        });
        return {
            call => $prepared->{call}, message => $message,
            value => $prepared->{value}, error => undef,
        };
    }
    my $value;
    my $invoked = eval {
        $value = Praxo::Candidate::Boundary::call('tool.invoke', sub {
            return Praxo::Lifecycle::span('toolAttempt', sub {
                my $value = $prepared->{tool}->invoke($prepared->{call}{arguments} // {});
                Praxo::Execution::check_deadline();
                _check_cancelled($options);
                return $value;
            });
        });
        1;
    };
    if (!$invoked) {
        return {
            call => $prepared->{call}, message => undef,
            value => undef, error => $@,
        };
    }
    Praxo::Execution::check_deadline();
    my $message;
    my $serialized = eval {
        $message = Praxo::Candidate::Boundary::call('tool.result', sub {
            return Praxo::Models::message_tool(
                Praxo::Json::stringify($value),
                $prepared->{call}{id} // '',
            );
        });
        1;
    };
    if (!$serialized) {
        return {
            call => $prepared->{call}, message => undef,
            value => $value, error => $@,
        };
    }
    return {
        call => $prepared->{call}, message => $message,
        value => $value, error => undef,
    };
}

sub _observe_tool_result {
    my ($options, $outcome) = @_;
    my $handler = $options->{on_tool_result};
    return unless $handler;
    $handler->($outcome->{call}, $outcome->{value}, $outcome->{error});
}

sub _check_cancelled {
    my ($options) = @_;
    Praxo::Execution::check_deadline();
    my $cancellation = $options->{cancellation};
    return unless defined $cancellation;
    my $cancelled;
    if (ref($cancellation) eq 'CODE') {
        $cancelled = $cancellation->();
    } elsif (blessed($cancellation) && $cancellation->can('cancelled')) {
        $cancelled = $cancellation->cancelled;
    } else {
        $cancelled = $cancellation;
    }
    Praxo::Errors::praxo_error('AGENT_CANCELLED', 'run cancelled')
        if $cancelled;
}

sub _authorize_scope {
    my ($options, $name) = @_;
    Praxo::Candidate::Boundary::call('tool.authorize', sub {
        Praxo::Errors::praxo_error('AGENT_TOOL_NOT_ALLOWED', 'tool not allowed')
            unless _tool_allowed($options, $name);
    });
}

sub _authorize_tool {
    my ($options, $name, $arguments, $session_id) = @_;
    _authorize($options, Praxo::Models::action(
        kind => 'tool.invoke',
        session_id => $session_id,
        tool_name => $name,
        arguments => $arguments,
    ));
}

sub _apply_interrupt {
    my ($options, $call, $run_id, $session_id) = @_;
    return Praxo::Candidate::Boundary::call('approval.decide', sub {
        return (0, undef) unless _interrupt_on($options, $call->{name});
        my $handler = $options->{on_interrupt_decision};
        my $approval = $options->{on_interrupt};
        Praxo::Errors::praxo_error('AGENT_INTERRUPT_UNHANDLED',
            'agent: approval handler not configured: ' . $call->{name})
            unless $handler || $approval;
        _emit($options, 'tool.interrupt', $session_id, $run_id, {
            name => $call->{name},
            arguments => _deep_copy($call->{arguments} // {}),
        });
        my $interrupt = Praxo::Models::interrupt(
            run_id => $run_id,
            session_id => $session_id,
            call => $call,
        );
        my $approved_snapshot = _deep_copy($call);
        if ($handler) {
            my $decision = Praxo::Candidate::Boundary::call('hook.invoke', sub {
                return $handler->($interrupt);
            });
            Praxo::Errors::praxo_error('AGENT_INTERRUPT_DECISION_INVALID',
                'agent: invalid interrupt decision')
                unless ref($decision) eq 'HASH';
            my $action = $decision->{action} // '';
            Praxo::Errors::praxo_error('AGENT_APPROVAL_DENIED',
                'arguments changed after approval')
                unless Praxo::Json::equals($call, $approved_snapshot);
            if ($action eq Praxo::Models::INTERRUPT_APPROVE()) {
                return (0, undef);
            }
            if ($action eq Praxo::Models::INTERRUPT_EDIT()) {
                Praxo::Errors::praxo_error('AGENT_INTERRUPT_DECISION_INVALID',
                    'agent: edit requires arguments')
                    unless defined $decision->{arguments};
                $call->{arguments} = _deep_copy($decision->{arguments});
                return (0, undef);
            }
            if ($action eq Praxo::Models::INTERRUPT_REJECT()) {
                Praxo::Errors::praxo_error('AGENT_APPROVAL_DENIED',
                    'agent: tool call denied by approval: ' . $call->{name}
                        . ': ' . ($decision->{reason} // ''));
            }
            if ($action eq Praxo::Models::INTERRUPT_RESPOND()) {
                return (1, $decision->{response} // '');
            }
            Praxo::Errors::praxo_error('AGENT_INTERRUPT_DECISION_INVALID',
                'agent: invalid interrupt decision: ' . $action);
        }
        my $approved = Praxo::Candidate::Boundary::call('hook.invoke', sub {
            return $approval->($interrupt);
        });
        Praxo::Errors::praxo_error('AGENT_APPROVAL_DENIED',
            'arguments changed after approval')
            unless Praxo::Json::equals($call, $approved_snapshot);
        Praxo::Errors::praxo_error('AGENT_APPROVAL_DENIED',
            'agent: tool call denied by approval: ' . $call->{name})
            unless $approved;
        return (0, undef);
    });
}

sub _tool_allowed {
    my ($options, $name) = @_;
    my $allowed = $options->{allowed_tools};
    return 0 unless ref($allowed) eq 'ARRAY';
    return scalar grep { defined($_) && $_ eq $name } @$allowed;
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

sub _authorize {
    my ($options, $action) = @_;
    my $policy = $options->{policy};
    return unless $policy;
    return Praxo::Lifecycle::span('policy', sub {
    Praxo::Candidate::Boundary::call('policy.authorize', sub {
        my $decision = $policy->($action);
        Praxo::Errors::praxo_error('AGENT_POLICY_FAILED',
            'policy produced no decision') unless ref($decision) eq 'HASH';
        Praxo::Errors::praxo_error('AGENT_POLICY_DENIED',
            'policy denied the action') unless $decision->{allowed};
        return $decision;
    });
    });
}

sub _emit {
    my ($options, $type, $session_id, $run_id, $data) = @_;
    return unless $options->{events};
    Praxo::Candidate::Boundary::call('sink.emit', sub {
        $options->{events}->emit(Praxo::Models::event(
            type => $type,
            session_id => $session_id,
            run_id => $run_id,
            data => $data,
        ));
    });
}

sub _deep_copy {
    my ($value) = @_;
    return undef unless defined $value;
    return Praxo::Json::parse(Praxo::Json::stringify($value));
}

1;
