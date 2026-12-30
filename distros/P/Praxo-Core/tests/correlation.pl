use strict;
use warnings;
use Test::More;
use Praxo::Agent ();
use Praxo::Candidate ();
use Praxo::Models ();
use Praxo::ExecutionCorrelation ();

{
    package CorrelationModel;
    sub new {
        my ($class, $handler) = @_;
        return bless { handler => $handler }, $class;
    }
    sub generate {
        my ($self, $request) = @_;
        return $self->{handler}->($request);
    }
}

sub correlation_tests {
    ok(!defined Praxo::ExecutionCorrelation::current(), 'perl correlation starts undef');

    my (@model_seen, @policy_seen, @middleware_seen, @tool_seen);
    my $step = 0;
    my $model = CorrelationModel->new(sub {
        my ($request) = @_;
        push @model_seen, Praxo::ExecutionCorrelation::current();
        $step++;
        if ($step == 1) {
            return Praxo::Models::response(
                message => Praxo::Models::message_assistant('', [
                    Praxo::Models::tool_call(
                        id => 'c1', name => 'echo', arguments => { text => 'hi' },
                    ),
                ]),
            );
        }
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('done'),
        );
    });
    my $registry = Praxo::Agent::ToolRegistry->new;
    $registry->register(Praxo::Agent::FuncTool->new('echo', 'Echo', sub {
        push @tool_seen, Praxo::ExecutionCorrelation::current();
        return $_[0];
    }));
    my $options = Praxo::Agent::AgentOptions->new($model);
    $options->{tools} = $registry;
    $options->{allowed_tools} = ['echo'];
    $options->{policy} = sub {
        my ($action) = @_;
        push @policy_seen, Praxo::ExecutionCorrelation::current();
        return { allowed => 1 };
    };
    my $result = Praxo::Agent::run_agent(
        $options, Praxo::Models::session(id => 'parent-session'), 'go',
    );
    ok(!defined Praxo::ExecutionCorrelation::current(), 'perl correlation cleared after run');
    is($result->{output}, 'done', 'perl correlation run output');
    my $parent = $model_seen[0];
    ok(defined $parent, 'perl parent correlation observed');
    is($parent->{run_id}, $result->{runId}, 'perl correlation run id');
    is($parent->{root_run_id}, $result->{runId}, 'perl correlation root run id');
    is($parent->{parent_run_id}, '', 'perl correlation root parent');
    is($parent->{session_id}, 'parent-session', 'perl correlation session id');
    ok(ref($parent) eq 'HASH', 'perl correlation snapshot shape');
    is(scalar @model_seen, 2, 'perl model correlation calls');
    is($model_seen[0], $parent, 'perl first model correlation');
    is($model_seen[1], $parent, 'perl second model correlation');
    ok(scalar @policy_seen > 0, 'perl policy correlation present');
    is($_, $parent, 'perl policy correlation') for @policy_seen;
    is_deeply(\@tool_seen, [$parent], 'perl tool correlation');

    my @child_seen;
    my $child_model = CorrelationModel->new(sub {
        my ($request) = @_;
        push @child_seen, Praxo::ExecutionCorrelation::current();
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('child-done'),
        );
    });
    my $child_options = Praxo::Agent::AgentOptions->new($child_model);
    $child_options->{policy} = sub { return { allowed => 1 } };
    my ($before_child, $after_child, $child_result);
    my $nested_model = CorrelationModel->new(sub {
        my ($request) = @_;
        $before_child = Praxo::ExecutionCorrelation::current();
        $child_result = Praxo::Agent::run_agent(
            $child_options, Praxo::Models::session(id => 'child-session'), 'child',
        );
        $after_child = Praxo::ExecutionCorrelation::current();
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('nested-done'),
        );
    });
    my $nested_options = Praxo::Agent::AgentOptions->new($nested_model);
    $nested_options->{policy} = sub { return { allowed => 1 } };
    my $nested_result = Praxo::Agent::run_agent(
        $nested_options, Praxo::Models::session(id => 'outer-session'), 'go',
    );
    ok(!defined Praxo::ExecutionCorrelation::current(), 'perl correlation cleared after nested run');
    ok(defined $before_child && $before_child->{run_id} eq $nested_result->{runId},
        'perl nested parent run id');
    is($after_child, $before_child, 'perl nested restores parent correlation');
    my $child = $child_seen[0];
    ok(defined $child, 'perl child correlation observed');
    is($child->{run_id}, $child_result->{runId}, 'perl child run id');
    isnt($child->{run_id}, $before_child->{run_id}, 'perl child distinct run id');
    is($child->{root_run_id}, $before_child->{run_id}, 'perl child root run id');
    is($child->{parent_run_id}, $before_child->{run_id}, 'perl child parent run id');
    is($child->{session_id}, 'child-session', 'perl child session id');

    my $failing = CorrelationModel->new(sub { die "boom\n" });
    my $failing_options = Praxo::Agent::AgentOptions->new($failing);
    my $failing_ok = eval {
        Praxo::Agent::run_agent(
            $failing_options, Praxo::Models::session(id => 'error-session'), 'go',
        );
        1;
    };
    ok(!$failing_ok, 'perl failing model raised');
    ok(!defined Praxo::ExecutionCorrelation::current(), 'perl correlation cleared after error');

    my (@candidate_seen, @candidate_policy_seen, @candidate_middleware_seen, @candidate_tool_seen);
    my $candidate_step = 0;
    my $candidate_model = CorrelationModel->new(sub {
        my ($request) = @_;
        push @candidate_seen, Praxo::ExecutionCorrelation::current();
        $candidate_step++;
        if ($candidate_step == 1) {
            return Praxo::Models::response(
                message => Praxo::Models::message_assistant('', [
                    Praxo::Models::tool_call(
                        id => 'candidate-c1', name => 'echo', arguments => { text => 'hi' },
                    ),
                ]),
            );
        }
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('candidate-done'),
        );
    });
    my $candidate_registry = Praxo::Agent::ToolRegistry->new;
    $candidate_registry->register(Praxo::Agent::FuncTool->new('echo', 'Echo', sub {
        push @candidate_tool_seen, Praxo::ExecutionCorrelation::current();
        return $_[0];
    }));
    my $candidate_options = Praxo::Candidate::Options->new($candidate_model);
    $candidate_options->{tools} = $candidate_registry;
    $candidate_options->{policy} = sub {
        push @candidate_policy_seen, Praxo::ExecutionCorrelation::current();
        return { allowed => 1 };
    };
    $candidate_options->{middleware} = [{
        before_run => sub {
            push @candidate_middleware_seen, Praxo::ExecutionCorrelation::current();
        },
        before_tool => sub {
            push @candidate_middleware_seen, Praxo::ExecutionCorrelation::current();
        },
    }];
    $candidate_options->{allowed_tools} = ['echo'];
    my $candidate_result = Praxo::Candidate::Runner->new($candidate_options)->run(
        Praxo::Models::session(id => 'candidate-session'), 'go',
    );
    ok(!defined Praxo::ExecutionCorrelation::current(), 'perl candidate correlation cleared');
    is($candidate_result->{output}, 'candidate-done', 'perl candidate output');
    ok(defined $candidate_seen[0], 'perl candidate correlation observed');
    is($candidate_seen[0]{run_id}, $candidate_result->{runId}, 'perl candidate run id');
    is($candidate_seen[0]{root_run_id}, $candidate_result->{runId}, 'perl candidate root run id');
    is($candidate_seen[0]{parent_run_id}, '', 'perl candidate root parent');
    is($candidate_seen[0]{session_id}, 'candidate-session', 'perl candidate session id');
    is(scalar @candidate_seen, 2, 'perl candidate model calls');
    is($_, $candidate_seen[0], 'perl candidate model correlation') for @candidate_seen;
    is(scalar @candidate_middleware_seen, 2, 'perl candidate middleware calls');
    is($_, $candidate_seen[0], 'perl candidate middleware correlation') for @candidate_middleware_seen;
    ok(scalar @candidate_policy_seen > 0, 'perl candidate policy correlation present');
    is($_, $candidate_seen[0], 'perl candidate policy correlation') for @candidate_policy_seen;
    is_deeply(\@candidate_tool_seen, [$candidate_seen[0]], 'perl candidate tool correlation');

    my @candidate_child_seen;
    my $candidate_child_model = CorrelationModel->new(sub {
        my ($request) = @_;
        push @candidate_child_seen, Praxo::ExecutionCorrelation::current();
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('candidate-child'),
        );
    });
    my $candidate_child_options = Praxo::Candidate::Options->new($candidate_child_model);
    $candidate_child_options->{allow_no_policy} = 1;
    $candidate_child_options->{allowed_tools} = [];
    my ($candidate_before_child, $candidate_after_child, $candidate_child_result);
    my $candidate_nested_model = CorrelationModel->new(sub {
        my ($request) = @_;
        $candidate_before_child = Praxo::ExecutionCorrelation::current();
        $candidate_child_result = Praxo::Candidate::Runner->new($candidate_child_options)->run(
            Praxo::Models::session(id => 'candidate-child-session'), 'child',
        );
        $candidate_after_child = Praxo::ExecutionCorrelation::current();
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('candidate-parent'),
        );
    });
    my $candidate_nested_options = Praxo::Candidate::Options->new($candidate_nested_model);
    $candidate_nested_options->{allow_no_policy} = 1;
    $candidate_nested_options->{allowed_tools} = [];
    my $candidate_nested_result = Praxo::Candidate::Runner->new($candidate_nested_options)->run(
        Praxo::Models::session(id => 'candidate-parent-session'), 'go',
    );
    ok(!defined Praxo::ExecutionCorrelation::current(),
        'perl candidate nested correlation cleared');
    ok(defined $candidate_before_child &&
        $candidate_before_child->{run_id} eq $candidate_nested_result->{runId},
        'perl candidate nested parent run id');
    is($candidate_after_child, $candidate_before_child,
        'perl candidate nested restores parent correlation');
    my $candidate_child = $candidate_child_seen[0];
    ok(defined $candidate_child, 'perl candidate child correlation observed');
    is($candidate_child->{run_id}, $candidate_child_result->{runId},
        'perl candidate child run id');
    isnt($candidate_child->{run_id}, $candidate_before_child->{run_id},
        'perl candidate child distinct run id');
    is($candidate_child->{root_run_id}, $candidate_before_child->{run_id},
        'perl candidate child root run id');
    is($candidate_child->{parent_run_id}, $candidate_before_child->{run_id},
        'perl candidate child parent run id');
    is($candidate_child->{session_id}, 'candidate-child-session',
        'perl candidate child session id');

    my $candidate_error_seen;
    my $candidate_failing = CorrelationModel->new(sub {
        $candidate_error_seen = Praxo::ExecutionCorrelation::current();
        die "candidate boom\n";
    });
    my $candidate_failing_options = Praxo::Candidate::Options->new($candidate_failing);
    $candidate_failing_options->{allow_no_policy} = 1;
    $candidate_failing_options->{allowed_tools} = [];
    my $candidate_failing_ok = eval {
        Praxo::Candidate::Runner->new($candidate_failing_options)->run(
            Praxo::Models::session(id => 'candidate-error-session'), 'go',
        );
        1;
    };
    ok(!$candidate_failing_ok, 'perl candidate failing model raised');
    ok(defined $candidate_error_seen, 'perl candidate error callback saw correlation');
    ok(!defined Praxo::ExecutionCorrelation::current(),
        'perl candidate correlation cleared after error');
}

1;
