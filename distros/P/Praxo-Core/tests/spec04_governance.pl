use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib", $FindBin::Bin;
use Test::More;
use Spec04Support;
use Praxo::Candidate::Runner ();
use Praxo::Errors ();

my $fixture = fixture('contract-0.4.0/governance.json');
my ($common, $seam) = (0, 0);
for my $v (@{ $fixture->{vectors} }) {
    if ($v->{scope} ne 'common') {
        $seam++;
        next;
    }
    $common++;
    my (@effects, @authorized);
    my $o = options($v->{script}, \@effects);
    $o->{allowed_tools} = clone($v->{tools});
    $o->{max_steps} = $v->{maxSteps};
    $o->{events} = Spec04Support::Sink->new;
    $o->{policy} = sub {
        my ($action) = @_;
        return Praxo::Models::decision(allowed => 1) unless $action->{kind} eq 'tool.invoke';
        push @authorized, clone($action);
        die 'backend unavailable' if ($v->{policyErrorOnTool} // '') eq $action->{toolName};
        my $policy = $v->{policy} // {};
        my $allow = !grep { $_ eq $action->{toolName} } @{ $policy->{denyTools} // [] };
        my $path = $policy->{allowArgument} // $policy->{allowNestedPath};
        if ($path) {
            my $value = $action->{arguments};
            $value = $value->{$_} for split /\./, $path;
            $allow &&= scalar grep { $_ eq ($value // '') } @{ $policy->{allowValues} };
        }
        return Praxo::Models::decision(allowed => $allow, reason => 'denied');
    };
    $o->{middleware} = [{ before_tool => sub {
        my ($call) = @_;
        $call->{name} = $v->{beforeToolRename} if $v->{beforeToolRename};
        for my $key (keys %{ $v->{beforeToolPatch} // {} }) {
            $call->{arguments}{$key} = clone($v->{beforeToolPatch}{$key});
        }
        for my $key (keys %{ $v->{beforeToolDeepPatch} // {} }) {
            @{$call->{arguments}{$key}}{keys %{ $v->{beforeToolDeepPatch}{$key} }} =
                values %{ $v->{beforeToolDeepPatch}{$key} };
        }
        return $call;
    } }];
    if ($v->{interruptTool}) {
        $o->{interrupt_on} = [$v->{interruptTool}];
        $o->{on_interrupt_decision} = sub {
            my ($interrupt) = @_;
            @{$interrupt->{call}{arguments}}{keys %{ $v->{approvalCallbackPatch} // {} }} =
                values %{ $v->{approvalCallbackPatch} // {} };
            return { action => $v->{interrupt}, arguments => clone($v->{interruptArguments}) };
        };
    }
    my ($result, $error);
    eval { $result = Praxo::Candidate::Runner->new($o)->run(session(), 'go'); 1 } or $error = $@;
    my $code = Praxo::Errors::error_code($error);
    my $expected = $v->{expect};
    if ($expected->{acceptedOutcomes}) {
        my @matches = grep {
            ($_->{error} ? $code eq ($_->{errorCode} // '') : !$error)
                && @effects == $_->{toolInvocations}
        } @{ $expected->{acceptedOutcomes} };
        is(scalar(@matches), 1, "$v->{id} accepted outcome");
        $expected = $matches[0] // {};
    }
    if ($expected->{error}) {
        ok($error, "$v->{id} rejects");
        is($code, $expected->{errorCode}, "$v->{id} code");
        if ($expected->{errorContains}) {
            my $cause = $error;
            $cause = $cause->cause while ref($cause) && $cause->can('cause') && $cause->cause;
            like(lc("$cause"), qr/\Q$expected->{errorContains}\E/i, "$v->{id} cause");
        }
    } else {
        ok(!$error, "$v->{id} succeeds");
        is($result->{output}, $expected->{output}, "$v->{id} output");
    }
    is(scalar(@effects), $expected->{toolInvocations}, "$v->{id} effects");
    is_deeply([map { $_->[0] } @effects], $expected->{invokedToolNames}, "$v->{id} targets")
        if exists $expected->{invokedToolNames};
    is_deeply([map { $_->[1] } @effects], $expected->{invokedArguments}, "$v->{id} arguments")
        if exists $expected->{invokedArguments};
    is($authorized[-1]{toolName}, $expected->{lastAuthorizedToolName}, "$v->{id} authorization")
        if exists $expected->{lastAuthorizedToolName};
    is_deeply($o->{events}{types}, $expected->{events}, "$v->{id} events") if $expected->{events};
    if (@effects) {
        my $messages = $o->{model}{requests}[-1]{messages};
        my ($assistant) = grep { @{ $_->{toolCalls} // [] } } @$messages;
        my ($tool_result) = grep { $_->{role} eq 'tool' } @$messages;
        is($assistant->{toolCalls}[0]{name}, $effects[0][0], "$v->{id} history target");
        is_deeply($assistant->{toolCalls}[0]{arguments}, $effects[0][1], "$v->{id} history arguments");
        is($assistant->{toolCalls}[0]{id}, $tool_result->{toolId}, "$v->{id} history result id");
    }
}
is($common, 11, '11 common vectors executed');
is($seam, 1, '1 unsupported Go-only on-tool-call seam not counted as pass');
done_testing;
