use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use Praxo::Agent ();
use Praxo::Models ();
use Praxo::Errors ();
use Praxo::Json ();

{
    package AuthorizationModel;
    sub new { bless { generated => 0 }, shift }
    sub generate {
        my ($self) = @_;
        return Praxo::Models::response(message => Praxo::Models::message_assistant('done'))
            if $self->{generated}++;
        return Praxo::Models::response(message => Praxo::Models::message_assistant('', [
            Praxo::Models::tool_call(id => 'c1', name => 'safe', arguments => {
                nested => { value => 'public' }, items => [{ enabled => Praxo::Json::parse('true') }],
            }),
        ]));
    }
    package AuthorizationSink;
    sub new { bless {}, shift }
    sub emit {
        my ($self, $event) = @_;
        if ($event->{type} eq 'tool.call' || $event->{type} eq 'tool.interrupt') {
            $event->{data}{arguments}{nested}{value} = 'private';
        }
    }
}

{
    package MalformedDecisionModel;
    sub new { bless { calls => 0 }, shift }
    sub generate {
        my ($self) = @_;
        $self->{calls}++;
        return Praxo::Models::response(message => Praxo::Models::message_assistant('done'));
    }
}

sub authorization_tests {
    for my $case (
        [ 'string false', { allowed => 'false' } ],
        [ 'string true', { allowed => 'true' } ],
        [ 'number two', { allowed => 2 } ],
        [ 'missing allowed', {} ],
        [ 'array allowed', { allowed => [] } ],
        [ 'non-string reason', { allowed => 1, reason => {} } ],
        [ 'model decision coercion', Praxo::Models::decision(allowed => 'false') ],
    ) {
        my ($name, $decision) = @$case;
        my $model = MalformedDecisionModel->new;
        my $options = Praxo::Agent::AgentOptions->new($model);
        $options->{policy} = sub { $decision };
        my $ok = eval {
            Praxo::Agent::run_agent($options, Praxo::Models::session(id => 'malformed'), 'go');
            1;
        };
        my $error = $@;
        ok(!$ok, "perl $name rejected");
        is(Praxo::Errors::error_code($error), 'POLICY_ERROR', "perl $name code");
        is($model->{calls}, 0, "perl $name zero model calls");
    }

    {
        my $effects = 0;
        my $registry = Praxo::Agent::ToolRegistry->new;
        $registry->register(Praxo::Agent::FuncTool->new('safe', '', sub { $effects++; return 'ok' }));
        my $options = Praxo::Agent::AgentOptions->new(AuthorizationModel->new);
        $options->{tools} = $registry;
        $options->{allowed_tools} = ['safe'];
        $options->{policy} = sub {
            my ($action) = @_;
            return { allowed => 1 } if $action->{kind} eq 'model.generate';
            return { allowed => 'false' };
        };
        my $ok = eval {
            Praxo::Agent::run_agent($options, Praxo::Models::session(id => 'malformed-tool'), 'go');
            1;
        };
        my $error = $@;
        ok(!$ok, 'perl malformed tool decision rejected');
        is(Praxo::Errors::error_code($error), 'POLICY_ERROR', 'perl malformed tool decision code');
        is($effects, 0, 'perl malformed tool decision zero effects');
    }

    for my $mode (qw(unchanged equal nested boolean rename legacy_rename event)) {
        my ($effects, $authorizations, $unsafe_effects) = (0, 0, 0);
        my $registry = Praxo::Agent::ToolRegistry->new;
        for my $name (qw(safe forbidden)) {
            $registry->register(Praxo::Agent::FuncTool->new($name, '', sub {
                $effects++;
                $unsafe_effects++ if $_[0]{nested}{value} ne 'public';
                return 'ok';
            }));
        }
        my $options = Praxo::Agent::AgentOptions->new(AuthorizationModel->new);
        $options->{tools} = $registry;
        $options->{allowed_tools} = ['safe'];
        $options->{policy} = sub {
            my ($action) = @_;
            return { allowed => 1 } unless $action->{kind} eq 'tool.invoke';
            $authorizations++;
            my $allowed = $action->{arguments}{nested}{value} eq 'public'
                && Praxo::Json::equals($action->{arguments}{items}[0]{enabled}, Praxo::Json::parse('true'));
            return { allowed => $allowed };
        };
        $options->{interrupt_on} = ['safe'];
        my $mutate = sub {
            my ($interrupt) = @_;
            $interrupt->{call}{name} = 'forbidden' if $mode =~ /rename/;
            $interrupt->{call}{arguments}{nested}{value} = 'private' if $mode eq 'nested';
            $interrupt->{call}{arguments}{items}[0]{enabled} = 1 if $mode eq 'boolean';
        };
        if ($mode eq 'legacy_rename') {
            $options->{on_interrupt} = sub { $mutate->(@_); return 1 };
        } else {
            $options->{on_interrupt_decision} = sub {
                $mutate->(@_);
                return Praxo::Models::interrupt_decision(
                    action => $mode eq 'equal' ? 'edit' : 'approve',
                    arguments => Praxo::Json::parse(Praxo::Json::stringify($_[0]{call}{arguments})),
                );
            };
        }
        $options->{events} = AuthorizationSink->new if $mode eq 'event';
        my $ok = eval {
            Praxo::Agent::run_agent($options, Praxo::Models::session(id => 'authorization'), 'go');
            1;
        };
        my $error = $@;
        my $denied = $mode !~ /^(unchanged|equal|event)$/;
        if ($denied) {
            ok(!$ok, "$mode denied");
            is(Praxo::Errors::error_code($error), 'AGENT_APPROVAL_DENIED',
                "$mode denial code");
            is($effects, 0, "$mode zero effects");
            is($authorizations, 1, "$mode authorization count");
        } else {
            ok($ok, "$mode succeeds: $error");
            is($effects, 1, "$mode effect count");
            is($unsafe_effects, 0, "$mode zero unsafe effects");
            is($authorizations, 1, "$mode unchanged authorization count");
        }
    }
}

unless (caller) {
    authorization_tests();
    done_testing();
}
1;
