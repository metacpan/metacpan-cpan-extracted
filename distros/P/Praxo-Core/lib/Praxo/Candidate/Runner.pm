package Praxo::Candidate::Runner;

use strict;
use warnings;
use Scalar::Util qw(blessed looks_like_number refaddr);
use Praxo::Agent ();
use Praxo::Models ();
use Praxo::Errors ();
use Praxo::Execution ();
use Praxo::ExecutionCorrelation ();
use Praxo::Json ();
use Praxo::Candidate::Options ();
use Praxo::Candidate::Errors ();
use Praxo::Candidate::Tools ();

my $run_sequence = 0;

sub new {
    my ($class, $options) = @_;
    return bless {
        options => $options,
        assembly => _assembly_governance($options),
    }, $class;
}

sub run {
    my ($self, $session, $prompt) = @_;
    my $deadline = $self->{options}{deadline};
    if (defined $deadline
        && (!looks_like_number($deadline) || $deadline <= 0)) {
        die Praxo::Candidate::Error->new(
            'AGENT_DEADLINE_EXCEEDED', 'lifecycle', 'run.execute',
        );
    }
    my $effective = Praxo::Candidate::Boundary::call('run.validate', sub {
        return _snapshot($self->{options}, $self->{assembly});
    });
    if (defined $effective->{deadline}) {
        return Praxo::Execution::with_deadline_scope($effective->{deadline}, sub {
            return _execute($effective, $session, $prompt);
        });
    }
    return _execute($effective, $session, $prompt);
}

sub _assembly_governance {
    my ($source) = @_;
    return undef
        unless blessed($source) && $source->isa('Praxo::Candidate::Options');
    my $registry = _snapshot_registry($source->{tools});
    my %assembly = (
        policy => $source->{policy},
        allow_no_policy => $source->{allow_no_policy},
        allow_all_tools => $source->{allow_all_tools},
        require_policy => $source->{require_policy},
        require_tool_scope => $source->{require_tool_scope},
        scope_provided => defined($source->{allowed_tools}) ? 1 : 0,
        registry => $registry,
    );
    if ($assembly{scope_provided}) {
        $assembly{scope} = _copy($source->{allowed_tools});
    } elsif ($source->{allow_all_tools} && !$source->{require_tool_scope}) {
        $assembly{scope} = [
            $registry
                ? sort map { $_->{name} } @{ $registry->specs }
                : ()
        ];
    }
    return \%assembly;
}

sub _snapshot_registry {
    my ($registry) = @_;
    return undef unless $registry;
    my $all = $registry->{tools};
    return Praxo::Candidate::RegistrySnapshot->new({}, [])
        unless ref($all) eq 'HASH';
    my @specs = map { _copy($_) } sort { $a->{name} cmp $b->{name} }
        @{ $registry->specs };
    my %tools;
    for my $spec (@specs) {
        my $name = $spec->{name};
        $tools{$name} = $registry->get($name);
    }
    return Praxo::Candidate::RegistrySnapshot->new(\%tools, \@specs);
}

sub _snapshot {
    my ($source, $assembly) = @_;
    Praxo::Errors::praxo_error('AGENT_INVALID_OPTIONS', 'candidate options required')
        unless blessed($source) && $source->isa('Praxo::Candidate::Options');
    Praxo::Errors::praxo_error('AGENT_MODEL_REQUIRED', 'model required')
        unless defined $source->{model};
    my $policy = $assembly ? $assembly->{policy} : $source->{policy};
    my $allow_no_policy = $assembly
        ? $assembly->{allow_no_policy} : $source->{allow_no_policy};
    my $allow_all_tools = $assembly
        ? $assembly->{allow_all_tools} : $source->{allow_all_tools};
    my $require_policy = $assembly
        ? $assembly->{require_policy} : $source->{require_policy};
    my $require_tool_scope = $assembly
        ? $assembly->{require_tool_scope} : $source->{require_tool_scope};
    my $scope = $assembly
        ? $assembly->{scope} : $source->{allowed_tools};
    my $scope_provided = $assembly
        ? $assembly->{scope_provided} : (defined($scope) ? 1 : 0);
    for my $value ($allow_no_policy, $allow_all_tools) {
        Praxo::Errors::praxo_error('AGENT_INVALID_OPTIONS', 'opt-out must be boolean')
            unless defined($value) && !ref($value) && ($value eq '0' || $value eq '1');
    }
    Praxo::Errors::praxo_error('AGENT_POLICY_REQUIRED', 'policy required')
        if !defined($policy) && (!$allow_no_policy || $require_policy);
    Praxo::Errors::praxo_error('AGENT_TOOL_SCOPE_REQUIRED', 'scope required')
        if !defined($scope) && (!$allow_all_tools || $require_tool_scope);
    if ($allow_all_tools && $scope_provided) {
        Praxo::Errors::praxo_error('AGENT_INVALID_OPTIONS',
            'scope conflicts with all-tools opt-out');
    }
    if (defined $scope) {
        my $valid = ref($scope) eq 'ARRAY'
            && !grep { !defined($_) || ref($_) || $_ eq '' } @$scope;
        Praxo::Errors::praxo_error('AGENT_INVALID_OPTIONS',
            'scope must contain tool names') unless $valid;
    }
    my $registry = $assembly ? $assembly->{registry} : _snapshot_registry($source->{tools});
    my @names;
    if (defined $scope) {
        @names = @{ _copy($scope) };
    } elsif ($registry) {
        @names = sort map { $_->{name} } @{ $registry->specs };
    }
    my %effective = %$source;
    $effective{policy} = $policy;
    $effective{system_prompt} = _copy($source->{system_prompt});
    $effective{tool_choice} = _copy($source->{tool_choice});
    $effective{interrupt_on} = _copy($source->{interrupt_on});
    $effective{allowed_tools} = \@names;
    $effective{allow_no_policy} = $allow_no_policy ? 1 : 0;
    $effective{allow_all_tools} = $allow_all_tools ? 1 : 0;
    $effective{require_policy} = $require_policy;
    $effective{require_tool_scope} = $require_tool_scope;
    $effective{middleware} = [
        map { _wrap_middleware($_) } @{ $source->{middleware} // [] }
    ];
    $effective{model_middleware} = [ @{ $source->{model_middleware} // [] } ];
    if ($source->{on_tool_result}) {
        my $handler = $source->{on_tool_result};
        $effective{on_tool_result} = sub {
            my @arguments = @_;
            return Praxo::Candidate::Boundary::call('hook.invoke', sub {
                return $handler->(@arguments);
            });
        };
    }
    my $context = $source->{context};
    if (blessed($context)
        && $context->isa('Praxo::Runtime::ContextBudget')) {
        $effective{context} = bless {
            maxTokens => $context->{maxTokens},
            keepRecent => $context->{keepRecent},
        }, ref($context);
    }
    if ($registry) {
        my %allowed = map { $_ => 1 } @names;
        my @specs = grep { $allowed{ $_->{name} } } @{ $registry->specs };
        my %tools;
        for my $spec (@specs) {
            my $name = $spec->{name};
            $tools{$name} = $registry->get($name);
        }
        $effective{tools} = Praxo::Candidate::RegistrySnapshot->new(\%tools, \@specs);
    } else {
        $effective{tools} = Praxo::Candidate::RegistrySnapshot->new({}, []);
    }
    return bless \%effective, 'Praxo::Candidate::Options';
}

sub _raw_error {
    my ($error) = @_;
    my $current = $error;
    for (1 .. 8) {
        last unless blessed($current)
            && $current->isa('Praxo::Candidate::Error')
            && defined $current->cause;
        my $next = $current->cause;
        last if !defined($next);
        last if ref($next) && refaddr($next) == refaddr($current);
        $current = $next;
    }
    return $current;
}

sub _wrap_middleware {
    my ($middleware) = @_;
    my %handlers;
    if (ref($middleware) eq 'HASH') {
        for my $name (qw(before_run before_tool after_run)) {
            $handlers{$name} = $middleware->{$name}
                if ref($middleware->{$name}) eq 'CODE';
        }
        return \%handlers;
    }
    if (blessed($middleware)) {
        for my $name (qw(before_run before_tool after_run)) {
            if ($middleware->can($name)) {
                $handlers{$name} = sub { return $middleware->$name(@_); };
            }
        }
    }
    return \%handlers;
}

sub _execute {
    my ($options, $session, $prompt) = @_;
    my $max_steps = ($options->{max_steps} // 0) > 0 ? $options->{max_steps} : 8;
    my $run_id = 'run-' . time() . '-' . (++$run_sequence);
    return Praxo::ExecutionCorrelation::_run_scope($run_id, $session->{id}, sub {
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
    my @entered;
    my $after_run_invoked = 0;
    my $committed = 0;
    my $before_ok = eval {
        _before_run($options, \@entered, $run_id, $prompt);
        1;
    };
    if (!$before_ok) {
        my $error = $@;
        my $classified = Praxo::Candidate::Boundary::classify($error, 'run.execute');
        my $after_error = _after_run($options, \@entered, undef, $error);
        Praxo::Errors::attach_secondary($classified, _raw_error($after_error))
            if $after_error;
        die $classified;
    }
    my $ok = eval {
        Praxo::Execution::check_deadline();
        Praxo::Candidate::Tools::_emit(
            $options, 'run.started', $session->{id}, $run_id,
        );
        for $step (1 .. $max_steps) {
            Praxo::Execution::check_deadline();
            Praxo::Candidate::Tools::_check_cancelled($options);
            Praxo::Candidate::Tools::_authorize($options, Praxo::Models::action(
                kind => 'model.generate', session_id => $session->{id},
            ));
            if ($options->{context}) {
                my ($compacted, $context_ok) = $options->{context}->compact(\@messages);
                Praxo::Errors::praxo_error('AGENT_CONTEXT_BUDGET', 'context budget')
                    unless $context_ok;
                @messages = @$compacted;
            }
            my $request = Praxo::Models::request(
                messages => \@messages,
                tools => $options->{tools} ? $options->{tools}->specs() : [],
                tool_choice => $options->{tool_choice},
            );
            Praxo::Execution::check_deadline();
            my $response = _generate($options, $request);
            Praxo::Execution::check_deadline();
            Praxo::Candidate::Tools::_check_cancelled($options);
            $usage = Praxo::Models::usage_plus($usage, $response->{usage} // {});
            my $total = ($usage->{inputTokens} // 0) + ($usage->{outputTokens} // 0);
            Praxo::Errors::praxo_error('AGENT_MAX_TOKENS', 'token budget')
                if ($options->{max_tokens} // 0) > 0 && $total > $options->{max_tokens};
            my $message = $response->{message};
            my $calls = $message->{toolCalls} // [];
            if (!@$calls) {
                $result = Praxo::Models::run_result(
                    run_id => $run_id,
                    output => $message->{content} // '',
                    steps => $step,
                    usage => $usage,
                );
                my $cleanup_error = _after_run($options, \@entered, $result, undef);
                $after_run_invoked = 1;
                die $cleanup_error if $cleanup_error;
                Praxo::Execution::check_deadline();
                Praxo::Candidate::Tools::_check_cancelled($options);
                $committed = 1;
                Praxo::Candidate::Tools::_emit(
                    $options, 'run.completed', $session->{id}, $run_id,
                );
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
                } or Praxo::Errors::attach_result_secondary($result, $@);
                return $result;
            }
            my ($effective_calls, $tool_messages) =
                Praxo::Candidate::Tools::invoke(
                    $options, $calls, $run_id, $session->{id},
                );
            push @messages, Praxo::Models::message(
                role => $message->{role},
                content => $message->{content},
                content_blocks => $message->{contentBlocks},
                tool_calls => $effective_calls,
                tool_id => $message->{toolId},
            );
            push @messages, @$tool_messages;
        }
        Praxo::Errors::praxo_error('AGENT_MAX_STEPS', 'maximum steps');
        1;
    };
    if (!$ok) {
        my $error = $@;
        if (Praxo::Execution::deadline_expired()
            && Praxo::Errors::error_code($error) ne 'AGENT_DEADLINE_EXCEEDED') {
            my $deadline = Praxo::Candidate::Error->new(
                'AGENT_DEADLINE_EXCEEDED', 'lifecycle', 'run.execute', $error,
            );
            Praxo::Errors::attach_secondary($deadline, _raw_error($error));
            $error = $deadline;
        }
        my $classified = Praxo::Candidate::Boundary::classify($error, 'run.execute');
        my $error_code = Praxo::Errors::error_code($classified);
        if ($error_code eq 'AGENT_DEADLINE_EXCEEDED'
            && $classified->operation ne 'run.execute') {
            my $normalized = Praxo::Candidate::Error->new(
                'AGENT_DEADLINE_EXCEEDED', 'lifecycle', 'run.execute',
                $classified->cause,
            );
            for my $secondary (
                @{ Praxo::Errors::secondary_errors($classified) }
            ) {
                Praxo::Errors::attach_secondary($normalized, $secondary);
            }
            $classified = $normalized;
        }
        if (!$after_run_invoked) {
            my $after_error = _after_run($options, \@entered, undef, $classified);
            Praxo::Errors::attach_secondary($classified, _raw_error($after_error))
                if $after_error;
            $after_run_invoked = 1;
        }
        if (!$committed) {
            if ($error_code eq 'AGENT_CANCELLED') {
                eval {
                    _emit_stream($options, $run_id, $session->{id}, 'values', 0, {
                        status => 'cancelled',
                        reason => 'AGENT_CANCELLED',
                    });
                    1;
                } or Praxo::Errors::attach_secondary(
                    $classified, _raw_error($@),
                );
            }
            eval {
                Praxo::Candidate::Tools::_emit(
                    $options, 'run.failed', $session->{id}, $run_id,
                    $classified->projection,
                );
                1;
            } or Praxo::Errors::attach_secondary(
                $classified, _raw_error($@),
            );
        }
        eval {
            my $state = $error_code eq 'AGENT_CANCELLED' ? 'cancelled' : 'failed';
            my $reason = $error_code eq '' ? 'EXECUTION_INTERNAL' : $error_code;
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
        } or Praxo::Errors::attach_secondary($classified, _raw_error($@));
        die $classified;
    }
    return $result;
    });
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

sub _before_run {
    my ($options, $entered, $run_id, $prompt) = @_;
    my $state = { run_id => $run_id, prompt => $prompt };
    for my $middleware (@{ $options->{middleware} // [] }) {
        push @$entered, $middleware;
        next unless $middleware->{before_run};
        Praxo::Candidate::Boundary::call('middleware.invoke', sub {
            return $middleware->{before_run}->($state);
        });
    }
}

sub _after_run {
    my ($options, $entered, $result, $error) = @_;
    my $first_error;
    for my $middleware (@$entered) {
        next unless $middleware->{after_run};
        my $ok = eval {
            Praxo::Candidate::Boundary::call('middleware.invoke', sub {
                return $middleware->{after_run}->($result, $error);
            });
            1;
        };
        $first_error //= $@ unless $ok;
    }
    return $first_error;
}

sub _generate {
    my ($options, $request) = @_;
    my $model = $options->{model};
    my $base;
    if (defined $options->{on_delta}) {
        $base = sub {
            my ($req) = @_;
            return Praxo::Candidate::Boundary::call('model.stream', sub {
                Praxo::Errors::praxo_error('MODEL_OPERATION_UNSUPPORTED',
                    'streaming unsupported')
                    unless $model->can('generate_stream');
                my $handler = $options->{on_delta};
                my $wrapped = sub {
                    my ($delta) = @_;
                    Praxo::Candidate::Boundary::call('stream.deliver', sub {
                        $handler->($delta);
                    });
                };
                return _validate_response($model->generate_stream($req, $wrapped));
            });
        };
    } else {
        $base = sub {
            my ($req) = @_;
            return Praxo::Candidate::Boundary::call('model.generate', sub {
                return _validate_response($model->generate($req));
            });
        };
    }
    my $handler = $base;
    my @middleware = @{ $options->{model_middleware} // [] };
    for my $factory (reverse @middleware) {
        $handler = Praxo::Candidate::Boundary::call('middleware.invoke', sub {
            return $factory->($handler);
        });
    }
    return Praxo::Candidate::Boundary::call('middleware.invoke', sub {
        return $handler->($request);
    });
}

sub _validate_response {
    my ($response) = @_;
    Praxo::Errors::praxo_error('MODEL_RESPONSE', 'invalid model response')
        unless ref($response) eq 'HASH' && ref($response->{message}) eq 'HASH';
    return $response;
}

sub _copy {
    my ($value) = @_;
    return undef unless defined $value;
    return '' . $value if !ref($value);
    if (ref($value) eq 'ARRAY') {
        return [ map { _copy($_) } @$value ];
    }
    if (ref($value) eq 'HASH') {
        return { map { $_ => _copy($value->{$_}) } keys %$value };
    }
    return $value;
}

package Praxo::Candidate::RegistrySnapshot;

use strict;
use warnings;
use Praxo::Errors ();

sub new {
    my ($class, $tools, $specs) = @_;
    my @sorted = sort { $a->{name} cmp $b->{name} } @$specs;
    return bless { tools => $tools, specs => \@sorted }, $class;
}

sub get {
    my ($self, $name) = @_;
    Praxo::Errors::praxo_error('TOOL_NOT_FOUND', 'tool is not registered')
        unless exists $self->{tools}{$name};
    return $self->{tools}{$name};
}

sub specs { $_[0]->{specs} }

1;
