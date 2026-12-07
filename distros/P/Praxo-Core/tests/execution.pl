use strict;
use warnings;

package ExecPlainModel;

sub new { bless { handler => $_[1] }, $_[0] }
sub generate { return $_[0]->{handler}->($_[1]) }

package ExecStreamModel;

sub new { bless { handler => $_[1] }, $_[0] }
sub generate { return $_[0]->{handler}->($_[1]) }
sub generate_stream { return $_[0]->{handler}->($_[1], $_[2]) }

package ExecHistoryModel;

sub new {
    my ($class, $proposal) = @_;
    return bless { proposal => $proposal, requests => [] }, $class;
}

sub generate {
    my ($self, $request) = @_;
    push @{ $self->{requests} }, $request;
    if (@{ $self->{requests} } == 1) {
        return Praxo::Models::response(message => $self->{proposal});
    }
    return Praxo::Models::response(
        message => Praxo::Models::message_assistant('final'),
    );
}

sub requests { $_[0]->{requests} }

package ExecSink;

sub new { bless { handler => $_[1], events => [] }, $_[0] }

sub emit {
    my ($self, $event) = @_;
    push @{ $self->{events} }, $event;
    $self->{handler}->($event) if $self->{handler};
}

sub types { [ map { $_->{type} } @{ $_[0]->{events} } ] }

package main;

sub _exec_options {
    my ($model) = @_;
    my $options = Praxo::Candidate::Options->new($model);
    $options->{policy} = sub { Praxo::Models::decision(allowed => 1) };
    $options->{allowed_tools} = [];
    return $options;
}

sub _exec_run {
    my ($options) = @_;
    return Praxo::Candidate::Runner->new($options)->run(
        Praxo::Models::session(id => 'exec'), 'go',
    );
}

sub _exec_failure {
    my ($code, $body, $label) = @_;
    my $error;
    my $ok = eval { $body->(); 1 };
    $error = $@ unless $ok;
    ok(!$ok, "$label fails");
    is(Praxo::Errors::error_code($error), $code, "$label code");
    return $error;
}

sub _exec_model_middleware {
    my ($order, $label) = @_;
    return sub {
        my ($next) = @_;
        return sub {
            my ($request) = @_;
            push @$order, $label;
            return $next->($request);
        };
    };
}

sub _exec_tool_registry {
    my ($invoked, $bodies) = @_;
    my $registry = Praxo::Agent::ToolRegistry->new;
    for my $name (sort keys %$bodies) {
        my $body = $bodies->{$name};
        $registry->register(Praxo::Agent::FuncTool->new($name, $name, sub {
            push @$invoked, [$name, $_[0]];
            return $body->($_[0]);
        }));
    }
    return $registry;
}

sub _exec01_effective_call_history {
    for my $parallel (1, 2) {
        for my $mode (qw(middleware-replace middleware-in-place hitl-edit hitl-respond)) {
            my $label = "EXEC-01 $mode/parallel-$parallel";
            my $proposal = Praxo::Models::message_assistant('tool proposal', [
                Praxo::Models::tool_call(
                    id => 'original-id', name => 'echo',
                    arguments => { value => { text => 'original' } },
                ),
                Praxo::Models::tool_call(
                    id => 'untouched-id', name => 'untouched',
                    arguments => { value => 'untouched' },
                ),
            ]);
            my $model = ExecHistoryModel->new($proposal);
            my @invoked;
            my $registry = _exec_tool_registry(\@invoked, {
                echo => sub { return $_[0] },
                replacement => sub { return $_[0] },
                untouched => sub { return $_[0] },
            });
            my $options = Praxo::Candidate::Options->new($model);
            $options->{policy} = sub { Praxo::Models::decision(allowed => 1) };
            $options->{tools} = $registry;
            $options->{allowed_tools} = [qw(echo replacement untouched)];
            $options->{max_parallel_tools} = $parallel;
            if ($mode eq 'middleware-replace') {
                $options->{middleware} = [{
                    before_tool => sub {
                        my ($call) = @_;
                        if ($call->{id} eq 'original-id') {
                            $call->{id} = 'replacement-id';
                            $call->{name} = 'replacement';
                            $call->{arguments} = { value => { text => 'edited' } };
                        }
                        return $call;
                    },
                }];
            } elsif ($mode eq 'middleware-in-place') {
                $options->{middleware} = [{
                    before_tool => sub {
                        my ($call) = @_;
                        $call->{arguments}{value}{text} = 'edited'
                            if $call->{id} eq 'original-id';
                        return $call;
                    },
                }];
            } else {
                $options->{interrupt_on} = ['echo'];
                $options->{on_interrupt_decision} = sub {
                    if ($mode eq 'hitl-respond') {
                        return Praxo::Models::interrupt_decision(
                            action => Praxo::Models::INTERRUPT_RESPOND(),
                            response => 'synthetic',
                        );
                    }
                    return Praxo::Models::interrupt_decision(
                        action => Praxo::Models::INTERRUPT_EDIT(),
                        arguments => { value => { text => 'edited' } },
                    );
                };
            }
            my $result = _exec_run($options);
            my $requests = $model->requests;
            is($result->{output}, 'final', "$label loop");
            is(scalar @$requests, 2, "$label request count");
            my ($assistant) = grep {
                ($_->{role} // '') eq Praxo::Models::ASSISTANT()
                    && @{ $_->{toolCalls} // [] }
            } @{ $requests->[1]{messages} };
            ok(defined $assistant, "$label assistant history");
            my ($first) = @{ $assistant->{toolCalls} };
            my ($expected_id, $expected_name) = ('original-id', 'echo');
            if ($mode eq 'middleware-replace') {
                ($expected_id, $expected_name) = ('replacement-id', 'replacement');
            }
            is($first->{id}, $expected_id, "$label effective id");
            is($first->{name}, $expected_name, "$label effective name");
            my $expected_args = $mode eq 'hitl-respond'
                ? { value => { text => 'original' } }
                : { value => { text => 'edited' } };
            is_deeply($first->{arguments}, $expected_args, "$label effective arguments");
            is($assistant->{toolCalls}[1]{id}, 'untouched-id',
                "$label untouched preserved");
            ok(!grep({ $_->{id} eq 'original-id' } @{ $assistant->{toolCalls} }),
                "$label no stale call") if $mode eq 'middleware-replace';
            my @tool_messages = grep {
                ($_->{role} // '') eq Praxo::Models::TOOL()
            } @{ $requests->[1]{messages} };
            is_deeply(
                [ map { $_->{toolId} } @tool_messages ],
                [ map { $_->{id} } @{ $assistant->{toolCalls} } ],
                "$label results pair by effective id",
            );
            is($proposal->{toolCalls}[0]{id}, 'original-id',
                "$label proposal id not mutated");
            is($proposal->{toolCalls}[0]{arguments}{value}{text}, 'original',
                "$label proposal arguments not mutated");
            if ($mode eq 'hitl-respond') {
                ok(!grep({ $_->[0] eq 'echo' } @invoked),
                    "$label responded tool skipped");
                is($tool_messages[0]{content}, '"synthetic"',
                    "$label synthetic result");
            } elsif ($mode eq 'middleware-replace') {
                ok(grep({
                    $_->[0] eq 'replacement'
                        && $_->[1]{value}{text} eq 'edited'
                } @invoked), "$label replacement executed");
                ok(!grep({ $_->[0] eq 'echo' } @invoked),
                    "$label original not executed");
            } else {
                ok(grep({
                    $_->[0] eq 'echo' && $_->[1]{value}{text} eq 'edited'
                } @invoked), "$label edited call executed");
            }
        }
    }
}

sub _exec02_model_middleware_ordering {
    for my $stream (0, 1) {
        my @order;
        my $model;
        if ($stream) {
            $model = ExecStreamModel->new(sub {
                my ($request, $on_delta) = @_;
                $on_delta->('delta');
                return Praxo::Models::response(
                    message => Praxo::Models::message_assistant('streamed'),
                );
            });
        } else {
            $model = ExecPlainModel->new(sub {
                return Praxo::Models::response(
                    message => Praxo::Models::message_assistant('plain'),
                );
            });
        }
        my $options = _exec_options($model);
        $options->{model_middleware} = [
            _exec_model_middleware(\@order, 'outer'),
            _exec_model_middleware(\@order, 'inner'),
        ];
        $options->{on_delta} = sub { } if $stream;
        my $result = _exec_run($options);
        is($result->{output}, $stream ? 'streamed' : 'plain',
            "EXEC-02 output stream=$stream");
        is_deeply(\@order, ['outer', 'inner'],
            "EXEC-02 ordering stream=$stream");
    }
}

sub _exec03_batch_outcome_observation {
    my @observed;
    my $fail_calls = 0;
    my $ok_value;
    my $model = ExecPlainModel->new(sub {
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('', [
                Praxo::Models::tool_call(id => 'one', name => 'fail'),
                Praxo::Models::tool_call(id => 'two', name => 'ok'),
            ]),
        );
    });
    my $registry = Praxo::Agent::ToolRegistry->new;
    $registry->register(Praxo::Agent::FuncTool->new('fail', 'fail', sub {
        $fail_calls++;
        die "tool failed\n";
    }));
    $registry->register(Praxo::Agent::FuncTool->new('ok', 'ok', sub {
        $ok_value = 'ok-result';
        return 'ok-result';
    }));
    my $options = Praxo::Candidate::Options->new($model);
    $options->{policy} = sub { Praxo::Models::decision(allowed => 1) };
    $options->{tools} = $registry;
    $options->{allowed_tools} = [qw(fail ok)];
    $options->{max_parallel_tools} = 2;
    $options->{on_tool_result} = sub {
        my ($call, $value, $error) = @_;
        push @observed, [
            $call->{name}, $value,
            defined($error) ? Praxo::Errors::error_code($error) : undef,
        ];
    };
    my $primary = _exec_failure('TOOL_INVOCATION_FAILED', sub {
        _exec_run($options);
    }, 'EXEC-03 batch outcome');
    is($primary->operation, 'tool.invoke', 'EXEC-03 primary operation');
    ok($fail_calls == 1 && defined($ok_value), 'EXEC-03 both tools executed once');
    is_deeply([ map { $_->[0] } @observed ], [qw(fail ok)],
        'EXEC-03 all outcomes observed');
    is($observed[0][2], 'TOOL_INVOCATION_FAILED', 'EXEC-03 failure observed');
    is($observed[1][1], 'ok-result', 'EXEC-03 later success observed');
    ok(!defined $observed[1][2], 'EXEC-03 later success has no error');
    is(scalar @observed, 2, 'EXEC-03 no duplicate observation');
}

sub _exec04_cancellation_commit_ordering {
    my $flag = { value => 0 };
    my $sink = ExecSink->new;
    my $options = _exec_options(ExecPlainModel->new(sub {
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('done'),
        );
    }));
    $options->{cancellation} = sub { $flag->{value} };
    $options->{events} = $sink;
    $options->{middleware} = [{
        after_run => sub { $flag->{value} = 1; },
    }];
    my $error = _exec_failure('AGENT_CANCELLED', sub {
        _exec_run($options);
    }, 'EXEC-04 pre-commit cancellation');
    is($error->operation, 'run.execute', 'EXEC-04 pre-commit operation');
    is_deeply($sink->types, [qw(run.started run.failed)],
        'EXEC-04 pre-commit single terminal event');
    is(scalar(grep { $_ eq 'run.completed' || $_ eq 'run.failed' }
        @{ $sink->types }), 1, 'EXEC-04 pre-commit one terminal');

    $flag = { value => 0 };
    $sink = ExecSink->new(sub {
        my ($event) = @_;
        $flag->{value} = 1 if $event->{type} eq 'run.completed';
    });
    $options = _exec_options(ExecPlainModel->new(sub {
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('done'),
        );
    }));
    $options->{cancellation} = sub { $flag->{value} };
    $options->{events} = $sink;
    my $result = _exec_run($options);
    is($result->{output}, 'done', 'EXEC-04 committed completion result');
    is_deeply($sink->types, [qw(run.started run.completed)],
        'EXEC-04 committed single terminal event');
    is(scalar(grep { $_ eq 'run.completed' || $_ eq 'run.failed' }
        @{ $sink->types }), 1, 'EXEC-04 committed one terminal');
}

sub _exec05_primary_error_precedence {
    my $native = bless { message => 'primary failure' }, 'ExecPrimaryNative';
    my $options = _exec_options(ExecPlainModel->new(sub { die $native }));
    $options->{middleware} = [{
        after_run => sub { die "cleanup secondary\n" },
    }];
    $options->{events} = ExecSink->new(sub {
        my ($event) = @_;
        die "reporting secondary\n" if $event->{type} eq 'run.failed';
    });
    my $error = _exec_failure('AGENT_MODEL_FAILED', sub {
        _exec_run($options);
    }, 'EXEC-05 primary error');
    is($error->operation, 'model.generate', 'EXEC-05 primary operation');
    ok($error->cause == $native, 'EXEC-05 primary cause retained');
    my $outcome = $error->outcome;
    is($outcome->{state}, 'failed', 'EXEC-05 outcome state');
    is($outcome->{reason}, 'AGENT_MODEL_FAILED', 'EXEC-05 outcome reason');
    is($outcome->{effect_certainty}, 'unknown', 'EXEC-05 certainty unknown');
    ok(!$outcome->{retry_authorized}, 'EXEC-05 no inferred retry');
}

sub _exec06_completion_delivery_failure {
    my @events;
    my $options = _exec_options(ExecPlainModel->new(sub {
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('done'),
        );
    }));
    $options->{events} = ExecSink->new(sub {
        my ($event) = @_;
        push @events, $event->{type};
        die "completion sink down\n" if $event->{type} eq 'run.completed';
    });
    my $error = _exec_failure('SINK_DELIVERY_FAILED', sub {
        _exec_run($options);
    }, 'EXEC-06 completion delivery');
    is($error->operation, 'sink.emit', 'EXEC-06 delivery operation');
    is_deeply(\@events, [qw(run.started run.completed)],
        'EXEC-06 single terminal event');
    ok(!grep { $_ eq 'run.failed' } @events,
        'EXEC-06 no opposite terminal event');
    is($error->outcome->{state}, 'failed', 'EXEC-06 outcome failed');
}

sub _err03_effect_certainty {
    my $error = Praxo::Candidate::Error->new(
        'AGENT_CANCELLED', 'lifecycle', 'run.execute',
    );
    my $base = $error->outcome;
    is($base->{state}, 'failed', 'ERR-03 state');
    is($base->{reason}, 'AGENT_CANCELLED', 'ERR-03 reason');
    is($base->{effect_certainty}, 'unknown', 'ERR-03 certainty defaults unknown');
    ok(!$base->{retry_authorized}, 'ERR-03 code alone does not authorize retry');
    for my $code (qw(TOOL_INVOCATION_FAILED AGENT_DEADLINE_EXCEEDED MODEL_HTTP)) {
        my $current = Praxo::Candidate::Error->new(
            $code, 'internal', 'run.execute',
        )->outcome;
        is($current->{effect_certainty}, 'unknown', "ERR-03 no inference for $code");
        ok(!$current->{retry_authorized}, "ERR-03 no retry for $code");
    }
    my $trusted = $error->outcome(
        effect_certainty => 'no-effect',
        effect_verified => 1,
        retry_safe => 1,
    );
    ok($trusted->{retry_authorized}, 'ERR-03 verified safe retry authorized');
    my $unverified = $error->outcome(
        effect_certainty => 'no-effect',
        effect_verified => 0,
        retry_safe => 1,
    );
    ok(!$unverified->{retry_authorized}, 'ERR-03 unverified effect blocks retry');
    my $unsafe = $error->outcome(
        effect_certainty => 'committed',
        effect_verified => 1,
        retry_safe => 0,
    );
    ok(!$unsafe->{retry_authorized}, 'ERR-03 explicit retry safety required');
    my $unknown = $error->outcome(
        effect_certainty => 'unknown',
        effect_verified => 1,
        retry_safe => 1,
    );
    ok(!$unknown->{retry_authorized}, 'ERR-03 unknown effect blocks retry');
    my $raised = !eval { $error->outcome(effect_certainty => 'guaranteed'); 1 };
    ok($raised, 'ERR-03 invalid effect certainty rejected');
}

sub _obs01_metric_labels {
    my $error = Praxo::Candidate::Error->new(
        'AGENT_MODEL_FAILED', 'model', 'model.generate',
    );
    my $labels = $error->metric_labels;
    is_deeply($labels, {
        code => 'AGENT_MODEL_FAILED',
        category => 'model',
        operation => 'model.generate',
    }, 'OBS-01 metric label allowlist');
    for my $key (qw(run_id session_id message tool_name url arguments cause)) {
        my $raised = !eval { $error->metric_labels({ $key => 'value' }); 1 };
        ok($raised, "OBS-01 rejects $key");
    }
    is_deeply($error->projection, $labels, 'OBS-01 projection matches labels');
}

sub execution_tests {
    _exec01_effective_call_history();
    _exec02_model_middleware_ordering();
    _exec03_batch_outcome_observation();
    _exec04_cancellation_commit_ordering();
    _exec05_primary_error_precedence();
    _exec06_completion_delivery_failure();
    _err03_effect_certainty();
    _obs01_metric_labels();
}

1;
