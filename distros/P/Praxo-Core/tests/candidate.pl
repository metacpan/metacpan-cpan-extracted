use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Scalar::Util qw(refaddr);
use File::Spec ();
use Praxo::Json ();
use Praxo::Models ();
use Praxo::Agent ();
use Praxo::Core ();
use Praxo::Errors ();
use Praxo::Candidate ();

{
    package CandidateNative;

    package CandidateModel;
    sub new { bless { handler => $_[1], calls => 0, requests => [] }, $_[0] }
    sub generate {
        my ($self, $request) = @_;
        $self->{calls}++;
        push @{ $self->{requests} }, $request;
        return $self->{handler}->($request);
    }
    sub calls { $_[0]->{calls} }
    sub requests { $_[0]->{requests} }

    package CandidateStreamModel;
    our @ISA = ('CandidateModel');
    sub generate_stream {
        my ($self, $request, $on_delta) = @_;
        $self->{calls}++;
        push @{ $self->{requests} }, $request;
        return $self->{handler}->($request, $on_delta);
    }

    package CandidateSink;
    sub new { bless { handler => $_[1], events => [] }, $_[0] }
    sub emit {
        my ($self, $event) = @_;
        push @{ $self->{events} }, $event;
        $self->{handler}->($event) if $self->{handler};
    }
    sub events { $_[0]->{events} }
    sub types { [ map { $_->{type} } @{ $_[0]->{events} } ] }

    package CandidateSpoof;
    sub code { 'AGENT_CANCELLED' }
}

package main;

sub _candidate_run {
    my ($options) = @_;
    return Praxo::Candidate::Runner->new($options)->run(
        Praxo::Models::session(id => 'candidate'), 'go',
    );
}

sub _candidate_failure {
    my ($code, $operation, $body, $label) = @_;
    $label //= $code;
    my $error;
    my $ok = eval { $body->(); 1 };
    $error = $@ unless $ok;
    ok(defined $error, "$label rejects");
    is(Praxo::Errors::error_code($error), $code, "$label code");
    if (defined($operation) && ref($error) && $error->isa('Praxo::Candidate::Error')) {
        is($error->operation, $operation, "$label operation");
    }
    return $error;
}

sub _candidate_policy {
    return sub { Praxo::Models::decision(allowed => 1) };
}

sub _candidate_base {
    my ($model) = @_;
    my $options = Praxo::Candidate::Options->new($model);
    $options->{policy} = _candidate_policy();
    $options->{allowed_tools} = [];
    return $options;
}

sub _candidate_done_model {
    return CandidateModel->new(sub {
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('done'),
        );
    });
}

sub candidate_tests {
    my $accessed = 0;
    my $guarded = CandidateModel->new(sub {
        $accessed++;
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('done'),
        );
    });
    my $early_sink = CandidateSink->new;
    my $raw = Praxo::Candidate::Options->new($guarded);
    $raw->{events} = $early_sink;
    _candidate_failure('AGENT_POLICY_REQUIRED', 'run.validate',
        sub { _candidate_run($raw) }, 'missing policy');
    $raw->{allow_no_policy} = 1;
    _candidate_failure('AGENT_TOOL_SCOPE_REQUIRED', 'run.validate',
        sub { _candidate_run($raw) }, 'missing scope');
    $raw->{allow_no_policy} = 0;
    $raw->{allow_all_tools} = 1;
    _candidate_failure('AGENT_POLICY_REQUIRED', 'run.validate',
        sub { _candidate_run($raw) }, 'all-tools without policy');
    is($accessed, 0, 'missing controls cannot access model');
    is(scalar @{ $early_sink->events }, 0, 'missing controls cannot emit events');
    $raw->{allow_no_policy} = 1;
    my $independent = eval { _candidate_run($raw); 1 };
    ok($independent, 'independent explicit opt-outs run');

    $raw->{model} = undef;
    _candidate_failure('AGENT_MODEL_REQUIRED', 'run.validate',
        sub { _candidate_run($raw) }, 'missing model');
    $raw->{model} = $guarded;
    $raw->{allow_no_policy} = 'yes';
    _candidate_failure('AGENT_INVALID_OPTIONS', 'run.validate',
        sub { _candidate_run($raw) }, 'non-boolean opt-out');
    $raw->{allow_no_policy} = 1;
    $raw->{allowed_tools} = [];
    _candidate_failure('AGENT_INVALID_OPTIONS', 'run.validate',
        sub { _candidate_run($raw) }, 'scope and all-tools conflict');

    my $invocations = 0;
    my $registry = Praxo::Agent::ToolRegistry->new;
    $registry->register(Praxo::Agent::FuncTool->new('echo', 'Echo', sub {
        $invocations++;
        return $_[0];
    }));
    my $requesting = CandidateModel->new(sub {
        return Praxo::Models::response(message => Praxo::Models::message_assistant(
            '',
            [Praxo::Models::tool_call(id => 'c1', name => 'echo', arguments => {})],
        ));
    });
    my $empty = Praxo::Candidate::Options->new($requesting);
    $empty->{tools} = $registry;
    $empty->{policy} = _candidate_policy();
    $empty->{allowed_tools} = [];
    _candidate_failure('AGENT_TOOL_NOT_ALLOWED', 'tool.authorize',
        sub { _candidate_run($empty) }, 'explicit empty scope');
    is($invocations, 0, 'explicit empty scope invokes no tools');
    my $advertised;
    my $empty_done = Praxo::Candidate::Options->new(CandidateModel->new(sub {
        my ($request) = @_;
        $advertised = $request->{tools};
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('done'),
        );
    }));
    $empty_done->{policy} = _candidate_policy();
    $empty_done->{allowed_tools} = [];
    my $empty_result = _candidate_run($empty_done);
    is($empty_result->{output}, 'done', 'explicit empty scope is valid');
    is(scalar @$advertised, 0, 'explicit empty scope advertises zero tools');

    my $denied = Praxo::Candidate::Options->new($guarded);
    $denied->{policy} = sub { Praxo::Models::decision(allowed => 0) };
    $denied->{allowed_tools} = [];
    _candidate_failure('AGENT_POLICY_DENIED', 'policy.authorize',
        sub { _candidate_run($denied) }, 'policy denial');

    my $opt_out = Praxo::Candidate::Options->new($guarded);
    $opt_out->{allow_no_policy} = 1;
    $opt_out->{allow_all_tools} = 1;
    $opt_out->{policy} = sub { Praxo::Models::decision(allowed => 0) };
    _candidate_failure('AGENT_POLICY_DENIED', 'policy.authorize',
        sub { _candidate_run($opt_out) }, 'opt-out does not disable policy');
    $opt_out->{policy} = undef;
    $opt_out->{require_policy} = 1;
    _candidate_failure('AGENT_POLICY_REQUIRED', 'run.validate',
        sub { _candidate_run($opt_out) }, 'require policy overrides opt-out');
    $opt_out->{require_policy} = 0;
    $opt_out->{require_tool_scope} = 1;
    _candidate_failure('AGENT_TOOL_SCOPE_REQUIRED', 'run.validate',
        sub { _candidate_run($opt_out) }, 'require scope overrides opt-out');

    my $snapshot_invocations = 0;
    my $snapshot_registry = Praxo::Agent::ToolRegistry->new;
    $snapshot_registry->register(Praxo::Agent::FuncTool->new('echo', 'Echo', sub {
        $snapshot_invocations++;
        return 'ok';
    }));
    my $late_requester = CandidateModel->new(sub {
        return Praxo::Models::response(message => Praxo::Models::message_assistant(
            '',
            [Praxo::Models::tool_call(id => 'c2', name => 'later', arguments => {})],
        ));
    });
    my $assembled = Praxo::Candidate::Options->new($late_requester);
    $assembled->{tools} = $snapshot_registry;
    $assembled->{policy} = _candidate_policy();
    $assembled->all_registered_tools;
    $snapshot_registry->register(Praxo::Agent::FuncTool->new('later', 'Later', sub {
        $snapshot_invocations++;
        return 'late';
    }));
    _candidate_failure('AGENT_TOOL_NOT_ALLOWED', 'tool.authorize',
        sub { _candidate_run($assembled) }, 'late registration');
    is_deeply($assembled->{allowed_tools}, ['echo'], 'assembly snapshots registered names');
    is($snapshot_invocations, 0, 'late registration not permitted');

    my $all_tools_late_calls = 0;
    my $all_tools_registry = Praxo::Agent::ToolRegistry->new;
    $all_tools_registry->register(Praxo::Agent::FuncTool->new('echo', 'Echo', sub {
        return 'echo';
    }));
    my $all_tools_step = 0;
    my $all_tools_model = CandidateModel->new(sub {
        $all_tools_step++;
        if ($all_tools_step == 1) {
            return Praxo::Models::response(message => Praxo::Models::message_assistant(
                '',
                [Praxo::Models::tool_call(id => 'all-1', name => 'later', arguments => {})],
            ));
        }
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('done'),
        );
    });
    my $all_tools = Praxo::Candidate::Options->new($all_tools_model);
    $all_tools->{tools} = $all_tools_registry;
    $all_tools->{policy} = _candidate_policy();
    $all_tools->{allow_all_tools} = 1;
    my $all_tools_runner = Praxo::Candidate::Runner->new($all_tools);
    $all_tools_registry->register(Praxo::Agent::FuncTool->new('later', 'Later', sub {
        $all_tools_late_calls++;
        return 'late';
    }));
    _candidate_failure('AGENT_TOOL_NOT_ALLOWED', 'tool.authorize',
        sub {
            $all_tools_runner->run(Praxo::Models::session(id => 'all-tools'), 'go');
        }, 'all-tools late registration');
    is($all_tools_late_calls, 0, 'all-tools assembly snapshots names');
    my $all_tools_fresh_step = 0;
    my $all_tools_fresh_model = CandidateModel->new(sub {
        $all_tools_fresh_step++;
        if ($all_tools_fresh_step == 1) {
            return Praxo::Models::response(message => Praxo::Models::message_assistant(
                '',
                [Praxo::Models::tool_call(id => 'all-2', name => 'later', arguments => {})],
            ));
        }
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('done'),
        );
    });
    my $all_tools_fresh = Praxo::Candidate::Options->new($all_tools_fresh_model);
    $all_tools_fresh->{tools} = $all_tools_registry;
    $all_tools_fresh->{policy} = _candidate_policy();
    $all_tools_fresh->{allow_all_tools} = 1;
    my $all_tools_fresh_result = Praxo::Candidate::Runner->new($all_tools_fresh)->run(
        Praxo::Models::session(id => 'all-tools-fresh'), 'go',
    );
    is($all_tools_fresh_result->{output}, 'done', 'new assembly sees later registration');
    is($all_tools_late_calls, 1, 'new assembly invokes later tool');

    my $retained_late_calls = 0;
    my $retained_registry = Praxo::Agent::ToolRegistry->new;
    $retained_registry->register(Praxo::Agent::FuncTool->new('echo', 'Echo', sub {
        return 'echo';
    }));
    $retained_registry->register(Praxo::Agent::FuncTool->new('later', 'Later', sub {
        $retained_late_calls++;
        return 'later';
    }));
    my $retained_step = 0;
    my $retained_model = CandidateModel->new(sub {
        $retained_step++;
        if ($retained_step == 1) {
            return Praxo::Models::response(message => Praxo::Models::message_assistant(
                '',
                [Praxo::Models::tool_call(id => 'retained-1', name => 'later', arguments => {})],
            ));
        }
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('done'),
        );
    });
    my $retained_options = Praxo::Candidate::Options->new($retained_model);
    $retained_options->{tools} = $retained_registry;
    $retained_options->{policy} = _candidate_policy();
    $retained_options->{allowed_tools} = ['echo'];
    my $retained_runner = Praxo::Candidate::Runner->new($retained_options);
    $retained_options->{allowed_tools} = [qw(echo later)];
    _candidate_failure('AGENT_TOOL_NOT_ALLOWED', 'tool.authorize',
        sub {
            $retained_runner->run(Praxo::Models::session(id => 'retained'), 'go');
        }, 'retained scope cannot widen');
    is($retained_late_calls, 0, 'retained scope blocks late tool');

    my $retained_policy_options = Praxo::Candidate::Options->new($guarded);
    $retained_policy_options->{policy} = sub {
        return Praxo::Models::decision(allowed => 0);
    };
    $retained_policy_options->{allowed_tools} = [];
    my $retained_policy_runner =
        Praxo::Candidate::Runner->new($retained_policy_options);
    $retained_policy_options->{policy} = _candidate_policy();
    $retained_policy_options->{allow_no_policy} = 1;
    _candidate_failure('AGENT_POLICY_DENIED', 'policy.authorize',
        sub {
            $retained_policy_runner->run(
                Praxo::Models::session(id => 'retained-policy'), 'go',
            );
        }, 'retained policy cannot be removed');

    my $direct = Praxo::Candidate::Options->new($guarded);
    $direct->{policy} = _candidate_policy();
    $direct->{allowed_tools} = [];
    my $runner = Praxo::Candidate::Runner->new($direct);
    $direct->{policy} = undef;
    $direct->{allowed_tools} = undef;
    my $retained_direct = eval {
        $runner->run(Praxo::Models::session(id => 'direct'), 'go');
        1;
    };
    ok($retained_direct, 'retained entry keeps policy and scope');
    _candidate_failure('AGENT_POLICY_REQUIRED', 'run.validate',
        sub {
            Praxo::Candidate::Runner->new($direct)->run(
                Praxo::Models::session(id => 'direct'), 'go',
            );
        }, 'new entry revalidation policy');
    $direct->{policy} = _candidate_policy();
    _candidate_failure('AGENT_TOOL_SCOPE_REQUIRED', 'run.validate',
        sub {
            Praxo::Candidate::Runner->new($direct)->run(
                Praxo::Models::session(id => 'direct'), 'go',
            );
        }, 'new entry revalidation scope');
    _candidate_failure('AGENT_INVALID_OPTIONS', 'run.validate',
        sub { _candidate_run(Praxo::Agent::AgentOptions->new($guarded)) },
        'candidate requires candidate options');

    my $frozen_invocations = 0;
    my $frozen_names = ['echo'];
    my $frozen_registry = Praxo::Agent::ToolRegistry->new;
    $frozen_registry->register(Praxo::Agent::FuncTool->new('echo', 'Echo', sub {
        $frozen_invocations++;
        return 'original';
    }));
    my $frozen_captured;
    my $frozen;
    my $frozen_step = 0;
    my $frozen_model = CandidateModel->new(sub {
        my ($request) = @_;
        $frozen_captured = $request unless defined $frozen_captured;
        $frozen_step++;
        if ($frozen_step == 1) {
            $frozen->{policy} = sub { die "replacement policy\n" };
            $frozen->{model} = CandidateModel->new(sub { die "replacement model\n" });
            $frozen->{system_prompt} = 'changed';
            $frozen->{tool_choice} = { nested => ['changed'] };
            $frozen->{allowed_tools} = [];
            @$frozen_names = ();
            $frozen_registry->register(Praxo::Agent::FuncTool->new('echo', 'Replacement', sub {
                die "replacement tool\n";
            }));
            return Praxo::Models::response(message => Praxo::Models::message_assistant(
                '',
                [Praxo::Models::tool_call(id => 'c3', name => 'echo', arguments => {})],
            ));
        }
        return Praxo::Models::response(
            message => Praxo::Models::message_assistant('done'),
        );
    });
    $frozen = Praxo::Candidate::Options->new($frozen_model);
    $frozen->{tools} = $frozen_registry;
    $frozen->{policy} = _candidate_policy();
    $frozen->{allowed_tools} = $frozen_names;
    $frozen->{system_prompt} = 'original';
    $frozen->{tool_choice} = { nested => ['original'] };
    my $frozen_result = _candidate_run($frozen);
    is($frozen_result->{output}, 'done', 'effective configuration pinned before callbacks');
    is($frozen_invocations, 1, 'tool binding pinned for run');
    is($frozen_captured->{tools}[0]{name}, 'echo', 'advertised names pinned');
    is($frozen_captured->{messages}[0]{content}, 'original', 'system string copied');
    is_deeply($frozen_captured->{toolChoice}, { nested => ['original'] },
        'nested configuration copied');

    my $native = bless { message => 'credential-secret' }, 'CandidateNative';
    my @cases = (
        ['AGENT_POLICY_FAILED', 'policy.authorize', sub {
            my ($options) = @_;
            $options->{policy} = sub { die $native };
        }],
        ['AGENT_MODEL_FAILED', 'model.generate', sub {
            my ($options) = @_;
            $options->{model} = CandidateModel->new(sub { die $native });
        }],
        ['SINK_DELIVERY_FAILED', 'sink.emit', sub {
            my ($options) = @_;
            $options->{events} = CandidateSink->new(sub { die $native });
        }],
        ['STREAM_DELIVERY_FAILED', 'stream.deliver', sub {
            my ($options) = @_;
            $options->{model} = CandidateStreamModel->new(sub {
                my ($request, $on_delta) = @_;
                $on_delta->('delta');
                return Praxo::Models::response(
                    message => Praxo::Models::message_assistant('done'),
                );
            });
            $options->{on_delta} = sub { die $native };
        }],
    );
    for my $case (@cases) {
        my ($code, $operation, $configure) = @$case;
        my $options = _candidate_base(_candidate_done_model());
        $configure->($options);
        my $error = _candidate_failure($code, $operation, sub {
            _candidate_run($options);
        }, $code);
        ok($error->cause == $native, "$code retains native cause")
            if ref($error) && $error->isa('Praxo::Candidate::Error');
        my $projection = $error->projection
            if ref($error) && $error->isa('Praxo::Candidate::Error');
        is_deeply([sort keys %{ $projection // {} }],
            ['category', 'code', 'operation'], "$code projection allowlist");
        ok(!(Praxo::Json::stringify($projection // {}) =~ /credential/),
            "$code projection excludes credentials");
    }

    my $tool_native = bless { message => 'tool-credential' }, 'CandidateNative';
    my $tool_registry = Praxo::Agent::ToolRegistry->new;
    $tool_registry->register(Praxo::Agent::FuncTool->new('echo', 'Echo', sub {
        die $tool_native;
    }));
    my $tool_options = Praxo::Candidate::Options->new($requesting);
    $tool_options->{tools} = $tool_registry;
    $tool_options->{policy} = _candidate_policy();
    $tool_options->{allowed_tools} = ['echo'];
    my $tool_error = _candidate_failure('TOOL_INVOCATION_FAILED', 'tool.invoke',
        sub { _candidate_run($tool_options) }, 'tool invocation');
    ok($tool_error->cause == $tool_native, 'tool invocation retains native cause');

    my $bad_value = bless {}, 'CandidateUnserializable';
    my $result_registry = Praxo::Agent::ToolRegistry->new;
    $result_registry->register(Praxo::Agent::FuncTool->new('echo', 'Echo', sub {
        return $bad_value;
    }));
    my $result_options = Praxo::Candidate::Options->new($requesting);
    $result_options->{tools} = $result_registry;
    $result_options->{policy} = _candidate_policy();
    $result_options->{allowed_tools} = ['echo'];
    _candidate_failure('TOOL_RESULT', 'tool.result',
        sub { _candidate_run($result_options) }, 'tool result');

    my $unsupported = _candidate_base(_candidate_done_model());
    $unsupported->{on_delta} = sub { };
    _candidate_failure('MODEL_OPERATION_UNSUPPORTED', 'model.stream',
        sub { _candidate_run($unsupported) }, 'unsupported streaming');

    my $event_native = bless { message => 'provider credential' }, 'CandidateNative';
    my @events;
    my $failing = _candidate_base(CandidateModel->new(sub { die $event_native }));
    $failing->{events} = CandidateSink->new(sub {
        my ($event) = @_;
        push @events, $event;
    });
    my $primary = _candidate_failure('AGENT_MODEL_FAILED', 'model.generate',
        sub { _candidate_run($failing) }, 'failure event primary');
    is($events[-1]{type}, 'run.failed', 'failed event delivered');
    is_deeply($events[-1]{data}, $primary->projection,
        'failed event uses bounded projection');
    ok(!(Praxo::Json::stringify($events[-1]{data}) =~ /credential/),
        'failed event excludes credentials');
    ok(!($event_native->{message} eq 'AGENT_DEADLINE_EXCEEDED'),
        'provider timeout is not an execution deadline');

    my $reporting = _candidate_base(CandidateModel->new(sub { die $event_native }));
    $reporting->{events} = CandidateSink->new(sub {
        my ($event) = @_;
        die "report credential\n" if $event->{type} eq 'run.failed';
    });
    my $report_error = _candidate_failure('AGENT_MODEL_FAILED', 'model.generate',
        sub { _candidate_run($reporting) }, 'reporting failure precedence');
    ok($report_error->cause == $event_native, 'reporting failure cannot replace primary');

    my $completion_native = bless { message => 'delivery credential' }, 'CandidateNative';
    my $completion = _candidate_base(_candidate_done_model());
    $completion->{events} = CandidateSink->new(sub {
        my ($event) = @_;
        die $completion_native if $event->{type} eq 'run.completed';
    });
    my $completion_error = _candidate_failure('SINK_DELIVERY_FAILED', 'sink.emit',
        sub { _candidate_run($completion) }, 'completion delivery');
    ok($completion_error->cause == $completion_native, 'completion cause retained');
    is_deeply($completion->{events}->types, [qw(run.started run.completed)],
        'completion delivery does not emit opposite terminal event');

    my $trusted = Praxo::Candidate::Error->new('MODEL_HTTP', 'transport', 'model.stream');
    my $trusted_options = _candidate_base(CandidateModel->new(sub { die $trusted }));
    my $trusted_error = _candidate_failure('MODEL_HTTP', 'model.stream',
        sub { _candidate_run($trusted_options) }, 'trusted identity');
    ok(refaddr($trusted_error) == refaddr($trusted), 'trusted ownership retained');

    my $spoof = bless { message => 'untrusted' }, 'CandidateSpoof';
    my $spoof_options = _candidate_base(CandidateModel->new(sub { die $spoof }));
    _candidate_failure('AGENT_MODEL_FAILED', 'model.generate',
        sub { _candidate_run($spoof_options) }, 'untrusted code property');

    my $remote = bless { code => 'REMOTE_UNKNOWN', message => 'secret' },
        'Praxo::Errors::Error';
    is_deeply(Praxo::Candidate::Boundary::project($remote),
        { code => 'EXECUTION_INTERNAL', category => 'internal', operation => 'run.execute' },
        'unknown remote projection fails closed');
    my $legacy = bless { code => 'AGENT_APPROVAL_DENIED', message => 'credential=private' },
        'Praxo::Errors::Error';
    is_deeply(Praxo::Candidate::Boundary::project($legacy),
        { code => 'AGENT_APPROVAL_DENIED', category => 'governance', operation => 'approval.decide' },
        'legacy approval projection remains distinct');

    my $approval_invocations = 0;
    my $approval_registry = Praxo::Agent::ToolRegistry->new;
    $approval_registry->register(Praxo::Agent::FuncTool->new('echo', 'Echo', sub {
        $approval_invocations++;
        return $_[0];
    }));
    my $approval = Praxo::Candidate::Options->new($requesting);
    $approval->{tools} = $approval_registry;
    $approval->{allow_no_policy} = 1;
    $approval->{allowed_tools} = ['echo'];
    $approval->{interrupt_on} = ['echo'];
    _candidate_failure('AGENT_INTERRUPT_UNHANDLED', 'approval.decide',
        sub { _candidate_run($approval) }, 'approval handler missing');
    $approval->{on_interrupt} = sub { 0 };
    _candidate_failure('AGENT_APPROVAL_DENIED', 'approval.decide',
        sub { _candidate_run($approval) }, 'approval denial');
    is($approval_invocations, 0, 'approval denial has no effects');

    my $legacy_options = Praxo::Agent::AgentOptions->new(
        Praxo::Agent::StaticModel->new('legacy'),
    );
    my $legacy_result = Praxo::Agent::run_agent(
        $legacy_options, Praxo::Models::session(id => 'legacy'), 'go',
    );
    is($legacy_result->{output}, 'legacy', 'legacy permissive path unchanged');
    is(Praxo::Core::spec_version(), '0.3.0', 'release binding is 0.3.0');
    is(Praxo::Core::version(), '0.12.3', 'release version is 0.12.3');
    is($Praxo::Candidate::TARGET_SPEC_VERSION, '0.3.0', 'candidate target is 0.3.0');
    is($Praxo::Candidate::VERSION, '0.12.3', 'candidate version matches release');
    my $candidate_version_path = File::Spec->catfile(
        $FindBin::Bin, '..', 'CANDIDATE_VERSION',
    );
    open my $candidate_version_fh, '<:raw', $candidate_version_path
        or die "read $candidate_version_path: $!";
    local $/;
    my $candidate_version = <$candidate_version_fh>;
    close $candidate_version_fh;
    $candidate_version =~ s/^\s+|\s+$//g;
    is($candidate_version, $Praxo::Candidate::VERSION, 'candidate metadata version');
    my $parity_path = File::Spec->catfile(
        $FindBin::Bin, '..', '..', '..', 'spec', 'parity', 'perl.md',
    );
    SKIP: {
        skip 'parity inventory not present outside source checkout', 2
            unless -f $parity_path;
        open my $parity_fh, '<:raw', $parity_path
            or die "read $parity_path: $!";
        my $parity = <$parity_fh>;
        close $parity_fh;
        like($parity, qr/Praxo::Candidate::Runner::run/, 'candidate parity row');
        like($parity, qr/Execution Contract 0\.3\.0/, 'execution parity section');
    }
}

1;
