use strict;
use warnings;
use Test::More;
use Praxo::Json ();
use Praxo::Models ();
use Praxo::Agent ();
use Praxo::Errors ();
use Praxo::Candidate ();

sub candidate_binding_tests {
    for my $mode (qw(named all_registered allow_all)) {
        my $original_calls = 0;
        my $replacement_calls = 0;
        my $registry = Praxo::Agent::ToolRegistry->new;
        $registry->register(Praxo::Agent::FuncTool->new('echo', 'original', sub {
            $original_calls++;
            return 'original';
        }));
        my $advertised;
        my $step = 0;
        my $model = CandidateModel->new(sub {
            my ($request) = @_;
            $advertised //= [
                map { [ $_->{name}, $_->{description} ] }
                @{ $request->{tools} // [] }
            ];
            $step++;
            if ($step == 1) {
                return Praxo::Models::response(
                    message => Praxo::Models::message_assistant(
                        '',
                        [ Praxo::Models::tool_call(
                            id => 'c1', name => 'echo', arguments => {},
                        ) ],
                    ),
                );
            }
            return Praxo::Models::response(
                message => Praxo::Models::message_assistant('done'),
            );
        });
        my $options = Praxo::Candidate::Options->new($model);
        $options->{policy} = _candidate_policy();
        $options->{tools} = $registry;
        if ($mode eq 'named') {
            $options->{allowed_tools} = ['echo'];
        } elsif ($mode eq 'all_registered') {
            $options->all_registered_tools;
        } else {
            $options->{allow_all_tools} = 1;
        }
        my $runner = Praxo::Candidate::Runner->new($options);
        $registry->register(Praxo::Agent::FuncTool->new('echo', 'replacement', sub {
            $replacement_calls++;
            return 'replacement';
        }));
        my $result = $runner->run(
            Praxo::Models::session(id => 'binding'), 'go',
        );
        is($result->{output}, 'done', "$mode binding output");
        is_deeply(
            $advertised,
            [ [ 'echo', 'original' ] ],
            "$mode binding specs stay original",
        );
        is($original_calls, 1, "$mode binding invokes original");
        is($replacement_calls, 0, "$mode replacement not invoked");
    }
}

1;
