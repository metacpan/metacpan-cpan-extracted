package Praxo::Correlation::Mapping;

use strict;
use warnings;
use Praxo::Correlation::Model ();

my %PRODUCT_TYPES = (
    nomivela => {
        registryAgent => 'registryAgent',
        namespace => 'namespace',
        instance => 'instance',
        evidence => 'external',
    },
    eidovela => { verifiedContext => 'principal' },
    symbivela => {
        approval => 'approval',
        humanDecision => 'humanDecision',
    },
    rheovela => { process => 'process', event => 'event' },
    aegivela => {
        policyEvaluation => 'policyEvaluation',
        policyDecision => 'policyDecision',
        approval => 'approval',
        grant => 'grant',
        evidence => 'external',
    },
    harmovela => { envelope => 'correlation', event => 'event' },
    kelivela => { sandbox => 'sandbox', operation => 'operation' },
    ontovela => {
        twin => 'twin',
        assertion => 'assertion',
        snapshot => 'snapshot',
        effect => 'effect',
        receipt => 'receipt',
    },
);

sub product_types {
    return { map { $_ => { %{ $PRODUCT_TYPES{$_} } } } keys %PRODUCT_TYPES };
}

sub _record {
    my ($value, $label) = @_;
    Praxo::Correlation::Model::invalid("$label must be an object")
        unless Praxo::Correlation::Model::is_object($value);
    return $value;
}

sub _text {
    my ($record, $key, $label) = @_;
    $label //= $key;
    my $value = $record->{$key};
    Praxo::Correlation::Model::invalid(
        "$label must be a non-empty trimmed string")
        unless defined($value) && !ref($value) && $value ne ''
        && Praxo::Correlation::Model::is_trimmed($value)
        && !Praxo::Correlation::Model::has_control($value);
    return $value;
}

sub _bool {
    my ($value) = @_;
    return Praxo::Correlation::Model::bool_value($value);
}

sub map_ref {
    my ($product, $kind, $record, $trusted) = @_;
    $trusted = $trusted ? 1 : 0;
    my $mapping = defined($product) && !ref($product)
        ? $PRODUCT_TYPES{$product} : undef;
    Praxo::Correlation::Model::invalid(
        'unknown product: ' . (defined($product) ? $product : ''))
        unless defined $mapping;
    my $core_type = defined($kind) && !ref($kind) ? $mapping->{$kind} : undef;
    Praxo::Correlation::Model::invalid(
        "unknown $product mapping kind: " . (defined($kind) ? $kind : ''))
        unless defined $core_type;
    $record = _record($record, 'product record');
    my %ref = (
        source => $product,
        type => $core_type,
        id => _text($record, 'id'),
    );
    $ref{version} = _text($record, 'version')
        if exists $record->{version};
    if (exists $record->{verified}) {
        Praxo::Correlation::Model::invalid('verified must be boolean')
            unless Praxo::Correlation::Model::is_bool($record->{verified});
    }
    my $verified = $trusted && $record->{verified} ? 1 : 0;
    $ref{verified} = _bool($verified);
    return Praxo::Correlation::Model::validate_ref(
        \%ref, [$core_type], $trusted ? 0 : 1);
}

sub map_nomivela_evidence {
    my ($record) = @_;
    $record = _record($record, 'NOMIVELA evidence');
    my $source = _text($record, 'source', 'evidence source');
    my $correlation_id = _text($record, 'correlationId', 'evidence correlationId');
    my $evidence_id;
    if (exists $record->{id} && defined($record->{id})
        && !ref($record->{id}) && $record->{id} ne '') {
        $evidence_id = $record->{id};
    } else {
        $evidence_id = "$source:$correlation_id";
    }
    my %mapped = (id => $evidence_id);
    $mapped{version} = $record->{version} if exists $record->{version};
    return map_ref('nomivela', 'evidence', \%mapped, 0);
}

sub map_eidovela_context {
    my ($record, $profile) = @_;
    $record = _record($record, 'EIDOVELA verified context');
    Praxo::Correlation::Model::invalid('EIDOVELA profile must be v2 or v3')
        unless defined($profile) && !ref($profile)
        && ($profile eq 'v2' || $profile eq 'v3');
    my $issuer = _text($record, 'issuer', 'EIDOVELA issuer');
    my $subject = $record->{subjectRef};
    my $subject_id;
    if (Praxo::Correlation::Model::is_object($subject)) {
        $subject_id = _text($subject, 'id', 'EIDOVELA subjectRef.id');
    } elsif (defined($subject) && !ref($subject)) {
        $subject_id = _text($record, 'subjectRef', 'EIDOVELA subjectRef');
    } else {
        Praxo::Correlation::Model::invalid(
            'EIDOVELA verified context requires subjectRef');
    }
    my $namespace;
    if ($profile eq 'v3') {
        Praxo::Correlation::Model::invalid(
            'EIDOVELA v3 uses namespace, not legacy tenant_id')
            if exists $record->{tenant_id};
        $namespace = _text($record, 'namespace', 'EIDOVELA v3 namespace');
    } else {
        $namespace = undef;
    }
    my $namespace_text = defined $namespace ? $namespace : '-';
    my $composite_id = "$issuer:$namespace_text:$subject_id";
    my $principal_ref = map_ref('eidovela', 'verifiedContext', {
        id => $composite_id,
        version => $profile,
        verified => exists($record->{verified})
            ? $record->{verified} : _bool(0),
    }, 0);
    my %result = (
        profile => $profile,
        issuer => $issuer,
        principalRef => $principal_ref,
        namespace => $namespace,
    );
    if ($profile eq 'v2' && exists $record->{tenant_id}) {
        my $raw = $record->{tenant_id};
        Praxo::Correlation::Model::invalid('EIDOVELA raw tenant_id invalid')
            unless defined($raw) && !ref($raw) && $raw =~ /\S/;
        $result{rawTenantClaim} = $raw;
    }
    return \%result;
}

sub _simple_ref {
    my ($product, $kind, $record, $identifier) = @_;
    my %mapped = (id => $identifier);
    $mapped{version} = $record->{version} if exists $record->{version};
    return map_ref($product, $kind, \%mapped, 0);
}

sub _first_truthy {
    my ($primary, $fallback) = @_;
    return $primary if defined($primary) && $primary && (!ref($primary) || ref($primary) ne 'JSON::PP::Boolean');
    return $primary if defined($primary) && ref($primary) eq 'JSON::PP::Boolean' && $primary;
    return $fallback;
}

sub map_symbivela_record {
    my ($record) = @_;
    $record = _record($record, 'SYMBIVELA record');
    my $kind = $record->{kind};
    if (defined($kind) && !ref($kind) && $kind eq 'approval') {
        my $identifier = _first_truthy($record->{approval_id}, $record->{id});
        return _simple_ref('symbivela', 'approval', $record, $identifier);
    }
    if (defined($kind) && !ref($kind) && $kind eq 'humanDecision') {
        my $identifier = _first_truthy($record->{decision_id}, $record->{id});
        return _simple_ref('symbivela', 'humanDecision', $record, $identifier);
    }
    Praxo::Correlation::Model::invalid('unknown SYMBIVELA mapping kind');
}

sub map_rheovela_record {
    my ($record) = @_;
    $record = _record($record, 'RHEOVELA record');
    my $kind = $record->{kind};
    my $ref;
    if (defined($kind) && !ref($kind) && $kind eq 'process') {
        my $identifier = _first_truthy($record->{stream_id}, $record->{id});
        $ref = map_ref('rheovela', 'process', { id => $identifier }, 0);
    } elsif (defined($kind) && !ref($kind) && $kind eq 'event') {
        $ref = map_ref('rheovela', 'event', { id => _text($record, 'id') }, 0);
    } else {
        Praxo::Correlation::Model::invalid('unknown RHEOVELA mapping kind');
    }
    return { ref => $ref, orderingAuthority => 'rheovela' };
}

sub map_aegivela_record {
    my ($record) = @_;
    $record = _record($record, 'AEGIVELA record');
    my $kind = _text($record, 'kind');
    Praxo::Correlation::Model::invalid('unknown AEGIVELA mapping kind')
        unless grep { $_ eq $kind }
        qw(policyEvaluation policyDecision approval grant evidence);
    my %mapped = (id => $record->{id});
    $mapped{version} = $record->{version} if exists $record->{version};
    return { ref => map_ref('aegivela', $kind, \%mapped, 0) };
}

sub map_harmovela_envelope {
    my ($record) = @_;
    $record = _record($record, 'Harmovela envelope');
    my $envelope_id = _text($record, 'id');
    _text($record, 'source');
    my $event_ref = map_ref('harmovela', 'event', { id => $envelope_id }, 0);
    my %result = (eventRef => $event_ref, causalLinks => []);
    if (exists $record->{correlation_id}) {
        $result{correlationRef} = {
            source => 'harmovela',
            type => 'correlation',
            id => _text($record, 'correlation_id'),
            verified => _bool(0),
        };
    }
    if (exists $record->{causation_id}) {
        push @{ $result{causalLinks} }, {
            type => 'triggered-by',
            target => {
                source => 'harmovela',
                type => 'event',
                id => _text($record, 'causation_id'),
                verified => _bool(0),
            },
        };
    }
    return \%result;
}

sub _validate_observed {
    my ($record, $label) = @_;
    my $source_verified = $record->{sourceVerified};
    Praxo::Correlation::Model::invalid(
        "$label: observed state requires sourceVerified")
        unless Praxo::Correlation::Model::is_bool($source_verified)
        && $source_verified;
    Praxo::Correlation::Model::invalid(
        "$label: observed state requires independent-observer")
        unless defined($record->{sourceClass}) && !ref($record->{sourceClass})
        && $record->{sourceClass} eq 'independent-observer';
    my $evidence = $record->{evidenceRef};
    Praxo::Correlation::Model::invalid(
        "$label: observed state requires evidenceRef")
        unless Praxo::Correlation::Model::is_object($evidence) && keys %$evidence;
    Praxo::Correlation::Model::validate_ref($evidence);
}

sub map_ontovela_assertion {
    my ($record) = @_;
    $record = _record($record, 'ONTOVELA StateAssertion');
    my $assertion_id = _text($record, 'id');
    _text($record, 'source');
    my $state_kind = _text($record, 'stateKind');
    Praxo::Correlation::Model::invalid(
        'ONTOVELA stateKind not in frozen enum')
        unless grep { $_ eq $state_kind }
        Praxo::Correlation::Model::world_state_kinds();
    my $basis_status = exists($record->{basisStatus})
        ? $record->{basisStatus} : 'ready';
    Praxo::Correlation::Model::invalid(
        'ONTOVELA basisStatus not in frozen enum')
        unless defined($basis_status) && !ref($basis_status)
        && grep { $_ eq $basis_status }
        Praxo::Correlation::Model::world_basis_statuses();
    Praxo::Correlation::Model::invalid(
        'ONTOVELA ready basis requires observed, reported or derived state')
        if $basis_status eq 'ready'
        && !(grep { $_ eq $state_kind }
            Praxo::Correlation::Model::real_basis_kinds());
    _validate_observed($record, 'ONTOVELA assertion')
        if $state_kind eq 'observed';
    my $ref = map_ref('ontovela', 'assertion', { id => $assertion_id }, 0);
    my %result = (
        assertionRef => $ref,
        stateKind => $state_kind,
        basisStatus => $basis_status,
    );
    if (exists $record->{evidenceRef}) {
        $result{evidenceRef} = Praxo::Correlation::Model::validate_ref(
            $record->{evidenceRef}, undef, 1);
    }
    return \%result;
}

sub map_ontovela_effect {
    my ($record) = @_;
    $record = _record($record, 'ONTOVELA effect');
    my $effect_id = _text($record, 'effectId');
    my $state_kind = _text($record, 'stateKind');
    Praxo::Correlation::Model::invalid(
        'ONTOVELA effect stateKind is required and must be in frozen enum')
        unless grep { $_ eq $state_kind }
        Praxo::Correlation::Model::world_state_kinds();
    _validate_observed($record, 'ONTOVELA effect')
        if $state_kind eq 'observed';
    my $evidence = $record->{evidenceRef};
    Praxo::Correlation::Model::invalid(
        'ONTOVELA effect requires evidenceRef')
        unless Praxo::Correlation::Model::is_object($evidence);
    my $evidence_ref = Praxo::Correlation::Model::validate_ref($evidence, undef, 1);
    my $effect_ref = map_ref('ontovela', 'effect', { id => $effect_id }, 0);
    my $assertion_id;
    my $candidate = $record->{assertionId};
    if (!defined $candidate
        || (Praxo::Correlation::Model::is_bool($candidate) && !$candidate)
        || (!ref($candidate) && !Praxo::Correlation::Model::is_bool($candidate)
            && ($candidate eq '' || $candidate =~ /\A0+(?:\.0+)?\z/))) {
        $assertion_id = "effect:$effect_id";
    } elsif (!ref($candidate)) {
        $assertion_id = $candidate;
    } else {
        Praxo::Correlation::Model::invalid(
            'ONTOVELA assertionId must be a string');
    }
    my $assertion_ref = map_ref('ontovela', 'assertion', { id => $assertion_id }, 0);
    return {
        effectRef => $effect_ref,
        assertionRef => $assertion_ref,
        stateKind => $state_kind,
        evidenceRef => $evidence_ref,
    };
}

sub map_kelivela_record {
    my ($record) = @_;
    $record = _record($record, 'Kelivela record');
    my $kind = $record->{kind};
    my $ref;
    if (defined($kind) && !ref($kind) && $kind eq 'sandbox') {
        $ref = map_ref('kelivela', 'sandbox', { id => _text($record, 'id') }, 0);
    } elsif (defined($kind) && !ref($kind) && $kind eq 'operation') {
        $ref = map_ref('kelivela', 'operation', { id => _text($record, 'id') }, 0);
    } else {
        Praxo::Correlation::Model::invalid('unknown Kelivela mapping kind');
    }
    return { ref => $ref };
}

1;
