package Praxo::Contract04::Delegation;

use strict;
use warnings;
use threads ();
use threads::shared;
use Scalar::Util qw(blessed);
use B ();
use Praxo::Json ();
use Praxo::Errors ();
use Praxo::Contract04::DelegatedAgent ();

sub _integer {
    my ($v) = @_;
    return 0 if !defined($v) || ref($v);
    my $flags = B::svref_2object(\$v)->FLAGS;
    return 0 unless $flags & B::SVp_IOK();
    return "$v" =~ /\A[0-9]+\z/ && $v <= 2147483647;
}

sub new {
    my ($class, $root, $policies, $registry) = @_;
    my $limits = $root->{limits};
    Praxo::Errors::praxo_error('AGENT_INVALID_OPTIONS', 'explicit integer budgets required')
        unless ref($limits) eq 'HASH' && keys(%$limits) == 3 && _integer($root->{maxDepth})
            && !grep { !_integer($limits->{$_}) } qw(childRuns modelCalls toolCalls);
    for my $name (qw(tools delegable ceiling)) {
        Praxo::Errors::praxo_error('AGENT_INVALID_OPTIONS', 'explicit trusted scope required')
            unless ref($root->{$name}) eq 'ARRAY';
    }
    my %ceiling = map { $_ => 1 } @{ $root->{ceiling} };
    my $token = join('-', time, rand(), $$);
    my $root_token = "$token-root";
    my $state :shared = Praxo::Json::stringify({
        maxDepth => $root->{maxDepth}, limits => {%$limits},
        consumed => { childRuns => 0, modelCalls => 0, toolCalls => 0 },
        reservations => {}, used => {}, effects => 0, sequence => 0,
        identities => { root => 1 }, queue => [],
        nodes => { $root_token => { depth => 0, tools => [grep { $ceiling{$_} } @{ $root->{tools} }],
            delegable => [@{ $root->{delegable} }], denied => $root->{deniedTools} // [],
            policyError => $root->{policyError} ? 1 : 0, cancelled => 0, status => 'root' } },
    });
    return bless { state => \$state, token => $token, root => $root_token,
        registry => $registry ? Praxo::Candidate::Runner::_snapshot_registry($registry) : undef,
        policies => { $root_token => [@{ $policies // [] }] } }, $class;
}

sub root {
    my $token = $_[0]->{root};
    return bless \$token, 'Praxo::Contract04::ParentHandle';
}

sub _key {
    my ($handle) = @_;
    return blessed($handle) && $handle->isa('Praxo::Contract04::ParentHandle') ? $$handle : '';
}

sub _txn {
    my ($self, $fn) = @_;
    my $ref = $self->{state};
    lock($$ref);
    my $state = Praxo::Json::parse($$ref);
    my $result = $fn->($state);
    $$ref = Praxo::Json::stringify($state);
    return $result;
}

sub _available {
    my ($s, $unit) = @_;
    my $reserved = grep { $_->{unit} eq $unit } values %{ $s->{reservations} };
    return $s->{consumed}{$unit} + $reserved < $s->{limits}{$unit};
}

sub launch {
    my ($self, $parent, $request, $policy) = @_;
    my $parent_key = _key($parent);
    my $result = $self->_txn(sub {
        my ($s) = @_;
        return { outcome => 'reset-denied' }
            if grep { exists $request->{$_} } qw(depth maxDepth limits ledger allowNoPolicy policy parent);
        my $p = $s->{nodes}{$parent_key};
        return { outcome => 'parent-denied' } unless $p;
        return { outcome => 'cancelled' } if $p->{cancelled};
        my $id = $request->{id} // ('child-' . ++$s->{sequence});
        return { outcome => 'identity-denied' } if $s->{identities}{$id};
        return { outcome => 'depth-denied' } if $p->{depth} + 1 > $s->{maxDepth};
        my %tools = map { $_ => 1 } @{ $p->{tools} };
        my %delegable = map { $_ => 1 } @{ $p->{delegable} };
        return { outcome => 'scope-denied' }
            unless ref($request->{tools}) eq 'ARRAY'
                && !grep { !$tools{$_} || !$delegable{$_} } @{ $request->{tools} };
        return { outcome => 'budget-denied' } unless _available($s, 'childRuns');
        my $key = $self->{token} . '-' . ++$s->{sequence};
        $s->{consumed}{childRuns}++;
        $s->{identities}{$id} = 1;
        $s->{nodes}{$key} = { parent => $parent_key, depth => $p->{depth} + 1,
            tools => [@{ $request->{tools} }], delegable => [@{ $request->{tools} }],
            denied => [@{ $p->{denied} }, @{ $request->{deniedTools} // [] }],
            policyError => $p->{policyError}, cancelled => 0, status => 'queued', entered => 0,
            policyKeys => [@{ $p->{policyKeys} // [] }, $policy ? $key : ()] };
        push @{ $s->{queue} }, $key;
        return { outcome => 'admitted', key => $key };
    });
    if ($result->{key}) {
        my $key = delete $result->{key};
        $self->{policies}{$key} = [$policy] if $policy;
        $result->{handle} = bless \$key, 'Praxo::Contract04::ParentHandle';
    }
    return $result;
}

sub _authorize {
    my ($s, $key, $unit, $tool) = @_;
    my $n = $s->{nodes}{$key};
    return 'parent-denied' unless $n;
    return 'cancelled' if $n->{cancelled};
    return 'unit-denied' unless $unit eq 'modelCalls' || $unit eq 'toolCalls';
    if ($unit eq 'toolCalls') {
        return 'scope-denied' unless grep { $_ eq ($tool // '') } @{ $n->{tools} };
    }
    return 'policy-error' if $n->{policyError};
    return 'policy-denied' if $unit eq 'toolCalls' && grep { $_ eq $tool } @{ $n->{denied} };
    return '';
}

sub reserve {
    my ($self, $handle, $unit, $tool, $reservation, $arguments) = @_;
    my $key = _key($handle);
    my $args = Praxo::Json::parse(Praxo::Json::stringify($arguments // {}));
    my $first = $self->_txn(sub { _authorize($_[0], $key, $unit, $tool) });
    return { outcome => $first } if $first;
    my $policy = $self->_policy_reason($handle, $unit, $tool, $args);
    return { outcome => $policy } if $policy;
    return $self->_txn(sub {
        my ($s) = @_;
        my $reason = _authorize($s, $key, $unit, $tool);
        return { outcome => $reason } if $reason;
        $reservation //= 'private-' . ++$s->{sequence};
        return { outcome => 'reservation-denied' } if $s->{used}{$reservation};
        return { outcome => 'budget-denied' } unless _available($s, $unit);
        $s->{reservations}{$reservation} = {
            key => $key, unit => "$unit", tool => $tool, arguments => $args };
        $s->{used}{$reservation} = 1;
        return { outcome => 'reserved', reservation => $reservation };
    });
}

sub dispatch {
    my ($self, $reservation) = @_;
    my $reserved = $self->_txn(sub {
        my $r = $_[0]{reservations}{$reservation};
        return undef unless $r && !$r->{dispatching};
        $r->{dispatching} = 1;
        return $r;
    });
    return 'reservation-denied' unless $reserved;
    my $token = $reserved->{key};
    my $handle = bless \$token, 'Praxo::Contract04::ParentHandle';
    my $policy = $self->_policy_reason($handle, @$reserved{qw(unit tool arguments)});
    return $self->_txn(sub {
        my ($s) = @_;
        my $r = delete $s->{reservations}{$reservation};
        return 'reservation-denied' unless $r;
        my $reason = _authorize($s, @$r{qw(key unit tool)});
        return $reason if $reason;
        return $policy if $policy;
        $s->{consumed}{$r->{unit}}++;
        $s->{effects}++ if $r->{unit} eq 'toolCalls';
        return 'dispatched';
    });
}

sub release {
    my ($self, $reservation) = @_;
    return $self->_txn(sub {
        return delete($_[0]{reservations}{$reservation}) ? 'released' : 'reservation-denied';
    });
}

sub call {
    my ($self, $handle, $unit, $tool, $arguments) = @_;
    my $r = $self->reserve($handle, $unit, $tool, undef, $arguments);
    return $r->{outcome} unless $r->{outcome} eq 'reserved';
    return $self->dispatch($r->{reservation});
}

sub cancel {
    my ($self, $handle) = @_;
    my $key = _key($handle);
    return $self->_txn(sub {
        my ($s) = @_;
        return 'parent-denied' unless $s->{nodes}{$key};
        my %cancel = ($key => 1);
        for (1 .. keys %{ $s->{nodes} }) {
            for my $id (keys %{ $s->{nodes} }) {
                $cancel{$id} = 1 if $cancel{ $s->{nodes}{$id}{parent} // '' };
            }
        }
        for my $id (keys %cancel) {
            my $n = $s->{nodes}{$id};
            next unless $n;
            next if $n->{status} =~ /\A(?:completed|failed)\z/;
            $n->{cancelled} = 1;
            $n->{status} = 'cancelled' if $n->{status} eq 'queued';
        }
        $s->{queue} = [grep {
            my $n = $s->{nodes}{$_};
            $n && !$n->{cancelled}
        } @{ $s->{queue} }];
        for my $r (keys %{ $s->{reservations} }) {
            delete $s->{reservations}{$r} if $cancel{ $s->{reservations}{$r}{key} };
        }
        return 'cancelled';
    });
}

sub snapshot {
    my ($self) = @_;
    return $self->_txn(sub {
        return { consumed => $_[0]{consumed}, effects => $_[0]{effects} };
    });
}

sub task {
    my ($self, $handle) = @_;
    return $self->_txn(sub { $_[0]{nodes}{_key($handle)} });
}

sub _policy_reason {
    my ($self, $handle, $unit, $tool, $arguments) = @_;
    my $node = $self->task($handle);
    return 'parent-denied' unless $node;
    my @chain = @{ $self->{policies}{$self->{root}} };
    for my $key (@{ $node->{policyKeys} // [] }) {
        return 'policy-error' unless $self->{policies}{$key};
        push @chain, @{ $self->{policies}{$key} };
    }
    my $action = Praxo::Models::action(kind => $unit eq 'toolCalls' ? 'tool.invoke' : 'model.generate',
        tool_name => $tool, arguments => $arguments // {});
    for my $policy (@chain) {
        my $decision = eval {
            $policy->(Praxo::Json::parse(Praxo::Json::stringify($action)));
        };
        return 'policy-error' if $@ || !Praxo::Models::valid_decision($decision);
        return 'policy-denied' unless $decision->{allowed};
    }
    return '';
}

sub run_next {
    my ($self, $factory, $session, $prompt) = @_;
    my $key = $self->_txn(sub {
        my ($s) = @_;
        while (@{ $s->{queue} }) {
            my $candidate = shift @{ $s->{queue} };
            return $candidate if $s->{nodes}{$candidate}{status} eq 'queued';
        }
        return undef;
    });
    return undef unless defined $key;
    my $handle = bless \$key, 'Praxo::Contract04::ParentHandle';
    return $self->run_agent($handle, $factory->($handle), $session, $prompt);
}

sub run_agent {
    my ($self, $handle, $options, $session, $prompt) = @_;
    my $key = _key($handle);
    my $entered = $self->_txn(sub {
        my ($s) = @_;
        my $n = $s->{nodes}{$key};
        return undef unless $n && !$n->{cancelled} && $n->{status} eq 'queued';
        $n->{status} = 'running';
        $n->{entered}++;
        $s->{queue} = [grep { $_ ne $key } @{ $s->{queue} }];
        return $n;
    });
    Praxo::Errors::praxo_error('AGENT_INVALID_OPTIONS', 'child not runnable') unless $entered;
    my ($result, $error);
    eval {
        Praxo::Errors::praxo_error('AGENT_INVALID_OPTIONS', 'frozen host registry required')
            unless $self->{registry};
        my @policies = @{ $self->{policies}{$self->{root}} };
        for my $token (@{ $entered->{policyKeys} // [] }) {
            Praxo::Errors::praxo_error('AGENT_INVALID_OPTIONS', 'policy context unavailable on worker')
                unless $self->{policies}{$token};
            push @policies, @{ $self->{policies}{$token} };
        }
        $result = Praxo::Contract04::DelegatedAgent::run(
            $self, $handle, $options, $session, $prompt, $entered,
            \@policies);
        1;
    } or $error = $@;
    my $cancelled = $self->_txn(sub {
        my $n = $_[0]{nodes}{$key};
        return 0 unless $n;
        return 0 if $n->{status} =~ /\A(?:completed|failed)\z/;
        if ($n->{cancelled}) {
            $n->{status} = 'cancelled';
            return 1;
        }
        $n->{status} = $error ? 'failed' : 'completed';
        return 0;
    });
    if ($cancelled) {
        if ($error && Praxo::Errors::error_code($error) eq 'AGENT_CANCELLED') {
            die $error;
        }
        Praxo::Errors::praxo_error('AGENT_CANCELLED', 'delegated run canceled');
    }
    die $error if $error;
    return $result;
}

1;
