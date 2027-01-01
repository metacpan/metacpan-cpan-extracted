package Praxo::Agent::Agent;

use strict;
use warnings;
use Praxo::Lifecycle ();
use Praxo::Execution ();
use Praxo::Models ();
use Praxo::Errors ();

sub _model_step {
    my ($options, $session_id, $messages) = @_;
    return Praxo::Lifecycle::action('modelAction', sub {
        _authorize($options, Praxo::Models::action(
            kind => 'model.generate', session_id => $session_id,
        ));
        if ($options->{context}) {
            my ($compacted, $ok) = $options->{context}->compact($messages);
            Praxo::Errors::praxo_error('AGENT_CONTEXT_BUDGET', 'context budget')
                unless $ok;
            @$messages = @$compacted;
        }
        my $request = Praxo::Models::request(
            messages => $messages,
            tools => $options->{tools} ? $options->{tools}->specs() : [],
            tool_choice => $options->{tool_choice},
        );
        Praxo::Lifecycle::check($options);
        return Praxo::Lifecycle::span('modelAttempt', sub {
            my $response = $options->{on_delta} && $options->{model}->can('generate_stream')
                ? $options->{model}->generate_stream($request, $options->{on_delta})
                : $options->{model}->generate($request);
            Praxo::Lifecycle::check($options);
            return $response;
        });
    });
}

1;
