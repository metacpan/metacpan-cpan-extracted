use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib", $FindBin::Bin;
use threads;
use threads::shared;
use Test::More;
use Spec04Support;
use Praxo::Contract04::Delegation ();

package Spec04CancelOnCompleteSink;
sub new { my ($class, $hook) = @_; return bless { hook => $hook }, $class; }
sub emit { my ($self, $event) = @_; $self->{hook}->($event); }

package main;

sub root_spec {
    return { tools => ['read','write'], delegable => ['read'], ceiling => ['read','write'],
        maxDepth => 2, limits => {childRuns => 3, modelCalls => 4, toolCalls => 1} };
}
my $call = {toolCalls => [{id => 'c1', name => 'read', arguments => {value => 'original'}}]};
for my $mode (qw(allow deny policy_error child_deny edited_denied empty narrowed)) {
    my @effects;
    my $o = options([$call, {content => 'done'}], \@effects);
    my $root = root_spec();
    my $m = Praxo::Contract04::Delegation->new($root, [sub {
        my ($action) = @_;
        die 'parent failure' if $mode eq 'policy_error' && $action->{kind} eq 'tool.invoke';
        return Praxo::Models::decision(allowed => !($action->{kind} eq 'tool.invoke'
            && ($mode eq 'deny' || ($mode eq 'edited_denied' && $action->{arguments}{value} eq 'blocked'))));
    }], $o->{tools});
    my $child = $m->launch($m->root, {tools => $mode eq 'empty' ? [] : ['read']},
        $mode eq 'child_deny' ? sub { Praxo::Models::decision(allowed => $_[0]{kind} ne 'tool.invoke') } : undef);
    is($child->{outcome}, 'admitted', "$mode admission");
    if ($mode eq 'edited_denied') {
        $o->{interrupt_on} = ['read'];
        $o->{on_interrupt_decision} = sub { {action => 'edit', arguments => {value => 'blocked'}} };
    }
    if ($mode eq 'narrowed') {
        $o->{model}{steps} = [{toolCalls => [{id => 'c1', name => 'write', arguments => {}}]}];
    }
    my $ok = eval { $m->run_agent($child->{handle}, $o, session(), 'go'); 1 };
    is($ok ? 1 : 0, $mode eq 'allow' ? 1 : 0, "$mode real Agent outcome");
    is(scalar(@effects), $mode eq 'allow' ? 1 : 0, "$mode effects");
    is($m->snapshot->{consumed}{toolCalls}, $mode eq 'allow' ? 1 : 0, "$mode tool budget");
}
{
    my @effects;
    my $o = options([$call, {content => 'done'}], \@effects);
    my $m = Praxo::Contract04::Delegation->new(root_spec(), [], $o->{tools});
    my $a = $m->launch($m->root, {tools => ['read']})->{handle};
    my $b = $m->launch($m->root, {tools => ['read']})->{handle};
    is($m->run_agent($a, $o, session(), 'go')->{output}, 'done', 'first real child completes');
    $o->{model}{steps} = [clone($call), {content => 'done'}];
    ok(!eval { $m->run_agent($b, $o, session(), 'go') }, 'sibling shared tool budget exhausted');
    is(Praxo::Errors::error_code($@), 'AGENT_TOOL_CALL_LIMIT', 'shared budget stable code');
    is_deeply($m->snapshot->{consumed}, {childRuns => 2, modelCalls => 3, toolCalls => 1}, 'shared real call accounting');
    is(scalar(@effects), 1, 'no over-budget tool effect');
}
{
    my @effects;
    my $o = options([{fail => 1}], \@effects);
    my $root = root_spec();
    $root->{limits} = {childRuns => 2, modelCalls => 1, toolCalls => 1};
    my $m = Praxo::Contract04::Delegation->new($root, [], $o->{tools});
    my $a = $m->launch($m->root, {tools => ['read']})->{handle};
    ok(!eval { $m->run_agent($a, $o, session(), 'go') }, 'failed child retains model debit');
    my $b = $m->launch($m->root, {tools => ['read']})->{handle};
    $o->{model}{steps} = [clone($call)];
    ok(!eval { $m->run_agent($b, $o, session(), 'go') }, 'sibling model start denied');
    is(Praxo::Errors::error_code($@), 'AGENT_MODEL_CALL_LIMIT', 'model exhaustion code');
    is($o->{model}{calls}, 1, 'no extra model effect');
    is(scalar(@effects), 0, 'no tool effect');
    is($m->launch($m->root, {tools => []})->{outcome}, 'budget-denied', 'exhausted admission denied');
}
{
    my @effects;
    my $o = options([{content => 'done'}], \@effects);
    my $m = Praxo::Contract04::Delegation->new(root_spec(), [], $o->{tools});
    my $child = $m->launch($m->root, {tools => []})->{handle};
    $m->cancel($child);
    ok(!eval { $m->run_agent($child, $o, session(), 'go') }, 'queued cancel blocks runner');
    is($m->task($child)->{entered}, 0, 'zero runner entries');
    is($o->{model}{calls}, 0, 'zero model effects on queued cancel');
}
{
    my @effects;
    my $o = options([$call, {content => 'done'}], \@effects);
    my $registry = $o->{tools};
    my $m = Praxo::Contract04::Delegation->new(root_spec(), [], $registry);
    $registry->register(Praxo::Agent::FuncTool->new('read', 'replacement', sub { die 'wrong tool' }));
    my $child = $m->launch($m->root, {tools => ['read']})->{handle};
    is($m->run_agent($child, $o, session(), 'go')->{output}, 'done', 'frozen identity survives same-name replacement');
    is(scalar(@effects), 1, 'frozen original identity executes');
}
{
    my @effects;
    my $o = options([{content => 'done'}], \@effects);
    my $root = root_spec();
    $root->{limits} = {childRuns => 3, modelCalls => 3, toolCalls => 0};
    my $m = Praxo::Contract04::Delegation->new($root, [], $o->{tools});
    my $gate :shared = 0;
    my @workers = map {
        threads->create(sub {
            { lock($gate); cond_wait($gate) until $gate; }
            return $m->launch($m->root, {tools => [], id => "concurrent-$_"});
        });
    } 1 .. 12;
    { lock($gate); $gate = 1; cond_broadcast($gate); }
    my @results = map { $_->join } @workers;
    my @admitted = grep { $_->{outcome} eq 'admitted' } @results;
    is(scalar(@admitted), 3, '12 simultaneous native threads admit exactly remaining 3');
    is(scalar(grep { $_->{outcome} eq 'budget-denied' } @results), 9, '9 excess threads rejected');
    for my $result (@admitted) {
        $o->{model}{steps} = [{content => 'done'}];
        is($m->run_next(sub {$o}, session(), 'go')->{output}, 'done', 'admitted queue work completes');
    }
    is(scalar(grep { $m->task($_->{handle})->{status} eq 'completed' } @admitted), 3,
        'all admitted tasks have one successful terminal state');
    ok(!defined($m->run_next(sub {die 'empty queue entered'}, session(), 'go')), 'queue drains completely');
    is($o->{model}{calls}, 3, 'exactly 3 real model effects');
    is_deeply($m->snapshot->{consumed}, {childRuns => 3, modelCalls => 3, toolCalls => 0}, 'no concurrency oversubscription');
}
{
    my @effects;
    my $o = options([$call], \@effects);
    my $m = Praxo::Contract04::Delegation->new(root_spec(), [sub {
        Praxo::Models::decision(allowed => 1);
    }], $o->{tools});
    my $a = $m->launch($m->root, {tools => ['read']},
        sub {Praxo::Models::decision(allowed => $_[0]{kind} ne 'tool.invoke')})->{handle};
    my $b = $m->launch($a, {tools => ['read']})->{handle};
    ok(!eval {$m->run_agent($b, $o, session(), 'go')}, 'grandchild cannot replace parent policy');
    is(Praxo::Errors::error_code($@), 'AGENT_POLICY_DENIED', 'grandchild inherited policy code');
    is(scalar(@effects), 0, 'grandchild denied has zero effect');
}
{
    my @effects;
    my $o = options([$call], \@effects);
    my $m = Praxo::Contract04::Delegation->new(root_spec(), [], $o->{tools});
    my $a = $m->launch($m->root, {tools => ['read']})->{handle};
    my $b = $m->launch($a, {tools => ['read']})->{handle};
    my $observed = '';
    $o->{model_middleware} = [sub { my $next = $_[0]; return sub {
        $m->cancel($a);
        $observed = $m->task($a)->{status};
        return $next->(@_);
    }}];
    ok(!eval {$m->run_agent($a, $o, session(), 'go')}, 'running cancel prevents completion');
    is(Praxo::Errors::error_code($@), 'AGENT_CANCELLED', 'running cancellation stable code');
    is($observed, 'running', 'running cancel keeps running status until runner exits');
    is($m->task($a)->{status}, 'cancelled', 'canceled running task stays canceled');
    is($m->task($b)->{status}, 'cancelled', 'running cancel propagates to queued descendant');
    is(scalar(@effects), 0, 'running cancellation produces no tool effect');
}
{
    my @effects;
    my $o = options([{content => 'done'}], \@effects);
    my $root = root_spec();
    $root->{limits} = {childRuns => 1, modelCalls => 1, toolCalls => 1};
    my $m = Praxo::Contract04::Delegation->new($root, [], $o->{tools});
    my $child = $m->launch($m->root, {tools => []})->{handle};
    $m->cancel($child);
    is($m->task($child)->{status}, 'cancelled', 'queued cancel status');
    my $internal = Praxo::Json::parse(${ $m->{state} });
    is(scalar(@{ $internal->{queue} }), 0, 'queued cancel releases queue entry');
    my $called = 0;
    ok(!defined($m->run_next(sub { $called++; return $o }, session(), 'go')),
        'queued cancel removed from run_next queue');
    is($called, 0, 'canceled queued task never enters run_next factory');
    is($o->{model}{calls}, 0, 'queued cancel zero model effects');
    is($m->launch($m->root, {tools => []})->{outcome}, 'budget-denied',
        'queued cancel does not refund childRuns admission');
}
{
    my @effects;
    my $o = options([{content => 'late output'}], \@effects);
    my $m = Praxo::Contract04::Delegation->new(root_spec(), [], $o->{tools});
    my $handle = $m->launch($m->root, {tools => []})->{handle};
    $o->{events} = Spec04CancelOnCompleteSink->new(sub {
        my ($event) = @_;
        $m->cancel($handle) if ($event->{type} // '') eq 'run.completed';
    });
    ok(!eval { $m->run_agent($handle, $o, session(), 'go') },
        'late completion after cancel is not published');
    is(Praxo::Errors::error_code($@), 'AGENT_CANCELLED',
        'late completion after cancel reports canceled');
    is($m->task($handle)->{status}, 'cancelled',
        'late completion after cancel terminal canceled');
}
{
    my @effects;
    my $o = options([{content => 'done'}], \@effects);
    my $m = Praxo::Contract04::Delegation->new(root_spec(), [], $o->{tools});
    my $completedHandle = $m->launch($m->root, {tools => []})->{handle};
    is($m->run_agent($completedHandle, $o, session(), 'go')->{output}, 'done',
        'terminal completed run');
    $m->cancel($completedHandle);
    my $completed = $m->task($completedHandle);
    is($completed->{status}, 'completed', 'cancel preserves completed status');
    ok(!$completed->{cancelled}, 'cancel preserves completed snapshot');
    my $failedHandle = $m->launch($m->root, {tools => []})->{handle};
    $o->{model}{steps} = [{fail => 1}];
    ok(!eval { $m->run_agent($failedHandle, $o, session(), 'go') },
        'terminal failed run');
    $m->cancel($failedHandle);
    my $failed = $m->task($failedHandle);
    is($failed->{status}, 'failed', 'cancel preserves failed status');
    ok(!$failed->{cancelled}, 'cancel preserves failed snapshot');
}
done_testing;
