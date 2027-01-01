package Praxo::Candidate::Runner;

use strict;
use warnings;
use Praxo::Lifecycle ();

sub _model_step {
    my ($options, $session_id, $messages) = @_;
    return Praxo::Lifecycle::action('modelAction', sub {
        Praxo::Candidate::Tools::_authorize($options, Praxo::Models::action(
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
        Praxo::Execution::check_deadline();
        my $response = _generate($options, $request);
        Praxo::Execution::check_deadline();
        Praxo::Candidate::Tools::_check_cancelled($options);
        return $response;
    });
}

1;
