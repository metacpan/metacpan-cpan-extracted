package Praxo::Contract04::DelegatedAgent;

use strict;
use warnings;
use Praxo::Agent ();
use Praxo::Candidate::Runner ();
use Praxo::Candidate::Options ();
use Praxo::Errors ();
use Praxo::Models ();

sub _debit {
    my ($manager, $handle, $unit, $tool, $arguments) = @_;
    my $outcome = $manager->call($handle, $unit, $tool, $arguments);
    return if $outcome eq 'dispatched';
    my $code = $outcome eq 'cancelled' ? 'AGENT_CANCELLED'
        : $outcome eq 'scope-denied' ? 'AGENT_TOOL_NOT_ALLOWED'
        : $outcome eq 'policy-error' ? 'AGENT_POLICY_FAILED'
        : $outcome eq 'policy-denied' ? 'AGENT_POLICY_DENIED'
        : $unit eq 'modelCalls' ? 'AGENT_MODEL_CALL_LIMIT' : 'AGENT_TOOL_CALL_LIMIT';
    Praxo::Errors::praxo_error($code, 'governed delegation denied');
}

sub run {
    my ($manager, $handle, $source, $session, $prompt, $node, $policies) = @_;
    my $options = Praxo::Candidate::Options->new($source->{model});
    %$options = %$source;
    $options->{allowed_tools} = [@{ $node->{tools} }];
    $options->{allow_all_tools} = 0;
    $options->{allow_no_policy} = 0;
    my @chain = (@$policies, $source->{policy} ? $source->{policy} : ());
    $options->{policy} = sub {
        my ($action) = @_;
        for my $policy (@chain) {
            my $d = $policy->(Praxo::Json::parse(Praxo::Json::stringify($action)));
            Praxo::Errors::praxo_error('AGENT_POLICY_FAILED', 'inherited policy failed')
                unless Praxo::Models::valid_decision($d);
            return $d unless $d->{allowed};
        }
        return Praxo::Models::decision(allowed => 1);
    };
    $options->{cancellation} = sub { $manager->task($handle)->{cancelled} };
    $options->{model} = bless { model => $source->{model}, manager => $manager, handle => $handle },
        'Praxo::Contract04::BudgetModel';
    my $registry = Praxo::Agent::ToolRegistry->new;
    for my $name (@{ $node->{tools} }) {
        my $tool = $manager->{registry}->get($name);
        $registry->register(bless { tool => $tool, name => $name,
            manager => $manager, handle => $handle }, 'Praxo::Contract04::BudgetTool');
    }
    $options->{tools} = $registry;
    return Praxo::Candidate::Runner->new($options)->run($session, $prompt);
}

package Praxo::Contract04::BudgetModel;

sub generate {
    my ($self, @args) = @_;
    Praxo::Contract04::DelegatedAgent::_debit(@$self{qw(manager handle)}, 'modelCalls');
    return $self->{model}->generate(@args);
}

sub generate_stream {
    my ($self, @args) = @_;
    Praxo::Contract04::DelegatedAgent::_debit(@$self{qw(manager handle)}, 'modelCalls');
    return $self->{model}->generate_stream(@args);
}

package Praxo::Contract04::BudgetTool;

sub name { $_[0]->{name} }
sub description { $_[0]->{tool}->description }
sub spec { $_[0]->{tool}->can('spec') ? $_[0]->{tool}->spec : Praxo::Models::tool_spec(
    name => $_[0]->{name}, description => $_[0]->description) }
sub invoke {
    my ($self, @args) = @_;
    Praxo::Contract04::DelegatedAgent::_debit(
        @$self{qw(manager handle)}, 'toolCalls', $self->{name}, $args[0]);
    return $self->{tool}->invoke(@args);
}

1;
