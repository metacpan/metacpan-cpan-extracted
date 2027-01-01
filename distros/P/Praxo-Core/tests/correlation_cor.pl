use strict;
use warnings;
use FindBin;
use File::Spec;
use Cwd qw(abs_path);
use Praxo::ExecutionCorrelation ();
use Praxo::Correlation::Model ();
use Praxo::Errors ();
use Praxo::Json ();
use Test::More ();
my $SPEC_ROOT_COR = $ENV{PRAXO_SPEC_ROOT};
if (!defined $SPEC_ROOT_COR || $SPEC_ROOT_COR eq '') {
    $SPEC_ROOT_COR = File::Spec->catdir($FindBin::Bin, '..', '..', '..', 'spec');
}
my $SPEC05_COR = File::Spec->catdir($SPEC_ROOT_COR, 'contract-0.5.0');
sub _cor_ok {
    my ($fun) = @_;
    my $value;
    eval { $value = $fun->(); 1 } or die "correlation call failed: "
        . Praxo::Errors::error_code($@) . "\n";
    return $value;
}
sub _cor_code {
    my ($fun) = @_;
    my $ok = eval { $fun->(); 1 };
    return 'ok' if $ok;
    my $error = $@;
    return Praxo::Errors::error_code($error) || "$error";
}
sub _bool { return Praxo::Correlation::Model::bool_value($_[0]) }
sub _ref {
    my ($source, $type, $id, $verified) = @_;
    return {
        source => $source,
        type => $type,
        id => $id,
        verified => _bool($verified),
    };
}
sub _link {
    my ($type, $source, $target_type, $target_id) = @_;
    return {
        type => $type,
        target => { source => $source, type => $target_type, id => $target_id },
    };
}
sub _scenario {
    my ($scenario, $data) = @_;
    my $C = 'Praxo::ExecutionCorrelation';
    if ($scenario eq 'concurrent_runs') {
        my (@runs, @actions, @attempts, @sessions, @ids);
        for my $row (@{ $data->{runs} }) {
            my $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::start_run(undef, $row->{id}, $row->{session}) });
            my $action = _cor_ok(sub { Praxo::ExecutionCorrelation::start_action($snap, $row->{action}) });
            my $attempt = _cor_ok(sub { Praxo::ExecutionCorrelation::start_attempt($action, $row->{attempt}) });
            push @runs, $attempt->{runId};
            push @actions, $attempt->{actionId};
            push @attempts, $attempt->{attemptId};
            push @sessions, $attempt->{sessionId};
            push @ids, $attempt->{runId};
        }
        my %seen_run;
        my $distinct = @runs == grep { !$seen_run{$_}++ } @runs;
        my %seen_att;
        $distinct &&= @attempts == grep { !$seen_att{$_}++ } @attempts;
        return {
            runIds => \@runs,
            actionIds => \@actions,
            attemptIds => \@attempts,
            sessions => \@sessions,
            distinct => _bool($distinct),
        };
    }
    if ($scenario eq 'same_action') {
        my $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::start_run(undef, 'run-1') });
        my $action = _cor_ok(sub { Praxo::ExecutionCorrelation::start_action($snap, 'action-1') });
        my $first = _cor_ok(sub { Praxo::ExecutionCorrelation::start_attempt($action, 'att-1') });
        $first = _cor_ok(sub {
            Praxo::ExecutionCorrelation::add_causal_link($first, _link('evaluated-by', 'aegivela',
                'policyEvaluation', 'eval-1'));
        });
        my $second = _cor_ok(sub { Praxo::ExecutionCorrelation::start_attempt($first, 'att-2') });
        $second = _cor_ok(sub {
            Praxo::ExecutionCorrelation::add_causal_link($second, _link('evaluated-by', 'aegivela',
                'policyEvaluation', 'eval-2'));
        });
        return {
            actionId => $second->{actionId},
            attemptIds => [$first->{attemptId}, $second->{attemptId}],
            evaluationIds => [
                map { $_->{target}{id} } @{ $second->{causalLinks} }
            ],
        };
    }
    if ($scenario eq 'delegation_fan_in') {
        my $root = _cor_ok(sub { Praxo::ExecutionCorrelation::start_run(undef, $data->{root}) });
        my @children = map {
            _cor_ok(sub { Praxo::ExecutionCorrelation::start_run($root, $_) })
        } @{ $data->{children} };
        my $joined = $root;
        for my $child (@children) {
            $joined = _cor_ok(sub {
                Praxo::ExecutionCorrelation::add_causal_link($joined, _link('links-run', 'praxo-core',
                    'run', $child->{runId}));
            });
        }
        return {
            parentRunIds => [map { $_->{parentRunId} } @children],
            rootRunIds => [map { $_->{rootRunId} } @children],
            joinTargets => [map { $_->{target}{id} } @{ $joined->{causalLinks} }],
        };
    }
    if ($scenario eq 'worker_retry_resume') {
        my $parent = _cor_ok(sub {
            Praxo::ExecutionCorrelation::validate_snapshot({
                runId => 'run-parent',
                rootRunId => 'run-parent',
                sessionId => 'sess-1',
                scopeRef => _ref('host', 'scope', 'scope-1', 1),
                attemptId => 'attempt-old',
            });
        });
        my $encoded = _cor_ok(sub { Praxo::ExecutionCorrelation::encode_worker($parent) });
        my $adopted = _cor_ok(sub {
            Praxo::ExecutionCorrelation::adopt_worker_context($encoded, 'run-worker');
        });
        my $action = _cor_ok(sub { Praxo::ExecutionCorrelation::start_action($adopted, 'action-worker') });
        my $attempt = _cor_ok(sub { Praxo::ExecutionCorrelation::start_attempt($action, 'att-worker') });
        my $resumed = _cor_ok(sub {
            Praxo::ExecutionCorrelation::resume_run($attempt, 'run-worker-resumed',
                _ref('store', 'checkpoint', 'ckpt-w', 0));
        });
        return {
            localRun => $adopted->{runId},
            localRoot => $adopted->{rootRunId},
            attemptIdPreserved => _bool(exists $adopted->{attemptId}),
            linkTypes => [map { $_->{type} } @{ $adopted->{causalLinks} }],
            resumedRun => $resumed->{runId},
            resumedTypes => [map { $_->{type} } @{ $resumed->{causalLinks} }],
            oldAttemptVisible => _bool(exists $resumed->{attemptId}),
        };
    }
    if ($scenario eq 'human_vs_policy') {
        my $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::start_run(undef, 'run-1') });
        for my $link (
            _link('authorized-by', 'aegivela', 'policyDecision', 'dec-1'),
            _link('approved-by', 'symbivela', 'approval', 'appr-1'),
            _link('human-decided-by', 'symbivela', 'humanDecision', 'hd-1'),
        ) {
            $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::add_causal_link($snap, $link) });
        }
        return {
            linkTypes => [map { $_->{type} } @{ $snap->{causalLinks} }],
            targetTypes => [map { $_->{target}{type} } @{ $snap->{causalLinks} }],
        };
    }
    if ($scenario eq 'effect_unknown') {
        return {
            unknown => _cor_ok(sub {
                Praxo::ExecutionCorrelation::authorize_retry({ effectCertainty => 'unknown' });
            }),
            reconciled => _cor_ok(sub {
                Praxo::ExecutionCorrelation::authorize_retry({
                    effectCertainty => 'unknown',
                    reconciled => _bool(1),
                    effectConfirmedAbsent => _bool(1),
                });
            }),
            committed => _cor_ok(sub {
                Praxo::ExecutionCorrelation::authorize_retry({ effectCertainty => 'committed' });
            }),
        };
    }
    if ($scenario eq 'otel_off') {
        my $missing = _cor_code(sub {
            Praxo::ExecutionCorrelation::decode_observation({ baggage => 'tenant=secret' });
        });
        my $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::start_run(undef, 'run-1') });
        $snap = _cor_ok(sub {
            Praxo::ExecutionCorrelation::add_causal_link($snap, _link('observes', 'kelivela', 'receipt', 'r-1'));
        });
        return {
            missingTrace => $missing,
            linkCount => scalar @{ $snap->{causalLinks} },
            observationRequired => _bool(0),
        };
    }
    if ($scenario eq 'forged_identity') {
        my $unknown = _cor_code(sub {
            Praxo::ExecutionCorrelation::validate_snapshot({ runId => 'run-1', tenantId => 'forged' });
        });
        my $forged = _cor_code(sub {
            Praxo::ExecutionCorrelation::decode_observation({
                traceparent => '00-' . ('0' x 32) . '-' . ('1' x 16) . '-01',
            });
        });
        my $ref = _cor_ok(sub {
            Praxo::ExecutionCorrelation::validate_ref({
                source => 'host', type => 'scope', id => 'scope-1',
                verified => _bool(1),
            }, undef, 1);
        });
        my $decoded = _cor_ok(sub {
            Praxo::ExecutionCorrelation::decode_observation({
                traceparent => '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01',
                baggage => 'tenant=forged',
            });
        });
        return {
            unknownField => $unknown,
            forgedTrace => $forged,
            verified => $ref->{verified},
            baggageDropped => _bool(!exists $decoded->{baggage}),
        };
    }
    if ($scenario eq 'duplicate_events') {
        my $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::start_run(undef, 'run-1') });
        my $link = _link('observes', 'kelivela', 'receipt', 'r-1');
        my $ref = _ref('ontovela', 'assertion', 'a-1', 0);
        $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::add_causal_link($snap, $link) }) for 1 .. 2;
        $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::add_domain_ref($snap, $ref) }) for 1 .. 2;
        my $duplicate_links = scalar @{ $snap->{causalLinks} };
        my $duplicate_refs = scalar @{ $snap->{domainRefs} };
        $snap = _cor_ok(sub {
            Praxo::ExecutionCorrelation::add_causal_link($snap, _link('observes', 'ontovela', 'assertion', 'a-late'));
        });
        return {
            duplicateLinks => $duplicate_links,
            duplicateRefs => $duplicate_refs,
            afterLateLink => scalar @{ $snap->{causalLinks} },
        };
    }
    if ($scenario eq 'kelivela_cancel') {
        my $mapped = _cor_ok(sub {
            Praxo::ExecutionCorrelation::map_ontovela_effect({
                effectId => 'effect-1',
                stateKind => 'inferred',
                effectCertainty => 'unknown',
                evidenceRef => _ref('kelivela', 'receipt', 'rcpt-1', 0),
                cancelRequested => _bool(1),
                cleanupConfirmed => _bool(0),
            });
        });
        return {
            stateKind => $mapped->{stateKind},
            effectType => $mapped->{effectRef}{type},
            reportedStopped => _bool($mapped->{cleanupConfirmed} ? 1 : 0),
        };
    }
    if ($scenario eq 'cross_language_model') {
        my $first = { runId => 'run-1', rootRunId => 'run-1', sessionId => 's-1' };
        my $second = { sessionId => 's-1', rootRunId => 'run-1', runId => 'run-1' };
        my $v1 = _cor_ok(sub { Praxo::ExecutionCorrelation::validate_snapshot($first) });
        my $v2 = _cor_ok(sub { Praxo::ExecutionCorrelation::validate_snapshot($second) });
        my $canonical = _cor_ok(sub { Praxo::ExecutionCorrelation::canonical_json($v1) })
            eq _cor_ok(sub { Praxo::ExecutionCorrelation::canonical_json($v2) });
        my $projection = Praxo::Json::equals(
            _cor_ok(sub { Praxo::ExecutionCorrelation::project($first) }),
            _cor_ok(sub { Praxo::ExecutionCorrelation::project($second) }),
        );
        return {
            canonicalStable => _bool($canonical),
            projectionStable => _bool($projection),
            nativeParityClaimed => _bool(0),
        };
    }
    if ($scenario eq 'sampling_unknown') {
        my $unsampled = _cor_ok(sub {
            Praxo::ExecutionCorrelation::decode_observation({
                traceparent => '00-0123456789abcdef0123456789abcdef-0123456789abcdef-00',
            });
        });
        my $sampled = _cor_ok(sub {
            Praxo::ExecutionCorrelation::decode_observation({
                traceparent => '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01',
            });
        });
        my $retry = _cor_ok(sub {
            Praxo::ExecutionCorrelation::authorize_retry({ effectCertainty => 'unknown' });
        });
        return {
            unsampledTraceValid => _bool($unsampled->{traceId} eq '0123456789abcdef0123456789abcdef'),
            sampled => [$unsampled->{sampled}, $sampled->{sampled}],
            unknownRetryAllow => $retry->{allowRetry},
        };
    }
    if ($scenario eq 'otlp_payload') {
        return {
            status => 'not-run-in-core-model',
            requires => 'adapter lifecycle OTLP collector harness',
        };
    }
    if ($scenario eq 'missing_context') {
        my $observation = _cor_code(sub { Praxo::ExecutionCorrelation::decode_observation({}) });
        my $worker = _cor_code(sub {
            Praxo::ExecutionCorrelation::decode_worker('{"kind":"praxo/correlation","version":"0.5.0","runId":"run-1"}');
        });
        return { observation => $observation, worker => $worker };
    }
    if ($scenario eq 'identity_separation') {
        my $first = _cor_ok(sub {
            Praxo::ExecutionCorrelation::map_eidovela_context({
                issuer => 'https://idp-a.example',
                namespace => 'ns-a',
                subjectRef => { id => 'agent-1' },
            }, 'v3');
        });
        my $second = _cor_ok(sub {
            Praxo::ExecutionCorrelation::map_eidovela_context({
                issuer => 'https://idp-b.example',
                namespace => 'ns-b',
                subjectRef => { id => 'agent-1' },
            }, 'v3');
        });
        return {
            distinct => _bool($first->{principalRef}{id} ne $second->{principalRef}{id}),
            issuers => [$first->{issuer}, $second->{issuer}],
        };
    }
    if ($scenario eq 'epoch_change') {
        my $first = _cor_ok(sub {
            Praxo::ExecutionCorrelation::map_ref('nomivela', 'registryAgent', { id => 'agent-1', version => 'epoch-1' });
        });
        my $second = _cor_ok(sub {
            Praxo::ExecutionCorrelation::map_ref('nomivela', 'registryAgent', { id => 'agent-1', version => 'epoch-2' });
        });
        my $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::start_run(undef, 'run-1') });
        my $action = _cor_ok(sub { Praxo::ExecutionCorrelation::start_action($snap, 'action-1') });
        my $att1 = _cor_ok(sub { Praxo::ExecutionCorrelation::start_attempt($action, 'att-1') });
        my $att2 = _cor_ok(sub { Praxo::ExecutionCorrelation::start_attempt($action, 'att-2') });
        my $keys_differ = Praxo::Correlation::Model::key_string(
            Praxo::Correlation::Model::ref_key($first))
            ne Praxo::Correlation::Model::key_string(
            Praxo::Correlation::Model::ref_key($second));
        return {
            distinctEpochRefs => $keys_differ ? 1 : 0,
            attempts => [$att1->{attemptId}, $att2->{attemptId}],
        };
    }
    if ($scenario eq 'nomivela_evidence') {
        my $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::start_run(undef, 'run-1') });
        my $one = _cor_ok(sub {
            Praxo::ExecutionCorrelation::map_nomivela_evidence({ source => 'registry-a', correlationId => 'c-1' });
        });
        my $two = _cor_ok(sub {
            Praxo::ExecutionCorrelation::map_nomivela_evidence({ source => 'registry-b', correlationId => 'c-1' });
        });
        $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::add_domain_ref($snap, $one) });
        $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::add_domain_ref($snap, $two) });
        my $distinct = scalar @{ $snap->{domainRefs} };
        $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::add_domain_ref($snap, $one) });
        return {
            distinctFacts => $distinct,
            redeliveryCount => scalar(@{ $snap->{domainRefs} }) - 1,
        };
    }
    if ($scenario eq 'eidovela_profiles') {
        my $v3 = _cor_ok(sub {
            Praxo::ExecutionCorrelation::map_eidovela_context({
                issuer => 'idp', namespace => 'ns-1',
                subjectRef => { id => 'user-1' },
            }, 'v3');
        });
        my $v2 = _cor_ok(sub {
            Praxo::ExecutionCorrelation::map_eidovela_context({
                issuer => 'idp', subjectRef => { id => 'user-1' },
                tenant_id => 'legacy',
            }, 'v2');
        });
        my $rejected = _cor_code(sub {
            Praxo::ExecutionCorrelation::map_eidovela_context({
                issuer => 'idp', namespace => 'ns-1', tenant_id => 'legacy',
                subjectRef => { id => 'user-1' },
            }, 'v3');
        });
        return {
            v3Namespace => $v3->{namespace},
            v2Namespace => $v2->{namespace},
            v2RawTenant => $v2->{rawTenantClaim},
            v3LegacyRejected => $rejected,
        };
    }
    if ($scenario eq 'ontovela_twin_agent') {
        my $twin = _cor_ok(sub {
            Praxo::ExecutionCorrelation::map_ref('ontovela', 'twin', { id => 'agent-1' });
        });
        my $agent = _cor_ok(sub {
            Praxo::ExecutionCorrelation::map_ref('nomivela', 'registryAgent', { id => 'agent-1' });
        });
        my $observed = _cor_code(sub {
            Praxo::ExecutionCorrelation::map_ontovela_assertion({
                id => 'assert-1', source => 'unverified', stateKind => 'observed',
                sourceVerified => _bool(0), sourceClass => 'independent-observer',
                evidenceRef => _ref('kelivela', 'receipt', 'r-1', 0),
            });
        });
        my $distinct = Praxo::Correlation::Model::key_string(
            Praxo::Correlation::Model::ref_key($twin))
            ne Praxo::Correlation::Model::key_string(
            Praxo::Correlation::Model::ref_key($agent));
        return {
            refsDistinct => _bool($distinct),
            unauthorizedObserved => $observed,
        };
    }
    if ($scenario eq 'bitemporal_versions') {
        my $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::start_run(undef, 'run-1') });
        my $one = { source => 'aegivela', type => 'policyDecision', id => 'dec-1', version => '1' };
        my $two = { source => 'aegivela', type => 'policyDecision', id => 'dec-1', version => '2' };
        $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::add_domain_ref($snap, $one) });
        $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::add_domain_ref($snap, $two) });
        return {
            distinctVersions => scalar @{ $snap->{domainRefs} },
            versions => [map { $_->{version} } @{ $snap->{domainRefs} }],
        };
    }
    if ($scenario eq 'approval_state_change') {
        my $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::start_run(undef, 'run-1') });
        $snap = _cor_ok(sub {
            Praxo::ExecutionCorrelation::add_causal_link($snap, _link('approved-by', 'symbivela', 'approval', 'appr-1'));
        });
        my $stale = _cor_ok(sub {
            Praxo::ExecutionCorrelation::map_ontovela_assertion({
                id => 'assert-1', source => 'sensor', stateKind => 'observed',
                basisStatus => 'stale', sourceVerified => _bool(1),
                sourceClass => 'independent-observer',
                evidenceRef => _ref('kelivela', 'receipt', 'r-1', 0),
            });
        });
        $snap = _cor_ok(sub {
            Praxo::ExecutionCorrelation::add_causal_link($snap, _link('evaluated-by', 'aegivela',
                'policyEvaluation', 'eval-2'));
        });
        return {
            basisStatus => $stale->{basisStatus},
            linkTypes => [map { $_->{type} } @{ $snap->{causalLinks} }],
        };
    }
    if ($scenario eq 'state_kind_effect') {
        my $mapped = _cor_ok(sub {
            Praxo::ExecutionCorrelation::map_ontovela_effect({
                effectId => 'effect-1', stateKind => 'simulated',
                evidenceRef => _ref('kelivela', 'receipt', 'r-1', 0),
            });
        });
        my $retry = _cor_ok(sub {
            Praxo::ExecutionCorrelation::authorize_retry({ effectCertainty => 'unknown' });
        });
        return {
            stateKind => $mapped->{stateKind},
            effectType => $mapped->{effectRef}{type},
            unknownRetryAllow => $retry->{allowRetry},
        };
    }
    return _scenario_extra($scenario, $data);
}
sub correlation_cor_tests {
    if (!-d $SPEC05_COR) {
        Test::More::ok(1, 'perl correlation cor skipped: fixtures unavailable');
        return;
    }
    open my $fh, '<:raw', File::Spec->catfile($SPEC05_COR, 'cor.json')
        or die "read cor.json: $!\n";
    local $/;
    my $text = <$fh>;
    close $fh;
    my $fixture = Praxo::Json::parse($text);
    Test::More::is($fixture->{specVersion}, '0.5.0', 'cor specVersion');
    my $cases = $fixture->{cases};
    Test::More::is(scalar @$cases, 24, 'perl 24 cor scenarios');
    for my $case (@$cases) {
        my $actual = _scenario($case->{scenario}, $case->{input} || {});
        my $expected = $case->{expect};
        my $same = Praxo::Json::equals($actual, $expected);
        Test::More::ok($same, "cor/$case->{id}");
        unless ($same) {
            require Data::Dumper;
            Test::More::diag('expected ' . Data::Dumper::Dumper($expected));
            Test::More::diag('actual ' . Data::Dumper::Dumper($actual));
        }
    }
}
require "$FindBin::Bin/correlation_cor_extra.pl";
1;
