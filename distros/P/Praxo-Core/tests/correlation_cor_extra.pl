use strict;
use warnings;
use Praxo::ExecutionCorrelation ();
use Praxo::Correlation::Model ();
use Praxo::Errors ();
use Praxo::Json ();

sub _scenario_extra {
    my ($scenario, $data) = @_;
    if ($scenario eq 'world_ingest') {
        my $mapped = _cor_ok(sub {
            Praxo::ExecutionCorrelation::map_ontovela_effect({
                effectId => 'effect-1', stateKind => 'reported',
                evidenceRef => _ref('kelivela', 'receipt', 'r-1', 0),
            });
        });
        my $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::start_run(undef, 'run-1') });
        $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::add_domain_ref($snap, $mapped->{effectRef}) });
        $snap = _cor_ok(sub { Praxo::ExecutionCorrelation::add_domain_ref($snap, $mapped->{effectRef}) });
        my $effects = scalar @{ $snap->{domainRefs} };
        $snap = _cor_ok(sub {
            Praxo::ExecutionCorrelation::add_domain_ref($snap, _ref('ontovela', 'assertion', 'effect:effect-1', 0));
        });
        $snap = _cor_ok(sub {
            Praxo::ExecutionCorrelation::add_domain_ref($snap, _ref('ontovela', 'assertion', 'effect:effect-1:alt', 0));
        });
        return {
            sameEffectCount => $effects,
            assertionCount => scalar(@{ $snap->{domainRefs} }) - $effects,
        };
    }
    if ($scenario eq 'trace_vs_world') {
        my $decoded = _cor_ok(sub {
            Praxo::ExecutionCorrelation::decode_observation({
                traceparent => '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01',
            });
        });
        my $envelope = _cor_ok(sub {
            Praxo::ExecutionCorrelation::map_harmovela_envelope({
                id => 'env-1', source => 'symbivela',
                causation_id => 'env-0', correlation_id => 'corr-1',
            });
        });
        return {
            traceLinks => scalar @{ $decoded->{causalLinks} // [] },
            causationLinks => scalar @{ $envelope->{causalLinks} },
            causationType => $envelope->{causalLinks}[0]{type},
        };
    }
    die "unknown cor scenario: $scenario\n";
}
1;
