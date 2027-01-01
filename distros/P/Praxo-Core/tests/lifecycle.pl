use strict;
use warnings;
use Test::More;
use Praxo::Agent ();
use Praxo::Candidate ();
use Praxo::Lifecycle ();
use Praxo::Adapters::OtelLifecycle ();
use Praxo::Json ();
use Time::HiRes ();

{
    package LifecycleModel;
    sub new { bless { callback => $_[1] }, $_[0] }
    sub generate { $_[0]{callback}->($_[1]) }
    sub generate_stream { $_[0]{callback}->($_[1], $_[2]) }
}

sub lifecycle_options {
    my ($callback, $events, $legacy) = @_;
    my $model = LifecycleModel->new($callback);
    my $options = $legacy ? Praxo::Agent::AgentOptions->new($model)
        : Praxo::Candidate::Options->new($model);
    if (!$legacy) {
        $options->{allow_no_policy} = 1;
        $options->{allow_all_tools} = 1;
    }
    $options->{lifecycle_observer} = sub { push @$events, $_[0] };
    return $options;
}

sub lifecycle_run {
    my ($options, $id, $legacy) = @_;
    my $session = Praxo::Models::session(id => $id // 'lifecycle');
    return $legacy ? Praxo::Agent::run_agent($options, $session, 'private-prompt')
        : Praxo::Candidate::Runner->new($options)->run($session, 'private-prompt');
}

sub lifecycle_response {
    return Praxo::Models::response(
        message => Praxo::Models::message_assistant('private-output', $_[0] // []),
    );
}

sub lifecycle_ends {
    my ($events, $kind) = @_;
    return [grep { $_->{kind} eq $kind && $_->{phase} eq 'end' } @$events];
}

sub lifecycle_balanced {
    my ($events, $label) = @_;
    my %counts;
    for my $event (@$events) {
        my $key = join('|', map { $event->{$_} // '' }
            qw(run_id kind action_id attempt_id));
        $counts{$key} += $event->{phase} eq 'start' ? 1 : -1;
    }
    is_deeply([grep { $_ != 0 } values %counts], [], $label);
}

sub lifecycle_tests {
    for my $legacy (0, 1) {
        my @events;
        my $options = lifecycle_options(sub {
            my $context = Praxo::ExecutionCorrelation::current();
            like($context->{action_id}, qr/\A[0-9a-f-]{36}\z/, 'physical model action context');
            like($context->{attempt_id}, qr/\A[0-9a-f-]{36}\z/, 'physical model attempt context');
            return lifecycle_response();
        }, \@events, $legacy);
        $options->{policy} = sub {
            ok(!Praxo::Lifecycle::current()->{active}[-1]{attempt_id},
                'policy does not manufacture an attempt');
            return { allowed => 1 };
        };
        is(lifecycle_run($options, 'normal', $legacy)->{output}, 'private-output',
            "native run $legacy");
        is_deeply([map { $_->{kind} . ':' . $_->{phase} } @events],
            [qw(run:start modelAction:start policy:start policy:end modelAttempt:start
                modelAttempt:end modelAction:end run:end)], 'real lifecycle order');
        lifecycle_balanced(\@events, 'normal balanced');
        is($events[-1]{outcome}, 'completed', 'run completed');
        ok(!defined Praxo::Lifecycle::current(), 'run context restored');
        ok(!defined Praxo::ExecutionCorrelation::current(), 'correlation restored');
        my %event_ids;
        $event_ids{$_->{event_id}}++ for @events;
        is(scalar keys %event_ids, scalar @events, 'fresh event identities');

        @events = ();
        $options->{policy} = sub { { allowed => 0 } };
        my $ok = eval { lifecycle_run($options, 'denied', $legacy); 1 };
        ok(!$ok, 'policy denied');
        is(scalar @{ lifecycle_ends(\@events, 'modelAttempt') }, 0, 'denial has no attempt');
        is($events[-1]{outcome}, 'policy-denied', 'bounded denial outcome');
        lifecycle_balanced(\@events, 'denial balanced');

        $options->{policy} = undef;
        $options->{lifecycle_observer} = sub { die "observer-private-secret\n" };
        is(lifecycle_run($options, 'observer', $legacy)->{output}, 'private-output',
            'observer errors isolated');

        @events = ();
        $options = lifecycle_options(sub { die "provider-private-body\n" }, \@events, $legacy);
        eval { lifecycle_run($options, 'failure', $legacy) };
        my $serialized = Praxo::Json::stringify(\@events);
        unlike($serialized, qr/provider-private-body|private-prompt/, 'error and prompt privacy');
        is(lifecycle_ends(\@events, 'modelAttempt')->[0]{error}{code},
            'AGENT_MODEL_FAILED', 'bounded physical model classification');
        lifecycle_balanced(\@events, 'model failure balanced');

        @events = ();
        $options = lifecycle_options(sub { lifecycle_response() }, \@events, $legacy);
        $options->{cancellation} = sub { 1 };
        eval { lifecycle_run($options, 'cancelled', $legacy) };
        is($events[-1]{outcome}, 'cancelled', 'cancelled run terminal');
        is(scalar @{ lifecycle_ends(\@events, 'modelAttempt') }, 0, 'pre-cancel no attempt');

        @events = ();
        $options = lifecycle_options(sub {
            Time::HiRes::sleep(0.015);
            return lifecycle_response();
        }, \@events, $legacy);
        $options->{deadline} = 0.005;
        eval { lifecycle_run($options, 'timeout', $legacy) };
        is($events[-1]{outcome}, 'timeout', 'timeout run terminal');
        is(lifecycle_ends(\@events, 'modelAttempt')->[0]{outcome}, 'timeout',
            'timeout physical attempt terminal');
        lifecycle_balanced(\@events, 'timeout balanced');
    }

    my @events;
    my $calls = 0;
    my $options = lifecycle_options(sub {
        die "first failure\n" unless $calls++;
        return lifecycle_response();
    }, \@events);
    $options->{model_middleware} = [sub {
        my ($next) = @_;
        return sub {
            my ($request) = @_;
            my $value = eval { $next->($request) };
            return $value unless $@;
            return $next->($request);
        };
    }];
    lifecycle_run($options, 'retry');
    my $attempts = lifecycle_ends(\@events, 'modelAttempt');
    is(scalar @$attempts, 2, 'retry counts physical dispatches');
    is($attempts->[0]{action_id}, $attempts->[1]{action_id}, 'retry same logical action');
    isnt($attempts->[0]{attempt_id}, $attempts->[1]{attempt_id}, 'retry fresh attempt');
    is($attempts->[0]{outcome}, 'failed', 'retry failed attempt retained');
    is($attempts->[1]{outcome}, 'completed', 'retry successful attempt retained');

    @events = ();
    my $index = 0;
    $options = lifecycle_options(sub {
        return lifecycle_response($index++ ? [] : [
            Praxo::Models::tool_call(id => 'a', name => 'good', arguments => {}),
            Praxo::Models::tool_call(id => 'b', name => 'bad', arguments => {}),
        ]);
    }, \@events);
    my $registry = Praxo::Agent::ToolRegistry->new;
    $registry->register(Praxo::Agent::FuncTool->new('good', '', sub { 'done' }));
    $registry->register(Praxo::Agent::FuncTool->new('bad', '', sub { die "tool-private\n" }));
    $options->{tools} = $registry;
    $options->{max_parallel_tools} = 2;
    eval { lifecycle_run($options, 'batch') };
    is(scalar @{ lifecycle_ends(\@events, 'toolAction') }, 2, 'batch actions close');
    is(scalar @{ lifecycle_ends(\@events, 'toolAttempt') }, 2, 'batch physical attempts close');
    lifecycle_balanced(\@events, 'failed batch balanced');

    @events = ();
    $options->{policy} = sub {
        return { allowed => ($_[0]{toolName} // '') ne 'bad' };
    };
    $index = 0;
    eval { lifecycle_run($options, 'prepare-denied') };
    is(scalar @{ lifecycle_ends(\@events, 'toolAction') }, 2, 'pending prepared action closes');
    is(scalar @{ lifecycle_ends(\@events, 'toolAttempt') }, 0, 'batch prep denial no fake attempt');
    lifecycle_balanced(\@events, 'preparation failure balanced');

    my @nested;
    my $child = lifecycle_options(sub { lifecycle_response() }, \@nested);
    my $parent = lifecycle_options(sub {
        my $before = Praxo::Lifecycle::current();
        my $action = Praxo::Lifecycle::action_id();
        my $correlation = Praxo::ExecutionCorrelation::current();
        lifecycle_run($child, 'child');
        is(Praxo::Lifecycle::current(), $before, 'nested restores state');
        is(Praxo::Lifecycle::action_id(), $action, 'nested restores action');
        is(Praxo::ExecutionCorrelation::current(), $correlation, 'nested restores attempt context');
        return lifecycle_response();
    }, \@nested);
    lifecycle_run($parent, 'parent');
    my ($parent_start) = grep { $_->{kind} eq 'run' && $_->{phase} eq 'start'
        && $_->{session_id} eq 'parent' } @nested;
    my ($child_start) = grep { $_->{kind} eq 'run' && $_->{phase} eq 'start'
        && $_->{session_id} eq 'child' } @nested;
    is($child_start->{parent_run_id}, $parent_start->{run_id}, 'nested parent run identity');
    is($child_start->{root_run_id}, $parent_start->{run_id}, 'nested root run identity');
    lifecycle_balanced(\@nested, 'nested balanced');
}

unless (caller) {
    lifecycle_tests();
    done_testing();
}

1;
